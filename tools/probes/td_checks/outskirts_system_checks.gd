## outskirts_system_test.gd — headless checks for the OPEN half of the tower-defense module:
## TDFlowField, TDFunnel, TDRouteNet, TDFlowAgent, TDSnap and TDBlocker's footprint.
##
## Run:
##   <godot> --headless --path . res://tools/probes/td_probe.gd
## Exits non-zero on failure.
##
## The lane half is covered by td_system_test. This file is deliberately separate: it touches
## none of the same classes, so both stay runnable while either is being edited.
##
## Everything here asserts on OUTCOMES — did the route go round the wall, did the split happen,
## did the branch get rejected — and never on grid indices or cell counts. Retuning the cell
## size would break a test that reads cells, and the cell size is a tuning knob.
extends Node

signal checks_done(fails: int)

const FRAME_BUDGET := 900

## Every check that ran. Compared against [constant MIN_CHECKS] at the end, because a suite
## whose scripts failed to COMPILE runs no checks at all and would otherwise report ALL PASS —
## which is exactly what happened the first time this file was run.
const MIN_CHECKS := 57

var _fails: int = 0
var _checks: int = 0


func _ready() -> void:
	print("=== TD outskirts layer ===")
	await _run_all()
	if _checks < MIN_CHECKS:
		_fails += 1
		printerr("  FAIL  only %d checks ran, expected at least %d — something did not even "
			% [_checks, MIN_CHECKS] + "get as far as asserting")
	print("=== %s (%d checks) ===" %
		["ALL PASS" if _fails == 0 else "%d FAILURE(S)" % _fails, _checks])
	checks_done.emit(_fails)


func _run_all() -> void:
	_test_flow_basics()
	_test_flow_obstacles()
	_test_flow_trace_and_simplify()
	_test_footprint()
	await _test_funnel_open()
	await _test_funnel_routes_around()
	await _test_funnel_splits()
	await _test_funnel_rejects_a_long_detour()
	await _test_funnel_sealed()
	await _test_route_net()
	await _test_route_net_separate_networks()
	await _test_flow_agent_hands_over()
	_test_snap()
	_test_snap_grid()
	await _test_only_the_touched_zone_resolves()


