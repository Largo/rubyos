# Calculator: a keypad and a display. The expression is kept in ASCII
# ("12*(3-1)%") and drawn with the proper signs; CalculatorParser
# evaluates it with Floats, so big numbers never overflow an Integer.
class Calculator < App
  # the keypad, 4 columns by 6 rows: label, column, row, column span, row span
  KEY_LABELS = ['AC', '⌫', '%', '÷', '(', ')', '±', '×', '7', '8', '9', '–',
                '4', '5', '6', '+', '1', '2', '3', '=', '0', '.'].freeze
  KEY_COLUMNS = [0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 2].freeze
  KEY_ROWS = [0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5].freeze
  KEY_COLUMN_SPANS = [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1].freeze
  KEY_ROW_SPANS = [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1, 1].freeze
  GRID_COLUMNS = 4
  GRID_ROWS = 6

  MARGIN = 16
  GAP = 10
  DISPLAY_H = 136
  MAX_LENGTH = 48
  FLASH_TICKS = 12 # how long a key typed on the keyboard lights up, in 10 ms

  # how an operator key is written in the expression
  OPERATOR_CODES = { '÷' => '/', '×' => '*', '–' => '-', '+' => '+', '%' => '%' }.freeze
  # how a character of the expression is drawn
  DISPLAY_SIGNS = { '/' => '÷', '*' => '×', '-' => '–' }.freeze

  NUMBER_CHARS = '0123456789.'.freeze
  BINARY_OPERATORS = %w[+ - * /].freeze

  DIGIT_COLOR = 0xFF2A2C3A
  FUNCTION_COLOR = 0xFF22232E
  OPERATOR_COLOR = 0xFF33283A

  def title = 'Calculator'
  def icon_glyph = '±'
  def icon_color = 0xFFF59E0B
  def initial_size = [340, 520]

  def initialize
    super
    @expression = +''
    @result_text = ''
    @showing_result = false
    @hover_key = -1
    @pressed_key = -1
    @flash_key = -1
    @flash_until = 0
  end

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    draw_display(canvas)
    KEY_LABELS.size.times { |index| draw_key(canvas, index) }
  end

  def draw_display(canvas)
    canvas.rrect(MARGIN, MARGIN, canvas.w - (2 * MARGIN), DISPLAY_H - MARGIN, 12, Theme::FIELD)
    right = canvas.w - (2 * MARGIN)
    canvas.clip(MARGIN + 8, MARGIN, canvas.w - (2 * MARGIN) - 16, DISPLAY_H - MARGIN)
    small_line = @showing_result ? "#{pretty(@expression)} =" : live_preview
    draw_right_aligned(canvas, right, MARGIN + 14, small_line, Theme::DIM, Gfx::UI)
    big_line = pretty(@showing_result ? @result_text : @expression)
    big_line = '0' if big_line.empty?
    color = big_line == 'Error' ? Theme::ACCENT : Theme::TEXT
    font = biggest_font_for(canvas, big_line, right - MARGIN - 8)
    draw_right_aligned(canvas, right, DISPLAY_H - 8 - canvas.font_h(font), big_line, color, font)
    canvas.noclip
  end

  # text whose right edge is at right; a long text shows its end
  def draw_right_aligned(canvas, right, y, text, color, font)
    canvas.text(right - canvas.text_w(text, font), y, text, color, font)
  end

  def biggest_font_for(canvas, text, room)
    return Gfx::HUGE if canvas.text_w(text, Gfx::HUGE) <= room
    return Gfx::TITLE if canvas.text_w(text, Gfx::TITLE) <= room

    Gfx::BOLD
  end

  def draw_key(canvas, index)
    x, y, w, h = key_rect(index)
    pressed = [@pressed_key, @flash_key].include?(index)
    color = key_color(index)
    color = Gfx.mix(color, 0xFFFFFFFF, 0.08) if index == @hover_key
    color = Gfx.mix(color, 0xFF000000, 0.25) if pressed
    canvas.rrect(x, y + 2, w, h, 12, 0x40000000) unless pressed
    offset = pressed ? 2 : 0
    canvas.rrect(x, y + offset, w, h, 12, color)
    label = index == 0 ? clear_label : KEY_LABELS[index]
    canvas.text_center(x, y + offset, w, h, label, key_text_color(index), Gfx::TITLE)
  end

  def key_color(index)
    label = KEY_LABELS[index]
    return Theme::ACCENT if label == '='
    return OPERATOR_COLOR if OPERATOR_CODES.key?(label) && label != '%'
    return DIGIT_COLOR if digit_key?(label)

    FUNCTION_COLOR
  end

  def key_text_color(index)
    label = KEY_LABELS[index]
    return 0xFFFFFFFF if label == '='
    return 0xFFFF7A9C if OPERATOR_CODES.key?(label) && label != '%'
    return Theme::TEXT if digit_key?(label) || label == 'AC'

    Theme::DIM
  end

  def digit_key?(label) = label.size == 1 && NUMBER_CHARS.include?(label)

  # AC clears everything; C only the number being typed
  def clear_label = !@showing_result && trailing_number_start < @expression.size ? 'C' : 'AC'

  def keypad_top = DISPLAY_H + GAP

  # [x, y, w, h] of a key in the client area
  def key_rect(index)
    cell_w = (width - (2 * MARGIN) - ((GRID_COLUMNS - 1) * GAP)) / GRID_COLUMNS
    cell_h = (height - keypad_top - MARGIN - ((GRID_ROWS - 1) * GAP)) / GRID_ROWS
    column_span = KEY_COLUMN_SPANS[index]
    row_span = KEY_ROW_SPANS[index]
    [MARGIN + (KEY_COLUMNS[index] * (cell_w + GAP)), keypad_top + (KEY_ROWS[index] * (cell_h + GAP)),
     (column_span * cell_w) + ((column_span - 1) * GAP), (row_span * cell_h) + ((row_span - 1) * GAP)]
  end

  def key_at(x, y)
    KEY_LABELS.size.times do |index|
      left, top, w, h = key_rect(index)
      return index if x >= left && y >= top && x < left + w && y < top + h
    end
    -1
  end

  # the expression with ×, ÷ and – for *, / and -
  def pretty(expression)
    out = +''
    expression.each_char { |char| out << DISPLAY_SIGNS.fetch(char, char) }
    out
  end

  # "= 42" while typing, when the expression has an operator and a value
  def live_preview
    return '' unless @expression.match?(%r{.[-+*/%]}) # not for a lone -5

    value = CalculatorParser.new(@expression).evaluate
    "= #{Calculator.format_number(value)}"
  rescue StandardError
    ''
  end

  # 42 rather than 42.0, and at most 10 significant digits otherwise
  def self.format_number(value)
    raise ArgumentError, 'not a number' if value.nan? || value.infinite?
    return value.round.to_s if value.abs < 1e15 && value == value.round

    format('%.10g', value)
  end

  # ---- events ----

  def mouse(event)
    case event.kind
    when 'down' then press_key(key_at(event.x, event.y))
    when 'up' then release_key(key_at(event.x, event.y))
    when 'move', 'drag' then hover_key(key_at(event.x, event.y))
    end
  end

  def press_key(index)
    @pressed_key = index
    invalidate
  end

  def release_key(index)
    activate(KEY_LABELS[index]) if index >= 0 && index == @pressed_key
    @pressed_key = -1
    invalidate
  end

  def hover_key(index)
    return if index == @hover_key

    @hover_key = index
    invalidate
  end

  def key(event)
    label = label_for_key(event)
    return if label.empty?

    @flash_key = KEY_LABELS.index(label) || -1
    @flash_until = Port.ticks + FLASH_TICKS
    # Esc always starts over; the AC key and Delete first clear only the number being typed
    event.name == 'esc' ? clear_all : activate(label)
    invalidate
  end

  # the keypad label a key press stands for, or ''
  def label_for_key(event)
    case event.name
    when 'enter' then '='
    when 'backspace' then '⌫'
    when 'esc', 'delete' then 'AC'
    else label_for_char(event.name == '/' && event.char.empty? ? '/' : event.char) # the keypad's / has no char
    end
  end

  def label_for_char(char)
    case char
    when '0'..'9', '.', '(', ')', '+', '%' then char
    when ',' then '.'
    when '-' then '–'
    when '*', 'x', 'X' then '×'
    when '/' then '÷'
    when '=' then '='
    else ''
    end
  end

  def tick
    return if @flash_key < 0 || Port.ticks < @flash_until

    @flash_key = -1
    invalidate
  end

  # ---- what the keys do ----

  def activate(label)
    case label
    when 'AC' then clear_label == 'C' ? clear_entry : clear_all
    when '⌫' then backspace
    when '=' then evaluate
    when '±' then toggle_sign
    when '(' then open_parenthesis
    when ')' then close_parenthesis
    when '.' then decimal_point
    else
      OPERATOR_CODES.key?(label) ? operator(OPERATOR_CODES[label]) : digit(label)
    end
    invalidate
  end

  def clear_all
    @expression = +''
    @showing_result = false
  end

  def clear_entry
    @expression = @expression[0, trailing_number_start]
  end

  def backspace
    if @showing_result
      clear_all
    else
      @expression.chop!
    end
  end

  # after a result, a digit starts a new calculation and an operator continues with the result
  def continue_from_result(keep_result)
    return unless @showing_result

    @showing_result = false
    # 'Error' and '1e+22' can't be typed, so they don't carry on
    @expression = keep_result && @result_text.match?(/\A-?[0-9.]+\z/) ? +@result_text : +''
  end

  def digit(label)
    continue_from_result(false)
    append(label)
  end

  def decimal_point
    continue_from_result(false)
    number = @expression[trailing_number_start, @expression.size]
    return if number.include?('.')

    append(number.empty? ? '0.' : '.')
  end

  # a second operator replaces the ones before it; a minus at the start,
  # after "(" or after × and ÷ is the sign of the next number instead
  def operator(code)
    continue_from_result(true)
    return append(code) if code == '-' && ['', '(', '*', '/'].include?(last_char)

    @expression.chop! while binary_operator?(last_char)
    return if last_char.empty? || last_char == '('

    append(code)
  end

  def open_parenthesis
    continue_from_result(false)
    append('(')
  end

  def close_parenthesis
    return if @showing_result || @expression.count('(') <= @expression.count(')')
    return if last_char == '(' || binary_operator?(last_char)

    append(')')
  end

  # flips the sign of the number being typed: 5 → -5, 2×-5 → 2×5, 7-5 → 7+5
  def toggle_sign
    continue_from_result(true)
    start = trailing_number_start
    before = start > 0 ? @expression[start - 1] : ''
    if before == '-' && sign_at?(start - 1)
      replace_char(start - 1, '')
    elsif before == '-'
      replace_char(start - 1, '+')
    elsif before == '+' && !sign_at?(start - 1)
      replace_char(start - 1, '-')
    elsif @expression.size < MAX_LENGTH
      @expression = "#{@expression[0, start]}-#{@expression[start, @expression.size]}"
    end
  end

  # true when the + or - at index is a sign, not an operator between two values
  def sign_at?(index)
    index == 0 || @expression[index - 1] == '(' || binary_operator?(@expression[index - 1])
  end

  # the character at index replaced by text
  def replace_char(index, text)
    @expression = @expression[0, index] + text + @expression[index + 1, @expression.size]
  end

  def evaluate
    return if @showing_result || @expression.empty?

    @result_text = Calculator.format_number(CalculatorParser.new(@expression).evaluate)
    @showing_result = true
  rescue StandardError
    @result_text = 'Error'
    @showing_result = true
  end

  def last_char = @expression.empty? ? '' : @expression[-1]

  def binary_operator?(char) = BINARY_OPERATORS.include?(char)

  def append(text)
    @expression << text if @expression.size < MAX_LENGTH
  end

  # where the number at the end of the expression begins (its size when there is none)
  def trailing_number_start
    start = @expression.size
    start -= 1 while start > 0 && digit_key?(@expression[start - 1])
    start
  end
