# Colors one line of Ruby for the Code editor. It scans the bytes of the
# line and answers a flat Array of Integers, three per token:
# first byte, byte after the last, color. What no token covers is plain text.
# One line at a time: a string or comment spanning lines is not followed.
module RubyHighlighter
  KEYWORD = 0xFFC792EA  # def, if, end...
  DEFINED = 0xFF82AAFF  # the name after def, class, module
  STRING = 0xFFA5E075
  COMMENT = 0xFF6B7089
  NUMBER = 0xFFFF9E64
  SYMBOL = 0xFF5FD7C8
  CONSTANT = 0xFFFFCB6B
  VARIABLE = 0xFFFF7A93 # @ivar, @@cvar, $global
  OPERATOR = 0xFF89DDFF
  PLAIN = 0

  KEYWORDS = %w[
    BEGIN END alias and begin break case class def defined? do else elsif end ensure false for if in module
    next nil not or redo rescue retry return self super then true undef unless until when while yield
    __method__ puts print require require_relative attr_reader attr_accessor attr_writer raise loop lambda proc
  ].freeze
  DEFINERS = %w[def class module].freeze
  OPERATORS = '+-*/%=<>!&|^~?'.freeze

  # the bytes the scanner looks for
  SPACE = 32
  HASH = 35
  DOT = 46
  COLON = 58
  AT = 64
  DOLLAR = 36
  BACKSLASH = 92
  UNDERSCORE = 95
  QUOTES = [34, 39, 96].freeze # " ' `
  METHOD_SUFFIXES = [33, 63].freeze # ! ?
  SIGILS = [AT, DOLLAR].freeze
  # the colors a name after def can have before it is known to be one
  NAMEABLE = [PLAIN, CONSTANT].freeze

  def self.tokens(line)
    out = []
    size = line.bytesize
    start = 0
    defining = false # the token after def, class or module is a name
    while start < size
      byte = line.getbyte(start)
      stop = token_end(line, start, byte)
      color = token_color(line, start, stop, byte)
      if color == KEYWORD && DEFINERS.include?(line.byteslice(start, stop - start))
        defining = true
      elsif defining && byte != SPACE
        color = DEFINED if NAMEABLE.include?(color)
        defining = false
      end
      push(out, start, stop, color) if color != PLAIN
      start = stop
    end
    out
  end

  def self.push(out, first, stop, color)
    out << first
    out << stop
    out << color
  end

  # where the token that starts at byte position start ends
  def self.token_end(line, start, byte)
    return line.bytesize if byte == HASH # a comment, to the end of the line
    return string_end(line, start, byte) if QUOTES.include?(byte)
    return number_end(line, start) if digit?(byte)
    return name_end(line, start + 1) if symbol_start?(line, start, byte)
    return name_end(line, start + (byte_at(line, start + 1) == byte ? 2 : 1)) if variable_sigil?(byte)
    return word_end(line, start) if word?(byte)

    start + 1
  end

  def self.token_color(line, start, stop, byte)
    return COMMENT if byte == HASH
    return STRING if QUOTES.include?(byte)
    return NUMBER if digit?(byte)
    return SYMBOL if byte == COLON && stop > start + 1
    return VARIABLE if variable_sigil?(byte)
    return OPERATORS.include?(byte.chr) ? OPERATOR : PLAIN unless word?(byte)

    word_color(line.byteslice(start, stop - start), byte_at(line, start - 1))
  end

  def self.word_color(word, before)
    return SYMBOL if word.end_with?(':') # a hash key
    return KEYWORD if KEYWORDS.include?(word) && before != DOT
    return CONSTANT if upper?(word.getbyte(0))

    PLAIN
  end

  # a name, with a ? or ! of a method or the : of a hash key
  def self.word_end(line, start)
    stop = name_end(line, start)
    stop += 1 if METHOD_SUFFIXES.include?(byte_at(line, stop))
    stop += 1 if byte_at(line, stop) == COLON && byte_at(line, stop + 1) != COLON
    stop
  end

  # a quoted string; a backslash escapes the next byte
  def self.string_end(line, start, quote)
    size = line.bytesize
    i = start + 1
    while i < size
      byte = line.getbyte(i)
      return i + 1 if byte == quote

      i += byte == BACKSLASH ? 2 : 1
    end
    size
  end

  def self.number_end(line, start)
    i = start
    i += 1 while word?(byte_at(line, i)) || (byte_at(line, i) == DOT && digit?(byte_at(line, i + 1)))
    i
  end

  def self.name_end(line, start)
    i = start
    i += 1 while word?(byte_at(line, i))
    i
  end

  # :name, but not the :: of A::B nor the : of a ternary
  def self.symbol_start?(line, start, byte)
    return false unless byte == COLON

    following = byte_at(line, start + 1)
    previous = byte_at(line, start - 1)
    word?(following) && !digit?(following) && previous != COLON && !word?(previous)
  end

  # the byte at index i, 0 outside the line
  def self.byte_at(line, i) = i >= 0 && i < line.bytesize ? line.getbyte(i) : 0

  def self.variable_sigil?(byte) = SIGILS.include?(byte)
  def self.digit?(byte) = byte.between?(48, 57)
  def self.upper?(byte) = byte.between?(65, 90)
  def self.lower?(byte) = byte.between?(97, 122)

  # a letter, digit, underscore or a byte of a UTF-8 character
  def self.word?(byte)
    lower?(byte) || upper?(byte) || digit?(byte) || byte == UNDERSCORE || byte >= 128
  end
end
