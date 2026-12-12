# Settings: the wallpaper, the accent color and the clock. Every change
# applies at once and is saved by Preferences (lib/preferences.rb).
class Settings < App
  MARGIN = 20
  THUMB_W = 104
  THUMB_H = 58
  THUMB_GAP = 10
  WALLPAPERS_TOP = 52
  ACCENTS_TOP = 204
  SWATCH = 30
  SWATCH_GAP = 16
  CLOCK_TOP = 290
  ROW_H = 44
  CONTROL_H = 30
  CONTROL_X = 200 # where the controls of the clock rows start
  FOOTER_H = 62

  # what a click can hit: wallpapers and accents count on from their base
  NOTHING = -1
  WALLPAPER = 0
  ACCENT = 10
  FORMAT_24 = 20
  FORMAT_12 = 21
  SECONDS = 22
  ZONE_EARLIER = 23
  ZONE_LATER = 24
  ABOUT = 25

  def title = 'Settings'
  def icon_glyph = '⚙'
  def icon_color = 0xFF64748B
  def initial_size = [600, 520]

  def initialize
    super
    @thumbnails = []
    @hot = NOTHING
    @pressed = NOTHING
    @shown_percent = -1
    @shown_time = ''
    @redraw_all = true
  end

  # ---- changing things ----

  def activate(control)
    if control >= ACCENT && control < ACCENT + Preferences::ACCENT_COLORS.size
      Preferences.accent = control - ACCENT
    elsif control >= WALLPAPER && control < WALLPAPER + Wallpapers::NAMES.size
      Wallpapers.choose(Wallpapers::NAMES[control - WALLPAPER])
    else
      activate_clock(control)
    end
    Preferences.save
    changed
  end

  def activate_clock(control)
    case control
    when FORMAT_24 then Clock.twelve_hour = false
    when FORMAT_12 then Clock.twelve_hour = true
    when SECONDS then Clock.show_seconds = !Clock.show_seconds
    when ZONE_EARLIER then Clock.offset = Clock.offset - Preferences::OFFSET_STEP
    when ZONE_LATER then Clock.offset = Clock.offset + Preferences::OFFSET_STEP
    when ABOUT then RubyOS.launch('About')
    end
  end

  def changed
    @redraw_all = true
    invalidate
  end

  # ---- events ----

  def mouse(event)
    case event.kind
    when 'move' then hover(control_at(event.x, event.y))
    when 'down'
      @pressed = control_at(event.x, event.y)
      changed
    when 'up' then release(control_at(event.x, event.y))
    end
  end

  def hover(control)
    return if control == @hot

    @hot = control
    changed
  end

  def release(control)
    pressed = @pressed
    @pressed = NOTHING
    if pressed != NOTHING && pressed == control
      activate(control)
    else
      changed
    end
  end

  # 1 to 5 choose a wallpaper, A the next accent, T the time format, S the seconds, - and + the time zone
  def key(event)
    char = event.char.downcase
    if char.between?('1', '9') && char.to_i <= Wallpapers::NAMES.size
      activate(WALLPAPER + char.to_i - 1)
    else
      shortcut(char)
    end
  end

  def shortcut(char)
    case char
    when 'a' then activate(ACCENT + ((Preferences.accent + 1) % Preferences::ACCENT_COLORS.size))
    when 't' then activate(Clock.twelve_hour ? FORMAT_24 : FORMAT_12)
    when 's' then activate(SECONDS)
    when '-' then activate(ZONE_EARLIER)
    when '+', '=' then activate(ZONE_LATER)
    end
  end

  # One thumbnail per frame until all are there; then only the progress of
  # the painting and the time need a look.
  def tick
    if @thumbnails.size < Wallpapers::NAMES.size
      @thumbnails << Wallpapers.thumbnail(Wallpapers::NAMES[@thumbnails.size], THUMB_W, THUMB_H)
      changed
    end
    invalidate if Wallpapers.percent != @shown_percent || time_line != @shown_time
  end

  def resized(_width, _height) = changed

  # ---- geometry: [x, y, w, h] of each control ----

  def thumbnail_rect(index) = [MARGIN + (index * (THUMB_W + THUMB_GAP)), WALLPAPERS_TOP, THUMB_W, THUMB_H]
  def swatch_rect(index) = [MARGIN + (index * (SWATCH + SWATCH_GAP)), ACCENTS_TOP, SWATCH, SWATCH]
  def clock_row_y(row) = CLOCK_TOP + 34 + (row * ROW_H)

  def control_rect(control)
    case control
    when FORMAT_24 then [CONTROL_X, clock_row_y(0), 90, CONTROL_H]
    when FORMAT_12 then [CONTROL_X + 90, clock_row_y(0), 90, CONTROL_H]
    when SECONDS then [CONTROL_X, clock_row_y(1) + 2, 52, CONTROL_H - 4]
    when ZONE_EARLIER then [CONTROL_X, clock_row_y(2), 36, CONTROL_H]
    when ZONE_LATER then [CONTROL_X + 144, clock_row_y(2), 36, CONTROL_H]
    when ABOUT then [width - MARGIN - 140, height - FOOTER_H + 16, 140, CONTROL_H]
    else
      control >= ACCENT ? swatch_rect(control - ACCENT) : thumbnail_rect(control - WALLPAPER)
    end
  end

  def controls
    list = [FORMAT_24, FORMAT_12, SECONDS, ZONE_EARLIER, ZONE_LATER, ABOUT]
    Wallpapers::NAMES.size.times { |index| list << (WALLPAPER + index) }
    Preferences::ACCENT_COLORS.size.times { |index| list << (ACCENT + index) }
    list
  end

  def control_at(x, y)
    controls.each do |control|
      left, top, w, h = control_rect(control)
      return control if x >= left && y >= top && x < left + w && y < top + h
    end
    NOTHING
  end

  # ---- drawing ----

  def draw(canvas)
    if @redraw_all
      @redraw_all = false
      canvas.clear(Theme::WINDOW)
      draw_wallpapers(canvas)
      draw_accents(canvas)
      draw_clock(canvas)
      draw_footer(canvas)
    end
    draw_progress(canvas)
    draw_time(canvas)
  end

  def heading(canvas, y, text)
    canvas.text(MARGIN, y, text, Theme::TEXT, Gfx::BOLD)
  end

  def draw_wallpapers(canvas)
    heading(canvas, WALLPAPERS_TOP - 30, 'Wallpaper')
    Wallpapers::NAMES.each_with_index do |name, index|
      x, y, w, h = thumbnail_rect(index)
      chosen = name == Wallpapers.current
      canvas.rrect(x - 3, y - 3, w + 6, h + 6, 8, Theme.accent) if chosen
      canvas.rrect(x - 3, y - 3, w + 6, h + 6, 8, 0x50FFFFFF) if !chosen && index == @hot - WALLPAPER
      draw_thumbnail(canvas, index, x, y)
      canvas.text_center(x - 4, y + h + 8, w + 8, 16, name, chosen ? Theme::TEXT : Theme::DIM, Gfx::SMALL)
    end
  end

  def draw_thumbnail(canvas, index, x, y)
    if index < @thumbnails.size
      canvas.draw(@thumbnails[index], x, y)
    else
      canvas.fill(x, y, THUMB_W, THUMB_H, Theme::PANEL)
      canvas.text_center(x, y, THUMB_W, THUMB_H, '…', Theme::FAINT, Gfx::TITLE)
    end
  end

  # the bar under the thumbnails while a wallpaper is being painted
  def draw_progress(canvas)
    percent = Wallpapers.percent
    @shown_percent = percent
    y = WALLPAPERS_TOP + THUMB_H + 40
    bar_w = width - (2 * MARGIN)
    canvas.fill(MARGIN, y, bar_w, 24, Theme::WINDOW)
    return if percent < 0

    canvas.text(MARGIN, y, "Painting #{Wallpapers.current}… #{percent}%", Theme::DIM, Gfx::SMALL)
    canvas.rrect(MARGIN, y + 18, bar_w, 4, 2, Theme::BORDER)
    canvas.rrect(MARGIN, y + 18, [bar_w * percent / 100, 4].max, 4, 2, Theme.accent)
  end

  def draw_accents(canvas)
    heading(canvas, ACCENTS_TOP - 30, 'Accent color')
    Preferences::ACCENT_COLORS.each_with_index do |color, index|
      x, y, size, = swatch_rect(index)
      centre_x = x + (size / 2)
      centre_y = y + (size / 2)
      canvas.circle(centre_x, centre_y, (size / 2) + 4, 0x40FFFFFF) if index == @hot - ACCENT
      canvas.circle(centre_x, centre_y, (size / 2) + 4, Theme::TEXT) if index == Preferences.accent
      canvas.circle(centre_x, centre_y, (size / 2) + 2, Theme::WINDOW)
      canvas.circle(centre_x, centre_y, size / 2, color)
    end
    name = Preferences::ACCENT_NAMES[Preferences.accent]
    canvas.text(MARGIN + (Preferences::ACCENT_COLORS.size * (SWATCH + SWATCH_GAP)) + 8, ACCENTS_TOP + 7, name, Theme::DIM)
  end

  def draw_clock(canvas)
    canvas.fill(MARGIN, CLOCK_TOP - 18, width - (2 * MARGIN), 1, Theme::BORDER)
    heading(canvas, CLOCK_TOP, 'Clock')
    ['Time format', 'Show seconds', 'Time zone'].each_with_index do |label, row|
      canvas.text(MARGIN, clock_row_y(row) + 7, label, Theme::DIM)
    end
    draw_segment(canvas, FORMAT_24, '24-hour', !Clock.twelve_hour)
    draw_segment(canvas, FORMAT_12, '12-hour', Clock.twelve_hour)
    draw_switch(canvas, SECONDS, Clock.show_seconds)
    draw_zone(canvas)
  end

  # one half of the 24-hour / 12-hour choice
  def draw_segment(canvas, control, label, chosen)
    x, y, w, h = control_rect(control)
    color = chosen ? Theme.accent : Theme::PANEL
    color = Gfx.mix(color, 0xFFFFFFFF, 0.1) if control == @hot
    canvas.rrect(x + 1, y, w - 2, h, 7, color)
    canvas.text_center(x, y, w, h, label, chosen ? 0xFFFFFFFF : Theme::DIM)
  end

  def draw_switch(canvas, control, enabled)
    x, y, w, h = control_rect(control)
    track = enabled ? Theme.accent : Theme::BORDER
    canvas.rrect(x, y, w, h, h / 2, control == @hot ? Gfx.mix(track, 0xFFFFFFFF, 0.1) : track)
    knob_x = enabled ? x + w - (h / 2) : x + (h / 2)
    canvas.circle(knob_x, y + (h / 2), (h / 2) - 3, 0xFFFFFFFF)
  end

  def draw_zone(canvas)
    [ZONE_EARLIER, ZONE_LATER].each do |control|
      x, y, w, h = control_rect(control)
      canvas.button(x, y, w, h, control == ZONE_EARLIER ? '–' : '+', hot: control == @hot)
    end
    x, y, = control_rect(ZONE_EARLIER)
    canvas.text_center(x + 36, y, 108, CONTROL_H, Clock.zone_name, Theme::TEXT, Gfx::BOLD)
  end

  def time_line = "#{Clock.label}   #{Clock.date_label}"

  # the time as the taskbar shows it now, next to the time zone
  def draw_time(canvas)
    @shown_time = time_line
    x = CONTROL_X + 200
    y = clock_row_y(2)
    canvas.fill(x, y, width - x, CONTROL_H, Theme::WINDOW)
    canvas.text(x, y + 7, @shown_time, Theme::DIM)
  end

  def draw_footer(canvas)
    top = height - FOOTER_H
    canvas.fill(0, top, width, FOOTER_H, Theme::PANEL)
    canvas.fill(0, top, width, 1, Theme::BORDER)
    canvas.text(MARGIN, top + 14, "Kept in the file “#{Preferences::FILE}”.", Theme::DIM, Gfx::SMALL)
    canvas.text(MARGIN, top + 32, 'Keys: 1–5 wallpaper, A accent, T format, S seconds, – + zone', Theme::FAINT, Gfx::SMALL)
    x, y, w, h = control_rect(ABOUT)
    canvas.button(x, y, w, h, 'About RubyOS', hot: @hot == ABOUT)
  end
end
