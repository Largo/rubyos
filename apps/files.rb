# Files: a file manager for RubyOS.files. A sidebar of filters, a toolbar
# with a search box, the list of files and a read-only preview pane
# (FilePreview). Ruby files open in Code and pictures in Paint.
class Files < App
  FILTERS = ['All files', 'Recent', 'Ruby', 'Text', 'Pictures', 'Other'].freeze
  FILTER_GLYPHS = ['☰', '★', '◆', '■', '▲', '●'].freeze
  TOOL_LABELS = %w[New Rename Duplicate Delete].freeze
  TOOL_NEW = 0
  TOOL_RENAME = 1
  TOOL_DUPLICATE = 2
  TOOL_DELETE = 3

  MARGIN = 16
  SIDEBAR_W = 184
  NARROW_SIDEBAR_W = 52 # only the glyphs of the filters
  NARROW_W = 640 # below this width the sidebar is narrow
  MIN_LIST_W = 220 # the preview is shown only when the list keeps this
  SEARCH_ROOM = 420 # right of the sidebar: narrower, and the search box goes
  TOOLBAR_H = 60
  HEADER_H = 28
  ROW_H = 36
  STATUS_H = 30
  TOOL_W = 76
  SEARCH_W = 200
  SEARCH_MIN_W = 100
  TOOL_MIN_W = 32
  PREVIEW_W = 320
  POLL_TICKS = 100 # how often to look for files other apps changed, in 10 ms

  # the parts of the window a mouse press can start in
  NOWHERE = 0
  SIDEBAR = 1
  TOOLBAR = 2
  SEARCH = 3
  LIST = 4
  PREVIEW = 5
  PREVIEW_CLOSE = 6
  DIALOG_CANCEL = 7
  DIALOG_DELETE = 8
  HEADER = 9 # index 0: the Name column, 1: Size

  def title = 'Files'
  def icon_glyph = '☰'
  def icon_color = 0xFF0EA5E9
  def initial_size = [820, 480]

  def initialize
    super
    @filter = 0
    @search = TextField.new('', 40)
    @search_focused = false
    @selected = 0
    @scroll = 0
    @visible = []
    @catalog = FileCatalog.new(RubyOS.files)
    @preview = FilePreview.new(RubyOS.files)
    @renaming = false
    @rename = TextField.new('', 60)
    @confirming_delete = false
    @sort_by_size = false
    @sort_descending = false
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
    @visible = @catalog.names(FILTERS[@filter], query, @sort_by_size, @sort_descending)
    index = @visible.index(selected_name)
    @selected = index || @selected.clamp(0, [@visible.size - 1, 0].max)
    @files_signature = @catalog.signature
    @preview.close unless @preview.closed? || store.exist?(@preview.name)
    keep_selection_visible
    invalidate
  end

  def selected_file = @selected < @visible.size ? @visible[@selected] : ''
  def query = @search.text

  # ---- geometry: a narrow window loses the sidebar's labels, then the
  # preview, then the search box and the status bar ----

  def sidebar_w = width < NARROW_W ? NARROW_SIDEBAR_W : SIDEBAR_W
  def main_w = width - sidebar_w
  def preview_w = [PREVIEW_W, main_w / 2].min
  def preview_shown? = !@preview.closed? && main_w - preview_w >= MIN_LIST_W
  def list_x = sidebar_w
  def list_y = TOOLBAR_H + HEADER_H
  def list_w = preview_shown? ? main_w - preview_w : main_w
  def status_h = height >= 220 ? STATUS_H : 0
  def list_h = [height - list_y - status_h, 0].max
  def visible_rows = [list_h / ROW_H, 1].max
  def search_shown? = main_w >= SEARCH_ROOM
  def search_w = (width - tool_x(TOOL_LABELS.size) - MARGIN).clamp(SEARCH_MIN_W, SEARCH_W)
  def search_x = width - MARGIN - search_w
  def tool_x(index) = sidebar_w + MARGIN + (index * (tool_w + 8))
  def preview_rect = [width - preview_w, TOOLBAR_H, preview_w, height - TOOLBAR_H - status_h]
  def sidebar_item_y(index) = (width < NARROW_W ? 16 : 64) + (index * 40)

  # the buttons share the room the search box leaves
  def tool_w
    room = main_w - (2 * MARGIN) - (search_shown? ? SEARCH_MIN_W + 8 : 0)
    ((room / TOOL_LABELS.size) - 8).clamp(TOOL_MIN_W, TOOL_W)
  end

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
    @preview.draw(canvas, preview_rect, @hover_part == PREVIEW_CLOSE) if preview_shown?
    draw_status_bar(canvas) if status_h > 0
    draw_delete_dialog(canvas) if @confirming_delete
  end

  def draw_sidebar(canvas)
    canvas.fill(0, 0, sidebar_w, canvas.h, Theme::PANEL)
    canvas.fill(sidebar_w - 1, 0, 1, canvas.h, Theme::BORDER)
    wide = sidebar_w == SIDEBAR_W
    canvas.text(MARGIN + 4, 20, 'Files', Theme::TEXT, Gfx::TITLE) if wide
    FILTERS.each_with_index do |label, index|
      draw_sidebar_item(canvas, sidebar_item_y(index), wide ? label : '', index)
    end
  end

  def draw_sidebar_item(canvas, y, label, index)
    current = index == @filter
    hot = @hover_part == SIDEBAR && @hover_index == index
    item_w = sidebar_w - 20
    canvas.rrect(10, y, item_w, 34, 8, current ? 0x26FFFFFF : 0x14FFFFFF) if current || hot
    canvas.rrect(10, y + 9, 3, 16, 1, Theme::ACCENT) if current
    glyph_x = label.empty? ? 10 + ((item_w - canvas.text_w(FILTER_GLYPHS[index])) / 2) : 26
    canvas.text(glyph_x, y + 9, FILTER_GLYPHS[index], current ? Theme::ACCENT : Theme::DIM, Gfx::UI)
    canvas.text(50, y + 9, label, current ? Theme::TEXT : Theme::DIM, current ? Gfx::BOLD : Gfx::UI)
  end

  def draw_toolbar(canvas)
    TOOL_LABELS.each_with_index { |label, index| draw_tool_button(canvas, index, label) }
    if search_shown?
      @search.draw(canvas, search_x, 14, search_w, 32, focused: @search_focused, placeholder: 'Search  (Ctrl+F)')
    end
    canvas.fill(sidebar_w, TOOLBAR_H - 1, canvas.w - sidebar_w, 1, Theme::BORDER)
  end

  def tool_enabled?(index) = index == TOOL_NEW || !selected_file.empty?

  def draw_tool_button(canvas, index, label)
    x = tool_x(index)
    button_w = tool_w
    label = UI.ellipsis(canvas, label, button_w - 8)
    return UI.disabled_button(canvas, x, 14, button_w, 32, label) unless tool_enabled?(index)

    color = index == TOOL_NEW ? Theme::ACCENT : Theme::PANEL
    if @pressed_part == TOOLBAR && @pressed_index == index
      color = Gfx.mix(color, 0xFF000000, 0.2)
    elsif @hover_part == TOOLBAR && @hover_index == index
      color = Gfx.mix(color, 0xFFFFFFFF, 0.1)
    end
    canvas.rrect(x, 14, button_w, 32, 8, color)
    canvas.text_center(x, 14, button_w, 32, label, Theme::TEXT, Gfx::UI)
  end

  def draw_list(canvas)
    draw_list_header(canvas)
    return draw_empty_list(canvas) if @visible.empty?

    canvas.clip(list_x, list_y, list_w, list_h)
    row = @scroll
    while row < @visible.size && row < @scroll + visible_rows + 1
      draw_row(canvas, row, list_y + ((row - @scroll) * ROW_H))
      row += 1
    end
    canvas.noclip
    UI.scrollbar(canvas, list_x, list_y, list_w, list_h, @scroll, visible_rows, @visible.size)
  end

  # the column titles: a click sorts by the column, another turns the order around
  def draw_list_header(canvas)
    arrow = @sort_descending ? ' ▼' : ' ▲'
    name = @sort_by_size ? 'Name' : "Name#{arrow}"
    size = @sort_by_size ? "Size#{arrow}" : 'Size'
    hot = @hover_part == HEADER ? @hover_index : -1
    canvas.text(list_x + MARGIN + 42, TOOLBAR_H + 8, name, hot == 0 ? Theme::TEXT : Theme::FAINT, Gfx::SMALL)
    size_x = list_x + list_w - 16 - canvas.text_w(size, Gfx::SMALL)
    canvas.text(size_x, TOOLBAR_H + 8, size, hot == 1 ? Theme::TEXT : Theme::FAINT, Gfx::SMALL)
  end

  def draw_status_bar(canvas)
    y = canvas.h - STATUS_H
    canvas.fill(sidebar_w, y, main_w, STATUS_H, Theme::PANEL)
    canvas.fill(sidebar_w, y, main_w, 1, Theme::BORDER)
    count = @visible.size == 1 ? '1 file' : "#{@visible.size} files"
    total = FileCatalog.human_size(@catalog.total_bytes(@visible))
    summary_end = canvas.text(sidebar_w + MARGIN, y + 8, "#{count}  •  #{total}  •  #{store.storage}", Theme::DIM, Gfx::SMALL)
    hint = 'Enter open   Space preview   F2 rename   Ctrl+D duplicate   Del delete'
    hint_x = canvas.w - MARGIN - canvas.text_w(hint, Gfx::SMALL)
    canvas.text(hint_x, y + 8, hint, Theme::FAINT, Gfx::SMALL) if hint_x > summary_end + MARGIN
  end

  def draw_empty_list(canvas)
    message = query.empty? ? 'No files here yet' : "Nothing matches \"#{query}\""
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
      @rename.draw(canvas, x + 44, y + 4, name_w, ROW_H - 8, focused: true)
      canvas.clip(list_x, list_y, list_w, list_h)
    else
      UI.text_fit(canvas, x + 50, y + 10, name, name_w - 4, Theme::TEXT)
    end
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
    when 'move', 'leave' then mouse_move(event)
    when 'wheel' then wheel(event)
    end
  end

  # [part, index] under the pointer
  def part_at(x, y)
    return dialog_part_at(x, y) if @confirming_delete
    return [SIDEBAR, sidebar_index_at(y)] if x < sidebar_w
    return toolbar_part_at(x, y) if y < TOOLBAR_H
    return [@preview.close_button_at?(preview_rect, x, y) ? PREVIEW_CLOSE : PREVIEW, 0] if over_preview?(x)
    return header_part_at(x) if y < list_y
    return [NOWHERE, -1] if y >= height - status_h

    row = @scroll + ((y - list_y) / ROW_H)
    row < @visible.size ? [LIST, row] : [LIST, -1]
  end

  def over_preview?(x) = preview_shown? && x >= width - preview_w

  def sidebar_index_at(y)
    FILTERS.size.times { |index| return index if y >= sidebar_item_y(index) && y < sidebar_item_y(index) + 34 }
    -1
  end

  def toolbar_part_at(x, y)
    return [NOWHERE, -1] if y < 14 || y >= 46
    return [SEARCH, 0] if search_shown? && x >= search_x

    TOOL_LABELS.size.times { |index| return [TOOLBAR, index] if x >= tool_x(index) && x < tool_x(index) + tool_w }
    [NOWHERE, -1]
  end

  def header_part_at(x) = [HEADER, x >= list_x + list_w - 80 ? 1 : 0]

  def dialog_part_at(x, y)
    left, top, w, h = dialog_rect
    return [NOWHERE, -1] if y < top + h - 52 || y >= top + h - 18
    return [DIALOG_CANCEL, 0] if x >= left + w - 220 && x < left + w - 124
    return [DIALOG_DELETE, 0] if x >= left + w - 116 && x < left + w - 20

    [NOWHERE, -1]
  end

  # a pointer that left the window is on nothing
  def mouse_move(event)
    part, index = event.kind == 'leave' ? [NOWHERE, -1] : part_at(event.x, event.y)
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
    when HEADER then sort_by(index == 1)
    end
    invalidate
  end

  # buttons act on release, when the pointer is still on them
  def mouse_up(event)
    part, index = part_at(event.x, event.y)
    if part == @pressed_part && index == @pressed_index
      case part
      when TOOLBAR then run_tool(index)
      when PREVIEW_CLOSE then @preview.close
      when DIALOG_CANCEL then @confirming_delete = false
      when DIALOG_DELETE then delete_selected
      end
    end
    @pressed_part = NOWHERE
    @pressed_index = -1
    invalidate
  end

  # the wheel scrolls what the pointer is over: the preview or the list
  def wheel(event)
    if over_preview?(event.x)
      @preview.scroll(event.wheel * 3)
    else
      @scroll = (@scroll + (event.wheel * 3)).clamp(0, [@visible.size - visible_rows, 0].max)
    end
    invalidate
  end

  def sort_by(size)
    @sort_descending = size == @sort_by_size ? !@sort_descending : size # sizes start with the biggest
    @sort_by_size = size
    refresh_list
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
    when TOOL_DUPLICATE then duplicate_selected
    when TOOL_DELETE then ask_delete
    end
  end

  # ---- the keyboard ----

  def key(event)
    if @confirming_delete
      confirm_key(event)
    elsif @renaming
      rename_key(event)
    elsif @search_focused
      search_key(event)
    elsif event.ctrl
      control_key(event.name)
    else
      list_key(event)
    end
    invalidate
  end

  def control_key(name)
    case name
    when 'n' then new_file
    when 'd' then duplicate_selected
    when 'f' then focus_search
    end
  end

  def focus_search
    @search_focused = search_shown?
    @search.select_all
  end

  def list_key(event)
    case event.name
    when 'up' then select_row(@selected - 1)
    when 'down' then select_row(@selected + 1)
    when 'home' then select_row(0)
    when 'end' then select_row(@visible.size - 1)
    when 'pgup' then page(-1)
    when 'pgdn' then page(1)
    when 'enter' then open_selected
    when 'space' then toggle_preview
    when 'delete' then ask_delete
    when 'f2' then start_rename
    when 'esc' then close_preview_or_search
    else type_to_search(event)
    end
  end

  # PgUp and PgDn turn the pages of the open preview, else of the list
  def page(direction)
    return @preview.scroll(direction * @preview.rows_shown(preview_rect)) if preview_shown?

    select_row(@selected + (direction * visible_rows))
  end

  def select_row(row)
    return if @visible.empty?

    @selected = row.clamp(0, @visible.size - 1)
    keep_selection_visible
    @preview.show(selected_file) unless @preview.closed?
  end

  # typing a letter in the list starts a search
  def type_to_search(event)
    return if event.char.empty? || event.char == "\t" || event.char == "\n" || !search_shown?

    @search_focused = true
    search_key(event)
  end

  def search_key(event)
    case event.name
    when 'esc'
      @search.clear
      @search_focused = false
    when 'enter', 'down', 'tab' then @search_focused = false
    else return unless @search.key(event)
    end
    refresh_list
  end

  def rename_key(event)
    case event.name
    when 'enter' then commit_rename
    when 'esc' then @renaming = false
    else @rename.key(event) unless event.char == '/'
    end
  end

  def confirm_key(event)
    case event.name
    when 'enter' then delete_selected
    when 'esc' then @confirming_delete = false
    end
  end

  # ---- file operations ----

  def open_selected
    name = selected_file
    return if name.empty?

    RecentFiles.remember(name)
    app_name = FileCatalog.app_for(name)
    if app_name.empty?
      @preview.show(name)
    else
      RubyOS.open_file(app_name, name)
    end
  end

  # Space: a look at the selected file without opening its app
  def toggle_preview
    return @preview.close if @preview.name == selected_file

    @preview.show(selected_file) unless selected_file.empty?
  end

  # Esc in the list: first the preview goes, then a search left behind
  def close_preview_or_search
    return @preview.close unless @preview.closed?
    return if query.empty?

    @search.clear
    refresh_list
  end

  def new_file
    reveal(@catalog.create('untitled', '.txt'))
    start_rename
  end

  def duplicate_selected
    return if selected_file.empty?

    copy_name = @catalog.duplicate(selected_file)
    reveal(copy_name)
    wm.notify("Copied to #{copy_name}")
  end

  # shows the file in the list and selects it, whatever was filtered or searched
  def reveal(name)
    @search.clear
    @filter = 0 unless FileCatalog.matches?(name, FILTERS[@filter], '')
    refresh_list
    @selected = @visible.index(name) || 0
    keep_selection_visible
  end

  def start_rename
    return if selected_file.empty?

    @renaming = true
    @search_focused = false
    @rename.text = selected_file
    @rename.select_all # the first key typed replaces the whole name
  end

  def commit_rename
    @renaming = false
    old_name = selected_file
    new_name = @rename.text.strip
    return if new_name == old_name || old_name.empty?
    return wm.notify('A file needs a name') if new_name.empty?
    return wm.notify("#{new_name} already exists") if store.exist?(new_name)

    @catalog.rename(old_name, new_name)
    @preview.show(new_name) if @preview.name == old_name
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
    reveal(name)
  end

  # Files change in other apps (the Terminal's write, the Code editor), and
  # other Files windows open files: look now and then.
  def tick
    return if Port.ticks < @next_poll

    @next_poll = Port.ticks + POLL_TICKS
    refresh_list if @catalog.signature != @files_signature
    invalidate if @preview.refresh?
  end
