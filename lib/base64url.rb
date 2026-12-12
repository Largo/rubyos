# Base64 for a page address (RFC 4648): the alphabet that is safe in a URL,
# with - and _ where plain Base64 has + and /, and no padding. decode takes
# both alphabets, with or without padding, so a link made with any Base64
# tool opens too.
module Base64Url
  ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'.freeze
  PADDING = 61 # '='
  NO_DIGIT = -1

  # the bytes of text, three at a time, as four characters
  def self.encode(text)
    encoded = +''
    size = text.bytesize
    index = 0
    while index < size
      left = size - index
      group = text.getbyte(index) << 16
      group |= text.getbyte(index + 1) << 8 if left > 1
      group |= text.getbyte(index + 2) if left > 2
      encoded << ALPHABET[(group >> 18) & 63] << ALPHABET[(group >> 12) & 63]
      encoded << ALPHABET[(group >> 6) & 63] if left > 1
      encoded << ALPHABET[group & 63] if left > 2
      index += 3
    end
    encoded
  end

  # true when decode can make bytes of it: only digits and padding, and no
  # single character left over (one character is six bits, less than a byte)
  def self.valid?(encoded)
    digits = 0
    encoded.each_byte do |byte|
      next if byte == PADDING
      return false if digit(byte) == NO_DIGIT

      digits += 1
    end
    digits % 4 != 1
  end

  # The bytes, as a UTF-8 String (which may not be valid UTF-8: the caller
  # looks). Characters that are no digits are skipped; ask valid? first.
  def self.decode(encoded)
    decoded = +''
    bits = 0
    bit_count = 0
    encoded.each_byte do |byte|
      value = digit(byte)
      next if value == NO_DIGIT

      bits = ((bits << 6) | value) & 0xFFFF
      bit_count += 6
      next if bit_count < 8

      bit_count -= 8
      decoded << ((bits >> bit_count) & 0xFF).chr
    end
    decoded.force_encoding('UTF-8')
  end

  # what a character counts in either alphabet, or NO_DIGIT
  def self.digit(byte)
    if byte.between?(65, 90) then byte - 65 # A-Z
    elsif byte.between?(97, 122) then byte - 71 # a-z
    elsif byte.between?(48, 57) then byte + 4 # 0-9
    elsif [45, 43].include?(byte) then 62 # - or +
    elsif [95, 47].include?(byte) then 63 # _ or /
    else
      NO_DIGIT
    end
  end
end