end

# A recursive-descent parser over the calculator's expressions:
#   sum     = product { ("+" | "-") product }
#   product = unary { ("*" | "/") unary | unary }   (2(3) multiplies)
#   unary   = "-" unary | "+" unary | percent
#   percent = primary { "%" }
#   primary = number | "(" sum [")"]
# A missing ")" at the end counts as closed, as on a pocket calculator.
class CalculatorParser
  NUMBER_CHARS = '0123456789.'.freeze

  def initialize(source)
    @tokens = tokenize(source)
    @position = 0
  end

  def evaluate
    value = parse_sum
    raise ArgumentError, "unexpected #{peek}" unless peek.empty?

    value
  end

  private

  def tokenize(source)
    tokens = []
    number = +''
    source.each_char do |char|
      if NUMBER_CHARS.include?(char)
        number << char
      else
        tokens << number unless number.empty?
        number = +''
        raise ArgumentError, "unknown sign #{char}" unless '+-*/%()'.include?(char)

        tokens << char
      end
    end
    tokens << number unless number.empty?
    tokens
  end

  # the next token, or '' at the end
  def peek = @position < @tokens.size ? @tokens[@position] : ''

  def advance
    token = peek
    @position += 1
    token
  end

  def number?(token) = !token.empty? && NUMBER_CHARS.include?(token[0])

  def parse_sum
    value = parse_product
    value = advance == '+' ? value + parse_product : value - parse_product while %w[+ -].include?(peek)
    value
  end

  def parse_product
    value = parse_unary
    loop do
      token = peek
      if token == '*'
        advance
        value *= parse_unary
      elsif token == '/'
        advance
        value = divide(value, parse_unary)
      elsif token == '(' || number?(token)
        value *= parse_unary
      else
        return value
      end
    end
  end

  def divide(dividend, divisor)
    raise ZeroDivisionError, 'divided by 0' if divisor == 0.0

    dividend / divisor
  end

  def parse_unary
    token = peek
    if token == '-'
      advance
      return -parse_unary
    end
    if token == '+'
      advance
      return parse_unary
    end
    parse_percent
  end

  def parse_percent
    value = parse_primary
    while peek == '%'
      advance
      value /= 100.0
    end
    value
  end

  def parse_primary
    token = advance
    if token == '('
      value = parse_sum
      closing = advance
      raise ArgumentError, 'expected )' unless closing == ')' || closing.empty?

      return value
    end
    valid = number?(token) && token.count('.') <= 1 && token != '.'
    raise ArgumentError, "expected a number, got #{token}" unless valid

    token.to_f
  end
end
