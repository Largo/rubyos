# Tests of the packet inspector's tap, filter and dissector, on the host's Ruby:
#   ruby test/capture_test.rb
# The network card is an Array: what the stack sends is kept, and a test
# hands in the frames a router would answer with.
require 'minitest/autorun'

module HW
  def self.hw_ticks = 1234
end

module PreciseTime
  def self.micros = 12_345_678
end

module Clock
  def self.leap?(year) = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0

  def self.days_in(year, month)
    month == 2 && leap?(year) ? 29 : [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
  end
end

require_relative '../lib/net/bytes'
require_relative '../lib/net/network'
require_relative '../lib/net/tcp'
require_relative '../lib/net/operation'
require_relative '../lib/net/dhcp'
require_relative '../lib/net/dns'
require_relative '../lib/net/ntp'
require_relative '../lib/net/capture'
require_relative '../lib/net/dissect'
require_relative '../lib/net/dissect_tls'
require_relative '../lib/net/dissect_detail'

class CableCard
  MAC = [0x52, 0x54, 0x00, 0x12, 0x34, 0x56].freeze

  attr_reader :sent, :arriving

  def initialize
    @sent = []
    @arriving = []
  end

  def present? = true
  def mac = MAC.dup
  def receive = @arriving.shift || []
  def transmit(frame) = @sent << frame
end

class CaptureTest < Minitest::Test
  US = IPv4.parse('10.0.2.15')
  ROUTER = IPv4.parse('10.0.2.2')
  DNS = IPv4.parse('10.0.2.3')
  ROUTER_MAC = [0x52, 0x55, 0x0A, 0x00, 0x02, 0x02].freeze

  def setup
    @card = CableCard.new
    @net = Network.new(@card)
    @capture = @net.capture
  end

  def configure
    @net.configure(US, IPv4.parse('255.255.255.0'), ROUTER, DNS)
  end

  # the router's answer to "who has 10.0.2.x?", so that packets can leave
  def router_answers_arp(address)
    packet = [0, 1, 8, 0, 6, 4, 0, 2] + ROUTER_MAC
    NetBytes.push32(packet, address)
    packet.concat(CableCard::MAC)
    NetBytes.push32(packet, US)
    @card.arriving << (CableCard::MAC + ROUTER_MAC + [8, 6] + packet)
    @net.poll
  end

  # an IPv4 packet from the router's card, with a correct header checksum
  def arriving_ip(protocol, source, payload)
    packet = [0x45, 0]
    NetBytes.push16(packet, 20 + payload.size)
    packet.push(0, 9, 0x40, 0, 64, protocol, 0, 0)
    NetBytes.push32(packet, source)
    NetBytes.push32(packet, US)
    checksum = NetBytes.checksum(NetBytes.sum(packet, 0, 20, 0))
    packet[10] = checksum >> 8
    packet[11] = checksum & 0xFF
    CableCard::MAC + ROUTER_MAC + [8, 0] + packet + payload
  end

  def described(number)
    frame = @capture.after(number - 1)[0]
    PacketDissector.describe(frame)
    frame
  end

  def test_nothing_is_kept_while_nobody_watches
    @net.start(DhcpClient.new(@net))
    @net.poll
    assert_equal 1, @card.sent.size
    assert_equal 0, @capture.count
    assert_empty @capture.after(0)
  end

  def test_frames_are_forgotten_when_the_last_watcher_leaves
    @capture.watch
    @capture.watch
    @capture.record(true, [0] * 14)
    @capture.unwatch
    assert_equal 1, @capture.after(0).size
    @capture.unwatch
    refute_predicate @capture, :recording?
    assert_empty @capture.after(0)
  end

  def test_the_ring_keeps_the_newest
    @capture.watch
    (PacketCapture::KEPT_FRAMES + 10).times { @capture.record(false, [0] * 14) }
    kept = @capture.after(0)
    assert_equal PacketCapture::KEPT_FRAMES, kept.size
    assert_equal 11, kept[0].number
    assert_equal 2, @capture.after(@capture.count - 2).size
    assert_empty @capture.after(@capture.count)
  end

  def test_dhcp_discover
    @capture.watch
    @net.start(DhcpClient.new(@net))
    @net.poll
    frame = described(1)
    assert_predicate frame, :outgoing?
    assert_equal '12.345', frame.time
    assert_equal 'DHCP', frame.protocol
    assert_equal 'Discover: who gives me an address?', frame.summary
    assert_equal '0.0.0.0', PacketDissector.source(frame.bytes)
    assert_equal '255.255.255.255', PacketDissector.destination(frame.bytes)
    detail = PacketDetail.lines(frame).join("\n")
    assert_includes detail, 'Ethernet  52:54:00:12:34:56 → ff:ff:ff:ff:ff:ff (every card)'
    assert_includes detail, 'header checksum'
    assert_includes detail, "client's card 52:54:00:12:34:56"
    refute_includes detail, 'WRONG'
  end

  def test_arp_then_dns
    configure
    @capture.watch
    lookup = @net.start(DnsLookup.new(@net, 'wttr.in'))
    @net.poll
    question = described(1)
    assert_equal 'ARP', question.protocol
    assert_equal 'Who has 10.0.2.3? Tell 10.0.2.15', question.summary

    router_answers_arp(DNS)
    answer = described(2)
    refute_predicate answer, :outgoing?
    assert_equal '10.0.2.3 is at 52:55:0a:00:02:02', answer.summary

    asked = described(3)
    assert_equal 'DNS', asked.protocol
    assert_equal 'Question: the address of wttr.in?', asked.summary
    assert_includes PacketDetail.lines(asked).join("\n"), 'correct'

    @card.arriving << dns_answer(asked.bytes)
    @net.poll
    assert_predicate lookup, :done?
    told = described(4)
    assert_equal 'Answer: wttr.in is 5.9.243.187', told.summary
    detail = PacketDetail.lines(told).join("\n")
    assert_includes detail, 'no checksum'
    assert_includes detail, 'wttr.in: the address 5.9.243.187, good for 300 s'
  end

  # the answer to a captured question: the same message with one address record
  def dns_answer(question_frame)
    question = question_frame[42, question_frame.size - 42]
    message = question.dup
    message[2] = 0x81
    message[3] = 0x80
    message[7] = 1
    message.push(0xC0, 12, 0, 1, 0, 1, 0, 0, 1, 44, 0, 4, 5, 9, 243, 187)
    datagram = [0, 53, question_frame[34], question_frame[35]]
    NetBytes.push16(datagram, 8 + message.size)
    datagram.push(0, 0)
    arriving_ip(17, DNS, datagram + message)
  end

  def test_tcp_and_http
    configure
    @capture.watch
    connection = @net.connect(IPv4.parse('5.9.243.187'), 80)
    router_answers_arp(ROUTER)
    syn = described(3)
    assert_equal 'TCP', syn.protocol
    assert_match(/\A#{connection.local_port} → 80  SYN, seq \d+, window 65535\z/, syn.summary)
    detail = PacketDetail.lines(syn).join("\n")
    assert_includes detail, 'asks to open a connection'
    assert_includes detail, 'option: segments of at most 1460 bytes'
    refute_includes detail, 'WRONG'

    @net.send_tcp(connection, 1, TcpConnection::ACK | TcpConnection::PUSH, [],
                  "GET /Tokyo HTTP/1.1\r\nHost: wttr.in\r\n\r\n".bytes)
    request = described(4)
    assert_equal 'HTTP', request.protocol
    assert_equal "#{connection.local_port} → 80  GET /Tokyo HTTP/1.1", request.summary
    lines = PacketDetail.lines(request)
    assert_includes lines, 'HTTP      GET /Tokyo HTTP/1.1'
    assert_includes lines, '          Host: wttr.in'
    assert_equal 'carries data', lines.find { |line| line.include?('carries') }.strip
  end

  # the start of a client's hello: version, 32 random bytes, no session, one cipher, no compression, the name
  def client_hello(host)
    name = [0, 0, 0, host.size + 5, 0, host.size + 3, 0, 0, host.size] + host.bytes
    body = [3, 3] + ([7] * 32) + [0, 0, 2, 0x13, 0x01, 1, 0, 0, name.size] + name
    [22, 3, 1, 0, body.size + 4, 1, 0, 0, body.size] + body
  end

  def test_tls
    configure
    @capture.watch
    connection = @net.connect(IPv4.parse('5.9.243.187'), 443)
    router_answers_arp(ROUTER)
    push = TcpConnection::ACK | TcpConnection::PUSH
    @net.send_tcp(connection, 1, push, [], client_hello('wttr.in'))
    @net.send_tcp(connection, 2, push, [], [23, 3, 3, 0, 4, 1, 2, 3, 4])
    @net.send_tcp(connection, 3, push, [], client_hello('wttr.in')[0, 60]) # cut in the middle
    hello = described(4)
    assert_equal ['TLS', "#{connection.local_port} → 443  Hello: I would like to speak with wttr.in"],
                 [hello.protocol, hello.summary]
    assert_includes PacketDetail.lines(hello), 'TLS       Hello: I would like to speak with wttr.in'
    assert_equal "#{connection.local_port} → 443  encrypted, 4 bytes", described(5).summary
    assert_equal 'TLS', described(6).protocol
    assert PacketFilter.new('tls').matches?(hello)
    refute PacketFilter.new('http').matches?(hello)
  end

  def test_ping
    configure
    @capture.watch
    @net.send_echo(ROUTER, 7, 3)
    router_answers_arp(ROUTER)
    ping = described(3)
    assert_equal 'ICMP', ping.protocol
    assert_equal 'Ping, sequence 3, 32 bytes', ping.summary
    refute_includes PacketDetail.lines(ping).join("\n"), 'WRONG'
  end

  def test_a_wrong_checksum_is_called_wrong
    configure
    frame = arriving_ip(1, ROUTER, [0, 0, 0x12, 0x34, 0, 7, 0, 3])
    captured = CapturedFrame.new(1, 0, false, frame)
    assert_includes PacketDetail.lines(captured).join("\n"), 'WRONG'
  end

  def test_broken_frames_do_not_break_the_dissector
    full = arriving_ip(6, ROUTER, [0, 80, 0xC0, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0xF0, 0x12, 1, 0, 0, 0, 0, 0])
    (0..full.size).each do |length|
      frame = CapturedFrame.new(length, 0, false, full[0, length])
      PacketDissector.describe(frame)
      refute_empty frame.protocol
      refute_empty PacketDetail.lines(frame)
      assert_equal (length + 15) / 16, PacketDetail.hex_dump(frame.bytes).size
    end
  end

  def test_hex_dump
    lines = PacketDetail.hex_dump((0x41..0x52).to_a)
    assert_equal '0000  41 42 43 44 45 46 47 48  49 4a 4b 4c 4d 4e 4f 50  ABCDEFGHIJKLMNOP', lines[0]
    assert_equal "0010  51 52 #{' ' * 44}QR", lines[1]
  end

  def test_filter
    configure
    @capture.watch
    @net.start(DnsLookup.new(@net, 'wttr.in'))
    @net.poll
    router_answers_arp(DNS)
    arp, _answer, dns = @capture.after(0)
    assert PacketFilter.new('').matches?(arp)
    assert PacketFilter.new('arp').matches?(arp)
    refute PacketFilter.new('arp').matches?(dns)
    assert PacketFilter.new('udp').matches?(dns)
    assert PacketFilter.new('DNS out port 53').matches?(dns)
    refute PacketFilter.new('dns in').matches?(dns)
    assert PacketFilter.new('10.0.2.3').matches?(dns)
    assert PacketFilter.new('10.0.2.3').matches?(arp)
    refute PacketFilter.new('10.0.2.9').matches?(dns)
    refute PacketFilter.new('80').matches?(dns)
    assert_equal 'bogus', PacketFilter.new('dns bogus').problem
    refute PacketFilter.new('dns bogus').matches?(dns)
  end
end
