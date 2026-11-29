## lane_map_view.gd — the level from above: lanes, doors, objectives, and click to pick one.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## A [LaneGraph] is authored by walking around the level and clicking, which is the right way to
## place a route and the wrong way to reason about a NIGHT. "Which door feeds the west anchor"
## and "is anything coming through the back" are questions about the whole level at once, and
## you cannot see the whole level from inside it. So the config menu opens on this.
##
## Drawn with `_draw` over the graph's own tessellation rather than as a pre-baked texture: the
## graph is edited in-game by [LaneAuthor], and a map that needed re-exporting after every edit
## would be wrong exactly when someone was changing things.
##
## Purely a view plus a hit test. It never edits the graph — picking emits, and what a pick
## MEANS is the menu's business.
class_name LaneMapView
extends Control

## A node was clicked. `kind` is the [LaneGraph] node kind, so a caller can ignore everything
## that is not a door without asking the graph again.
signal node_picked(node: int, kind: int)

## Screen pixels of slack around the drawn graph.
@export var padding: float = 28.0
## How near a click has to land, in pixels. Generous: the markers are small and the thing being
## picked is a decision, not a precision task.
@export var pick_radius: float = 22.0
@export var show_labels: bool = true

var graph: LaneGraph:
	set(value):
		graph = value
		queue_redraw()
## Highlighted node index, or -1. Set by the owner, not by clicking — the map shows a selection,
## it does not own one.
var selected: int = -1:
	set(value):
		selected = value
		queue_redraw()

const COL_LANE := Color(0.36, 0.62, 0.82, 0.85)
const COL_DOOR := Color(0.45, 0.95, 0.55)
const COL_OBJECTIVE := Color(1.0, 0.45, 0.35)
const COL_JUNCTION := Color(0.75, 0.78, 0.85, 0.8)
const COL_WAY := Color(0.5, 0.54, 0.62, 0.6)
const COL_SELECT := Color(1.0, 0.9, 0.35)

var _scale: float = 1.0
var _offset: Vector2 = Vector2.ZERO


func _ready() -> void:
	custom_minimum_size = Vector2(400.0, 260.0)
	resized.connect(queue_redraw)


## World XZ -> map pixels. Public because the hit test, the labels and any future overlay all
## have to agree about where a point on the floor lands on screen.
func world_to_map(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z) * _scale + _offset


func _draw() -> void:
	if graph == null or graph.node_count() == 0:
		draw_string(get_theme_default_font(), Vector2(12.0, 24.0),
			"no lane graph", HORIZONTAL_ALIGNMENT_LEFT, -1, 14,
			Color(0.7, 0.7, 0.75))
		return
	_fit()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.06, 0.07, 0.10), true)

	# Lanes first so the markers sit on top of them.
	for e in graph.edge_count():
		var pts := graph.tessellate(e)
		if pts.size() < 2:
			continue
		var line := PackedVector2Array()
		for p in pts:
			line.push_back(world_to_map(p))
		draw_polyline(line, COL_LANE, 2.0, true)
		_draw_arrow(line)

	for n in graph.node_count():
		_draw_node(n)


## One chevron at the middle of a lane. Direction matters more on a map than anywhere else —
## a two-door level where both routes merge looks identical to one where they cross until you
## can see which way the traffic runs.
func _draw_arrow(line: PackedVector2Array) -> void:
	if line.size() < 2:
		return
	@warning_ignore("integer_division")
	var mid := line.size() / 2
	var a := line[maxi(mid - 1, 0)]
	var b := line[mini(mid, line.size() - 1)]
	var d := b - a
	if d.length_squared() < 1.0:
		return
	d = d.normalized()
	var side := Vector2(-d.y, d.x)
	var tip := (a + b) * 0.5
	draw_line(tip, tip - d * 8.0 + side * 5.0, COL_LANE, 2.0, true)
	draw_line(tip, tip - d * 8.0 - side * 5.0, COL_LANE, 2.0, true)


func _draw_node(n: int) -> void:
	var kind := graph.node_kind(n)
	var at := world_to_map(graph.node_position(n))
	var picked := n == selected
	match kind:
		LaneGraph.NODE_DOOR:
			# Square: a door is where things come IN, and it has to be findable at a glance in a
			# level with a dozen waypoints.
			var r := 7.0
			draw_rect(Rect2(at - Vector2(r, r), Vector2(r, r) * 2.0), COL_DOOR, true)
		LaneGraph.NODE_OBJECTIVE:
			var pts := PackedVector2Array([at + Vector2(0.0, -9.0), at + Vector2(9.0, 0.0),
				at + Vector2(0.0, 9.0), at + Vector2(-9.0, 0.0)])
			draw_colored_polygon(pts, COL_OBJECTIVE)
		LaneGraph.NODE_JUNCTION:
			draw_circle(at, 5.0, COL_JUNCTION)
		_:
			draw_circle(at, 2.5, COL_WAY)

	if picked:
		draw_arc(at, 14.0, 0.0, TAU, 24, COL_SELECT, 2.0, true)

	if not show_labels:
		return
	var id := graph.node_id(n)
	if id == &"" or kind == LaneGraph.NODE_WAY:
		return          # every waypoint labelled turns the map into a wall of text
	draw_string(get_theme_default_font(), at + Vector2(11.0, 4.0), String(id),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
		COL_SELECT if picked else Color(0.85, 0.88, 0.94))


## Fit the graph into the control, preserving aspect.
##
## Recomputed every draw rather than cached: the panel resizes, and the graph itself changes
## while the level is being authored. It is a handful of vector ops over a level's nodes.
func _fit() -> void:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for n in graph.node_count():
		var p := graph.node_position(n)
		lo = lo.min(Vector2(p.x, p.z))
		hi = hi.max(Vector2(p.x, p.z))
	# The curves bulge outside the straight line between their nodes, so a box drawn round the
	# nodes alone clips the lanes at the edges of the map.
	for e in graph.edge_count():
		for p in graph.tessellate(e):
			lo = lo.min(Vector2(p.x, p.z))
			hi = hi.max(Vector2(p.x, p.z))
	if lo.x > hi.x:
		_scale = 1.0
		_offset = size * 0.5
		return
	var span := hi - lo
	var room := size - Vector2(padding, padding) * 2.0
	# A single door, or a perfectly straight lane, gives a zero-width span in one axis; without
	# the floor that is a divide by zero and the map vanishes.
	_scale = minf(room.x / maxf(span.x, 0.001), room.y / maxf(span.y, 0.001))
	_scale = clampf(_scale, 0.001, 60.0)
	_offset = size * 0.5 - (lo + hi) * 0.5 * _scale


func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	var n := node_at(mb.position)
	if n >= 0:
		accept_event()
		node_picked.emit(n, graph.node_kind(n))


## Nearest node to a point in map pixels, or -1.
##
## Doors win ties within the pick radius: they are the thing anyone is clicking a map to get at,
## and a door sitting on top of a waypoint should not be unpickable because the waypoint's
## centre happened to be a pixel closer.
func node_at(at: Vector2) -> int:
	if graph == null:
		return -1
	var best := -1
	var best_d := pick_radius
	var best_door := false
	for n in graph.node_count():
		var d := world_to_map(graph.node_position(n)).distance_to(at)
		if d > pick_radius:
			continue
		var is_door := graph.node_kind(n) == LaneGraph.NODE_DOOR
		if best >= 0 and best_door and not is_door:
			continue
		if d < best_d or (is_door and not best_door):
			best = n
			best_d = d
			best_door = is_door
	return best
