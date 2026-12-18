# The map view of X-ray: a deterministic 2D plan of the kernel's classes,
# modules and files, laid out by the build (lib/graph_map_data.rb).
# XrayMap owns the camera, hit testing, selection and drawing of that plan.
class XrayMap
  UNAVAILABLE = 'This kernel was built without the map data.'.freeze
  SCALE_UNIT = 1000
  MAP_PAD = 24
  PAN_STEP = 32
  ZOOM_STEP = 20
  WHEEL_ZOOM = 20
  ZOOM_MIN = 20
  ZOOM_MAX = 600
  NEIGHBORHOOD_MAX_ZOOM = 500
  HIT_RADIUS = 12
  MIN_RADIUS = 3
  MAX_RADIUS = 8
  MAX_PAN = 4000
  LEGEND_H = 42
  DETAILS_H = 70
  DETAILS_W = 360
  PALETTE = [
    Theme::ACCENT, Theme::ACCENT2, Theme::BLUE, Theme::GREEN,
    Theme::YELLOW, Theme::ORANGE, 0xFF14B8A6, 0xFFEC4899,
    0xFF60A5FA, 0xFFA3E635
  ].freeze

  def self.toggle_key?(event)
    name = event.name.to_s
    %w[m M].include?(name) || event.char.to_s.downcase == 'm'
  end

  attr_reader :selected, :zoom, :pan_x, :pan_y, :community_count

  def initialize
    @rect_x = 0
    @rect_y = 0
    @rect_w = 1
    @rect_h = 1
    @zoom = 100
    @pan_x = 0
    @pan_y = 0
    @dragging = false
    @drag_x = 0
    @drag_y = 0
    @selected = nil
    @min_x = 0
    @max_x = 0
    @min_y = 0
    @max_y = 0
    @center_x = 0
    @center_y = 0
    @fit_scale = SCALE_UNIT
    load_data
  end

  def available? = !@nodes.empty?
  def node_count = @nodes.length
  def edge_count = @edges.length
  def selected_label = @selected ? @selected.label.to_s : ''

  # Fits the whole map into (x, y, w, h) and resets the camera.
  def fit(x, y, w, h)
    @rect_x = x.to_i
    @rect_y = y.to_i
    @rect_w = [w.to_i, 1].max
    @rect_h = [h.to_i, 1].max
    compute_bounds
    compute_fit
    reset
  end

  # Updates the map rect (on resize) without losing pan/zoom.
  def layout(x, y, w, h)
    w = [w.to_i, 1].max
    h = [h.to_i, 1].max
    return if x.to_i == @rect_x && y.to_i == @rect_y && w == @rect_w && h == @rect_h

    @rect_x = x.to_i
    @rect_y = y.to_i
    @rect_w = w
    @rect_h = h
    compute_fit
  end

  def reset
    @zoom = 100
    @pan_x = 0
    @pan_y = 0
  end

  # Centers the selected node's community and zooms it into view.
  def focus_neighborhood(node = @selected)
    return :none unless available? && node

    community = node.community.to_i
    min_x = node.x.to_i
    max_x = min_x
    min_y = node.y.to_i
    max_y = min_y
    @nodes.each do |other|
      next unless other.community.to_i == community

      x = other.x.to_i
      y = other.y.to_i
      min_x = x if x < min_x
      max_x = x if x > max_x
      min_y = y if y < min_y
      max_y = y if y > max_y
    end
    span_x = [max_x - min_x, 1].max
    span_y = [max_y - min_y, 1].max
    avail_w = [@rect_w - (2 * MAP_PAD), 1].max
    avail_h = [@rect_h - (2 * MAP_PAD), 1].max
    desired = [avail_w * SCALE_UNIT / span_x, avail_h * SCALE_UNIT / span_y].min
    zoom = desired * 100 / [@fit_scale, 1].max
    @zoom = zoom.clamp(100, NEIGHBORHOOD_MAX_ZOOM)
    scale = current_scale
    center_x = (min_x + max_x) / 2
    center_y = (min_y + max_y) / 2
    @pan_x = (-(((center_x - @center_x) * scale) / SCALE_UNIT)).clamp(-MAX_PAN, MAX_PAN)
    @pan_y = (-(((center_y - @center_y) * scale) / SCALE_UNIT)).clamp(-MAX_PAN, MAX_PAN)
    :changed
  end

  def current_scale = [@fit_scale * @zoom / 100, 1].max

  def project_x(node)
    @rect_x + (@rect_w / 2) + @pan_x + (((node.x.to_i - @center_x) * current_scale) / SCALE_UNIT)
  end

  def project_y(node)
    @rect_y + (@rect_h / 2) + @pan_y + (((node.y.to_i - @center_y) * current_scale) / SCALE_UNIT)
  end

  def project(node) = [project_x(node), project_y(node)]

  def node_color(node) = community_color(node.community)

  def community_color(community)
    cid = community.to_i.abs
    base = PALETTE[cid % PALETTE.length]
    shade = ((cid / PALETTE.length) % 3) * 32
    return base if shade == 0

    Gfx.mix256(base, Theme::TEXT, shade)
  end

  def node_radius(node)
    (MIN_RADIUS + (node.degree.to_i / 4)).clamp(MIN_RADIUS, MAX_RADIUS)
  end

  def select(node)
    @selected = node
  end

  def select_by_label(label)
    text = label.to_s
    return nil if text.empty?

    @nodes.each do |node|
      if node.label.to_s == text
        @selected = node
        return node
      end
    end
    nil
  end

  # Index into classes whose name matches label (or the selected node's label).
  def class_index_for(classes, label = nil)
    text = label.nil? ? selected_label : label.to_s
    return nil if text.empty?

    classes.each_with_index do |klass, index|
      return index if klass.name.to_s == text
    end
    nil
  end

  def hit(x, y, threshold = HIT_RADIUS)
    limit = [threshold.to_i, 1].max
    limit_sq = limit * limit
    px = x.to_i
    py = y.to_i
    best = nil
    best_d = limit_sq + 1
    @nodes.each do |node|
      dx = project_x(node) - px
      dy = project_y(node) - py
      dist = (dx * dx) + (dy * dy)
      if dist <= limit_sq && dist < best_d
        best = node
        best_d = dist
      end
    end
    best
  end

  # Returns :list, :open, :changed or :none.
  def key(event)
    return :none unless available?

    action = named_key(event.name.to_s)
    action == :none ? char_key(event.char.to_s) : action
  end

  # Returns :changed or :none.
  def mouse(event)
    return :none unless available?

    case event.kind
    when 'down' then mouse_down(event)
    when 'drag' then mouse_drag(event)
    when 'up'
      @dragging = false
      :none
    when 'wheel' then mouse_wheel(event)
    else :none
    end
  end

  def draw(canvas)
    unless available?
      draw_unavailable(canvas)
      return
    end
    canvas.clip(@rect_x, @rect_y, @rect_w, @rect_h)
    canvas.fill(@rect_x, @rect_y, @rect_w, @rect_h, Theme::FIELD)
    draw_edges(canvas)
    draw_nodes(canvas)
    draw_selection(canvas)
    draw_legend(canvas)
    draw_details(canvas)
    canvas.noclip
  end

  private

  def load_data
    if GraphMapData.present?
      @nodes = GraphMapData.nodes
      @edges = GraphMapData.edges
      @community_count = GraphMapData.community_count.to_i
    else
      @nodes = []
      @edges = []
      @community_count = 0
    end
    @by_id = []
    @nodes.each { |node| @by_id[node.id.to_i] = node }
    @selected = nil
    compute_bounds
    compute_fit
  end

  def named_key(name)
    case name
    when 'm', 'M' then :list
    when 'left', 'a', 'A'
      pan_by(-PAN_STEP, 0)
      :changed
    when 'right', 'd', 'D'
      pan_by(PAN_STEP, 0)
      :changed
    when 'up', 'w', 'W'
      pan_by(0, -PAN_STEP)
      :changed
    when 'down', 's', 'S'
      pan_by(0, PAN_STEP)
      :changed
    when '+', '='
      zoom_by(ZOOM_STEP)
      :changed
    when '-', '_'
      zoom_by(-ZOOM_STEP)
      :changed
    when 'home'
      reset
      :changed
    when 'f', 'F' then focus_neighborhood
    when 'enter' then @selected ? :open : :none
    else :none
    end
  end

  def char_key(char)
    case char
    when '+', '='
      zoom_by(ZOOM_STEP)
      :changed
    when '-', '_'
      zoom_by(-ZOOM_STEP)
      :changed
    when 'm', 'M' then :list
    when 'f', 'F' then focus_neighborhood
    else :none
    end
  end

  def pan_by(dx, dy)
    @pan_x = (@pan_x + dx).clamp(-MAX_PAN, MAX_PAN)
    @pan_y = (@pan_y + dy).clamp(-MAX_PAN, MAX_PAN)
  end

  def zoom_by(step)
    @zoom = (@zoom + step).clamp(ZOOM_MIN, ZOOM_MAX)
  end

  def mouse_down(event)
    @dragging = true
    @drag_x = event.x.to_i
    @drag_y = event.y.to_i
    @selected = hit(@drag_x, @drag_y)
    :changed
  end

  def mouse_drag(event)
    return :none unless @dragging

    x = event.x.to_i
    y = event.y.to_i
    pan_by(x - @drag_x, y - @drag_y)
    @drag_x = x
    @drag_y = y
    :changed
  end

  def mouse_wheel(event)
    wheel = event.wheel.to_i
    zoom_by(-wheel * WHEEL_ZOOM) if wheel != 0
    :changed
  end

  def draw_unavailable(canvas)
    canvas.fill(@rect_x, @rect_y, @rect_w, @rect_h, Theme::FIELD)
    canvas.text_center(@rect_x, @rect_y, @rect_w, @rect_h, UNAVAILABLE, Theme::DIM, Gfx::UI)
  end

  def draw_edges(canvas)
    @edges.each do |edge|
      from = node_by_id(edge.src)
      to = node_by_id(edge.dst)
      next unless from && to

      canvas.line(project_x(from), project_y(from), project_x(to), project_y(to), edge_color(edge))
    end
  end

  def node_by_id(id)
    index = id.to_i
    return nil if index < 0 || index >= @by_id.length

    @by_id[index]
  end

  def edge_color(edge)
    weight = [edge.weight.to_i, 1].max
    Gfx.alpha(Theme::BLUE, [48 + (weight * 12), 150].min)
  end

  def draw_nodes(canvas)
    @nodes.each do |node|
      px = project_x(node)
      py = project_y(node)
      next if off_map?(px, py)

      canvas.circle(px, py, node_radius(node), node_color(node))
    end
  end

  def off_map?(px, py)
    pad = MAX_RADIUS + 4
    px < @rect_x - pad || px > @rect_x + @rect_w + pad ||
      py < @rect_y - pad || py > @rect_y + @rect_h + pad
  end

  def draw_selection(canvas)
    return unless @selected

    px = project_x(@selected)
    py = project_y(@selected)
    ring = node_radius(@selected) + 3
    canvas.rrect_line(px - ring, py - ring, ring * 2, ring * 2, ring, Theme::TEXT)
    lx = [px - 50, @rect_x + 6].max
    ly = [py - ring - 16, @rect_y + 6].max
    UI.text_fit(canvas, lx, ly, @selected.label.to_s, 150, Theme::TEXT, Gfx::SMALL)
  end

  def draw_legend(canvas)
    w = panel_width(280)
    x = @rect_x + 10
    y = @rect_y + 10
    canvas.rrect(x, y, w, LEGEND_H, 8, Gfx.alpha(Theme::PANEL, 220))
    canvas.rrect_line(x, y, w, LEGEND_H, 8, Theme::BORDER)
    text = "#{@nodes.length} nodes  #{@edges.length} edges  #{@community_count} communities"
    UI.text_fit(canvas, x + 10, y + 7, text, [w - 20, 1].max, Theme::TEXT, Gfx::SMALL)
    UI.text_fit(canvas, x + 10, y + 23, "zoom #{@zoom}%  click a node", [w - 20, 1].max, Theme::DIM, Gfx::SMALL)
  end

  def panel_width(preferred)
    room = [@rect_w - 20, 1].max
    room < 80 ? room : [preferred, room].min
  end

  def draw_details(canvas)
    return unless @selected && details_room?

    w = panel_width(DETAILS_W)
    x = @rect_x + 10
    y = @rect_y + @rect_h - DETAILS_H - 10
    canvas.rrect(x, y, w, DETAILS_H, 8, Gfx.alpha(Theme::PANEL, 232))
    canvas.rrect_line(x, y, w, DETAILS_H, 8, Theme::BORDER)
    node = @selected
    UI.text_fit(canvas, x + 10, y + 6, node.label.to_s, [w - 20, 1].max, Theme::TEXT, Gfx::UI)
    meta = "#{node.kind}  •  community #{node.community}  •  degree #{node.degree}"
    UI.text_fit(canvas, x + 10, y + 27, meta, [w - 20, 1].max, Theme::DIM, Gfx::SMALL)
    UI.text_fit(canvas, x + 10, y + 47, location_text(node), [w - 20, 1].max, Theme::DIM, Gfx::SMALL)
  end

  def details_room? = @rect_h >= 170 && @rect_w >= 160

  def location_text(node)
    line = node.line.to_i
    line > 0 ? "#{node.file}:#{line}" : node.file.to_s
  end

  def compute_bounds
    if @nodes.empty?
      @min_x = 0
      @max_x = 0
      @min_y = 0
      @max_y = 0
      return
    end
    first = @nodes[0]
    min_x = first.x.to_i
    max_x = min_x
    min_y = first.y.to_i
    max_y = min_y
    @nodes.each do |node|
      x = node.x.to_i
      y = node.y.to_i
      min_x = x if x < min_x
      max_x = x if x > max_x
      min_y = y if y < min_y
      max_y = y if y > max_y
    end
    @min_x = min_x
    @max_x = max_x
    @min_y = min_y
    @max_y = max_y
  end

  def compute_fit
    avail_w = [@rect_w - (2 * MAP_PAD), 1].max
    avail_h = [@rect_h - (2 * MAP_PAD), 1].max
    span_x = [@max_x - @min_x, 1].max
    span_y = [@max_y - @min_y, 1].max
    scale_x = avail_w * SCALE_UNIT / span_x
    scale_y = avail_h * SCALE_UNIT / span_y
    @fit_scale = [scale_x, scale_y].min
    @fit_scale = 1 if @fit_scale < 1
    @center_x = (@min_x + @max_x) / 2
    @center_y = (@min_y + @max_y) / 2
  end
end
