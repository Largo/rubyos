# The pictures of the Weather app, drawn from circles, lines and triangles.
module WeatherIcon
  KINDS = %w[clear partly cloudy rain snow storm fog].freeze
  SUN = 0xFFFFC83D
  MOON = 0xFFF4E9C1
  CLOUD = 0xFFF4F7FB
  DARK_CLOUD = 0xFFAEB9C7
  RAIN = 0xFF7CC4FF
  BOLT = 0xFFFFD84A
  # the eight directions of the sun's rays, in thousandths
  RAY_X = [1000, 707, 0, -707, -1000, -707, 0, 707].freeze
  RAY_Y = [0, 707, 1000, 707, 0, -707, -1000, -707].freeze

  # the kind of picture for what the weather service calls the weather
  def self.kind(condition)
    words = condition.downcase
    return 'storm' if words.include?('thunder')
    return 'snow' if %w[snow sleet blizzard ice].any? { |word| words.include?(word) }
    return 'rain' if %w[rain drizzle shower].any? { |word| words.include?(word) }
    return 'fog' if %w[fog mist haze].any? { |word| words.include?(word) }
    return 'partly' if words.include?('partly')
    return 'cloudy' if words.include?('cloud') || words.include?('overcast')

    'clear'
  end

  # the colors of the sky behind the picture, top and bottom
  def self.sky(kind, night)
    return [0xFF0B1437, 0xFF2B2F6B] if night
    return [0xFF2F80ED, 0xFF7CC4FF] if %w[clear partly].include?(kind)
    return [0xFF6E7F93, 0xFFB4C0CC] if %w[snow fog].include?(kind)

    [0xFF4B5A6E, 0xFF8A99AB]
  end

  # the picture around (cx, cy), about 110 pixels wide; sky is the color behind it
  def self.draw(canvas, kind, night, cx, cy, sky)
    case kind
    when 'clear' then light(canvas, night, cx, cy, 30, sky)
    when 'partly'
      light(canvas, night, cx + 16, cy - 14, 22, sky)
      cloud(canvas, cx - 6, cy + 12, CLOUD)
    when 'cloudy' then cloud(canvas, cx, cy, CLOUD)
    when 'rain' then rain(canvas, cx, cy)
    when 'snow' then snow(canvas, cx, cy)
    when 'storm' then storm(canvas, cx, cy)
    else fog(canvas, cx, cy)
    end
  end

  # the sun by day, the moon by night
  def self.light(canvas, night, cx, cy, radius, sky)
    return moon(canvas, cx, cy, radius, sky) if night

    canvas.circle(cx, cy, radius, SUN)
    RAY_X.each_index { |ray| sun_ray(canvas, cx, cy, radius, RAY_X[ray], RAY_Y[ray]) }
  end

  # a pointed ray: a triangle that stands on the circle around the sun
  def self.sun_ray(canvas, cx, cy, radius, toward_x, toward_y)
    foot = radius + 7
    tip = radius + 22
    foot_x = cx + (toward_x * foot / 1000)
    foot_y = cy + (toward_y * foot / 1000)
    side_x = toward_y * 5 / 1000
    side_y = toward_x * 5 / 1000
    canvas.tri(foot_x - side_x, foot_y + side_y, foot_x + side_x, foot_y - side_y,
               cx + (toward_x * tip / 1000), cy + (toward_y * tip / 1000), SUN)
  end

  # a crescent: a disc with a bite of sky out of it
  def self.moon(canvas, cx, cy, radius, sky)
    canvas.circle(cx, cy, radius, MOON)
    canvas.circle(cx + (radius * 2 / 5), cy - (radius / 4), radius * 5 / 6, sky)
  end

  def self.cloud(canvas, cx, cy, color)
    canvas.circle(cx - 24, cy + 6, 18, color)
    canvas.circle(cx - 2, cy - 8, 25, color)
    canvas.circle(cx + 24, cy + 4, 20, color)
    canvas.rrect(cx - 42, cy + 4, 86, 20, 10, color)
  end

  def self.rain(canvas, cx, cy)
    cloud(canvas, cx, cy - 12, CLOUD)
    4.times do |drop|
      x = cx - 26 + (drop * 18)
      3.times { |width| canvas.line(x + width, cy + 22, x + width - 8, cy + 44, RAIN) }
    end
  end

  def self.snow(canvas, cx, cy)
    cloud(canvas, cx, cy - 12, CLOUD)
    4.times do |flake|
      canvas.circle(cx - 28 + (flake * 18), cy + 26 + ((flake % 2) * 8), 3, 0xFFFFFFFF)
      canvas.circle(cx - 20 + (flake * 18), cy + 42 - ((flake % 2) * 6), 3, 0xFFFFFFFF)
    end
  end

  def self.storm(canvas, cx, cy)
    cloud(canvas, cx, cy - 12, DARK_CLOUD)
    canvas.tri(cx + 6, cy + 12, cx - 12, cy + 34, cx + 2, cy + 34, BOLT)
    canvas.tri(cx + 4, cy + 28, cx - 8, cy + 52, cx + 14, cy + 28, BOLT)
  end

  def self.fog(canvas, cx, cy)
    [[-44, 88], [-30, 76], [-48, 80], [-26, 64]].each_with_index do |band, row|
      canvas.rrect(cx + band[0], cy - 30 + (row * 18), band[1], 8, 4, Gfx.alpha(CLOUD, 255 - (row * 40)))
    end
  end
end
