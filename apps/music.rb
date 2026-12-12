require_relative '../lib/ac97'
require_relative '../lib/synth'
require_relative '../lib/songs'

# Music: a player for the synthesizer's songs, through the AC97 driver.
# A scheduler task renders the sound a few buffers ahead, so it keeps
# playing while the window is minimized (minimized windows get no tick).
# The window is drawn again only when something changed, or about 12 times
# a second while the visualizer moves.
class Music < App
  MARGIN = 16
  PLAYLIST_W = 250
  ROW_H = 52
  ART = 176
  BARS = 28
  BAR_GAP = 4
  VISUALIZER_SAMPLES = 512
  REDRAW_TICKS = 8 # 100 ticks a second
  COMPACT_W = 600 # narrower than this, the playlist is hidden
  VOLUME_W = 100
  SKIP_BACK_SECONDS = 3 # ⏮ restarts the song when it played longer than this

  def title = 'Music'
  def icon_glyph = '♫'
  def icon_color = 0xFFFF5E7E
  def initial_size = [790, 452]

  def initialize
    super
    @song_index = 0
    @playing = false
    @sound_task_running = false
    @resume_at = 0
    @hot = ''
    @pressed = ''
    @hot_row = -1
    @scrub_percent = -1
    @redraw_at = 0
    @levels = Array.new(BARS, 0)
    @samples = []
    @wave = []
    @covers = {}
  end

  # ---- the sound ----

  def driver = AC97.shared

  def synth
    unless @synth
      @synth = Synth.new(driver.sample_rate)
      @synth.load(Songs.all[@song_index])
      @samples = Array.new(driver.samples_per_buffer, 0)
      @wave = Array.new(VISUALIZER_SAMPLES, 0)
    end
    @synth
  end

  def song = Songs.all[@song_index]

  # Moves the visualizer: the bars follow the sound while playing and
  # fall to rest after a pause.
  def tick
    return if Port.ticks < @redraw_at
    return unless @playing || @levels.any?(&:positive?)

    @redraw_at = Port.ticks + REDRAW_TICKS
    @playing ? measure_levels : decay_levels
    invalidate
  end

  def start_sound_task
    return if @sound_task_running

    @sound_task_running = true
    RubyOS.sched.spawn('music') { run_sound_task }
  end

  # The task ends when playing stops; play starts it again.
  def run_sound_task
    while @playing
      feed_sound_card
      next_song if synth.finished? && driver.queued_buffers == 0
      Fiber.yield
    end
    @sound_task_running = false
  end

  def feed_sound_card
    # The task may get only one step per desktop frame, and a frame can
    # take half a second under emulation: fill the whole lead each time.
    while driver.wants_samples? && !synth.finished?
      synth.render(@samples, @samples.size)
      driver.submit(@samples)
    end
    driver.flush_start if synth.finished?
  end

  def play
    driver.owner&.pause unless driver.owner == self
    driver.owner = self
    driver.reset
    synth.seek(@resume_at)
    @playing = true
    @redraw_at = 0
    start_sound_task
    invalidate
  end

  def pause
    @resume_at = elapsed_samples
    @playing = false
    if driver.owner == self
      driver.reset
      driver.owner = nil
    end
    invalidate
  end

  def toggle_play = @playing ? pause : play

  # the song's sample the listener hears now
  def elapsed_samples
    return @resume_at unless @playing

    (synth.position - driver.pending_samples).clamp(0, synth.length)
  end

  def choose_song(index)
    was_playing = @playing
    pause if was_playing
    @song_index = index % Songs.all.size
    synth.load(song)
    @resume_at = 0
    @levels.fill(0)
    was_playing ? play : invalidate
  end

  def next_song = choose_song(@song_index + 1)

  def previous_song
    if elapsed_samples > SKIP_BACK_SECONDS * synth.sample_rate
      seek_to(0)
    else
      choose_song(@song_index - 1)
    end
  end

  def seek_to(sample)
    @resume_at = sample.clamp(0, synth.length)
    @playing ? play : invalidate
  end

  def volume = synth.volume_percent

  def volume=(percent)
    synth.volume_percent = percent.clamp(0, 100)
    invalidate
  end

  def closed
    pause if @playing
  end

  # ---- the visualizer: the strength of BARS notes, log spaced from A2 to
  # A7, in the samples the card plays now (Goertzel's algorithm, integers)

  def band_coefficients
    @band_coefficients ||= Array.new(BARS) do |band|
      hertz = 110.0 * (2.0**(5.0 * band / (BARS - 1)))
      (2.0 * Math.cos(2.0 * Math::PI * hertz / driver.sample_rate) * 16_384).round
    end
  end

  def measure_levels
    driver.playing_samples(@wave, VISUALIZER_SAMPLES)
    coefficients = band_coefficients
    band = 0
    while band < BARS
      level = band_level(coefficients[band])
      @levels[band] = [level, @levels[band] * 3 / 4].max
      band += 1
    end
  end

  # 0..1000
  def band_level(coefficient)
    previous = 0
    before = 0
    i = 0
    while i < VISUALIZER_SAMPLES
      current = @wave[i] + ((coefficient * previous) >> 14) - before
      before = previous
      previous = current
      i += 1
    end
    power = (previous * previous) + (before * before) - (((coefficient * previous) >> 14) * before)
    amplitude = Integer.sqrt([power, 0].max) * 2 / VISUALIZER_SAMPLES
    [Integer.sqrt(amplitude * 160), 1000].min # 6250 and louder → 1000
  end

  def decay_levels
    @levels.map! { |level| level * 2 / 3 }
  end

  # ---- layout ----

  def compact? = width < COMPACT_W
  def main_w = compact? ? width - (2 * MARGIN) : width - (3 * MARGIN) - PLAYLIST_W
  def playlist_x = width - MARGIN - PLAYLIST_W
  def visualizer_rect = [MARGIN, MARGIN + ART + 16, main_w, progress_y - ART - (3 * MARGIN)]
  def progress_y = height - 116
  # the centre line of the buttons
  def controls_y = height - 48
  def controls_x = MARGIN + (main_w / 2)
  # beside the buttons when there is room; the keys and the wheel work anyway
  def volume_shown? = main_w >= 400
  def volume_rect = [MARGIN + main_w - VOLUME_W - 10, controls_y - 3, VOLUME_W, 6]
  def row_y(index) = MARGIN + 56 + (index * ROW_H)

  def button_at(x, y)
    return 'progress' if y >= progress_y + 10 && y < progress_y + 34 && x >= MARGIN && x < MARGIN + main_w
    return 'volume' if on_volume?(x, y)

    return '' if (y - controls_y).abs >= 24

    offset = x - controls_x
    return 'previous' if (offset + 64).abs < 24
    return 'play' if offset.abs < 28
    return 'next' if (offset - 64).abs < 24

    ''
  end

  def on_volume?(x, y)
    left = volume_rect[0]
    volume_shown? && (y - controls_y).abs < 14 && x >= left - 6 && x < left + VOLUME_W + 6
  end

  def row_at(x, y)
    return -1 if compact? || x < playlist_x || x >= playlist_x + PLAYLIST_W || y < row_y(0)

    index = (y - row_y(0)) / ROW_H
    index < Songs.all.size ? index : -1
  end

  # ---- input ----

  def mouse(event)
    case event.kind
    when 'move' then hover(event.x, event.y)
    when 'down' then press(event.x, event.y)
    when 'drag' then drag(event.x)
    when 'up' then release(event.x, event.y)
    when 'wheel' then self.volume = volume + (event.wheel * 5)
    end
  end

  def hover(x, y)
    hot = button_at(x, y)
    row = row_at(x, y)
    return if hot == @hot && row == @hot_row

    @hot = hot
    @hot_row = row
    invalidate
  end

  def press(x, y)
    hover(x, y)
    @pressed = @hot
    row = row_at(x, y)
    choose_song_and_play(row) if row >= 0
    drag(x)
    invalidate
  end

  # the current song goes on where it is; another one starts from the top
  def choose_song_and_play(index)
    choose_song(index) unless index == @song_index
    play unless @playing
  end

  def drag(x)
    case @pressed
    when 'volume' then self.volume = (x - volume_rect[0]) * 100 / VOLUME_W
    when 'progress'
      @scrub_percent = ((x - MARGIN) * 1000 / main_w).clamp(0, 1000)
      invalidate
    end
  end

  def release(x, y)
    if @pressed == 'progress' && @scrub_percent >= 0
      seek_to(synth.length * @scrub_percent / 1000)
    elsif @pressed != '' && @pressed == button_at(x, y)
      click(@pressed)
    end
    @scrub_percent = -1
    @pressed = ''
    invalidate
  end

  def click(name)
    case name
    when 'previous' then previous_song
    when 'play' then toggle_play
    when 'next' then next_song
    end
  end

  def key(event)
    case event.name
    when 'space', 'enter' then toggle_play
    when 'right' then next_song
    when 'left' then previous_song
    when 'up' then self.volume = volume + 5
    when 'down' then self.volume = volume - 5
    end
  end

  # ---- drawing ----

  # The parts that change while a song plays are drawn on a copy of the
  # rest (the backdrop): its shadows and rounded corners are too slow to
  # paint a dozen times a second under emulation.
  def draw(canvas)
    canvas.draw(backdrop, 0, 0)
    draw_visualizer_bars(canvas)
    draw_progress(canvas)
    draw_controls(canvas)
    draw_volume(canvas) if volume_shown?
  end

  # what the backdrop shows; it is painted again when this changes
  def backdrop_state = "#{width}x#{height} #{@song_index} #{@playing} #{@hot_row}"

  def backdrop
    state = backdrop_state
    return @backdrop if @backdrop && @backdrop_state == state

    @backdrop_state = state
    @backdrop = Canvas.new(width, height, Theme::WINDOW)
    paint_backdrop(@backdrop)
    @backdrop
  end

  def paint_backdrop(canvas)
    draw_cover(canvas)
    draw_song_info(canvas)
    canvas.rrect(*visualizer_rect, 10, Theme::PANEL) if visualizer_fits?
    draw_playlist(canvas) unless compact?
  end

  # the song's cover: its two colors, soft rings and a note, painted the
  # first time the song is shown (each takes most of a second under emulation)
  def cover(index)
    @covers[index] ||= paint_cover(Songs.all[index].colors)
  end

  def paint_cover(colors)
    art = Canvas.new(ART, ART, Theme::WINDOW)
    art.grad(0, 0, ART, ART, colors[0], colors[1])
    art.circle(ART - 30, 36, 70, 0x22FFFFFF)
    art.circle(24, ART - 10, 54, 0x18FFFFFF)
    art.circle(ART / 2, ART / 2, 46, 0x26000000)
    art.text_center(0, 0, ART, ART, '♫', 0xFFFFFFFF, Gfx::HUGE)
    art
  end

  def draw_cover(c)
    c.shadow(MARGIN, MARGIN + 4, ART, ART, 14, 14, 90)
    c.blit_round(cover(@song_index), MARGIN, MARGIN, 14, 3)
  end

  def draw_song_info(c)
    x = MARGIN + ART + 24
    c.text(x, MARGIN + 10, @playing ? 'NOW PLAYING' : 'PAUSED', Theme::DIM, Gfx::SMALL)
    c.text(x, MARGIN + 30, song.title, Theme::TEXT, Gfx::TITLE)
    c.text(x, MARGIN + 62, song.composer, Theme::DIM)
    chip_x = draw_chip(c, x, MARGIN + 96, Wave::NAMES[song.parts[0].instrument.shape])
    draw_chip(c, chip_x + 8, MARGIN + 96, "#{song.tempo} BPM")
    draw_card_status(c, x, MARGIN + 140)
  end

  # a rounded label; answers the x after it
  def draw_chip(c, x, y, label)
    w = c.text_w(label, Gfx::SMALL) + 20
    c.rrect(x, y, w, 24, 12, Theme::PANEL)
    c.text_center(x, y, w, 24, label, Theme::DIM, Gfx::SMALL)
    x + w
  end

  def draw_card_status(c, x, y)
    present = driver.present?
    c.circle(x + 4, y + 8, 4, present ? Theme::GREEN : Theme::YELLOW)
    c.text(x + 16, y, driver.description, present ? Theme::DIM : Theme::YELLOW, Gfx::SMALL)
  end

  def bar_w = (visualizer_rect[2] - 32 - (BAR_GAP * (BARS - 1))) / BARS
  def visualizer_fits? = visualizer_rect[3] >= 48 && bar_w >= 2

  def draw_visualizer_bars(c)
    return unless visualizer_fits?

    x, y, w, h = visualizer_rect
    left = x + ((w - (bar_w * BARS) - (BAR_GAP * (BARS - 1))) / 2)
    floor = y + h - 14
    tallest = h - 28
    colors = song.colors
    BARS.times do |band|
      bar_h = [tallest * @levels[band] / 1000, 4].max
      color = Gfx.mix(colors[0], colors[1], band.to_f / (BARS - 1))
      c.rrect(left + (band * (bar_w + BAR_GAP)), floor - bar_h, bar_w, bar_h, 3, color)
    end
  end

  def draw_progress(c)
    y = progress_y
    elapsed = elapsed_samples
    total = synth.length
    elapsed = total * @scrub_percent / 1000 if @scrub_percent >= 0
    rate = synth.sample_rate
    c.text(MARGIN, y, clock(elapsed / rate), Theme::DIM, Gfx::SMALL)
    total_text = clock(total / rate)
    c.text(MARGIN + main_w - c.text_w(total_text, Gfx::SMALL), y, total_text, Theme::DIM, Gfx::SMALL)
    track_y = y + 22
    c.rrect(MARGIN, track_y, main_w, 6, 3, Theme::BORDER)
    done_w = total > 0 ? main_w * elapsed / total : 0
    c.rrect(MARGIN, track_y, done_w, 6, 3, Theme::ACCENT) if done_w > 0
    c.circle(MARGIN + done_w, track_y + 3, 7, Theme::TEXT) if @hot == 'progress' || @pressed == 'progress'
  end

  def clock(seconds) = format('%d:%02d', seconds / 60, seconds % 60)

  def draw_controls(c)
    y = controls_y
    draw_round_button(c, controls_x - 64, y, 20, 'previous', primary: false)
    draw_skip_icon(c, controls_x - 64, y, -1)
    draw_round_button(c, controls_x, y, 26, 'play', primary: true)
    @playing ? draw_pause_icon(c, controls_x, y) : draw_play_icon(c, controls_x, y)
    draw_round_button(c, controls_x + 64, y, 20, 'next', primary: false)
    draw_skip_icon(c, controls_x + 64, y, 1)
  end

  def draw_round_button(c, cx, cy, radius, name, primary:)
    base = primary ? Theme::ACCENT : Theme::PANEL
    color = base
    color = Gfx.mix(base, 0xFFFFFFFF, 0.14) if @hot == name
    color = Gfx.mix(base, 0xFF000000, 0.2) if @pressed == name && @hot == name
    c.circle(cx, cy, radius, color)
  end

  def draw_play_icon(c, cx, cy) = c.tri(cx - 6, cy - 10, cx - 6, cy + 10, cx + 11, cy, Theme::TEXT)

  def draw_pause_icon(c, cx, cy)
    c.rrect(cx - 8, cy - 9, 5, 18, 2, Theme::TEXT)
    c.rrect(cx + 3, cy - 9, 5, 18, 2, Theme::TEXT)
  end

  # a triangle and a bar; direction 1 points right (next), -1 left (previous)
  def draw_skip_icon(c, cx, cy, direction)
    tip = cx + (6 * direction)
    back = cx - (6 * direction)
    c.tri(back, cy - 7, back, cy + 7, tip, cy, Theme::TEXT)
    c.fill(direction > 0 ? tip : tip - 2, cy - 7, 2, 14, Theme::TEXT)
  end

  def draw_volume(c)
    x, y, w, h = volume_rect
    c.text(x - 22, y - 8, '♪', Theme::DIM)
    c.rrect(x, y, w, h, 3, Theme::BORDER)
    level_w = w * volume / 100
    c.rrect(x, y, level_w, h, 3, Theme::DIM) if level_w > 0
    knob = @hot == 'volume' || @pressed == 'volume' ? 7 : 5
    c.circle(x + level_w, y + 3, knob, Theme::TEXT)
  end

  def draw_playlist(c)
    x = playlist_x
    c.rrect(x, MARGIN, PLAYLIST_W, height - (2 * MARGIN), 10, Theme::PANEL)
    c.text(x + 16, MARGIN + 14, 'Playlist', Theme::TEXT, Gfx::BOLD)
    count = "#{Songs.all.size} songs"
    c.text(x + PLAYLIST_W - 16 - c.text_w(count, Gfx::SMALL), MARGIN + 16, count, Theme::DIM, Gfx::SMALL)
    Songs.all.each_with_index { |entry, index| draw_row(c, x + 8, row_y(index), entry, index) }
  end

  def draw_row(c, x, y, entry, index)
    w = PLAYLIST_W - 16
    current = index == @song_index
    if current
      c.rrect(x, y, w, ROW_H - 4, 8, 0xFF30323F)
      c.rrect(x, y + 12, 3, ROW_H - 28, 1, Theme::ACCENT)
    elsif index == @hot_row
      c.rrect(x, y, w, ROW_H - 4, 8, 0x12FFFFFF)
    end
    c.rrect(x + 10, y + 7, 34, 34, 7, entry.colors[0])
    c.text_center(x + 10, y + 7, 34, 34, current && @playing ? '♫' : '♪', 0xFFFFFFFF, Gfx::BOLD)
    c.text(x + 54, y + 7, entry.title, current ? Theme::TEXT : Gfx.mix(Theme::TEXT, Theme::DIM, 0.4), Gfx::UI)
    c.text(x + 54, y + 26, entry.composer, Theme::DIM, Gfx::SMALL)
    length = clock(song_seconds(entry))
    c.text(x + w - 10 - c.text_w(length, Gfx::SMALL), y + 9, length, Theme::FAINT, Gfx::SMALL)
  end

  # as the synthesizer counts: whole samples per sixteenth note
  def song_seconds(entry) = entry.steps * (synth.sample_rate * 15 / entry.tempo) / synth.sample_rate
end
