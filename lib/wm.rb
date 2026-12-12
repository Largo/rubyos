# The window manager and compositor: windows with shadows and rounded
# corners, a frosted taskbar, a start menu, desktop icons and toasts.
# It redraws only what changed (the damage rectangle) and copies that to
# the screen.

class Window
  TITLE_H = 34
  RADIUS = 10

  attr_accessor :x, :y, :dirty, :minimized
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
    @maximized = false
    @saved = [x, y, width, height]
  end

  def cw = @w
  def ch = @h - TITLE_H
  def maximized? = @maximized

  def contains?(px, py) = px >= @x && py >= @y && px < @x + @w && py < @y + @h
  def in_title?(px, py) = contains?(px, py) && py < @y + TITLE_H
  def in_grip?(px, py) = px >= @x + @w - 14 && py >= @y + @h - 14 && contains?(px, py)

  # the traffic lights: 0 close, 1 minimize, 2 maximize, -1 none
  def light_at(px, py)
    3.times do |i|
      cx = @x + 20 + (i * 20)
      cy = @y + (TITLE_H / 2)
      return i if ((px - cx) * (px - cx)) + ((py - cy) * (py - cy)) <= 64
    end
    -1
  end

  def resize(width, height)
    width = width.clamp(200, 1600)
    height = height.clamp(120, 1000)
    @w = width
    @h = height + TITLE_H
    @canvas = Canvas.new(width, height, Theme::WINDOW)
    @dirty = true
    @app.resized(width, height)
  end

  def toggle_maximize(sw, sh)
    if @maximized
      @x = @saved[0]
      @y = @saved[1]
      resize(@saved[2], @saved[3])
    else
      @saved = [@x, @y, cw, ch]
      @x = 0
      @y = 0
      resize(sw, sh - TITLE_H - WM::TASKBAR_H)
    end
    @maximized = !@maximized
  end

  # the rectangle that changes when the window moves: with its shadow
  def bounds = [@x - 24, @y - 18, @w + 48, @h + 48]
end

