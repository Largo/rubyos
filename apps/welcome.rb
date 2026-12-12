# Welcome: what RubyOS is, in two paragraphs, and the way into the tour
# (apps/tour.rb). It opens by itself when the system starts, until the
# visitor took the tour or said not to show it again; Preferences keeps that.
class Welcome < App
  MARGIN = 24
  BANNER_H = 108
  LINE_H = 21
  BUTTON_H = 34
  BUTTON_GAP = 12
  BUTTON_SHARES = [4, 3, 5].freeze # of the width: the third label is the longest
  TOUR = 0
  LATER = 1
  STARTUP = 2
  ABOUT = 'Everything here is Ruby: the kernel, the drivers, the window manager and every app. Spinel ' \
          'compiled it ahead of time, and Fluxpinel, an interpreter in the same image, runs the Ruby you type.'.freeze
  OFFER = 'The tour takes about a minute. It opens a few apps, types a little Ruby and plays a tune. ' \
          'Any key or click of yours ends it.'.freeze
  HINT = '← → choose, Enter presses   •   Esc closes   •   later: the start menu has Welcome'.freeze

  def title = 'Welcome'
  def icon_glyph = '★'
  def icon_color = 0xFFE0144A
  def initial_size = [560, 372]

  def initialize
    super
    @chosen = TOUR # the button that has the keyboard
    @hot = -1      # the button under the pointer
    @pressed = -1
  end

  # for the system's start: shows the window unless the visitor has had it
  def self.greet
    return unless Preferences.welcome

    greeting = Welcome.new
    RubyOS.wm.open(greeting)
    @greeting = greeting
  end

  # From the window manager, before it opens a window: the Welcome that came
  # by itself closes, so it is not in the way of what the visitor asked for.
  # It comes again at the next start. One opened from the start menu stays.
  def self.step_aside
    greeting = @greeting
    return unless greeting

    @greeting = nil
    wm = RubyOS.wm
    wm.close(greeting.window) if wm.windows.include?(greeting.window)
  end

  def labels = ['Take the tour', 'Not now', Preferences.welcome ? 'Don’t show again' : 'Show at startup']

  # ---- what the buttons do ----

  def activate(button)
    case button
    when TOUR then take_tour
    when LATER then wm.close(window)
    else toggle_startup
    end
  end

  # the visitor has seen the offer: it does not come back by itself
  def take_tour
    remember(false)
    wm.close(window)
    Tour.start
  end

  def toggle_startup
    if Preferences.welcome
      remember(false)
      wm.notify('Welcome stays in the start menu')
      wm.close(window)
    else
      remember(true)
      wm.notify('Welcome opens at startup again')
      invalidate
    end
  end

  def remember(shown)
    return if Preferences.welcome == shown

    Preferences.welcome = shown
    Preferences.save
  end

  # ---- the keyboard and the mouse ----

  def key(event)
    case event.name
    when 'enter', 'space' then activate(@chosen)
    when 'esc' then wm.close(window)
    when 'right', 'tab', 'down' then choose((@chosen + 1) % 3)
    when 'left', 'up' then choose((@chosen + 2) % 3)
    when 't' then activate(TOUR)
    end
  end

  def choose(button)
    @chosen = button
    invalidate
  end

  def mouse(event)
    button = button_at(event.x, event.y)
    case event.kind
    when 'move', 'leave', 'drag' then hover(button)
    when 'down'
      @pressed = button
      choose(button) if button >= 0
    when 'up'
      pressed = @pressed
      @pressed = -1
      activate(button) if button >= 0 && button == pressed
    end
  end

  def hover(button)
    return if button == @hot

    @hot = button
    invalidate
  end

  # ---- the layout ----

  def buttons_top = height - MARGIN - 22 - BUTTON_H

  # [x, y, w, h] of a button: they share the width
  def button_rect(button)
    room = width - (2 * MARGIN) - (2 * BUTTON_GAP)
    left = MARGIN
    button.times { |before| left += (room * BUTTON_SHARES[before] / 12) + BUTTON_GAP }
    [left, buttons_top, room * BUTTON_SHARES[button] / 12, BUTTON_H]
  end

  def button_at(x, y)
    3.times { |button| return button if UI.inside?(button_rect(button), x, y) }
    -1
  end

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    draw_banner(canvas)
    canvas.clip(0, BANNER_H, width, [buttons_top - BANNER_H - 8, 0].max)
    bottom = draw_paragraph(canvas, BANNER_H + 18, ABOUT, Theme::TEXT)
    draw_paragraph(canvas, bottom + 12, OFFER, Theme::DIM)
    canvas.noclip
    draw_buttons(canvas)
    UI.text_fit(canvas, MARGIN, height - MARGIN - 10, HINT, width - (2 * MARGIN), Theme::FAINT, Gfx::SMALL)
  end

  def draw_banner(canvas)
    canvas.grad(0, 0, width, BANNER_H, Gfx.mix(Theme.accent, 0xFF14151C, 0.72), 0xFF14151C)
    canvas.fill(0, BANNER_H - 1, width, 1, Theme::BORDER)
    Wallpaper.ruby(canvas, MARGIN + 40, 52, 36)
    left = MARGIN + 100
    canvas.clip(left, 0, width - left - 8, BANNER_H)
    canvas.text(left, 26, 'Welcome to RubyOS', Theme::TEXT, Gfx::TITLE)
    canvas.text(left, 62, 'an operating system written in Ruby, compiled by Spinel', Theme::DIM, Gfx::SMALL)
    canvas.noclip
  end

  # answers the y below its last line
  def draw_paragraph(canvas, top, text, color)
    lines = UI.wrap_to(canvas, text, width - (2 * MARGIN), Gfx::UI)
    lines.each_with_index { |line, index| canvas.text(MARGIN, top + (index * LINE_H), line, color, Gfx::UI) }
    top + (lines.size * LINE_H)
  end

  def draw_buttons(canvas)
    names = labels
    3.times do |button|
      x, y, w, h = button_rect(button)
      canvas.clip(x - 3, y - 3, w + 6, h + 6)
      canvas.button(x, y, w, h, names[button], hot: button == @hot, primary: button == TOUR)
      UI.focus_ring(canvas, x, y, w, h, 7) if button == @chosen
      canvas.noclip
    end
  end
end
