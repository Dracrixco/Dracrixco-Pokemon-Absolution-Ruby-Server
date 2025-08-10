module MiniINI
  module_function
  def read_file(path)
    sections = {}
    current = nil
    File.open(path, "r:bom|utf-8") do |f|
      f.each_line do |raw|
        line = raw.strip
        next if line.empty? || line.start_with?("#", ";")
        if line.start_with?("[") && line.end_with?("]")
          name = line[1..-2]
          current = (sections[name] ||= {})
        else
          k, v = line.split("=", 2)
          next unless k
          current ||= (sections["DEFAULT"] ||= {})
          current[k.strip] = (v || "").strip
        end
      end
    end
    sections
  end
end
