# Wire: a packet inspector. It lists every Ethernet frame RubyOS's network
# stack (lib/net) receives or sends while the window is open: when, which
# way, which protocol, and a line in words about what the frame says. A click
# on a frame shows its headers, decoded one by one, and its bytes.
#
# The frames come from the tap in Network (lib/net/capture.rb), which keeps
# nothing while no Wire window and no tcpdump is open. PacketDissector and
# PacketDetail (lib/net/dissect*.rb) do the reading.
#
# Typing goes to the filter (arp, dns, tcp, 80, 10.0.2.2, in, out...).
# ↑ ↓ PgUp PgDn Home choose a frame, End or Esc follows the newest again,
# Ctrl+↑ Ctrl+↓ scroll the lower half, F5 pauses, F6 pings the gateway,
# Ctrl+L empties the list, Ctrl+C copies the chosen frame as text.
class Wire < App
  MARGIN = 12
  GAP = 8
  BAR_H = 32
  CHIP_H = 24
  HEAD_H = 22
  ROW_H = 20
  LINE_H = 17
  BUTTONS = %w[Pause Ping Clear].freeze # from the right edge inwards, the last is dropped first
  BUTTON_W = 68
  SMALLEST_FIELD = 110
  CHIPS = %w[All ARP DHCP DNS ICMP TCP HTTP TLS].freeze
  LIST_SHARE = 45 # percent of the room below the bars, when the detail is shown too
  ROOM_FOR_CHIPS = 250 # window heights below which a part is dropped
  ROOM_FOR_DETAIL = 230
  ADDRESS_COLUMNS = 640 # the width from which the list shows the two addresses
  BACKGROUND = 0xFF14151D
  HINT = 'Click a frame, or press ↑ ↓, for its headers and bytes. Type to filter: dns, tcp, 80, 10.0.2.2, in, out. ' \
         'F5 pauses, F6 pings the gateway, Ctrl+L empties the list, End follows the newest, ' \
         'Ctrl+C copies the chosen frame.'.freeze

  def title = 'Wire'
  def icon_glyph = '←→'
  def icon_color = 0xFF7C3AED
  def initial_size = [860, 560]

  def initialize
    super
    @char_w = UI.mono_w
    @field = TextField.new('', 40)
    @filter = PacketFilter.new('')
    @watching = false
    @paused = false
    @taken = [] # the frames this window took from the tap, the newest few hundred
    @frames = [] # those of them the filter lets through: the rows of the list
    @seen = 0 # the number of the newest frame taken
    @selection = -1 # an index into @frames, -1: none
    @top = 0 # the first row shown
    @follow = true # the list stays at its end as frames come
    @detail = [] # the lines of the lower half
    @detail_headers = 0 # how many of them are headers; the others are the bytes
    @detail_number = -1 # the frame they describe
    @detail_top = 0
    @hover = ''
    @ping = nil
    @all_stale = true # what draw has to paint again
    @bar_stale = false
    @list_stale = false
    @detail_stale = false
  end

  # ---- taking frames from the tap ----

  # An app is also made just to show its icon, so the tap opens with the first frame of the window.
  def tick
    return unless RubyOS.net.present?

    unless @watching
      @watching = true
      RubyOS.net.capture.watch
      @seen = RubyOS.net.capture.count
    end
    take_new_frames unless @paused
  end

  def closed
    RubyOS.net.capture.unwatch if @watching
    @watching = false
    @ping&.cancel
  end

  def take_new_frames
    fresh = RubyOS.net.capture.after(@seen)
    return if fresh.empty?

    fresh.each do |frame|
      @seen = frame.number
      forget_oldest if @taken.size >= PacketCapture::KEPT_FRAMES
      @taken << frame
      @frames << frame if @filter.matches?(frame)
    end
    list_changed
  end

  # the list is a ring like the tap's: the oldest frame leaves, and the rows move up with it
  def forget_oldest
    oldest = @taken.shift
    return if @frames.empty? || @frames[0].number != oldest.number

    @frames.shift
    @selection -= 1 if @selection >= 0
    @top -= 1 if @top > 0
  end

  def list_changed
    @top = @follow ? last_top : @top.clamp(0, last_top)
    show_selection
    @list_stale = true
    @bar_stale = true
    invalidate
  end

  def refilter
    chosen = @selection >= 0 ? @frames[@selection].number : -1
    @filter = PacketFilter.new(@field.text)
    @frames = @taken.select { |frame| @filter.matches?(frame) }
    @selection = row_of(chosen)
    @follow = true if @selection < 0
    list_changed
  end

  # the row of the frame with this number, or -1
  def row_of(number)
    row = 0
    row += 1 while row < @frames.size && @frames[row].number != number
    row < @frames.size ? row : -1
  end

  def empty_list
    @taken = []
    @frames = []
    @selection = -1
    @follow = true
    list_changed
  end

  def toggle_pause
    @paused = !@paused
    @bar_stale = true
    invalidate
  end

  # something to look at: one ping to the gateway (an ARP question first, when it is not known yet)
  def ping_gateway
    net = RubyOS.net
    return wm.notify('The network has no address yet.') unless net.up?

    @ping&.cancel
    @ping = net.start(Ping.new(net, IPv4.text(net.gateway), 1))
  end

  # ---- choosing a frame ----

  def choose(index)
    @selection = index.clamp(-1, @frames.size - 1)
    @follow = @selection < 0
    @top = @selection if @selection >= 0 && @selection < @top
    @top = @selection - list_rows + 1 if @selection >= @top + list_rows
    list_changed
  end

  # the lower half describes the chosen frame; it is made again only for another frame
  def show_selection
    number = @selection >= 0 ? @frames[@selection].number : -1
    return if number == @detail_number

    @detail_number = number
    @detail_top = 0
    @detail = []
    if number >= 0
      frame = @frames[@selection]
      @detail = PacketDetail.lines(frame)
      @detail_headers = @detail.size
      @detail << ''
      @detail.concat(PacketDetail.hex_dump(frame.bytes))
    end
    @detail_stale = true
  end

  def scroll_list(rows)
    @top = (@top + rows).clamp(0, last_top)
    @follow = @selection < 0 && @top == last_top
    @list_stale = true
    invalidate
  end

  def scroll_detail(lines)
    @detail_top = (@detail_top + lines).clamp(0, [@detail.size - detail_rows, 0].max)
    @detail_stale = true
    invalidate
  end

  # ---- where things are ----

  # the buttons that leave the filter field some room: [label, x]
  def buttons
    shown = []
    x = width - MARGIN - BUTTON_W
    BUTTONS.each do |label|
      break if x - GAP - MARGIN < SMALLEST_FIELD

      shown << [label, x]
      x -= BUTTON_W + GAP
    end
    shown
  end

  def field_w = width - (2 * MARGIN) - (buttons.size * (BUTTON_W + GAP))
  def chips? = height >= ROOM_FOR_CHIPS
  def chips_top = MARGIN + BAR_H + GAP
  def list_top = chips? ? chips_top + CHIP_H + GAP : chips_top
  def room_below = height - list_top - GAP
  def detail? = room_below >= ROOM_FOR_DETAIL

  def list_rows
    room = detail? ? room_below * LIST_SHARE / 100 : room_below
    [(room - HEAD_H) / ROW_H, 1].max
  end

  def list_h = HEAD_H + (list_rows * ROW_H)
  def last_top = [@frames.size - list_rows, 0].max
  def detail_top = list_top + list_h + GAP
  def detail_h = height - detail_top - GAP
  def detail_rows = [(detail_h - 12) / LINE_H, 1].max

  # the filter chips, each as wide as its name: [label, x, w]
  def chips
    x = MARGIN
    CHIPS.map do |label|
      chip_w = Gfx.text_width(label, Gfx::UI) + 20
      chip = [label, x, chip_w]
      x += chip_w + 6
      chip
    end
  end

  def chip_words(label) = label == 'All' ? '' : label.downcase

  # ---- drawing ----

  # Paints only what changed: a new frame costs the list and the count, not the lower half.
  def draw(canvas)
    @all_stale = true unless @bar_stale || @list_stale || @detail_stale # the window manager asked
    canvas.clear(Theme::WINDOW) if @all_stale
    draw_bar(canvas) if @all_stale || @bar_stale
    draw_list(canvas) if @all_stale || @list_stale
    draw_detail(canvas) if detail? && (@all_stale || @detail_stale)
    @all_stale = false
    @bar_stale = false
    @list_stale = false
    @detail_stale = false
  end

  def draw_bar(canvas)
    canvas.fill(0, 0, width, list_top, Theme::WINDOW)
    @field.draw(canvas, MARGIN, MARGIN, field_w, BAR_H, focused: true, placeholder: 'Filter: dns, tcp, 80, 10.0.2.2…')
    buttons.each do |label, x|
      label = 'Resume' if label == 'Pause' && @paused
      canvas.button(x, MARGIN, BUTTON_W, BAR_H, label, hot: @hover == label, primary: label == 'Resume')
    end
    draw_chips(canvas) if chips?
  end

  def draw_chips(canvas)
    words = @field.text.strip.downcase
    x = MARGIN
    chips.each do |label, left, chip_w|
      chosen = chip_words(label) == words
      canvas.rrect(left, chips_top, chip_w, CHIP_H, CHIP_H / 2, chosen ? Theme.accent : Theme::FIELD)
      canvas.rrect(left, chips_top, chip_w, CHIP_H, CHIP_H / 2, 0x18FFFFFF) if @hover == label && !chosen
      canvas.text_center(left, chips_top, chip_w, CHIP_H, label, chosen ? 0xFFFFFFFF : Theme::TEXT)
      x = left + chip_w + 12
    end
    room = width - MARGIN - x
    status_w = [canvas.text_w(status, Gfx::SMALL), room].min
    UI.text_fit(canvas, width - MARGIN - status_w, chips_top + 5, status, room, status_color, Gfx::SMALL) if room > 40
  end

  def status
    return "The filter does not know “#{@filter.problem}”." unless @filter.problem.empty?
    return 'This machine has no network card.' unless RubyOS.net.present?

    "#{@frames.size} of #{@taken.size} frames, #{@paused ? 'paused' : 'listening'}"
  end

  def status_color = @filter.problem.empty? ? Theme::DIM : Theme::YELLOW

  # text in the fixed-width font, cut to the room it has
  def mono(canvas, x, y, text, room, color)
    fits = room / @char_w
    return if fits < 1

    text = "#{text[0, fits - 1]}#{UI::ELLIPSIS}" if text.length > fits
    canvas.text(x, y, text, color, Gfx::MONO)
  end

  # the columns: [x, width in characters], for the number, the time, the direction, the
  # protocol, the two addresses (0 wide in a narrow window) and the summary
  def columns
    address = width >= ADDRESS_COLUMNS ? 16 : 0
    x = MARGIN + 8
    [5, 10, 4, 6, address, address, 0].map do |characters|
      column = [x, characters]
      x += characters * @char_w
      column
    end
  end

  def draw_list(canvas)
    list_w = width - (2 * MARGIN)
    canvas.rrect(MARGIN, list_top, list_w, list_h, 8, BACKGROUND)
    canvas.rrect(MARGIN, list_top, list_w, HEAD_H, 8, Theme::PANEL)
    cells = columns
    draw_cells(canvas, cells, list_top + 3, %w[No. Time Way Proto From To Summary], Theme::DIM)
    return draw_empty_list(canvas) if @frames.empty?

    row = @top
    last = [@top + list_rows, @frames.size].min
    while row < last
      draw_row(canvas, cells, row, list_top + HEAD_H + ((row - @top) * ROW_H))
      row += 1
    end
    UI.scrollbar(canvas, MARGIN, list_top + HEAD_H, list_w, list_h - HEAD_H, @top, list_rows, @frames.size)
  end

  def draw_row(canvas, cells, row, y)
    frame = @frames[row]
    PacketDissector.describe(frame)
    canvas.fill(MARGIN + 2, y, width - (2 * MARGIN) - 4, ROW_H, Theme::SELECTION) if row == @selection
    bytes = frame.bytes
    texts = [frame.number.to_s, frame.time, frame.direction, frame.protocol,
             PacketDissector.source(bytes), PacketDissector.destination(bytes), frame.summary]
    draw_cells(canvas, cells, y + 2, texts, ProtocolColor.of(frame.protocol))
  end

  def draw_cells(canvas, cells, y, texts, color)
    right = width - MARGIN - 12
    cells.each_with_index do |cell, index|
      x = cell[0]
      room = cell[1] == 0 ? right - x : (cell[1] - 1) * @char_w
      mono(canvas, x, y, texts[index], room, color) if index == 6 || cell[1] > 0
    end
  end

  def draw_empty_list(canvas)
    text = 'No frames yet. Press F6 to ping the gateway, or open Weather.'
    text = 'No frame fits the filter.' unless @taken.empty?
    text = 'This machine has no network card.' unless RubyOS.net.present?
    UI.text_fit(canvas, MARGIN + 12, list_top + HEAD_H + 10, text, width - (2 * MARGIN) - 24, Theme::DIM)
  end

  def draw_detail(canvas)
    detail_w = width - (2 * MARGIN)
    canvas.rrect(MARGIN, detail_top, detail_w, detail_h, 8, BACKGROUND)
    return draw_hint(canvas) if @detail.empty?

    line = @detail_top
    last = [@detail_top + detail_rows, @detail.size].min
    while line < last
      draw_detail_line(canvas, line, detail_top + 6 + ((line - @detail_top) * LINE_H))
      line += 1
    end
    UI.scrollbar(canvas, MARGIN, detail_top, detail_w, detail_h, @detail_top, detail_rows, @detail.size)
  end

  # a header line: its label in the accent's color; a line of bytes: the offset dimmed
  def draw_detail_line(canvas, line, y)
    text = @detail[line]
    x = MARGIN + 10
    room = width - (2 * MARGIN) - 24
    header = line < @detail_headers
    label = header ? PacketDetail::LABEL : 6
    mono(canvas, x, y, text[0, label], room, header ? Theme.accent_light : Theme::FAINT)
    return if text.length <= label

    rest = text[label, text.length - label]
    mono(canvas, x + (label * @char_w), y, rest, room - (label * @char_w), header ? Theme::TEXT : Theme::DIM)
  end

  def draw_hint(canvas)
    columns = [(width - (2 * MARGIN) - 32) / 7, 20].max
    UI.wrap(HINT, columns).each_with_index do |line, index|
      y = detail_top + 12 + (index * 20)
      canvas.text(MARGIN + 14, y, line, Theme::DIM) if y + 20 < detail_top + detail_h
    end
  end

  # ---- mouse and keys ----

  def mouse(event)
    case event.kind
    when 'move' then hover(label_at(event.x, event.y))
    when 'leave' then hover('')
    when 'down' then press(event.x, event.y)
    when 'wheel' then wheel(event)
    end
  end

  def hover(label)
    return if label == @hover

    @hover = label
    @bar_stale = true
    invalidate
  end

  # the label of the button or chip there, or ''
  def label_at(x, y)
    buttons.each do |label, left|
      next unless UI.inside?([left, MARGIN, BUTTON_W, BAR_H], x, y)

      return label == 'Pause' && @paused ? 'Resume' : label
    end
    return '' unless chips?

    chips.each { |label, left, chip_w| return label if UI.inside?([left, chips_top, chip_w, CHIP_H], x, y) }
    ''
  end

  def press(x, y)
    label = label_at(x, y)
    return press_label(label) unless label.empty?

    rows_top = list_top + HEAD_H
    return if x < MARGIN || x >= width - MARGIN || y < rows_top || y >= list_top + list_h

    row = @top + ((y - rows_top) / ROW_H)
    choose(row) if row < @frames.size
  end

  def press_label(label)
    case label
    when 'Pause', 'Resume' then toggle_pause
    when 'Ping' then ping_gateway
    when 'Clear' then empty_list
    else
      @field.text = chip_words(label)
      refilter
    end
  end

  def wheel(event)
    if detail? && event.y >= detail_top
      scroll_detail(event.wheel * 3)
    else
      scroll_list(event.wheel * 3)
    end
  end

  def key(event)
    return if event.ctrl && control_key?(event.name)
    return if !event.ctrl && list_key?(event.name)
    return unless @field.key(event)

    refilter
  end

  def control_key?(name)
    case name
    when 'up' then scroll_detail(-3)
    when 'down' then scroll_detail(3)
    when 'l' then empty_list
    when 'c' then return copy_selection?
    else return false
    end
    true
  end

  def list_key?(name)
    case name
    when 'up' then choose(@selection < 0 ? @frames.size - 1 : [@selection - 1, 0].max)
    when 'down' then choose(@selection < 0 ? @top : @selection + 1)
    when 'pgup' then choose([[@selection, @frames.size - 1].min - list_rows, 0].max) unless @frames.empty?
    when 'pgdn' then choose(@selection + list_rows) unless @frames.empty?
    when 'home' then choose(0)
    when 'end' then choose(-1)
    when 'esc' then leave
    when 'f5' then toggle_pause
    when 'f6' then ping_gateway
    else return false
    end
    true
  end

  # Esc: first out of the chosen frame, then out of the filter
  def leave
    return choose(-1) if @selection >= 0

    @field.clear
    refilter
  end

  # Ctrl+C with a frame chosen copies it; without one the key is the filter field's
  def copy_selection?
    return false if @selection < 0

    Clipboard.text = @detail.join("\n")
    wm.notify("Frame #{@detail_number} copied")
    true
  end

  def resized(_width, _height)
    @top = @follow ? last_top : @top.clamp(0, last_top)
    @detail_top = @detail_top.clamp(0, [@detail.size - detail_rows, 0].max)
    @all_stale = true
    invalidate
  end
end
