# Tests of the X-ray 2D map data on the host's Ruby: the GPHYBIN1 reader,
# projection and edge collapse, deterministic layout, generated C, and the
# kernel's reader on the result.
#   ruby test/graph_map_test.rb
require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require_relative '../tools/graph_map'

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

require_relative '../lib/graph_map_data'

module GraphMapData
  def self.base = @base || 0

  def self.base=(value)
    @base = value
  end

  def self.hw_graph_map = @base || 0
end

# Builds synthetic GPHYBIN1 artifacts and unpacks generated C arrays.
module GraphTestSupport
  KINDS = { 'file' => 0, 'module' => 1, 'class' => 2, 'struct' => 3, 'trait' => 4, 'function' => 5,
            'method' => 6, 'variable' => 7, 'document' => 8, 'concept' => 9 }.freeze
  RELATIONS = { 'defines' => 0, 'imports' => 1, 'calls' => 2, 'inherits' => 3, 'implements' => 4,
                'references' => 5, 'documents' => 6 }.freeze
  PROVENANCE = { 'EXTRACTED' => 0, 'INFERRED' => 1, 'AMBIGUOUS' => 2 }.freeze

  def graph_bytes(nodes, edges, labels = [])
    strings = []
    ids = {}
    intern = lambda do |text|
      next ids[text] if ids.key?(text)

      ids[text] = strings.size
      strings << text
      ids[text]
    end
    node_records = nodes.map do |node|
      key = intern.call(node[:key])
      label = intern.call(node[:label])
      file = intern.call(node[:file])
      line = node[:line] || 1
      [key, label, file, line, node[:line_end] || line, node[:community] || 0, node[:degree_in] || 0,
       node[:degree_out] || 0, KINDS.fetch(node[:kind]), 0, 0, 0].pack('V8CCCC')
    end
    edge_records = edges.map do |edge|
      bits = [1.0].pack('e').unpack1('V')
      [edge[:src], edge[:dst], RELATIONS.fetch(edge[:relation]), PROVENANCE.fetch(edge[:provenance]),
       0, 0, bits].pack('V2CCCCV')
    end
    header = ['GPHYBIN1', 1, 0, 0, strings.size, nodes.size, edges.size, labels.size, 0].pack('a8V2Q<VVVVV')
    table = strings.map { |text| [text.bytesize].pack('V') + text.b }.join
    label_table = labels.map { |cid, text| [cid, text.bytesize].pack('V2') + text.b }.join
    prefix = header + table + label_table
    prefix += "\0" * ((4 - (prefix.bytesize % 4)) % 4)
    (prefix + node_records.join + edge_records.join).b
  end

  def sample_nodes
    [
      { key: 'apps_demo_rb', label: 'demo.rb', file: 'apps/demo.rb', line: 1, line_end: 100, community: 3,
        kind: 'file' },
      { key: 'apps_demo_rb_demo', label: 'Demo', file: 'apps/demo.rb', line: 5, line_end: 80, community: 3,
        kind: 'class' },
      { key: 'apps_demo_rb_mixin', label: 'Mixin', file: 'apps/demo.rb', line: 85, line_end: 95, community: 2,
        kind: 'module' },
      { key: 'apps_demo_rb_run', label: 'run()', file: 'apps/demo.rb', line: 12, line_end: 20, community: 3,
        kind: 'function' },
      { key: 'apps_demo_rb_demo_x', label: 'x', file: 'apps/demo.rb', line: 7, line_end: 7, community: 3,
        kind: 'variable' },
      { key: 'orphan', label: 'orphan()', file: 'apps/orphan.rb', line: 1, line_end: 2, community: 9,
        kind: 'function' },
      { key: 'lib_other_rb', label: 'other.rb', file: 'lib/other.rb', line: 1, line_end: 10, community: 5,
        kind: 'file' },
      { key: 'lib_other_rb_thing', label: 'thing()', file: 'lib/other.rb', line: 3, line_end: 4, community: 5,
        kind: 'function' },
      { key: 'lib_other_rb_other', label: 'Other', file: 'lib/other.rb', line: 5, line_end: 9, community: 5,
        kind: 'class' },
      { key: 'apps_demo_rb_inner', label: 'inner()', file: 'apps/demo.rb', line: 22, line_end: 24, community: 3,
        kind: 'method' }
    ]
  end

  def sample_edges
    [
      { src: 0, dst: 1, relation: 'defines', provenance: 'EXTRACTED' },
      { src: 0, dst: 2, relation: 'defines', provenance: 'EXTRACTED' },
      { src: 1, dst: 3, relation: 'defines', provenance: 'EXTRACTED' },
      { src: 1, dst: 4, relation: 'defines', provenance: 'EXTRACTED' },
      { src: 3, dst: 9, relation: 'defines', provenance: 'EXTRACTED' },
      { src: 3, dst: 8, relation: 'calls', provenance: 'AMBIGUOUS' },
      { src: 9, dst: 8, relation: 'inherits', provenance: 'INFERRED' },
      { src: 1, dst: 8, relation: 'imports', provenance: 'EXTRACTED' },
      { src: 9, dst: 7, relation: 'calls', provenance: 'INFERRED' },
      { src: 3, dst: 7, relation: 'calls', provenance: 'AMBIGUOUS' },
      { src: 9, dst: 4, relation: 'references', provenance: 'EXTRACTED' },
      { src: 5, dst: 8, relation: 'calls', provenance: 'EXTRACTED' },
      { src: 2, dst: 8, relation: 'implements', provenance: 'INFERRED' },
      { src: 6, dst: 8, relation: 'documents', provenance: 'EXTRACTED' }
    ]
  end

  def sample_graph_bytes
    graph_bytes(sample_nodes, sample_edges, [[3, 'files'], [2, 'ui'], [5, 'other']])
  end

  def c_array_bytes(source)
    body = source[/rubyos_graph_map\[\] = \{\n(.*?)\n\};/m, 1]
    body.scan(/\d+/).map(&:to_i)
  end

  def u32(bytes, offset)
    bytes[offset, 4].pack('C*').unpack1('V')
  end

  def container_bytes(body)
    packed = XrayPack.pack(body.b.bytes).pack('C*').b
    "XMAP#{[12, packed.bytesize].pack('V2')}".b + packed
  end

  def reset_reader
    GraphMapData.instance_variable_set(:@loaded, false)
    GraphMapData.instance_variable_set(:@nodes, [])
    GraphMapData.instance_variable_set(:@edges, [])
    GraphMapData.instance_variable_set(:@community_count, 0)
  end

  def load_image(bytes, base = 16)
    bytes = bytes.bytes if bytes.is_a?(String)
    HW.memory = ([0] * base) + bytes
    GraphMapData.base = base
    reset_reader
  end
