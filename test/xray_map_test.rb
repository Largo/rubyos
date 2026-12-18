# Host tests of XrayMap with stubs for the kernel's GraphMapData, Theme,
# Gfx, UI and Canvas. Run: ruby test/xray_map_test.rb
require 'minitest/autorun'

class GraphMapNode
  attr_reader :id, :label, :kind, :community, :degree, :file, :line, :x, :y

  def initialize(id, label, kind, community, degree, file, line, x, y)
    @id = id
    @label = label
    @kind = kind
    @community = community
    @degree = degree
    @file = file
    @line = line
    @x = x
    @y = y
  end
end

class GraphMapEdge
  attr_reader :src, :dst, :relation, :provenance, :weight

  def initialize(src, dst, relation, provenance, weight)
    @src = src
    @dst = dst
    @relation = relation
    @provenance = provenance
    @weight = weight
  end
end

module Theme
  WINDOW = 0xFF1C1D26
  PANEL = 0xFF252733
  FIELD = 0xFF14151C
  BORDER = 0xFF343747
  TEXT = 0xFFE8E9F0
  DIM = 0xFF9095A8
  FAINT = 0xFF5A5F73
  ACCENT = 0xFFE5245E
  ACCENT2 = 0xFF7C5CFF
  BLUE = 0xFF4C9AFF
  GREEN = 0xFF3DD68C
  YELLOW = 0xFFFFC145
  ORANGE = 0xFFFF8A3D
  SELECTION = 0x664C9AFF
end

module Gfx
  UI = 0
  BOLD = 1
  MONO = 2
  SMALL = 3
  TITLE = 4
  HUGE = 5

  def self.alpha(color, alpha) = (color.to_i & 0xFFFFFF) | (alpha.to_i << 24)

  def self.mix256(from, to, weight)
    keep = 256 - weight
    red_blue = ((((from & 0xFF00FF) * keep) + ((to & 0xFF00FF) * weight)) >> 8) & 0xFF00FF
    alpha_green = ((((from >> 8) & 0xFF00FF) * keep) + (((to >> 8) & 0xFF00FF) * weight)) & 0xFF00FF00
    red_blue | alpha_green
  end
end

module UI
  def self.inside?(rect, x, y)
    x >= rect[0] && y >= rect[1] && x < rect[0] + rect[2] && y < rect[1] + rect[3]
  end

  def self.text_fit(canvas, x, y, text, _room, color, font = Gfx::UI)
    canvas.text(x, y, text.to_s, color, font)
  end
end

module GraphMapData
  class << self
    attr_accessor :present_value, :node_list, :edge_list, :community_total

    def present? = @present_value

    def nodes = @present_value ? (@node_list || []) : []
    def edges = @present_value ? (@edge_list || []) : []
    def node_count = nodes.size
    def edge_count = edges.size
    def community_count = @present_value ? (@community_total || 0) : 0
  end
end

class FakeCanvas
  attr_reader :calls

  def initialize
    @calls = []
  end

  def fill(x, y, w, h, color) = record(:fill, x, y, w, h, color)
  def rrect(x, y, w, h, radius, color) = record(:rrect, x, y, w, h, radius, color)
  def rrect_line(x, y, w, h, radius, color) = record(:rrect_line, x, y, w, h, radius, color)
  def line(x0, y0, x1, y1, color) = record(:line, x0, y0, x1, y1, color)
  def circle(cx, cy, radius, color) = record(:circle, cx, cy, radius, color)
  def clip(x, y, w, h) = record(:clip, x, y, w, h)
  def noclip = record(:noclip)

  def text(x, y, str, color, font = Gfx::UI)
    record(:text, x, y, str, color, font)
    x + (str.to_s.length * 7)
  end

  def text_w(str, _font = Gfx::UI) = str.to_s.length * 7

  def text_center(x, y, w, h, str, color, font = Gfx::UI)
    record(:text_center, x, y, w, h, str, color, font)
  end

  private

  def record(kind, *args)
    @calls << [kind, *args]
  end
end

require_relative '../apps/xray_map'

