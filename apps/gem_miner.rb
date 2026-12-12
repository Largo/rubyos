# Gem Miner: rubies are hidden in a rock face. Dig out all the plain rock;
# a number tells how many rubies touch that spot. Strike a ruby with the
# pick and it shatters. Only the cells that changed are drawn again.

# The rock face: where the rubies are and what has been dug. It knows
# nothing about drawing. Cells are numbered row by row.
class GemField
  HIDDEN = 0
  OPEN = 1
  STAKED = 2

  attr_reader :columns, :rows, :gem_count, :stakes, :changed_cells, :struck_cell

  def initialize(columns, rows, gem_count)
    @columns = columns
    @rows = rows
    @gem_count = gem_count
    @gems = Array.new(columns * rows, false)
    @touching = Array.new(columns * rows, 0)
    @states = Array.new(columns * rows, HIDDEN)
    @opened = 0
    @stakes = 0
    @buried = false
    @struck_cell = -1 # the ruby the pick hit, which ends the dig
    @changed_cells = []
  end

  def cells = @columns * @rows
  def gem?(cell) = @gems[cell]
  def touching(cell) = @touching[cell]
  def state(cell) = @states[cell]
  def cleared? = @opened == cells - @gem_count
  def struck? = @struck_cell >= 0

  # the cells around a cell, up to eight
  def neighbours(cell)
    column = cell % @columns
    row = cell / @columns
    around = []
    (-1..1).each do |down|
      (-1..1).each do |across|
        next if down == 0 && across == 0

        x = column + across
        y = row + down
        around << ((y * @columns) + x) if x >= 0 && y >= 0 && x < @columns && y < @rows
      end
    end
    around
  end

  # Hides the rubies, but never under or next to the first cell dug: the
  # first dig always opens a clearing.
  def bury_gems(first_cell, dice)
    kept_free = neighbours(first_cell) << first_cell
    buried = 0
    while buried < @gem_count
      cell = dice.roll(cells)
      next if @gems[cell] || kept_free.include?(cell)

      @gems[cell] = true
      neighbours(cell).each { |other| @touching[other] += 1 }
      buried += 1
    end
    @buried = true
  end

  # Digs a hidden cell. A ruby under it is struck; ask struck? afterwards.
  def dig(cell, dice)
    return unless @states[cell] == HIDDEN

    bury_gems(cell, dice) unless @buried
    if @gems[cell]
      @struck_cell = cell
    else
      open_from(cell)
    end
  end

  # opens the cell, and the whole clearing around it when no ruby touches it
  def open_from(first_cell)
    pending = [first_cell]
    until pending.empty?
      cell = pending.pop
      next unless @states[cell] == HIDDEN

      @states[cell] = OPEN
      @opened += 1
      @changed_cells << cell
      neighbours(cell).each { |other| pending << other if @states[other] == HIDDEN } if @touching[cell] == 0
    end
  end

  # On an open number with as many stakes around it as it says: digs the
  # other cells around it.
  def dig_around(cell, dice)
    around = neighbours(cell)
    return unless @states[cell] == OPEN && around.count { |other| @states[other] == STAKED } == @touching[cell]

    around.each { |other| dig(other, dice) }
  end

  # marks a hidden cell as a ruby, or takes the mark away
  def toggle_stake(cell)
    return if @states[cell] == OPEN

    staked = @states[cell] == STAKED
    @states[cell] = staked ? HIDDEN : STAKED
    @stakes += staked ? -1 : 1
    @changed_cells << cell
  end

  # after the last dig: every ruby gets its stake
  def stake_all_gems
    cells.times { |cell| toggle_stake(cell) if @gems[cell] && @states[cell] == HIDDEN }
  end

  def forget_changes
    @changed_cells = []
  end
end