end

# The files opened most recently, newest first: one list for all the
# windows of Files.
module RecentFiles
  LIMIT = 20
  @names = []
  @version = 0

  def self.names = @names
  # changes with the list, so that a window can tell when to show it again
  def self.version = @version

  def self.remember(name)
    @names.delete(name)
    @names.unshift(name)
    @names.pop while @names.size > LIMIT
    @version += 1
  end

  def self.forget(name)
    @names.delete(name)
    @version += 1
  end
end

# What Files knows about the file store: the kinds of files, the filters,
# the order of the list and the apps that open a file.
class FileCatalog
  def initialize(store)
    @store = store
  end

  # the names to list for a filter of Files::FILTERS and a search text,
  # by name or by size
  def names(filter, query, by_size, descending)
    candidates = filter == 'Recent' ? RecentFiles.names.select { |name| @store.exist?(name) } : @store.names
    listed = candidates.select { |name| FileCatalog.matches?(name, filter, query) }
    return listed if filter == 'Recent' # newest first

    listed = listed.sort_by { |name| @store.read(name).bytesize } if by_size
    descending ? listed.reverse : listed
  end

  def self.matches?(name, filter, query)
    return false unless query.empty? || name.downcase.include?(query.downcase)

    case filter
    when 'Ruby' then kind(name) == 'rb'
    when 'Text' then kind(name) == 'txt'
    when 'Pictures' then kind(name) == 'paint'
    when 'Other' then kind(name) == ''
    else true
    end
  end

  # 'rb', 'txt', 'paint' or '' for any other file; files without an extension are text
  def self.kind(name)
    return 'rb' if name.end_with?('.rb')
    return 'paint' if name.end_with?('.paint')
    return 'txt' if name.end_with?('.txt', '.md') || !name.include?('.')

    ''
  end

  def self.kind_name(name)
    case kind(name)
    when 'rb' then 'Ruby source'
    when 'txt' then 'Text'
    when 'paint' then 'Picture'
    else 'File'
    end
  end

  # the app that opens the file, or '' when Files shows it itself
  def self.app_for(name)
    app_name = { 'rb' => 'Code', 'paint' => 'Paint' }.fetch(kind(name), '')
    Apps::NAMES.include?(app_name) ? app_name : ''
  end

  def self.human_size(bytes)
    return "#{bytes} B" if bytes < 1024
    return format('%.1f KB', bytes / 1024.0) if bytes < 1024 * 1024

    format('%.1f MB', bytes / 1_048_576.0)
  end

  # changes when a file is added, removed or changes size, or one is opened
  def signature
    names = @store.names
    "#{names.join('/')}:#{total_bytes(names)}:#{RecentFiles.version}"
  end

  def total_bytes(names)
    total = 0
    names.each { |name| total += @store.read(name).bytesize }
    total
  end

  # a new empty file named stem + extension, or stem-2 + extension and so on
  def create(stem, extension)
    name = unused_name(stem, extension)
    @store[name] = +''
    RecentFiles.remember(name)
    name
  end

  # a copy of the file: notes.txt becomes notes-copy.txt; answers the new name
  def duplicate(name)
    dot = name.rindex('.')
    dot = name.length if dot.nil? || dot == 0
    copy_name = unused_name("#{name[0, dot]}-copy", name[dot, name.length - dot])
    @store[copy_name] = @store.read(name).dup
    copy_name
  end

  def unused_name(stem, extension)
    name = stem + extension
    number = 2
    while @store.exist?(name)
      name = "#{stem}-#{number}#{extension}"
      number += 1
    end
    name
  end

  def rename(old_name, new_name)
    @store[new_name] = @store.read(old_name)
    @store.delete(old_name)
    RecentFiles.forget(old_name)
    RecentFiles.remember(new_name)
  end

  def delete(name)
    @store.delete(name)
    RecentFiles.forget(name)
  end
