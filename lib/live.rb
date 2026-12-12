# Live apps: a file with `class Scribble < App`, or a sketch with
# `def draw(canvas, time)`, becomes a window of the compiled desktop while
# the system runs. The interpreter (Fluxpinel) holds the app's object; the
# compiled LiveApp owns the window and passes every event on to it with
# Fluxpinel.call. docs/APPS.md, "Live apps", says what a live app can use.

# The interpreter's side of the bridge, as Ruby source for Fluxpinel.
module LivePrelude
  # A script cannot subclass a compiled class, so the file is evaluated
  # inside `module Live`, where App is this class: lib/app.rb again, with
  # the window on the compiled side (test/live_prelude_check.rb compares).
  # The live_ methods are what LiveApp calls: they answer '' or, when the
  # app raised, the line and the error (Live.report).
  SOURCE = <<~'RUBY'.freeze
    module Live
      def self.forget(name)
        remove_const(name) if const_defined?(name, false)
      end

      def self.start(name)
        @started = const_get(name).new
        ''
      rescue StandardError, ScriptError => e
        report(e)
      end

      def self.started = @started

      def self.report(error)
        place = (error.backtrace || []).find { |frame| frame.start_with?('(eval):') }
        "#{place ? place.split(':')[1].to_i : 0}\n#{error.class}: #{error.message}"
      end

      class App
        include Live # the methods a file defines outside its classes

        def title = 'App'
        def icon_glyph = '?'
        def icon_color = Theme::ACCENT2
        def initial_size = [640, 420]
        def draw(_canvas); end
        def key(_event); end
        def mouse(_event); end
        def tick; end
        def resized(_width, _height); end
        def closed; end
        def write(_text); end
        def open_file(_name); end
        def retitle; end
        def invalidate = @live_host&.invalidate
        def window = @live_host&.window
        def wm = RubyOS.wm
        def width = @live_host ? @live_host.width : initial_size[0]
        def height = @live_host ? @live_host.height : initial_size[1]

        def live_guard
          yield
          ''
        rescue StandardError, ScriptError => e
          Live.report(e)
        end

        def live_draw(canvas) = live_guard { draw(canvas) }
        def live_key(event) = live_guard { key(event) }
        def live_mouse(event) = live_guard { mouse(event) }
        def live_tick = live_guard { tick }
        def live_resized(width, height) = live_guard { resized(width, height) }
        def live_closed = live_guard { closed }
        def live_open_file(name) = live_guard { open_file(name) }

        # Takes the compiled LiveApp that has the window, and answers
        # "title\nglyph\ncolor\nwidth height", then what the app's own methods raised.
        def live_identity(host)
          @live_host = host
          size = initial_size
          "#{title}\n#{icon_glyph}\n#{icon_color.to_i}\n#{size[0].to_i} #{size[1].to_i}"
        rescue StandardError, ScriptError => e
          "Live app\n?\n0\n640 420\n#{Live.report(e)}"
        end

        def live_title
          title.to_s
        rescue StandardError, ScriptError
          'Live app'
        end
      end

      # A sketch file is the body of a subclass of this: its draw(canvas, time)
      # runs for every frame, time in seconds since the window opened.
      class SketchBase < App
        attr_reader :mouse_x, :mouse_y, :mouse_down

        def title = 'Sketch'
        def icon_glyph = '★'
        def initial_size = [480, 360]
        def draw(_canvas, _time = 0.0); end

        def mouse(event)
          @mouse_x = event.x
          @mouse_y = event.y
          @mouse_down = true if event.kind == 'down'
          @mouse_down = false if event.kind == 'up'
        end

        def live_frame(canvas, time) = live_guard { draw(canvas, time) }
      end
    end
  RUBY

  # The interpreter sees the kernel's classes and their methods, but not
  # its constants: these are told to it by name.
  THEME = { 'WINDOW' => Theme::WINDOW, 'PANEL' => Theme::PANEL, 'FIELD' => Theme::FIELD,
            'BORDER' => Theme::BORDER, 'TEXT' => Theme::TEXT, 'DIM' => Theme::DIM, 'FAINT' => Theme::FAINT,
            'ACCENT' => Theme::ACCENT, 'ACCENT2' => Theme::ACCENT2, 'BLUE' => Theme::BLUE,
            'GREEN' => Theme::GREEN, 'YELLOW' => Theme::YELLOW, 'ORANGE' => Theme::ORANGE,
            'SELECTION' => Theme::SELECTION, 'TITLE_ON' => Theme::TITLE_ON,
            'TITLE_OFF' => Theme::TITLE_OFF }.freeze
  FONTS = { 'UI' => Gfx::UI, 'BOLD' => Gfx::BOLD, 'MONO' => Gfx::MONO, 'SMALL' => Gfx::SMALL,
            'TITLE' => Gfx::TITLE, 'HUGE' => Gfx::HUGE }.freeze

  def self.constants(module_name, values)
    lines = values.map { |name, value| "  #{name} = #{value} unless const_defined?(:#{name}, false)" }
    "module #{module_name}\n#{lines.join("\n")}\nend\n"
  end

  def self.constants_source = constants('Theme', THEME) + constants('Gfx', FONTS)

  # tells the interpreter the constants and the Live module, once
  def self.load
    return if @loaded

    Fluxpinel.eval(constants_source)
    Fluxpinel.eval(SOURCE)
    @loaded = true
  end
