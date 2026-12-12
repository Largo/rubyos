# WM, continued: the taskbar, the start menu, the desktop icons, the window
# switcher and the toasts: where they are and what a click or a key does.
# wm_draw.rb draws them.
class WM
  ICON = 56
  ICON_ROW = 92
  ICON_COLUMN = 104
  ICON_TILE_W = ICON + 40
  ICON_TILE_H = 88
  MENU_W = 340
  MENU_ITEM_H = 44
  MENU_HEAD_H = 62
  MENU_FOOT_H = 48
  START_W = 56          # the start button's part of the taskbar
  BUTTONS_LEFT = 64     # where the window buttons begin
  CLOCK_W = 150
  SHOW_DESKTOP_W = 12   # the strip at the right end of the taskbar
  BUTTON_SLOT = 168     # a window button and the gap after it, when there is room
  BUTTON_GAP = 8
  SWITCHER_TILE = 104
  SWITCHER_H = 116
  SWITCHER_MOST = 11    # windows shown in the switcher
  TOAST_H = 40

  def setup_shell
    @menu_open = false
    @menu_hot = -1
    @hot_icon = -1
    @switcher = []      # the windows to choose from while Alt is held, most recent first
    @switch_index = 0
    @shown_desktop = [] # the windows that "show desktop" minimized
    @buttons = []       # the windows in the order they were opened: their taskbar buttons
  end

  # ---- the taskbar ----

  # the width of a window button with its gap: they shrink to fit
  def button_slot
    room = @w - BUTTONS_LEFT - CLOCK_W - SHOW_DESKTOP_W
    count = [@buttons.size, 1].max
    [BUTTON_SLOT, room / count].min
  end

  def taskbar_click(x)
    if x < START_W
      toggle_menu
    elsif x >= @w - SHOW_DESKTOP_W
      toggle_desktop
    else
      slot = button_slot
      index = (x - BUTTONS_LEFT) / slot
      taskbar_button_click(@buttons[index]) if x >= BUTTONS_LEFT && index < @buttons.size
    end
  end

  # the focused window's button minimizes it; another one's brings it up
  def taskbar_button_click(win)
    if win == @focus && !win.minimized
      minimize(win)
    else
      focus(win)
    end
  end

  # minimizes every window; again, and they come back
  def toggle_desktop
    visible = @windows.reject(&:minimized)
    if visible.empty?
      @shown_desktop.each { |win| win.minimized = false if @windows.include?(win) }
      @shown_desktop = []
      focus_topmost
    else
      visible.each do |win|
        forget(win)
        win.minimized = true
      end
      @shown_desktop = visible
      @focus = nil
      visible.each { |win| win.app.tick } # their last one for now: a game pauses
    end
    damage_all
  end

  # ---- the start menu ----
  def menu_h = MENU_HEAD_H + (menu_rows * MENU_ITEM_H) + MENU_FOOT_H + 14
  def menu_rect = Rect.new(8, bar_top - 8 - menu_h, 8 + (menu_columns * menu_column_w), bar_top - 8)

  # the items: the apps, then "Restart"
  def menu_items = RubyOS.app_names.size + 1

  def toggle_menu
    @menu_open = !@menu_open
    @menu_hot = -1
    damage_menu
    damage(0, bar_top, START_W, TASKBAR_H)
  end

  def damage_menu
    menu = menu_rect
    damage(menu.left - 24, menu.top - 24, menu.width + 48, menu.height + 48)
  end

  def menu_contains?(x, y)
    menu = menu_rect
    x >= menu.left && y >= menu.top && x < menu.right && y < menu.bottom
  end

  # the rectangle of item number index, the highlight included
  def menu_item_rect(index)
    menu = menu_rect
    if index < RubyOS.app_names.size
      left = menu.left + ((index / MENU_ROWS) * menu_column_w)
      top = menu.top + MENU_HEAD_H + ((index % MENU_ROWS) * MENU_ITEM_H)
      Rect.new(left + 10, top, left + menu_column_w - 10, top + MENU_ITEM_H - 4)
    else
      Rect.new(menu.left + 10, menu.bottom - MENU_FOOT_H + 4, menu.right - 10, menu.bottom - 8)
    end
  end

  # the item under the pointer, -1 for none
  def menu_item_at(x, y)
    return -1 unless menu_contains?(x, y)

    menu_items.times do |index|
      item = menu_item_rect(index)
      return index if x >= item.left && x < item.right && y >= item.top && y < item.bottom
    end
    -1
  end

  def hover_menu(index)
    return if index == @menu_hot

    damage_rect(menu_item_rect(@menu_hot)) if @menu_hot >= 0
    @menu_hot = index
    damage_rect(menu_item_rect(index)) if index >= 0
  end

  # true when the click was used up by the open start menu
  def menu_consumed?(x, y)
    item = menu_item_at(x, y)
    if item >= 0
      toggle_menu
      menu_action(item)
      return true
    end
    return true if menu_contains?(x, y)

    toggle_menu unless y >= bar_top && x < START_W # the start button closes it itself
    false
  end

  # Up and Down choose, Enter starts, a letter goes to the next app that
  # begins with it, Esc or the logo key closes the menu.
  def menu_key(event)
    case event.name
    when 'esc', 'super' then toggle_menu
    when 'down' then hover_menu((@menu_hot + 1) % menu_items)
    when 'up' then hover_menu(((@menu_hot < 0 ? 0 : @menu_hot) + menu_items - 1) % menu_items)
    when 'home' then hover_menu(0)
    when 'end' then hover_menu(menu_items - 1)
    when 'enter' then menu_enter
    when 'right' then hover_menu_column(MENU_ROWS)
    when 'left' then hover_menu_column(-MENU_ROWS)
    else menu_letter(event)
    end
  end

  # Left and Right: the same row of the next column, if there is an app there
  def hover_menu_column(step)
    index = @menu_hot + step
    hover_menu(index) if @menu_hot >= 0 && index >= 0 && index < RubyOS.app_names.size
  end

  def menu_enter
    item = @menu_hot
    toggle_menu
    menu_action(item) if item >= 0
  end

  def menu_letter(event)
    letter = event.char.downcase
    return if letter.empty?

    names = RubyOS.app_names
    names.size.times do |step|
      index = (@menu_hot + 1 + step) % names.size
      return hover_menu(index) if names[index].downcase.start_with?(letter)
    end
  end

  def menu_action(index)
    if index < RubyOS.app_names.size
      RubyOS.launch(RubyOS.app_names[index])
    elsif index == menu_items - 1
      RubyOS.reboot
    end
  end

  # ---- desktop icons ----

  # the tile of desktop icon number index; icons fill columns top to bottom
  def icon_tile(index)
    rows = (bar_top - 18) / ICON_ROW
    left = 18 + ((index / rows) * ICON_COLUMN)
    top = 12 + ((index % rows) * ICON_ROW)
    Rect.new(left, top, left + ICON_TILE_W, top + ICON_TILE_H)
  end

  # where the desktop is free of icons
  def icons_right = icon_tile(RubyOS.desktop_names.size - 1).right + 8

  def icon_at(x, y)
    RubyOS.desktop_names.size.times do |index|
      tile = icon_tile(index)
      return index if x >= tile.left && x < tile.right && y >= tile.top && y < tile.bottom
    end
    -1
  end

  def hover_icon(index)
    return if index == @hot_icon

    damage_rect(icon_tile(@hot_icon)) if @hot_icon >= 0
    @hot_icon = index
    damage_rect(icon_tile(index)) if index >= 0
  end

  # ---- the window switcher: Alt+Tab, Tab again while Alt is held ----
  def switching? = !@switcher.empty?

  def start_switching(backwards)
    return if @windows.empty?

    @switcher = @windows.reverse.first(SWITCHER_MOST)
    @switch_index = backwards ? @switcher.size - 1 : [1, @switcher.size - 1].min
    damage_rect(switcher_rect)
  end

  def switcher_key(event)
    if event.name == 'tab'
      @switch_index = (@switch_index + (event.shift ? @switcher.size - 1 : 1)) % @switcher.size
      damage_rect(switcher_rect)
    elsif event.name == 'esc'
      stop_switching
    end
  end

  # Alt was let go: the chosen window comes to the front
  def finish_switching
    chosen = @switcher[@switch_index]
    stop_switching
    focus(chosen) if @windows.include?(chosen)
  end

  def stop_switching
    damage_rect(switcher_rect)
    @switcher = []
  end

  # the panel in the middle of the screen, with room for its shadow
  def switcher_rect
    width = (@switcher.size * SWITCHER_TILE) + 24
    left = (@w - width) / 2
    top = (bar_top - SWITCHER_H) / 2
    Rect.new(left - 24, top - 24, left + width + 24, top + SWITCHER_H + 24)
  end

  # ---- toasts ----
  def toast_rect(index)
    width = @back.text_w(@toasts[index]) + 40
    top = 16 + (index * (TOAST_H + 12))
    Rect.new(@w - width - 16, top, @w - 16, top + TOAST_H)
  end

  def damage_toasts
    @toasts.size.times do |index|
      toast = toast_rect(index)
      damage(toast.left - 18, toast.top - 18, toast.width + 36, toast.height + 36)
    end
  end
end
