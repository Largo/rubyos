# Frosted glass for the taskbar, the menus and the toasts: the wallpaper,
# shrunk, blurred and stretched back. Stretching is the costly part, so it
# is done tile by tile, the first time something asks for that place.
class Frost
  SHRINK = 8
  TILE_W = 160
  TILE_H = 90

  def initialize(wallpaper)
    @w = wallpaper.w
    @h = wallpaper.h
    @small = Canvas.new(@w / SHRINK, @h / SHRINK)
    @small.scale(wallpaper, 0, 0, @small.w, @small.h)
    @small.blur(2)
    @glass = Canvas.new(@w, @h)
    @columns = (@w + TILE_W - 1) / TILE_W
    @rows = (@h + TILE_H - 1) / TILE_H
    @ready = Array.new(@columns * @rows, false)
  end

  # a canvas the size of the screen whose rectangle (x, y, w, h) is frosted
  def glass(x, y, w, h)
    last_column = ((x + w - 1) / TILE_W).clamp(0, @columns - 1)
    last_row = ((y + h - 1) / TILE_H).clamp(0, @rows - 1)
    row = (y / TILE_H).clamp(0, @rows - 1)
    while row <= last_row
      column = (x / TILE_W).clamp(0, @columns - 1)
      while column <= last_column
        make_tile(column, row)
        column += 1
      end
      row += 1
    end
    @glass
  end

  private

  def make_tile(column, row)
    tile = (row * @columns) + column
    return if @ready[tile]

    @ready[tile] = true
    @glass.clip(column * TILE_W, row * TILE_H, TILE_W, TILE_H)
    @glass.scale(@small, 0, 0, @w, @h)
    @glass.noclip
  end
end
