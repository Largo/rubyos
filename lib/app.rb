# The base class of every app. An app draws its client area and answers
# events; the window manager (lib/wm.rb) draws the frame, the title bar and
# the shadow. docs/APPS.md describes the whole contract.
class App
  attr_accessor :window

  def title = 'App'

  # one or two characters, drawn on the app's icon
  def icon_glyph = '?'

  def icon_color = Theme::ACCENT2

  # the size of the client area, without the title bar
  def initial_size = [640, 420]

  # Draws the whole client area into canvas (a Canvas of that size).
  def draw(_canvas); end

  # A KeyEvent, while the window has the focus.
  def key(_event); end

  # A MouseEvent, in client coordinates.
  def mouse(_event); end

  # Called every frame; call invalidate when the app should be drawn again.
  def tick; end

  def resized(_width, _height); end

  def closed; end

  # What puts printed, while this app is RubyOS.stdout_sink.
  def write(_text); end

  # Asked to show a file of RubyOS.files (RubyOS.open_file); an app that
  # opens files overrides it.
  def open_file(_name); end

  # Asks the window manager to draw the app again.
  def invalidate
    @window&.dirty = true
  end

  # The title changed (a file name in it): the window manager draws the
  # title bar and the taskbar again.
  def retitle
    return unless @window

    wm.damage_window(@window)
    wm.damage(0, wm.h - WM::TASKBAR_H, wm.w, WM::TASKBAR_H)
  end

  def wm = RubyOS.wm
  def width = @window ? @window.cw : initial_size[0]
  def height = @window ? @window.ch : initial_size[1]
end
