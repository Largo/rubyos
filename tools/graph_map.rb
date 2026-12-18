#!/usr/bin/env ruby
# Builds the 2D map data of the X-ray app from a gfy graph.bin artifact:
# projects the graph's files, modules and classes to map nodes, collapses
# edges through their owning map node, computes a deterministic integer 2D
# layout, packs the rows with XrayPack and writes the C array linked into
# the kernel. docs/XRAY_MAP.md describes the layout and format.
#
#   ruby tools/graph_map.rb GRAPH_BIN OUT_C
require_relative '../lib/xray_pack'
require_relative 'xray_packer'

class GraphMapFormatError < StandardError; end

module GraphMapBuild
  FormatError = GraphMapFormatError
end

class GraphMapReader
  MAGIC = 'GPHYBIN1'.b.freeze
  HEADER_BYTES = 44
  NODE_BYTES = 36
  EDGE_BYTES = 16
  KINDS = 10

  RawNode = Struct.new(:id, :key, :label, :file, :line, :community, :kind, :degree_in, :degree_out)
  RawEdge = Struct.new(:src, :dst, :relation, :provenance)
  Graph = Struct.new(:nodes, :edges)

  def initialize(data)
    @data = data.b
  end

  def parse
    parse_header
    @strings, pos = read_strings(HEADER_BYTES, @string_count)
    pos = skip_labels(pos)
    pos = (pos + 3) & ~3
    nodes, pos = read_nodes(pos)
    edges = read_edges(pos)
    Graph.new(nodes, edges)
  end

  private

  def parse_header
    fields = read(0, HEADER_BYTES, 'header').unpack('a8V2V2V5')
    magic = fields[0]
    version = fields[1]
    @string_count = fields[5]
    @node_count = fields[6]
    @edge_count = fields[7]
    @label_count = fields[8]
    raise GraphMapFormatError, 'not a GPHYBIN1 graph (bad magic)' unless magic == MAGIC
    raise GraphMapFormatError, "unsupported graph version #{version}" unless version == 1
    raise GraphMapFormatError, "implausible string count #{@string_count}" if @string_count > @data.bytesize / 4
    raise GraphMapFormatError, "implausible label count #{@label_count}" if @label_count > @data.bytesize / 8
  end

  def read_strings(pos, count)
    strings = []
    count.times do
      length = u32(pos, 'string length')
      pos += 4
      strings << clean(read(pos, length, 'string'))
      pos += length
    end
    [strings, pos]
  end

  def skip_labels(pos)
    @label_count.times do
      u32(pos, 'community id')
      length = u32(pos + 4, 'community label length')
      pos += 8
      read(pos, length, 'community label')
      pos += length
    end
    pos
  end

  def read_nodes(pos)
    expected = pos + (@node_count * NODE_BYTES) + (@edge_count * EDGE_BYTES)
    raise GraphMapFormatError, 'truncated node or edge records' if expected > @data.bytesize
    raise GraphMapFormatError, 'unexpected trailing bytes after edge records' unless expected == @data.bytesize

    nodes = []
    @node_count.times do |index|
      fields = read(pos, NODE_BYTES, "node #{index}").unpack('V8CCCC')
      pos += NODE_BYTES
      nodes << make_node(index, fields)
    end
    [nodes, pos]
  end

  def make_node(index, fields)
    key_id, label_id, file_id, line, _line_end, community, degree_in, degree_out, kind = fields
    check_string_id(key_id, index)
    check_string_id(label_id, index)
    check_string_id(file_id, index)
    raise GraphMapFormatError, "node #{index} has unknown kind #{kind}" if kind >= KINDS

    key = @strings[key_id]
    label = @strings[label_id]
    file = @strings[file_id]
    label = key if label.empty?
    label = file if label.empty?
    label = "node #{index}" if label.empty?
    RawNode.new(index, key, label, file, line, community, kind, degree_in, degree_out)
  end

  def check_string_id(id, node_index)
    raise GraphMapFormatError, "node #{node_index} references missing string #{id}" if id >= @strings.size
  end

  def read_edges(pos)
    edges = []
    @edge_count.times do |index|
      fields = read(pos, EDGE_BYTES, "edge #{index}").unpack('V2CCCCV')
      pos += EDGE_BYTES
      src, dst, relation, provenance = fields
      raise GraphMapFormatError, "edge #{index} references missing node" if src >= @node_count || dst >= @node_count
      raise GraphMapFormatError, "edge #{index} has unknown relation #{relation}" if relation > 6
      raise GraphMapFormatError, "edge #{index} has unknown provenance #{provenance}" if provenance > 2

      edges << RawEdge.new(src, dst, relation, provenance)
    end
    edges
  end

  def u32(pos, what)
    read(pos, 4, what).unpack1('V')
  end

  def read(pos, length, what)
    if pos < 0 || length < 0 || pos + length > @data.bytesize
      raise GraphMapFormatError, "truncated #{what} at byte #{pos}"
    end

    @data.byteslice(pos, length)
  end

  def clean(bytes)
    bytes.dup.force_encoding('UTF-8').scrub('?').gsub(/[\t\r\n]+/, ' ').strip
  end
