## lane_author.gd — in-game placement tool for ghost lanes.
##
## Walk the level, click along the route ghosts should take, and the line curves through
## your markers. Spec: res://Docs/Ghosts/DEFENSE_LANES_SPEC.md
##
## The rule that makes splits and merges work without a separate mode: a click within
## [constant SNAP_RADIUS] of an existing node REUSES that node instead of making a new one.
##
##   merge — end a new chain on an existing objective    (two doorways, one Ecto-Rig)
##   split — start a new chain from an existing node     (one doorway, two Sub-Anchors)
##
## Why every click is NOT a node: smoothing is per edge. If each click became a node, every
## edge would be a single straight segment between two points and nothing would curve. So
## interior clicks are MARKERS the curve passes through, and nodes appear only where the
## topology actually needs one — the ends of a chain and the places lanes meet.
##
## ONE PRESS DRAWS ONE LANE. [K] arms the tool, you click the route, and reaching an OBJECTIVE
## both closes the lane and switches the tool back off — so the ordinary state of the game is
## "not authoring", and a stray click after finishing a route cannot drop a doorway in the
## middle of the level. Drawing a second lane is another [K], deliberately. See
## [member close_on_objective] for the continuous mode.
##
## ONE RULE FOR ENDING: arriving at a node that ALREADY EXISTS finishes the lane and the
## session. Creating a new endpoint is the same full stop for an OBJECTIVE (nothing routes
## onward from one) but not for a JUNCTION, which exists precisely to carry on from — so [J]
## drops one and keeps the pen down.
##
## Controls (while author mode is on — [K]):
##   LMB     place a marker. The first one opens a chain with a spawn DOORWAY.
##           On an existing node: opens the chain THERE if none is open (that is a split),
##           otherwise merges the lane into it and ends the session.
##   RMB     delete the marker under the cursor — this lane's, or an existing lane's.
##   F       finish on a NEW OBJECTIVE. Ends the session; how the first lane on an empty
##           level ends, when there is nothing yet to click.
##   J       JUNCTION. With a lane open, ends it on a new junction and immediately carries on
##           from there. With none open, drops a junction INTO the existing lane under the
##           cursor — splitting it in two — and starts drawing from it.
##   Z       undo the last marker, or the last committed edge when no chain is open.
##   X       clear everything.
##   [ / ]   narrow / widen the lane being drawn.
##   ENTER   save   ·   L  load   ·   C  validate and print
class_name LaneAuthor
extends Node3D

signal changed
signal saved(path: String)
signal loaded(path: String)
## A lane was closed. `end_node` is what it ended on, `ended_session` is whether the tool
## switched itself off as a result — a HUD wants to say which of the two just happened.
signal path_finished(edge: int, end_node: int, ended_session: bool)

## Click this close to an existing node and it is reused rather than duplicated. Wide
## enough to hit reliably with a first-person crosshair from a few metres away.
const SNAP_RADIUS := 1.6
const AIM_RANGE := 60.0
const LANE_WIDTH_MIN := 0.4
const LANE_WIDTH_MAX := 6.0
## Markers sit just off the floor so a lane never z-fights the ground it was drawn on.
const FLOOR_LIFT := 0.05
## How near the crosshair has to land to a marker to delete it. Tighter than [constant
## SNAP_RADIUS], because deleting the wrong marker is worse than missing.
const MARKER_PICK := 1.1
## How near an existing lane the crosshair has to land for [J] to split it.
const RIBBON_PICK := 2.5

## Base enemy walk speed the fallback checks are measured against. Player speed should sit at
## roughly 1.5x this or the fallback is unreachable however long the lane is.
## Finishing a lane ends the drawing session, not just the lane.
##
## Every ending except a new JUNCTION is a full stop: the route got where it was going. That
## makes "not authoring" the resting state, which matters because every click in author mode
## places geometry — left on, an absent-minded click after finishing a lane does nothing;
## turned off, it drops a doorway wherever the crosshair happened to be.
##
## Set false for continuous authoring: lanes then close but the tool stays armed, which is
## faster when laying out a whole level in one go.
@export var close_on_objective: bool = true

