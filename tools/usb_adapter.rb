# A pretend USB network adapter for QEMU, to test lib/usb/usb_network.rb
# without hardware. QEMU's own usb-net speaks ECM and RNDIS, but nothing in
# QEMU speaks NCM, the protocol of the Wi-Fi sticks made from an ESP32-S3 or a
# Pico W, and none can lose its network.
#
#   ruby tools/usb_adapter.rb ncm|ecm|rndis USB_SOCKET ETHERNET_PORT [SECONDS]
#
# It is a client of two QEMU sockets: a usb-redir device's (the usbredir
# protocol: USB transfers as messages) and a socket netdev's (frames, each
# after its length). tools/wifi-check-qemu.sh has QEMU's side. It joins its
# network SECONDS after the start (0: at once); the signal USR1 makes it lose
# the network, or join it again. When it ends, the device is unplugged.
#
# As an NCM adapter it is as strict as TinyUSB, the library in those sticks:
# blocks of at most 3200 bytes, 16-bit form, offsets at multiples of four.
require 'socket'

# The usbredir protocol, as far as an adapter needs it.
class UsbRedirection
  HELLO = 0
  CONNECT = 1
  RESET = 3
  INTERFACES = 4
  ENDPOINTS = 5
  SET_CONFIGURATION = 6
  CONFIGURATION_STATUS = 8
  SET_ALTERNATE = 9
  ALTERNATE_STATUS = 11
  START_INTERRUPT = 15
  STOP_INTERRUPT = 16
  INTERRUPT_STATUS = 17
  CANCEL = 21
  CONTROL = 100
  BULK = 101
  INTERRUPT = 103

  # device versions, packet sizes, 64-bit ids, 32-bit lengths
  CAPABILITIES = (1 << 1) | (1 << 4) | (1 << 5) | (1 << 6)

  def initialize(path)
    @socket = UNIXSocket.new(path)
    write(HELLO, 0, ['rubyos pretend adapter', CAPABILITIES].pack('a64V'), 'V3')
    type, _, body = read('V3', 12)
    raise 'no usbredir hello' unless type == HELLO
    raise 'QEMU lacks a capability' unless body[64, 4].unpack1('V') & CAPABILITIES == CAPABILITIES
  end

  attr_reader :socket

  def send(type, id, body) = write(type, id, body, 'VVQ<')
  def receive = read('VVQ<', 16)

  private

  def write(type, id, body, header) = @socket.write([type, body.bytesize, id].pack(header) + body)

  # [type, id, body]
  def read(header, bytes)
    type, length, id = read_bytes(bytes).unpack(header)
    [type, id, read_bytes(length)]
  end

  def read_bytes(count)
    return ''.b if count == 0

    data = @socket.read(count)
    exit if data.nil? || data.bytesize < count # QEMU has ended
    data
  end
end

