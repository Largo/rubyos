# Clock: an analog clock with the date and a calendar, a stopwatch, a
# countdown timer and an alarm. The hardware clock (RTC) keeps UTC.
# Each view lays itself out by the size of the window: the calendar, the
# dial and the timer's ring go when there is no room for them.
class ClockApp < App
  VIEWS = %w[Clock Stopwatch Timer Alarm].freeze
  CLOCK = 0
  STOPWATCH = 1
  TIMER = 2
  ALARM = 3
  WEEKDAYS = %w[Sunday Monday Tuesday Wednesday Thursday Friday Saturday].freeze
  MONTHS = %w[January February March April May June July August September October November December].freeze
  MARGIN = 16
  SEGMENT_W = 116
  SEGMENT_H = 32
  CONTENT_TOP = MARGIN + SEGMENT_H + 16
  FACE_SIZE = 300
  MIN_FACE_SIZE = 120
  CALENDAR_CELL_W = 38
  CALENDAR_CELL_H = 28
  CLOCK_VIEW_W = FACE_SIZE + 32 + (7 * CALENDAR_CELL_W) # the face, a gap and the calendar
  BUTTON_W = 120
  BUTTON_H = 40
  RING_RADIUS = 118
  RING_WIDTH = 10
  RING_TOP = CONTENT_TOP + 40
  PRESET_MINUTES = [1, 3, 5, 10, 25].freeze
  PRESET_W = 64
  LENGTH_BUTTONS = ['– 1 min', '+ 1 min'].freeze
  ALARM_BUTTONS = ['– 1 h', '+ 1 h', '– 1 min', '+ 1 min'].freeze

  def title = 'Clock'
  def icon_glyph = '○'
  def icon_color = 0xFFF59E0B
  def initial_size = [630, 420]

  def initialize
    super
    @view = CLOCK
    @hover = ''
    @face = nil
    @ring = nil
    @second = -1
    @read_at = 0
    @stopwatch = Stopwatch.new
    @timer = Countdown.new
    @alarm = Alarm.new
    @shown_count = -1
  end

  # ---- time ----

  def tick
    now = Port.ticks
    case @view
    when CLOCK then tick_clock(now)
    when STOPWATCH then tick_stopwatch
    when TIMER then tick_timer(now)
    else tick_alarm(now)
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
  def tick_stopwatch
    return unless @stopwatch.running?

    show_count(@stopwatch.ticks / 5)
  end

  def tick_timer(now)
    @timer.finish if @timer.running? && now >= @timer.deadline # when its task was ended
    show_count(@timer.running? ? @timer.seconds_left(now) : -2)
  end

  # the alarm view tells how long until it rings: a look every second is enough
  def tick_alarm(now)
    return if now < @read_at

    @read_at = now + 100
    show_count(@alarm.on? ? @alarm.minutes_left : -2)
  end

  # draws again when the figure a view shows is another one
  def show_count(count)
    return if count == @shown_count

    @shown_count = count
    invalidate
  end

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    draw_segments(canvas)
    case @view
    when CLOCK then draw_clock(canvas)
    when STOPWATCH then draw_stopwatch(canvas)
    when TIMER then draw_timer(canvas)
    else draw_alarm(canvas)
    end
    buttons.each { |label, x, y, w| draw_button(canvas, label, x, y, w) }
  end

  def segment_w = [(width - (2 * MARGIN)) / VIEWS.size, SEGMENT_W].min
  def segments_x = (width - (VIEWS.size * segment_w)) / 2

  def draw_segments(canvas)
    x = segments_x
    canvas.rrect(x - 3, MARGIN - 3, (VIEWS.size * segment_w) + 6, SEGMENT_H + 6, 10, Theme::FIELD)
    VIEWS.each_with_index do |name, index|
      left = x + (index * segment_w)
      if index == @view
        canvas.rrect(left, MARGIN, segment_w, SEGMENT_H, 8, Theme::PANEL)
      elsif @hover == name
        canvas.rrect(left, MARGIN, segment_w, SEGMENT_H, 8, 0x10FFFFFF)
      end
      font = index == @view ? Gfx::BOLD : Gfx::UI
      label = UI.ellipsis(canvas, name, segment_w - 8, font)
      canvas.text_center(left, MARGIN, segment_w, SEGMENT_H, label, index == @view ? Theme::TEXT : Theme::DIM, font)
    end
  end

  # a button of a view; the ones that can't be used now are dimmed
  def draw_button(canvas, label, x, y, w)
    text = UI.ellipsis(canvas, label, w - 8)
    return UI.disabled_button(canvas, x, y, w, BUTTON_H, text) if disabled?(label)

    canvas.button(x, y, w, BUTTON_H, text, hot: @hover == label, primary: primary?(label))
  end

  # the length can't change while the timer runs
  def disabled?(label)
    @view == TIMER && @timer.running? && (LENGTH_BUTTONS.include?(label) || label.end_with?(' m'))
  end

  def primary?(label)
    ['Start', 'Stop', 'Resume', 'Pause', 'Turn on', 'Turn off'].include?(label)
  end

  # big figures, centered, in the largest font that fits the window
  def draw_figures(canvas, y, text)
    font = canvas.text_w(text, Gfx::HUGE) <= width - (2 * MARGIN) ? Gfx::HUGE : Gfx::TITLE
    canvas.text_center(0, y, width, 70, text, Theme::TEXT, font)
  end

  # ---- the clock view ----

  # the dial beside the calendar; in a smaller window the dial alone, as
  # large as fits; in a very small one only the time
  def side_by_side? = width >= CLOCK_VIEW_W + (2 * MARGIN) && height >= CONTENT_TOP + FACE_SIZE + MARGIN
  def face_size = side_by_side? ? FACE_SIZE : [width - (2 * MARGIN), height - CONTENT_TOP - 76, FACE_SIZE].min
  def face_left = side_by_side? ? (width - CLOCK_VIEW_W) / 2 : (width - face_size) / 2

  def draw_clock(canvas)
    hour = Clock.hour
    minute = Clock.minute
    second = Clock.second
    size = face_size
    return draw_figures(canvas, CONTENT_TOP, format('%02d:%02d:%02d', hour, minute, second)) if size < MIN_FACE_SIZE

    @face = ClockFace.render(size) if @face.nil? || @face.w != size
    canvas.draw(@face, face_left, CONTENT_TOP)
    draw_hands(canvas, size, hour, minute, second)
    return draw_time_below(canvas, CONTENT_TOP + size + 4, hour, minute, second) unless side_by_side?

    draw_digital(canvas, hour, minute, second)
    draw_calendar(canvas, face_left + FACE_SIZE + 32, CONTENT_TOP + 104)
  end

  def draw_hands(canvas, size, hour, minute, second)
    center_x = face_left + (size / 2.0)
    center_y = CONTENT_TOP + (size / 2.0)
    radius = size / 2.0
    thickness = size / 300.0
    hour_angle = ((hour % 12) * 30.0) + (minute * 0.5)
    minute_angle = (minute * 6.0) + (second * 0.1)
    ClockFace.hand(canvas, center_x, center_y, hour_angle, radius * 0.5, 10.0, 7.0 * thickness, Theme::TEXT)
    ClockFace.hand(canvas, center_x, center_y, minute_angle, radius * 0.74, 12.0, 4.5 * thickness, Theme::TEXT)
    ClockFace.hand(canvas, center_x, center_y, second * 6.0, radius * 0.82, 22.0 * thickness, 1.8, Theme::ACCENT)
    canvas.circle(center_x.to_i, center_y.to_i, 6, Theme::ACCENT)
    canvas.circle(center_x.to_i, center_y.to_i, 2, Theme::WINDOW)
  end

  def zone_label = Clock.offset == 0 ? 'UTC' : Clock.zone_name

  def draw_time_below(canvas, y, hour, minute, second)
    time = format('%02d:%02d:%02d %s', hour, minute, second, zone_label)
    canvas.text_center(0, y, width, 30, time, Theme::TEXT, Gfx::TITLE)
    date = UI.ellipsis(canvas, date_text, width - (2 * MARGIN))
    canvas.text_center(0, y + 32, width, 20, date, Theme::DIM, Gfx::UI)
  end

  def draw_digital(canvas, hour, minute, second)
    x = face_left + FACE_SIZE + 32
    y = CONTENT_TOP - 4
    after = canvas.text(x, y, format('%02d:%02d', hour, minute), Theme::TEXT, Gfx::HUGE)
    after = canvas.text(after + 4, y + 26, format('%02d', second), Theme::DIM, Gfx::TITLE)
    canvas.text(after + 8, y + 34, zone_label, Theme::FAINT, Gfx::SMALL)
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

  # ---- the buttons of the views: [label, x, y, width] ----

  def buttons
    case @view
    when STOPWATCH then button_row([@stopwatch.side_label, @stopwatch.toggle_label], figures_y + 92, BUTTON_W)
    when TIMER then timer_buttons
    when ALARM then alarm_buttons
    else []
    end
  end

  # the labels as a centered row of buttons, narrower than wide when the window is
  def button_row(labels, y, wide)
    button_w = [wide, ((width - (2 * MARGIN) + 12) / labels.size) - 12].min
    x = (width - (labels.size * (button_w + 12)) + 12) / 2
    row = []
    labels.each_with_index { |label, index| row << [label, x + (index * (button_w + 12)), y, button_w] }
    row
  end

  def figures_y = CONTENT_TOP + 8

  # ---- the stopwatch view ----

  def draw_stopwatch(canvas)
    elapsed = @stopwatch.ticks
    draw_figures(canvas, figures_y, Stopwatch.text(elapsed))
    draw_laps(canvas, elapsed, figures_y + 152)
  end

  def draw_laps(canvas, elapsed, top)
    list_w = [360, width - (2 * MARGIN)].min
    list_h = height - top - MARGIN
    return if list_h < 44

    x = (width - list_w) / 2
    canvas.rrect(x, top, list_w, list_h, 10, Theme::PANEL)
    return canvas.text_center(x, top, list_w, 44, 'Laps appear here', Theme::FAINT, Gfx::UI) if @stopwatch.laps.empty?

    @stopwatch.lap_rows(elapsed).each_with_index do |(number, lap, total), row|
      row_y = top + 10 + (row * 26)
      break if row_y + 26 > height - MARGIN

      draw_lap(canvas, x, row_y, list_w, number, lap, total)
    end
  end

  def draw_lap(canvas, x, y, list_w, number, lap, total)
    canvas.text(x + 16, y, "Lap #{number}", Theme::DIM, Gfx::UI)
    canvas.text(x + 100, y, Stopwatch.text(lap), Theme::TEXT, Gfx::MONO)
    total_text = Stopwatch.text(total)
    total_x = x + list_w - 16 - canvas.text_w(total_text, Gfx::MONO)
    canvas.text(total_x, y, total_text, Theme::FAINT, Gfx::MONO) if total_x > x + 190
  end

  # ---- the timer view ----

  # the ring needs room; without it the figures stand alone
  def ring_shown? = height >= RING_TOP + (2 * RING_RADIUS) + BUTTON_H + 38 && width >= (2 * RING_RADIUS) + 40
  def timer_buttons_y = ring_shown? ? RING_TOP + (2 * RING_RADIUS) + 22 : RING_TOP + 100

  def draw_timer(canvas)
    now = Port.ticks
    seconds = @timer.seconds_left(now)
    figures = format('%d:%02d', seconds / 60, seconds % 60)
    total = @timer.length / 100
    of_total = format('of %d:%02d', total / 60, total % 60)
    center_y = RING_TOP + (ring_shown? ? RING_RADIUS : 40)
    if ring_shown?
      @ring ||= TimerRing.new(RING_RADIUS, RING_WIDTH)
      @ring.draw(canvas, width / 2, center_y, @timer.ticks_left(now).to_f / @timer.length, Theme::ACCENT)
    end
    draw_figures(canvas, center_y - 44, figures)
    canvas.text_center(0, center_y + 26, width, 20, of_total, Theme::DIM, Gfx::UI)
  end

  # the usual lengths in a row above, then: shorter, start, longer, reset
  def timer_buttons
    presets = width >= 400 ? button_row(PRESET_MINUTES.map { |minutes| "#{minutes} m" }, CONTENT_TOP - 8, PRESET_W) : []
    labels = [LENGTH_BUTTONS[0], @timer.toggle_label, LENGTH_BUTTONS[1], 'Reset']
    presets + button_row(labels, timer_buttons_y, BUTTON_W - 24)
  end

  # ---- the alarm view ----

  def draw_alarm(canvas)
    draw_figures(canvas, figures_y, format('%02d:%02d', @alarm.hour, @alarm.minute))
    state = @alarm.on? ? "On: rings in #{@alarm.time_left_text}" : 'Off'
    canvas.text_center(0, figures_y + 70, width, 20, "#{state}  •  #{zone_label}, as the clock", Theme::DIM, Gfx::UI)
  end

  def alarm_buttons
    button_row(ALARM_BUTTONS, figures_y + 104, BUTTON_W - 24) +
      button_row([@alarm.on? ? 'Turn off' : 'Turn on'], figures_y + 156, BUTTON_W)
  end

  # ---- input ----

  def mouse(event)
    case event.kind
    when 'move' then hover(label_at(event.x, event.y))
    when 'leave' then hover('')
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
      index = (x - segments_x) / segment_w
      return VIEWS[index] if index < VIEWS.size
    end
    buttons.each { |label, left, top, w| return label if UI.inside?([left, top, w, BUTTON_H], x, y) }
    ''
  end

  def press(label)
    index = VIEWS.index(label)
    if index
      show_view(index)
    elsif !label.empty? && !disabled?(label)
      press_button(label)
    end
    invalidate
  end

  def press_button(label)
    case @view
    when STOPWATCH then @stopwatch.press(label)
    when TIMER then press_timer_button(label)
    when ALARM then press_alarm_button(label)
    end
  end

  def press_timer_button(label)
    case label
    when 'Start', 'Resume' then @timer.start
    when 'Pause' then @timer.pause
    when 'Reset' then @timer.reset
    when '– 1 min' then @timer.change(-Countdown::MINUTE)
    when '+ 1 min' then @timer.change(Countdown::MINUTE)
    else @timer.length = label.to_i * Countdown::MINUTE # a preset: "10 m"
    end
  end

  def press_alarm_button(label)
    case label
    when '– 1 h' then @alarm.change(-60)
    when '+ 1 h' then @alarm.change(60)
    when '– 1 min' then @alarm.change(-1)
    when '+ 1 min' then @alarm.change(1)
    else @alarm.toggle
    end
  end

  def show_view(index)
    @view = index
    @shown_count = -1
    @read_at = 0
  end

  # Space starts and stops what the view shows, Tab moves to the next view,
  # the arrows change the timer's length and the alarm's time
  def key(event)
    case event.name
    when 'space', 'enter' then press_toggle
    when 'tab' then show_view((@view + (event.shift ? VIEWS.size - 1 : 1)) % VIEWS.size)
    when 'up' then arrow_key(1)
    when 'down' then arrow_key(-1)
    else return
    end
    invalidate
  end

  def press_toggle
    case @view
    when STOPWATCH then @stopwatch.press(@stopwatch.toggle_label)
    when TIMER then press_timer_button(@timer.toggle_label)
    when ALARM then @alarm.toggle
    end
  end

  def arrow_key(direction)
    @timer.change(direction * Countdown::MINUTE) if @view == TIMER && !@timer.running?
    @alarm.change(direction) if @view == ALARM
  end

  def closed
    @timer.reset
    @alarm.turn_off
  end
