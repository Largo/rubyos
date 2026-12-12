# Paint: brush, shapes, flood fill and eraser on a picture that is saved to
# RubyOS.files as text (PaintFile).
class Paint < App
  TOOLS = %w[Brush Line Rectangle Ellipse Fill Eraser].freeze
  BRUSH_RADII = [1, 3, 6, 12].freeze
  PALETTE = [
    0xFF101118, 0xFF5A5F73, 0xFFB4B8C8, 0xFFFFFFFF, 0xFFE5245E, 0xFFFF8A3D, 0xFFFFC145, 0xFF3DD68C,
    0xFF0EA5A4, 0xFF4C9AFF, 0xFF7C5CFF, 0xFFD946EF, 0xFFFF6B95, 0xFF8B5A2B, 0xFF1E3A8A, 0xFF14532D
  ].freeze
  PAPER = 0xFFFFFFFF
  IMAGE_W = 640
  IMAGE_H = 380
  MARGIN = 16
  TOOL_W = 60
  TOOL_H = 52
  AREA_X = MARGIN + TOOL_W + MARGIN
  AREA_Y = 64
  SWATCH = 26
  UNDO_STEPS = 8
  FILE_FIELD_W = 200

  def title = @file_name.empty? ? 'Paint' : "Paint — #{@file_name}"
  def icon_glyph = '★'
  def icon_color = 0xFFD946EF
  def initial_size = [AREA_X + IMAGE_W + MARGIN, AREA_Y + IMAGE_H + 64]

  def initialize
    super
    @image = Canvas.new(IMAGE_W, IMAGE_H, PAPER)
    @chrome = Canvas.new(1, 1)
    @chrome_stale = true
    @tool = 'Brush'
    @radius = BRUSH_RADII[1]
    @color = PALETTE[0]
    @undo = []
    @file_name = +'drawing.paint'
    @editing_name = false
    @hover = ''
    @dragging = false
    @start_x = 0
    @start_y = 0
    @last_x = 0
    @last_y = 0
  end

  # ---- drawing the window: the chrome is cached, the picture copied over it ----

  def draw(canvas)
    rebuild_chrome if @chrome_stale || @chrome.w != width || @chrome.h != height
    canvas.draw(@chrome, 0, 0)
    canvas.clip(AREA_X, AREA_Y, area_w, area_h)
    canvas.draw(@image, AREA_X, AREA_Y)
    draw_shape(canvas, AREA_X, AREA_Y, @last_x, @last_y) if @dragging && shape_tool?
    canvas.noclip
  end

  def area_w = [IMAGE_W, width - AREA_X - MARGIN].min
  def area_h = [IMAGE_H, height - AREA_Y - 64].min
  def palette_y = AREA_Y + area_h + 16

  def changed_chrome
    @chrome_stale = true
    invalidate
  end

  def rebuild_chrome
    @chrome = Canvas.new(width, height, Theme::WINDOW)
    @chrome_stale = false
    c = @chrome
    c.shadow(AREA_X, AREA_Y, area_w, area_h, 4, 10, 90)
    c.rrect(AREA_X - 1, AREA_Y - 1, area_w + 2, area_h + 2, 4, Theme::BORDER)
    TOOLS.each_with_index { |tool, index| draw_tool_button(c, tool, index) }
    draw_sizes(c)
    draw_file_bar(c)
    draw_palette(c)
  end

  # ---- the tool panel ----

  def tool_rect(index) = [MARGIN, MARGIN + (index * (TOOL_H + 6)), TOOL_W, TOOL_H]

  def draw_tool_button(c, tool, index)
    x, y, w, h = tool_rect(index)
    if tool == @tool
      c.rrect(x, y, w, h, 8, Theme::SELECTION)
      c.rrect_line(x, y, w, h, 8, Theme::BLUE)
    elsif @hover == tool
      c.rrect(x, y, w, h, 8, Theme::PANEL)
    end
    draw_tool_icon(c, tool, x + (w / 2), y + 18)
    label = tool == 'Rectangle' ? 'Rect' : tool
    c.text_center(x, y + 32, w, 16, label, tool == @tool ? Theme::TEXT : Theme::DIM, Gfx::SMALL)
  end

  # a small picture of the tool, centered on (cx, cy)
  def draw_tool_icon(c, tool, cx, cy)
    color = tool == @tool ? Theme::TEXT : Theme::DIM
    case tool
    when 'Brush'
      step = -9
      while step <= 9
        c.circle(cx + step, cy + (Math.sin(step * 0.35) * 5).to_i, 2, color)
        step += 1
      end
    when 'Line'
      c.line(cx - 10, cy + 7, cx + 10, cy - 7, color)
      c.line(cx - 10, cy + 8, cx + 10, cy - 6, color)
    when 'Rectangle' then c.rrect_line(cx - 11, cy - 8, 22, 16, 2, color)
    when 'Ellipse' then c.rrect_line(cx - 12, cy - 8, 24, 16, 8, color)
    when 'Fill' then c.text_center(cx - 12, cy - 11, 24, 22, '◆', color, Gfx::BOLD)
    when 'Eraser' then c.text_center(cx - 12, cy - 11, 24, 22, '⌫', color, Gfx::BOLD)
    end
  end

  def size_rect(index)
    top = tool_rect(TOOLS.size)[1] + 28
    [MARGIN + ((index % 2) * 32), top + ((index / 2) * 32), 28, 28]
  end

  def draw_sizes(c)
    c.text_center(MARGIN, size_rect(0)[1] - 18, TOOL_W, 16, 'Size', Theme::FAINT, Gfx::SMALL)
    BRUSH_RADII.each_with_index do |radius, index|
      x, y, w, h = size_rect(index)
      selected = radius == @radius
      c.rrect(x, y, w, h, 7, selected ? Theme::SELECTION : Theme::PANEL)
      c.circle(x + (w / 2), y + (h / 2), [radius + 1, 10].min, selected ? Theme::TEXT : Theme::DIM)
    end
  end

  # ---- the file bar: name, Open, Save, Undo, Clear ----

  def file_field_rect = [AREA_X, MARGIN, FILE_FIELD_W, 32]

  # [label, x, width] of the buttons in the file bar
  def bar_buttons
    x = AREA_X + FILE_FIELD_W + 8
    buttons = []
    [%w[Open 64], %w[Save 64], %w[Undo 64], %w[Clear 64]].each do |label, size|
      buttons << [label, x, size.to_i]
      x += size.to_i + 8
      x += 16 if label == 'Save' # a gap between the file and the picture buttons
    end
    buttons
  end

  def draw_file_bar(c)
    x, y, w, h = file_field_rect
    c.rrect(x, y, w, h, 7, Theme::FIELD)
    c.rrect_line(x, y, w, h, 7, @editing_name ? Theme::BLUE : Theme::BORDER)
    c.clip(x + 8, y, w - 16, h)
    after = c.text(x + 10, y + 8, @file_name, Theme::TEXT, Gfx::UI)
    c.fill(after + 1, y + 7, 2, 18, Theme::BLUE) if @editing_name
    c.noclip
    bar_buttons.each do |label, left, size|
      enabled = label != 'Undo' || !@undo.empty?
      c.button(left, y, size, h, label, hot: enabled && @hover == label, primary: label == 'Save')
      c.fill(left + 4, y + 4, size - 8, h - 8, 0x80252733) unless enabled
    end
  end

  # ---- the palette ----

  def swatch_x(index) = AREA_X + 56 + (index * (SWATCH + 6))
  def swatch_rect(index) = [swatch_x(index), palette_y + 7, SWATCH, SWATCH]

  def draw_palette(c)
    y = palette_y
    c.rrect(AREA_X, y, 40, 40, 9, Theme::BORDER)
    c.rrect(AREA_X + 3, y + 3, 34, 34, 7, @color)
    PALETTE.each_with_index do |color, index|
      x = swatch_x(index)
      c.rrect(x - 2, y + 5, SWATCH + 4, SWATCH + 4, 8, Theme::TEXT) if color == @color
      c.rrect(x, y + 7, SWATCH, SWATCH, 6, color)
      c.rrect_line(x, y + 7, SWATCH, SWATCH, 6, 0x30FFFFFF)
    end
  end

  # ---- input ----

  def mouse(event)
    case event.kind
    when 'down' then press(event.x, event.y)
    when 'drag' then drag(event.x - AREA_X, event.y - AREA_Y)
    when 'up' then release
    when 'move' then hover(control_at(event.x, event.y))
    end
  end

  def inside?(rect, x, y) = x >= rect[0] && y >= rect[1] && x < rect[0] + rect[2] && y < rect[1] + rect[3]

  # the tool, size ("size 3"), color ("color 5") or button under (x, y), or ''
  def control_at(x, y)
    TOOLS.each_with_index { |tool, index| return tool if inside?(tool_rect(index), x, y) }
    BRUSH_RADII.each_with_index { |_radius, index| return "size #{index}" if inside?(size_rect(index), x, y) }
    bar_buttons.each { |label, left, size| return label if inside?([left, MARGIN, size, 32], x, y) }
    return 'name' if inside?(file_field_rect, x, y)

    PALETTE.size.times { |index| return "color #{index}" if inside?(swatch_rect(index), x, y) }
    ''
  end

  def hover(control)
    return if control == @hover

    @hover = control
    changed_chrome
  end

  def press(x, y)
    if inside?([AREA_X, AREA_Y, area_w, area_h], x, y)
      start_painting(x - AREA_X, y - AREA_Y)
    else
      press_control(control_at(x, y))
    end
  end

  def press_control(control)
    @editing_name = control == 'name'
    if TOOLS.include?(control)
      @tool = control
    elsif control.start_with?('size ')
      @radius = BRUSH_RADII[control[5, 2].to_i]
    elsif control.start_with?('color ')
      @color = PALETTE[control[6, 2].to_i]
    else
      run_command(control)
    end
    changed_chrome
  end

  def run_command(command)
    case command
    when 'Open' then load_file(@file_name)
    when 'Save' then save_file
    when 'Undo' then undo
    when 'Clear' then clear_picture
    end
  end

  def key(event)
    if event.ctrl
      run_command({ 's' => 'Save', 'o' => 'Open', 'z' => 'Undo' }.fetch(event.name, ''))
    elsif @editing_name
      edit_name(event)
    end
    changed_chrome
  end

  def edit_name(event)
    case event.name
    when 'backspace' then @file_name.chop!
    when 'enter', 'esc' then @editing_name = false
    else
      @file_name << event.char if event.char.size == 1 && event.char != "\t" && @file_name.size < 24
    end
    retitle
  end

  # ---- painting ----

  def paint_color = @tool == 'Eraser' ? PAPER : @color
  def shape_tool? = %w[Line Rectangle Ellipse].include?(@tool)

  def start_painting(x, y)
    remember_for_undo
    @editing_name = false
    @start_x = x
    @start_y = y
    @last_x = x
    @last_y = y
    if @tool == 'Fill'
      PaintBrush.flood_fill(@image, x, y, @color)
    else
      @dragging = true
      PaintBrush.stamp(@image, x, y, @radius, paint_color) unless shape_tool?
    end
    changed_chrome # the Undo button turns on
  end

  def drag(x, y)
    return unless @dragging

    PaintBrush.stroke(@image, @last_x, @last_y, x, y, @radius, paint_color) unless shape_tool?
    @last_x = x
    @last_y = y
    invalidate
  end

  def release
    return unless @dragging

    @dragging = false
    draw_shape(@image, 0, 0, @last_x, @last_y) if shape_tool?
    invalidate
  end

  # the shape from the press to (x, y), onto canvas with the picture's top left at (left, top)
  def draw_shape(canvas, left, top, x, y)
    x0 = left + @start_x
    y0 = top + @start_y
    x1 = left + x
    y1 = top + y
    case @tool
    when 'Line' then PaintBrush.stroke(canvas, x0, y0, x1, y1, @radius, @color)
    when 'Rectangle' then PaintBrush.rectangle(canvas, x0, y0, x1, y1, @radius, @color)
    when 'Ellipse' then PaintBrush.ellipse(canvas, x0, y0, x1, y1, @radius, @color)
    end
  end

  def remember_for_undo
    snapshot = Canvas.new(IMAGE_W, IMAGE_H)
    snapshot.draw(@image, 0, 0)
    @undo << snapshot
    @undo.shift while @undo.size > UNDO_STEPS
  end

  def undo
    return if @undo.empty?

    @image = @undo.pop
  end

  def clear_picture
    remember_for_undo
    @image.clear(PAPER)
  end

  # ---- files ----

  def save_file
    return notify_missing_name if @file_name.empty?

    RubyOS.files[@file_name] = PaintFile.encode(@image)
    RubyOS.wm.notify("Saved #{@file_name}")
  end

  def notify_missing_name
    RubyOS.wm.notify('Type a file name first')
    nil
  end

  def load_file(name)
    return notify_missing_name if name.empty?

    text = RubyOS.files[name]
    picture = text ? PaintFile.decode(text) : nil
    unless picture
      RubyOS.wm.notify(text ? "#{name} is not a picture" : "No file called #{name}")
      return
    end
    remember_for_undo
    @image.clear(PAPER)
    @image.draw(picture, 0, 0)
    @file_name = +name
    retitle
  end

  # The title bar and the taskbar show the file name; the window manager
  # repaints them when damaged.
  def retitle
    return unless window

    wm.damage_window(window)
    wm.damage(0, wm.h - WM::TASKBAR_H, wm.w, WM::TASKBAR_H)
  end

  def open_file(name)
    load_file(name)
    changed_chrome
  end
