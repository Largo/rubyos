# Race scene: a plasma in integer arithmetic, one row of pixels per unit of
# work. Four sine waves from a table are added up and looked up in a palette.
class RacePlasma
  TABLE = 256 # entries of the sine table and of the palette

  attr_reader :pixels

  def initialize(width, height)
    @width = width
    @height = height
    @pixels = Array.new(width * height, 0)
    @sine = Array.new(TABLE, 0)
    @palette = Array.new(TABLE, 0)
    @row = 0
    @time = 0
    fill_tables
  end

  def fill_tables
    index = 0
    while index < TABLE
      angle = index * 6.283185307 / TABLE
      @sine[index] = (128 + (127 * Math.sin(angle))).to_i
      red = (128 + (127 * Math.sin(angle))).to_i
      green = (128 + (127 * Math.sin(angle + 2.1))).to_i
      blue = (128 + (127 * Math.sin(angle + 4.2))).to_i
      @palette[index] = 0xFF000000 | (red << 16) | (green << 8) | blue
      index += 1
    end
  end

  # the rows of one picture
  def units = @height

  def start(round)
    @time = round * 5
    @row = 0
  end

  # computes the next rows, `count` at most, and answers how many are done
  def advance(count)
    last = @row + count
    last = @height if last > @height
    while @row < last
      render_row(@row)
      @row += 1
    end
    @row
  end

  def render_row(row)
    down = @sine[((row * 3) + (@time * 2)) & 255]
    at = row * @width
    column = 0
    while column < @width
      across = @sine[((column * 2) + @time) & 255]
      diagonal = @sine[(column + row + (@time * 3)) & 255]
      ripple = @sine[(across + down + (@time * 2)) & 255]
      @pixels[at + column] = @palette[(across + down + diagonal + ripple) & 255]
      column += 1
    end
  end
end
