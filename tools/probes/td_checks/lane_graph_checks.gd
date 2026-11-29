## lane_graph_test.gd — headless checks for the LaneGraph GDExtension Resource.
##
## Run:
##   <godot> --headless --path . res://tools/probes/td_probe.gd
## Exits non-zero on failure.
##
## Covers the two topologies the defense layer is built around (Docs/Ghosts/
## DEFENSE_LANES_SPEC.md): several doorways MERGING onto one objective, and one doorway
## SPLITTING to two — plus the queries the follow rule and the authoring tool sit on.
extends Node

signal checks_done(fails: int)

var _fails: int = 0


func _ready() -> void:
	print("=== LaneGraph ===")
	_test_topology()
	_test_smoothing()
	_test_sampling()
	_test_nearest()
	_test_next_edge()
	_test_shared_nodes()
	_test_removal()
	_test_validate()
	_test_tres_roundtrip()
	print("=== %s ===" % ("ALL PASS" if _fails == 0 else "%d FAILURE(S)" % _fails))
	checks_done.emit(_fails)


func _ok(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("  PASS  ", label, ("   " + detail) if detail != "" else "")
	else:
		_fails += 1
		printerr("  FAIL  ", label, ("   " + detail) if detail != "" else "")


func _near(a: float, b: float, eps: float = 0.01) -> bool:
	return absf(a - b) <= eps


## The reference level from the spec:
##   DOOR_A ─┐
##           ├─> JUNCT ─> RIG          (merge)
##   DOOR_B ─┘
##   DOOR_C ─> SPLIT ─┬─> ANCHOR_1     (split)
##                    └─> ANCHOR_2
func _fixture() -> LaneGraph:
	var g := LaneGraph.new()
	var door_a := g.add_node(Vector3(-12.0, 0.0, -12.0), LaneGraph.NODE_DOOR, "door_a")
	var door_b := g.add_node(Vector3(12.0, 0.0, -12.0), LaneGraph.NODE_DOOR, "door_b")
	var junct := g.add_node(Vector3(0.0, 0.0, -4.0), LaneGraph.NODE_JUNCTION, "junct")
	var rig := g.add_node(Vector3(0.0, 0.0, 8.0), LaneGraph.NODE_OBJECTIVE, "rig_main")

	var door_c := g.add_node(Vector3(-16.0, 0.0, 6.0), LaneGraph.NODE_DOOR, "door_c")
	var split := g.add_node(Vector3(-8.0, 0.0, 6.0), LaneGraph.NODE_JUNCTION, "split")
	var anchor_1 := g.add_node(Vector3(-4.0, 0.0, 14.0), LaneGraph.NODE_OBJECTIVE, "anchor_1")
	var anchor_2 := g.add_node(Vector3(-4.0, 0.0, -2.0), LaneGraph.NODE_OBJECTIVE, "anchor_2")

	var ea := g.add_edge(door_a, junct)
	g.append_edge_marker(ea, Vector3(-9.0, 0.0, -6.0))    # a bend, so smoothing is testable
	g.add_edge(door_b, junct)
	g.add_edge(junct, rig)

	g.add_edge(door_c, split)
	var e1 := g.add_edge(split, anchor_1)
	var e2 := g.add_edge(split, anchor_2)
	g.set_edge_weight(e1, 3.0)
	g.set_edge_weight(e2, 1.0)
	return g


func _test_topology() -> void:
	var g := _fixture()
	_ok("node/edge counts", g.node_count() == 8 and g.edge_count() == 6,
		"%d nodes, %d edges" % [g.node_count(), g.edge_count()])
	_ok("doors found", g.doors().size() == 3, str(g.doors()))
	_ok("objectives found", g.objectives().size() == 3, str(g.objectives()))
	_ok("lookup by id", g.find_node_by_id("rig_main") == 3 and g.find_node_by_id("nope") == -1)

	# Merge: the junction has two edges IN, one OUT.
	var junct := g.find_node_by_id("junct")
	_ok("merge node: 2 in / 1 out",
		g.incoming(junct).size() == 2 and g.outgoing(junct).size() == 1)

	# Split: the junction has one edge IN, two OUT.
	var split := g.find_node_by_id("split")
	_ok("split node: 1 in / 2 out",
		g.incoming(split).size() == 1 and g.outgoing(split).size() == 2)


## The curve must pass THROUGH each marker (a click lands on the line), and smoothing a
## bend must make it longer than the straight polyline through the same points.
func _test_smoothing() -> void:
	var g := _fixture()
	var poly_len := 0.0
	var pts: Array[Vector3] = [
		g.node_position(0), Vector3(-9.0, 0.0, -6.0), g.node_position(2)]
	for i in pts.size() - 1:
		poly_len += pts[i].distance_to(pts[i + 1])

	_ok("smoothed edge longer than polyline", g.edge_length(0) > poly_len,
		"curve %.2f vs polyline %.2f" % [g.edge_length(0), poly_len])

	# smoothing 0 collapses the handles: the curve IS the polyline again.
	g.smoothing = 0.0
	_ok("smoothing 0 == polyline", _near(g.edge_length(0), poly_len, 0.05),
		"curve %.2f vs polyline %.2f" % [g.edge_length(0), poly_len])
	g.smoothing = 1.0

	# The interior marker itself is on the curve.
	var n = g.nearest(Vector3(-9.0, 0.0, -6.0))
	_ok("interior marker lies on the curve", float(n["distance"]) < 0.05,
		"off by %.4f m" % float(n["distance"]))


func _test_sampling() -> void:
	var g := _fixture()
	var e := 2   # junct -> rig, a straight 12 m run
	_ok("edge_length of a straight run", _near(g.edge_length(e), 12.0, 0.1),
		"%.3f m" % g.edge_length(e))
	_ok("sample(0) == from node", g.sample(e, 0.0).distance_to(g.node_position(2)) < 0.01)
	_ok("sample(1) == to node", g.sample(e, 1.0).distance_to(g.node_position(3)) < 0.01)
	_ok("sample_dist clamps past the end",
		g.sample_dist(e, 9999.0).distance_to(g.node_position(3)) < 0.01)
	_ok("sample_dist clamps before the start",
		g.sample_dist(e, -50.0).distance_to(g.node_position(2)) < 0.01)

	# junct(0,-4) -> rig(0,8) travels +Z. Godot forward is -Z, so right of travel is -X.
	var tan := g.tangent_dist(e, 6.0)
	_ok("tangent points down the lane", tan.distance_to(Vector3(0, 0, 1)) < 0.02, str(tan))
	var right := g.right_dist(e, 6.0)
	_ok("right is horizontal and perpendicular",
		_near(right.y, 0.0, 0.001) and _near(right.dot(tan), 0.0, 0.01), str(right))


## The rejoin query: a ghost yanked off its lane by the vacuum beam has to find the edge
## it belongs to and how far along it was.
func _test_nearest() -> void:
	var g := _fixture()
	# Sitting 3 m to the side of the middle of the junct->rig run.
	var probe := Vector3(3.0, 0.0, 2.0)
	var n = g.nearest(probe)
	_ok("nearest picks the right edge", int(n["edge"]) == 2, "edge %d" % int(n["edge"]))
	_ok("nearest reports the offset distance", _near(float(n["distance"]), 3.0, 0.15),
		"%.3f m" % float(n["distance"]))
	_ok("nearest reports distance along", _near(float(n["dist_along"]), 6.0, 0.3),
		"%.3f m" % float(n["dist_along"]))
	_ok("nearest t is normalised", float(n["t"]) > 0.4 and float(n["t"]) < 0.6,
		"t=%.3f" % float(n["t"]))
	_ok("nearest point is on the curve",
		(n["point"] as Vector3).distance_to(Vector3(0.0, 0.0, 2.0)) < 0.15, str(n["point"]))

	var empty := LaneGraph.new()
	_ok("nearest on an empty graph returns -1", int(empty.nearest(Vector3.ZERO)["edge"]) == -1)


## Weighted branch pick at a split. `roll` is the caller's RNG, so this is deterministic.
func _test_next_edge() -> void:
	var g := _fixture()
	var split := g.find_node_by_id("split")
	var es := g.outgoing(split)
	var to_anchor_1 := es[0]   # weight 3
	var to_anchor_2 := es[1]   # weight 1

	_ok("roll 0.0 takes the first branch", g.next_edge(split, 0.0) == to_anchor_1)
	_ok("roll 0.99 takes the last branch", g.next_edge(split, 0.99) == to_anchor_2)
	# 3:1 weighting means the boundary sits at 0.75.
	_ok("weight 3:1 splits at 0.75",
		g.next_edge(split, 0.70) == to_anchor_1 and g.next_edge(split, 0.80) == to_anchor_2)

	var rig := g.find_node_by_id("rig_main")
	_ok("objective is a dead end", g.next_edge(rig, 0.5) == -1)

	# Sampled distribution lands near 75/25.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var first := 0
	for i in 4000:
		if g.next_edge(split, rng.randf()) == to_anchor_1:
			first += 1
	var ratio := float(first) / 4000.0
	_ok("sampled distribution ~0.75", _near(ratio, 0.75, 0.02), "%.3f" % ratio)


## Why nodes are shared instead of duplicated per curve: moving a junction has to reshape
## every edge that meets there, in both directions.
func _test_shared_nodes() -> void:
	var g := _fixture()
	var junct := g.find_node_by_id("junct")
	var before_in := g.edge_length(1)     # door_b -> junct
	var before_out := g.edge_length(2)    # junct  -> rig

	g.set_node_position(junct, Vector3(0.0, 0.0, -2.0))   # slide it 2 m toward the rig
	_ok("moving a junction reshapes its incoming edge", g.edge_length(1) != before_in,
		"%.2f -> %.2f" % [before_in, g.edge_length(1)])
	_ok("moving a junction reshapes its outgoing edge",
		_near(g.edge_length(2), before_out - 2.0, 0.2),
		"%.2f -> %.2f" % [before_out, g.edge_length(2)])
	_ok("both edges still touch the moved node",
		g.sample(1, 1.0).distance_to(Vector3(0.0, 0.0, -2.0)) < 0.02
			and g.sample(2, 0.0).distance_to(Vector3(0.0, 0.0, -2.0)) < 0.02)


## Edges store node INDICES, so a deletion has to renumber the survivors or the lanes
## silently reattach to the wrong nodes.
func _test_removal() -> void:
	var g := _fixture()
	var door_a := g.find_node_by_id("door_a")
	g.remove_node(door_a)     # its one edge goes with it
	_ok("removing a node drops its edges", g.node_count() == 7 and g.edge_count() == 5,
		"%d nodes, %d edges" % [g.node_count(), g.edge_count()])
	_ok("surviving edges renumbered onto the right nodes",
		g.node_id(g.edge_from(0)) == "door_b" and g.node_id(g.edge_to(0)) == "junct",
		"%s -> %s" % [g.node_id(g.edge_from(0)), g.node_id(g.edge_to(0))])
	_ok("split weights survived renumbering",
		_near(g.edge_weight(g.outgoing(g.find_node_by_id("split"))[0]), 3.0))

	g.remove_edge(0)
	_ok("removing an edge leaves the nodes", g.node_count() == 7 and g.edge_count() == 4)

	g.clear()
	_ok("clear empties both", g.node_count() == 0 and g.edge_count() == 0)


func _test_validate() -> void:
	var g := _fixture()
	var v = g.validate()
	_ok("reference level validates", bool(v["ok"]), str(v))

	# A doorway wired to nothing: spawns ghosts that have nowhere to go.
	var orphan := g.add_node(Vector3(20.0, 0.0, 20.0), LaneGraph.NODE_DOOR, "orphan")
	v = g.validate()
	_ok("isolated door is caught", (v["isolated"] as PackedInt32Array).has(orphan)
		and not bool(v["ok"]), str(v["isolated"]))

	# A doorway leading to a waypoint chain that just stops.
	var g2 := _fixture()
	var d := g2.add_node(Vector3(20.0, 0.0, 20.0), LaneGraph.NODE_DOOR, "d")
	var w := g2.add_node(Vector3(18.0, 0.0, 16.0), LaneGraph.NODE_WAY, "w")
	g2.add_edge(d, w)
	v = g2.validate()
	_ok("dead-end waypoint is caught", (v["dead_ends"] as PackedInt32Array).has(w))
	_ok("door that reaches no objective is caught",
		(v["orphan_doors"] as PackedInt32Array).has(d))

	# An objective nothing routes to.
	var g3 := LaneGraph.new()
	g3.add_node(Vector3.ZERO, LaneGraph.NODE_DOOR, "d")
	var obj := g3.add_node(Vector3(5.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "o")
	v = g3.validate()
	_ok("unreachable objective is caught",
		(v["unreachable_objectives"] as PackedInt32Array).has(obj))


## The whole authoring loop depends on this: only markers are stored, and the curves are
## rebuilt on load. A round trip has to reproduce the geometry exactly.
func _test_tres_roundtrip() -> void:
	var g := _fixture()
	var path := "user://dev/lane_graph_roundtrip.tres"
	var err := ResourceSaver.save(g, path)
	_ok("save succeeds", err == OK, "err %d" % err)

	# Bypass the cache — otherwise this hands back the very object just saved and proves
	# nothing about what actually landed on disk.
	var loaded: LaneGraph = ResourceLoader.load(
		path, "LaneGraph", ResourceLoader.CACHE_MODE_IGNORE)
	_ok("load returns a LaneGraph", loaded != null)
	if loaded == null:
		return

	_ok("counts survive", loaded.node_count() == g.node_count()
		and loaded.edge_count() == g.edge_count(),
		"%d nodes, %d edges" % [loaded.node_count(), loaded.edge_count()])
	_ok("node kinds and ids survive",
		loaded.node_kind(3) == LaneGraph.NODE_OBJECTIVE and loaded.node_id(3) == "rig_main")
	_ok("interior markers survive", loaded.edge_markers(0).size() == 1
		and loaded.edge_markers(0)[0].distance_to(Vector3(-9.0, 0.0, -6.0)) < 0.001)
	_ok("edge weights survive", _near(loaded.edge_weight(4), 3.0))
	_ok("curves rebuild to the same length",
		_near(loaded.edge_length(0), g.edge_length(0), 0.001),
		"%.4f vs %.4f" % [loaded.edge_length(0), g.edge_length(0)])
	_ok("topology rebuilds", loaded.outgoing(g.find_node_by_id("split")).size() == 2
		and loaded.incoming(g.find_node_by_id("junct")).size() == 2)
	_ok("loaded graph still validates", bool(loaded.validate()["ok"]))
