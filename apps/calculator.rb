# Calculator: a keypad, a display and the last results. The expression is
# kept in ASCII ("12*(3-1)%") and drawn with the proper signs;
# CalculatorParser evaluates it with Floats, so big numbers never overflow
# an Integer. Percent works as on a pocket calculator: 200+10% is 220.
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
  MIN_DISPLAY_H = 52
  MAX_LENGTH = 48
  HISTORY_W = 220
  WIDE_W = 560 # from this width on, the history has its own column
  HISTORY_BUTTON = [MARGIN + 8, MARGIN + 8, 30, 24].freeze
  HISTORY_KEY = -2 # the hover and pressed index of the history button
  FLASH_TICKS = 12 # how long a key typed on the keyboard lights up, in 10 ms

  # how an operator key is written in the expression
  OPERATOR_CODES = { '÷' => '/', '×' => '*', '–' => '-', '+' => '+', '%' => '%' }.freeze
  # how a character of the expression is drawn
  DISPLAY_SIGNS = { '/' => '÷', '*' => '×', '-' => '–' }.freeze

  NUMBER_CHARS = '0123456789.'.freeze
  PASTABLE_CHARS = '0123456789.,+-*/%()xX'.freeze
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
    @history = CalculatorHistory.new
    @history_open = false
    @hover_history = -1
  end

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    draw_display(canvas)
    if history_covers_keys?
      @history.draw(canvas, history_rect, @hover_history)
    else
      KEY_LABELS.size.times { |index| draw_key(canvas, index) }
      @history.draw(canvas, history_rect, @hover_history) if wide?
    end
  end

  def draw_display(canvas)
    display_w = pad_w - (2 * MARGIN)
    box_h = display_h - MARGIN
    canvas.rrect(MARGIN, MARGIN, display_w, box_h, 12, Theme::FIELD)
    right = MARGIN + display_w - 14
    canvas.clip(MARGIN + 8, MARGIN, display_w - 16, box_h)
    draw_history_button(canvas) unless wide?
    small_line = @showing_result ? "#{pretty(@expression)} =" : live_preview
    draw_right_aligned(canvas, right, MARGIN + 14, small_line, Theme::DIM, Gfx::UI) if box_h >= 80
    big_line = pretty(@showing_result ? @result_text : @expression)
    big_line = '0' if big_line.empty?
    color = big_line == 'Error' ? Theme::ACCENT : Theme::TEXT
    font = biggest_font_for(canvas, big_line, display_w - 28, box_h)
    draw_right_aligned(canvas, right, display_h - 8 - canvas.font_h(font), big_line, color, font)
    canvas.noclip
  end

  def draw_history_button(canvas)
    x, y, w, h = HISTORY_BUTTON
    lit = @history_open || @hover_key == HISTORY_KEY
    canvas.rrect(x, y, w, h, 6, Theme::PANEL) if lit
    canvas.text_center(x, y, w, h, '☰', @history_open ? Theme::ACCENT : Theme::DIM, Gfx::UI)
  end

  # text whose right edge is at right; a long text shows its end
  def draw_right_aligned(canvas, right, y, text, color, font)
    canvas.text(right - canvas.text_w(text, font), y, text, color, font)
  end

  def biggest_font_for(canvas, text, room, box_h)
    return Gfx::HUGE if box_h >= 110 && canvas.text_w(text, Gfx::HUGE) <= room
    return Gfx::TITLE if canvas.text_w(text, Gfx::TITLE) <= room

    Gfx::BOLD
  end

  def draw_key(canvas, index)
    x, y, w, h = key_rect(index)
    return if h < 4 || w < 4

    pressed = [@pressed_key, @flash_key].include?(index)
    color = key_color(index)
    color = Gfx.mix(color, 0xFFFFFFFF, 0.08) if index == @hover_key
    color = Gfx.mix(color, 0xFF000000, 0.25) if pressed
    radius = [12, h / 2, w / 2].min
    canvas.rrect(x, y + 2, w, h, radius, 0x40000000) unless pressed
    offset = pressed ? 2 : 0
    canvas.rrect(x, y + offset, w, h, radius, color)
    label = index == 0 ? clear_label : KEY_LABELS[index]
    font = key_font(h)
    canvas.text_center(x, y + offset, w, h, label, key_text_color(index), font) if h >= canvas.font_h(font)
  end

  # smaller labels on the small keys of a small window
  def key_font(key_h)
    return Gfx::TITLE if key_h >= 34

    key_h >= 20 ? Gfx::BOLD : Gfx::SMALL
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

  # ---- layout: the display takes a quarter of a small window, the gaps shrink ----

  def wide? = width >= WIDE_W
  def pad_w = wide? ? width - HISTORY_W - GAP : width
  def display_h = (height * 26 / 100).clamp(MIN_DISPLAY_H, DISPLAY_H)
  def gap = height >= 360 && pad_w >= 260 ? GAP : 4
  def keypad_top = display_h + gap
  def history_covers_keys? = @history_open && !wide?

  def history_rect
    return [pad_w, MARGIN, width - pad_w - MARGIN, height - (2 * MARGIN)] if wide?

    [MARGIN, keypad_top, width - (2 * MARGIN), height - keypad_top - MARGIN]
  end

  # [x, y, w, h] of a key in the client area
  def key_rect(index)
    cell_w = (pad_w - (2 * MARGIN) - ((GRID_COLUMNS - 1) * gap)) / GRID_COLUMNS
    cell_h = (height - keypad_top - MARGIN - ((GRID_ROWS - 1) * gap)) / GRID_ROWS
    column_span = KEY_COLUMN_SPANS[index]
    row_span = KEY_ROW_SPANS[index]
    [MARGIN + (KEY_COLUMNS[index] * (cell_w + gap)), keypad_top + (KEY_ROWS[index] * (cell_h + gap)),
     (column_span * cell_w) + ((column_span - 1) * gap), (row_span * cell_h) + ((row_span - 1) * gap)]
  end

  # the key under the point, HISTORY_KEY for the history button, -1 for none
  def key_at(x, y)
    return HISTORY_KEY if !wide? && UI.inside?(HISTORY_BUTTON, x, y)
    return -1 if history_covers_keys?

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
    when 'up' then release(event.x, event.y)
    when 'move', 'drag' then hover(event.x, event.y)
    when 'leave' then hover(-1, -1) # the pointer left the window: nothing stays lit
    when 'wheel' then scroll_history(event.wheel)
    end
  end

  def press_key(index)
    @pressed_key = index
    invalidate
  end

  def release(x, y)
    index = key_at(x, y)
    if index == HISTORY_KEY && @pressed_key == HISTORY_KEY
      @history_open = !@history_open
    elsif index >= 0 && index == @pressed_key
      activate(KEY_LABELS[index])
    elsif @pressed_key == -1
      reuse_result(history_row_at(x, y))
    end
    @pressed_key = -1
    invalidate
  end

  def hover(x, y)
    index = key_at(x, y)
    row = history_row_at(x, y)
    return if index == @hover_key && row == @hover_history

    @hover_key = index
    @hover_history = row
    invalidate
  end

  def history_shown? = wide? || @history_open
  def history_row_at(x, y) = history_shown? ? @history.row_at(history_rect, x, y) : -1

  def scroll_history(direction)
    return unless history_shown?

    @history.scroll(direction, history_rect)
    invalidate
  end

  # a result of the history goes into the expression, as if typed
  def reuse_result(row)
    return if row < 0

    continue_from_result(false)
    append(@history.result(row)) unless number_before_cursor?
    @history_open = false
  end

  def number_before_cursor? = !last_char.empty? && (NUMBER_CHARS.include?(last_char) || last_char == ')')

  def key(event)
    return control_key(event.name) if event.ctrl
    return toggle_history if event.name == 'h'

    label = label_for_key(event)
    return if label.empty?

    @flash_key = KEY_LABELS.index(label) || -1
    @flash_until = Port.ticks + FLASH_TICKS
    # Esc always starts over; the AC key and Delete first clear only the number being typed
    event.name == 'esc' ? clear_all : activate(label)
    invalidate
  end

  def toggle_history
    @history_open = !@history_open
    invalidate
  end

  # Ctrl+C copies what the display shows, Ctrl+V types the clipboard's numbers and signs
  def control_key(name)
    case name
    when 'c' then copy_display
    when 'v' then paste(Clipboard.text)
    end
    invalidate
  end

  def copy_display
    Clipboard.text = @showing_result ? @result_text.dup : @expression.dup
    wm.notify("Copied #{Clipboard.text}") unless Clipboard.empty?
  end

  def paste(text)
    text.each_char do |char|
      label = PASTABLE_CHARS.include?(char) ? label_for_char(char) : ''
      activate(label) unless label.empty? || label == '='
    end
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

  # a result such as 1e+22 goes as a whole: "1e+" would mean nothing
  def backspace
    return clear_all if @showing_result

    @expression.chop!
    @expression.chop! while @expression.end_with?('e', 'e+', 'e-')
  end

  # after a result, a digit starts a new calculation and an operator continues with the result
  def continue_from_result(keep_result)
    return unless @showing_result

    @showing_result = false
    # 'Error' doesn't carry on; 1e+22 does, the parser reads it
    @expression = keep_result && @result_text != 'Error' ? @result_text.dup : +''
  end

  def digit(label)
    continue_from_result(false)
    append(label)
  end

  def decimal_point
    continue_from_result(false)
    number = @expression[trailing_number_start, @expression.size]
    return if number.include?('.') || number.include?('e')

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
    @history.add(pretty(@expression), @result_text)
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
    start = digits_start(@expression.size)
    exponent = start
    exponent -= 1 if exponent > 0 && '+-'.include?(@expression[exponent - 1])
    return start unless exponent > 1 && @expression[exponent - 1] == 'e'

    digits_start(exponent - 1) # 1.5e+22: the number begins at its mantissa
  end

  def digits_start(stop)
    start = stop
    start -= 1 while start > 0 && digit_key?(@expression[start - 1])
    start
  end
