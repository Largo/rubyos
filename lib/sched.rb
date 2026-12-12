# Tasks

# A process is a Fiber; Fiber.yield is the context switch.
class Task
  # busy_ticks: the 10 ms timer ticks that went by inside the task's steps
  # sink: the app that gets what the task prints (nil: RubyOS.stdout_sink)
  attr_reader :pid, :name, :runs, :interpreted, :busy_ticks, :sink
  # stop_asked: the timer's next alarm raises Interrupt in the task (Scheduler#stop)
  # alarms: the timer's alarms since the task got the CPU
  attr_accessor :stop_asked, :alarms

  # interpreted: the task runs Ruby in Fluxpinel (a program, an irb line, irb's
  # spawn). The timer can take the CPU from it and Ctrl+C can stop it.
  def initialize(pid, name, fiber, interpreted, sink)
    @pid = pid
    @name = name
    @fiber = fiber
    @interpreted = interpreted
    @sink = sink
    @stop_asked = false
    @alarms = 0
    @runs = 0
    @busy_ticks = 0
  end

  def step
    @runs += 1
    @alarms = 0
    started = HW.hw_ticks
    @fiber.resume
    @busy_ticks += HW.hw_ticks - started
  end

  def alive? = @fiber.alive?

  # false inside a Fiber or an Enumerator the task's program made itself
  def on_own_fiber? = Fiber.current.equal?(@fiber)
end

# What a trap's block needs from Spinel's runtime to give the CPU away: the
# runtime keeps a signal to itself while its block runs, and nothing in Ruby
# says "the block is not done, but go on without it".
module TrapContext
  ffi_func :sp_sched_trap_leave, [], :void
  ffi_func :sp_sched_trap_enter, [], :void
  ffi_func :sp_sig_unblock, %i[int int], :void
  ffi_func :sp_sig_proc_left, [:int], :void

  ALARM = 14 # SIGALRM

  # The other tasks get their alarms, and are not "inside a trap", while this one waits.
  def self.yield_fiber
    TrapContext.sp_sched_trap_leave
    TrapContext.sp_sig_unblock(ALARM, 0)
    TrapContext.sp_sig_proc_left(ALARM)
    Fiber.yield
    TrapContext.sp_sched_trap_enter
  end
end

# A message at the top of the screen, painted at once: while a program holds
# the CPU no frame is drawn. The window manager's next frame paints over it.
module Banner
  TOP = 16
  HEIGHT = 40

  def self.show(window_manager, back, framebuffer, text)
    width = back.text_w(text) + 40
    left = (back.w - width) / 2
    back.noclip
    back.rrect(left, TOP, width, HEIGHT, 10, 0xF0202232)
    back.fill(left, TOP + 10, 3, 20, Theme::YELLOW)
    back.text(left + 20, TOP + 12, text, Theme::TEXT, Gfx::UI)
    Display.present(back, framebuffer, left, TOP, width, HEIGHT)
    window_manager.damage(left, TOP, width, HEIGHT)
  end
end

