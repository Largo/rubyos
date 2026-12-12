# Notes: sticky notes. The list and the search are on the left, the note
# is edited on the right and saved by itself a moment after the last key.
# Each note is a file "note-N"; its first line is its title.
# apps/text_buffer.rb, the editor of Code, holds the text.
class Notes < App
  FILE_PREFIX = 'note-'.freeze
  WELCOME = "Welcome to Notes\nA note is saved by itself while you type.\n\n" \
            "Ctrl+N starts a new note, Ctrl+F searches.\nThe first line is the title.".freeze
  LIST_W = 230
  MARGIN = 12
  SEARCH_H = 32
  NEW_BUTTON_TOP = MARGIN + SEARCH_H + 8
  BUTTON_H = 30
  LIST_TOP = NEW_BUTTON_TOP + BUTTON_H + 10
  ITEM_H = 50
  HEADER_H = 44
  LINE_H = 21
  TEXT_PAD = 16
  DELETE_W = 72
  SAVE_DELAY = 80 # ticks of 10 ms between the last key and the save

  PAPER = 0xFFF3E5A6
  PAPER_EDGE = 0xFFE5D07C
  INK = 0xFF2C2613
  FADED_INK = 0xFF7B6F45
  PAPER_SELECTION = 0x603B82F6

  def title = 'Notes'
  def icon_glyph = '■'
  def icon_color = 0xFFEAB308
  def initial_size = [760, 470]

  def initialize
    super
    @ruler = Canvas.new(1, 1) # measures text
    @buffer = TextBuffer.new('')
    @file_name = ''
    @saved_version = @buffer.version
    @save_at = 0
    @query = +''
    @searching = false
    @names = []
    @list_scroll = 0
    @scroll_line = 0
    @scroll_x = 0
    @selecting = false
    @hot_item = -1
    @hot_button = ''
    refresh_list
  end

  # Not in initialize: the desktop makes an app just to draw its icon, and that must not write a file.
  def open_first_note
    RubyOS.files["#{FILE_PREFIX}1"] = WELCOME.dup if all_names.empty?
    refresh_list
    open_note(@names[0]) unless @names.empty?
  end

  # ---- the notes: files named note-N ----

  def note_number(name) = name[FILE_PREFIX.length, name.length].to_i

  # every note, the newest first
  def all_names
    notes = RubyOS.files.names.select { |name| name.start_with?(FILE_PREFIX) && note_number(name) > 0 }
    notes.sort_by { |name| -note_number(name) }
  end

  # the notes the list shows: all of them, or those with the searched text
  def refresh_list
    wanted = @query.downcase
    @names = all_names.select { |name| wanted.empty? || RubyOS.files.read(name).downcase.include?(wanted) }
    @list_scroll = @list_scroll.clamp(0, max_list_scroll)
  end

  # the first line with text in it, and the one after
  def title_of(name) = text_lines(name)[0] || 'New note'
  def preview_of(name) = text_lines(name)[1] || ''
  def text_lines(name) = RubyOS.files.read(name).split("\n").map(&:strip).reject(&:empty?)

  def open_note(name)
    return if name == @file_name

    leave_note
    @file_name = name
    @buffer = TextBuffer.new(RubyOS.files.read(name))
    @buffer.move_to(@buffer.line_count, 1 << 20)
    @saved_version = @buffer.version
    @scroll_line = 0
    @scroll_x = 0
    scroll_to_cursor
    invalidate
  end

  def new_note
    leave_note
    newest = all_names[0]
    name = "#{FILE_PREFIX}#{newest ? note_number(newest) + 1 : 1}"
    RubyOS.files[name] = ''
    @query = +''
    @searching = false
    refresh_list
    open_note(name)
  end

  def delete_note
    return if @file_name.empty?

    position = @names.index(@file_name) || 0
    RubyOS.files.delete(@file_name)
    @file_name = ''
    refresh_list
    return new_note if @names.empty?

    open_note(@names[position.clamp(0, @names.size - 1)])
  end

  def modified? = @buffer.version != @saved_version

  def save
    return if @file_name.empty?

    RubyOS.files[@file_name] = @buffer.text
    @saved_version = @buffer.version
    refresh_list
    invalidate
  end

  # Saves the note before another takes its place; a note without any text is thrown away.
  def leave_note
    return if @file_name.empty?

    save if modified?
    return unless @buffer.text.strip.empty?

    RubyOS.files.delete(@file_name)
    @file_name = ''
    refresh_list
  end

  def closed = leave_note

  def tick
    open_first_note if @file_name.empty? && @query.empty?
    save if modified? && Port.ticks >= @save_at
  end

  def resized(_width, _height)
    scroll_to_cursor
    invalidate
  end

  # ---- the keyboard ----

  def key(event)
    if event.ctrl
      control_key(event.name)
    elsif @searching
      search_key(event)
    else
      edit_key(event)
    end
    @save_at = Port.ticks + SAVE_DELAY
    scroll_to_cursor
    invalidate
  end

  def control_key(name)
    case name
    when 'n' then new_note
    when 'f' then @searching = true
    when 's' then save
    when 'a' then @buffer.select_all
    when 'c' then copy
    when 'x' then cut
    when 'v' then @buffer.insert(Clipboard.text) unless Clipboard.text.empty?
    when 'z' then @buffer.undo
    end
  end

  def copy
    Clipboard.text = @buffer.selected_text if @buffer.selection?
  end

  def cut
    return unless @buffer.selection?

    copy
    @buffer.erase_selection
  end

  def search_key(event)
    case event.name
    when 'esc' then end_search(clear: true)
    when 'enter', 'down', 'tab' then end_search(clear: false)
    when 'backspace' then @query = @query[0, [@query.length - 1, 0].max]
    else @query << event.char
    end
    refresh_list
  end

  # back to the note; the first note found is opened when the shown one was filtered out
  def end_search(clear:)
    @searching = false
    @query = +'' if clear
    refresh_list
    open_note(@names[0]) if !@names.empty? && !@names.include?(@file_name)
  end

  def edit_key(event)
    shift = event.shift
    case event.name
    when 'enter' then @buffer.insert("\n")
    when 'tab' then @buffer.tab
    when 'backspace' then @buffer.backspace
    when 'delete' then @buffer.delete_forward
    when 'left' then @buffer.move_left(selecting: shift)
    when 'right' then @buffer.move_right(selecting: shift)
    when 'up' then @buffer.move_vertically(-1, selecting: shift)
    when 'down' then @buffer.move_vertically(1, selecting: shift)
    when 'pgup' then @buffer.move_vertically(-visible_lines, selecting: shift)
    when 'pgdn' then @buffer.move_vertically(visible_lines, selecting: shift)
    when 'home' then @buffer.move_home(selecting: shift)
    when 'end' then @buffer.move_end(selecting: shift)
    else @buffer.insert(event.char) unless event.char.empty?
    end
  end

  # ---- the mouse ----

  def mouse(event)
    case event.kind
    when 'move' then hover(event.x, event.y)
    when 'down' then press(event)
    when 'drag' then drag(event.x, event.y)
    when 'up' then @selecting = false
    when 'wheel' then wheel(event)
    end
  end

  def hover(x, y)
    item = item_at(x, y)
    button = button_at(x, y)
    return if item == @hot_item && button == @hot_button

    @hot_item = item
    @hot_button = button
    invalidate
  end

  def press(event)
    item = item_at(event.x, event.y)
    @searching = in_search?(event.x, event.y)
    case button_at(event.x, event.y)
    when 'new' then new_note
    when 'delete' then delete_note
    else
      if item >= 0
        open_note(@names[item])
      elsif in_paper?(event.x, event.y)
        press_paper(event)
      end
    end
    invalidate
  end

  def press_paper(event)
    line, column = position_at(event.x, event.y)
    @buffer.move_to(line, column)
    @buffer.select_word if event.clicks == 2
    @selecting = true
  end

  def drag(x, y)
    return unless @selecting

    line, column = position_at(x, y)
    @buffer.move_to(line, column, selecting: true)
    scroll_to_cursor
    invalidate
  end

  def wheel(event)
    if event.x < LIST_W
      @list_scroll = (@list_scroll + event.wheel).clamp(0, max_list_scroll)
    else
      @scroll_line = (@scroll_line + (event.wheel * 3)).clamp(0, [@buffer.line_count - 1, 0].max)
    end
    invalidate
  end

  # ---- geometry ----

  def visible_items = [(height - LIST_TOP) / ITEM_H, 1].max
  def max_list_scroll = [@names.size - visible_items, 0].max
  def visible_lines = [(height - HEADER_H - TEXT_PAD) / LINE_H, 1].max
  def text_left = LIST_W + TEXT_PAD
  def text_top = HEADER_H + (TEXT_PAD / 2)
  def text_width(text) = @ruler.text_w(text, Gfx::UI)
  def in_search?(x, y) = x >= MARGIN && x < LIST_W - MARGIN && y >= MARGIN && y < MARGIN + SEARCH_H
  def in_paper?(x, y) = x >= LIST_W && y >= HEADER_H

  # the row of the list under the point, or -1
  def item_at(x, y)
    return -1 if x >= LIST_W || y < LIST_TOP

    item = ((y - LIST_TOP) / ITEM_H) + @list_scroll
    item < @names.size ? item : -1
  end

  # a narrow window has no room for it beside the list
  def delete_button? = width >= LIST_W + DELETE_W + (2 * MARGIN)

  # 'new', 'delete' or '' for no button
  def button_at(x, y)
    return 'new' if x >= MARGIN && x < LIST_W - MARGIN && y >= NEW_BUTTON_TOP && y < NEW_BUTTON_TOP + BUTTON_H

    delete_x = width - MARGIN - DELETE_W
    return 'delete' if delete_button? && x >= delete_x && x < delete_x + DELETE_W && y >= 7 && y < 7 + BUTTON_H

    ''
  end

  # the [line, column] of the text under the point
  def position_at(x, y)
    line = (@scroll_line + ((y - text_top).clamp(0, height) / LINE_H)).clamp(0, @buffer.line_count - 1)
    text = @buffer.line(line)
    wanted = x - text_left + @scroll_x
    column = 0
    column += 1 while column < text.length && text_width(text[0, column + 1]) - 3 <= wanted
    [line, column]
  end

  def cursor_x = text_width(@buffer.current_line[0, @buffer.cursor_column])

  def scroll_to_cursor
    line = @buffer.cursor_line
    @scroll_line = line if line < @scroll_line
    @scroll_line = line - visible_lines + 1 if line >= @scroll_line + visible_lines
    room = width - text_left - TEXT_PAD
    @scroll_x = cursor_x if cursor_x < @scroll_x
    @scroll_x = cursor_x - room if cursor_x > @scroll_x + room
  end

  # ---- drawing ----

  def draw(canvas)
    draw_list(canvas)
    draw_paper(canvas)
  end

  def draw_list(canvas)
    canvas.fill(0, 0, LIST_W, height, Theme::PANEL)
    draw_search(canvas)
    canvas.button(MARGIN, NEW_BUTTON_TOP, LIST_W - (2 * MARGIN), BUTTON_H, '+  New note', hot: @hot_button == 'new')
    canvas.clip(0, LIST_TOP, LIST_W, height - LIST_TOP)
    visible_items.times do |row|
      item = @list_scroll + row
      draw_item(canvas, item, LIST_TOP + (row * ITEM_H)) if item < @names.size
    end
    canvas.text_center(0, LIST_TOP + 8, LIST_W, 20, 'No note has that text', Theme::FAINT, Gfx::SMALL) if @names.empty?
    canvas.noclip
  end

  def draw_search(canvas)
    field_w = LIST_W - (2 * MARGIN)
    canvas.rrect(MARGIN, MARGIN, field_w, SEARCH_H, 8, Theme::FIELD)
    canvas.rrect_line(MARGIN, MARGIN, field_w, SEARCH_H, 8, @searching ? Theme.accent : Theme::BORDER)
    canvas.clip(MARGIN + 8, MARGIN, field_w - 16, SEARCH_H)
    if @query.empty? && !@searching
      canvas.text(MARGIN + 12, MARGIN + 8, 'Search', Theme::FAINT)
    else
      after = canvas.text(MARGIN + 12, MARGIN + 8, @query, Theme::TEXT)
      canvas.fill(after + 1, MARGIN + 7, 2, 18, Theme.accent) if @searching
    end
    canvas.noclip
  end

  def draw_item(canvas, item, y)
    name = @names[item]
    shown = name == @file_name
    canvas.rrect(6, y + 2, LIST_W - 12, ITEM_H - 4, 8, 0x18FFFFFF) if item == @hot_item && !shown
    canvas.rrect(6, y + 2, LIST_W - 12, ITEM_H - 4, 8, Theme::BORDER) if shown
    canvas.rrect(14, y + 12, 4, ITEM_H - 24, 2, shown ? PAPER : PAPER_EDGE)
    canvas.clip(0, [y, LIST_TOP].max, LIST_W - 14, ITEM_H)
    canvas.text(28, y + 8, title_of(name), Theme::TEXT, Gfx::BOLD)
    canvas.text(28, y + 27, preview_of(name), Theme::DIM, Gfx::SMALL)
    canvas.clip(0, LIST_TOP, LIST_W, height - LIST_TOP)
  end

  def draw_paper(canvas)
    paper_w = width - LIST_W
    canvas.fill(LIST_W, 0, paper_w, HEADER_H, PAPER_EDGE)
    canvas.fill(LIST_W, HEADER_H, paper_w, height - HEADER_H, PAPER)
    draw_header(canvas)
    canvas.clip(LIST_W + 4, HEADER_H, paper_w - 8, height - HEADER_H)
    visible_lines.times do |row|
      line = @scroll_line + row
      draw_line(canvas, line, text_top + (row * LINE_H)) if line < @buffer.line_count
    end
    canvas.noclip
  end

  def draw_header(canvas)
    heading = @buffer.lines.map(&:strip).reject(&:empty?)[0] || 'New note'
    canvas.clip(LIST_W, 0, width - LIST_W - DELETE_W - (2 * MARGIN) - 70, HEADER_H)
    canvas.text(text_left, 13, heading, INK, Gfx::BOLD)
    canvas.noclip
    return unless delete_button?

    delete_x = width - MARGIN - DELETE_W
    canvas.rrect(delete_x, 7, DELETE_W, BUTTON_H, 7, @hot_button == 'delete' ? 0x40000000 : 0x20000000)
    canvas.text_center(delete_x, 7, DELETE_W, BUTTON_H, 'Delete', INK)
    state = modified? ? 'Editing…' : 'Saved'
    canvas.text(delete_x - 12 - canvas.text_w(state, Gfx::SMALL), 15, state, FADED_INK, Gfx::SMALL)
  end

  # one line of the note: its selection, its text and the cursor
  def draw_line(canvas, line, y)
    text = @buffer.line(line)
    left = text_left - @scroll_x
    first, last = @buffer.selected_columns(line)
    if last > first
      from = text_width(text[0, first])
      to = last > text.length ? text_width(text) + 6 : text_width(text[0, last])
      canvas.fill(left + from, y, to - from, LINE_H, PAPER_SELECTION)
    end
    canvas.text(left, y + 2, text, INK)
    return unless line == @buffer.cursor_line && !@searching

    canvas.fill(left + cursor_x, y + 1, 2, LINE_H - 2, Theme.accent)
  end
end
