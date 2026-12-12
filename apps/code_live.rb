# Code and live apps (lib/live.rb): F5 on a file with `class X < App` or
# `def draw(canvas, time)` opens it in a window, F5 again changes the open
# window, and a sketch follows the text a moment after the last key.

# The live window Code opened, and how much of it Code has shown already.
class LiveLink
  attr_reader :app
  attr_accessor :version, :failures_shown

  def initialize(app, version)
    @app = app
    @version = version # of the buffer, when the app was made from it
    @failures_shown = app.failure_count
  end

  def open? = RubyOS.wm.windows.include?(@app.window)
end

class Code
  LIVE_TYPING_TICKS = 40 # this long after the last key a sketch is run again

  # F5
  def run_live_buffer
    @output.clear
    @output.columns = [(width - (2 * MARGIN)) / @char_w, 20].max
    @error_line = -1
    started = Port.ticks
    shown = show_live(true)
    @status = "#{shown ? 'Opened' : 'Failed'} #{@file_name} in #{(Port.ticks - started) * 10} ms"
    changed
  end

  # Makes the app of the buffer and shows it: in the window Code opened
  # before, when that is still there, or in a new one. False when the file
  # does not load; the output pane then says why. to_cursor: whether the
  # cursor goes to the line of the error (not while the user types).
  def show_live(to_cursor)
    previous_sink = RubyOS.stdout_sink
    RubyOS.stdout_sink = self
    fresh = LiveCode.build(@buffer.text, @file_name)
    RubyOS.wm.drain_stdout
    if fresh.failed? # its initialize raised
      show_live_error(fresh.failure, fresh.failure_line, to_cursor)
    else
      hand_over(fresh)
      @output.add("#{fresh.title} runs in its window. F5 again changes it there.", Theme::GREEN)
    end
    !fresh.failed?
  rescue Interrupt => e
    RubyOS.wm.drain_stdout
    @output.add("Interrupt: #{e.message}", Theme::YELLOW)
    false
  rescue StandardError, ScriptError, SystemStackError, NoMemoryError, SystemExit, SignalException => e
    RubyOS.wm.drain_stdout
    show_live_error("#{e.class}: #{LiveCode.tidy(e.message)}", error_line_in(e.message), to_cursor)
    false
  ensure
    RubyOS.stdout_sink = previous_sink
  end

  def hand_over(fresh)
    if @live_link&.open?
      @live_link.app.adopt(fresh)
      @live_link.version = @buffer.version
      @live_link.failures_shown = @live_link.app.failure_count
      RubyOS.wm.focus(@live_link.app.window) unless fresh.sketch? # an app comes to the front, as when it opened
    else
      @live_link = LiveLink.new(fresh, @buffer.version)
      opened = RubyOS.wm.open(fresh)
      place_beside(opened) if fresh.sketch? && !window.docked?
    end
  end

  # A sketch is watched while it is written: Code takes the left half of the
  # screen and keeps the keyboard, the sketch goes to the middle of the right half.
  def place_beside(sketch_window)
    wm = RubyOS.wm
    half = wm.w / 2
    window.dock(0, 0, half, wm.bar_top)
    sketch_window.x = half + [(half - sketch_window.w) / 2, 0].max
    sketch_window.y = [(wm.bar_top - sketch_window.h) / 2, 0].max
    wm.focus(window)
    wm.damage_all
  end

  # the line a SyntaxError names, counted from 1; 0 when it names none
  def error_line_in(message)
    found = message.match(/\(eval\):(\d+)/)
    found ? found[1].to_i : 0
  end

  def show_live_error(text, line, to_cursor)
    lines = text.split("\n")
    @output.add(line > 0 ? "line #{line}: #{lines[0]}" : lines[0].to_s, ERROR)
    lines.drop(1).each { |detail| @output.add(detail, ERROR_DETAIL) }
    return if line <= 0

    @error_line = (line - 1).clamp(0, @buffer.line_count - 1)
    return unless to_cursor

    @buffer.move_to(@error_line, @buffer.line(@error_line).length)
    scroll_to_cursor
  end

  # every frame: what the live window has to tell, and the sketch that follows the typing
  def tick_live
    link = @live_link
    return unless link&.open?

    show_new_failure(link)
    return unless link.app.sketch? && link.app.file_name == @file_name && link.version != @buffer.version
    return if Port.ticks - @blink_start < LIVE_TYPING_TICKS

    link.version = @buffer.version # also when it fails: the next key tries again
    @output.clear
    @error_line = -1
    @status = show_live(false) ? "Sketch follows #{@file_name}" : 'The sketch waits for the error to go'
    changed
  end

  # an error in the window's draw or key is shown here too, with its line
  def show_new_failure(link)
    app = link.app
    return if app.failure_count == link.failures_shown

    link.failures_shown = app.failure_count
    @output.clear
    show_live_error(app.failure, app.failure_line, false)
    @status = "#{app.title} failed"
    changed
  end
end
