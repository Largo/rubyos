# Clock: an analog clock with the date and a calendar, a stopwatch and a
# countdown timer. The hardware clock (RTC) keeps UTC.
class ClockApp < App
  VIEWS = %w[Clock Stopwatch Timer].freeze
  WEEKDAYS = %w[Sunday Monday Tuesday Wednesday Thursday Friday Saturday].freeze
  MONTHS = %w[January February March April May June July August September October November December].freeze
  MARGIN = 16
  SEGMENT_W = 116
  SEGMENT_H = 32
  FACE_SIZE = 300
  CALENDAR_CELL_W = 38
  CALENDAR_CELL_H = 28
  CLOCK_VIEW_W = FACE_SIZE + 32 + (7 * CALENDAR_CELL_W) # the face, a gap and the calendar
  BUTTON_W = 120
  BUTTON_H = 40
  RING_RADIUS = 118
  RING_WIDTH = 10
  TIMER_STEP = 60 * 100 # a minute in Port.ticks
  LENGTH_BUTTONS = ['– 1 min', '+ 1 min'].freeze

  def title = 'Clock'
  def icon_glyph = '○'
  def icon_color = 0xFFF59E0B
  def initial_size = [630, 404]

  def initialize
    super
    @view = 0
    @hover = ''
    @face = nil
    @ring = nil
    @second = -1
    @read_at = 0
    @stopwatch_started = 0 # Port.ticks when it last started
    @stopwatch_banked = 0  # ticks counted before that
    @stopwatch_running = false
    @laps = []
    @timer_length = 5 * TIMER_STEP
    @timer_left = @timer_length
    @timer_deadline = 0
    @timer_running = false
    @timer_task = 0
    @shown_count = -1
  end

  # ---- time ----

  def tick
    now = Port.ticks
    case @view
    when 0 then tick_clock(now)
    when 1 then tick_stopwatch(now)
    else tick_timer(now)
    end
  end

  # the RTC changes once a second; reading it ten times a second is enough
  def tick_clock(now)
    return if now < @read_at

    @read_at = now + 10
    second = Clock.second
    return if second == @second

    @second = second
    invalidate
  end

  # twenty updates a second while it runs
  def tick_stopwatch(_now)
    return unless @stopwatch_running

    shown = stopwatch_ticks / 5
    return if shown == @shown_count

    @shown_count = shown
    invalidate
  end

  def tick_timer(now)
    return unless @timer_running
    return timer_finished if now >= @timer_deadline

    seconds_left = timer_seconds_left(now)
    return if seconds_left == @shown_count

    @shown_count = seconds_left
    invalidate
  end

  def stopwatch_ticks = @stopwatch_banked + (@stopwatch_running ? Port.ticks - @stopwatch_started : 0)

  def timer_ticks_left(now) = @timer_running ? [@timer_deadline - now, 0].max : @timer_left

  # rounded up: the display shows 0:00 only when the time is over
  def timer_seconds_left(now) = (timer_ticks_left(now) + 99) / 100

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    draw_segments(canvas)
    case @view
    when 0 then draw_clock(canvas)
    when 1 then draw_stopwatch(canvas)
    else draw_timer(canvas)
    end
  end

  def segments_x = (width - (VIEWS.size * SEGMENT_W)) / 2

  def draw_segments(canvas)
    x = segments_x
    canvas.rrect(x - 3, MARGIN - 3, (VIEWS.size * SEGMENT_W) + 6, SEGMENT_H + 6, 10, Theme::FIELD)
    VIEWS.each_with_index do |name, index|
      left = x + (index * SEGMENT_W)
      if index == @view
        canvas.rrect(left, MARGIN, SEGMENT_W, SEGMENT_H, 8, Theme::PANEL)
      elsif @hover == name
        canvas.rrect(left, MARGIN, SEGMENT_W, SEGMENT_H, 8, 0x10FFFFFF)
      end
      color = index == @view ? Theme::TEXT : Theme::DIM
      canvas.text_center(left, MARGIN, SEGMENT_W, SEGMENT_H, name, color, index == @view ? Gfx::BOLD : Gfx::UI)
    end
  end

  # ---- the clock view ----

  def face_left = [(width - CLOCK_VIEW_W) / 2, MARGIN].max
  def face_top = MARGIN + SEGMENT_H + 32

  def draw_clock(canvas)
    hour = Clock.hour
    minute = Clock.minute
    second = Clock.second
    @face ||= ClockFace.render(FACE_SIZE)
    canvas.draw(@face, face_left, face_top)
    draw_hands(canvas, hour, minute, second)
    draw_digital(canvas, hour, minute, second)
    draw_calendar(canvas, face_left + FACE_SIZE + 32, face_top + 104)
  end

  def draw_hands(canvas, hour, minute, second)
    center_x = face_left + (FACE_SIZE / 2.0)
    center_y = face_top + (FACE_SIZE / 2.0)
    radius = FACE_SIZE / 2.0
    hour_angle = ((hour % 12) * 30.0) + (minute * 0.5)
    minute_angle = (minute * 6.0) + (second * 0.1)
    second_angle = second * 6.0
    ClockFace.hand(canvas, center_x, center_y, hour_angle, radius * 0.5, 10.0, 7.0, Theme::TEXT)
    ClockFace.hand(canvas, center_x, center_y, minute_angle, radius * 0.74, 12.0, 4.5, Theme::TEXT)
    ClockFace.hand(canvas, center_x, center_y, second_angle, radius * 0.82, 22.0, 1.8, Theme::ACCENT)
    canvas.circle(center_x.to_i, center_y.to_i, 6, Theme::ACCENT)
    canvas.circle(center_x.to_i, center_y.to_i, 2, Theme::WINDOW)
  end

  def draw_digital(canvas, hour, minute, second)
    x = face_left + FACE_SIZE + 32
    y = face_top - 4
    after = canvas.text(x, y, format('%02d:%02d', hour, minute), Theme::TEXT, Gfx::HUGE)
    after = canvas.text(after + 4, y + 26, format('%02d', second), Theme::DIM, Gfx::TITLE)
    canvas.text(after + 8, y + 34, Clock.offset == 0 ? 'UTC' : Clock.zone_name, Theme::FAINT, Gfx::SMALL)
    canvas.text(x, y + 76, date_text, Theme::DIM, Gfx::UI)
  end

  def date_text
    year = Clock.year
    month = Clock.month
    day = Clock.day
    "#{WEEKDAYS[CalendarMath.weekday(year, month, day)]}, #{day} #{MONTHS[month - 1]} #{year}"
  end

  def draw_calendar(canvas, x, y)
    year = Clock.year
    month = Clock.month
    today = Clock.day
    canvas.text(x + 4, y, "#{MONTHS[month - 1]} #{year}", Theme::TEXT, Gfx::BOLD)
    %w[Mo Tu We Th Fr Sa Su].each_with_index do |name, column|
      canvas.text_center(x + (column * CALENDAR_CELL_W), y + 28, CALENDAR_CELL_W, 18, name, Theme::FAINT, Gfx::SMALL)
    end
    first_column = (CalendarMath.weekday(year, month, 1) + 6) % 7 # Monday first
    CalendarMath.days_in_month(year, month).times do |index|
      cell = first_column + index
      draw_day(canvas, x + ((cell % 7) * CALENDAR_CELL_W), y + 50 + ((cell / 7) * CALENDAR_CELL_H), index + 1,
               index + 1 == today, cell % 7 >= 5)
    end
  end

  def draw_day(canvas, x, y, day, today, weekend)
    color = weekend ? Theme::DIM : Theme::TEXT
    if today
      canvas.circle(x + (CALENDAR_CELL_W / 2), y + (CALENDAR_CELL_H / 2), 13, Theme::ACCENT)
      color = 0xFFFFFFFF
    end
    canvas.text_center(x, y, CALENDAR_CELL_W, CALENDAR_CELL_H, day.to_s, color, today ? Gfx::BOLD : Gfx::UI)
  end

  # ---- the stopwatch view ----

  def stopwatch_text(ticks)
    format('%02d:%02d.%02d', ticks / 6000, (ticks / 100) % 60, ticks % 100)
  end

  def draw_stopwatch(canvas)
    elapsed = stopwatch_ticks
    canvas.text_center(0, 88, width, 70, stopwatch_text(elapsed), Theme::TEXT, Gfx::HUGE)
    left_label = @stopwatch_running ? 'Lap' : 'Reset'
    right_label = @stopwatch_running ? 'Stop' : 'Start'
    left_x, right_x = button_pair_x
    canvas.button(left_x, 180, BUTTON_W, BUTTON_H, left_label, hot: @hover == left_label)
    canvas.button(right_x, 180, BUTTON_W, BUTTON_H, right_label, hot: @hover == right_label, primary: true)
    draw_laps(canvas, elapsed)
  end

  def button_pair_x = [(width / 2) - BUTTON_W - 8, (width / 2) + 8]

  def draw_laps(canvas, elapsed)
    top = 240
    list_w = 360
    x = (width - list_w) / 2
    canvas.rrect(x, top, list_w, height - top - MARGIN, 10, Theme::PANEL)
    if @laps.empty?
      canvas.text_center(x, top, list_w, 44, 'Laps appear here', Theme::FAINT, Gfx::UI)
      return
    end
    rows = laps_with_current(elapsed)
    rows.each_with_index do |(number, lap, total), row|
      row_y = top + 10 + (row * 26)
      break if row_y + 26 > height - MARGIN

      draw_lap(canvas, x, row_y, list_w, number, lap, total)
    end
  end

  # the running lap first, then the finished ones, newest first: [number, lap ticks, total ticks]
  def laps_with_current(elapsed)
    rows = [[@laps.size + 1, elapsed - @laps[-1], elapsed]]
    index = @laps.size - 1
    while index >= 0
      previous = index > 0 ? @laps[index - 1] : 0
      rows << [index + 1, @laps[index] - previous, @laps[index]]
      index -= 1
    end
    rows
  end

  def draw_lap(canvas, x, y, list_w, number, lap, total)
    canvas.text(x + 16, y, "Lap #{number}", Theme::DIM, Gfx::UI)
    canvas.text(x + 120, y, stopwatch_text(lap), Theme::TEXT, Gfx::MONO)
    total_text = stopwatch_text(total)
    canvas.text(x + list_w - 16 - canvas.text_w(total_text, Gfx::MONO), y, total_text, Theme::FAINT, Gfx::MONO)
  end

  # ---- the timer view ----

  def ring_center = [width / 2, 82 + RING_RADIUS]

  def draw_timer(canvas)
    now = Port.ticks
    left = timer_ticks_left(now)
    center_x, center_y = ring_center
    @ring ||= TimerRing.new(RING_RADIUS, RING_WIDTH)
    @ring.draw(canvas, center_x, center_y, left.to_f / @timer_length, Theme::ACCENT)
    seconds = timer_seconds_left(now)
    canvas.text_center(center_x - 100, center_y - 44, 200, 70, format('%d:%02d', seconds / 60, seconds % 60),
                       Theme::TEXT, Gfx::HUGE)
    total = @timer_length / 100
    canvas.text_center(center_x - 100, center_y + 26, 200, 20, format('of %d:%02d', total / 60, total % 60),
                       Theme::DIM, Gfx::UI)
    timer_buttons.each { |label, x| draw_timer_button(canvas, label, x) }
  end

  # the length can't change while the timer runs: those buttons are dimmed then
  def draw_timer_button(canvas, label, x)
    w = BUTTON_W - 24
    y = timer_buttons_y
    if @timer_running && LENGTH_BUTTONS.include?(label)
      canvas.rrect_line(x, y, w, BUTTON_H, 7, Theme::BORDER)
      canvas.text_center(x, y, w, BUTTON_H, label, Theme::FAINT, Gfx::UI)
    else
      canvas.button(x, y, w, BUTTON_H, label, hot: @hover == label, primary: label == timer_toggle_label)
    end
  end

  def timer_toggle_label
    return 'Pause' if @timer_running

    @timer_left == @timer_length ? 'Start' : 'Resume'
  end

  def timer_buttons_y = 82 + (2 * RING_RADIUS) + 22

  # [label, x] of the buttons under the ring
  def timer_buttons
    labels = [LENGTH_BUTTONS[0], timer_toggle_label, LENGTH_BUTTONS[1], 'Reset']
    step = BUTTON_W - 24 + 12
    x = (width - (labels.size * step) + 12) / 2
    buttons = []
    labels.each_with_index { |label, index| buttons << [label, x + (index * step)] }
    buttons
  end

  # ---- input ----

  def mouse(event)
    case event.kind
    when 'move' then hover(label_at(event.x, event.y))
    when 'down' then press(label_at(event.x, event.y))
    end
  end

  def hover(label)
    return if label == @hover

    @hover = label
    invalidate
  end

  # the name of the segment or button under (x, y), or ''
  def label_at(x, y)
    if y >= MARGIN && y < MARGIN + SEGMENT_H && x >= segments_x
      index = (x - segments_x) / SEGMENT_W
      return VIEWS[index] if index < VIEWS.size
    end
    return stopwatch_label_at(x, y) if @view == 1
    return timer_label_at(x, y) if @view == 2

    ''
  end

  def stopwatch_label_at(x, y)
    return '' unless y >= 180 && y < 180 + BUTTON_H

    left_x, right_x = button_pair_x
    return (@stopwatch_running ? 'Lap' : 'Reset') if x >= left_x && x < left_x + BUTTON_W
    return (@stopwatch_running ? 'Stop' : 'Start') if x >= right_x && x < right_x + BUTTON_W

    ''
  end

  def timer_label_at(x, y)
    return '' unless y >= timer_buttons_y && y < timer_buttons_y + BUTTON_H

    found = timer_buttons.find { |_label, left| x >= left && x < left + BUTTON_W - 24 }
    found ? found[0] : ''
  end

  def press(label)
    index = VIEWS.index(label)
    if index
      show_view(index)
    else
      press_button(label)
    end
    invalidate
  end

  def press_button(label)
    case label
    when 'Start', 'Resume' then @view == 1 ? start_stopwatch : start_timer
    when 'Stop' then stop_stopwatch
    when 'Lap' then @laps << stopwatch_ticks
    when 'Reset' then @view == 1 ? reset_stopwatch : reset_timer
    when 'Pause' then pause_timer
    when '– 1 min' then change_timer(-TIMER_STEP)
    when '+ 1 min' then change_timer(TIMER_STEP)
    end
  end

  def show_view(index)
    @view = index
    @shown_count = -1
  end

  # Space starts and stops the stopwatch or the timer; Tab moves to the next view
  def key(event)
    case event.name
    when 'space'
      return if @view == 0

      press_button(@view == 1 ? stopwatch_toggle_label : timer_toggle_label)
    when 'tab' then show_view((@view + 1) % VIEWS.size)
    else return
    end
    invalidate
  end

  def stopwatch_toggle_label = @stopwatch_running ? 'Stop' : 'Start'

  # ---- the stopwatch ----

  def start_stopwatch
    @stopwatch_started = Port.ticks
    @stopwatch_running = true
  end

  def stop_stopwatch
    @stopwatch_banked = stopwatch_ticks
    @stopwatch_running = false
  end

  def reset_stopwatch
    @stopwatch_banked = 0
    @laps = []
  end

  # ---- the timer: a task watches the deadline, so it rings even when the window is minimized ----

  def start_timer
    @timer_deadline = Port.ticks + @timer_left
    @timer_running = true
    clock = self
    deadline = @timer_deadline
    @timer_task = RubyOS.sched.spawn('timer') do
      Fiber.yield while Port.ticks < deadline
      clock.timer_finished
    end
  end

  # from the timer task, or from tick when that task was ended
  def timer_finished
    return unless @timer_running

    stop_timer_task
    @timer_left = @timer_length
    RubyOS.wm.notify("Timer done: #{@timer_length / 6000} min")
    invalidate
  end

  def pause_timer
    @timer_left = timer_ticks_left(Port.ticks)
    stop_timer_task
  end

  def reset_timer
    stop_timer_task
    @timer_left = @timer_length
  end

  def stop_timer_task
    RubyOS.sched.kill(@timer_task) if @timer_task > 0
    @timer_task = 0
    @timer_running = false
  end

  def change_timer(amount)
    return if @timer_running

    @timer_length = (@timer_length + amount).clamp(TIMER_STEP, 99 * TIMER_STEP)
    @timer_left = @timer_length
  end

  def closed = stop_timer_task
