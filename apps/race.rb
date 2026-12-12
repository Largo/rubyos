# Race: one Ruby file, run twice side by side. On the left the classes that
# Spinel compiled into the kernel, on the right the same text interpreted by
# Fluxpinel. Both work in short slices from tick, so the desktop keeps
# repainting, and each side's own time is measured (apps/race/engines.rb).
require_relative 'race/mandelbrot'
require_relative 'race/plasma'
require_relative 'race/queens'
require_relative 'race/sources'
require_relative 'race/engines'

# the numbers, as text
module RaceText
  # microseconds as "0.412 ms", "8.25 ms", "331 ms" or "2.41 s"
  def self.duration(micros)
    return "#{micros / 1_000_000}.#{two_digits((micros % 1_000_000) / 10_000)} s" if micros >= 1_000_000
    return "#{micros / 1000} ms" if micros >= 100_000
    return "#{micros / 1000}.#{(micros % 1000) / 100} ms" if micros >= 10_000
    return "#{micros / 1000}.#{two_digits((micros % 1000) / 10)} ms" if micros >= 1000

    "0.#{micros.to_s.rjust(3, '0')} ms"
  end

  def self.two_digits(number) = number.to_s.rjust(2, '0')

  # how many times `fast` goes into `slow`: "7.4×", "788×"
  def self.times_faster(slow, fast)
    tenths = slow * 10 / [fast, 1].max
    tenths >= 1000 ? "#{tenths / 10}×" : "#{tenths / 10}.#{tenths % 10}×"
  end
end

