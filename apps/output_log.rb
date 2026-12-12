# The lines a program printed, each in its color, for the output pane of
# Code. It draws its own lines; the pane around them is the editor's.
class OutputLog
  LIMIT = 500
  LINE_H = 18
  PLACEHOLDER = 'Output of the program appears here.'.freeze

  attr_reader :lines
  attr_accessor :columns # longer lines wrap

  def initialize
    @columns = 80
    clear
  end

  def clear
    @lines = []
    @colors = []
    @open = false # the last line has no newline yet
    @scroll = 0
  end

  def empty? = @lines.empty?

  def add(text, color)
    rest = text
    while rest.length > @columns
      append(rest[0, @columns], color)
      rest = rest[@columns, rest.length - @columns]
    end
    append(rest, color)
    @open = false
    @scroll = 0
    while @lines.size > LIMIT
      @lines.shift
      @colors.shift
    end
  end

  def append(text, color)
    @lines << text
    @colors << color
  end

  # what puts or print wrote: a piece without a newline stays open for the next
  def write(text)
    return if text.empty?

    text.split("\n", -1).each_with_index do |part, index|
      # a piece that continues an open line is wrapped again with it
      part = @lines.pop + part if index == 0 && @open && !@lines.empty? && @colors.pop
      add(part, Theme::TEXT)
    end
    @open = !text.end_with?("\n")
    return if @open

    @lines.pop
    @colors.pop
  end

  # the wheel: lines back from the newest
  def scroll(lines_back, rows)
    @scroll = (@scroll - lines_back).clamp(0, [@lines.size - rows, 0].max)
  end

  # the newest lines that fit in rows, from (x, y) down
  def draw(canvas, x, y, rows)
    if @lines.empty?
      canvas.text(x, y, PLACEHOLDER, Theme::FAINT, Gfx::MONO)
      return
    end

    first = [@lines.size - rows - @scroll, 0].max
    row = 0
    while row < rows && first + row < @lines.size
      canvas.text(x, y + (row * LINE_H), @lines[first + row], @colors[first + row], Gfx::MONO)
      row += 1
    end
  end
end