# What is the same for every protocol: descriptors, bulk transfers, notices.
class PretendAdapter
  MAC = [0x52, 0x54, 0x00, 0x57, 0x4C, 0x4E].freeze
  PACKET = 64 # full speed
  BULK_IN = 0x82
  BULK_OUT = 0x02
  NOTICES = 0x81
  STRINGS = ['', 'RubyOS', 'Pretend Wi-Fi stick', MAC.pack('C*').unpack1('H*').upcase].freeze

  def initialize
    @started = false # the data interface runs
    @out = ''.b
  end

  # the control interface's class codes and class descriptors, the data
  # interface's alternate settings
  def codes = [2, 6, 0]
  def class_descriptors = [5, 0x24, 6, 0, 1, 13, 0x24, 15, 3, 0, 0, 0, 0, 0xEA, 5, 0, 0, 0]
  def alternates? = true

  def interface(number, alternate, endpoints, codes) = [9, 4, number, alternate, endpoints, *codes, 0]
  def endpoint(address, type, interval) = [7, 5, address, type, PACKET, 0, interval]

  def configuration
    data = [*endpoint(BULK_IN, 2, 0), *endpoint(BULK_OUT, 2, 0)]
    body = [*interface(0, 0, 1, codes), *class_descriptors, *endpoint(NOTICES, 3, 16)]
    body += interface(1, 0, 0, [0x0A, 0, data_protocol]) if alternates?
    body += interface(1, alternates? ? 1 : 0, 2, [0x0A, 0, data_protocol]) + data
    [9, 2, (9 + body.size) & 0xFF, (9 + body.size) >> 8, 2, 1, 0, 0x80, 50, *body].pack('C*')
  end

  def data_protocol = 0

  def device
    [18, 1, 0, 2, 0xEF, 2, 1, PACKET, 0x34, 0x12, 0x78, 0x56, 0, 1, 1, 2, 0, 1].pack('C*')
  end

  def descriptor(type, number)
    case type
    when 1 then device
    when 2 then configuration
    when 3
      text = number == 0 ? [0x0409].pack('v') : STRINGS.fetch(number, '').encode('UTF-16LE').b
      [text.bytesize + 2, 3].pack('CC') + text
    end
  end

  # the answer to a control transfer: bytes, or nil for a stall
  def control(request_type, request, value, data)
    return descriptor(value >> 8, value & 0xFF) if request_type == 0x80 && request == 6
    return ''.b if request_type == 0x02 && request == 1 # clear a halt

    class_request(request, value, data) if request_type & 0x60 == 0x20
  end

  def class_request(request, _value, _data) = request == 0x43 ? ''.b : nil

  def data_interface_set(alternate)
    @started = alternate == 1
    @out = ''.b
  end

  def started? = @started

  # frames from what the computer sent, once a transfer is complete
  def sent(data)
    @out << data
    return [] if data.bytesize > 0 && data.bytesize % PACKET == 0

    transfer = @out
    @out = ''.b
    raise "a transfer of #{transfer.bytesize} bytes before the data interface was started" unless started?

    transfer.empty? ? [] : unpack(transfer)
  end

  def unpack(transfer) = [transfer]

  # takes frames from the list for one transfer
  def pack(frames) = frames.shift

  # what the interrupt endpoint says when the network comes or goes
  def notice(connected) = [0xA1, 0, connected ? 1 : 0, 0, 0, 0, 0, 0].pack('C*')
end

class PretendNcm < PretendAdapter
  LARGEST = 3200

  def initialize
    super
    @sequence = 0
    @next_sequence = 0
  end

  def codes = [2, 0x0D, 0]
  def class_descriptors = super + [6, 0x24, 0x1A, 0, 1, 0]
  def data_protocol = 1

  def class_request(request, value, data)
    return super unless request == 0x80

    # length, formats, largest in, divisor, remainder, alignment, reserved, the same for out, frames in a block
    [28, 1, LARGEST, 4, 0, 4, 0, LARGEST, 4, 0, 4, 6].pack('vvVvvvvVvvvv')
  end

  def data_interface_set(alternate)
    super
    @next_sequence = 0
  end

  def unpack(block)
    signature, header, sequence, length, table = block.unpack('a4v4')
    check(signature == 'NCMH' && header == 12, 'the header')
    check(sequence == @next_sequence, "sequence #{sequence}, not #{@next_sequence}")
    check(length == block.bytesize && length <= LARGEST, "length #{length} of #{block.bytesize}")
    check(table % 4 == 0 && table >= 12, "the table is at #{table}")
    @next_sequence = (sequence + 1) & 0xFFFF
    signature, length, following = block[table, 8].unpack('a4v2')
    check(signature == 'NCM0' && length >= 16 && length % 4 == 0 && following == 0, 'the table')
    entries = block[table + 8, length - 8].unpack('v*').each_slice(2).to_a
    check(entries.last == [0, 0], 'the end of the table')
    entries[0...-1].map { |start, size| frame_in(block, start, size) }
  end

  def frame_in(block, start, size)
    check(start % 4 == 0 && start + size <= block.bytesize && size.between?(14, 1514), "a frame of #{size} at #{start}")
    block[start, size]
  end

  def check(good, what)
    raise "bad NCM block: #{what}" unless good
  end

  # up to six frames, with the table after them
  def pack(frames)
    body = ''.b
    entries = []
    while !frames.empty? && entries.size < 6 && 12 + body.bytesize + frames.first.bytesize + 48 <= LARGEST
      frame = frames.shift
      entries << [12 + body.bytesize, frame.bytesize]
      body << frame << ("\0" * (-frame.bytesize % 4))
    end
    entries << [0, 0]
    table = ['NCM0', 8 + (entries.size * 4), 0, *entries.flatten].pack('a4v*')
    block = ['NCMH', 12, @sequence, 12 + body.bytesize + table.bytesize, 12 + body.bytesize].pack('a4v4') + body + table
    @sequence = (@sequence + 1) & 0xFFFF
    block
  end
