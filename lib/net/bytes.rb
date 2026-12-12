# Reading and writing the numbers in network packets. A packet is an Array
# of bytes (Integers 0..255), and the network sends the highest byte of a
# number first.
module NetBytes
  def self.u16(bytes, offset) = (bytes[offset] << 8) | bytes[offset + 1]

  def self.u32(bytes, offset)
    (bytes[offset] << 24) | (bytes[offset + 1] << 16) | (bytes[offset + 2] << 8) | bytes[offset + 3]
  end

  def self.push16(bytes, value)
    bytes << ((value >> 8) & 0xFF)
    bytes << (value & 0xFF)
  end

  def self.push32(bytes, value)
    push16(bytes, (value >> 16) & 0xFFFF)
    push16(bytes, value & 0xFFFF)
  end

  def self.push_text(bytes, text)
    text.each_byte { |byte| bytes << byte }
  end

  def self.push_zeros(bytes, count)
    count.times { bytes << 0 }
  end

  def self.text(bytes, from, length)
    text = +''
    index = from
    last = from + length
    while index < last
      text << bytes[index].chr
      index += 1
    end
    text
  end

  # The sum the Internet checksum is made of: the bytes taken as 16-bit
  # numbers, added to a sum so far (a pseudo header's).
  def self.sum(bytes, from, length, sum_so_far)
    sum = sum_so_far
    index = from
    last = from + length
    while index + 1 < last
      sum += (bytes[index] << 8) | bytes[index + 1]
      index += 2
    end
    sum += bytes[index] << 8 if index < last
    sum
  end

  # the checksum of a sum: its carries folded back in, then every bit turned
  def self.checksum(sum)
    sum = (sum & 0xFFFF) + (sum >> 16) while sum > 0xFFFF
    sum ^ 0xFFFF
  end
end

# An IPv4 address is an Integer here: 10.0.2.15 is 0x0A00020F.
module IPv4
  NONE = 0
  BROADCAST = 0xFFFFFFFF

  # the address a text like "10.0.2.15" writes, or -1 when it is not one
  def self.parse(text)
    parts = text.split('.')
    return -1 if parts.size != 4

    address = 0
    parts.each do |part|
      return -1 if part.empty? || part.size > 3 || !part.match?(/\A[0-9]+\z/) || part.to_i > 255

      address = (address << 8) | part.to_i
    end
    address
  end

  def self.text(address)
    "#{(address >> 24) & 0xFF}.#{(address >> 16) & 0xFF}.#{(address >> 8) & 0xFF}.#{address & 0xFF}"
  end
end

module MacAddress
  BROADCAST = [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF].freeze

  def self.text(mac) = mac.map { |byte| format('%02x', byte) }.join(':')
end