func _ok(label: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if cond:
		print("  PASS  ", label, ("   " + detail) if detail != "" else "")
	else:
		_fails += 1
		printerr("  FAIL  ", label, ("   " + detail) if detail != "" else "")


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


# ------------------------------------------------------------------------------ flow field

func _flow(size: Vector2 = Vector2(30.0, 30.0), cell: float = 0.5) -> TDFlowField:
	var f := TDFlowField.new()
	f.configure(Vector3(-size.x * 0.5, 0.0, -size.y * 0.5), size, cell)
	return f


func _test_flow_basics() -> void:
	print("-- TDFlowField")
	var f := _flow()
	f.set_goals(PackedVector3Array([Vector3(0.0, 0.0, 12.0)]))
	f.solve()

	var near := f.cost_at(Vector3(0.0, 0.0, 8.0))
	var far := f.cost_at(Vector3(0.0, 0.0, -8.0))
	_ok("cost rises with distance from the goal", far > near + 10.0,
		"%.1f vs %.1f" % [far, near])
	_ok("the goal cell is zero", f.cost_at(Vector3(0.0, 0.0, 12.0)) < 0.6)

	var d := f.direction_at(Vector3(0.0, 0.0, -8.0))
	_ok("downhill points at the goal", d.z > 0.7, str(d))
	_ok("off the grid reads -1, not unreachable",
		f.cost_at(Vector3(500.0, 0.0, 0.0)) == -1.0)
	_ok("a point with no goal set is unreachable", _unreachable_with_no_goal())


func _unreachable_with_no_goal() -> bool:
	var f := _flow()
	f.solve()
	return f.cost_at(Vector3.ZERO) == TDFlowField.UNREACHABLE


func _test_flow_obstacles() -> void:
	var f := _flow()
	# A wall right across the middle, with no way past it at all.
	f.add_solid_box(Vector3(0.0, 0.0, 0.0), Vector2(15.0, 0.6))
	f.set_goals(PackedVector3Array([Vector3(0.0, 0.0, 12.0)]))
	f.solve()
	_ok("a sealed solid wall makes the far side unreachable",
		f.cost_at(Vector3(0.0, 0.0, -8.0)) == TDFlowField.UNREACHABLE)

	# The same wall, with a hole in it.
	var g := _flow()
	g.add_solid_box(Vector3(-8.0, 0.0, 0.0), Vector2(7.0, 0.6))
	g.add_solid_box(Vector3(8.0, 0.0, 0.0), Vector2(7.0, 0.6))
	g.set_goals(PackedVector3Array([Vector3(0.0, 0.0, 12.0)]))
	g.solve()
	var through := g.cost_at(Vector3(0.0, 0.0, -8.0))
	_ok("a gap in the wall is walkable", through < TDFlowField.UNREACHABLE, "%.1f" % through)

	# Priced, not solid: reachable, but expensive.
	var h := _flow()
	h.add_cost_box(Vector3(0.0, 0.0, 0.0), Vector2(15.0, 0.6), 0.0, 90.0)
	h.set_goals(PackedVector3Array([Vector3(0.0, 0.0, 12.0)]))
	h.solve()
	var priced := h.cost_at(Vector3(0.0, 0.0, -8.0))
	_ok("a priced wall is passable", priced < TDFlowField.UNREACHABLE)
	_ok("...and costs what it charges", priced > 80.0, "%.1f" % priced)


func _test_flow_trace_and_simplify() -> void:
	var f := _flow()
	f.add_solid_box(Vector3(-8.0, 0.0, 0.0), Vector2(6.0, 0.6))
	f.add_solid_box(Vector3(8.0, 0.0, 0.0), Vector2(6.0, 0.6))
	f.set_goals(PackedVector3Array([Vector3(0.0, 0.0, 12.0)]))
	f.solve()
	var raw := f.trace(Vector3(0.0, 0.0, -12.0))
	_ok("trace arrives at the goal",
		raw.size() > 2 and raw[raw.size() - 1].distance_to(Vector3(0.0, 0.0, 12.0)) < 1.5,
		"%d points" % raw.size())

	var simple := TDFlowField.simplify(raw, 0.4)
	_ok("simplify keeps the shape with far fewer points",
		simple.size() < raw.size() and simple.size() >= 2,
		"%d -> %d" % [raw.size(), simple.size()])
	_ok("simplify keeps both ends",
		simple[0] == raw[0] and simple[simple.size() - 1] == raw[raw.size() - 1])
	var len_raw := TDFlowField.polyline_length(raw)
	var len_simple := TDFlowField.polyline_length(simple)
	_ok("...and roughly the same length", absf(len_raw - len_simple) < len_raw * 0.15,
		"%.1f vs %.1f" % [len_raw, len_simple])


# ------------------------------------------------------------------------------- blockers

func _test_footprint() -> void:
	print("-- TDBlocker footprint")
	var b := TDBlocker.new()
	b.radius = 1.8
	_ok("no footprint falls back on the radius", b.obstruct_half() == Vector2(1.8, 1.8))
	_ok("a radius alone still obstructs", b.obstructs())
	b.footprint = Vector2(2.0, 0.3)
	_ok("a footprint wins over the radius", b.obstruct_half() == Vector2(2.0, 0.3))
	var t := TDBlocker.new()
	t.radius = 0.0
	_ok("fire support obstructs nothing", not t.obstructs())
	b.free()
	t.free()


# --------------------------------------------------------------------------------- funnel

## A funnel 30 m wide and 24 m deep, entrance at the north edge, exit at the south.
func _funnel_rig() -> Array:
	var field := TDField.new()
	add_child(field)
	var f := TDFunnel.new()
	f.size = Vector2(30.0, 24.0)
	f.cell = 0.5
	f.agent_radius = 0.4
	f.endpoint_free = 4.0
	f.corridor_radius = 2.0
	field.add_child(f)
	f.global_position = Vector3.ZERO
	f.entry_points = PackedVector3Array([Vector3(0.0, 0.0, -11.0)])
	f.exit_point = Vector3(0.0, 0.0, 11.0)
	return [field, f]


## A wall as the funnel sees one: a real registered blocker, so the test exercises the same
## path the game does rather than a stand-in.
func _wall(field: TDField, at: Vector3, half: Vector2, yaw: float = 0.0) -> TDBlocker:
	var b := TDBlocker.new()
	b.radius = maxf(half.x, half.y)
	b.footprint = half
	b.max_health = 500.0
	field.add_child(b)
	b.global_position = at
	b.rotation.y = yaw
	return b


func _test_funnel_open() -> void:
	print("-- TDFunnel")
	var rig := _funnel_rig()
	var field: TDField = rig[0]
	var f: TDFunnel = rig[1]
	await _frames(2)
	var routes := f.solve()
	_ok("an empty funnel has exactly one route", routes.size() == 1, "%d" % routes.size())
	if routes.size() == 1:
		var pts: PackedVector3Array = routes[0]["points"]
		var straight := 22.0
		var walked := TDFlowField.polyline_length(pts)
		_ok("...and it is close to a straight line", walked < straight * 1.12,
			"%.1f vs %.1f" % [walked, straight])
		_ok("...pinned to both mouths",
			pts[0].distance_to(Vector3(0.0, 0.0, -11.0)) < 0.01
			and pts[pts.size() - 1].distance_to(Vector3(0.0, 0.0, 11.0)) < 0.01)
	field.queue_free()


func _test_funnel_routes_around() -> void:
	var rig := _funnel_rig()
	var field: TDField = rig[0]
	var f: TDFunnel = rig[1]
	await _frames(2)
	# A wall across the middle, gap only on the west side.
	_wall(field, Vector3(4.0, 0.0, 0.0), Vector2(11.0, 0.4))
	await _frames(2)
	var routes := f.solve()
	_ok("a wall with one gap still gives one route", routes.size() == 1, "%d" % routes.size())
	if routes.size() >= 1:
		var pts: PackedVector3Array = routes[0]["points"]
		var west := 0.0
		for p in pts:
			west = minf(west, p.x)
		_ok("...and it goes round the west end", west < -6.0, "reaches x=%.1f" % west)
		_ok("...without paying the wall's price", float(routes[0]["cost"]) < 60.0,
			"%.1f" % float(routes[0]["cost"]))
	field.queue_free()


func _test_funnel_splits() -> void:
	var rig := _funnel_rig()
	var field: TDField = rig[0]
	var f: TDFunnel = rig[1]
	await _frames(2)
	# One wall down the middle: two ways past it, equally long. This is the shape the split
	# rule exists for.
	_wall(field, Vector3(0.0, 0.0, 0.0), Vector2(0.5, 9.0))
	await _frames(2)
	var routes := f.solve()
	_ok("two equal ways past a wall split the wave", routes.size() == 2, "%d" % routes.size())
	if routes.size() == 2:
		var a: PackedVector3Array = routes[0]["points"]
		var b: PackedVector3Array = routes[1]["points"]
		var mid_a := _side_at_middle(a)
		var mid_b := _side_at_middle(b)
		_ok("...and they pass on opposite sides", signf(mid_a) != signf(mid_b),
			"%.1f vs %.1f" % [mid_a, mid_b])
		var la := TDFlowField.polyline_length(a)
		var lb := TDFlowField.polyline_length(b)
		_ok("...at similar length", absf(la - lb) < maxf(la, lb) * 0.35,
			"%.1f vs %.1f" % [la, lb])
	field.queue_free()


## Where a route sits sideways as it crosses z = 0 — which side of the middle wall it took.
func _side_at_middle(points: PackedVector3Array) -> float:
	var best := INF
	var x := 0.0
	for p in points:
		if absf(p.z) < best:
			best = absf(p.z)
			x = p.x
	return x


func _test_funnel_rejects_a_long_detour() -> void:
	var rig := _funnel_rig()
	var field: TDField = rig[0]
	var f: TDFunnel = rig[1]
	await _frames(2)
	# A gap straight ahead, and two more out at the edges of the funnel. All three are real
	# ways through and each pair has a wall between it, so only the LENGTH separates them —
	# and going round the outside is half as long again. Only one lane should appear, or the
	# player is told to defend routes nothing takes.
	_wall(field, Vector3(-6.0, 0.0, 0.0), Vector2(5.0, 0.4))
	_wall(field, Vector3(6.0, 0.0, 0.0), Vector2(5.0, 0.4))
	await _frames(2)
	var routes := f.solve()
	_ok("an obviously longer way round is not a second lane", routes.size() == 1,
		"%d routes" % routes.size())
	field.queue_free()


func _test_funnel_sealed() -> void:
	var rig := _funnel_rig()
	var field: TDField = rig[0]
	var f: TDFunnel = rig[1]
	await _frames(2)
	# Wall it off completely, edge to edge.
	_wall(field, Vector3(0.0, 0.0, 0.0), Vector2(16.0, 0.5))
	await _frames(2)
	var routes := f.solve()
	_ok("sealing the funnel still produces a route", routes.size() >= 1, "%d" % routes.size())
	if routes.size() >= 1:
		_ok("...and it is priced as going THROUGH the wall",
			float(routes[0]["cost"]) > 60.0, "%.1f" % float(routes[0]["cost"]))
	field.queue_free()


# ------------------------------------------------------------------------------ route net

func _net_rig() -> Array:
	var field := TDField.new()
	var graph := LaneGraph.new()
	field.graph = graph
	add_child(field)

	var net := TDRouteNet.new()
	net.field = field
	net.graph = graph
	net.auto_rebuild = false
	field.add_child(net)

	var f := TDFunnel.new()
	f.size = Vector2(30.0, 24.0)
	f.cell = 0.5
	f.agent_radius = 0.4
	f.entry_ids = [&"mouth_mid"]
	f.exit_id = &"rig"
	field.add_child(f)
	f.global_position = Vector3.ZERO

	net.add_node(&"door_mid", Vector3(0.0, 0.0, -30.0), LaneGraph.NODE_DOOR)
	net.add_node(&"mouth_mid", Vector3(0.0, 0.0, -11.0), LaneGraph.NODE_WAY)
	net.add_node(&"rig", Vector3(0.0, 0.0, 11.0), LaneGraph.NODE_OBJECTIVE)
	net.add_leg(&"door_mid", &"mouth_mid")
	net.add_funnel(f)
	return [field, net, f, graph]


func _test_route_net() -> void:
	print("-- TDRouteNet")
	var rig := _net_rig()
	var field: TDField = rig[0]
	var net: TDRouteNet = rig[1]
	var graph: LaneGraph = rig[3]
	await _frames(2)

	net.rebuild()
	_ok("the authored leg survives a rebuild", graph.edge_count() >= 2,
		"%d edges" % graph.edge_count())
	_ok("the doorway is still a doorway", graph.doors().size() == 1)
	_ok("the objective is still bindable", graph.find_node_by_id("rig") >= 0)
	var before := graph.edge_count()

	# Put a wall down the middle and the funnel should find two ways past it, which means
	# more edges than before AND a junction node to split at.
	_wall(field, Vector3(0.0, 0.0, 0.0), Vector2(0.5, 9.0))
	await _frames(2)
	# Exactly what a placement does: say WHERE it happened, so only that zone re-solves.
	net.request_rebuild(Vector3(0.0, 0.0, 0.0))
	net.rebuild()
	_ok("building a wall re-plans the routes", graph.edge_count() > before,
		"%d -> %d edges" % [before, graph.edge_count()])
	var junctions := 0
	for n in graph.node_count():
		if graph.node_kind(n) == LaneGraph.NODE_JUNCTION:
			junctions += 1
	_ok("a split lays down a junction", junctions >= 1, "%d" % junctions)

	# Every generated edge has to end up somewhere that leads to the objective, or the wave
	# walks into a dead end the player was never shown.
	var reaches := true
	for e in graph.edge_count():
		if not field.edge_leads_to_live(e):
			reaches = false
	_ok("every edge still leads to the objective", reaches)
	field.queue_free()


func _test_route_net_separate_networks() -> void:
	var field := TDField.new()
	var graph := LaneGraph.new()
	field.graph = graph
	add_child(field)
	var net := TDRouteNet.new()
	net.field = field
	net.graph = graph
	net.auto_rebuild = false
	field.add_child(net)

	# Two funnels at different heights over the SAME plan-view rectangle — the elevated
	# approach and the street underneath it. They must not learn about each other's walls.
	for i in 2:
		var f := TDFunnel.new()
		f.size = Vector2(20.0, 20.0)
		f.cell = 0.5
		f.height_band = 3.0
		f.entry_ids = [StringName("mouth_%d" % i)]
		f.exit_id = StringName("rig_%d" % i)
		field.add_child(f)
		f.global_position = Vector3(0.0, i * 8.0, 0.0)
		net.add_node(StringName("mouth_%d" % i), Vector3(0.0, i * 8.0, -9.0),
			LaneGraph.NODE_DOOR)
		net.add_node(StringName("rig_%d" % i), Vector3(0.0, i * 8.0, 9.0),
			LaneGraph.NODE_OBJECTIVE)
		net.add_funnel(f)
	await _frames(2)
	net.rebuild()
	var plain := graph.edge_count()

	# A wall on the LOWER floor only.
	_wall(field, Vector3(0.0, 0.0, 0.0), Vector2(0.5, 7.0))
	await _frames(2)
	net.request_rebuild(Vector3(0.0, 0.0, 0.0))
	net.rebuild()
	_ok("a wall on one floor re-plans that floor", graph.edge_count() > plain,
		"%d -> %d" % [plain, graph.edge_count()])

	# The upper funnel's route must still be the straight one. Measured by asking whether any
	# edge at the upper height wanders sideways.
	var upper_wander := 0.0
	for e in graph.edge_count():
		var pts := graph.tessellate(e)
		for p in pts:
			if p.y > 4.0:
				upper_wander = maxf(upper_wander, absf(p.x))
	_ok("the floor above is untouched by it", upper_wander < 1.5,
		"drifts %.2f m" % upper_wander)
	field.queue_free()


# ----------------------------------------------------------------------------- flow agent

func _test_flow_agent_hands_over() -> void:
	print("-- TDFlowAgent")
	var rig := _net_rig()
	var field: TDField = rig[0]
	var net: TDRouteNet = rig[1]
	var funnel: TDFunnel = rig[2]
	await _frames(2)
	net.rebuild()

	# Open ground north of the funnel, with the funnel mouth as the goal.
	var open := TDFlowField.new()
	open.configure(Vector3(-20.0, 0.0, -34.0), Vector2(40.0, 26.0), 0.6)
	open.set_goals(PackedVector3Array([Vector3(0.0, 0.0, -11.0)]))
	open.solve()

	var body := Node3D.new()
	field.add_child(body)
	body.global_position = Vector3(0.0, 0.0, -28.0)

	var lane := LaneAgent.new()
	lane.speed = 6.0
	body.add_child(lane)

	var walk := TDFlowAgent.new()
	walk.flow = open
	walk.field = field
	walk.speed = 12.0
	walk.lane_agent = lane
	walk.funnels = [funnel]
	body.add_child(walk)

	var handed := [false]
	walk.handed_over.connect(func(_f): handed[0] = true)

	var frames := 0
	while frames < FRAME_BUDGET and not handed[0]:
		frames += 1
		await get_tree().process_frame
	_ok("an open-ground walker reaches the build zone", handed[0], "%d frames" % frames)
	_ok("...and stops steering itself once it has", not walk.active)
	_ok("...and is walking a lane instead", lane.walker != null and lane.walker.is_active())
	field.queue_free()


# ----------------------------------------------------------------------------------- snap

func _test_snap() -> void:
	print("-- TDSnap")
	var field := TDField.new()
	add_child(field)
	# A 4 m wall running along X, centred on the origin.
	var wall := _wall(field, Vector3.ZERO, Vector2(2.0, 0.3))

	var snap := TDSnap.new()
	snap.field = field
	snap.snap_radius = 2.5
	snap.seam = 0.0

	# Point just past its east end: the next wall should continue the run.
	var r := snap.resolve(Vector3(4.0, 0.0, 0.0), Vector2(2.0, 0.3), 0.0)
	var rp: Vector3 = r["position"]
	_ok("a cursor near an end snaps", bool(r["snapped"]))
	_ok("...end to end with no seam", absf(rp.x - 4.0) < 0.05, "x=%.2f" % rp.x)
	_ok("...keeping the run straight", absf(float(r["yaw"])) < 0.01,
		"yaw=%.3f" % float(r["yaw"]))

	# Point off to the side of that same end: it should turn the corner instead.
	var c := snap.resolve(Vector3(2.2, 0.0, 1.5), Vector2(2.0, 0.3), 0.0)
	_ok("a cursor beside an end turns a corner", bool(c["snapped"]))
	var cyaw := absf(float(c["yaw"]))
	_ok("...through a right angle", absf(cyaw - PI * 0.5) < 0.01, "yaw=%.3f" % cyaw)

	# Far from everything: free placement, angle rounded off.
	snap.free_angle_step = deg_to_rad(15.0)
	var free := snap.resolve(Vector3(20.0, 0.0, 20.0), Vector2(2.0, 0.3), deg_to_rad(37.0))
	var fp: Vector3 = free["position"]
	_ok("open ground places where the cursor is",
		not bool(free["snapped"]) and fp.distance_to(Vector3(20.0, 0.0, 20.0)) < 0.01)
	_ok("...at a rounded-off angle",
		absf(rad_to_deg(float(free["yaw"])) - 30.0) < 0.01,
		"%.1f deg" % rad_to_deg(float(free["yaw"])))

	# The convention both ends of the builder handshake depend on.
	var yaw := TDSnap.yaw_for_long_axis(Vector3(0.0, 0.0, 1.0))
	var back := TDSnap.facing_from_yaw(yaw)
	_ok("facing_from_yaw round-trips through the builder's convention",
		absf(atan2(back.x, back.z) - yaw) < 0.001)
	var long_axis := Basis(Vector3.UP, yaw).x
	_ok("...and the long axis really lands on the asked-for direction",
		long_axis.distance_to(Vector3(0.0, 0.0, 1.0)) < 0.001, str(long_axis))

	wall.free()
	field.queue_free()


func _test_snap_grid() -> void:
	print("-- TDSnap grid mode")
	var snap := TDSnap.new()
	snap.grid_size = 2.0
	snap.grid_origin = Vector3.ZERO

	# Cell CENTRES, so a piece one cell across fills the cell it stands in and a run of them is
	# seamless. Origin at 0 with a 2 m cell puts centres on the odd metres.
	var a := snap.resolve(Vector3(0.4, 0.0, 0.9), Vector2.ONE, 0.0)
	var pa: Vector3 = a["position"]
	_ok("a cursor lands on the cell centre",
		is_equal_approx(pa.x, 1.0) and is_equal_approx(pa.z, 1.0), str(pa))
	var b := snap.resolve(Vector3(1.9, 0.0, -0.1), Vector2.ONE, 0.0)
	var pb: Vector3 = b["position"]
	_ok("...and neighbouring cursors land exactly one cell apart",
		is_equal_approx(pb.x, 1.0) and is_equal_approx(pb.z, -1.0), str(pb))
	var c := snap.resolve(Vector3(3.1, 0.0, 0.5), Vector2.ONE, 0.0)
	var pc: Vector3 = c["position"]
	_ok("...on a lattice with no half cells",
		is_equal_approx(pc.x - pa.x, 2.0), "%.2f apart" % (pc.x - pa.x))

	# Height comes from the cursor, so a grid on a raised platform stays on the platform.
	var up := snap.resolve(Vector3(0.4, 7.0, 0.9), Vector2.ONE, 0.0)
	var pu: Vector3 = up["position"]
	_ok("the grid keeps the cursor's height", is_equal_approx(pu.y, 7.0), "y=%.2f" % pu.y)

	# Yaw quantised to right angles: anything between them leaves a wedge the pathing squeezes
	# through, which reads as the maze leaking.
	var turned := snap.resolve(Vector3.ZERO, Vector2.ONE, deg_to_rad(50.0))
	_ok("facing rounds to a right angle",
		is_equal_approx(rad_to_deg(float(turned["yaw"])), 90.0),
		"%.1f deg" % rad_to_deg(float(turned["yaw"])))

	# A grid moved with its zone: the same cursor belongs to a different cell.
	snap.grid_origin = Vector3(1.0, 0.0, 0.0)
	var moved := snap.resolve(Vector3(0.4, 0.0, 0.9), Vector2.ONE, 0.0)
	var pm: Vector3 = moved["position"]
	_ok("the lattice follows its zone's origin", is_equal_approx(pm.x, 0.0), str(pm))


## Building in one zone must not re-solve the others. This is the difference between a placement
## costing one zone and costing the whole level, and it is the whole reason building stopped
## freezing — so it is asserted rather than left to a profile nobody re-runs.
func _test_only_the_touched_zone_resolves() -> void:
	print("-- TDRouteNet zone scoping")
	var field := TDField.new()
	var graph := LaneGraph.new()
	field.graph = graph
	add_child(field)
	var net := TDRouteNet.new()
	net.field = field
	net.graph = graph
	net.auto_rebuild = false
	net.rebuild_delay = 0.0
	field.add_child(net)

	var solves := [0, 0]
	var zones: Array[TDFunnel] = []
	for i in 2:
		var f := TDFunnel.new()
		f.size = Vector2(20.0, 20.0)
		f.cell = 1.0
		f.entry_ids = [StringName("mouth_%d" % i)]
		f.exit_id = StringName("rig_%d" % i)
		field.add_child(f)
		# Side by side, far enough apart that neither contains the other's ground.
		f.global_position = Vector3(i * 60.0, 0.0, 0.0)
		net.add_node(StringName("mouth_%d" % i), Vector3(i * 60.0, 0.0, -9.0),
			LaneGraph.NODE_DOOR)
		net.add_node(StringName("rig_%d" % i), Vector3(i * 60.0, 0.0, 9.0),
			LaneGraph.NODE_OBJECTIVE)
		net.add_funnel(f)
		zones.append(f)
		var slot := i
		f.solved.connect(func(_n): solves[slot] += 1)
	await _frames(2)

	net.rebuild()
	_ok("a first plan solves every zone", solves[0] == 1 and solves[1] == 1, str(solves))

	# A wall in zone 0 only.
	_wall(field, Vector3(0.0, 0.0, 0.0), Vector2(0.5, 6.0))
	await _frames(2)
	net.request_rebuild(Vector3(0.0, 0.0, 0.0))
	net.rebuild()
	_ok("building in one zone re-solves that zone", solves[0] == 2, str(solves))
	_ok("...and leaves the other one alone", solves[1] == 1, str(solves))
	_ok("...while still laying every zone's routes into the graph",
		graph.edge_count() >= 3, "%d edges" % graph.edge_count())

	# A change with no position re-plans everything, because it cannot know better.
	net.request_rebuild()
	net.rebuild()
	_ok("a change with no position re-plans the lot", solves[1] == 2, str(solves))
	field.queue_free()
