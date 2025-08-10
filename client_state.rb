# ---- Server state ----
class ClientState
  attr_accessor :state, :send_buffer, :recv_buffer
  attr_reader :addr
  def initialize(addr)
    @addr = addr
    @state = [:connecting]
    @send_buffer = +""
    @recv_buffer = +""
  end
  def to_s
    "#{@addr.ip_address}:#{@addr.ip_port}/#{@state[0]}"
  end
end