end

class PretendRndis < PretendAdapter
  def initialize
    super
    @answers = []
  end

  def codes = [0xE0, 1, 3]
  def class_descriptors = []
  def alternates? = false

  def class_request(request, _value, data)
    return @answers.shift || ''.b if request == 1
    return if request != 0

    type, _, number, *words = data.unpack('V*')
    @answers << answer(type, number, words)
    ''.b
  end

  def answer(type, number, words)
    case type
    when 2 then [0x80000002, 52, number, 0, 1, 0, 1, 0, 1, 1580, 0, 0, 0].pack('V*')
    when 4 then [0x80000004, 30, number, 0, 6, 16].pack('V*') + MAC.pack('C*')
    when 5
      @started = words[0] == 0x0001010E && words[4] != 0
      [0x80000005, 16, number, 0].pack('V*')
    end
  end

  def unpack(transfer)
    type, length, offset, size = transfer.unpack('V4')
    raise 'bad RNDIS packet' unless type == 1 && length == transfer.bytesize && offset + 8 + size <= length

    [transfer[offset + 8, size]]
  end

  # two at a time, as phones do
  def pack(frames)
    frames.shift(2).map { |frame| [1, 44 + frame.bytesize, 36, frame.bytesize, *([0] * 7)].pack('V*') + frame }.join
  end

  # a status message waits
  def notice(connected)
    @answers << [7, 20, connected ? 0x4001000B : 0x4001000C, 0, 0].pack('V*')
    [1, 0, 0, 0, 0, 0, 0, 0].pack('C*')
  end
end

