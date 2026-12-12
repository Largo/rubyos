# Weather: the weather of a place, asked from wttr.in over RubyOS's own
# network stack (lib/net): a DNS lookup, a TCP connection and an HTTP
# request, all in Ruby. Type a place and press Enter, or click one below
# the field; F5 asks again.
class Weather < App
  PLACES = %w[Zürich Miyazaki Tokyo Reykjavik Sydney].freeze
  # what the service knows a place by, when that is not its name
  QUERIES = %w[Zuerich Miyazaki Tokyo Reykjavik Sydney].freeze
  # place, weather, temperature, felt temperature, humidity, wind, pressure, sunrise, sunset, time there
  FORMAT = '%l|%C|%t|%f|%h|%w|%P|%S|%s|%T'.freeze
  FIELDS = 10
  CONDITION = 1
  TEMPERATURE = 2
  SUNRISE = 7
  SUNSET = 8
  TIME_THERE = 9
  TILE_NAMES = ['Feels like', 'Humidity', 'Wind', 'Pressure', 'Sunrise', 'Sunset', 'Time there', 'Answer took'].freeze
  TILES_IN_A_ROW = 4
  MARGIN = 16
  FIELD_H = 36
  BUTTON_W = 96
  CHIPS_TOP = MARGIN + FIELD_H + 12
  CHIP_H = 28
  CHIP_GAP = 8
  SKY_TOP = CHIPS_TOP + CHIP_H + 14
  SKY_H = 150
  TILES_TOP = SKY_TOP + SKY_H + 12
  TILE_H = 56
  TILE_GAP = 8

  def title = 'Weather'
  def icon_glyph = '☀'
  def icon_color = 0xFF0EA5E9
  def initial_size = [580, 440]

  def initialize
    super
    @field = TextField.new(PLACES[0], 40)
    @field.select_all
    @place = ''
    @report = []
    @request = nil
    @problem = ''
    @asked_at = 0
    @answer_ms = 0
    @hover = ''
    @asked_once = false
  end

  # ---- asking ----

  # asks as soon as the machine has an address; then follows the request
  def tick
    net = RubyOS.net
    if !@asked_once && net.up?
      @asked_once = true
      ask(@field.text)
    end
    take_answer if !@request.nil? && @request.done?
  end

  def ask(place)
    place = place.strip
    return if place.empty?
    return show_problem('This machine has no network card.') unless RubyOS.net.present?
    return show_problem('The network has no address yet.') unless RubyOS.net.up?

    @request&.cancel
    @place = place
    @problem = ''
    @asked_at = Port.ticks
    request = HttpRequest.new(RubyOS.net, WeatherReport.address(query_for(place), FORMAT))
    RubyOS.net.start(request)
    @request = request
    invalidate
  end

  def query_for(place)
    index = PLACES.index(place)
    index.nil? ? place : QUERIES[index]
  end

  def take_answer
    request = @request
    @request = nil
    @answer_ms = (Port.ticks - @asked_at) * 10
    report = WeatherReport.line(request.body).split('|').map(&:strip)
    if request.failed? then show_problem(request.error)
    elsif request.status != 200 then show_problem("wttr.in does not know “#{@place}” (HTTP #{request.status}).")
    elsif report.size < FIELDS then show_problem('wttr.in sent an answer this app cannot read.')
    else @report = report
    end
    invalidate
  end

  def show_problem(text)
    @problem = text
    @report = []
    invalidate
  end

  def asking? = !@request.nil?
  def shown? = !@report.empty?

  # ---- drawing ----

  def draw(canvas)
    canvas.clear(Theme::WINDOW)
    @field.draw(canvas, MARGIN, MARGIN, field_w, FIELD_H, focused: true, placeholder: 'A place')
    canvas.button(show_button_x, MARGIN, BUTTON_W, FIELD_H, 'Show', hot: @hover == 'Show', primary: true)
    draw_chips(canvas)
    draw_sky(canvas)
    draw_tiles(canvas) if shown?
    draw_footer(canvas)
  end

  def field_w = width - (2 * MARGIN) - BUTTON_W - 8
  def show_button_x = width - MARGIN - BUTTON_W

  # the places to click, each as wide as its name
  def chips
    x = MARGIN
    PLACES.map do |place|
      chip_w = Gfx.text_width(place, Gfx::UI) + 24
      rect = [place, x, CHIPS_TOP, chip_w]
      x += chip_w + CHIP_GAP
      rect
    end
  end

  def draw_chips(canvas)
    chips.each do |place, x, y, chip_w|
      chosen = place == @place
      canvas.rrect(x, y, chip_w, CHIP_H, CHIP_H / 2, chosen ? Theme.accent : Theme::FIELD)
      canvas.rrect(x, y, chip_w, CHIP_H, CHIP_H / 2, 0x18FFFFFF) if @hover == place && !chosen
      canvas.text_center(x, y, chip_w, CHIP_H, place, chosen ? 0xFFFFFFFF : Theme::TEXT)
    end
  end

  def kind = shown? ? WeatherIcon.kind(@report[CONDITION]) : 'cloudy'

  # dark between sunset and sunrise, by the clock of the place
  def night?
    return false unless shown?

    now = minutes(@report[TIME_THERE])
    now < minutes(@report[SUNRISE]) || now >= minutes(@report[SUNSET])
  end

  # "16:35:17" as minutes since midnight
  def minutes(time) = (time[0, 2].to_i * 60) + time[3, 2].to_i

  # the sky of the place, with the picture, the temperature and the weather in words
  def draw_sky(canvas)
    sky_w = width - (2 * MARGIN)
    top, bottom = WeatherIcon.sky(kind, night?)
    canvas.rrect(MARGIN, SKY_TOP, sky_w, SKY_H, 12, bottom)
    canvas.rrect(MARGIN, SKY_TOP, sky_w, SKY_H - 12, 12, top)
    canvas.grad(MARGIN, SKY_TOP + 12, sky_w, SKY_H - 24, top, bottom)
    return draw_weather(canvas, Gfx.mix256(top, bottom, 128)) if shown?

    canvas.text_center(MARGIN, SKY_TOP, sky_w, SKY_H, sky_message, 0xFFFFFFFF, Gfx::BOLD)
  end

  def sky_message
    return "Asking wttr.in about #{@place}…" if asking?
    return @problem unless @problem.empty?

    RubyOS.net.present? ? 'Waiting for a network address…' : 'This machine has no network card.'
  end

  def draw_weather(canvas, sky)
    WeatherIcon.draw(canvas, kind, night?, MARGIN + 92, SKY_TOP + (SKY_H / 2), sky)
    text_x = MARGIN + 190
    room = width - MARGIN - text_x - 12
    canvas.text(text_x, SKY_TOP + 14, @report[TEMPERATURE].delete('+'), 0xFFFFFFFF, Gfx::HUGE)
    UI.text_fit(canvas, text_x, SKY_TOP + 84, @report[CONDITION], room, 0xFFFFFFFF, Gfx::TITLE)
    UI.text_fit(canvas, text_x, SKY_TOP + 116, @place, room, 0xD0FFFFFF, Gfx::UI)
  end

  def tile_values
    @report[3, 4] + [@report[SUNRISE][0, 5], @report[SUNSET][0, 5], @report[TIME_THERE][0, 5], "#{@answer_ms} ms"]
  end

  def draw_tiles(canvas)
    tile_w = (width - (2 * MARGIN) - ((TILES_IN_A_ROW - 1) * TILE_GAP)) / TILES_IN_A_ROW
    tile_values.each_with_index do |value, index|
      x = MARGIN + ((index % TILES_IN_A_ROW) * (tile_w + TILE_GAP))
      y = TILES_TOP + ((index / TILES_IN_A_ROW) * (TILE_H + TILE_GAP))
      canvas.rrect(x, y, tile_w, TILE_H, 10, Theme::PANEL)
      UI.text_fit(canvas, x + 12, y + 8, TILE_NAMES[index], tile_w - 24, Theme::DIM, Gfx::SMALL)
      UI.text_fit(canvas, x + 12, y + 27, value.delete('+'), tile_w - 24, Theme::TEXT, Gfx::BOLD)
    end
  end

  # where the answer came from, so that nobody takes it for a picture
  def draw_footer(canvas)
    net = RubyOS.net
    text = 'No network.'
    if net.up?
      text = "From wttr.in, over this system's own TCP/IP in Ruby: " \
             "#{net.frames_in} frames in, #{net.frames_out} out. F5 asks again."
    end
    UI.text_fit(canvas, MARGIN, height - 24, text, width - (2 * MARGIN), Theme::FAINT, Gfx::SMALL)
  end

  # ---- mouse and keys ----

  def mouse(event)
    case event.kind
    when 'move' then hover(label_at(event.x, event.y))
    when 'leave' then hover('')
    when 'down' then press(label_at(event.x, event.y))
    end
  end

  def hover(label)
    return if label == @hover

    @hover = label
    invalidate
  end

  # 'Show', the place of a chip, or ''
  def label_at(x, y)
    return 'Show' if UI.inside?([show_button_x, MARGIN, BUTTON_W, FIELD_H], x, y)

    chips.each { |place, left, top, chip_w| return place if UI.inside?([left, top, chip_w, CHIP_H], x, y) }
    ''
  end

  def press(label)
    return if label.empty?

    @field.text = label unless label == 'Show'
    ask(@field.text)
  end

  # Enter and F5 ask; every other key goes to the field
  def key(event)
    if %w[enter f5].include?(event.name)
      ask(@field.text)
    elsif @field.key(event)
      invalidate
    end
  end

  def closed
    @request&.cancel
  end
end
