# ruby tools/protection_check.rb [KERNEL] : checks the kernel's memory protection
# (protect_kernel in kernel.c) in QEMU, which must be installed on this computer.
# KERNEL is build/rubyos.elf unless given.
#
# It boots to the desktop and reads the page tables from QEMU's monitor: no
# memory may be both writable and executable, only the code may be executable,
# and address 0 must not be mapped. Then it breaks each rule once, in a machine
# of its own: QEMU's debugger interface puts a few instructions where the
# kernel is running, and the kernel must stop with the right message.
require 'socket'
require 'tmpdir'

KERNEL = File.expand_path(ARGV.fetch(0, File.join(__dir__, '../build/rubyos.elf')))
DESKTOP_WAIT = Integer(ENV.fetch('BOOT_WAIT', '60')) # seconds until the desktop runs and tasks have used the heap
LOG_WAIT = 60 # seconds until the kernel's first lines are in the log
CODE_START = 0x200000 # kernel.ld

# One emulated PC with its log, its monitor and its debugger interface
class Machine
  def initialize(directory, name)
    @log = File.join(directory, "#{name}.log")
    @monitor_path = File.join(directory, "#{name}.monitor")
    @debugger_path = File.join(directory, "#{name}.debugger")
    @pid = spawn('qemu-system-x86_64', '-m', '512', '-kernel', KERNEL, '-vga', 'std', '-display', 'none',
                 '-serial', "file:#{@log}", '-no-reboot',
                 '-monitor', "unix:#{@monitor_path},server=on,wait=off",
                 '-chardev', "socket,id=debugger,path=#{@debugger_path},server=on,wait=off", '-gdb', 'chardev:debugger')
  end

  def log = File.exist?(@log) ? File.binread(@log) : ''

  # waits until the log matches; false when it has not after some seconds
  def logged?(pattern, seconds)
    deadline = Time.now + seconds
    sleep 0.1 until log.match?(pattern) || Time.now > deadline
    log.match?(pattern)
  end

  # what the monitor answers to one command
  def monitor(command)
    UNIXSocket.open(@monitor_path) do |socket|
      read_prompt(socket)
      socket.write("#{command}\n")
      read_prompt(socket)
    end
  end

  # stops the machine, writes instructions over the ones it was about to run, and lets it go on
  def run_instructions(bytes)
    UNIXSocket.open(@debugger_path) do |socket|
      ask(socket, '?')
      ask(socket, format('M%x,%x:%s', CODE_START, bytes.bytesize, bytes.unpack1('H*')))
      ask(socket, "P10=#{[CODE_START].pack('Q<').unpack1('H*')}") # register 16 is rip
      send_packet(socket, 'c')
      sleep 1
    end
  end

  def stop
    Process.kill('KILL', @pid)
    Process.wait(@pid)
  end

  private

  def read_prompt(socket)
    text = +''
    text << socket.readpartial(65_536) until text.end_with?('(qemu) ')
    text
  end

  def send_packet(socket, text) = socket.write(format('$%s#%02x', text, text.sum & 0xFF))

  # one command of the debugger protocol, and its answer
  def ask(socket, text)
    send_packet(socket, text)
    answer = socket.gets('#')
    socket.read(2) # the checksum
    socket.write('+')
    raise "the debugger interface refused #{text}: #{answer}" if answer.include?('$E')

    answer
  end
end

# One line of the monitor's "info tlb": a page of 4 KB or 2 MB and its flags
Page = Struct.new(:address, :flags) do
  def size = flags[2] == 'P' ? 0x200000 : 0x1000
  def finish = address + size
  # X stands for the no-execute bit
  def executable? = flags[0] != 'X'
  def writable? = flags[-1] == 'W'
end

def pages(machine)
  lines = machine.monitor('info tlb').scan(/^(\h{16}): \h{16} ([-A-Z]{9})/)
  lines.map { |address, flags| Page.new(address.hex, flags) }
end

@failures = 0
def check(what, passed, detail = '')
  @failures += 1 unless passed
  puts "#{passed ? 'ok  ' : 'FAIL'} #{what}#{" (#{detail})" unless detail.empty?}"
end

def check_page_tables(pages)
  both = pages.select { |page| page.executable? && page.writable? }
  check('no memory is writable and executable', both.empty?, "#{pages.size} pages, #{both.size} are both")
  check('address 0 is not mapped', pages.none? { |page| page.address == 0 })
  code = pages.select(&:executable?)
  one_piece = code.each_cons(2).all? { |page, following| page.finish == following.address }
  check('only the code is executable', code.any? && code.first.address == CODE_START && one_piece,
        code.empty? ? 'nothing is' : format('%x to %x', code.first.address, code.last.finish))
end

# x86 instructions that go to an address with: a read, a write, a jump
def access(kind, address)
  "\x48\xB8".b + [address].pack('Q<') + { read: "\x8B\x00", write: "\x89\x00", jump: "\xFF\xE0" }.fetch(kind).b
end

def check_fault(directory, what, kind, address, message)
  machine = Machine.new(directory, what.tr(' ', '-'))
  machine.logged?(/kernel: memory protection|timer/, LOG_WAIT)
  sleep 5 # until Ruby runs, with the kernel's fault handlers in place
  machine.run_instructions(access(kind, address))
  stopped = machine.logged?(/PANIC.*\n/, 10)
  panic = machine.log[/PANIC.*/].to_s
  expected = "page fault at #{format('%016x', address)}"
  [what, stopped && panic.include?(expected) && panic.include?(message), panic.empty? ? 'nothing stopped it' : panic]
ensure
  machine&.stop
end

Dir.mktmpdir do |directory|
  desktop = Machine.new(directory, 'desktop')
  begin
    sleep DESKTOP_WAIT
    check('the desktop runs', !desktop.log.include?('PANIC'), desktop.log[/PANIC.*/].to_s)
    mapped = pages(desktop)
  ensure
    desktop.stop
  end
  check_page_tables(mapped)

  data = mapped.select { |page| page.address > CODE_START && page.writable? }.map(&:address).min
  constants = mapped.find { |page| page.address > CODE_START && !page.executable? && !page.writable? }&.address
  faults = [['reading address 0', :read, 0, 'null pointer'],
            ['writing to code', :write, CODE_START + 0x1000, 'read-only'],
            ['writing to constants', :write, constants || data, 'read-only'],
            ['executing data', :jump, data, 'not code']]
  faults.map { |fault| Thread.new { check_fault(directory, *fault) } }.each do |thread|
    what, passed, detail = thread.value
    check("#{what} stops the kernel", passed, detail)
  end
end
exit(@failures == 0)
