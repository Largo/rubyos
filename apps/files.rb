# Files: a file manager for RubyOS.files. A sidebar of filters, a toolbar
# with a search box, the list of files and a read-only preview pane.
# Ruby files open in the Code app when there is one.
class Files < App
  FILTERS = ['All files', 'Recent', 'Ruby', 'Text', 'Other'].freeze
  FILTER_GLYPHS = ['☰', '★', '◆', '■', '●'].freeze
  TOOL_LABELS = %w[New Rename Delete].freeze
  TOOL_NEW = 0
  TOOL_RENAME = 1
  TOOL_DELETE = 2

  MARGIN = 16
  SIDEBAR_W = 184
  TOOLBAR_H = 60
  HEADER_H = 28
  ROW_H = 36
  STATUS_H = 30
  TOOL_W = 76
  SEARCH_W = 200
  SEARCH_MIN_W = 100
  TOOL_MIN_W = 56
  PREVIEW_W = 320
  POLL_TICKS = 100 # how often to look for files other apps changed, in 10 ms

  # the parts of the window a mouse press can start in
  NOWHERE = 0
  SIDEBAR = 1
  TOOLBAR = 2
  SEARCH = 3
  LIST = 4
  PREVIEW_CLOSE = 5
  DIALOG_CANCEL = 6
  DIALOG_DELETE = 7

  def title = 'Files'
  def icon_glyph = '☰'
  def icon_color = 0xFF0EA5E9
  def initial_size = [820, 480]

  def initialize
    super
    @filter = 0
    @query = +''
    @search_focused = false
    @selected = 0
    @scroll = 0
    @visible = []
    @catalog = FileCatalog.new(RubyOS.files)
    @preview_name = ''
    @renaming = false
    @rename_text = +''
    @rename_all_selected = false
    @confirming_delete = false
    @hover_part = NOWHERE
    @hover_index = -1
    @pressed_part = NOWHERE
    @pressed_index = -1
    @files_signature = ''
    @next_poll = 0
    refresh_list
  end

  # ---- the list of files ----

  def store = RubyOS.files

  def refresh_list
    selected_name = selected_file
    @visible = @catalog.names(FILTERS[@filter], @query)
    index = @visible.index(selected_name)
    @selected = index || @selected.clamp(0, [@visible.size - 1, 0].max)
    @files_signature = @catalog.signature
    @preview_name = '' unless @preview_name.empty? || store.exist?(@preview_name)
    keep_selection_visible
    invalidate
  end

  def selected_file = @selected < @visible.size ? @visible[@selected] : ''

  # ---- geometry ----

  def list_x = SIDEBAR_W
  def list_y = TOOLBAR_H + HEADER_H
  def list_w = (@preview_name.empty? ? width : width - preview_w) - SIDEBAR_W
  def list_h = height - list_y - STATUS_H
  def visible_rows = [list_h / ROW_H, 1].max
  def search_x = width - MARGIN - search_w
  def tool_x(index) = SIDEBAR_W + MARGIN + (index * (tool_w + 8))

  # the toolbar buttons, the search box and the preview give up room when the window is narrow
  def search_w = (width - tool_x(TOOL_LABELS.size) - MARGIN).clamp(SEARCH_MIN_W, SEARCH_W)
  def preview_w = [PREVIEW_W, (width - SIDEBAR_W) / 2].min

  def tool_w
    room = width - SIDEBAR_W - (2 * MARGIN) - SEARCH_MIN_W
    ((room / TOOL_LABELS.size) - 8).clamp(TOOL_MIN_W, TOOL_W)
  end

  def sidebar_item_y(index) = 64 + (index * 40)
  def dialog_rect = [(width - 340) / 2, (height - 160) / 2, 340, 160]

  def keep_selection_visible
    @scroll = @selected if @selected < @scroll
    @scroll = @selected - visible_rows + 1 if @selected >= @scroll + visible_rows
    @scroll = @scroll.clamp(0, [@visible.size - visible_rows, 0].max)
  end

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    draw_sidebar(canvas)
    draw_toolbar(canvas)
    draw_list(canvas)
    draw_preview(canvas) unless @preview_name.empty?
    draw_status_bar(canvas)
    draw_delete_dialog(canvas) if @confirming_delete
  end

  def draw_sidebar(canvas)
    canvas.fill(0, 0, SIDEBAR_W, canvas.h, Theme::PANEL)
    canvas.fill(SIDEBAR_W - 1, 0, 1, canvas.h, Theme::BORDER)
    canvas.text(MARGIN + 4, 20, 'Files', Theme::TEXT, Gfx::TITLE)
    FILTERS.each_with_index do |label, index|
      y = sidebar_item_y(index)
      draw_sidebar_item(canvas, y, label, FILTER_GLYPHS[index], index)
    end
  end

  def draw_sidebar_item(canvas, y, label, glyph, index)
    current = index == @filter
    hot = @hover_part == SIDEBAR && @hover_index == index
    if current
      canvas.rrect(10, y, SIDEBAR_W - 20, 34, 8, 0x26FFFFFF)
      canvas.rrect(10, y + 9, 3, 16, 1, Theme::ACCENT)
    elsif hot
      canvas.rrect(10, y, SIDEBAR_W - 20, 34, 8, 0x14FFFFFF)
    end
    canvas.text(26, y + 9, glyph, current ? Theme::ACCENT : Theme::DIM, Gfx::UI)
    canvas.text(50, y + 9, label, current ? Theme::TEXT : Theme::DIM, current ? Gfx::BOLD : Gfx::UI)
  end

  def draw_toolbar(canvas)
    TOOL_LABELS.each_with_index do |label, index|
      draw_tool_button(canvas, index, label, tool_enabled?(index))
    end
    draw_search_box(canvas)
    canvas.fill(SIDEBAR_W, TOOLBAR_H - 1, canvas.w - SIDEBAR_W, 1, Theme::BORDER)
  end

  def tool_enabled?(index) = index == TOOL_NEW || !selected_file.empty?

  def draw_tool_button(canvas, index, label, enabled)
    x = tool_x(index)
    color = index == TOOL_NEW ? Theme::ACCENT : Theme::PANEL
    if enabled && @pressed_part == TOOLBAR && @pressed_index == index
      color = Gfx.mix(color, 0xFF000000, 0.2)
    elsif enabled && @hover_part == TOOLBAR && @hover_index == index
      color = Gfx.mix(color, 0xFFFFFFFF, 0.1)
    end
    button_w = tool_w
    canvas.rrect(x, 14, button_w, 32, 8, color)
    canvas.text_center(x, 14, button_w, 32, label, enabled ? Theme::TEXT : Theme::FAINT, Gfx::UI)
  end

  def draw_search_box(canvas)
    x = search_x
    box_w = search_w
    canvas.rrect(x, 14, box_w, 32, 8, @search_focused ? Theme::BLUE : Theme::BORDER)
    canvas.rrect(x + 1, 15, box_w - 2, 30, 7, Theme::FIELD)
    canvas.clip(x + 10, 14, box_w - 20, 32)
    if @query.empty? && !@search_focused
      canvas.text(x + 12, 22, 'Search', Theme::FAINT, Gfx::UI)
    else
      after = canvas.text(field_text_x(canvas, @query, x + 12, box_w - 24), 22, @query, Theme::TEXT, Gfx::UI)
      canvas.fill(after + 1, 21, 2, 18, Theme::BLUE) if @search_focused
    end
    canvas.noclip
  end

  def draw_list(canvas)
    x = list_x + MARGIN
    canvas.text(x + 42, TOOLBAR_H + 8, 'Name', Theme::FAINT, Gfx::SMALL)
    canvas.text(list_x + list_w - 16 - canvas.text_w('Size', Gfx::SMALL), TOOLBAR_H + 8, 'Size', Theme::FAINT, Gfx::SMALL)
    return draw_empty_list(canvas) if @visible.empty?

    canvas.clip(list_x, list_y, list_w, list_h)
    row = @scroll
    while row < @visible.size && row < @scroll + visible_rows + 1
      draw_row(canvas, row, list_y + ((row - @scroll) * ROW_H))
      row += 1
    end
    canvas.noclip
  end

  def draw_empty_list(canvas)
    message = @query.empty? ? 'No files here yet' : "Nothing matches \"#{@query}\""
    canvas.text_center(list_x, list_y, list_w, list_h - 20, message, Theme::DIM, Gfx::UI)
    canvas.text_center(list_x, list_y + 24, list_w, list_h - 20, 'Ctrl+N makes a new file', Theme::FAINT, Gfx::SMALL)
  end

  def draw_row(canvas, row, y)
    name = @visible[row]
    x = list_x + 8
    w = list_w - 16
    if row == @selected
      canvas.rrect(x, y + 2, w, ROW_H - 4, 8, Theme::SELECTION)
    elsif @hover_part == LIST && @hover_index == row
      canvas.rrect(x, y + 2, w, ROW_H - 4, 8, 0x12FFFFFF)
    end
    FileView.icon(canvas, x + 10, y + 6, name)
    size = FileCatalog.human_size(store.read(name).bytesize)
    size_x = x + w - 8 - canvas.text_w(size, Gfx::UI)
    canvas.text(size_x, y + 10, size, Theme::DIM, Gfx::UI)
    name_w = size_x - 16 - (x + 46) # the name gets the room left of the size
    if @renaming && row == @selected
      draw_rename_field(canvas, x + 46, y + 4, name_w)
    else
      canvas.clip(x + 48, y, name_w, ROW_H)
      canvas.text(x + 50, y + 10, name, Theme::TEXT, Gfx::UI)
      canvas.clip(list_x, list_y, list_w, list_h)
    end
  end

  # where a text field's text starts: scrolled left when it is too long, so the end and the cursor show
  def field_text_x(canvas, text, left, room) = [left, left + room - 4 - canvas.text_w(text, Gfx::UI)].min

  def draw_rename_field(canvas, x, y, w)
    canvas.rrect(x, y, w, ROW_H - 8, 6, Theme::BLUE)
    canvas.rrect(x + 1, y + 1, w - 2, ROW_H - 10, 5, Theme::FIELD)
    canvas.clip(x + 4, y, w - 8, ROW_H - 8)
    text_x = field_text_x(canvas, @rename_text, x + 6, w - 12)
    # the whole name starts selected: the first key typed replaces it
    if @rename_all_selected
      canvas.fill(text_x - 1, y + 5, canvas.text_w(@rename_text, Gfx::UI) + 2, 18, Theme::SELECTION)
    end
    after = canvas.text(text_x, y + 6, @rename_text, Theme::TEXT, Gfx::UI)
    canvas.fill(after + 1, y + 5, 2, 18, Theme::BLUE)
    canvas.clip(list_x, list_y, list_w, list_h)
  end

  def draw_preview(canvas)
    pane_w = preview_w
    x = canvas.w - pane_w
    bottom = canvas.h - STATUS_H
    canvas.fill(x, TOOLBAR_H, 1, bottom - TOOLBAR_H, Theme::BORDER)
    canvas.rrect(x + 12, TOOLBAR_H + 12, pane_w - 24, bottom - TOOLBAR_H - 24, 10, Theme::FIELD)
    draw_preview_header(canvas, x + 24, TOOLBAR_H + 26, pane_w - 48)
    FileView.wrapped_text(canvas, x + 24, TOOLBAR_H + 84, pane_w - 48, bottom - TOOLBAR_H - 108,
                          store.read(@preview_name))
  end

  def draw_preview_header(canvas, x, y, w)
    FileView.icon(canvas, x, y + 2, @preview_name)
    canvas.clip(x + 36, y, w - 62, 44)
    canvas.text(x + 38, y - 2, @preview_name, Theme::TEXT, Gfx::BOLD)
    canvas.noclip
    size = FileCatalog.human_size(store.read(@preview_name).bytesize)
    canvas.text(x + 38, y + 18, "#{FileCatalog.kind_name(@preview_name)}  •  #{size}", Theme::FAINT, Gfx::SMALL)
    close_hot = @hover_part == PREVIEW_CLOSE
    close_x = x + w - 26
    canvas.rrect(close_x, y - 4, 26, 26, 7, Theme::PANEL) if close_hot
    canvas.text_center(close_x, y - 4, 26, 26, '✕', close_hot ? Theme::TEXT : Theme::DIM)
    canvas.fill(x, y + 46, w, 1, Theme::BORDER)
  end

  def draw_status_bar(canvas)
    y = canvas.h - STATUS_H
    canvas.fill(SIDEBAR_W, y, canvas.w - SIDEBAR_W, STATUS_H, Theme::PANEL)
    canvas.fill(SIDEBAR_W, y, canvas.w - SIDEBAR_W, 1, Theme::BORDER)
    count = @visible.size == 1 ? '1 file' : "#{@visible.size} files"
    total = FileCatalog.human_size(@catalog.total_bytes(@visible))
    summary_end = canvas.text(SIDEBAR_W + MARGIN, y + 8, "#{count}  •  #{total}  •  #{store.storage}", Theme::DIM, Gfx::SMALL)
    hint = 'Enter open   F2 rename   Del delete   Ctrl+N new'
    hint_x = canvas.w - MARGIN - canvas.text_w(hint, Gfx::SMALL)
    canvas.text(hint_x, y + 8, hint, Theme::FAINT, Gfx::SMALL) if hint_x > summary_end + MARGIN
  end

  def draw_delete_dialog(canvas)
    canvas.fill(0, 0, canvas.w, canvas.h, 0x80000000)
    x, y, w, h = dialog_rect
    canvas.shadow(x, y, w, h, 12, 20, 140)
    canvas.rrect(x, y, w, h, 12, Theme::PANEL)
    canvas.rrect_line(x, y, w, h, 12, 0x30FFFFFF)
    canvas.text(x + 20, y + 20, 'Delete this file?', Theme::TEXT, Gfx::BOLD)
    canvas.clip(x + 20, y, w - 40, h)
    canvas.text(x + 20, y + 48, selected_file, Theme::DIM, Gfx::UI)
    canvas.noclip
    canvas.text(x + 20, y + 70, 'This cannot be undone.', Theme::FAINT, Gfx::SMALL)
    canvas.button(x + w - 220, y + h - 52, 96, 34, 'Cancel', hot: @hover_part == DIALOG_CANCEL)
    canvas.button(x + w - 116, y + h - 52, 96, 34, 'Delete', hot: @hover_part == DIALOG_DELETE, primary: true)
  end

  # ---- the mouse ----

  def mouse(event)
    case event.kind
    when 'down' then mouse_down(event)
    when 'up' then mouse_up(event)
    when 'move' then mouse_move(event)
    when 'wheel' then scroll_by(-event.wheel * 3)
    end
  end

  # [part, index] under the pointer
  def part_at(x, y)
    return dialog_part_at(x, y) if @confirming_delete
    return [SIDEBAR, sidebar_index_at(y)] if x < SIDEBAR_W
    return toolbar_part_at(x, y) if y < TOOLBAR_H
    return preview_part_at(x, y) if !@preview_name.empty? && x >= width - preview_w
    return [NOWHERE, -1] if y < list_y || y >= height - STATUS_H

    row = @scroll + ((y - list_y) / ROW_H)
    row < @visible.size ? [LIST, row] : [LIST, -1]
  end

  def sidebar_index_at(y)
    FILTERS.size.times { |index| return index if y >= sidebar_item_y(index) && y < sidebar_item_y(index) + 34 }
    -1
  end

  def toolbar_part_at(x, y)
    return [NOWHERE, -1] if y < 14 || y >= 46
    return [SEARCH, 0] if x >= search_x

    TOOL_LABELS.size.times { |index| return [TOOLBAR, index] if x >= tool_x(index) && x < tool_x(index) + tool_w }
    [NOWHERE, -1]
  end

  def preview_part_at(x, y)
    left = width - 50
    inside = x >= left && x < left + 26 && y >= TOOLBAR_H + 22 && y < TOOLBAR_H + 48
    inside ? [PREVIEW_CLOSE, 0] : [NOWHERE, -1]
  end

  def dialog_part_at(x, y)
    left, top, w, h = dialog_rect
    return [NOWHERE, -1] if y < top + h - 52 || y >= top + h - 18
    return [DIALOG_CANCEL, 0] if x >= left + w - 220 && x < left + w - 124
    return [DIALOG_DELETE, 0] if x >= left + w - 116 && x < left + w - 20

    [NOWHERE, -1]
  end

  def mouse_move(event)
    part, index = part_at(event.x, event.y)
    return if part == @hover_part && index == @hover_index

    @hover_part = part
    @hover_index = index
    invalidate
  end

  def mouse_down(event)
    part, index = part_at(event.x, event.y)
    @pressed_part = part
    @pressed_index = index
    commit_rename if @renaming && !(part == LIST && index == @selected)
    @search_focused = part == SEARCH
    case part
    when SIDEBAR then choose_filter(index)
    when LIST then click_row(index, event.clicks)
    end
    invalidate
  end

  # buttons act on release, when the pointer is still on them
  def mouse_up(event)
    part, index = part_at(event.x, event.y)
    if part == @pressed_part && index == @pressed_index
      case part
      when TOOLBAR then run_tool(index)
      when PREVIEW_CLOSE then close_preview
      when DIALOG_CANCEL then @confirming_delete = false
      when DIALOG_DELETE then delete_selected
      end
    end
    @pressed_part = NOWHERE
    @pressed_index = -1
    invalidate
  end

  def choose_filter(index)
    return if index < 0

    @filter = index
    @scroll = 0
    refresh_list
  end

  def click_row(row, clicks)
    return if row < 0

    select_row(row)
    open_selected if clicks == 2
  end

  def run_tool(index)
    case index
    when TOOL_NEW then new_file
    when TOOL_RENAME then start_rename
    when TOOL_DELETE then ask_delete
    end
  end

  def scroll_by(rows)
    @scroll = (@scroll + rows).clamp(0, [@visible.size - visible_rows, 0].max)
    invalidate
  end

  # ---- the keyboard ----

  def key(event)
    if @confirming_delete
      confirm_key(event)
    elsif @renaming
      rename_key(event)
    elsif event.ctrl
      control_key(event)
    elsif !(@search_focused && search_key?(event))
      list_key(event)
    end
    invalidate
  end

  def control_key(event)
    case event.name
    when 'n' then new_file
    when 'f' then @search_focused = true
    end
  end

  def list_key(event)
    case event.name
    when 'up' then select_row(@selected - 1)
    when 'down' then select_row(@selected + 1)
    when 'home' then select_row(0)
    when 'end' then select_row(@visible.size - 1)
    when 'pgup' then select_row(@selected - visible_rows)
    when 'pgdn' then select_row(@selected + visible_rows)
    when 'enter' then open_selected
    when 'delete' then ask_delete
    when 'f2' then start_rename
    when 'esc' then close_preview_or_search
    else type_to_search(event.char)
    end
  end

  def select_row(row)
    return if @visible.empty?

    @selected = row.clamp(0, @visible.size - 1)
    keep_selection_visible
    @preview_name = selected_file unless @preview_name.empty?
  end

  # typing a letter in the list starts a search
  def type_to_search(char)
    return if char.empty? || char == "\t" || char == "\n"

    @search_focused = true
    @query << char
    refresh_list
  end

  # true when the search box used the key
  def search_key?(event)
    case event.name
    when 'backspace' then @query.chop!
    when 'esc'
      @query = +''
      @search_focused = false
    when 'enter', 'down', 'tab' then @search_focused = false
    else
      return false if event.char.empty? || event.char == "\t"

      @query << event.char
    end
    refresh_list
    true
  end

  def confirm_key(event)
    case event.name
    when 'enter' then delete_selected
    when 'esc' then @confirming_delete = false
    end
  end

  def rename_key(event)
    case event.name
    when 'enter' then commit_rename
    when 'esc' then @renaming = false
    when 'backspace' then @rename_all_selected ? @rename_text.clear : @rename_text.chop!
    when 'left', 'right', 'end' then nil
    else
      return if event.char.empty? || event.char == "\t" || event.char == '/'

      @rename_text.clear if @rename_all_selected
      @rename_text << event.char
    end
    @rename_all_selected = false
  end

  # ---- file operations ----

  def open_selected
    name = selected_file
    return if name.empty?

    @catalog.remember(name)
    if FileCatalog.kind(name) == 'rb' && Apps::NAMES.include?('Code')
      RubyOS.open_file('Code', name)
    else
      @preview_name = name
    end
  end

  def close_preview
    @preview_name = ''
  end

  # Esc in the list: first the preview goes, then a search left behind
  def close_preview_or_search
    return close_preview unless @preview_name.empty?
    return if @query.empty?

    @query = +''
    refresh_list
  end

  def new_file
    name = @catalog.create('untitled', '.txt')
    @query = +''
    @filter = 0 unless FileCatalog.matches?(name, FILTERS[@filter], '')
    refresh_list
    @selected = @visible.index(name) || 0
    keep_selection_visible
    start_rename
  end

  def start_rename
    return if selected_file.empty?

    @renaming = true
    @search_focused = false
    @rename_text = +selected_file
    @rename_all_selected = true # the first key typed replaces the whole name
  end

  def commit_rename
    @renaming = false
    old_name = selected_file
    new_name = @rename_text.strip
    return if new_name == old_name || old_name.empty?
    return wm.notify('A file needs a name') if new_name.empty?
    return wm.notify("#{new_name} already exists") if store.exist?(new_name)

    @catalog.rename(old_name, new_name)
    @preview_name = new_name if @preview_name == old_name
    @visible[@selected] = new_name
    refresh_list
  end

  def ask_delete
    @confirming_delete = true unless selected_file.empty?
  end

  def delete_selected
    name = selected_file
    @confirming_delete = false
    return if name.empty?

    @catalog.delete(name)
    wm.notify("Deleted #{name}")
    refresh_list
  end

  # ---- the system ----

  def resized(_width, _height)
    keep_selection_visible
  end

  # asked to show a file: select it
  def open_file(name)
    @filter = 0
    @query = +''
    refresh_list
    @selected = @visible.index(name) || 0
    keep_selection_visible
  end

  # files change in other apps (the Terminal's write, the Code editor), so look now and then
  def tick
    return if Port.ticks < @next_poll

    @next_poll = Port.ticks + POLL_TICKS
    refresh_list if @catalog.signature != @files_signature
  end