@export var defense_walk_speed: float = 2.6
## How many seconds a wave must spend walking the last edge to an objective after breaking
## through, so the player has time to get there. See [method validate_defense].
@export var defense_min_leg_seconds: float = 8.0
## How near an objective counts as fallback ground.
@export var defense_footprint_radius: float = 6.0
## Metres of lane that must run inside that radius for a fallback line to be buildable.
@export var defense_min_footprint_lane: float = 8.0

var graph: LaneGraph
var view: LaneView
var camera: Camera3D

var active: bool = false
var lane_width: float = 1.25

## The chain being placed: the node it starts from, plus the interior markers so far.
var _chain_from: int = -1
var _chain_points: PackedVector3Array = PackedVector3Array()
## Edges created this session, newest last — what [Z] walks back through.
var _history: PackedInt32Array = PackedInt32Array()

var _save_path: String = ""
var _last_message: String = ""


func setup(p_graph: LaneGraph, p_view: LaneView, p_camera: Camera3D,
		p_save_path: String = "") -> void:
	graph = p_graph
	view = p_view
	camera = p_camera
	# What a player authors goes in their library (Docs/Content.md); a host that ships a
	# level passes its own path.
	_save_path = p_save_path
	if _save_path.is_empty():
		_save_path = "user://library/defense/default_lanes.tres"
	if view != null:
		view.set_graph(graph)


func set_active(on: bool) -> void:
	active = on
	if not on:
		_abandon_chain()
	# See-through lanes while placing, solid ones in play — otherwise the ribbon paints over
	# every barricade and turret standing on it.
	if view != null:
		view.overlay = on
	_refresh()


func toggle() -> void:
	set_active(not active)


# ------------------------------------------------------------------------------- input

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if (event as InputEventKey).keycode == KEY_K:
			toggle()
			get_viewport().set_input_as_handled()
			return
	if not active:
		return

	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		match (event as InputEventMouseButton).button_index:
			MOUSE_BUTTON_LEFT:
				_place()
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_RIGHT:
				_delete_marker()
				get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).keycode:
			KEY_F: _finish(LaneGraph.NODE_OBJECTIVE)
			KEY_J: _junction()
			KEY_Z: _undo()
			KEY_X: _clear()
			KEY_BRACKETLEFT: _set_width(lane_width - 0.25)
			KEY_BRACKETRIGHT: _set_width(lane_width + 0.25)
			KEY_ENTER, KEY_KP_ENTER: save()
			KEY_L: load_from_disk()
			KEY_C: _report_validation()
			_: return
		get_viewport().set_input_as_handled()


## Where the crosshair meets the world. Physics raycast, so lanes land on the actual floor
## and on top of ramps rather than on a guessed y=0 plane.
func aim_point(out: Array) -> bool:
	if camera == null:
		return false
	var from := camera.global_position
	var to := from - camera.global_transform.basis.z * AIM_RANGE
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return false
	out.append((hit["position"] as Vector3) + Vector3.UP * FLOOR_LIFT)
	return true


func node_under_cursor() -> int:
	var out: Array = []
	if not aim_point(out):
		return -1
	return _node_near(out[0])


func _node_near(p: Vector3) -> int:
	if graph == null:
		return -1
	var best := -1
	var best_d := SNAP_RADIUS
	for n in graph.node_count():
		var d := graph.node_position(n).distance_to(p)
		if d < best_d:
			best_d = d
			best = n
	return best


# ---------------------------------------------------------------------------- placement

func _place() -> void:
	var out: Array = []
	if not aim_point(out):
		_msg("no surface under the crosshair")
		return
	place_at(out[0])


