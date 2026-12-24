# Tests of the USB network adapters' protocols on the host's Ruby:
#   ruby test/usb_network_test.rb
# The adapter is a pretend device on memory kept in a Hash. Whole transfers
# over a USB controller are tested in QEMU (tools/wifi-check-qemu.sh).
require 'minitest/autorun'

module HW
  @memory = Hash.new(0)
  @ticks = 0

  class << self
    attr_accessor :ticks
  end

  def self.hw_ticks = @ticks += 1
  def self.hw_dma(_length) = 0x100000
  def self.hw_poke8(address, value) = @memory[address] = value & 0xFF
  def self.hw_peek8(address) = @memory[address]
  def self.peek(address, bytes) = (0...bytes).sum { |index| @memory[address + index] << (8 * index) }
  def self.poke(address, value, bytes) = bytes.times { |index| hw_poke8(address + index, value >> (8 * index)) }
  def self.hw_peek16(address) = peek(address, 2)
  def self.hw_peek32(address) = peek(address, 4)
  def self.hw_poke16(address, value) = poke(address, value, 2)
  def self.hw_poke32(address, value) = poke(address, value, 4)
  def self.hw_poke64(address, value) = poke(address, value, 8)
end

module Serial
  def self.log(_text) = nil
end

require_relative '../lib/network_card'
require_relative '../lib/usb/usb_memory'
require_relative '../lib/usb/xhci_rings'
require_relative '../lib/usb/usb_device'
require_relative '../lib/usb/usb_hid'
require_relative '../lib/usb/usb_bulk'
require_relative '../lib/usb/usb_network'
require_relative '../lib/usb/usb_ncm'
require_relative '../lib/usb/usb_rndis'
require_relative '../lib/net/bytes'
require_relative '../lib/net/network'
require_relative '../lib/net/operation'
require_relative '../lib/net/dhcp'
require_relative '../lib/net/capture'

BUFFER = 0x5000
FRAME = Array.new(100) { |index| index }.freeze

def write_bytes(address, bytes) = bytes.each_with_index { |byte, index| HW.hw_poke8(address + index, byte) }
def read_text(address, length) = Array.new(length) { |index| HW.hw_peek8(address + index) }.pack('C*')

# answers control transfers out of a table: request => bytes
class PretendDevice
  attr_accessor :answers, :address
  attr_reader :requests, :ready

  def initialize
    @answers = {}
    @address = '0211223344FF'
    @requests = []
    @ready = true
  end

  def product_name = 'Stick'
  def string(_number) = @address
  def word(offset) = HW.hw_peek16(BUFFER + offset)

  def control_done?(_type, request, _value, _index, _length)
    @requests << request
    write_bytes(BUFFER, @answers[request]) if @answers[request]
    true
  end

  def control_sent?(type, request, value, index, bytes) = control_done?(type, request, value, index, bytes.size)
end

def interface(number, alternate, codes, bulk: false)
  made = UsbInterface.new(number, alternate, *codes)
  if bulk
    made.take_bulk_endpoint(0x81, 64)
    made.take_bulk_endpoint(0x02, 64)
  end
  made
end

DATA = [0x0A, 0, 0].freeze

class UsbNetworkFunctionTest < Minitest::Test
  def test_the_data_interface_is_the_setting_with_endpoints
    found = UsbNetworkFunction.find([interface(0, 0, [2, 0x0D, 0]), interface(1, 0, DATA),
                                     interface(1, 1, DATA, bulk: true)], 7)
    assert_equal [UsbNetworkFunction::NCM, 0, 1, 1, 7],
                 [found.kind, found.control.number, found.data.number, found.data.alternate, found.configuration]
  end

  def test_the_union_descriptor_names_the_data_interface
    control = interface(0, 0, [2, 6, 0])
    control.data_interface = 3
    found = UsbNetworkFunction.find([control, interface(1, 0, DATA, bulk: true), interface(3, 0, DATA, bulk: true)], 1)
    assert_equal 3, found.data.number
  end

  def test_the_better_protocol_wins_and_a_serial_port_is_none
    rndis = [interface(0, 0, [0xE0, 1, 3]), interface(1, 0, DATA, bulk: true)]
    ncm = [interface(2, 0, [2, 0x0D, 0]), interface(3, 1, DATA, bulk: true)]
    assert_equal UsbNetworkFunction::NCM, UsbNetworkFunction.find(rndis + ncm, 1).kind
    assert_equal UsbNetworkFunction::RNDIS, UsbNetworkFunction.find(rndis, 1).kind
    assert_nil UsbNetworkFunction.find([interface(0, 0, [2, 2, 1]), interface(1, 0, DATA, bulk: true)], 1)
  end
end

