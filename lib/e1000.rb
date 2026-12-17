# The Intel 82540EM network card, "e1000": VirtualBox's "Intel PRO/1000 MT
# Desktop" and QEMU's -device e1000. Polled: no interrupt.
#
# The card's registers are in memory. It receives into a ring of descriptors,
# each naming a buffer and saying when the card has filled it, and sends from
# a second ring the same way.
class E1000 < NetworkCard
  VENDOR = 0x8086
  DEVICE = 0x100E
  REGISTER_BYTES = 0x20000

  # registers, from the start of the card's memory
  CONTROL = 0x0000
  EEPROM_READ = 0x0014
  INTERRUPT_MASK_CLEAR = 0x00D8
  RECEIVE_CONTROL = 0x0100
  TRANSMIT_CONTROL = 0x0400
  TRANSMIT_GAP = 0x0410
  RECEIVE_RING = 0x2800 # then its upper half, length, head and tail
  TRANSMIT_RING = 0x3800
  RING_HIGH = 0x04
  RING_BYTES = 0x08
  RING_HEAD = 0x10
  RING_TAIL = 0x18
  MULTICAST_TABLE = 0x5200 # 128 words
  ADDRESS_LOW = 0x5400
  ADDRESS_HIGH = 0x5404

  RESET = 1 << 26
  LINK_UP = 1 << 6
  EEPROM_START = 1
  EEPROM_DONE = 1 << 4
  # receiver on, broadcasts too, 2048-byte buffers, checksum stripped
  RECEIVE_SETTINGS = (1 << 1) | (1 << 15) | (1 << 26)
  # transmitter on, short frames padded, the usual collision settings
  TRANSMIT_SETTINGS = (1 << 1) | (1 << 3) | (0x10 << 4) | (0x40 << 12)
  USUAL_GAP = 0x0060200A

  DESCRIPTOR_BYTES = 16
  BUFFER_BYTES = 2048
  RECEIVE_DESCRIPTORS = 32
  TRANSMIT_DESCRIPTORS = 8
  # in a descriptor: the buffer's address (8 bytes), then
  LENGTH_AT = 8
  COMMAND_AT = 11 # of a transmit descriptor
  STATUS_AT = 12
  ERRORS_AT = 13 # of a receive descriptor
  DONE = 0x01
  WHOLE_FRAME = 0x02
  SEND_WHOLE_FRAME = 0x01 | 0x02 | 0x08 # end of packet, add the checksum, report when done

  def initialize
    super
    @device = PCI.find(VENDOR, DEVICE)
    @registers = 0
    @receive_ring = 0
    @receive_buffers = 0
    @receive_at = 0
    @transmit_ring = 0
    @transmit_buffers = 0
    @transmit_at = 0
    set_up_card if present?
  end

  def name = 'Intel e1000'
  def present? = @device >= 0

  def receive
    return [] unless present?

    descriptor = @receive_ring + (@receive_at * DESCRIPTOR_BYTES)
    status = HW.hw_peek8(descriptor + STATUS_AT)
    return [] if status & DONE == 0

    frame = received_frame(descriptor, status)
    HW.hw_poke8(descriptor + STATUS_AT, 0)
    write(RECEIVE_RING + RING_TAIL, @receive_at) # the card may fill this one again
    @receive_at = (@receive_at + 1) % RECEIVE_DESCRIPTORS
    frame
  end

  def transmit(frame)
    return if !present? || frame.size > LONGEST_FRAME

    descriptor = @transmit_ring + (@transmit_at * DESCRIPTOR_BYTES)
    length = store_frame(@transmit_buffers + (@transmit_at * BUFFER_BYTES), frame)
    HW.hw_poke16(descriptor + LENGTH_AT, length)
    HW.hw_poke8(descriptor + COMMAND_AT, SEND_WHOLE_FRAME)
    HW.hw_poke8(descriptor + STATUS_AT, 0)
    @transmit_at = (@transmit_at + 1) % TRANSMIT_DESCRIPTORS
    write(TRANSMIT_RING + RING_TAIL, @transmit_at)
    wait_until_sent(descriptor)
  end

  private

  def read(register) = HW.hw_peek32(@registers + register)
  def write(register, value) = HW.hw_poke32(@registers + register, value)

  # a frame in several buffers, or one with an error, is dropped
  def received_frame(descriptor, status)
    return [] if status & WHOLE_FRAME == 0 || HW.hw_peek8(descriptor + ERRORS_AT) != 0

    frame_at(@receive_buffers + (@receive_at * BUFFER_BYTES), HW.hw_peek16(descriptor + LENGTH_AT))
  end

  def wait_until_sent(descriptor)
    deadline = HW.hw_ticks + 10
    nil while HW.hw_peek8(descriptor + STATUS_AT) & DONE == 0 && HW.hw_ticks < deadline
  end

  def set_up_card
    PCI.enable(@device)
    @registers = HW.hw_map(PCI.memory_bar(@device), REGISTER_BYTES)
    reset
    @mac = read_address
    128.times { |index| write(MULTICAST_TABLE + (index * 4), 0) }
    set_up_receiving
    set_up_transmitting
  end

  def reset
    write(INTERRUPT_MASK_CLEAR, 0xFFFFFFFF) # polled
    write(CONTROL, read(CONTROL) | RESET)
    deadline = HW.hw_ticks + 20
    nil while read(CONTROL) & RESET != 0 && HW.hw_ticks < deadline
    write(INTERRUPT_MASK_CLEAR, 0xFFFFFFFF)
    write(CONTROL, read(CONTROL) | LINK_UP)
  end

  # The address is in the card's registers after a reset; a card that leaves
  # them empty keeps it in the first three words of its EEPROM.
  def read_address
    low = read(ADDRESS_LOW)
    high = read(ADDRESS_HIGH) & 0xFFFF
    if low == 0 && high == 0
      words = Array.new(3) { |index| eeprom_word(index) }
      low = words[0] | (words[1] << 16)
      high = words[2]
      write(ADDRESS_LOW, low)
      write(ADDRESS_HIGH, high | 0x80000000) # the address is valid
    end
    [low & 0xFF, (low >> 8) & 0xFF, (low >> 16) & 0xFF, (low >> 24) & 0xFF, high & 0xFF, (high >> 8) & 0xFF]
  end

  def eeprom_word(index)
    write(EEPROM_READ, (index << 8) | EEPROM_START)
    deadline = HW.hw_ticks + 10
    nil while read(EEPROM_READ) & EEPROM_DONE == 0 && HW.hw_ticks < deadline
    (read(EEPROM_READ) >> 16) & 0xFFFF
  end

  # hw_dma memory is mapped one to one and zeroed, so its address is the one
  # the card needs
  def set_up_receiving
    @receive_ring = HW.hw_dma(RECEIVE_DESCRIPTORS * DESCRIPTOR_BYTES)
    @receive_buffers = HW.hw_dma(RECEIVE_DESCRIPTORS * BUFFER_BYTES)
    RECEIVE_DESCRIPTORS.times do |index|
      HW.hw_poke64(@receive_ring + (index * DESCRIPTOR_BYTES), @receive_buffers + (index * BUFFER_BYTES))
    end
    point_at_ring(RECEIVE_RING, @receive_ring, RECEIVE_DESCRIPTORS)
    write(RECEIVE_RING + RING_TAIL, RECEIVE_DESCRIPTORS - 1)
    write(RECEIVE_CONTROL, RECEIVE_SETTINGS)
  end

  def set_up_transmitting
    @transmit_ring = HW.hw_dma(TRANSMIT_DESCRIPTORS * DESCRIPTOR_BYTES)
    @transmit_buffers = HW.hw_dma(TRANSMIT_DESCRIPTORS * BUFFER_BYTES)
    TRANSMIT_DESCRIPTORS.times do |index|
      HW.hw_poke64(@transmit_ring + (index * DESCRIPTOR_BYTES), @transmit_buffers + (index * BUFFER_BYTES))
    end
    point_at_ring(TRANSMIT_RING, @transmit_ring, TRANSMIT_DESCRIPTORS)
    write(TRANSMIT_GAP, USUAL_GAP)
    write(TRANSMIT_CONTROL, TRANSMIT_SETTINGS)
  end

  def point_at_ring(register, address, descriptors)
    write(register, address & 0xFFFFFFFF)
    write(register + RING_HIGH, address >> 32)
    write(register + RING_BYTES, descriptors * DESCRIPTOR_BYTES)
    write(register + RING_HEAD, 0)
    write(register + RING_TAIL, 0)
  end
end