end

# The last calculations, newest first: what was typed and what came out.
# It draws itself as a list and tells which row is under the pointer.
class CalculatorHistory
  LIMIT = 30
  ROW_H = 46
  HEADER_H = 34
  EMPTY_HINT = 'Click a result to use it again'.freeze

  def initialize
    @expressions = []
    @results = []
    @first = 0
  end

  def add(expression, result)
    return if result == 'Error'

    @expressions.unshift(expression)
    @results.unshift(result)
    @expressions.pop while @expressions.size > LIMIT
    @results.pop while @results.size > LIMIT
    @first = 0
  end

  def result(row) = @results[row]
  def rows_shown(rect) = [(rect[3] - HEADER_H - 6) / ROW_H, 0].max

  def scroll(direction, rect)
    @first = (@first + direction).clamp(0, [@results.size - rows_shown(rect), 0].max)
  end

  def row_at(rect, x, y)
    top = rect[1] + HEADER_H
    return -1 if x < rect[0] || x >= rect[0] + rect[2] || y < top

    row = @first + ((y - top) / ROW_H)
    row < @results.size && row < @first + rows_shown(rect) ? row : -1
  end

  def draw(canvas, rect, hover_row)
    x, y, w, h = rect
    return if h < HEADER_H || w < 60

    canvas.rrect(x, y, w, h, 12, Theme::PANEL)
    canvas.text(x + 14, y + 10, 'History', Theme::DIM, Gfx::SMALL)
    canvas.text(x + 14, y + HEADER_H + 4, EMPTY_HINT, Theme::FAINT, Gfx::SMALL) if @results.empty?
    canvas.clip(x + 6, y + HEADER_H, w - 12, h - HEADER_H - 6)
    rows_shown(rect).times { |offset| draw_row(canvas, rect, @first + offset, hover_row) }
    canvas.noclip
    UI.scrollbar(canvas, x, y + HEADER_H, w, h - HEADER_H, @first, rows_shown(rect), @results.size)
  end

  def draw_row(canvas, rect, row, hover_row)
    return if row >= @results.size

    x = rect[0] + 6
    y = rect[1] + HEADER_H + ((row - @first) * ROW_H)
    w = rect[2] - 12
    canvas.rrect(x, y, w, ROW_H - 4, 8, 0x14FFFFFF) if row == hover_row
    expression = UI.ellipsis(canvas, "#{@expressions[row]} =", w - 20, Gfx::SMALL)
    canvas.text(x + w - 10 - canvas.text_w(expression, Gfx::SMALL), y + 4, expression, Theme::FAINT, Gfx::SMALL)
    result = UI.ellipsis(canvas, @results[row], w - 20, Gfx::BOLD)
    canvas.text(x + w - 10 - canvas.text_w(result, Gfx::BOLD), y + 20, result, Theme::TEXT, Gfx::BOLD)
  end
