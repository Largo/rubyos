# The desktop background, painted once at boot: a night sky with an aurora,
# stars, and a low-poly ruby.
module Wallpaper
  def self.paint(w, h)
    bg = Canvas.new(w, h)
    bg.scale(sky(w / 4, h / 4), 0, 0, w, h)
    stars(bg)
    ruby(bg, (w * 0.76).to_i, (h * 0.50).to_i, h / 5)
    bg.text(w - 300, h - 150, 'RubyOS', 0x30FFFFFF, Gfx::HUGE)
    bg
  end

  # the sky and the aurora at low resolution; paint scales it up smoothly
  def self.sky(width, height)
    small = Canvas.new(width, height)
    pixels = small.px
    bell = Bell.new
    width.times do |x|
      column = SkyColumn.new(x.to_f / width, bell)
      height.times { |y| pixels[(y * width) + x] = column.color(y.to_f / height) }
    end
    small
  end

  # exp(-distance squared) from a table: the sky needs it three times a
  # pixel, and a call to exp costs far more than a lookup
  class Bell
    STEPS = 256 # table entries per 1.0 of distance
    REACH = 4   # beyond this distance the value is 0

    def initialize
      @values = Array.new(STEPS * REACH, 0.0)
      (STEPS * REACH).times do |index|
        distance = index.to_f / STEPS
        @values[index] = Math.exp(-distance * distance)
      end
    end

    # @rbs (Float) -> Float
    def at(distance)
      index = (distance.abs * STEPS).to_i
      index < STEPS * REACH ? @values[index] : 0.0
    end
  end

  # One column of the sky. Where the two aurora curtains hang and how bright
  # they are depends only on how far across the screen the column is, so the
  # sines are taken once per column and not once per pixel.
  class SkyColumn
    # the ruby's glow is exp(-(18 dx² + 30 dy²)) around (0.76, 0.52): the square roots of 18 and 30
    GLOW_ACROSS = 4.2426
    GLOW_DOWN = 5.4772

    # across runs from 0.0 to 1.0 over the screen
    def initialize(across, bell)
      @across = across
      @bell = bell
      @upper_center = 0.32 + (0.10 * Math.sin(across * 7.0)) + (0.05 * Math.sin((across * 17.0) + 1.3))
      @upper_gain = 0.55 + (0.45 * Math.sin((across * 11.0) + 0.6))
      @lower_center = 0.50 + (0.08 * Math.sin((across * 5.0) + 2.0))
      @lower_gain = (0.5 + (0.5 * Math.sin((across * 9.0) + 2.4))) * 0.8
      @glow_across = bell.at((across - 0.76) * GLOW_ACROSS)
    end

    # the color at down, which runs from 0.0 to 1.0 from the top
    def color(down)
      upper = @bell.at((down - @upper_center) / 0.09) * @upper_gain
      lower = @bell.at((down - @lower_center) / 0.07) * @lower_gain
      glow = @glow_across * @bell.at((down - 0.52) * GLOW_DOWN)
      red = 8 + (30 * down) + (upper * 20 * (1 - @across)) + (lower * 200 * @across) + (glow * 120)
      green = 10 + (8 * down) + (upper * 190 * (1 - (@across * 0.6))) + (lower * 40)
      blue = 32 + (40 * down) + (upper * 150) + (lower * 120) + (glow * 40)
      Gfx.rgb(red.to_i.clamp(0, 255), green.to_i.clamp(0, 255), blue.to_i.clamp(0, 255))
    end
  end

  def self.stars(canvas)
    seed = 20_261_212
    260.times do
      seed = ((seed * 1_103_515_245) + 12_345) & 0x7FFFFFFF
      x = seed % canvas.w
      seed = ((seed * 1_103_515_245) + 12_345) & 0x7FFFFFFF
      y = seed % (canvas.h * 2 / 3)
      seed = ((seed * 1_103_515_245) + 12_345) & 0x7FFFFFFF
      bright = 90 + (seed % 160)
      canvas.plot(x, y, Gfx.rgb(255, 255, 255, bright))
      canvas.circle(x, y, 2, Gfx.rgb(255, 240, 255, 60)) if seed % 17 == 0
    end
  end

  # a cut ruby: crown, girdle and pavilion as triangles of different reds
  def self.ruby(canvas, cx, cy, size)
    pt = ->(fx, fy) { [cx + (fx * size).to_i, cy + (fy * size).to_i] }
    a = pt.call(-0.55, -0.55)
    b = pt.call(0.55, -0.55)
    e = pt.call(-1.0, -0.12)
    g1 = pt.call(-0.35, -0.12)
    g2 = pt.call(0.35, -0.12)
    c = pt.call(1.0, -0.12)
    d = pt.call(0.0, 0.95)
    facets = [[e, a, g1, 0xF0FF5C8A], [a, b, g1, 0xF0FF2E63], [g1, b, g2, 0xF0E0144A],
              [b, c, g2, 0xF0B00C3A], [e, g1, d, 0xF0D41A4C], [g1, g2, d, 0xF0A50F37], [g2, c, d, 0xF07A0828]]
    facets.each { |p, q, r, col| canvas.tri(p[0], p[1], q[0], q[1], r[0], r[1], col) }
    [[a, b], [b, c], [c, d], [d, e], [e, a], [e, c], [g1, d], [g2, d], [a, g1], [b, g2], [b, g1]].each do |p, q|
      canvas.line(p[0], p[1], q[0], q[1], 0x70FFB3C8)
    end
  end
end
