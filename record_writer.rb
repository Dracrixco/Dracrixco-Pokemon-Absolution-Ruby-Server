class RecordWriter
  def initialize
    @fields = []
  end
  def self.escape(f)
    f.to_s.gsub('\\', '\\\\').gsub(",", '\\,')
  end
  def int(i)
    @fields << i.to_i.to_s
  end
  def str(s)
    @fields << s.to_s
  end
  def raw(fs)
    fs.each { |x| @fields << x.to_s }
  end
  def send_now(sock)
    line = @fields.map { |f| RecordWriter.escape(f) }.join(",") + "\n"
    sock.write(line)
  end
  def send(state)
    line = @fields.map { |f| RecordWriter.escape(f) }.join(",") + "\n"
    state.send_buffer << line.encode("UTF-8")
  end
  def to_line
    @fields.map { |f| RecordWriter.escape(f) }.join(",") + "\n"
  end
end

Pokemon = Struct.new(:genders, :abilities, :moves, :forms)
