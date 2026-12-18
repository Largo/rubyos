# X-ray: what Spinel made of the kernel that is running. Three panes: the
# kernel's classes, the methods of one, and for a method the signature
# Spinel inferred, its Ruby and the C Spinel emitted (apps/xray_listing.rb).
# The data comes from the build (lib/xray_data.rb, tools/xray.rb).
require_relative 'xray_map'

class Xray < App
  CLASSES = 0
  MEMBERS = 1
  LISTING = 2
  SUMMARY_H = 44
  TITLE_H = 56 # the name of the method above its listing
  STATUS_H = 26
  ROW_H = 24
  NARROW_W = 520 # below this width only the pane with the keyboard shows
  SORT_W = 112
  WHEEL_ROWS = 3
  MAP_BTN_W = 62
  FIRST_CLASS = 'Raster'.freeze
  HINT = 'Tab or ← →: pane   ↑ ↓ PgUp PgDn Home End: move   S: sort by size or name'.freeze
  MAP_HINT = 'M: list   arrows: pan   +/-: zoom   F: focus   Home: fit   click: select   Enter: open'.freeze

  # @rbs (Integer) -> String
  def self.bytes_text(bytes)
    return "#{bytes} B" if bytes < 1000
    return format('%.1f KB', bytes / 1024.0) if bytes < 1_000_000

    format('%.1f MB', bytes / 1_048_576.0)
  end

  def title = 'X-ray'
  def icon_glyph = 'X'
  def icon_color = 0xFF0E7490
  def initial_size = [1060, 600]

  # @rbs @body: Array[Integer]

  def initialize
    super
    @classes = XrayData.classes
    @class_order = []
    @class_pick = 0
    @class_scroll = 0
    @members = []
    @ivars = []
    @member_order = []
    @member_pick = 0 # 0 is the row about the class, the methods follow
    @member_scroll = 0
    @body = []
    @body_loaded = false
    @listing = XrayListing.new
    @listing_scroll = 0
    @focus = CLASSES
    @by_size = false
    @map = XrayMap.new
    @map_mode = false
    start
  end

  # opens on a class worth a look: the pixel loops
  def start
    return if @classes.empty?

    order_classes
    first = 0
    @class_order.each { |index| first = index if @classes[index].name == FIRST_CLASS }
    choose_class(@class_order.index(first).to_i)
    choose_member(1)
    @focus = MEMBERS
  end

  def resized(_width, _height)
    show_member
    invalidate
  end

  # ---- the three panes ----

  # the size of the window as Integers: App answers any number
  def view_w = width.to_i
  def view_h = height.to_i

  def narrow? = view_w < NARROW_W
  def pane_top = SUMMARY_H
  def pane_h = [view_h - SUMMARY_H - STATUS_H, ROW_H].max
  def class_w = (view_w * 19 / 100).clamp(130, 210)
  def member_w = (view_w * 24 / 100).clamp(150, 260)
  def list_rows = [pane_h / ROW_H, 1].max
  def listing_h = [pane_h - TITLE_H, XrayListing::LINE_H].max

  # [x, width] of the pane; the width is 0 when it does not show
  # @rbs (Integer) -> Array[Integer]
  def pane_span(pane)
    return [0, pane == @focus ? view_w : 0] if narrow?

    case pane
    when CLASSES then [0, class_w]
    when MEMBERS then [class_w, member_w]
    else [class_w + member_w, view_w - class_w - member_w]
    end
  end

  # @rbs (Integer) -> Integer
  def pane_at(x)
    [CLASSES, MEMBERS, LISTING].each do |pane|
      left, w = pane_span(pane)
      return pane if x >= left && x < left + w
    end
    LISTING
  end

  def map_shown? = GraphMapData.present?
  def map_mode? = @map_mode
  def map_button_rect = [view_w - MAP_BTN_W - 10, 8, MAP_BTN_W, SUMMARY_H - 16]

  def sort_rect
    right = map_shown? ? view_w - MAP_BTN_W - 18 : view_w - 10
    [right - SORT_W, 8, SORT_W, SUMMARY_H - 16]
  end

  def sort_shown? = view_w >= (2 * SORT_W) + (map_shown? ? MAP_BTN_W + 8 : 0)

  # ---- choosing ----

  def order_classes
    @class_order = (0...@classes.length).to_a
    @class_order = @class_order.sort_by { |index| -@classes[index].code_bytes } if @by_size
  end

  def order_members
    @member_order = (0...@members.length).to_a
    @member_order = @member_order.sort_by { |index| -@members[index].code_bytes } if @by_size
  end

  # @rbs () -> XrayClass
  def chosen_class = @classes[@class_order[@class_pick]]

  # @rbs () -> XrayMethod
  def chosen_method = @members[@member_order[@member_pick - 1]]

  def member_rows = @members.length + 1

  # @rbs (Integer) -> void
  def choose_class(pick)
    @class_pick = pick.clamp(0, @classes.length - 1)
    @class_scroll = scroll_to_show(@class_scroll, @class_pick, @classes.length)
    @members = []
    @ivars = []
    chosen_class.rows.each do |row|
      fields = row.split("\t")
      if fields[0] == 'M'
        @members.push(XrayMethod.new(fields))
      else
        @ivars << fields[1].to_s
      end
    end
    @body_loaded = false
    order_members
    @member_scroll = 0
    choose_member(0)
  end

  # @rbs (Integer) -> void
  def choose_member(pick)
    @member_pick = pick.clamp(0, member_rows - 1)
    @member_scroll = scroll_to_show(@member_scroll, @member_pick, member_rows)
    show_member
  end

  # fills the listing; the Ruby and the C of a class are unpacked when the
  # first of its methods is shown
  def show_member
    return if @classes.empty?

    @listing.fit(pane_span(LISTING)[1])
    @listing_scroll = 0
    if @member_pick == 0
      @listing.show_class(chosen_class, @ivars)
    else
      unless @body_loaded
        @body = chosen_class.body
        @body_loaded = true
      end
      @listing.show_method(chosen_method, @body)
    end
    invalidate
  end

  # the scroll position that keeps row pick in view
  # @rbs (Integer, Integer, Integer) -> Integer
  def scroll_to_show(scroll, pick, total)
    scroll = pick if pick < scroll
    scroll = pick - list_rows + 1 if pick >= scroll + list_rows
    scroll.clamp(0, [total - list_rows, 0].max)
  end

  # @rbs (Integer) -> void
  def scroll_listing(rows)
    last = [@listing.size - @listing.rows_in(listing_h), 0].max
    @listing_scroll = (@listing_scroll + rows).clamp(0, last)
    invalidate
  end

  def toggle_sort
    kept_class = @class_order[@class_pick]
    kept_member = @member_pick > 0 ? @member_order[@member_pick - 1] : -1
    @by_size = !@by_size
    order_classes
    order_members
    @class_pick = @class_order.index(kept_class).to_i
    @class_scroll = scroll_to_show(@class_scroll, @class_pick, @classes.length)
    @member_pick = kept_member < 0 ? 0 : @member_order.index(kept_member).to_i + 1
    @member_scroll = scroll_to_show(@member_scroll, @member_pick, member_rows)
    invalidate
  end

  # ---- keys and mouse ----

  def key(event)
    if XrayMap.toggle_key?(event) || map_mode?
      handle_map_key(event)
      return
    end
    return if @classes.empty?

    case event.name
    when 'tab' then focus_on(@focus + (event.shift ? 2 : 1))
    when 'right', 'enter' then focus_on([@focus + 1, LISTING].min)
    when 'left' then focus_on([@focus - 1, CLASSES].max)
    when 'up' then move(-1)
    when 'down' then move(1)
    when 'pgup' then move(-page_rows)
    when 'pgdn' then move(page_rows)
    when 'home' then move(-1_000_000)
    when 'end' then move(1_000_000)
    when 's' then toggle_sort
    end
  end

  def handle_map_key(event)
    return toggle_map if XrayMap.toggle_key?(event)

    @map.layout(0, pane_top, view_w, pane_h)
    action = @map.key(event)
    return if action == :none

    if action == :open
      open_map_selection
    else
      @map_mode = false if action == :list
      invalidate
    end
  end

  def toggle_map
    return unless map_shown? || @map_mode

    @map_mode = !@map_mode
    if @map_mode && map_shown?
      @map.layout(0, pane_top, view_w, pane_h)
      @map.select_by_label(chosen_class.name) unless @classes.empty?
    end
    invalidate
  end

  # Opens an X-ray class selected and, when the map is available, switches to
  # Map zoomed to that class's community. Used by share/scenario addresses.
  def focus_class_map(label)
    text = label.to_s
    return false if text.empty? || @classes.empty?

    index = nil
    @classes.each_with_index { |klass, at| index = at if klass.name.to_s == text }
    return false if index.nil?

    pick = @class_order.index(index)
    return false if pick.nil?

    @focus = CLASSES
    choose_class(pick)
    if map_shown?
      @map_mode = true
      @map.layout(0, pane_top, view_w, pane_h)
      @map.select_by_label(chosen_class.name)
      @map.focus_neighborhood
    end
    invalidate
    true
  end

  def open_map_selection
    index = @map.class_index_for(@classes, @map.selected_label)
    pick = index.nil? ? nil : @class_order.index(index)
    return if pick.nil?

    @map_mode = false
    @focus = CLASSES
    choose_class(pick)
  end

  # @rbs (Integer) -> void
  def focus_on(pane)
    @focus = pane % 3
    show_member if narrow? # the listing is laid out for the width it now has
    invalidate
  end

  def page_rows = @focus == LISTING ? @listing.rows_in(listing_h) - 1 : list_rows - 1

  # @rbs (Integer) -> void
  def move(rows)
    case @focus
    when CLASSES then choose_class(@class_pick + rows)
    when MEMBERS then choose_member(@member_pick + rows)
    else scroll_listing(rows)
    end
  end

  def mouse(event)
    if map_mode?
      map_mouse(event)
      return
    end
    return if @classes.empty?

    case event.kind
    when 'down' then press(event.x.to_i, event.y.to_i)
    when 'wheel' then wheel(event.x.to_i, event.wheel.to_i * WHEEL_ROWS)
    end
  end

  def map_mouse(event)
    if event.kind == 'down' && UI.inside?(map_button_rect, event.x.to_i, event.y.to_i)
      @map_mode = false
      invalidate
      return
    end
    @map.layout(0, pane_top, view_w, pane_h)
    invalidate unless @map.mouse(event) == :none
  end

  # @rbs (Integer, Integer) -> void
  def press(x, y)
    return toggle_map if map_shown? && UI.inside?(map_button_rect, x, y)
    return toggle_sort if sort_shown? && UI.inside?(sort_rect, x, y)
    return if y < pane_top || y >= pane_top + pane_h

    @focus = pane_at(x)
    row = (y - pane_top) / ROW_H
    case @focus
    when CLASSES then choose_class(@class_scroll + row) if @class_scroll + row < @classes.length
    when MEMBERS then choose_member(@member_scroll + row) if @member_scroll + row < member_rows
    end
    invalidate
  end

  # @rbs (Integer, Integer) -> void
  def wheel(x, rows)
    case pane_at(x)
    when CLASSES then @class_scroll = (@class_scroll + rows).clamp(0, [@classes.length - list_rows, 0].max)
    when MEMBERS then @member_scroll = (@member_scroll + rows).clamp(0, [member_rows - list_rows, 0].max)
    else scroll_listing(rows)
    end
    invalidate
  end

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    if map_mode?
      draw_map_mode(canvas)
      return
    end
    if @classes.empty?
      canvas.text_center(0, 0, view_w, view_h, 'This kernel was built without the X-ray data.', Theme::DIM, Gfx::UI)
      return
    end
    draw_summary(canvas)
    draw_classes(canvas)
    draw_members(canvas)
    draw_listing(canvas)
    canvas.fill(0, view_h - STATUS_H, view_w, STATUS_H, Theme::PANEL)
    UI.text_fit(canvas, 12, view_h - STATUS_H + 6, HINT, view_w - 24, Theme::DIM, Gfx::SMALL)
  end

  def draw_map_mode(canvas)
    draw_summary(canvas)
    if map_shown?
      @map.layout(0, pane_top, view_w, pane_h)
      @map.draw(canvas)
    else
      canvas.text_center(0, pane_top, view_w, pane_h, XrayMap::UNAVAILABLE, Theme::DIM, Gfx::UI)
    end
    canvas.fill(0, view_h - STATUS_H, view_w, STATUS_H, Theme::PANEL)
    UI.text_fit(canvas, 12, view_h - STATUS_H + 6, MAP_HINT, [view_w - 24, 1].max, Theme::DIM, Gfx::SMALL)
  end

  def draw_summary(canvas)
    canvas.fill(0, 0, view_w, SUMMARY_H, Theme::PANEL)
    canvas.fill(0, SUMMARY_H - 1, view_w, 1, Theme::BORDER)
    room = view_w - 24
    if map_shown?
      x, y, w, h = map_button_rect
      canvas.button(x, y, w, h, map_mode? ? 'List' : 'Map')
      room = x - 24
    end
    if !map_mode? && sort_shown?
      x, y, w, h = sort_rect
      canvas.button(x, y, w, h, @by_size ? 'Sort: size' : 'Sort: name')
      room = x - 24
    end
    UI.text_fit(canvas, 12, 13, summary, [room, 1].max, Theme::TEXT, Gfx::UI)
  end

  def summary
    text = "The #{XrayData.target} kernel   •   #{XrayData.method_count} methods in #{@classes.length} classes   •   " \
           "#{XrayData.typed_count} fully typed"
    return text unless XrayData.sizes_known?

    "#{text}   •   #{Xray.bytes_text(XrayData.code_bytes)} of machine code from #{XrayData.c_line_count} lines of C"
  end

  def draw_classes(canvas)
    left, w = pane_span(CLASSES)
    return if w == 0

    draw_pane(canvas, left, w, CLASSES)
    list_rows.times do |row|
      pick = @class_scroll + row
      break if pick >= @classes.length

      klass = @classes[@class_order[pick]]
      detail = XrayData.sizes_known? ? Xray.bytes_text(klass.code_bytes) : klass.method_count.to_s
      draw_row(canvas, left, w, row, klass.name, detail, pick == @class_pick, CLASSES)
    end
    UI.scrollbar(canvas, left, pane_top, w, pane_h, @class_scroll, list_rows, @classes.length)
  end

  def draw_members(canvas)
    left, w = pane_span(MEMBERS)
    return if w == 0

    draw_pane(canvas, left, w, MEMBERS)
    list_rows.times do |row|
      pick = @member_scroll + row
      break if pick >= member_rows

      if pick == 0
        draw_row(canvas, left, w, row, 'About the class', '', pick == @member_pick, MEMBERS)
      else
        draw_method_row(canvas, left, w, row, @members[@member_order[pick - 1]], pick == @member_pick)
      end
    end
    UI.scrollbar(canvas, left, pane_top, w, pane_h, @member_scroll, list_rows, member_rows)
  end

  # @rbs (Canvas, Integer, Integer, Integer, XrayMethod, bool) -> void
  def draw_method_row(canvas, left, w, row, method, chosen)
    draw_row(canvas, left, w, row, method.name, method_detail(method), chosen, MEMBERS)
    return if method.typed?

    canvas.circle(left + 9, pane_top + (row * ROW_H) + (ROW_H / 2), 3, XrayListing::UNTYPED_COLOR)
  end

  # @rbs (XrayMethod) -> String
  def method_detail(method)
    return 'inline' if method.inlined?
    return '' unless XrayData.sizes_known?

    method.code_bytes == 0 ? '—' : Xray.bytes_text(method.code_bytes)
  end

  # @rbs (Canvas, Integer, Integer, Integer) -> void
  def draw_pane(canvas, left, w, pane)
    canvas.fill(left, pane_top, w, pane_h, pane == LISTING ? Theme::WINDOW : Theme::FIELD)
    canvas.fill(left + w - 1, pane_top, 1, pane_h, Theme::BORDER) unless pane == LISTING
    canvas.fill(left, pane_top - 1, w, 2, UI::FOCUS) if pane == @focus
  end

  # @rbs (Canvas, Integer, Integer, Integer, String, String, bool, Integer) -> void
  def draw_row(canvas, left, w, row, label, detail, chosen, pane)
    y = pane_top + (row * ROW_H)
    canvas.rrect(left + 3, y + 1, w - 7, ROW_H - 2, 6, pane == @focus ? Theme::SELECTION : Theme::BORDER) if chosen
    detail_w = canvas.text_w(detail, Gfx::SMALL)
    canvas.text(left + w - 14 - detail_w, y + 5, detail, Theme::DIM, Gfx::SMALL)
    UI.text_fit(canvas, left + 18, y + 3, label, w - 40 - detail_w, Theme::TEXT, Gfx::UI)
  end

  def draw_listing(canvas)
    left, w = pane_span(LISTING)
    return if w == 0

    draw_pane(canvas, left, w, LISTING)
    canvas.clip(left, pane_top, w, TITLE_H)
    canvas.text(left + XrayListing::PAD, pane_top + 8, listing_title, Theme::TEXT, Gfx::TITLE)
    UI.text_fit(canvas, left + XrayListing::PAD, pane_top + 38, listing_facts, w - (2 * XrayListing::PAD),
                Theme::DIM, Gfx::SMALL)
    canvas.noclip
    @listing.draw(canvas, left, pane_top + TITLE_H, w, listing_h, @listing_scroll)
  end

  def listing_title
    return chosen_class.name if @member_pick == 0

    name = chosen_method.name
    name.start_with?('self.') ? "#{chosen_class.name}.#{name[5, name.length]}" : "#{chosen_class.name}##{name}"
  end

  def listing_facts
    return "a #{chosen_class.kind} of the running kernel" if @member_pick == 0

    method = chosen_method
    "#{code_fact(method)}   •   #{method.file}, line #{method.line}"
  end

  # @rbs (XrayMethod) -> String
  def code_fact(method)
    return 'inlined into its callers, no machine code of its own' if method.inlined?
    return 'compiled to C' unless XrayData.sizes_known?
    return 'no machine code of its own: the C compiler inlined or dropped it' if method.code_bytes == 0

    "#{method.code_bytes} bytes of #{XrayData.target} machine code"
  end
end
