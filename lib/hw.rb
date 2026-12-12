# The hardware, as Ruby sees it: C functions in kernel.c (ffi_func), and the
# small drivers written on top of them.
module HW
  ffi_func :hw_outb,   %i[long long], :void
  ffi_func :hw_inb,    [:long], :long
  ffi_func :hw_outw,   %i[long long], :void
  ffi_func :hw_inw,    [:long], :long
  ffi_func :hw_outl,   %i[long long], :void
  ffi_func :hw_inl,    [:long], :long
  ffi_func :hw_poke8,  %i[long long], :void
  ffi_func :hw_peek8,  [:long], :long
  ffi_func :hw_poke16, %i[long long], :void
  ffi_func :hw_peek16, [:long], :long
  ffi_func :hw_poke32, %i[long long], :void
  ffi_func :hw_peek32, [:long], :long
  ffi_func :hw_poke64, %i[long long], :void
  ffi_func :hw_sti,    [], :void
  ffi_func :hw_hlt,    [], :void
  ffi_func :hw_ticks,  [], :long
  ffi_func :hw_key,    [], :long
  ffi_func :hw_mouse,  [], :long
  ffi_func :hw_map,    %i[long long], :long
  ffi_func :hw_dma,    [:long], :long
  ffi_func :hw_stat,   [:long], :long
  ffi_func :hw_stdout, [], :long
end

# The hardware for irb, which can call compiled methods but not C functions
module Port
  def self.inb(port) = HW.hw_inb(port)
  def self.outb(port, value) = HW.hw_outb(port, value)
  def self.inw(port) = HW.hw_inw(port)
  def self.outw(port, value) = HW.hw_outw(port, value)
  def self.inl(port) = HW.hw_inl(port)
  def self.outl(port, value) = HW.hw_outl(port, value)
  def self.peek32(address) = HW.hw_peek32(address)
  def self.poke32(address, value) = HW.hw_poke32(address, value)
  def self.ticks = HW.hw_ticks
end

# COM1, for the kernel's log. The last lines are also kept in memory, for
# System Monitor.
module Serial
  KEPT_LINES = 200
  @lines = []

  # the newest lines of the log, oldest first
  def self.lines = @lines

  def self.log(text)
    text.split("\n").each { |line| @lines << line }
    @lines.shift while @lines.size > KEPT_LINES
    "#{text}\n".each_byte do |b|
      nil while HW.hw_inb(0x3FD) & 0x20 == 0
      HW.hw_outb(0x3F8, b)
    end
  end
end

module Clock
  def self.cmos(reg)
    HW.hw_outb(0x70, reg)
    v = HW.hw_inb(0x71)
    ((v >> 4) * 10) + (v & 15)
  end

  def self.now
    format('20%02d-%02d-%02d %02d:%02d:%02d', cmos(9), cmos(8), cmos(7), cmos(4), cmos(2), cmos(0))
  end

  def self.hm = format('%02d:%02d', cmos(4), cmos(2))
  def self.hms = format('%02d:%02d:%02d', cmos(4), cmos(2), cmos(0))
  def self.year = 2000 + cmos(9)
  def self.month = cmos(8)
  def self.day = cmos(7)
  def self.hour = cmos(4)
  def self.minute = cmos(2)
  def self.second = cmos(0)
end

module PCI
  NAMES = { 0x80861237 => 'Intel 440FX host bridge', 0x80867000 => 'Intel PIIX3 ISA bridge',
            0x80867010 => 'Intel PIIX3 IDE', 0x80867113 => 'Intel PIIX4 ACPI',
            0x12341111 => 'QEMU standard VGA', 0x8086100e => 'Intel e1000 network',
            0x80862415 => 'Intel AC97 audio' }.freeze

  # a device is dev * 8 + fn on bus 0
  def self.read(device, offset)
    HW.hw_outl(0xCF8, 0x80000000 | (device << 8) | (offset & 0xFC))
    HW.hw_inl(0xCFC)
  end

  def self.write(device, offset, value)
    HW.hw_outl(0xCF8, 0x80000000 | (device << 8) | (offset & 0xFC))
    HW.hw_outl(0xCFC, value)
  end

  # the first device with this vendor and device id, or -1
  def self.find(vendor, id)
    256.times do |d|
      v = read(d, 0)
      return d if (v & 0xFFFF) == vendor && (v >> 16) == id
    end
    -1
  end

  # base address register n (its address; for an I/O BAR, the port)
  def self.bar(device, n)
    v = read(device, 0x10 + (n * 4))
    (v & 1) == 1 ? (v & 0xFFFC) : (v & 0xFFFFFFF0)
  end

  # lets the device answer I/O and memory accesses and do DMA
  def self.enable(device)
    write(device, 4, read(device, 4) | 7)
  end

  def self.scan
    found = []
    256.times do |d|
      id = read(d, 0)
      next if id == 0xFFFFFFFF

      key = ((id & 0xFFFF) << 16) | (id >> 16)
      found << format('00:%02x.%d  %04x:%04x  %s', d >> 3, d & 7, key >> 16, key & 0xFFFF, NAMES.fetch(key, '?'))
    end
    found
  end
end
