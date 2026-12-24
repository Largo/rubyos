# NCM, the Network Control Model: a transfer is a block of up to some
# kilobytes that starts with a header and holds any number of frames. A table
# in the block says where each frame is. RubyOS takes blocks of many frames
# and sends blocks of one. (USB CDC NCM 1.0; the 16-bit form of the blocks,
# which every adapter has.)
class UsbNcmCard < UsbNetworkCard
  # class requests
  GET_BLOCK_PARAMETERS = 0x80
  SET_BLOCK_FORMAT = 0x84
  SET_RECEIVE_SIZE = 0x86
  PARAMETER_BYTES = 28
  FORMAT_32_BIT = 0x02 # among the supported formats

  BLOCK_SIGNATURE = 0x484D434E # "NCMH"
  TABLE_SIGNATURE = 0x304D434E # "NCM0"
  TABLE_WITH_CHECKSUMS = 0x314D434E # "NCM1": four bytes after each frame
  HEADER_BYTES = 12
  TABLE_BYTES = 16 # with one frame and the entry of zeros that ends it
  MOST_TABLES = 32 # in a block; a chain of tables that goes in circles ends here

  def initialize(device, function)
    super
    @sequence = 0
    @table_at = HEADER_BYTES
    @frame_offset = HEADER_BYTES + TABLE_BYTES
  end

  def protocol = 'NCM'

  private

  def prepared? = address_read? && block_layout_agreed?

  # Reads how the adapter wants its blocks laid out, and has it send none
  # that are larger than our buffers.
  def block_layout_agreed?
    return false unless @device.control_done?(FROM_INTERFACE, GET_BLOCK_PARAMETERS, 0, @control.number, PARAMETER_BYTES)

    formats = @device.word(2)
    largest_in = @device.word(4) | (@device.word(6) << 16)
    largest_out = @device.word(16) | (@device.word(18) << 16)
    lay_out(@device.word(20), @device.word(22), @device.word(24))
    longest = @frame_offset + LONGEST_FRAME
    return false if longest > largest_out || longest > UsbBulkMemory::SEND_BYTES

    @device.control_done?(TO_INTERFACE, SET_BLOCK_FORMAT, 0, @control.number, 0) if formats & FORMAT_32_BIT != 0
    largest_in <= UsbBulkMemory::RECEIVE_BYTES || receive_size_set?
  end

  def receive_size_set?
    size = UsbBulkMemory::RECEIVE_BYTES
    @device.control_sent?(TO_INTERFACE, SET_RECEIVE_SIZE, 0, @control.number, [size & 0xFF, size >> 8, 0, 0])
  end

  # The table starts at a multiple of alignment, and a frame where its
  # offset divided by divisor leaves remainder.
  def lay_out(divisor, remainder, alignment)
    alignment = [alignment, 4].max
    divisor = [divisor, 1].max
    @table_at = (HEADER_BYTES + alignment - 1) / alignment * alignment
    @frame_offset = @table_at + TABLE_BYTES
    @frame_offset += (remainder - @frame_offset) % divisor
  end

  def pack(address, frame)
    (0...@frame_offset).step(2) { |offset| HW.hw_poke16(address + offset, 0) }
    length = store_frame(address + @frame_offset, frame)
    HW.hw_poke32(address, BLOCK_SIGNATURE)
    HW.hw_poke16(address + 4, HEADER_BYTES)
    HW.hw_poke16(address + 6, @sequence)
    HW.hw_poke16(address + 8, @frame_offset + length)
    HW.hw_poke16(address + 10, @table_at)
    table = address + @table_at
    HW.hw_poke32(table, TABLE_SIGNATURE)
    HW.hw_poke16(table + 4, TABLE_BYTES)
    HW.hw_poke16(table + 8, @frame_offset)
    HW.hw_poke16(table + 10, length)
    @sequence = (@sequence + 1) & 0xFFFF
    @frame_offset + length
  end

  # Nothing in the block is trusted: every offset is checked against what
  # really came.
  def unpack(address, length)
    return if length < HEADER_BYTES || HW.hw_peek32(address) != BLOCK_SIGNATURE

    table = HW.hw_peek16(address + 10)
    tables = 0
    while table != 0 && table + 8 <= length && tables < MOST_TABLES
      signature = HW.hw_peek32(address + table)
      return if signature != TABLE_SIGNATURE && signature != TABLE_WITH_CHECKSUMS

      unpack_table(address, length, table, signature == TABLE_WITH_CHECKSUMS ? 4 : 0)
      table = HW.hw_peek16(address + table + 6)
      tables += 1
    end
  end

  def unpack_table(address, length, table, checksum_bytes)
    table_end = [table + HW.hw_peek16(address + table + 4), length].min
    entry = table + 8
    while entry + 4 <= table_end
      frame = HW.hw_peek16(address + entry)
      frame_length = HW.hw_peek16(address + entry + 2)
      break if frame == 0 || frame_length == 0

      keep(address + frame, frame_length - checksum_bytes) if frame + frame_length <= length
      entry += 4
    end
  end
end