end

# What Files knows about the file store: the kinds of files, the filters,
# and the files opened most recently.
class FileCatalog
  RECENT_LIMIT = 20

  def initialize(store)
    @store = store
    @recent = []
  end

  # the names to list for a filter of Files::FILTERS and a search text
  def names(filter, query)
    candidates = filter == 'Recent' ? @recent.select { |name| @store.exist?(name) } : @store.names
    candidates.select { |name| FileCatalog.matches?(name, filter, query) }
  end

  def self.matches?(name, filter, query)
    return false unless query.empty? || name.downcase.include?(query.downcase)

    case filter
    when 'Ruby' then kind(name) == 'rb'
    when 'Text' then kind(name) == 'txt'
    when 'Other' then kind(name) == ''
    else true
    end
  end

  # 'rb', 'txt' or '' for any other file; files without an extension are text
  def self.kind(name)
    return 'rb' if name.end_with?('.rb')
    return 'txt' if name.end_with?('.txt', '.md') || !name.include?('.')

    ''
  end

  def self.kind_name(name)
    case kind(name)
    when 'rb' then 'Ruby source'
    when 'txt' then 'Text'
    else 'File'
    end
  end

  def self.human_size(bytes)
    return "#{bytes} B" if bytes < 1024
    return format('%.1f KB', bytes / 1024.0) if bytes < 1024 * 1024

    format('%.1f MB', bytes / 1_048_576.0)
  end

  # changes when a file is added, removed or changes size
  def signature
    names = @store.names
    "#{names.join('/')}:#{total_bytes(names)}"
  end

  def total_bytes(names)
    total = 0
    names.each { |name| total += @store.read(name).bytesize }
    total
  end

  def remember(name)
    @recent.delete(name)
    @recent.unshift(name)
    @recent.pop while @recent.size > RECENT_LIMIT
  end

  # a new empty file named stem + extension, or stem-2 + extension and so on
  def create(stem, extension)
    name = stem + extension
    number = 2
    while @store.exist?(name)
      name = "#{stem}-#{number}#{extension}"
      number += 1
    end
    @store[name] = +''
    remember(name)
    name
  end

  def rename(old_name, new_name)
    @store[new_name] = @store.read(old_name)
    @store.delete(old_name)
    @recent.delete(old_name)
    remember(new_name)
  end

  def delete(name)
    @store.delete(name)
    @recent.delete(name)
  end