end

# The preview pane of Files: the text of a file, wrapped at words and
# scrolled, or a picture made by Paint, drawn small. It keeps a copy of
# what it shows, to tell when the file was changed by another app.
class FilePreview
  PAD = 24
  HEADER_H = 84
  LINE_H = 18

  attr_reader :name

  def initialize(store)
    @store = store
    @name = ''
    @shown_text = ''
    @rows = []
    @columns = 0
    @first_row = 0
    @picture = nil
    @thumbnail = nil
  end

  def closed? = @name.empty?

  def close
    @name = ''
    @shown_text = ''
    @rows = []
    @picture = nil
    @thumbnail = nil
  end

  def show(name)
    return if name == @name

    @name = name
    @first_row = 0
    read_file
  end

  # true when the file changed since it was read; it is read again
  def refresh?
    return false if closed? || !@store.exist?(@name) || @store.read(@name) == @shown_text

    read_file
    true
  end

  def scroll(rows)
    @first_row = [@first_row + rows, 0].max # draw keeps it inside the text
  end

  def rows_shown(rect) = [(rect[3] - HEADER_H - (2 * PAD)) / LINE_H, 1].max

  def close_button_rect(rect) = [rect[0] + rect[2] - PAD - 26, rect[1] + 22, 26, 26]
  def close_button_at?(rect, x, y) = UI.inside?(close_button_rect(rect), x, y)

  def draw(canvas, rect, close_hot)
    x, y, w, h = rect
    canvas.fill(x, y, 1, h, Theme::BORDER)
    canvas.rrect(x + 12, y + 12, w - 24, h - 24, 10, Theme::FIELD)
    draw_header(canvas, rect, close_hot)
    body = [x + PAD, y + HEADER_H, w - (2 * PAD), h - HEADER_H - PAD]
    canvas.clip(body[0], body[1], body[2], body[3])
    @picture ? draw_picture(canvas, body) : draw_text(canvas, body, rows_shown(rect))
    canvas.noclip
  end

  private

  def read_file
    @shown_text = @store.read(@name).dup
    @columns = 0 # wrapped again at the next draw
    @picture = FileCatalog.kind(@name) == 'paint' ? PaintFile.decode(@shown_text) : nil
    @thumbnail = nil
  end

  def draw_header(canvas, rect, close_hot)
    x = rect[0] + PAD
    y = rect[1] + 26
    w = rect[2] - (2 * PAD)
    FileView.icon(canvas, x, y + 2, @name)
    UI.text_fit(canvas, x + 38, y - 2, @name, w - 70, Theme::TEXT, Gfx::BOLD)
    about = "#{FileCatalog.kind_name(@name)}  •  #{FileCatalog.human_size(@shown_text.bytesize)}"
    UI.text_fit(canvas, x + 38, y + 18, about, w - 70, Theme::FAINT, Gfx::SMALL)
    close_x, close_y, close_w, close_h = close_button_rect(rect)
    canvas.rrect(close_x, close_y, close_w, close_h, 7, Theme::PANEL) if close_hot
    canvas.text_center(close_x, close_y, close_w, close_h, '✕', close_hot ? Theme::TEXT : Theme::DIM)
    canvas.fill(x, y + 46, w, 1, Theme::BORDER)
  end

  def draw_text(canvas, body, rows_shown)
    x, y, w, h = body
    return canvas.text(x, y, 'This file is empty', Theme::FAINT, Gfx::UI) if @shown_text.empty?

    wrap_for([(w - 10) / UI.mono_w, 1].max)
    @first_row = @first_row.clamp(0, [@rows.size - rows_shown, 0].max)
    row = @first_row
    while row < @rows.size && row <= @first_row + rows_shown
      canvas.text(x, y + ((row - @first_row) * LINE_H), @rows[row], Theme::DIM, Gfx::MONO)
      row += 1
    end
    UI.scrollbar(canvas, x, y, w + 8, h, @first_row, rows_shown, @rows.size)
  end

  def wrap_for(columns)
    return if columns == @columns

    @columns = columns
    @rows = UI.wrap(@shown_text, columns)
  end

  # the picture as large as fits, scaled once for this size of the pane
  def draw_picture(canvas, body)
    x, y, w, h = body
    picture_w = [w, @picture.w].min
    picture_h = @picture.h * picture_w / @picture.w
    if picture_h > h
      picture_h = h
      picture_w = @picture.w * h / @picture.h
    end
    return if picture_w < 8 || picture_h < 8

    if @thumbnail.nil? || @thumbnail.w != picture_w || @thumbnail.h != picture_h
      @thumbnail = Canvas.new(picture_w, picture_h, Theme::FIELD)
      @thumbnail.scale(@picture, 0, 0, picture_w, picture_h)
    end
    canvas.draw(@thumbnail, x + ((w - picture_w) / 2), y)
  end
end

# The icon of a file, in the list and in the preview.
module FileView
  # a small tile in the color of the file's kind
  def self.icon(canvas, x, y, name)
    kind = FileCatalog.kind(name)
    color = case kind
            when 'rb' then Theme::ACCENT
            when 'txt' then Theme::BLUE
            when 'paint' then 0xFFD946EF
            else Theme::FAINT
            end
    label = { '' => '•', 'paint' => '★' }.fetch(kind, kind)
    canvas.rrect(x, y, 28, 24, 6, color)
    canvas.text_center(x, y, 28, 24, label, 0xFFFFFFFF, Gfx::SMALL)
  end
end