end

# The stopwatch: the time counted so far and the laps.
class Stopwatch
  attr_reader :laps # the total ticks at which each lap ended

  def initialize
    @started = 0 # Port.ticks when it last started
    @banked = 0  # ticks counted before that
    @running = false
    @laps = []
  end

  def self.text(ticks) = format('%02d:%02d.%02d', ticks / 6000, (ticks / 100) % 60, ticks % 100)

  def running? = @running
  def ticks = @banked + (@running ? Port.ticks - @started : 0)

  # the button that starts and stops: a stopped watch that has counted goes on
  def toggle_label
    return 'Stop' if @running

    @banked == 0 ? 'Start' : 'Resume'
  end

  def side_label = @running ? 'Lap' : 'Reset'

  def press(label)
    case label
    when 'Start', 'Resume' then start
    when 'Stop' then stop
    when 'Lap' then @laps << ticks
    when 'Reset' then reset
    end
  end

  def start
    @started = Port.ticks
    @running = true
  end

  def stop
    @banked = ticks
    @running = false
  end

  def reset
    @banked = 0
    @laps = []
  end

  # the running lap first, then the finished ones, newest first: [number, lap ticks, total ticks]
  def lap_rows(elapsed)
    rows = [[@laps.size + 1, elapsed - @laps[-1], elapsed]]
    index = @laps.size - 1
    while index >= 0
      previous = index > 0 ? @laps[index - 1] : 0
      rows << [index + 1, @laps[index] - previous, @laps[index]]
      index -= 1
    end
    rows
  end