## One click's worth of authoring at a world point, with the aiming already done.
##
## Split from [method _place] so the DECISION — open a chain, add a marker, merge, finish — can
## be driven without a camera and a physics world: a headless check of this flow is worth far
## more than one of the raycast, and a host with a different input source (a map click, a level
## script) gets it for free.
##
## Refuses while the tool is off, and that guard lives HERE rather than at the call site. Off
## has to mean off: finishing a lane switches the tool off precisely so the next click cannot
## drop a doorway in the middle of the level, and a public entry point that skipped the check
## would hand that footgun straight back to every host.
func place_at(p: Vector3) -> void:
	if graph == null or not active:
		return
	var snap := _node_near(p)

	if _chain_from < 0:
		# Opening a chain. Landing on an existing node continues from it (that is how a
		# second lane leaves a junction); otherwise this is a new spawn doorway.
		if snap >= 0:
			_chain_from = snap
			_msg("chain from %s" % _kind_name(graph.node_kind(snap)))
		else:
			_chain_from = graph.add_node(p, LaneGraph.NODE_DOOR, "")
			_msg("DOORWAY placed — click along the route, then click an OBJECTIVE to end it"
				+ " ([F] makes a new one)")
		_refresh()
		return

	if snap >= 0 and snap != _chain_from:
		# Merge. Arriving at a node that ALREADY EXISTS is a finished lane whatever kind it is
		# — the route got where it was going. Growing a branch off that node is a separate
		# decision, made by arming the tool again and clicking it.
		_msg("merged into %s" % _kind_name(graph.node_kind(snap)))
		_commit(snap)
		return

	_chain_points.push_back(p)
	_msg("marker %d" % _chain_points.size())
	_refresh()


## Close the open chain on a brand new end node of `kind`.
func _finish(kind: int) -> void:
	if _chain_from < 0:
		_msg("no chain open")
		return
	if _chain_points.is_empty():
		_msg("chain needs at least one marker before it can end")
		return
	var last := _chain_points[_chain_points.size() - 1]
	_chain_points.remove_at(_chain_points.size() - 1)   # the last marker becomes the node
	var to := graph.add_node(last, kind, "")
	_msg("%s placed" % _kind_name(kind))
	# A NEW junction is the one ending that is not a full stop: it exists to carry on from, so
	# the pen stays down and the next click continues from it. An objective is terminal.
	_commit(to, kind == LaneGraph.NODE_JUNCTION)


## Turn the open chain into one edge, its interior markers included.
##
## `carry_on` keeps the tool armed and opens a fresh chain from `to` — the [J] case, where the
## point of the node is that the route continues past it.
func _commit(to: int, carry_on: bool = false) -> void:
	var e := graph.add_edge(_chain_from, to)
	if e < 0:
		_msg("edge rejected (same node at both ends?)")
		_abandon_chain()
		return
	graph.set_edge_marker_list(e, _chain_points)
	graph.set_edge_width(e, lane_width)
	# A node with traffic on both sides IS a junction; relabel it so the view colours it
	# and so validate() stops calling a through-route a dead end.
	_reclassify(_chain_from)
	_reclassify(to)
	_history.push_back(e)
	_abandon_chain()

	if carry_on:
		# Straight into the next lane from the node just placed, so a route with a branch point
		# in the middle of it is one continuous act of drawing rather than three.
		_chain_from = to
		_msg("%s — carry on from here, or [K] to stop" % _last_message)
		_refresh()
		path_finished.emit(e, to, false)
		return

	var ended := close_on_objective
	if ended:
		_msg("%s — lane complete, author mode off. [K] to draw another." % _last_message)
		set_active(false)      # calls _refresh itself
	else:
		_refresh()
	path_finished.emit(e, to, ended)


## Right-click: begin a fresh chain out of an existing node. This is the split case —
## the second lane leaving a junction toward a different objective.
## RMB. Deletes the marker under the crosshair — the lane being drawn first, then any lane
## already committed.
##
## The lane in hand takes priority because that is the one the player is looking at and just
## misplaced. Editing a finished lane's markers is the same operation and worth having, but it
## must never win a tie against the one being drawn.
func _delete_marker() -> void:
	var out: Array = []
	if not aim_point(out):
		return
	_delete_marker_at(out[0])


