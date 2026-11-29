## lane_walk_test.gd — headless checks for [LaneWalker], the lane follow rule.
##
## Run:
##   <godot> --headless --path . res://tools/probes/td_probe.gd
## Exits non-zero on failure.
##
## Stepped by hand rather than by engine frames: LaneWalker is pure math over a LaneGraph,
## so a fixed dt loop makes the whole thing deterministic and lets a 60 m route resolve in
## microseconds instead of twenty seconds of real time.
extends Node

signal checks_done(fails: int)

const DT := 1.0 / 60.0
const MAX_STEPS := 4000

var _fails: int = 0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 991
	print("=== LaneWalker ===")
	_test_reaches_objective()
	_test_merge()
	_test_split_distribution()
	_test_stays_in_lane()
	_test_lateral_spread()
	_test_blocked_makes_no_progress()
	_test_yank_and_rejoin()
	_test_no_door()
	print("=== %s ===" % ("ALL PASS" if _fails == 0 else "%d FAILURE(S)" % _fails))
	checks_done.emit(_fails)


func _ok(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("  PASS  ", label, ("   " + detail) if detail != "" else "")
	else:
		_fails += 1
		printerr("  FAIL  ", label, ("   " + detail) if detail != "" else "")


## Same reference level the lane test bed builds: a merge (two doorways -> one Ecto-Rig)
## and a weighted split (one doorway -> two Sub-Anchors).
func _fixture() -> LaneGraph:
	var g := LaneGraph.new()
	var d1 := g.add_node(Vector3(-14.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_north_1")
	var d2 := g.add_node(Vector3(14.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_north_2")
	var dw := g.add_node(Vector3(-20.0, 0.0, 14.0), LaneGraph.NODE_DOOR, "door_west")
	var merge := g.add_node(Vector3(0.0, 0.0, -8.0), LaneGraph.NODE_JUNCTION, "aisle_head")
	var rig := g.add_node(Vector3(0.0, 0.0, 3.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	var split := g.add_node(Vector3(-14.0, 0.0, 12.0), LaneGraph.NODE_JUNCTION, "west_split")
	var a := g.add_node(Vector3(-6.0, 0.0, 16.0), LaneGraph.NODE_OBJECTIVE, "anchor_a")
	var b := g.add_node(Vector3(-16.0, 0.0, 2.0), LaneGraph.NODE_OBJECTIVE, "anchor_b")

	_lane(g, d1, merge, [Vector3(-14.0, 0.0, -12.0), Vector3(-6.0, 0.0, -10.0)])
	_lane(g, d2, merge, [Vector3(14.0, 0.0, -12.0), Vector3(6.0, 0.0, -10.0)])
	_lane(g, merge, rig, [Vector3(0.0, 0.0, -5.0)])
	_lane(g, dw, split, [Vector3(-18.0, 0.0, 13.0)])
	var to_a := _lane(g, split, a, [Vector3(-11.0, 0.0, 15.0)])
	var to_b := _lane(g, split, b, [Vector3(-17.0, 0.0, 8.0)])
	g.set_edge_weight(to_a, 2.0)
	g.set_edge_weight(to_b, 1.0)
	return g


func _lane(g: LaneGraph, from: int, to: int, markers: Array) -> int:
	var e := g.add_edge(from, to)
	var pts := PackedVector3Array()
	for m in markers:
		pts.push_back(m)
	g.set_edge_marker_list(e, pts)
	g.set_edge_width(e, 1.6)
	return e


## Run one walker to completion. Returns {arrived, steps, pos, max_off} where max_off is
## the furthest it ever strayed from its lane centreline.
func _run(g: LaneGraph, door: int, speed: float = 2.6) -> Dictionary:
	var w := LaneWalker.new(g, _rng)
	w.speed = speed
	if not w.start_at_door(door):
		return {"arrived": -1, "steps": 0, "max_off": 0.0}
	var pos := g.sample_dist(w.edge, 0.0)
	var max_off := 0.0
	var steps := 0
	while w.is_active() and steps < MAX_STEPS:
		pos += w.desired_velocity(pos) * DT
		w.advance(pos, DT)
		if w.edge >= 0:
			var centre := g.sample_dist(w.edge, w.dist)
			max_off = maxf(max_off, Vector3(pos.x - centre.x, 0.0, pos.z - centre.z).length())
		steps += 1
	return {"arrived": w.arrived_at, "steps": steps, "pos": pos, "max_off": max_off,
		"walker": w}


func _test_reaches_objective() -> void:
	var g := _fixture()
	var r := _run(g, g.find_node_by_id("door_north_1"))
	_ok("walker reaches an objective", int(r["arrived"]) >= 0,
		"node %d after %d steps" % [int(r["arrived"]), int(r["steps"])])
	_ok("it is the Ecto-Rig", g.node_id(int(r["arrived"])) == "rig_main",
		g.node_id(int(r["arrived"])))
	_ok("it did not stall", int(r["steps"]) < MAX_STEPS, "%d steps" % int(r["steps"]))
	_ok("it ends near the objective",
		(r["pos"] as Vector3).distance_to(g.node_position(int(r["arrived"]))) < 3.0,
		"%.2f m away" % (r["pos"] as Vector3).distance_to(g.node_position(int(r["arrived"]))))


## Both street doorways feed one objective through the same junction — the merge case.
func _test_merge() -> void:
	var g := _fixture()
	var a := _run(g, g.find_node_by_id("door_north_1"))
	var b := _run(g, g.find_node_by_id("door_north_2"))
	_ok("both doorways converge on the same objective",
		g.node_id(int(a["arrived"])) == "rig_main" and g.node_id(int(b["arrived"])) == "rig_main")
	# Different routes in, so the trips are not the same length.
	_ok("they take separate routes to get there", int(a["steps"]) != int(b["steps"]),
		"%d vs %d steps" % [int(a["steps"]), int(b["steps"])])


## One doorway, two objectives, weighted 2:1 — the split case, end to end through the
## walker rather than through next_edge() alone.
func _test_split_distribution() -> void:
	var g := _fixture()
	var west := g.find_node_by_id("door_west")
	var to_a := 0
	var to_b := 0
	var lost := 0
	for i in 300:
		var r := _run(g, west)
		match g.node_id(int(r["arrived"])):
			"anchor_a": to_a += 1
			"anchor_b": to_b += 1
			_: lost += 1
	_ok("every walker off the split arrived somewhere", lost == 0, "%d lost" % lost)
	var ratio := float(to_a) / float(maxi(to_a + to_b, 1))
	_ok("2:1 weighting lands near 0.667", absf(ratio - 0.667) < 0.06,
		"%d to anchor_a, %d to anchor_b (%.3f)" % [to_a, to_b, ratio])


## Soft steering is allowed to cut corners a little; it is not allowed to leave the lane.
## The budget is the lateral offset plus a lookahead-induced corner cut.
func _test_stays_in_lane() -> void:
	var g := _fixture()
	var worst := 0.0
	for i in 40:
		var r := _run(g, g.doors()[i % 3])
		worst = maxf(worst, float(r["max_off"]))
	_ok("walkers stay inside the lane corridor", worst < 2.6,
		"worst stray %.2f m (lane half-width 1.6)" % worst)


## What stops a conga line: each walker holds its own offset across the lane width.
func _test_lateral_spread() -> void:
	var g := _fixture()
	var offs: Array[float] = []
	for i in 30:
		var w := LaneWalker.new(g, _rng)
		w.start_at_door(g.find_node_by_id("door_north_1"))
		offs.append(w.lateral)
	var lo := offs.min() as float
	var hi := offs.max() as float
	_ok("walkers spread across the lane", hi - lo > 1.5,
		"offsets %.2f .. %.2f m" % [lo, hi])
	_ok("nobody exceeds the lane width", absf(lo) <= 1.6 and absf(hi) <= 1.6)

	# Two walkers with different offsets aim at different points on the same lane.
	var w1 := LaneWalker.new(g, _rng)
	w1.start_at_door(g.find_node_by_id("door_north_1"))
	w1.lateral = -1.4
	var w2 := LaneWalker.new(g, _rng)
	w2.start_at_door(g.find_node_by_id("door_north_1"))
	w2.lateral = 1.4
	_ok("offset actually moves the steering target",
		w1.target_point().distance_to(w2.target_point()) > 2.4,
		"%.2f m apart" % w1.target_point().distance_to(w2.target_point()))


## Progress is projected real movement, so a walker held against a barricade advances
## nothing — no special case needed for the blocker system that lands in Phase 4.
func _test_blocked_makes_no_progress() -> void:
	var g := _fixture()
	var w := LaneWalker.new(g, _rng)
	w.start_at_door(g.find_node_by_id("door_north_1"))

	# Walk it a third of the way in, then pin the body: a barricade in the aisle.
	var pos := g.sample_dist(w.edge, 0.0)
	for i in 200:
		pos += w.desired_velocity(pos) * DT
		w.advance(pos, DT)
	var start := w.dist
	_ok("walker got moving before the block", start > 3.0, "%.2f m in" % start)

	var pinned := pos
	for i in 120:
		w.advance(pinned, DT)           # body held in place by the blocker
	_ok("a pinned walker makes no progress", is_equal_approx(w.dist, start),
		"%.4f -> %.4f" % [start, w.dist])
	_ok("a pinned walker still wants to move", w.desired_velocity(pinned).length() > 0.1)

	# Dragged backwards by the vacuum beam: still no progress, never negative.
	for i in 60:
		pinned -= Vector3(0.0, 0.0, 0.05)
		w.advance(pinned, DT)
	_ok("being dragged backwards does not rewind the lane", w.dist >= start,
		"%.4f vs %.4f" % [w.dist, start])


## The vacuum beam yanks a ghost clean off its lane. On release it has to find its way
## back onto the nearest one rather than steering at a target behind a shelf.
func _test_yank_and_rejoin() -> void:
	var g := _fixture()
	var w := LaneWalker.new(g, _rng)
	w.start_at_door(g.find_node_by_id("door_north_1"))
	var original := w.edge

	# A small nudge is normal crowd jostle and must NOT retarget — that would make a
	# jammed crowd thrash between edges every frame.
	var near := g.sample_dist(w.edge, w.dist) + Vector3(0.5, 0.0, 0.0)
	w.rejoin(near)
	_ok("a small stray does not retarget", w.edge == original)

	# Hauled across the room, next to a completely different lane.
	var far := g.sample_dist(3, 4.0) + Vector3(0.4, 0.0, 0.4)   # the west door lane
	w.rejoin(far)
	_ok("a real yank rejoins the nearest lane", w.edge == 3,
		"edge %d" % w.edge)
	_ok("it resumes at the right point along it", absf(w.dist - 4.0) < 1.0,
		"dist %.2f" % w.dist)

	# And it still completes from there.
	var pos := far
	var steps := 0
	while w.is_active() and steps < MAX_STEPS:
		pos += w.desired_velocity(pos) * DT
		w.advance(pos, DT)
		steps += 1
	_ok("a rejoined walker still reaches an objective", w.arrived_at >= 0
		and g.node_kind(w.arrived_at) == LaneGraph.NODE_OBJECTIVE,
		g.node_id(w.arrived_at))


func _test_no_door() -> void:
	var g := LaneGraph.new()
	var w := LaneWalker.new(g, _rng)
	_ok("no doorway: start fails cleanly", not w.start_at_door() and not w.is_active())
	_ok("inactive walker asks for no velocity",
		w.desired_velocity(Vector3.ZERO) == Vector3.ZERO)

	# A doorway wired to nothing — LaneGraph.validate() flags it; the walker must not crash.
	var g2 := LaneGraph.new()
	g2.add_node(Vector3.ZERO, LaneGraph.NODE_DOOR, "lonely")
	var w2 := LaneWalker.new(g2, _rng)
	_ok("doorway with no edge: start fails cleanly", not w2.start_at_door())
