# Tests of the X-ray data on the host's Ruby: the packing, what tools/xray.rb
# takes from Spinel's files, and the kernel's reader on the result.
#   ruby test/xray_test.rb
require 'minitest/autorun'
require 'tempfile'
require_relative '../tools/xray'
require_relative '../tools/xray_wasm_sizes'

# the kernel's reader calls C for the address of the data and for its bytes
class Module
  def ffi_func(*) = nil
end

module HW
  @memory = []

  def self.memory=(bytes)
    @memory = bytes
  end

  def self.hw_peek8(address) = @memory[address]
end

require_relative '../lib/xray_data'

module XrayData
  def self.hw_xray = 0
end

class XrayPackTest < Minitest::Test
  def round_trip(text)
    packed = XrayPack.pack(text.bytes)
    assert_equal text.bytes, XrayPack.unpack(packed)
    packed
  end

  def test_empty_and_short_texts
    round_trip('')
    round_trip('a')
    round_trip('abc')
  end

  def test_repeats_shrink
    packed = round_trip('sp_int lv_x = sp_int_add(lv_x, 1LL); ' * 200)
    assert_operator packed.size, :<, 300
  end

  def test_a_repeat_that_overlaps_itself
    round_trip('a' * 1000)
  end

  def test_long_runs_without_repeats
    round_trip((0...2000).map { |index| ((index * 7919) % 251).chr }.join.b)
  end

  def test_text_that_is_not_ascii
    round_trip("'Sunset Peaks' — “quoted” • ▶\n" * 3)
  end
end

class XrayBuildTest < Minitest::Test
  C_SOURCE = <<~C.freeze
    #include "spinel_rt.h"
    static sp_int sp_Meter_read(sp_Meter *self, sp_int lv_port);
    static sp_int sp_Meter_read(sp_Meter *self, sp_int lv_port) {
    #line 3 "meter.rb"
      sp_int _t1 = lv_port;
    #line 3 "meter.rb"
      return sp_int_add(_t1, 1LL);
    }
    static inline SP_ALWAYS_INLINE sp_RbVal sp_Meter_s_any(sp_RbVal lv_value) {
    #line 7 "meter.rb"
      return lv_value;
    }
    static sp_int sp_other(void) {
      return 0;
    }
  C
  RUBY_SOURCE = <<~RUBY.freeze
    class Meter
      # reads the port
      def read(port) = port + 1

      # anything
      def self.any(value)
        value
      end
    end
  RUBY
  RBS = <<~RBS.freeze
    class Meter
      @port: Integer
      def read: (Integer) -> Integer
      def self.any: (untyped) -> untyped # spinel: widened to untyped (slow path)
    end
  RBS
  SYMBOLS = { 'symbols' => [
    { 'c' => 'sp_Meter_read', 'ruby' => 'Meter#read', 'kind' => 'imeth', 'file' => 'meter.rb', 'line' => 3 },
    { 'c' => 'sp_Meter_s_any', 'ruby' => 'Meter.any', 'kind' => 'cmeth', 'file' => 'meter.rb', 'line' => 6 },
    { 'c' => 'sp_Enumerable_tally', 'ruby' => 'Enumerable#tally', 'kind' => 'imeth', 'file' => '/spinel/e.rb',
      'line' => 1 }
  ] }.freeze
  SIZES = "0000000000000000 0000000000000020 t sp_Meter_read\n" \
          "0000000000000000 0000000000000008 t sp_Meter_read.cold\n" \
          "0000000000000000 0000000000000010 b sp_Meter_pool\n".freeze

  def setup
    @dir = Dir.mktmpdir
    { 'kernel.c' => C_SOURCE, 'meter.rb' => RUBY_SOURCE, 'kernel.rbs' => RBS, 'symbols.json' => JSON.generate(SYMBOLS),
      'sizes.txt' => SIZES }.each { |name, text| File.write(File.join(@dir, name), text) }
    Dir.chdir(@dir) do
      capture_io do # it reports what it found
        HW.memory = XrayBuild.build('x86-64', 'kernel.c', 'symbols.json', 'kernel.rbs', 'sizes.txt').bytes
      end
    end
    XrayData.instance_variable_set(:@loaded, false)
    XrayData.instance_variable_set(:@classes, [])
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def methods_of(klass)
    klass.rows.select { |row| row.start_with?('M') }.map { |row| XrayMethod.new(row.split("\t")) }
  end

  def test_the_index
    assert_predicate XrayData, :present?
    assert_equal 'x86-64', XrayData.target
    assert_predicate XrayData, :sizes_known?
    assert_equal [2, 1, 40], [XrayData.method_count, XrayData.typed_count, XrayData.code_bytes]
    klass = XrayData.classes[0]
    assert_equal ['Meter', 'class', 2, 1, 40], [klass.name, klass.kind, klass.method_count, klass.typed_count,
                                                klass.code_bytes]
    assert_includes klass.rows, "I\t@port: Integer"
  end

  def test_a_typed_method
    klass = XrayData.classes[0]
    read = methods_of(klass)[0]
    assert_equal ['read', '(Integer) -> Integer', 40, 3, 2], [read.name, read.signature, read.code_bytes, read.line,
                                                              read.first_line]
    assert_predicate read, :typed?
    refute_predicate read, :inlined?
    body = klass.body
    assert_equal ['# reads the port', 'def read(port) = port + 1'], read.ruby_lines(body)
    assert_equal ["\tstatic sp_int sp_Meter_read(sp_Meter *self, sp_int lv_port) {", "3\t  sp_int _t1 = lv_port;",
                  "\t  return sp_int_add(_t1, 1LL);", "\t}"], read.c_lines(body)
  end

  def test_an_untyped_inlined_class_method
    klass = XrayData.classes[0]
    any = methods_of(klass)[1]
    assert_equal ['self.any', '(untyped) -> untyped', 0], [any.name, any.signature, any.code_bytes]
    refute_predicate any, :typed?
    assert_predicate any, :inlined?
    assert_equal ['# anything', 'def self.any(value)', '  value', 'end'], any.ruby_lines(klass.body)
  end

  def test_no_data
    HW.memory = [0] * 16
    XrayData.instance_variable_set(:@loaded, false)
    refute_predicate XrayData, :present?
  end
end

# A WebAssembly object file made by hand: one imported function and a
# memory, two functions of its own, and the symbol table that names them.
class XrayWasmSizesTest < Minitest::Test
  def section(id, bytes) = [id, bytes.size] + bytes
  def named(text) = [text.bytesize] + text.bytes

  def object_file
    imports = [2] + named('env') + named('f') + [0, 0] + named('env') + named('m') + [2, 0, 1]
    code = [2, 2, 0, 0x0B, 3, 0, 1, 0x0B]
    data = [1, 0] + named('d') + [0, 0, 4]
    symbols = [4, 0, 0x10, 0] + [0, 0, 1] + named('sp_A_x') + data + [0, 2, 2] + named('sp_A_y')
    linking = named('linking') + [2, 8, symbols.size] + symbols
    ("\0asm\1\0\0\0".bytes + section(2, imports) + section(10, code) + section(0, linking)).pack('C*')
  end

  def test_the_functions_with_their_bytes
    Tempfile.create('object') do |file|
      file.binmode
      file.write(object_file)
      file.close
      assert_equal ['00000001 00000003 T sp_A_x', '00000004 00000004 t sp_A_y'], XrayWasmSizes.rows(file.path)
    end
  end
end