end

# Days and weekdays of the Gregorian calendar
module CalendarMath
  MONTH_OFFSETS = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4].freeze
  DAYS = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31].freeze

  # 0 Sunday .. 6 Saturday (Sakamoto's method)
  def self.weekday(year, month, day)
    year -= 1 if month < 3
    (year + (year / 4) - (year / 100) + (year / 400) + MONTH_OFFSETS[month - 1] + day) % 7
  end

  def self.leap_year?(year) = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0

  def self.days_in_month(year, month) = month == 2 && leap_year?(year) ? 29 : DAYS[month - 1]
end

# The drawing of the clock: the dial (rendered once), the hands and the
# timer's ring, anti-aliased by the distance of each pixel to the shape.
module ClockFace
  NUMERALS = %w[12 1 2 3 4 5 6 7 8 9 10 11].freeze

  def self.render(size)
    face = Canvas.new(size, size, Theme::WINDOW)
    center = size / 2.0
    radius = (size / 2) - 14
    face.shadow(14, 18, 2 * radius, 2 * radius, radius, 14, 90)
    face.circle(size / 2, size / 2, radius, Theme::PANEL)
    face.circle(size / 2, size / 2, radius - 6, 0xFF20222D)
    draw_marks(face, center, radius - 14)
    draw_numerals(face, center, radius - 40)
    face
  end

  def self.draw_marks(face, center, outer)
    60.times do |mark|
      angle = mark * Math::PI / 30
      hour_mark = mark % 5 == 0
      inner = outer - (hour_mark ? 12 : 5)
      sin = Math.sin(angle)
      cos = Math.cos(angle)
      line(face, center + (sin * inner), center - (cos * inner), center + (sin * outer), center - (cos * outer),
           hour_mark ? 3.0 : 1.2, hour_mark ? Theme::TEXT : Theme::FAINT)
    end
  end

  def self.draw_numerals(face, center, distance)
    NUMERALS.each_with_index do |numeral, hour|
      angle = hour * Math::PI / 6
      x = center + (Math.sin(angle) * distance)
      y = center - (Math.cos(angle) * distance)
      face.text_center(x.to_i - 20, y.to_i - 12, 40, 24, numeral, Theme::DIM, Gfx::UI)
    end
  end

  # a hand from tail behind the center to length in front of it; angle in degrees from twelve
  def self.hand(canvas, center_x, center_y, angle, length, tail, thickness, color)
    radians = angle * Math::PI / 180
    sin = Math.sin(radians)
    cos = Math.cos(radians)
    line(canvas, center_x - (sin * tail), center_y + (cos * tail), center_x + (sin * length),
         center_y - (cos * length), thickness, color)
  end

  # A line of the given thickness with round ends. Each row only visits the
  # few pixels near the line, not the whole bounding box: the second hand is
  # redrawn every second, under emulation.
  def self.line(canvas, x0, y0, x1, y1, thickness, color)
    reach = (thickness / 2.0) + 0.5
    segment = [x0, y0, x1 - x0, y1 - y0]
    py = ([y0, y1].min - reach).floor
    bottom = ([y0, y1].max + reach).ceil
    while py <= bottom
      left, right = row_span(segment, py + 0.5, reach)
      line_row(canvas, py, left, right, segment, reach, color) if left <= right
      py += 1
    end
  end

  # [left, right]: the pixels of the row at center_y that can be within reach
  # of the segment; the points of the segment at most reach above or below it,
  # widened by reach
  def self.row_span(segment, center_y, reach)
    x0, y0, along_x, along_y = segment
    first = 0.0
    last = 1.0
    if along_y != 0.0
      first = ((center_y - reach - y0) / along_y).clamp(0.0, 1.0)
      last = ((center_y + reach - y0) / along_y).clamp(0.0, 1.0)
      first, last = last, first if first > last
    end
    near_x = x0 + (first * along_x)
    far_x = x0 + (last * along_x)
    [([near_x, far_x].min - reach).floor, ([near_x, far_x].max + reach).ceil]
  end

  # one row of a line: each pixel covered by how near its center is to the segment
  def self.line_row(canvas, py, left, right, segment, reach, color)
    x0, y0, along_x, along_y = segment
    length_squared = [(along_x * along_x) + (along_y * along_y), 0.0001].max
    center_y = py + 0.5
    px = left
    while px <= right
      center_x = px + 0.5
      t = ((((center_x - x0) * along_x) + ((center_y - y0) * along_y)) / length_squared).clamp(0.0, 1.0)
      off_x = center_x - x0 - (t * along_x)
      off_y = center_y - y0 - (t * along_y)
      distance_squared = (off_x * off_x) + (off_y * off_y)
      if distance_squared < reach * reach
        coverage = reach - Math.sqrt(distance_squared)
        canvas.plot(px, py, color, coverage >= 1.0 ? 255 : (coverage * 255).to_i)
      end
      px += 1
    end
  end
