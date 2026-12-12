# Monitor: memory, CPU, tasks and PCI devices of the running system.

# Microseconds since boot. The timer interrupt only counts 10 ms ticks; the
# PIT's own counter tells how far into the current tick we are.
module PreciseTime
  PIT_HZ = 1_193_182
  RELOAD = PIT_HZ / 100 # the divisor RubyOS.main programs: 100 interrupts a second
  READ_BACK_CHANNEL0 = 0xC2 # latch the count and the status of channel 0

  def self.micros
    loop do
      tick = HW.hw_ticks
      Port.outb(0x43, READ_BACK_CHANNEL0)
      status = Port.inb(0x40)
      count = Port.inb(0x40) | (Port.inb(0x40) << 8)
      # an interrupt in between: the count belongs to another tick, read again
      return (tick * 10_000) + (counts_into_tick(status, count) * 10_000 / RELOAD) if HW.hw_ticks == tick
    end
  end

  # Mode 3 (square wave) counts down by two, twice per period; the output
  # pin, bit 7 of the status, is high during the first half.
  def self.counts_into_tick(status, count)
    into_half = (RELOAD - count.clamp(0, RELOAD)) / 2
    (status & 0x80) == 0 ? (RELOAD / 2) + into_half : into_half
  end
end

class SystemMonitor < App
  HISTORY = 120 # samples in a graph: a minute at two a second
  SAMPLE_TICKS = 50 # Port.ticks between samples
  MARGIN = 16
  GAP = 12
  CARD_H = 84
  GRAPH_H = 150
  ROW_H = 24
  END_BUTTON_W = 96

  def title = 'System Monitor'
  def icon_glyph = '▲'
  def icon_color = 0xFF0EA5A4
  def initial_size = [760, 548]

  def initialize
    super
    @memory_history = []
    @busy_history = []
    @devices = []
    @tasks = []
    @selected_pid = 0
    @hover_row = -1
    @hover_end = false
    @frames = 0
    @idle_micros = 0
    @probe_at = 0
    @last_tick_at = 0
    @window_started_at = 0
    @next_sample = 0
    @busy_percent = 0
    @fps = 0
    @probe_pid = 0
  end

  # The probe is a task that runs once per scheduler round, after the desktop
  # frame and just before the CPU halts. From the probe to the next frame the
  # CPU is (almost all) halted: that time is idle.
  def start_probe
    monitor = self
    @probe_pid = RubyOS.sched.spawn('monitor probe') do
      loop do
        monitor.probe_ran
        Fiber.yield
      end
    end
    @devices = PCI.scan
    @last_tick_at = PreciseTime.micros
    @window_started_at = @last_tick_at
  end

  def probe_ran
    @probe_at = PreciseTime.micros
  end

  def closed
    RubyOS.sched.kill(@probe_pid) if @probe_pid > 0
  end

  def tick
    start_probe if @probe_pid == 0
    now = PreciseTime.micros
    @idle_micros += now - @probe_at if @probe_at > @last_tick_at && now > @probe_at
    @last_tick_at = now
    @frames += 1
    return if Port.ticks < @next_sample

    @next_sample = Port.ticks + SAMPLE_TICKS
    take_sample(now)
    invalidate
  end

  def take_sample(now)
    elapsed = [now - @window_started_at, 1].max
    @busy_percent = (100 - (@idle_micros * 100 / elapsed)).clamp(0, 100)
    @fps = @frames * 1_000_000 / elapsed
    @frames = 0
    @idle_micros = 0
    @window_started_at = now
    remember(@busy_history, @busy_percent)
    remember(@memory_history, memory_used * 100 / [memory_total, 1].max)
    @tasks = RubyOS.sched.tasks.dup
  end

  def remember(history, value)
    history << value
    history.shift while history.size > HISTORY
  end

  def memory_total = HW.hw_stat(0)
  def memory_used = HW.hw_stat(1)

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    draw_cards(canvas)
    half = (width - (2 * MARGIN) - GAP) / 2
    graph_y = MARGIN + CARD_H + GAP
    draw_graph(canvas, [MARGIN, graph_y, half, GRAPH_H], 'Memory in use', @memory_history, Theme::BLUE)
    draw_graph(canvas, [MARGIN + half + GAP, graph_y, half, GRAPH_H], 'CPU busy: time not halted', @busy_history, Theme::ACCENT)
    list_y = graph_y + GRAPH_H + GAP
    list_h = height - list_y - MARGIN
    draw_tasks(canvas, [MARGIN, list_y, half, list_h])
    draw_devices(canvas, [MARGIN + half + GAP, list_y, half, list_h])
  end

  def draw_cards(canvas)
    used_mb = memory_used >> 20
    total_mb = memory_total >> 20
    cards = [
      ['Memory', "#{used_mb} MB", "of #{total_mb} MB"],
      ['CPU busy', "#{@busy_percent}%", "#{@fps} frames/s"],
      ['Uptime', uptime_text, 'since boot'],
      ['Garbage collector', "#{GC.count} runs", "#{HW.hw_stat(2)} page faults"]
    ]
    card_w = (width - (2 * MARGIN) - (3 * GAP)) / 4
    cards.each_with_index do |(label, value, detail), index|
      x = MARGIN + (index * (card_w + GAP))
      draw_card(canvas, x, card_w, label, value, detail)
    end
    bar_x = MARGIN + 16
    bar_w = card_w - 32
    canvas.rrect(bar_x, MARGIN + CARD_H - 10, bar_w, 4, 2, Theme::BORDER)
    canvas.rrect(bar_x, MARGIN + CARD_H - 10, [bar_w * used_mb / [total_mb, 1].max, 4].max, 4, 2, Theme::BLUE)
  end

  def draw_card(canvas, x, card_w, label, value, detail)
    canvas.rrect(x, MARGIN, card_w, CARD_H, 10, Theme::PANEL)
    canvas.text(x + 16, MARGIN + 10, label, Theme::DIM, Gfx::SMALL)
    canvas.text(x + 16, MARGIN + 26, value, Theme::TEXT, Gfx::TITLE)
    canvas.text(x + 16, MARGIN + 54, detail, Theme::FAINT, Gfx::SMALL)
  end

  def uptime_text
    seconds = Port.ticks / 100
    format('%d:%02d:%02d', seconds / 3600, (seconds / 60) % 60, seconds % 60)
  end

  # a panel with a scrolling line graph of percentages, the newest on the right
  def draw_graph(canvas, rect, label, history, color)
    x, y, w, h = rect
    canvas.rrect(x, y, w, h, 10, Theme::PANEL)
    canvas.text(x + 16, y + 12, label, Theme::TEXT, Gfx::BOLD)
    current = history.empty? ? '—' : "#{history[-1]}%"
    canvas.text(x + w - 16 - canvas.text_w(current, Gfx::BOLD), y + 12, current, color, Gfx::BOLD)
    plot = [x + 16, y + 40, w - 32, h - 54]
    draw_grid(canvas, plot)
    draw_curve(canvas, plot, history, color)
  end

  def draw_grid(canvas, plot)
    x, y, w, h = plot
    4.times { |step| canvas.fill(x, y + (h * step / 4), w, 1, Theme::BORDER) }
    canvas.fill(x, y + h, w, 1, Theme::FAINT)
  end

  def draw_curve(canvas, plot, history, color)
    x, y, w, h = plot
    return if history.size < 2

    shade = Gfx.alpha(color, 0x38)
    bottom = y + h
    previous_x = 0
    previous_y = 0
    index = 0
    while index < history.size
      point_x = x + w - ((history.size - 1 - index) * w / (HISTORY - 1))
      point_y = bottom - (history[index] * h / 100)
      if index > 0
        shade_between(canvas, previous_x, previous_y, point_x, point_y, bottom, shade)
        canvas.line(previous_x, previous_y, point_x, point_y, color)
      end
      previous_x = point_x
      previous_y = point_y
      index += 1
    end
  end

  # the area under one segment of the curve, a column at a time
  def shade_between(canvas, x0, y0, x1, y1, bottom, shade)
    column = x0
    while column < x1
      top = y0 + ((y1 - y0) * (column - x0) / (x1 - x0))
      canvas.fill(column, top + 1, 1, bottom - top - 1, shade)
      column += 1
    end
  end

  # ---- the task list ----

  def draw_tasks(canvas, rect)
    x, y, w, h = rect
    canvas.rrect(x, y, w, h, 10, Theme::PANEL)
    canvas.text(x + 16, y + 12, 'Tasks', Theme::TEXT, Gfx::BOLD)
    canvas.text(x + 16, y + 40, 'PID', Theme::DIM, Gfx::SMALL)
    canvas.text(x + 64, y + 40, 'Name', Theme::DIM, Gfx::SMALL)
    canvas.text(x + w - 16 - canvas.text_w('Runs', Gfx::SMALL), y + 40, 'Runs', Theme::DIM, Gfx::SMALL)
    @tasks.each_with_index do |task, row|
      row_y = task_row_y(row)
      break if row_y + ROW_H > y + h - 48

      draw_task_row(canvas, task, row, x, row_y, w)
    end
    draw_end_button(canvas)
  end

  def draw_task_row(canvas, task, row, x, row_y, w)
    if task.pid == @selected_pid
      canvas.rrect(x + 8, row_y, w - 16, ROW_H, 6, Theme::SELECTION)
    elsif row == @hover_row
      canvas.rrect(x + 8, row_y, w - 16, ROW_H, 6, 0x14FFFFFF)
    end
    text_y = row_y + 4
    canvas.text(x + 16, text_y, task.pid.to_s, Theme::DIM, Gfx::MONO)
    canvas.text(x + 64, text_y, task.name, Theme::TEXT, Gfx::UI)
    runs = task.runs.to_s
    canvas.text(x + w - 16 - canvas.text_w(runs, Gfx::MONO), text_y, runs, Theme::DIM, Gfx::MONO)
  end

  def draw_end_button(canvas)
    x, y, w, h = end_button_rect
    if can_end_selected?
      canvas.button(x, y, w, h, 'End task', hot: @hover_end, primary: true)
    else
      canvas.rrect(x, y, w, h, 7, Theme::PANEL)
      canvas.rrect_line(x, y, w, h, 7, Theme::BORDER)
      canvas.text_center(x, y, w, h, 'End task', Theme::FAINT, Gfx::UI)
    end
    hint = can_end_selected? ? "pid #{@selected_pid}" : 'select a task'
    canvas.text(MARGIN + 16, y + 9, hint, Theme::FAINT, Gfx::SMALL)
  end

  def list_top = MARGIN + CARD_H + GAP + GRAPH_H + GAP
  def task_row_y(row) = list_top + 60 + (row * ROW_H)
  def half_width = (width - (2 * MARGIN) - GAP) / 2

  def end_button_rect = [MARGIN + half_width - 16 - END_BUTTON_W, height - MARGIN - 44, END_BUTTON_W, 32]

  # the desktop task draws everything: ending it would freeze the screen
  def can_end_selected?
    @tasks.any? { |task| task.pid == @selected_pid && task.name != 'desktop' }
  end

  def task_row_at(x, y)
    return -1 if x < MARGIN || x >= MARGIN + half_width

    row = (y - task_row_y(0)) / ROW_H
    y >= task_row_y(0) && row < @tasks.size && task_row_y(row) + ROW_H <= height - MARGIN - 48 ? row : -1
  end

  def inside?(rect, x, y) = x >= rect[0] && y >= rect[1] && x < rect[0] + rect[2] && y < rect[1] + rect[3]

  def mouse(event)
    case event.kind
    when 'move' then hover(event.x, event.y)
    when 'down' then press(event.x, event.y)
    end
  end

  def hover(x, y)
    row = task_row_at(x, y)
    over_end = inside?(end_button_rect, x, y)
    return if row == @hover_row && over_end == @hover_end

    @hover_row = row
    @hover_end = over_end
    invalidate
  end

  def press(x, y)
    if inside?(end_button_rect, x, y)
      end_selected_task
    else
      row = task_row_at(x, y)
      @selected_pid = row >= 0 ? @tasks[row].pid : 0
    end
    invalidate
  end

  def end_selected_task
    return unless can_end_selected?

    task = @tasks.find { |candidate| candidate.pid == @selected_pid }
    RubyOS.sched.kill(@selected_pid)
    RubyOS.wm.notify("Ended #{task.name}") if task
    @probe_pid = 0 if @selected_pid == @probe_pid # tick starts a new probe
    @tasks = RubyOS.sched.tasks.dup
    @selected_pid = 0
  end

  # ---- PCI devices ----

  def draw_devices(canvas, rect)
    x, y, w, h = rect
    canvas.rrect(x, y, w, h, 10, Theme::PANEL)
    canvas.text(x + 16, y + 12, 'PCI devices', Theme::TEXT, Gfx::BOLD)
    canvas.clip(x, y, w - 8, h)
    @devices.each_with_index do |device, row|
      row_y = y + 40 + (row * ROW_H)
      break if row_y + ROW_H > y + h

      draw_device(canvas, device, x + 16, row_y, w - 32)
    end
    canvas.noclip
  end

  # a line of PCI.scan: "00:01.0  8086:7000  Intel PIIX3 ISA bridge"
  def draw_device(canvas, device, x, y, row_w)
    address = "#{device[0, 7]}  #{device[9, 9]}"
    name = device[20, device.size - 20].to_s
    canvas.text(x, y, name == '?' ? 'Unknown device' : name, Theme::TEXT, Gfx::UI)
    canvas.text(x + row_w - canvas.text_w(address, Gfx::SMALL), y + 2, address, Theme::FAINT, Gfx::SMALL)
  end
end