class Race < App
  MARGIN = 16
  BAR_H = 44 # the scene tabs and the buttons
  TAB_W = 104
  BUTTON_W = 84
  BUTTON_H = 28
  LABEL_H = 24 # the engine's name over its picture
  STATS_H = 52 # the time under it
  RESULT_H = 92 # the comparison
  HINT_H = 24
  SOURCE_LINE_H = 17
  MAX_ZOOM = 3
  SOURCE_ROOM = 110 # the height the source is given before the pictures grow
  # microseconds of scene code per frame: the rest of the frame is the desktop's
  COMPILED_BUDGET = 8000
  INTERPRETED_BUDGET = 20_000
  PICTURE_BACK = 0xFF14151C
  COMPILED_COLOR = Theme::GREEN
  INTERPRETED_COLOR = Theme::YELLOW
  HINT = '1 2 3 scene    Space pause    R restart    ↑ ↓ the source'.freeze

  def title = 'Race'
  def icon_glyph = '▶▶'
  def icon_color = 0xFFB91C1C
  def initial_size = [(2 * RaceScenes::WIDTH * 2) + (3 * MARGIN), 604]

  def initialize
    super
    @kind = RaceScenes::MANDELBROT
    @compiled = RaceLane.new(CompiledEngine.new(@kind), true)
    @interpreted = RaceLane.new(InterpretedEngine.new(@kind), false)
    @source_lines = RaceScenes.source(@kind).split("\n")
    @source_scroll = 0
    @paused = false
    @hot = -1 # the button under the pointer: 0-2 a scene, 3 pause, 4 restart
    @redraw_all = true
  end

  # ---- the race ----

  def choose(kind)
    @kind = kind
    @source_lines = RaceScenes.source(kind).split("\n")
    @source_scroll = 0
    restart
  end

  def restart
    @compiled = RaceLane.new(CompiledEngine.new(@kind), true)
    @interpreted = RaceLane.new(InterpretedEngine.new(@kind), false)
    @paused = false
    redraw_everything
  end

  def toggle_pause
    @paused = !@paused
    redraw_everything
  end

  def tick
    return if @paused || (@compiled.failed? && @interpreted.failed?)

    @compiled.run(COMPILED_BUDGET, true) unless @compiled.failed?
    @interpreted.run(INTERPRETED_BUDGET, false) unless @interpreted.failed?
    invalidate
  end

  def redraw_everything
    @redraw_all = true
    invalidate
  end

  def resized(_width, _height) = redraw_everything

  # ---- layout ----

  def lane_w = (width - (3 * MARGIN)) / 2
  def lane_left(side) = MARGIN + (side * (lane_w + MARGIN))
  def picture_top = BAR_H + LABEL_H

  # How many screen pixels one scene pixel gets; 0: no room for the pictures.
  # As large as fits while the source keeps its room, or else just once.
  def zoom
    across = lane_w / RaceScenes::WIDTH
    room = height - picture_top - STATS_H - RESULT_H - HINT_H
    beside_source = [across, (room - SOURCE_ROOM) / RaceScenes::HEIGHT, MAX_ZOOM].min
    beside_source >= 1 ? beside_source : [across, room / RaceScenes::HEIGHT, 1].min
  end

  def picture_w = RaceScenes::WIDTH * [zoom, 1].max
  def picture_h = RaceScenes::HEIGHT * zoom
  def stats_top = picture_top + picture_h + 6
  def result_top = picture_top + picture_h + STATS_H
  def source_top = result_top + RESULT_H + 8
  def source_rows = (height - source_top - HINT_H - SOURCE_LINE_H - 8) / SOURCE_LINE_H
  def source_shown? = source_rows >= 3
  def max_source_scroll = [@source_lines.size - source_rows, 0].max

  def tab_rect(index) = [MARGIN + (index * (TAB_W + 6)), 8, TAB_W, BUTTON_H]
  def button_rect(index) = [width - MARGIN - ((2 - index) * (BUTTON_W + 6)) + 6, 8, BUTTON_W, BUTTON_H]

  # 0-2 a scene tab, 3 pause, 4 restart, -1 nothing
  def button_at(x, y)
    3.times { |index| return index if UI.inside?(tab_rect(index), x, y) }
    2.times { |index| return 3 + index if UI.inside?(button_rect(index), x, y) }
    -1
  end

  # ---- input ----

  def key(event)
    case event.name
    when '1', '2', '3' then choose(event.name.to_i - 1)
    when 'left' then choose((@kind + 2) % 3)
    when 'right', 'tab' then choose((@kind + 1) % 3)
    when 'space' then toggle_pause
    when 'r' then restart
    when 'up' then scroll_source(-1)
    when 'down' then scroll_source(1)
    when 'pageup' then scroll_source(-source_rows)
    when 'pagedown' then scroll_source(source_rows)
    end
  end

  def mouse(event)
    case event.kind
    when 'wheel' then scroll_source(event.wheel * 3)
    when 'down' then press(button_at(event.x, event.y))
    when 'move', 'leave' then hover(event.kind == 'leave' ? -1 : button_at(event.x, event.y))
    end
  end

  def press(button)
    if button >= 0 && button < 3
      choose(button)
    elsif button == 3
      toggle_pause
    elsif button == 4
      restart
    end
  end

  def hover(button)
    return if button == @hot

    @hot = button
    redraw_everything
  end

  def scroll_source(lines)
    target = (@source_scroll + lines).clamp(0, max_source_scroll)
    return if target == @source_scroll

    @source_scroll = target
    redraw_everything
  end

  # ---- drawing ----

  # The bar, the labels and the source are drawn when they change; the
  # pictures and the numbers on every frame of the race.
  def draw(canvas)
    if @redraw_all
      @redraw_all = false
      canvas.clear(Theme::WINDOW)
      draw_bar(canvas)
      draw_label(canvas, 0, @compiled.label, COMPILED_COLOR)
      draw_label(canvas, 1, @interpreted.label, INTERPRETED_COLOR)
      draw_source(canvas) if source_shown?
      canvas.text(MARGIN, height - HINT_H + 2, UI.ellipsis(canvas, HINT, width - (2 * MARGIN), Gfx::SMALL),
                  Theme::FAINT, Gfx::SMALL)
    end
    draw_lane(canvas, 0, @compiled)
    draw_lane(canvas, 1, @interpreted)
    draw_result(canvas)
  end

  def draw_bar(canvas)
    3.times do |index|
      rect = tab_rect(index)
      canvas.button(rect[0], rect[1], rect[2], rect[3], RaceScenes::NAMES[index],
                    hot: @hot == index, primary: @kind == index)
    end
    return if button_rect(0)[0] < tab_rect(2)[0] + TAB_W + 6 # no room: the keys still work

    [@paused ? 'Resume' : 'Pause', 'Restart'].each_with_index do |label, index|
      rect = button_rect(index)
      canvas.button(rect[0], rect[1], rect[2], rect[3], label, hot: @hot == 3 + index)
    end
  end

  def draw_label(canvas, side, label, color)
    left = lane_left(side)
    canvas.circle(left + 6, BAR_H + 10, 5, color)
    UI.text_fit(canvas, left + 18, BAR_H + 1, label, lane_w - 18, Theme::TEXT, Gfx::BOLD)
  end

  def draw_lane(canvas, side, lane)
    left = lane_left(side)
    if zoom > 0
      if RaceScenes.picture?(@kind)
        draw_picture(canvas, lane.frame, left, picture_top, zoom)
      else
        draw_count(canvas, lane, left)
      end
    end
    canvas.clip(left, stats_top - 6, lane_w, STATS_H) # a narrow window: not into the other lane
    canvas.fill(left, stats_top - 6, lane_w, STATS_H, Theme::WINDOW)
    if lane.failed?
      UI.text_fit(canvas, left, stats_top + 4, lane.error, lane_w, Theme::ACCENT, Gfx::SMALL)
    else
      draw_stats(canvas, lane, left)
    end
    canvas.noclip
  end

  # The scene's pixels, each `scale` screen pixels wide and high, written
  # straight into the window's pixels: no blending, no smoothing.
  def draw_picture(canvas, frame, lane_left, lane_top, zoom_factor)
    left = lane_left.to_i
    top = lane_top.to_i
    scale = zoom_factor.to_i
    pixels = canvas.px
    stride = canvas.w
    return if left + (RaceScenes::WIDTH * scale) > stride || top + (RaceScenes::HEIGHT * scale) > canvas.h

    screen_row = 0
    while screen_row < RaceScenes::HEIGHT * scale
      source = (screen_row / scale) * RaceScenes::WIDTH
      at = ((top + screen_row) * stride) + left
      column = 0
      while column < RaceScenes::WIDTH
        color = frame[source + column]
        repeat = 0
        while repeat < scale
          pixels[at] = color
          at += 1
          repeat += 1
        end
        column += 1
      end
      screen_row += 1
    end
  end

  # Queens has no picture: the number found, and how far this round is
  def draw_count(canvas, lane, left)
    canvas.rrect(left, picture_top, picture_w, picture_h, 10, PICTURE_BACK)
    found = lane.rounds_done > 0 ? lane.solutions.to_s : '…'
    canvas.text_center(left, picture_top, picture_w, picture_h - 40, found, Theme::TEXT, Gfx::HUGE)
    canvas.text_center(left, picture_top + (picture_h / 2) + 14, picture_w, 20,
                       'ways to place nine queens', Theme::DIM, Gfx::SMALL)
    track_w = picture_w - 48
    canvas.rrect(left + 24, picture_top + picture_h - 28, track_w, 6, 3, Theme::BORDER)
    done_w = track_w * lane.done / lane.units
    canvas.rrect(left + 24, picture_top + picture_h - 28, done_w, 6, 3, Theme.accent) if done_w >= 6
  end

  def draw_stats(canvas, lane, left)
    round_name = RaceScenes::ROUND_NAMES[@kind]
    time = lane.rounds_done > 0 ? RaceText.duration(lane.last_time) : '…'
    after = canvas.text(left, stats_top, time, Theme::TEXT, Gfx::TITLE)
    canvas.text(after + 8, stats_top + 9, "per #{round_name}", Theme::DIM, Gfx::SMALL)
    progress = "#{round_name} #{lane.round + 1}, #{lane.done} of #{lane.units} done"
    UI.text_fit(canvas, left, stats_top + 28, progress, lane_w, Theme::FAINT, Gfx::SMALL)
  end

  # ---- the comparison ----

  # The interpreter's newest finished round against the compiled round that
  # did the same work. Until it has finished one, only what it has done so
  # far: its rows differ too much in cost for a fair projection.
  def draw_result(canvas)
    top = result_top
    w = width - (2 * MARGIN)
    canvas.rrect(MARGIN, top, w, RESULT_H, 10, Theme::PANEL)
    return if @compiled.failed? || @interpreted.failed?

    canvas.clip(MARGIN, top, w - 8, RESULT_H)
    if @interpreted.rounds_done > 0
      draw_comparison(canvas, top, w)
    else
      canvas.text(MARGIN + 14, top + 10, first_round_line, Theme::TEXT, Gfx::BOLD)
      canvas.text(MARGIN + 14, top + 38, 'The comparison comes when the interpreter has finished it.',
                  Theme::DIM, Gfx::SMALL)
    end
    canvas.noclip
  end

  def draw_comparison(canvas, top, w)
    round = @interpreted.last_round
    slow = @interpreted.last_time
    fast = @compiled.time_of(round)
    return if fast == 0 # the compiled lane has not made that round yet

    headline = "#{RaceScenes::ROUND_NAMES[@kind].capitalize} #{round + 1}: " \
               "the compiled code was #{RaceText.times_faster(slow, fast)} faster"
    canvas.text(MARGIN + 14, top + 10, headline, Theme::TEXT, Gfx::BOLD)
    draw_bars(canvas, top + 36, w - 28, slow, fast)
  end

  def first_round_line
    lane = @interpreted
    fast = @compiled.time_of(0)
    line = "First #{RaceScenes::ROUND_NAMES[@kind]}: #{lane.done} of #{lane.units} " \
           "#{RaceScenes::UNIT_NAMES[@kind]} interpreted in #{RaceText.duration(lane.spent)}."
    fast > 0 ? "#{line} Compiled, all #{lane.units} took #{RaceText.duration(fast)}." : line
  end

  # two bars to scale: the interpreter's fills the width
  def draw_bars(canvas, top, room, slow, fast)
    left = MARGIN + 14
    label_w = 190
    track = room - label_w
    return if track < 40

    fast_w = [track * fast / slow, 2].max.clamp(2, track)
    canvas.text(left, top, "compiled  #{RaceText.duration(fast)}", Theme::DIM, Gfx::SMALL)
    canvas.rrect(left + label_w, top + 3, fast_w, 10, 3, COMPILED_COLOR)
    canvas.text(left, top + 22, "interpreted  #{RaceText.duration(slow)}", Theme::DIM, Gfx::SMALL)
    canvas.rrect(left + label_w, top + 25, track, 10, 3, INTERPRETED_COLOR)
  end

  # ---- the source ----

  def draw_source(canvas)
    top = source_top
    w = width - (2 * MARGIN)
    rows = source_rows
    canvas.rrect(MARGIN, top, w, (rows * SOURCE_LINE_H) + SOURCE_LINE_H + 8, 10, Theme::FIELD)
    canvas.clip(MARGIN, top, w - 14, (rows * SOURCE_LINE_H) + SOURCE_LINE_H + 8)
    heading = "#{RaceScenes::FILE_NAMES[@kind]}: this text is compiled into the kernel, and given to the interpreter"
    canvas.text(MARGIN + 12, top + 5, heading, Theme::DIM, Gfx::SMALL)
    rows.times do |row|
      index = @source_scroll + row
      break if index >= @source_lines.size

      draw_code(canvas, @source_lines[index], MARGIN + 12, top + SOURCE_LINE_H + 6 + (row * SOURCE_LINE_H))
    end
    canvas.noclip
    UI.scrollbar(canvas, MARGIN + w - 10, top + 6, 6, (rows * SOURCE_LINE_H) + SOURCE_LINE_H - 4,
                 @source_scroll, rows, @source_lines.size)
  end

  # a line in the colors of the Code editor; plain text between the tokens
  def draw_code(canvas, line, x, y)
    tokens = RubyHighlighter.tokens(line, '')
    at = 0
    index = 0
    while index < tokens.size
      x = canvas.text(x, y, line.byteslice(at, tokens[index] - at), Theme::TEXT, Gfx::MONO) if tokens[index] > at
      piece = line.byteslice(tokens[index], tokens[index + 1] - tokens[index])
      x = canvas.text(x, y, piece, tokens[index + 2], Gfx::MONO)
      at = tokens[index + 1]
      index += 3
    end
    canvas.text(x, y, line.byteslice(at, line.bytesize - at), Theme::TEXT, Gfx::MONO) if at < line.bytesize
  end
end
