# Race scene, without a picture: in how many ways do nine queens stand on a
# 9 x 9 board without attacking each other? One unit of work is one square
# for the queen of the first row. Method calls, recursion and array access.
class RaceQueens
  SIZE = 9

  attr_reader :pixels, :solutions

  def initialize(_width, _height)
    @pixels = [0] # nothing to show
    @column_taken = Array.new(SIZE, false)
    @rising_taken = Array.new(2 * SIZE, false) # the diagonals, by row + column
    @falling_taken = Array.new(2 * SIZE, false) # by row - column + SIZE
    @first_column = 0
    @solutions = 0
  end

  # the squares of the first row
  def units = SIZE

  def start(_round)
    @first_column = 0
    @solutions = 0
  end

  # tries the next squares, `count` at most, and answers how many are done
  def advance(count)
    last = @first_column + count
    last = SIZE if last > SIZE
    while @first_column < last
      @solutions += place(0, @first_column)
      @first_column += 1
    end
    @first_column
  end

  # the ways to finish the board with a queen on this square
  def place(row, column)
    return 0 if @column_taken[column] || @rising_taken[row + column] || @falling_taken[row - column + SIZE]
    return 1 if row == SIZE - 1

    mark(row, column, true)
    ways = 0
    next_column = 0
    while next_column < SIZE
      ways += place(row + 1, next_column)
      next_column += 1
    end
    mark(row, column, false)
    ways
  end

  def mark(row, column, taken)
    @column_taken[column] = taken
    @rising_taken[row + column] = taken
    @falling_taken[row - column + SIZE] = taken
  end
end
