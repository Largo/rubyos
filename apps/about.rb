# About RubyOS: the version, what is Ruby and what is not, the memory in
# use and the projects it stands on.
class About < App
  MARGIN = 24
  BANNER_H = 132
  CARD_TOP = BANNER_H + 20
  CARD_H = 196
  LINE_H = 21
  MEMORY_TOP = CARD_TOP + CARD_H + 16
  MEMORY_H = 46
  CREDITS_TOP = MEMORY_TOP + MEMORY_H + 18
  REFRESH_TICKS = 100 # the memory figures, once a second
  TOUR_W = 132 # the button in the banner
  TOUR_H = 30

  RUBY_PARTS = ['Drawing, fonts, window manager', 'Keyboard and mouse drivers',
                'Sound card driver and synthesizer', 'PCI, the clock, the scheduler, files',
                'The wallpapers', 'Every app, and this window'].freeze
  OTHER_PARTS = ['The entry from the boot loader', 'The switch to 64-bit mode',
                 'Paging on first access', 'Interrupt entry points',
                 'The system calls the runtime makes', 'Port and memory access for Ruby'].freeze
  CREDIT_NAMES = %w[Spinel Fluxpinel DejaVu QEMU musl].freeze
  CREDIT_TEXTS = ['the Ruby compiler, by Yukihiro “matz” Matsumoto',
                  'the Ruby interpreter on Spinel, by HASUMI Hitoshi',
                  'the fonts, by the DejaVu fonts team',
                  'the machine it runs in',
                  'the C library under the runtime'].freeze

  def title = 'About RubyOS'
  def icon_glyph = 'i'
  def icon_color = 0xFFC2185B
  def initial_size = [560, 580]

  def initialize
    super
    @memory_line = ''
    @refresh_at = 0
    @redraw_all = true
  end

  def tick
    return if Port.ticks < @refresh_at

    @refresh_at = Port.ticks + REFRESH_TICKS
    invalidate if memory_line != @memory_line
  end

  def resized(_width, _height)
    @redraw_all = true
    invalidate
  end

  # ---- the tour (apps/tour.rb): the button in the banner, or T ----

  def tour_button = [width - MARGIN - TOUR_W, 20, TOUR_W, TOUR_H]

  def mouse(event)
    Tour.start if event.kind == 'down' && UI.inside?(tour_button, event.x, event.y)
  end

  def key(event)
    Tour.start if event.name == 't'
  end

  def memory_line
    used = HW.hw_stat(1) >> 20
    total = HW.hw_stat(0) >> 20
    minutes = Port.ticks / 6000
    "#{used} MB of #{total} MB in use   •   #{GC.count} garbage collections   •   up #{minutes} min"
  end

  # ---- drawing ----

  def draw(canvas)
    if @redraw_all
      @redraw_all = false
      canvas.clear(Theme::WINDOW)
      draw_banner(canvas)
      column_w = (width - (2 * MARGIN) - 16) / 2
      draw_card(canvas, MARGIN, column_w, 'Written in Ruby', Theme::GREEN, RUBY_PARTS)
      draw_card(canvas, MARGIN + column_w + 16, column_w, 'C and assembly, 270 lines', Theme::YELLOW, OTHER_PARTS)
      draw_credits(canvas)
    end
    draw_memory(canvas)
  end

  def draw_banner(canvas)
    canvas.grad(0, 0, width, BANNER_H, Gfx.mix(Theme.accent, 0xFF14151C, 0.72), 0xFF14151C)
    canvas.fill(0, BANNER_H - 1, width, 1, Theme::BORDER)
    Wallpaper.ruby(canvas, MARGIN + 52, 62, 46)
    left = MARGIN + 124
    canvas.text(left, 20, 'RubyOS', Theme::TEXT, Gfx::HUGE)
    canvas.text(left + 4, 88, "Version #{RubyOS::VERSION}   •   x86-64   •   an operating system in Ruby",
                Theme::DIM, Gfx::SMALL)
    x, y, w, h = tour_button
    canvas.button(x, y, w, h, 'Take the tour  (T)', primary: true) if x > left + 230
  end

  def draw_card(canvas, x, w, heading, color, parts)
    canvas.rrect(x, CARD_TOP, w, CARD_H, 10, Theme::PANEL)
    canvas.circle(x + 20, CARD_TOP + 24, 5, color)
    canvas.clip(x, CARD_TOP, w - 8, CARD_H)
    canvas.text(x + 34, CARD_TOP + 15, heading, Theme::TEXT, Gfx::BOLD)
    parts.each_with_index do |part, index|
      canvas.text(x + 20, CARD_TOP + 50 + (index * LINE_H), part, Theme::DIM, Gfx::SMALL)
    end
    canvas.noclip
  end

  def draw_memory(canvas)
    @memory_line = memory_line
    w = width - (2 * MARGIN)
    canvas.rrect(MARGIN, MEMORY_TOP, w, MEMORY_H, 10, Theme::FIELD)
    used_w = w * HW.hw_stat(1) / [HW.hw_stat(0), 1].max
    canvas.rrect(MARGIN, MEMORY_TOP + MEMORY_H - 4, w, 4, 2, Theme::BORDER)
    canvas.rrect(MARGIN, MEMORY_TOP + MEMORY_H - 4, used_w.clamp(4, w), 4, 2, Theme.accent)
    canvas.text_center(MARGIN, MEMORY_TOP, w, MEMORY_H - 4, @memory_line, Theme::TEXT, Gfx::SMALL)
  end

  def draw_credits(canvas)
    canvas.text(MARGIN, CREDITS_TOP, 'It stands on', Theme::TEXT, Gfx::BOLD)
    CREDIT_NAMES.each_with_index do |name, index|
      y = CREDITS_TOP + 28 + (index * LINE_H)
      canvas.text(MARGIN, y, name, Theme::TEXT, Gfx::SMALL)
      canvas.text(MARGIN + 84, y, CREDIT_TEXTS[index], Theme::DIM, Gfx::SMALL)
    end
  end
end
