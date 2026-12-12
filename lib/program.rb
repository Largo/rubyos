# Programs: Ruby the user wrote or typed, run by the interpreter in a task
# of its own. The scheduler takes the CPU from such a task every
# hundredth of a second or two (Scheduler#preempt), so the desktop goes on while
# the program runs. The app that started it asks done? in its tick and then
# reads the outcome; what the program prints reaches the app's write as it
# is printed.

# The size of the stack the next Fiber gets, which Ruby has no word for
module FiberStack
  ffi_func :sp_fiber_stack_hint, [:size_t], :void

  TASK_BYTES = 256 << 10 # Spinel's own choice, for the kernel's tasks
  # For a program: the interpreter recurses on the stack as deep as the
  # program does. In the browser the size is fixed (web/kernel-worker.js),
  # and the interpreter has a stack of its own there (wasm/fiber_jspi.c).
  PROGRAM_BYTES = 64 << 20 # as much as the kernel's own stack, used only as far as the program goes

  # a Fiber that calls program.execute, on a stack deep enough for it
  def self.program_fiber(program)
    FiberStack.sp_fiber_stack_hint(PROGRAM_BYTES)
    fiber = Fiber.new { program.execute }
    FiberStack.sp_fiber_stack_hint(TASK_BYTES)
    fiber
  end
end

# A whole source text: F5 in Code, `run FILE` in the Terminal.
class Program
  RUNNING = 0
  FINISHED = 1
  STOPPED = 2 # by Ctrl+C: Interrupt went through the program
  FAILED = 3
  KILLED = 4 # its task was ended (kill, System Monitor) or died of an error nobody may rescue

  # value: what the program's last statement gave, inspected
  # error_class, error_message: of the exception that ended it
  attr_reader :state, :value, :error_class, :error_message

  # sink: the app whose write gets what the program prints
  def initialize(name, source, sink)
    @name = name
    @source = source
    @sink = sink
    @state = RUNNING
    @value = ''
    @error_class = ''
    @error_message = ''
    @started = HW.hw_ticks
    @ended = 0
    @pid = 0
  end

  # makes the task; the program begins in the scheduler's next round
  def start
    @pid = RubyOS.sched.run_interpreted(@name, FiberStack.program_fiber(self), @sink)
    self
  end

  # the task's body
  def execute
    interpret
    @state = FINISHED
  rescue Interrupt => e
    @error_message = e.message
    @state = STOPPED
  # Not Exception itself, but everything user code can raise: a SyntaxError is a
  # ScriptError, deep recursion a SystemStackError, `exit` a SystemExit.
  rescue StandardError, ScriptError, SystemStackError, NoMemoryError, SystemExit, SignalException => e
    @error_class = e.class.to_s
    @error_message = e.message
    @state = FAILED
  ensure
    @ended = HW.hw_ticks
  end

  def interpret
    @value = Fluxpinel.eval(@source).inspect
  end

  def done?
    if @state == RUNNING && !RubyOS.sched.alive?(@pid)
      @state = KILLED
      @ended = HW.hw_ticks
    end
    @state != RUNNING
  end

  # Ctrl+C: the program gets Interrupt at the timer's next alarm
  def stop = RubyOS.sched.stop(@pid)

  # how long it ran or has run so far, in 10 ms ticks
  def ticks = (@state == RUNNING ? HW.hw_ticks : @ended) - @started
end

# One line typed at an irb prompt. The session answers errors and Ctrl+C
# itself: they are in the reply, and the line counts as finished.
class IrbLine < Program
  # reply: the session's answer and the next prompt ("=> 3\nfx> ")
  # session_closed: the line was `exit`
  attr_reader :reply, :session_closed

  def initialize(session, line, sink)
    super('irb', line, sink)
    @session = session
    @reply = ''
    @session_closed = false
  end

  def interpret
    reply = Fluxpinel.feed(@session, @source)
    if reply
      @reply = reply
    else
      @session_closed = true
    end
  # The interpreter answers its own errors. This one it could not: in the
  # browser the stack that overflowed was the one it ran on (wasm/fiber_jspi.c).
  rescue SystemStackError => e
    @reply = "#{e.message} (SystemStackError)\nfx>"
  end
end