class UsbNcmTest < Minitest::Test
  AT = 0x20000

  def card(divisor: 4, remainder: 0, alignment: 4)
    @device = PretendDevice.new
    @device.answers[0x80] = [28, 1, 3200, 4, 0, 4, 0, 3200, divisor, remainder, alignment, 6].pack('vvVvvvvVvvvv').bytes
    function = UsbNetworkFunction.new(UsbNetworkFunction::NCM, interface(0, 0, [2, 0x0D, 0]),
                                      interface(1, 1, DATA, bulk: true), 1)
    UsbNcmCard.new(@device, function).tap { |made| @ready = made.send(:prepared?) }
  end

  def frames(card) = card.instance_variable_get(:@frames)

  def unpack(card, bytes)
    write_bytes(AT, bytes)
    card.send(:unpack, AT, bytes.size)
    frames(card)
  end

  def test_the_address_is_read_from_the_string
    assert_equal [0x02, 0x11, 0x22, 0x33, 0x44, 0xFF], card.mac
    assert @ready
    @device.address = 'nonsense'
    refute UsbNcmCard.new(@device, UsbNetworkFunction.new(0, interface(0, 0, [2, 13, 0]), interface(1, 1, DATA), 1))
                     .send(:prepared?)
  end

  def test_a_block_that_is_sent_can_be_taken_apart
    [[4, 0, 4], [32, 14, 16], [1, 0, 1]].each do |divisor, remainder, alignment|
      made = card(divisor: divisor, remainder: remainder, alignment: alignment)
      length = made.send(:pack, AT, FRAME)
      signature, header, _, total, table = read_text(AT, 12).unpack('a4v4')
      assert_equal ['NCMH', 12, length], [signature, header, total]
      assert_equal 0, table % alignment
      signature, size, following, start, frame_length, *rest = read_text(AT + table, 16).unpack('a4v6')
      assert_equal ['NCM0', 16, 0, 100, [0, 0]], [signature, size, following, frame_length, rest]
      assert_equal remainder, start % divisor
      made.send(:unpack, AT, length)
      assert_equal [FRAME], frames(made)
    end
  end

  def test_blocks_are_numbered
    made = card
    2.times { |number| made.send(:pack, AT, FRAME) && assert_equal(number, HW.hw_peek16(AT + 6)) }
  end

  def block(entries, table_length: 8 + (entries.size * 4), following: 0)
    body = FRAME + FRAME.reverse
    ['NCMH', 12, 0, 0, 212].pack('a4v4').bytes + body +
      ['NCM0', table_length, following, *entries.flatten].pack('a4v*').bytes
  end

  def test_several_frames_in_a_block
    assert_equal [FRAME, FRAME.reverse], unpack(card, block([[12, 100], [112, 100], [0, 0]]))
  end

  def test_blocks_with_wrong_offsets_do_no_harm
    assert_empty unpack(card, block([[12, 5000], [60_000, 100], [0, 0]]))
    assert_equal [FRAME], unpack(card, block([[12, 100]], table_length: 65_535))
    assert_empty unpack(card, [1, 2, 3])
    assert_empty unpack(card, Array.new(64, 0xFF))
    # a table that names itself as the next
    assert_operator unpack(card, block([[12, 100], [0, 0]], following: 212)).size, :<=, UsbNcmCard::MOST_TABLES
  end
end

class UsbRndisTest < Minitest::Test
  AT = 0x30000

  def card
    function = UsbNetworkFunction.new(UsbNetworkFunction::RNDIS, interface(0, 0, [0xE0, 1, 3]),
                                      interface(1, 0, DATA, bulk: true), 1)
    UsbRndisCard.new(PretendDevice.new, function)
  end

  def test_packets_follow_each_other
    made = card
    first = made.send(:pack, AT, FRAME)
    second = made.send(:pack, AT + first, FRAME.reverse)
    assert_equal [1, 144, 36, 100], read_text(AT, 16).unpack('V4')
    made.send(:unpack, AT, first + second)
    assert_equal [FRAME, FRAME.reverse], made.instance_variable_get(:@frames)
  end

  def test_packets_with_wrong_lengths_do_no_harm
    [[1, 5000, 36, 100], [1, 144, 0xFFFFFFF0, 100], [1, 144, 36, 0xFFFFFFFF], [1, 0, 36, 100]].each do |header|
      made = card
      write_bytes(AT, header.pack('V4').bytes + Array.new(128, 0))
      made.send(:unpack, AT, 144)
      assert_empty made.instance_variable_get(:@frames)
    end
  end
end

# a card whose network can be lost and found
class WirelessCard < NetworkCard
  attr_accessor :returns
  attr_reader :sent

  def initialize
    super
    @returns = 0
    @sent = 0
  end

  def present? = true
  def joins_later? = true
  def transmit(_frame) = @sent += 1
end

class NetworkOnWirelessTest < Minitest::Test
  def setup
    HW.ticks = 0
    @card = WirelessCard.new
    @network = Network.new(NetworkCard.new)
    @network.use(@card)
  end

  def pass(ticks)
    limit = HW.ticks + ticks
    while HW.ticks < limit
      @network.look_after_address
      @network.poll
      HW.ticks += 20
    end
  end

  def test_it_asks_again_until_somebody_answers
    pass(900)
    assert_equal DhcpClient::TRIES, @card.sent
    pass(2000)
    assert_operator @card.sent, :>, DhcpClient::TRIES
  end

  def test_a_network_that_comes_back_gets_a_new_address
    @network.configure(1, 2, 3, 4)
    pass(100)
    assert @network.up?
    @card.returns += 1
    @network.look_after_address
    refute @network.up?
  end

  def test_without_a_card_nothing_is_asked
    @network.use(NetworkCard.new)
    refute @network.present?
    pass(3000)
    assert_operator @card.sent, :<=, 1
  end
end
