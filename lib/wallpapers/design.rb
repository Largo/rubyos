# A wallpaper that can be chosen in Settings. A design paints row by row
# into a canvas of any size (the screen, or a thumbnail), so the painter can
# stop after any row and let the desktop run.
class WallpaperDesign
  def name = 'Wallpaper'

  # The rows are painted at 1/divisor of the screen's size and scaled up
  # smoothly: 1 for a design that is cheap per pixel, 4 for one that is not.
  def divisor = 1

  # called once before the rows of a canvas of this size
  def prepare(_width, _height); end

  def paint_row(_canvas, _row); end

  # sharp details, drawn on the full-size canvas after scaling
  def paint_details(_canvas); end
end
