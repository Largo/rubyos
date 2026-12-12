# Tasks and files

# A process is a Fiber; Fiber.yield is the context switch.
class Task
  # busy_ticks: the 10 ms timer ticks that went by inside the task's steps
  attr_reader :pid, :name, :runs, :busy_ticks

  def initialize(pid, name, fiber)
    @pid = pid
    @name = name
    @fiber = fiber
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

class Scheduler
  attr_reader :tasks

  def initialize
    @tasks = []
    @next_pid = 1
  end

  def spawn(name, &body)
    adopt(name, Fiber.new { body.call })
  end

  # a Fiber made elsewhere (irb, an app)
  def adopt(name, fiber)
    @tasks << Task.new(@next_pid, name, fiber)
    @next_pid += 1
    @next_pid - 1
  end

  def kill(pid) = @tasks.reject! { |t| t.pid == pid }

  def run
    loop do
      @tasks.dup.each do |t|
        t.step
      rescue StandardError => e
        Serial.log "task #{t.name}: #{e.class}: #{e.message}"
        kill(t.pid)
      end
      @tasks.select!(&:alive?)
      HW.hw_hlt # sleep until the next interrupt
    end
  end
end

# Files in memory. A class of its own: irb shares the kernel's objects, but
# gets a copy of a plain Hash.
class FileStore
  HELLO = <<~'RUBY'.freeze
    # Press F5 to run
    puts "Hello from RubyOS!"
    3.times { |i| puts "line #{i + 1}" }
  RUBY

  def initialize
    @files = { 'motd' => "Welcome to RubyOS.\nEverything on this screen is drawn by Ruby.",
               'todo' => 'write a disk driver',
               'hello.rb' => HELLO.dup }
  end

  def [](name) = @files[name]
  def read(name) = @files.fetch(name)
  def names = @files.keys.sort
  def exist?(name) = @files.key?(name)

  def []=(name, text)
    @files[name] = text
  end

  def delete(name) = @files.delete(name)
end
