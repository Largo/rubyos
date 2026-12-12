# The right pane of X-ray: one scrolling text about a method (its signature,
# its Ruby, the C Spinel emitted) or about a class. Each row has a kind that
# decides how it is drawn, and a gutter: the line number in the Ruby file.
class XrayListing
  HEADING = 0
  NOTE = 1
  TYPES = 2 # a signature or an instance variable: untyped is drawn red
  CODE = 3  # Ruby or C, colored
  LINE_H = 18
  PAD = 14
  GUTTER_CHARS = 5
  UNTYPED = 'untyped'.freeze
  UNTYPED_COLOR = 0xFFFF6B6B

  def initialize
    @columns = 80
    @char_w = UI.mono_w
    clear
  end

  def clear
    @texts = []
    @gutters = []
    @kinds = []
  end

  def size = @texts.size

  # @rbs (Integer) -> Integer
  def rows_in(height) = [(height - PAD) / LINE_H, 1].max

  # how many characters of code fit in a pane w pixels wide
  # @rbs (Integer) -> Integer
  def fit(w)
    @columns = [(w - (2 * PAD) - (GUTTER_CHARS * @char_w) - 12) / @char_w, 16].max
  end

  # ---- what it shows ----

  # @rbs (XrayMethod, Array[Integer]) -> void
  def show_method(method, body)
    clear
    heading('Signature, as Spinel inferred it')
    wrapped('', method.signature.empty? ? '(none recorded)' : method.signature, TYPES)
    note('untyped: a boxed value whose type is checked while the kernel runs.') unless method.typed?
    heading("Ruby  •  #{method.file}")
    method.ruby_lines(body).each_with_index { |line, index| wrapped((method.first_line + index).to_s, line, CODE) }
    heading('C, as Spinel emitted it  •  on the left the Ruby line it came from')
    method.c_lines(body).each { |line| c_line(line) }
  end

  # @rbs (XrayClass, Array[String]) -> void
  def show_class(klass, ivars)
    clear
    heading("#{klass.kind} #{klass.name}")
    note("#{klass.method_count} methods compiled, #{klass.typed_count} of them fully typed")
    note("#{Xray.bytes_text(klass.code_bytes)} of #{XrayData.target} machine code") if XrayData.sizes_known?
    heading('Instance variables, as Spinel typed them')
    note('none') if ivars.empty?
    ivars.each { |ivar| wrapped('', ivar, TYPES) }
    heading('Reading the list')
    wrapped('', 'A red dot: a parameter or the return value is untyped. Spinel boxes such a value ' \
                'and checks its type while the kernel runs.', NOTE)
    wrapped('', 'inline: Spinel told the C compiler to put the method into its callers, so it has ' \
                'no machine code of its own.', NOTE)
  end

  # ---- drawing ----

  # @rbs (Canvas, Integer, Integer, Integer, Integer, Integer) -> void
  def draw(canvas, x, y, w, h, first)
    canvas.clip(x, y, w, h)
    code_x = x + PAD + (GUTTER_CHARS * @char_w) + 12
    row = first
    row_y = y + (PAD / 2)
    while row < @texts.size && row_y < y + h
      draw_row(canvas, x + PAD, code_x, row_y, w, row)
      row += 1
      row_y += LINE_H
    end
    canvas.noclip
    UI.scrollbar(canvas, x, y, w, h, first, rows_in(h), @texts.size)
  end

  private

  def heading(text)
    add('', '', NOTE) unless @texts.empty?
    add('', text, HEADING)
  end

  def note(text) = add('', text, NOTE)

  def add(gutter, text, kind)
    @gutters << gutter
    @texts << text
    @kinds << kind
  end

  # a line of the C: the Ruby line number, a tab, the code
  def c_line(line)
    tab = line.index("\t").to_i
    wrapped(line[0, tab], line[tab + 1, line.length].to_s, CODE)
  end

  # adds the line, broken where it is longer than the pane; what follows
  # the break is indented a little more
  def wrapped(gutter, line, kind)
    indent = [line.length - line.lstrip.length, @columns / 2].min
    pieces = []
    UI.wrap_line(line.lstrip, [@columns - indent - 2, 8].max, pieces)
    pieces.each_with_index do |piece, index|
      add(index == 0 ? gutter : '', (' ' * (index == 0 ? indent : indent + 2)) + piece, kind)
    end
  end

  # @rbs (Canvas, Integer, Integer, Integer, Integer, Integer) -> void
  def draw_row(canvas, x, code_x, y, w, row)
    text = @texts[row]
    case @kinds[row]
    when HEADING
      canvas.text(x, y, text, Theme.accent_light, Gfx::BOLD)
      canvas.fill(x, y + LINE_H - 1, w - (2 * PAD), 1, Theme::BORDER)
    when NOTE then canvas.text(x, y + 1, text, Theme::DIM, Gfx::SMALL)
    when TYPES then draw_types(canvas, x, y, text)
    else
      canvas.text(x, y, @gutters[row].rjust(GUTTER_CHARS), Theme::FAINT, Gfx::MONO)
      draw_code(canvas, code_x, y, text)
    end
  end

  # @rbs (Canvas, Integer, Integer, String) -> void
  def draw_types(canvas, x, y, text)
    rest = text
    while rest.include?(UNTYPED)
      at = rest.index(UNTYPED).to_i
      x = canvas.text(x, y, rest[0, at], Theme::TEXT, Gfx::MONO)
      x = canvas.text(x, y, UNTYPED, UNTYPED_COLOR, Gfx::MONO)
      rest = rest[at + UNTYPED.length, rest.length].to_s
    end
    canvas.text(x, y, rest, Theme::TEXT, Gfx::MONO)
  end

  # The highlighter of the Code editor colors the C as well: keywords,
  # numbers and strings look alike in both.
  # @rbs (Canvas, Integer, Integer, String) -> void
  def draw_code(canvas, x, y, line)
    tokens = RubyHighlighter.tokens(line, '')
    at = 0
    index = 0
    while index < tokens.size
      x = canvas.text(x, y, line.byteslice(at, tokens[index] - at), Theme::TEXT, Gfx::MONO) if tokens[index] > at
      piece = line.byteslice(tokens[index], tokens[index + 1] - tokens[index])
      x = canvas.text(x, y, piece, tokens[index + 2], Gfx::MONO)
      at = tokens[index + 1]
      index += 3
    end
    canvas.text(x, y, line.byteslice(at, line.bytesize - at), Theme::TEXT, Gfx::MONO) if at < line.bytesize
  end
end
