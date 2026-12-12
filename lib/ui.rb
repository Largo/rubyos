# Small pieces the apps share, so that they look and behave alike: fitting
# text into a width, word wrap, hit tests, a scrollbar, the focus ring and a
# one-line text field.
module UI
  ELLIPSIS = '…'.freeze
  FOCUS = Theme::BLUE

  # the width of a character of the fixed-width font
  def self.mono_w = Gfx.font(Gfx::MONO).metrics[Gfx.glyph(77) * 6]

  def self.inside?(rect, x, y) = x >= rect[0] && y >= rect[1] && x < rect[0] + rect[2] && y < rect[1] + rect[3]

  # text, cut with an ellipsis when it is wider than room pixels
  def self.ellipsis(canvas, text, room, font = Gfx::UI)
    return text if canvas.text_w(text, font) <= room

    room -= canvas.text_w(ELLIPSIS, font)
    kept = text.length
    kept -= 1 while kept > 0 && canvas.text_w(text[0, kept], font) > room
    "#{text[0, kept].rstrip}#{ELLIPSIS}"
  end

  # draws text cut to room pixels; answers the x after it
  def self.text_fit(canvas, x, y, text, room, color, font = Gfx::UI)
    canvas.text(x, y, ellipsis(canvas, text, room, font), color, font)
  end

  # The lines of text, none longer than columns characters. A line breaks
  # after a space when it has one; a longer word is cut.
  def self.wrap(text, columns)
    columns = 1 if columns < 1
    rows = []
    text.split("\n", -1).each { |line| wrap_line(line.gsub("\t", '  '), columns, rows) }
    rows.pop if rows.size > 1 && rows[-1].empty? # the newline that ends the text
    rows
  end

  def self.wrap_line(line, columns, rows)
    rest = line
    while rest.length > columns
      cut = rest.rindex(' ', columns)
      cut = cut && cut > 0 ? cut + 1 : columns
      cut = columns if cut > columns
      rows << rest[0, cut].rstrip
      rest = rest[cut, rest.length - cut]
    end
    rows << rest
  end

  # a thin scrollbar at the right edge of the area (x, y, w, h): first is the
  # first row shown, shown how many fit, total how many there are
  def self.scrollbar(canvas, x, y, w, h, first, shown, total)
    return if total <= shown || h < 24

    track = h - 8
    thumb = [track * shown / total, 20].max
    top = y + 4 + ((track - thumb) * first / [total - shown, 1].max)
    canvas.rrect(x + w - 8, top, 4, thumb, 2, 0x50FFFFFF)
  end

  # the ring around the control that has the keyboard
  def self.focus_ring(canvas, x, y, w, h, radius)
    canvas.rrect_line(x - 2, y - 2, w + 4, h + 4, radius + 2, FOCUS)
  end

  # a button that can't be used now: an outline and faint text
  def self.disabled_button(canvas, x, y, w, h, label)
    canvas.rrect_line(x, y, w, h, 7, Theme::BORDER)
    canvas.text_center(x, y, w, h, label, Theme::FAINT, Gfx::UI)
  end
end

# A list that drops down from a button: rows of text, the one under the
# pointer lit. The app opens it at a place, passes on the pointer and asks
# which item was clicked.
class DropList
  ITEM_H = 30
  PAD = 6

  def initialize(empty_text)
    @empty_text = empty_text
    @items = []
    @open = false
    @hot = -1
    @x = 0
    @y = 0
    @w = 220
  end

  def open? = @open

  # shows the items below (x, y); only those that fit in room_h pixels
  def open(items, x, y, w, room_h)
    @items = items.first([(room_h - (2 * PAD)) / ITEM_H, 1].max)
    @x = x
    @y = y
    @w = w
    @hot = -1
    @open = true
  end

  def close
    @open = false
  end

  def rect = [@x, @y, @w, ([@items.size, 1].max * ITEM_H) + (2 * PAD)]

  # true when the lit row changed
  def hover?(x, y)
    hot = index_at(x, y)
    return false if hot == @hot

    @hot = hot
    true
  end

  # the item under the point, or '' when there is none
  def item_at(x, y)
    index = index_at(x, y)
    index >= 0 ? @items[index] : ''
  end

  def draw(canvas, current)
    x, y, w, h = rect
    canvas.shadow(x, y, w, h, 10, 12, 90)
    canvas.rrect(x, y, w, h, 10, 0xFF2C2F3C)
    canvas.rrect_line(x, y, w, h, 10, Theme::BORDER)
    canvas.text(x + 16, y + PAD + 7, @empty_text, Theme::DIM) if @items.empty?
    @items.each_with_index do |item, index|
      row_y = y + PAD + (index * ITEM_H)
      canvas.rrect(x + PAD, row_y, w - (2 * PAD), ITEM_H, 6, Theme::SELECTION) if index == @hot
      UI.text_fit(canvas, x + 16, row_y + 7, item, w - 32, item == current ? Theme::BLUE : Theme::TEXT)
    end
  end

  private

  def index_at(x, y)
    return -1 if !@open || x < @x || x >= @x + @w || y < @y + PAD

    index = (y - @y - PAD) / ITEM_H
    index < @items.size ? index : -1
  end
