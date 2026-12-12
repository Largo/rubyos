# WM, continued: the caption, a panel at the bottom of the desktop that lies
# over the windows: a heading, one or two lines of text and a hint at the
# right. The tour (apps/tour.rb) says with it what is on the screen.
class WM
  CAPTION_W = 800
  CAPTION_H = 88
  CAPTION_GAP = 8 # between the caption and the taskbar
  CAPTION_PAD = 22
  CAPTION_LINES = 2

  def setup_caption
    @caption_heading = ''
    @caption_lines = ['']
    @caption_hint = ''
    @caption_shown = false
  end

  def caption? = @caption_shown

  def caption_rect
    left = (@w - CAPTION_W) / 2
    top = bar_top - CAPTION_GAP - CAPTION_H
    Rect.new(left, top, left + CAPTION_W, top + CAPTION_H)
  end

  # text is broken into lines here; what does not fit in two of them is left out
  def show_caption(heading, text, hint)
    @caption_heading = heading
    @caption_lines = UI.wrap_to(@back, text, CAPTION_W - (2 * CAPTION_PAD), Gfx::UI).first(CAPTION_LINES)
    @caption_hint = hint
    @caption_shown = true
    damage_caption
  end

  def hide_caption
    return unless @caption_shown

    @caption_shown = false
    damage_caption
  end

  def damage_caption
    panel = caption_rect
    damage(panel.left - 24, panel.top - 24, panel.width + 48, panel.height + 48)
  end

  def draw_caption(back)
    panel = caption_rect
    return if hidden?(panel, 24)

    draw_glass_panel(back, panel, 12, 0xE418192A, 130)
    back.fill(panel.left, panel.top + 14, 3, 22, Theme.accent)
    left = panel.left + CAPTION_PAD
    back.text(left, panel.top + 12, @caption_heading, Theme::TEXT, Gfx::BOLD)
    hint_w = back.text_w(@caption_hint, Gfx::SMALL)
    back.text(panel.right - CAPTION_PAD - hint_w, panel.top + 14, @caption_hint, Theme::DIM, Gfx::SMALL)
    @caption_lines.each_with_index do |line, index|
      back.text(left, panel.top + 38 + (index * 20), line, Theme::DIM, Gfx::UI)
    end
  end
end

module UI
  # The lines of text, none wider than room pixels in the font: UI.wrap for
  # a font whose letters differ in width. Lines break at spaces only.
  def self.wrap_to(canvas, text, room, font = Gfx::UI)
    lines = []
    line = +''
    text.split.each do |word|
      longer = line.empty? ? word : "#{line} #{word}"
      if canvas.text_w(longer, font) > room && !line.empty?
        lines << line
        line = word
      else
        line = longer
      end
    end
    lines << line unless line.empty?
    lines
  end
end
