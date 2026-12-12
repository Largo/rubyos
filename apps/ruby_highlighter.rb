# Colors one line of Ruby for the Code editor. It scans the bytes of the
# line and answers a flat Array of Integers, three per token:
# first byte, byte after the last, color. What no token covers is plain text.
#
# What spans lines is carried from line to line as a state: '' in plain
# code, COMMENT_STATE inside =begin ... =end, a quote character inside a
# string left open, or "<" and the closing word inside a heredoc. tokens
# takes the state the line starts in; state_after tells the one it ends in
# (HighlightStates keeps them for a whole text).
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
  COMMENT_STATE = '='.freeze
  HEREDOC_STATE = '<'.freeze
  OPERATORS = '+-*/%=<>!&|^~?'.freeze

  # the bytes the scanner looks for
  SPACE = 32
  HASH = 35
  LESS_THAN = 60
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

  def self.tokens(line, state = '')
    out = []
    @state = state
    start = line_start(line, state, out)
    defining = false # the token after def, class or module is a name
    size = line.bytesize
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

  # the state after the line that tokens colored last
  def self.state_after = @state

  # The state the next line starts in. Most lines have nothing that could
  # open or close anything, and are not scanned at all.
  def self.next_state(line, state)
    return state if state.empty? && !line.include?('"') && !line.include?("'") && !line.include?('`') &&
                    !line.include?('<<') && !line.start_with?('=begin')

    tokens(line, state)
    @state
  end

  # Colors what the state carried into the line covers, and answers the
  # byte where plain code begins again (the size of the line when nowhere).
  def self.line_start(line, state, out)
    size = line.bytesize
    return line.start_with?('=begin') ? block_comment(line, out, COMMENT_STATE) : 0 if state.empty?
    return block_comment(line, out, line.start_with?('=end') ? '' : state) if state == COMMENT_STATE
    return heredoc_line(line, state, out) if state.start_with?(HEREDOC_STATE)

    closing = closing_quote(line, 0, state.getbyte(0))
    push(out, 0, closing < 0 ? size : closing + 1, STRING)
    @state = '' if closing >= 0
    closing < 0 ? size : closing + 1
  end

  def self.block_comment(line, out, state)
    push(out, 0, line.bytesize, COMMENT)
    @state = state
    line.bytesize
  end

  def self.heredoc_line(line, state, out)
    push(out, 0, line.bytesize, STRING)
    @state = '' if line.strip == state.byteslice(1, state.bytesize - 1)
    line.bytesize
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
    return heredoc_opener_end(line, start) if heredoc_opener?(line, start, byte)
    return number_end(line, start) if digit?(byte)
    return name_end(line, start + 1) if symbol_start?(line, start, byte)
    return name_end(line, start + (byte_at(line, start + 1) == byte ? 2 : 1)) if variable_sigil?(byte)
    return word_end(line, start) if word?(byte)

    start + 1
  end

  def self.token_color(line, start, stop, byte)
    return COMMENT if byte == HASH
    return STRING if QUOTES.include?(byte) || heredoc_opener?(line, start, byte)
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

  # A quoted string. One without its closing quote goes on in the next
  # lines: the state after the line is its quote.
  def self.string_end(line, start, quote)
    closing = closing_quote(line, start + 1, quote)
    return closing + 1 if closing >= 0

    @state = quote.chr
    line.bytesize
  end

  # where the quote that closes a string is, looking from byte position
  # from on, or -1; a backslash escapes the next byte
  def self.closing_quote(line, from, quote)
    size = line.bytesize
    i = from
    while i < size
      byte = line.getbyte(i)
      return i if byte == quote

      i += byte == BACKSLASH ? 2 : 1
    end
    -1
  end

  # <<~NAME, <<-NAME or <<NAME, the name in capitals and maybe in quotes
  # (x << y and list << CONSTANT have a space and are not taken for one)
  def self.heredoc_opener?(line, start, byte)
    return false unless byte == LESS_THAN && byte_at(line, start + 1) == LESS_THAN

    name_start = heredoc_name_start(line, start)
    first = byte_at(line, name_start)
    upper?(first) || first == UNDERSCORE
  end

  def self.heredoc_name_start(line, start)
    i = start + 2
    i += 1 if [126, 45].include?(byte_at(line, i)) # ~ -
    i += 1 if QUOTES.include?(byte_at(line, i))
    i
  end

  # colors the opener and makes the lines after this one a heredoc
  def self.heredoc_opener_end(line, start)
    name_start = heredoc_name_start(line, start)
    stop = name_end(line, name_start)
    @state = HEREDOC_STATE + line.byteslice(name_start, stop - name_start)
    stop += 1 if QUOTES.include?(byte_at(line, stop))
    stop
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

# The state each line of a text starts in (see RubyHighlighter), kept
# between redraws. After an edit only the lines from the edited one on are
# looked at again, and only as far as the screen shows.
class HighlightStates
  def initialize
    @states = ['']
  end

  # the text changed in line_index or below it
  def changed_from(line_index)
    keep = [line_index + 1, 1].max
    @states.pop while @states.size > keep
  end

  # the state line_index starts in; lines is the whole text
  def at(lines, line_index)
    while @states.size <= line_index
      known = @states.size - 1
      @states << RubyHighlighter.next_state(lines[known], @states[known])
    end
    @states[line_index]
  end
end