## The deletion itself, with the aiming already done — split from [method _delete_marker] for
## the same reason [method place_at] is: the decision is worth checking headless, the raycast
## is not.
func _delete_marker_at(p: Vector3) -> void:
	if graph == null or not active:
		return

	var best := -1
	var best_d := MARKER_PICK
	for i in _chain_points.size():
		var d := _chain_points[i].distance_to(p)
		if d < best_d:
			best_d = d
			best = i
	if best >= 0:
		_chain_points.remove_at(best)
		_msg("marker removed — %d left on this lane" % _chain_points.size())
		_refresh()
		return

	var be := -1
	var bi := -1
	var bd := MARKER_PICK
	for e in graph.edge_count():
		var ms := graph.edge_markers(e)
		for i in ms.size():
			var d := ms[i].distance_to(p)
			if d < bd:
				bd = d
				be = e
				bi = i
	if be < 0:
		_msg("no marker under the crosshair (RMB deletes one)")
		return
	var keep := graph.edge_markers(be)
	keep.remove_at(bi)
	graph.set_edge_marker_list(be, keep)
	_msg("marker removed from an existing lane")
	_refresh()


## [J]. Two meanings, both "put a junction here".
##
## With a lane open it ends that lane on a new junction and CARRIES ON from it, so a route can
## grow a branch point without breaking the flow of drawing it. With no lane open it drops a
## junction into whatever lane the crosshair is over, splitting that lane in two, and starts
## drawing from it — which is how a finished level grows a new branch off an existing route.
func _junction() -> void:
	if _chain_from >= 0:
		_finish(LaneGraph.NODE_JUNCTION)
		return
	var out: Array = []
	if not aim_point(out):
		_msg("no surface under the crosshair")
		return
	var p: Vector3 = out[0]
	if graph.edge_count() == 0:
		_msg("no lane to split — draw one first")
		return
	var n := graph.nearest(p)
	var e := int(n["edge"])
	if e < 0 or float(n["distance"]) > RIBBON_PICK:
		_msg("point at an existing lane to split it with a junction")
		return
	var j := split_edge_at(e, p)
	if j < 0:
		return
	_chain_from = j
	_msg("JUNCTION dropped into the lane — now draw the branch")
	_refresh()


## Cut edge `e` in two at `p` and join the halves through a new JUNCTION node. Returns the
## junction, or -1.
##
## The junction is snapped onto the ribbon rather than left where the crosshair landed: the
## two halves are rebuilt from the same curve, and a node sitting a metre off it would put a
## visible kink in a lane the player only meant to branch.
##
## Markers are split by their own offset along the original edge, so the shape either side of
## the cut is exactly what it was.
func split_edge_at(e: int, p: Vector3) -> int:
	if graph == null or e < 0 or e >= graph.edge_count():
		return -1
	var at := graph.edge_offset_of(e, p)
	var from := graph.edge_from(e)
	var to := graph.edge_to(e)
	var w := graph.edge_width(e)
	var on := graph.edge_closest_point(e, p)

	var before := PackedVector3Array()
	var after := PackedVector3Array()
	for m in graph.edge_markers(e):
		if graph.edge_offset_of(e, m) <= at:
			before.push_back(m)
		else:
			after.push_back(m)

	var j := graph.add_node(on, LaneGraph.NODE_JUNCTION, "")
	var e1 := graph.add_edge(from, j)
	var e2 := graph.add_edge(j, to)
	if e1 < 0 or e2 < 0:
		graph.remove_node(j)
		_msg("that lane cannot be split there")
		return -1
	graph.set_edge_marker_list(e1, before)
	graph.set_edge_width(e1, w)
	graph.set_edge_marker_list(e2, after)
	graph.set_edge_width(e2, w)
	graph.remove_edge(e)

	# remove_edge renumbers everything above it, so the undo history has to follow or [Z]
	# starts deleting the wrong lanes. The two halves were appended past `e`, so they shift
	# down by one as well.
	var fixed := PackedInt32Array()
	for h in _history:
		if h == e:
			continue
		fixed.push_back(h - 1 if h > e else h)
	fixed.push_back(e1 - 1)
	fixed.push_back(e2 - 1)
	_history = fixed

	_reclassify(from)
	_reclassify(to)
	_reclassify(j)
	return j


