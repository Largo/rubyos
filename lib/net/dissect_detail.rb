# The long account of a captured frame, for the packet inspector's lower
# half: every header from the outside in, a few lines each, and then the
# bytes themselves. A line is a label of ten characters (or ten spaces, when
# it continues the header above) and text.
module PacketDetail
  LABEL = 10
  HEX_PER_LINE = 16
  HTTP_LINES = 12
  DNS_RECORDS = 8
  BROADCAST = 0xFFFFFFFF

  def self.row(label, text) = format('%-10s%s', label, text)
  def self.more(text) = row('', text)
  def self.address(bytes, offset) = IPv4.text(NetBytes.u32(bytes, offset))

  def self.lines(frame)
    bytes = frame.bytes
    lines = [row('Frame', "number #{frame.number}, #{frame.outgoing? ? 'sent' : 'received'} " \
                          "#{frame.time} s after boot, #{bytes.size} bytes")]
    return lines if bytes.size < PacketDissector::ETHERNET

    add_ethernet(lines, bytes)
    add_arp(lines, bytes) if PacketDissector.arp?(bytes)
    return lines unless PacketDissector.ip?(bytes)

    add_ip(lines, bytes)
    add_icmp(lines, bytes) if PacketDissector.icmp?(bytes)
    add_udp(lines, bytes) if PacketDissector.udp?(bytes)
    add_tcp(lines, bytes) if PacketDissector.tcp?(bytes)
    lines
  end

  # ---- Ethernet and ARP ----

  def self.type_name(type)
    case type
    when PacketDissector::TYPE_IPV4 then 'IPv4'
    when PacketDissector::TYPE_ARP then 'ARP'
    when 0x86DD then 'IPv6'
    else 'unknown'
    end
  end

  def self.add_ethernet(lines, bytes)
    type = PacketDissector.ether_type(bytes)
    to_all = bytes[0, 6] == MacAddress::BROADCAST ? ' (every card)' : ''
    lines << row('Ethernet', "#{MacAddress.text(bytes[6, 6])} → #{MacAddress.text(bytes[0, 6])}#{to_all}")
    lines << more(format('type 0x%04x, %s', type, type_name(type)))
  end

  def self.arp_kind(operation)
    case operation
    when PacketDissector::ARP_QUESTION then 'a question: which card has the target address?'
    when PacketDissector::ARP_ANSWER then 'an answer: the sender has the address asked for'
    else "operation #{operation}"
    end
  end

  def self.add_arp(lines, bytes)
    operation = NetBytes.u16(bytes, 20)
    lines << row('ARP', arp_kind(operation))
    lines << more("sender  #{address(bytes, 28)} at #{MacAddress.text(bytes[22, 6])}")
    lines << more("target  #{address(bytes, 38)} at #{MacAddress.text(bytes[32, 6])}")
  end

  # ---- IPv4 ----

  def self.protocol_name(protocol)
    case protocol
    when PacketDissector::ICMP then 'ICMP'
    when PacketDissector::TCP then 'TCP'
    when PacketDissector::UDP then 'UDP'
    else 'unknown'
    end
  end

  def self.right_or_wrong(sum) = NetBytes.checksum(sum) == 0 ? 'correct' : 'WRONG'

  def self.add_ip(lines, bytes)
    at = PacketDissector::ETHERNET
    header = PacketDissector.ip_header(bytes)
    pieces = NetBytes.u16(bytes, at + 6)
    protocol = PacketDissector.ip_protocol(bytes)
    lines << row('IPv4', "#{address(bytes, at + 12)} → #{address(bytes, at + 16)}, " \
                         "#{NetBytes.u16(bytes, at + 2)} bytes with a header of #{header}")
    lines << more("packet #{NetBytes.u16(bytes, at + 4)}, #{bytes[at + 8]} hops left, " \
                  "protocol #{protocol} (#{protocol_name(protocol)})")
    lines << more(pieces_text(pieces))
    lines << more(format('header checksum 0x%04x, %s', NetBytes.u16(bytes, at + 10),
                         right_or_wrong(NetBytes.sum(bytes, at, header, 0))))
  end

  def self.pieces_text(pieces)
    return "a later piece of a packet, from byte #{(pieces & 0x1FFF) * 8} on" if pieces & 0x1FFF != 0
    return 'the first piece of a packet in pieces' if pieces & 0x2000 != 0

    pieces & 0x4000 == 0 ? 'in one piece' : 'in one piece, and must stay so (do not fragment)'
  end

  # The checksum of ICMP, UDP or TCP, and whether it is right. UDP and TCP
  # add the addresses, the protocol and the length to the sum.
  def self.checksum_text(bytes, checksum_at, pseudo_header)
    stated = NetBytes.u16(bytes, checksum_at)
    first = PacketDissector.transport(bytes)
    whole = PacketDissector::ETHERNET + NetBytes.u16(bytes, PacketDissector::ETHERNET + 2) <= bytes.size
    return format('checksum 0x%04x, not checked: the frame is cut short', stated) unless whole

    sum = NetBytes.sum(bytes, first, PacketDissector.ip_end(bytes) - first, pseudo_header)
    format('checksum 0x%04x, %s', stated, right_or_wrong(sum))
  end

  def self.pseudo_header(bytes)
    source = PacketDissector.ip_source(bytes)
    destination = PacketDissector.ip_destination(bytes)
    (source >> 16) + (source & 0xFFFF) + (destination >> 16) + (destination & 0xFFFF) +
      PacketDissector.ip_protocol(bytes) + PacketDissector.ip_end(bytes) - PacketDissector.transport(bytes)
  end

  # ---- ICMP ----

  def self.add_icmp(lines, bytes)
    at = PacketDissector.transport(bytes)
    type = bytes[at]
    lines << row('ICMP', "#{PacketDissector.icmp_kind(type)} (type #{type}, code #{bytes[at + 1]})")
    if [0, 8].include?(type)
      lines << more("identifier #{NetBytes.u16(bytes, at + 4)}, sequence #{NetBytes.u16(bytes, at + 6)}, " \
                    "#{PacketDissector.ip_end(bytes) - at - 8} bytes of filling")
    end
    lines << more(checksum_text(bytes, at + 2, 0))
  end

  # ---- UDP and what it carries ----

  def self.add_udp(lines, bytes)
    at = PacketDissector.transport(bytes)
    lines << row('UDP', "port #{PacketDissector.ports(bytes)}, #{PacketDissector.payload_bytes(bytes)} bytes of data")
    stated = NetBytes.u16(bytes, at + 6)
    lines << more(stated == 0 ? 'no checksum (UDP allows that)' : checksum_text(bytes, at + 6, pseudo_header(bytes)))
    case PacketDissector.udp_protocol(bytes)
    when 'DHCP' then add_dhcp(lines, bytes)
    when 'DNS' then add_dns(lines, bytes)
    when 'NTP' then add_ntp(lines, bytes)
    end
  end

  def self.add_dhcp(lines, bytes)
    message = PacketDissector.payload_start(bytes)
    lines << row('DHCP', PacketDissector.dhcp_summary(bytes))
    lines << more(format('%s, transaction 0x%08x', bytes[message] == 1 ? 'from a client' : 'from a server',
                         NetBytes.u32(bytes, message + 4)))
    lines << more("your address  #{address(bytes, message + 16)}") if NetBytes.u32(bytes, message + 16) != 0
    lines << more("client's card #{MacAddress.text(bytes[message + 28, 6])}")
    add_dhcp_address(lines, bytes, 50, 'wanted       ')
    add_dhcp_address(lines, bytes, 1, 'netmask      ')
    add_dhcp_address(lines, bytes, 3, 'gateway      ')
    add_dhcp_address(lines, bytes, 6, 'DNS server   ')
    add_dhcp_address(lines, bytes, 54, 'DHCP server  ')
    lease = PacketDissector.dhcp_address(bytes, 51) # four bytes too: a number of seconds
    lines << more("valid for     #{lease} s") if lease != 0
  end

  def self.add_dhcp_address(lines, bytes, option, name)
    value = PacketDissector.dhcp_address(bytes, option)
    lines << more("#{name} #{IPv4.text(value)}") if value != 0
  end

  def self.add_dns(lines, bytes)
    message = PacketDissector.payload_start(bytes)
    flags = NetBytes.u16(bytes, message + 2)
    answer = flags & PacketDissector::DNS_ANSWER != 0
    lines << row('DNS', format('%s number 0x%04x, flags 0x%04x', answer ? 'answer' : 'question',
                               NetBytes.u16(bytes, message), flags))
    lines << more("asks for #{PacketDissector.dns_question(bytes, message)}")
    return unless answer

    error = flags & 0x0F
    lines << more(error == 3 ? 'error 3: there is no such name' : "error #{error}") if error != 0
    add_dns_records(lines, bytes, message)
  end

  # each answer: a name, its kind, class, lifetime, and the data with its length
  def self.add_dns_records(lines, bytes, message)
    at = PacketDissector.dns_answers_at(bytes, message)
    [NetBytes.u16(bytes, message + 6), DNS_RECORDS].min.times do
      name = PacketDissector.dns_name(bytes, message, at)
      at = PacketDissector.dns_after_name(bytes, at)
      break if at + 10 > bytes.size

      length = NetBytes.u16(bytes, at + 8)
      break if at + 10 + length > bytes.size

      lines << more("#{name}: #{dns_record(bytes, message, at, length)}, good for #{NetBytes.u32(bytes, at + 4)} s")
      at += 10 + length
    end
  end

  def self.dns_record(bytes, message, record, length)
    kind = NetBytes.u16(bytes, record)
    words = PacketDissector.dns_record_kind(kind)
    return "#{words} #{address(bytes, record + 10)}" if kind == PacketDissector::DNS_ADDRESS && length == 4
    return "#{words} #{PacketDissector.dns_name(bytes, message, record + 10)}" if kind == PacketDissector::DNS_ALIAS

    "#{words}, #{length} bytes"
  end

  def self.add_ntp(lines, bytes)
    at = PacketDissector.payload_start(bytes)
    lines << row('NTP', PacketDissector.ntp_summary(bytes))
    lines << more("version #{(bytes[at] >> 3) & 7}, #{bytes[at + 1]} steps from an atomic clock (stratum)")
  end

  # ---- TCP and HTTP ----

  def self.add_tcp(lines, bytes)
    at = PacketDissector.transport(bytes)
    flags = PacketDissector.tcp_flags(bytes)
    data = PacketDissector.payload_bytes(bytes)
    lines << row('TCP', "port #{PacketDissector.ports(bytes)}, flags #{PacketDissector.flag_names(flags)}")
    lines << more(flag_meaning(flags, data))
    confirms = flags & 0x10 == 0 ? '' : ", confirms all before #{NetBytes.u32(bytes, at + 8)}"
    lines << more("sequence #{NetBytes.u32(bytes, at + 4)}#{confirms}")
    lines << more("window #{NetBytes.u16(bytes, at + 14)} bytes, header #{PacketDissector.tcp_header(bytes)} bytes, " \
                  "#{data} bytes of data")
    add_tcp_options(lines, bytes, at + 20, at + PacketDissector.tcp_header(bytes))
    lines << more(checksum_text(bytes, at + 16, pseudo_header(bytes)))
    add_http(lines, bytes) if PacketDissector.http?(bytes)
    add_tls(lines, bytes) if TlsDissector.tls?(bytes)
  end

  # what the flags say, in words
  def self.flag_meaning(flags, data)
    return 'the connection is broken off' if flags & 0x04 != 0
    return flags & 0x10 == 0 ? 'asks to open a connection' : 'agrees to open the connection' if flags & 0x02 != 0
    return 'has no more to send: closes its direction' if flags & 0x01 != 0

    data > 0 ? 'carries data' : 'confirms what arrived'
  end

  def self.add_tcp_options(lines, bytes, offset, last)
    while offset < last && bytes[offset] != 0
      if bytes[offset] == 1 # a byte of padding
        offset += 1
      else
        length = bytes[offset + 1]
        break if length < 2 || offset + length > last

        lines << more("option: #{tcp_option(bytes, offset, length)}")
        offset += length
      end
    end
  end

  def self.tcp_option(bytes, offset, length)
    case bytes[offset]
    when 2 then "segments of at most #{length == 4 ? NetBytes.u16(bytes, offset + 2) : 0} bytes"
    when 3 then "window scaled by #{length == 3 ? bytes[offset + 2] : 0} bits"
    when 4 then 'selective acknowledgement allowed'
    when 8 then 'time stamps'
    else "kind #{bytes[offset]}, #{length} bytes"
    end
  end

  def self.add_tls(lines, bytes)
    at = PacketDissector.payload_start(bytes)
    lines << row('TLS', TlsDissector.summary(bytes))
    lines << more("record of kind #{bytes[at]}, #{NetBytes.u16(bytes, at + 3)} bytes")
  end

  # the first line and the header lines, up to the empty line
  def self.add_http(lines, bytes)
    at = PacketDissector.payload_start(bytes)
    last = PacketDissector.ip_end(bytes)
    count = 0
    while at < last && count < HTTP_LINES
      line = PacketDissector.first_line(bytes, at, last)
      break if line.empty?

      lines << row(count == 0 ? 'HTTP' : '', line)
      count += 1
      at += line.length
      at += 1 while at < last && bytes[at] == 13
      at += 1 if at < last && bytes[at] == 10
    end
  end

  # ---- the bytes ----

  # "0010  00 3c 00 01 40 00 40 06  62 b2 0a 00 02 0f 0a 00  .<..@.@.b......."
  def self.hex_dump(bytes)
    lines = []
    offset = 0
    while offset < bytes.size
      line = format('%04x  ', offset)
      index = 0
      while index < HEX_PER_LINE
        line << (offset + index < bytes.size ? format('%02x ', bytes[offset + index]) : '   ')
        line << ' ' if index == 7
        index += 1
      end
      line << ' '
      line << PacketDissector.printable(bytes, offset, HEX_PER_LINE)
      lines << line
      offset += HEX_PER_LINE
    end
    lines
  end
end
