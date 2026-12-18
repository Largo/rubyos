# What the Settings app changes on the desktop, and the layout rule that
# lets the start menu grow with the number of apps.
# Kept apart from lib/wm.rb so the window manager's core stays small.
class WM
  # The start menu's apps fill one column; extra pages fit in the same panel.
  MENU_ROWS = 9
  MENU_COLUMN_W = 230 # of each column when there are several
  COMPACT_MENU_MAX_W = 480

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

  def compact_menu? = @w <= COMPACT_MENU_MAX_W
  def menu_columns = compact_menu? ? 1 : 3
  def menu_column_w = compact_menu? ? MENU_W : MENU_COLUMN_W
  def menu_per_page = menu_rows * menu_columns

  def menu_rows
    return MENU_ROWS unless compact_menu?

    available = bar_top - 16 - MENU_HEAD_H - MENU_FOOT_H - 14
    rows = available / MENU_ITEM_H
    rows < 1 ? 1 : rows
  end
end
