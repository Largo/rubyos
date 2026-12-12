# Repeatable random numbers for wallpapers and games: a linear congruential
# generator, so the same seed always gives the same picture.
class Dice
  def initialize(seed)
    @state = seed & 0x7FFFFFFF
  end

  # an Integer from 0 to limit - 1
  def roll(limit)
    @state = ((@state * 1_103_515_245) + 12_345) & 0x7FFFFFFF
    (@state >> 8) % limit
  end

  # an Integer from low to high, both included
  def between(low, high) = low + roll(high - low + 1)
end
