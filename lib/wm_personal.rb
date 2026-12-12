# What the Settings app changes on the desktop, and the layout rule that
# lets the start menu grow with the number of apps.
# Kept apart from lib/wm.rb so the window manager's core stays small.
class WM
  # The start menu's apps fill one column; more than MENU_ROWS flow into further columns.
  MENU_ROWS = 9
  MENU_COLUMN_W = 230 # of each column when there are several

  attr_reader :wallpaper

  # a new desktop background: a Canvas of the screen's size
  def wallpaper=(canvas)
    @wallpaper = canvas
    @frost = Frost.new(canvas)
    @bar_glass = make_bar_glass
    damage_all
  end

  # the taskbar and the start button show the accent color: draw them again
  def accent_changed
    @windows.each { |win| win.dirty = true }
    damage_all
  end

  def menu_columns = (RubyOS.app_names.size + MENU_ROWS - 1) / MENU_ROWS
  def menu_rows = [RubyOS.app_names.size, MENU_ROWS].min
  def menu_column_w = menu_columns > 1 ? MENU_COLUMN_W : MENU_W
end
