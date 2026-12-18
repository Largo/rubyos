# The PCI devices on every bus. PCI.find looks at bus 0 only, which is where
# QEMU and VirtualBox put their cards. A modern PC puts most of its devices
# (the network card, an NVMe disk) on buses behind bridges: each PCI Express
# port is a bridge with a bus of its own behind it.
#
# A device is named as in PCI: bus * 256 + device * 8 + function, so PCI.read,
# PCI.enable and the rest work on it unchanged.
module PCIBuses
  BRIDGE = 0x0604 # class and subclass of a PCI-to-PCI bridge
  BUSES = 256

  # every function that answers, bus 0 first, then the buses behind bridges
  def self.devices
    found = []
    buses = [0]
    seen = Array.new(BUSES, false)
    seen[0] = true
    at = 0
    while at < buses.size
      add_bus(buses[at], found, buses, seen)
      at += 1
    end
    found
  end

  # the first device of this vendor with one of the ids and of the class
  # (its upper byte, such as 2 for network cards), or -1
  def self.find(vendor, ids, wanted_class)
    devices.each do |device|
      id = PCI.read(device, 0)
      next unless (id & 0xFFFF) == vendor && ids.include?(id >> 16)
      return device if (PCI.read(device, 8) >> 24) == wanted_class
    end
    -1
  end

  # The address of memory region n. A 64-bit region takes two registers,
  # and firmware may put it above 4 GB. 0 for an I/O region or none.
  def self.memory_address(device, n)
    low = PCI.read(device, 0x10 + (n * 4))
    return 0 if (low & 1) == 1

    address = low & 0xFFFFFFF0
    address |= PCI.read(device, 0x14 + (n * 4)) << 32 if (low & 6) == 4
    address
  end

  # the address of the device's first memory region, or 0
  def self.first_memory_address(device)
    n = 0
    while n < 6
      low = PCI.read(device, 0x10 + (n * 4))
      address = memory_address(device, n)
      return address if address != 0

      n += (low & 7) == 4 ? 2 : 1 # a 64-bit region takes two registers
    end
    0
  end

  # Adds the functions on one bus to found, and the buses behind its bridges
  # to buses. An empty slot answers 0xFFFF; only a device whose header says
  # so has functions 1 to 7.
  def self.add_bus(bus, found, buses, seen)
    slot = 0
    while slot < 32
      first = (bus << 8) | (slot << 3)
      if (PCI.read(first, 0) & 0xFFFF) != 0xFFFF
        functions = (PCI.read(first, 0x0C) >> 16).anybits?(0x80) ? 8 : 1
        add_functions(first, functions, found, buses, seen)
      end
      slot += 1
    end
  end

  def self.add_functions(first, functions, found, buses, seen)
    function = 0
    while function < functions
      device = first + function
      function += 1
      next if (PCI.read(device, 0) & 0xFFFF) == 0xFFFF

      found << device
      next unless (PCI.read(device, 8) >> 16) == BRIDGE

      behind = (PCI.read(device, 0x18) >> 8) & 0xFF
      next if behind == 0 || seen[behind]

      seen[behind] = true
      buses << behind
    end
  end
end
