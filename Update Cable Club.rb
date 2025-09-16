require "set"
require_relative "./config" # usa Game_Suffix y PBS_DIR si lo tienes

########################################
#           CONFIG CONSTANTS           #
########################################

MODE = "shared" # 'simple' | 'propagate' | 'shared'
PBS_DIR = "./PBS" # carpeta local donde están los .txt

def expand_with_suffixes(dir, base_name, suffixes)
  files = [File.join(dir, base_name)]
  suffixes.each do |s|
    files << File.join(dir, base_name.sub(".txt", "_#{s}.txt"))
  end
  files
end

# Bases sin sufijo; se expanden con *_<suffix>.txt si existen
INPUT_FILES = expand_with_suffixes(PBS_DIR, "pokemon.txt", SUFFIXES)
FORMS_FILES = expand_with_suffixes(PBS_DIR, "pokemon_forms.txt", SUFFIXES)
TM_FILES = expand_with_suffixes(PBS_DIR, "tm.txt", SUFFIXES)

OUTPUT_FILE = File.join("server_pokemon.txt")
TM_FILE = TM_FILES.any? ? TM_FILES : nil

########################################
#          HELPER: PBS PARSER          #
########################################
# A very simplistic parser for PBS/INI files.
# Assumes:
#   - sections are in [SECTION_NAME]
#   - lines are KEY=VALUE
#   - '#' comments are ignored

def parse_pbs_file(filename)
  data = {}
  current_section = nil
  File
    .readlines(filename, chomp: true, encoding: "UTF-8")
    .each do |line|
      line.strip!
      next if line.empty? || line.start_with?("#")

      if line =~ /^\[(.+)\]$/
        # Found a section header
        current_section = Regexp.last_match(1)
        data[current_section] ||= {}
      elsif current_section && line.include?("=")
        # Found a key=value line
        key, value = line.split("=", 2).map(&:strip)
        data[current_section][key] = value
      end
    end
  data
end

def parse_pbs_files(filenames)
  combined_data = {}
  filenames.each do |file|
    next unless File.exist?(file)
    file_data = parse_pbs_file(file)
    # Merge data:
    # If a section already exists, override or combine keys from new file
    file_data.each do |section, kv|
      combined_data[section] ||= {}
      kv.each { |k, v| combined_data[section][k] = v }
    end
  end
  combined_data
end

########################################
#       CLASS: EvolutionGraph          #
########################################

class EvolutionGraph
  def initialize
    # _graph[species] = Set of [ [connected_species, is_evo_of_connected_species?], ... ]
    @_graph = Hash.new { |h, k| h[k] = Set.new }
    @_base_mons = Set.new
  end

  # prevo -> evo
  def add_evolution(prevo, evo)
    @_graph[prevo] << [evo, false] # prevo => evo, false = "prevo evolves into evo"
    @_graph[evo] << [prevo, true] # evo => prevo, true = "evo is child of prevo"
    @_base_mons.add(prevo)
    # If we see that prevo is an evolution of someone else, remove it from base
    @_base_mons.delete(prevo) if @_graph[prevo].any? { |_, is_child| is_child }
  end

  def get_directly_connected_mons(base)
    # Return all mons that "base evolves into"
    @_graph[base]
      .select { |(conn, is_child)| !is_child }
      .map { |(conn, _)| conn }
      .to_set
  end

  def flatten_families(mode)
    families = {}
    case mode
    when "shared"
      @_base_mons.each do |base|
        families[base] = depth_first_search(base).to_set
      end
    when "propagate"
      @_base_mons.each do |base|
        families[base] = get_directly_connected_mons(base)
      end
      # Also include the rest of the graph if needed
      # Just re-list them with their direct connections
      non_bases = @_graph.keys - @_base_mons.to_a
      non_bases.each { |k| families[k] = get_directly_connected_mons(k) }
    end
    families.delete("") # just in case an empty key got in
    families
  end

  private

  def depth_first_search(start)
    seen = Set.new
    stack = [start]
    result = []
    while !stack.empty?
      current = stack.pop
      next if seen.include?(current) || current.nil? || current.empty?
      seen << current
      result << current
      # For each connected mon that is "child" of current (i.e. not is_child)
      @_graph[current].each { |(conn, is_child)| stack << conn if !is_child }
    end
    result
  end
end

########################################
#      FUNCTION: Organize Evo Data     #
########################################

