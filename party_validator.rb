
# ---- Party validator ----
class PartyValidator
  def initialize(pbs_dir, logger:, suffixes: [])
    require "set"
    @logger = logger
    @pbs_dir = pbs_dir
    @suffixes = Array(suffixes)
    @ability_syms = Set.new
    @move_syms = Set.new
    @item_syms = Set.new
    @pokemon_by_name = {}

    load_symbol_group("abilities", @ability_syms)
    load_symbol_group("moves", @move_syms)
    load_symbol_group("items", @item_syms)

    pokes = MiniINI.read_file(File.join("./server_pokemon.txt"))
    pokes.each do |section, species|
      next unless species.is_a?(Hash)
      forms =
        if species.key?("forms") && !species["forms"].empty?
          species["forms"].split(",").map(&:to_i).to_set
        else
          Universe.new
        end
      genders =
        case species["gender_ratio"]
        when "AlwaysMale"
          Set[0]
        when "AlwaysFemale"
          Set[1]
        when "Genderless"
          Set[2]
        else
          Set[0, 1]
        end
      abilities =
        (species["abilities"] || "").split(",").reject(&:empty?).to_set
      moves = (species["moves"] || "").split(",").reject(&:empty?).to_set
      @pokemon_by_name[section] = Pokemon.new(genders, abilities, moves, forms)
    end
  end

  def load_symbol_group(base, target_set)
    files = [File.join(@pbs_dir, "#{base}.txt")]
    @suffixes.each { |s| files << File.join(@pbs_dir, "#{base}_#{s}.txt") }
    files.each do |path|
      next unless File.file?(path)
      MiniINI.read_file(path).each_key { |id| target_set << id }
      @logger.debug("Loaded #{base} from #{path}")
    end
  end

  def call(record)
    errors = []
    begin
      count = record.int
      count.times { validate_one_pokemon(record, errors) }
      rest = record.raw_all
      errors << "remaining data: #{rest.join(", ")}" unless rest.empty?
    rescue => e
      errors << e.message
    end
    @logger.debug("Errors: #{errors}") unless errors.empty?
    @logger.debug("--END PARTY VALIDATION--")
    errors.empty?
  end

  private

  def public_id(id)
    id & 0xFFFF
  end

  def validate_one_pokemon(record, errors)
    species = record.str
    species_ = @pokemon_by_name[species]
    unless species_
      @logger.debug("(#{species}) invalid species: #{species}")
      errors << "invalid species"
      species_ = Pokemon.new(Set[0, 1], Set.new, Set.new, Universe.new)
    end

    level = record.int
    unless (1..MAXIMUM_LEVEL).include?(level)
      @logger.debug("(#{species}) invalid level: #{level}")
      errors << "invalid level"
    end

    _personal_id = record.int
    owner_id = record.int
    if (owner_id & ~0xFFFFFFFF) != 0
      @logger.debug("(#{species}) invalid owner id: #{owner_id}")
      errors << "invalid owner id"
    end

    owner_name = record.str
    if owner_name.length > PLAYER_MAX_NAME_SIZE
      @logger.debug("(#{species}) invalid owner name: #{owner_name}")
      errors << "invalid owner name"
    end

    owner_gender = record.int
    unless [0, 1].include?(owner_gender)
      @logger.debug("(#{species}) invalid owner gender: #{owner_gender}")
      errors << "invalid owner gender"
    end

    _exp = record.int
    form = record.int
    if FORM_VALIDATION
      if species_.forms.respond_to?(:include?) && !species_.forms.include?(form)
        @logger.debug("(#{species}) invalid form: #{form}")
        errors << "invalid form"
      end
    end

    item = record.str
    if !item.empty? && !@item_syms.include?(item)
      @logger.debug("(#{species}) invalid item: #{item}")
      errors << "invalid item"
    end

    can_use_sketch = !(SKETCH_MOVE_IDS & species_.moves.to_a).empty?

    # moves with ppup (learnset)
    record.int.times do
      move = record.str
      unless move.empty?
        if can_use_sketch && !@move_syms.include?(move)
          @logger.debug("(#{species}) invalid move id (Sketched): #{move}")
          errors << "invalid move (Sketched)"
        elsif !can_use_sketch && !species_.moves.include?(move)
          @logger.debug("(#{species}) invalid move id: #{move}")
          errors << "invalid move"
        end
      end
      ppup = record.int
      unless (0..3).include?(ppup)
        @logger.debug("(#{species}) invalid ppup for move #{move}: #{ppup}")
        errors << "invalid ppup"
      end
      _mastery = record.bool_or_none if PLA_INSTALLED
    end

    # first moves
    record.int.times do
      move = record.str
      next if move.empty?
      if can_use_sketch && !@move_syms.include?(move)
        @logger.debug("(#{species}) invalid first move (Sketched): #{move}")
        errors << "invalid first move (Sketched)"
      elsif !can_use_sketch && !species_.moves.include?(move)
        @logger.debug("(#{species}) invalid first move: #{move}")
        errors << "invalid first move"
      end
    end

    if PLA_INSTALLED
      record.int.times do
        move = record.str
        next if move.empty?
        if can_use_sketch && !@move_syms.include?(move)
          @logger.debug(
            "(#{species}) invalid mastered move (Sketched): #{move}"
          )
          errors << "invalid mastered move (Sketched)"
        elsif !can_use_sketch && !species_.moves.include?(move)
          @logger.debug("(#{species}) invalid mastered move: #{move}")
          errors << "invalid mastered move"
        end
      end
    end

    gender = record.int
    if species_.genders.respond_to?(:include?) &&
         !species_.genders.include?(gender)
      @logger.debug("(#{species}) invalid gender: #{gender}")
      errors << "invalid gender"
    end

    _shiny = record.bool_or_none

    ability = record.str
    if !ability.empty? && !@ability_syms.include?(ability)
      @logger.debug("(#{species}) invalid ability: #{ability}")
      errors << "invalid ability"
    end
    _ability_index = record.int_or_none

    _nature_id = record.str
    _nature_stats_id = record.str

    ev_sum = 0
    6.times do
      iv = record.int
      unless (0..IV_STAT_LIMIT).include?(iv)
        @logger.debug("(#{species}) invalid IV: #{iv}")
        errors << "invalid IV"
      end
      _ivmaxed = record.bool_or_none
      ev = record.int
      unless (0..EV_STAT_LIMIT).include?(ev)
        @logger.debug("(#{species}) invalid EV: #{ev}")
        errors << "invalid EV"
      end
      ev_sum += ev
    end
    unless (0..EV_LIMIT).include?(ev_sum)
      @logger.debug("(#{species}) invalid EV sum: #{ev_sum}")
      errors << "invalid EV sum"
    end

    happiness = record.int
    unless (0..255).include?(happiness)
      @logger.debug("(#{species}) invalid happiness: #{happiness}")
      errors << "invalid happiness"
    end

    name = record.str
    if name.length > POKEMON_MAX_NAME_SIZE
      @logger.debug("(#{species}) invalid name: #{name}")
      errors << "invalid name"
    end

    poke_ball = record.str
    if !poke_ball.empty? && !@item_syms.include?(poke_ball)
      @logger.debug("(#{species}) invalid pokeball: #{poke_ball}")
      errors << "invalid pokeball"
    end

    _steps_to_hatch = record.int
    _pokerus = record.int

    # obtain data
    _obtain_mode = record.int
    _obtain_map = record.int
    _obtain_text = record.str
    _obtain_level = record.int
    _hatched_map = record.int

    # contest stats
    _cool = record.int
    _beauty = record.int
    _cute = record.int
    _smart = record.int
    _tough = record.int
    _sheen = record.int

    # ribbons
    record.int.times { _ = record.str }

    _scale = record.int if ESSENTIALS_DELUXE_INSTALLED || MUI_MEMENTOS_INSTALLED
    _memento = record.str if MUI_MEMENTOS_INSTALLED
    if ZUD_DYNAMAX_INSTALLED
      _dmax_level = record.int
      _gmax_factor = record.bool
      _dmax_able = record.bool
    end
    _tera_type = record.str if TERA_INSTALLED
    _focus_type = record.str if FOCUS_INSTALLED

    # mail
    if record.bool
      _m_item = record.str
      _m_msg = record.str
      _m_sender = record.str
      m_species1 = record.int_or_none
      if m_species1
        _m_gender1 = record.int
        _m_shiny1 = record.bool
        _m_form1 = record.int
        _m_shadow1 = record.bool
        _m_egg1 = record.bool
      end
      m_species2 = record.int_or_none
      if m_species2
        _m_gender2 = record.int
        _m_shiny2 = record.bool
        _m_form2 = record.int
        _m_shadow2 = record.bool
        _m_egg2 = record.bool
      end
      m_species3 = record.int_or_none
      if m_species3
        _m_gender3 = record.int
        _m_shiny3 = record.bool
        _m_form3 = record.int
        _m_shadow3 = record.bool
        _m_egg3 = record.bool
      end
    end

    # fused
    if record.bool
      @logger.debug("Fused Mon")
      validate_one_pokemon(record, errors)
    end
    @logger.debug("-------")
  end
end
