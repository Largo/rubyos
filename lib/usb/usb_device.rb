# One USB device on an xHCI controller: its slot, its contexts, its control
# endpoint, and what its descriptors say.
#
# A device context is a slot context (where the device is, how fast it is)
# followed by one context per endpoint. The driver never writes it: it fills
# an input context of the same shape and hands that over with a command.
class UsbDevice
  FULL_SPEED = 1
  LOW_SPEED = 2
  HIGH_SPEED = 3
  SUPER_SPEED = 4

  # requests
  GET_DESCRIPTOR = 6
  SET_CONFIGURATION = 9
  SET_INTERFACE = 11
  CLEAR_FEATURE = 1
  ENDPOINT_HALT = 0
  DEVICE_DESCRIPTOR = 1
  CONFIGURATION_DESCRIPTOR = 2
  STRING_DESCRIPTOR = 3
  INTERFACE_DESCRIPTOR = 4
  ENDPOINT_DESCRIPTOR = 5
  CLASS_DESCRIPTOR = 0x24 # what a communications interface says about itself
  UNION = 6 # subtypes: which interface carries the data
  ETHERNET = 15 # which string is the card's address
  HUB_CLASS = 9
  MOST_CONFIGURATIONS = 4

  # endpoint types in an endpoint context
  BULK_OUT_TYPE = 2
  CONTROL_TYPE = 4
  BULK_IN_TYPE = 6
  INTERRUPT_IN_TYPE = 7
  ERRORS_ALLOWED = 3

  attr_reader :controller, :slot, :speed, :root_port, :route, :depth, :tt_slot, :tt_port,
              :device_class, :interfaces, :ready

  # Where the device is: the root port it hangs from, the route through
  # hubs (four bits a hub, the first hub lowest), and the high-speed hub
  # whose transaction translator talks to it at low or full speed.
  def initialize(controller, root_port, route, depth, speed, tt_slot, tt_port)
    @controller = controller
    @root_port = root_port
    @route = route
    @depth = depth
    @speed = speed
    @tt_slot = tt_slot
    @tt_port = tt_port
    @slot = 0
    @device_class = 0
    @configuration = 0
    @configuration_count = 1
    @name_string = 0
    @interfaces = []
    @ready = false
    @input = 0
    @output = 0
    @control_ring = TrbRing.new
  end

  def hub? = @device_class == HUB_CLASS
  def description = @depth > 0 ? format('port %d route %x', @root_port, @route) : "port #{@root_port}"

  # gives the device an address and reads what it is; @ready says if that worked
  def set_up
    return unless @control_ring.allocated?

    @slot = @controller.enable_slot
    return if @slot == 0

    @input = UsbMemory.page
    @output = UsbMemory.page
    return if @input == 0 || @output == 0 || !addressed_now?

    pause = HW.hw_ticks + 2 # some devices need a moment after taking their address
    nil while HW.hw_ticks < pause
    @ready = device_descriptor_read? && configuration_read?(0)
  end

  # gives the slot and the memory back (the device went away)
  def forget
    @controller.disable_slot(@slot) if @slot != 0
    @slot = 0
    @ready = false
    UsbMemory.give_back(@input)
    UsbMemory.give_back(@output)
    @input = 0
    @output = 0
    @control_ring.release
  end

  # a control transfer; the data is in the controller's buffer
  def control_done?(request_type, request, value, index, length)
    @controller.control_done?(@slot, @control_ring, request_type, request, value, index, length)
  end

  # a control transfer that carries bytes to the device
  def control_sent?(request_type, request, value, index, bytes)
    bytes.each_with_index { |byte, offset| HW.hw_poke8(@controller.buffer + offset, byte) }
    control_done?(request_type, request, value, index, bytes.size)
  end

  # picks one of the settings an interface can work in
  def setting_chosen?(interface, alternate) = control_done?(0x01, SET_INTERFACE, alternate, interface, 0)

  # The controller stops an endpoint after an error. It goes on from the
  # ring's next free TRB, and the device forgets its side of the error.
  def restart_bulk(index, address, ring)
    @controller.restart_endpoint(@slot, index, ring)
    control_done?(0x02, CLEAR_FEATURE, ENDPOINT_HALT, address, 0)
    nil
  end

  # The device's network function, or nil. A device may offer several
  # configurations (Realtek's USB cards: their own protocol first, the
  # standard one second), so all are read; the one with the best function is
  # used from here on, or the first if none has any.
  def network_function
    first_interfaces = @interfaces
    first_configuration = @configuration
    best = UsbNetworkFunction.find(@interfaces, @configuration)
    (1...@configuration_count).each do |index|
      break unless configuration_read?(index)

      other = UsbNetworkFunction.find(@interfaces, @configuration)
      best = other if other && (best.nil? || other.kind < best.kind)
    end
    @interfaces = first_interfaces
    @configuration = best ? best.configuration : first_configuration
    best
  end

  # what the device calls itself, or ''
  def product_name = string(@name_string)

  # A string of the device's, or '' if it has none by that number. Strings
  # are UTF-16; what is not ASCII becomes '?'.
  def string(number)
    return '' if number == 0 || !descriptor_read?(STRING_DESCRIPTOR, 0, 0, 4)

    language = word(2)
    return '' unless descriptor_read?(STRING_DESCRIPTOR, number, language, 255)

    text = ''.dup
    offset = 2
    while offset + 1 < byte(0)
      code = word(offset)
      text << (code >= 0x20 && code < 0x7F ? code.chr : '?')
      offset += 2
    end
    text
  end

  def byte(offset) = HW.hw_peek8(@controller.buffer + offset)
  def word(offset) = HW.hw_peek16(@controller.buffer + offset)

  # Configures the device with these endpoints, each [context index, packet
  # size, the descriptor's interval, ring, endpoint type]. A hub passes its
  # port count and its think time.
  def configured?(endpoints, hub_ports, think_time)
    last = 1
    add = 1 # the slot context
    endpoints.each do |index, packet_size, interval, ring, type|
      if type == INTERRUPT_IN_TYPE
        write_interrupt_endpoint(index, packet_size, interval, ring)
      else
        write_bulk_endpoint(index, packet_size, ring, type)
      end
      add |= 1 << index
      last = index if index > last
    end
    clear_control_context
    HW.hw_poke32(@input + 4, add)
    write_slot_context(last, hub_ports, think_time)
    @controller.endpoints_configured?(@slot, @input) &&
      control_done?(0x00, SET_CONFIGURATION, @configuration, 0, 0)
  end

  private

  def context(index) = @input + (@controller.context_bytes * (index + 1))

  def clear_control_context
    HW.hw_poke32(@input, 0)
    HW.hw_poke32(@input + 4, 0)
  end

  def write_slot_context(last_endpoint, hub_ports, think_time)
    slot = context(0)
    hub_bit = hub_ports > 0 ? 1 << 26 : 0
    HW.hw_poke32(slot, @route | (@speed << 20) | hub_bit | (last_endpoint << 27))
    HW.hw_poke32(slot + 4, (@root_port << 16) | (hub_ports << 24))
    HW.hw_poke32(slot + 8, @tt_slot | (@tt_port << 8) | (think_time << 16))
    HW.hw_poke32(slot + 12, 0)
  end

  def write_control_endpoint(packet_size)
    endpoint = context(1)
    HW.hw_poke32(endpoint, 0)
    HW.hw_poke32(endpoint + 4, (ERRORS_ALLOWED << 1) | (CONTROL_TYPE << 3) | (packet_size << 16))
    HW.hw_poke64(endpoint + 8, @control_ring.dequeue_pointer)
    HW.hw_poke32(endpoint + 16, 8) # the average TRB: a setup packet
  end

  def write_interrupt_endpoint(index, packet_size, interval, ring)
    endpoint = context(index)
    HW.hw_poke32(endpoint, xhci_interval(interval) << 16)
    HW.hw_poke32(endpoint + 4, (ERRORS_ALLOWED << 1) | (INTERRUPT_IN_TYPE << 3) | (packet_size << 16))
    HW.hw_poke64(endpoint + 8, ring.dequeue_pointer)
    HW.hw_poke32(endpoint + 16, packet_size | (packet_size << 16))
  end

  def write_bulk_endpoint(index, packet_size, ring, type)
    endpoint = context(index)
    HW.hw_poke32(endpoint, 0)
    HW.hw_poke32(endpoint + 4, (ERRORS_ALLOWED << 1) | (type << 3) | (packet_size << 16))
    HW.hw_poke64(endpoint + 8, ring.dequeue_pointer)
    HW.hw_poke32(endpoint + 16, 1024) # the average TRB, roughly
  end

  # The controller counts intervals as 2^n * 125 microseconds. Low- and
  # full-speed devices give theirs in milliseconds, faster ones as n + 1.
  def xhci_interval(interval)
    return (interval - 1).clamp(0, 15) if @speed == HIGH_SPEED || @speed == SUPER_SPEED

    exponent = 3
    exponent += 1 while exponent < 10 && (1 << (exponent + 1)) <= interval * 8
    exponent
  end

  # before the device descriptor is read: what the speed allows for sure
  def first_packet_size
    case @speed
    when LOW_SPEED then 8
    when SUPER_SPEED then 512
    else 64
    end
  end

  def addressed_now?
    clear_control_context
    HW.hw_poke32(@input + 4, 0b11) # the slot and the control endpoint
    write_slot_context(1, 0, 0)
    write_control_endpoint(first_packet_size)
    @controller.addressed?(@slot, @output, @input)
  end

  # The first 8 bytes hold the control endpoint's packet size; with that
  # known, the whole descriptor.
  def device_descriptor_read?
    return false unless descriptor_read?(DEVICE_DESCRIPTOR, 0, 0, 8)

    packet_size = @speed == SUPER_SPEED ? 1 << byte(7) : byte(7)
    return false unless packet_size == first_packet_size || packet_size_updated?(packet_size)
    return false unless descriptor_read?(DEVICE_DESCRIPTOR, 0, 0, 18)

    @device_class = byte(4)
    @name_string = byte(15)
    @configuration_count = byte(17).clamp(1, MOST_CONFIGURATIONS)
    true
  end

  def packet_size_updated?(packet_size)
    clear_control_context
    HW.hw_poke32(@input + 4, 0b10) # the control endpoint
    write_control_endpoint(packet_size)
    @controller.context_evaluated?(@slot, @input)
  end

  def descriptor_read?(type, number, language, length)
    control_done?(0x80, GET_DESCRIPTOR, (type << 8) | number, language, length)
  end

  # The configuration of that number (from 0), with its interfaces and their endpoints, which
  # follow it in one block.
  def configuration_read?(number)
    return false unless descriptor_read?(CONFIGURATION_DESCRIPTOR, number, 0, 9)

    total = word(2).clamp(9, 4096)
    return false unless descriptor_read?(CONFIGURATION_DESCRIPTOR, number, 0, total)

    @configuration = byte(5)
    read_interfaces(total)
    true
  end

  def read_interfaces(total)
    @interfaces = []
    offset = 0
    while offset + 2 <= total
      length = byte(offset)
      break if length < 2

      case byte(offset + 1)
      when INTERFACE_DESCRIPTOR then add_interface(offset)
      when ENDPOINT_DESCRIPTOR
        add_endpoint(offset) unless @interfaces.empty?
      when CLASS_DESCRIPTOR
        add_class_descriptor(offset) unless @interfaces.empty?
      end
      offset += length
    end
  end

  # An alternate setting of an interface is kept as an interface of its own,
  # with the endpoints that follow it. Only network adapters use one.
  def add_interface(offset)
    @interfaces << UsbInterface.new(byte(offset + 2), byte(offset + 3), byte(offset + 5), byte(offset + 6),
                                    byte(offset + 7))
  end

  def add_class_descriptor(offset)
    interface = @interfaces.last
    return if interface.interface_class != UsbInterface::COMMUNICATIONS

    case byte(offset + 2)
    when UNION then interface.data_interface = byte(offset + 4)
    when ETHERNET then interface.address_string = byte(offset + 3)
    end
  end

  def add_endpoint(offset)
    address = byte(offset + 2)
    packet_size = word(offset + 4) & 0x7FF
    case byte(offset + 3) & 3
    when 2 then @interfaces.last.take_bulk_endpoint(address, packet_size)
    when 3 then @interfaces.last.take_endpoint(address, packet_size, byte(offset + 6))
    end
  end
