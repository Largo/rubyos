# The two engines of the Race app. Both run the same scene file
# (apps/race/mandelbrot.rb, plasma.rb, queens.rb): CompiledEngine calls the
# classes Spinel compiled into the kernel, InterpretedEngine gives the file's
# text to Fluxpinel and asks it to call them. RaceLane measures either one.

# the scenes, by number
module RaceScenes
  MANDELBROT = 0
  PLASMA = 1
  QUEENS = 2
  NAMES = %w[Mandelbrot Plasma Queens].freeze
  CLASS_NAMES = %w[RaceMandelbrot RacePlasma RaceQueens].freeze
  FILE_NAMES = ['apps/race/mandelbrot.rb', 'apps/race/plasma.rb', 'apps/race/queens.rb'].freeze
  ROUND_NAMES = %w[picture picture run].freeze # what one round of a scene makes
  UNIT_NAMES = %w[rows rows squares].freeze # and the units of work in it
  WIDTH = 192
  HEIGHT = 120

  def self.source(kind)
    case kind
    when MANDELBROT then RaceSources::MANDELBROT
    when PLASMA then RaceSources::PLASMA
    else RaceSources::QUEENS
    end
  end

  def self.picture?(kind) = kind != QUEENS
end

# Where a scene's pixels are handed to the app: the frame of the lane that
# is working. The interpreted scene's Array is copied on the way in, so the
# hand-over is kept out of the measured time on both sides.
module RaceBoard
  @frame = [0]

  # @rbs (Array[Integer]) -> void
  def self.frame=(pixels)
    @frame = pixels
  end

  # copies `count` pixels, pixels[from] and on, to the frame at `first`
  # @rbs (Array[Integer], Integer, Integer, Integer) -> Integer
  def self.deliver(pixels, from, first, count)
    frame = @frame
    count = pixels.size - from if count > pixels.size - from
    count = frame.size - first if count > frame.size - first
    index = 0
    while index < count
      frame[first + index] = pixels[from + index]
      index += 1
    end
    count
  end
end

class RaceEngine
  def label = 'Engine'

  # the units of work in one round
  def units = 1

  def start(_round) = 0

  # does `count` more units and answers how many of the round are done
  def advance(_count) = 0

  # copies the pixels of these units to RaceBoard's frame
  def deliver(_first_unit, _count) = 0

  # Queens: the number found so far
  def solutions = 0

  # why the engine stopped, or ''
  def error = ''
end

# The scene as Spinel compiled it. One scene object of each class, so that
# every variable keeps one type; only the chosen one works.
class CompiledEngine < RaceEngine
  def initialize(kind)
    super()
    @kind = kind
    @mandelbrot = RaceMandelbrot.new(RaceScenes::WIDTH, RaceScenes::HEIGHT)
    @plasma = RacePlasma.new(RaceScenes::WIDTH, RaceScenes::HEIGHT)
    @queens = RaceQueens.new(RaceScenes::WIDTH, RaceScenes::HEIGHT)
  end

  def label = 'Compiled by Spinel'

  def units
    case @kind
    when RaceScenes::MANDELBROT then @mandelbrot.units
    when RaceScenes::PLASMA then @plasma.units
    else @queens.units
    end
  end

  def start(round)
    case @kind
    when RaceScenes::MANDELBROT then @mandelbrot.start(round)
    when RaceScenes::PLASMA then @plasma.start(round)
    else @queens.start(round)
    end
  end

  def advance(count)
    case @kind
    when RaceScenes::MANDELBROT then @mandelbrot.advance(count)
    when RaceScenes::PLASMA then @plasma.advance(count)
    else @queens.advance(count)
    end
  end

  def deliver(first_unit, count)
    return 0 unless RaceScenes.picture?(@kind)

    pixels = @kind == RaceScenes::MANDELBROT ? @mandelbrot.pixels : @plasma.pixels
    first = first_unit * RaceScenes::WIDTH
    RaceBoard.deliver(pixels, first, first, count * RaceScenes::WIDTH)
  end

  def solutions = @queens.solutions
end

