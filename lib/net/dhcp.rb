# Asks the network for an address (DHCP): we broadcast "who gives me one?",
# a server offers one, we ask for exactly that, and it confirms, with the
# netmask, the gateway and the DNS server. Then the Network is configured.
class DhcpClient < NetOperation
  CLIENT_PORT = 68
  SERVER_PORT = 67
  REQUEST = 1 # the kind of the message itself; the option below says more
  REPLY = 2
  MAGIC = 0x63825363 # after it come the options
  FIXED_BYTES = 236 # the part before MAGIC
  BROADCAST_ANSWER = 0x8000

  DISCOVER = 1
  OFFER = 2
  ASK = 3
  CONFIRM = 5

  OPTION_NETMASK = 1
  OPTION_GATEWAY = 3
  OPTION_DNS = 6
  OPTION_WANTED_ADDRESS = 50
  OPTION_KIND = 53
  OPTION_SERVER = 54
  OPTION_WANTED_OPTIONS = 55
  OPTION_END = 255

  RETRY_TICKS = 150
  TRIES = 4

  def initialize(network)
    super
    @socket = network.open_udp(CLIENT_PORT)
    @transaction = (HW.hw_ticks * 2_654_435_761) & 0xFFFFFFFF
    @offered = IPv4::NONE
    @server = IPv4::NONE
    @sent_at = 0
    @tries = 0
  end

  def step
    return if done?

    handle(@socket.take) while @socket.waiting? && !done?
    return if done? || (@tries > 0 && HW.hw_ticks - @sent_at < RETRY_TICKS)
    return stop('no DHCP server answered') if @tries >= TRIES

    @tries += 1
    @sent_at = HW.hw_ticks
    send_message(@offered == IPv4::NONE ? DISCOVER : ASK)
  end

  # a new client may open the port next
  def cancel
    @socket.close unless done?
    super
  end

  private

  def stop(reason)
    @socket.close
    Serial.log "net: #{reason}"
    give_up(reason)
  end

  def send_message(kind)
    message = [REQUEST, 1, 6, 0] # Ethernet, addresses of six bytes, no relays
    NetBytes.push32(message, @transaction)
    NetBytes.push16(message, 0)
    NetBytes.push16(message, BROADCAST_ANSWER) # we cannot take a packet sent to an address we do not have yet
    NetBytes.push_zeros(message, 16) # no addresses yet
    message.concat(@network.mac)
    NetBytes.push_zeros(message, FIXED_BYTES - message.size)
    NetBytes.push32(message, MAGIC)
    message.push(OPTION_KIND, 1, kind)
    add_wanted_address(message) if kind == ASK
    message.push(OPTION_WANTED_OPTIONS, 3, OPTION_NETMASK, OPTION_GATEWAY, OPTION_DNS, OPTION_END)
    NetBytes.push_zeros(message, 300 - message.size) if message.size < 300
    @socket.send_to(IPv4::BROADCAST, SERVER_PORT, message)
  end

  def add_wanted_address(message)
    message.push(OPTION_WANTED_ADDRESS, 4)
    NetBytes.push32(message, @offered)
    message.push(OPTION_SERVER, 4)
    NetBytes.push32(message, @server)
  end

  def handle(datagram)
    message = datagram.payload
    return if message.size < FIXED_BYTES + 4 || message[0] != REPLY
    return if NetBytes.u32(message, 4) != @transaction || NetBytes.u32(message, FIXED_BYTES) != MAGIC

    options = options_of(message)
    case options.fetch(OPTION_KIND, 0)
    when OFFER then take_offer(NetBytes.u32(message, 16), options, datagram.source)
    when CONFIRM then take_confirmation(NetBytes.u32(message, 16), options)
    end
  end

  # the options that are one number: kind => value
  def options_of(message)
    options = {}
    at = FIXED_BYTES + 4
    while at + 1 < message.size && message[at] != OPTION_END
      kind = message[at]
      length = message[at + 1]
      break if at + 2 + length > message.size

      options[kind] = message[at + 2] if length == 1
      options[kind] = NetBytes.u32(message, at + 2) if length >= 4
      at += 2 + length
    end
    options
  end

  def take_offer(address, options, source)
    return if @offered != IPv4::NONE

    @offered = address
    @server = options.fetch(OPTION_SERVER, source)
    @tries = 1
    @sent_at = HW.hw_ticks
    send_message(ASK)
  end

  def take_confirmation(address, options)
    gateway = options.fetch(OPTION_GATEWAY, @server)
    @network.configure(address, options.fetch(OPTION_NETMASK, 0xFFFFFF00), gateway, options.fetch(OPTION_DNS, gateway))
    @socket.close
    Serial.log "net: address #{IPv4.text(address)}, gateway #{IPv4.text(gateway)}, " \
               "DNS #{IPv4.text(@network.dns_server)}"
    finish
  end
end
