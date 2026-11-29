## lane_view.gd — draws a [LaneGraph] so a designer can see what they built.
##
## Used by [LaneAuthor] while placing, and usable on its own as a debug overlay in a live
## level. Rebuilds only on [method refresh], never per frame: the graph changes on a click,
## not on a tick.
##
## Reads the graph through the same query API the movement code uses ([code]tessellate[/code],
## [code]right_dist[/code]) — so if the ribbon looks wrong here, the ghosts walk wrong too.
## That is the point of drawing it from the queries rather than from the raw markers.
class_name LaneView
extends Node3D

## Node ball colours, indexed by LaneGraph.NodeKind.
const KIND_COLOR := {
	LaneGraph.NODE_DOOR: Color(0.3, 1.0, 0.45),        # spawn doorway
	LaneGraph.NODE_WAY: Color(0.7, 0.72, 0.78),        # plain waypoint
	LaneGraph.NODE_JUNCTION: Color(1.0, 0.82, 0.25),   # split or merge
	LaneGraph.NODE_OBJECTIVE: Color(1.0, 0.3, 0.3),    # Ecto-Rig / Sub-Anchor
}
const KIND_RADIUS := {
	LaneGraph.NODE_DOOR: 0.42,
	LaneGraph.NODE_WAY: 0.22,
	LaneGraph.NODE_JUNCTION: 0.34,
	LaneGraph.NODE_OBJECTIVE: 0.55,
}

const RIBBON_COLOR := Color(0.25, 0.75, 1.0, 0.22)
const CENTER_COLOR := Color(0.55, 0.95, 1.0, 0.9)
const MARKER_COLOR := Color(1.0, 1.0, 1.0, 0.8)
## Chevrons every this many metres, so travel direction is readable without labels.
const ARROW_SPACING := 3.0
const ARROW_LEN := 0.9
const ARROW_WIDE := 0.45
## Lifted off the floor or the ribbon z-fights the ground plane.
const LIFT := 0.05

var graph: LaneGraph

@export var show_ribbon: bool = true
@export var show_markers: bool = true
@export var show_nodes: bool = true
## Draw through walls and through everything standing on the lane.
##
## ON is right while AUTHORING — a designer has to see the line behind the shelf they are
## standing next to. OFF is right in play: an overlaid ribbon paints straight over the
## barricades and turrets sitting on the lane, so the thing you just placed disappears under
## the diagram of where it was placed. [LaneAuthor] flips this with its own mode.
@export var overlay: bool = false:
	set(v):
		overlay = v
		if _mat != null:
			_mat.no_depth_test = v
			refresh()

var _mesh: ImmediateMesh
var _mi: MeshInstance3D
var _nodes_root: Node3D
var _mat: StandardMaterial3D
## The chain currently being placed, drawn dashed ahead of the committed graph.
var _preview: PackedVector3Array = PackedVector3Array()


func _ready() -> void:
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.vertex_color_use_as_albedo = true
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.no_depth_test = overlay
	_mat.render_priority = 1

	_mesh = ImmediateMesh.new()
	_mi = MeshInstance3D.new()
	_mi.mesh = _mesh
	_mi.material_override = _mat
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mi)

	_nodes_root = Node3D.new()
	_nodes_root.name = "Nodes"
	add_child(_nodes_root)


func set_graph(g: LaneGraph) -> void:
	graph = g
	refresh()


## The chain of points the author tool has placed but not yet committed to an edge.
func set_preview(points: PackedVector3Array) -> void:
	_preview = points
	refresh()


