# Tasks

# A process is a Fiber; Fiber.yield is the context switch.
class Task
  # busy_ticks: the 10 ms timer ticks that went by inside the task's steps
  attr_reader :pid, :name, :runs, :interpreted, :busy_ticks

  # interpreted: the Fiber was made by Fluxpinel (irb's spawn), so Ctrl+C can stop it
  def initialize(pid, name, fiber, interpreted)
    @pid = pid
    @name = name
    @fiber = fiber
    @interpreted = interpreted
    @runs = 0
    @busy_ticks = 0
  end

  def step
    @runs += 1
    started = HW.hw_ticks
    @fiber.resume
    @busy_ticks += HW.hw_ticks - started
  end

  def alive? = @fiber.alive?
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

# Scheduling is cooperative: a task runs until it calls Fiber.yield. Compiled
# code that never does cannot be stopped. Interpreted code can: the interpreter
# asks stop_requested? a few times a second (Fluxpinel::STOP_TRAP) and raises
# Interrupt in the program when Ctrl+C was pressed.
class Scheduler
  attr_reader :tasks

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
  end

  def spawn(name, &body)
    add(name, Fiber.new { body.call }, false)
  end

  # a Fiber made by interpreted code (irb's spawn)
  def adopt(name, fiber) = add(name, fiber, true)

  def add(name, fiber, interpreted)
    @tasks << Task.new(@next_pid, name, fiber, interpreted)
    @next_pid += 1
    @next_pid - 1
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

  # Asked by the interpreter while it runs. Nobody polls the keyboard then, so
  # this reads ahead for Ctrl+C; the other keys wait for the window manager.
  def stop_requested?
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

  def run
    loop do
      @tasks.dup.each do |t|
        step(t)
      # an Interrupt (Ctrl+C) is a SignalException, not a StandardError
      rescue StandardError, SignalException => e
        Serial.log "task #{t.name}: #{e.class}: #{e.message}"
        kill(t.pid)
      end
      @tasks.select!(&:alive?)
      HW.hw_hlt # sleep until the next interrupt
    end
  end

  def step(task)
    @stoppable_task = task.interpreted
    @step_started = HW.hw_ticks
    watch_from(@step_started) if task.interpreted
    task.step
  ensure
    @stoppable_task = false
  end
end