end

# The countdown timer. A task watches the deadline, so it rings even when
# the window is minimized.
class Countdown
  MINUTE = 60 * 100 # in Port.ticks

  attr_reader :length, :deadline

  def initialize
    @length = 5 * MINUTE
    @left = @length
    @deadline = 0
    @running = false
    @task = 0
  end

  def running? = @running
  def ticks_left(now) = @running ? [@deadline - now, 0].max : @left

  # rounded up: the display shows 0:00 only when the time is over
  def seconds_left(now) = (ticks_left(now) + 99) / 100

  def toggle_label
    return 'Pause' if @running

    @left == @length ? 'Start' : 'Resume'
  end

  def length=(ticks)
    return if @running

    @length = ticks.clamp(MINUTE, 99 * MINUTE)
    @left = @length
  end

  def change(ticks)
    self.length = @length + ticks
  end

  def start
    @deadline = Port.ticks + @left
    @running = true
    countdown = self
    deadline = @deadline
    @task = RubyOS.sched.spawn('timer') do
      Fiber.yield while Port.ticks < deadline
      countdown.finish
    end
  end

  # from the timer's task, or from the app when that task was ended
  def finish
    return unless @running

    reset
    RubyOS.wm.notify("Timer done: #{@length / MINUTE} min")
  end

  def pause
    @left = ticks_left(Port.ticks)
    stop_task
  end

  def reset
    stop_task
    @left = @length
  end

  private

  def stop_task
    RubyOS.sched.kill(@task) if @task > 0
    @task = 0
    @running = false
  end