end

# Projects a parsed graph to map nodes and collapsed edges.
class GraphMapProjector
  KINDS = { 0 => 'file', 1 => 'module', 2 => 'class' }.freeze
  RELATIONS = { 0 => 'defines', 1 => 'imports', 2 => 'calls', 3 => 'inherits', 4 => 'inherits',
                5 => 'references', 6 => 'references' }.freeze
  RELATION_RANK = { 'inherits' => 0, 'imports' => 1, 'references' => 2, 'calls' => 3,
                    'defines' => 4 }.freeze
  PROVENANCE = %w[EXTRACTED INFERRED AMBIGUOUS].freeze
  PROVENANCE_RANK = { 'EXTRACTED' => 0, 'INFERRED' => 1, 'AMBIGUOUS' => 2 }.freeze
  MAX_OWNER_DEPTH = 8
  WEIGHT_LIMIT = 999

  MapNode = Struct.new(:id, :orig_id, :label, :kind, :community, :degree, :file, :line, :x, :y)
  MapEdge = Struct.new(:src, :dst, :relation, :provenance, :weight)
  Result = Struct.new(:nodes, :edges, :community_count)

  def initialize(graph)
    @raw_nodes = graph.nodes
    @raw_edges = graph.edges
  end

  def project
    build_ownership
    nodes = map_nodes
    edges = collapse_edges
    assign_degrees(nodes, edges)
    Result.new(nodes, edges, count_communities(nodes))
  end

  private

  def build_ownership
    @map_ids = {}
    @raw_nodes.each { |node| @map_ids[node.id] = true if KINDS.key?(node.kind) }
    @parents = {}
    @raw_edges.each do |edge|
      next unless edge.relation == 0

      dst = edge.dst
      @parents[dst] = edge.src if !@parents.key?(dst) || edge.src < @parents[dst]
    end
    @file_owners = {}
    @raw_nodes.each do |node|
      next unless node.kind == 0

      @file_owners[node.file] = node.id if !@file_owners.key?(node.file) || node.id < @file_owners[node.file]
    end
    @owners = {}
  end

  def map_nodes
    nodes = @raw_nodes.filter_map do |node|
      next unless @map_ids[node.id]

      line = node.kind == 0 ? 0 : node.line
      MapNode.new(nil, node.id, node.label, KINDS[node.kind], node.community, 1, node.file, line, 0, 0)
    end
    nodes.sort_by! { |node| [node.label, node.file, node.kind, node.orig_id] }
    nodes.each_with_index { |node, index| node.id = index }
    @orig_to_local = {}
    nodes.each { |node| @orig_to_local[node.orig_id] = node.id }
    nodes
  end

  def collapse_edges
    aggregated = {}
    @raw_edges.each do |edge|
      src_orig = owner_of(edge.src)
      dst_orig = owner_of(edge.dst)
      next unless src_orig && dst_orig

      src = @orig_to_local[src_orig]
      dst = @orig_to_local[dst_orig]
      next if src.nil? || dst.nil? || src == dst

      aggregate(aggregated, [src, dst], RELATIONS[edge.relation], PROVENANCE[edge.provenance])
    end
    aggregated.values.sort_by { |edge| [edge.src, edge.dst] }
  end

  def aggregate(aggregated, key, relation, provenance)
    edge = aggregated[key]
    unless edge
      aggregated[key] = MapEdge.new(key[0], key[1], relation, provenance, 1)
      return
    end
    edge.relation = relation if RELATION_RANK[relation] < RELATION_RANK[edge.relation]
    edge.provenance = provenance if PROVENANCE_RANK[provenance] < PROVENANCE_RANK[edge.provenance]
    edge.weight += 1 if edge.weight < WEIGHT_LIMIT
  end

  def owner_of(orig_id)
    return @owners[orig_id] if @owners.key?(orig_id)

    owner = resolve_owner(orig_id)
    @owners[orig_id] = owner
    owner
  end

  def resolve_owner(orig_id)
    return orig_id if @map_ids[orig_id]

    current = orig_id
    depth = 0
    while depth < MAX_OWNER_DEPTH
      parent = @parents[current]
      break unless parent
      return parent if @map_ids[parent]

      current = parent
      depth += 1
    end
    @file_owners[@raw_nodes[orig_id].file]
  end

  def assign_degrees(nodes, edges)
    counts = Array.new(nodes.size, 0)
    edges.each do |edge|
      counts[edge.src] += 1
      counts[edge.dst] += 1
    end
    nodes.each_with_index { |node, index| node.degree = counts[index] < 1 ? 1 : counts[index] }
  end

  def count_communities(nodes)
    communities = {}
    nodes.each { |node| communities[node.community] = true }
    communities.size
  end
end

