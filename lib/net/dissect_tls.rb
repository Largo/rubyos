# What can be read of TLS without the keys: the kinds of its records, and the
# server's name in the client's hello. For lib/net/dissect.rb.
module TlsDissector
  KINDS = [20, 21, 22, 23].freeze # of a record: change of cipher, alert, handshake, data
  RECORD_HEADER = 5
  HANDSHAKE = 22
  CLIENT_HELLO = 1
  HOST_NAME = 0 # the extension of the client's hello that names the server

  # does the TCP data start with a TLS record? (kind, version 3.x, length)
  def self.tls?(bytes)
    at = PacketDissector.payload_start(bytes)
    return false if PacketDissector.payload_bytes(bytes) < RECORD_HEADER

    KINDS.include?(bytes[at]) && bytes[at + 1] == 3 && bytes[at + 2] <= 4
  end

  def self.summary(bytes)
    at = PacketDissector.payload_start(bytes)
    length = NetBytes.u16(bytes, at + 3)
    case bytes[at]
    when 20 then 'from here on encrypted'
    when 21 then 'an alert'
    when HANDSHAKE then handshake(bytes, at + RECORD_HEADER)
    else "encrypted, #{length} bytes"
    end
  end

  def self.handshake(bytes, start)
    kind = start < PacketDissector.ip_end(bytes) ? bytes[start] : 0
    return "Hello: I would like to speak with #{host(bytes, start)}" if kind == CLIENT_HELLO

    kind == 2 ? 'Hello from the server: its choice of cipher and its key' : 'handshake'
  end

  # The server's name in a client's hello: behind the version, 32 random
  # bytes, the session, the ciphers and the compressions come the extensions.
  def self.host(bytes, hello)
    last = PacketDissector.ip_end(bytes)
    at = hello + 4 + 2 + 32
    at += 1 + bytes[at] if at < last
    at += 2 + NetBytes.u16(bytes, at) if at + 2 <= last
    at += 1 + bytes[at] if at < last
    at += 2
    while at + 4 <= last
      length = NetBytes.u16(bytes, at + 2)
      # in it: the length of the list, the kind of name, the length of the name
      return PacketDissector.printable(bytes, at + 9, [length - 5, last - at - 9].min) if NetBytes.u16(bytes, at) == HOST_NAME

      at += 4 + length
    end
    'a server'
  end
end