# Compiled tasks are cooperative: one runs until it calls Fiber.yield, and
# compiled code that never does cannot be stopped. Interpreted tasks are
# preempted: the timer's alarm reaches the interpreter between two steps of
# the program (Fluxpinel::STOP_TRAP), and there the task either gets Interrupt
# (stop, Ctrl+C) or yields its Fiber when its time slice is over (preempt).
# So the switch happens where the interpreter is at rest, as if the program
# had called Fiber.yield itself, and needs no saved registers.
class Scheduler
  attr_reader :tasks

  # A slice ends at the task's second alarm (10 to 20 ms). Not at the first:
  # that one may have been waiting since before the task got the CPU.
  ALARMS_PER_SLICE = 2

  # ticks an interpreted task may run before Ctrl+C means "stop it" and not "copy"
  PATIENCE = 50
  # ticks a program may hold the desktop before the screen says how to stop it
  NOTICE_AFTER = 200
  BUSY_NOTICE = 'A program is running. Ctrl+C stops it.'.freeze

  def initialize
    @tasks = []
    @next_pid = 1
    @interpreter_depth = 0
    @live_depth = 0
    @live_call_started = 0
    @trap_set = false
    @stoppable_task = false
    @step_started = 0
    @program_started = 0
    @notice_shown = false
    @current = nil # the task whose step runs
    @preempted = false # a task lost the CPU in this round and wants it back
  end

  def spawn(name, &body)
    add(name, Fiber.new { body.call }, false, nil)
  end

  # A Fiber made by interpreted code (irb's spawn). It prints where the task
  # that made it prints.
  def adopt(name, fiber)
    maker = @current
    add(name, fiber, true, maker ? maker.sink : RubyOS.stdout_sink)
  end

  # a Fiber that calls the interpreter (Program); sink gets what it prints
  def run_interpreted(name, fiber, sink)
    set_stop_trap
    add(name, fiber, true, sink)
  end

  def add(name, fiber, interpreted, sink)
    @tasks << Task.new(@next_pid, name, fiber, interpreted, sink)
    @next_pid += 1
    @next_pid - 1
  end

  def alive?(pid) = @tasks.any? { |t| t.pid == pid }

  # Ctrl+C for an interpreted task: Interrupt is raised in it at the next alarm
  def stop(pid)
    @tasks.each { |t| t.stop_asked = true if t.pid == pid && t.interpreted }
  end

  # true inside an interpreted task: code there may wait with Fiber.yield
  def in_interpreted_task?
    task = @current
    !task.nil? && task.interpreted && task.on_own_fiber?
  end

  # the desktop draws everything, the disk task saves the files, the net task runs the network: they stay
  SYSTEM_TASKS = %w[desktop disk net].freeze

  def kill(pid) = @tasks.reject! { |t| t.pid == pid && !SYSTEM_TASKS.include?(t.name) }

  # around a program the interpreter runs for an app (Fluxpinel.run)
  def enter_interpreter
    set_stop_trap
    watch_from(HW.hw_ticks) if @interpreter_depth == 0
    @interpreter_depth += 1
  end

  def leave_interpreter
    @interpreter_depth -= 1
  end

  # Around a call into a live app (LiveApp): short as a rule, so Ctrl+C
  # stays "copy" until the call has run for PATIENCE ticks.
  def enter_live_call
    set_stop_trap
    if @live_depth == 0
      @live_call_started = HW.hw_ticks
      watch_from(@live_call_started) if @interpreter_depth == 0
    end
    @live_depth += 1
  end

  def leave_live_call
    @live_depth -= 1
  end

  # the trap is the interpreter's: set before the first program, it stays
  def set_stop_trap
    return if @trap_set

    @trap_set = true
    Fluxpinel.eval(Fluxpinel::STOP_TRAP)
  end

  # Asked by the interpreter at every alarm. A task that was asked to stop
  # stops here. Otherwise, when a program holds the CPU all the same (a
  # program an app runs inside its own step, or one inside a Fiber of its
  # own making), nobody polls the keyboard: this reads ahead for Ctrl+C then,
  # and the other keys wait for the window manager.
  def stop_requested?
    task = @current
    if task&.stop_asked
      task.stop_asked = false
      return true
    end
    return false unless stoppable_now?

    show_busy_notice
    RubyOS.wm.interrupt_key?
  end

  def stoppable_now?
    return true if @interpreter_depth > 0
    return HW.hw_ticks - @live_call_started > PATIENCE if @live_depth > 0

    @stoppable_task && HW.hw_ticks - @step_started > PATIENCE
  end

  def watch_from(ticks)
    @program_started = ticks
    @notice_shown = false
  end

  # once per program: the desktop is frozen, so say why and what helps
  def show_busy_notice
    return if @notice_shown || HW.hw_ticks - @program_started < NOTICE_AFTER

    @notice_shown = true
    RubyOS.wm.announce(BUSY_NOTICE)
  end

  # Asked by the interpreter at every alarm, after stop_requested?: the end of
  # the time slice of an interpreted task. The task waits in here until the
  # scheduler's next round. Not inside a Fiber the program made: Fiber.yield
  # there would hand a value to the program's own resume.
  def preempt
    task = @current
    return if task.nil? || !task.interpreted

    task.alarms += 1
    return if task.alarms < ALARMS_PER_SLICE || !task.on_own_fiber?

    @preempted = true
    TrapContext.yield_fiber
  end

  def run
    loop do
      @preempted = false
      @tasks.dup.each do |t|
        step(t)
      # an Interrupt (Ctrl+C) is a SignalException, not a StandardError
      rescue StandardError, SignalException => e
        Serial.log "task #{t.name}: #{e.class}: #{e.message}"
        kill(t.pid)
      end
      @tasks.select!(&:alive?)
      HW.hw_hlt unless @preempted # sleep until the next interrupt
    end
  end

  def step(task)
    @current = task
    @stoppable_task = task.interpreted
    @step_started = HW.hw_ticks
    watch_from(@step_started) if task.interpreted
    task.step
  ensure
    @current = nil
    @stoppable_task = false
    deliver_output(task) if task.interpreted
  end

  # what the task printed in this step goes to its own sink
  def deliver_output(task)
    sink = task.sink
    return if sink.nil?

    shared_sink = RubyOS.stdout_sink
    RubyOS.stdout_sink = sink
    RubyOS.wm.drain_stdout
    RubyOS.stdout_sink = shared_sink
  end
end
