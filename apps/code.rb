# Code: a Ruby editor. F5 runs the buffer in Fluxpinel and shows what it
# printed, its value or its error in the output pane below the text.
# apps/text_buffer.rb holds the text, apps/ruby_highlighter.rb colors it.

# The bar under the toolbar that asks for the text to find (Ctrl+F) or the
# line to go to (Ctrl+G). It holds the field and draws itself; the editor
# does the finding.
class CodePrompt
  H = 38
  CLOSED = 0
  FIND = 1
  GO_TO_LINE = 2
  LABELS = ['', 'Find', 'Go to line'].freeze
  HINTS = ['', 'Enter next   Shift+Enter previous   Esc close', 'Enter go   Esc close'].freeze

  attr_reader :field
  attr_accessor :note # "3 matches", "No match"

  def initialize
    @mode = CLOSED
    @field = TextField.new('', 80)
    @note = ''
  end

  def open? = @mode != CLOSED
  def finding? = @mode == FIND
  def height = open? ? H : 0
  def query = finding? ? @field.text : ''

  def open(mode, text)
    @mode = mode
    @field.text = text
    @field.select_all
    @note = ''
  end

  def close
    @mode = CLOSED
  end

  # ---- the keyboard: finding in buffer, the text of the editor ----

  # true when the open prompt used the key; other keys go to the text
  def key?(event, buffer)
    case event.name
    when 'esc' then close
    when 'enter' then entered(event.shift, buffer)
    when 'f3', 'up', 'down', 'pgup', 'pgdn' then return false
    else
      return false if event.ctrl && !'acvx'.include?(event.name)

      find_first(buffer) if @field.key(event) && finding?
    end
    true
  end

  def entered(backwards, buffer)
    return find_from_cursor(buffer, backwards ? -1 : 1) if finding?

    number = @field.text.to_i
    buffer.move_to(number - 1, 0) if number > 0
    close
  end

  # while the query is typed: the first match from where the search began
  def find_first(buffer)
    line, column = buffer.selection? ? buffer.selection_range : [buffer.cursor_line, buffer.cursor_column]
    show_match(buffer, buffer.find(query, line, column, 1))
  end

  # the next match after the cursor, or the one before the selection
  def find_from_cursor(buffer, direction)
    line = buffer.cursor_line
    column = buffer.cursor_column
    if direction < 0 && buffer.selection?
      line = buffer.selection_range[0]
      column = buffer.selection_range[1]
    end
    show_match(buffer, buffer.find(query, line, direction > 0 ? column : column - 1, direction))
  end

  def show_match(buffer, found)
    return if query.empty?
    return @note = 'No match' if found.empty?

    buffer.select(found[0], found[1], found[0], found[1] + query.length)
    count = buffer.count_matches(query)
    @note = count == 1 ? '1 match' : "#{count} matches"
  end

  def draw(canvas, y, width)
    canvas.fill(0, y, width, H, Theme::PANEL)
    canvas.fill(0, y + H - 1, width, 1, Theme::BORDER)
    label_end = canvas.text(16, y + 10, LABELS[@mode], Theme::DIM, Gfx::UI)
    field_w = (width - label_end - 40).clamp(60, 260)
    @field.draw(canvas, label_end + 12, y + 5, field_w, H - 11, focused: true, font: Gfx::MONO)
    note_end = canvas.text(label_end + field_w + 24, y + 11, @note, Theme::DIM, Gfx::SMALL)
    hint_x = width - 16 - canvas.text_w(HINTS[@mode], Gfx::SMALL)
    canvas.text(hint_x, y + 11, HINTS[@mode], Theme::FAINT, Gfx::SMALL) if hint_x > note_end + 16
  end
end