def organize_evo_families(input_files, forms_files)
  evos = EvolutionGraph.new
  # Parse main PBS
  base_data = parse_pbs_files(input_files)

  base_data.each do |section, kv|
    internal_name = kv["InternalName"] || section
    if kv["Evolutions"] && !kv["Evolutions"].empty?
      evo_data = kv["Evolutions"].split(",")
      # Every 3 items: mon, method, level/param
      evo_data.each_slice(3) do |(mon, _method, _level)|
        evos.add_evolution(internal_name, mon.strip) if mon
      end
    end
  end

  # Parse forms if needed
  unless forms_files.nil? || forms_files.empty?
    forms_data = parse_pbs_files(forms_files)
    forms_data.each do |section, kv|
      # e.g. [PIKACHU, 1] => section with evolutions
      # we do a bit of a replace to standardize section
      s_key = section.gsub(",", "-").gsub(" ", "-")
      internal_name = s_key.split("-").first

      if kv["Evolutions"] && !kv["Evolutions"].empty?
        evo_data = kv["Evolutions"].split(",")
        evo_data.each_slice(3) do |(mon, _method, _level)|
          evos.add_evolution(internal_name, mon.strip) if mon
        end
      end
    end
  end

  evos
end

########################################
#   MAIN: Generate Server PBS Logic    #
########################################
# Borra todos los archivos de ./PBS excepto los que contienen 'moves', 'abilities' o 'items' en su nombre
def self.clean_pbs_except_moves_abilities_items
  require 'fileutils'
  pbs_dir = File.expand_path('./PBS', __dir__)
  Dir.glob(File.join(pbs_dir, '*.txt')).each do |file|
    fname = File.basename(file)
    unless fname.include?('moves') || fname.include?('abilities') || fname.include?('items')
      FileUtils.rm_f(file)
    end
  end
end

########################################
#   MAIN: Generate Server PBS Logic    #
########################################

