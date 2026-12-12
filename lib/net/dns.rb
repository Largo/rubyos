# Looks up the address of a name (DNS): one question to the DNS server over
# UDP, and the first address in its answer. A name that is an address
# already ("10.0.2.2") needs no question, and neither does a name that was
# looked up before.
class DnsLookup < NetOperation
  SERVER_PORT = 53
  RECURSION_WANTED = 0x0100
  ERROR_BITS = 0x000F
  NO_SUCH_NAME = 3
  ADDRESS_RECORD = 1
  INTERNET = 1
  HEADER_BYTES = 12
  POINTER = 0xC0 # a name that goes on elsewhere in the message
  RETRY_TICKS = 200
  TRIES = 3

  # the address, once done? and not failed?
  attr_reader :address

  def initialize(network, name)
    super(network)
    @name = name
    @address = IPv4.parse(name)
    @address = network.names[name] if @address < 0 && network.names.key?(name)
    @socket = network.open_udp(network.next_port)
    @identifier = HW.hw_ticks & 0xFFFF
    @sent_at = 0
    @tries = 0
    return unless @address >= 0

    say "#{name} has the address #{IPv4.text(@address)}"
    stop
  end

  def step
    return if done?
    return stop_with('the network has no address yet') unless @network.up?

    handle(@socket.take.payload) while @socket.waiting? && !done?
    return if done? || (@tries > 0 && HW.hw_ticks - @sent_at < RETRY_TICKS)
    return stop_with("the DNS server did not answer about #{@name}") if @tries >= TRIES

    @tries += 1
    @sent_at = HW.hw_ticks
    @socket.send_to(@network.dns_server, SERVER_PORT, question)
  end

  def cancel
    @socket.close
    super
  end

  private

  def stop
    @socket.close
    finish
  end

  def stop_with(reason)
    @socket.close
    give_up(reason)
  end

  def question
    message = []
    NetBytes.push16(message, @identifier)
    NetBytes.push16(message, RECURSION_WANTED)
    NetBytes.push16(message, 1) # one question
    NetBytes.push_zeros(message, 6)
    @name.split('.').each do |label|
      message << label.bytesize
      NetBytes.push_text(message, label)
    end
    message << 0
    NetBytes.push16(message, ADDRESS_RECORD)
    NetBytes.push16(message, INTERNET)
    message
  end

  def handle(message)
    return if message.size < HEADER_BYTES || NetBytes.u16(message, 0) != @identifier

    error = NetBytes.u16(message, 2) & ERROR_BITS
    return stop_with("there is no #{@name}") if error == NO_SUCH_NAME
    return stop_with("the DNS server refused (error #{error})") if error != 0

    at = HEADER_BYTES
    NetBytes.u16(message, 4).times { at = after_name(message, at) + 4 }
    found = first_address(message, at, NetBytes.u16(message, 6))
    return stop_with("#{@name} has no IPv4 address") if found < 0

    @address = found
    @network.names[@name] = found
    say "#{@name} has the address #{IPv4.text(found)}"
    stop
  end

  # where the name that starts at `at` ends
  def after_name(message, offset)
    while offset < message.size
      length = message[offset]
      return offset + 2 if length & POINTER == POINTER
      return offset + 1 if length == 0

      offset += 1 + length
    end
    offset
  end

  # each answer: a name, its kind, class, lifetime, and the data with its length
  def first_address(message, offset, answers)
    answers.times do
      offset = after_name(message, offset)
      break if offset + 10 > message.size

      length = NetBytes.u16(message, offset + 8)
      is_address = NetBytes.u16(message, offset) == ADDRESS_RECORD && length == 4 && offset + 14 <= message.size
      return NetBytes.u32(message, offset + 10) if is_address

      offset += 10 + length
    end
    -1
  end
end
