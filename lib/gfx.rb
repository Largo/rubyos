# Drawing, all in Ruby. A surface is an Array of Integers, one 0xAARRGGBB per
# pixel; Spinel compiles the `while` loops below to plain C loops over that
# array, which is why the hot paths use them instead of blocks.
# Colors passed in are 0xAARRGGBB too: alpha 0xFF is opaque, less blends.
require_relative 'font_data'

module Gfx
  # the fonts of lib/font_data.rb: DejaVu Sans, Sans Bold, Sans Mono, small, title, huge
  UI = 0
  BOLD = 1
  MONO = 2
  SMALL = 3
  TITLE = 4
  HUGE = 5

  def self.rgb(red, green, blue, alpha = 255) = (alpha << 24) | (red << 16) | (green << 8) | blue

  # color with its alpha replaced
  def self.alpha(color, alpha) = (color & 0xFFFFFF) | (alpha << 24)

  # color over dest with the coverage alpha (0..255); the result is opaque
  def self.blend(dest, color, alpha)
    return color | 0xFF000000 if alpha >= 255
    return dest if alpha <= 0

    keep = 255 - alpha
    red_blue = ((((color & 0xFF00FF) * alpha) + ((dest & 0xFF00FF) * keep) + 0x800080) >> 8) & 0xFF00FF
    green = ((((color & 0xFF00) * alpha) + ((dest & 0xFF00) * keep) + 0x8000) >> 8) & 0xFF00
    0xFF000000 | red_blue | green
  end

  # the color amount (0.0..1.0) of the way from one color to another, alpha too
  def self.mix(from, to, amount)
    out = 0
    shift = 0
    while shift < 32
      a = (from >> shift) & 255
      b = (to >> shift) & 255
      out |= (a + ((b - a) * amount)).round.clamp(0, 255) << shift
      shift += 8
    end
    out
  end

  # from mixed with to by weight/256 (0..256), red, green and blue only, in integers
  def self.lerp(from, to, weight)
    keep = 256 - weight
    red_blue = ((((from & 0xFF00FF) * keep) + ((to & 0xFF00FF) * weight)) >> 8) & 0xFF00FF
    green = ((((from & 0xFF00) * keep) + ((to & 0xFF00) * weight)) >> 8) & 0xFF00
    red_blue | green
  end

  # the point of the rounded rectangle's inner rectangle nearest to (px, py):
  # the center of the corner circle when the point is in a corner
  def self.nearest_inner(px, py, rect_x, rect_y, rect_w, rect_h, radius)
    [px.clamp(rect_x + radius, rect_x + rect_w - radius), py.clamp(rect_y + radius, rect_y + rect_h - radius)]
  end

  # How much (0..255) of the pixel centered at (px, py) the rounded rectangle covers
  def self.coverage(px, py, rect_x, rect_y, rect_w, rect_h, radius)
    edge = [px - rect_x, rect_x + rect_w - px, py - rect_y, rect_y + rect_h - py].min
    return 0 if edge <= -0.5

    if radius > 0
      nx, ny = nearest_inner(px, py, rect_x, rect_y, rect_w, rect_h, radius)
      if nx != px && ny != py
        outside = Math.sqrt(((px - nx) * (px - nx)) + ((py - ny) * (py - ny))) - radius
        return 0 if outside >= 0.5
        return ((0.5 - outside) * 255).to_i if outside > -0.5
      end
    end
    edge >= 0.5 ? 255 : ((edge + 0.5) * 255).to_i
  end

  # A font of lib/font_data.rb, its bitmap decoded. Each glyph has six
  # numbers in metrics: advance, x offset, y offset, width, height, offset.
  class Font
    attr_reader :ascent, :line_height, :metrics, :bitmap

    def initialize(spec)
      @ascent = spec[0]
      @line_height = spec[1]
      @metrics = spec[2]
      @bitmap = spec[3].unpack1('m')
    end
  end

  @fonts = []
  @glyph_rows = {}

  def self.fonts
    if @fonts.empty?
      FontData::FONTS.each { |spec| @fonts << Font.new(spec) }
      FontData::CODEPOINTS.each_with_index { |codepoint, row| @glyph_rows[codepoint] = row }
    end
    @fonts
  end

  def self.font(id) = fonts[id]

  # the glyph row of a codepoint; "?" for one the fonts lack
  def self.glyph(codepoint)
    return codepoint - 32 if codepoint >= 32 && codepoint < 127

    fonts
    @glyph_rows.fetch(codepoint, 31)
  end
