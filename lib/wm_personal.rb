# What the Settings app changes on the desktop, and the layout rules that
# let the start menu and the desktop icons grow with the number of apps.
# Kept apart from lib/wm.rb so the window manager's core stays small.
class WM
  # The start menu's apps fill one column; more than MENU_ROWS flow into further columns.
  MENU_ROWS = 9
  MENU_COLUMN_W = 230 # of each column when there are several

  def wallpaper = @bg

  # a new desktop background: a Canvas of the screen's size
  def wallpaper=(canvas)
    @bg = canvas
    @frost = WM.frosted(canvas)
    damage_all
  end

  # frosted glass for the taskbar and the menus: the wallpaper, smaller, blurred, then scaled back up
  def self.frosted(wallpaper)
    small = Canvas.new(wallpaper.w / 8, wallpaper.h / 8)
    small.scale(wallpaper, 0, 0, small.w, small.h)
    small.blur(2)
    frost = Canvas.new(wallpaper.w, wallpaper.h)
    frost.scale(small, 0, 0, frost.w, frost.h)
    frost
  end

  # the taskbar and the start button show the accent color: draw them again
  def accent_changed = damage_all

  def menu_columns = (RubyOS.app_names.size + MENU_ROWS - 1) / MENU_ROWS
  def menu_rows = [RubyOS.app_names.size, MENU_ROWS].min
  def menu_column_w = menu_columns > 1 ? MENU_COLUMN_W : MENU_W

  # the right edge of the last column of desktop icons
  def icons_right = icon_tile(RubyOS.app_names.size - 1)[0] + ICON + 40
end