end

class GraphMapBuildTest < Minitest::Test
  include GraphTestSupport

  def setup
    @dir = Dir.mktmpdir
    @graph_path = File.join(@dir, 'graph.bin')
    @out_path = File.join(@dir, 'graph_map.c')
    File.binwrite(@graph_path, sample_graph_bytes)
    capture_io { GraphMapBuild.build(@graph_path, @out_path) }
    @source = File.read(@out_path)
    @bytes = c_array_bytes(@source)
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def project_sample
    graph = GraphMapBuild::Reader.new(File.binread(@graph_path)).parse
    GraphMapBuild::Projector.new(graph).project
  end

  def test_projection_filters_and_sorts_nodes
    result = project_sample
    nodes = result.nodes
    assert_equal %w[Demo Mixin Other demo.rb other.rb], nodes.map(&:label)
    assert_equal [0, 1, 2, 3, 4], nodes.map(&:id)
    assert_equal %w[class module class file file], nodes.map(&:kind)
    assert_equal [3, 2, 5, 3, 5], nodes.map(&:community)
    assert_equal [3, 2, 3, 2, 2], nodes.map(&:degree)
    assert_equal [5, 85, 5, 0, 0], nodes.map(&:line)
    assert_equal ['apps/demo.rb', 'apps/demo.rb', 'lib/other.rb', 'apps/demo.rb', 'lib/other.rb'],
                 nodes.map(&:file)
    assert_equal 3, result.community_count
  end

  def test_edges_collapse_filter_and_rank
    edges = project_sample.edges
    rows = edges.map { |edge| [edge.src, edge.dst, edge.relation, edge.provenance, edge.weight] }
    assert_equal [[0, 2, 'inherits', 'EXTRACTED', 3], [0, 4, 'calls', 'INFERRED', 2],
                  [1, 2, 'inherits', 'INFERRED', 1], [3, 0, 'defines', 'EXTRACTED', 1],
                  [3, 1, 'defines', 'EXTRACTED', 1], [4, 2, 'references', 'EXTRACTED', 1]], rows
  end

  def test_weight_cap_and_long_owner_chain
    nodes = [
      { key: 'a', label: 'A', file: 'a.rb', line: 1, community: 0, kind: 'file' },
      { key: 'f', label: 'f()', file: 'a.rb', line: 2, community: 0, kind: 'function' },
      { key: 'b', label: 'B', file: 'b.rb', line: 1, community: 1, kind: 'file' }
    ]
    edges = [{ src: 0, dst: 1, relation: 'defines', provenance: 'EXTRACTED' }] +
            Array.new(1005) { { src: 1, dst: 2, relation: 'calls', provenance: 'AMBIGUOUS' } }
    path = File.join(@dir, 'cap.bin')
    File.binwrite(path, graph_bytes(nodes, edges))
    result = GraphMapBuild::Projector.new(GraphMapBuild::Reader.new(File.binread(path)).parse).project
    assert_equal 1, result.edges.size
    assert_equal ['calls', 'AMBIGUOUS', 999], [result.edges[0].relation, result.edges[0].provenance,
                                               result.edges[0].weight]
  end

  def test_strings_are_sanitized
    nodes = [{ key: 'k', label: "Bad\tLabel\nNext", file: "a\tb\nc.rb", line: 1, community: 0, kind: 'file' }]
    result = GraphMapBuild::Projector.new(
      GraphMapBuild::Reader.new(graph_bytes(nodes, [])).parse
    ).project
    assert_equal ['Bad Label Next', 'a b c.rb'], [result.nodes[0].label, result.nodes[0].file]
  end

  def test_layout_is_deterministic_and_bounded
    coords = lambda do
      result = project_sample
      GraphMapBuild::Layout.new(result.nodes).apply
      result.nodes.map { |node| [node.x, node.y] }
    end
    first = coords.call
    assert_equal first, coords.call
    assert_operator first.uniq.size, :>, 1
    first.flatten.each do |value|
      assert_kind_of Integer, value
      assert_operator value, :>=, -1000
      assert_operator value, :<=, 1000
    end
    bytes_one, = GraphMapBuild.generate(@graph_path)
    bytes_two, = GraphMapBuild.generate(@graph_path)
    assert_equal bytes_one, bytes_two
  end

  def test_generated_c_and_stats
    assert_includes @source, 'static const unsigned char rubyos_graph_map[] = {'
    assert_includes @source, 'long hw_graph_map(void) { return (long)rubyos_graph_map; }'
    assert_match(%r{^/\* Generated by tools/graph_map\.rb}, @source)
    assert_equal @bytes, GraphMapBuild.generate(@graph_path)[0].bytes
    assert_equal 'XMAP', @bytes[0, 4].pack('C*')
    assert_equal 12, u32(@bytes, 4)
    assert_operator @bytes.size, :>, 12
    lines = @source[/\{\n(.*?)\n\};/m, 1].lines
    assert(lines.all? { |line| line.count(',') <= 24 })
    stats = GraphMapBuild.generate(@graph_path)[1]
    assert_equal [5, 6, 3], [stats[:nodes], stats[:edges], stats[:communities]]
    assert_operator stats[:min_x], :>=, -1000
    assert_operator stats[:max_x], :<=, 1000
  end

  def test_missing_graph_writes_empty_map
    missing = File.join(@dir, 'missing.bin')
    out = File.join(@dir, 'empty.c')
    _out, err = capture_io { GraphMapBuild.build(missing, out) }
    assert_match(/not found; writing an empty map/, err)
    source = File.read(out)
    bytes = c_array_bytes(source)
    assert_includes source, 'long hw_graph_map(void)'
    assert_equal 'XMAP', bytes[0, 4].pack('C*')
    assert_equal 12, u32(bytes, 4)
  end

  def test_malformed_graph_fails_loudly
    bad = File.join(@dir, 'bad.bin')
    File.binwrite(bad, 'GPHYBIN1short')
    error = assert_raises(GraphMapBuild::FormatError) { GraphMapBuild.build(bad, File.join(@dir, 'bad.c')) }
    assert_match(/truncated|bad magic|unsupported/, error.message)
    data = sample_graph_bytes
    File.binwrite(bad, data[0, data.bytesize - 8])
    assert_raises(GraphMapBuild::FormatError) { GraphMapBuild.build(bad, File.join(@dir, 'bad.c')) }
    File.binwrite(bad, ['NOPE6666'.b, data[8..]].join)
    error = assert_raises(GraphMapBuild::FormatError) { GraphMapBuild.build(bad, File.join(@dir, 'bad.c')) }
    assert_match(/bad magic/, error.message)
  end
