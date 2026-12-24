# Reads a captured Ethernet frame the way a person would: which protocol it
# carries, who sent it to whom, and one line in words about what it says.
# The packet inspector's list and tcpdump print these; lib/net/dissect_detail.rb
# has the longer account of every header.
#
# A frame may be anything the cable brought, so every read is checked
# against the frame's length first (arp?, ip?, udp?, tcp?...).
module PacketDissector
  ETHERNET = 14
  TYPE_IPV4 = 0x0800
  TYPE_ARP = 0x0806
  ARP_BYTES = 28
  ARP_QUESTION = 1
  ARP_ANSWER = 2
  ICMP = 1
  TCP = 6
  UDP = 17
  LATER_FRAGMENT = 0x1FFF # the offset of a packet that is a later piece of a bigger one

  DHCP_PORTS = [67, 68].freeze
  DHCP_FIXED_BYTES = 240 # up to and with the magic number; then the options
  DHCP_KIND = 53
  DHCP_WANTED_ADDRESS = 50
  DNS_PORT = 53
  DNS_HEADER = 12
  DNS_ANSWER = 0x8000
  DNS_POINTER = 0xC0
  DNS_ADDRESS = 1
  DNS_ALIAS = 5
  NTP_PORT = 123
  NTP_BYTES = 48
  NTP_FROM_1900_TO_1970 = 2_208_988_800
  HTTP_STARTS = ['HTTP/', 'GET ', 'POST ', 'HEAD ', 'PUT ', 'DELETE ', 'OPTIONS ', 'PATCH '].freeze
  TCP_FLAGS = %w[FIN SYN RST PSH ACK URG].freeze
  LONGEST_LINE = 100

  # fills in frame.protocol and frame.summary, once
  def self.describe(frame)
    return unless frame.protocol.empty?

    frame.protocol = protocol(frame.bytes)
    frame.summary = summary(frame.bytes, frame.protocol)
  end

  # ---- where things are ----

  def self.ether_type(bytes) = bytes.size < ETHERNET ? -1 : NetBytes.u16(bytes, 12)
  def self.arp?(bytes) = ether_type(bytes) == TYPE_ARP && bytes.size >= ETHERNET + ARP_BYTES

  def self.ip?(bytes)
    return false if ether_type(bytes) != TYPE_IPV4 || bytes.size < ETHERNET + 20 || bytes[ETHERNET] >> 4 != 4

    ip_header(bytes) >= 20 && transport(bytes) <= ip_end(bytes)
  end

  def self.ip_header(bytes) = (bytes[ETHERNET] & 0x0F) * 4
  def self.ip_protocol(bytes) = bytes[ETHERNET + 9]
  def self.ip_source(bytes) = NetBytes.u32(bytes, ETHERNET + 12)
  def self.ip_destination(bytes) = NetBytes.u32(bytes, ETHERNET + 16)
  def self.first_piece?(bytes) = NetBytes.u16(bytes, ETHERNET + 6) & LATER_FRAGMENT == 0

  # where the ICMP, UDP or TCP header starts
  def self.transport(bytes) = ETHERNET + ip_header(bytes)

  # where the packet ends: a short frame is padded behind it, and a broken one may be cut
  def self.ip_end(bytes) = [ETHERNET + NetBytes.u16(bytes, ETHERNET + 2), bytes.size].min

  def self.carries?(bytes, protocol, header_bytes)
    ip?(bytes) && ip_protocol(bytes) == protocol && first_piece?(bytes) &&
      ip_end(bytes) - transport(bytes) >= header_bytes
  end

  def self.icmp?(bytes) = carries?(bytes, ICMP, 8)
  def self.udp?(bytes) = carries?(bytes, UDP, 8)
  def self.tcp?(bytes) = carries?(bytes, TCP, 20) && tcp_header(bytes) >= 20 && payload_start(bytes) <= ip_end(bytes)
  def self.tcp_header(bytes) = (bytes[transport(bytes) + 12] >> 4) * 4
  def self.tcp_flags(bytes) = bytes[transport(bytes) + 13]

  # of a UDP or TCP packet
  def self.source_port(bytes) = NetBytes.u16(bytes, transport(bytes))
  def self.destination_port(bytes) = NetBytes.u16(bytes, transport(bytes) + 2)
  def self.payload_start(bytes) = transport(bytes) + (ip_protocol(bytes) == TCP ? tcp_header(bytes) : 8)
  def self.payload_bytes(bytes) = ip_end(bytes) - payload_start(bytes)

  # is this UDP or TCP port on either side?
  def self.port?(bytes, port)
    (udp?(bytes) || tcp?(bytes)) && (source_port(bytes) == port || destination_port(bytes) == port)
  end

  # is this address on either side? (for ARP: the one who asks and the one asked for)
  def self.address?(bytes, address)
    return ip_source(bytes) == address || ip_destination(bytes) == address if ip?(bytes)

    arp?(bytes) && (NetBytes.u32(bytes, 28) == address || NetBytes.u32(bytes, 38) == address)
  end

  # ---- the columns of the list ----

  def self.protocol(bytes)
    return 'ARP' if arp?(bytes)
    return 'Ethernet' unless ip?(bytes)
    return 'ICMP' if icmp?(bytes)
    return udp_protocol(bytes) if udp?(bytes)
    return tcp_protocol(bytes) if tcp?(bytes)

    'IPv4'
  end

  def self.udp_protocol(bytes)
    size = payload_bytes(bytes)
    return 'DHCP' if size >= DHCP_FIXED_BYTES && (port?(bytes, DHCP_PORTS[0]) || port?(bytes, DHCP_PORTS[1]))
    return 'DNS' if size >= DNS_HEADER && port?(bytes, DNS_PORT)
    return 'NTP' if size >= NTP_BYTES && port?(bytes, NTP_PORT)

    'UDP'
  end

  def self.tcp_protocol(bytes)
    return 'HTTP' if http?(bytes)

    TlsDissector.tls?(bytes) ? 'TLS' : 'TCP'
  end

  # does the TCP data start like an HTTP request or answer?
  def self.http?(bytes)
    start = printable(bytes, payload_start(bytes), [payload_bytes(bytes), 8].min)
    HTTP_STARTS.any? { |word| start.start_with?(word) }
  end

  # the address of the sender; of a frame without one, its card
  def self.source(bytes)
    return IPv4.text(ip_source(bytes)) if ip?(bytes)
    return IPv4.text(NetBytes.u32(bytes, 28)) if arp?(bytes)

    bytes.size < ETHERNET ? '?' : MacAddress.text(bytes[6, 6])
  end

  def self.destination(bytes)
    return IPv4.text(ip_destination(bytes)) if ip?(bytes)
    return IPv4.text(NetBytes.u32(bytes, 38)) if arp?(bytes)

    bytes.size < ETHERNET ? '?' : MacAddress.text(bytes[0, 6])
  end

  def self.summary(bytes, protocol)
    case protocol
    when 'ARP' then arp_summary(bytes)
    when 'ICMP' then icmp_summary(bytes)
    when 'DHCP' then dhcp_summary(bytes)
    when 'DNS' then dns_summary(bytes)
    when 'NTP' then ntp_summary(bytes)
    when 'UDP' then "port #{ports(bytes)}, #{payload_bytes(bytes)} bytes"
    when 'TCP' then tcp_summary(bytes)
    when 'HTTP' then "#{ports(bytes)}  #{first_line(bytes, payload_start(bytes), ip_end(bytes))}"
    when 'TLS' then "#{ports(bytes)}  #{TlsDissector.summary(bytes)}"
    when 'IPv4' then ip_summary(bytes)
    else bytes.size < ETHERNET ? 'too short to be a frame' : format('type 0x%04x', ether_type(bytes))
    end
  end

  def self.ports(bytes) = "#{source_port(bytes)} → #{destination_port(bytes)}"

  def self.ip_summary(bytes)
    return 'a later piece of a packet in pieces' unless first_piece?(bytes)

    "protocol #{ip_protocol(bytes)}, #{ip_end(bytes) - transport(bytes)} bytes"
  end

  # ---- ARP, ICMP, TCP ----

  def self.arp_summary(bytes)
    sender = IPv4.text(NetBytes.u32(bytes, 28))
    case NetBytes.u16(bytes, 20)
    when ARP_QUESTION then "Who has #{IPv4.text(NetBytes.u32(bytes, 38))}? Tell #{sender}"
    when ARP_ANSWER then "#{sender} is at #{MacAddress.text(bytes[22, 6])}"
    else "operation #{NetBytes.u16(bytes, 20)}"
    end
  end

  def self.icmp_kind(type)
    case type
    when 0 then 'Ping answer'
    when 3 then 'Cannot be reached'
    when 8 then 'Ping'
    when 11 then 'Lived too long on the way'
    else "type #{type}"
    end
  end

  def self.icmp_summary(bytes)
    at = transport(bytes)
    type = bytes[at]
    return "#{icmp_kind(type)}, code #{bytes[at + 1]}" unless [0, 8].include?(type)

    "#{icmp_kind(type)}, sequence #{NetBytes.u16(bytes, at + 6)}, #{ip_end(bytes) - at - 8} bytes"
  end

  # "SYN ACK"
  def self.flag_names(flags)
    names = []
    TCP_FLAGS.each_with_index { |name, bit| names << name if flags & (1 << bit) != 0 }
    names.empty? ? 'no flags' : names.join(' ')
  end

  def self.tcp_summary(bytes)
    at = transport(bytes)
    flags = tcp_flags(bytes)
    text = "#{ports(bytes)}  #{flag_names(flags)}, seq #{NetBytes.u32(bytes, at + 4)}"
    text << ", ack #{NetBytes.u32(bytes, at + 8)}" if flags & 0x10 != 0
    text << ", window #{NetBytes.u16(bytes, at + 14)}"
    text << ", #{payload_bytes(bytes)} bytes" if payload_bytes(bytes) > 0
    text
  end

  # ---- DHCP ----

  # where the data of a DHCP option starts, or -1 when the message has none of this kind
  def self.dhcp_option(bytes, wanted)
    at = payload_start(bytes) + DHCP_FIXED_BYTES
    last = ip_end(bytes)
    while at + 1 < last && bytes[at] != 255
      if bytes[at] == 0 # padding
        at += 1
      else
        return at + 2 if bytes[at] == wanted && at + 2 + bytes[at + 1] <= last

        at += 2 + bytes[at + 1]
      end
    end
    -1
  end

  # an address in an option, 0 without the option
  def self.dhcp_address(bytes, option)
    at = dhcp_option(bytes, option)
    at < 0 || bytes[at - 1] < 4 ? 0 : NetBytes.u32(bytes, at)
  end

  def self.dhcp_kind(bytes)
    at = dhcp_option(bytes, DHCP_KIND)
    at < 0 ? 0 : bytes[at]
  end

  def self.dhcp_summary(bytes)
    yours = IPv4.text(NetBytes.u32(bytes, payload_start(bytes) + 16))
    case dhcp_kind(bytes)
    when 1 then 'Discover: who gives me an address?'
    when 2 then "Offer: you may have #{yours}"
    when 3 then "Request: I would like #{IPv4.text(dhcp_address(bytes, DHCP_WANTED_ADDRESS))}"
    when 5 then "Acknowledge: #{yours} is yours"
    when 6 then 'Refuse: not this address'
    when 7 then 'Release: I give the address back'
    else 'a message without a kind'
    end
  end

  # ---- DNS ----

  # The name that starts at offset. A name may go on elsewhere in the
  # message (a pointer); a broken one could point in circles, so the jumps are counted.
  def self.dns_name(bytes, message, offset)
    name = +''
    jumps = 0
    while offset < bytes.size && bytes[offset] != 0 && jumps < 8 && name.length < LONGEST_LINE
      length = bytes[offset]
      if length & DNS_POINTER == DNS_POINTER
        break if offset + 1 >= bytes.size

        offset = message + (((length & 0x3F) << 8) | bytes[offset + 1])
        jumps += 1
      else
        name << '.' unless name.empty?
        name << printable(bytes, offset + 1, length)
        offset += 1 + length
      end
    end
    name.empty? ? '.' : name
  end

  # where the name that starts at offset ends
  def self.dns_after_name(bytes, offset)
    while offset < bytes.size
      length = bytes[offset]
      return offset + 2 if length & DNS_POINTER == DNS_POINTER
      return offset + 1 if length == 0

      offset += 1 + length
    end
    offset
  end

  def self.dns_record_kind(kind)
    case kind
    when DNS_ADDRESS then 'the address'
    when DNS_ALIAS then 'the other name'
    when 12 then 'the name'
    when 15 then 'the mail server'
    when 16 then 'the text'
    when 28 then 'the IPv6 address'
    else "record #{kind}"
    end
  end

  # where the answers start: behind the questions
  def self.dns_answers_at(bytes, message)
    at = message + DNS_HEADER
    NetBytes.u16(bytes, message + 4).times { at = dns_after_name(bytes, at) + 4 }
    at
  end

  # the first address among the answers, or -1
  def self.dns_first_address(bytes, message)
    at = dns_answers_at(bytes, message)
    NetBytes.u16(bytes, message + 6).times do
      at = dns_after_name(bytes, at)
      break if at + 10 > bytes.size

      length = NetBytes.u16(bytes, at + 8)
      is_address = NetBytes.u16(bytes, at) == DNS_ADDRESS && length == 4 && at + 14 <= bytes.size
      return NetBytes.u32(bytes, at + 10) if is_address

      at += 10 + length
    end
    -1
  end

  # the name asked about and the kind of record wanted, as words
  def self.dns_question(bytes, message)
    return 'nothing' if NetBytes.u16(bytes, message + 4) == 0

    at = dns_after_name(bytes, message + DNS_HEADER)
    kind = at + 2 <= bytes.size ? NetBytes.u16(bytes, at) : 0
    "#{dns_record_kind(kind)} of #{dns_name(bytes, message, message + DNS_HEADER)}"
  end

  def self.dns_summary(bytes)
    message = payload_start(bytes)
    flags = NetBytes.u16(bytes, message + 2)
    return "Question: #{dns_question(bytes, message)}?" if flags & DNS_ANSWER == 0

    name = dns_name(bytes, message, message + DNS_HEADER)
    return "Answer: there is no #{name}" if flags & 0x0F == 3
    return "Answer: error #{flags & 0x0F} about #{name}" if flags & 0x0F != 0

    address = dns_first_address(bytes, message)
    records = NetBytes.u16(bytes, message + 6)
    return "Answer: #{name} has no address (#{records} records)" if address < 0

    text = "Answer: #{name} is #{IPv4.text(address)}"
    records > 1 ? "#{text} (#{records} records)" : text
  end

  # ---- NTP ----

  # the time the sender put into the message, as text
  def self.ntp_time(bytes)
    seconds = NetBytes.u32(bytes, payload_start(bytes) + 40) - NTP_FROM_1900_TO_1970
    seconds < 0 ? 'no time' : "#{UnixTime.text(seconds)} UTC"
  end

  def self.ntp_summary(bytes)
    case bytes[payload_start(bytes)] & 7
    when 3 then 'Question: what time is it?'
    when 4 then "Answer: it is #{ntp_time(bytes)}"
    else "mode #{bytes[payload_start(bytes)] & 7}"
    end
  end

  # ---- text ----

  # the bytes as text, with a dot for every byte that is not a printable ASCII character
  def self.printable(bytes, from, length)
    text = +''
    index = from
    last = [from + length, bytes.size].min
    while index < last
      byte = bytes[index]
      text << (byte >= 32 && byte < 127 ? byte.chr : '.')
      index += 1
    end
    text
  end

  # the text from `from` to the end of its line (or to last)
  def self.first_line(bytes, from, last)
    length = 0
    length += 1 while from + length < last && length < LONGEST_LINE && ![10, 13].include?(bytes[from + length])
    printable(bytes, from, length)
  end
end
