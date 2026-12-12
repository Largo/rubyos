# What the build knows about the kernel's own Ruby, for the X-ray app: per
# method the signature Spinel inferred, the bytes of machine code, the Ruby
# source and the C Spinel emitted. tools/xray.rb writes it at build time as
# an array of bytes in the kernel image; docs/XRAY.md has the layout.
require_relative 'xray_pack'

# One class or module of the kernel, as the index lists it
class XrayClass
  attr_reader :name, :kind, :method_count, :typed_count, :code_bytes

  # fields: a row of the index, split at its tabs
  def initialize(fields)
    @name = fields[0]
    @kind = fields[1]
    @method_count = fields[2].to_i
    @typed_count = fields[3].to_i
    @code_bytes = fields[4].to_i
    @list_at = fields[5].to_i
    @list_length = fields[6].to_i
    @body_at = fields[7].to_i
    @body_length = fields[8].to_i
  end

  # the rows of the class: 'I' and an instance variable, or 'M' and a method
  def rows = XrayData.text(@list_at, @list_length).split("\n")

  # the Ruby and the C of all its methods, as bytes
  def body = XrayData.unpacked(@body_at, @body_length)
end

# One method: what Spinel made of it, and where its texts are in the body
# of its class
class XrayMethod
  attr_reader :name, :signature, :code_bytes, :file, :line, :first_line

  def initialize(fields)
    @name = fields[1]
    @signature = fields[2]
    @code_bytes = fields[3].to_i
    @inlined = fields[4] == '1'
    @file = fields[5]
    @line = fields[6].to_i
    @first_line = fields[7].to_i # of the Ruby text: the comment above the def
    @ruby_at = fields[8].to_i
    @ruby_length = fields[9].to_i
    @c_at = fields[10].to_i
    @c_length = fields[11].to_i
  end

  # Spinel marked the C function "always inline": it has no code of its own
  def inlined? = @inlined

  # every parameter and the return have a type of their own
  def typed? = !@signature.empty? && !@signature.include?('untyped')

  # @rbs (Array[Integer]) -> Array[String]
  def ruby_lines(body) = XrayData.string(body, @ruby_at, @ruby_length).split("\n")

  # @rbs (Array[Integer]) -> Array[String]
  def c_lines(body) = XrayData.string(body, @c_at, @c_length).split("\n")
end

module XrayData
  ffi_func :hw_xray, [], :long

  MAGIC = [88, 82, 65, 89].freeze # XRAY
  HEADER_BYTES = 12

  @classes = []
  @summary = []
  @loaded = false

  # false when the kernel was built without the data
  def self.present?
    load_index
    !@classes.empty?
  end

  def self.classes
    load_index
    @classes
  end

  # what the sizes are bytes of: 'x86-64' or 'WebAssembly'
  def self.target = summary_field(0)
  def self.sizes_known? = summary_field(1) == '1'
  def self.method_count = summary_field(2).to_i
  def self.typed_count = summary_field(3).to_i
  def self.code_bytes = summary_field(4).to_i
  def self.c_line_count = summary_field(5).to_i

  def self.summary_field(index)
    load_index
    index < @summary.size ? @summary[index] : ''
  end

  def self.load_index
    return if @loaded

    @loaded = true
    header = bytes(0, HEADER_BYTES)
    return unless header[0, 4] == MAGIC

    rows = text(number(header, 4), number(header, 8)).split("\n")
    @summary = rows[0].split("\t")
    rows.drop(1).each { |row| @classes << XrayClass.new(row.split("\t")) }
  end

  # 32 bits, low byte first
  def self.number(bytes, first)
    bytes[first] | (bytes[first + 1] << 8) | (bytes[first + 2] << 16) | (bytes[first + 3] << 24)
  end

  # length bytes of the data, as they are in the image
  def self.bytes(offset, length)
    address = XrayData.hw_xray + offset
    out = []
    index = 0
    while index < length
      out << HW.hw_peek8(address + index)
      index += 1
    end
    out
  end

  def self.unpacked(offset, length) = XrayPack.unpack(bytes(offset, length))

  def self.text(offset, length)
    unpacked = unpacked(offset, length)
    string(unpacked, 0, unpacked.size)
  end

  # length of the bytes from index first, as text
  # @rbs (Array[Integer], Integer, Integer) -> String
  def self.string(bytes, first, length)
    text = +''
    index = first
    stop = first + length
    while index < stop
      text << bytes[index].chr
      index += 1
    end
    text.force_encoding('UTF-8')
  end
end
