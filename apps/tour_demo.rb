# The tour's demo: a plasma, a turning ruby and a line of scrolling text,
# every pixel computed by a Ruby loop, every frame anew.
#
# The plasma is Integer math: four sine waves from a table, added up per cell
# and looked up in a palette. A cell is a square of pixels in one color. The
# demo measures how long its frames take and makes the cells larger on a slow
# machine (QEMU emulating the CPU) and smaller on a fast one (the browser).
class TourDemo < App
  FINEST = 2 # the cell's side in pixels
  COARSEST = 8
  SLOW_TICKS = 6 # a frame that takes longer than this is slow (the timer ticks 100 times a second)
  FAST_TICKS = 3
  MESSAGE = 'Every pixel of this window is computed by Ruby, compiled ahead of time by Spinel   •   ' \
            'the window manager, the drivers and the synthesizer are Ruby too   •   '.freeze
  BAND_H = 40 # the strip the text scrolls in

  # the cut ruby of the wallpaper, in thousandths of its size: corners, then facets of three corners
  CORNER_X = [-550, 550, -1000, -350, 350, 1000, 0].freeze
  CORNER_Y = [-550, -550, -120, -120, -120, -120, 950].freeze
  FACET_CORNERS = [2, 0, 3, 0, 1, 3, 3, 1, 4, 1, 5, 4, 2, 3, 6, 3, 4, 6, 4, 5, 6].freeze
  FACET_COLORS = [0xFFFF5C8A, 0xFFFF2E63, 0xFFE0144A, 0xFFB00C3A, 0xFFD41A4C, 0xFFA50F37, 0xFF7A0828].freeze

  def title = 'Demo — every pixel is Ruby'
  def icon_glyph = '◆'
  def icon_color = Theme::ACCENT
  def initial_size = [480, 270]

  def initialize
    super
    @sine = Array.new(256) { |index| (Math.sin(index * Math::PI / 128) * 127).round }
    @palette = Array.new(256) { |index| TourDemo.palette_color(index) }
    @cell = 4
    @finest_cell = FINEST # cells smaller than this proved too slow here
    @cell_colors = Array.new(1, 0)
    @started = Port.ticks
    @last_frame = @started
    @slow_frames = 0
    @fast_frames = 0
    @message_w = 0
    @frames = 0
  end

  # for the kernel log: how well it ran on this machine
  def closed
    ticks = [Port.ticks - @started, 1].max
    Serial.log "demo: #{@frames * 100 / ticks} frames a second, cells of #{@cell} pixels"
  end

  # reds, magentas and violets that end where they begin, so the plasma can cycle through them
  def self.palette_color(index)
    angle = index * Math::PI / 128
    red = 158 + (96 * Math.sin(angle)).to_i
    green = 36 + (36 * Math.sin((angle * 2) + 1.0)).to_i
    blue = 104 + (64 * Math.sin(angle + 2.5)).to_i
    Gfx.rgb(red, green, blue)
  end

  # a new frame every time the desktop draws one
  def tick = invalidate

  def draw(canvas)
    adapt_cell
    @frames += 1
    time = Port.ticks - @started
    draw_plasma(canvas.px, canvas.w, canvas.h, time)
    draw_ruby(canvas, time)
    draw_message(canvas, time)
  end

  # Larger cells after three slow frames in a row, smaller ones after thirty
  # fast ones, but never back to a size that was too slow before.
  def adapt_cell
    now = Port.ticks
    frame_ticks = now - @last_frame
    @last_frame = now
    @slow_frames = frame_ticks > SLOW_TICKS ? @slow_frames + 1 : 0
    @fast_frames = frame_ticks < FAST_TICKS ? @fast_frames + 1 : 0
    if @slow_frames >= 3 && @cell < COARSEST
      @cell *= 2
      @finest_cell = @cell
      @slow_frames = 0
    elsif @fast_frames >= 30 && @cell > @finest_cell
      @cell /= 2
      @fast_frames = 0
    end
  end

  # ---- the plasma ----

  # @rbs (Array[Integer], Integer, Integer, Integer) -> void
  def draw_plasma(pixels, width, height, time)
    cell = @cell
    columns = (width + cell - 1) / cell
    @cell_colors = Array.new(columns, 0) if @cell_colors.size != columns
    y = 0
    while y < height
      color_cells(columns, y, time)
      rows = cell < height - y ? cell : height - y
      row = 0
      while row < rows
        paint_cell_row(pixels, (y + row) * width, width, columns)
        row += 1
      end
      y += cell
    end
  end

  # the colors of the cells whose top is row y
  def color_cells(columns, y, time)
    sine = @sine
    palette = @palette
    colors = @cell_colors
    cell = @cell
    down = sine[((y * 2) - (time * 3)) & 255]
    column = 0
    while column < columns
      x = column * cell
      across = sine[((x * 3 / 2) + (time * 2)) & 255]
      slanted = sine[(x + y + (time * 4)) & 255]
      bent = sine[((across / 2) + (y * 3 / 2) + time) & 255]
      colors[column] = palette[(((across + down + slanted + bent) / 2) + time) & 255]
      column += 1
    end
  end

  # one row of pixels, beginning at index: each cell's color, cell times
  # @rbs (Array[Integer], Integer, Integer, Integer) -> void
  def paint_cell_row(pixels, index, width, columns)
    colors = @cell_colors
    cell = @cell
    row_end = index + width
    column = 0
    while column < columns
      color = colors[column]
      cell_end = index + cell
      cell_end = row_end if cell_end > row_end
      while index < cell_end
        pixels[index] = color
        index += 1
      end
      column += 1
    end
  end

  # ---- the ruby ----

  # It turns around its upright axis: seen from the front that squeezes it
  # sideways, through nothing and out again mirrored. It bobs a little too.
  def draw_ruby(canvas, time)
    size = [canvas.h - BAND_H, canvas.w].min * 3 / 10
    return if size < 12

    cx = canvas.w / 2
    cy = ((canvas.h - BAND_H) / 2) + (@sine[(time * 2) & 255] * size / 1400)
    squeeze = @sine[((time * 3 / 2) + 64) & 255]
    canvas.circle(cx, cy + (size / 10), size * 13 / 10, 0x58101018)
    7.times do |facet|
      a = FACET_CORNERS[facet * 3]
      b = FACET_CORNERS[(facet * 3) + 1]
      c = FACET_CORNERS[(facet * 3) + 2]
      canvas.tri(corner_x(cx, a, size, squeeze), corner_y(cy, a, size),
                 corner_x(cx, b, size, squeeze), corner_y(cy, b, size),
                 corner_x(cx, c, size, squeeze), corner_y(cy, c, size), FACET_COLORS[facet])
    end
  end

  def corner_x(cx, corner, size, squeeze) = cx + (CORNER_X[corner] * size * squeeze / 127_000)
  def corner_y(cy, corner, size) = cy + (CORNER_Y[corner] * size / 1000)

  # ---- the text ----

  def draw_message(canvas, time)
    @message_w = canvas.text_w(MESSAGE, Gfx::TITLE) if @message_w == 0
    top = canvas.h - BAND_H
    canvas.fill(0, top, canvas.w, BAND_H, 0xB0101018)
    x = canvas.w - ((time * 2) % (@message_w + canvas.w))
    canvas.text(x, top + 7, MESSAGE, 0xFFFFFFFF, Gfx::TITLE)
  end
end