def generate_server_pokemon_pbs(
  mode,
  input_files,
  output_file,
  forms_files,
  tm_file
)
  # Build evo families if needed
  evo_fams = nil
  if %w[propagate shared].include?(mode)
    evo_fams = organize_evo_families(input_files, forms_files)
  end

  # Parse main input pbs
  pbs_data = parse_pbs_files(input_files)

  # We'll store an output hash of:
  #  output_data[internal_name] = { 'internal_number' => xxx, 'forms' => "0", 'gender_ratio' => ..., 'abilities' => ..., 'moves' => ... }
  output_data = {}

  pbs_data.each do |section, kv|
    species = kv
    internal_name = species["InternalName"] || section
    internal_number = section # by default we treat the section name as the number if not otherwise
    output_data[internal_name] ||= {}
    output_data[internal_name]["internal_number"] = internal_number
    output_data[internal_name]["forms"] = "0"

    # gender
    if species["GenderRate"]
      output_data[internal_name]["gender_ratio"] = species["GenderRate"]
    elsif species["GenderRatio"]
      output_data[internal_name]["gender_ratio"] = species["GenderRatio"]
    else
      # default fallback
      output_data[internal_name]["gender_ratio"] = "Female50Percent"
    end

    # Abilities
    all_abilities = []
    all_abilities += species["Abilities"].split(",") if species["Abilities"]
    if species["HiddenAbility"]
      all_abilities += species["HiddenAbility"].split(",")
    elsif species["HiddenAbilities"]
      all_abilities += species["HiddenAbilities"].split(",")
    end
    all_abilities.map!(&:strip)
    all_abilities.reject!(&:empty?)
    all_abilities_set = all_abilities.to_set

    output_data[internal_name]["abilities"] = all_abilities_set.to_a.join(",")

    # Moves
    moves_set = Set.new
    if species["Moves"]
      # 'Moves' is typically "Level1,TACKLE,Level1,GROWL,Level3,VINEWHIP,..."
      # we want every 2nd entry
      moves_array = species["Moves"].split(",")
      moves_array.each_slice(2) do |(_level, move)|
        moves_set << move.strip if move
      end
    end
    if species["EggMoves"]
      species["EggMoves"].split(",").each { |m| moves_set << m.strip }
    end
    if species["TutorMoves"]
      species["TutorMoves"].split(",").each { |m| moves_set << m.strip }
    end
    output_data[internal_name]["moves"] = moves_set.to_a.join(",")
  end

  # Parse forms PBS
  unless forms_files.nil? || forms_files.empty?
    forms_data = parse_pbs_files(forms_files)
    forms_data.each do |section, kv|
      # e.g. PIKACHU, 1 => "PIKACHU-1"
      s_key = section.gsub(",", "-").gsub(" ", "-")
      base_name, _, form_number = s_key.partition("-")
      next unless output_data[base_name] # skip if we don't have a base

      # Merge forms data
      # Add form_number to forms
      forms_str = output_data[base_name]["forms"]
      forms_list = forms_str.split(",")
      unless form_number.nil? || form_number.strip.empty?
        forms_list << form_number
      end
      output_data[base_name]["forms"] = forms_list.join(",")

      # Abilities
      all_abilities =
        output_data[base_name]["abilities"].split(",").map(&:strip).to_set
      if kv["Abilities"]
        kv["Abilities"].split(",").each { |a| all_abilities << a.strip }
      end
      if kv["HiddenAbility"]
        kv["HiddenAbility"].split(",").each { |a| all_abilities << a.strip }
      elsif kv["HiddenAbilities"]
        kv["HiddenAbilities"].split(",").each { |a| all_abilities << a.strip }
      end
      output_data[base_name]["abilities"] = all_abilities.to_a.join(",")

      # Moves
      moves_set = output_data[base_name]["moves"].split(",").map(&:strip).to_set
      if kv["Moves"]
        kv["Moves"]
          .split(",")
          .each_slice(2) { |(_lvl, move)| moves_set << move.strip if move }
      end
      if kv["EggMoves"]
        kv["EggMoves"].split(",").each { |m| moves_set << m.strip }
      end
      if kv["TutorMoves"]
        kv["TutorMoves"].split(",").each { |m| moves_set << m.strip }
      end
      output_data[base_name]["moves"] = moves_set.to_a.join(",")
    end
  end

  # Parse TM file
  if tm_file && !tm_file.empty? && File.exist?(tm_file.first)
    File
      .readlines(tm_file.first, chomp: true, encoding: "UTF-8")
      .each do |line|
        line.strip!
        next if line.start_with?("#") || line.empty?
        # If line is like [THUNDERBOLT], we set move
        if line =~ /^\[([A-Z0-9_]+)\]$/i
          @current_move = Regexp.last_match(1)
        else
          # line is like "BULBASAUR,IVYSAUR,VENUSAUR"
          line
            .split(",")
            .each do |name|
              name.strip!
              next if name.empty?

              # Some data might be "BULBASAUR_Alolan" etc. We'll take partition('_')[0]
              base_name = name.partition("_").first
              if output_data[base_name]
                moves_set =
                  output_data[base_name]["moves"].split(",").map(&:strip).to_set
                moves_set << @current_move if @current_move
                output_data[base_name]["moves"] = moves_set.to_a.join(",")
              end
            end
        end
      end
  end

  # If we have an EvolutionGraph, flatten families
  if evo_fams
    families = evo_fams.flatten_families(mode)
    # families => { base => set_of_family_members }
    families.each do |base, family_set|
      if mode == "propagate"
        # Don't include base in its own propagation
        family_set.delete(base)
        moves_set = output_data[base]["moves"].split(",").map(&:strip).to_set
        # Add base's moves to all in family
        family_set.each do |mon|
          next unless output_data[mon]
          mon_moves = output_data[mon]["moves"].split(",").map(&:strip).to_set
          mon_moves.merge(moves_set)
          output_data[mon]["moves"] = mon_moves.to_a.join(",")
        end
      elsif mode == "shared"
        # Combine moves from entire family, push them to all
        combined_moves = Set.new
        family_set.each do |mon|
          next unless output_data[mon]
          mon_moves = output_data[mon]["moves"].split(",").map(&:strip)
          combined_moves.merge(mon_moves)
        end
        # Then reassign the combined set to everyone in the family
        family_set.each do |mon|
          next unless output_data[mon]
          output_data[mon]["moves"] = combined_moves.to_a.join(",")
        end
      end
    end
  end

  # Write out the final data as an INI-like file
  File.open(output_file, "w", encoding: "UTF-8") do |f|
    output_data.each do |section, kv|
      f.puts "[#{section}]"
      kv.each { |key, value| f.puts "#{key}=#{value}" }
      f.puts
    end
  end
end

########################################
#                  RUN                 #
########################################

if __FILE__ == $PROGRAM_NAME
  clean_pbs_except_moves_abilities_items
  generate_server_pokemon_pbs(
    MODE,
    INPUT_FILES,
    OUTPUT_FILE,
    FORMS_FILES,
    TM_FILE
  )
  puts "Done! Generated #{OUTPUT_FILE}."
end
