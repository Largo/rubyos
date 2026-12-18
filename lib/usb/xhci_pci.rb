# Finding xHCI controllers on PCI. A PC may have several, and they need not
# be on bus 0: AMD chipsets put theirs behind a bridge. PCI.read takes
# bus << 8 | device << 3 | function, so every bus is reachable through it.
module XhciPci
  XHCI_CLASS = 0x0C0330 # serial bus, USB, xHCI
  BUSES = 256
  DEVICES = 32
  MULTI_FUNCTION = 0x80

  # Intel's 7, 8 and 9 series chipsets start with their USB 2 ports wired to
  # the older EHCI controllers; the xHCI driver moves them over.
  SWITCHABLE = [0x1E31, 0x8C31, 0x9C31, 0x8CB1, 0x9CB1].freeze
  USB2_ROUTING = 0xD0
  USB2_ROUTABLE = 0xD4
  USB3_ENABLE = 0xD8
  USB3_ENABLEABLE = 0xDC

  # the PCI addresses of all xHCI controllers
  def self.controllers
    found = []
    BUSES.times do |bus|
      DEVICES.times do |slot|
        first = (bus << 8) | (slot << 3)
        next if PCI.read(first, 0) & 0xFFFF == 0xFFFF

        functions = (PCI.read(first, 0x0C) >> 16) & MULTI_FUNCTION == 0 ? 1 : 8
        functions.times do |function|
          device = first | function
          found << device if xhci?(device)
        end
      end
    end
    found
  end

  def self.xhci?(device) = PCI.read(device, 0) & 0xFFFF != 0xFFFF && PCI.read(device, 8) >> 8 == XHCI_CLASS

  # The controller's registers: base address register 0, which on most
  # controllers is a 64-bit one and may lie above 4 GB.
  def self.memory_base(device)
    low = PCI.read(device, 0x10)
    return 0 if low & 1 != 0 # an I/O port, not memory

    base = low & 0xFFFFFFF0
    base |= PCI.read(device, 0x14) << 32 if (low >> 1) & 3 == 2
    base
  end

  def self.route_ports_here(device)
    id = PCI.read(device, 0)
    return unless id & 0xFFFF == 0x8086 && SWITCHABLE.include?(id >> 16)

    PCI.write(device, USB3_ENABLE, PCI.read(device, USB3_ENABLEABLE))
    PCI.write(device, USB2_ROUTING, PCI.read(device, USB2_ROUTABLE))
  end
end
