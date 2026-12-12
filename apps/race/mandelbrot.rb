# Race scene: the Mandelbrot set in floating point, one row of pixels per
# unit of work. Every round looks a little deeper into the same spot.
class RaceMandelbrot
  MAX_ITERATIONS = 64
  ZOOM_ROUNDS = 120 # then the dive starts again
  CENTER_X = -0.16070135
  CENTER_Y = 1.0375665
  INSIDE = 0xFF0B0B12

  attr_reader :pixels

  def initialize(width, height)
    @width = width
    @height = height
    @pixels = Array.new(width * height, 0)
    @row = 0
    @step = 0.0
    start(0)
  end

  # the rows of one picture
  def units = @height

  def start(round)
    @step = 3.2 / @width
    (round % ZOOM_ROUNDS).times { @step *= 0.96 }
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
    imaginary = CENTER_Y + ((row - (@height / 2)) * @step)
    real = CENTER_X - ((@width / 2) * @step)
    at = row * @width
    last = at + @width
    while at < last
      @pixels[at] = color(iterations(real, imaginary))
      real += @step
      at += 1
    end
  end

  # how long z = z * z + c stays inside the circle of radius 2
  def iterations(real, imaginary)
    x = 0.0
    y = 0.0
    count = 0
    while count < MAX_ITERATIONS && (x * x) + (y * y) < 4.0
      next_x = (x * x) - (y * y) + real
      y = (2.0 * x * y) + imaginary
      x = next_x
      count += 1
    end
    count
  end

  def color(count)
    return INSIDE if count == MAX_ITERATIONS

    red = 40 + ((count * 215) / MAX_ITERATIONS)
    green = (count * count * 200) / (MAX_ITERATIONS * MAX_ITERATIONS)
    blue = 90 + ((count * 37) % 120)
    0xFF000000 | (red << 16) | (green << 8) | blue
  end
end
