# update_pbs.rb
require "fileutils"
require_relative "config"

# Rutas
SRC_PBS = File.expand_path("../PBS", __dir__) # ../PBS
DEST_PBS = File.expand_path("./PBS", __dir__) # ./PBS
GENERATOR_SCRIPT = File.expand_path("./Update Cable Club.rb", __dir__)

BASES = %w[abilities.txt moves.txt items.txt pokemon.txt pokemon_forms.txt]

NECESARIOS =
  BASES + SUFFIXES.flat_map { |s| BASES.map { |b| b.sub(".txt", "_#{s}.txt") } }

# Crear carpeta PBS si no existe
FileUtils.mkdir_p(DEST_PBS)

# Copiar archivos
NECESARIOS.each do |fname|
  src = File.join(SRC_PBS, fname)
  if File.exist?(src)
    FileUtils.cp(src, DEST_PBS)
    puts "Copiado: #{fname}"
  else
    puts "No encontrado: #{fname}"
  end
end

# Ejecutar el script generador
if File.exist?(GENERATOR_SCRIPT)
  puts "Ejecutando generador: #{GENERATOR_SCRIPT}"
  system("ruby", GENERATOR_SCRIPT)
else
  puts "No se encontró el generador en: #{GENERATOR_SCRIPT}"
end

puts "Proceso completado."
