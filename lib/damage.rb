# Rectangles of the screen, and the list of those to draw again.

# left and top are inside, right and bottom just outside
class Rect
  attr_reader :left, :top, :right, :bottom

  # @rbs @left: Integer
  # @rbs @top: Integer
  # @rbs @right: Integer
  # @rbs @bottom: Integer

  # @rbs (Integer, Integer, Integer, Integer) -> void
  def initialize(left, top, right, bottom)
    @left = left
    @top = top
    @right = right > left ? right : left
    @bottom = bottom > top ? bottom : top
  end

  def width = @right - @left
  def height = @bottom - @top
  def area = (@right - @left) * (@bottom - @top)
  def empty? = @right <= @left || @bottom <= @top

  # @rbs (Rect) -> bool
  def intersects?(other)
    @left < other.right && other.left < @right && @top < other.bottom && other.top < @bottom
  end

  # @rbs (Rect) -> bool
  def contains?(other)
    other.left >= @left && other.right <= @right && other.top >= @top && other.bottom <= @bottom
  end

  # the part in both; empty when they do not meet
  # @rbs (Rect) -> Rect
  def intersection(other)
    Rect.new(@left > other.left ? @left : other.left, @top > other.top ? @top : other.top,
             @right < other.right ? @right : other.right, @bottom < other.bottom ? @bottom : other.bottom)
  end

  # the smallest rectangle around both
  # @rbs (Rect) -> Rect
  def union(other)
    Rect.new(@left < other.left ? @left : other.left, @top < other.top ? @top : other.top,
             @right > other.right ? @right : other.right, @bottom > other.bottom ? @bottom : other.bottom)
  end

  # What is left of this rectangle without hole, a rectangle inside it: a
  # strip above, one below, and one on each side between those.
  # @rbs (Rect) -> Array[Rect]
  def around(hole)
    pieces = []
    pieces << Rect.new(@left, @top, @right, hole.top) if hole.top > @top
    pieces << Rect.new(@left, hole.bottom, @right, @bottom) if hole.bottom < @bottom
    pieces << Rect.new(@left, hole.top, hole.left, hole.bottom) if hole.left > @left
    pieces << Rect.new(hole.right, hole.top, @right, hole.bottom) if hole.right < @right
    pieces
  end
end

# The parts of the screen that changed: rectangles that do not overlap. A
# window that moves damages where it was and where it is, not everything in
# between, and a clock that ticks while that happens stays a small rectangle
# of its own.
class Damage
  MOST = 10 # more rectangles than this become one

  def initialize(width, height)
    @screen = Rect.new(0, 0, width, height)
    @rects = []
  end

  def empty? = @rects.empty?

  def add(x, y, w, h)
    rect = Rect.new(x, y, x + w, y + h).intersection(@screen)
    return if rect.empty?

    insert(rect)
    join_all if @rects.size > MOST
  end

  # the rectangles; the list starts again empty
  # @rbs () -> Array[Rect]
  def take
    rects = @rects
    @rects = []
    rects
  end

  # true when one rectangle around both is hardly more to draw than the two
  # @rbs (Rect, Rect) -> bool
  def self.worth_joining?(one, other)
    covered = one.area + other.area - one.intersection(other).area
    one.union(other).area <= covered + (covered / 8) + 2000
  end

  private

  # Keeps the list free of overlaps: the new rectangle grows an old one it
  # mostly shares, and is otherwise cut down to what the old ones lack.
  # @rbs (Rect) -> void
  def insert(rect)
    index = 0
    while index < @rects.size
      old = @rects[index]
      if old.intersects?(rect)
        return if old.contains?(rect)

        if Damage.worth_joining?(old, rect)
          @rects.delete_at(index)
          insert(old.union(rect))
        else
          rect.around(rect.intersection(old)).each { |piece| insert(piece) }
        end
        return
      end
      index += 1
    end
    @rects << rect
  end

  def join_all
    all = @rects[0]
    @rects.each { |rect| all = all.union(rect) }
    @rects = [all]
  end
end