end

# Finds out what a file is, and makes the LiveApp of it.
module LiveCode
  SKETCH_CLASS = 'Sketch'.freeze
  SKETCH_OPENING = "class #{SKETCH_CLASS} < SketchBase; ".freeze
  SKETCH_METHOD = 'def draw('.freeze
  CAPITALS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.freeze
  WORD_CHARACTERS = "#{CAPITALS}abcdefghijklmnopqrstuvwxyz0123456789_".freeze

  # the names of the classes the source derives from App, in its order
  def self.app_classes(source)
    names = []
    source.each_line do |line|
      words = line.split
      next unless words.size >= 4 && words[0] == 'class' && words[2] == '<' && words[3] == 'App'

      names << words[1] if constant_name?(words[1])
    end
    names
  end

  # the name goes into source for the interpreter: only a plain constant may
  def self.constant_name?(name)
    return false if name.empty? || !CAPITALS.include?(name[0])

    name.each_char { |char| return false unless WORD_CHARACTERS.include?(char) }
    true
  end

  # a draw(canvas, time) outside any class makes the file a sketch
  def self.sketch?(source)
    source.each_line { |line| return true if line.start_with?(SKETCH_METHOD) }
    false
  end

  def self.live?(source) = sketch?(source) || !app_classes(source).empty?

  # Evaluates the source and makes an object of its last App class, or of
  # the sketch. A file that does not parse, or raises while its classes are
  # defined, raises here as it would in Fluxpinel.run; an initialize that
  # raises leaves the LiveApp failed.
  def self.build(source, file_name)
    LivePrelude.load
    names = app_classes(source)
    sketch = names.empty?
    names << SKETCH_CLASS if sketch
    # the classes are made anew, so that a method deleted from the file is gone
    forgets = names.map { |name| "forget(:#{name}); " }.join
    @opening = "module Live; #{forgets}"
    @opening += SKETCH_OPENING if sketch
    Fluxpinel.run("#{@opening}#{source}\n#{sketch ? 'end; end' : 'end'}")
    problem = Fluxpinel.run("Live.start(:#{names[-1]})").to_s
    LiveApp.new(Fluxpinel.eval('Live.started'), file_name, sketch, problem)
  end

  # an error message without what build put before the first line of the file
  def self.tidy(message)
    opening = @opening.to_s
    at = opening.empty? ? nil : message.index(opening)
    at ? message[0, at] + message[at + opening.length, message.length] : message
  end
end

