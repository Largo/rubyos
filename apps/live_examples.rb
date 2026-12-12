# The live apps a new disk starts with: Ruby the interpreter runs, in
# windows of the compiled desktop (lib/live.rb). Open one in Code, press F5.
module LiveExamples
  SCRIBBLE = <<~'RUBY'.freeze
    # A live app. F5 opens it in a window of its own; the interpreter runs it.
    # Change something and press F5 again: the open window goes on with it.
    # `install scribble.rb` in the Terminal puts it into the start menu.
    class Scribble < App
      COLORS = [Theme::ACCENT, Theme::BLUE, Theme::GREEN, Theme::YELLOW].freeze

      def title = "Scribble — #{@strokes.size} #{@strokes.size == 1 ? 'stroke' : 'strokes'}"
      def icon_glyph = '~'
      def icon_color = 0xFF0EA5E9
      def initial_size = [520, 360]

      def initialize
        super
        @strokes = [] # each one: its color, then x and y of every point
        @color = 0
      end

      def mouse(event)
        case event.kind
        when 'down' then @strokes << [COLORS[@color], event.x, event.y]
        when 'drag' then @strokes[-1]&.push(event.x, event.y)
        else return
        end
        invalidate
      end

      def key(event)
        case event.char
        when 'c' then @strokes.clear
        when ' ' then @color = (@color + 1) % COLORS.size
        end
        invalidate
      end

      def draw(canvas)
        canvas.clear(Theme::WINDOW)
        @strokes.each { |stroke| draw_stroke(canvas, stroke) }
        canvas.fill(0, height - 30, width, 30, Theme::PANEL)
        canvas.circle(20, height - 15, 7, COLORS[@color])
        canvas.text(36, height - 23, 'Drag to draw   Space: next color   C: clear', Theme::DIM, Gfx::SMALL)
      end

      def draw_stroke(canvas, stroke)
        color = stroke[0]
        canvas.circle(stroke[1], stroke[2], 2, color)
        index = 3
        while index < stroke.size - 1
          canvas.line(stroke[index - 2], stroke[index - 1], stroke[index], stroke[index + 1], color)
          index += 2
        end
      end
    end
  RUBY

  ORBITS = <<~'RUBY'.freeze
    # A sketch. F5 opens its window; draw(canvas, time) runs for every frame,
    # time in seconds. Then change a number and stop typing: the window follows.
    RUBIES = 7
    SPEED = 1.5

    def draw(canvas, time)
      canvas.clear(0xFF14151C)
      inside = mouse_x && mouse_x >= 0
      centre_x = inside ? mouse_x : width / 2
      centre_y = inside ? mouse_y : height / 2
      RUBIES.times do |index|
        angle = (time * SPEED) + (index * 2 * Math::PI / RUBIES)
        reach = 90 + (30 * Math.sin((time * 2) + index))
        x = centre_x + (Math.cos(angle) * reach)
        y = centre_y + (Math.sin(angle) * reach)
        canvas.line(centre_x, centre_y, x, y, 0x50FFFFFF)
        canvas.circle(x, y, 12, Gfx.mix(Theme.accent, Theme::YELLOW, index.to_f / RUBIES))
      end
      canvas.text(12, height - 24, "#{RUBIES} rubies, #{time.round(1)} s", Theme::DIM, Gfx::SMALL)
    end
  RUBY

  FILES = { 'scribble.rb' => SCRIBBLE, 'orbits.rb' => ORBITS }.freeze

  # writes the examples that are not there (any more); → what it did
  def self.restore
    missing = FILES.keys.reject { |name| RubyOS.files.exist?(name) }
    missing.each { |name| RubyOS.files[name] = FILES[name].dup }
    missing.empty? ? 'The examples are all there: scribble.rb, orbits.rb' : "Wrote #{missing.join(', ')}"
  end
end