end

# An interface of a device's configuration, with its first interrupt IN
# endpoint (the one keyboards, mice and hubs report through) and its bulk
# endpoints (the ones network adapters send frames through).
class UsbInterface
  COMMUNICATIONS = 2
  HID = 3
  BOOT = 1
  KEYBOARD = 1
  MOUSE = 2

  attr_reader :number, :alternate, :interface_class, :subclass, :protocol,
              :endpoint, :packet_size, :interval, :bulk_in, :bulk_out, :bulk_packet_size
  # of a network function: the interface with the bulk endpoints, and the
  # number of the string that holds the card's address
  attr_accessor :data_interface, :address_string

  def initialize(number, alternate, interface_class, subclass, protocol)
    @number = number
    @alternate = alternate
    @interface_class = interface_class
    @subclass = subclass
    @protocol = protocol
    @endpoint = 0
    @packet_size = 0
    @interval = 0
    @bulk_in = 0
    @bulk_out = 0
    @bulk_packet_size = 0
    @data_interface = number + 1
    @address_string = 0
  end

  def boot_keyboard? = boot_hid? && @protocol == KEYBOARD
  def boot_mouse? = boot_hid? && @protocol == MOUSE
  def boot_hid? = @alternate == 0 && @interface_class == HID && @subclass == BOOT && @endpoint != 0
  def bulk? = @bulk_in != 0 && @bulk_out != 0

  # the endpoint's context index: twice its number, plus one going in
  def endpoint_index = ((@endpoint & 0x0F) * 2) + 1

  def take_endpoint(address, packet_size, interval)
    return if @endpoint != 0 || address & 0x80 == 0

    @endpoint = address
    @packet_size = packet_size
    @interval = interval
  end

  # the first of each direction
  def take_bulk_endpoint(address, packet_size)
    @bulk_packet_size = packet_size
    if address & 0x80 != 0
      @bulk_in = address if @bulk_in == 0
    elsif @bulk_out == 0
      @bulk_out = address
    end
  end
end
