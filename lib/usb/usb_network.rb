# USB network adapters. This is how RubyOS gets onto a Wi-Fi network: the
# adapter (an ESP32-S3 or a Raspberry Pi Pico W with the right program, or a
# phone that shares its connection) does the radio, the password and the
# encryption, and hands Ethernet frames over USB (docs/WIFI.md).
#
# Three protocols are common, and all are driven here:
#   NCM    several frames in one transfer (lib/usb/usb_ncm.rb): ESP32-S3,
#          Pico W, newer Android phones
#   ECM    a transfer is a frame (UsbEcmCard below): Linux gadgets, the
#          second configuration of Realtek's wired USB cards
#   RNDIS  Microsoft's (lib/usb/usb_rndis.rb): most Android phones
# All have a control interface, with an interrupt endpoint that says when the
# network comes and goes, and a data interface with two bulk endpoints.

# Which interfaces of a device's configuration make up a network adapter.
class UsbNetworkFunction
  # from the best to the last resort
  NCM = 0
  ECM = 1
  RNDIS = 2

  # class, subclass, protocol of RNDIS control interfaces: Android's, the
  # older one of Windows and QEMU, and the newer one of Windows
  RNDIS_INTERFACES = [[0xE0, 1, 3], [2, 2, 0xFF], [0xEF, 4, 1]].freeze

  attr_reader :kind, :control, :data, :configuration

  def initialize(kind, control, data, configuration)
    @kind = kind
    @control = control
    @data = data
    @configuration = configuration
  end

  # the best function among a configuration's interfaces, or nil
  def self.find(interfaces, configuration)
    best = nil
    interfaces.each do |control|
      kind = control.alternate == 0 ? kind_of(control) : -1
      next if kind < 0 || (best && best.kind <= kind)

      data = interfaces.find { |candidate| candidate.number == control.data_interface && candidate.bulk? }
      best = new(kind, control, data, configuration) if data
    end
    best
  end

  # -1: not the control interface of a network adapter
  def self.kind_of(interface)
    codes = [interface.interface_class, interface.subclass, interface.protocol]
    return RNDIS if RNDIS_INTERFACES.include?(codes)
    return -1 if interface.interface_class != UsbInterface::COMMUNICATIONS

    case interface.subclass
    when 0x0D then NCM
    when 0x06 then ECM
    else -1
    end
  end
end

# What the three have in common. A protocol says how it is set up (prepared?),
# how a frame is put into a buffer (pack) and taken out of one (unpack).
class UsbNetworkCard < NetworkCard
  TO_INTERFACE = 0x21 # class requests
  FROM_INTERFACE = 0xA1
  SET_PACKET_FILTER = 0x43
  DIRECTED_AND_BROADCAST = 0x04 | 0x08
  NETWORK_CONNECTION = 0x00 # a notification: the network came or went

  KEPT_FRAMES = 128 # that wait to be received; more are dropped
  # what is known of the network behind the adapter
  UNKNOWN = 0
  LOST = 1
  CONNECTED = 2

  attr_reader :device, :returns

  def self.for(device, function)
    case function.kind
    when UsbNetworkFunction::NCM then UsbNcmCard.new(device, function)
    when UsbNetworkFunction::ECM then UsbEcmCard.new(device, function)
    else UsbRndisCard.new(device, function)
    end
  end

  def initialize(device, function)
    super()
    @device = device
    @control = function.control
    @data = function.data
    @input = UsbBulkIn.new(device, @data.bulk_in, @data.bulk_packet_size)
    @output = UsbBulkOut.new(device, @data.bulk_out, @data.bulk_packet_size)
    @notices = UsbPipe.new(device, @control)
    @product = device.product_name
    @frames = []
    @link = UNKNOWN
    @returns = 0
  end

  def protocol = 'ECM'
  def name = "USB #{@product.empty? ? 'adapter' : @product} (#{protocol})"
  def present? = @device.ready && !@input.given_up? && !@output.given_up?
  def joins_later? = true

  # Sets the adapter up. The data interface gets its endpoints last: that is
  # what tells the adapter to start.
  def started?
    return false unless UsbBulkMemory.available? && @input.allocated? && @output.allocated? && @notices.allocated?

    endpoints = [@input.endpoint, @output.endpoint]
    endpoints << @notices.endpoint if notices?
    return false unless @device.configured?(endpoints, 0, 0) && prepared?
    return false if @data.alternate != 0 && !@device.setting_chosen?(@data.number, @data.alternate)

    frames_accepted?
    @input.ask
    @notices.ask if notices?
    true
  end

  # gives its memory back, after its device was forgotten or did not start
  def release
    @input.release
    @output.release
    @notices.release
  end

  def receive
    Usb.take_events if @frames.empty?
    @frames.empty? ? [] : @frames.shift
  end

  # A frame that finds every buffer under way is dropped, as on a cable;
  # TCP sends it again.
  def transmit(frame)
    return if !present? || frame.size > LONGEST_FRAME

    Usb.take_events # buffers that were sent
    buffer = @output.free_buffer
    @output.transmit(buffer, pack(UsbBulkMemory.send_buffer(buffer), frame)) if buffer >= 0
  end

  def answers?(controller, event)
    @device.ready && controller.pci_device == @device.controller.pci_device && event.slot == @device.slot
  end

  # an event about one of the adapter's endpoints
  def transfer_done(event)
    if event.endpoint == @input.index
      address, length = @input.take(event)
      unpack(address, length) if length > 0
      @input.ask
    elsif event.endpoint == @output.index
      @output.sent(event)
    elsif notices? && event.endpoint == @notices.index
      notice(@notices.take(event))
    end
  end

  private

  def notices? = @control.endpoint != 0

  # before the data interface starts; false if the adapter cannot be used
  def prepared? = address_read?

  # the adapter passes on what is for us and for everybody
  def frames_accepted?
    @device.control_done?(TO_INTERFACE, SET_PACKET_FILTER, DIRECTED_AND_BROADCAST, @control.number, 0)
  end

  # puts a frame into the buffer; returns the length of the transfer
  def pack(address, frame) = store_frame(address, frame)

  # takes the frames out of a transfer
  def unpack(address, length) = keep(address, length)

  def keep(address, length)
    return if length < 14 || length > LONGEST_FRAME || @frames.size >= KEPT_FRAMES

    @frames << frame_at(address, length)
  end

  # The address is a string of twelve hexadecimal digits. It must be used:
  # a Wi-Fi network takes frames only from the address that joined it.
  def address_read?
    text = @device.string(@control.address_string)
    return false unless text.match?(/\A\h{12}\z/)

    @mac = Array.new(6) { |index| text[index * 2, 2].to_i(16) }
    true
  end

  def notice(bytes)
    return if bytes.size < 8 || bytes[0] != FROM_INTERFACE || bytes[1] != NETWORK_CONNECTION

    link_is(bytes[2] == 0 ? LOST : CONNECTED)
  end

  def link_is(link)
    return if link == @link

    Serial.log "net: #{name}: #{link == LOST ? 'the network is gone' : 'connected'}"
    @returns += 1 if @link == LOST
    @link = link
  end
end

class UsbEcmCard < UsbNetworkCard
end
