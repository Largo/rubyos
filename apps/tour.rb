# The tour: RubyOS shows itself. It runs as a task of the scheduler and does
# what a visitor would do: it opens apps, types, presses keys, and says in the
# caption (lib/wm_caption.rb) what is on the screen. What it does is the
# script in apps/tour_script.rb; this file is what the script is written with.
#
# It never holds on to the visitor: the window manager tells Tour about every
# key and every click of theirs, and the first one ends the tour. The tour's
# own keys go straight to the apps, so they are not taken for the visitor's.
class Tour
  SECOND = 100 # timer ticks
  TYPE_TICKS = 4 # between two typed characters
  GRACE_TICKS = 50 # a second click on the button that started the tour does not end it
  HINT = 'any key or click ends the tour'.freeze
  ENDED = 'The tour has ended. Welcome, in the start menu, starts it again.'.freeze

  # ---- for the rest of the system ----

  def self.start
    stop
    tour = Tour.new
    @current = tour
    Serial.log 'tour: started'
    RubyOS.sched.spawn('tour') { tour.play }
  end

  def self.running? = @current ? @current.running? : false

  def self.stop
    @current&.stop
  end

  # From the window manager, for each key the visitor presses: it ends a
  # running tour. True when the key was used up by that (Esc); every other
  # key goes on to the app in front, which is the visitor's from now on.
  def self.visitor_key?(event)
    return false unless visitor_took_over?

    event.name == 'esc'
  end

  # From the window manager, for each press of a mouse button.
  # True when a tour was running, and so has ended.
  def self.visitor_took_over?
    # a tour whose task was ended (System Monitor) still has its caption up
    RubyOS.wm.hide_caption unless running?
    return false unless running? && @current.past_grace?

    stop
    Serial.log 'tour: ended by the visitor'
    RubyOS.wm.notify(ENDED)
    true
  end

  # ---- one tour ----

  def initialize
    @stopped = false
    @finished = false
    @started = Port.ticks
  end

  def running? = !@stopped && !@finished
  def past_grace? = Port.ticks - @started > GRACE_TICKS

  def stop
    @stopped = true
    RubyOS.wm.hide_caption
  end

  # the task's body
  def play
    TourScript.play(self)
    Serial.log(@stopped ? 'tour: stopped' : 'tour: finished')
    RubyOS.wm.hide_caption unless @stopped
    @finished = true
  end

  # ---- what a script is written with; after the tour ended they do nothing ----

  # the caption: a heading and a sentence or two
  def say(heading, text)
    return unless running?

    Serial.log "tour: #{heading}"
    RubyOS.wm.show_caption(heading, text, HINT)
  end

  def wait(seconds) = rest(seconds * SECOND)

  # lets the other tasks run for this many timer ticks, and at least once
  def rest(ticks)
    till = Port.ticks + ticks
    Fiber.yield
    Fiber.yield while running? && Port.ticks < till
  end

  # puts every open window away, into the taskbar
  def clear_desktop
    return unless running?

    RubyOS.wm.windows.dup.each { |win| RubyOS.wm.minimize(win) unless win.minimized }
  end

  # opens a window for the app: its top left corner at (x, y), its client area w by h
  def show(app, x, y, w, h)
    return unless running?

    wm = RubyOS.wm
    win = wm.open(app)
    wm.damage_window(win)
    win.x = x
    win.y = y
    win.resize(w, h)
    wm.damage_window(win)
    rest(SECOND / 2)
  end

  # types the text into the app, a character at a time; "\n" is Enter
  def type(app, text)
    index = 0
    while index < text.length && on_stage?(app)
      app.key(Tour.key_for(text[index]))
      index += 1
      rest(TYPE_TICKS)
    end
  end

  # presses a key that types nothing: 'f5', 'space', 'enter'
  def press(app, name)
    app.key(KeyEvent.new(name, '', false, false, false)) if on_stage?(app)
  end

  def close(app)
    RubyOS.wm.close(app.window) if on_stage?(app)
  end

  # the tour still runs and the app still has its window
  def on_stage?(app) = running? && RubyOS.wm.windows.include?(app.window)

  def self.key_for(char)
    case char
    when "\n" then KeyEvent.new('enter', "\n", false, false, false)
    when ' ' then KeyEvent.new('space', ' ', false, false, false)
    else KeyEvent.new(char.downcase, char, false, false, false)
    end
  end
end
