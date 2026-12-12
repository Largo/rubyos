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

  # @rbs (Integer) -> Font
  def self.font(id) = fonts[id]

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
