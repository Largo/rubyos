# RNDIS, Microsoft's protocol for USB network adapters, and what most Android
# phones speak when they share their connection ("USB tethering"). Messages
# go to the adapter and come back as control transfers; every frame has a
# header of 44 bytes in front. (Microsoft's [MS-RNDIS].)
class UsbRndisCard < UsbNetworkCard
  # class requests: a message to the adapter, and the answer
  SEND_MESSAGE = 0x00
  GET_ANSWER = 0x01
  ANSWER_BYTES = 1024
  ANSWER_READY = 0x01 # what the interrupt endpoint says first when a message waits
  TRIES = 50 # for an answer, a tick or two apart

  # messages; an answer has the message's number and the top bit
  PACKET = 1
  INITIALIZE = 2
  QUERY = 4
  SET = 5
  STATUS = 7
  ANSWER = 0x80000000

  # what can be asked and set
  PERMANENT_ADDRESS = 0x01010101
  PACKET_FILTER = 0x0001010E
  FILTER_DIRECTED_AND_BROADCAST = 0x01 | 0x08
  # states in a STATUS message
  MEDIA_CONNECTED = 0x4001000B
  MEDIA_LOST = 0x4001000C

  PACKET_HEADER = 44
  ADDRESS_ROOM = 48 # some adapters want room for the answer in the question

  def initialize(device, function)
    super
    @request = 0
  end

  def protocol = 'RNDIS'

  private

  def prepared?
    version_and_size = [1, 0, UsbBulkMemory::RECEIVE_BYTES]
    return false unless answered?(INITIALIZE, version_and_size, 0)
    # the largest transfer it takes
    return false if long(36) < PACKET_HEADER + LONGEST_FRAME
    return false unless answered?(QUERY, [PERMANENT_ADDRESS, ADDRESS_ROOM, 20, 0], ADDRESS_ROOM)

    address_taken?
  end

  # the adapter starts to pass frames on when it gets a filter
  def frames_accepted?
    answered?(SET, [PACKET_FILTER, 4, 20, 0, FILTER_DIRECTED_AND_BROADCAST], 0)
  end

  # offsets in an answer count from its third word
  def address_taken?
    length = long(16)
    offset = long(20) + 8
    return false if length < 6 || offset + 6 > ANSWER_BYTES

    @mac = Array.new(6) { |index| @device.byte(offset + index) }
    true
  end

  def long(offset) = @device.word(offset) | (@device.word(offset + 2) << 16)

  # Sends a message of these words (after its type, length and number), with
  # room bytes of zeros at the end, and waits for a good answer to it.
  def answered?(type, words, room)
    @request += 1
    message = [type, 12 + (words.size * 4) + room, @request].concat(words)
    bytes = []
    message.each { |word| 4.times { |index| bytes << ((word >> (8 * index)) & 0xFF) } }
    room.times { bytes << 0 }
    return false unless @device.control_sent?(TO_INTERFACE, SEND_MESSAGE, 0, @control.number, bytes)

    TRIES.times do
      return long(12) == 0 if answer_read? && long(0) == (type | ANSWER) && long(8) == @request

      pause = HW.hw_ticks + 2
      nil while HW.hw_ticks < pause
    end
    false
  end

  # The first message that waits, in the controller's buffer. An adapter
  # with none sends nothing, so the last one is wiped out first.
  def answer_read?
    HW.hw_poke32(@device.controller.buffer, 0)
    @device.control_done?(FROM_INTERFACE, GET_ANSWER, 0, @control.number, ANSWER_BYTES)
  end

  def notice(bytes)
    return if bytes.size < 8 || bytes[0] != ANSWER_READY || !answer_read? || long(0) != STATUS

    link_is(CONNECTED) if long(8) == MEDIA_CONNECTED
    link_is(LOST) if long(8) == MEDIA_LOST
  end

  def pack(address, frame)
    (0...PACKET_HEADER).step(4) { |offset| HW.hw_poke32(address + offset, 0) }
    length = store_frame(address + PACKET_HEADER, frame)
    HW.hw_poke32(address, PACKET)
    HW.hw_poke32(address + 4, PACKET_HEADER + length)
    HW.hw_poke32(address + 8, PACKET_HEADER - 8)
    HW.hw_poke32(address + 12, length)
    PACKET_HEADER + length
  end

  # one packet after the other
  def unpack(address, length)
    at = 0
    while at + PACKET_HEADER <= length && HW.hw_peek32(address + at) == PACKET
      message_length = HW.hw_peek32(address + at + 4)
      frame = at + 8 + HW.hw_peek32(address + at + 8)
      frame_length = HW.hw_peek32(address + at + 12)
      break if message_length < PACKET_HEADER || at + message_length > length

      keep(address + frame, frame_length) if frame + frame_length <= at + message_length
      at += message_length
    end
  end
end