# The window's side of a live app: a compiled App that passes everything on
# to the interpreter's object, and shows the error when that one raises.
class LiveApp < App
  FRAME_TICKS = 3 # a sketch is drawn about 30 times a second
  TITLE_TICKS = 20 # how often the app is asked for its title
  STRIP_H = 26
  SKETCH_TITLE = 'Sketch'.freeze # SketchBase#title
  STOPPED = 'Interrupt: stopped with Ctrl+C'.freeze
  HINT = 'Fix it in Code and press F5.'.freeze

  # failure_count goes up with every failure: Code looks at it to show the newest
  attr_reader :script, :file_name, :failure, :failure_line, :failure_count
  # what the script answered for these, when it was connected
  attr_reader :title, :icon_glyph, :icon_color, :initial_size

  def initialize(script, file_name, sketch, problem)
    super()
    @script = script
    @previous = script # the version before, while the new one has not drawn yet
    @has_previous = false
    @file_name = file_name
    @sketch = sketch
    @failure = ''
    @failure_line = 0
    @failure_count = 0
    @blocked = false
    @drawn = false
    @title = 'Live app'
    @icon_glyph = '?'
    @icon_color = Theme::ACCENT2
    @initial_size = [640, 420]
    @started = Port.ticks
    @frame_at = 0
    @title_at = 0
    if problem.empty?
      connect
    else
      failed(problem)
    end
  end

  def sketch? = @sketch
  # the app raised and is not called any more
  def failed? = @blocked

  # F5 again: the window goes on with the object of the new source. Until
  # that one has drawn a frame, the old one stays at hand (fall_back).
  def adopt(fresh)
    @has_previous = @drawn && !@blocked
    @previous = @script if @has_previous
    @script = fresh.script
    @sketch = fresh.sketch?
    @file_name = fresh.file_name
    @failure = ''
    @failure_line = 0
    @blocked = false
    @drawn = false
    connect
    invalidate
  end

  # ---- the bridge ----

  # Runs a call into the script. What the script's own rescue did not catch
  # (Ctrl+C, endless recursion) fails the app here; the desktop carries on.
  def bridge
    RubyOS.sched.enter_live_call
    yield
  rescue Interrupt
    "0\n#{STOPPED}"
  rescue StandardError, ScriptError, SystemStackError, NoMemoryError, SystemExit, SignalException => e
    "0\n#{e.class}: #{e.message}"
  ensure
    RubyOS.sched.leave_live_call
  end

  # a reply of the script: '' when all went well
  def took(reply)
    failed(reply) unless reply.empty?
  end

  # reply: the line, a newline, the error
  def failed(reply)
    @failure_line = reply.to_i
    @failure = reply[(reply.index("\n") || -1) + 1, reply.length].to_s
    @failure_count += 1
    Serial.log "live app #{@file_name}: #{@failure}"
    fall_back
    invalidate
  end

  # A new version that fails before its first frame gives the window back
  # to the one before; the error stays in a strip at the bottom.
  def fall_back
    @blocked = !@has_previous || @drawn
    return if @blocked

    @script = @previous
    @has_previous = false
    @drawn = true
  end

  # gives the script its window, and asks who it is
  def connect
    lines = bridge { Fluxpinel.call(@script, 'live_identity', [self]).to_s }.split("\n")
    return failed(lines.join("\n")) if lines.size < 4

    @title = shown_title(lines[0])
    @icon_glyph = lines[1]
    @icon_color = lines[2].to_i | 0xFF000000 if lines[2].to_i != 0
    size = lines[3].split
    @initial_size = [size[0].to_i.clamp(Window::MIN_W, 1600), size[1].to_i.clamp(Window::MIN_H, 1000)]
    failed(lines[4, lines.size].join("\n")) if lines.size > 4
  end

  # ---- what the window manager calls ----

  def draw(canvas)
    unless failed?
      reply = @sketch ? draw_frame(canvas) : bridge { Fluxpinel.call(@script, 'live_draw', [canvas]).to_s }
      canvas.noclip
      @drawn = true if reply.empty?
      took(reply)
    end
    return draw_failure(canvas) if failed?

    draw_strip(canvas) unless @failure.empty?
  end

  def draw_frame(canvas)
    seconds = (Port.ticks - @started) / 100.0
    bridge { Fluxpinel.call(@script, 'live_frame', [canvas, seconds]).to_s }
  end

  def tick
    return if failed?

    now = Port.ticks
    if @sketch
      return if now - @frame_at < FRAME_TICKS

      @frame_at = now
      invalidate
    else
      took(bridge { Fluxpinel.call(@script, 'live_tick', nil).to_s })
    end
    return if failed? || now - @title_at < TITLE_TICKS

    @title_at = now
    @title = shown_title(bridge { Fluxpinel.call(@script, 'live_title', nil).to_s })
  end

  # a sketch that gives itself no title is called by its file
  def shown_title(title) = @sketch && title == SKETCH_TITLE ? "#{@file_name} — sketch" : title

  def key(event)
    took(bridge { Fluxpinel.call(@script, 'live_key', [event]).to_s }) unless failed?
  end

  def mouse(event)
    took(bridge { Fluxpinel.call(@script, 'live_mouse', [event]).to_s }) unless failed?
  end

  def resized(width, height)
    took(bridge { Fluxpinel.call(@script, 'live_resized', [width, height]).to_s }) unless failed?
    invalidate
  end

  def closed
    took(bridge { Fluxpinel.call(@script, 'live_closed', nil).to_s }) unless failed?
  end

  def open_file(name)
    took(bridge { Fluxpinel.call(@script, 'live_open_file', [name]).to_s }) unless failed?
  end

  # ---- the error, drawn by the kernel ----

  def failure_place = @failure_line > 0 ? "#{@file_name}, line #{@failure_line}" : @file_name

  def draw_failure(canvas)
    canvas.clear(Theme::WINDOW)
    canvas.fill(0, 0, 4, height, Theme::YELLOW)
    UI.text_fit(canvas, 20, 16, failure_place, width - 36, Theme::YELLOW, Gfx::BOLD)
    y = 44
    UI.wrap(@failure, [(width - 36) / UI.mono_w, 10].max).each do |line|
      canvas.text(20, y, line, Theme::TEXT, Gfx::MONO) if y < height - 44
      y += 18
    end
    canvas.text(20, height - 30, HINT, Theme::DIM, Gfx::SMALL)
  end

  # over a version that still runs: why the newer one is not shown
  def draw_strip(canvas)
    top = height - STRIP_H
    canvas.fill(0, top, width, STRIP_H, 0xF0202232)
    canvas.fill(0, top, 4, STRIP_H, Theme::YELLOW)
    text = @failure_line > 0 ? "line #{@failure_line}: #{@failure}" : @failure
    UI.text_fit(canvas, 14, top + 6, text.split("\n")[0].to_s, width - 24, Theme::TEXT, Gfx::SMALL)
  end
end