# The toolbar of Code: its buttons, the name of the file, and the list of
# files that the Open button drops down. It keeps which button the pointer
# is on and which is pressed; the editor acts on the clicks.
class CodeToolbar
  H = 52
  MARGIN = 16
  BUTTON_H = 30
  BUTTON_Y = (H - BUTTON_H) / 2
  ITEM_H = 30 # a row of the file list
  LIST_W = 220
  LIST_TOP = BUTTON_Y + BUTTON_H + 6
  LABELS = ['▶  Run', 'Save', 'Open  ▼', 'New'].freeze
  WIDTHS = [84, 64, 84, 60].freeze
  RUN = 0
  SAVE = 1
  OPEN = 2
  NEW = 3
  HINT = 'F5 run   Ctrl+S save   Ctrl+F find'.freeze

  def initialize
    @hot_button = -1
    @pressed_button = -1
    @hot_file = -1
    @list_open = false
  end

  def list_open? = @list_open

  def close_list
    @list_open = false
    @hot_file = -1
  end

  def toggle_list
    @list_open = !@list_open
  end

  # ---- the pointer ----

  # true when what the pointer is on changed (and the toolbar must be drawn)
  def hover?(x, y, height)
    button = @list_open ? -1 : button_at(x, y)
    file = @list_open ? file_at(x, y, height) : -1
    return false if button == @hot_button && file == @hot_file

    @hot_button = button
    @hot_file = file
    true
  end

  # the button pressed, or -1
  def press(x, y)
    @pressed_button = button_at(x, y)
  end

  # the button clicked (pressed and released on it), or -1
  def release(x, y)
    clicked = @pressed_button
    @pressed_button = -1
    clicked == button_at(x, y) ? clicked : -1
  end

  # the name of the file of the open list under the point, or ''
  def file_under(x, y, height)
    index = file_at(x, y, height)
    index >= 0 ? shown_files(height)[index] : ''
  end

  # ---- drawing ----

  def draw(canvas, width, file_name, modified, running)
    canvas.fill(0, 0, width, H, Theme::PANEL)
    canvas.fill(0, H - 1, width, 1, Theme::BORDER)
    WIDTHS.each_index { |index| draw_button(canvas, index, running) }
    draw_file_name(canvas, width, file_name, modified)
  end

  def draw_list(canvas, height, current_file)
    left, top, list_w, list_h = list_rect(height)
    canvas.shadow(left, top, list_w, list_h, 10, 12, 90)
    canvas.rrect(left, top, list_w, list_h, 10, 0xFF2C2F3C)
    canvas.rrect_line(left, top, list_w, list_h, 10, Theme::BORDER)
    names = shown_files(height)
    canvas.text(left + 16, top + 13, 'No files', Theme::DIM, Gfx::UI) if names.empty?
    names.each_with_index do |name, index|
      y = top + 6 + (index * ITEM_H)
      canvas.rrect(left + 6, y, list_w - 12, ITEM_H, 6, Theme::SELECTION) if index == @hot_file
      color = name == current_file ? Theme::BLUE : Theme::TEXT
      UI.text_fit(canvas, left + 16, y + 7, name, list_w - 32, color)
    end
  end

  private

  def button_x(index)
    x = MARGIN
    index.times { |i| x += WIDTHS[i] + 8 }
    x
  end

  def button_at(x, y)
    return -1 if y < BUTTON_Y || y >= BUTTON_Y + BUTTON_H

    WIDTHS.each_index { |i| return i if x >= button_x(i) && x < button_x(i) + WIDTHS[i] }
    -1
  end

  def draw_button(canvas, index, running)
    base = index == RUN ? Theme::ACCENT : 0xFF30333F
    color = base
    color = Gfx.mix(base, 0xFFFFFFFF, 0.12) if index == @hot_button || (index == OPEN && @list_open)
    color = Gfx.mix(base, 0xFF000000, 0.2) if index == @pressed_button
    color = Gfx.mix(base, Theme::PANEL, 0.5) if index == RUN && running
    canvas.rrect(button_x(index), BUTTON_Y, WIDTHS[index], BUTTON_H, 8, color)
    canvas.text_center(button_x(index), BUTTON_Y, WIDTHS[index], BUTTON_H, LABELS[index], Theme::TEXT, Gfx::UI)
  end

  # the name takes the room right of the buttons; the hint shows when there is room left
  def draw_file_name(canvas, width, file_name, modified)
    left = button_x(WIDTHS.size) + 16
    room = width - left - MARGIN - 20
    return if room < 40

    shown = UI.ellipsis(canvas, file_name, room, Gfx::BOLD)
    name_end = canvas.text(left, (H - 17) / 2, shown, Theme::TEXT, Gfx::BOLD)
    canvas.circle(name_end + 12, H / 2, 4, Theme::ORANGE) if modified
    hint_x = width - MARGIN - canvas.text_w(HINT, Gfx::SMALL)
    canvas.text(hint_x, (H - 15) / 2, HINT, Theme::FAINT, Gfx::SMALL) if hint_x > name_end + 40
  end

  # the files the list shows, Ruby files first
  def listed_files
    names = RubyOS.files.names
    names.select { |name| name.end_with?('.rb') } + names.reject { |name| name.end_with?('.rb') }
  end

  # the files that fit in the list above the bottom of the window
  def shown_files(height)
    fitting = [(height - LIST_TOP - MARGIN - 12) / ITEM_H, 1].max
    listed_files.first(fitting)
  end

  def list_rect(height)
    count = [shown_files(height).size, 1].max
    [button_x(OPEN), LIST_TOP, LIST_W, (count * ITEM_H) + 12]
  end

  def file_at(x, y, height)
    left, top, list_w, list_h = list_rect(height)
    return -1 if x < left || x >= left + list_w || y < top + 6 || y >= top + list_h - 6

    index = (y - top - 6) / ITEM_H
    index < shown_files(height).size ? index : -1
  end