end

# A recursive-descent parser over the calculator's expressions:
#   sum     = product { ("+" | "-") product }   (a + b% adds b percent of a)
#   product = unary { ("*" | "/") unary | unary }   (2(3) multiplies)
#   unary   = "-" unary | "+" unary | percent
#   percent = primary { "%" }
#   primary = number | "(" sum [")"]
# A missing ")" at the end counts as closed, as on a pocket calculator.
# A number may have an exponent (1e+22), so that a result can be used again.
class CalculatorParser
  NUMBER_CHARS = '0123456789.'.freeze

  def initialize(source)
    @tokens = tokenize(source)
    @position = 0
    @percent = false       # the primary just parsed had a % after it
    @lone_percent = false  # the product just parsed was only that: 10%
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
      if NUMBER_CHARS.include?(char) || exponent_part?(number, char)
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

  # the e of 1e+22, or the sign after it
  def exponent_part?(number, char)
    return !number.empty? && !number.include?('e') if char == 'e'

    number.end_with?('e') && '+-'.include?(char)
  end

  # the next token, or '' at the end
  def peek = @position < @tokens.size ? @tokens[@position] : ''

  def advance
    token = peek
    @position += 1
    token
  end

  def number?(token) = !token.empty? && NUMBER_CHARS.include?(token[0])

  # 200 + 10% is 220 and 200 - 10% is 180: a percentage added or taken
  # away is a share of what stands before it
  def parse_sum
    value = parse_product
    while %w[+ -].include?(peek)
      sign = advance == '+' ? 1.0 : -1.0
      term = parse_product
      term *= value if @lone_percent
      value += sign * term
    end
    value
  end

  def parse_product
    value = parse_unary
    lone_percent = @percent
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
        @lone_percent = lone_percent
        return value
      end
      lone_percent = false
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
    @percent = false
    while peek == '%'
      advance
      value /= 100.0
      @percent = true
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
    valid = number?(token) && token.count('.') <= 1 && token != '.' && !token.end_with?('e', '+', '-')
    raise ArgumentError, "expected a number, got #{token}" unless valid

    token.to_f
  end
end
