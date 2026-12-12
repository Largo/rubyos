# A window on the desktop: an app, the canvas it draws its client area on,
# and where the frame is. The window manager (lib/wm.rb) draws the frame.
class Window
  TITLE_H = 34
  RADIUS = 10
  MIN_W = 200
  MIN_H = 120

  attr_accessor :x, :y, :dirty, :minimized, :shown_title
  attr_reader :app, :canvas, :w, :h

  def initialize(app, x, y, width, height)
    @app = app
    @x = x
    @y = y
    @w = width
    @h = height + TITLE_H
    @canvas = Canvas.new(width, height, Theme::WINDOW)
    @dirty = true
    @minimized = false
    @docked = false
    @maximized = false
    @shown_title = app.title
    # where to go back to from a maximized or snapped place: x, y, client width and height
    @free_x = x
    @free_y = y
    @free_w = width
    @free_h = height
  end

  # the client area's size
  def cw = @w
  def ch = @h - TITLE_H
  def maximized? = @maximized

  # maximized or snapped to an edge of the screen
  def docked? = @docked

  def contains?(px, py) = px >= @x && py >= @y && px < @x + @w && py < @y + @h
  def in_title?(px, py) = contains?(px, py) && py < @y + TITLE_H
  def in_client?(px, py) = contains?(px, py) && py >= @y + TITLE_H
  def in_grip?(px, py) = px >= @x + @w - 14 && py >= @y + @h - 14 && contains?(px, py)

  # True when the window hides everything behind the rectangle: the frame's
  # first and last RADIUS rows have round corners that show what is behind.
  def covers?(left, top, right, bottom)
    left >= @x && right <= @x + @w && top >= @y + RADIUS && bottom <= @y + @h - RADIUS
  end

  # the traffic lights: 0 close, 1 minimize, 2 maximize, -1 none
  def light_at(px, py)
    3.times do |i|
      cx = @x + 20 + (i * 20)
      cy = @y + (TITLE_H / 2)
      return i if ((px - cx) * (px - cx)) + ((py - cy) * (py - cy)) <= 64
    end
    -1
  end

  # a new client size; the app is told and draws again
  def resize(width, height)
    width = width.clamp(MIN_W, 1600)
    height = height.clamp(MIN_H, 1000)
    return if width == cw && height == ch

    @w = width
    @h = height + TITLE_H
    @canvas = Canvas.new(width, height, Theme::WINDOW)
    @dirty = true
    @app.resized(width, height)
  end

  # Fills the rectangle (frame included) and remembers where it was, for undock
  def dock(left, top, width, height)
    remember_free_place unless @docked
    @docked = true
    @x = left
    @y = top
    resize(width, height - TITLE_H)
  end

  # back to the place and size from before dock
  def undock
    return unless @docked

    @docked = false
    @maximized = false
    @x = @free_x
    @y = @free_y
    resize(@free_w, @free_h)
  end

  def toggle_maximize(screen_w, screen_h)
    if @maximized
      undock
    else
      dock(0, 0, screen_w, screen_h - WM::TASKBAR_H)
      @maximized = true
    end
  end

  def remember_free_place
    @free_x = @x
    @free_y = @y
    @free_w = cw
    @free_h = ch
  end

  # the rectangle that changes when the window moves: with its shadow
  def bounds = [@x - 24, @y - 18, @w + 48, @h + 48]
end
