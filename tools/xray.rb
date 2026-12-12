#!/usr/bin/env ruby
# Builds the data of the X-ray app (apps/xray.rb): for every method of the
# kernel's own Ruby, the signature Spinel inferred, the size of its machine
# code, its Ruby source and the C that Spinel emitted for it.
#
#   tools/xray.rb TARGET KERNEL_RB.C SYMBOLS.JSON KERNEL.RBS SIZES.TXT OUT.C
#
# SYMBOLS.JSON is what `spinel --emit-symbol-map` writes, KERNEL.RBS what
# `spinel --emit-rbs` writes, SIZES.TXT the output of `nm -S` on the object
# file the C compiler made of KERNEL_RB.C, or of tools/xray_wasm_sizes.rb
# (an empty file: sizes unknown).
# OUT.C holds the data as one array, linked into the kernel. Its layout is
# described in docs/XRAY.md.
require 'json'
require 'prism'
require_relative '../lib/xray_pack'
require_relative 'xray_packer'

module XrayBuild
  Method = Struct.new(:owner, :name, :c_name, :file, :line, :signature, :code_bytes, :inlined, :ruby, :first_line, :c)

  # A def as Prism found it: where it starts and ends
  class Definitions < Prism::Visitor
    attr_reader :ends, :modules

    def initialize
      super
      @ends = {}
      @modules = []
    end

    def visit_def_node(node)
      @ends[node.location.start_line] = node.location.end_line
      super
    end

    def visit_module_node(node)
      @modules << node.constant_path.slice
      super
    end
  end

  # The Ruby source of the kernel, by file: the text of a method with the
  # comment above it.
  class Sources
    attr_reader :modules

    def initialize(root)
      @root = root
      @lines = {}
      @ends = {}
      @modules = []
    end

    # [first line number, text] of the method that starts at line
    def method_text(file, line)
      load(file) unless @lines.key?(file)
      lines = @lines[file]
      return [line, ''] if lines.empty? || line > lines.size

      first = line
      first -= 1 while first > 1 && lines[first - 2].lstrip.start_with?('#')
      last = @ends[file][line] || line
      [first, outdent(lines[(first - 1)..(last - 1)]).join("\n")]
    end

    private

    def load(file)
      path = File.join(@root, file)
      source = File.exist?(path) ? File.read(path) : ''
      definitions = Definitions.new
      Prism.parse(source).value.accept(definitions)
      @lines[file] = source.lines.map(&:chomp)
      @ends[file] = definitions.ends
      @modules.concat(definitions.modules)
    end

    def outdent(lines)
      indent = lines.reject(&:empty?).map { |line| line.length - line.lstrip.length }.min || 0
      lines.map { |line| line[indent..] || '' }
    end
  end

  # The functions of the C file Spinel wrote, by name. Each is kept without
  # its #line directives; the Ruby line a C line came from goes in front of
  # it instead, before a tab, where it differs from the line above.
  class EmittedC
    HEADER = /\A[\w *()]+?\b(sp_\w+)\(.*\) \{\z/

    def initialize(path, wanted)
      @lines = File.read(path, encoding: 'BINARY').force_encoding('UTF-8').scrub('?').split("\n")
      @wanted = wanted
    end

    def functions
      found = {}
      index = 0
      while index < @lines.size
        name = function_name(@lines[index])
        if name
          last = index
          last += 1 until @lines[last] == '}'
          found[name] = annotate(@lines[index..last])
          index = last
        end
        index += 1
      end
      found
    end

    private

    def function_name(line)
      return nil unless line.end_with?('{') && !line.start_with?(' ', '#', '/', '}')

      name = line[HEADER, 1]
      @wanted.include?(name) ? name : nil
    end

    def annotate(lines)
      ruby_line = ''
      shown = ''
      rows = []
      lines.each do |line|
        if line.start_with?('#line ')
          ruby_line = line.split[1]
        else
          rows << "#{ruby_line unless ruby_line == shown}\t#{line}"
          shown = ruby_line
        end
      end
      rows.join("\n")
    end
  end

  # The signatures of the RBS file, by 'Class#method' and 'Class.method', and
  # the instance variables of each class.
  class Signatures
    attr_reader :ivars

    def initialize(path)
      @methods = {}
      @ivars = Hash.new { |hash, key| hash[key] = [] }
      owner = 'Object'
      File.foreach(path) { |line| owner = read(line.strip, owner) }
    end

    def [](ruby_name) = @methods[ruby_name] || ''

    private

    def read(line, owner)
      case line
      when /\A(?:class|module) (\S+)/ then return Regexp.last_match(1)
      when /\Adef self\.(\S+): (.*)\z/ then @methods["#{owner}.#{Regexp.last_match(1)}"] = clean(Regexp.last_match(2))
      when /\Adef (\S+): (.*)\z/ then @methods["#{owner}##{Regexp.last_match(1)}"] = clean(Regexp.last_match(2))
      when /\A@\w+: / then @ivars[owner] << line
      end
      owner
    end

    def clean(signature) = signature.sub(/ # spinel: .*\z/, '')
  end

  # The bytes of machine code per C function, from `nm -S`. What the C
  # compiler split off a function (name.cold, name.part.0) and the procs of
  # its blocks (_proc_name_1) count as the function's.
  class Sizes
    def initialize(path)
      @sizes = Hash.new(0)
      File.foreach(path) do |line|
        _address, size, type, name = line.split
        next unless name && 'tTwW'.include?(type)

        @sizes[owner_of(name)] += size.to_i(16)
      end
    end

    def known? = !@sizes.empty?
    def [](c_name) = @sizes[c_name]

    private

    def owner_of(name)
      name = name.split('.')[0]
      name.start_with?('_proc_') ? "sp_#{name.delete_prefix('_proc_').sub(/_\d+\z/, '')}" : name
    end
  end

  # Writes the data: a header, then packed chunks of text. The index chunk
  # lists the classes; each class has a chunk that lists its methods and
  # one with their Ruby and C.
  class Writer
    def initialize
      @bytes = "XRAY#{[0, 0].pack('V2')}".b
    end

    # [offset, length] of the packed text
    def chunk(text)
      packed = XrayPack.pack(text.b.bytes).pack('C*')
      offset = @bytes.bytesize
      @bytes << packed
      [offset, packed.bytesize]
    end

    def finish(index_text)
      offset, length = chunk(index_text)
      @bytes[4, 8] = [offset, length].pack('V2')
      @bytes
    end
  end

  def self.methods_of(symbols, sources, signatures, sizes, functions)
    symbols.filter_map do |symbol|
      next if symbol['file'].to_s.start_with?('/') || symbol['ruby'].include?('spinel_ext_')
      next unless functions.key?(symbol['c'])

      owner, name = symbol['ruby'].split(/(?=[#.])/, 2)
      next unless name

      first_line, ruby = sources.method_text(symbol['file'], symbol['line'])
      c_text = functions[symbol['c']]
      Method.new(owner, name.delete_prefix('#').sub(/\A\./, 'self.'), symbol['c'], symbol['file'], symbol['line'],
                 signatures[symbol['ruby']], sizes[symbol['c']], c_text.lines[0].include?('SP_ALWAYS_INLINE'),
                 ruby, first_line, c_text)
    end
  end

  def self.typed?(method) = !method.signature.empty? && !method.signature.include?('untyped')

  # [offset, length] of the chunk that lists the class (its instance
  # variables and methods), then of its body: the Ruby and the C of every
  # method, one after the other. A method's row says where its two texts
  # are in the unpacked body.
  def self.class_chunks(writer, methods, ivars)
    rows = ivars.map { |ivar| "I\t#{ivar}" }
    body = ''.b
    methods.each do |method|
      ruby = method.ruby.b
      c_text = method.c.b
      rows << ['M', method.name, method.signature, method.code_bytes, method.inlined ? 1 : 0, method.file,
               method.line, method.first_line, body.bytesize, ruby.bytesize,
               body.bytesize + ruby.bytesize, c_text.bytesize].join("\t")
      body << ruby << c_text
    end
    writer.chunk(rows.join("\n")) + writer.chunk(body)
  end

  def self.build(target, c_path, symbols_path, rbs_path, sizes_path)
    symbols = JSON.parse(File.read(symbols_path))['symbols']
    sources = Sources.new(Dir.pwd)
    signatures = Signatures.new(rbs_path)
    sizes = Sizes.new(sizes_path)
    functions = EmittedC.new(c_path, symbols.to_set { |symbol| symbol['c'] }).functions
    methods = methods_of(symbols, sources, signatures, sizes, functions)
    writer = Writer.new
    rows = methods.group_by(&:owner).sort.map do |owner, list|
      kind = sources.modules.include?(owner) ? 'module' : 'class'
      [owner, kind, list.size, list.count { |method| typed?(method) }, list.sum(&:code_bytes),
       *class_chunks(writer, list, signatures.ivars[owner])].join("\t")
    end
    summary = [target, sizes.known? ? 1 : 0, methods.size, methods.count { |method| typed?(method) },
               methods.sum(&:code_bytes), methods.sum { |method| method.c.count("\n") + 1 }].join("\t")
    report(methods, rows.size)
    writer.finish(([summary] + rows).join("\n"))
  end

  def self.report(methods, classes)
    warn "xray: #{methods.size} methods in #{classes} classes, #{methods.count { |method| typed?(method) }} " \
         "fully typed, #{methods.sum(&:code_bytes)} bytes of machine code"
  end

  # the data as a C array, and the one function the kernel's Ruby calls to find it
  def self.c_source(bytes)
    rows = bytes.bytes.each_slice(24).map { |row| "#{row.join(',')}," }
    "/* Generated by tools/xray.rb: the data of the X-ray app. */\n" \
      "static const unsigned char rubyos_xray[] = {\n#{rows.join("\n")}\n};\n" \
      "long hw_xray(void) { return (long)rubyos_xray; }\n"
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: #{$PROGRAM_NAME} TARGET KERNEL_RB.C SYMBOLS.JSON KERNEL.RBS SIZES.TXT OUT.C" unless ARGV.size == 6
  bytes = XrayBuild.build(*ARGV[0, 5])
  File.write(ARGV[5], XrayBuild.c_source(bytes))
  warn "xray: #{bytes.bytesize} bytes of data"
end
