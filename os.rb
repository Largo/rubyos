# RubyOS: drivers, scheduler, file system and shell in Ruby, compiled by Spinel.
# The shell's irb command is Fluxpinel, an interpreter in the same image and on
# the same heap, so a line typed there works on the running kernel's objects.
require_relative "fluxpinel"

module HW
  ffi_func :hw_outb,   [:long, :long], :void
  ffi_func :hw_inb,    [:long], :long
  ffi_func :hw_outl,   [:long, :long], :void
  ffi_func :hw_inl,    [:long], :long
  ffi_func :hw_poke16, [:long, :long], :void
  ffi_func :hw_peek16, [:long], :long
  ffi_func :hw_sti,    [], :void
  ffi_func :hw_hlt,    [], :void
  ffi_func :hw_ticks,  [], :long
  ffi_func :hw_key,    [], :long
  ffi_func :hw_stat,   [:long], :long
  ffi_func :hw_stdout, [], :long
end

# The hardware for irb, which can call compiled methods but not C functions
module Port
  def self.inb(port) = HW.hw_inb(port)
  def self.outb(port, value) = HW.hw_outb(port, value)
  def self.peek16(address) = HW.hw_peek16(address)
  def self.poke16(address, value) = HW.hw_poke16(address, value)
  def self.ticks = HW.hw_ticks
end

# COM1, for the kernel's log
module Serial
  def self.log(text)
    (text + "\n").each_byte do |b|
      nil while HW.hw_inb(0x3FD) & 0x20 == 0
      HW.hw_outb(0x3F8, b)
    end
  end
end

# VGA text mode: 80x25 cells of (attribute << 8 | char) at 0xB8000
class Screen
  BASE = 0xB8000
  COLS = 80
  ROWS = 25

  def initialize
    @row = 1
    @col = 0
    @color = 0x07
    (1...ROWS).each { |r| clear_row(r) }
  end

  attr_writer :color

  def clear_row(r)
    COLS.times { |c| HW.hw_poke16(BASE + (r * COLS + c) * 2, 0x0720) }
  end

  def clear
    (1...ROWS).each { |r| clear_row(r) }
    @row = 1
    @col = 0
    cursor
  end

  def status(text)
    text.ljust(COLS)[0, COLS].each_byte.with_index { |b, c| HW.hw_poke16(BASE + c * 2, 0x4F00 | b) }
  end

  def print(text)
    text.each_byte { |b| put(b) }
    cursor
  end

  # what puts and print wrote: the C side only collects the bytes
  def drain_stdout
    b = HW.hw_stdout
    return if b < 0
    while b >= 0
      put(b)
      b = HW.hw_stdout
    end
    cursor
  end

  def puts(text = "") = print(text + "\n")

  def put(b)
    if b == 10
      newline
    elsif b == 8
      return if @col == 0
      @col -= 1
      HW.hw_poke16(BASE + (@row * COLS + @col) * 2, 0x0720)
    else
      HW.hw_poke16(BASE + (@row * COLS + @col) * 2, (@color << 8) | b)
      @col += 1
      newline if @col == COLS
    end
  end

  def newline
    @col = 0
    @row += 1
    return if @row < ROWS
    (COLS...(COLS * (ROWS - 1))).each do |i|
      HW.hw_poke16(BASE + i * 2, HW.hw_peek16(BASE + (i + COLS) * 2))
    end
    clear_row(ROWS - 1)
    @row = ROWS - 1
  end

  def cursor
    pos = @row * COLS + @col
    HW.hw_outb(0x3D4, 14)
    HW.hw_outb(0x3D5, pos >> 8)
    HW.hw_outb(0x3D4, 15)
    HW.hw_outb(0x3D5, pos & 0xFF)
  end
end

# PS/2 keyboard, scancode set 1, US layout
class Keyboard
  PLAIN = "\0\e1234567890-=\b\tqwertyuiop[]\n\0asdfghjkl;'`\0\\zxcvbnm,./\0*\0 "
  SHIFT = "\0\e!@\#$%^&*()_+\b\tQWERTYUIOP{}\n\0ASDFGHJKL:\"~\0|ZXCVBNM<>?\0*\0 "

  def initialize
    @plain = PLAIN.bytes
    @shifted = SHIFT.bytes
    @shift = false
  end

  def read # => a byte, or 0 when there is nothing
    code = HW.hw_key
    return 0 if code < 0
    case code
    when 0x2A, 0x36 then @shift = true
    when 0xAA, 0xB6 then @shift = false
    else
      return (@shift ? @shifted : @plain)[code] if code < @plain.size
    end
    0
  end
end