end

# Painting into a Canvas with a round brush. Not anti-aliased: a paint
# program's pixels should be exactly the chosen color, so fill can find them.
module PaintBrush
  # a filled disk, one horizontal run per row
  def self.stamp(canvas, cx, cy, radius, color)
    dy = -radius
    while dy <= radius
      half = Math.sqrt((radius * radius) - (dy * dy) + (radius * 0.8)).to_i
      canvas.fill(cx - half, cy + dy, (2 * half) + 1, 1, color)
      dy += 1
    end
  end

  # disks along the line, close enough to overlap
  def self.stroke(canvas, x0, y0, x1, y1, radius, color)
    distance = [(x1 - x0).abs, (y1 - y0).abs].max
    spacing = [radius / 2, 1].max
    steps = [distance / spacing, 1].max
    step = 0
    while step <= steps
      stamp(canvas, x0 + ((x1 - x0) * step / steps), y0 + ((y1 - y0) * step / steps), radius, color)
      step += 1
    end
  end

  def self.rectangle(canvas, x0, y0, x1, y1, radius, color)
    stroke(canvas, x0, y0, x1, y0, radius, color)
    stroke(canvas, x1, y0, x1, y1, radius, color)
    stroke(canvas, x1, y1, x0, y1, radius, color)
    stroke(canvas, x0, y1, x0, y0, radius, color)
  end

  # the ellipse inside the rectangle from (x0, y0) to (x1, y1), as short strokes
  def self.ellipse(canvas, x0, y0, x1, y1, radius, color)
    center_x = (x0 + x1) / 2.0
    center_y = (y0 + y1) / 2.0
    radius_x = (x1 - x0).abs / 2.0
    radius_y = (y1 - y0).abs / 2.0
    around = 2 * Math::PI * Math.sqrt(((radius_x * radius_x) + (radius_y * radius_y)) / 2)
    segments = [(around / 4).to_i, 12].max
    previous_x = (center_x + radius_x).round
    previous_y = center_y.round
    segment = 1
    while segment <= segments
      angle = 2 * Math::PI * segment / segments
      x = (center_x + (Math.cos(angle) * radius_x)).round
      y = (center_y + (Math.sin(angle) * radius_y)).round
      stroke(canvas, previous_x, previous_y, x, y, radius, color)
      previous_x = x
      previous_y = y
      segment += 1
    end
  end

  # Fills the area of same-colored pixels around (x, y): a run of a row at a
  # time, with the rows above and below it queued on a stack.
  def self.flood_fill(canvas, x, y, color)
    return if x < 0 || y < 0 || x >= canvas.w || y >= canvas.h

    pixels = canvas.px
    target = pixels[(y * canvas.w) + x]
    return if target == color

    stack = [x, y]
    until stack.empty?
      seed_y = stack.pop
      seed_x = stack.pop
      fill_run(canvas, seed_x, seed_y, target, color, stack)
    end
  end

  def self.fill_run(canvas, seed_x, seed_y, target, color, stack)
    pixels = canvas.px
    row = seed_y * canvas.w
    return if pixels[row + seed_x] != target

    left = seed_x
    left -= 1 while left > 0 && pixels[row + left - 1] == target
    right = seed_x
    right += 1 while right < canvas.w - 1 && pixels[row + right + 1] == target
    pixels.fill(color, row + left, right - left + 1)
    queue_runs(canvas, left, right, seed_y - 1, target, stack) if seed_y > 0
    queue_runs(canvas, left, right, seed_y + 1, target, stack) if seed_y < canvas.h - 1
  end

  # one seed for each run of target pixels in row y between left and right
  def self.queue_runs(canvas, left, right, y, target, stack)
    pixels = canvas.px
    row = y * canvas.w
    inside_run = false
    x = left
    while x <= right
      matches = pixels[row + x] == target
      if matches && !inside_run
        stack << x
        stack << y
      end
      inside_run = matches
      x += 1
    end
  end