class XrayMapTest < Minitest::Test
  FakeKey = Struct.new(:name, :char)
  FakeMouse = Struct.new(:kind, :x, :y, :button, :wheel)
  FakeClass = Struct.new(:name)

  def setup
    @nodes = [
      GraphMapNode.new(0, 'Raster', 'class', 0, 12, 'lib/raster.rb', 5, -100, 0),
      GraphMapNode.new(1, 'Canvas', 'class', 1, 8, 'lib/gfx.rb', 123, 100, 50),
      GraphMapNode.new(2, 'FileStore', 'class', 2, 4, 'lib/files.rb', 10, 0, -100),
      GraphMapNode.new(3, 'files', 'file', 0, 1, 'lib/files.rb', 0, 50, 100)
    ]
    @edges = [
      GraphMapEdge.new(0, 1, 'inherits', 'EXTRACTED', 3),
      GraphMapEdge.new(1, 2, 'calls', 'INFERRED', 1),
      GraphMapEdge.new(0, 99, 'calls', 'EXTRACTED', 1)
    ]
    GraphMapData.present_value = true
    GraphMapData.node_list = @nodes
    GraphMapData.edge_list = @edges
    GraphMapData.community_total = 3
    @map = XrayMap.new
    @map.fit(10, 20, 200, 100)
  end

  def key(name, char = '') = FakeKey.new(name, char)
  def mouse(kind, x = 0, y = 0, wheel = 0) = FakeMouse.new(kind, x, y, 1, wheel)

  def test_fallback_when_absent
    GraphMapData.present_value = false
    map = XrayMap.new
    refute_predicate map, :available?
    assert_equal [0, 0, 0], [map.node_count, map.edge_count, map.community_count]
    assert_equal :none, map.key(key('m', 'm'))
    assert_equal :none, map.mouse(mouse('down', 10, 10))
    map.fit(0, 0, 300, 200)
    canvas = FakeCanvas.new
    map.draw(canvas)
    center = canvas.calls.find { |call| call[0] == :text_center }
    refute_nil center
    assert_equal XrayMap::UNAVAILABLE, center[5]
  end

  def test_fit_and_projection
    x0, y0 = @map.project(@nodes[0])
    x1, y1 = @map.project(@nodes[1])
    _x2, y2 = @map.project(@nodes[2])
    _x3, y3 = @map.project(@nodes[3])
    assert_operator x0, :>=, 10
    assert_operator x1, :<=, 210
    assert_operator y2, :>=, 20
    assert_operator y3, :<=, 120
    assert_equal 110, (x0 + x1) / 2
    assert_equal 70, (y2 + y3) / 2
    assert_equal x1 - x0, y3 - y2
    assert_equal 52, x1 - x0
    assert_equal 70, y0
    assert_equal 83, y1
  end

  def test_fit_resets_camera
    @map.key(key('right'))
    @map.key(key('=', '+'))
    @map.fit(10, 20, 200, 100)
    assert_equal 100, @map.zoom
    assert_equal 0, @map.pan_x
    assert_equal 0, @map.pan_y
  end

  def test_hit_testing_and_selection
    px, py = @map.project(@nodes[0])
    assert_same @nodes[0], @map.hit(px, py)
    assert_same @nodes[0], @map.hit(px + 5, py - 4)
    assert_nil @map.hit(px + 100, py + 60)
    assert_same @nodes[0], @map.select_by_label('Raster')
    @map.select(@nodes[1])
    assert_same @nodes[1], @map.selected
    assert_equal 'Canvas', @map.selected_label
    assert_equal 'class', @map.selected.kind
    assert_equal 'lib/gfx.rb', @map.selected.file
    assert_equal 123, @map.selected.line
    @map.select(nil)
    assert_nil @map.selected
    assert_equal '', @map.selected_label
    assert_same @nodes[2], @map.select_by_label('FileStore')
    assert_nil @map.select_by_label('Missing')
    assert_equal 'FileStore', @map.selected_label
    @map.mouse(mouse('down', px, py))
    assert_same @nodes[0], @map.selected
  end

  def test_pan_keys_and_wasd
    start_x, = @map.project(@nodes[0])
    assert_equal :changed, @map.key(key('right'))
    assert_equal XrayMap::PAN_STEP, @map.pan_x
    assert_equal start_x + XrayMap::PAN_STEP, @map.project(@nodes[0])[0]
    @map.key(key('left'))
    assert_equal 0, @map.pan_x
    @map.key(key('down'))
    assert_equal XrayMap::PAN_STEP, @map.pan_y
    @map.key(key('up'))
    assert_equal 0, @map.pan_y
    @map.key(key('d'))
    assert_equal XrayMap::PAN_STEP, @map.pan_x
    @map.key(key('a'))
    @map.key(key('s'))
    assert_equal XrayMap::PAN_STEP, @map.pan_y
    @map.key(key('w'))
    assert_equal 0, @map.pan_y
  end

  def test_zoom_keys_wheel_and_reset
    assert_equal :changed, @map.key(key('+', '+'))
    assert_equal 100 + XrayMap::ZOOM_STEP, @map.zoom
    @map.key(key('-', '-'))
    assert_equal 100, @map.zoom
    @map.key(key('=', '+'))
    assert_equal 100 + XrayMap::ZOOM_STEP, @map.zoom
    assert_equal :changed, @map.mouse(mouse('wheel', 50, 50, -1))
    assert_equal 100 + XrayMap::ZOOM_STEP + XrayMap::WHEEL_ZOOM, @map.zoom
    @map.mouse(mouse('wheel', 50, 50, 1))
    assert_equal 100 + XrayMap::ZOOM_STEP, @map.zoom
    40.times { @map.mouse(mouse('wheel', 50, 50, -1)) }
    assert_equal XrayMap::ZOOM_MAX, @map.zoom
    80.times { @map.mouse(mouse('wheel', 50, 50, 1)) }
    assert_equal XrayMap::ZOOM_MIN, @map.zoom
    assert_equal :changed, @map.key(key('home'))
    assert_equal [100, 0, 0], [@map.zoom, @map.pan_x, @map.pan_y]
  end

  def test_drag_and_release
    @map.mouse(mouse('down', 5, 5))
    assert_equal :changed, @map.mouse(mouse('drag', 25, 30))
    assert_equal [20, 25], [@map.pan_x, @map.pan_y]
    @map.mouse(mouse('drag', 30, 25))
    assert_equal [25, 20], [@map.pan_x, @map.pan_y]
    assert_equal :none, @map.mouse(mouse('up', 30, 25))
    assert_equal :none, @map.mouse(mouse('drag', 40, 40))
    assert_equal [25, 20], [@map.pan_x, @map.pan_y]
  end

  def test_key_handling_m_enter_and_unknown
    assert XrayMap.toggle_key?(key('m', 'm'))
    assert XrayMap.toggle_key?(key('M', 'M'))
    refute XrayMap.toggle_key?(key('n', 'n'))
    assert_equal :list, @map.key(key('m'))
    assert_equal :list, @map.key(key('M'))
    assert_equal :none, @map.key(key('enter'))
    @map.select(@nodes[0])
    assert_equal :open, @map.key(key('enter'))
    assert_equal :none, @map.key(key('z'))
    assert_equal :changed, @map.key(key('f', 'f'))
  end

  def test_focus_neighborhood_centers_and_zooms_community
    far = GraphMapNode.new(4, 'Far', 'class', 3, 1, 'far.rb', 1, 500, 500)
    @nodes << far
    GraphMapData.node_list = @nodes
    map = XrayMap.new
    map.fit(10, 20, 200, 100)
    map.select(@nodes[0])
    assert_equal :changed, map.focus_neighborhood
    x0, y0 = map.project(@nodes[0])
    x3, y3 = map.project(@nodes[3])
    assert_in_delta 110, (x0 + x3) / 2, 1
    assert_in_delta 70, (y0 + y3) / 2, 1
    assert_operator map.zoom, :>, 100
    assert_operator map.zoom, :<=, XrayMap::NEIGHBORHOOD_MAX_ZOOM
    assert_equal :none, map.focus_neighborhood(nil)
  end

  def test_draw_calls_without_raising
    @map.fit(0, 0, 640, 400)
    @map.select(@nodes[0])
    canvas = FakeCanvas.new
    @map.draw(canvas)
    kinds = canvas.calls.map { |call| call[0] }
    assert_includes kinds, :clip
    assert_includes kinds, :fill
    assert_includes kinds, :noclip
    assert_equal 4, kinds.count(:circle)
    assert_equal 2, kinds.count(:line)
    assert_operator kinds.count(:rrect_line), :>=, 2
    texts = canvas.calls.select { |call| call[0] == :text }.map { |call| call[3] }
    assert(texts.any? { |text| text.include?('Raster') })
    assert(texts.any? { |text| text.include?('4 nodes') })
    assert(texts.any? { |text| text.include?('3 edges') })
    assert(texts.any? { |text| text.include?('lib/raster.rb:5') })
    assert(texts.any? { |text| text.include?('degree 12') })
  end

  def test_draw_narrow_does_not_raise
    @map.fit(0, 0, 80, 60)
    @map.select(@nodes[0])
    canvas = FakeCanvas.new
    @map.draw(canvas)
    kinds = canvas.calls.map { |call| call[0] }
    assert_equal 4, kinds.count(:circle)
    assert_includes kinds, :fill
  end

  def test_community_coloring_and_radius
    assert_equal @map.node_color(@nodes[0]), @map.node_color(@nodes[3])
    refute_equal @map.node_color(@nodes[0]), @map.node_color(@nodes[1])
    assert_equal @map.community_color(10), @map.community_color(10)
    @nodes.each do |node|
      radius = @map.node_radius(node)
      assert_operator radius, :>=, XrayMap::MIN_RADIUS
      assert_operator radius, :<=, XrayMap::MAX_RADIUS
    end
    heavy = GraphMapNode.new(9, 'Heavy', 'class', 4, 999, 'x.rb', 1, 0, 0)
    assert_equal XrayMap::MAX_RADIUS, @map.node_radius(heavy)
  end

  def test_label_selection_sync_helper
    classes = [FakeClass.new('Canvas'), FakeClass.new('Raster')]
    assert_equal 1, @map.class_index_for(classes, 'Raster')
    assert_equal 0, @map.class_index_for(classes, 'Canvas')
    assert_nil @map.class_index_for(classes, 'Missing')
    assert_nil @map.class_index_for(classes)
    @map.select(@nodes[1])
    assert_equal 0, @map.class_index_for(classes)
    @map.select_by_label('Raster')
    assert_equal 1, @map.class_index_for(classes)
  end
end