class WM
  TASKBAR_H = 48
  ICON = 56
  MENU_W = 340

  attr_reader :w, :h, :windows

  # host_link: input from a host that writes to video memory (HostLink), or nil
  def initialize(w, h, lfb, host_link)
    @host_link = host_link
    @w = w
    @h = h
    @lfb = lfb
    @back = Canvas.new(w, h)
    @bg = Wallpaper.paint(w, h)
    # frosted glass: the wallpaper, smaller, blurred, then scaled back up
    small = Canvas.new(w / 8, h / 8)
    small.scale(@bg, 0, 0, w / 8, h / 8)
    small.blur(2)
    @frost = Canvas.new(w, h)
    @frost.scale(small, 0, 0, w, h)
    @cursor = make_cursor
    @windows = []
    @focus = nil
    @keyboard = Keyboard.new
    @mouse = Mouse.new(w, h)
    @mouse.setup
    @last_buttons = 0
    @drag = nil
    @drag_dx = 0
    @drag_dy = 0
    @resizing = false
    @capture = nil
    @menu_open = false
    @menu_hot = -1
    @hot_icon = -1
    @last_click = 0
    @last_click_at = [0, 0]
    @toasts = []
    @toast_until = []
    @clock = ''
    @cursor_at = [@mouse.x, @mouse.y]
    @dx0 = 0
    @dy0 = 0
    @dx1 = w
    @dy1 = h
    @fx0 = 0
    @fy0 = 0
    @fx1 = w
    @fy1 = h
  end

  # ---- damage: the rectangle to redraw next frame ----
  def damage(x, y, w, h)
    if @dx1 <= @dx0
      @dx0 = x
      @dy0 = y
      @dx1 = x + w
      @dy1 = y + h
    else
      @dx0 = [@dx0, x].min
      @dy0 = [@dy0, y].min
      @dx1 = [@dx1, x + w].max
      @dy1 = [@dy1, y + h].max
    end
  end

  def damage_window(win)
    b = win.bounds
    damage(b[0], b[1], b[2], b[3])
  end

  def damage_all = damage(0, 0, @w, @h)

  # ---- windows ----
  def open(app)
    cw, ch = app.initial_size
    n = @windows.size
    x = (((@w - cw) / 2) + (n * 28) - 60).clamp(0, @w - cw)
    y = (((@h - TASKBAR_H - ch - Window::TITLE_H) / 2) + (n * 24) - 40).clamp(0, @h - TASKBAR_H - 60)
    win = Window.new(app, x, y, cw, ch)
    app.window = win
    @windows << win
    focus(win)
    damage_window(win)
    win
  end

  def close(win)
    win.app.closed
    @windows.delete(win)
    RubyOS.stdout_sink = nil if RubyOS.stdout_sink == win.app
    @focus = @windows.reverse.find { |o| !o.minimized }
    damage_window(win)
    damage(0, @h - TASKBAR_H, @w, TASKBAR_H)
  end

  def focus(win)
    @focus = win
    if win
      @windows.delete(win)
      @windows << win
      win.minimized = false
      damage_window(win)
    end
    damage(0, @h - TASKBAR_H, @w, TASKBAR_H)
  end

  def focused = @focus

  # a message in the corner for three seconds
  def notify(text)
    @toasts << text
    @toast_until << (HW.hw_ticks + 300)
    damage(@w - 360, 0, 360, 200)
  end

  # a message drawn at once, for when no frame will come for a while
  def announce(text) = Banner.show(self, @back, @lfb, text)

  # ---- a frame: input, apps, then the screen ----
  def frame
    handle_keys
    handle_mouse
    drain_stdout
    @windows.each { |win| win.app.tick unless win.minimized }
    tick_chrome
    @windows.each do |win|
      # a minimized window keeps its dirty flag, so it is drawn when restored
      next unless win.dirty && !win.minimized

      win.dirty = false
      win.canvas.noclip
      win.app.draw(win.canvas)
      damage(win.x, win.y + Window::TITLE_H, win.cw, win.ch)
    end
    composite
  end

  def drain_stdout
    out = +''
    while (b = HW.hw_stdout) >= 0
      out << b.chr
    end
    return if out.empty?

    sink = RubyOS.stdout_sink
    sink ? sink.write(out) : Serial.log(out)
  end

  def tick_chrome
    now = Clock.hm
    if now != @clock
      @clock = now
      damage(@w - 160, @h - TASKBAR_H, 160, TASKBAR_H)
    end
    t = HW.hw_ticks
    while !@toast_until.empty? && @toast_until[0] < t
      @toasts.shift
      @toast_until.shift
      damage(@w - 360, 0, 360, 200)
    end
  end

  # Ctrl+C, pressed while a program runs and no frame reads the keyboard
  # (Scheduler#stop_requested?)
  def interrupt_key?
    @host_link&.poll(@keyboard, @mouse)
    @keyboard.interrupt_pressed?
  end

  def handle_keys
    @host_link&.poll(@keyboard, @mouse)
    @keyboard.poll.each do |e|
      if e.name == 'esc' && @menu_open
        toggle_menu
      elsif e.alt && e.name == 'tab' && @windows.size > 1
        focus(@windows[0])
      elsif e.ctrl && e.name == 'w' && @focus
        close(@focus)
      elsif @focus
        @focus.app.key(e)
      end
    end
  end

  def handle_mouse
    @mouse.poll
    wheel = @mouse.take_wheel
    if wheel != 0
      win = window_at(@mouse.x, @mouse.y)
      win&.app&.mouse(MouseEvent.new('wheel', @mouse.x - win.x, @mouse.y - win.y - Window::TITLE_H, 0, wheel))
    end
    @mouse.take_states.each { |mx, my, b, clicks| mouse_state(mx, my, b, clicks) }
  end

  def mouse_state(x, y, buttons, clicks)
    damage(@cursor_at[0], @cursor_at[1], 14, 22)
    damage(x, y, 14, 22)
    @cursor_at = [x, y]
    pressed = buttons & ~@last_buttons
    released = @last_buttons & ~buttons
    @last_buttons = buttons
    button = if (buttons | released) & 1 == 0
               ((buttons | released) & 2 == 0 ? 3 : 2)
             else
               1
             end
    if pressed != 0
      press(x, y, button, clicks)
    elsif released != 0
      if @capture
        win = @capture
        win.app.mouse(MouseEvent.new('up', x - win.x, y - win.y - Window::TITLE_H, button, 0))
      end
      @drag = nil
      @capture = nil
      @resizing = false
    elsif @drag
      win = @drag
      damage_window(win)
      if @resizing
        win.resize(x - win.x + @drag_dx, y - win.y - Window::TITLE_H + @drag_dy)
      else
        win.x = x - @drag_dx
        win.y = (y - @drag_dy).clamp(0, @h - TASKBAR_H - Window::TITLE_H)
      end
      damage_window(win)
    elsif @capture
      win = @capture
      win.app.mouse(MouseEvent.new('drag', x - win.x, y - win.y - Window::TITLE_H, button, 0))
    else
      hover(x, y)
    end
  end

  def window_at(x, y) = @windows.reverse.find { |win| !win.minimized && win.contains?(x, y) }

  # clicks: 2 when the host saw a double click, 0 when it is ours to time
  def press(x, y, button, clicks)
    double = double_click?(x, y) || clicks >= 2
    return if @menu_open && menu_consumed?(x, y)
    return taskbar_click(x) if y >= @h - TASKBAR_H

    win = window_at(x, y)
    if win
      press_window(win, x, y, button, double)
    else
      icon = icon_at(x, y)
      RubyOS.launch(RubyOS.app_names[icon]) if icon >= 0 && double
    end
  end

  # remembers this click; true when it completes a double click
  def double_click?(x, y)
    now = HW.hw_ticks
    double = now - @last_click < 40 && (x - @last_click_at[0]).abs < 6 && (y - @last_click_at[1]).abs < 6
    @last_click = double ? 0 : now
    @last_click_at = [x, y]
    double
  end

  # true when the click was used up by the open start menu
  def menu_consumed?(x, y)
    item = menu_item_at(x, y)
    if item >= 0
      toggle_menu
      menu_action(item)
      return true
    end
    toggle_menu unless menu_contains?(x, y) || y >= @h - TASKBAR_H
    false
  end

  def press_window(win, x, y, button, double)
    focus(win) unless win == @focus
    if win.in_title?(x, y)
      press_title(win, x, y, double)
    elsif win.in_grip?(x, y)
      start_drag(win, win.x + win.w - x, win.y + win.h - y, resizing: true)
    else
      @capture = win
      win.app.mouse(MouseEvent.new('down', x - win.x, y - win.y - Window::TITLE_H, button, 0, double ? 2 : 1))
    end
  end

  def press_title(win, x, y, double)
    case win.light_at(x, y)
    when 0 then close(win)
    when 1 then minimize(win)
    when 2 then maximize(win)
    else
      double ? maximize(win) : start_drag(win, x - win.x, y - win.y)
    end
  end

  def start_drag(win, offset_x, offset_y, resizing: false)
    @drag = win
    @resizing = resizing
    @drag_dx = offset_x
    @drag_dy = offset_y
  end

  def minimize(win)
    win.minimized = true
    @focus = @windows.reverse.find { |other| !other.minimized }
    damage_window(win)
    damage(0, @h - TASKBAR_H, @w, TASKBAR_H)
  end

  def maximize(win)
    damage_window(win)
    win.toggle_maximize(@w, @h)
    damage_window(win)
  end

  def hover(x, y)
    win = window_at(x, y)
    win.app.mouse(MouseEvent.new('move', x - win.x, y - win.y - Window::TITLE_H, 0, 0)) if win && !win.in_title?(x, y)
    i = win ? -1 : icon_at(x, y)
    if i != @hot_icon
      damage_icon(@hot_icon)
      @hot_icon = i
      damage_icon(i)
    end
    return unless @menu_open

    m = menu_item_at(x, y)
    return unless m != @menu_hot

    @menu_hot = m
    damage_menu
  end

  # ---- the taskbar ----
  def taskbar_buttons
    out = []
    x = 64
    @windows.each do |win|
      out << [win, x]
      x += 168
    end
    out
  end

  def taskbar_click(x)
    if x < 56
      toggle_menu
      return
    end
    taskbar_buttons.each do |win, left|
      next unless x >= left && x < left + 160

      if win == @focus && !win.minimized
        win.minimized = true
        @focus = nil
        damage_window(win)
      else
        focus(win)
      end
    end
    damage(0, @h - TASKBAR_H, @w, TASKBAR_H)
  end

  # ---- the start menu ----
  def menu_rect = [8, @h - TASKBAR_H - 8 - menu_h, MENU_W, menu_h]
  def menu_h = 70 + (RubyOS.app_names.size * 44) + 54

  def toggle_menu
    damage_menu
    @menu_open = !@menu_open
    @menu_hot = -1
    damage_menu
    damage(0, @h - TASKBAR_H, 60, TASKBAR_H)
  end

  def damage_menu
    r = menu_rect
    damage(r[0] - 20, r[1] - 20, r[2] + 40, r[3] + 40)
  end

  def menu_contains?(x, y)
    r = menu_rect
    x >= r[0] && y >= r[1] && x < r[0] + r[2] && y < r[1] + r[3]
  end

  # the item under the pointer: an app, or the count of apps for "Restart"
  def menu_item_at(x, y)
    return -1 unless menu_contains?(x, y)

    r = menu_rect
    i = (y - r[1] - 62) / 44
    n = RubyOS.app_names.size
    return i if y >= r[1] + 62 && i >= 0 && i < n
    return n if y >= r[1] + r[3] - 48

    -1
  end

  def menu_action(i)
    if i < RubyOS.app_names.size
      RubyOS.launch(RubyOS.app_names[i])
    else
      HW.hw_outb(0x64, 0xFE) # restart: the keyboard controller resets the CPU
    end
  end

  # ---- desktop icons ----
  ICON_ROW = 92
  ICON_COLUMN = 104

  # top left of the tile of desktop icon number index; icons fill columns top to bottom
  def icon_tile(index)
    rows = (@h - TASKBAR_H - 18) / ICON_ROW
    [18 + ((index / rows) * ICON_COLUMN), 12 + ((index % rows) * ICON_ROW)]
  end

  def damage_icon(index)
    return if index < 0

    left, top = icon_tile(index)
    damage(left, top, ICON + 40, 88)
  end

  def icon_at(x, y)
    RubyOS.app_names.size.times do |index|
      left, top = icon_tile(index)
      return index if x >= left && x < left + ICON + 40 && y >= top && y < top + 88
    end
    -1
  end

  # an app's icon: a rounded square in its color with its glyph
  def self.draw_icon(c, x, y, size, color, glyph)
    c.shadow(x, y + 2, size, size, size / 4, 8, 70)
    c.rrect(x, y, size, size, size / 4, color)
    c.grad(x + 2, y + 1, size - 4, size / 2, 0x30FFFFFF, 0x00FFFFFF)
    font = size >= 44 ? Gfx::TITLE : Gfx::BOLD
    c.text_center(x, y, size, size, glyph, 0xFFFFFFFF, font)
  end

  # ---- composing ----
  def composite
    x0 = @dx0.clamp(0, @w)
    y0 = @dy0.clamp(0, @h)
    x1 = @dx1.clamp(0, @w)
    y1 = @dy1.clamp(0, @h)
    @dx0 = 0
    @dy0 = 0
    @dx1 = 0
    @dy1 = 0
    return if x1 <= x0 || y1 <= y0

    b = @back
    @fx0 = x0
    @fy0 = y0
    @fx1 = x1
    @fy1 = y1
    b.clip(x0, y0, x1 - x0, y1 - y0)
    b.copy_area(@bg, x0, y0, x1 - x0, y1 - y0)
    draw_icons(b) if x0 < ICON + 80
    @windows.each { |win| draw_window(b, win) unless win.minimized || !overlaps?(win.bounds, x0, y0, x1, y1) }
    draw_taskbar(b) if y1 > @h - TASKBAR_H
    draw_menu(b) if @menu_open
    draw_toasts(b) unless @toasts.empty?
    b.draw_alpha(@cursor, @cursor_at[0], @cursor_at[1])
    b.noclip
    Display.present(b, @lfb, x0, y0, x1 - x0, y1 - y0)
  end

  def overlaps?(r, x0, y0, x1, y1) = r[0] < x1 && r[1] < y1 && r[0] + r[2] > x0 && r[1] + r[3] > y0

  def draw_icons(b)
    RubyOS.app_names.each_with_index do |name, index|
      app = RubyOS.sample(name)
      left, top = icon_tile(index)
      b.rrect(left, top, ICON + 40, 88, 10, 0x30FFFFFF) if index == @hot_icon
      WM.draw_icon(b, left + 20, top + 6, ICON, app.icon_color, app.icon_glyph)
      b.text_center(left, top + ICON + 10, ICON + 40, 18, name, 0xFFFFFFFF, Gfx::SMALL)
    end
  end

  def draw_window(b, win)
    on = win == @focus
    x = win.x
    y = win.y
    r = Window::RADIUS
    b.shadow(x, y + 6, win.w, win.h, r, on ? 22 : 14, on ? 120 : 70)
    b.rrect(x, y, win.w, Window::TITLE_H + r, r, on ? Theme::TITLE_ON : Theme::TITLE_OFF)
    colors = on ? [0xFFFF5F57, 0xFFFEBC2E, 0xFF28C840] : [0xFF4A4C5A, 0xFF4A4C5A, 0xFF4A4C5A]
    3.times { |i| b.circle(x + 20 + (i * 20), y + (Window::TITLE_H / 2), 6, colors[i]) }
    title = win.app.title
    b.text_center(x + 70, y, win.w - 140, Window::TITLE_H, title, on ? Theme::TEXT : Theme::DIM, Gfx::BOLD)
    b.blit_round(win.canvas, x, y + Window::TITLE_H, r, 2)
    b.rrect_line(x, y, win.w, win.h, r, on ? 0x40FFFFFF : 0x20FFFFFF)
    b.line(x + win.w - 12, y + win.h - 4, x + win.w - 4, y + win.h - 12, 0x50FFFFFF)
    b.line(x + win.w - 8, y + win.h - 4, x + win.w - 4, y + win.h - 8, 0x50FFFFFF)
  end

  def draw_taskbar(b)
    y = @h - TASKBAR_H
    b.copy_area(@frost, 0, y, @w, TASKBAR_H)
    b.fill(0, y, @w, TASKBAR_H, 0x9010111A)
    b.fill(0, y, @w, 1, 0x30FFFFFF)
    # the start button: a small ruby
    b.rrect(8, y + 6, 40, 36, 8, @menu_open ? 0x50FFFFFF : 0x20FFFFFF)
    b.tri(18, y + 18, 38, y + 18, 28, y + 34, Theme::ACCENT)
    b.tri(21, y + 12, 35, y + 12, 38, y + 18, 0xFFFF6B95)
    b.tri(21, y + 12, 18, y + 18, 38, y + 18, 0xFFFF6B95)
    taskbar_buttons.each do |win, x|
      on = win == @focus && !win.minimized
      b.rrect(x, y + 6, 160, 36, 8, on ? 0x40FFFFFF : 0x18FFFFFF)
      WM.draw_icon(b, x + 8, y + 12, 24, win.app.icon_color, win.app.icon_glyph)
      b.clip(x, y, 152, TASKBAR_H)
      b.text(x + 40, y + 16, win.app.title, win.minimized ? Theme::DIM : Theme::TEXT, Gfx::UI)
      b.clip(@fx0, @fy0, @fx1 - @fx0, @fy1 - @fy0) # back to the frame's clip
      b.fill(x + 70, y + 40, 20, 2, Theme::ACCENT) if on
    end
    b.text(@w - 120, y + 7, @clock, Theme::TEXT, Gfx::BOLD)
    b.text(@w - 120, y + 26, format('%04d-%02d-%02d', Clock.year, Clock.month, Clock.day), Theme::DIM, Gfx::SMALL)
  end

  def draw_menu(b)
    r = menu_rect
    x = r[0]
    y = r[1]
    b.shadow(x, y, r[2], r[3], 14, 24, 140)
    b.copy_area(@frost, x, y, r[2], r[3])
    b.rrect(x, y, r[2], r[3], 14, 0xC818192A)
    b.rrect_line(x, y, r[2], r[3], 14, 0x40FFFFFF)
    b.text(x + 20, y + 18, 'RubyOS', Theme::TEXT, Gfx::TITLE)
    b.text(x + 130, y + 26, 'everything here is Ruby', Theme::DIM, Gfx::SMALL)
    RubyOS.app_names.each_with_index do |name, i|
      iy = y + 62 + (i * 44)
      b.rrect(x + 10, iy, r[2] - 20, 40, 8, 0x30FFFFFF) if i == @menu_hot
      app = RubyOS.sample(name)
      WM.draw_icon(b, x + 20, iy + 6, 28, app.icon_color, app.icon_glyph)
      b.text(x + 60, iy + 11, name, Theme::TEXT, Gfx::UI)
    end
    n = RubyOS.app_names.size
    fy = y + r[3] - 48
    b.fill(x + 16, fy - 4, r[2] - 32, 1, 0x30FFFFFF)
    b.rrect(x + 10, fy + 4, r[2] - 20, 36, 8, 0x30FFFFFF) if @menu_hot == n
    b.text(x + 24, fy + 13, 'Restart', Theme::DIM, Gfx::UI)
  end

  def draw_toasts(b)
    @toasts.each_with_index do |text, i|
      w = b.text_w(text) + 40
      x = @w - w - 16
      y = 16 + (i * 52)
      b.shadow(x, y, w, 40, 10, 16, 110)
      b.copy_area(@frost, x, y, w, 40)
      b.rrect(x, y, w, 40, 10, 0xD8202232)
      b.fill(x, y + 10, 3, 20, Theme::ACCENT)
      b.text(x + 20, y + 12, text, Theme::TEXT, Gfx::UI)
    end
  end

  CURSOR_ART = [
    'X           ', 'XX          ', 'X.X         ', 'X..X        ', 'X...X       ', 'X....X      ',
    'X.....X     ', 'X......X    ', 'X.......X   ', 'X........X  ', 'X.........X ', 'X......XXXXX',
    'X...X..X    ', 'X..XX..X    ', 'X.X  X..X   ', 'XX   X..X   ', 'X     X..X  ', '      X..X  ',
    '       XX   '
  ].freeze

  # The pointer: an outlined arrow over a soft shadow one pixel down and right
  def make_cursor
    cursor = Canvas.new(14, 22)
    paint_cursor_art(cursor, 1) { |_cell| 0x50000000 }
    paint_cursor_art(cursor, 0) { |cell| cell == 'X' ? 0xFF101018 : 0xFFFFFFFF }
    cursor
  end

  def paint_cursor_art(cursor, offset)
    CURSOR_ART.each_with_index do |row, y|
      row.each_char.with_index do |cell, x|
        next if cell == ' '

        cursor.px[((y + offset) * cursor.w) + x + offset] = yield(cell)
      end
    end
  end
end
