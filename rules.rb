# ---- Rules loader ----
class Rules
  def initialize(dir, logger:)
    @dir = dir
    @logger = logger
    @files_hash = {}
    @rules = []
    refresh(force: true)
  end
  attr_reader :rules

  def refresh(force: false)
    return unless Dir.exist?(@dir)
    new_hash = {}
    Dir
      .children(@dir)
      .each do |f|
        path = File.join(@dir, f)
        next unless File.file?(path)
        new_hash[f] = File.mtime(path).to_f
      end
    changed =
      force || (@files_hash.keys != new_hash.keys) ||
        @files_hash.any? { |k, v| new_hash[k] && new_hash[k] != v }
    if changed
      @logger.info("Refreshing Rules due to changes")
      @files_hash = new_hash
      load_files
    end
  end

  private

  def load_files
    @rules = []
    @files_hash.keys.sort.each do |fname|
      path = File.join(@dir, fname)
      next unless File.file?(path)
      rule = []
      File
        .foreach(path)
        .with_index do |line, idx|
          line = line.strip
          if idx == 3
            rule.concat(line.split(","))
          else
            rule << line
          end
        end
      @rules << rule
    end
  end
end
