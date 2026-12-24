# The tap of the packet inspector: while somebody watches, Network hands every
# Ethernet frame that comes in or goes out to RubyOS.net.capture, which keeps
# the newest few hundred. Wire (apps/wire.rb) and the Terminal's tcpdump
# (apps/terminal_capture.rb) are the watchers.
#
# While nobody watches, the tap is one test of a counter per frame: nothing
# is kept and nothing is copied.

# One frame as it was on the cable, and what the inspector found out about it.
class CapturedFrame
  # number: counted from 1 since boot; micros: microseconds since boot;
  # bytes: the frame, from the Ethernet header on
  attr_reader :number, :micros, :bytes
  # filled in by PacketDissector.describe the first time somebody asks
  attr_accessor :protocol, :summary

  def initialize(number, micros, outgoing, bytes)
    @number = number
    @micros = micros
    @outgoing = outgoing
    @bytes = bytes
    @protocol = ''
    @summary = ''
  end

  def outgoing? = @outgoing
  def direction = @outgoing ? 'out' : 'in'

  # "12.345": seconds since boot
  def time = format('%d.%03d', @micros / 1_000_000, (@micros / 1000) % 1000)
end

class PacketCapture
  KEPT_FRAMES = 256

  # how many frames were recorded since boot: the number of the newest
  attr_reader :count

  def initialize
    @frames = []
    @watchers = 0
    @count = 0
  end

  def recording? = @watchers > 0

  # A watcher says when it starts and when it stops; frames are kept only in between.
  def watch
    @watchers += 1
  end

  def unwatch
    @watchers -= 1 if @watchers > 0
    @frames = [] unless recording?
  end

  # Network calls this, and only while recording?. The Array is not copied:
  # the card driver makes a new one for every frame and so does Network#send_frame.
  def record(outgoing, bytes)
    @count += 1
    @frames.shift if @frames.size >= KEPT_FRAMES
    @frames << CapturedFrame.new(@count, PreciseTime.micros, outgoing, bytes)
  end

  # the kept frames with a number above this one, oldest first
  def after(number)
    return [] if @frames.empty?

    index = [number + 1 - @frames[0].number, 0].max
    index < @frames.size ? @frames[index, @frames.size - index] : []
  end

  # forgets the kept frames (the numbers go on)
  def clear
    @frames = []
  end
end

# What the user asked to see: words that must all fit a frame.
#   arp ip icmp udp tcp dhcp dns ntp http tls   the protocol (tcp includes http, udp includes dns...)
#   port 80, or just 80                     a UDP or TCP port, on either side
#   10.0.2.2                                an address, on either side
#   in, out                                 the direction
class PacketFilter
  PROTOCOLS = %w[arp ip icmp udp tcp dhcp dns ntp http tls].freeze
  UDP_FAMILY = %w[UDP DHCP DNS NTP].freeze
  TCP_FAMILY = %w[TCP HTTP TLS].freeze
  FILLER = %w[port host and].freeze
  WORDS = 'arp ip icmp udp tcp dhcp dns ntp http tls, in, out, a port, an address'.freeze
  ANY = 0
  INCOMING = 1
  OUTGOING = 2

  # the word that was not understood, or ''
  attr_reader :problem

  def initialize(text)
    @protocols = []
    @port = -1
    @address = -1
    @direction = ANY
    @problem = ''
    text.downcase.split.each { |word| take(word) }
  end

  def matches?(frame)
    return false unless @problem.empty?
    return false if @direction != ANY && frame.outgoing? != (@direction == OUTGOING)

    bytes = frame.bytes
    PacketDissector.describe(frame)
    return false unless @protocols.all? { |name| protocol_fits?(name, frame.protocol, bytes) }
    return false if @port >= 0 && !PacketDissector.port?(bytes, @port)

    @address < 0 || PacketDissector.address?(bytes, @address)
  end

  private

  def take(word)
    if PROTOCOLS.include?(word) then @protocols << word
    elsif word == 'in' then @direction = INCOMING
    elsif word == 'out' then @direction = OUTGOING
    elsif FILLER.include?(word) then nil
    elsif word.match?(/\A[0-9]+\z/) && word.to_i <= 65_535 then @port = word.to_i
    elsif IPv4.parse(word) >= 0 then @address = IPv4.parse(word)
    else @problem = word
    end
  end

  def protocol_fits?(name, protocol, bytes)
    case name
    when 'ip' then PacketDissector.ip?(bytes)
    when 'udp' then UDP_FAMILY.include?(protocol)
    when 'tcp' then TCP_FAMILY.include?(protocol)
    else protocol.downcase == name
    end
  end
end

# one color per protocol, the same in Wire's list and in tcpdump's lines
module ProtocolColor
  def self.of(protocol)
    case protocol
    when 'ARP' then Theme::YELLOW
    when 'DHCP' then Theme::ORANGE
    when 'DNS' then Theme::BLUE
    when 'ICMP' then Theme::GREEN
    when 'HTTP', 'TLS' then Theme::ACCENT2
    when 'TCP', 'UDP', 'NTP' then Theme::TEXT
    else Theme::DIM
    end
  end
end