module Clock
  def self.cmos(reg)
    HW.hw_outb(0x70, reg)
    v = HW.hw_inb(0x71)
    (v >> 4) * 10 + (v & 15)
  end

  def self.now
    format("20%02d-%02d-%02d %02d:%02d:%02d", cmos(9), cmos(8), cmos(7), cmos(4), cmos(2), cmos(0))
  end
end

module PCI
  NAMES = { 0x80861237 => "Intel 440FX host bridge", 0x80867000 => "Intel PIIX3 ISA bridge",
            0x80867010 => "Intel PIIX3 IDE", 0x80867113 => "Intel PIIX4 ACPI",
            0x12341111 => "QEMU standard VGA", 0x8086100e => "Intel e1000 network" }

  def self.scan
    found = []
    32.times do |dev|
      8.times do |fn|
        HW.hw_outl(0xCF8, 0x80000000 | (dev << 11) | (fn << 8))
        id = HW.hw_inl(0xCFC)
        next if id == 0xFFFFFFFF
        key = ((id & 0xFFFF) << 16) | (id >> 16)
        found << format("00:%02x.%d  %04x:%04x  %s", dev, fn, key >> 16, key & 0xFFFF, NAMES.fetch(key, "?"))
      end
    end
    found
  end
end

# A process is a Fiber; Fiber.yield is the context switch.
class Task
  attr_reader :pid, :name, :runs

  def initialize(pid, name, fiber)
    @pid = pid
    @name = name
    @fiber = fiber
    @runs = 0
  end

  def step
    @runs += 1
    @fiber.resume
  end

  def alive? = @fiber.alive?
end

# Files in memory. A class of its own: irb shares the kernel's objects, but
# gets a copy of a plain Hash.
class FileStore
  def initialize
    @files = { "motd" => "Welcome to RubyOS.\nEverything on this screen is drawn by Ruby.",
               "todo" => "write a disk driver" }
  end

  def [](name) = @files[name]
  def read(name) = @files.fetch(name)
  def names = @files.keys.sort

  def []=(name, text)
    @files[name] = text
  end

  def delete(name) = @files.delete(name)
end

class Scheduler
  attr_reader :tasks

  def initialize
    @tasks = []
    @next_pid = 1
  end

  def spawn(name, &body)
    @tasks << Task.new(@next_pid, name, Fiber.new { body.call })
    @next_pid += 1
    @next_pid - 1
  end

  # a Fiber made by irb
  def adopt(name, fiber)
    @tasks << Task.new(@next_pid, name, fiber)
    @next_pid += 1
    @next_pid - 1
  end

  def kill(pid) = @tasks.reject! { |t| t.pid == pid }

  def run
    loop do
      @tasks.dup.each { |t| t.step }
      @tasks.select! { |t| t.alive? }
      HW.hw_hlt # sleep until the next interrupt
    end
  end
end