end

# The colors of the desktop. Apps use these so that they look alike.
module Theme
  WINDOW     = 0xFF1C1D26 # a window's background
  PANEL      = 0xFF252733 # a raised area in a window
  FIELD      = 0xFF14151C # a text field
  BORDER     = 0xFF343747
  TEXT       = 0xFFE8E9F0
  DIM        = 0xFF9095A8 # secondary text
  FAINT      = 0xFF5A5F73
  ACCENT     = 0xFFE5245E # Ruby red
  ACCENT2    = 0xFF7C5CFF # violet
  BLUE       = 0xFF4C9AFF
  GREEN      = 0xFF3DD68C
  YELLOW     = 0xFFFFC145
  ORANGE     = 0xFFFF8A3D
  SELECTION  = 0x664C9AFF
  TITLE_ON   = 0xFF2A2C39
  TITLE_OFF  = 0xFF20212B

  # The accent the user chose in Settings. ACCENT stays the default; code
  # that should follow the choice asks Theme.accent.
  @accent = ACCENT

  def self.accent = @accent

  def self.accent=(color)
    @accent = color | 0xFF000000
  end

  # the accent mixed with white, for highlights on top of it
  def self.accent_light = Gfx.mix(@accent, 0xFFFFFFFF, 0.3)
end

