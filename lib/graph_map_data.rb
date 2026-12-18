# The 2D map of RubyOS's graph, for the X-ray app: files, modules and classes
# with a deterministic layout and the edges between them. tools/graph_map.rb
# writes it at build time as an array of bytes in the kernel image;
# docs/XRAY_MAP.md has the format.
require_relative 'xray_pack'

# One node of the map: a file, module or class of the kernel
class GraphMapNode
  attr_reader :id, :label, :kind, :community, :degree, :file, :line, :x, :y

  # fields: a row of the map, split at its tabs ('N' then the fields)
  def initialize(fields)
    at = fields[0] == 'N' ? 1 : 0
    @id = fields[at].to_i
    @label = fields[at + 1]
    @kind = fields[at + 2]
    @community = fields[at + 3].to_i
    @degree = fields[at + 4].to_i
    @file = fields[at + 5]
    @line = fields[at + 6].to_i
    @x = fields[at + 7].to_i
    @y = fields[at + 8].to_i
  end
end

# One collapsed edge of the map
class GraphMapEdge
  attr_reader :src, :dst, :relation, :provenance, :weight

  # fields: a row of the map, split at its tabs ('E' then the fields)
  def initialize(fields)
    at = fields[0] == 'E' ? 1 : 0
    @src = fields[at].to_i
    @dst = fields[at + 1].to_i
    @relation = fields[at + 2]
    @provenance = fields[at + 3]
    @weight = fields[at + 4].to_i
  end
end

module GraphMapData
  ffi_func :hw_graph_map, [], :long

  MAGIC = [88, 77, 65, 80].freeze # XMAP
  HEADER_BYTES = 12
  MAX_OFFSET = 1_048_576
  MAX_BODY = 1_048_576
  MAX_NODES = 100_000
  MAX_EDGES = 500_000

  @nodes = []
  @edges = []
  @community_count = 0
  @loaded = false

  # false when the kernel was built without a graph map (or its data is bad)
  def self.present?
    load_data
    !@nodes.empty?
  end

  def self.nodes
    load_data
    @nodes
  end

  def self.edges
    load_data
    @edges
  end

  def self.node_count
    load_data
    @nodes.size
  end

  def self.edge_count
    load_data
    @edges.size
  end

  def self.community_count
    load_data
    @community_count
  end

  # lazy, idempotent: a missing, truncated or corrupt map becomes an empty one
  def self.load_data
    return if @loaded

    @loaded = true
    @nodes = []
    @edges = []
    @community_count = 0
    begin
      parse_data
    rescue StandardError
      @nodes = []
      @edges = []
      @community_count = 0
    end
  end

  # 32 bits, low byte first
  def self.number(bytes, first)
    bytes[first] | (bytes[first + 1] << 8) | (bytes[first + 2] << 16) | (bytes[first + 3] << 24)
  end

  # length bytes of the data, as they are in the image
  def self.bytes(offset, length)
    address = GraphMapData.hw_graph_map + offset
    out = []
    index = 0
    while index < length
      byte = HW.hw_peek8(address + index)
      return nil if byte.nil? || byte < 0 || byte > 255

      out << byte
      index += 1
    end
    out
  end

  def self.parse_data
    address = GraphMapData.hw_graph_map
    return if address.nil? || address <= 0

    header = bytes(0, HEADER_BYTES)
    return if header.nil? || header[0, 4] != MAGIC

    offset = number(header, 4)
    length = number(header, 8)
    return if offset < HEADER_BYTES || offset > MAX_OFFSET
    return if length < 1 || length > MAX_BODY

    packed = bytes(offset, length)
    return if packed.nil?

    unpacked = XrayPack.unpack(packed)
    text = string(unpacked, 0, unpacked.size)
    parse_rows(text.split("\n"))
  end

  def self.parse_rows(rows)
    return if rows.empty?

    header = rows[0].split("\t")
    return unless header[0] == 'XMAP' && header.size == 4

    node_count = header[1].to_i
    edge_count = header[2].to_i
    community_count = header[3].to_i
    return if node_count < 0 || edge_count < 0 || community_count < 0
    return if node_count > MAX_NODES || edge_count > MAX_EDGES

    nodes = []
    edges = []
    index = 1
    while index < rows.size
      fields = rows[index].split("\t")
      if fields[0] == 'N'
        return unless fields.size == 10

        nodes << GraphMapNode.new(fields)
      elsif fields[0] == 'E'
        return unless fields.size == 6

        edges << GraphMapEdge.new(fields)
      else
        return
      end
      index += 1
    end
    return unless nodes.size == node_count && edges.size == edge_count

    @nodes = nodes
    @edges = edges
    @community_count = community_count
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
