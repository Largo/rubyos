# Sunset Peaks: a low sun behind three ranges of flat-shaded mountains.
# Integer math only: it runs for every pixel.

# One range of mountains: for every column the height of the ridge (in 1/256
# rows, to smooth its edge) and the peak of the mountain the column belongs to. The side of a mountain that
# faces the sun is lit, the other side is in shade.
class MountainRange
  SHADOW_SLANT = 90 # how far the edge of the shade leans away from the sun, in 1/256 per row

  # fade_rows: over how many rows below a peak the colors darken to base_color
  def initialize(width, lit_color, shade_color, base_color, fade_rows)
    @fade_rows = fade_rows
    @ridge = Array.new(width, 0)
    @peak_x = Array.new(width, 0)
    @peak_y = Array.new(width, 0)
    @lit_color = lit_color
    @shade_color = shade_color
    @base_color = base_color
    @sun_x = 0
  end

  # Raises mountains from valley to valley across the width. base is the
  # row of the valleys; peaks rise up to height rows above it.
  def raise_mountains(dice, base, height, mountain_width, sun_x)
    @sun_x = sun_x
    left = -dice.roll(mountain_width)
    left_y = base - dice.roll(height / 4)
    while left < @ridge.size
      peak = left + dice.between(mountain_width / 3, mountain_width * 2 / 3)
      peak_y = base - dice.between(height / 2, height)
      right = [left + dice.between(mountain_width * 3 / 4, mountain_width * 5 / 4), peak + 1].max
      right_y = base - dice.roll(height / 4)
      slope(left, left_y, peak, peak_y, peak, peak_y)
      slope(peak, peak_y, right, right_y, peak, peak_y)
      left = right
      left_y = right_y
    end
  end

  # the ridge from (x0, y0) to (x1, y1), part of the mountain with this peak
  def slope(x0, y0, x1, y1, peak_x, peak_y)
    col = [x0, 0].max
    last = [x1, @ridge.size].min
    while col < last
      @ridge[col] = (y0 * 256) + ((y1 - y0) * 256 * (col - x0) / (x1 - x0))
      @peak_x[col] = peak_x
      @peak_y[col] = peak_y
      col += 1
    end
  end

  # how much of the pixel the range covers: 0 above the ridge, 256 below it
  def coverage(col, row) = (((row + 1) * 256) - @ridge[col]).clamp(0, 256)

  def color_at(col, row)
    below_peak = row - @peak_y[col]
    lean = below_peak * SHADOW_SLANT / 256
    peak_x = @peak_x[col]
    lit = peak_x < @sun_x ? col > peak_x - lean : col < peak_x + lean
    Gfx.lerp(lit ? @lit_color : @shade_color, @base_color, (below_peak * 256 / @fade_rows).clamp(0, 200))
  end
end

class SunsetPeaksWallpaper < WallpaperDesign
  SKY = [0xFF1A1038, 0xFF3A1D5C, 0xFF7A2F72, 0xFFD24D6E, 0xFFFF9050, 0xFFFFD082].freeze
  HORIZON = 82 # percent of the height where the sky's ramp ends
  SUN_COLOR = 0xFFFFF3CF
  GLOW_COLOR = 0xFFFFC46B

  def name = 'Sunset Peaks'

  def initialize
    super
    @width = 1
    @height = 1
    @sky_rows = [0]
    @ranges = [MountainRange.new(1, 0, 0, 0, 1)]
    @sun_x = 0
    @sun_y = 0
    @sun_radius = 1
    @sun_radius_squared = 1
  end

  def prepare(width, height)
    @width = width
    @height = height
    @sun_x = width * 64 / 100
    @sun_y = height * 60 / 100
    @sun_radius = [height * 9 / 100, 1].max
    @sun_radius_squared = @sun_radius * @sun_radius
    @sky_rows = Array.new(height) { |row| Wallpapers.ramp(SKY, [row * 256 * 100 / (height * HORIZON), 256].min) }
    @ranges = ranges(width, height)
  end

  # the three ranges, the farthest first
  def ranges(width, height)
    dice = Dice.new(48_611)
    fade_rows = [height / 3, 1].max
    near = MountainRange.new(width, 0x3A1B45, 0x1D0F2C, 0x100818, fade_rows)
    near.raise_mountains(dice, height * 98 / 100, height * 26 / 100, width * 30 / 100, @sun_x)
    middle = MountainRange.new(width, 0x8A3566, 0x4E2356, 0x2E163F, fade_rows)
    middle.raise_mountains(dice, height * 86 / 100, height * 28 / 100, width * 24 / 100, @sun_x)
    far = MountainRange.new(width, 0xE0707A, 0xA04C78, 0x8A4474, fade_rows)
    far.raise_mountains(dice, height * 76 / 100, height * 20 / 100, width * 17 / 100, @sun_x)
    [far, middle, near]
  end

  def paint_row(canvas, row)
    pixels = canvas.px
    index = row * @width
    sky = @sky_rows[row]
    col = 0
    while col < @width
      pixels[index + col] = mountains_over(sky_color(sky, col - @sun_x, row - @sun_y), col, row) | 0xFF000000
      col += 1
    end
  end

  # the ranges drawn over the sky's color, the farthest first; a ridge covers its pixels partly
  def mountains_over(color, col, row)
    index = 0
    while index < @ranges.size
      range = @ranges[index]
      coverage = range.coverage(col, row)
      color = Gfx.lerp(color, range.color_at(col, row), coverage) if coverage > 0
      index += 1
    end
    color
  end

  # the sky with the sun's disc and its glow; dx and dy are from the sun's centre
  def sky_color(sky, dx, dy)
    distance_squared = (dx * dx) + (dy * dy)
    glow = distance_squared > @sun_radius_squared ? @sun_radius_squared * 210 / distance_squared : 210
    color = Gfx.lerp(sky, GLOW_COLOR, glow)
    # r * r - d * d is close to 2 r (r - d) near the edge: the disc's edge, one pixel wide
    disc = (((@sun_radius_squared - distance_squared) * 128 / @sun_radius) + 128).clamp(0, 256)
    disc > 0 ? Gfx.lerp(color, SUN_COLOR, disc) : color
  end

  # the first stars, high in the sky
  def paint_details(canvas)
    dice = Dice.new(90_210)
    band = [canvas.h * 3 / 10, 1].max
    (canvas.w / 12).times do
      x = dice.roll(canvas.w)
      y = dice.roll(band)
      fade = 255 - (y * 255 / band) # fainter towards the bright part of the sky
      canvas.plot(x, y, Gfx.rgb(255, 244, 230, (dice.between(60, 200) * fade) / 255))
    end
  end
end