end

class Code < App
  TOOLBAR_H = CodeToolbar::H
  OUTPUT_H = 168
  SMALL_OUTPUT_H = 84 # in a window too low for the whole pane
  OUTPUT_HEADER_H = 30
  LINE_H = 18
  MARGIN = 16
  TEXT_PAD = 8 # between the gutter and the text, and above the first line
  BLINK_TICKS = 53 # half a blink, in 10 ms ticks

  EDITOR_BG = 0xFF181922
  GUTTER_BG = 0xFF15161E
  CURRENT_LINE = 0x0DFFFFFF
  BRACKET_MATCH = 0x38FFFFFF
  FOUND = 0x40FFC145
  ERROR_LINE = 0x30FF5370
  ERROR = 0xFFFF6B7A
  ERROR_DETAIL = 0xFFB08A92

  def title = modified? ? "Code — #{@file_name} •" : "Code — #{@file_name}"
  def icon_glyph = '{}'
  def icon_color = 0xFF5B6CFF
  def initial_size = [780, 540]

  def initialize
    super
    @char_w = Gfx.font(Gfx::MONO).metrics[Gfx.glyph(77) * 6] # the advance of 'M'; MONO is fixed width
    @buffer = TextBuffer.new('')
    @states = HighlightStates.new
    @prompt = CodePrompt.new
    @brackets = []
    @shown_title = ''
    @file_name = 'untitled.rb'
    @ruby = true # Ruby is colored, other text is not
    @saved_version = @buffer.version
    @scroll_line = 0
    @scroll_column = 0
    @output = OutputLog.new
    @error_line = -1
    @status = 'Press F5 to run'
    @toolbar = CodeToolbar.new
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
    @states = HighlightStates.new
    @file_name = name
    @ruby = name.end_with?('.rb')
    @saved_version = @buffer.version
    @scroll_line = 0
    @scroll_column = 0
    @error_line = -1
    @toolbar.close_list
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

  # a window closed with changes saves them, as opening another file does
  def closed
    save if modified?
  end

  # ---- running the buffer ----

  def request_run
    @run_requested = true
    @status = 'Running…'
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
    failed = false
    previous_sink = RubyOS.stdout_sink
    RubyOS.stdout_sink = self
    started = Port.ticks
    begin
      result = Fluxpinel.eval(@buffer.text)
      RubyOS.wm.drain_stdout
      @output.add("=> #{result.inspect}", Theme::GREEN)
    # Not Exception itself, but everything user code can raise: a SyntaxError is a
    # ScriptError, deep recursion a SystemStackError, `exit` a SystemExit. Any of
    # them left uncaught would end the kernel.
    rescue StandardError, ScriptError, SystemStackError, NoMemoryError, SystemExit, SignalException => e
      RubyOS.wm.drain_stdout
      show_error(e.class.to_s, e.message)
      failed = true
    ensure
      RubyOS.stdout_sink = previous_sink
    end
    @status = "#{failed ? 'Failed' : 'Ran'} #{@file_name} in #{(Port.ticks - started) * 10} ms"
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
    line_before = @buffer.selected_lines[0]
    if event.name == 'f5'
      request_run
    elsif @prompt.open? && @prompt.key?(event, @buffer)
      nil
    elsif event.ctrl
      control_key(event)
    elsif !edited?(event) && !moved?(event.name, event.shift)
      type(event.char)
    end
    text_changed(line_before) if @buffer.version != version
    scroll_to_cursor
    @blink_start = Port.ticks
    changed
  end

  # the text changed in line_before, or in the cursor's line, or below them
  def text_changed(line_before)
    @error_line = -1 # the line may have moved
    @states.changed_from([line_before, @buffer.cursor_line].min)
    @prompt.note = '' if @prompt.finding?
  end

  def control_key(event)
    name = event.name
    return if selection_key?(name) || search_key?(name)

    case name
    when 's' then save
    when 'n' then new_buffer
    when 'z' then event.shift ? redo_edit : undo
    when 'y' then redo_edit
    when '/' then @buffer.toggle_comment
    when 'left' then @buffer.move_word(-1, selecting: event.shift)
    when 'right' then @buffer.move_word(1, selecting: event.shift)
    when 'home' then @buffer.move_to(0, 0, selecting: event.shift)
    when 'end' then @buffer.move_to(@buffer.line_count, 1 << 30, selecting: event.shift)
    end
  end

  def selection_key?(name)
    case name
    when 'a' then @buffer.select_all
    when 'c' then copy
    when 'x' then cut
    when 'v' then @buffer.insert(Clipboard.text) unless Clipboard.empty?
    else return false
    end
    true
  end

  def search_key?(name)
    case name
    when 'f' then @prompt.open(CodePrompt::FIND, @buffer.selection? ? first_selected_line_text : @prompt.query)
    when 'g' then @prompt.open(CodePrompt::GO_TO_LINE, '')
    else return false
    end
    true
  end

  # the selection as a text to look for: what of it is on its first line
  def first_selected_line_text = @buffer.selected_text.split("\n")[0].to_s

  # answers true when the key was one of the editing keys
  def edited?(event)
    case event.name
    when 'enter' then @buffer.newline
    when 'tab' then event.shift ? @buffer.outdent : @buffer.tab
    when 'backspace' then @buffer.backspace
    when 'delete' then @buffer.delete_forward
    when 'esc' then @toolbar.close_list
    when 'f3' then @prompt.find_from_cursor(@buffer, event.shift ? -1 : 1)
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

  # an undo or redo can change any line: every state is looked at again
  def undo
    @status = 'Nothing to undo' unless @buffer.can_undo?
    @buffer.undo
    @states.changed_from(0)
  end

  def redo_edit
    @status = 'Nothing to redo' unless @buffer.can_redo?
    @buffer.redo
    @states.changed_from(0)
  end

  def type(char)
    return if char.empty?

    @buffer.type(char)
    @buffer.dedent_closer
  end

  def page(direction, shift)
    @buffer.move_vertically(direction * visible_lines, selecting: shift)
    @scroll_line = (@scroll_line + (direction * visible_lines)).clamp(0, max_scroll)
  end

  def copy
    Clipboard.text = @buffer.selected_text if @buffer.selection?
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
    changed if @toolbar.hover?(x, y, height)
  end

  def press(event)
    return press_file_list(event.x, event.y) if @toolbar.list_open?

    if @toolbar.press(event.x, event.y) < 0 && in_editor?(event.x, event.y)
      line, column = position_at(event.x, event.y)
      @buffer.move_to(line, column)
      @buffer.select_word if event.clicks == 2
      @selecting = true
      @blink_start = Port.ticks
    end
    changed
  end

  def drag(x, y)
    return unless @selecting

    line, column = position_at(x, y)
    @buffer.move_to(line, column, selecting: true)
    scroll_to_cursor
    changed
  end

  def press_file_list(x, y)
    name = @toolbar.file_under(x, y, height)
    @toolbar.close_list
    open_file(name) unless name.empty?
    changed
  end

  def release(x, y)
    @selecting = false
    case @toolbar.release(x, y)
    when CodeToolbar::RUN then request_run
    when CodeToolbar::SAVE then save
    when CodeToolbar::OPEN then @toolbar.toggle_list
    when CodeToolbar::NEW then new_buffer
    end
    changed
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

  # the output pane shrinks in a low window and goes in a very low one
  def output_h
    return [OUTPUT_H, height * 2 / 5].min if height >= 300

    height >= 190 ? SMALL_OUTPUT_H : 0
  end

  def output_top = height - output_h
  def editor_top = TOOLBAR_H + @prompt.height
  def editor_height = [output_top - editor_top, 0].max
  def visible_lines = [(editor_height - TEXT_PAD) / LINE_H, 1].max
  def max_scroll = [@buffer.line_count - visible_lines + 3, 0].max
  def output_rows = [(output_h - OUTPUT_HEADER_H - 12) / LINE_H, 0].max
  def gutter_width = ([@buffer.line_count.to_s.length, 2].max * @char_w) + 28
  def text_left = gutter_width + TEXT_PAD
  def visible_columns = [(width - text_left - MARGIN) / @char_w, 1].max
  def in_editor?(x, y) = x >= 0 && y >= editor_top && y < output_top && x < width

  # the [line, column] under the point; above or below the text it clamps
  def position_at(x, y)
    row = (y - editor_top - TEXT_PAD).div(LINE_H)
    column = (x - text_left + (@char_w / 2)).div(@char_w) + @scroll_column
    [(@scroll_line + row).clamp(0, @buffer.line_count - 1), [column, 0].max]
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
    @brackets = @buffer.selection? ? [] : @buffer.matching_brackets
    if title != @shown_title # the file name, or the dot of unsaved changes
      @shown_title = title
      retitle
    end
    invalidate
  end

  # A blink only redraws the cursor line; everything else redraws all.
  def tick_blink
    focused = RubyOS.wm.focused == window
    # the open file list covers the editor: the cursor stays lit instead of redrawing it all
    blink_on = focused && (@toolbar.list_open? || ((Port.ticks - @blink_start) / BLINK_TICKS).even?)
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
    if @full_redraw || @toolbar.list_open?
      @full_redraw = false
      @toolbar.draw(canvas, width, @file_name, modified?, @run_requested)
      @prompt.draw(canvas, TOOLBAR_H, width) if @prompt.open?
      draw_editor(canvas)
      draw_output(canvas) if output_h > 0
      @toolbar.draw_list(canvas, height, @file_name) if @toolbar.list_open?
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

  def line_y(row) = editor_top + TEXT_PAD + (row * LINE_H)

  def draw_editor(canvas)
    canvas.fill(0, editor_top, width, editor_height, EDITOR_BG)
    canvas.fill(0, editor_top, gutter_width, editor_height, GUTTER_BG)
    row = 0
    while row < visible_lines && @scroll_line + row < @buffer.line_count
      draw_line(canvas, @scroll_line + row, line_y(row))
      row += 1
    end
    draw_scrollbar(canvas)
  end

  # one line: its background, selection, number, text and the cursor
  def draw_line(canvas, index, y)
    canvas.clip(0, editor_top, width, editor_height)
    draw_line_background(canvas, index, y)
    number = (index + 1).to_s
    number_color = index == @buffer.cursor_line ? Theme::DIM : Theme::FAINT
    number_color = ERROR if index == @error_line
    canvas.text(gutter_width - 14 - (number.length * @char_w), y, number, number_color, Gfx::MONO)
    canvas.clip(gutter_width, editor_top, width - gutter_width, editor_height)
    draw_marks(canvas, index, y)
    draw_code(canvas, index, text_left - (@scroll_column * @char_w), y)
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
    mark_columns(canvas, y, first, last, Theme::SELECTION) if first != last
  end

  # a background behind the columns first...last of the line at y
  def mark_columns(canvas, y, first, last, color)
    left = text_left + ((first - @scroll_column) * @char_w)
    right = text_left + ((last - @scroll_column) * @char_w)
    left = [left, gutter_width].max # a mark that starts left of the view
    canvas.fill(left, y, right - left, LINE_H, color) if right > left
  end

  # what is found of the text looked for, and the pair of brackets at the cursor
  def draw_marks(canvas, index, y)
    mark_found(canvas, index, y) unless @prompt.query.empty?
    return if @brackets.empty?

    mark_columns(canvas, y, @brackets[1], @brackets[1] + 1, BRACKET_MATCH) if index == @brackets[0]
    mark_columns(canvas, y, @brackets[3], @brackets[3] + 1, BRACKET_MATCH) if index == @brackets[2]
  end

  def mark_found(canvas, index, y)
    query = @prompt.query
    text = query == query.downcase ? @buffer.line(index).downcase : @buffer.line(index)
    column = text.index(query)
    while column
      mark_columns(canvas, y, column, column + query.length, FOUND)
      column = text.index(query, column + query.length)
    end
  end

  # the text in its colors; plain text between the tokens
  def draw_code(canvas, index, x, y)
    line = @buffer.line(index)
    unless @ruby
      canvas.text(x, y, line, Theme::TEXT, Gfx::MONO)
      return
    end

    tokens = RubyHighlighter.tokens(line, @states.at(@buffer.lines, index))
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
    top = editor_top + 4 + ((track - thumb) * @scroll_line / [max_scroll, 1].max)
    canvas.rrect(width - 9, top, 5, thumb, 2, 0x50FFFFFF)
  end

  def draw_output(canvas)
    top = output_top
    canvas.fill(0, top, width, OUTPUT_HEADER_H, Theme::PANEL)
    canvas.fill(0, top, width, 1, Theme::BORDER)
    canvas.text(MARGIN, top + 8, 'OUTPUT', Theme::DIM, Gfx::SMALL)
    position = cursor_position_text
    position_x = width - MARGIN - canvas.text_w(position, Gfx::SMALL)
    UI.text_fit(canvas, MARGIN + 60, top + 8, @status, position_x - MARGIN - 72, Theme::FAINT, Gfx::SMALL)
    canvas.text(position_x, top + 8, position, Theme::DIM, Gfx::SMALL)
    canvas.fill(0, top + OUTPUT_HEADER_H, width, output_h - OUTPUT_HEADER_H, Theme::FIELD)
    canvas.clip(0, top + OUTPUT_HEADER_H, width, output_h - OUTPUT_HEADER_H - 6)
    @output.draw(canvas, MARGIN, top + OUTPUT_HEADER_H + 8, output_rows)
    canvas.noclip
  end

  # "Ln 3, Col 9", and how much is selected
  def cursor_position_text
    position = "Ln #{@buffer.cursor_line + 1}, Col #{@buffer.cursor_column + 1}"
    return position unless @buffer.selection?

    "#{@buffer.selected_text.length} selected   #{position}"
  end
end