# A surface: an image in memory to draw on. A window's client area is one,
# and so is the screen's back buffer. Every call clips to the clip rectangle
# (all of the surface unless clip says otherwise).
class Canvas
  attr_reader :w, :h, :px

  def initialize(width, height, color = 0)
    @w = width
    @h = height
    @px = Array.new(width * height, color)
    noclip
  end

  def clip(x, y, w, h)
    @clip_x0 = x.clamp(0, @w)
    @clip_y0 = y.clamp(0, @h)
    @clip_x1 = (x + w).clamp(@clip_x0, @w)
    @clip_y1 = (y + h).clamp(@clip_y0, @h)
  end

  def noclip
    @clip_x0 = 0
    @clip_y0 = 0
    @clip_x1 = @w
    @clip_y1 = @h
  end

  def inside_clip?(x, y) = x >= @clip_x0 && y >= @clip_y0 && x < @clip_x1 && y < @clip_y1

  def get(x, y) = x < 0 || y < 0 || x >= @w || y >= @h ? 0 : @px[(y * @w) + x]

  # one pixel; coverage (0..255) scales the color's own alpha
  def plot(x, y, color, coverage = 255)
    return unless inside_clip?(x, y)

    i = (y * @w) + x
    @px[i] = Gfx.blend(@px[i], color, (color >> 24) * coverage / 255)
  end

  def pixel(x, y, color) = plot(x, y, color)

  def clear(color)
    @px.fill(color | 0xFF000000)
  end

  def fill(x, y, w, h, color)
    x0 = [x, @clip_x0].max
    y0 = [y, @clip_y0].max
    x1 = [x + w, @clip_x1].min
    y1 = [y + h, @clip_y1].min
    return if x1 <= x0 || y1 <= y0

    alpha = color >> 24
    row = y0
    while row < y1
      alpha >= 255 ? @px.fill(color, (row * @w) + x0, x1 - x0) : blend_run((row * @w) + x0, x1 - x0, color, alpha)
      row += 1
    end
  end

  # count pixels from index start, blended with color
  def blend_run(start, count, color, alpha)
    i = start
    stop = start + count
    while i < stop
      @px[i] = Gfx.blend(@px[i], color, alpha)
      i += 1
    end
  end

  # a gradient from the color from (top, or left) to the color to
  def grad(x, y, w, h, from, to, horizontal: false)
    steps = horizontal ? w : h
    step = 0
    while step < steps
      color = Gfx.mix(from, to, steps > 1 ? step.to_f / (steps - 1) : 0.0)
      horizontal ? fill(x + step, y, 1, h, color) : fill(x, y + step, w, 1, color)
      step += 1
    end
  end

  # the top left corners of the four corner squares of a rounded rectangle
  def corner_squares(x, y, w, h, radius)
    [[x, y], [x + w - radius, y], [x, y + h - radius], [x + w - radius, y + h - radius]]
  end

  # a filled rounded rectangle, anti-aliased
  def rrect(x, y, w, h, radius, color)
    radius = [radius, w / 2, h / 2].min
    return fill(x, y, w, h, color) if radius <= 0

    fill(x, y + radius, w, h - (2 * radius), color)
    fill(x + radius, y, w - (2 * radius), radius, color)
    fill(x + radius, y + h - radius, w - (2 * radius), radius, color)
    corner_squares(x, y, w, h, radius).each do |left, top|
      each_in_square(left, top, radius) do |px, py|
        plot(px, py, color, Gfx.coverage(px + 0.5, py + 0.5, x.to_f, y.to_f, w.to_f, h.to_f, radius.to_f))
      end
    end
  end

  # a 1-pixel rounded outline
  def rrect_line(x, y, w, h, radius, color)
    fill(x + radius, y, w - (2 * radius), 1, color)
    fill(x + radius, y + h - 1, w - (2 * radius), 1, color)
    fill(x, y + radius, 1, h - (2 * radius), color)
    fill(x + w - 1, y + radius, 1, h - (2 * radius), color)
    return if radius <= 0

    corner_squares(x, y, w, h, radius).each do |left, top|
      each_in_square(left, top, radius) do |px, py|
        outer = Gfx.coverage(px + 0.5, py + 0.5, x.to_f, y.to_f, w.to_f, h.to_f, radius.to_f)
        inner = Gfx.coverage(px + 0.5, py + 0.5, x + 1.0, y + 1.0, w - 2.0, h - 2.0, radius - 1.0)
        plot(px, py, color, outer - inner) if outer > inner
      end
    end
  end

  # yields each pixel of the size x size square at (left, top)
  def each_in_square(left, top, size)
    py = top
    while py < top + size
      px = left
      while px < left + size
        yield px, py
        px += 1
      end
      py += 1
    end
  end

  def circle(cx, cy, radius, color) = rrect(cx - radius, cy - radius, 2 * radius, 2 * radius, radius, color)

  # a soft shadow of the given size around the rounded rectangle, not under it
  def shadow(x, y, w, h, radius, size, alpha)
    row = [y - size, @clip_y0].max
    last_row = [y + h + size, @clip_y1].min
    while row < last_row
      shadow_row(row, [x, y, w, h], radius, size, alpha)
      row += 1
    end
  end

  def shadow_row(row, rect, radius, size, alpha)
    x, y, w, h = rect
    col = [x - size, @clip_x0].max
    last_col = [x + w + size, @clip_x1].min
    under = row >= y + radius && row < y + h - radius
    py = row + 0.5
    while col < last_col
      if under && col >= x && col < x + w
        col = x + w # skip what the window covers
        next
      end
      px = col + 0.5
      nx, ny = Gfx.nearest_inner(px, py, x, y, w, h, radius)
      distance = Math.sqrt(((px - nx) * (px - nx)) + ((py - ny) * (py - ny))) - radius
      if distance >= 0 && distance < size
        fade = 1.0 - (distance / size)
        i = (row * @w) + col
        @px[i] = Gfx.blend(@px[i], 0, (alpha * fade * fade).to_i)
      end
      col += 1
    end
  end

  # an anti-aliased line (Xiaolin Wu)
  def line(x0, y0, x1, y1, color)
    steep = (y1 - y0).abs > (x1 - x0).abs
    x0, y0, x1, y1 = y0, x0, y1, x1 if steep
    x0, y0, x1, y1 = x1, y1, x0, y0 if x0 > x1
    gradient = x1 == x0 ? 0.0 : (y1 - y0).to_f / (x1 - x0)
    y = y0.to_f
    x = x0
    while x <= x1
      whole = y.floor
      part = y - whole
      plot_steep(steep, x, whole, color, ((1.0 - part) * 255).to_i)
      plot_steep(steep, x, whole + 1, color, (part * 255).to_i)
      y += gradient
      x += 1
    end
  end

  def plot_steep(steep, x, y, color, coverage)
    steep ? plot(y, x, color, coverage) : plot(x, y, color, coverage)
  end

  # a filled triangle
  def tri(x0, y0, x1, y1, x2, y2, color)
    corners = [x0, y0, x1, y1, x2, y2]
    area = (((x1 - x0) * (y2 - y0)) - ((x2 - x0) * (y1 - y0))).to_f
    return if area == 0.0

    row = [[y0, y1, y2].min, @clip_y0].max
    last_row = [[y0, y1, y2].max, @clip_y1 - 1].min
    cols = [[[x0, x1, x2].min, @clip_x0].max, [[x0, x1, x2].max, @clip_x1 - 1].min]
    while row <= last_row
      tri_row(row, cols, corners, area, color)
      row += 1
    end
  end

  # one row of a triangle: the pixels whose barycentric weights are all >= 0
  def tri_row(row, cols, corners, area, color)
    x0, y0, x1, y1, x2, y2 = corners
    alpha = color >> 24
    py = row + 0.5
    col = cols[0]
    while col <= cols[1]
      px = col + 0.5
      w0 = (((x1 - px) * (y2 - py)) - ((x2 - px) * (y1 - py))) / area
      w1 = (((x2 - px) * (y0 - py)) - ((x0 - px) * (y2 - py))) / area
      if w0 >= 0 && w1 >= 0 && w0 + w1 <= 1.0
        i = (row * @w) + col
        @px[i] = Gfx.blend(@px[i], color, alpha)
      end
      col += 1
    end
  end

  # text with its top at y; answers the x after it. UTF-8 is fine.
  def text(x, y, str, color, font = Gfx::UI)
    face = Gfx.font(font)
    metrics = face.metrics
    str.each_codepoint do |codepoint|
      break if x >= @clip_x1

      glyph = Gfx.glyph(codepoint) * 6
      draw_glyph(face, glyph, x + metrics[glyph + 1], y + metrics[glyph + 2], color)
      x += metrics[glyph]
    end
    x
  end

  # the bitmap of one glyph with its top left at (left, top)
  def draw_glyph(face, glyph, left, top, color)
    metrics = face.metrics
    width = metrics[glyph + 3]
    return if width == 0 || left + width <= @clip_x0

    bitmap = face.bitmap
    alpha = color >> 24
    row = [0, @clip_y0 - top].max
    last_row = [metrics[glyph + 4], @clip_y1 - top].min
    first_col = [0, @clip_x0 - left].max
    last_col = [width, @clip_x1 - left].min
    while row < last_row
      source = metrics[glyph + 5] + (row * width)
      dest = ((top + row) * @w) + left
      col = first_col
      while col < last_col
        coverage = bitmap.getbyte(source + col)
        @px[dest + col] = Gfx.blend(@px[dest + col], color, alpha * coverage / 255) if coverage > 0
        col += 1
      end
      row += 1
    end
  end

  def text_w(str, font = Gfx::UI)
    metrics = Gfx.font(font).metrics
    width = 0
    str.each_codepoint { |codepoint| width += metrics[Gfx.glyph(codepoint) * 6] }
    width
  end

  def font_h(font = Gfx::UI) = Gfx.font(font).line_height

  # text centered in the box (x, y, w, h)
  def text_center(x, y, w, h, str, color, font = Gfx::UI)
    text(x + ((w - text_w(str, font)) / 2), y + ((h - font_h(font)) / 2), str, color, font)
  end

  # a rounded button, lighter when hot
  def button(x, y, w, h, label, hot: false, primary: false)
    base = primary ? Theme.accent : Theme::PANEL
    rrect(x, y, w, h, 7, hot ? Gfx.mix(base, 0xFFFFFFFF, 0.12) : base)
    text_center(x, y, w, h, label, Theme::TEXT, Gfx::UI)
  end

  # all of src at (x, y)
  def draw(src, x, y) = blit(src, x, y)

  # the rectangle (x, y, w, h) of src, an image the size of this one, to the same place
  def copy_area(src, x, y, w, h) = blit(src, x, y, sx: x, sy: y, w: w, h: h)

  # all of src at (x, y), blended by the alpha of each source pixel
  def draw_alpha(src, x, y) = blit(src, x, y, per_pixel: true)

  # The part (sx, sy, w, h) of src at (dx, dy). alpha fades all of it;
  # per_pixel blends by each source pixel's own alpha instead of copying.
  def blit(src, dx, dy, sx: 0, sy: 0, w: src.w, h: src.h, alpha: 255, per_pixel: false)
    # cut the rectangle to the source, then to the clip
    left = [0 - sx, @clip_x0 - dx, 0].max
    top = [0 - sy, @clip_y0 - dy, 0].max
    width = [w, src.w - sx, @clip_x1 - dx].min - left
    height = [h, src.h - sy, @clip_y1 - dy].min - top
    return if width <= 0 || height <= 0

    row = 0
    while row < height
      dest = ((dy + top + row) * @w) + dx + left
      source = ((sy + top + row) * src.w) + sx + left
      if per_pixel || alpha < 255
        blend_from(src.px, source, dest, width, alpha, per_pixel)
      else
        @px[dest, width] = src.px[source, width]
      end
      row += 1
    end
  end

  # count pixels of pixels from index source, blended onto ours from dest
  def blend_from(pixels, source, dest, count, alpha, per_pixel)
    i = 0
    while i < count
      color = pixels[source + i]
      coverage = per_pixel ? (color >> 24) * alpha / 255 : alpha
      @px[dest + i] = Gfx.blend(@px[dest + i], color, coverage)
      i += 1
    end
  end

  # All of src at (dx, dy) with its corners cut to radius, anti-aliased:
  # which = 1 the top corners, 2 the bottom ones, 3 all four.
  def blit_round(src, dx, dy, radius, which)
    corners = round_corners(src, radius, which)
    behind = corners.map { |left, top| square_pixels(dx + left, dy + top, radius) }
    blit(src, dx, dy)
    top_edge = (which & 1) == 0 ? -radius.to_f : 0.0
    bottom_edge = (which & 2) == 0 ? (src.h + radius).to_f : src.h.to_f
    corners.each_with_index do |(left, top), n|
      each_in_square(left, top, radius) do |sx, sy|
        coverage = Gfx.coverage(sx + 0.5, sy + 0.5, 0.0, top_edge, src.w.to_f, bottom_edge - top_edge, radius.to_f)
        next if coverage >= 255 || !inside_clip?(dx + sx, dy + sy)

        under = behind[n][((sy - top) * radius) + sx - left]
        @px[((dy + sy) * @w) + dx + sx] = Gfx.blend(under, src.px[(sy * src.w) + sx], coverage)
      end
    end
  end

  def round_corners(src, radius, which)
    corners = []
    corners << [0, 0] << [src.w - radius, 0] if (which & 1) != 0
    corners << [0, src.h - radius] << [src.w - radius, src.h - radius] if (which & 2) != 0
    corners
  end

  # the pixels of a size x size square, row by row
  def square_pixels(left, top, size)
    out = []
    each_in_square(left, top, size) { |x, y| out << get(x, y) }
    out
  end

  # a bilinear scale of all of src into the rectangle (dx, dy, width, height)
  # src stretched (or shrunk) to width x height at (dx, dy), smoothed: each
  # source row is stretched once, then neighbouring stretched rows are mixed.
  # Integer math throughout; the result is opaque.
  def scale(src, dx, dy, width, height)
    first_col = [0, @clip_x0 - dx].max
    last_col = [width, @clip_x1 - dx].min
    return if first_col >= last_col

    lefts, rights, weights = Canvas.sample_points(src.w, width)
    stretched = Array.new(src.h)
    row = [0, @clip_y0 - dy].max
    last_row = [height, @clip_y1 - dy].min
    while row < last_row
      position = Canvas.source_position(row, src.h, height)
      upper = position >> 8
      lower = [upper + 1, src.h - 1].min
      stretched[upper] ||= stretch_row(src, upper, lefts, rights, weights)
      stretched[lower] ||= stretch_row(src, lower, lefts, rights, weights)
      mix_rows(stretched[upper], stretched[lower], position & 255, ((dy + row) * @w) + dx, first_col, last_col)
      row += 1
    end
  end

  # where output pixel index lands in the source, in 1/256 pixels (pixel centres line up)
  def self.source_position(index, source_size, size)
    [((((2 * index) + 1) * source_size * 128) / size) - 128, 0].max
  end

  # for each output column: the two source columns around it and the weight of the right one
  def self.sample_points(source_width, width)
    lefts = Array.new(width, 0)
    rights = Array.new(width, 0)
    weights = Array.new(width, 0)
    col = 0
    while col < width
      position = source_position(col, source_width, width)
      lefts[col] = position >> 8
      rights[col] = [lefts[col] + 1, source_width - 1].min
      weights[col] = position & 255
      col += 1
    end
    [lefts, rights, weights]
  end

  def stretch_row(src, source_row, lefts, rights, weights)
    start = source_row * src.w
    pixels = src.px
    width = lefts.size
    out = Array.new(width, 0)
    col = 0
    while col < width
      out[col] = Gfx.lerp(pixels[start + lefts[col]], pixels[start + rights[col]], weights[col])
      col += 1
    end
    out
  end

  def mix_rows(upper, lower, weight, row_start, first_col, last_col)
    col = first_col
    while col < last_col
      @px[row_start + col] = Gfx.lerp(upper[col], lower[col], weight) | 0xFF000000
      col += 1
    end
  end

  # a box blur of the whole surface; three passes look Gaussian
  def blur(radius)
    scratch = Array.new([@w, @h].max, 0)
    3.times do
      @h.times { |row| blur_run(row * @w, @w, 1, radius, scratch) }
      @w.times { |col| blur_run(col, @h, @w, radius, scratch) }
    end
  end

  # blurs count pixels from start, stride apart, one color channel at a time
  def blur_run(start, count, stride, radius, scratch)
    count.times { |k| scratch[k] = @px[start + (k * stride)] }
    [0, 8, 16].each { |shift| blur_channel(start, count, stride, radius, scratch, shift) }
  end

  # a running sum over the window [k - radius, k + radius]
  def blur_channel(start, count, stride, radius, scratch, shift)
    sum = 0
    taken = 0
    k = 0
    while k <= radius && k < count
      sum += (scratch[k] >> shift) & 255
      taken += 1
      k += 1
    end
    k = 0
    while k < count
      i = start + (k * stride)
      @px[i] = (@px[i] & ~(255 << shift)) | ((sum / taken) << shift)
      if k - radius >= 0
        sum -= (scratch[k - radius] >> shift) & 255
        taken -= 1
      end
      if k + radius + 1 < count
        sum += (scratch[k + radius + 1] >> shift) & 255
        taken += 1
      end
      k += 1
    end
  end
end

# The screen: the Bochs/QEMU display adapter (BGA) with a linear framebuffer
module Display
  def self.mode(width, height)
    [[4, 0], [1, width], [2, height], [3, 32], [4, 0x41]].each do |register, value| # 0x41: on, linear
      HW.hw_outw(0x1CE, register)
      HW.hw_outw(0x1CF, value)
    end
  end

  # copies the rectangle of the back buffer to the framebuffer at address lfb
  def self.present(back, lfb, x, y, w, h)
    first_col = x.clamp(0, back.w)
    last_col = (x + w).clamp(0, back.w)
    row = y.clamp(0, back.h)
    last_row = (y + h).clamp(0, back.h)
    pixels = back.px
    while row < last_row
      i = (row * back.w) + first_col
      stop = (row * back.w) + last_col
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