# Deterministic community-clustered placement: communities are shelf-packed
# cells, nodes spiral from the cell center (hubs nearest), then the whole
# map is centered and scaled into the bounded integer world.
class GraphMapLayout
  SPACING = 64
  ROW_WIDTH = 1760
  WORLD_LIMIT = 980
  GOLDEN_ANGLE = 2.399963229728653

  def initialize(nodes)
    @nodes = nodes
  end

  def apply
    return if @nodes.empty?

    groups = @nodes.group_by(&:community).sort_by { |community, list| [-list.size, community] }
    pack_groups(groups)
    center_and_limit
  end

  private

  def pack_groups(groups)
    x = 0
    y = 0
    row_height = 0
    groups.each do |group|
      list = group[1]
      cols = Math.sqrt(list.size).ceil
      side = cols * SPACING
      if x > 0 && x + side > ROW_WIDTH
        x = 0
        y += row_height
        row_height = 0
      end
      place_group(list, x + (side / 2), y + (side / 2))
      x += side
      row_height = side if side > row_height
    end
  end

  def place_group(list, cx, cy)
    ordered = list.sort_by { |node| [-node.degree, node.id] }
    ordered.each_with_index do |node, index|
      radius = SPACING * 0.45 * Math.sqrt(index)
      angle = index * GOLDEN_ANGLE
      node.x = cx + (radius * Math.cos(angle)).round
      node.y = cy + (radius * Math.sin(angle)).round
    end
  end

  def center_and_limit
    xs = @nodes.map(&:x)
    ys = @nodes.map(&:y)
    dx = (xs.min + xs.max) / 2
    dy = (ys.min + ys.max) / 2
    @nodes.each do |node|
      node.x -= dx
      node.y -= dy
    end
    max_abs = @nodes.map { |node| [node.x.abs, node.y.abs].max }.max
    scale = max_abs > WORLD_LIMIT ? WORLD_LIMIT.to_f / max_abs : 1.0
    @nodes.each do |node|
      node.x = (node.x * scale).round
      node.y = (node.y * scale).round
    end
  end
end

# Packs the map rows into the XMAP container (header + XrayPack text).
class GraphMapWriter
  HEADER_BYTES = 12

  def initialize(nodes, edges, community_count)
    @nodes = nodes
    @edges = edges
    @community_count = community_count
  end

  def bytes
    @bytes ||= "XMAP#{[HEADER_BYTES, packed.bytesize].pack('V2')}".b + packed
  end

  private

  def packed
    @packed ||= XrayPack.pack(body.b.bytes).pack('C*').b
  end

  def body
    rows = ["XMAP\t#{@nodes.size}\t#{@edges.size}\t#{@community_count}"]
    @nodes.each do |node|
      rows << ['N', node.id, node.label, node.kind, node.community, node.degree, node.file, node.line,
               node.x, node.y].join("\t")
    end
    @edges.each do |edge|
      rows << ['E', edge.src, edge.dst, edge.relation, edge.provenance, edge.weight].join("\t")
    end
    rows.join("\n")
  end
end

module GraphMapBuild
  Reader = GraphMapReader
  Projector = GraphMapProjector
  Layout = GraphMapLayout
  Writer = GraphMapWriter

  def self.generate(graph_path)
    missing = graph_path.nil? || graph_path.empty? || !File.exist?(graph_path)
    if missing
      warn "graph_map: #{graph_path} not found; writing an empty map"
      result = Projector::Result.new([], [], 0)
    else
      graph = Reader.new(File.binread(graph_path)).parse
      result = Projector.new(graph).project
    end
    Layout.new(result.nodes).apply
    bytes = Writer.new(result.nodes, result.edges, result.community_count).bytes
    [bytes, stats_for(result)]
  end

  def self.stats_for(result)
    xs = result.nodes.map(&:x)
    ys = result.nodes.map(&:y)
    { nodes: result.nodes.size, edges: result.edges.size, communities: result.community_count,
      min_x: xs.min || 0, max_x: xs.max || 0, min_y: ys.min || 0, max_y: ys.max || 0 }
  end

  def self.build(graph_path, out_path)
    bytes, stats = generate(graph_path)
    File.write(out_path, c_source(bytes))
    stats[:bytes] = bytes.bytesize
    warn "graph_map: #{stats[:nodes]} nodes, #{stats[:edges]} edges, #{stats[:communities]} communities, " \
         "#{stats[:bytes]} bytes, layout x #{stats[:min_x]}..#{stats[:max_x]} y #{stats[:min_y]}..#{stats[:max_y]}"
    stats
  end

  # the data as a C array, and the function the kernel's Ruby calls to find it
  def self.c_source(bytes)
    rows = bytes.bytes.each_slice(24).map { |row| "#{row.join(',')}," }
    "/* Generated by tools/graph_map.rb: the 2D map data of the X-ray app. */\n" \
      "static const unsigned char rubyos_graph_map[] = {\n#{rows.join("\n")}\n};\n" \
      "long hw_graph_map(void) { return (long)rubyos_graph_map; }\n"
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: #{$PROGRAM_NAME} GRAPH_BIN OUT_C" unless ARGV.size == 2
  begin
    GraphMapBuild.build(ARGV[0], ARGV[1])
  rescue GraphMapFormatError => e
    abort "graph_map: #{e.message}"
  end
end
