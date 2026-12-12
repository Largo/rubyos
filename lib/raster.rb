# The pixels of a Canvas and the loops that change them. Everything here is
# Integer math on an Array of Integers (one 0xAARRGGBB per pixel), which
# Spinel compiles to plain C loops over a C array. Only Canvas calls this
# class, with converted arguments, so that it stays that way: see lib/gfx.rb.
# The class continues in raster_shapes.rb, raster_text.rb and raster_images.rb.
class Raster
  attr_reader :w, :h, :px

  # @rbs @w: Integer
  # @rbs @h: Integer
  # @rbs @px: Array[Integer]
  # @rbs @clip_x0: Integer
  # @rbs @clip_y0: Integer
  # @rbs @clip_x1: Integer
  # @rbs @clip_y1: Integer

  # @rbs (Integer, Integer, Integer) -> void
  def initialize(width, height, color)
    @w = width
    @h = height
    @px = Array.new(width * height, color)
    @clip_x0 = 0
    @clip_y0 = 0
    @clip_x1 = width
    @clip_y1 = height
  end

  # @rbs (Integer, Integer, Integer, Integer) -> void
  def clip(x, y, w, h)
    @clip_x0 = x.clamp(0, @w)
    @clip_y0 = y.clamp(0, @h)
    @clip_x1 = (x + w).clamp(@clip_x0, @w)
    @clip_y1 = (y + h).clamp(@clip_y0, @h)
  end

  # @rbs () -> void
  def noclip
    @clip_x0 = 0
    @clip_y0 = 0
    @clip_x1 = @w
    @clip_y1 = @h
  end

  # @rbs (Integer, Integer) -> bool
  def inside_clip?(x, y) = x >= @clip_x0 && y >= @clip_y0 && x < @clip_x1 && y < @clip_y1

  # @rbs (Integer, Integer) -> Integer
  def get(x, y)
    return 0 if x < 0 || y < 0 || x >= @w || y >= @h

    @px[(y * @w) + x]
  end

  # one pixel; coverage (0..255) scales the color's own alpha
  # @rbs (Integer, Integer, Integer, Integer) -> void
  def plot(x, y, color, coverage)
    return unless x >= @clip_x0 && y >= @clip_y0 && x < @clip_x1 && y < @clip_y1

    i = (y * @w) + x
    @px[i] = Gfx.over(@px[i], color, (color >> 24) * coverage / 255)
  end

  # @rbs (Integer) -> void
  def clear(color)
    @px.fill(color | 0xFF000000)
  end

  # @rbs (Integer, Integer, Integer, Integer, Integer) -> void
  def fill(x, y, w, h, color)
    row = [y, @clip_y0].max
    last_row = [y + h, @clip_y1].min
    while row < last_row
      span(row, x, x + w, color, color >> 24)
      row += 1
    end
  end

  # The pixels of row from column left up to (not including) right, cut to
  # the clip, painted with color at the coverage alpha. The caller keeps row
  # inside the clip.
  # @rbs (Integer, Integer, Integer, Integer, Integer) -> void
  def span(row, left, right, color, alpha)
    left = @clip_x0 if left < @clip_x0
    right = @clip_x1 if right > @clip_x1
    return if right <= left || alpha <= 0

    start = (row * @w) + left
    if alpha >= 255
      @px.fill(color | 0xFF000000, start, right - left)
    else
      blend_run(start, right - left, color, alpha)
    end
  end

  # count pixels from index start, blended with color
  # @rbs (Integer, Integer, Integer, Integer) -> void
  def blend_run(start, count, color, alpha)
    pixels = @px
    keep = 255 - alpha
    red_blue = ((color & 0xFF00FF) * alpha) + 0x800080
    green = ((color & 0xFF00) * alpha) + 0x8000
    i = start
    stop = start + count
    while i < stop
      dest = pixels[i]
      pixels[i] = 0xFF000000 | (((red_blue + ((dest & 0xFF00FF) * keep)) >> 8) & 0xFF00FF) |
                  (((green + ((dest & 0xFF00) * keep)) >> 8) & 0xFF00)
      i += 1
    end
  end

  # a gradient from the color from (top, or left) to the color to
  # @rbs (Integer, Integer, Integer, Integer, Integer, Integer, bool) -> void
  def grad(x, y, w, h, from, to, horizontal)
    steps = horizontal ? w : h
    step = 0
    while step < steps
      color = Gfx.mix256(from, to, steps > 1 ? step * 256 / (steps - 1) : 0)
      horizontal ? fill(x + step, y, 1, h, color) : fill(x, y + step, w, 1, color)
      step += 1
    end
  end

  # copies the rectangle to the framebuffer at address lfb, 32 bits a pixel
  # @rbs (Integer, Integer, Integer, Integer, Integer) -> void
  def present(lfb, x, y, w, h)
    first_col = x.clamp(0, @w)
    last_col = (x + w).clamp(0, @w)
    row = y.clamp(0, @h)
    last_row = (y + h).clamp(0, @h)
    pixels = @px
    while row < last_row
      i = (row * @w) + first_col
      stop = (row * @w) + last_col
      address = lfb + (i * 4)
      while i < stop
        HW.hw_poke32(address, pixels[i])
        i += 1
        address += 4
      end
      row += 1
    end
  end
end