end

class GraphMapDataTest < Minitest::Test
  include GraphTestSupport

  def setup
    @dir = Dir.mktmpdir
    graph_path = File.join(@dir, 'graph.bin')
    out_path = File.join(@dir, 'graph_map.c')
    File.binwrite(graph_path, sample_graph_bytes)
    capture_io { GraphMapBuild.build(graph_path, out_path) }
    @bytes = c_array_bytes(File.read(out_path))
    load_image(@bytes, 16)
  end

  def teardown
    FileUtils.remove_entry(@dir)
    HW.memory = []
    GraphMapData.base = 0
  end

  def test_reads_generated_map_through_hw_peek8
    assert_predicate GraphMapData, :present?
    assert_equal [5, 6, 3], [GraphMapData.node_count, GraphMapData.edge_count, GraphMapData.community_count]
    nodes = GraphMapData.nodes
    assert_equal [0, 1, 2, 3, 4], nodes.map(&:id)
    first = nodes[0]
    assert_equal ['Demo', 'class', 3, 3, 'apps/demo.rb', 5],
                 [first.label, first.kind, first.community, first.degree, first.file, first.line]
    assert_includes(-1000..1000, first.x)
    assert_includes(-1000..1000, first.y)
    edge = GraphMapData.edges[0]
    assert_equal [0, 2, 'inherits', 'EXTRACTED', 3],
                 [edge.src, edge.dst, edge.relation, edge.provenance, edge.weight]
  end

  def test_row_objects_parse_their_fields
    node = GraphMapNode.new("N\t7\tFiles\tclass\t4\t12\tapps/files.rb\t4\t-10\t20".split("\t"))
    assert_equal [7, 'Files', 'class', 4, 12, 'apps/files.rb', 4, -10, 20],
                 [node.id, node.label, node.kind, node.community, node.degree, node.file, node.line, node.x, node.y]
    edge = GraphMapEdge.new("E\t1\t2\tcalls\tINFERRED\t5".split("\t"))
    assert_equal [1, 2, 'calls', 'INFERRED', 5],
                 [edge.src, edge.dst, edge.relation, edge.provenance, edge.weight]
  end

  def test_load_is_idempotent_and_lazy
    nodes = GraphMapData.nodes
    assert_same nodes, GraphMapData.nodes
    HW.memory = [0] * 32
    assert_same nodes, GraphMapData.nodes
    assert_predicate GraphMapData, :present?
    assert_equal 6, GraphMapData.edges.size
  end

  def test_empty_map_is_unavailable
    load_image(container_bytes("XMAP\t0\t0\t0"), 16)
    refute_predicate GraphMapData, :present?
    assert_equal [[], [], 0, 0, 0], [GraphMapData.nodes, GraphMapData.edges, GraphMapData.node_count,
                                     GraphMapData.edge_count, GraphMapData.community_count]
  end

  def test_absent_address_and_bad_magic_degrade_to_empty
    load_image(@bytes, 0)
    refute_predicate GraphMapData, :present?
    assert_empty GraphMapData.nodes
    load_image([0] * 32, 8)
    refute_predicate GraphMapData, :present?
    assert_empty GraphMapData.edges
  end

  def test_truncated_and_corrupt_data_never_raise
    load_image([1, 2, 3], 16)
    refute_predicate GraphMapData, :present?
    assert_equal [0, 0, 0], [GraphMapData.node_count, GraphMapData.edge_count, GraphMapData.community_count]
    huge = "XMAP#{[12, 0xFFFFFFFF].pack('V2')}".b
    load_image(huge, 16)
    refute_predicate GraphMapData, :present?
    corrupt = "XMAP#{[12, 3].pack('V2')}".b + [255, 0, 0].pack('C*')
    load_image(corrupt, 16)
    refute_predicate GraphMapData, :present?
    assert_empty GraphMapData.nodes
  end

  def test_malformed_body_and_count_mismatch_degrade_to_empty
    ["YMAP\t0\t0\t0", "XMAP\t2\t0\t0\nN\t0\tA\tclass\t0\t1\ta.rb\t1\t0\t0",
     "XMAP\t0\t0\t0\nZ\tbad"].each do |body|
      load_image(container_bytes(body), 16)
      refute_predicate GraphMapData, :present?
      assert_empty GraphMapData.nodes
      assert_empty GraphMapData.edges
    end
  end

  def test_generated_empty_map_bytes_are_unavailable
    missing = File.join(@dir, 'missing.bin')
    out = File.join(@dir, 'empty.c')
    capture_io { GraphMapBuild.build(missing, out) }
    load_image(c_array_bytes(File.read(out)), 16)
    refute_predicate GraphMapData, :present?
    assert_equal [[], [], 0, 0, 0], [GraphMapData.nodes, GraphMapData.edges, GraphMapData.node_count,
                                     GraphMapData.edge_count, GraphMapData.community_count]
  end
end