func refresh() -> void:
	if _mesh == null:
		return
	_mesh.clear_surfaces()
	for c in _nodes_root.get_children():
		c.queue_free()
	if graph == null:
		return

	for e in graph.edge_count():
		if show_ribbon:
			_draw_ribbon(e)
		_draw_centerline(e)
		_draw_arrows(e)
		if show_markers:
			for m in graph.edge_markers(e):
				_dot(m, MARKER_COLOR, 0.11)

	if _preview.size() >= 2:
		_draw_polyline(_preview, Color(1.0, 0.9, 0.4, 0.9), 0.14)
	if show_markers:
		for p in _preview:
			_dot(p, Color(1.0, 0.9, 0.4), 0.13)

	if show_nodes:
		for n in graph.node_count():
			var kind := graph.node_kind(n)
			_dot(graph.node_position(n), KIND_COLOR.get(kind, Color.WHITE),
				KIND_RADIUS.get(kind, 0.25))


# ------------------------------------------------------------------------------ drawing

## Triangle strip along the baked curve, `edge_width` to either side. Width comes from
## [method LaneGraph.right_dist], the same call the follow rule uses to spread a crowd
## across the lane — so what you see is literally the space the ghosts will occupy.
func _draw_ribbon(e: int) -> void:
	var pts := graph.tessellate(e)
	if pts.size() < 2:
		return
	var w: float = graph.edge_width(e)
	var total := graph.edge_length(e)
	var step := total / float(pts.size() - 1)

	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in pts.size():
		var d: float = step * float(i)
		var r := graph.right_dist(e, d)
		var p := pts[i] + Vector3.UP * LIFT
		_mesh.surface_set_color(RIBBON_COLOR)
		_mesh.surface_add_vertex(p - r * w)
		_mesh.surface_set_color(RIBBON_COLOR)
		_mesh.surface_add_vertex(p + r * w)
	_mesh.surface_end()


func _draw_centerline(e: int) -> void:
	var pts := graph.tessellate(e)
	if pts.size() < 2:
		return
	_draw_polyline(pts, CENTER_COLOR, 0.06)


## Flat quads rather than LINE primitives: line width is a driver hint in Vulkan and is
## simply ignored, which made every lane a one-pixel thread at any distance.
func _draw_polyline(pts: PackedVector3Array, col: Color, half_w: float) -> void:
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in pts.size():
		var fwd: Vector3
		if i == 0:
			fwd = pts[1] - pts[0]
		elif i == pts.size() - 1:
			fwd = pts[i] - pts[i - 1]
		else:
			fwd = pts[i + 1] - pts[i - 1]
		var r := fwd.cross(Vector3.UP)
		r = r.normalized() if r.length_squared() > 1e-6 else Vector3.RIGHT
		var p := pts[i] + Vector3.UP * (LIFT + 0.01)
		_mesh.surface_set_color(col)
		_mesh.surface_add_vertex(p - r * half_w)
		_mesh.surface_set_color(col)
		_mesh.surface_add_vertex(p + r * half_w)
	_mesh.surface_end()


## Which way do ghosts travel? On a merge the answer is not guessable from the shape.
func _draw_arrows(e: int) -> void:
	var total := graph.edge_length(e)
	if total < ARROW_SPACING:
		return
	var d := ARROW_SPACING * 0.5
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	while d < total:
		var p := graph.sample_dist(e, d) + Vector3.UP * (LIFT + 0.02)
		var f := graph.tangent_dist(e, d)
		var r := graph.right_dist(e, d)
		_mesh.surface_set_color(CENTER_COLOR)
		_mesh.surface_add_vertex(p + f * ARROW_LEN)
		_mesh.surface_set_color(CENTER_COLOR)
		_mesh.surface_add_vertex(p - r * ARROW_WIDE)
		_mesh.surface_set_color(CENTER_COLOR)
		_mesh.surface_add_vertex(p + r * ARROW_WIDE)
		d += ARROW_SPACING
	_mesh.surface_end()


func _dot(pos: Vector3, col: Color, radius: float) -> void:
	var mi := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = radius
	s.height = radius * 2.0
	s.radial_segments = 10
	s.rings = 6
	mi.mesh = s
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	m.no_depth_test = overlay
	m.render_priority = 2
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nodes_root.add_child(mi)
	mi.position = pos + Vector3.UP * (LIFT + radius * 0.5)
