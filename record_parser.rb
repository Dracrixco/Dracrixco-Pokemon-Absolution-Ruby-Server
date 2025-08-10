# ---- Record framing (CSV-like with escaping) ----
class RecordParser
  def initialize(line)
    @fields = []
    field = +""
    escape = false
    line.each_char do |c|
      if c == "," && !escape
        @fields << field
        field = +""
      elsif c == '\\' && !escape
        escape = true
      else
        field << c
        escape = false
      end
    end
    @fields << field
    @fields.reverse!
  end
  def bool
    case @fields.pop
    when "true"
      true
    when "false"
      false
    else
      raise "invalid bool"
    end
  end
  def bool_or_none
    case @fields.pop
    when "true"
      true
    when "false"
      false
    when ""
      nil
    else
      raise "invalid bool_or_none"
    end
  end
  def int
    Integer(@fields.pop)
  end
  def int_or_none
    s = @fields.pop
    s.nil? || s.empty? ? nil : Integer(s)
  end
  def str
    @fields.pop.to_s
  end
  def raw_all
    @fields.reverse
  end
end