class GemMiner < App
  CELL = 34 # the smallest a cell gets: the Large field in the window as it opens
  LARGEST_CELL = 46
  HEADER_H = 58
  FOOTER_H = 34
  MARGIN = 16
  SIZE_NAMES = %w[Small Medium Large].freeze
  SIZE_COLUMNS = [9, 14, 18].freeze
  SIZE_ROWS = [9, 10, 12].freeze
  SIZE_GEMS = [10, 24, 40].freeze
  BUTTON_W = 76
  BUTTON_H = 30
  NEW_BUTTON = SIZE_NAMES.size # the button after the sizes
  BUTTON_LABELS = (SIZE_NAMES + ['New dig']).freeze
  BEST_FILE = 'gem-miner.best'.freeze

  READY = 0 # nothing dug yet
  DIGGING = 1
  WON = 2
  LOST = 3

  ROCK = 0xFF3D4058
  ROCK_HOT = 0xFF4B4F6C
  FLOOR = 0xFF15161D
  NUMBER_COLORS = [Theme::TEXT, Theme::BLUE, Theme::GREEN, Theme::YELLOW, Theme::ORANGE,
                   0xFFFF6B95, Theme::ACCENT2, Theme::TEXT, Theme::TEXT].freeze

  def title = 'Gem Miner'
  def icon_glyph = '◆'
  def icon_color = 0xFF9333EA
  def initial_size = [(SIZE_COLUMNS[2] * CELL) + (2 * MARGIN), HEADER_H + (SIZE_ROWS[2] * CELL) + FOOTER_H + 12]

  def initialize
    super
    @size = 0
    @best_seconds = [0, 0, 0] # 0: no dig finished yet
    load_best
    @dice = Dice.new(Port.ticks + 77)
    @field = GemField.new(1, 1, 0)
    @hot_cell = -1
    @hot_button = -1
    @cursor = 0
    @paused = false
    @last_tick = Port.ticks
    @shown_seconds = -1
    new_dig(0)
  end

  # ---- the game ----

  def new_dig(size)
    @size = size
    @field = GemField.new(SIZE_COLUMNS[size], SIZE_ROWS[size], SIZE_GEMS[size])
    @phase = READY
    @elapsed_ticks = 0
    @cursor = (@field.cells / 2).clamp(0, @field.cells - 1)
    @hot_cell = -1
    redraw_everything
  end

  def seconds = @elapsed_ticks / 100
  def over? = @phase == WON || @phase == LOST

  def dig(cell)
    return if over?

    if @field.state(cell) == GemField::OPEN
      @field.dig_around(cell, @dice)
    else
      @field.dig(cell, @dice) # a staked cell is not HIDDEN: the pick leaves it alone
    end
    @phase = DIGGING if @phase == READY
    if @field.struck?
      lose
    elsif @field.cleared?
      win
    end
    cells_changed
  end

  def stake(cell)
    return if over?

    @field.toggle_stake(cell)
    cells_changed
  end

  def lose
    @phase = LOST
    redraw_everything
  end

  def win
    @phase = WON
    @field.stake_all_gems
    best = @best_seconds[@size]
    if best == 0 || seconds < best
      @best_seconds[@size] = [seconds, 1].max
      save_best
    end
    redraw_everything
  end

  # ---- best times: one "Size=seconds" line per size ----

  def load_best
    return unless RubyOS.files.exist?(BEST_FILE)

    RubyOS.files.read(BEST_FILE).split("\n").each do |line|
      parts = line.split('=', 2)
      size = SIZE_NAMES.index(parts[0]) || -1
      @best_seconds[size] = parts[1].to_i if size >= 0 && parts.size == 2
    end
  end

  def save_best
    lines = []
    SIZE_NAMES.each_with_index { |name, size| lines << "#{name}=#{@best_seconds[size]}" }
    RubyOS.files[BEST_FILE] = lines.join("\n")
  end

  # ---- what to draw again ----

  def redraw_everything
    @redraw_all = true
    invalidate
  end

  def cells_changed
    @header_stale = true
    invalidate
  end

  def touch(cell)
    @field.changed_cells << cell if cell >= 0
    invalidate
  end

  # ---- events ----

  # The clock stands still while the window is not in front.
  def tick
    now = Port.ticks
    paused = RubyOS.wm.focused != window
    @elapsed_ticks += now - @last_tick if @phase == DIGGING && !paused
    @last_tick = now
    return if paused == @paused && seconds == @shown_seconds

    @paused = paused
    @header_stale = true
    invalidate
  end

  def resized(_width, _height) = redraw_everything

  def mouse(event)
    cell = cell_at(event.x, event.y)
    case event.kind
    when 'move' then hover(cell, button_at(event.x, event.y))
    when 'down' then press(cell, button_at(event.x, event.y), event.button)
    end
  end

  def hover(cell, button)
    if cell != @hot_cell
      touch(@hot_cell)
      touch(cell)
      @hot_cell = cell
    end
    return if button == @hot_button

    @hot_button = button
    cells_changed
  end

  def press(cell, button, mouse_button)
    if button >= 0
      new_dig(button == NEW_BUTTON ? @size : button)
    elsif cell >= 0
      move_cursor(cell)
      mouse_button == 1 ? dig(cell) : stake(cell)
    end
  end

  def key(event)
    case event.name
    when 'left' then step_cursor(-1, 0)
    when 'right' then step_cursor(1, 0)
    when 'up' then step_cursor(0, -1)
    when 'down' then step_cursor(0, 1)
    when 'enter', 'space' then dig(@cursor)
    else letter_key(event.char.downcase)
    end
  end

  def letter_key(char)
    case char
    when ' ' then dig(@cursor)
    when 'f', 's' then stake(@cursor)
    when 'n', 'r' then new_dig(@size)
    when '1', '2', '3' then new_dig(char.to_i - 1)
    end
  end

  def step_cursor(across, down)
    column = ((@cursor % @field.columns) + across).clamp(0, @field.columns - 1)
    row = ((@cursor / @field.columns) + down).clamp(0, @field.rows - 1)
    move_cursor((row * @field.columns) + column)
  end

  def move_cursor(cell)
    touch(@cursor)
    @cursor = cell
    touch(cell)
  end

  # ---- geometry ----

  # a cell's side: as large as the window allows, so a small field fills it too
  def cell_size
    across = (width - (2 * MARGIN)) / @field.columns
    down = (height - HEADER_H - FOOTER_H - 12) / @field.rows
    [across, down].min.clamp(CELL, LARGEST_CELL)
  end

  def board_left = (width - (@field.columns * cell_size)) / 2
  def board_top = HEADER_H + ((height - HEADER_H - FOOTER_H - (@field.rows * cell_size)) / 2)
  def cell_x(cell) = board_left + ((cell % @field.columns) * cell_size)
  def cell_y(cell) = board_top + ((cell / @field.columns) * cell_size)

  def cell_at(x, y)
    return -1 if x < board_left || y < board_top

    column = (x - board_left) / cell_size
    row = (y - board_top) / cell_size
    column < @field.columns && row < @field.rows ? (row * @field.columns) + column : -1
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
      @field.cells.times { |cell| draw_cell(canvas, cell) }
      draw_header(canvas)
    else
      @field.changed_cells.each { |cell| draw_cell(canvas, cell) }
      draw_header(canvas) if @header_stale
    end
    @field.forget_changes
  end

  def draw_header(canvas)
    @header_stale = false
    @shown_seconds = seconds
    canvas.fill(0, 0, width, HEADER_H, Theme::PANEL)
    canvas.fill(0, HEADER_H - 1, width, 1, Theme::BORDER)
    draw_gem(canvas, MARGIN + 12, HEADER_H / 2, 11)
    canvas.text(MARGIN + 32, 17, (@field.gem_count - @field.stakes).to_s, Theme::TEXT, Gfx::TITLE)
    BUTTON_LABELS.each_with_index do |label, index|
      canvas.button(button_x(index), button_y, BUTTON_W, BUTTON_H, label,
                    hot: index == @hot_button, primary: index == @size)
    end
    time = format('%d:%02d', seconds / 60, seconds % 60)
    canvas.text(width - MARGIN - canvas.text_w(time, Gfx::TITLE), 17, time, Theme::TEXT, Gfx::TITLE)
    draw_footer(canvas)
  end

  def draw_footer(canvas)
    top = height - FOOTER_H
    canvas.fill(0, top, width, FOOTER_H, Theme::WINDOW)
    canvas.text_center(0, top, width, FOOTER_H - 6, status, status_color, Gfx::UI)
  end

  def status
    best = @best_seconds[@size]
    return "All #{@field.gem_count} rubies are safe, in #{seconds} s. Best: #{best} s. N digs again." if @phase == WON
    return 'The pick struck a ruby. N digs again.' if @phase == LOST
    return 'Paused' if @paused && @phase == DIGGING

    'Click or Space digs. Right click or F stakes a ruby.'
  end

  def status_color
    return Theme::GREEN if @phase == WON
    return 0xFFFF6B95 if @phase == LOST

    Theme::DIM
  end

  def draw_cell(canvas, cell)
    x = cell_x(cell)
    y = cell_y(cell)
    size = cell_size
    canvas.fill(x, y, size, size, Theme::WINDOW)
    if @field.state(cell) == GemField::OPEN
      draw_open_cell(canvas, cell, x, y)
    else
      draw_rock(canvas, cell, x, y)
    end
    canvas.rrect_line(x + 1, y + 1, size - 2, size - 2, 6, Theme::TEXT) if cell == @cursor && !over?
  end

  def draw_open_cell(canvas, cell, x, y)
    size = cell_size
    canvas.rrect(x + 1, y + 1, size - 2, size - 2, 6, FLOOR)
    touching = @field.touching(cell)
    canvas.text_center(x, y, size, size, touching.to_s, NUMBER_COLORS[touching], Gfx::BOLD) if touching > 0
  end

  # a cell that was not dug: rock, with a stake on it or, when the dig is over, its ruby
  def draw_rock(canvas, cell, x, y)
    size = cell_size
    shown_gem = @phase == LOST && @field.gem?(cell)
    color = cell == @hot_cell && !over? ? ROCK_HOT : ROCK
    color = Gfx.mix(FLOOR, Theme.accent, 0.45) if cell == @field.struck_cell
    canvas.rrect(x + 1, y + 1, size - 2, size - 2, 6, shown_gem && cell != @field.struck_cell ? FLOOR : color)
    canvas.fill(x + 6, y + 2, size - 12, 1, 0x28FFFFFF) unless shown_gem
    staked = @field.state(cell) == GemField::STAKED
    if shown_gem || (staked && @phase == WON)
      draw_gem(canvas, x + (size / 2), y + (size / 2), size / 4)
    elsif staked
      draw_stake(canvas, x, y, @phase == LOST)
    end
  end

  # a small flag; crossed out when the dig is lost and no ruby was under it
  def draw_stake(canvas, x, y, wrong)
    size = cell_size
    pole_x = x + (size / 2) - 5
    pole_top = y + (size / 2) - 9
    canvas.fill(pole_x, pole_top, 2, 19, Theme::TEXT)
    canvas.tri(pole_x + 2, pole_top, pole_x + 13, pole_top + 5, pole_x + 2, pole_top + 10, Theme.accent)
    canvas.text_center(x, y, size, size, '✕', Theme::TEXT, Gfx::BOLD) if wrong
  end

  # a cut ruby seen from the side, size pixels from its centre to its side
  def draw_gem(canvas, cx, cy, size)
    top = cy - (size * 3 / 4)
    girdle = cy - (size / 4)
    canvas.tri(cx - size, girdle, cx + size, girdle, cx, cy + size, Theme.accent)
    canvas.tri(cx - (size / 2), top, cx + (size / 2), top, cx + size, girdle, Theme.accent_light)
    canvas.tri(cx - (size / 2), top, cx - size, girdle, cx + size, girdle, Theme.accent_light)
    canvas.tri(cx - (size / 3), girdle, cx + (size / 3), girdle, cx, cy + size, 0x30FFFFFF)
  end
end
