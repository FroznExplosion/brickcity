## td_system_test.gd — headless checks for the defense layer of the tower-defense module:
## TDField, TDObjective, TDBlocker, TDDamageable, TDSpawner and LaneAgent.
##
## Run:
##   <godot> --headless --path . res://tools/probes/td_probe.gd
## Exits non-zero on failure.
##
## LaneAgent runs on `_process`, so this drives real engine frames rather than stepping by
## hand — and asserts on outcomes (did it arrive, did the rig lose health) rather than on
## frame counts, which vary with the host's frame pacing.
extends Node

signal checks_done(fails: int)

const FRAME_BUDGET := 2400

var _fails: int = 0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 7788
	print("=== TD defense layer ===")
	await _run_all()
	print("=== %s ===" % ("ALL PASS" if _fails == 0 else "%d FAILURE(S)" % _fails))
	checks_done.emit(_fails)


func _run_all() -> void:
	_test_damageable()
	_test_health_delegate()
	_test_objective_binding()
	_test_blocker_coverage()
	await _test_agent_reaches_and_attacks()
	await _test_blocker_stops_then_releases()
	await _test_suspend_seam()
	await _test_retarget_after_objective_dies()
	await _test_spawner()
	await _test_turret()
	await _test_builder()
	await _test_upgrades()
	await _test_threat_and_salvage()
	await _test_stasis()
	await _test_relocate_and_deploy()
	await _test_repair_tokens()
	_test_defense_validation()
	await _test_author_flow()
	_test_author_split()
	await _test_overlapping_routes()
	await _test_release_seam()
	await _test_horde_bridge()
	await _test_multi_door()
	await _test_door_picker()
	await _test_multi_door_launch()
	_test_group_rolls()
	_test_spawn_entries()
	await _test_wave_triggers()
	_test_level_io()
	await _test_menu_level_save()
	await _test_channels()
	_test_currencies()
	_test_wave_config_roundtrip()
	await _test_wave_rounds()
	await _test_exact_roster()
	_test_lane_map()
	await _test_door_tab_and_rename()
	_test_perimeter_group()
	await _test_outbreak_and_defeat()
	await _test_objective_health()