## Doorways and objectives keep their meaning; anything with traffic in AND out, or more
## than one edge on a side, is a junction rather than a plain waypoint.
## Promote a plain waypoint that has ended up with traffic on both sides — the view colours it
## and validate() stops calling a through-route a dead end.
##
## PROMOTES ONLY. An authored kind is a statement of intent and is never taken back: a junction
## the player just made with [J] has one edge on it for the moment between committing the lane
## and drawing the branch, and demoting on that count turned it straight back into a waypoint —
## so [J] silently did not make a junction at all. Derived beats authored is the wrong way
## round; the cost is a stale JUNCTION after an undo, which is cosmetic.
func _reclassify(n: int) -> void:
	var kind := graph.node_kind(n)
	if kind != LaneGraph.NODE_WAY:
		return
	var ins := graph.incoming(n).size()
	var outs := graph.outgoing(n).size()
	if (ins + outs) > 1:
		graph.set_node_kind(n, LaneGraph.NODE_JUNCTION)


func _abandon_chain() -> void:
	_chain_from = -1
	_chain_points = PackedVector3Array()


# --------------------------------------------------------------------------- edit ops

func _undo() -> void:
	if not _chain_points.is_empty():
		_chain_points.remove_at(_chain_points.size() - 1)
		_msg("marker removed")
		_refresh()
		return
	if _chain_from >= 0:
		# An opened chain with no markers yet: drop the doorway it created, but never a
		# pre-existing node it was merely branching from.
		if graph.node_kind(_chain_from) == LaneGraph.NODE_DOOR \
				and graph.outgoing(_chain_from).is_empty() \
				and graph.incoming(_chain_from).is_empty():
			graph.remove_node(_chain_from)
			_shift_history_after(_chain_from)
		_abandon_chain()
		_msg("chain cancelled")
		_refresh()
		return
	if _history.is_empty():
		_msg("nothing to undo")
		return
	var e: int = _history[_history.size() - 1]
	_history.remove_at(_history.size() - 1)
	var a := graph.edge_from(e)
	var b := graph.edge_to(e)
	graph.remove_edge(e)
	# remove_edge renumbers everything above it — the history has to follow or [Z] starts
	# deleting the wrong lanes.
	for i in _history.size():
		if _history[i] > e:
			_history[i] = _history[i] - 1
	_drop_if_orphan(maxi(a, b))
	_drop_if_orphan(mini(a, b))
	_msg("edge removed")
	_refresh()


## A node left with no edges at all is invisible clutter that fails validate(). Removing
## the higher index first keeps the lower one valid.
func _drop_if_orphan(n: int) -> void:
	if n < 0 or n >= graph.node_count():
		return
	if graph.incoming(n).is_empty() and graph.outgoing(n).is_empty():
		graph.remove_node(n)
		_shift_history_after(n)


func _shift_history_after(_n: int) -> void:
	# Node removal renumbers NODES, not edges, and the history holds edge indices — but a
	# node removal also drops that node's edges, so anything stale is pruned here.
	var kept := PackedInt32Array()
	for e in _history:
		if e < graph.edge_count():
			kept.push_back(e)
	_history = kept


func _clear() -> void:
	graph.clear()
	_history = PackedInt32Array()
	_abandon_chain()
	_msg("cleared")
	_refresh()


func _set_width(w: float) -> void:
	lane_width = clampf(w, LANE_WIDTH_MIN, LANE_WIDTH_MAX)
	# Retarget the most recent edge too, so [ and ] give live feedback on a finished lane.
	if _chain_from < 0 and not _history.is_empty():
		graph.set_edge_width(_history[_history.size() - 1], lane_width)
	_msg("lane width %.2f m" % lane_width)
	_refresh()


# -------------------------------------------------------------------------- persistence

func save(path: String = "") -> void:
	var p := path if not path.is_empty() else _save_path
	var dir := p.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var err := ResourceSaver.save(graph, p)
	if err != OK:
		_msg("SAVE FAILED (%d) %s" % [err, p])
		return
	_save_path = p
	var v := graph.validate()
	_msg("saved %s — %s" % [p, "valid" if bool(v["ok"]) else "SEE WARNINGS [C]"])
	saved.emit(p)