class Shell
  # Interpreted: irb's helpers. A task is a Fiber, as in the kernel.
  IRB_PRELUDE = <<~'RUBY'
    def screen = RubyOS.screen
    def files = RubyOS.files
    def ps = RubyOS.sched.tasks.each { |t| puts "#{t.pid}  #{t.name}  #{t.runs} runs" }.size
    def kill(pid) = (RubyOS.sched.kill(pid); nil)

    def spawn(name = "irb task", &block)
      RubyOS.sched.adopt(name, Fiber.new do
        block.call
      rescue Exception => e
        puts "[#{name}] #{e.class}: #{e.message}"
      end)
    end

    # let the other tasks run for a while (inside spawn)
    def pause(seconds)
      till = Port.ticks + (seconds * 100).to_i
      Fiber.yield while Port.ticks < till
    end
  RUBY

  def initialize(screen, scheduler, files)
    @screen = screen
    @sched = scheduler
    @files = files
    @irb = false
    @session = nil
  end

  def prompt
    return if @irb
    @screen.color = 0x0C
    @screen.print("ruby> ")
    @screen.color = 0x07
  end

  def start_irb
    unless @session
      Fluxpinel.eval(IRB_PRELUDE)
      @session = Fluxpinel.session
    end
    @irb = true
    @screen.puts "Fluxpinel. Try: files, screen, ps, spawn, Port. To leave: exit"
    irb_reply("fx> ")
  end

  def feed_irb(line)
    reply = Fluxpinel.feed(@session, line)
    @screen.drain_stdout
    if reply
      irb_reply(reply)
    else
      @irb = false
      @session = nil
    end
  end

  # "=> value\nfx> ": the answer, then the next prompt in red
  def irb_reply(reply)
    at = reply.rindex("\n")
    @screen.print(reply[0, at + 1]) if at
    @screen.color = 0x0C
    @screen.print(at ? reply[at + 1, reply.size] : reply)
    @screen.color = 0x07
  end

  def run(line)
    return feed_irb(line) if @irb
    cmd, *args = line.split(" ")
    case cmd
    when nil then return
    when "help" then @screen.puts "help irb ps kill spawn mem lspci date ls cat write grep fib churn raise clear reboot"
    when "irb" then start_irb
    when "ps" then @sched.tasks.each { |t| @screen.puts format("%3d  %-10s %6d runs", t.pid, t.name, t.runs) }
    when "kill" then @sched.kill(args[0].to_i)
    when "spawn" then spawn_primes
    when "mem"
      @screen.puts format("%d MB RAM, %d KB in use, %d page faults, GC ran %d times",
                          HW.hw_stat(0) >> 20, HW.hw_stat(1) >> 10, HW.hw_stat(2), GC.count)
    when "lspci" then PCI.scan.each { |l| @screen.puts l }
    when "date" then @screen.puts Clock.now
    when "ls" then @files.names.each { |name| @screen.puts format("%6d  %s", @files.read(name).bytesize, name) }
    when "cat" then @screen.puts @files.read(args[0].to_s)
    when "write" then @files[args[0].to_s] = args.drop(1).join(" ")
    when "grep"
      re = Regexp.new(args[0].to_s)
      @files.names.each { |name| @files.read(name).each_line { |l| @screen.puts "#{name}: #{l.chomp}" if re.match?(l) } }
    when "fib" then @screen.puts fib(args[0].to_i).to_s
    when "churn" # allocate far more than the RAM we have; only a working GC survives
      total = 0
      400_000.times { |i| total += ("x" * 2000 + i.to_s).bytesize }
      @screen.puts "allocated #{total >> 20} MB"
    when "raise" then raise ArgumentError, "raised in ring 0"
    when "clear" then @screen.clear
    when "reboot" then HW.hw_outb(0x64, 0xFE)
    else @screen.puts "#{cmd}: command not found"
    end
  rescue => e
    @screen.color = 0x0E
    @screen.puts "#{e.class}: #{e.message}"
    @screen.color = 0x07
  end

  def fib(n) = n < 2 ? n : fib(n - 1) + fib(n - 2)

  def spawn_primes
    pid = @sched.spawn("primes") do
      n = 2
      count = 0
      while count < 2000
        count += 1 if (2..Integer.sqrt(n)).none? { |d| n % d == 0 }
        n += 1
        Fiber.yield if n % 50 == 0
      end
      @screen.puts "\n[primes] the 2000th prime is #{n - 1}"
      prompt
    end
    @screen.puts "started pid #{pid}"
  end
end

module RubyOS
  def self.screen = @screen
  def self.sched = @sched
  def self.files = @files

  # Fluxpinel starts first and then calls this: the kernel's entry
  def self.main(args)
    # remap the PIC to vectors 32+, unmask timer and keyboard, 100 Hz PIT
    [[0x20, 0x11], [0xA0, 0x11], [0x21, 32], [0xA1, 40], [0x21, 4], [0xA1, 2],
     [0x21, 1], [0xA1, 1], [0x21, 0xFC], [0xA1, 0xFF]].each { |port, v| HW.hw_outb(port, v) }
    divisor = 1_193_182 / 100
    HW.hw_outb(0x43, 0x36)
    HW.hw_outb(0x40, divisor & 0xFF)
    HW.hw_outb(0x40, divisor >> 8)
    HW.hw_sti

    Serial.log "RubyOS: kernel up"
    @screen = Screen.new
    @sched = Scheduler.new
    @files = FileStore.new
    @sched.spawn("clock") { clock_task }
    @sched.spawn("shell") { shell_task }
    @sched.run
  end

  def self.clock_task
    loop do
      @screen.status(" RubyOS   #{Clock.now}   up #{HW.hw_ticks / 100}s   #{@sched.tasks.size} tasks")
      @screen.drain_stdout
      Fiber.yield
    end
  end

  def self.shell_task
    shell = Shell.new(@screen, @sched, @files)
    keyboard = Keyboard.new
    @screen.puts @files.read("motd")
    @screen.puts "Type help, or irb for a live Ruby prompt."
    shell.prompt
    line = +""
    loop do
      while (b = keyboard.read) != 0
        if b == 10
          @screen.puts
          Serial.log "shell: #{line}"
          shell.run(line)
          line = +""
          shell.prompt
        elsif b == 8
          unless line.empty?
            line.chop!
            @screen.print("\b")
          end
        elsif b >= 32
          line << b.chr
          @screen.print(b.chr)
        end
      end
      Fiber.yield
    end
  end
end
