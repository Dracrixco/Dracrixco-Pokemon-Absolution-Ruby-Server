#!/usr/bin/env ruby
# frozen_string_literal: true

# Cable Club server (Ruby port of v20/v21 Python server)
# No external gems. Uses stdlib only.
# Behavior mirrors the original: TCP server with nonblocking I/O, simple
# matchmaking, party validation via PBS INI files, and rules hot‑reload.

require "socket"
require "optparse"
require "logger"
require "time"

require_relative "config"
require_relative "mini_INI"
require_relative "record_parser"
require_relative "record_writer"
require_relative "universe"
require_relative "party_validator"
require_relative "rules"
require_relative "client_state"
require_relative "server"
require_relative "server_core"
require_relative "image_server"

# state encodings:
# [:connecting]
# [:finding, peer_id, name, id, trainertype, party, win_text, lose_text]
# [:connected, peer_socket]

def public_id(id)
  id & 0xFFFF
end

# ---- CLI ----
options = {
  host: HOST,
  port: PORT,
  pbs_dir: PBS_DIR,
  rules_dir: RULES_DIR,
  log: "DEBUG"
  #   log: "INFO"
}

OptionParser
  .new do |opts|
    opts.banner = "Usage: cable_club.rb [options]"
    opts.on("--host HOST", String, "Bind host") { |v| options[:host] = v }
    opts.on("--port PORT", Integer, "Bind port") { |v| options[:port] = v }
    opts.on("--pbs_dir DIR", String, "PBS directory") do |v|
      options[:pbs_dir] = v
    end
    opts.on("--rules_dir DIR", String, "Rules directory") do |v|
      options[:rules_dir] = v
    end
    opts.on(
      "--log LEVEL",
      String,
      "Log level (DEBUG, INFO, WARN, ERROR)"
    ) { |v| options[:log] = v }
  end
  .parse!(ARGV)

level =
  case options[:log].to_s.upcase
  when "DEBUG"
    Logger::DEBUG
  when "INFO"
    Logger::INFO
  when "WARN"
    Logger::WARN
  when "ERROR"
    Logger::ERROR
  else
    raise "Invalid log level: #{options[:log]}"
  end

Dir.mkdir(LOG_DIR) unless Dir.exist?(LOG_DIR)
logger = Logger.new(File.join(LOG_DIR, "server.log"), 10, 1_048_576)
logger.level = level
logger.datetime_format = "%Y-%m-%d %H:%M:%S"
logger.info("---------------")

Server.new(
  host: options[:host],
  port: options[:port],
  pbs_dir: options[:pbs_dir],
  rules_dir: options[:rules_dir],
  logger: logger
).run
logger.close

# start_image_server(host: "0.0.0.0", port: 4000, logger: logger)