func load_from_disk(path: String = "") -> void:
	var p := path if not path.is_empty() else _save_path
	if not ResourceLoader.exists(p):
		_msg("nothing at %s" % p)
		return
	# CACHE_MODE_IGNORE: without it a reload hands back the object already in memory, so
	# [L] appears to do nothing after an edit.
	var g: LaneGraph = ResourceLoader.load(p, "LaneGraph", ResourceLoader.CACHE_MODE_IGNORE)
	if g == null:
		_msg("not a LaneGraph: %s" % p)
		return
	graph = g
	_history = PackedInt32Array()
	_abandon_chain()
	if view != null:
		view.set_graph(graph)
	_save_path = p
	_msg("loaded %s (%d nodes, %d edges)" % [p, graph.node_count(), graph.edge_count()])
	loaded.emit(p)
	_refresh()


func save_path() -> String:
	return _save_path


# ------------------------------------------------------------------------------ report

## The two mistakes that are invisible in the viewport AND invisible to `LaneGraph.validate`,
## because they are not topology errors at all — the graph is perfectly well formed and the
## level is still unplayable.
##
## **A final leg with no length is a level with no second act.** When a barricade falls, the
## wave walks the rest of its edge straight to the objective. If that stretch is five metres
## the player cannot get there, cannot trigger a stasis bubble in time, and cannot build
## anything before the rig is being hit. No feature fixes it; it has to be caught here, while
## someone is standing in the room that is wrong.
##
## **A rig with no room around it cannot be defended twice.** The bubble buys seconds to build
## a fallback line, and those seconds get spent hunting for somewhere legal to put a turret if
## no lane runs near the objective for long enough to hold one.
##
## Static so a headless check or a level-build script can run the identical rules the author
## HUD prints — the same reason [method WaveConfigMenu.rewire_door] is static.
static func validate_defense(graph_in: LaneGraph, walk_speed: float = 2.6,
		min_leg_seconds: float = 8.0, footprint_radius: float = 6.0,
		min_footprint_lane: float = 8.0) -> Dictionary:
	var short_legs: Array = []
	var thin_footprints: Array = []
	if graph_in == null or walk_speed <= 0.0:
		return {"ok": true, "short_legs": short_legs, "thin_footprints": thin_footprints}

	var min_metres := min_leg_seconds * walk_speed
	for n in graph_in.objectives():
		var lane_near := 0.0
		# EVERY incoming edge, not the longest: the wave takes whichever lane it picked, so
		# the shortest approach is the one that decides whether a fallback is possible.
		for e in graph_in.incoming(n):
			var length := graph_in.edge_length(e)
			if length < min_metres:
				short_legs.append({
					"objective": graph_in.node_id(n), "edge": e,
					"metres": length, "seconds": length / walk_speed,
				})
			lane_near += _lane_within(graph_in, e, graph_in.node_position(n), footprint_radius)
		if lane_near < min_footprint_lane:
			thin_footprints.append({
				"objective": graph_in.node_id(n), "lane_metres": lane_near,
			})

	return {
		"ok": short_legs.is_empty() and thin_footprints.is_empty(),
		"short_legs": short_legs,
		"thin_footprints": thin_footprints,
	}


## Metres of `edge` that lie within `radius` of `point`. Sampled rather than solved: the edge
## is a smoothed curve, the answer only has to be good enough to tell "there is room here"
## from "there is not", and a closed form would have to be redone the day the smoothing is
## retuned.
static func _lane_within(graph_in: LaneGraph, edge: int, point: Vector3,
		radius: float) -> float:
	var length := graph_in.edge_length(edge)
	if length <= 0.0:
		return 0.0
	const STEP := 0.5
	var covered := 0.0
	var d := 0.0
	while d < length:
		var p := graph_in.sample_dist(edge, d)
		if Vector3(p.x - point.x, 0.0, p.z - point.z).length() <= radius:
			covered += minf(STEP, length - d)
		d += STEP
	return covered


