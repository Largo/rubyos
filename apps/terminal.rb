# Terminal: the shell, and irb on the running kernel (Fluxpinel)
class Terminal < App
  # Interpreted: irb's helpers. A task is a Fiber, as in the kernel.
  IRB_PRELUDE = <<~'RUBY'.freeze
    def wm = RubyOS.wm
    def files = RubyOS.files
    def ps = RubyOS.sched.tasks.each { |t| puts "#{t.pid}  #{t.name}  #{t.runs} runs" }.size
    def kill(pid) = (RubyOS.sched.kill(pid); nil)
    def open_app(name) = (RubyOS.launch(name); nil)
    def notify(text) = (RubyOS.wm.notify(text); nil)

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

  def title = @irb ? 'Terminal — irb' : 'Terminal'
  def icon_glyph = '>_'
  def icon_color = 0xFF2E3440
  def initial_size = [720, 440]

  COMMANDS = %w[help irb open ps kill spawn mem lspci date ls cat write grep fib churn raise clear reboot].freeze

  def initialize
    super
    @lines = []
    @colors = []
    @line = +''
    @irb = false
    @session = nil
    @prompt = 'ruby> '
    @scroll = 0
    @blink = 0
    @open = false
    puts_line(RubyOS.files.read('motd'), Theme::DIM) if RubyOS.files.exist?('motd') # it can be deleted for good now
    puts_line('Type help, or irb for a live Ruby prompt.', Theme::DIM)
  end

  def cell_h = 18

  def puts_line(text, color = Theme::TEXT)
    @open = false
    text.split("\n", -1).each do |l|
      @lines << l
      @colors << color
    end
    while @lines.size > 600
      @lines.shift
      @colors.shift
    end
    @scroll = 0
    invalidate
  end

  # what puts printed (Kernel#puts goes to the stdout queue); a line
  # without its newline stays open for the next write
  def write(text)
    parts = text.split("\n", -1)
    parts.each_with_index do |p, i|
      if i == 0 && @open && !@lines.empty?
        @lines[-1] = @lines[-1] + p
      else
        @lines << p
        @colors << Theme::TEXT
      end
    end
    @open = !text.end_with?("\n")
    unless @open
      @lines.pop
      @colors.pop
    end
    @scroll = 0
    invalidate
  end

  def draw(c)
    c.clear(0xFF101118)
    rows = (c.h - 16) / cell_h
    all = @lines.size + 1
    first = [all - rows - @scroll, 0].max
    y = 8
    i = first
    while i < @lines.size && y < c.h - cell_h
      c.text(12, y, @lines[i], @colors[i], Gfx::MONO)
      y += cell_h
      i += 1
    end
    return unless @scroll == 0

    x = c.text(12, y, @prompt, Theme::ACCENT, Gfx::MONO)
    x = c.text(x, y, @line, Theme::TEXT, Gfx::MONO)
    c.fill(x + 1, y + 2, 8, cell_h - 3, @blink < 15 ? 0xC0E8E9F0 : 0x30E8E9F0) if RubyOS.wm.focused == window
  end

  def tick
    @blink = (@blink + 1) % 30
    invalidate if @blink == 0 || @blink == 15
  end

  def mouse(e)
    return unless e.kind == 'wheel'

    @scroll = (@scroll - (e.wheel * 3)).clamp(0, [@lines.size, 0].max)
    invalidate
  end

  def key(e)
    case e.name
    when 'enter'
      line = @line
      @line = +''
      @lines << (@prompt + line)
      @colors << Theme::DIM
      Serial.log "shell: #{line}"
      RubyOS.stdout_sink = self
      @open = false
      @irb ? feed_irb(line) : run(line)
    when 'backspace' then @line.chop!
    when 'pgup' then @scroll = [@scroll + 10, @lines.size].min
    when 'pgdn' then @scroll = [@scroll - 10, 0].max
    else
      @line << e.char unless e.char.empty? || e.char == "\t"
    end
    @blink = 0
    invalidate
  end

  def start_irb
    unless @session
      Fluxpinel.eval(IRB_PRELUDE)
      @session = Fluxpinel.session
    end
    @irb = true
    @prompt = 'fx> '
    puts_line('Fluxpinel. Try: files, wm.notify("hi"), ps, spawn, open_app("Terminal"), Port. exit leaves.', Theme::DIM)
  end

  def feed_irb(line)
    reply = Fluxpinel.run_line(@session, line)
    RubyOS.wm.drain_stdout
    if reply
      at = reply.rindex("\n")
      puts_line(reply_text(reply[0, at]), reply_color(reply)) if at && at > 0
      @prompt = "#{at ? reply[at + 1, reply.size] : reply} "
      @prompt = @prompt.sub('  ', ' ')
    else
      @irb = false
      @session = nil
      @prompt = 'ruby> '
    end
  end

  # an error reads "message (Class)"; Ctrl+C reads as in irb
  def reply_text(text) = Fluxpinel.stopped?(text) ? "^C  Interrupt: #{Fluxpinel::STOPPED}" : text

  def reply_color(reply)
    reply.include?('Error') || Fluxpinel.stopped?(reply) ? Theme::YELLOW : Theme::GREEN
  end

  def run(line)
    command, *args = line.split
    return if command.nil?

    ran_system?(command, args) || ran_files?(command, args) || ran_demo?(command, args) ||
      puts_line("#{command}: command not found", Theme::YELLOW)
  rescue StandardError => e
    puts_line("#{e.class}: #{e.message}", Theme::YELLOW)
  end

  # each ran_*? runs the command and returns true when it knew the command
  def ran_system?(command, args)
    case command
    when 'help' then puts_line(COMMANDS.join(' '))
    when 'irb' then start_irb
    when 'open' then RubyOS.launch(args.join(' '))
    when 'ps' then RubyOS.sched.tasks.each { |t| puts_line(format('%3d  %-12s %7d runs', t.pid, t.name, t.runs)) }
    when 'kill' then RubyOS.sched.kill(args[0].to_i)
    when 'mem' then show_memory
    when 'lspci' then PCI.scan.each { |device| puts_line(device) }
    when 'date' then puts_line(Clock.now)
    when 'clear' then clear
    when 'reboot' then RubyOS.reboot
    else return false
    end
    true
  end

  def ran_files?(command, args)
    files = RubyOS.files
    case command
    when 'ls' then files.names.each { |name| puts_line(format('%6d  %s', files.read(name).bytesize, name)) }
    when 'cat' then puts_line(files.read(args[0].to_s))
    when 'write' then files[args[0].to_s] = args.drop(1).join(' ')
    when 'grep' then grep(Regexp.new(args[0].to_s))
    else return false
    end
    true
  end

  def ran_demo?(command, args)
    case command
    when 'spawn' then spawn_primes
    when 'fib' then puts_line(fib(args[0].to_i).to_s)
    when 'churn' then churn
    when 'raise' then raise ArgumentError, 'raised in ring 0'
    else return false
    end
    true
  end

  def show_memory
    puts_line(format('%d MB RAM, %d KB in use, %d page faults, GC ran %d times',
                     HW.hw_stat(0) >> 20, HW.hw_stat(1) >> 10, HW.hw_stat(2), GC.count))
  end

  def clear
    @lines = []
    @colors = []
  end

  def grep(pattern)
    RubyOS.files.names.each do |name|
      RubyOS.files.read(name).each_line { |l| puts_line("#{name}: #{l.chomp}") if pattern.match?(l) }
    end
  end

  # allocates about 800 MB in small strings to exercise the garbage collector
  def churn
    total = 0
    400_000.times { |i| total += (('x' * 2000) + i.to_s).bytesize }
    puts_line("allocated #{total >> 20} MB")
  end

  def fib(n) = n < 2 ? n : fib(n - 1) + fib(n - 2)

  def spawn_primes
    term = self
    pid = RubyOS.sched.spawn('primes') do
      n = 2
      count = 0
      while count < 2000
        count += 1 if (2..Integer.sqrt(n)).none? { |d| n % d == 0 }
        n += 1
        Fiber.yield if n % 50 == 0
      end
      term.puts_line("[primes] the 2000th prime is #{n - 1}", Theme::GREEN)
    end
    puts_line("started pid #{pid}")
  end
end
