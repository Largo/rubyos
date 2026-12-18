# WM, continued: putting the damaged parts of the screen together again,
# back to front, and drawing the pointer.
class WM
  # a damaged area is split around a window that hides this much of it
  WORTH_SPLITTING = 20_000
  POINTER_W = 14
  POINTER_H = 22
  SHADOW_FOCUSED = 22
  SHADOW_OTHER = 14
  LIGHTS_ON = [0xFFFF5F57, 0xFFFEBC2E, 0xFF28C840].freeze
  LIGHT_OFF = 0xFF4A4C5A

  def composite
    rects = @damage.take
    rects.each { |rect| repaint(rect) }
    update_pointer(rects)
  end

  # draws the rectangle of the back buffer again and copies it to the screen
  def repaint(rect)
    above_bar = Rect.new(rect.left, rect.top, rect.right, [rect.bottom, bar_top].min)
    compose(above_bar) unless above_bar.empty?
    in_bar = Rect.new(rect.left, [rect.top, bar_top].max, rect.right, rect.bottom)
    paint(in_bar, @windows.size, false) unless in_bar.empty? # the taskbar hides all windows
    Display.present(@back, @lfb, rect.left, rect.top, rect.width, rect.height)
  end

  # Paints the rectangle with as little as possible drawn only to be hidden:
  # the part behind a window's opaque area starts with that window, without
  # the wallpaper and the windows below; only the rest starts from the back.
  def compose(rect)
    index = hiding_window(rect)
    if index < 0
      paint(rect, 0, true)
    else
      hidden = rect.intersection(@windows[index].opaque)
      paint(hidden, index, false)
      rect.around(hidden).each { |piece| compose(piece) }
    end
  end

  # the topmost window that hides all of the rectangle or a good part of it; -1 for none
  def hiding_window(rect)
    enough = [rect.area, WORTH_SPLITTING].min
    index = @windows.size - 1
    while index >= 0
      win = @windows[index]
      return index if !win.minimized && rect.intersection(win.opaque).area >= enough

      index -= 1
    end
    -1
  end

  # draws the rectangle: the wallpaper and icons if asked, the windows from
  # first_window up, then what floats above the windows
  def paint(rect, first_window, with_wallpaper)
    back = @back
    @clip = rect
    back.clip(rect.left, rect.top, rect.width, rect.height)
    if with_wallpaper
      back.copy_area(@wallpaper, rect.left, rect.top, rect.width, rect.height)
      draw_icons(back)
    end
    index = first_window
    top = @windows.size - 1
    while index <= top
      win = @windows[index]
      # the snap preview lies under the dragged window, which is the top one;
      # when that window is the first to draw, it hides all of the rectangle
      draw_snap_preview(back) if @snap != SNAP_NONE && index == top && (with_wallpaper || index > first_window)
      draw_window(back, win) if !win.minimized && rect.intersects?(win.bounds)
      index += 1
    end
    draw_overlays(back)
    back.noclip
  end

  def draw_overlays(back)
    draw_taskbar(back) if @clip.bottom > bar_top
    draw_menu(back) if @menu_open
    draw_caption(back) if caption?
    draw_toasts(back) unless @toasts.empty?
    draw_switcher(back) if switching?
  end

  # narrows the clip to the part of the box that is being painted; unclip undoes it
  def clip_to(back, x, y, w, h)
    box = Rect.new(x, y, x + w, y + h).intersection(@clip)
    back.clip(box.left, box.top, box.width, box.height)
  end

  def unclip(back) = back.clip(@clip.left, @clip.top, @clip.width, @clip.height)

  # true when nothing of the rectangle, grown by margin, is being painted
  def hidden?(rect, margin)
    rect.left - margin >= @clip.right || rect.right + margin <= @clip.left ||
      rect.top - margin >= @clip.bottom || rect.bottom + margin <= @clip.top
  end

  # ---- the pointer ----

  # The pointer is drawn straight onto the screen, over a copy of what the
  # back buffer has there. Moving it puts the old place back from the back
  # buffer and draws it at the new one.
  def update_pointer(repainted)
    moved = @pointer_x != @shown_x || @pointer_y != @shown_y
    shown = Rect.new(@shown_x, @shown_y, @shown_x + POINTER_W, @shown_y + POINTER_H)
    return unless moved || repainted.any? { |rect| rect.intersects?(shown) }

    Display.present(@back, @lfb, @shown_x, @shown_y, POINTER_W, POINTER_H) if moved
    @shown_x = @pointer_x
    @shown_y = @pointer_y
    @under_pointer.blit(@back, 0, 0, sx: @shown_x, sy: @shown_y, w: POINTER_W, h: POINTER_H)
    @under_pointer.draw_alpha(@pointer, 0, 0)
    Display.present_at(@under_pointer, @lfb, @w, @h, @shown_x, @shown_y)
  end

  POINTER_ART = [
    'X           ', 'XX          ', 'X.X         ', 'X..X        ', 'X...X       ', 'X....X      ',
    'X.....X     ', 'X......X    ', 'X.......X   ', 'X........X  ', 'X.........X ', 'X......XXXXX',
    'X...X..X    ', 'X..XX..X    ', 'X.X  X..X   ', 'XX   X..X   ', 'X     X..X  ', '      X..X  ',
    '       XX   '
  ].freeze

  # an outlined arrow over a soft shadow one pixel down and right
  def setup_pointer
    @pointer = Canvas.new(POINTER_W, POINTER_H)
    paint_pointer_art(1) { |_cell| 0x50000000 }
    paint_pointer_art(0) { |cell| cell == 'X' ? 0xFF101018 : 0xFFFFFFFF }
    @under_pointer = Canvas.new(POINTER_W, POINTER_H)
    @shown_x = @pointer_x
    @shown_y = @pointer_y
  end

  def paint_pointer_art(offset)
    POINTER_ART.each_with_index do |row, y|
      row.each_char.with_index do |cell, x|
        next if cell == ' '

        @pointer.px[((y + offset) * POINTER_W) + x + offset] = yield(cell)
      end
    end
  end

  # ---- windows ----
  def draw_window(back, win)
    focused = win == @focus
    radius = Window::RADIUS
    unless win.frame.contains?(@clip) # the shadow is all outside the frame
      back.shadow(win.x, win.y + 6, win.w, win.h, radius, focused ? SHADOW_FOCUSED : SHADOW_OTHER, focused ? 120 : 70)
    end
    draw_title_bar(back, win, focused) if @clip.top < win.y + Window::TITLE_H + radius
    back.blit_round(win.canvas, win.x, win.y + Window::TITLE_H, radius, 2)
    back.rrect_line(win.x, win.y, win.w, win.h, radius, focused ? 0x40FFFFFF : 0x20FFFFFF)
    draw_grip(back, win.x + win.w, win.y + win.h) if @clip.bottom > win.y + win.h - Window::GRIP
  end

  def draw_title_bar(back, win, focused)
    x = win.x
    y = win.y
    bar_h = Window::TITLE_H
    back.rrect(x, y, win.w, bar_h + Window::RADIUS, Window::RADIUS, focused ? Theme::TITLE_ON : Theme::TITLE_OFF)
    3.times { |i| back.circle(x + 20 + (i * 20), y + (bar_h / 2), 6, focused ? LIGHTS_ON[i] : LIGHT_OFF) }
    clip_to(back, x + 70, y, win.w - 140, bar_h)
    back.text_center(x + 70, y, win.w - 140, bar_h, win.shown_title, focused ? Theme::TEXT : Theme::DIM, Gfx::BOLD)
    unclip(back)
  end

  # two short diagonal lines in the corner whose tip is (right, bottom)
  def draw_grip(back, right, bottom)
    back.line(right - 12, bottom - 4, right - 4, bottom - 12, 0x50FFFFFF)
    back.line(right - 8, bottom - 4, right - 4, bottom - 8, 0x50FFFFFF)
  end

  # where a dragged window will go when it is let go at this edge
  def draw_snap_preview(back)
    place = snap_rect(@snap)
    back.rrect(place.left + 8, place.top + 8, place.width - 16, place.height - 16, 12, 0x30FFFFFF)
    back.rrect_line(place.left + 8, place.top + 8, place.width - 16, place.height - 16, 12, 0x80FFFFFF)
  end

  # ---- desktop icons ----
  def draw_icons(back)
    names = RubyOS.desktop_names
    index = icon_page * icons_per_page
    last = [index + icons_per_page, names.size].min
    while index < last
      tile = icon_tile(index)
      unless hidden?(tile, 0)
        app = RubyOS.sample(names[index])
        back.rrect(tile.left, tile.top, tile.width, tile.height, 10, 0x30FFFFFF) if index == @hot_icon
        WM.draw_icon(back, tile.left + 20, tile.top + 6, ICON, app.icon_color, app.icon_glyph)
        back.text_center(tile.left, tile.top + ICON + 10, tile.width, 18, names[index], 0xFFFFFFFF, Gfx::SMALL)
      end
      index += 1
    end
    draw_icon_pager(back)
  end

  def draw_icon_pager(back)
    return unless icon_pager_visible?

    rect = icon_pager_rect
    return if hidden?(rect, 0)

    prev = icon_pager_prev_rect
    nxt = icon_pager_next_rect
    back.rrect(rect.left, rect.top, rect.width, rect.height, 9, 0xCC18192A)
    back.rrect_line(rect.left, rect.top, rect.width, rect.height, 9, 0x40FFFFFF)
    back.text_center(prev.left, prev.top, prev.width, prev.height, '<', Theme::TEXT, Gfx::UI)
    back.text_center(prev.right, rect.top, nxt.left - prev.right, rect.height,
                     "#{icon_page + 1}/#{icon_page_count}", Theme::TEXT, Gfx::SMALL)
    back.text_center(nxt.left, nxt.top, nxt.width, nxt.height, '>', Theme::TEXT, Gfx::UI)
  end

  # an app's icon: a rounded square in its color with its glyph
  def self.draw_icon(c, x, y, size, color, glyph)
    radius = size / 4
    c.shadow(x, y + 2, size, size, radius, 8, 70)
    c.rrect(x, y, size, size, radius, color)
    draw_icon_shine(c, x, y, size, radius)
    font = size >= 44 ? Gfx::TITLE : Gfx::BOLD
    c.text_center(x, y, size, size, glyph, 0xFFFFFFFF, font)
  end

  # a highlight that fades out over the upper half of the icon; its first
  # rows are shorter, so that it stays inside the round corners
  def self.draw_icon_shine(c, x, y, size, radius)
    rows = size / 2
    rows.times do |index|
      row = index + 1
      inset = 2
      if row < radius
        up = radius - row
        inset += radius - Math.sqrt((radius * radius) - (up * up)).to_i
      end
      shine = Gfx.alpha(0xFFFFFF, 0x30 - (index * 0x30 / rows))
      c.fill(x + inset, y + row, size - (2 * inset), 1, shine)
    end
  end

  # ---- the taskbar ----

  # the taskbar without anything on it: frosted glass, tinted, made once
  def make_bar_glass
    glass = Canvas.new(@w, TASKBAR_H)
    glass.blit(@frost.glass(0, bar_top, @w, TASKBAR_H), 0, 0, sx: 0, sy: bar_top, w: @w, h: TASKBAR_H)
    glass.fill(0, 0, @w, TASKBAR_H, 0x9010111A)
    glass.fill(0, 0, @w, 1, 0x30FFFFFF)
    glass
  end

  def draw_taskbar(back)
    top = bar_top
    back.draw(@bar_glass, 0, top)
    draw_start_button(back, top)
    slot = button_slot
    @buttons.each_with_index do |win, index|
      draw_taskbar_button(back, win, BUTTONS_LEFT + (index * slot), top, slot - BUTTON_GAP)
    end
    draw_settings_button(back, top)
    draw_clock(back, top) if @clip.right > clock_left
  end

  def draw_settings_button(back, top)
    rect = settings_button_rect
    return if hidden?(rect, 0)

    back.rrect(rect.left + 2, top + 6, rect.width - 4, 36, 8, @hot_settings ? 0x40FFFFFF : 0x18FFFFFF)
    app = RubyOS.sample('Settings')
    WM.draw_icon(back, rect.left + ((rect.width - SETTINGS_ICON) / 2), top + 12, SETTINGS_ICON,
                 app.icon_color, app.icon_glyph)
  end

  # a small ruby
  def draw_start_button(back, top)
    return if @clip.left >= START_W

    back.rrect(8, top + 6, 40, 36, 8, @menu_open ? 0x50FFFFFF : 0x20FFFFFF)
    back.tri(18, top + 18, 38, top + 18, 28, top + 34, Theme.accent)
    back.tri(21, top + 12, 35, top + 12, 38, top + 18, Theme.accent_light)
    back.tri(21, top + 12, 18, top + 18, 38, top + 18, Theme.accent_light)
  end

  def draw_taskbar_button(back, win, left, top, width)
    return if left >= @clip.right || left + width <= @clip.left

    active = win == @focus && !win.minimized
    back.rrect(left, top + 6, width, 36, 8, active ? 0x40FFFFFF : 0x18FFFFFF)
    WM.draw_icon(back, left + 8, top + 12, 24, win.app.icon_color, win.app.icon_glyph)
    if width >= 72 # room for some of the title
      clip_to(back, left + 40, top, width - 48, TASKBAR_H)
      back.text(left + 40, top + 16, win.shown_title, win.minimized ? Theme::DIM : Theme::TEXT, Gfx::UI)
      unclip(back)
    end
    back.fill(left + (width / 2) - 10, top + 40, 20, 2, Theme.accent) if active
  end

  def draw_clock(back, top)
    time = clock_time_text
    date = Clock.date_label
    time_h = Gfx.font(Gfx::CLOCK_TIME).line_height
    date_h = Gfx.font(Gfx::CLOCK_DATE).line_height
    gap = [(TASKBAR_H - time_h - date_h) / 2, 2].max
    left = clock_right - clock_text_width
    back.text(left, top + gap, time, Theme::TEXT, Gfx::CLOCK_TIME)
    back.text(left, top + gap + time_h, date, Theme::DIM, Gfx::CLOCK_DATE)
    back.fill(@w - SHOW_DESKTOP_W, top + 8, 1, TASKBAR_H - 16, 0x40FFFFFF) # the "show desktop" strip
  end

  # ---- the start menu ----
  def draw_menu(back)
    menu = menu_rect
    return if hidden?(menu, 24)

    draw_glass_panel(back, menu, 14, 0xC818192A, 140)
    back.text(menu.left + 20, menu.top + 18, 'RubyOS', Theme::TEXT, Gfx::TITLE)
    back.text(menu.left + 130, menu.top + 26, 'everything here is Ruby', Theme::DIM, Gfx::SMALL)
    index = menu_first_index
    last = menu_last_index
    while index < last
      draw_menu_app(back, RubyOS.app_names[index], index)
      index += 1
    end
    restart = menu_restart_rect
    back.fill(menu.left + 16, restart.top - 8, menu.width - 32, 1, 0x30FFFFFF)
    if @menu_hot == RubyOS.app_names.size
      back.rrect(restart.left, restart.top, restart.width, restart.height, 8, 0x30FFFFFF)
    end
    back.text(restart.left + 14, restart.top + 9, 'Restart', Theme::DIM, Gfx::UI)
    draw_menu_pager(back)
  end

  def draw_menu_pager(back)
    return unless menu_pager_visible?

    rect = menu_pager_rect
    prev = menu_pager_prev_rect
    nxt = menu_pager_next_rect
    back.rrect(rect.left, rect.top, rect.width, rect.height, 8, 0x20FFFFFF)
    back.text_center(prev.left, prev.top, prev.width, prev.height, '<', Theme::TEXT, Gfx::UI)
    back.text_center(prev.right, rect.top, nxt.left - prev.right, rect.height,
                     "#{menu_page + 1}/#{menu_page_count}", Theme::TEXT, Gfx::SMALL)
    back.text_center(nxt.left, nxt.top, nxt.width, nxt.height, '>', Theme::TEXT, Gfx::UI)
  end

  def draw_menu_app(back, name, index)
    item = menu_item_rect(index)
    return if hidden?(item, 0)

    back.rrect(item.left, item.top, item.width, item.height, 8, 0x30FFFFFF) if index == @menu_hot
    app = RubyOS.sample(name)
    WM.draw_icon(back, item.left + 10, item.top + 6, 28, app.icon_color, app.icon_glyph)
    back.text(item.left + 50, item.top + 11, name, Theme::TEXT, Gfx::UI)
  end

  # a rounded panel of tinted frosted glass with a shadow: menus, toasts, the switcher
  def draw_glass_panel(back, rect, radius, tint, shadow_alpha)
    back.shadow(rect.left, rect.top, rect.width, rect.height, radius, 24, shadow_alpha)
    back.copy_area_round(@frost.glass(rect.left, rect.top, rect.width, rect.height),
                         rect.left, rect.top, rect.width, rect.height, radius)
    back.rrect(rect.left, rect.top, rect.width, rect.height, radius, tint)
    back.rrect_line(rect.left, rect.top, rect.width, rect.height, radius, 0x40FFFFFF)
  end

  # ---- toasts ----
  def draw_toasts(back)
    @toasts.each_with_index do |text, index|
      toast = toast_rect(index)
      next if hidden?(toast, 18)

      draw_glass_panel(back, toast, 10, 0xD8202232, 110)
      back.fill(toast.left, toast.top + 10, 3, 20, Theme.accent)
      back.text(toast.left + 20, toast.top + 12, text, Theme::TEXT, Gfx::UI)
    end
  end

  # ---- the window switcher ----
  def draw_switcher(back)
    around = switcher_rect
    return if hidden?(around, 0)

    panel = Rect.new(around.left + 24, around.top + 24, around.right - 24, around.bottom - 24)
    draw_glass_panel(back, panel, 14, 0xC818192A, 140)
    @switcher.each_with_index do |win, index|
      draw_switcher_tile(back, win, panel.left + 12 + (index * SWITCHER_TILE), panel.top + 10, index == @switch_index)
    end
  end

  def draw_switcher_tile(back, win, left, top, chosen)
    width = SWITCHER_TILE
    back.rrect(left + 2, top, width - 4, SWITCHER_H - 20, 10, 0x38FFFFFF) if chosen
    WM.draw_icon(back, left + ((width - 48) / 2), top + 10, 48, win.app.icon_color, win.app.icon_glyph)
    clip_to(back, left + 6, top, width - 12, SWITCHER_H)
    back.text_center(left, top + 66, width, 18, win.shown_title, chosen ? Theme::TEXT : Theme::DIM, Gfx::SMALL)
    unclip(back)
  end
end
