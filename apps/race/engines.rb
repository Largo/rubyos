# The two engines of the Race app. Both run the same scene file
# (apps/race/mandelbrot.rb, plasma.rb, queens.rb): CompiledEngine calls the
# classes Spinel compiled into the kernel, InterpretedEngine gives the file's
# text to Fluxpinel and calls the interpreter's objects. RaceLane measures either one.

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
# its own: by its bare name the class would be the compiled one. The engine
# holds the interpreter's scene object and calls its methods with
# Fluxpinel.call, which parses nothing. (A console session would do too, but
# a session keeps every line it was ever given: at some hundred lines a
# second that used up all memory in about a minute.)
class InterpretedEngine < RaceEngine
  NAMESPACE = 'RaceInterpreted'.freeze
  # Hands a scene's pixels to the compiled RaceBoard. It is the interpreter
  # that has to make this call: it turns its Array into the kernel's.
  HAND = <<~RUBY.freeze
    class Hand
      def deliver(scene, first, size) = RaceBoard.deliver(scene.pixels[first, size], 0, first, size)
    end
  RUBY

  attr_reader :error, :units

  def initialize(kind)
    super()
    @kind = kind
    @error = ''
    @scene = nil
    @hand = nil
    @units = load_scene
  end

  def label = 'Interpreted by Fluxpinel'

  def load_scene
    scene_class = "#{NAMESPACE}::#{RaceScenes::CLASS_NAMES[@kind]}"
    interpret("module #{NAMESPACE}\n#{RaceScenes.source(@kind)}\n#{HAND}end\n")
    @scene = interpret("#{scene_class}.new(#{RaceScenes::WIDTH}, #{RaceScenes::HEIGHT})")
    @hand = interpret("#{NAMESPACE}::Hand.new")
    ask(@scene, 'units', nil)
  rescue StandardError, ScriptError => e
    stop(e.class.to_s, e.message)
    1
  end

  def interpret(source) = Fluxpinel.eval(source)

  def start(round) = ask(@scene, 'start', [round])
  def advance(count) = ask(@scene, 'advance', [count])
  def solutions = RaceScenes.picture?(@kind) ? 0 : ask(@scene, 'solutions', nil)

  def deliver(first_unit, count)
    return 0 unless RaceScenes.picture?(@kind)

    ask(@hand, 'deliver', [@scene, first_unit * RaceScenes::WIDTH, count * RaceScenes::WIDTH])
  end

  # Calls a method of an object of the interpreter and answers its Integer
  # value; after an error the engine stays stopped and answers 0.
  def ask(object, method, arguments)
    return 0 unless @error.empty?

    Fluxpinel.call(object, method, arguments).to_s.to_i
  rescue Interrupt, StandardError, ScriptError, SystemStackError, NoMemoryError => e
    stop(e.class.to_s, e.message)
    0
  end

  def stop(error_class, message)
    @error = "#{error_class}: #{message}"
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
