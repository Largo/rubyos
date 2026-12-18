# The fonts of lib/font_data.rb, decoded once at boot into Integer arrays.
require_relative 'font_data'

module Gfx
  # One font. Each glyph has six numbers in metrics: advance, x offset,
  # y offset, width, height, and where its coverage bytes start in bitmap.
  class Font
    attr_reader :ascent, :line_height, :metrics, :bitmap

    # @rbs @ascent: Integer
    # @rbs @line_height: Integer
    # @rbs @metrics: Array[Integer]
    # @rbs @bitmap: Array[Integer]

    def initialize(spec)
      @ascent = spec[0].to_i
      @line_height = spec[1].to_i
      @metrics = Font.integers(spec[2])
      @bitmap = spec[3].to_s.unpack1('m').bytes
    end

    # @rbs (untyped) -> Array[Integer]
    def self.integers(values)
      out = Array.new(values.size.to_i, 0)
      out.size.times { |index| out[index] = values[index].to_i }
      out
    end

    # A smaller version of a font, for mobile viewports. Glyph bitmaps are
    # box-filtered down to percent% of their original size.
    def self.scaled(source, percent)
      ascent = [((source.ascent * percent) + 50) / 100, 1].max
      line_height = [((source.line_height * percent) + 50) / 100, 1].max
      metrics = []
      bitmap = []
      index = 0
      glyphs = source.metrics.size / 6
      while index < glyphs
        at = index * 6
        advance = ((source.metrics[at] * percent) + 50) / 100
        x_offset = (source.metrics[at + 1] * percent) / 100
        y_offset = (source.metrics[at + 2] * percent) / 100
        width = source.metrics[at + 3]
        height = source.metrics[at + 4]
        start = source.metrics[at + 5]
        if width > 0 && height > 0
          new_width = [((width * percent) + 50) / 100, 1].max
          new_height = [((height * percent) + 50) / 100, 1].max
          new_offset = bitmap.size
          scale_bitmap(source.bitmap, bitmap, start, width, height, new_width, new_height)
        else
          new_width = 0
          new_height = 0
          new_offset = bitmap.size
        end
        metrics.push(advance, x_offset, y_offset, new_width, new_height, new_offset)
        index += 1
      end
      font = new([ascent, line_height, metrics, ''])
      font.bitmap.concat(bitmap)
      font
    end

    def self.scale_bitmap(source, target, start, width, height, new_width, new_height)
      ty = 0
      while ty < new_height
        sy0 = (ty * height) / new_height
        sy1 = ((ty + 1) * height) / new_height
        sy1 = sy0 + 1 if sy1 <= sy0
        tx = 0
        while tx < new_width
          sx0 = (tx * width) / new_width
          sx1 = ((tx + 1) * width) / new_width
          sx1 = sx0 + 1 if sx1 <= sx0
          target << scaled_pixel(source, start, width, sx0, sy0, sx1, sy1)
          tx += 1
        end
        ty += 1
      end
    end

    def self.scaled_pixel(source, start, width, sx0, sy0, sx1, sy1)
      sum = 0
      y = sy0
      while y < sy1
        row = start + (y * width)
        x = sx0
        while x < sx1
          sum += source[row + x]
          x += 1
        end
        y += 1
      end
      sum / ((sx1 - sx0) * (sy1 - sy0))
    end
  end

  QUESTION_MARK = 31 # the glyph row of "?"

  @fonts = []
  @glyph_rows = {}

  # @rbs () -> Array[Font]
  def self.fonts
    if @fonts.empty?
      FontData::FONTS.each { |spec| @fonts << Font.new(spec) }
      FontData::CODEPOINTS.each_with_index { |codepoint, row| @glyph_rows[codepoint] = row }
    end
    @fonts
  end

  def self.mobile? = @mobile == true

  def self.mobile=(enabled)
    @mobile = enabled ? true : false
  end

  def self.scaled_font(id, percent)
    key = (id * 100) + percent
    cached = @scaled_fonts[key]
    return cached if cached

    @scaled_fonts[key] = Font.scaled(fonts[id], percent)
  end

  # @rbs (Integer) -> Font
  def self.font(id)
    return mobile? ? scaled_font(BOLD, MOBILE_CLOCK_PERCENT) : fonts[BOLD] if id == CLOCK_TIME
    return mobile? ? scaled_font(SMALL, MOBILE_CLOCK_PERCENT) : fonts[SMALL] if id == CLOCK_DATE
    return scaled_font(id, MOBILE_FONT_PERCENT) if mobile? && id >= UI && id <= HUGE

    fonts[id]
  end

  # the glyph row of a codepoint; "?" for one the fonts lack
  # @rbs (Integer) -> Integer
  def self.glyph(codepoint)
    return codepoint - 32 if codepoint >= 32 && codepoint < 127

    fonts
    @glyph_rows.fetch(codepoint, QUESTION_MARK)
  end

  # the width of str in pixels
  # @rbs (String, Integer) -> Integer
  def self.text_width(str, font)
    metrics = font(font).metrics
    width = 0
    str.each_codepoint { |codepoint| width += metrics[glyph(codepoint) * 6] }
    width
  end
end
