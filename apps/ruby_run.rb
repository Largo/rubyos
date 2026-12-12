# Ruby Run: a string of rubies runs through a cave and grows by one with
# every gem it picks up. It must not run into the wall or into itself.
# Each step draws only the cells that changed: the head, the old tail, the gem.
class RubyRun < App
  COLUMNS = 26
  ROWS = 16
  CELLS = COLUMNS * ROWS
  CELL = 24
  HEADER_H = 52
  FOOTER_H = 32
  MARGIN = 14
  BUTTON_W = 84
  BUTTON_H = 30
  BUTTON_LABELS = ['New run', 'Pause'].freeze
  BEST_FILE = 'ruby-run.best'.freeze

  # directions: 0 up, 1 right, 2 down, 3 left
  ARROW_KEYS = %w[up right down left].freeze
  LETTER_KEYS = %w[w d s a].freeze
  ACROSS = [0, 1, 0, -1].freeze
  DOWN = [-1, 0, 1, 0].freeze
  START_LENGTH = 4
  SLOWEST_STEP = 16 # ticks of 10 ms between two steps at the start
  FASTEST_STEP = 6
  GEMS_PER_SPEEDUP = 3
  POINTS_PER_GEM = 10

  READY = 0 # waiting for the first key
  RUNNING = 1
  PAUSED = 2
  CRASHED = 3
  FILLED = 4 # the string fills the whole cave

  GROUND = 0xFF1A1B24
  GROUND_ALT = 0xFF1D1F29
  GEM_COLOR = 0xFF38D6C4
  GEM_LIGHT = 0xFF9FF3E8
  EYE_COLOR = 0xFF14151C
  CRASH_COLOR = 0xFF6B7280

  def title = 'Ruby Run'
  def icon_glyph = '●'
  def icon_color = 0xFF0D9488
  def initial_size = [(COLUMNS * CELL) + (2 * MARGIN), HEADER_H + (ROWS * CELL) + FOOTER_H + 12]

  def initialize
    super
    @dice = Dice.new(Port.ticks + 4711)
    @best = RubyOS.files.exist?(BEST_FILE) ? RubyOS.files.read(BEST_FILE).to_i : 0
    @body = [0] # cells from the tail to the head
    @occupied = Array.new(CELLS, false)
    @turns = [0] # directions asked for and not taken yet
    @stale_cells = [0]
    @direction = 1
    @gem = 0
    @gems = 0
    @phase = READY
    @step_at = 0
    @hot_button = -1
    @redraw_all = true
    @header_stale = false
    new_run
  end

  # ---- the game ----

  def new_run
    @occupied.fill(false)
    @body.clear
    row = ROWS / 2
    START_LENGTH.times do |index|
      cell = (row * COLUMNS) + 3 + index
      @body << cell
      @occupied[cell] = true
    end
    @turns.clear
    @direction = 1
    @gems = 0
    @phase = READY
    place_gem
    redraw_everything
  end

  def score = @gems * POINTS_PER_GEM
  def head = @body[-1]
  def over? = @phase == CRASHED || @phase == FILLED
  def step_ticks = [SLOWEST_STEP - (@gems / GEMS_PER_SPEEDUP), FASTEST_STEP].max

  # puts the gem on a free cell
  def place_gem
    cell = @dice.roll(CELLS)
    cell = @dice.roll(CELLS) while @occupied[cell]
    @gem = cell
    stale(cell)
  end

  # Asks for a turn at the next step. Two may wait, for a quick U-turn;
  # a turn straight back into the body is not taken.
  def turn(direction)
    return if over?

    resume
    last = @turns.empty? ? @direction : @turns[-1]
    return if direction == last || direction == (last + 2) % 4 || @turns.size >= 2

    @turns << direction
  end

  def resume
    return unless @phase == READY || @phase == PAUSED

    @phase = RUNNING
    @step_at = Port.ticks + step_ticks
    header_changed
  end

  def pause
    return unless @phase == RUNNING

    @phase = PAUSED
    header_changed
  end

  def toggle_pause
    if @phase == RUNNING
      pause
    else
      resume
    end
  end

  # one cell forward
  def step
    @direction = @turns.shift || @direction
    old_head = head
    column = (old_head % COLUMNS) + ACROSS[@direction]
    row = (old_head / COLUMNS) + DOWN[@direction]
    return finish(CRASHED) if column < 0 || row < 0 || column >= COLUMNS || row >= ROWS

    target = (row * COLUMNS) + column
    grows = target == @gem
    drop_tail unless grows # first, so that the head may follow the tail closely
    return finish(CRASHED) if @occupied[target]

    @body << target
    @occupied[target] = true
    stale(old_head)
    stale(target)
    collect_gem if grows
  end

  def drop_tail
    tail = @body.shift
    @occupied[tail] = false
    stale(tail)
  end

  def collect_gem
    @gems += 1
    header_changed
    return finish(FILLED) if @body.size == CELLS

    place_gem
  end

  def finish(phase)
    @phase = phase
    if score > @best
      @best = score
      RubyOS.files[BEST_FILE] = @best.to_s
    end
    redraw_everything
  end

  # ---- what to draw again ----

  def redraw_everything
    @redraw_all = true
    invalidate
  end

  def header_changed
    @header_stale = true
    invalidate
  end

  def stale(cell)
    @stale_cells << cell
    invalidate
  end

  # ---- events ----

  # The run pauses when the window is not in front, and waits for a key.
  def tick
    pause if RubyOS.wm.focused != window
    return unless @phase == RUNNING && Port.ticks >= @step_at

    step
    @step_at = Port.ticks + step_ticks
  end

  def resized(_width, _height) = redraw_everything

  def key(event)
    arrow = ARROW_KEYS.index(event.name) || -1
    return turn(arrow) if arrow >= 0

    letter_key(event.char.downcase)
  end

  def letter_key(char)
    letter = LETTER_KEYS.index(char) || -1
    return turn(letter) if letter >= 0

    case char
    when ' ', 'p' then toggle_pause unless over?
    when 'n', 'r', "\n" then new_run
    end
  end

  def mouse(event)
    button = button_at(event.x, event.y)
    case event.kind
    when 'move' then hover(button)
    when 'down' then press(button, event.x, event.y)
    end
  end

  def hover(button)
    return if button == @hot_button

    @hot_button = button
    header_changed
  end

  def press(button, x, y)
    case button
    when 0 then new_run
    when 1 then toggle_pause unless over?
    else steer_towards(x, y) if in_field?(x, y)
    end
  end

  # a click in the cave turns the head towards it
  def steer_towards(x, y)
    across = x - (cell_x(head) + (CELL / 2))
    down = y - (cell_y(head) + (CELL / 2))
    if across.abs > down.abs
      turn(across > 0 ? 1 : 3)
    else
      turn(down > 0 ? 2 : 0)
    end
  end

  # ---- geometry ----

  def field_left = (width - (COLUMNS * CELL)) / 2
  def field_top = HEADER_H + ((height - HEADER_H - FOOTER_H - (ROWS * CELL)) / 2)
  def cell_x(cell) = field_left + ((cell % COLUMNS) * CELL)
  def cell_y(cell) = field_top + ((cell / COLUMNS) * CELL)

  def in_field?(x, y)
    x >= field_left && y >= field_top && x < field_left + (COLUMNS * CELL) && y < field_top + (ROWS * CELL)
  end

  def button_x(index) = ((width - (BUTTON_LABELS.size * (BUTTON_W + 8)) + 8) / 2) + (index * (BUTTON_W + 8))
  def button_y = (HEADER_H - BUTTON_H) / 2

  def button_at(x, y)
    return -1 if y < button_y || y >= button_y + BUTTON_H

    BUTTON_LABELS.size.times { |index| return index if x >= button_x(index) && x < button_x(index) + BUTTON_W }
    -1
  end

  # ---- drawing ----

  def draw(canvas)
    if @redraw_all
      @redraw_all = false
      canvas.clear(Theme::WINDOW)
      canvas.rrect(field_left - 3, field_top - 3, (COLUMNS * CELL) + 6, (ROWS * CELL) + 6, 6, Theme::BORDER)
      CELLS.times { |cell| draw_cell(canvas, cell) }
      draw_header(canvas)
    else
      @stale_cells.each { |cell| draw_cell(canvas, cell) }
      draw_header(canvas) if @header_stale
    end
    @stale_cells.clear
  end

  def draw_header(canvas)
    @header_stale = false
    canvas.fill(0, 0, width, HEADER_H, Theme::PANEL)
    canvas.fill(0, HEADER_H - 1, width, 1, Theme::BORDER)
    draw_gem(canvas, MARGIN + 10, HEADER_H / 2, 9)
    canvas.text(MARGIN + 28, 14, score.to_s, Theme::TEXT, Gfx::TITLE)
    BUTTON_LABELS.each_with_index do |label, index|
      label = 'Go on' if index == 1 && @phase == PAUSED
      canvas.button(button_x(index), button_y, BUTTON_W, BUTTON_H, label, hot: index == @hot_button)
    end
    best = "Best #{@best}"
    canvas.text(width - MARGIN - canvas.text_w(best, Gfx::BOLD), 18, best, Theme::DIM, Gfx::BOLD)
    draw_footer(canvas)
  end

  def draw_footer(canvas)
    top = height - FOOTER_H
    canvas.fill(0, top, width, FOOTER_H, Theme::WINDOW)
    canvas.text_center(0, top, width, FOOTER_H - 6, status, over? ? Theme::YELLOW : Theme::DIM, Gfx::UI)
  end

  def status
    case @phase
    when READY then 'Arrow keys or W A S D start the run. A click in the cave turns towards it.'
    when PAUSED then 'Paused. Space or an arrow key goes on.'
    when CRASHED then "Crashed with #{@gems} gems. N or Enter starts a new run."
    when FILLED then 'The whole cave is rubies. N or Enter starts a new run.'
    else 'Space pauses.'
    end
  end

  def draw_cell(canvas, cell)
    x = cell_x(cell)
    y = cell_y(cell)
    checker = ((cell % COLUMNS) + (cell / COLUMNS)).even?
    canvas.fill(x, y, CELL, CELL, checker ? GROUND : GROUND_ALT)
    if @occupied[cell]
      draw_segment(canvas, cell, x, y)
    elsif cell == @gem
      draw_gem(canvas, x + (CELL / 2), y + (CELL / 2), 8)
    end
  end

  # one ruby of the string; the head is lighter and looks where it runs
  def draw_segment(canvas, cell, x, y)
    is_head = cell == head
    color = is_head ? Theme.accent_light : Theme.accent
    color = CRASH_COLOR if is_head && @phase == CRASHED
    canvas.rrect(x + 2, y + 2, CELL - 4, CELL - 4, 7, color)
    canvas.fill(x + 7, y + 4, CELL - 14, 2, 0x40FFFFFF)
    draw_eyes(canvas, x + (CELL / 2), y + (CELL / 2)) if is_head
  end

  def draw_eyes(canvas, centre_x, centre_y)
    forward_x = centre_x + (ACROSS[@direction] * 3)
    forward_y = centre_y + (DOWN[@direction] * 3)
    apart_x = DOWN[@direction].abs * 4
    apart_y = ACROSS[@direction].abs * 4
    canvas.circle(forward_x - apart_x, forward_y - apart_y, 2, EYE_COLOR)
    canvas.circle(forward_x + apart_x, forward_y + apart_y, 2, EYE_COLOR)
  end

  # a cut gem seen from the side, size pixels from its centre to its side
  def draw_gem(canvas, centre_x, centre_y, size)
    top = centre_y - (size * 3 / 4)
    girdle = centre_y - (size / 4)
    canvas.tri(centre_x - size, girdle, centre_x + size, girdle, centre_x, centre_y + size, GEM_COLOR)
    canvas.tri(centre_x - (size / 2), top, centre_x + (size / 2), top, centre_x + size, girdle, GEM_LIGHT)
    canvas.tri(centre_x - (size / 2), top, centre_x - size, girdle, centre_x + size, girdle, GEM_LIGHT)
  end
end