end

# A one-line text field: the text, a cursor, and "all selected" (the next
# key typed replaces everything, as after F2 in Files). It edits and draws;
# the app decides when it has the keyboard and what Enter and Esc do.
class TextField
  attr_reader :text, :cursor
  attr_accessor :limit

  def initialize(text = '', limit = 200)
    @limit = limit
    @text = text.dup
    @cursor = @text.length
    @all_selected = false
  end

  def text=(text)
    @text = text.dup
    @cursor = @text.length
    @all_selected = false
  end

  def empty? = @text.empty?
  def all_selected? = @all_selected

  def select_all
    @all_selected = !@text.empty?
    @cursor = @text.length
  end

  def clear
    self.text = ''
  end

  # true when the key edited the text or moved the cursor
  def key(event)
    used = event.ctrl ? control_key?(event.name) : plain_key?(event)
    @all_selected = false if used && !(event.ctrl && event.name == 'a')
    used
  end

  def insert(inserted)
    @text = +'' if @all_selected
    @cursor = @cursor.clamp(0, @text.length)
    inserted = inserted[0, [@limit - @text.length, 0].max]
    @text = @text[0, @cursor] + inserted + tail(@cursor)
    @cursor += inserted.length
  end

  # the field in a rounded box; the text scrolls so that the cursor shows
  def draw(canvas, x, y, w, h, focused: false, placeholder: '', font: Gfx::UI)
    canvas.rrect(x, y, w, h, 7, focused ? UI::FOCUS : Theme::BORDER)
    canvas.rrect(x + 1, y + 1, w - 2, h - 2, 6, Theme::FIELD)
    draw_text(canvas, x + 10, y, w - 20, h, focused, placeholder, font)
  end

  # only the text and the cursor, for a field that draws its own box
  def draw_text(canvas, x, y, w, h, focused, placeholder, font)
    text_y = y + ((h - canvas.font_h(font)) / 2)
    canvas.clip(x - 2, y, w + 4, h)
    if @text.empty? && !focused
      canvas.text(x, text_y, placeholder, Theme::FAINT, font)
    else
      cursor_offset = canvas.text_w(@text[0, @cursor], font)
      left = x - [cursor_offset - w + 4, 0].max
      draw_selection(canvas, left, text_y, font) if @all_selected
      canvas.text(left, text_y, @text, Theme::TEXT, font)
      canvas.fill(left + cursor_offset, text_y, 2, canvas.font_h(font), UI::FOCUS) if focused
    end
    canvas.noclip
  end

  private

  def draw_selection(canvas, left, text_y, font)
    canvas.fill(left - 1, text_y, canvas.text_w(@text, font) + 2, canvas.font_h(font), Theme::SELECTION)
  end

  def tail(from) = @text[from, @text.length - from] || ''

  def plain_key?(event)
    case event.name
    when 'left' then @cursor = @all_selected ? 0 : [@cursor - 1, 0].max
    when 'right' then @cursor = [@cursor + 1, @text.length].min
    when 'home' then @cursor = 0
    when 'end' then @cursor = @text.length
    when 'backspace' then erase(1, 0)
    when 'delete' then erase(0, 1)
    else
      return false if event.char.empty? || event.char == "\t" || event.char == "\n"

      insert(event.char)
    end
    true
  end

  def control_key?(name)
    case name
    when 'a' then select_all
    when 'c' then Clipboard.text = @text.dup
    when 'x'
      Clipboard.text = @text.dup
      clear
    when 'v' then insert(Clipboard.text.split("\n")[0].to_s)
    else return false
    end
    true
  end

  # removes before characters left of the cursor and after right of it
  def erase(before, after)
    return clear if @all_selected

    first = [@cursor - before, 0].max
    @text = @text[0, first] + tail(@cursor + after)
    @cursor = first
  end
end