# The same file, run by Fluxpinel. Its text is evaluated inside a module of
# its own: by its bare name the class would be the compiled one. The scene
# object lives in a console session, as the local variable `scene`.
class InterpretedEngine < RaceEngine
  NAMESPACE = 'RaceInterpreted'.freeze
  VALUE_MARK = '=> '.freeze # how a session's reply starts when the line worked

  attr_reader :error, :units

  def initialize(kind)
    super()
    @kind = kind
    @error = ''
    @session = Fluxpinel.session
    @units = load_scene
  end

  def label = 'Interpreted by Fluxpinel'

  def load_scene
    wrapped = "module #{NAMESPACE}\n#{RaceScenes.source(@kind)}\nend\n"
    Fluxpinel.eval(wrapped)
    scene_class = "#{NAMESPACE}::#{RaceScenes::CLASS_NAMES[@kind]}"
    ask("scene = #{scene_class}.new(#{RaceScenes::WIDTH}, #{RaceScenes::HEIGHT}); scene.units")
  rescue StandardError => e
    @error = "#{e.class}: #{e.message}"
    1
  end

  def start(round) = ask("scene.start(#{round})")
  def advance(count) = ask("scene.advance(#{count})")
  def solutions = RaceScenes.picture?(@kind) ? 0 : ask('scene.solutions')

  def deliver(first_unit, count)
    return 0 unless RaceScenes.picture?(@kind)

    first = first_unit * RaceScenes::WIDTH
    size = count * RaceScenes::WIDTH
    ask("RaceBoard.deliver(scene.pixels[#{first}, #{size}], 0, #{first}, #{size})")
  end

  # Has the session evaluate one line and answers its Integer value; after
  # an error the engine stays stopped and answers 0.
  def ask(line)
    return 0 unless @error.empty?

    reply = Fluxpinel.feed(@session, line)
    return reply.byteslice(VALUE_MARK.bytesize, 24).to_i if reply&.start_with?(VALUE_MARK)

    @error = reply ? reply.lines.first.to_s.strip : 'the session ended'
    0
  end
end

# One side of the race: an engine, the picture it has made so far and the
# time it took. Only the engine's advance is timed, with the timer chip's
# counter (PreciseTime), in slices sized to last about SLICE_MICROS.
class RaceLane
  SLICE_MICROS = 12_000
  TIMES_KEPT = RaceMandelbrot::ZOOM_ROUNDS # after that many rounds the work repeats

  attr_reader :frame, :round, :done, :units, :rounds_done, :spent, :last_time, :last_round, :solutions

  # warm_up: the first round is made twice and its first time thrown away.
  # For the compiled side: in the browser the engine is still optimizing the
  # WebAssembly during the first picture, which took five times as long.
  def initialize(engine, warm_up)
    @engine = engine
    @warming = warm_up
    @units = engine.units
    @frame = Array.new(RaceScenes::WIDTH * RaceScenes::HEIGHT, 0xFF14151C)
    @times = Array.new(TIMES_KEPT, 0) # microseconds of the newest round of each kind
    @round = 0
    @done = 0
    @slice = 1 # units asked for at once
    @spent = 0 # microseconds of this round so far
    @rounds_done = 0
    @last_time = 0 # microseconds of the newest finished round
    @last_round = 0 # and which round that was
    @solutions = 0
    @engine.start(0)
  end

  def label = @engine.label
  def error = @engine.error
  def failed? = !@engine.error.empty?
  def round_finished? = @done >= @units

  # the microseconds the newest round like `round` took; 0: not measured yet
  def time_of(round) = @times[round % TIMES_KEPT]

  # Works for about `budget` microseconds. With one_round the lane stops when
  # a round is complete, so that a fast lane shows every picture it makes.
  def run(budget, one_round)
    started = PreciseTime.micros
    loop do
      next_round if round_finished?
      work_slice
      break if failed? || (one_round && round_finished?)
      break if PreciseTime.micros - started >= budget
    end
  end

  def next_round
    @round += 1
    @done = 0
    @spent = 0
    @engine.start(@round)
  end

  def work_slice
    count = @slice
    count = @units - @done if count > @units - @done
    before = PreciseTime.micros
    done = @engine.advance(count).to_i
    elapsed = PreciseTime.micros - before
    return if failed?

    @spent += elapsed > 0 ? elapsed : 1 # 0 would read as "not measured"
    RaceBoard.frame = @frame
    @engine.deliver(@done, done - @done)
    @done = done
    resize_slice(elapsed)
    finish_round if round_finished?
  end

  def resize_slice(elapsed)
    if elapsed < SLICE_MICROS / 2
      @slice *= 2 if @slice < @units
    elsif elapsed > SLICE_MICROS * 2 && @slice > 1
      @slice /= 2
    end
  end

  def finish_round
    if @warming
      @warming = false
      @done = 0
      @spent = 0
      @engine.start(@round)
      return
    end

    @times[@round % TIMES_KEPT] = @spent
    @last_time = @spent
    @last_round = @round
    @rounds_done += 1
    @solutions = @engine.solutions
  end
end
