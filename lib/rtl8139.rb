# The Realtek RTL8139 network card (QEMU's -device rtl8139), polled: no
# interrupt. The card writes what arrives into one ring of memory, each frame
# behind a header of its status and length, and sends from four buffers that
# take turns.
#
# A frame is an Array of bytes (Integers 0..255), from the destination
# address to the end of the data; the card adds and removes the checksum.
class Rtl8139
  VENDOR = 0x10EC
  DEVICE = 0x8139

  # registers, from the card's I/O base
  MAC_ADDRESS = 0x00
  TRANSMIT_STATUS = 0x10 # four of them, four bytes each
  TRANSMIT_ADDRESS = 0x20 # four as well
  RECEIVE_BUFFER = 0x30
  COMMAND = 0x37
  READ_POINTER = 0x38 # how far the driver has read, minus 16
  INTERRUPT_MASK = 0x3C
  RECEIVE_CONFIG = 0x44
  CONFIG_1 = 0x52

  RESET = 0x10
  RECEIVER_ON = 0x08
  TRANSMITTER_ON = 0x04
  BUFFER_EMPTY = 0x01

  # frames for this card, for everybody and for groups; a frame at the end of
  # the ring runs on past it (WRAP), so it is always in one piece
  ACCEPT_OURS = 0x02
  ACCEPT_MULTICAST = 0x04
  ACCEPT_BROADCAST = 0x08
  WRAP = 0x80

  RING_BYTES = 8192
  RING_ROOM = RING_BYTES + 16 + 1536 # the ring, and room for the frame that runs past it
  HEADER_BYTES = 4
  CHECKSUM_BYTES = 4
  RECEIVED_OK = 0x01

  TRANSMIT_BUFFERS = 4
  TRANSMIT_BUFFER_BYTES = 1792
  TRANSMIT_DONE = 0x2000 # the card has taken the frame out of the buffer
  SHORTEST_FRAME = 60
  LONGEST_FRAME = 1514

  # the card's address, six bytes
  attr_reader :mac

  def initialize
    @device = PCI.find(VENDOR, DEVICE)
    @ports = 0
    @ring = 0
    @read_at = 0
    @transmit_buffers = []
    @next_buffer = 0
    @mac = [0, 0, 0, 0, 0, 0]
    set_up_card if present?
  end

  def present? = @device >= 0

  # the next frame that arrived, or an empty Array
  def receive
    return [] if !present? || HW.hw_inb(@ports + COMMAND) & BUFFER_EMPTY != 0

    header = @ring + @read_at
    status = HW.hw_peek16(header)
    length = HW.hw_peek16(header + 2)
    frame = status & RECEIVED_OK == 0 ? [] : frame_at(header + HEADER_BYTES, length - CHECKSUM_BYTES)
    @read_at = ((@read_at + HEADER_BYTES + length + 3) & ~3) % RING_BYTES
    HW.hw_outw(@ports + READ_POINTER, (@read_at - 16) & 0xFFFF)
    frame
  end

  def transmit(frame)
    return if !present? || frame.size > LONGEST_FRAME

    buffer = @transmit_buffers[@next_buffer]
    length = [frame.size, SHORTEST_FRAME].max
    index = 0
    while index < length
      HW.hw_poke8(buffer + index, index < frame.size ? frame[index] : 0)
      index += 1
    end
    HW.hw_outl(@ports + TRANSMIT_ADDRESS + (@next_buffer * 4), buffer)
    HW.hw_outl(@ports + TRANSMIT_STATUS + (@next_buffer * 4), length)
    wait_until_sent(@next_buffer)
    @next_buffer = (@next_buffer + 1) % TRANSMIT_BUFFERS
  end

  private

  def frame_at(address, length)
    frame = Array.new(length, 0)
    index = 0
    while index < length
      frame[index] = HW.hw_peek8(address + index)
      index += 1
    end
    frame
  end

  # QEMU's card has sent the frame when the write returns; a real one takes a moment
  def wait_until_sent(buffer)
    deadline = HW.hw_ticks + 10
    status = @ports + TRANSMIT_STATUS + (buffer * 4)
    nil while HW.hw_inl(status) & TRANSMIT_DONE == 0 && HW.hw_ticks < deadline
  end

  def set_up_card
    PCI.enable(@device)
    @ports = PCI.bar(@device, 0)
    HW.hw_outb(@ports + CONFIG_1, 0) # power on
    HW.hw_outb(@ports + COMMAND, RESET)
    deadline = HW.hw_ticks + 20
    nil while HW.hw_inb(@ports + COMMAND) & RESET != 0 && HW.hw_ticks < deadline
    @mac = Array.new(6) { |index| HW.hw_inb(@ports + MAC_ADDRESS + index) }
    # hw_dma memory is mapped one to one, so its address is the one the card needs
    @ring = HW.hw_dma(RING_ROOM)
    @transmit_buffers = Array.new(TRANSMIT_BUFFERS) { HW.hw_dma(TRANSMIT_BUFFER_BYTES) }
    HW.hw_outl(@ports + RECEIVE_BUFFER, @ring)
    HW.hw_outw(@ports + INTERRUPT_MASK, 0) # polled
    HW.hw_outl(@ports + RECEIVE_CONFIG, ACCEPT_OURS | ACCEPT_MULTICAST | ACCEPT_BROADCAST | WRAP)
    HW.hw_outb(@ports + COMMAND, RECEIVER_ON | TRANSMITTER_ON)
  end
end