# Between the two sockets: transfers on one side, frames on the other.
class AdapterServer
  STALL = 4

  def initialize(adapter, usb_path, ethernet_port, join_after)
    @adapter = adapter
    @usb = UsbRedirection.new(usb_path)
    @ethernet = TCPSocket.new('127.0.0.1', ethernet_port)
    @wanted = [] # bulk IN transfers QEMU waits for
    @frames = [] # that wait for one
    @listening = false # to notices
    @joined = join_after == 0
    @join_at = Time.now + join_after
    @toggle = false
    trap('USR1') { @toggle = true }
    plug_in
  end

  def run
    loop do
      ready, = IO.select([@usb.socket, @ethernet], nil, nil, 0.1)
      change_network if @toggle || (@join_at && Time.now >= @join_at && !@joined)
      ready&.each { |socket| socket == @ethernet ? take_frame : handle(*@usb.receive) }
      hand_out
    end
  end

  private

  def change_network
    @toggle = false
    @join_at = nil
    @joined = !@joined
    puts "adapter: #{@joined ? 'joined' : 'lost'} the network"
    tell_network
  end

  def tell_network
    return unless @listening

    notice = @adapter.notice(@joined)
    @usb.send(UsbRedirection::INTERRUPT, 0, [PretendAdapter::NOTICES, 0, notice.bytesize].pack('CCv') + notice)
  end

  def plug_in
    describe
    @usb.send(UsbRedirection::CONNECT, 0, [1, 0xEF, 2, 1, 0x1234, 0x5678, 0x100].pack('C4v3')) # full speed
  end

  def describe
    types = [255] * 32
    intervals = [0] * 32
    sizes = [0] * 32
    { 0 => 0, 16 => 0, 2 => 2, 18 => 2, 17 => 3 }.each do |index, type|
      types[index] = type
      sizes[index] = PretendAdapter::PACKET
    end
    intervals[17] = 16
    owners = [0] * 32
    owners[2] = owners[18] = 1
    @usb.send(UsbRedirection::ENDPOINTS, 0, (types + intervals + owners).pack('C*') + sizes.pack('v*'))
    classes = [@adapter.codes, [0x0A, 0, @adapter.data_protocol]].transpose.map { |codes| codes + ([0] * 30) }
    @usb.send(UsbRedirection::INTERFACES, 0, [2, 0, 1, *([0] * 30), *classes.flatten].pack('VC*'))
  end

  def handle(type, id, body)
    case type
    when UsbRedirection::CONTROL then control(id, body)
    when UsbRedirection::BULK then bulk(id, body)
    when UsbRedirection::SET_CONFIGURATION
      @usb.send(UsbRedirection::CONFIGURATION_STATUS, id, [0, body.ord].pack('CC'))
    when UsbRedirection::SET_ALTERNATE
      interface, alternate = body.unpack('CC')
      @adapter.data_interface_set(alternate) if interface == 1
      @usb.send(UsbRedirection::ALTERNATE_STATUS, id, [0, interface, alternate].pack('C3'))
    when UsbRedirection::START_INTERRUPT, UsbRedirection::STOP_INTERRUPT
      @listening = type == UsbRedirection::START_INTERRUPT
      @usb.send(UsbRedirection::INTERRUPT_STATUS, id, [0, body.ord].pack('CC'))
      tell_network
    when UsbRedirection::CANCEL then cancel(id)
    when UsbRedirection::RESET then @wanted.clear
    end
  end

  def control(id, body)
    endpoint, request, request_type, _, value, index, length = body.unpack('C4v3')
    answer = @adapter.control(request_type, request, value, body[10..])
    data = endpoint & 0x80 == 0 || answer.nil? ? ''.b : answer[0, length]
    carried = endpoint & 0x80 == 0 && answer ? length : data.bytesize
    header = [endpoint, request, request_type, answer ? 0 : STALL, value, index, carried]
    @usb.send(UsbRedirection::CONTROL, id, header.pack('C4v3') + data)
  end

  def bulk(id, body)
    endpoint, _, low, _, high = body.unpack('CCvVv')
    length = low | (high << 16)
    return @wanted << [id, length] if endpoint == PretendAdapter::BULK_IN

    @adapter.sent(body[10..]).each { |frame| @ethernet.write([frame.bytesize].pack('N') + frame) if @joined }
    bulk_done(id, endpoint, 0, length, '')
  end

  def bulk_done(id, endpoint, status, length, data)
    @usb.send(UsbRedirection::BULK, id, [endpoint, status, length & 0xFFFF, 0, length >> 16].pack('CCvVv') + data)
  end

  def cancel(id)
    bulk_done(id, PretendAdapter::BULK_IN, 1, 0, '') if @wanted.reject! { |wanted, _| wanted == id }
  end

  def take_frame
    header = @ethernet.read(4)
    exit if header.nil?

    frame = @ethernet.read(header.unpack1('N'))
    @frames << frame if @joined && @adapter.started?
  end

  def hand_out
    until @frames.empty? || @wanted.empty?
      id, room = @wanted.shift
      transfer = @adapter.pack(@frames)
      raise 'the transfer asked for is too small' if transfer.bytesize > room

      bulk_done(id, PretendAdapter::BULK_IN, 0, transfer.bytesize, transfer)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  adapters = { 'ncm' => PretendNcm, 'ecm' => PretendAdapter, 'rndis' => PretendRndis }
  abort 'usage: usb_adapter.rb ncm|ecm|rndis USB_SOCKET ETHERNET_PORT [SECONDS]' unless adapters.key?(ARGV[0])
  AdapterServer.new(adapters[ARGV[0]].new, ARGV[1], Integer(ARGV[2]), Float(ARGV[3] || 0)).run
end
