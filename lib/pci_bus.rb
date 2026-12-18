# Finding PCI devices on every bus, not only on bus 0. In a virtual machine
# everything sits on bus 0, which is all PCI.find looks at; on a real PC an
# NVMe SSD, and often the network card, sit behind a bridge (a PCI Express
# root port) on a bus of their own. The firmware numbered the buses before
# RubyOS started, so following each bridge to its secondary bus finds them.
#
# A device's location is bus * 256 + device * 8 + function: the number
# PCI.read and PCI.write take.
module PCIBus
  ABSENT = 0xFFFF # the vendor an empty slot answers
  HEADER_TYPE_AT = 0x0C # the third byte; its top bit: a multi-function device
  BUS_NUMBERS_AT = 0x18 # of a bridge: primary, secondary, subordinate bus
  PCI_TO_PCI_BRIDGE = 1 # header type, without the multi-function bit
  MAX_BUSES = 256

  # Every device whose class, subclass and programming interface are
  # these, in the order the buses are walked.
  def self.find_all(base_class, subclass, interface)
    wanted = (base_class << 16) | (subclass << 8) | interface
    found = []
    functions.each do |location|
      found << location if (PCI.read(location, 8) >> 8) == wanted
    end
    found
  end

  # The location of every function there is: bus 0 first, then the buses
  # behind its bridges, each bus once.
  def self.functions
    found = []
    buses = [0]
    seen = Array.new(MAX_BUSES, false)
    seen[0] = true
    index = 0
    while index < buses.size
      functions_on_bus(buses[index], found, buses, seen)
      index += 1
    end
    found
  end

  # adds the bus's functions to found, and the buses behind its bridges to buses
  def self.functions_on_bus(bus, found, buses, seen)
    32.times do |slot|
      first = (bus << 8) | (slot << 3)
      next if (PCI.read(first, 0) & 0xFFFF) == ABSENT

      # A single-function device may answer for all eight functions: only a
      # multi-function one is asked about functions 1 to 7.
      count = header_type(first) & 0x80 == 0 ? 1 : 8
      count.times do |function|
        location = first | function
        next if (PCI.read(location, 0) & 0xFFFF) == ABSENT

        found << location
        add_bus_behind(location, buses, seen)
      end
    end
  end

  def self.header_type(location) = (PCI.read(location, HEADER_TYPE_AT) >> 16) & 0xFF

  def self.add_bus_behind(location, buses, seen)
    return if header_type(location) & 0x7F != PCI_TO_PCI_BRIDGE

    secondary = ((PCI.read(location, BUS_NUMBERS_AT) >> 8) & 0xFF).to_i
    return if secondary == 0 || seen[secondary] # 0: the firmware did not number it

    seen[secondary] = true
    buses << secondary
  end

  # A memory base address register, with its upper half when it is a
  # 64-bit one. 0 for an I/O register, or one the firmware left unset.
  def self.memory_bar(location, number)
    low = PCI.read(location, 0x10 + (number * 4))
    return 0 if low & 1 == 1

    address = low & 0xFFFF_FFF0
    address |= PCI.read(location, 0x14 + (number * 4)) << 32 if (low >> 1) & 3 == 2
    address
  end

  # Memory access and bus mastering (DMA) on, the device's interrupt off:
  # the storage drivers poll, and an interrupt nobody handles must not fire.
  def self.enable_polled(location)
    PCI.write(location, 4, (PCI.read(location, 4) & 0xFFFF) | 0x0406)
  end
end
