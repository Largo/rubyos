# Code: a Ruby editor. F5 runs the buffer in Fluxpinel and shows what it
# printed, its value or its error in the output pane below the text.
# apps/text_buffer.rb holds the text, apps/ruby_highlighter.rb colors it.

# what Ctrl+C and Ctrl+X copied, shared by all Code windows
module CodeClipboard
  @text = +''

  def self.text = @text

  def self.text=(text)
    @text = text
  end
end

class Code < App
  TOOLBAR_H = 52
  OUTPUT_H = 168
  OUTPUT_HEADER_H = 30
  LINE_H = 18
  MARGIN = 16
  TEXT_PAD = 8 # between the gutter and the text, and above the first line
  BUTTON_H = 30
  ITEM_H = 30 # a row of the file list
  BLINK_TICKS = 53 # half a blink, in 10 ms ticks

  EDITOR_BG = 0xFF181922
  GUTTER_BG = 0xFF15161E
  CURRENT_LINE = 0x0DFFFFFF
  ERROR_LINE = 0x30FF5370
  ERROR = 0xFFFF6B7A
  ERROR_DETAIL = 0xFFB08A92

  # the toolbar buttons
  BUTTON_LABELS = ['▶  Run', 'Save', 'Open  ▼', 'New'].freeze
  BUTTON_WIDTHS = [84, 64, 84, 60].freeze
  RUN = 0
  SAVE = 1
  OPEN = 2
  NEW = 3

  def title = 'Code'
  def icon_glyph = '{}'
  def icon_color = 0xFF5B6CFF
  def initial_size = [780, 540]

  def initialize
    super
    @char_w = Gfx.font(Gfx::MONO).metrics[Gfx.glyph(77) * 6] # the advance of 'M'; MONO is fixed width
    @buffer = TextBuffer.new('')
    @file_name = 'untitled.rb'
    @ruby = true # Ruby is colored, other text is not
    @saved_version = @buffer.version
    @scroll_line = 0
    @scroll_column = 0
    @output = OutputLog.new
    @error_line = -1
    @status = 'Press F5 to run'
    @hot_button = -1
    @pressed_button = -1
    @files_open = false
    @hot_file = -1
    @selecting = false
    @run_requested = false
    @run_ready = false
    @blink_start = 0
    @blink_on = true
    @full_redraw = true
    @focused = false
    open_file('hello.rb') if RubyOS.files.exist?('hello.rb')
  end

  # ---- files ----

  def open_file(name)
    return unless RubyOS.files.exist?(name)

    load_text(name, RubyOS.files.read(name))
  end

  # Another file replaces the buffer; unsaved changes are saved first so
  # that nothing is lost without asking.
  def load_text(name, text)
    save if modified?
    @buffer = TextBuffer.new(text)
    @file_name = name
    @ruby = name.end_with?('.rb')
    @saved_version = @buffer.version
    @scroll_line = 0
    @scroll_column = 0
    @error_line = -1
    @files_open = false
    changed
  end

  def save
    RubyOS.files[@file_name] = @buffer.text
    @saved_version = @buffer.version
    RubyOS.wm.notify("Saved #{@file_name}")
    changed
  end

  def new_buffer
    save if modified? # first, so that unused_name sees the saved file
    load_text(unused_name, '')
    @status = 'New file'
  end

  # untitled.rb, or untitled2.rb... when that one exists
  def unused_name
    name = 'untitled.rb'
    number = 2
    while RubyOS.files.exist?(name)
      name = "untitled#{number}.rb"
      number += 1
    end
    name
  end

  def modified? = @buffer.version != @saved_version

  # the files the Open list shows, Ruby files first
  def listed_files
    names = RubyOS.files.names
    names.select { |name| name.end_with?('.rb') } + names.reject { |name| name.end_with?('.rb') }
  end

  # ---- running the buffer ----

  def request_run
    @run_requested = true
    @status = 'Running…  Ctrl+C stops it'
    changed
  end

  # The run waits one frame so that "Running…" is on the screen while it runs.
  def tick
    if @run_ready
      @run_requested = false
      @run_ready = false
      run_buffer
    end
    tick_blink
  end

  def run_buffer
    @output.clear
    @output.columns = [(width - (2 * MARGIN)) / @char_w, 20].max
    @error_line = -1
    outcome = 'Ran'
    previous_sink = RubyOS.stdout_sink
    RubyOS.stdout_sink = self
    started = Port.ticks
    begin
      result = Fluxpinel.run(@buffer.text)
      RubyOS.wm.drain_stdout
      @output.add("=> #{result.inspect}", Theme::GREEN)
    rescue Interrupt => e # Ctrl+C: what the program printed so far stays
      RubyOS.wm.drain_stdout
      @output.add("Interrupt: #{e.message}", Theme::YELLOW)
      outcome = 'Stopped'
    # Not Exception itself, but everything user code can raise: a SyntaxError is a
    # ScriptError, deep recursion a SystemStackError, `exit` a SystemExit. Any of
    # them left uncaught would end the kernel.
    rescue StandardError, ScriptError, SystemStackError, NoMemoryError, SystemExit, SignalException => e
      RubyOS.wm.drain_stdout
      show_error(e.class.to_s, e.message)
      outcome = 'Failed'
    ensure
      RubyOS.stdout_sink = previous_sink
    end
    @status = "#{outcome} #{@file_name} #{outcome == 'Stopped' ? 'after' : 'in'} #{(Port.ticks - started) * 10} ms"
    changed
  end

  # the first line of the message in red; a SyntaxError adds the source around the error
  def show_error(class_name, message)
    lines = message.split("\n")
    @output.add("#{class_name}: #{lines[0]}", ERROR)
    lines.drop(1).each { |line| @output.add(line, ERROR_DETAIL) }
    found = message.match(/\(eval\):(\d+)/)
    return unless found

    @error_line = (found[1].to_i - 1).clamp(0, @buffer.line_count - 1)
    @buffer.move_to(@error_line, @buffer.line(@error_line).length)
    scroll_to_cursor
  end

  # what puts printed while the buffer ran
  def write(text)
    @output.write(text)
  end

  # ---- the keyboard ----

  def key(event)
    version = @buffer.version
    if event.ctrl
      control_key(event.name)
    elsif !edited?(event) && !moved?(event.name, event.shift)
      type(event.char)
    end
    @error_line = -1 if @buffer.version != version # the line may have moved
    scroll_to_cursor
    @blink_start = Port.ticks
    changed
  end

  def control_key(name)
    case name
    when 's' then save
    when 'n' then new_buffer
    when 'a' then @buffer.select_all
    when 'c' then copy
    when 'x' then cut
    when 'v' then @buffer.insert(CodeClipboard.text) unless CodeClipboard.text.empty?
    when 'z' then undo
    when 'home' then @buffer.move_to(0, 0)
    when 'end' then @buffer.move_to(@buffer.line_count, 1 << 30)
    end
  end

  # answers true when the key was one of the editing keys
  def edited?(event)
    case event.name
    when 'f5' then request_run
    when 'enter' then @buffer.newline
    when 'tab' then event.shift ? @buffer.outdent : @buffer.tab
    when 'backspace' then @buffer.backspace
    when 'delete' then @buffer.delete_forward
    when 'esc' then @files_open = false
    else return false
    end
    true
  end

  def moved?(name, shift)
    case name
    when 'left' then @buffer.move_left(selecting: shift)
    when 'right' then @buffer.move_right(selecting: shift)
    when 'up' then @buffer.move_vertically(-1, selecting: shift)
    when 'down' then @buffer.move_vertically(1, selecting: shift)
    when 'pgup' then page(-1, shift)
    when 'pgdn' then page(1, shift)
    when 'home' then @buffer.move_home(selecting: shift)
    when 'end' then @buffer.move_end(selecting: shift)
    else return false
    end
    true
  end

  def undo
    if @buffer.can_undo?
      @buffer.undo
    else
      @status = 'Nothing to undo'
    end
  end

  def type(char)
    return if char.empty?

    @buffer.insert(char)
    @buffer.dedent_closer
  end

  def page(direction, shift)
    @buffer.move_vertically(direction * visible_lines, selecting: shift)
    @scroll_line = (@scroll_line + (direction * visible_lines)).clamp(0, max_scroll)
  end

  def copy
    CodeClipboard.text = @buffer.selected_text if @buffer.selection?
  end

  def cut
    return unless @buffer.selection?

    copy
    @buffer.erase_selection
  end

  # ---- the mouse ----

  def mouse(event)
    case event.kind
    when 'move' then hover(event.x, event.y)
    when 'down' then press(event)
    when 'drag' then drag(event.x, event.y)
    when 'up' then release(event.x, event.y)
    when 'wheel' then wheel(event)
    end
  end

  def hover(x, y)
    button = @files_open ? -1 : button_at(x, y)
    file = @files_open ? file_at(x, y) : -1
    return if button == @hot_button && file == @hot_file

    @hot_button = button
    @hot_file = file
    changed
  end

  def press(event)
    return press_file_list(event.x, event.y) if @files_open

    @pressed_button = button_at(event.x, event.y)
    if @pressed_button < 0 && in_editor?(event.x, event.y)
      line, column = position_at(event.x, event.y)
      @buffer.move_to(line, column)
      @buffer.select_word if event.clicks == 2
      @selecting = true
      @blink_start = Port.ticks
    end
    changed
  end

  def press_file_list(x, y)
    index = file_at(x, y)
    if index >= 0
      open_file(shown_files[index])
    else
      @files_open = false
    end
    @hot_file = -1
    changed
  end

  def drag(x, y)
    return unless @selecting

    line, column = position_at(x, y)
    @buffer.move_to(line, column, selecting: true)
    scroll_to_cursor
    changed
  end

  def release(x, y)
    @selecting = false
    clicked = @pressed_button
    @pressed_button = -1
    press_button(clicked) if clicked >= 0 && clicked == button_at(x, y)
    changed
  end

  def press_button(index)
    case index
    when RUN then request_run
    when SAVE then save
    when OPEN then @files_open = !@files_open
    when NEW then new_buffer
    end
  end

  def wheel(event)
    if event.y >= output_top
      @output.scroll(event.wheel * 3, output_rows)
    else
      @scroll_line = (@scroll_line + (event.wheel * 3)).clamp(0, max_scroll)
    end
    changed
  end

  # ---- geometry ----

  def output_top = height - OUTPUT_H
  def editor_height = output_top - TOOLBAR_H
  def visible_lines = [(editor_height - TEXT_PAD) / LINE_H, 1].max
  def max_scroll = [@buffer.line_count - visible_lines + 3, 0].max
  def output_rows = (OUTPUT_H - OUTPUT_HEADER_H - 12) / LINE_H
  def gutter_width = ([@buffer.line_count.to_s.length, 2].max * @char_w) + 28
  def text_left = gutter_width + TEXT_PAD
  def visible_columns = [(width - text_left - MARGIN) / @char_w, 1].max
  def in_editor?(x, y) = x >= 0 && y >= TOOLBAR_H && y < output_top && x < width

  # the [line, column] under the point; above or below the text it clamps
  def position_at(x, y)
    row = (y - TOOLBAR_H - TEXT_PAD).div(LINE_H)
    column = (x - text_left + (@char_w / 2)).div(@char_w) + @scroll_column
    [(@scroll_line + row).clamp(0, @buffer.line_count - 1), [column, 0].max]
  end

  def button_x(index)
    x = MARGIN
    index.times { |i| x += BUTTON_WIDTHS[i] + 8 }
    x
  end

  def button_y = (TOOLBAR_H - BUTTON_H) / 2

  def button_at(x, y)
    return -1 if y < button_y || y >= button_y + BUTTON_H

    BUTTON_WIDTHS.each_index { |i| return i if x >= button_x(i) && x < button_x(i) + BUTTON_WIDTHS[i] }
    -1
  end

  def file_list_top = button_y + BUTTON_H + 6

  # the files that fit in the list above the bottom of the window
  def shown_files
    fitting = [(height - file_list_top - MARGIN - 12) / ITEM_H, 1].max
    listed_files.first(fitting)
  end

  def file_list_rect
    count = [shown_files.size, 1].max
    [button_x(OPEN), file_list_top, 220, (count * ITEM_H) + 12]
  end

  def file_at(x, y)
    left, top, list_w, list_h = file_list_rect
    return -1 if x < left || x >= left + list_w || y < top + 6 || y >= top + list_h - 6

    index = (y - top - 6) / ITEM_H
    index < shown_files.size ? index : -1
  end

  # keeps the cursor on the screen, scrolling down, up, left or right
  def scroll_to_cursor
    line = @buffer.cursor_line
    @scroll_line = line if line < @scroll_line
    @scroll_line = line - visible_lines + 1 if line >= @scroll_line + visible_lines
    column = @buffer.cursor_column
    @scroll_column = [column - 4, 0].max if column < @scroll_column
    @scroll_column = column - visible_columns + 4 if column >= @scroll_column + visible_columns
  end

  # ---- drawing ----

  def changed
    @full_redraw = true
    invalidate
  end

  # A blink only redraws the cursor line; everything else redraws all.
  def tick_blink
    focused = RubyOS.wm.focused == window
    # the open file list covers the editor: the cursor stays lit instead of redrawing it all
    blink_on = focused && (@files_open || ((Port.ticks - @blink_start) / BLINK_TICKS).even?)
    if focused != @focused
      @focused = focused
      changed
    end
    return if blink_on == @blink_on

    @blink_on = blink_on
    invalidate
  end

  def resized(_width, _height)
    @scroll_line = @scroll_line.clamp(0, max_scroll)
    scroll_to_cursor
    changed
  end

  def draw(canvas)
    @run_ready = @run_requested
    if @full_redraw || @files_open
      @full_redraw = false
      draw_toolbar(canvas)
      draw_editor(canvas)
      draw_output(canvas)
      draw_file_list(canvas) if @files_open
    else
      row = @buffer.cursor_line - @scroll_line
      draw_cursor_line(canvas, line_y(row)) if row >= 0 && row < visible_lines
    end
  end

  # the line of the cursor alone, with its piece of the scrollbar
  def draw_cursor_line(canvas, y)
    draw_line(canvas, @buffer.cursor_line, y)
    canvas.clip(0, y, width, LINE_H)
    draw_scrollbar(canvas)
    canvas.noclip
  end

  def draw_toolbar(canvas)
    canvas.fill(0, 0, width, TOOLBAR_H, Theme::PANEL)
    canvas.fill(0, TOOLBAR_H - 1, width, 1, Theme::BORDER)
    BUTTON_WIDTHS.each_index { |index| draw_button(canvas, index) }
    draw_file_name(canvas)
  end

  def draw_button(canvas, index)
    button_w = BUTTON_WIDTHS[index]
    base = index == RUN ? Theme::ACCENT : 0xFF30333F
    color = base
    color = Gfx.mix(base, 0xFFFFFFFF, 0.12) if index == @hot_button || (index == OPEN && @files_open)
    color = Gfx.mix(base, 0xFF000000, 0.2) if index == @pressed_button
    color = Gfx.mix(base, Theme::PANEL, 0.5) if index == RUN && @run_requested
    canvas.rrect(button_x(index), button_y, button_w, BUTTON_H, 8, color)
    canvas.text_center(button_x(index), button_y, button_w, BUTTON_H, BUTTON_LABELS[index], Theme::TEXT, Gfx::UI)
  end

  def draw_file_name(canvas)
    hint = 'F5 run   Ctrl+S save'
    hint_x = width - MARGIN - canvas.text_w(hint, Gfx::SMALL)
    left = button_x(BUTTON_WIDTHS.size) + 16
    name_w = canvas.text_w(@file_name, Gfx::BOLD)
    canvas.text(hint_x, (TOOLBAR_H - 15) / 2, hint, Theme::FAINT, Gfx::SMALL) if hint_x > left + name_w + 40
    canvas.text(left, (TOOLBAR_H - 17) / 2, @file_name, Theme::TEXT, Gfx::BOLD)
    canvas.circle(left + name_w + 12, TOOLBAR_H / 2, 4, Theme::ORANGE) if modified?
  end

  def line_y(row) = TOOLBAR_H + TEXT_PAD + (row * LINE_H)

  def draw_editor(canvas)
    canvas.fill(0, TOOLBAR_H, width, editor_height, EDITOR_BG)
    canvas.fill(0, TOOLBAR_H, gutter_width, editor_height, GUTTER_BG)
    row = 0
    while row < visible_lines && @scroll_line + row < @buffer.line_count
      draw_line(canvas, @scroll_line + row, line_y(row))
      row += 1
    end
    draw_scrollbar(canvas)
  end

  # one line: its background, selection, number, text and the cursor
  def draw_line(canvas, index, y)
    canvas.clip(0, TOOLBAR_H, width, editor_height)
    draw_line_background(canvas, index, y)
    number = (index + 1).to_s
    number_color = index == @buffer.cursor_line ? Theme::DIM : Theme::FAINT
    number_color = ERROR if index == @error_line
    canvas.text(gutter_width - 14 - (number.length * @char_w), y, number, number_color, Gfx::MONO)
    canvas.clip(gutter_width, TOOLBAR_H, width - gutter_width, editor_height)
    draw_code(canvas, @buffer.line(index), text_left - (@scroll_column * @char_w), y)
    draw_cursor(canvas, y) if index == @buffer.cursor_line && @blink_on
    canvas.noclip
  end

  def draw_line_background(canvas, index, y)
    canvas.fill(0, y, gutter_width, LINE_H, GUTTER_BG)
    canvas.fill(gutter_width, y, width - gutter_width, LINE_H, EDITOR_BG)
    if index == @error_line
      canvas.fill(0, y, width, LINE_H, ERROR_LINE)
    elsif index == @buffer.cursor_line && !@buffer.selection?
      canvas.fill(gutter_width, y, width - gutter_width, LINE_H, CURRENT_LINE)
    end
    first, last = @buffer.selected_columns(index)
    return if first == last

    left = text_left + ((first - @scroll_column) * @char_w)
    right = text_left + ((last - @scroll_column) * @char_w)
    left = [left, gutter_width].max # a selection that starts left of the view
    canvas.fill(left, y, right - left, LINE_H, Theme::SELECTION)
  end

  # the text in its colors; plain text between the tokens
  def draw_code(canvas, line, x, y)
    unless @ruby
      canvas.text(x, y, line, Theme::TEXT, Gfx::MONO)
      return
    end

    tokens = RubyHighlighter.tokens(line)
    at = 0
    i = 0
    while i < tokens.size
      x = canvas.text(x, y, line.byteslice(at, tokens[i] - at), Theme::TEXT, Gfx::MONO) if tokens[i] > at
      x = canvas.text(x, y, line.byteslice(tokens[i], tokens[i + 1] - tokens[i]), tokens[i + 2], Gfx::MONO)
      at = tokens[i + 1]
      i += 3
    end
    canvas.text(x, y, line.byteslice(at, line.bytesize - at), Theme::TEXT, Gfx::MONO) if at < line.bytesize
  end

  def draw_cursor(canvas, y)
    x = text_left + ((@buffer.cursor_column - @scroll_column) * @char_w)
    canvas.fill(x - 1, y + 1, 2, LINE_H - 2, Theme::BLUE)
  end

  def draw_scrollbar(canvas)
    total = @buffer.line_count + 3
    return if total <= visible_lines

    track = editor_height - 8
    thumb = [track * visible_lines / total, 24].max
    top = TOOLBAR_H + 4 + ((track - thumb) * @scroll_line / [max_scroll, 1].max)
    canvas.rrect(width - 9, top, 5, thumb, 2, 0x50FFFFFF)
  end

  def draw_output(canvas)
    top = output_top
    canvas.fill(0, top, width, OUTPUT_HEADER_H, Theme::PANEL)
    canvas.fill(0, top, width, 1, Theme::BORDER)
    canvas.text(MARGIN, top + 8, 'OUTPUT', Theme::DIM, Gfx::SMALL)
    canvas.text(MARGIN + 60, top + 8, @status, Theme::FAINT, Gfx::SMALL)
    position = "Ln #{@buffer.cursor_line + 1}, Col #{@buffer.cursor_column + 1}"
    canvas.text(width - MARGIN - canvas.text_w(position, Gfx::SMALL), top + 8, position, Theme::DIM, Gfx::SMALL)
    canvas.fill(0, top + OUTPUT_HEADER_H, width, OUTPUT_H - OUTPUT_HEADER_H, Theme::FIELD)
    canvas.clip(0, top + OUTPUT_HEADER_H, width, OUTPUT_H - OUTPUT_HEADER_H - 6)
    @output.draw(canvas, MARGIN, top + OUTPUT_HEADER_H + 8, output_rows)
    canvas.noclip
  end

  def draw_file_list(canvas)
    left, top, list_w, list_h = file_list_rect
    canvas.shadow(left, top, list_w, list_h, 10, 12, 90)
    canvas.rrect(left, top, list_w, list_h, 10, 0xFF2C2F3C)
    canvas.rrect_line(left, top, list_w, list_h, 10, Theme::BORDER)
    names = shown_files
    canvas.text(left + 16, top + 13, 'No files', Theme::DIM, Gfx::UI) if names.empty?
    names.each_with_index do |name, index|
      y = top + 6 + (index * ITEM_H)
      canvas.rrect(left + 6, y, list_w - 12, ITEM_H, 6, Theme::SELECTION) if index == @hot_file
      color = name == @file_name ? Theme::BLUE : Theme::TEXT
      canvas.text(left + 16, y + 7, name, color, Gfx::UI)
    end
  end
end
