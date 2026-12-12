# Honeycomb: hexagonal cells from indigo to ruby, each a little lighter or
# darker than its neighbours, with a gem-red cell here and there.
# Integer math only: it runs for every pixel.
class HoneycombWallpaper < WallpaperDesign
  COLORS = [0xFF191536, 0xFF2C1A55, 0xFF55206A, 0xFF8E1F55, 0xFFB3244F].freeze
  GAP_COLOR = 0xFF0C0A1A
  GEM_COLOR = 0xFFF0336B
  SQRT3_HALF = 222 # sqrt(3) / 2, times 256

  def name = 'Honeycomb'
  def divisor = 2

  def initialize
    super
    @width = 1
    @height = 1
    @spacing = 8 # between the centres of two cells in a row
    @row_height = 7
  end

  def prepare(width, height)
    @width = width
    @height = height
    @spacing = [width / 20, 6].max
    @row_height = [@spacing * SQRT3_HALF / 256, 1].max
  end

  def paint_row(canvas, row)
    pixels = canvas.px
    index = row * @width
    col = 0
    while col < @width
      pixels[index + col] = color_at(col, row)
      col += 1
    end
  end

  def color_at(x, y)
    upper = y / @row_height
    lower = upper + 1
    upper_x = centre_x(x, upper)
    lower_x = centre_x(x, lower)
    if distance(x - upper_x, y - (upper * @row_height)) <= distance(x - lower_x, y - (lower * @row_height))
      cell_color(x, y, upper_x, upper)
    else
      cell_color(x, y, lower_x, lower)
    end
  end

  # the x of the cell centre nearest to x in a row of cells; odd rows are shifted half a cell
  def centre_x(x, cell_row)
    shift = cell_row.odd? ? @spacing / 2 : 0
    (((x - shift + (@spacing / 2)) / @spacing) * @spacing) + shift
  end

  def distance(dx, dy) = (dx * dx) + (dy * dy)

  # the color of the pixel (x, y) in the cell with its centre at centre_x in cell_row
  def cell_color(x, y, centre_x, cell_row)
    centre_y = cell_row * @row_height
    dx = (x - centre_x).abs
    dy = (y - centre_y).abs
    # how far the pixel is inside the hexagon's edge, in half pixels
    inset = @spacing - [dx * 2, dx + (dy * 2 * SQRT3_HALF / 256)].max
    return GAP_COLOR if inset < 1

    base = tone(centre_x, centre_y, cell_row)
    # lit from above: lighter over the centre, darker under it
    shaded = y < centre_y ? Gfx.lerp(base, 0xFFFFFF, dy * 28 / @spacing) : Gfx.lerp(base, 0x000000, dy * 60 / @spacing)
    shaded = Gfx.lerp(GAP_COLOR, shaded, inset * 64) if inset < 4 # a soft edge towards the gap
    shaded | 0xFF000000
  end

  # a cell's own color: its place on the diagonal ramp, moved by a number made from its position
  def tone(centre_x, centre_y, cell_row)
    along = (((centre_x * 256 / @width) + (centre_y * 256 / @height)) / 2).clamp(0, 256)
    scramble = ((centre_x * 73_856_093) ^ (cell_row * 19_349_663)) & 0xFFFF
    color = Wallpapers.ramp(COLORS, along)
    return Gfx.lerp(color, GEM_COLOR, 150) if scramble % 11 == 0

    Gfx.lerp(color, scramble.odd? ? 0xFFFFFF : 0x000000, (scramble >> 4) % 36)
  end
end
