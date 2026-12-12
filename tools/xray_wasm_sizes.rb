#!/usr/bin/env ruby
# For the X-ray app: the bytes of WebAssembly of every function in an object
# file that emcc wrote, in the form of `nm -S` (address, size, type, name),
# which tools/xray.rb reads. Emscripten has a tool for this (emnm), but this
# way the build needs nothing beside Ruby.
#
#   tools/xray_wasm_sizes.rb RUBY.O > SIZES.TXT
#
# An object file is a row of sections. The code section holds the bodies of
# the functions, in order; the symbol table in the section named "linking"
# says which function has which name.
module XrayWasmSizes
  IMPORTS = 2
  CODE = 10
  CUSTOM = 0
  SYMBOL_TABLE = 8
  FUNCTION_IMPORT = 0
  FUNCTION_SYMBOL = 0
  DATA_SYMBOL = 1
  SECTION_SYMBOL = 3
  UNDEFINED = 0x10
  EXPLICIT_NAME = 0x40
  LOCAL = 0x02

  # Reads numbers and names from the bytes of the file, one after the other
  class Reader
    attr_accessor :at

    def initialize(bytes, start)
      @bytes = bytes
      @at = start
    end

    def byte
      @at += 1
      @bytes.getbyte(@at - 1)
    end

    # a number in LEB128: seven bits per byte, the low ones first
    def number
      value = 0
      shift = 0
      loop do
        part = byte
        value |= (part & 0x7F) << shift
        shift += 7
        return value if part < 0x80
      end
    end

    def name
      length = number
      @at += length
      @bytes.byteslice(@at - length, length)
    end

    def skip(count)
      @at += count
    end
  end

  # The rows for the functions of the object file at path
  def self.rows(path)
    bytes = File.binread(path)
    raise "#{path} is not a WebAssembly file" unless bytes.start_with?("\0asm")

    imported = 0
    bodies = [] # [offset in the code section, bytes] by place
    symbols = [] # [function index, name, local?]
    reader = Reader.new(bytes, 8)
    while reader.at < bytes.bytesize
      id = reader.byte
      stop = reader.number + reader.at
      case id
      when IMPORTS then imported = imported_functions(reader)
      when CODE then bodies = function_bodies(reader)
      when CUSTOM then symbols.concat(function_symbols(reader, stop)) if reader.name == 'linking'
      end
      reader.at = stop
    end
    symbols.filter_map do |index, name, local|
      offset, size = bodies[index - imported]
      format('%<offset>08x %<size>08x %<type>s %<name>s', offset:, size:, type: local ? 't' : 'T', name:) if offset
    end
  end

  def self.imported_functions(reader)
    functions = 0
    reader.number.times do
      reader.name
      reader.name
      case reader.byte
      when FUNCTION_IMPORT
        reader.number
        functions += 1
      when 1 then skip_table(reader)
      when 2 then skip_limits(reader)
      when 3 then reader.skip(2)
      else # a tag: one byte, then its type
        reader.skip(1)
        reader.number
      end
    end
    functions
  end

  def self.skip_table(reader)
    reader.skip(1)
    skip_limits(reader)
  end

  def self.skip_limits(reader)
    flags = reader.number
    reader.number
    reader.number if flags.anybits?(1)
  end

  def self.function_bodies(reader)
    start = reader.at
    Array.new(reader.number) do
      body = reader.at
      reader.skip(reader.number)
      [body - start, reader.at - body] # with the bytes that say its length, as emnm counts
    end
  end

  # the linking section: a version, then parts; one of them is the symbol table
  def self.function_symbols(reader, stop)
    reader.number
    while reader.at < stop
      type = reader.byte
      part_stop = reader.number + reader.at
      return symbol_table(reader) if type == SYMBOL_TABLE

      reader.at = part_stop
    end
    []
  end

  def self.symbol_table(reader)
    functions = []
    reader.number.times do
      kind = reader.byte
      flags = reader.number
      defined = flags.nobits?(UNDEFINED)
      case kind
      when DATA_SYMBOL
        reader.name
        3.times { reader.number } if defined
      when SECTION_SYMBOL then reader.number
      else
        index = reader.number
        name = defined || flags.anybits?(EXPLICIT_NAME) ? reader.name : ''
        functions << [index, name, flags.anybits?(LOCAL)] if kind == FUNCTION_SYMBOL && defined
      end
    end
    functions
  end
end

puts XrayWasmSizes.rows(ARGV.fetch(0)) if $PROGRAM_NAME == __FILE__
