class Server
  def initialize(host:, port:, pbs_dir:, rules_dir:, logger:)
    @host = host
    @port = port
    @logger = logger
    @server = nil
    @clients = {}
    @loop_count = 1
    @rules = Rules.new(rules_dir, logger: logger)
    @validator = PartyValidator.new(pbs_dir, logger: logger, suffixes: SUFFIXES)
  end

  def run
    @server = TCPServer.new(@host, @port)
    @server.setsockopt(Socket::SOL_SOCKET, Socket::SO_REUSEADDR, true)
    @server.listen(128)
    @logger.info("Started Server on #{@host}:#{@port}")

    loop do
      begin
        tick
      rescue Interrupt
        @logger.info("Stopping Server")
        break
      rescue => e
        @logger.error("Fatal server error: #{e.class}: #{e.message}")
        @logger.error(e.backtrace.join("\n"))
      end
    end
  ensure
    @server&.close
  end

  private

  def tick
    if (@loop_count % RULES_REFRESH_RATE).zero?
      @rules.refresh
      @loop_count = 0
    end
    @loop_count += 1

    reads = @clients.keys + [@server]
    writes = @clients.select { |_, st| !st.send_buffer.empty? }.keys

    readable, writable, errs = IO.select(reads, writes, reads, 1.0)
    Array(errs).each do |s|
      s == @server ? raise("error on listening socket") : disconnect(s)
    end

    Array(writable).each do |sock|
      st = @clients[sock]
      begin
        n = sock.write_nonblock(st.send_buffer)
        st.send_buffer =
          st.send_buffer.byteslice(n, st.send_buffer.bytesize - n) || +""
      rescue IO::WaitWritable
        next
      rescue => e
        disconnect(sock, e.message)
      end
    end

    Array(readable).each do |sock|
      if sock == @server
        client, addr = @server.accept_nonblock(exception: false)
        next unless client
        client.sync = true
        client_addr = client.remote_address
        @clients[client] = ClientState.new(client_addr)
        @logger.info("#{@clients[client]}: connect")
      else
        st = @clients[sock]
        begin
          data = sock.read_nonblock(4096)
          if data && !data.empty?
            recv_buffer = st.recv_buffer + data
            loop do
              if (idx = recv_buffer.index("\n"))
                message = recv_buffer.byteslice(0, idx)
                recv_buffer =
                  recv_buffer.byteslice(
                    idx + 1,
                    recv_buffer.bytesize - idx - 1
                  ) || +""
                handle(sock, st, message)
              else
                st.recv_buffer = recv_buffer
                break
              end
            end
          else
            disconnect(sock, "client disconnected")
          end
        rescue IO::WaitReadable
          next
        rescue EOFError
          disconnect(sock, "client disconnected")
        rescue => e
          @logger.error("Server Error: #{e.class}: #{e.message}")
          @logger.error(e.backtrace.join("\n"))
          disconnect(sock, "server error")
        end
      end
    end
  end

  def handle(sock, st, message)
    case st.state[0]
    when :connecting
      handle_connecting(sock, st, message)
    when :finding
      handle_finding(sock, st, message)
    when :connected
      handle_connected(sock, st, message)
    else
      disconnect(sock, "invalid state")
    end
  end

  def connect_pair(a_sock, b_sock)
    msgs = {}

    [[0, a_sock, b_sock], [1, b_sock, a_sock]].each do |number, s, peer|
      stp = @clients[peer]
      peer_state = stp.state
      w = RecordWriter.new
      w.str("found")
      w.int(number)
      w.str(peer_state[2]) # name
      w.str(peer_state[4]) # trainertype
      w.int(peer_state[6]) # win_text
      w.int(peer_state[7]) # lose_text
      w.raw(peer_state[5]) # party
      write_server_rules(w)
      msgs[s] = w.to_line
    end

    # escribe ahora; si falla en cualquiera, aborta
    begin
      a_sock.write_nonblock(msgs[a_sock])
    rescue => e
      disconnect(a_sock, "write failed: #{e.class}")
      return
    end
    begin
      b_sock.write_nonblock(msgs[b_sock])
    rescue => e
      disconnect(b_sock, "write failed: #{e.class}")
      return
    end

    # si ambos envíos ok, finaliza estados
    @clients[a_sock].state = [:connected, b_sock]
    @clients[b_sock].state = [:connected, a_sock]
    @logger.info("#{@clients[a_sock]}: connected to #{@clients[b_sock]}")
    @logger.info("#{@clients[b_sock]}: connected to #{@clients[a_sock]}")
  end

  def disconnect(sock, reason = "unknown error")
    st = @clients.delete(sock)
    return unless st
    begin
      w = RecordWriter.new
      w.str("disconnect")
      w.str(reason)
      w.send_now(sock)
    rescue StandardError
      # ignore
    ensure
      begin
        sock.close
      rescue StandardError
        nil
      end
    end
    @logger.info("#{st}: disconnected (#{reason})")

    if st.state[0] == :connected
      peer = st.state[1]
      disconnect(peer, "peer disconnected") if @clients.key?(peer)
    end
  end

  # Connecting: validate party and try to pair
  def handle_connecting(sock, st, message)
    rec = RecordParser.new(message.force_encoding("UTF-8"))
    if rec.str != "find"
      disconnect(sock, "bad assert")
      return
    end

    _version = rec.str # version check omitted to match Python placeholder
    peer_id = rec.int
    name = rec.str
    id = rec.int
    ttype = rec.str
    win_text = rec.int
    lose_text = rec.int
    # remaining fields are the party, leave them for validator
    party_fields = rec.raw_all

    @logger.debug(
      "#{st}: Trainer #{name}, id #{(id & 0xFFFF)} (#{id.to_s(16)}) -> Searching #{peer_id}"
    )

    # Validate party using a fresh parser over the whole party payload
    # party_record =
    #   RecordParser.new([party_fields.length.to_s, *party_fields].join(","))
    party_record = RecordParser.new(party_fields.join(","))
    unless @validator.call(party_record)
      disconnect(sock, "invalid party")
      return
    end

    st.state = [
      :finding,
      peer_id,
      name,
      id,
      ttype,
      party_fields,
      win_text,
      lose_text
    ]

    # try to find the peer waiting
    @clients.each do |other_sock, other_st|
      next if other_st.equal?(st)
      next unless other_st.state[0] == :finding
      my_public = id & 0xFFFF
      other_pub = other_st.state[3] & 0xFFFF
      next unless other_pub == peer_id && (other_st.state[1] == my_public)
      connect_pair(sock, other_sock)
      break
    end
  end

  def handle_finding(_sock, st, _message)
    @logger.info("#{st}: message dropped (no peer)")
  end

  def handle_connected(sock, st, message)
    peer = st.state[1]
    if (st_peer = @clients[peer])
      st_peer.send_buffer << message << "\n"
    else
      @logger.info("#{st}: message dropped (no peer)")
    end
  end

  def write_server_rules(writer)
    rs = @rules.rules
    writer.int(rs.length)
    rs.each { |r| writer.raw(r) }
  end
end