end

# An alarm at a time of day, by the hardware clock (UTC). A task looks at
# the clock once a second; the alarm rings once and turns itself off.
class Alarm
  DAY_MINUTES = 24 * 60

  attr_reader :hour, :minute

  def initialize
    @hour = 7
    @minute = 0
    @task = 0
  end

  # on while its task lives (System Monitor can end it)
  def on? = @task > 0 && RubyOS.sched.tasks.any? { |task| task.pid == @task }

  # moves the time by minutes, around midnight
  def change(minutes)
    time = ((@hour * 60) + @minute + minutes) % DAY_MINUTES
    @hour = time / 60
    @minute = time % 60
  end

  def minutes_left = ((@hour * 60) + @minute - (Clock.hour * 60) - Clock.minute) % DAY_MINUTES

  def time_left_text
    left = minutes_left
    return 'less than a minute' if left == 0

    left >= 60 ? "#{left / 60} h #{left % 60} min" : "#{left} min"
  end

  def toggle = on? ? turn_off : turn_on

  def turn_on
    alarm = self
    @task = RubyOS.sched.spawn('alarm') do
      until alarm.minutes_left == 0
        look_again = Port.ticks + 100
        Fiber.yield while Port.ticks < look_again
      end
      alarm.ring
    end
  end

  def turn_off
    RubyOS.sched.kill(@task) if @task > 0
    @task = 0
  end

  def ring
    turn_off
    RubyOS.wm.notify(format('Alarm: it is %02d:%02d', @hour, @minute))
  end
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
    draw_numerals(face, center, radius - 40) if size >= 220 # a small dial has no room for them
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
