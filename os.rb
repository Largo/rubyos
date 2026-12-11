# RubyOS: drivers, scheduler, file system and shell in Ruby, compiled by Spinel.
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
  def initialize(screen, scheduler, files)
    @screen = screen
    @sched = scheduler
    @files = files
  end

  def prompt
    @screen.color = 0x0C
    @screen.print("ruby> ")
    @screen.color = 0x07
  end

  def run(line)
    cmd, *args = line.split(" ")
    case cmd
    when nil then return
    when "help" then @screen.puts "help ps kill spawn mem lspci date ls cat write grep fib churn raise clear reboot"
    when "ps" then @sched.tasks.each { |t| @screen.puts format("%3d  %-10s %6d runs", t.pid, t.name, t.runs) }
    when "kill" then @sched.kill(args[0].to_i)
    when "spawn" then spawn_primes
    when "mem"
      @screen.puts format("%d MB RAM, %d KB in use, %d page faults, GC ran %d times",
                          HW.hw_stat(0) >> 20, HW.hw_stat(1) >> 10, HW.hw_stat(2), GC.count)
    when "lspci" then PCI.scan.each { |l| @screen.puts l }
    when "date" then @screen.puts Clock.now
    when "ls" then @files.sort.each { |name, body| @screen.puts format("%6d  %s", body.bytesize, name) }
    when "cat" then @screen.puts @files.fetch(args[0].to_s)
    when "write" then @files[args[0].to_s] = args.drop(1).join(" ")
    when "grep"
      re = Regexp.new(args[0].to_s)
      @files.each { |name, body| body.each_line { |l| @screen.puts "#{name}: #{l.chomp}" if re.match?(l) } }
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

# --- boot: remap the PIC to vectors 32+, unmask timer + keyboard, 100 Hz PIT
[[0x20, 0x11], [0xA0, 0x11], [0x21, 32], [0xA1, 40], [0x21, 4], [0xA1, 2],
 [0x21, 1], [0xA1, 1], [0x21, 0xFC], [0xA1, 0xFF]].each { |port, v| HW.hw_outb(port, v) }
divisor = 1_193_182 / 100
HW.hw_outb(0x43, 0x36)
HW.hw_outb(0x40, divisor & 0xFF)
HW.hw_outb(0x40, divisor >> 8)
HW.hw_sti

puts "RubyOS: kernel up" # Kernel#puts goes to the serial port
screen = Screen.new
keyboard = Keyboard.new
sched = Scheduler.new
files = { "motd" => "Welcome to RubyOS.\nEverything on this screen is drawn by Ruby.", "todo" => "write a disk driver" }
shell = Shell.new(screen, sched, files)

sched.spawn("clock") do
  loop do
    up = HW.hw_ticks / 100
    screen.status(" RubyOS   #{Clock.now}   up #{up}s   #{sched.tasks.size} tasks")
    Fiber.yield
  end
end

sched.spawn("shell") do
  screen.puts files["motd"]
  screen.puts "Type help."
  shell.prompt
  line = +""
  loop do
    while (b = keyboard.read) != 0
      if b == 10
        screen.puts
        puts "shell: #{line}"
        shell.run(line)
        line = +""
        shell.prompt
      elsif b == 8
        unless line.empty?
          line.chop!
          screen.print("\b")
        end
      elsif b >= 32
        line << b.chr
        screen.print(b.chr)
      end
    end
    Fiber.yield
  end
end

sched.run