## The three mistakes that are invisible in the viewport: a doorway leading nowhere, an
## objective nothing routes to, and a waypoint chain that just stops.
func _report_validation() -> String:
	var v := graph.validate()
	if bool(v["ok"]):
		var d := validate_defense(graph, defense_walk_speed, defense_min_leg_seconds,
			defense_footprint_radius, defense_min_footprint_lane)
		if bool(d["ok"]):
			_msg("VALID — %d doorways, %d objectives, %d edges" % [
				int(v["door_count"]), int(v["objective_count"]), graph.edge_count()])
			return _last_message
		# Not INVALID: the graph is well formed and the level runs. It is the FIGHT that will
		# not work, and saying "invalid" about a correct graph teaches an author to ignore
		# the message.
		var warn: PackedStringArray = []
		for s in (d["short_legs"] as Array):
			warn.append("%s approach %.0f m (%.1f s, want %.0f s)" % [
				s["objective"], s["metres"], s["seconds"], defense_min_leg_seconds])
		for t in (d["thin_footprints"] as Array):
			warn.append("%s has %.0f m of lane within %.0f m to rebuild on" % [
				t["objective"], t["lane_metres"], defense_footprint_radius])
		_msg("VALID, BUT NO FALLBACK — " + "; ".join(warn))
		return _last_message
	var parts: PackedStringArray = []
	if int(v["door_count"]) == 0:
		parts.append("no doorways")
	if int(v["objective_count"]) == 0:
		parts.append("no objectives")
	if not (v["orphan_doors"] as PackedInt32Array).is_empty():
		parts.append("doorways reaching no objective: %s" % str(v["orphan_doors"]))
	if not (v["unreachable_objectives"] as PackedInt32Array).is_empty():
		parts.append("objectives nothing routes to: %s" % str(v["unreachable_objectives"]))
	if not (v["dead_ends"] as PackedInt32Array).is_empty():
		parts.append("dead ends: %s" % str(v["dead_ends"]))
	if not (v["isolated"] as PackedInt32Array).is_empty():
		parts.append("stray nodes: %s" % str(v["isolated"]))
	_msg("INVALID — " + "; ".join(parts))
	return _last_message


func status() -> String:
	if graph == null:
		return "LaneAuthor: no graph"
	var chain := ""
	if _chain_from >= 0:
		chain = "  DRAWING from %s, %d marker(s)" % [
			_kind_name(graph.node_kind(_chain_from)), _chain_points.size()]
	elif active:
		chain = "  ARMED"
	return ("LANES %s   %d nodes  %d edges  %d doorways  %d objectives  width %.2f%s\n%s"
		% [("ON" if active else "off"), graph.node_count(), graph.edge_count(),
			graph.doors().size(), graph.objectives().size(), lane_width, chain,
			_last_message])


## The controls, phrased for whatever the tool is doing RIGHT NOW.
##
## Lives here rather than in each bed's HUD string: this file owns what the keys do, so a bed
## that spelled them out separately would go stale the first time one changed — which is
## exactly what happened to both beds when [V] became [J].
func help_text() -> String:
	if not active:
		return ""
	if _chain_from < 0:
		return ("  LMB  drop a DOORWAY and start a lane   ·   LMB on a node  start there\n"
			+ "  [J]  split the lane under the crosshair with a junction, then branch off it\n"
			+ "  RMB  delete a marker   ·   [Z] undo   ·   [X] clear   ·   [K] stop authoring")
	return ("  LMB  add a marker   ·   LMB on an existing node  finish the lane there\n"
		+ "  [F]  finish on a NEW objective (ends)   ·   [J]  junction here, keep drawing\n"
		+ "  RMB  delete a marker   ·   [Z] undo   ·   [ ] width %.2f   ·   [C] validate"
		) % lane_width


func _kind_name(k: int) -> String:
	match k:
		LaneGraph.NODE_DOOR: return "DOORWAY"
		LaneGraph.NODE_JUNCTION: return "JUNCTION"
		LaneGraph.NODE_OBJECTIVE: return "OBJECTIVE"
		_: return "waypoint"


func _msg(s: String) -> void:
	_last_message = s


## The preview chain is drawn from the start node through the markers placed so far, so
## the shape is legible before it is committed.
func _refresh() -> void:
	if view != null:
		var pts := PackedVector3Array()
		if _chain_from >= 0:
			pts.push_back(graph.node_position(_chain_from))
			for p in _chain_points:
				pts.push_back(p)
		view.set_preview(pts)
	changed.emit()