end

# The timer's ring. Its pixels, their angle and their anti-aliasing coverage
# are worked out once; drawing it then only compares angles.
class TimerRing
  def initialize(radius, thickness)
    @offsets_x = []
    @offsets_y = []
    @angles = []
    @coverages = []
    outer = radius + 0.5
    inner = radius - thickness - 0.5
    dy = -radius - 1
    while dy <= radius + 1
      scan_row(dy, inner, outer)
      dy += 1
    end
  end

  def scan_row(dy, inner, outer)
    dx = -outer.ceil
    while dx <= outer.ceil
      center_x = dx + 0.5
      center_y = dy + 0.5
      distance = Math.sqrt((center_x * center_x) + (center_y * center_y))
      if distance > inner && distance < outer
        add_pixel(dx, dy, center_x, center_y, [outer - distance, distance - inner, 1.0].min)
      end
      dx += 1
    end
  end

  def add_pixel(dx, dy, center_x, center_y, coverage)
    angle = Math.atan2(center_x, -center_y) # clockwise from twelve
    angle += 2 * Math::PI if angle < 0
    @offsets_x << dx
    @offsets_y << dy
    @angles << angle
    @coverages << (coverage * 255).to_i
  end

  # the share 0.0..1.0 of the ring, clockwise from twelve, in color; the rest in the border color
  def draw(canvas, center_x, center_y, share, color)
    limit = share * 2 * Math::PI
    index = 0
    while index < @angles.size
      shade = @angles[index] <= limit ? color : Theme::BORDER
      canvas.plot(center_x + @offsets_x[index], center_y + @offsets_y[index], shade, @coverages[index])
      index += 1
    end
  end
end
