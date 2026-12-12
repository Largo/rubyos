# Twilight: a plain gradient from night blue to a warm horizon. One fill
# per row, so it is the wallpaper that paints fastest.
class TwilightWallpaper < WallpaperDesign
  COLORS = [0xFF0D1230, 0xFF1F1D4F, 0xFF4A2767, 0xFF8C3468, 0xFFC9566A].freeze

  def name = 'Twilight'

  def initialize
    super
    @height = 1
  end

  def prepare(_width, height)
    @height = height
  end

  def paint_row(canvas, row)
    canvas.fill(0, row, canvas.w, 1, Wallpapers.ramp(COLORS, row * 256 / @height))
  end
end