func _ok(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("  PASS  ", label, ("   " + detail) if detail != "" else "")
	else:
		_fails += 1
		printerr("  FAIL  ", label, ("   " + detail) if detail != "" else "")


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## A short straight lane so tests finish quickly: door -> rig, 20 m.
func _graph() -> LaneGraph:
	var g := LaneGraph.new()
	var d := g.add_node(Vector3(0.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_a")
	var r := g.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	var e := g.add_edge(d, r)
	g.set_edge_marker_list(e, PackedVector3Array([Vector3(0.0, 0.0, -10.0)]))
	g.set_edge_width(e, 1.4)
	return g


func _field(g: LaneGraph = null) -> TDField:
	var f := TDField.new()
	f.set_graph(g if g != null else _graph())
	add_child(f)
	return f


func _objective(f: TDField, id: StringName, hp: float = 300.0) -> TDObjective:
	var o := TDObjective.new()
	o.lane_node_id = id
	o.max_health = hp
	o.attack_radius = 2.2
	f.add_child(o)
	o.global_position = f.graph.node_position(f.graph.find_node_by_id(id))
	return o


func _threat(f: TDField) -> TDThreat:
	var t := TDThreat.new()
	t.refresh_interval = 0.0        # rescan every frame, so no test waits on a cadence
	f.add_child(t)
	return t


## A bare body — the module must not care what it is driving.
func _body(f: TDField, at: Vector3) -> Node3D:
	var b := Node3D.new()
	f.add_child(b)
	b.global_position = at
	return b


# ------------------------------------------------------------------------ health seam

func _test_damageable() -> void:
	var d := TDDamageable.new()
	d.max_health = 100.0
	add_child(d)
	var died := [false]
	d.destroyed.connect(func() -> void: died[0] = true)

	_ok("starts at full health", is_equal_approx(d.health_fraction(), 1.0))
	_ok("damage returns what it applied", is_equal_approx(d.take_damage(40.0), 40.0))
	_ok("fraction tracks damage", is_equal_approx(d.health_fraction(), 0.6),
		"%.3f" % d.health_fraction())
	_ok("repair heals", is_equal_approx(d.repair(20.0), 20.0)
		and is_equal_approx(d.health_fraction(), 0.8))
	_ok("repair clamps at full", is_equal_approx(d.repair(999.0), 20.0))

	# Overkill reports only what was left, so a killing blow cannot over-credit a refund.
	_ok("overkill reports only what was left", is_equal_approx(d.take_damage(500.0), 100.0),
		"destroyed=%s" % died[0])
	_ok("destroyed signal fired", died[0])
	_ok("is_destroyed", d.is_destroyed())
	_ok("a corpse takes no more damage", is_equal_approx(d.take_damage(50.0), 0.0))
	d.queue_free()

	var inv := TDDamageable.new()
	inv.invulnerable = true
	add_child(inv)
	_ok("invulnerable takes nothing", is_equal_approx(inv.take_damage(9999.0), 0.0)
		and not inv.is_destroyed())
	inv.queue_free()


## The seam that keeps this module out of any one project's combat system: a child that
## quacks like a health pool takes over, and the built-in float is never touched.
func _test_health_delegate() -> void:
	var d := TDDamageable.new()
	d.max_health = 100.0        # deliberately different from the delegate's total
	var pool := _FakePool.new()
	pool.name = "HealthPool"
	d.add_child(pool)
	add_child(d)

	_ok("delegate detected", d.has_delegate())
	_ok("health reads through the delegate", is_equal_approx(d.health(), 250.0),
		"%.1f" % d.health())
	d.take_damage(100.0)
	_ok("damage routes to the delegate", is_equal_approx(pool.current, 150.0),
		"%.1f" % pool.current)
	_ok("fraction is against the delegate's own max",
		is_equal_approx(d.health_fraction(), 0.6), "%.3f" % d.health_fraction())
	_ok("a delegate owns its own healing", is_equal_approx(d.repair(50.0), 0.0))

	var died := [false]
	d.destroyed.connect(func() -> void: died[0] = true)
	d.take_damage(500.0)
	_ok("delegate death propagates", died[0] and d.is_destroyed())
	d.queue_free()


# --------------------------------------------------------------------------- binding

func _test_objective_binding() -> void:
	var f := _field()
	var o := _objective(f, &"rig_main")
	await get_tree().process_frame

	_ok("objective auto-registered under the field", f.objectives().has(o))
	_ok("bound to its lane node by id", o.lane_node == f.graph.find_node_by_id("rig_main"))
	_ok("field finds it by lane node", f.objective_at_node(o.lane_node) == o)
	_ok("field finds it by id", f.objective_by_id(&"rig_main") == o)
	_ok("live count", f.live_objective_count() == 1)

	# Editing the graph shifts node INDICES. The id binding has to survive it.
	var before := o.lane_node
	f.graph.add_node(Vector3(50.0, 0.0, 50.0), LaneGraph.NODE_WAY, "spacer")
	f.graph.remove_node(0)          # drops the doorway, renumbering everything above it
	f.rebind()
	_ok("rebind re-resolves after a graph edit",
		o.lane_node == f.graph.find_node_by_id("rig_main") and o.lane_node != before,
		"%d -> %d" % [before, o.lane_node])

	var fail := [false]
	f.all_objectives_destroyed.connect(func() -> void: fail[0] = true)
	o.take_damage(9999.0)
	_ok("last objective down raises the mission-failed hook", fail[0])
	_ok("a destroyed objective is no longer offered to agents",
		f.objective_at_node(o.lane_node) == null)
	f.queue_free()


## One barricade across a corridor blocks EVERY lane through it, which is why coverage is
## a list rather than a single nearest edge.
func _test_blocker_coverage() -> void:
	var g := LaneGraph.new()
	var d1 := g.add_node(Vector3(-4.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "d1")
	var d2 := g.add_node(Vector3(4.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "d2")
	var r1 := g.add_node(Vector3(-4.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "r1")
	var r2 := g.add_node(Vector3(4.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "r2")
	g.add_edge(d1, r1)
	g.add_edge(d2, r2)
	var f := _field(g)

	var b := TDBlocker.new()
	b.radius = 1.0
	b.stop_gap = 0.9
	f.add_child(b)
	b.place_at(Vector3(-4.0, 0.0, -10.0), g)      # sits on lane 0 only
	await get_tree().process_frame

	_ok("blocker registered", f.blockers().has(b))
	_ok("covers the lane it stands on", b.covers_edge(0))
	_ok("does not cover a lane 8 m away", not b.covers_edge(1))
	_ok("stop distance is short of the blocker",
		is_equal_approx(b.stop_distance_on(0), 10.0 - 0.9), "%.2f" % b.stop_distance_on(0))
	_ok("stop distance on an uncovered lane is -1", b.stop_distance_on(1) < 0.0)

	_ok("field reports it ahead", f.blocker_ahead(0, 0.0, 12.0) == b)
	_ok("not reported once past it", f.blocker_ahead(0, 11.0, 3.0) == null)
	_ok("not reported out of reach", f.blocker_ahead(0, 0.0, 2.0) == null)
	_ok("not reported on another lane", f.blocker_ahead(1, 0.0, 20.0) == null)

	# Wide enough, and one barricade walls off both routes at once.
	b.radius = 6.0
	b.place_at(Vector3(0.0, 0.0, -10.0), g)
	_ok("a wide blocker covers both lanes", b.covers_edge(0) and b.covers_edge(1),
		str(b.covered_edges()))

	b.take_damage(9999.0)
	_ok("a destroyed blocker stops blocking", f.blocker_ahead(0, 0.0, 20.0) == null)
	f.queue_free()


# ---------------------------------------------------------------------------- agents

func _test_agent_reaches_and_attacks() -> void:
	var f := _field()
	var rig := _objective(f, &"rig_main", 300.0)
	var body := _body(f, f.graph.node_position(0))
	var agent := LaneAgent.new()
	agent.speed = 6.0
	agent.attack_damage = 25.0
	agent.attack_interval = 0.05
	body.add_child(agent)
	await get_tree().process_frame
	_ok("agent launches", agent.launch(f, 0, _rng))

	var arrived: Array[TDObjective] = []
	agent.arrived.connect(func(o: TDObjective) -> void: arrived.append(o))

	var frames := 0
	while agent.state != LaneAgent.State.ATTACKING and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("agent walked the lane and reached the objective",
		agent.state == LaneAgent.State.ATTACKING, "%d frames" % frames)
	_ok("arrived signal carried the objective",
		arrived.size() == 1 and arrived[0] == rig)
	_ok("it stopped inside attack range", rig.in_attack_range(body.global_position),
		"%.2f m away" % body.global_position.distance_to(rig.global_position))

	var hp_before := rig.health()
	await _frames(20)
	_ok("it damages the objective it reached", rig.health() < hp_before,
		"%.0f -> %.0f" % [hp_before, rig.health()])
	f.queue_free()


## The Dungeon Defenders rule: ghosts do not reroute around a barricade, they break it and
## carry on down the same lane.
func _test_blocker_stops_then_releases() -> void:
	var f := _field()
	var rig := _objective(f, &"rig_main", 300.0)
	var b := TDBlocker.new()
	b.max_health = 120.0
	b.radius = 2.0
	f.add_child(b)
	b.place_at(Vector3(0.0, 0.0, -10.0), f.graph)

	var body := _body(f, f.graph.node_position(0))
	var agent := LaneAgent.new()
	agent.speed = 6.0
	agent.attack_damage = 20.0
	agent.attack_interval = 0.05
	body.add_child(agent)
	await get_tree().process_frame
	agent.launch(f, 0, _rng)

	var hit_blocker := [null]
	agent.blocked.connect(func(x: TDBlocker) -> void: hit_blocker[0] = x)

	var frames := 0
	while agent.state != LaneAgent.State.BLOCKED and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("agent stops at the barricade", agent.state == LaneAgent.State.BLOCKED,
		"%d frames" % frames)
	_ok("blocked signal carried the barricade", hit_blocker[0] == b)
	_ok("it stopped SHORT of the barricade, not inside it",
		body.global_position.z < -10.0,
		"z=%.2f, barricade at z=-10" % body.global_position.z)
	_ok("the objective is untouched while it is stuck",
		is_equal_approx(rig.health_fraction(), 1.0))

	# It should be chewing through the barricade, and resume when the barricade falls.
	frames = 0
	while not b.is_destroyed() and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("it breaks the barricade", b.is_destroyed(), "%d frames" % frames)

	frames = 0
	while agent.state != LaneAgent.State.ATTACKING and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("it resumes the SAME lane and reaches the objective",
		agent.state == LaneAgent.State.ATTACKING, "%d frames" % frames)
	f.queue_free()


## The vacuum-beam seam: while something else owns the body the agent steers nothing, and
## on release it rejoins the nearest lane rather than the one it was dragged off.
func _test_suspend_seam() -> void:
	var f := _field()
	_objective(f, &"rig_main")
	var body := _body(f, f.graph.node_position(0))
	var agent := LaneAgent.new()
	agent.speed = 6.0
	var held := [false]
	agent.suspend_when = func() -> bool: return held[0]
	body.add_child(agent)
	await get_tree().process_frame
	agent.launch(f, 0, _rng)
	await _frames(30)

	var moved_before := body.global_position
	held[0] = true
	await _frames(30)
	_ok("suspended agent stops steering", agent.state == LaneAgent.State.SUSPENDED)
	_ok("suspended agent leaves the body alone",
		body.global_position.distance_to(moved_before) < 0.01,
		"drifted %.4f m" % body.global_position.distance_to(moved_before))
	_ok("suspended agent publishes zero velocity",
		agent.desired_velocity == Vector3.ZERO)

	# Dragged well down the lane while held, then dropped.
	body.global_position = Vector3(0.5, 0.0, -3.0)
	var dist_before := agent.walker.dist
	held[0] = false
	await _frames(3)
	_ok("released agent resumes walking", agent.state == LaneAgent.State.TRAVEL)
	_ok("it rejoins where the body actually is, not where it left off",
		agent.walker.dist > dist_before + 5.0,
		"%.2f -> %.2f" % [dist_before, agent.walker.dist])
	f.queue_free()


## Losing a Sub-Anchor should push the wave onward to whatever is still standing, not leave
## a crowd milling around a wreck.
func _test_retarget_after_objective_dies() -> void:
	var g := LaneGraph.new()
	var d := g.add_node(Vector3(0.0, 0.0, -14.0), LaneGraph.NODE_DOOR, "d")
	var split := g.add_node(Vector3(0.0, 0.0, -7.0), LaneGraph.NODE_JUNCTION, "split")
	var anchor := g.add_node(Vector3(-6.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "anchor")
	var rig := g.add_node(Vector3(6.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	g.add_edge(d, split)
	var to_anchor := g.add_edge(split, anchor)
	var to_rig := g.add_edge(split, rig)
	g.set_edge_weight(to_anchor, 1.0)
	g.set_edge_weight(to_rig, 0.0)      # force the anchor route
	var f := _field(g)
	var anchor_obj := _objective(f, &"anchor", 200.0)
	_objective(f, &"rig_main", 400.0)

	var body := _body(f, g.node_position(d))
	var agent := LaneAgent.new()
	agent.speed = 7.0
	agent.attack_damage = 5.0
	agent.attack_interval = 0.4
	body.add_child(agent)
	await get_tree().process_frame
	agent.launch(f, d, _rng)

	var frames := 0
	while agent.state != LaneAgent.State.ATTACKING and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("agent reaches the Sub-Anchor first", agent.target_objective == anchor_obj,
		"%d frames" % frames)

	anchor_obj.take_damage(9999.0)      # a turret finishes it, or it simply falls
	frames = 0
	while frames < FRAME_BUDGET:
		if agent.target_objective != null \
				and agent.target_objective.lane_node_id == &"rig_main":
			break
		await get_tree().process_frame
		frames += 1
	_ok("it moves on to the surviving objective instead of stalling",
		agent.target_objective != null
			and agent.target_objective.lane_node_id == &"rig_main",
		"state %d after %d frames" % [agent.state, frames])
	_ok("the dead branch is filtered out of routing",
		not f.edge_leads_to_live(to_anchor) and f.edge_leads_to_live(to_rig))
	f.queue_free()


## The spawner names no class. It is handed a factory, and that is the only thing standing
## between this module and whatever a project spawns.
func _test_spawner() -> void:
	var f := _field()
	_objective(f, &"rig_main")

	var built := [0]
	var configured := [0]
	var s := TDSpawner.new()
	s.door_id = &"door_a"
	s.count = 5
	s.interval = 0.0
	s.factory = func() -> Node3D:
		built[0] += 1
		return Node3D.new()
	s.configure = func(_b: Node3D, a: LaneAgent) -> void:
		configured[0] += 1
		a.speed = 5.0
	f.add_child(s)
	await get_tree().process_frame

	var finished := [false]
	s.wave_finished.connect(func() -> void: finished[0] = true)
	s.start()

	var frames := 0
	while not finished[0] and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("spawner released the whole wave", built[0] == 5, "%d built" % built[0])
	_ok("configure ran for each body", configured[0] == 5)
	_ok("wave_finished fired", finished[0])
	_ok("agents registered with the field", f.live_agent_count() >= 5,
		"%d agents" % f.live_agent_count())
	_ok("spawner stops after the wave", not s.is_running())

	# An unbound doorway must fail closed, not spawn into nowhere.
	var bad := TDSpawner.new()
	bad.door_id = &"no_such_door"
	bad.factory = func() -> Node3D: return Node3D.new()
	f.add_child(bad)
	await get_tree().process_frame
	_ok("a doorway id that matches nothing spawns nothing", bad.spawn_one() == null)

	var no_factory := TDSpawner.new()
	no_factory.door_id = &"door_a"
	f.add_child(no_factory)
	await get_tree().process_frame
	_ok("no factory spawns nothing", no_factory.spawn_one() == null)
	f.queue_free()


## A tower on a lane is a wall AND a gun. Both halves have to work at once, or "place
## towers to block the path" needs a barricade bolted to every turret.
func _test_turret() -> void:
	var f := _field()
	_objective(f, &"rig_main", 400.0)

	var t := TDTurret.new()
	t.fire_range = 6.0
	t.fire_damage = 10.0
	t.fire_interval = 0.02
	t.radius = 2.0
	t.stop_gap = 1.0
	t.max_health = 400.0
	f.add_child(t)
	t.place_at(Vector3(0.0, 0.0, -9.0), f.graph)
	await get_tree().process_frame

	_ok("a turret registers as a blocker", f.blockers().has(t))
	_ok("it stands on the lane", t.covers_edge(0), str(t.covered_edges()))

	# The damage seam: nothing in the module knows how this project applies damage.
	var struck: Array[float] = []
	t.damage_sink = func(_b: Node3D, amount: float, _e: StringName) -> float:
		struck.append(amount)
		return amount

	_ok("no target with the lane empty", t.current_target() == null)

	var body := _body(f, f.graph.node_position(0))
	var agent := LaneAgent.new()
	agent.speed = 6.0
	agent.attack_damage = 8.0
	agent.attack_interval = 0.05
	body.add_child(agent)
	await get_tree().process_frame
	agent.launch(f, 0, _rng)

	var frames := 0
	while struck.is_empty() and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("it shoots an agent that walks into range", not struck.is_empty(),
		"%d shots in %d frames" % [struck.size(), frames])
	_ok("shots route through the damage sink", is_equal_approx(struck[0], 10.0))
	_ok("it acquired that agent", t.current_target() == agent)

	frames = 0
	while agent.state != LaneAgent.State.BLOCKED and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("the same turret also STOPS the agent", agent.state == LaneAgent.State.BLOCKED,
		"%d frames" % frames)
	_ok("the objective is safe while the tower holds",
		is_equal_approx(f.objective_by_id(&"rig_main").health_fraction(), 1.0))
	await _frames(30)
	_ok("the agent fights back against the tower", t.health_fraction() < 1.0,
		"tower at %.0f%%" % (t.health_fraction() * 100.0))

	# Target must be dropped when the body goes away, not kept pointed at a corpse.
	body.queue_free()
	await _frames(3)
	_ok("target released when the body is freed", t.current_target() == null)

	# A non-blocking tower shoots but is not a wall.
	var open := TDTurret.new()
	open.blocks = false
	open.radius = 3.0        # _ready must zero this, or it silently walls the lane anyway
	f.add_child(open)
	open.place_at(Vector3(0.0, 0.0, -4.0), f.graph)
	await get_tree().process_frame
	_ok("a non-blocking tower covers no lane", open.covered_edges().is_empty(),
		str(open.covered_edges()))
	f.queue_free()


## The build phase: a catalog, a currency, placement rules, and scrapping for a refund.
func _test_builder() -> void:
	var f := _field()
	_objective(f, &"rig_main")
	var b := TDBuilder.new()
	b.resources = 100.0
	b.refund_fraction = 0.5
	b.min_spacing = 2.0
	b.require_lane = true
	f.add_child(b)
	await get_tree().process_frame

	b.add_entry(&"barricade", "Barricade", 40.0, func() -> TDDamageable:
		var x := TDBlocker.new()
		x.radius = 1.8
		return x)
	b.add_entry(&"turret", "Rivet Turret", 175.0, func() -> TDDamageable:
		var x := TDTurret.new()
		x.radius = 1.8
		return x)

	_ok("first entry auto-selected", b.selected_index() == 0
		and b.selected()["id"] == &"barricade")
	b.cycle(1)
	_ok("cycle moves the selection", b.selected()["id"] == &"turret")
	b.cycle(1)
	_ok("cycle wraps", b.selected()["id"] == &"barricade")

	_ok("cannot afford what costs more than we hold", not b.can_afford(1))
	b.select(1)
	_ok("an unaffordable placement is refused for COST",
		b.rejection_at(Vector3(0.0, 0.0, -10.0)) == &"cost")
	b.select(0)

	var on_lane := Vector3(0.0, 0.0, -10.0)
	var off_lane := Vector3(30.0, 0.0, 30.0)
	_ok("a spot on the lane is allowed", b.can_place_at(on_lane))
	_ok("a spot far off the lanes is refused",
		b.rejection_at(off_lane) == &"off_lane")

	var rejects: Array[StringName] = []
	b.rejected.connect(func(r: StringName) -> void: rejects.append(r))
	_ok("placing off-lane builds nothing", b.place(off_lane) == null)
	_ok("and reports why", rejects.size() == 1 and rejects[0] == &"off_lane")

	var made := b.place(on_lane)
	await get_tree().process_frame
	_ok("placing on the lane builds", made != null)
	_ok("it charges the cost", is_equal_approx(b.resources, 60.0), "%.0f" % b.resources)
	_ok("the built item covers the lane", (made as TDBlocker).covers_edge(0))
	_ok("it registered with the field", f.blockers().has(made))

	_ok("cannot stack a second one on top of it",
		b.rejection_at(on_lane + Vector3(0.5, 0.0, 0.0)) == &"too_close")
	_ok("but a spot further down the lane is fine",
		b.can_place_at(Vector3(0.0, 0.0, -5.0)))

	# Doc2's "smash to refund": scrapping hands part of the cost back.
	var found := b.item_at(on_lane, 2.0)
	_ok("the built item is findable by position", found == made)
	var back := b.refund(made)
	await get_tree().process_frame
	_ok("refund pays back the configured fraction", is_equal_approx(back, 20.0),
		"%.0f" % back)
	_ok("resources went back up", is_equal_approx(b.resources, 80.0),
		"%.0f" % b.resources)
	_ok("the scrapped item is gone", not is_instance_valid(made) or made.is_queued_for_deletion())

	# REGRESSION: the preview is built by the same factory as the real thing. Unflagged it
	# registers as a genuine blocker under the crosshair, and then the spacing rule refuses
	# every placement as "too close" to a tower the player has not built yet.
	var fresh := _field()
	_objective(fresh, &"rig_main")
	var b2 := TDBuilder.new()
	b2.resources = 500.0
	b2.min_spacing = 3.0
	b2.require_lane = true
	fresh.add_child(b2)
	await get_tree().process_frame
	b2.add_entry(&"turret", "Turret", 50.0,
		func() -> TDDamageable:
			var x := TDTurret.new()
			x.radius = 1.8
			return x,
		func() -> Node3D:
			var x := TDTurret.new()
			x.radius = 1.8
			return x)

	var spot := Vector3(0.0, 0.0, -10.0)
	_ok("preview reports the spot as placeable", b2.update_preview(spot))
	await get_tree().process_frame
	_ok("the preview did NOT register as a blocker", fresh.blockers().is_empty(),
		"%d blockers" % fresh.blockers().size())
	_ok("so the spot is still free after previewing it", b2.can_place_at(spot),
		"rejected as %s" % b2.rejection_at(spot))
	_ok("the preview is flagged", (b2.preview_node() as TDDamageable).is_preview())
	_ok("placing on a previewed spot works", b2.place(spot) != null)
	await get_tree().process_frame
	_ok("only the real one registered", fresh.blockers().size() == 1,
		"%d blockers" % fresh.blockers().size())
	fresh.queue_free()

	# Per-entry lane rules: a barricade off the route blocks nothing, but a tower may sit
	# anywhere it can see from.
	var b3 := TDBuilder.new()
	b3.resources = 500.0
	b3.min_spacing = 0.0
	b3.require_lane = true          # the default, which per-entry values override
	f.add_child(b3)
	await get_tree().process_frame
	b3.add_entry(&"wall", "Wall", 10.0, func() -> TDDamageable: return TDBlocker.new(),
		Callable(), 1, true)
	b3.add_entry(&"tower", "Tower", 10.0, func() -> TDDamageable: return TDTurret.new(),
		Callable(), 0, false)
	var far := Vector3(30.0, 0.0, 30.0)
	b3.select(0)
	_ok("a lane-locked entry is refused off the route",
		b3.rejection_at(far) == &"off_lane")
	b3.select(1)
	_ok("an anywhere entry is allowed off the route", b3.can_place_at(far),
		"rejected as %s" % b3.rejection_at(far))

	# Two-step placement: drop, aim, confirm.
	b3.select(0)
	var on_route := Vector3(0.0, 0.0, -12.0)
	var started := [Vector3.ZERO]
	b3.aiming_started.connect(func(at: Vector3) -> void: started[0] = at)
	_ok("a rotatable entry does not build on the first click", b3.place(on_route) == null)
	_ok("it goes into aiming instead", b3.is_aiming() and started[0] == on_route)
	var money := b3.resources
	b3.aim_pending(Vector3(1.0, 0.0, 0.0))
	_ok("aiming turns it", is_equal_approx(b3.pending_yaw(), PI * 0.5),
		"%.3f" % b3.pending_yaw())
	_ok("nothing is charged until it is confirmed", is_equal_approx(b3.resources, money))

	var wall := b3.confirm()
	await get_tree().process_frame
	_ok("confirm builds it", wall != null and not b3.is_aiming())
	_ok("and it kept the facing chosen", is_equal_approx(wall.rotation.y, PI * 0.5),
		"%.3f" % wall.rotation.y)
	_ok("now it charges", is_equal_approx(b3.resources, money - 10.0))

	# Cancelling costs nothing and leaves nothing behind.
	var before_cancel := b3.resources
	var count_before := f.blockers().size()
	b3.place(Vector3(0.0, 0.0, -6.0))
	_ok("aiming again", b3.is_aiming())
	b3.cancel()
	await get_tree().process_frame
	_ok("cancel refunds nothing because nothing was spent",
		is_equal_approx(b3.resources, before_cancel))
	_ok("and builds nothing", f.blockers().size() == count_before,
		"%d -> %d" % [count_before, f.blockers().size()])

	# A non-rotatable entry still builds on one click.
	b3.select(1)
	_ok("a plain entry builds immediately", b3.place(far) != null and not b3.is_aiming())

	# Something destroyed by a wave was never scrapped, so it must not be refundable.
	var wild := TDBlocker.new()
	f.add_child(wild)
	await get_tree().process_frame
	_ok("an item the builder never placed refunds nothing",
		is_equal_approx(b.refund(wild), 0.0))
	f.queue_free()


# ------------------------------------------------------------------- threat & the comeback

## TDThreat and the economy that pays for a fallback line.
##
## Blocking here is binary — a wall holds completely until it holds not at all — so the whole
## second act of a round rests on two things: knowing a wall is going BEFORE it goes, and
## having the money to rebuild once it has. These are the checks for both.
func _test_threat_and_salvage() -> void:
	var f := _field()
	_objective(f, &"rig_main", 300.0)
	var t := _threat(f)
	await get_tree().process_frame

	_ok("threat registered with the field", f.threat == t)
	_ok("an unguarded lane is open along its whole length",
		t.open_from(0) == TDThreat.FULLY_OPEN and t.is_edge_open_at(0, 0.0))

	var b := TDBlocker.new()
	b.radius = 1.8
	b.max_health = 100.0
	f.add_child(b)
	b.place_at(Vector3(0.0, 0.0, -10.0), f.graph)
	await get_tree().process_frame

	_ok("a guarded lane opens only past the blocker",
		is_equal_approx(t.open_from(0), 10.0 - 0.9), "%.2f" % t.open_from(0))
	_ok("short of it is not through", not t.is_edge_open_at(0, 5.0))
	# Strictly past, not level with: an agent stopped at a barricade hitting it has not
	# broken through, and a blocker at the very start of an edge reports a stop distance of 0.
	_ok("level with it is not through", not t.is_edge_open_at(0, t.open_from(0)))
	_ok("past it is through", t.is_edge_open_at(0, 12.0))

	var deeper := TDBlocker.new()
	deeper.radius = 1.8
	f.add_child(deeper)
	deeper.place_at(Vector3(0.0, 0.0, -4.0), f.graph)
	await get_tree().process_frame
	_ok("the DEEPEST blocker sets the open point, not the nearest",
		is_equal_approx(t.open_from(0), 16.0 - 0.9), "%.2f" % t.open_from(0))

	var levels: Array = []
	t.blocker_warning.connect(func(bl: TDBlocker, lv: int) -> void: levels.append([bl, lv]))
	_ok("a full wall with nothing on it is not warning",
		t.warn_level(b) == TDThreat.Warn.NONE)
	b.take_damage(65.0)                                  # 35% left
	await get_tree().process_frame
	_ok("under the soft fraction it warns PRESSURE",
		t.warn_level(b) == TDThreat.Warn.PRESSURE, "%.2f" % b.health_fraction())
	b.take_damage(25.0)                                  # 10% left
	await get_tree().process_frame
	_ok("under the hard fraction it warns FAILING",
		t.warn_level(b) == TDThreat.Warn.FAILING)
	_ok("the warning fires on change, not per frame", levels.size() == 2,
		"%d emissions" % levels.size())
	f.queue_free()

	# ── The other warning channel ────────────────────────────────────────────────────────
	# A wall at FULL health that is already doomed. A health threshold cannot see this, and it
	# is the whole reason the player gets enough warning to cross the map.
	var f2 := _field()
	_objective(f2, &"rig_main", 300.0)
	var t2 := _threat(f2)
	var wall := TDBlocker.new()
	wall.radius = 1.8
	wall.max_health = 1000.0
	wall.invulnerable = true          # pinned at full health while it is pounded
	f2.add_child(wall)
	wall.place_at(Vector3(0.0, 0.0, -10.0), f2.graph)

	var body := _body(f2, f2.graph.node_position(0))
	var agent := LaneAgent.new()
	agent.speed = 8.0
	agent.attack_damage = 25.0
	agent.attack_interval = 0.05
	body.add_child(agent)
	await get_tree().process_frame
	agent.launch(f2, 0, _rng)
	var waited := 0
	while agent.state != LaneAgent.State.BLOCKED and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("agent reached the wall", agent.state == LaneAgent.State.BLOCKED)
	_ok("pressure counts only who is actually swinging at it", t2.attackers_on(wall) == 1)
	_ok("pressure is damage per second, not per swing",
		is_equal_approx(t2.pressure_on(wall), 500.0), "%.1f" % t2.pressure_on(wall))
	_ok("time to failure is projected from that rate",
		is_equal_approx(t2.seconds_to_fail(wall), 2.0), "%.2f" % t2.seconds_to_fail(wall))
	_ok("so a FULL-health wall under it still warns FAILING",
		t2.warn_level(wall) == TDThreat.Warn.FAILING
		and is_equal_approx(wall.health_fraction(), 1.0))
	_ok("and nothing is through while it stands",
		not t2.is_breached() and t2.leaked_count() == 0)

	var breaches: Array = []
	t2.breached.connect(func(bl: TDBlocker, opened: PackedInt32Array) -> void:
		breaches.append([bl, opened]))
	wall.invulnerable = false
	wall.take_damage(9999.0)
	await get_tree().process_frame
	_ok("killing the wall opens the lane", t2.open_from(0) == TDThreat.FULLY_OPEN)
	_ok("and reports the breach with what caused it",
		breaches.size() == 1 and breaches[0][0] == wall, "%d breaches" % breaches.size())

	waited = 0
	while not t2.is_breached() and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("the agent through the gap is a breach",
		t2.is_breached() and t2.leaked_count() == 1)
	f2.queue_free()

	# ── The comeback economy ─────────────────────────────────────────────────────────────
	var f3 := _field()
	_objective(f3, &"rig_main", 300.0)
	_threat(f3)
	var bd := TDBuilder.new()
	bd.resources = 100.0
	bd.refund_fraction = 0.5
	bd.salvage_fraction = 0.25
	bd.breach_bounty = 60.0
	bd.require_lane = true
	bd.min_spacing = 2.0
	f3.add_child(bd)
	await get_tree().process_frame
	bd.add_entry(&"wall", "Wall", 40.0, func() -> TDDamageable:
		var x := TDBlocker.new()
		x.radius = 1.8
		x.max_health = 50.0
		return x)

	var built := bd.place(Vector3(0.0, 0.0, -10.0))
	await get_tree().process_frame
	_ok("built and charged", built != null and is_equal_approx(bd.resources, 60.0),
		"%.0f" % bd.resources)

	var paid: Array = []
	bd.salvaged.connect(func(id: StringName, amt: float) -> void: paid.append([id, amt]))
	var bounty: Array[float] = []
	bd.bounty_granted.connect(func(amt: float) -> void: bounty.append(amt))

	built.take_damage(9999.0)
	await get_tree().process_frame
	_ok("the wave breaking it pays salvage", paid.size() == 1
		and is_equal_approx(float(paid[0][1]), 10.0), str(paid))
	_ok("and the lane it opened pays the bounty once",
		bounty.size() == 1 and is_equal_approx(bounty[0], 60.0), str(bounty))
	_ok("both landed in the purse", is_equal_approx(bd.resources, 130.0),
		"%.0f" % bd.resources)

	# The double-pay guard. A wreck is still a node carrying a `td_cost`, so without it the
	# player could collect salvage and then walk over and scrap the rubble for a second cheque.
	var rejects: Array[StringName] = []
	bd.rejected.connect(func(r: StringName) -> void: rejects.append(r))
	_ok("a wreck cannot be scrapped for a second payout",
		is_equal_approx(bd.refund(built), 0.0) and is_equal_approx(bd.resources, 130.0),
		"%.0f" % bd.resources)
	_ok("and it says why rather than silently paying nothing",
		rejects.size() == 1 and rejects[0] == &"wreck", str(rejects))
	_ok("a wreck is not what the crosshair finds",
		bd.item_at(Vector3(0.0, 0.0, -10.0), 2.0) == null)
	f3.queue_free()

	# ── Scuttle ──────────────────────────────────────────────────────────────────────────
	# Full value, but only once something is through. Ungated it is simply a better refund,
	# and nobody would ever use the worse one.
	var f4 := _field()
	_objective(f4, &"rig_main", 300.0)
	var t4 := _threat(f4)
	var bd4 := TDBuilder.new()
	bd4.resources = 200.0
	bd4.scuttle_fraction = 1.0
	bd4.breach_bounty = 0.0
	bd4.require_lane = true
	bd4.min_spacing = 0.0
	f4.add_child(bd4)
	await get_tree().process_frame
	bd4.add_entry(&"wall", "Wall", 40.0, func() -> TDDamageable:
		var x := TDBlocker.new()
		x.radius = 1.8
		return x)

	var keep := bd4.place(Vector3(0.0, 0.0, -6.0))
	await get_tree().process_frame
	_ok("nothing is through, so scuttling is refused",
		not bd4.can_scuttle() and is_equal_approx(bd4.scuttle(keep), 0.0))
	_ok("the tower survives a refused scuttle", is_instance_valid(keep)
		and not keep.is_queued_for_deletion())

	# A body already standing past the wall — the shape of an actual breakthrough.
	var leaker := _body(f4, Vector3(0.0, 0.0, -3.0))
	var la := LaneAgent.new()
	la.speed = 0.001               # it only has to BE past the wall, not get anywhere
	leaker.add_child(la)
	await get_tree().process_frame
	la.launch_nearest(f4, _rng)
	var w4 := 0
	while not t4.is_breached() and w4 < FRAME_BUDGET:
		await get_tree().process_frame
		w4 += 1
	_ok("a body past the wall is a breach", t4.is_breached(),
		"open past %.2f" % t4.open_from(0))
	var got := bd4.scuttle(keep)
	await get_tree().process_frame
	_ok("now scuttling pays full price", is_equal_approx(got, 40.0), "%.0f" % got)
	_ok("and the whole cost came back", is_equal_approx(bd4.resources, 200.0),
		"%.0f" % bd4.resources)
	_ok("and the tower is gone",
		not is_instance_valid(keep) or keep.is_queued_for_deletion())
	f4.queue_free()

	# ── A lane to nothing is never open ──────────────────────────────────────────────────
	# There is no breach to exploit once the thing at the end of the lane is already wreckage,
	# and a bounty paid for opening a route to a corpse would be free money.
	var f5 := _field()
	var lone := _objective(f5, &"rig_main", 50.0)
	var t5 := _threat(f5)
	await get_tree().process_frame
	_ok("open while the objective lives", t5.open_from(0) == TDThreat.FULLY_OPEN)
	lone.take_damage(9999.0)
	await get_tree().process_frame
	_ok("closed once it is gone", t5.open_from(0) == TDThreat.CLOSED)
	f5.queue_free()


# ---------------------------------------------------------------------------- the bubble

## The bought build phase. The check that matters most is that TOWERS freeze too: a bubble
## that stopped only the wave would be a stretch of free tower DPS, and players would fire it
## while WINNING rather than when they are in trouble.
func _test_stasis() -> void:
	var f := _field()
	var rig := _objective(f, &"rig_main", 1000.0)
	await get_tree().process_frame

	var pylon := TDStasis.new()
	pylon.radius = 0.0                  # 0 = the whole field
	pylon.duration = 999.0
	pylon.time_scale = 0.0
	pylon.cost_fractions = PackedFloat32Array([0.10, 0.20])
	pylon.max_uses_per_round = 1
	f.add_child(pylon)
	await get_tree().process_frame

	_ok("the pylon charges the objective it guards", pylon.paying_objective() == rig)
	_ok("the price is a fraction of that objective's MAXIMUM",
		is_equal_approx(pylon.next_cost(), 100.0), "%.0f" % pylon.next_cost())

	var body := _body(f, f.graph.node_position(0))
	var agent := LaneAgent.new()
	agent.speed = 4.0
	body.add_child(agent)
	await get_tree().process_frame
	agent.launch(f, 0, _rng)

	var tur := TDTurret.new()
	tur.blocks = false                  # fire support, so it does not wall the lane
	tur.fire_range = 100.0
	tur.fire_interval = 0.01
	tur.fire_damage = 1.0
	f.add_child(tur)
	tur.global_position = Vector3(3.0, 0.0, -18.0)
	var shots := [0]
	tur.fired.connect(func(_b: Node3D, _a: float) -> void: shots[0] += 1)

	await _frames(20)
	_ok("the turret fires while time runs", shots[0] > 0, "%d shots" % shots[0])
	var before := body.global_position
	await _frames(10)
	_ok("and the wave advances", body.global_position != before)

	var paid := pylon.trigger()
	_ok("triggering costs objective health", is_equal_approx(paid, 100.0), "%.0f" % paid)
	_ok("and the rig actually took it", is_equal_approx(rig.health(), 900.0),
		"%.0f" % rig.health())
	_ok("the field reports a live bubble", f.stasis_active())

	var frozen_at := body.global_position
	var shots_at: int = shots[0]
	await _frames(30)
	_ok("a frozen wave does not advance", body.global_position == frozen_at,
		str(body.global_position - frozen_at))
	# The one that keeps it a BUILDING tool instead of free damage.
	_ok("and frozen TOWERS do not fire", shots[0] == shots_at,
		"%d -> %d" % [shots_at, shots[0]])

	_ok("it cannot be re-triggered while running", pylon.refusal() == &"active")
	pylon.cancel()
	_ok("nor twice in one round once it ends", pylon.refusal() == &"round_used")
	pylon.reset_round()
	_ok("a new round restores the allowance", pylon.can_trigger())
	# Escalation is per NIGHT, not per round — that is what makes turtling at the rig bleed
	# the player out without needing a rule that says "you may not turtle".
	_ok("but the price has gone up", is_equal_approx(pylon.next_cost(), 200.0),
		"%.0f" % pylon.next_cost())

	rig.take_damage(rig.health() - 150.0)
	_ok("a price that would kill the rig is refused, so the button can never lose the level",
		pylon.refusal() == &"health", "cost %.0f vs %.0f left"
		% [pylon.next_cost(), rig.health()])

	# Two bubbles over one spot take the STRONGEST slow, never the product — they are places,
	# not stacking effects. Same rule as SwarmCore's spatial time fields.
	var slow_a := _free_bubble(f, 0.5)
	var slow_b := _free_bubble(f, 0.25)
	await get_tree().process_frame
	slow_a.trigger()
	slow_b.trigger()
	_ok("overlapping bubbles take the strongest slow, not the product",
		is_equal_approx(f.stasis_scale_at(body), 0.25),
		"%.3f" % f.stasis_scale_at(body))

	# The player-carried version of the same node: a slow that HELPS the towers rather than
	# pausing them.
	slow_a.cancel()
	slow_b.affects_towers = false
	_ok("a tower-sparing bubble leaves a tower alone",
		is_equal_approx(f.stasis_scale_at(tur), 1.0))
	_ok("while still slowing the wave", is_equal_approx(f.stasis_scale_at(body), 0.25))

	slow_b.radius = 5.0                 # centred on the rig at the origin
	_ok("a bubble with a radius does not reach across the level",
		is_equal_approx(f.stasis_scale_at(body), 1.0),
		"%.1f m away" % body.global_position.length())
	f.queue_free()


## A bubble that costs nothing and has no per-round limit — the fixture for testing how
## bubbles COMBINE, with the economy taken out of the way.
func _free_bubble(f: TDField, scale: float) -> TDStasis:
	var s := TDStasis.new()
	s.radius = 0.0
	s.duration = 999.0
	s.time_scale = scale
	s.cost_fractions = PackedFloat32Array([0.0])
	s.max_uses_per_round = 0
	f.add_child(s)
	return s


# -------------------------------------------------------------------- retreat & spin-up

## Free relocation, priced in seconds rather than scrap. Moving costs nothing because a
## player mid-breakthrough is broke — that is the whole reason the verb exists — so the price
## is the window where the thing is inert, and the wave has to be able to see that window.
func _test_relocate_and_deploy() -> void:
	var f := _field()
	_objective(f, &"rig_main", 300.0)
	var t := _threat(f)
	var bd := TDBuilder.new()
	bd.resources = 100.0
	bd.require_lane = true
	bd.min_spacing = 1.0
	bd.min_agent_gap = 2.0
	bd.move_deploy_time = 0.25
	f.add_child(bd)
	await get_tree().process_frame
	bd.add_entry(&"wall", "Wall", 40.0, func() -> TDDamageable:
		var x := TDBlocker.new()
		x.radius = 1.8
		return x)

	var w := bd.place(Vector3(0.0, 0.0, -14.0)) as TDBlocker
	await get_tree().process_frame
	_ok("a fresh build is live immediately", w.is_active() and not w.is_deploying())
	_ok("and guards its lane", is_equal_approx(t.open_from(0), 6.0 - 0.9),
		"%.2f" % t.open_from(0))

	var purse := bd.resources
	_ok("moving it off the lanes is refused",
		bd.relocation_rejection(w, Vector3(40.0, 0.0, 40.0)) == &"off_lane")
	_ok("further down the same lane is allowed",
		bd.can_relocate_to(w, Vector3(0.0, 0.0, -6.0)))
	# It must not count as blocking its own new position, or nothing could ever be nudged.
	_ok("and it does not block its own new spot",
		bd.can_relocate_to(w, w.global_position + Vector3(0.2, 0.0, 0.0)))

	_ok("relocating works", bd.relocate(w, Vector3(0.0, 0.0, -6.0)))
	_ok("and costs no scrap", is_equal_approx(bd.resources, purse), "%.0f" % bd.resources)
	_ok("it is inert while it spins up", w.is_deploying() and not w.is_active())
	await get_tree().process_frame
	_ok("so the lane reads as OPEN during the spin-up — that IS the price",
		t.open_from(0) == TDThreat.FULLY_OPEN, "%.2f" % t.open_from(0))

	var waited := 0
	while w.is_deploying() and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	await get_tree().process_frame
	_ok("then it holds the lane again", w.is_active()
		and is_equal_approx(t.open_from(0), 14.0 - 0.9), "%.2f" % t.open_from(0))

	# The spin-up is on REAL time. Otherwise buying a build phase would also buy a free
	# instant evacuation of the whole front line, and the choice the bubble is meant to pose —
	# relocate two, or build three fresh — would have only one answer.
	var pylon := _free_bubble(f, 0.0)
	await get_tree().process_frame
	pylon.trigger()
	bd.relocate(w, Vector3(0.0, 0.0, -10.0))
	_ok("still inert inside a stasis bubble", w.is_deploying())
	waited = 0
	while w.is_deploying() and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("and the spin-up still finishes — stasis does not skip it", w.is_active())
	pylon.cancel()

	# Building into a frozen crowd: the turret would come back to a ring of enemies already
	# inside its footprint and die on the frame time resumed.
	var intruder := _body(f, Vector3(0.0, 0.0, -18.0))
	var ia := LaneAgent.new()
	ia.speed = 0.0
	intruder.add_child(ia)
	await get_tree().process_frame
	ia.launch_nearest(f, _rng)
	await get_tree().process_frame
	_ok("a spot with a body standing in it is refused",
		bd.rejection_at(Vector3(0.0, 0.0, -18.4)) == &"occupied",
		str(bd.rejection_at(Vector3(0.0, 0.0, -18.4))))
	_ok("and a clear spot is not",
		bd.rejection_at(Vector3(0.0, 0.0, -13.0)).is_empty(),
		str(bd.rejection_at(Vector3(0.0, 0.0, -13.0))))
	f.queue_free()


# ------------------------------------------------------------------------------- repair

## Tokens are repair CAPACITY, not currency: a pass spends none of them. Partial coverage is
## the design — enough tokens to fix everything would delete the decision.
func _test_repair_tokens() -> void:
	var f := _field()
	_objective(f, &"rig_main", 400.0)
	var bd := TDBuilder.new()
	bd.resources = 500.0
	bd.require_lane = false
	bd.min_spacing = 0.0
	bd.min_agent_gap = 0.0
	f.add_child(bd)
	await get_tree().process_frame
	bd.add_entry(&"wall", "Wall", 10.0, func() -> TDDamageable:
		var x := TDBlocker.new()
		x.radius = 1.0
		x.max_health = 100.0
		return x)

	var a := bd.place(Vector3(0.0, 0.0, -2.0)) as TDBlocker
	var b := bd.place(Vector3(0.0, 0.0, -4.0)) as TDBlocker
	var c := bd.place(Vector3(0.0, 0.0, -6.0)) as TDBlocker
	await get_tree().process_frame

	var rep := TDRepair.new()
	rep.tokens = 2
	rep.max_tokens = 3
	rep.restore_fraction = 0.5
	rep.token_price = 100.0
	rep.scrap_per_health = 1.0
	f.add_child(rep)
	await get_tree().process_frame

	a.take_damage(80.0)                 # 20% — worst
	b.take_damage(50.0)                 # 50%
	c.take_damage(20.0)                 # 80%

	var q := rep.queue()
	_ok("the queue is worst-first and predictable",
		q.size() == 3 and q[0] == a and q[1] == b and q[2] == c)
	_ok("tokens cover only what they cover",
		rep.covered().size() == 2 and rep.skipped().size() == 1 and rep.skipped()[0] == c)
	# The player is allowed to know something the triage does not.
	rep.pin(c)
	_ok("pinning overrides the triage", rep.queue()[0] == c)
	rep.unpin(c)

	var done := rep.run_pass()
	_ok("the pass repairs up to the token count", done == 2, "%d repaired" % done)
	_ok("worst first got them",
		is_equal_approx(a.health(), 70.0) and is_equal_approx(b.health(), 100.0),
		"a=%.0f b=%.0f" % [a.health(), b.health()])
	_ok("and the one it could not reach carries its damage into the next round",
		is_equal_approx(c.health(), 80.0), "%.0f" % c.health())
	_ok("tokens are capacity, not currency — the pass spends none", rep.tokens == 2)

	var after_builds := bd.resources          # 500 - 3 x 10
	_ok("a token can be bought", rep.buy_token(bd) and rep.tokens == 3
		and is_equal_approx(bd.resources, after_builds - 100.0), "%.0f" % bd.resources)
	_ok("and the cap holds, so repair is never solved outright",
		not rep.buy_token(bd) and rep.tokens == 3)

	# Scrap is the overflow valve for whatever the tokens did not cover.
	var before := bd.resources
	var got := rep.repair_paid(c, bd)
	_ok("paying repairs it to full", is_equal_approx(got, 20.0)
		and is_equal_approx(c.health(), 100.0), "%.0f restored" % got)
	_ok("and charges for exactly what was restored",
		is_equal_approx(bd.resources, before - 20.0), "%.0f" % bd.resources)
	_ok("an undamaged item refuses instead of charging",
		is_equal_approx(rep.repair_paid(c, bd), 0.0)
		and is_equal_approx(bd.resources, before - 20.0))

	# A delegated pool owns its own healing rules, so offering it a token would burn one on
	# nothing — it never enters the queue at all.
	var delegated := TDBlocker.new()
	delegated.radius = 1.0
	var pool := _FakePool.new()
	pool.name = "HealthPool"
	delegated.add_child(pool)
	f.add_child(delegated)
	await get_tree().process_frame
	delegated.take_damage(100.0)
	_ok("a delegate never eats a token",
		delegated.has_delegate() and not rep.queue().has(delegated))
	_ok("and paying for one is refused",
		is_equal_approx(rep.repair_paid(delegated, bd), 0.0))
	f.queue_free()


# ------------------------------------------------------------- authoring for a fallback

## The two level mistakes `LaneGraph.validate()` cannot see, because they are not topology
## errors: the graph is perfectly well formed and the fight still does not work.
func _test_defense_validation() -> void:
	# Two long approaches converging: plenty of walking time, plenty of frontage to rebuild on.
	var good := LaneGraph.new()
	var da := good.add_node(Vector3(-10.0, 0.0, -40.0), LaneGraph.NODE_DOOR, "door_a")
	var db := good.add_node(Vector3(10.0, 0.0, -40.0), LaneGraph.NODE_DOOR, "door_b")
	var rg := good.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	good.add_edge(da, rg)
	good.add_edge(db, rg)
	var v := LaneAuthor.validate_defense(good, 2.6, 8.0, 6.0, 8.0)
	_ok("a level with room for a second act passes", bool(v["ok"]), str(v))

	# A doorway five metres from the rig. Nothing about the graph is wrong; there is simply
	# nowhere to fall back TO, and no feature can fix that after the fact.
	var tight := LaneGraph.new()
	var d2 := tight.add_node(Vector3(0.0, 0.0, -5.0), LaneGraph.NODE_DOOR, "door_a")
	var r2 := tight.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	tight.add_edge(d2, r2)
	var v2 := LaneAuthor.validate_defense(tight, 2.6, 8.0, 6.0, 0.0)
	var legs: Array = v2["short_legs"]
	_ok("a five-metre approach is caught", not bool(v2["ok"]) and legs.size() == 1,
		str(legs))
	_ok("and the graph itself is still perfectly valid", bool(tight.validate()["ok"]))
	_ok("the report names the objective and the seconds it gives",
		legs[0]["objective"] == &"rig_main" and float(legs[0]["seconds"]) < 8.0,
		"%.2f s" % float(legs[0]["seconds"]))

	# A long approach, but only one lane reaching the rig — a fallback line has nowhere to
	# stand, so the stasis window gets spent hunting for a legal spot.
	var lonely := LaneGraph.new()
	var d3 := lonely.add_node(Vector3(0.0, 0.0, -40.0), LaneGraph.NODE_DOOR, "door_a")
	var r3 := lonely.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	lonely.add_edge(d3, r3)
	var v3 := LaneAuthor.validate_defense(lonely, 2.6, 8.0, 6.0, 8.0)
	_ok("a thin footprint at the rig is caught separately from a short approach",
		not bool(v3["ok"]) and (v3["thin_footprints"] as Array).size() == 1
		and (v3["short_legs"] as Array).is_empty(), str(v3))


# ---------------------------------------------------------------- overlapping routes

## A bridge crossing over a road. In plan view the two lanes are the same line; in fact they
## share nothing, and every flat-world shortcut in the module treated them as one place.
##
## Every check here fails against an infinite vertical column, which is what the code did
## before: coverage, targeting, spacing and arrival were all XZ-only.
func _test_overlapping_routes() -> void:
	# Road at ground level and a bridge six metres up, crossing at right angles over the origin.
	var g := LaneGraph.new()
	var rd_a := g.add_node(Vector3(-20.0, 0.0, 0.0), LaneGraph.NODE_DOOR, "door_road")
	var rd_b := g.add_node(Vector3(20.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_road")
	var br_a := g.add_node(Vector3(0.0, 6.0, -20.0), LaneGraph.NODE_DOOR, "door_bridge")
	var br_b := g.add_node(Vector3(0.0, 6.0, 20.0), LaneGraph.NODE_OBJECTIVE, "rig_bridge")
	g.add_edge(rd_a, rd_b)          # edge 0, along X at y=0
	g.add_edge(br_a, br_b)          # edge 1, along Z at y=6
	var f := _field(g)
	_objective(f, &"rig_road", 500.0)
	_objective(f, &"rig_bridge", 500.0)
	await get_tree().process_frame

	# A barricade in the ROAD, directly under where the bridge crosses.
	var wall := TDBlocker.new()
	wall.radius = 3.0
	wall.height = 2.5
	f.add_child(wall)
	wall.place_at(Vector3(0.0, 0.0, 0.0), g)
	await get_tree().process_frame
	_ok("a barricade in the road covers the road", wall.covers_edge(0))
	# The headline bug: in plan view the bridge passes straight through it.
	_ok("and does NOT wall off the bridge six metres above it", not wall.covers_edge(1),
		str(wall.covered_edges()))
	_ok("so the field does not report it blocking the bridge",
		f.blocker_ahead(1, 0.0, 40.0) == null)
	_ok("while it still blocks the road", f.blocker_ahead(0, 0.0, 40.0) == wall)

	# Raise the barricade onto the bridge and the answer swaps, with nothing else changed.
	wall.place_at(Vector3(0.0, 6.0, 0.0), g)
	_ok("moved onto the bridge it blocks the bridge instead",
		wall.covers_edge(1) and not wall.covers_edge(0), str(wall.covered_edges()))
	wall.place_at(Vector3(0.0, 0.0, 0.0), g)

	# A tower in the road must not shoot the wave crossing above it, through the bridge.
	var tur := TDTurret.new()
	tur.blocks = false
	tur.fire_range = 20.0
	tur.fire_height = 3.0
	f.add_child(tur)
	tur.global_position = Vector3(0.0, 0.0, 0.0)
	await get_tree().process_frame

	var on_road := _body(f, Vector3(4.0, 0.0, 0.0))
	var ra := LaneAgent.new()
	ra.speed = 0.0
	on_road.add_child(ra)
	var on_bridge := _body(f, Vector3(0.0, 6.0, 3.0))
	var ba := LaneAgent.new()
	ba.speed = 0.0
	ba.follow_lane_height = false        # parked where the test put it
	ba.ground_height = 6.0
	on_bridge.add_child(ba)
	await get_tree().process_frame

	_ok("both bodies are inside the tower's RANGE",
		on_road.global_position.distance_to(tur.global_position) < tur.fire_range
		and on_bridge.global_position.distance_to(tur.global_position) < tur.fire_range)
	var target := f.nearest_agent(tur.global_position, tur.fire_range, tur.fire_height)
	_ok("but the tower only sees the one on its own level", target == ra,
		"picked %s" % ("road" if target == ra else ("bridge" if target == ba else "nothing")))
	_ok("and an unlimited band still sees both",
		f.agents_near(tur.global_position, tur.fire_range, -1.0).size() == 2)
	_ok("while the banded query sees one",
		f.agents_near(tur.global_position, tur.fire_range, 3.0).size() == 1)

	# Spacing: a tower on the bridge is not "too close" to one in the road beneath it.
	var bd := TDBuilder.new()
	bd.resources = 1000.0
	bd.min_spacing = 4.0
	bd.min_agent_gap = 0.0
	bd.height_tolerance = 2.5
	bd.require_lane = false
	f.add_child(bd)
	await get_tree().process_frame
	bd.add_entry(&"tower", "Tower", 10.0, func() -> TDDamageable:
		var x := TDTurret.new()
		x.radius = 0.0
		return x)
	_ok("a spot right beside the road barricade is refused",
		bd.rejection_at(Vector3(1.0, 0.0, 0.0)) == &"too_close")
	_ok("but the same spot on the bridge above it is free",
		bd.can_place_at(Vector3(1.0, 6.0, 0.0)),
		str(bd.rejection_at(Vector3(1.0, 6.0, 0.0))))
	f.queue_free()

	# A ramp. The lane IS the walkable surface, so a body on it rises with it rather than
	# sliding along a flat line underneath.
	var slope := LaneGraph.new()
	var lo := slope.add_node(Vector3(0.0, 0.0, -24.0), LaneGraph.NODE_DOOR, "door_a")
	var hi := slope.add_node(Vector3(0.0, 8.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	var ramp := slope.add_edge(lo, hi)
	slope.set_edge_marker_list(ramp, PackedVector3Array([Vector3(0.0, 4.0, -12.0)]))
	var f2 := _field(slope)
	var top := _objective(f2, &"rig_main", 400.0)
	var climber := _body(f2, slope.node_position(lo))
	var ca := LaneAgent.new()
	ca.speed = 8.0
	ca.attack_damage = 5.0
	ca.attack_interval = 0.05
	climber.add_child(ca)
	await get_tree().process_frame
	ca.launch(f2, lo, _rng)
	_ok("the walker starts at the bottom", climber.global_position.y < 1.0,
		"y=%.2f" % climber.global_position.y)

	var waited := 0
	var peak := 0.0
	while waited < FRAME_BUDGET and ca.state != LaneAgent.State.ATTACKING:
		await get_tree().process_frame
		waited += 1
		peak = maxf(peak, climber.global_position.y)
	_ok("it climbed the ramp instead of sliding along under it", peak > 6.0,
		"reached y=%.2f" % peak)
	_ok("and arrived at the objective on top",
		ca.state == LaneAgent.State.ATTACKING and ca.target_objective == top)
	f2.queue_free()


# ------------------------------------------------------------------------ authoring flow

## One press of [K] draws one lane.
##
## Reaching an objective closes the lane AND the session, so the resting state of the game is
## "not authoring" — which matters because every click in author mode places geometry, and a
## stray one after finishing a route would otherwise drop a doorway wherever the crosshair
## happened to be pointing.
func _test_author_flow() -> void:
	var a := LaneAuthor.new()
	var g := LaneGraph.new()
	# One objective already on the level, which is what a second and third lane end on.
	var rig := g.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	add_child(a)
	a.graph = g

	var finishes: Array = []
	a.path_finished.connect(func(e: int, node: int, ended: bool) -> void:
		finishes.append([e, node, ended]))

	a.set_active(true)
	_ok("arming the tool opens no chain yet", a.active and g.edge_count() == 0)

	a.place_at(Vector3(0.0, 0.0, -30.0))
	_ok("the first click drops a DOORWAY",
		g.node_count() == 2 and g.node_kind(1) == LaneGraph.NODE_DOOR, str(g.node_count()))
	a.place_at(Vector3(1.0, 0.0, -20.0))
	a.place_at(Vector3(-1.0, 0.0, -10.0))
	_ok("and the clicks after it are markers, not nodes", g.node_count() == 2)
	_ok("nothing is committed while the chain is open", g.edge_count() == 0)

	# The whole point of the change: clicking the objective ends the lane and the session.
	a.place_at(g.node_position(rig))
	_ok("clicking an OBJECTIVE commits the lane", g.edge_count() == 1)
	_ok("with its markers kept as the curve's interior",
		g.edge_markers(0).size() == 2, str(g.edge_markers(0).size()))
	_ok("and it ends AT that objective",
		g.edge_to(0) == rig and g.edge_from(0) == 1)
	_ok("author mode switches itself off", not a.active)
	_ok("and says so", finishes.size() == 1 and bool(finishes[0][2]), str(finishes))

	# Off means off: a stray click now must not drop a doorway in the middle of the level.
	var before := g.node_count()
	a.place_at(Vector3(20.0, 0.0, 20.0))
	_ok("a click after finishing places nothing while the tool is off",
		g.node_count() == before, "%d -> %d" % [before, g.node_count()])

	# A NEW objective — how the very first lane on an empty level ends — does the same.
	a.set_active(true)
	a.place_at(Vector3(30.0, 0.0, -30.0))
	a.place_at(Vector3(30.0, 0.0, -15.0))
	a._finish(LaneGraph.NODE_OBJECTIVE)
	_ok("[F] makes a new objective and also ends the session",
		g.edge_count() == 2 and not a.active
		and g.node_kind(g.edge_to(1)) == LaneGraph.NODE_OBJECTIVE)

	# A NEW junction is the one ending that is not a full stop: it exists to carry on from, so
	# the pen stays down and the chain re-opens from it.
	a.set_active(true)
	a.place_at(Vector3(-30.0, 0.0, -30.0))
	a.place_at(Vector3(-30.0, 0.0, -15.0))
	a._junction()
	_ok("[J] ends the lane but KEEPS drawing", g.edge_count() == 3 and a.active)
	_ok("and re-opens the chain FROM the junction it just made",
		g.node_kind(g.edge_to(2)) == LaneGraph.NODE_JUNCTION)
	_ok("reporting that it did not end the session",
		finishes.size() == 3 and not bool(finishes[2][2]), str(finishes[2]))
	# Carrying straight on: the next clicks continue the route past the branch point.
	a.place_at(Vector3(-15.0, 0.0, -8.0))
	a.place_at(g.node_position(rig))
	_ok("so the route continues past it in one act of drawing",
		g.edge_count() == 4 and g.edge_from(3) == g.edge_to(2) and not a.active)

	# Arriving at a node that ALREADY EXISTS is a finished lane whatever kind it is.
	var junc := g.edge_to(2)
	a.set_active(true)
	a.place_at(Vector3(-40.0, 0.0, -40.0))
	a.place_at(Vector3(-38.0, 0.0, -30.0))
	a.place_at(g.node_position(junc))
	_ok("clicking an EXISTING junction merges the lane into it and ends the session",
		g.edge_count() == 5 and g.edge_to(4) == junc and not a.active)

	# RMB deletes the marker under the cursor — the lane in hand first.
	a.set_active(true)
	a.place_at(Vector3(40.0, 0.0, -40.0))
	a.place_at(Vector3(40.0, 0.0, -30.0))
	a.place_at(Vector3(40.0, 0.0, -20.0))
	_ok("three markers down", a._chain_points.size() == 2)
	a._delete_marker_at(Vector3(40.0, 0.0, -30.2))
	_ok("RMB removes the marker being pointed at", a._chain_points.size() == 1,
		str(a._chain_points))
	a._delete_marker_at(Vector3(0.0, 0.0, 99.0))
	_ok("and a miss removes nothing", a._chain_points.size() == 1)
	a._undo()
	a._undo()
	a.set_active(false)

	# A committed lane's markers are editable the same way.
	var before_markers := g.edge_markers(0).size()
	a.set_active(true)
	a._delete_marker_at(g.edge_markers(0)[0])
	_ok("RMB also deletes a marker on a lane already drawn",
		g.edge_markers(0).size() == before_markers - 1,
		"%d -> %d" % [before_markers, g.edge_markers(0).size()])
	a.set_active(false)

	# Instructions have to come from the tool, not from each bed's HUD string.
	_ok("the tool says nothing while it is off", a.help_text() == "")
	a.set_active(true)
	_ok("armed, it explains how to start", a.help_text().contains("DOORWAY"))
	a.place_at(Vector3(60.0, 0.0, -40.0))
	_ok("and drawing, it explains how to finish",
		a.help_text().contains("[F]") and a.help_text().contains("[J]"))
	a._undo()
	a.set_active(false)

	# Merging into a plain node is not a full stop either — that is how a network is built.
	a.close_on_objective = false
	a.set_active(true)
	a.place_at(Vector3(0.0, 0.0, -40.0))
	a.place_at(Vector3(0.0, 0.0, -35.0))
	a.place_at(g.node_position(rig))
	_ok("with close_on_objective off, an objective closes the lane and nothing else",
		a.active and g.edge_count() == 6)
	a.queue_free()


## [J] with no lane open drops a junction INTO an existing lane, splitting it — how a finished
## level grows a branch off a route that is already drawn.
func _test_author_split() -> void:
	var a := LaneAuthor.new()
	var g := LaneGraph.new()
	var d := g.add_node(Vector3(0.0, 0.0, -40.0), LaneGraph.NODE_DOOR, "door_a")
	var rig := g.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	var e := g.add_edge(d, rig)
	g.set_edge_marker_list(e, PackedVector3Array([
		Vector3(0.0, 0.0, -30.0), Vector3(0.0, 0.0, -20.0), Vector3(0.0, 0.0, -10.0)]))
	g.set_edge_width(e, 1.7)
	add_child(a)
	a.graph = g
	var len_before := g.edge_length(0)

	var j := a.split_edge_at(0, Vector3(0.4, 0.0, -25.0))
	_ok("splitting one lane leaves two", g.edge_count() == 2, str(g.edge_count()))
	_ok("joined through a new JUNCTION",
		j >= 0 and g.node_kind(j) == LaneGraph.NODE_JUNCTION)
	_ok("the halves still run door -> junction -> rig",
		g.edge_from(0) == d and g.edge_to(0) == j
		and g.edge_from(1) == j and g.edge_to(1) == rig,
		"%d->%d, %d->%d" % [g.edge_from(0), g.edge_to(0), g.edge_from(1), g.edge_to(1)])
	# The junction is snapped ONTO the ribbon: left where the crosshair landed it would put a
	# visible kink in a lane the player only meant to branch.
	_ok("the junction sits on the lane, not where the crosshair was",
		absf(g.node_position(j).x) < 0.05, "x=%.3f" % g.node_position(j).x)
	# Markers are split by their own OFFSET ALONG THE EDGE, not by any coordinate: the route
	# runs door(-40) -> rig(0), so the cut at z=-25 is 15 m along and only the z=-30 marker is
	# behind it.
	_ok("markers keep their side of the cut",
		g.edge_markers(0).size() == 1 and g.edge_markers(1).size() == 2,
		"%d / %d" % [g.edge_markers(0).size(), g.edge_markers(1).size()])
	_ok("the route is the same length it was",
		absf((g.edge_length(0) + g.edge_length(1)) - len_before) < 1.0,
		"%.2f vs %.2f" % [g.edge_length(0) + g.edge_length(1), len_before])
	_ok("and the width carries to both halves",
		is_equal_approx(g.edge_width(0), 1.7) and is_equal_approx(g.edge_width(1), 1.7))

	# Undo must still delete the right lanes after the renumbering a split causes.
	a._undo()
	_ok("undo after a split removes a real edge and does not corrupt the graph",
		g.edge_count() == 1, str(g.edge_count()))
	a.queue_free()


# -------------------------------------------------------------------------- horde seam

## The seam a C++ horde is fed through: a spawner that releases something which was never a
## scene node.
##
## Thousands of agents belong in a core as rows in a struct-of-arrays — no node, no `_process`,
## nothing for a [LaneAgent] to steer. Without this the only way to drive one from an authored
## wave is to bypass [TDSpawner] entirely and reimplement count, cadence, warmup, scatter and
## the perimeter roll a second time.
func _test_release_seam() -> void:
	var f := _field()
	_objective(f, &"rig_main")
	await get_tree().process_frame

	var s := TDSpawner.new()
	s.door_id = &"door_a"
	s.interval = 0.0
	s.spread = 0.0
	var points: Array[Vector3] = []
	s.release = func(at: Vector3) -> bool:
		points.append(at)
		return true
	var built := [0]
	s.factory = func() -> Node3D:
		built[0] += 1
		return Node3D.new()
	f.add_child(s)
	var raw: Array[Vector3] = []
	s.released_raw.connect(func(at: Vector3) -> void: raw.append(at))
	await get_tree().process_frame

	var made := s.spawn_one()
	_ok("a handled release builds no node", made == null and built[0] == 0,
		"%d factory calls" % built[0])
	_ok("and reports where it happened",
		raw.size() == 1 and points.size() == 1 and raw[0] == points[0], str(raw))
	_ok("at the doorway it was bound to",
		raw[0].distance_to(f.graph.node_position(0)) < 0.01, str(raw[0]))
	_ok("and nothing registered as an agent", f.live_agent_count() == 0)

	# Returning false falls through, so one spawner can drive both kinds of body.
	s.release = func(_at: Vector3) -> bool: return false
	var node_made := s.spawn_one()
	await get_tree().process_frame
	_ok("an unhandled release falls through to the factory",
		node_made != null and built[0] == 1)
	_ok("and THAT one gets an agent", f.live_agent_count() == 1)
	f.queue_free()

	# A night made only of Outbreak groups needs no factory at all.
	var f2 := _field()
	_objective(f2, &"rig_main")
	var d := TDWaveDirector.new()
	d.field = f2
	d.container = self
	d.auto_advance = false
	d.clear_grace = 0.05
	d.set_seed(99)
	var horde: Array[Vector3] = []
	d.release = func(g: SpawnGroup, at: Vector3) -> bool:
		if not g.is_perimeter():
			return false
		horde.append(at)
		return true
	# The count the module structurally cannot take: a horde body was never a node, so the
	# field's own registry can never see it.
	d.alive_count = func() -> int: return f2.live_agent_count() + horde.size()

	var spec := WaveSpec.new()
	var wall := spec.add_group()
	wall.source = SpawnGroup.Source.PERIMETER
	wall.count = Vector2i(5, 5)
	wall.interval = Vector2(0.0, 0.0)
	wall.radius = Vector2(20.0, 20.0)
	d.rounds = [spec] as Array[WaveSpec]
	add_child(d)
	d.start()
	d.begin()

	var waited := 0
	while horde.size() < 5 and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("a director with NO factory still runs an Outbreak round", horde.size() == 5,
		"%d released" % horde.size())
	_ok("and built no nodes for it", f2.live_agent_count() == 0)
	# The trap this seam sets: without a widened alive_count the round ends the instant the
	# last node dies, while the horde is still crossing the level.
	_ok("the round does not clear while the horde is alive",
		d.phase != TDWaveDirector.Phase.COMPLETE, str(d.phase))

	horde.clear()
	waited = 0
	while d.phase != TDWaveDirector.Phase.COMPLETE and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("and does once alive_count reaches zero",
		d.phase == TDWaveDirector.Phase.COMPLETE, str(d.phase))
	d.queue_free()
	f2.queue_free()


## [TDHordeBridge] against a test double.
##
## The double IS the point: the bridge duck-types the core, so if these checks can drive it
## with sixty lines of GDScript then the module has not quietly grown a dependency on one
## GDExtension. `test/swarm_lane_test.tscn` is where the real C++ side is exercised.
func _test_horde_bridge() -> void:
	var f := _field()
	var rig := _objective(f, &"rig_main", 1000.0)
	await get_tree().process_frame

	var wall := TDBlocker.new()
	wall.radius = 1.8
	wall.max_health = 500.0
	f.add_child(wall)
	wall.place_at(Vector3(0.0, 0.0, -10.0), f.graph)

	var core := _FakeCore.new()
	var bridge := TDHordeBridge.new()
	bridge.core = core
	bridge.damage_per_second = 10.0
	bridge.push_interval = 0.0        # rebuild every frame, so no test waits on a cadence
	f.add_child(bridge)
	await get_tree().process_frame

	_ok("the wall was pushed down as a lane-relative stop",
		core.edges.size() == 1 and core.edges[0] == 0
		and is_equal_approx(core.dists[0], 10.0 - 0.9), str(core.dists))
	_ok("and every edge reported live while the rig stands",
		core.live.size() == f.graph.edge_count() and core.live[0] == 1, str(core.live))

	# A wall spinning up after a relocation holds nothing, and the horde has to agree with
	# TDField.blocker_ahead about that or the two halves of one wave behave differently.
	wall.begin_deploy(9.0)
	await get_tree().process_frame
	_ok("a wall still spinning up is not pushed down as a wall", core.edges.is_empty(),
		str(core.edges))
	wall.begin_deploy(0.0)
	wall._deploy_left = 0.0
	await get_tree().process_frame
	_ok("and is again once it is live", core.edges.size() == 1)

	# The census is a RATE, not an event: three walkers on a wall for a frame is three times
	# the per-second damage times that frame's delta.
	var before := wall.health()
	core.blocker_hits = PackedInt32Array([3])
	var hit_reports: Array = []
	bridge.horde_at_blocker.connect(func(b: TDBlocker, n: int, dmg: float) -> void:
		hit_reports.append([b, n, dmg]))
	await get_tree().process_frame
	_ok("the barricade census turns into damage", wall.health() < before,
		"%.2f -> %.2f" % [before, wall.health()])
	_ok("and reports who was hitting it",
		hit_reports.size() >= 1 and hit_reports[0][0] == wall and int(hit_reports[0][1]) == 3,
		str(hit_reports.size()))
	core.blocker_hits = PackedInt32Array([0])

	# Objectives are addressed by graph NODE, which is what lets the core stay ignorant of
	# what an objective even is.
	var rig_node := f.graph.find_node_by_id("rig_main")
	var obj := PackedInt32Array()
	obj.resize(f.graph.node_count())
	obj[rig_node] = 4
	core.objective_hits = obj
	var rig_before := rig.health()
	await get_tree().process_frame
	_ok("the objective census reaches the right objective", rig.health() < rig_before,
		"%.1f -> %.1f" % [rig_before, rig.health()])

	core.objective_hits = PackedInt32Array()
	_ok("release() forwards a spawn to the core",
		bridge.release(Vector3(1.0, 0.0, -20.0), 0) and core.spawned == 1)
	_ok("and resolves a doorway id to its lane node",
		bridge.door_node(&"door_a") == 0 and bridge.door_node(&"nope") == -1)

	# Losing the LAST objective leaves the mask all-live, deliberately. TDField.edge_leads_to_live
	# filters nothing when nothing is alive, because the alternative is a wave with no legal
	# lane at all standing still in the level rather than a mission that is visibly over.
	rig.take_damage(9999.0)
	await get_tree().process_frame
	_ok("the last objective dying filters nothing rather than stranding the wave",
		core.live[0] == 1, str(core.live))

	# The whole contract: no core, no crash, no work.
	bridge.core = null
	await get_tree().process_frame
	_ok("with no core it is inert rather than broken", not bridge.has_core()
		and not bridge.release(Vector3.ZERO, 0))
	core.free()
	f.queue_free()

	# A real dead branch needs something still standing to contrast with: a split where one
	# anchor is wrecked and the other is not. THAT is when the mask has work to do.
	var g := LaneGraph.new()
	var door := g.add_node(Vector3(0.0, 0.0, -30.0), LaneGraph.NODE_DOOR, "door_a")
	var junc := g.add_node(Vector3(0.0, 0.0, -14.0), LaneGraph.NODE_JUNCTION, "")
	var a := g.add_node(Vector3(-12.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "anchor_a")
	var b := g.add_node(Vector3(12.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "anchor_b")
	g.add_edge(door, junc)          # 0
	g.add_edge(junc, a)             # 1
	g.add_edge(junc, b)             # 2
	var f2 := _field(g)
	_objective(f2, &"anchor_a", 100.0)
	var doomed := _objective(f2, &"anchor_b", 100.0)
	var core2 := _FakeCore.new()
	var bridge2 := TDHordeBridge.new()
	bridge2.core = core2
	bridge2.push_interval = 0.0
	f2.add_child(bridge2)
	await get_tree().process_frame
	_ok("both branches start live",
		core2.live.size() == 3 and core2.live[1] == 1 and core2.live[2] == 1,
		str(core2.live))

	doomed.take_damage(9999.0)
	await get_tree().process_frame
	_ok("wrecking one anchor takes ITS branch out of the mask",
		core2.live[2] == 0 and core2.live[1] == 1, str(core2.live))
	_ok("and the approach both share stays live", core2.live[0] == 1, str(core2.live))
	core2.free()
	f2.queue_free()


## One group, several doorways.
##
## Before this a group could name exactly one door, so "this round comes from every entrance"
## meant adding a group per door and then keeping four rows of count, cadence, delay and mix in
## step by hand. Note what the pre-existing "any door" is and is not: ONE stream that rolls a
## fresh doorway per body, so twelve bodies trickle out of random entrances — not twelve out
## of each.
func _test_multi_door() -> void:
	var g := SpawnGroup.new()
	_ok("a fresh group is 'any door'",
		g.door_list().size() == 1 and g.door_list()[0] == "" and not g.is_multi_door())

	g.door_id = &"north"
	_ok("a single door reads through the same call",
		g.door_list().size() == 1 and g.door_list()[0] == "north"
		and g.uses_door(&"north") and not g.uses_door(&"east"))

	g.set_door_list(PackedStringArray(["north", "east", "south"]))
	_ok("a set is what it says", g.is_multi_door() and g.door_list().size() == 3
		and g.uses_door(&"east"), str(g.door_list()))
	_ok("and it reads as several doors", g.source_text() == "3 doors", g.source_text())

	# Count is PER DOOR. A total-divided-by-doors reading would mean adding an entrance quietly
	# thins every lane, which is the opposite of what "also send them down the east corridor"
	# should do.
	g.count = Vector2i(8, 8)
	_ok("count is per door, so three doors is three streams of it", g.stream_count() == 3)
	var spec := WaveSpec.new()
	spec.groups.append(g)
	_ok("and the round's total counts what actually turns up",
		spec.count_range() == Vector2i(24, 24), str(spec.count_range()))

	# Collapsing back must leave no stale array to contradict `door_id`.
	g.toggle_door(&"east", false)
	g.toggle_door(&"south", false)
	_ok("collapsing to one door drops the set rather than keeping a one-entry array",
		g.doors.is_empty() and g.door_id == &"north" and not g.is_multi_door(),
		"%s / %s" % [str(g.doors), g.door_id])
	g.toggle_door(&"east", true)
	_ok("and toggling one back on rebuilds it",
		g.is_multi_door() and g.uses_door(&"north") and g.uses_door(&"east"))

	# Engine-portable JSON, and an OLD file has no `doors` key at all — which must read back as
	# the single door it always was rather than as "no doors".
	var back := SpawnGroup.from_dict(g.to_dict())
	_ok("a door set survives a save", back.door_list().size() == 2
		and back.uses_door(&"east"), str(back.door_list()))
	var legacy := SpawnGroup.from_dict({"door": "north", "count": [5, 5]})
	_ok("a config written before multi-door existed still means one door",
		legacy.door_list().size() == 1 and legacy.door_list()[0] == "north"
		and not legacy.is_multi_door())

	# Renaming a gate must carry the SET too, or the wave runs one entrance short — which still
	# runs, and is the worst kind of broken.
	var r := WaveSpec.new()
	var multi := SpawnGroup.new()
	multi.set_door_list(PackedStringArray(["north", "east"]))
	var single := SpawnGroup.new()
	single.door_id = &"east"
	r.groups.append(multi)
	r.groups.append(single)
	var moved := WaveConfigMenu.rewire_door([r] as Array[WaveSpec], &"east", &"east_gate")
	_ok("a rename carries every group that named the gate", moved == 2, "%d moved" % moved)
	_ok("including inside a multi-door set",
		multi.uses_door(&"east_gate") and multi.uses_door(&"north")
		and not multi.uses_door(&"east"), str(multi.door_list()))
	_ok("and the plain single-door group too", single.door_id == &"east_gate")


## The picker widget itself. A screenshot cannot check this — a PopupMenu is its own window —
## and the interaction logic is exactly the part that breaks silently.
func _test_door_picker() -> void:
	var menu := WaveConfigMenu.new()
	menu.door_choices = [&"north", &"east", &"west"] as Array[StringName]
	add_child(menu)
	await get_tree().process_frame

	var g := SpawnGroup.new()
	g.door_id = &"east"
	var mb := menu._door_picker(g) as MenuButton
	add_child(mb)
	var pop := mb.get_popup()

	# The button ADDS; the wave's gates are listed above it, one row each. A MenuButton draws no
	# arrow of its own, so the chevron is what says it opens something at all — without it the
	# control read as a text field and "a wave can come out of three gates" stayed invisible.
	_ok("the add button says what it does", mb.text.begins_with("+ Gate"), mb.text)
	_ok("and says it opens something", mb.text.ends_with("▾"), mb.text)
	# The summary beside the list is where the gates are named.
	_ok("the summary names the single gate it has",
		menu._door_button_text(g).begins_with("east"), menu._door_button_text(g))
	# One click must not shut the menu: picking a SET takes several, and a popup that closes
	# after each turns choosing three doors into three trips.
	_ok("the popup stays open while toggling", not pop.hide_on_checkable_item_selection)

	var checked := 0
	var checkables := 0
	for i in pop.item_count:
		if pop.is_item_checkable(i):
			checkables += 1
			if pop.is_item_checked(i):
				checked += 1
	_ok("one checkable entry per doorway", checkables == 3, "%d" % checkables)
	_ok("and only the group's own door is ticked", checked == 1, "%d ticked" % checked)

	pop.id_pressed.emit(1)                       # "All gates"
	_ok("'All gates' names every gate on the level",
		g.door_list().size() == 3 and g.uses_door(&"west"), str(g.door_list()))
	# The count is PER GATE, so the button has to spell the total out — a designer reading only
	# the wave's own amounts would budget a third of what is about to arrive.
	g.count = Vector2i(8, 8)
	_ok("and a multi-gate button reports the real total",
		menu._door_button_text(g).contains("24"), menu._door_button_text(g))

	pop.id_pressed.emit(101)                     # toggle "east" back off
	_ok("and a gate can be toggled back out of the set",
		g.door_list().size() == 2 and not g.uses_door(&"east"), str(g.door_list()))

	pop.id_pressed.emit(0)                       # "Any doorway"
	_ok("'Any doorway' collapses the set entirely",
		not g.is_multi_door() and g.door_id == &"" and g.doors.is_empty(),
		"%s / %s" % [str(g.doors), g.door_id])

	mb.queue_free()
	menu.queue_free()


## The director fans a multi-door group out into one spawner per doorway, so nothing downstream
## has to learn that a group can have more than one entrance.
func _test_multi_door_launch() -> void:
	var g := LaneGraph.new()
	var da := g.add_node(Vector3(-14.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_a")
	var db := g.add_node(Vector3(14.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_b")
	var rg := g.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	g.add_edge(da, rg)
	g.add_edge(db, rg)
	var f := _field(g)
	_objective(f, &"rig_main")

	var bodies: Array[Node3D] = []
	var d := TDWaveDirector.new()
	d.field = f
	d.container = self
	d.auto_advance = false
	d.clear_grace = 0.05
	d.set_seed(4242)
	d.factory = func(_grp: SpawnGroup, _entry: SpawnEntry) -> Node3D:
		var n := Node3D.new()
		bodies.append(n)
		return n

	var spec := WaveSpec.new()
	var grp := spec.add_group()
	grp.set_door_list(PackedStringArray(["door_a", "door_b"]))
	grp.count = Vector2i(3, 3)
	grp.interval = Vector2(0.0, 0.0)
	# A DELAYED multi-door group, so it sits in the director's pending list rather than being
	# fanned out into spawners immediately. That is the one place the per-door count has to be
	# multiplied by hand — a running group's doors each own a spawner reporting their own
	# remainder, a pending one does not exist yet.
	var late := spec.add_group()
	late.set_door_list(PackedStringArray(["door_a", "door_b"]))
	late.count = Vector2i(2, 2)
	late.interval = Vector2(0.0, 0.0)
	late.delay = 0.35
	d.rounds = [spec] as Array[WaveSpec]
	add_child(d)
	d.start()
	d.begin()
	_ok("a pending multi-door group is counted per door in the readout",
		d.left_to_release() >= 10, "%d still to come" % d.left_to_release())

	var waited := 0
	while bodies.size() < 10 and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("one group with two doors releases its count out of EACH",
		bodies.size() == 10, "%d bodies (3+3 then 2+2)" % bodies.size())

	var near_a := 0
	var near_b := 0
	for b in bodies:
		if not is_instance_valid(b):
			continue
		if b.global_position.distance_to(g.node_position(da)) < 4.0:
			near_a += 1
		elif b.global_position.distance_to(g.node_position(db)) < 4.0:
			near_b += 1
	_ok("evenly, out of each doorway rather than all out of one",
		near_a == 5 and near_b == 5, "a=%d b=%d" % [near_a, near_b])

	for b in bodies:
		if is_instance_valid(b):
			b.queue_free()
	bodies.clear()
	waited = 0
	while d.phase != TDWaveDirector.Phase.COMPLETE and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("and the round still clears normally",
		d.phase == TDWaveDirector.Phase.COMPLETE, str(d.phase))
	d.queue_free()
	f.queue_free()


# ------------------------------------------------------------------------ rounds & waves

## Every quantity on a group is a RANGE, and a range whose max is not above its min is a fixed
## number. That is the entire "fixed or random" mechanism — there is no flag to fall out of
## sync with the values it guards, and no second code path for the fixed case.
func _test_group_rolls() -> void:
	var g := SpawnGroup.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234

	g.count = Vector2i(12, 12)
	var fixed_ok := true
	for i in 40:
		fixed_ok = fixed_ok and g.roll_count(rng) == 12
	_ok("max at min means an exactly fixed count", fixed_ok and g.is_fixed_count(),
		g.count_text())

	g.count = Vector2i(5, 9)
	var lo := 99
	var hi := -1
	for i in 200:
		var n := g.roll_count(rng)
		lo = mini(lo, n)
		hi = maxi(hi, n)
	_ok("max above min means a random count in range", lo >= 5 and hi <= 9 and hi > lo,
		"rolled %d..%d of 5..9" % [lo, hi])
	_ok("and it reads as a range", not g.is_fixed_count() and g.count_text() == "5-9",
		g.count_text())

	g.interval = Vector2(0.4, 0.4)
	_ok("a fixed interval is exact", is_equal_approx(g.roll_interval(rng), 0.4))
	g.interval = Vector2(0.2, 1.0)
	var spread := {}
	for i in 60:
		spread[snappedf(g.roll_interval(rng), 0.05)] = true
	_ok("a random interval varies per spawn", spread.size() > 3,
		"%d distinct gaps" % spread.size())

	# The mix: weights are a filter, and a zero mutes a kind without deleting it, so a designer
	# can turn one off and bring it back without retyping the group.
	g.kinds = [&"melee", &"thrower", &"exploder"] as Array[StringName]
	g.kind_weights = PackedFloat32Array([1.0, 0.0, 0.0])
	var only_melee := true
	for i in 60:
		only_melee = only_melee and g.roll_kind(rng) == &"melee"
	_ok("a weight of zero takes a kind out of the roll", only_melee)
	# A weight array shorter than the kind list treats the rest as 1 — adding a kind must not
	# require remembering to extend a parallel array.
	g.kind_weights = PackedFloat32Array([1.0])
	_ok("kinds past the weight array default to weight 1",
		is_equal_approx(g.weight_of(2), 1.0))
	var seen := {}
	for i in 200:
		seen[g.roll_kind(rng)] = true
	_ok("so all three still turn up", seen.size() == 3, "%d kinds" % seen.size())
	_ok("a group with no mix leaves the choice to the host",
		SpawnGroup.new().roll_kind(rng) == &"")

	g.elite_chance = 0.0
	var none := true
	for i in 50:
		none = none and not g.roll_elite(rng)
	_ok("elite chance 0 never rolls one", none)
	g.elite_chance = 1.0
	_ok("elite chance 1 always does", g.roll_elite(rng))


## The config menu writes this file, so it has to survive a round trip through plain JSON —
## no Vector2, no StringName, no resource paths that only resolve in one build.
func _test_wave_config_roundtrip() -> void:
	var w := WaveSpec.new()
	w.label = "Pincer"
	w.build_seconds = 25.0
	var a := w.add_group()
	a.door_id = &"door_a"
	a.count = Vector2i(8, 12)
	a.interval = Vector2(0.45, 0.8)
	a.delay = 6.5
	a.spread = 1.4
	a.kinds = [&"melee", &"exploder"] as Array[StringName]
	a.kind_weights = PackedFloat32Array([3.0, 1.0])
	a.elite_chance = 0.25
	var b := w.add_group()
	b.door_id = &""
	b.count = Vector2i(4, 4)

	var rounds: Array[WaveSpec] = [w]
	var back := WaveSpec.list_from_json(WaveSpec.list_to_json(rounds))
	_ok("the round survives a JSON round trip", back.size() == 1
		and back[0].label == "Pincer" and is_equal_approx(back[0].build_seconds, 25.0)
		and back[0].groups.size() == 2)
	var ga: SpawnGroup = back[0].groups[0]
	_ok("and so does every field of a group",
		ga.door_id == &"door_a" and ga.count == Vector2i(8, 12)
			and is_equal_approx(ga.interval.y, 0.8) and is_equal_approx(ga.delay, 6.5)
			and is_equal_approx(ga.spread, 1.4) and is_equal_approx(ga.elite_chance, 0.25),
		"%s %s" % [ga.door_id, ga.count])
	_ok("including the enemy mix and its weights",
		ga.kinds.size() == 2 and ga.kinds[0] == &"melee"
			and is_equal_approx(ga.weight_of(0), 3.0)
			and is_equal_approx(ga.weight_of(1), 1.0))
	_ok("an unpinned door stays unpinned", (back[0].groups[1] as SpawnGroup).door_id == &"")

	var path := "user://dev/td_wave_config_test.json"
	_ok("it saves", WaveSpec.save_list(rounds, path))
	_ok("and loads back", WaveSpec.load_list(path).size() == 1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	# A level nobody has configured is not an error — the caller falls back to its own defaults.
	_ok("a missing config is empty, not an error",
		WaveSpec.load_list("user://dev/definitely_not_here.json").is_empty())

	_ok("the total readout adds the groups up", w.count_text() == "12-16", w.count_text())


## The director: rounds, per-door groups, delayed beats, and the rule that a round is over when
## the field is CLEAR rather than when spawning stops.
func _test_wave_rounds() -> void:
	var g := LaneGraph.new()
	var da := g.add_node(Vector3(-12.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_a")
	var db := g.add_node(Vector3(12.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_b")
	var r := g.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	g.add_edge(da, r)
	g.add_edge(db, r)
	var f := _field(g)
	_objective(f, &"rig_main", 100000.0)      # tough: this test is about rounds, not damage

	var bodies: Array[Node3D] = []
	var d := TDWaveDirector.new()
	d.field = f
	d.container = self
	d.auto_advance = false
	d.clear_grace = 0.05
	d.set_seed(31337)
	d.factory = func(_group: SpawnGroup, _entry: SpawnEntry) -> Node3D:
		var n := Node3D.new()
		bodies.append(n)
		return n

	# Round 1: three out of door_a, fixed. Round 2: a beat at each door, the second delayed.
	var one := WaveSpec.new()
	one.label = "one door"
	var g1 := one.add_group()
	g1.door_id = &"door_a"
	g1.count = Vector2i(3, 3)
	g1.interval = Vector2(0.02, 0.02)

	var two := WaveSpec.new()
	two.label = "two doors"
	two.build_seconds = 99.0        # ignored: auto_advance is off, so it waits for begin()
	var g2 := two.add_group()
	g2.door_id = &"door_a"
	g2.count = Vector2i(2, 2)
	g2.interval = Vector2(0.02, 0.02)
	var g3 := two.add_group()
	g3.door_id = &"door_b"
	g3.count = Vector2i(2, 2)
	g3.interval = Vector2(0.02, 0.02)
	g3.delay = 0.6
	d.rounds = [one, two] as Array[WaveSpec]

	var events: Array = []
	d.build_started.connect(func(i: int, _s: float) -> void: events.append("build%d" % i))
	d.round_started.connect(func(i: int, _s: WaveSpec) -> void: events.append("start%d" % i))
	d.round_cleared.connect(func(i: int) -> void: events.append("clear%d" % i))
	var finished := [false]
	d.all_rounds_cleared.connect(func() -> void: finished[0] = true)
	add_child(d)

	d.start()
	_ok("it opens in a build phase", d.phase == TDWaveDirector.Phase.BUILD and d.index == 0)
	await _frames(30)
	# The point of a manual night: the round does NOT begin on its own, however long you wait.
	_ok("with auto-advance off it waits to be told",
		d.phase == TDWaveDirector.Phase.BUILD and bodies.is_empty())
	_ok("and the timer is not counting", is_equal_approx(d.time_left(), 0.0))

	d.begin()
	_ok("begin() releases the round", d.phase == TDWaveDirector.Phase.SPAWNING)
	await _frames(40)
	_ok("a fixed count releases exactly that many", bodies.size() == 3,
		"%d bodies" % bodies.size())
	_ok("all of them out of the door the group named",
		_all_near(bodies, g.node_position(da), 3.0), _positions(bodies))
	_ok("then it waits for the field to clear",
		d.phase == TDWaveDirector.Phase.CLEARING, str(d.phase))

	# A round is over when the level is empty, not when the spawner stops.
	_ok("and it does not clear while they are alive", not events.has("clear0"))
	for b in bodies:
		b.queue_free()
	bodies.clear()
	await _frames(20)
	_ok("clearing the level ends the round", events.has("clear0"))
	_ok("which opens the next build phase",
		d.phase == TDWaveDirector.Phase.BUILD and d.index == 1)

	# Round 2: two doors, the second group held back.
	d.begin()
	await _frames(20)
	var early := bodies.size()
	_ok("a delayed group has not started yet", early == 2,
		"%d out early" % early)
	_ok("and the ones that are out came from door_a",
		_all_near(bodies, g.node_position(da), 3.0), _positions(bodies))
	# Waits on the OUTCOME, not on a frame count. A group delay is in seconds and headless
	# frames run about a millisecond, so a fixed 70-frame wait is 0.07 s against a 0.6 s delay
	# — it passed only on hosts slow enough to accidentally accumulate the time.
	var late_waited := 0
	while bodies.size() < 4 and late_waited < FRAME_BUDGET:
		await get_tree().process_frame
		late_waited += 1
	_ok("the delayed group arrives later", bodies.size() == 4,
		"%d bodies after %d frames" % [bodies.size(), late_waited])
	var late_two: Array[Node3D] = [bodies[2], bodies[3]]
	_ok("out of ITS door, not the first one",
		_all_near(late_two, g.node_position(db), 3.0), _positions(late_two))

	for b in bodies:
		b.queue_free()
	bodies.clear()
	await _frames(20)
	_ok("the last round cleared ends the night",
		finished[0] and d.phase == TDWaveDirector.Phase.COMPLETE, str(d.phase))
	_ok("and the phases ran in order",
		events == ["build0", "start0", "clear0", "build1", "start1", "clear1"], str(events))

	# A group that rolls zero must not leave the director waiting on a spawner it never made.
	var empty := WaveSpec.new()
	var eg := empty.add_group()
	eg.count = Vector2i(0, 0)
	d.rounds = [empty] as Array[WaveSpec]
	d.start()
	d.begin()
	await _frames(20)
	_ok("a round that releases nothing still completes",
		d.phase == TDWaveDirector.Phase.COMPLETE, str(d.phase))

	d.queue_free()
	f.queue_free()


## Tower upgrades: a level costs money, moves a number, and tells the host to make it mean
## something. The module never learns what a level 3 rivet gun does.
func _test_upgrades() -> void:
	var f := _field()
	_objective(f, &"rig_main")
	var b := TDBuilder.new()
	b.field = f
	b.container = f
	b.resources = 1000.0
	b.min_spacing = 0.0
	b.require_lane = false
	f.add_child(b)
	await get_tree().process_frame

	var applied: Array = []
	b.upgrade_sink = func(item: TDBlocker, level: int) -> void:
		applied.append(level)
		item.max_health = 100.0 * level
	b.add_entry(&"tower", "Tower", 100.0,
		func() -> TDDamageable:
			var t := TDBlocker.new()
			t.max_health = 100.0
			t.radius = 0.0
			t.show_level_badge = false      # headless: no need for a Label3D per tower
			return t,
		Callable(), 0, false, PackedFloat32Array([50.0, 120.0]))
	b.select(0)
	b.place(Vector3(0.0, 0.0, -8.0))
	await get_tree().process_frame

	var tower := b.item_at(Vector3(0.0, 0.0, -8.0), 3.0) as TDBlocker
	_ok("it was built at level 1", tower != null and tower.level == 1)
	_ok("and it knows it can go further", tower.can_upgrade())
	_ok("the next level is priced from the catalog",
		is_equal_approx(b.upgrade_cost(tower), 50.0), "%.0f" % b.upgrade_cost(tower))

	var before := b.resources
	_ok("buying a level charges for it",
		is_equal_approx(b.upgrade(tower), 50.0)
			and is_equal_approx(b.resources, before - 50.0))
	_ok("the tower is level 2", tower.level == 2)
	_ok("and the host was told to apply it", applied == [2], str(applied))
	_ok("which actually changed the tower", is_equal_approx(tower.max_health, 200.0))
	_ok("the second step costs more than the first",
		b.upgrade_cost(tower) > 50.0, "%.0f" % b.upgrade_cost(tower))

	b.upgrade(tower)
	_ok("it reaches the ceiling", tower.level == 3 and not tower.can_upgrade())
	# Past the top there is no price and no charge — and it must SAY so rather than silently
	# taking nothing, because a player mashing the key needs to know why nothing happened.
	var refused: Array = [&""]
	b.rejected.connect(func(why: StringName) -> void: refused[0] = why)
	var at_top := b.resources
	_ok("a fourth level is refused", is_equal_approx(b.upgrade(tower), -1.0)
		and refused[0] == &"max_level", str(refused[0]))
	_ok("and refusing costs nothing", is_equal_approx(b.resources, at_top))

	# THE ONE THAT MATTERS: everything spent on a tower has to come back proportionally, or a
	# player who scraps a fully upgraded tower quietly loses most of what they put into it.
	var spent := 100.0 + 50.0 + 120.0
	var purse := b.resources
	var back := b.refund(tower)
	_ok("scrapping pays back a share of the UPGRADES too",
		is_equal_approx(back, spent * b.refund_fraction),
		"%.0f back of %.0f spent" % [back, spent])
	_ok("and the purse got it", is_equal_approx(b.resources, purse + back))

	# Something the level shipped with is not upgradable — there is no entry it was bought from.
	var scenery := TDBlocker.new()
	scenery.show_level_badge = false
	f.add_child(scenery)
	await get_tree().process_frame
	_ok("scenery cannot be upgraded", b.upgrade_cost(scenery) < 0.0
		and b.upgrade_rejection(scenery) == &"not_yours")

	# The badge is the whole point of the feature being visible. Level 1 carries none — a "1"
	# over every untouched barricade is noise.
	var shown := TDBlocker.new()
	f.add_child(shown)
	await get_tree().process_frame
	shown.set_level(1)
	_ok("a level-1 tower shows no badge",
		shown.get_node_or_null(^"LevelBadge") == null
			or not (shown.get_node(^"LevelBadge") as Label3D).visible)
	shown.set_level(3)
	var badge := shown.get_node_or_null(^"LevelBadge") as Label3D
	_ok("an upgraded one floats its number", badge != null and badge.visible
		and badge.text == "3", badge.text if badge != null else "no badge")

	f.queue_free()


## "Three melee and one Hangman out of the north door on round four."
##
## A weighted mix answers "roughly what", which is right for filling a lane and useless for
## PLACING a threat. Exact counts are the other half: the group releases precisely its roster.
func _test_exact_roster() -> void:
	var g := SpawnGroup.new()
	g.kinds = [&"melee", &"thrower", &"hangman"] as Array[StringName]
	var rng := RandomNumberGenerator.new()
	rng.seed = 6161

	_ok("a group with no counts is a weighted mix", not g.uses_exact_counts())
	g.count = Vector2i(5, 9)
	_ok("and its total is the count range", g.count_text() == "5-9", g.count_text())

	g.set_count(0, 3)
	g.set_count(2, 1)
	_ok("any non-zero count switches it to a roster", g.uses_exact_counts())
	# The roster IS the total: releasing a rolled 5-9 of an authored four would make the counts
	# meaningless.
	_ok("the roster overrides the count range", g.roll_count(rng) == 4
		and g.count_text() == "4", g.count_text())
	_ok("and it reads back as what it contains", g.roster_text() == "3 melee, 1 hangman",
		g.roster_text())

	var roster := g.build_roster(rng, 99)
	var tally := {}
	for k in roster:
		tally[k] = int(tally.get(k, 0)) + 1
	_ok("it builds exactly the authored roster", roster.size() == 4
		and int(tally.get(&"melee", 0)) == 3 and int(tally.get(&"hangman", 0)) == 1
		and not tally.has(&"thrower"), str(tally))

	# Shuffled, or "one Hangman in this group" silently means "the Hangman is always last" — a
	# pattern the player learns instead of a threat they have to watch for.
	var last_was_hangman := 0
	for i in 40:
		var r := g.build_roster(rng, 4)
		if r[r.size() - 1] == &"hangman":
			last_was_hangman += 1
	_ok("and shuffles it rather than dealing in order", last_was_hangman < 35,
		"%d of 40 ended on the hangman" % last_was_hangman)

	var back := WaveSpec.list_from_json(WaveSpec.list_to_json(
		[_round_of(g)] as Array[WaveSpec]))
	var gb: SpawnGroup = back[0].groups[0]
	_ok("a roster survives a save", gb.uses_exact_counts()
		and gb.count_of(0) == 3 and gb.count_of(2) == 1, gb.roster_text())

	# And the director actually deals it, rather than re-rolling the mix per body.
	var f := _field()
	_objective(f, &"rig_main", 100000.0)
	var built: Array[StringName] = []
	var d := TDWaveDirector.new()
	d.field = f
	d.container = self
	d.auto_advance = false
	d.clear_grace = 0.05
	d.set_seed(99)
	d.factory = func(_grp: SpawnGroup, entry: SpawnEntry) -> Node3D:
		built.append(entry.kind)
		return Node3D.new()
	var spec := WaveSpec.new()
	var live := spec.add_group(g.duplicate_group())
	live.door_id = &"door_a"
	live.interval = Vector2(0.02, 0.02)
	d.rounds = [spec] as Array[WaveSpec]
	add_child(d)
	d.start()
	d.begin()
	await _frames(45)

	var made := {}
	for k in built:
		made[k] = int(made.get(k, 0)) + 1
	_ok("the director deals the roster to the factory", built.size() == 4
		and int(made.get(&"melee", 0)) == 3 and int(made.get(&"hangman", 0)) == 1,
		str(made))
	d.queue_free()
	f.queue_free()


func _round_of(g: SpawnGroup) -> WaveSpec:
	var w := WaveSpec.new()
	w.groups = [g] as Array[SpawnGroup]
	return w


## The map: the whole level has to fit on it, and clicking a door has to pick THAT door.
func _test_lane_map() -> void:
	var g := LaneGraph.new()
	var da := g.add_node(Vector3(-40.0, 0.0, -30.0), LaneGraph.NODE_DOOR, "door_a")
	var db := g.add_node(Vector3(38.0, 0.0, -30.0), LaneGraph.NODE_DOOR, "door_b")
	var mid := g.add_node(Vector3(0.0, 0.0, -10.0), LaneGraph.NODE_JUNCTION, "split")
	var r := g.add_node(Vector3(0.0, 0.0, 25.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	g.add_edge(da, mid)
	g.add_edge(db, mid)
	g.add_edge(mid, r)

	var m := LaneMapView.new()
	m.graph = g
	add_child(m)
	m.size = Vector2(600.0, 400.0)
	m._fit()          # normally done by _draw, which never runs headless

	var inside := true
	for n in g.node_count():
		var p := m.world_to_map(g.node_position(n))
		inside = inside and p.x >= 0.0 and p.y >= 0.0 and p.x <= 600.0 and p.y <= 400.0
	_ok("every node lands inside the map", inside)
	# Fitting has to preserve aspect, or a wide level is drawn as a square and the shape of the
	# route — which is the entire reason to look at a map — is a lie.
	var wide := m.world_to_map(g.node_position(db)) - m.world_to_map(g.node_position(da))
	var tall := m.world_to_map(g.node_position(r)) - m.world_to_map(g.node_position(mid))
	var world_ratio: float = 78.0 / 35.0
	_ok("and the aspect is preserved", absf(wide.x / tall.y - world_ratio) < 0.05,
		"map %.2f vs world %.2f" % [wide.x / tall.y, world_ratio])

	_ok("clicking a door picks that door", m.node_at(m.world_to_map(
		g.node_position(db))) == db)
	_ok("clicking an objective picks the objective", m.node_at(m.world_to_map(
		g.node_position(r))) == r)
	_ok("clicking empty space picks nothing",
		m.node_at(m.world_to_map(g.node_position(r)) + Vector2(120.0, 0.0)) == -1)

	# A door sitting on a waypoint must still be pickable — the door is what anyone opening a
	# map is reaching for, and losing it to a waypoint a pixel closer would be maddening.
	var buried := g.add_node(g.node_position(da) + Vector3(0.3, 0.0, 0.0),
		LaneGraph.NODE_WAY, "way_on_top")
	g.add_edge(buried, mid)
	m._fit()
	_ok("a door wins a tie against a waypoint on top of it",
		m.node_at(m.world_to_map(g.node_position(da))) == da)

	# A single door is a zero-width span; without a floor on the divisor the fit is a NaN and
	# the map disappears entirely.
	var solo := LaneGraph.new()
	solo.add_node(Vector3(5.0, 0.0, 5.0), LaneGraph.NODE_DOOR, "only")
	m.graph = solo
	m._fit()
	var p0 := m.world_to_map(Vector3(5.0, 0.0, 5.0))
	_ok("a one-node graph still maps to a real point",
		is_finite(p0.x) and is_finite(p0.y), str(p0))
	m.free()


## The door tab, and the rule that renaming a gate has to take its groups with it.
func _test_door_tab_and_rename() -> void:
	var g := LaneGraph.new()
	var da := g.add_node(Vector3(-12.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_a")
	g.add_node(Vector3(12.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_b")
	var rig := g.add_node(Vector3.ZERO, LaneGraph.NODE_OBJECTIVE, "rig_main")
	g.add_edge(da, rig)

	var spec := WaveSpec.new()
	var ga := spec.add_group()
	ga.door_id = &"door_a"
	var gb := spec.add_group()
	gb.door_id = &"door_b"
	var anywhere := spec.add_group()          # unpinned: a rename must not capture it

	var menu := WaveConfigMenu.new()
	menu.graph = g
	menu.kind_choices = [&"melee", &"thrower"] as Array[StringName]
	add_child(menu)
	await get_tree().process_frame
	menu.open([spec] as Array[WaveSpec])

	_ok("a gate can be selected by id", menu.select_door(&"door_a"))
	_ok("and it knows which one it is showing", menu.selected_door_id() == &"door_a")
	_ok("an objective is not a gate", not menu.select_door(&"rig_main"))
	_ok("nor is an id that does not exist", not menu.select_door(&"door_nowhere"))

	# Elements written, never the variable rebound: a GDScript lambda captures a local by VALUE,
	# so `renamed = [...]` inside it would update a copy and this check would never see it.
	var renamed: Array = [&"", &""]
	menu.door_renamed.connect(func(from: StringName, to: StringName) -> void:
		renamed[0] = from
		renamed[1] = to)
	# The menu edits a COPY of the rounds, so assert against its copy, not the one passed in.
	var edited: SpawnGroup = menu.rounds[0].groups[0]
	var other: SpawnGroup = menu.rounds[0].groups[1]
	var loose: SpawnGroup = menu.rounds[0].groups[2]
	menu._rename_door("gate_north")
	_ok("renaming a gate renames the lane node",
		g.node_id(da) == &"gate_north" and g.find_node_by_id(&"gate_north") == da)
	# Ids are how a group binds to a door. Without the rewire every group feeding this gate
	# silently becomes "any door" — the wave still runs, out of the wrong entrance.
	_ok("its groups follow it", edited.door_id == &"gate_north")
	_ok("other doors are untouched", other.door_id == &"door_b")
	_ok("and an unpinned group stays unpinned", loose.door_id == &"")
	_ok("the host is told, so it can rebind what it owns",
		renamed == [&"door_a", &"gate_north"], str(renamed))
	_ok("the tab follows the new name", menu.selected_door_id() == &"gate_north")

	# A clash would make two nodes answer to one id, and every id lookup in the module returns
	# the FIRST match — so one of the two would become unreachable.
	menu._rename_door("door_b")
	_ok("a name already in use is refused",
		g.node_id(da) == &"gate_north" and edited.door_id == &"gate_north")

	# The same rewire has to be runnable over a list the menu does not own — a director is
	# already running the rounds this menu opened a copy of.
	var live: Array[WaveSpec] = [spec]
	_ok("the rewire is reusable on the live rounds",
		WaveConfigMenu.rewire_door(live, &"door_a", &"gate_north") == 1
			and (spec.groups[0] as SpawnGroup).door_id == &"gate_north")
	menu.free()


## The outbreak spawn source: a ring, not a doorway. Pure maths, no frames.
func _test_perimeter_group() -> void:
	var g := SpawnGroup.new()
	g.source = SpawnGroup.Source.PERIMETER
	g.radius = Vector2(20.0, 24.0)
	g.arc = Vector2(0.0, 360.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 555
	var centre := Vector3(3.0, 0.0, -2.0)

	var angles := {}
	var ok := true
	for i in 200:
		var p := g.roll_perimeter_point(rng, centre)
		var d := Vector2(p.x - centre.x, p.z - centre.z).length()
		ok = ok and d >= 19.9 and d <= 24.1
		# Y comes from the CENTRE, not the roll: the ring is a place on the floor to walk in
		# from, and a body spawned at an angle's worth of height drops through the level.
		ok = ok and is_equal_approx(p.y, centre.y)
		angles[snappedf(rad_to_deg(atan2(p.z - centre.z, p.x - centre.x)), 45.0)] = true
	_ok("a perimeter roll lands on the ring", ok)
	_ok("and it uses the whole circle", angles.size() >= 7,
		"%d of 8 sectors" % angles.size())

	# Narrowed: a wave that comes over one wall rather than from everywhere.
	g.arc = Vector2(0.0, 45.0)
	var narrow := true
	for i in 60:
		var p := g.roll_perimeter_point(rng, centre)
		var a := rad_to_deg(atan2(p.z - centre.z, p.x - centre.x))
		narrow = narrow and a >= -1.0 and a <= 46.0
	_ok("a narrowed arc only uses its sector", narrow)
	_ok("and it reads as a perimeter group",
		g.is_perimeter() and g.source_text().begins_with("perimeter"), g.source_text())

	# The JSON round trip has to carry the new fields or an outbreak round loads as a door wave.
	var w := WaveSpec.new()
	w.groups = [g] as Array[SpawnGroup]
	var back := WaveSpec.list_from_json(WaveSpec.list_to_json([w] as Array[WaveSpec]))
	var gb: SpawnGroup = back[0].groups[0]
	_ok("a perimeter group survives a save", gb.is_perimeter()
		and gb.radius == Vector2(20.0, 24.0) and gb.arc == Vector2(0.0, 45.0),
		"%s %s" % [gb.radius, gb.arc])


## An outbreak round really does put bodies on a ring and route them in — and a director whose
## objectives are all destroyed stops the night instead of spawning into a wrecked level.
func _test_outbreak_and_defeat() -> void:
	var g := _graph()
	var f := _field(g)
	var rig := _objective(f, &"rig_main", 40.0)

	var bodies: Array[Node3D] = []
	# WHERE THEY APPEARED, captured as they are released. Reading it later measures where the
	# lane agent has already walked them to — at 2.6 m/s that is metres away within the frames
	# this test runs, and the assertion would be about walking, not about spawning.
	var spawned_at: Array[Vector3] = []
	var d := TDWaveDirector.new()
	d.field = f
	d.container = self
	d.auto_advance = false
	d.clear_grace = 0.05
	d.set_seed(4242)
	d.factory = func(_group: SpawnGroup, _entry: SpawnEntry) -> Node3D:
		var n := Node3D.new()
		bodies.append(n)
		return n
	d.released.connect(func(b: Node3D, _g: SpawnGroup) -> void:
		spawned_at.append(b.global_position))

	var spec := WaveSpec.new()
	var out := spec.add_group()
	out.source = SpawnGroup.Source.PERIMETER
	out.radius = Vector2(18.0, 18.0)
	out.count = Vector2i(6, 6)
	out.interval = Vector2(0.02, 0.02)
	out.spread = 0.0
	d.rounds = [spec] as Array[WaveSpec]
	add_child(d)
	d.start()
	d.begin()
	await _frames(40)

	_ok("an outbreak group releases its bodies", bodies.size() == 6,
		"%d bodies" % bodies.size())
	# The ring is centred on what the wave is coming FOR, which is the objectives.
	var on_ring := true
	var at_the_door := 0
	var worst := 0.0
	var sectors := {}
	var door_at := g.node_position(g.find_node_by_id(&"door_a"))
	for at in spawned_at:
		var dist := Vector2(at.x - rig.global_position.x,
			at.z - rig.global_position.z).length()
		worst = maxf(worst, absf(dist - 18.0))
		on_ring = on_ring and absf(dist - 18.0) < 0.5
		# Not "far from the door" — a ring around the rig legitimately passes close to one. What
		# makes this an outbreak is that nobody came OUT of it: a door spawn at spread 0 lands
		# exactly on the node.
		if at.distance_to(door_at) < 0.6:
			at_the_door += 1
		sectors[snappedf(rad_to_deg(atan2(at.z, at.x)), 90.0)] = true
	_ok("they appear on a ring around the objective", on_ring,
		"worst %.2f m off the ring" % worst)
	_ok("and not out of a doorway", at_the_door == 0, "%d on the door node" % at_the_door)
	_ok("from more than one side of the level", sectors.size() >= 3,
		"%d sectors" % sectors.size())
	# They still have to get IN: a body that appeared over the wall joins the nearest lane, so
	# the defense is not simply bypassed — it is bypassed at the ENTRANCE, which is the point.
	var walking := 0
	for b in bodies:
		var a := b.get_node_or_null("LaneAgent") as LaneAgent
		if a != null and (a.is_walking() or a.state == LaneAgent.State.ATTACKING):
			walking += 1
	_ok("and they route themselves onto a lane", walking == bodies.size(),
		"%d of %d walking" % [walking, bodies.size()])

	# Defeat. Nothing was listening for this before: a dead rig left the night running, opening
	# the next build phase on a level with nothing left to defend.
	var lost := [-99]
	d.defeated.connect(func(at: int) -> void: lost[0] = at)
	rig.take_damage(100000.0)
	await _frames(5)
	_ok("losing every objective ends the night", d.phase == TDWaveDirector.Phase.DEFEAT,
		str(d.phase))
	_ok("and it says which round beat you", lost[0] == 0, str(lost[0]))
	_ok("a defeated director is not running", not d.is_running() and d.is_over())
	var after := bodies.size()
	await _frames(40)
	_ok("it stops spawning into a wrecked level", bodies.size() == after,
		"%d -> %d" % [after, bodies.size()])
	# Starting again has to work, or a loss means reloading the scene.
	d.start()
	_ok("and it can be started again", d.phase == TDWaveDirector.Phase.BUILD)
	d.queue_free()
	f.queue_free()


## Objective health from the config menu. The menu cannot apply it — an objective may carry the
## module's float or a host delegate — so what is under test is that the seam reports honestly.
func _test_objective_health() -> void:
	var f := _field()
	var o := _objective(f, &"rig_main", 500.0)
	await get_tree().process_frame

	var menu := WaveConfigMenu.new()
	menu.graph = f.graph
	menu.objective_health_source = func(id: StringName) -> float:
		var found := f.objective_by_id(id)
		return found.max_health if found != null else 0.0
	add_child(menu)
	await get_tree().process_frame
	menu.open([] as Array[WaveSpec])

	_ok("an objective can be selected", menu.select_objective(&"rig_main"))
	_ok("a door is not an objective", not menu.select_objective(&"door_a"))
	_ok("it reads the level's current health", is_equal_approx(
		menu.health_of(&"rig_main"), 500.0), "%.0f" % menu.health_of(&"rig_main"))

	var applied: Array = [&"", 0.0]
	menu.objective_health_set.connect(func(id: StringName, hp: float) -> void:
		applied[0] = id
		applied[1] = hp
		var found := f.objective_by_id(id)
		if found != null:
			found.max_health = hp
			found.repair(hp))
	menu.objective_health[&"rig_main"] = 1000000.0
	menu.objective_health_set.emit(&"rig_main", 1000000.0)
	_ok("setting health reaches the host", applied[0] == &"rig_main"
		and is_equal_approx(float(applied[1]), 1000000.0))
	_ok("and the objective actually took it", is_equal_approx(o.max_health, 1000000.0))
	_ok("an edited value wins over the level's", is_equal_approx(
		menu.health_of(&"rig_main"), 1000000.0))

	# Health has to ride along with a rename, or setting a rig to a million and then naming it
	# silently drops back to the level default.
	menu.select_objective(&"rig_main")
	menu._rename_node("core")
	_ok("renaming an objective renames the node", f.graph.node_id(
		f.graph.find_node_by_id(&"core")) == &"core")
	_ok("and the edited health follows it",
		is_equal_approx(float(menu.objective_health.get(&"core", 0.0)), 1000000.0)
			and not menu.objective_health.has(&"rig_main"))

	# The delegate's max is snapshotted once when it attaches, so a pool resized behind its back
	# reports every fraction against the OLD total until this is called.
	var pool := _FakePool.new()
	var d2 := TDDamageable.new()
	d2.add_child(pool)
	add_child(d2)
	await get_tree().process_frame
	# Resized behind the delegate's back — the pool now holds 1000 — and then taken to half.
	# Against the stale 250 snapshot that is 500/250, which CLAMPS to a full bar: the objective
	# reads undamaged while half of it is gone.
	pool.current = 500.0
	_ok("a stale snapshot reads a half-empty pool as full",
		is_equal_approx(d2.health_fraction(), 1.0), "%.2f" % d2.health_fraction())
	pool.current = 1000.0
	d2.refresh_delegate_max()
	pool.current = 500.0
	_ok("refreshed at its new size, the fraction is right",
		is_equal_approx(d2.health_fraction(), 0.5), "%.2f" % d2.health_fraction())

	d2.queue_free()
	menu.free()
	f.queue_free()


func _all_near(nodes: Array[Node3D], at: Vector3, radius: float) -> bool:
	if nodes.is_empty():
		return false
	for n in nodes:
		if not is_instance_valid(n):
			return false
		if Vector2(n.global_position.x - at.x, n.global_position.z - at.z).length() > radius:
			return false
	return true


func _positions(nodes: Array[Node3D]) -> String:
	var out := ""
	for n in nodes:
		if is_instance_valid(n):
			out += "(%.0f,%.0f) " % [n.global_position.x, n.global_position.z]
	return out


# --------------------------------------------------------------------------- spawn entries

## A wave's mix is a list of ENTRIES, one per enemy kind, each carrying everything authored
## about that kind: how many, whether that is approximate, and whatever per-kind options the
## host declared. It replaced three parallel arrays that had to be kept the same length.
func _test_spawn_entries() -> void:
	var e := SpawnEntry.make(&"melee", 8)
	_ok("an entry with an amount is exact", e.is_exact() and not e.is_about())
	_ok("and its range is that amount", e.amount_range() == Vector2i(8, 8),
		str(e.amount_range()))

	e.jitter = SpawnEntry.ABOUT_JITTER
	var r := e.amount_range()
	_ok("'about that many' widens it around the amount", r.x == 6 and r.y == 10, str(r))
	_ok("and it reads back as approximate", e.is_about() and e.amount_text() == "~8 (6-10)",
		e.amount_text())
	var rolled_in_range := true
	for i in 60:
		var n := e.roll_amount(_rng)
		rolled_in_range = rolled_in_range and n >= r.x and n <= r.y
	_ok("every roll lands inside it", rolled_in_range)

	# "About one Hangman" must never mean "sometimes no Hangman" — placing a threat is the whole
	# reason exact amounts exist.
	var one := SpawnEntry.make(&"hangman", 1)
	one.jitter = 0.9
	_ok("an approximate ONE never rolls to nothing", one.amount_range().x >= 1,
		str(one.amount_range()))

	# A value equal to the host's declared default is not written at all, so retuning that
	# default later is not silently frozen into every map saved before the retune.
	e.set_param(&"possess", 1.0, 1.0)
	_ok("a param left at its default is not stored", not e.params.has("possess"))
	e.set_param(&"possess", 0.4, 1.0)
	_ok("a changed one is", e.param_float(&"possess", 1.0) == 0.4, str(e.params))

	var g := SpawnGroup.new()
	g.add_kind(&"melee", 3)
	g.add_kind(&"hangman", 1)
	_ok("adding the same kind twice is one entry", g.add_kind(&"melee", 9) != null
		and g.entry_count() == 2 and g.count_of(0) == 3, "%d entries" % g.entry_count())
	_ok("any amount makes the wave a roster", g.uses_exact_counts())
	_ok("and the roster is the total", g.count_range() == Vector2i(4, 4), g.count_text())

	var roster := g.build_entry_roster(_rng, 99)
	var tally := {}
	for entry in roster:
		tally[entry.kind] = int(tally.get(entry.kind, 0)) + 1
	_ok("it deals exactly what was authored", roster.size() == 4
		and int(tally.get(&"melee", 0)) == 3 and int(tally.get(&"hangman", 0)) == 1, str(tally))

	# The legacy parallel arrays are VIEWS onto the same entries, so a saved config and the bed's
	# own round builder keep working — with one copy of the data, they cannot drift from it.
	var legacy := SpawnGroup.new()
	legacy.kinds = [&"melee", &"thrower", &"exploder"] as Array[StringName]
	legacy.kind_weights = PackedFloat32Array([3.0, 1.0])
	_ok("assigning kinds builds entries", legacy.entry_count() == 3
		and legacy.kinds[2] == &"exploder", str(legacy.kinds))
	_ok("a kind past the end of the weights is weight 1", legacy.weight_of(2) == 1.0,
		str(legacy.weight_of(2)))
	legacy.kinds = [&"melee", &"thrower"] as Array[StringName]
	_ok("re-stating the kinds keeps what was authored against them",
		legacy.weight_of(0) == 3.0 and legacy.entry_count() == 2, str(legacy.kind_weights))

	# ⚠ A ROSTER MUST NOT LEAK A KIND IT TURNED OFF. A wave carries entries the designer set to
	# zero — they were in the level's defaults, or they were dialled down rather than deleted —
	# and every one of them still has a weight. A roll that ignored the amounts would produce
	# exactly the reported bug: "eight exploders" arriving as an assortment.
	var muted := SpawnGroup.new()
	muted.add_kind(&"exploder", 8)
	muted.add_kind(&"melee", 4)
	muted.add_kind(&"hangman", 0)      # present, weight 1, amount 0 — off
	muted.add_kind(&"thrower", 0)
	var leaked := {}
	for i in 200:
		leaked[muted.roll_kind(_rng)] = true
	_ok("a roster never rolls a kind whose amount is zero",
		not leaked.has(&"hangman") and not leaked.has(&"thrower"), str(leaked.keys()))
	var deal := muted.build_entry_roster(_rng, 999)
	var deal_tally := {}
	for entry in deal:
		deal_tally[entry.kind] = int(deal_tally.get(entry.kind, 0)) + 1
	_ok("and it deals exactly the amounts beside the muted ones", deal.size() == 12
		and int(deal_tally.get(&"exploder", 0)) == 8
		and int(deal_tally.get(&"melee", 0)) == 4, str(deal_tally))

	var back := SpawnGroup.from_dict(g.to_dict())
	_ok("entries survive a save", back.entry_count() == 2 and back.count_of(0) == 3
		and back.count_of(1) == 1, back.roster_text())
	g.entry_at(0).jitter = 0.25
	g.entry_at(0).set_param(&"possess", 0.5, 1.0)
	var back2 := SpawnGroup.from_dict(g.to_dict())
	_ok("so do the wobble and the host's options",
		back2.entry_at(0).is_about() and back2.entry_at(0).param_float(&"possess", 1.0) == 0.5,
		str(back2.entry_at(0).params))

	# A config written before entries existed. Read through the same rules the views use, so an
	# old save and a new one produce the same wave rather than two code paths disagreeing about
	# what "past the end of the weights" means.
	var old := SpawnGroup.from_dict({
		"door": "door_a", "count": [5, 9],
		"kinds": ["melee", "thrower", "hangman"],
		"weights": [2.0], "counts": [0, 0, 1],
	})
	_ok("a pre-entries config still loads", old.entry_count() == 3
		and old.door_id == &"door_a", str(old.kinds))
	_ok("its weights and counts land on the right entries",
		old.weight_of(0) == 2.0 and old.weight_of(1) == 1.0 and old.count_of(2) == 1,
		"%s / %s" % [old.kind_weights, old.kind_counts])
	_ok("and it is still a roster", old.uses_exact_counts() and old.exact_total() == 1)


# ------------------------------------------------------------------------- wave triggers

## A gate runs a CHAIN of waves, and a wave can wait for the one before it AT THAT GATE rather
## than for the clock. Two things a fixed delay cannot express — how long a wave takes to release
## and how long it takes to die are not knowable when the round is authored.
func _test_wave_triggers() -> void:
	var g := LaneGraph.new()
	var da := g.add_node(Vector3(-14.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_a")
	var db := g.add_node(Vector3(14.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_b")
	var rg := g.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	g.add_edge(da, rg)
	g.add_edge(db, rg)
	var f := _field(g)
	_objective(f, &"rig_main", 1000000.0)

	var order: Array[StringName] = []
	var bodies: Array[Node3D] = []
	var d := TDWaveDirector.new()
	d.field = f
	d.container = self
	d.auto_advance = false
	d.clear_grace = 0.05
	d.set_seed(31337)
	d.factory = func(grp: SpawnGroup, _entry: SpawnEntry) -> Node3D:
		order.append(StringName(grp.resource_name))
		var n := Node3D.new()
		bodies.append(n)
		return n

	var spec := WaveSpec.new()
	var first := spec.add_group()
	first.resource_name = "a1"
	first.door_id = &"door_a"
	first.count = Vector2i(3, 3)
	first.interval = Vector2(0.08, 0.08)

	var second := spec.add_group()
	second.resource_name = "a2"
	second.door_id = &"door_a"
	second.count = Vector2i(2, 2)
	second.interval = Vector2(0.02, 0.02)
	second.trigger = SpawnGroup.Trigger.AFTER_PREVIOUS

	# A different gate, so it shares nothing with the chain above and must not be held up by it.
	var other := spec.add_group()
	other.resource_name = "b1"
	other.door_id = &"door_b"
	other.count = Vector2i(1, 1)
	other.interval = Vector2(0.02, 0.02)

	_ok("a wave's chain is derived from the round's order",
		spec.wave_number_at(1, &"door_a") == 2 and spec.wave_number_at(2, &"door_b") == 1,
		"%d / %d" % [spec.wave_number_at(1, &"door_a"), spec.wave_number_at(2, &"door_b")])
	_ok("and it waits on the wave before it at ITS gate",
		spec.immediate_predecessors_of(1) == ([0] as Array[int])
		and spec.immediate_predecessors_of(2).is_empty(),
		str(spec.immediate_predecessors_of(1)))

	d.rounds = [spec] as Array[WaveSpec]
	add_child(d)
	d.start()
	d.begin()

	var waited := 0
	while order.size() < 6 and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("every wave in the round releases", order.size() == 6, str(order))
	var last_first := order.rfind(&"a1")
	var first_second := order.find(&"a2")
	_ok("the second wave at a gate starts only after the first has finished",
		first_second > last_first, str(order))
	_ok("a wave at another gate is not held up by that chain",
		order.find(&"b1") < last_first, str(order))

	for b in bodies:
		if is_instance_valid(b):
			b.queue_free()
	bodies.clear()
	d.stop()
	d.queue_free()

	# ── AFTER_PREVIOUS_CLEARED: the wave behind waits for the wave in front to be DEAD.
	var cleared_order: Array[StringName] = []
	var alive: Array[Node3D] = []
	var d2 := TDWaveDirector.new()
	d2.field = f
	d2.container = self
	d2.auto_advance = false
	d2.clear_grace = 0.05
	d2.set_seed(9001)
	d2.factory = func(grp: SpawnGroup, _entry: SpawnEntry) -> Node3D:
		cleared_order.append(StringName(grp.resource_name))
		var n := Node3D.new()
		alive.append(n)
		return n

	var spec2 := WaveSpec.new()
	var wave1 := spec2.add_group()
	wave1.resource_name = "w1"
	wave1.door_id = &"door_a"
	wave1.count = Vector2i(2, 2)
	wave1.interval = Vector2(0.02, 0.02)
	var wave2 := spec2.add_group()
	wave2.resource_name = "w2"
	wave2.door_id = &"door_a"
	wave2.count = Vector2i(1, 1)
	wave2.interval = Vector2(0.02, 0.02)
	wave2.trigger = SpawnGroup.Trigger.AFTER_PREVIOUS_CLEARED
	d2.rounds = [spec2] as Array[WaveSpec]
	add_child(d2)
	d2.start()
	d2.begin()

	waited = 0
	while cleared_order.size() < 2 and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	await _frames(30)
	_ok("a cleared-trigger wave holds while the wave in front is alive",
		not cleared_order.has(&"w2"), str(cleared_order))

	for b in alive:
		if is_instance_valid(b):
			b.queue_free()
	alive.clear()
	waited = 0
	while not cleared_order.has(&"w2") and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("and releases once they are gone", cleared_order.has(&"w2"), str(cleared_order))

	for b in alive:
		if is_instance_valid(b):
			b.queue_free()
	waited = 0
	while d2.phase != TDWaveDirector.Phase.COMPLETE and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("and the round still finishes", d2.phase == TDWaveDirector.Phase.COMPLETE, str(d2.phase))
	d2.queue_free()

	# ── A wave that rolls NOTHING still counts as a beat, or the wave behind it waits forever
	# for something that never happened.
	var empty_order: Array[StringName] = []
	var d3 := TDWaveDirector.new()
	d3.field = f
	d3.container = self
	d3.auto_advance = false
	d3.clear_grace = 0.05
	d3.factory = func(grp: SpawnGroup, _entry: SpawnEntry) -> Node3D:
		empty_order.append(StringName(grp.resource_name))
		return Node3D.new()
	var spec3 := WaveSpec.new()
	var nothing := spec3.add_group()
	nothing.resource_name = "none"
	nothing.door_id = &"door_a"
	nothing.count = Vector2i(0, 0)
	var behind := spec3.add_group()
	behind.resource_name = "behind"
	behind.door_id = &"door_a"
	behind.count = Vector2i(1, 1)
	behind.interval = Vector2(0.02, 0.02)
	behind.trigger = SpawnGroup.Trigger.AFTER_PREVIOUS_CLEARED
	d3.rounds = [spec3] as Array[WaveSpec]
	add_child(d3)
	d3.start()
	d3.begin()
	waited = 0
	while empty_order.is_empty() and waited < FRAME_BUDGET:
		await get_tree().process_frame
		waited += 1
	_ok("a wave behind one that released nothing still runs", empty_order.has(&"behind"),
		str(empty_order))
	d3.stop()
	d3.queue_free()
	f.queue_free()


# ------------------------------------------------------------------------------ level I/O

## The lanes, the gates, the objectives and the night, in the file a MAP is — the same
## `level.json` Ceramic Edge's Forge writes and ships to the Workshop, using the two arrays that
## format RESERVED for this game (SAVE_FORMAT §5d: `paths` for routes, `objects` for placements).
func _test_level_io() -> void:
	var dir := "user://dev/td_level_io_test"
	var path := dir.path_join("level.json")
	DirAccess.make_dir_recursive_absolute(dir)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

	# A level somebody else authored: geometry, their own object, their own route, and a key this
	# build has never heard of.
	var foreign := {
		"version": TDLevelIO.FORGE_LEVEL_VERSION,
		"uid": "deadbeefdeadbeefdeadbeefdeadbeef",
		"content_version": 7,
		"name": "Someone's map",
		"blocks": [{"eid": "b1", "pos": [0, 0, 0], "size": [8, 1, 8], "mat": "concrete"}],
		"objects": [{"eid": "o1", "id": "player_spawn", "pos": [1, 0, 2], "yaw": 0.0}],
		"paths": [{"eid": "p1", "kind": "patrol", "points": [[0, 0, 0]], "params": {}}],
		"some_future_key": {"whatever": true},
	}
	var f0 := FileAccess.open(path, FileAccess.WRITE)
	f0.store_string(JSON.stringify(foreign, "\t"))
	f0.close()

	var g := LaneGraph.new()
	var da := g.add_node(Vector3(-14.0, 0.5, -20.0), LaneGraph.NODE_DOOR, "door_a")
	var jn := g.add_node(Vector3(0.0, 0.5, -10.0), LaneGraph.NODE_JUNCTION, "")
	var rg := g.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig_main")
	var e1 := g.add_edge(da, jn)
	g.set_edge_marker_list(e1, PackedVector3Array([Vector3(-7.0, 0.5, -16.0)]))
	g.set_edge_width(e1, 2.5)
	g.add_edge(jn, rg)

	var spec := WaveSpec.new()
	spec.label = "Siege"
	var wave := spec.add_group()
	wave.door_id = &"door_a"
	wave.trigger = SpawnGroup.Trigger.AFTER_PREVIOUS_CLEARED
	wave.delay = 3.0
	wave.add_kind(&"melee", 6).jitter = SpawnEntry.ABOUT_JITTER
	wave.add_kind(&"hangman", 1).set_param(&"possess", 0.25, 1.0)
	var rounds := [spec] as Array[WaveSpec]

	_ok("writing a level succeeds",
		TDLevelIO.save_level(path, g, rounds, {&"rig_main": 5000.0}) == OK)
	var doc := TDLevelIO.load_level(path)

	# Overwrite what you own, preserve what you do not recognise — the rule Forge applies in the
	# other direction, and the reason a map can be opened in the editor to move a wall without
	# every wave in it vanishing.
	_ok("somebody else's geometry survives", (doc.get("blocks", []) as Array).size() == 1)
	_ok("so does their object", _has_object(doc, "player_spawn"))
	_ok("so does their route", _has_path_kind(doc, "patrol"))
	_ok("and a key this build has never heard of",
		(doc.get("some_future_key", {}) as Dictionary).get("whatever", false) == true)
	_ok("the level keeps its identity", String(doc.get("uid", "")) ==
		"deadbeefdeadbeefdeadbeefdeadbeef", String(doc.get("uid", "")))
	_ok("and counts the edit", int(doc.get("content_version", 0)) == 8,
		str(doc.get("content_version", 0)))

	_ok("every lane node is written as a placed object",
		_object_count(doc, TDLevelIO.PIECE_DOOR) == 1
		and _object_count(doc, TDLevelIO.PIECE_OBJECTIVE) == 1
		and _object_count(doc, TDLevelIO.PIECE_JUNCTION) == 1, str(doc.get("objects", [])))
	_ok("and every lane as an ordered path",
		_path_count(doc, TDLevelIO.PATH_KIND) == 2, str(_path_count(doc, TDLevelIO.PATH_KIND)))
	# A node with no name cannot be the endpoint of a saved lane, so saving names it.
	_ok("an unnamed node is given a name at save", String(g.node_id(jn)) != "",
		String(g.node_id(jn)))

	# ── Read it back into a DIFFERENT graph and check the level survived the trip.
	var g2 := LaneGraph.new()
	var edges := TDLevelIO.graph_from_level(doc, g2)
	_ok("the graph rebuilds from the file", edges == 2 and g2.node_count() == 3, "%d edges, %d nodes"
		% [edges, g2.node_count()])
	var da2 := g2.find_node_by_id(&"door_a")
	_ok("gates come back by name, at their place", da2 >= 0
		and g2.node_position(da2).is_equal_approx(Vector3(-14.0, 0.5, -20.0)),
		str(g2.node_position(da2)))
	_ok("and as gates", da2 >= 0 and g2.node_kind(da2) == LaneGraph.NODE_DOOR)
	var e2 := -1
	for e in g2.edge_count():
		if g2.edge_from(e) == da2:
			e2 = e
	_ok("a lane keeps its markers and its width", e2 >= 0 and g2.edge_markers(e2).size() == 1
		and absf(g2.edge_width(e2) - 2.5) < 0.01, "%d markers" % g2.edge_markers(e2).size())

	var back := TDLevelIO.rounds_from_level(doc)
	_ok("the night comes back with it", back.size() == 1 and back[0].label == "Siege",
		"%d rounds" % back.size())
	var w := back[0].groups[0]
	_ok("waves keep their trigger", w.trigger == SpawnGroup.Trigger.AFTER_PREVIOUS_CLEARED
		and w.delay == 3.0, w.trigger_text())
	_ok("and their ghosts, amounts, wobble and options", w.entry_count() == 2
		and w.entry_at(0).is_about()
		and w.entry_at(1).param_float(&"possess", 1.0) == 0.25, w.roster_text())
	_ok("objective health rides along, outside any round",
		TDLevelIO.objective_health_from_level(doc).get("rig_main", 0.0) == 5000.0,
		str(TDLevelIO.objective_health_from_level(doc)))

	# ── Identity: a re-save must not re-mint the ids other systems key on, or every save looks
	# like the old gate was deleted and a new one placed on top of it.
	var eid_before := _object_eid(doc, TDLevelIO.PIECE_DOOR)
	TDLevelIO.save_level(path, g, rounds, {})
	var doc2 := TDLevelIO.load_level(path)
	_ok("a re-save keeps each entity's id",
		_object_eid(doc2, TDLevelIO.PIECE_DOOR) == eid_before, eid_before)

	# ── A file from a newer build is refused, not silently rewritten with semantics we would
	# have guessed at. Losing a map to an update is not an acceptable failure.
	var future := doc2.duplicate(true)
	future["version"] = TDLevelIO.FORGE_LEVEL_VERSION + 1
	var ff := FileAccess.open(path, FileAccess.WRITE)
	ff.store_string(JSON.stringify(future))
	ff.close()
	_ok("a level from a newer build is refused",
		TDLevelIO.save_level(path, g, rounds, {}) == ERR_FILE_UNRECOGNIZED)
	_ok("and is left exactly as it was",
		int(TDLevelIO.load_level(path).get("version", 0)) == TDLevelIO.FORGE_LEVEL_VERSION + 1)

	# ── The workshop sidecar: a store page's fields, beside the level rather than inside it,
	# because every writer of level.json rebuilds it from its own field list.
	TDLevelIO.write_workshop_meta(path, {"title": "Boiler Room", "tags": ["defense"]})
	var meta := TDLevelIO.read_workshop_meta(path)
	_ok("the workshop sidecar is written beside the level",
		String(meta.get("title", "")) == "Boiler Room"
		and String(meta.get("kind", "")) == "level", str(meta))
	# The item keys on the LEVEL's content id, so retitling updates the workshop item in place
	# instead of forking a second copy in the subscriber's library.
	_ok("and it carries the level's own content id, not a new one",
		String(meta.get("uid", "")) == String(TDLevelIO.load_level(path).get("uid", "")),
		String(meta.get("uid", "")))


## The MENU's own save/load, pointed at a level file — the path a player actually takes, and the
## one that has to rebuild the lane graph IN PLACE so everything holding it keeps its reference.
func _test_menu_level_save() -> void:
	var path := "user://dev/td_menu_level_test/level.json"
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

	var g := LaneGraph.new()
	var da := g.add_node(Vector3(-12.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door_a")
	var rig := g.add_node(Vector3.ZERO, LaneGraph.NODE_OBJECTIVE, "rig_main")
	g.add_edge(da, rig)

	var spec := WaveSpec.new()
	spec.label = "Night one"
	var wave := spec.add_group()
	wave.door_id = &"door_a"
	wave.add_kind(&"melee", 5)

	var menu := WaveConfigMenu.new()
	menu.graph = g
	menu.level_path = path
	menu.kind_groups = [{"label": "Common", "ids": [&"melee"]}]
	add_child(menu)
	await get_tree().process_frame
	menu.open([spec] as Array[WaveSpec])
	menu.objective_health[&"rig_main"] = 4200.0
	_ok("the menu writes the level", menu.save() and FileAccess.file_exists(path))
	_ok("and says so", menu.save_target() == path, menu.save_target())

	# Break the level under it: a different graph and a different night, then load.
	g.clear()
	menu.rounds.clear()
	menu.objective_health.clear()
	var told: Array = [""]
	menu.level_loaded.connect(func(p: String) -> void: told[0] = p)
	_ok("and reads it back", menu.load_saved())
	_ok("the lanes come back into the SAME graph object", g.node_count() == 2
		and g.find_node_by_id(&"door_a") >= 0, "%d nodes" % g.node_count())
	_ok("the night comes back with them", menu.rounds.size() == 1
		and menu.rounds[0].groups[0].count_of(0) == 5, "%d rounds" % menu.rounds.size())
	_ok("so does the objective health", menu.health_of(&"rig_main") == 4200.0,
		str(menu.health_of(&"rig_main")))
	# The host is what rebinds objectives and refreshes a view — the menu cannot, so it says.
	_ok("and the host is told the level changed under it", String(told[0]) == path, str(told[0]))
	menu.queue_free()


func _has_object(doc: Dictionary, id: String) -> bool:
	return _object_count(doc, id) > 0


func _object_count(doc: Dictionary, id: String) -> int:
	var n := 0
	for o in doc.get("objects", []):
		if o is Dictionary and String((o as Dictionary).get("id", "")) == id:
			n += 1
	return n


func _object_eid(doc: Dictionary, id: String) -> String:
	for o in doc.get("objects", []):
		if o is Dictionary and String((o as Dictionary).get("id", "")) == id:
			return String((o as Dictionary).get("eid", ""))
	return ""


func _has_path_kind(doc: Dictionary, kind: String) -> bool:
	return _path_count(doc, kind) > 0


func _path_count(doc: Dictionary, kind: String) -> int:
	var n := 0
	for p in doc.get("paths", []):
		if p is Dictionary and String((p as Dictionary).get("kind", "")) == kind:
			n += 1
	return n


## Stand-in for this project's layered HealthPool. Same duck-typed surface the real one
## exposes — deliberately NOT the real class, so this test proves the module works against
## anything shaped like a health pool rather than against one specific implementation.
## A stand-in for the C++ horde. [TDHordeBridge] duck-types its core, so this is all the
## surface it actually needs — and being able to write it here is the proof that the module
## has not grown a dependency on one GDExtension.
class _FakeCore extends Object:
	var edges := PackedInt32Array()
	var dists := PackedFloat32Array()
	var live := PackedByteArray()
	var blocker_hits := PackedInt32Array()
	var objective_hits := PackedInt32Array()
	var spawned: int = 0

	func set_lane_blockers(e: PackedInt32Array, d: PackedFloat32Array) -> void:
		edges = e
		dists = d

	func set_lane_live(per_edge: PackedByteArray) -> void:
		live = per_edge

	func get_lane_blocker_attackers() -> PackedInt32Array:
		return blocker_hits

	func get_lane_objective_attackers() -> PackedInt32Array:
		return objective_hits

	func spawn_lane_batch(positions: PackedVector3Array, _hp: float, _door: int) -> void:
		spawned += positions.size()


class _FakePool extends Node:
	signal died
	var current: float = 250.0
	var _dead: bool = false

	func apply_impact(amount: float, _element_id: StringName = &"") -> void:
		current = maxf(current - amount, 0.0)
		if current <= 0.0 and not _dead:
			_dead = true
			died.emit()

	func total_current() -> float:
		return current

	func is_dead() -> bool:
		return _dead


# --------------------------------------------------------------------- channels: what stops what

## A defense with two damage types has two kinds of wall, and neither of them stops everything.
##
## This project's masonry holds a possessed wardrobe and does nothing to the spirit that steps out
## of it; an energy screen is the other way round. The module compares opaque channel ids and
## never learns what either word means — what it must get right is that a wall which does not
## stop you is not a wall AT you: no stopping, no attacking, and no forecast claiming the lane is
## shut while half the wave strolls down it.
func _test_channels() -> void:
	var f := _field()
	var rig := _objective(f, &"rig_main", 1000000.0)
	var wall := TDBlocker.new()
	wall.max_health = 1000000.0        # never breaks: this test is about walking through it
	wall.radius = 2.0
	wall.stops = [&"object"] as Array[StringName]
	f.add_child(wall)
	wall.place_at(Vector3(0.0, 0.0, -10.0), f.graph)

	_ok("a selective wall stops what it names",
		f.blocker_ahead(0, 0.0, 50.0, &"object") == wall)
	_ok("and is not there at all to anything else",
		f.blocker_ahead(0, 0.0, 50.0, &"spirit") == null)
	# An unlabelled body is the ordinary case and must not walk through the level.
	_ok("a body with no channel is stopped by everything",
		f.blocker_ahead(0, 0.0, 50.0, &"") == wall)

	var spirit_body := _body(f, f.graph.node_position(0))
	var spirit := LaneAgent.new()
	spirit.speed = 6.0
	spirit.channel = &"spirit"
	spirit_body.add_child(spirit)
	var object_body := _body(f, f.graph.node_position(0))
	var walker := LaneAgent.new()
	walker.speed = 6.0
	walker.attack_damage = 0.0          # it will never break the wall; it should just stop
	walker.channel = &"object"
	object_body.add_child(walker)
	await get_tree().process_frame
	spirit.launch(f, 0, _rng)
	walker.launch(f, 0, _rng)

	var frames := 0
	while spirit.state != LaneAgent.State.ATTACKING and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("a spirit walks THROUGH a wall that cannot hold it",
		spirit.state == LaneAgent.State.ATTACKING, "%s after %d frames"
		% [spirit.state, frames])
	_ok("and the wave it does not stop is stopped anyway",
		walker.state == LaneAgent.State.BLOCKED, str(walker.state))
	_ok("nothing hit the wall it cannot hurt", is_equal_approx(wall.health_fraction(), 1.0))

	# MID-WALK: shatter the furniture and the thing that steps out is a different channel. The
	# body must not stay pinned on a wall that no longer holds it.
	walker.channel = &"spirit"
	frames = 0
	while walker.state == LaneAgent.State.BLOCKED and frames < FRAME_BUDGET:
		await get_tree().process_frame
		frames += 1
	_ok("a body that changes channel mid-walk stops fighting a wall it can now pass",
		walker.state != LaneAgent.State.BLOCKED, "%s after %d frames" % [walker.state, frames])

	# A tower whose damage type is useless against half the wave must not point at that half.
	var kinetic := TDTurret.new()
	kinetic.blocks = false
	kinetic.fire_range = 60.0
	kinetic.fire_height = -1.0
	kinetic.fire_damage = 0.0
	kinetic.targets = [&"object"] as Array[StringName]
	f.add_child(kinetic)
	kinetic.global_position = Vector3(0.0, 0.0, -10.0)
	walker.channel = &"object"
	await _frames(4)
	_ok("a kinetic tower only ever aims at what it can hurt",
		kinetic.current_target() == walker, str(kinetic.current_target()))
	walker.channel = &"spirit"
	await _frames(4)
	_ok("and holds no target at all when the whole wave is immune",
		kinetic.current_target() == null, str(kinetic.current_target()))

	# The forecast has to agree with the walls about WHO is stopped, or it reports a lane as shut
	# while spirits are walking down it.
	var kinetic_view := _threat(f)
	kinetic_view.channel = &"object"
	var spirit_view := _threat(f)
	spirit_view.channel = &"spirit"
	await _frames(4)
	_ok("the forecast for what the wall stops sees a guarded lane",
		kinetic_view.open_from(0) > TDThreat.FULLY_OPEN, str(kinetic_view.open_from(0)))
	_ok("and the forecast for what it does not sees an open one",
		is_equal_approx(spirit_view.open_from(0), TDThreat.FULLY_OPEN),
		str(spirit_view.open_from(0)))

	_ok("the objective is still standing through all of that", not rig.is_destroyed())
	f.queue_free()


# ------------------------------------------------------------------------ two purses

## A second currency is what stops a defense being one spending queue: income and spending become
## two shapes, and a line that only earns one of them cannot buy the half it is missing.
func _test_currencies() -> void:
	var f := _field()
	var b := TDBuilder.new()
	b.require_lane = false
	b.min_spacing = 0.0
	f.add_child(b)

	b.set_balance(&"scrap", 100.0)
	b.set_balance(&"goo", 30.0)
	_ok("each purse is its own", b.balance(&"scrap") == 100.0 and b.balance(&"goo") == 30.0)
	# `resources` is a projection of the default purse, so every caller written before currencies
	# existed keeps working against exactly the number it always meant.
	b.resources = 55.0
	_ok("the old single number is the default purse",
		b.resources == 55.0 and b.balance(TDBuilder.MAIN) == 55.0, str(b.wallet))

	var kinetic := b.add_entry(&"wall", "Wall", 60.0,
		func() -> TDDamageable: return TDBlocker.new(),
		Callable(), 0, false, PackedFloat32Array([40.0]), &"scrap")
	var energy := b.add_entry(&"ward", "Ward", 70.0,
		func() -> TDDamageable: return TDBlocker.new(),
		Callable(), 0, false, PackedFloat32Array(), &"goo")
	_ok("affordability is asked of the entry's OWN purse",
		b.can_afford(kinetic) and not b.can_afford(energy),
		"scrap %.0f, goo %.0f" % [b.balance(&"scrap"), b.balance(&"goo")])

	b.select(kinetic)
	var built := b.place(Vector3(0.0, 0.0, -6.0))
	_ok("building takes it out of that purse and no other", built != null
		and b.balance(&"scrap") == 40.0 and b.balance(&"goo") == 30.0,
		"scrap %.0f, goo %.0f" % [b.balance(&"scrap"), b.balance(&"goo")])
	_ok("and the item remembers what it was bought with",
		TDBuilder.currency_paid(built) == &"scrap")

	# Refunds go back where the money came from. Otherwise the cheapest exploit in the game is
	# buying in the plentiful currency and scrapping for the scarce one.
	b.refund_fraction = 0.5
	var back := b.refund(built)
	_ok("a refund pays back into the purse it came out of", back == 30.0
		and b.balance(&"scrap") == 70.0 and b.balance(&"goo") == 30.0,
		"scrap %.0f, goo %.0f" % [b.balance(&"scrap"), b.balance(&"goo")])

	b.set_balance(&"goo", 200.0)
	b.select(energy)
	var ward := b.place(Vector3(0.0, 0.0, -12.0))
	_ok("the other purse buys the other half", ward != null and b.balance(&"goo") == 130.0,
		str(b.balance(&"goo")))
	f.queue_free()
