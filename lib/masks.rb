# Coverage tables for rounded corners and soft shadows. The square roots are
# taken once per radius here, so the Raster's loops are table lookups.
# Every table is for the top left corner; the other three read it mirrored.
module Masks
  @corner_keys = []
  @corners = []
  @ring_keys = []
  @rings = []
  @shadow_keys = []
  @shadows = []
  @edge_keys = []
  @edges = []

  # How much (0..255) of each pixel of a radius x radius square a disc
  # covers whose center is the square's bottom right corner.
  # @rbs (Integer) -> Array[Integer]
  def self.corner(radius)
    index = @corner_keys.index(radius)
    return @corners[index] if index

    @corner_keys << radius
    @corners << disc_quarter(radius, radius)
    @corners.last
  end

  # the same for a 1-pixel circle line of that radius
  # @rbs (Integer) -> Array[Integer]
  def self.ring(radius)
    index = @ring_keys.index(radius)
    return @rings[index] if index

    @ring_keys << radius
    @rings << ring_quarter(radius)
    @rings.last
  end

  # The darkness (0..alpha) of a shadow that fades over size pixels around a
  # corner of the given radius: a square of side radius + size.
  # @rbs (Integer, Integer, Integer) -> Array[Integer]
  def self.shadow_corner(radius, size, alpha)
    key = (radius << 24) | (size << 12) | alpha
    index = @shadow_keys.index(key)
    return @shadows[index] if index

    @shadow_keys << key
    @shadows << shadow_quarter(radius, size, alpha)
    @shadows.last
  end

  # the darkness of that shadow beside a straight edge: one value for each
  # of the size pixels away from it
  # @rbs (Integer, Integer) -> Array[Integer]
  def self.shadow_edge(size, alpha)
    key = (size << 12) | alpha
    index = @edge_keys.index(key)
    return @edges[index] if index

    edge = Array.new(size, 0)
    size.times { |distance| edge[distance] = fade(distance + 0.5, size, alpha) }
    @edge_keys << key
    @edges << edge
    edge
  end

  # a quarter disc of the radius in a side x side square, its center at the bottom right
  # @rbs (Integer, Integer) -> Array[Integer]
  def self.disc_quarter(side, radius)
    mask = Array.new(side * side, 0)
    (side * side).times do |index|
      outside = distance_to_corner(index % side, index / side, side) - radius
      mask[index] = ((0.5 - outside) * 255).to_i.clamp(0, 255)
    end
    mask
  end

  # @rbs (Integer) -> Array[Integer]
  def self.ring_quarter(radius)
    outer = disc_quarter(radius, radius)
    inner = disc_quarter(radius, radius - 1)
    mask = Array.new(radius * radius, 0)
    (radius * radius).times { |index| mask[index] = [outer[index] - inner[index], 0].max }
    mask
  end

  # @rbs (Integer, Integer, Integer) -> Array[Integer]
  def self.shadow_quarter(radius, size, alpha)
    side = radius + size
    mask = Array.new(side * side, 0)
    (side * side).times do |index|
      mask[index] = fade(distance_to_corner(index % side, index / side, side) - radius, size, alpha)
    end
    mask
  end

  # from the center of pixel (col, row) to the bottom right corner of a side x side square
  # @rbs (Integer, Integer, Integer) -> Float
  def self.distance_to_corner(col, row, side)
    dx = side - col - 0.5
    dy = side - row - 0.5
    Math.sqrt((dx * dx) + (dy * dy))
  end

  # darkest at the edge of the shape (distance 0), gone at distance size; nothing inside the shape
  # @rbs (Float, Integer, Integer) -> Integer
  def self.fade(distance, size, alpha)
    return 0 if distance < 0 || distance >= size

    remaining = 1.0 - (distance / size)
    (alpha * remaining * remaining).to_i
  end
end