end

# Drawing shared by the list and the preview of Files.
module FileView
  # a small tile in the color of the file's kind
  def self.icon(canvas, x, y, name)
    kind = FileCatalog.kind(name)
    color = case kind
            when 'rb' then Theme::ACCENT
            when 'txt' then Theme::BLUE
            else Theme::FAINT
            end
    canvas.rrect(x, y, 28, 24, 6, color)
    canvas.text_center(x, y, 28, 24, kind.empty? ? '•' : kind, 0xFFFFFFFF, Gfx::SMALL)
  end

  # the file in the fixed-width font, long lines wrapped
  def self.wrapped_text(canvas, x, y, w, h, content)
    if content.empty?
      canvas.text(x, y, 'This file is empty', Theme::FAINT, Gfx::UI)
      return
    end

    canvas.clip(x, y, w, h)
    line_h = canvas.font_h(Gfx::MONO) + 2
    columns = [w / canvas.text_w('M', Gfx::MONO), 1].max
    bottom = y + h
    content.each_line do |line|
      text = line.chomp.gsub("\t", '  ') # the font has no tab glyph
      loop do
        canvas.text(x, y, text[0, columns], Theme::DIM, Gfx::MONO)
        y += line_h
        text = text[columns, text.size] || ''
        break if text.empty? || y >= bottom
      end
      break if y >= bottom
    end
    canvas.noclip
  end
end
