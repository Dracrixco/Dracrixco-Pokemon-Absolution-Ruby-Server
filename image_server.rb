#!/usr/bin/env ruby
# frozen_string_literal: true

require 'socket'
require 'json'
require 'cgi'
require 'uri'
require_relative "config"

IMAGES_DIR  = File.expand_path('./images', __dir__)
CONFIG_PATH = File.expand_path('./image_config.json', __dir__)

def load_cfg
  JSON.parse(File.read(CONFIG_PATH))
rescue
  {}
end

CFG = load_cfg

MIME = {
  '.png'=>'image/png', '.jpg'=>'image/jpeg', '.jpeg'=>'image/jpeg',
  '.gif'=>'image/gif', '.bmp'=>'image/bmp', '.webp'=>'image/webp'
}

def content_type(path)
  MIME.fetch(File.extname(path).downcase, 'application/octet-stream')
end

def safe_join(*parts)
  p = File.expand_path(File.join(*parts))
  base = File.expand_path(IMAGES_DIR)
  p.start_with?(base) ? p : nil
end

def search_paths(game, part)
  arr = []
  if CFG.dig(game, part)
    CFG[game][part].each { |rel| arr << safe_join(IMAGES_DIR, rel) }
  end
  if CFG.dig('default', part)
    CFG['default'][part].each { |rel| arr << safe_join(IMAGES_DIR, rel) }
  end
  arr.compact
end

def resolve_path(game, part, filename)
  search_paths(game, part).each do |base|
    p = safe_join(base, filename)
    return p if p && File.file?(p)
  end
  nil
end

def send_response(sock, status, headers={}, body='')
  reason = {
    200=>'OK',404=>'Not Found',400=>'Bad Request',
    405=>'Method Not Allowed',500=>'Internal Server Error'
  }[status] || 'OK'
  headers = headers.merge({
    'Content-Length'=>body.bytesize.to_s,
    'Connection'=>'close'
  })
  sock.write "HTTP/1.1 #{status} #{reason}\r\n"
  headers.each { |k,v| sock.write "#{k}: #{v}\r\n" }
  sock.write "\r\n"
  sock.write body
end

def send_file(sock, path)
  return send_response(sock, 404, {'Content-Type'=>'text/plain'}, 'Image not found') unless path && File.file?(path)
  data = File.binread(path)
  send_response(sock, 200, {'Content-Type'=>content_type(path)}, data)
end

def percent_decode(s) = CGI.unescape(s)

def handle_get(path, sock)
  # strip query
  req_path = path.split('?',2).first
  case req_path
  when %r{\A/sprite/([^/]+)/([^/]+)/([^/]+)\z}
    game  = percent_decode($1)
    part  = percent_decode($2)
    poke  = percent_decode($3)
    [%W[#{poke} #{poke}.png #{poke}.jpg #{poke}.gif]].flatten.each do |fn|
      p = resolve_path(game, part, fn)
      return send_file(sock, p) if p
    end
    send_response(sock, 404, {'Content-Type'=>'text/plain'}, 'Image not found')
  when %r{\A/image/([^/]+)/([^/]+)/([^/]+)\z}
    game, part, fname = percent_decode($1), percent_decode($2), percent_decode($3)
    send_file(sock, resolve_path(game, part, fname))
  when %r{\A/image-path/([^/]+)/([^/]+)/([^/]+)\z}
    game, part, fname = percent_decode($1), percent_decode($2), percent_decode($3)
    p = resolve_path(game, part, fname)
    return send_response(sock, 404, {'Content-Type'=>'text/plain'}, 'Image not found') unless p
    public_path = "/image/#{URI.encode_www_form_component(game)}/#{URI.encode_www_form_component(part)}/#{URI.encode_www_form_component(fname)}"
    body = JSON.generate({path: public_path})
    send_response(sock, 200, {'Content-Type'=>'application/json'}, body)
  when '/images/list'
    imgs = Dir.glob(File.join(IMAGES_DIR, '**', '*.{png,jpg,jpeg,gif,bmp,webp}'), File::FNM_CASEFOLD)
              .map { |f| f.sub(File.expand_path(IMAGES_DIR) + '/', '') }
    send_response(sock, 200, {'Content-Type'=>'application/json'}, JSON.generate({images: imgs}))
  else
    send_response(sock, 404, {'Content-Type'=>'text/plain'}, 'Not found')
  end
end

def serve_image_server
  srv = TCPServer.new(HOST, IMAGES_PORT)
  puts "Image server on #{HOST}:#{IMAGES_PORT}"
  loop do
    sock = srv.accept
    begin
      # Read request line
      req_line = sock.gets("\r\n", chomp: true) || ''
      meth, path, _ = req_line.split(' ', 3)
      # Read headers until blank line
      while (line = sock.gets)
        break if line == "\r\n"
      end
      if meth == 'GET'
        handle_get(path || '/', sock)
      else
        send_response(sock, 405, {'Content-Type'=>'text/plain'}, 'Method not allowed')
      end
    rescue => e
      send_response(sock, 500, {'Content-Type'=>'text/plain'}, "Server error: #{e.class}: #{e.message}")
    ensure
      sock.close rescue nil
    end
  end
end

serve_image_server