end

# The picture file: a header line, the size, then one line per row of runs
# "count:RRGGBB"; a row equal to the one above is just "=".
module PaintFile
  HEADER = 'RubyOS paint 1'.freeze
  MAX_SIDE = 2048 # a damaged or hostile size line must not allocate gigabytes

  def self.encode(canvas)
    lines = [HEADER, "#{canvas.w} #{canvas.h}"]
    previous = ''
    canvas.h.times do |y|
      row = encode_row(canvas.px, y * canvas.w, canvas.w)
      lines << (row == previous ? '=' : row)
      previous = row
    end
    "#{lines.join("\n")}\n"
  end

  def self.encode_row(pixels, start, width)
    runs = []
    x = 0
    while x < width
      color = pixels[start + x]
      count = 1
      count += 1 while x + count < width && pixels[start + x + count] == color
      runs << format('%d:%06X', count, color & 0xFFFFFF)
      x += count
    end
    runs.join(' ')
  end

  # a Canvas, or nil when the text is not a picture
  def self.decode(text)
    lines = text.split("\n")
    return nil unless lines[0] == HEADER && lines.size >= 2

    width, height = lines[1].split.map(&:to_i)
    return nil unless width && height && width.between?(1, MAX_SIDE) && height.between?(1, MAX_SIDE)
    return nil if lines.size < height + 2

    canvas = Canvas.new(width, height, Paint::PAPER)
    height.times { |y| decode_row(canvas, y, lines[y + 2]) }
    canvas
  end

  def self.decode_row(canvas, y, line)
    start = y * canvas.w
    if line == '='
      canvas.px[start, canvas.w] = canvas.px[start - canvas.w, canvas.w] if y > 0
      return
    end
    x = 0
    line.split.each do |run|
      count, hex = run.split(':')
      count = count.to_i.clamp(0, canvas.w - x)
      canvas.px.fill(0xFF000000 | hex.to_s.to_i(16), start + x, count)
      x += count
    end
  end
end
