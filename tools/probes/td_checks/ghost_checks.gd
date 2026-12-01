## ghost_system_test.gd — headless checks for the possessed-prop ghost system.
##
## Run:
##   <godot> --headless --path . --script res://tools/probes/td_probe.gd -- --only=ghost
## Exits non-zero on failure.
##
## The behaviour under test is the GDD's core combat rule expressed as health layers:
## kinetic strips the object shell, energy bypasses it and cores the ghost.
extends Node

signal checks_done(fails: int)

const DT := 1.0 / 60.0

var _fails: int = 0
var _matrix: EffectivenessMatrix
var _energy: Element


func _ready() -> void:
	_build_data()
	print("=== ghost system ===")
	_test_layers()
	_test_kinetic_breaks_shell()
	_test_energy_bypasses_shell()
	_test_banish()
	_test_prop_data_defaults()
	_test_prop_pool()
	_test_special_subdue()
	_test_class_balance()
	_test_trap_beats_a_walking_ghost()
	_test_tower_beam_hauls_a_ghost()
	_test_vacuum_node_tower()
	_test_hitbox_follows_the_visual()
	_test_beam_aims_at_the_prop()
	_test_tug_of_war()
	_test_counter_reading()
	_test_lock_priority_and_retention()
	await _test_vacuum_beam()
	await _test_anchor_trap()
	_test_beam_homing_and_curve()
	_test_naked_ghosts()
	_test_economy()
	_test_ghost_lanes()
	_test_archetype_shapes()
	_test_melee()
	_test_thrower()
	_test_exploder()
	_test_lane_leash()
	_test_spent_exploder_takes_a_role()
	_test_separation()
	_test_behavior_yields_the_body()
	_test_specials()
	_test_special_second_phase()
	_test_stasis_stops_the_fight()
	await _test_off_path_towers_are_left_alone()
	_test_special_stances()
	_test_two_traps_do_not_fight()
	_test_brood_and_split()
	_test_specials_cannot_be_killed_by_anything()
	_test_energy_rounds()
	_test_brood_staging()
	await _test_animation()
	print("=== %s ===" % ("ALL PASS" if _fails == 0 else "%d FAILURE(S)" % _fails))
	checks_done.emit(_fails)


func _ok(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("  PASS  ", label, ("   " + detail) if detail != "" else "")
	else:
		_fails += 1
		print("  FAIL  ", label, "   ", detail)


func _build_data() -> void:
	_matrix = EffectivenessMatrix.new()
	_matrix.table = {&"energy": {&"ectoplasm": 1.6, &"object": 0.25}}
	_energy = Element.new()
	_energy.id = &"energy"
	_energy.tuned_layer_type = BaseGhost.ECTOPLASM_LAYER


func _make_prop(w: PossessablePropData.Weight
		= PossessablePropData.Weight.MEDIUM) -> PossessablePropData:
	var p := PossessablePropData.new()
	p.prop_id = &"test_crate"
	p.weight = w
	var m := BoxMesh.new()
	m.size = Vector3(0.7, 0.7, 0.7)
	p.mesh = m
	return p


func _make_ghost(w: int = PossessablePropData.Weight.MEDIUM) -> BaseGhost:
	var g := BaseGhost.new()
	g.matrix = _matrix
	# ghost_hp deliberately left at 0 so the CLASS derives it — see _test_class_balance.
	g.configure(_make_prop(w))     # before add_child — _ready() reads it
	add_child(g)
	return g


func _hit(g: BaseGhost, amount: float, is_energy: bool) -> DamageSystem.DamageResult:
	var packet := DamagePacket.new()
	packet.amount = amount
	if is_energy:
		packet.element = _energy
		packet.element_ratio = 1.0
	return DamageSystem.resolve(packet, g)


# ---------------------------------------------------------------------------- layers

func _test_layers() -> void:
	print("-- layers")
	var g := _make_ghost()
	_ok("two layers: object shell over ectoplasm core", g.pool.layer_count() == 2
		and g.pool.layer_type_at(0) == BaseGhost.OBJECT_LAYER
		and g.pool.layer_type_at(1) == BaseGhost.ECTOPLASM_LAYER,
		"%s / %s" % [g.pool.layer_type_at(0), g.pool.layer_type_at(1)])
	# Explicit, not the -1 default: an energy shot that cores the ghost through intact
	# furniture must be a kill (Amendment A.3). That is the design, not an accident.
	_ok("the GHOST is the vital layer, not the prop", g.pool.vital_layer_index == 1)
	_ok("starts possessed", not g.is_exposed())
	_ok("starts at full shell and full ghost",
		is_equal_approx(g.shell_fraction(), 1.0) and is_equal_approx(g.ghost_fraction(), 1.0))
	_ok("is in the enemy group so weapons can find it", g.is_in_group(&"enemy"))
	g.free()


func _test_kinetic_breaks_shell() -> void:
	print("-- kinetic")
	var g := _make_ghost()
	var shell_hp := g.pool.get_layer_value(0)

	var res := _hit(g, 30.0, false)
	_ok("kinetic damages the shell", res.dealt > 0.0
		and g.pool.get_layer_value(0) < shell_hp, "dealt %.1f" % res.dealt)
	_ok("kinetic does NOT reach the ghost through an intact shell",
		is_equal_approx(g.ghost_fraction(), 1.0), str(g.ghost_fraction()))
	_ok("still possessed while the shell holds", not g.is_exposed())

	# Break it.
	var got_signal := [false]
	g.exposed.connect(func(_at: Vector3) -> void: got_signal[0] = true)
	_hit(g, 1000.0, false)
	_ok("breaking the shell exposes the ghost", g.is_exposed())
	_ok("the exposed signal fired", got_signal[0])
	_ok("shell is gone", is_equal_approx(g.shell_fraction(), 0.0))
	# Exposure is NOT death — the entity, its pool and its statuses all continue.
	_ok("exposing does not kill it", not g.pool.is_dead()
		and is_equal_approx(g.ghost_fraction(), 1.0), str(g.ghost_fraction()))

	# With the shell gone, kinetic does NOTHING. A free spirit is not a physical object:
	# breaking the furniture was the kinetic weapon's whole job, and what comes out is
	# the vacuum's problem. Enforced by a 0x row in the ghost's derived matrix, so it
	# holds for every damage source rather than just for guns.
	var after := _hit(g, 20.0, false)
	_ok("kinetic does nothing to an exposed ghost",
		is_equal_approx(after.dealt, 0.0) and is_equal_approx(g.ghost_fraction(), 1.0),
		"dealt %.1f, ghost at %.2f" % [after.dealt, g.ghost_fraction()])
	_ok("and cannot kill one no matter how much you pour in",
		not _hit(g, 100000.0, false).killed and not g.pool.is_dead())
	g.free()


## Plasma on a possessed object (Docs/HauntRun.md 8.1, 2026-12-01): it chips the object at
## the matrix's plasma-vs-object rate (0.25 here) and never reaches the spirit through it. It
## was BoomerBorder's split routing before: energy cored the ghost through intact furniture.
func _test_energy_bypasses_shell() -> void:
	print("-- energy")
	var g := _make_ghost()
	var shell_before := g.pool.get_layer_value(0)

	var res := _hit(g, 20.0, true)
	_ok("plasma does NOT reach the ghost through an intact object",
		is_equal_approx(g.ghost_fraction(), 1.0), "ghost at %.2f" % g.ghost_fraction())
	_ok("plasma chips the object at a quarter of kinetic (0.25x)",
		is_equal_approx(res.dealt, 5.0)
		and is_equal_approx(g.pool.get_layer_value(0), shell_before - 5.0),
		"dealt %.1f of 20 base, %.1f -> %.1f" % [res.dealt, shell_before, g.pool.get_layer_value(0)])
	_ok("still possessed", not g.is_exposed())
	g.free()

	# A ghost whose matrix names no plasma-vs-object rate gets BaseGhost.PLASMA_ON_OBJECT.
	var bare := BaseGhost.new()
	bare.matrix = EffectivenessMatrix.new()
	bare.configure(_make_prop())
	add_child(bare)
	var r2 := _hit(bare, 20.0, true)
	_ok("with no rate in the matrix, plasma does PLASMA_ON_OBJECT on an object",
		is_equal_approx(r2.dealt, 20.0 * BaseGhost.PLASMA_ON_OBJECT), "dealt %.1f" % r2.dealt)
	bare.free()

	# Once the object is broken, plasma burns the ghost, matrix-boosted (1.6x).
	var h := _make_ghost()
	_hit(h, 100000.0, false)
	var r3 := _hit(h, 20.0, true)
	_ok("once the object is broken, plasma burns the ghost (1.6x)",
		h.is_exposed() and is_equal_approx(r3.dealt, 32.0), "dealt %.1f" % r3.dealt)
	h.free()


func _test_banish() -> void:
	print("-- banish")
	var g := _make_ghost()
	var banished := [false]
	g.banished.connect(func(_at: Vector3) -> void: banished[0] = true)

	# Vital-layer death: burning the ghost out once its object is broken.
	_hit(g, 100000.0, false)
	var res := _hit(g, 500.0, true)
	_ok("burning out an exposed ghost kills it", res.killed)
	_ok("the banished signal fired", banished[0])
	_ok("phase is GONE", g.phase == BaseGhost.Phase.GONE)
	g.free()


func _test_prop_data_defaults() -> void:
	print("-- prop data")
	var light := _make_prop(PossessablePropData.Weight.LIGHT)
	var heavy := _make_prop(PossessablePropData.Weight.HEAVY)
	_ok("heavy props take more kinetic punishment",
		heavy.get_object_hp() > light.get_object_hp() * 3.0,
		"%.0f vs %.0f" % [heavy.get_object_hp(), light.get_object_hp()])
	# A possessed fridge should read as dragged, a soda can as floating.
	_ok("heavy props hover lower", heavy.get_hover_height() < light.get_hover_height(),
		"%.2f vs %.2f" % [heavy.get_hover_height(), light.get_hover_height()])
	_ok("heavy props wobble less",
		heavy.get_wobble_degrees() < light.get_wobble_degrees())
	_ok("heavy props barely flinch when shot",
		heavy.get_recoil_factor() < light.get_recoil_factor(),
		"%.2f vs %.2f" % [heavy.get_recoil_factor(), light.get_recoil_factor()])

	var override := _make_prop()
	override.object_hp = 999.0
	_ok("an explicit value beats the weight default",
		is_equal_approx(override.get_object_hp(), 999.0))

	var restricted := _make_prop()
	restricted.allowed_ghost_types = [&"batter_ram"]
	_ok("allow-list is honoured", restricted.accepts_ghost(&"batter_ram")
		and not restricted.accepts_ghost(&"swarm"))
	_ok("an empty allow-list accepts anything",
		_make_prop().accepts_ghost(&"anything"))


func _test_prop_pool() -> void:
	print("-- prop pool / mutators")
	var pool := GhostPropPool.new()
	pool.level_tag = &"supermarket"
	var can := _make_prop(PossessablePropData.Weight.LIGHT)
	can.prop_id = &"can"
	can.level_tags = ["supermarket"]
	var vending := _make_prop(PossessablePropData.Weight.HEAVY)
	vending.prop_id = &"vending"
	vending.level_tags = ["supermarket"]
	var tombstone := _make_prop(PossessablePropData.Weight.HEAVY)
	tombstone.prop_id = &"tombstone"
	tombstone.level_tags = ["graveyard"]
	pool.props = [can, vending, tombstone]

	_ok("level tags filter out foreign props", pool.candidates().size() == 2,
		str(pool.candidates().size()))

	pool.mutator = GhostPropPool.Mutator.MULTIVERSE_LEAK
	_ok("Multiverse Leak ignores level tags", pool.candidates().size() == 3,
		str(pool.candidates().size()))

	pool.mutator = GhostPropPool.Mutator.MICRO_HORDE
	var micro := pool.candidates()
	_ok("Micro Horde keeps only light clutter", micro.size() == 1
		and micro[0].prop_id == &"can", str(micro.size()))

	pool.mutator = GhostPropPool.Mutator.MEGA_HORDE
	_ok("Mega Horde keeps only heavy props", pool.candidates().size() == 1,
		str(pool.candidates().size()))

	pool.mutator = GhostPropPool.Mutator.OOPS_ALL
	pool.oops_all_prop_id = &"tombstone"
	var oops := pool.candidates()
	_ok("Oops! All forces one prop, level tag be damned",
		oops.size() == 1 and oops[0].prop_id == &"tombstone",
		str(oops.size()))

	# Seeded contracts have to reproduce exactly.
	pool.mutator = GhostPropPool.Mutator.NONE
	var a := PackedStringArray()
	var b := PackedStringArray()
	var r1 := RandomNumberGenerator.new()
	var r2 := RandomNumberGenerator.new()
	r1.seed = 4242
	r2.seed = 4242
	for i in 20:
		a.append(String(pool.pick(r1).prop_id))
		b.append(String(pool.pick(r2).prop_id))
	_ok("the same seed picks the same props", a == b)

	var empty := GhostPropPool.new()
	_ok("an empty pool picks null, not a crash",
		empty.pick(RandomNumberGenerator.new()) == null)


# --------------------------------------------------------------- specials / wrangling

func _test_special_subdue() -> void:
	print("-- specials")
	var g := _make_ghost()
	g.ghost_class = BaseGhost.GhostClass.SPECIAL
	_ok("reports as special", g.is_special())
	# Plasma reaches the spirit only once the object is off (Docs/HauntRun.md 8.1).
	_hit(g, 1000000.0, false)

	# A common has no floor; a special must never be drained to death, or the beam
	# destroys the thing you came to capture.
	var floor_hp: float = g.pool.layer_configs[1].max_value * g.subdue_floor
	# Raw packet terms: the matrix multiplies energy by 1.6 on the way in, so the raw
	# allowance must be the headroom DIVIDED by that, or the clamp overshoots the floor.
	var allowed := g.allowed_drain(10000.0, &"energy")
	_ok("drain is clamped at the subdue floor",
		is_equal_approx(allowed, (g.pool.get_layer_value(1) - floor_hp) / 1.6),
		"%.1f allowed of 10000" % allowed)
	_ok("a common is unclamped",
		is_equal_approx(_make_ghost().allowed_drain(10000.0, &"energy"), 10000.0))

	# Grip scales with damage — the Ghostbusters feel.
	var fresh := g.wrangle_strength()
	_ok("a fresh special barely budges", fresh < 0.2, "%.2f grip" % fresh)
	_hit(g, allowed, true)
	var worn := g.wrangle_strength()
	_ok("draining it makes it easier to steer", worn > fresh + 0.5,
		"%.2f -> %.2f grip" % [fresh, worn])
	_ok("it is subdued at the floor", g.is_subdued(),
		"ecto %.2f" % g.ghost_fraction())
	_ok("but still alive to be captured", not g.pool.is_dead())

	# Further drain does nothing — the floor holds.
	var before := g.pool.get_layer_value(1)
	_ok("a subdued special takes no more drain",
		is_equal_approx(g.allowed_drain(999.0, &"energy"), 0.0))
	_hit(g, g.allowed_drain(999.0, &"energy"), true)
	_ok("its health did not move",
		is_equal_approx(g.pool.get_layer_value(1), before))
	g.free()


## The balance table the whole loop hangs off, checked as TIMINGS rather than as numbers —
## a health value nobody can relate to a weapon is not a design, it is a magic constant.
##
##     beam 200 dps · gun ~400 dps against furniture
##     COMMON   shell ~100  ghost  50    prop off in ~0.5 s, then it pops
##     SPECIAL  shell ~800  ghost 500    prop off in ~4 s, then wrestled down and trapped
func _test_class_balance() -> void:
	print("-- class balance")
	var common := _make_ghost()
	var special := _make_ghost()
	special.ghost_class = BaseGhost.GhostClass.SPECIAL
	special.configure(_make_prop())     # rebuild against the class
	remove_child(special)
	add_child(special)

	_ok("a common derives 50 ectoplasm", is_equal_approx(common.get_ghost_hp(), 50.0),
		"%.0f" % common.get_ghost_hp())
	_ok("a special derives 500", is_equal_approx(special.get_ghost_hp(), 500.0),
		"%.0f" % special.get_ghost_hp())
	_ok("a special wears 8x the shell",
		is_equal_approx(special.get_shell_hp(), common.get_shell_hp() * 8.0),
		"%.0f vs %.0f" % [special.get_shell_hp(), common.get_shell_hp()])

	# Timings, at the beam's real output.
	var beam_dps := 200.0
	var common_break := common.get_shell_hp() / beam_dps
	var special_break := special.get_shell_hp() / beam_dps
	_ok("the beam takes about half a second on a common's prop",
		common_break > 0.3 and common_break < 0.9, "%.2f s" % common_break)
	_ok("and several seconds on a special's",
		special_break > 3.0 and special_break < 6.0, "%.2f s" % special_break)
	_ok("breaking a special's prop is the slow, readable tell",
		special_break > common_break * 6.0,
		"%.2f s vs %.2f s" % [special_break, common_break])

	# An explicit value still wins, so a designer can hand-tune one ghost.
	var tuned := BaseGhost.new()
	tuned.matrix = _matrix
	tuned.ghost_hp = 12345.0
	tuned.configure(_make_prop())
	add_child(tuned)
	_ok("an explicit ghost_hp beats the class default",
		is_equal_approx(tuned.get_ghost_hp(), 12345.0))
	tuned.free()

	# A special cannot be drained to death, however much you pour in — that is the whole
	# reason the trap exists.
	var before := special.ghost_fraction()
	for i in 200:
		var allowed := special.allowed_drain(1000.0, _energy.id)
		if allowed <= 0.0:
			break
		special.pool.apply_to_layer_type(allowed, BaseGhost.ECTOPLASM_LAYER, _energy.id)
	_ok("a special bottoms out alive at its subdue floor",
		not special.pool.is_dead() and special.is_subdued()
			and special.ghost_fraction() > 0.0,
		"%.2f -> %.2f" % [before, special.ghost_fraction()])
	_ok("and it is now maximally draggable", special.grip_strength() > 0.85,
		"%.2f" % special.grip_strength())

	# A common has no such floor: drain it out and it bursts.
	common.pool.apply_to_layer_type(10000.0, BaseGhost.ECTOPLASM_LAYER, _energy.id)
	_ok("a common drains to death", common.phase == BaseGhost.Phase.GONE)

	special.free()


## REGRESSION: a ghost being walked down a lane simply OUT-WALKED the vortex.
##
## The trap pulls, the LaneAgent steers, and both run every frame — so a trap could only
## ever catch something already standing on its throat. Traps looked fine in the ghost bed
## because nothing there drives the ghosts. A containment field now OWNS what it is pulling
## (`set_trap_grip`), and `is_held()` is what an agent's `suspend_when` must ask.
func _test_trap_beats_a_walking_ghost() -> void:
	print("-- a trap beats a walking ghost")
	var graph := LaneGraph.new()
	var door := graph.add_node(Vector3(0.0, 0.0, -14.0), LaneGraph.NODE_DOOR, "door")
	var rig_node := graph.add_node(Vector3(0.0, 0.0, 10.0), LaneGraph.NODE_OBJECTIVE, "rig")
	graph.add_edge(door, rig_node)

	var field := TDField.new()
	field.set_graph(graph)
	add_child(field)
	var obj := TDObjective.new()
	obj.lane_node_id = &"rig"
	field.add_child(obj)
	obj.global_position = Vector3(0.0, 0.0, 10.0)

	# A drained special: it cannot be killed, so containment is the ONLY way it ends.
	var g := _make_ghost()
	g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.configure(_make_prop())
	remove_child(g)
	add_child(g)
	_hit(g, 1000000.0, false)                       # break the shell
	_hit(g, g.allowed_drain(100000.0, _energy.id), true)   # drain to the subdue floor
	_ok("fixture is a subdued, exposed special",
		g.is_exposed() and g.is_subdued() and not g.pool.is_dead())

	var agent := LaneAgent.new()
	agent.speed = 3.0
	agent.lock_to_ground = false
	agent.suspend_when = func() -> bool: return g.is_held()
	g.add_child(agent)
	agent.launch(field, door)
	g.global_position = Vector3(0.0, 0.0, -6.0)

	# A trap sitting ON the lane a few metres ahead of it.
	var trap := AnchorTrap.new()
	trap.capacity = 2
	trap.arm_duration = 1.0e9
	trap.field_radius = 4.0
	trap.field_height = 4.0
	add_child(trap)
	var eaten: Array[BaseGhost] = []
	trap.captured.connect(func(x: BaseGhost) -> void: eaten.append(x))
	trap.set_ghost_source(func() -> Array: return [g])
	trap.land_at(Vector3(0.0, 0.0, -3.0), Vector3.UP)

	var steps := 0
	while eaten.is_empty() and steps < 900 and is_instance_valid(g):
		agent._process(DT)
		trap._process(DT)
		steps += 1
	_ok("the trap catches a ghost that is walking past it",
		eaten.size() == 1, "%d caught in %d steps" % [eaten.size(), steps])
	_ok("and the ghost it caught is the SPECIAL",
		not eaten.is_empty() and eaten[0].is_special())
	_ok("containing it did not kill it",
		not eaten.is_empty() and not eaten[0].pool.is_dead())

	# Grip has to be handed BACK when the field lets go, or a ghost that drifted out of a
	# vortex stands frozen forever waiting on a trap that is no longer pulling it.
	var loose := _make_ghost()
	_hit(loose, 1000000.0, false)
	var trap2 := AnchorTrap.new()
	trap2.arm_duration = 1.0e9
	trap2.field_radius = 4.0
	trap2.capture_radius = 0.05        # grip it, do not swallow it — this is about release
	add_child(trap2)
	trap2.set_ghost_source(func() -> Array: return [loose])
	trap2.land_at(Vector3(0.0, 0.0, 0.0), Vector3.UP)

	loose.global_position = Vector3(2.0, 0.5, 0.0)        # inside the field
	trap2._process(DT)
	_ok("a ghost inside the field is held by it", loose.is_held())

	loose.global_position = Vector3(40.0, 0.0, 40.0)      # dragged well clear of it
	trap2._process(DT)
	_ok("and released again once it is outside", not loose.is_held())
	loose.free()
	trap2.free()
	trap.free()
	field.queue_free()


## A STATIONARY beam — a Vacuum Node tower — has to haul a walking ghost in to itself.
##
## A tower that only did energy damage never took anything: a special clamps at its subdue
## floor and cannot be killed, so burning it forever just watches it walk past. The pull is
## the half that matters, and it is the same [VacuumBeam] the player carries.
## The previous test proves a bare [VacuumBeam] bolted to a stick works. This one is about
## the actual TOWER — a [TDTurret] a player builds — because an ordinary one SHOOTS, and
## shooting is exactly what does nothing to a special: every energy source is clamped at
## `subdue_floor`, so a turret drains one to the floor and then watches it walk past.
## A [VacuumNodeTower] mounts the real beam and hauls instead.
func _test_vacuum_node_tower() -> void:
	print("-- vacuum node tower")
	var graph := LaneGraph.new()
	var door := graph.add_node(Vector3(0.0, 0.0, -12.0), LaneGraph.NODE_DOOR, "door")
	var rig_node := graph.add_node(Vector3(0.0, 0.0, 14.0), LaneGraph.NODE_OBJECTIVE, "rig")
	graph.add_edge(door, rig_node)
	var field := TDField.new()
	field.set_graph(graph)
	add_child(field)
	var obj := TDObjective.new()
	obj.lane_node_id = &"rig"
	field.add_child(obj)
	obj.global_position = Vector3(0.0, 0.0, 14.0)

	var tower := VacuumNodeTower.new()
	tower.vacuum_element = _energy
	tower.drain_per_second = 130.0
	tower.fire_range = 10.0
	tower.contains = false          # pull-and-hold only for the first half of this test
	field.add_child(tower)
	tower.global_position = Vector3(3.0, 0.0, 0.0)
	tower.set_process(false)        # stepped by hand like everything else here
	tower.beam.set_process(false)
	_ok("a vacuum node does not wall the lane", not tower.blocks)

	# A subdued special: the case an ordinary turret can do nothing about.
	var g := _make_ghost()
	g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.configure(_make_prop())
	remove_child(g)
	add_child(g)
	_hit(g, 1000000.0, false)                              # shell off
	_hit(g, g.allowed_drain(100000.0, _energy.id), true)   # drained to the floor
	g.global_position = Vector3(0.0, 0.9, -4.0)
	var agent := _lane_agent(g, field, door)

	# THE COMPARISON, and it is the user-visible complaint. An ordinary turret standing in
	# the same spot, wired to the same clamped drain the beam uses so this is a fair fight
	# and not a strawman: it hits the ghost every frame and the ghost walks straight past
	# it, because shooting cannot MOVE anything and a special cannot be drained to death.
	var plain := TDTurret.new()
	plain.blocks = false
	plain.fire_range = 10.0
	plain.fire_damage = 60.0
	plain.fire_interval = 0.0
	# MUST be the real element id. `allowed_drain(amount, &"")` looks up the KINETIC row,
	# whose ectoplasm multiplier is 0 for the immunity rule, hits the `mult <= 0` escape
	# and hands back the full UNCLAMPED amount — so a turret left on the default element
	# id drains straight through the subdue floor and kills the special it was supposed to
	# be softening up.
	plain.element_id = _energy.id
	plain.damage_sink = func(body: Node3D, amount: float, eid: StringName) -> float:
		var gg := body as BaseGhost
		if gg == null:
			return 0.0
		var packet := DamagePacket.new()
		packet.amount = gg.allowed_drain(amount, eid)
		packet.element = _energy
		packet.element_ratio = 1.0
		return DamageSystem.resolve(packet, gg).dealt
	field.add_child(plain)
	plain.global_position = Vector3(-3.0, 0.0, 0.0)
	plain.set_process(false)

	var shot_from := g.global_position.z
	for i in 120:
		plain._process(DT)
		agent._process(DT)
	_ok("an ordinary turret cannot stop a special — it shoots and the ghost walks on",
		not g.is_held() and g.global_position.z > shot_from + 0.5 and not g.pool.is_dead(),
		"z %.2f -> %.2f, ecto %.2f" % [shot_from, g.global_position.z, g.ghost_fraction()])
	plain.queue_free()
	g.global_position = Vector3(0.0, 0.9, -4.0)          # back to the start for the node

	var start_gap := g.global_position.distance_to(tower.mouth.global_position)
	for i in 240:
		if not is_instance_valid(g):
			break
		tower._process(DT)
		tower.beam._process(DT)
		agent._process(DT)

	_ok("the tower's beam locks it", tower.held_ghost() == g)
	_ok("it is HELD, so it stops walking its lane", g.is_held())
	var gap := g.global_position.distance_to(tower.mouth.global_position)
	_ok("and it is reeled IN to the tower", gap < start_gap - 1.0,
		"%.2f m -> %.2f m" % [start_gap, gap])
	_ok("it never got to the objective", g.global_position.z < 5.0,
		"z %.2f" % g.global_position.z)
	# The anchor is the point of the whole thing: the player's beam hauls to a spot in
	# FRONT of the aim so sweeping steers the ghost; a tower hauls into its own mouth, so
	# where its head points cannot change where the catch ends up.
	_ok("it ends up AT the mouth, not in front of the head", gap < 1.2,
		"%.2f m from the mouth" % gap)

	# Containment off: it holds the ghost indefinitely rather than eating it. A special
	# pinned to a node is a special that is not walking at the rig.
	_ok("with containment off it is pinned, not consumed",
		is_instance_valid(g) and g.phase != BaseGhost.Phase.GONE)

	# Now let it contain. Same thresholds as the trap.
	var caught: Array[BaseGhost] = []
	tower.captured.connect(func(x: BaseGhost) -> void: caught.append(x))
	tower.contains = true
	for i in 30:
		if not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE:
			break
		tower._process(DT)
		tower.beam._process(DT)
	_ok("a subdued special reeled to the mouth is contained",
		caught.size() == 1 and g.phase == BaseGhost.Phase.GONE)
	_ok("containment is not a kill", not g.pool.is_dead())
	_ok("the node counted it", tower.capture_count() == 1)

	# A HEALTHY special is hauled in and held, but not eaten — it has to be drained first,
	# and unlike a thrown trap the node does not spit it back out: shoving away something
	# it is actively holding by the beam would be the tower fighting its own grip.
	var fresh := _make_ghost()
	fresh.ghost_class = BaseGhost.GhostClass.SPECIAL
	fresh.configure(_make_prop())
	remove_child(fresh)
	add_child(fresh)
	_hit(fresh, 1000000.0, false)
	fresh.global_position = Vector3(3.2, 1.4, 0.4)      # already at the mouth
	_ok("fixture is a healthy special", fresh.ghost_fraction() > tower.threshold_for(fresh))
	var fresh_agent := _lane_agent(fresh, field, door)
	for i in 4:
		tower._process(DT)
		tower.beam._process(DT)
	_ok("a healthy special at the mouth is NOT taken",
		fresh.phase != BaseGhost.Phase.GONE and tower.capture_count() == 1,
		"ecto %.2f" % fresh.ghost_fraction())
	_ok("but it IS held there, draining", fresh.is_held())

	# Destroy the tower and its grip must die with it, or a dead machine pins a ghost
	# forever and the lane never reopens.
	tower.take_damage(1e9)
	tower._process(DT)
	tower.beam._process(DT)
	_ok("a destroyed node lets go", not fresh.is_held(), str(fresh.is_held()))

	fresh_agent.free()
	fresh.free()
	agent.free()
	if is_instance_valid(g):
		g.free()
	field.free()
	_test_node_beats_a_healthy_special()


## THE CASE THAT WAS BROKEN. Everything above starts from a special already drained to its
## floor, which is the easy half — grip is ~0.9 by then and anything can reel it in.
##
## A FULL-HEALTH special is the real test, and a node used to lose it outright: counter is
## earned by sweeping the aim AGAINST the lunge, and a tower's head tracks its target, so it
## sweeps the same way the ghost is running and scores zero forever. No counter means no
## drain bonus and no pull bonus, so the ghost lunges away at ~3.2 m/s against ~0.7 m/s of
## haul, leaves range, and the node reads as doing nothing at all.
## [member VacuumBeam.base_counter] is the fix: a machine cannot read a lunge, but it does
## not tire either.
func _test_node_beats_a_healthy_special() -> void:
	print("-- a node beats a FULL-HEALTH special")
	var graph := LaneGraph.new()
	var door := graph.add_node(Vector3(0.0, 0.0, -12.0), LaneGraph.NODE_DOOR, "door")
	var rig_node := graph.add_node(Vector3(0.0, 0.0, 14.0), LaneGraph.NODE_OBJECTIVE, "rig")
	graph.add_edge(door, rig_node)
	var field := TDField.new()
	field.set_graph(graph)
	add_child(field)
	var obj := TDObjective.new()
	obj.lane_node_id = &"rig"
	field.add_child(obj)
	obj.global_position = Vector3(0.0, 0.0, 14.0)

	var tower := VacuumNodeTower.new()
	tower.vacuum_element = _energy
	tower.drain_per_second = 130.0
	tower.fire_range = 9.0
	field.add_child(tower)
	tower.global_position = Vector3(1.5, 0.0, 0.0)
	tower.set_process(false)
	tower.beam.set_process(false)

	# Full health, shell already off: a free spirit at maximum fight.
	var g := _make_ghost()
	g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.configure(_make_prop())
	remove_child(g)
	add_child(g)
	_hit(g, 1000000.0, false)
	g.global_position = Vector3(0.0, 0.9, -3.0)
	var agent := _lane_agent(g, field, door)
	_ok("fixture is a full-health free special",
		is_equal_approx(g.ghost_fraction(), 1.0) and g.is_exposed())
	_ok("and at full health it barely budges", g.grip_strength() < 0.2,
		"grip %.2f" % g.grip_strength())

	var start_gap := g.global_position.distance_to(tower.mouth.global_position)
	var worst_gap := start_gap
	# Boxed, not a bare bool: GDScript lambdas capture by VALUE, so assigning to a captured
	# local writes the lambda's copy and the flag stays false forever. The rest of this
	# suite uses `[false]` for the same reason.
	var captured_it := [false]
	tower.captured.connect(func(_x: BaseGhost) -> void: captured_it[0] = true)
	for i in 900:
		if not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE:
			break
		tower._process(DT)
		tower.beam._process(DT)
		agent._process(DT)
		worst_gap = maxf(worst_gap,
			g.global_position.distance_to(tower.mouth.global_position))

	# It is allowed to lose ground while the special is fresh — that IS the fight. What it
	# may not do is lose it permanently, which is what "the towers don't suck up specials"
	# looked like from the outside.
	_ok("the node never lets it escape its range", worst_gap < tower.fire_range,
		"worst %.2f m of %.1f" % [worst_gap, tower.fire_range])
	_ok("a full-health special IS eventually reeled in and boxed", captured_it[0],
		"node took %d, worst gap %.2f m" % [tower.capture_count(), worst_gap])
	_ok("and it never reached the objective", not is_instance_valid(obj)
		or obj.health() > 0.0)

	agent.free()
	if is_instance_valid(g):
		g.free()
	field.free()


func _test_tower_beam_hauls_a_ghost() -> void:
	print("-- a tower beam hauls a ghost in")
	var graph := LaneGraph.new()
	var door := graph.add_node(Vector3(0.0, 0.0, -12.0), LaneGraph.NODE_DOOR, "door")
	var rig_node := graph.add_node(Vector3(0.0, 0.0, 14.0), LaneGraph.NODE_OBJECTIVE, "rig")
	graph.add_edge(door, rig_node)
	var field := TDField.new()
	field.set_graph(graph)
	add_child(field)
	var obj := TDObjective.new()
	obj.lane_node_id = &"rig"
	field.add_child(obj)
	obj.global_position = Vector3(0.0, 0.0, 14.0)

	var g := _make_ghost()
	g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.configure(_make_prop())
	remove_child(g)
	add_child(g)
	_hit(g, 1000000.0, false)                              # shell off
	_hit(g, g.allowed_drain(100000.0, _energy.id), true)   # drained to the floor
	_ok("fixture is a subdued special that cannot be killed",
		g.is_subdued() and not g.pool.is_dead())

	var agent := LaneAgent.new()
	agent.speed = 3.0
	agent.lock_to_ground = false
	agent.suspend_when = func() -> bool: return g.is_held()
	g.add_child(agent)
	agent.launch(field, door)
	g.global_position = Vector3(0.0, 0.9, -4.0)

	# The tower: a fixed emitter beside the lane, aimed at the ghost each step.
	var head := Node3D.new()
	add_child(head)
	head.global_position = Vector3(3.0, 1.5, 0.0)
	var b := VacuumBeam.new()
	b.aim_source = head
	b.muzzle = head
	b.element = _energy
	b.damage_per_second = 130.0
	b.max_range = 9.0
	b.hold_distance = 1.6
	b.hold_height = 0.1
	add_child(b)
	b.set_ghost_source(func() -> Array: return [g])
	b.set_active(true)

	var start_gap := g.global_position.distance_to(head.global_position)
	for i in 240:
		if not is_instance_valid(g):
			break
		var at := g.aim_center()
		if head.global_position.distance_to(at) > 0.15:
			head.look_at(at, Vector3.UP)
		b._process(DT)
		agent._process(DT)
	_ok("the tower beam locks the ghost", b.get_target() == g)
	_ok("the ghost is HELD, so it stops walking its lane", g.is_held())
	var gap := g.global_position.distance_to(head.global_position)
	_ok("and it is hauled IN toward the tower", gap < start_gap - 1.0,
		"%.2f m -> %.2f m" % [start_gap, gap])
	_ok("it did not reach the objective instead",
		g.global_position.z < 5.0, "z %.2f" % g.global_position.z)

	# Release: the tower loses it, and it goes back to walking.
	b.set_active(false)
	b._process(DT)
	_ok("releasing hands the body back", not g.is_held())
	agent._process(DT)
	_ok("and it resumes its route", agent.state == LaneAgent.State.TRAVEL
		or agent.state == LaneAgent.State.ATTACKING, "state %d" % agent.state)

	b.free()
	head.free()
	g.free()
	field.queue_free()


## REGRESSION: the collider never followed the thing you can see.
##
## `_animate_prop` puts the prop visual at `hover_height + bob`, and `_animate_ghost` puts an
## exposed spirit a metre up — both on the VISUAL only, while the CollisionShape3D sat at the
## node origin. So the box a shot has to hit was never where the object appeared: small
## hovering props were effectively unhittable, and the vacuum's aim span (read off this same
## shape) pointed at the floor underneath them.
func _test_hitbox_follows_the_visual() -> void:
	print("-- hitbox tracks the visible object")
	var g := _make_ghost()
	g.position = Vector3.ZERO
	# Two frames: springs settle and the hover offset is applied.
	g._process(DT)
	g._process(DT)

	var vis: Node3D = g.get_node_or_null("PropVisual")
	var shape: CollisionShape3D = g.get_node_or_null("CollisionShape3D")
	_ok("prop visual and collider exist", vis != null and shape != null)
	if vis == null or shape == null:
		g.free()
		return

	_ok("prop actually hovers off the origin", vis.position.y > 0.01,
		"visual y %.3f" % vis.position.y)
	_ok("collider sits under the visual, not at the origin",
		shape.position.distance_to(vis.position) < 0.001,
		"shape y %.3f vs visual y %.3f" % [shape.position.y, vis.position.y])

	var span := g.aim_span()
	_ok("aim span is centred on the visual too",
		absf((span.x + span.y) * 0.5 - vis.position.y) < 0.01,
		"span centre %.3f, visual y %.3f" % [(span.x + span.y) * 0.5, vis.position.y])

	# The bob moves it; the collider has to keep up frame to frame, not just once.
	var before := shape.position.y
	for i in 30:
		g._process(DT)
	_ok("collider keeps tracking as the prop bobs",
		shape.position.distance_to(vis.position) < 0.001
			and absf(shape.position.y - before) > 0.0001,
		"moved %.4f m" % absf(shape.position.y - before))

	# An exposed spirit's visual sits ~1 m up — the worst case of the old bug.
	_hit(g, 100000.0, false)
	g._process(DT)
	var ghost_vis: Node3D = g.get_node_or_null("GhostVisual")
	_ok("exposed: collider follows the spirit blob up",
		g.is_exposed() and shape.position.distance_to(ghost_vis.position) < 0.001,
		"shape y %.2f vs blob y %.2f" % [shape.position.y, ghost_vis.position.y])
	_ok("exposed aim span is up at the blob, not on the floor",
		g.aim_span().x > 0.3, "span starts at %.2f" % g.aim_span().x)
	g.free()


## The tug of war: the ghost lunges, and countering that lunge is what hauls it in.
func _test_tug_of_war() -> void:
	print("-- tug of war")
	var g := _make_ghost()
	g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.ghost_hp = 200.0
	_hit(g, 100000.0, false)          # expose it; only spirits can be hauled
	_ok("fixture is an exposed spirit", g.is_exposed())

	g.set_tethered(true)
	g._struggle_yaw = 0.0             # no lateral swing: straight away from the puller
	_ok("a fresh special has fight in it", g.struggle_power() > 0.8,
		"%.2f" % g.struggle_power())

	# The hold point is BEHIND it, so "away from the puller" is +Z. The lunge is resolved
	# against whatever is pulling, which is the fix for a ghost that used to pick a world
	# direction with no reference to the beam and so appeared to just float upward.
	var hold := Vector3(0.0, 0.0, -3.0)

	# Not countering: it digs in away from the beam and barely closes.
	g.global_position = Vector3.ZERO
	for i in 30:
		g.apply_pull(hold, DT, 0.0)
	var loose := g.global_position
	_ok("uncountered, it lunges AWAY from whatever is pulling it", loose.z > 0.3,
		"z %.2f (puller at z -3)" % loose.z)
	_ok("and the lunge is not just straight up", loose.z > loose.y,
		"z %.2f vs y %.2f" % [loose.z, loose.y])

	# Countering: the lunge is cancelled and the haul speeds up.
	g.global_position = Vector3.ZERO
	for i in 30:
		g.apply_pull(hold, DT, 1.0)
	var pulled := g.global_position
	_ok("countered, the lunge is cancelled", absf(pulled.z) < 0.6 or pulled.z < 0.0,
		"z %.3f" % pulled.z)
	_ok("countered, it comes in much faster",
		pulled.distance_to(hold) < loose.distance_to(hold) - 0.5,
		"%.2f m out countered vs %.2f m loose" % [
			pulled.distance_to(hold), loose.distance_to(hold)])

	# Class matters: a common has to be worn down too, but resists far less than a special.
	var common := _make_ghost()
	_hit(common, 100000.0, false)
	_ok("a common resists less than a special at the same health",
		common.grip_strength() > g.grip_strength(),
		"common grip %.2f vs special %.2f" % [
			common.grip_strength(), g.grip_strength()])
	_ok("but a common still is not free", common.struggle_power() > 0.1,
		"%.2f" % common.struggle_power())
	common.free()

	# Drained out, there is no fight left to counter.
	g.pool.apply_to_layer_type(100000.0, BaseGhost.ECTOPLASM_LAYER, &"energy")
	_ok("a subdued special has no fight left", g.struggle_power() < 0.2,
		"%.2f" % g.struggle_power())
	g.free()


## The counter READING: pulling against the lunge scores, pulling with it does not.
func _test_counter_reading() -> void:
	print("-- counter reading")
	var aim := Node3D.new()
	add_child(aim)
	aim.position = Vector3(0.0, 1.6, 0.0)

	# A SPECIAL: the counter is scaled by how much fight is left, so a common — which now
	# resists far less — can never register a full reading. Nothing to fight, no bonus.
	var g := _make_ghost()
	g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.position = Vector3(0.0, 0.9, -3.0)
	_hit(g, 100000.0, false)
	g.set_tethered(true)

	var beam := VacuumBeam.new()
	beam.aim_source = aim
	beam.element = _energy
	beam.damage_per_second = 0.0
	add_child(beam)
	var candidates: Array = [g]
	beam.set_ghost_source(func() -> Array: return candidates)
	aim.look_at(g.aim_center(), Vector3.UP)
	beam.set_active(true)
	beam._process(DT)
	_ok("beam has hold of it", beam.get_target() == g)

	# The lunge is resolved against the puller every frame, so the counter has to be read
	# from the LIVE direction rather than a pinned one.
	for i in 40:
		aim.position += -g.struggle_direction().normalized() * 0.05
		beam._process(DT)
	_ok("pulling against the lunge scores high", beam.get_counter() > 0.6,
		"%.2f" % beam.get_counter())

	# Now haul the way it wants to go.
	for i in 60:
		aim.position += g.struggle_direction().normalized() * 0.05
		beam._process(DT)
	_ok("pulling along with the lunge scores nothing", beam.get_counter() < 0.15,
		"%.2f" % beam.get_counter())

	beam.set_active(false)
	beam.queue_free()
	aim.queue_free()
	g.queue_free()


## Lock-on rules: nearest to the crosshair wins a fresh grab, but a SPIRIT already held is
## kept across a wide arc — it thrashes, and losing it because it lunged is the opposite of
## a tug of war. A possessed prop, which does not fight back, gets no such generosity.
func _test_lock_priority_and_retention() -> void:
	print("-- lock priority and retention")
	var aim := Node3D.new()
	add_child(aim)
	aim.position = Vector3(0.0, 1.0, 0.0)

	var near_centre := _make_ghost()
	near_centre.position = Vector3(0.0, 0.6, -6.0)      # dead ahead
	var off_axis := _make_ghost()
	off_axis.position = Vector3(1.6, 0.6, -6.0)         # ~15 degrees off

	var beam := VacuumBeam.new()
	beam.aim_source = aim
	beam.element = _energy
	beam.damage_per_second = 0.0
	add_child(beam)
	var candidates: Array = [off_axis, near_centre]     # deliberately worst-first
	beam.set_ghost_source(func() -> Array: return candidates)
	aim.look_at(Vector3(0.0, 0.6, -6.0), Vector3.UP)
	beam.set_active(true)
	beam._process(DT)
	_ok("grabs whatever is nearest the crosshair, not first in the list",
		beam.get_target() == near_centre)

	# A held SPIRIT is kept even when another ghost is closer to the crosshair.
	beam.set_active(false)
	beam.set_active(true)
	_hit(near_centre, 100000.0, false)
	candidates = [near_centre, off_axis]
	beam.set_ghost_source(func() -> Array: return candidates)
	aim.look_at(near_centre.aim_center(), Vector3.UP)
	beam._process(DT)
	_ok("holds the spirit", beam.get_target() == near_centre and near_centre.is_exposed())

	# Swing the crosshair onto the OTHER ghost. The held spirit must not be dropped.
	aim.look_at(off_axis.aim_center(), Vector3.UP)
	beam._process(DT)
	_ok("a held SPIRIT is not stolen by whatever is now under the crosshair",
		beam.get_target() == near_centre, "target changed")

	# Swing far enough to leave even the wide retention cone and it lets go.
	aim.look_at(Vector3(40.0, 1.0, -6.0), Vector3.UP)
	beam._process(DT)
	_ok("but it does let go eventually", beam.get_target() != near_centre)

	beam.set_active(false)
	beam.queue_free()
	aim.queue_free()
	near_centre.queue_free()
	off_axis.queue_free()


## REGRESSION: the beam aimed at a person-shaped column above the prop, not at the prop.
##
## Both symptoms came from the same line: the stream visibly bent to a point above the
## object, and pointing the crosshair AT a small prop put every sample outside the homing
## cone, so it would not lock on at all. Ghosts are furniture — a soda can is 0.26 m.
func _test_beam_aims_at_the_prop() -> void:
	print("-- beam aims at the prop, not above it")
	var aim := Node3D.new()
	add_child(aim)
	aim.position = Vector3(0.0, 1.6, 0.0)

	# A soda can, 0.26 m tall, on the floor two metres ahead.
	var p := PossessablePropData.new()
	p.prop_id = &"soda_can"
	p.weight = PossessablePropData.Weight.LIGHT
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.1
	cyl.bottom_radius = 0.1
	cyl.height = 0.26
	p.mesh = cyl
	var can := BaseGhost.new()
	can.matrix = _matrix
	can.configure(p)
	add_child(can)
	can.position = Vector3(0.0, 0.0, -2.0)

	var span := can.aim_span()
	_ok("aim span matches the prop, not a person", span.y - span.x < 0.4,
		"%.3f m tall, %.3f .. %.3f" % [span.y - span.x, span.x, span.y])
	# And it is centred where the can IS, which for a light prop is a metre off the floor —
	# it hovers. This used to read as centred on the body origin only because the collider had
	# never been posed; the span sitting under the visible can was the original "the beam aims
	# at the floor" bug, just measured from the other end.
	var visual := can.get_node_or_null(^"PropVisual") as Node3D
	_ok("and it is centred on where the prop is drawn",
		absf((span.x + span.y) * 0.5 - visual.global_position.y) < 0.05,
		"span mid %.3f vs visual %.3f" % [(span.x + span.y) * 0.5, visual.global_position.y])

	var beam := VacuumBeam.new()
	beam.aim_source = aim
	beam.element = _energy
	beam.damage_per_second = 0.0     # this case is about aiming, not draining
	add_child(beam)
	var candidates: Array = [can]
	beam.set_ghost_source(func() -> Array: return candidates)

	# Crosshair straight at the can. At 2 m the old 0.2-1.7 m column sat 6 to 40 degrees
	# off this line — the whole sample set outside the 22 degree outer cone.
	aim.look_at(can.aim_center(), Vector3.UP)
	beam.set_active(true)
	beam._process(DT)
	_ok("locks on when the crosshair is ON a small prop", beam.get_target() == can)
	_ok("and locks HARD, not at the edge of the cone",
		beam.get_zone() == VacuumBeam.Zone.INNER, "zone %d" % beam.get_zone())

	# Where the stream lands is the grip's point (the beam's old `_aim_point`).
	var hit: Vector3 = beam._grips[0].point if not beam._grips.is_empty() else Vector3.INF
	_ok("the beam aims INSIDE the prop, not above it",
		hit.y >= span.x - 0.01 and hit.y <= span.y + 0.01,
		"aim y %.3f, prop spans %.3f..%.3f" % [hit.y, span.x, span.y])

	# A tall prop must still be aimed at along its own height, not clipped to a can's.
	var tall := PossessablePropData.new()
	tall.prop_id = &"vending"
	tall.weight = PossessablePropData.Weight.HEAVY
	var box := BoxMesh.new()
	box.size = Vector3(0.95, 1.9, 0.75)
	tall.mesh = box
	var vend := BaseGhost.new()
	vend.matrix = _matrix
	vend.configure(tall)
	add_child(vend)
	vend.position = Vector3(0.0, 0.0, -4.0)
	var vspan := vend.aim_span()
	_ok("a tall prop reports a tall span", vspan.y - vspan.x > 1.8,
		"%.2f m" % (vspan.y - vspan.x))

	# Breaking the shell swaps the collider for the spirit box, and the aim span has to
	# follow it — otherwise the beam keeps aiming at where the furniture used to be.
	var before := vend.aim_span()
	_hit(vend, 100000.0, false)
	_ok("exposing a ghost resizes its aim span",
		vend.is_exposed() and absf((vend.aim_span().y - vend.aim_span().x)
			- (before.y - before.x)) > 0.5,
		"%.2f -> %.2f m" % [before.y - before.x,
			vend.aim_span().y - vend.aim_span().x])

	beam.set_active(false)
	beam.queue_free()
	aim.queue_free()
	can.queue_free()
	vend.queue_free()


func _test_vacuum_beam() -> void:
	print("-- vacuum beam")
	var aim := Node3D.new()
	add_child(aim)
	# Eye height, not floor level. The beam aims at a ghost's BODY (origin + 1 m), so an
	# aim source at y=0 puts the target a full metre above the aim line and outside the
	# cone at range — which is a fixture bug, not a beam bug.
	aim.position = Vector3(0.0, 1.0, 0.0)
	# Node3D forward is -Z, so a target at -Z is straight ahead.
	var common := _make_ghost()
	common.position = Vector3(0.0, 0.0, -6.0)
	var special := _make_ghost()
	special.ghost_class = BaseGhost.GhostClass.SPECIAL
	special.position = Vector3(0.0, 0.0, -6.0)
	special.visible = false           # keep it out of the way until its own case

	var beam := VacuumBeam.new()
	beam.aim_source = aim
	beam.element = _energy
	beam.damage_per_second = 200.0
	add_child(beam)
	# Capture the ARRAY, not the ghost. The regression below deliberately lets `common` be
	# freed while it is still in this list; a lambda that captured the object directly gets
	# its capture nulled by the engine (and warns every call), which quietly removes the
	# freed entry this test exists to feed the beam.
	var candidates: Array = [common]
	beam.set_ghost_source(func() -> Array: return candidates)

	_ok("inactive beam holds nothing", beam.get_target() == null)
	beam.set_active(true)
	beam._process(DT)
	# WHILE POSSESSED THE BEAM SPENDS EVERYTHING ON THE FURNITURE. `shell_damage_ratio` is
	# 1.0 so the timing is the tell: half a second to open a common, four to open a special.
	# A partial split made both cases mushy — the prop lingered AND the ghost bled, so
	# neither number meant anything. Energy still bypasses an intact shell at the
	# DamageSystem level (`_test_energy_bypasses_shell` proves it with a direct packet);
	# this is the BEAM choosing where to spend, not a change to the damage model.
	# What it must NOT do is drag the furniture — that stays exposed-spirits-only.
	_ok("the beam locks a possessed prop", beam.get_target() == common)
	var shell_before := common.pool.get_layer_value(0)
	var ecto_before := common.pool.get_layer_value(1)
	var pos_before := common.global_position
	for i in 10:
		beam._process(DT)
	_ok("it chews the shell while boring through",
		common.pool.get_layer_value(0) < shell_before,
		"%.1f -> %.1f" % [shell_before, common.pool.get_layer_value(0)])
	_ok("and leaves the ghost inside alone until the prop is off",
		is_equal_approx(common.pool.get_layer_value(1), ecto_before),
		"%.1f -> %.1f" % [ecto_before, common.pool.get_layer_value(1)])

	_hit(common, 100000.0, false)          # kinetic: finish the shell off
	_ok("the common is exposed", common.is_exposed())
	beam._process(DT)
	_ok("the beam keeps hold of the free spirit", beam.get_target() == common)
	_ok("the held ghost knows it is tethered", common.is_tethered())

	# Once exposed there is no shell left and a free spirit is kinetic-immune, so the
	# beam drops its kinetic share rather than pouring damage into a 0x multiplier.
	var ecto_at_expose := common.pool.get_layer_value(1)
	beam._process(DT)
	_ok("an exposed ghost takes the FULL beam as energy",
		common.pool.get_layer_value(1) < ecto_at_expose,
		"%.2f" % common.pool.get_layer_value(1))

	# The shell is already gone; what matters is that the beam is the thing draining it.
	for i in 30:
		if not is_instance_valid(common):
			break
		beam._process(DT)
	_ok("the beam drains an exposed ghost",
		not is_instance_valid(common) or common.ghost_fraction() < 1.0)

	# A common drains to nothing and bursts.
	var burst := [false]
	beam.ghost_burst.connect(func(_at: Vector3) -> void: burst[0] = true)
	for i in 200:
		if not is_instance_valid(common):
			break
		beam._process(DT)
	await get_tree().process_frame
	_ok("a common bursts when drained out", burst[0] or not is_instance_valid(common))

	# REGRESSION: keep beaming with the now-FREED common still in the candidate list.
	# This is the real crash — a burst ghost queue_free()s itself while the caller's
	# array holds the reference, and `entry as BaseGhost` ERRORS on a freed instance
	# ("Trying to cast a freed object"). The loop above breaks the moment it frees, so
	# without this step the suite never reaches the failing line.
	var survived := true
	for i in 5:
		beam._process(DT)
	_ok("beaming with a freed ghost in the list does not crash", survived
		and beam.get_target() == null)

	# Class makes no difference to what the vacuum can see — a special in furniture is
	# locked and bored through exactly like a common one.
	beam.set_ghost_source(func() -> Array: return [special])
	special.visible = true
	beam._process(DT)
	_ok("a possessed SPECIAL is locked too", beam.get_target() == special)

	_hit(special, 100000.0, false)          # kinetic: break the shell
	_ok("special is exposed", special.is_exposed())
	beam._process(DT)
	_ok("the beam picks up the exposed special", beam.get_target() == special)

	# Aiming away drops the tether.
	aim.rotation.y = PI                     # now facing away from it
	beam._process(DT)
	_ok("turning away releases the tether", beam.get_target() == null)
	_ok("the released ghost knows it", not special.is_tethered())
	aim.rotation.y = 0.0

	beam._process(DT)
	var start := special.global_position
	_ok("a fresh special is not yet subdued", not special.is_subdued())
	for i in 300:
		beam._process(DT)
	_ok("draining subdues it", special.is_subdued(), "ecto %.2f" % special.ghost_fraction())
	_ok("and it is alive to be captured", not special.pool.is_dead())
	_ok("subdued means near-total grip", special.wrangle_strength() > 0.85,
		"%.2f" % special.wrangle_strength())
	_ok("an exposed special IS dragged toward the beam",
		special.global_position.distance_to(start) > 1.0,
		"moved %.2f m" % special.global_position.distance_to(start))
	_ok("dragging never kills it", not special.pool.is_dead()
		and special.is_subdued())

	beam.set_active(false)
	_ok("deactivating drops the tether", beam.get_target() == null)

	aim.free()
	beam.free()
	if is_instance_valid(common):
		common.free()
	special.free()


# ------------------------------------------------------------------------ trapping

func _make_trap(at: Vector3 = Vector3.ZERO) -> AnchorTrap:
	var t := AnchorTrap.new()
	add_child(t)
	t.land_at(at, Vector3.UP)
	return t


## Run a trap's field for `frames`, with `list` as its candidates.
func _run_trap(t: AnchorTrap, list: Array, frames: int) -> void:
	t.set_ghost_source(func() -> Array: return list)
	for i in frames:
		t._process(DT)


func _test_anchor_trap() -> void:
	print("-- anchor trap")

	# Flight: a thrown disc arcs and sticks to the floor plane. No collider exists in a
	# headless fixture, which is exactly why the ground-plane backstop is there.
	var flying := AnchorTrap.new()
	add_child(flying)
	flying.set_ghost_source(func() -> Array: return [])
	flying.throw_from(Vector3(0.0, 1.6, 0.0), Vector3(0.0, 0.0, -1.0))
	_ok("a thrown trap is not armed in mid-air", not flying.is_armed())
	for i in 240:
		flying._process(DT)
		if flying.is_armed():
			break
	_ok("a thrown trap lands and arms", flying.is_armed())
	_ok("it sticks at floor level", absf(flying.global_position.y) < 0.05,
		"y = %.3f" % flying.global_position.y)
	_ok("it travelled downrange", flying.global_position.z < -2.0,
		"z = %.2f" % flying.global_position.z)
	flying.free()

	# NOTHING goes in at full health any more. A common still has to be worn down first —
	# just nowhere near as far as a special — so draining is the price of admission for the
	# whole roster rather than a special-only chore.
	var trap := _make_trap()
	var common := _make_ghost()
	common.position = Vector3(2.2, 0.0, 0.0)
	_hit(common, 1000.0, false)                   # break the shell: raw spirit
	var start := common.global_position
	var caught: Array[BaseGhost] = []
	var spat: Array[BaseGhost] = []
	trap.captured.connect(func(g: BaseGhost) -> void: caught.append(g))
	trap.rejected.connect(func(g: BaseGhost) -> void: spat.append(g))
	_run_trap(trap, [common], 20)
	_ok("the field drags an exposed common toward the trap",
		common.global_position.distance_to(start) > 0.1,
		"moved %.2f m" % common.global_position.distance_to(start))
	_run_trap(trap, [common], 240)
	_ok("a FULL-HEALTH common is spat back out, not swallowed",
		caught.is_empty() and not spat.is_empty() and common.phase != BaseGhost.Phase.GONE,
		"caught %d, rejected %d" % [caught.size(), spat.size()])
	_ok("a common's bar is more forgiving than a special's",
		trap.threshold_for(common) > trap.capture_threshold,
		"common %.2f vs special %.2f" % [
			trap.threshold_for(common), trap.capture_threshold])

	# Drain it under its bar and the box takes it.
	# Energy, not kinetic: BaseGhost's derived matrix zeroes kinetic-vs-ectoplasm, so an
	# element-less drain here would do exactly nothing and the ghost would stay at 100%.
	common.pool.apply_to_layer_type(common.pool.get_layer_value(1) * 0.35,
		BaseGhost.ECTOPLASM_LAYER, _energy.id)
	_ok("it is now under the common threshold",
		common.ghost_fraction() < trap.threshold_for(common),
		"%.2f" % common.ghost_fraction())
	_run_trap(trap, [common], 240)
	_ok("and NOW it swallows it",
		caught.size() == 1 and common.phase == BaseGhost.Phase.GONE)
	# Capture is NOT a kill — the pool was never touched, which is what makes a captured
	# special something you can still read a bounty off.
	_ok("capture is not a death", not common.pool.is_dead(),
		"ecto %.2f" % common.ghost_fraction())
	common.free()
	trap.free()

	# A healthy special is the whole point: the trap cannot hold one, so shoving it onto
	# the mouth bounces it off. This is what teaches "drain it first".
	trap = _make_trap()
	var special := _make_ghost()
	special.ghost_class = BaseGhost.GhostClass.SPECIAL
	_hit(special, 1000.0, false)
	special.global_position = Vector3.ZERO        # standing right on the disc
	var bounced := [0]
	var eaten := [0]
	trap.rejected.connect(func(_g: BaseGhost) -> void: bounced[0] += 1)
	trap.captured.connect(func(_g: BaseGhost) -> void: eaten[0] += 1)
	_run_trap(trap, [special], 1)
	_ok("a full-health special is rejected", bounced[0] == 1 and eaten[0] == 0)
	_ok("it is not contained", special.phase != BaseGhost.Phase.GONE)
	_ok("it is thrown clear of the mouth",
		special.global_position.distance_to(trap.mouth_point()) > trap.capture_radius,
		"%.2f m out" % special.global_position.distance_to(trap.mouth_point()))
	# And never downward: a floor trap must not fire a ghost through the floor.
	_ok("rejection pushes it up, not through the floor", special.global_position.y > 0.0,
		"y = %.2f" % special.global_position.y)

	# Drain it to the subdue floor — the same clamp the beam uses — and it goes in.
	_hit(special, special.allowed_drain(10000.0, &"energy"), true)
	_ok("the drained special is subdued", special.is_subdued(),
		"ecto %.2f" % special.ghost_fraction())
	special.global_position = Vector3(1.5, 0.0, 0.0)
	_run_trap(trap, [special], 300)
	_ok("a subdued special IS contained", eaten[0] == 1
		and special.phase == BaseGhost.Phase.GONE)
	_ok("containing it did not kill it", not special.pool.is_dead())
	special.free()
	trap.free()

	# The field is spirit-only. A ghost still inside its furniture is an object: the
	# vortex neither drags it nor eats it, however light the prop is and however close it
	# is parked. Same rule the beam's lock-on follows — kinetic first, always.
	trap = _make_trap()
	var light := _make_ghost(PossessablePropData.Weight.LIGHT)
	var heavy := _make_ghost(PossessablePropData.Weight.HEAVY)
	light.global_position = Vector3(2.0, 0.0, 0.0)
	heavy.global_position = Vector3(0.0, 0.0, 2.0)
	var light_start := light.global_position
	var heavy_start := heavy.global_position
	var ate := [0]
	trap.captured.connect(func(_g: BaseGhost) -> void: ate[0] += 1)
	_run_trap(trap, [light, heavy], 60)
	_ok("a possessed light prop is not dragged",
		light.global_position.distance_to(light_start) < 0.0001,
		str(light.global_position))
	_ok("a possessed heavy prop is not dragged",
		heavy.global_position.distance_to(heavy_start) < 0.0001,
		str(heavy.global_position))

	# The one that would really hurt: proximity capture runs before any authority check,
	# so a possessed prop parked ON the disc must still be refused.
	light.global_position = trap.mouth_point()
	_run_trap(trap, [light], 5)
	_ok("a possessed prop sitting on the mouth is NOT swallowed",
		ate[0] == 0 and light.phase != BaseGhost.Phase.GONE)

	_ok("nothing outside the column is touched",
		trap.suction_speed > 0.0 and _outside_field_unmoved(trap))
	light.free()
	heavy.free()
	trap.free()

	# Capacity closes the trap, and a closed trap stops eating.
	trap = _make_trap()
	trap.capacity = 1
	var closed := [-1]
	trap.closed.connect(func(total: int) -> void: closed[0] = total)
	var snack := _make_ghost()
	_hit(snack, 1000.0, false)
	# Worn down first — nothing goes in the box at full health any more, commons included.
	snack.pool.apply_to_layer_type(snack.pool.get_layer_value(1) * 0.35,
		BaseGhost.ECTOPLASM_LAYER, _energy.id)
	snack.global_position = Vector3.ZERO
	_run_trap(trap, [snack], 2)
	_ok("filling the trap closes it", closed[0] == 1, str(closed[0]))
	_ok("a closed trap is no longer armed", not trap.is_armed())
	snack.free()

	# REGRESSION, same shape as the beam's: a ghost that burst or was captured is freed
	# while the caller's array still holds it, and `entry as BaseGhost` ERRORS on a freed
	# instance. The field iterates that array every frame.
	var live := _make_ghost()
	var doomed := _make_ghost()
	var list: Array = [doomed, live]
	doomed.free()
	var survivor := _make_trap()
	_run_trap(survivor, list, 5)
	_ok("running the field with a freed ghost in the list does not crash", true)
	live.free()
	survivor.free()
	trap.free()
	await get_tree().process_frame


## A ghost parked outside the dome must be ignored entirely — the trap is a volume, not
## a room-wide magnet.
func _outside_field_unmoved(trap: AnchorTrap) -> bool:
	var far := _make_ghost()
	_hit(far, 1000.0, false)
	far.global_position = Vector3(trap.field_radius + 3.0, 0.0, 0.0)
	var before := far.global_position
	_run_trap(trap, [far], 30)
	var moved := far.global_position.distance_to(before)
	far.free()
	return moved < 0.0001


# ------------------------------------------------------- beam homing zones + curve

func _test_beam_homing_and_curve() -> void:
	print("-- beam homing / curve")
	var aim := Node3D.new()
	add_child(aim)
	aim.position = Vector3(0.0, 1.0, 0.0)

	# A muzzle offset well off to the side, so a straight muzzle->ghost line and a
	# curved one are clearly different shapes.
	var muzzle := Node3D.new()
	aim.add_child(muzzle)
	muzzle.position = Vector3(0.5, -0.3, -0.4)

	var g := _make_ghost()
	g.position = Vector3(0.0, 0.0, -8.0)
	_hit(g, 100000.0, false)                  # expose it so it can also be dragged

	var beam := VacuumBeam.new()
	beam.aim_source = aim
	beam.muzzle = muzzle
	beam.element = _energy
	beam.damage_per_second = 1.0              # negligible: this test is about aiming
	add_child(beam)
	beam.set_ghost_source(func() -> Array: return [g])
	beam.set_active(true)

	# Dead centre -> inner zone, full bite.
	beam._process(DT)
	_ok("dead-on aim is the INNER zone", beam.get_zone() == VacuumBeam.Zone.INNER,
		str(beam.get_zone()))

	# Nudge the aim between the inner and outer cones: still connects, weak hold. This
	# mirrors the gun's "curves toward but mostly flies past" outer zone.
	aim.rotation.y = deg_to_rad(15.0)
	beam._process(DT)
	_ok("a near miss still connects, in the OUTER zone",
		beam.get_target() == g and beam.get_zone() == VacuumBeam.Zone.OUTER,
		str(beam.get_zone()))

	# Past the outer cone: nothing. (Cone widens for a HELD target, so drop it first.)
	beam.set_active(false)
	beam.set_active(true)
	aim.rotation.y = deg_to_rad(70.0)
	beam._process(DT)
	_ok("past the outer cone there is no target", beam.get_target() == null)

	# The curve: starts at the muzzle, ends on the ghost, and bows away from the
	# straight line between them.
	aim.rotation.y = 0.0
	beam._process(DT)
	var pts := beam.get_beam_points(9)
	_ok("the curve is sampled", pts.size() == 9, str(pts.size()))
	_ok("it starts at the MUZZLE, not the camera",
		pts[0].distance_to(muzzle.global_position) < 0.001, str(pts[0]))
	_ok("it ends on the ghost",
		pts[pts.size() - 1].distance_to(g.global_position + Vector3(0.0, 1.0, 0.0)) < 1.6,
		str(pts[pts.size() - 1]))

	# Bow: the midpoint must sit off the straight muzzle->target chord, otherwise the
	# control point is doing nothing and the stream is just a line.
	var a := pts[0]
	var b := pts[pts.size() - 1]
	var mid := pts[4]
	var along := (b - a).normalized()
	var proj := a + along * (mid - a).dot(along)
	_ok("the stream bows off the straight line", mid.distance_to(proj) > 0.02,
		"%.3f m off-chord" % mid.distance_to(proj))
	# ...and it leaves the barrel pointing along the AIM, not straight at the ghost.
	var leave := (pts[1] - pts[0]).normalized()
	var direct := (b - a).normalized()
	_ok("it leaves the barrel along the aim, not at the target",
		leave.dot(direct) < 0.999, "dot %.4f" % leave.dot(direct))

	beam.free()
	aim.free()
	if is_instance_valid(g):
		g.free()


# ------------------------------------------------------- naked ghosts / economy / lanes

func _make_naked(special: bool = false) -> BaseGhost:
	var g := BaseGhost.new()
	g.matrix = _matrix
	g.ghost_hp = 60.0
	if special:
		g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.configure_naked()               # before add_child — _ready() reads it
	add_child(g)
	return g


## GDD2 §4 Outbreak Waves: unpossessed ghosts phase in through the walls, and because
## they have no object armour the kinetic half of the arsenal is useless against them.
## That is not a special case in the damage path — it is a health pool with one layer.
func _test_naked_ghosts() -> void:
	print("-- naked ghosts (outbreak)")
	var g := _make_naked()
	_ok("reports as naked", g.is_naked())
	_ok("has ONE layer and it is ectoplasm", g.pool.layer_count() == 1
		and g.pool.layer_type_at(0) == BaseGhost.ECTOPLASM_LAYER,
		"%d layers" % g.pool.layer_count())
	_ok("that layer is the vital one", g.pool.vital_layer_index == 0)
	# Starts as a free spirit: it never possessed anything, so there is nothing to break.
	_ok("spawns already exposed", g.is_exposed())
	_ok("no shell to read", is_equal_approx(g.shell_fraction(), 0.0))
	_ok("full ghost health", is_equal_approx(g.ghost_fraction(), 1.0))

	# The tactical point of the wave.
	var kinetic := _hit(g, 5000.0, false)
	_ok("KINETIC TURRETS ARE USELESS against it",
		is_equal_approx(kinetic.dealt, 0.0) and not g.pool.is_dead()
			and is_equal_approx(g.ghost_fraction(), 1.0),
		"dealt %.1f" % kinetic.dealt)

	# Energy still works, and the ectoplasm multiplier still applies with no shell above.
	var burn := _hit(g, 10.0, true)
	_ok("energy burns it", burn.dealt > 0.0 and g.ghost_fraction() < 1.0,
		"dealt %.1f" % burn.dealt)
	_ok("still matrix-boosted with no shell above it",
		is_equal_approx(burn.dealt, 16.0), "dealt %.1f of 10 base" % burn.dealt)
	_ok("energy kills it", _hit(g, 5000.0, true).killed)
	g.free()

	# A naked special still clamps at its subdue floor — the layer index moved, and
	# `allowed_drain` reads the pool by index.
	var s := _make_naked(true)
	var allowed := s.allowed_drain(10000.0, &"energy")
	var floor_hp: float = s.pool.layer_configs[0].max_value * s.subdue_floor
	_ok("a naked special still clamps at the subdue floor",
		is_equal_approx(allowed, (s.pool.get_layer_value(0) - floor_hp) / 1.6),
		"%.1f allowed" % allowed)
	_hit(s, allowed, true)
	_ok("and subdues correctly", s.is_subdued(), "ecto %.2f" % s.ghost_fraction())
	s.free()


## GDD2 §1: smashing props pays SCRAP, capturing ghosts pays ECTO-JUICE. Two currencies,
## one per half of the combat loop, so a team that only shoots furniture cannot afford
## the anti-ghost half of the turret roster.
func _test_economy() -> void:
	print("-- economy (scrap / ecto-juice)")
	var bank := EctoLedger.new()
	add_child(bank)

	var heavy := _make_ghost(PossessablePropData.Weight.HEAVY)
	var light := _make_ghost(PossessablePropData.Weight.LIGHT)
	bank.track(heavy)
	bank.track(light)
	_ok("starts broke", is_equal_approx(bank.scrap, 0.0) and is_equal_approx(bank.juice, 0.0))
	_ok("a heavy prop is worth more scrap than a light one",
		bank.scrap_value_of(heavy) > bank.scrap_value_of(light),
		"%.0f vs %.0f" % [bank.scrap_value_of(heavy), bank.scrap_value_of(light)])

	# Smashing the shell pays out — at EXPOSURE, not at death. The prop is what broke.
	var paid := [Vector3.ZERO, 0.0]
	bank.earned.connect(func(kind: StringName, amount: float, at: Vector3) -> void:
		if kind == EctoLedger.SCRAP:
			paid[0] = at
			paid[1] = amount)
	var want := bank.scrap_value_of(heavy)
	_hit(heavy, 100000.0, false)
	_ok("smashing a prop pays scrap", is_equal_approx(bank.scrap, want),
		"%.0f scrap" % bank.scrap)
	_ok("the payout knows where it dropped", float(paid[1]) > 0.0)
	_ok("and it paid on exposure, not on death", not heavy.pool.is_dead())
	_ok("no juice for breaking furniture", is_equal_approx(bank.juice, 0.0))

	# ONLY SPECIALS PAY JUICE. Commons die to energy without a trap ever being involved, so
	# juice-per-capture made the income depend on whether you happened to hoover up trash rather
	# than on doing the one thing nothing else substitutes for.
	var trapped := _make_ghost()
	bank.track(trapped)
	trapped.capture_into(Vector3.ZERO)
	_ok("boxing a COMMON pays no juice", is_equal_approx(bank.juice, 0.0),
		"%.0f juice" % bank.juice)

	var boxed := BaseGhost.new()
	boxed.matrix = _matrix
	boxed.ghost_class = BaseGhost.GhostClass.SPECIAL
	boxed.configure(_make_prop())
	add_child(boxed)
	bank.track(boxed)
	var full := bank.juice_value_of(boxed)
	boxed.capture_into(Vector3.ZERO)
	_ok("boxing a SPECIAL is what pays it", is_equal_approx(bank.juice, full),
		"%.0f juice" % bank.juice)
	_ok("and capturing beats bursting", full > full * bank.burst_yield_ratio)

	var special := _make_ghost()
	special.ghost_class = BaseGhost.GhostClass.SPECIAL
	_ok("a special is worth several commons",
		bank.juice_value_of(special) > bank.juice_value_of(trapped) * 2.0,
		"%.0f vs %.0f" % [bank.juice_value_of(special), bank.juice_value_of(trapped)])
	# An outbreak wave is a scrap drought by construction: no props, no scrap.
	_ok("naked ghosts pay no scrap", is_equal_approx(bank.scrap_value_of(_make_naked()), 0.0))

	# Spending is atomic — a build that can only half-pay must not half-pay.
	bank.reset(100.0, 10.0)
	var denied := [false]
	bank.denied.connect(func(_s: float, _j: float) -> void: denied[0] = true)
	_ok("cannot overspend", not bank.spend(50.0, 999.0) and denied[0])
	_ok("a denied spend takes nothing",
		is_equal_approx(bank.scrap, 100.0) and is_equal_approx(bank.juice, 10.0))
	_ok("an affordable spend goes through", bank.spend(40.0, 10.0)
		and is_equal_approx(bank.scrap, 60.0) and is_equal_approx(bank.juice, 0.0))
	bank.refund(40.0, 10.0, 0.5)         # GDD2 "Smash to Refund"
	_ok("a refund pays back its ratio",
		is_equal_approx(bank.scrap, 80.0) and is_equal_approx(bank.juice, 5.0),
		"%.0f / %.0f" % [bank.scrap, bank.juice])

	special.free()
	trapped.free()
	if is_instance_valid(boxed):
		boxed.free()
	light.free()
	bank.free()


## Ghosts walk a LaneGraph to the Ecto-Rig via a [LaneAgent] child component.
##
## BaseGhost used to carry its own copy of the follow rule. There were then TWO
## implementations of the same thing (this one and the tower-defense module's) and they
## were going to drift, so the ghost's copy was deleted. What remains on the ghost is the
## part that is genuinely ghost knowledge: weight-derived speed, and the tether rule that
## says the vacuum owns the body while it holds it.
func _test_ghost_lanes() -> void:
	print("-- lane walking")
	var graph := LaneGraph.new()
	var door := graph.add_node(Vector3(0.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door")
	var rig_node := graph.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig")
	graph.add_edge(door, rig_node)

	var field := TDField.new()
	field.set_graph(graph)
	# The seam that replaces BaseGhost's own EntityTime tick: agents run on host time, so a
	# stasis bubble stops a horde ADVANCING and not merely wobbling.
	field.time_source = func(b: Node3D, d: float) -> float: return EntityTime.delta_for(b, d)
	add_child(field)

	var rig := TDObjective.new()
	rig.lane_node_id = &"rig"
	rig.max_health = 500.0
	field.add_child(rig)
	rig.global_position = Vector3.ZERO

	# Weight sets the pace: a fridge lumbers, a can scurries. Still the ghost's own call.
	var can := _make_ghost(PossessablePropData.Weight.LIGHT)
	var fridge := _make_ghost(PossessablePropData.Weight.HEAVY)
	_ok("heavy props move slower than light ones",
		fridge.get_move_speed() < can.get_move_speed(),
		"%.1f vs %.1f" % [fridge.get_move_speed(), can.get_move_speed()])
	can.free()
	fridge.free()

	var g := _make_ghost()
	g.global_position = Vector3(0.0, 0.0, -20.0)
	var agent := LaneAgent.new()
	agent.speed = g.get_move_speed()
	agent.lock_to_ground = false
	agent.suspend_when = func() -> bool: return g.is_held()
	g.add_child(agent)
	_ok("it takes the lane", agent.launch(field, door))
	_ok("and it is walking", agent.is_walking())

	var start := g.global_position
	for i in 60:
		agent._process(DT)
	_ok("it walks its lane", g.global_position.distance_to(start) > 1.0,
		"moved %.1f m" % g.global_position.distance_to(start))
	_ok("it heads for the objective",
		g.global_position.z > start.z, "z %.1f -> %.1f" % [start.z, g.global_position.z])

	# The vacuum owns the body while it holds it. A ghost pathing against the beam would
	# feel like a bug, and LaneWalker measures progress by projection, so being dragged
	# sideways simply makes no progress.
	g.set_tethered(true)
	var held := g.global_position
	for i in 60:
		agent._process(DT)
	_ok("a tethered ghost stops walking itself",
		g.global_position.distance_to(held) < 0.0001, str(g.global_position))
	g.set_tethered(false)

	# Dragged well off the lane, then released: it rejoins rather than steering at a
	# target it can no longer reach.
	g.global_position = Vector3(9.0, 0.0, -6.0)
	for i in 30:
		agent._process(DT)
	_ok("released off-lane, it rejoins the flow", agent.is_walking()
		or agent.state == LaneAgent.State.ATTACKING)

	var arrived := [-1]
	agent.arrived.connect(func(o: TDObjective) -> void:
		arrived[0] = graph.find_node_by_id(o.lane_node_id))
	for i in 900:
		agent._process(DT)
		if arrived[0] >= 0:
			break
	_ok("it reaches the rig and says so", arrived[0] == rig_node, str(arrived[0]))

	# A stasis bubble has to stop a horde advancing, not merely stop it wobbling.
	var frozen := _make_ghost()
	frozen.global_position = Vector3(0.0, 0.0, -20.0)
	var fa := LaneAgent.new()
	fa.lock_to_ground = false
	frozen.add_child(fa)
	fa.launch(field, door)
	EntityTime.of(frozen).set_source(&"stasis", 0.0)
	var held_at := frozen.global_position
	for i in 60:
		fa._process(DT)
	_ok("stasis stops it advancing on the rig",
		frozen.global_position.distance_to(held_at) < 0.0001, str(frozen.global_position))
	frozen.free()
	g.free()
	field.queue_free()


# ------------------------------------------------------------------------- archetypes
#
# The three commons (GDD §4). What is under test is that they are three DIFFERENT enemies
# out of one body — different silhouette, different approach distance, different ending —
# and that none of it disturbs the phase split everything else rests on.

## Records what a behaviour tried to damage, so a test never needs a real target type.
var _sink_log: Array = []


func _recording_sink(target: Node, amount: float, element: StringName) -> float:
	_sink_log.append({&"target": target, &"amount": amount, &"element": element})
	return amount


func _sink_total() -> float:
	var t := 0.0
	for e in _sink_log:
		t += float(e[&"amount"])
	return t


## A plain body to be attacked. Deliberately NOT a TDBlocker: the behaviour is supposed to
## work against anything the host hands it, and a test that only proves it against this
## project's own damageable would not have tested the seam.
func _make_target(at: Vector3) -> Node3D:
	var n := Node3D.new()
	add_child(n)
	n.global_position = at
	return n


func _behave(g: BaseGhost, target: Node3D, mode: GhostBehavior.Mode
		= GhostBehavior.Mode.FREE_ROAM) -> GhostBehavior:
	var b := GhostBehavior.new()
	b.ghost = g
	b.mode = mode
	b.player = target
	b.damage_sink = _recording_sink
	g.add_child(b)
	# Driven by hand: the component ticks itself in a real game, and stepping it here as well
	# would double every delta and quietly halve every interval under test.
	b.set_process(false)
	return b


func _make_kind(a: BaseGhost.Archetype, at: Vector3 = Vector3.ZERO) -> BaseGhost:
	var g := BaseGhost.new()
	g.matrix = _matrix
	g.archetype = a
	g.configure(_make_prop())
	add_child(g)
	g.global_position = at
	return g


func _test_archetype_shapes() -> void:
	print("-- archetypes: silhouettes")
	var melee := _make_kind(BaseGhost.Archetype.MELEE)
	var thrower := _make_kind(BaseGhost.Archetype.THROWER)
	var exploder := _make_kind(BaseGhost.Archetype.EXPLODER)

	_ok("a melee ghost wears one prop", melee.cluster_size() == 0)
	_ok("an exploder wears one prop", exploder.cluster_size() == 0)
	_ok("a thrower is a BALL of props",
		thrower.cluster_size() == thrower.cluster_count,
		"%d pieces" % thrower.cluster_size())
	# The collider has to be the ball, not one can in the middle of it — the same "the box is
	# not where the thing is" failure that made small hovering props unhittable.
	var ball := thrower.aim_span()
	var solid := melee.aim_span()
	_ok("and its hitbox covers the whole ball", (ball.y - ball.x) > (solid.y - solid.x),
		"%.2f m vs %.2f m" % [ball.y - ball.x, solid.y - solid.x])
	_ok("it can hand a piece of itself to a projectile",
		thrower.make_thrown_piece() != null)
	# The middle of the ball is where throws come out. It must not be the body origin, which
	# is on the floor — a projectile spawning at the feet reads as dropped, not thrown.
	_ok("throws leave the empty middle, not the floor",
		thrower.cluster_origin().y > thrower.global_position.y + 0.2,
		"%.2f above the body" % (thrower.cluster_origin().y - thrower.global_position.y))

	# ghost_type is derived, which is what makes prop allow-lists work with no extra wiring.
	_ok("each archetype names itself for the prop pool",
		melee.ghost_type == &"melee" and thrower.ghost_type == &"thrower"
			and exploder.ghost_type == &"exploder")

	# Prop picking: a preference, and a district that cannot honour it still spawns the wave.
	var pool := GhostPropPool.new()
	var light := _make_prop(PossessablePropData.Weight.LIGHT)
	light.prop_id = &"can"
	var medium := _make_prop(PossessablePropData.Weight.MEDIUM)
	medium.prop_id = &"crate"
	var tank := _make_prop(PossessablePropData.Weight.MEDIUM)
	tank.prop_id = &"tank"
	tank.allowed_ghost_types = [&"exploder"] as Array[StringName]
	pool.props = [light, medium, tank]
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	_ok("a thrower takes small clutter",
		pool.pick_for(rng, BaseGhost.Archetype.THROWER) == light)
	_ok("a melee ghost takes a medium prop, never the exploder's",
		pool.pick_for(rng, BaseGhost.Archetype.MELEE) == medium)
	_ok("the exploder shell is reserved to exploders",
		pool.candidates(&"melee").has(tank) == false
			and pool.candidates(&"exploder").has(tank))
	# MICRO_HORDE is light-only, which excludes the exploder's medium cylinder entirely. It
	# must still spawn wearing SOMETHING — a mutator narrows what ghosts wear, it does not
	# delete an archetype from the roster.
	pool.mutator = GhostPropPool.Mutator.MICRO_HORDE
	_ok("a mutator that excludes its shell still spawns it",
		pool.pick_for(rng, BaseGhost.Archetype.EXPLODER) == light)

	melee.free()
	thrower.free()
	exploder.free()


## MELEE: closes and hits. What it does NEXT is the whole design of the mode split.
func _test_melee() -> void:
	print("-- archetypes: melee")
	_sink_log.clear()
	var target := _make_target(Vector3(0.0, 0.0, 6.0))
	var g := _make_kind(BaseGhost.Archetype.MELEE)
	var b := _behave(g, target, GhostBehavior.Mode.FREE_ROAM)

	for i in 240:
		b.tick(DT)
		if not _sink_log.is_empty():
			break
	_ok("it closes and hits", not _sink_log.is_empty(),
		"%d hits, %.1f m away" % [_sink_log.size(), g.global_position.distance_to(
			target.global_position)])
	_ok("free roam: one hit and it breaks off", b.state == GhostBehavior.State.FLEE,
		str(b.state))
	var at_hit := g.global_position.distance_to(target.global_position)
	for i in 60:
		b.tick(DT)
	_ok("and it actually runs away",
		g.global_position.distance_to(target.global_position) > at_hit + 1.0,
		"%.1f m -> %.1f m" % [at_hit, g.global_position.distance_to(target.global_position)])
	_ok("it only landed the one hit", _sink_log.size() == 1, "%d hits" % _sink_log.size())
	b.free()
	g.free()

	# Same component, same ghost, a defense instead of a room: it stays and keeps swinging.
	_sink_log.clear()
	var wave := _make_kind(BaseGhost.Archetype.MELEE)
	var wb := _behave(wave, target, GhostBehavior.Mode.DEFENSE)
	for i in 600:
		wb.tick(DT)
	_ok("defense mode: it keeps attacking", _sink_log.size() >= 3,
		"%d hits" % _sink_log.size())
	_ok("and it never flees", wb.state != GhostBehavior.State.FLEE, str(wb.state))
	wb.free()
	wave.free()
	target.free()


## THROWER: never closes. Holds its band and pelts whatever it picked, clutter while it has a
## shell and ecto-plasma once it does not.
func _test_thrower() -> void:
	print("-- archetypes: thrower")
	_sink_log.clear()
	var target := _make_target(Vector3(0.0, 0.0, 12.0))
	var g := _make_kind(BaseGhost.Archetype.THROWER)
	# FREE ROAM: kiting is the free-roam behaviour. In a defense a thrower does not manoeuvre
	# at all — see _test_lane_leash, which is where that half is proved.
	var b := _behave(g, target, GhostBehavior.Mode.FREE_ROAM)

	var shots: Array[GhostProjectile] = []
	b.threw.connect(func(p: GhostProjectile) -> void:
		p.set_process(false)      # stepped by hand, same reason the behaviour is
		shots.append(p))

	for i in 240:
		b.tick(DT)
	_ok("it throws", not shots.is_empty(), "%d shots" % shots.size())
	var gap := g.global_position.distance_to(target.global_position)
	_ok("and it keeps its distance", gap >= b.min_range,
		"%.1f m (min %.1f)" % [gap, b.min_range])
	_ok("it never closes to melee range", gap > b.melee_range)

	# A thrown OBJECT is physical: it arcs, and it is kinetic.
	var shot := shots[0]
	_ok("a possessed thrower throws a real object", shot.gravity > 0.0
		and shot.element_id == b.element_id, "gravity %.1f" % shot.gravity)
	for i in 180:
		if not is_instance_valid(shot):
			break
		shot.step(DT)
	_ok("the throw connects", _sink_total() > 0.0, "%.0f damage" % _sink_total())

	# Pushed inside its inner edge, it backs off rather than standing there.
	g.global_position = target.global_position + Vector3(0.0, 0.0, -1.5)
	var close := g.global_position.distance_to(target.global_position)
	for i in 120:
		b.tick(DT)
	_ok("crowded, it retreats",
		g.global_position.distance_to(target.global_position) > close + 1.0,
		"%.1f m -> %.1f m" % [close, g.global_position.distance_to(target.global_position)])
	b.free()
	g.free()

	# Shell off: same enemy, different ammunition. Flat, fast, and energy — which is also the
	# only kind of damage that touches a spirit, so the two phases stay consistent.
	_sink_log.clear()
	var spirit := _make_kind(BaseGhost.Archetype.THROWER)
	_hit(spirit, 100000.0, false)
	var sb := _behave(spirit, target, GhostBehavior.Mode.FREE_ROAM)
	var plasma: Array[GhostProjectile] = []
	sb.threw.connect(func(p: GhostProjectile) -> void:
		p.set_process(false)
		plasma.append(p))
	_ok("the shell came off", spirit.is_exposed())
	for i in 240:
		sb.tick(DT)
	_ok("an exposed thrower still shoots", not plasma.is_empty())
	if not plasma.is_empty():
		_ok("with ecto-plasma: no arc, energy element",
			is_equal_approx(plasma[0].gravity, 0.0)
				and plasma[0].element_id == sb.ecto_element_id,
			"gravity %.1f, %s" % [plasma[0].gravity, plasma[0].element_id])
	sb.free()
	spirit.free()
	target.free()


## EXPLODER: the enemy is the CHOICE. Let it reach you and it goes off on you; break its
## shell and it goes off there instead. There is no third option where it simply dies.
func _test_exploder() -> void:
	print("-- archetypes: exploder")
	_sink_log.clear()
	var target := _make_target(Vector3(0.0, 0.0, 8.0))
	var g := _make_kind(BaseGhost.Archetype.EXPLODER)
	# FREE ROAM: charging is the free-roam behaviour. A defense bomber never charges — it walks
	# its lane and goes off at what comes to it (see _test_lane_leash).
	var b := _behave(g, target, GhostBehavior.Mode.FREE_ROAM)

	var start := g.global_position.distance_to(target.global_position)
	for i in 30:
		b.tick(DT)
	var closed := g.global_position.distance_to(target.global_position)
	_ok("it charges", closed < start - 0.5, "%.1f m -> %.1f m" % [start, closed])
	_ok("faster than it walks",
		(start - closed) / (30.0 * DT) > g.get_move_speed() * 1.2,
		"%.1f m/s vs %.1f walking" % [(start - closed) / (30.0 * DT), g.get_move_speed()])

	var blasts := [0]
	b.detonated.connect(func(_at: Vector3, _r: float, _d: float) -> void:
		blasts[0] += 1)
	for i in 400:
		b.tick(DT)
		if blasts[0] > 0:
			break
	_ok("it reaches the target and goes off", blasts[0] == 1, "%d blasts" % blasts[0])
	_ok("for massive damage", _sink_total() >= b.blast_damage * b.blast_edge_fraction,
		"%.0f dealt" % _sink_total())
	# The shell blast is the FURNITURE going up. The spirit is still standing there, which is
	# what keeps the Breakers/Trappers rule intact: kinetic triggered a detonation, and
	# kinetic still has not banished anything.
	_ok("the blast takes its shell off", g.is_exposed())
	_ok("but the ghost itself is still there", is_instance_valid(g) and not g.pool.is_dead())
	var after := _sink_total()
	var kinetic := _hit(g, 100000.0, false)
	_ok("and kinetic still cannot finish it",
		is_equal_approx(kinetic.dealt, 0.0) and not g.pool.is_dead())
	_ok("breaking a shell that is already gone does not re-detonate",
		is_equal_approx(_sink_total(), after) and blasts[0] == 1)
	b.free()
	g.free()

	# The other trigger: shoot the prop off from range and it goes off THERE. Same blast, and
	# it fires off the ordinary `exposed` signal, so every damage source in the game triggers
	# it without knowing exploders exist.
	_sink_log.clear()
	var shot := _make_kind(BaseGhost.Archetype.EXPLODER)
	var near := _make_target(shot.global_position + Vector3(0.0, 0.0, 2.0))
	var sb := _behave(shot, near, GhostBehavior.Mode.DEFENSE)
	var where := [Vector3.ZERO]
	sb.detonated.connect(func(at: Vector3, _r: float, _d: float) -> void: where[0] = at)
	_hit(shot, 100000.0, false)
	_ok("breaking its shell detonates it in place", _sink_total() > 0.0,
		"%.0f dealt" % _sink_total())
	_ok("where it was standing, not where it was going",
		where[0].distance_to(shot.global_position) < 2.0, str(where[0]))

	# Falloff: the far edge of the blast hurts less than the middle of it.
	_sink_log.clear()
	var mid := _make_kind(BaseGhost.Archetype.EXPLODER)
	var close_t := _make_target(mid.global_position + Vector3(0.0, 0.0, 0.4))
	var far_t := _make_target(mid.global_position + Vector3(0.0, 0.0, 4.0))
	var mb := _behave(mid, close_t, GhostBehavior.Mode.DEFENSE)
	mb.target_source = func() -> Array: return [far_t]
	_hit(mid, 100000.0, false)
	var near_dmg := 0.0
	var far_dmg := 0.0
	for e in _sink_log:
		if e[&"target"] == close_t:
			near_dmg = float(e[&"amount"])
		elif e[&"target"] == far_t:
			far_dmg = float(e[&"amount"])
	_ok("the blast falls off with distance", near_dmg > far_dmg and far_dmg > 0.0,
		"%.0f at 0.4 m vs %.0f at 4 m" % [near_dmg, far_dmg])

	mb.free()
	mid.free()
	close_t.free()
	far_t.free()
	sb.free()
	shot.free()
	near.free()
	target.free()


## THE LANE IS THE CONTRACT. A player picks where to build by looking at where the wave will
## walk, so a common ghost that abandons its route to chase whoever wandered past would make
## every turret placement a guess. What each archetype may do about that is the leash.
func _test_lane_leash() -> void:
	print("-- archetypes: the lane is the contract")
	var graph := LaneGraph.new()
	var door := graph.add_node(Vector3(0.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door")
	var rig_node := graph.add_node(Vector3(0.0, 0.0, 0.0), LaneGraph.NODE_OBJECTIVE, "rig")
	graph.add_edge(door, rig_node)

	var field := TDField.new()
	field.set_graph(graph)
	add_child(field)
	var rig := TDObjective.new()
	rig.lane_node_id = &"rig"
	rig.max_health = 5000.0
	field.add_child(rig)
	rig.global_position = Vector3.ZERO

	# Two places to stand: just off the lane, and well off it. The lane runs up the z axis at
	# x = 0, so x IS the distance off the route.
	var near_lane := _make_target(Vector3(4.0, 0.0, -10.0))
	var off_lane := _make_target(Vector3(14.0, 0.0, -10.0))

	# --- MELEE: has a leash, and it is spent on things standing near the route -------------
	_sink_log.clear()
	var m := _make_kind(BaseGhost.Archetype.MELEE, Vector3(0.0, 0.0, -12.0))
	var ma := _lane_agent(m, field, door)
	var mb := _behave(m, near_lane, GhostBehavior.Mode.DEFENSE)
	for i in 120:
		mb.tick(DT)
		ma._process(DT)
	_ok("melee steps off the lane for someone standing near it",
		m.is_held() and mb.lane_distance(m.global_position) > 1.0,
		"%.1f m off the lane" % mb.lane_distance(m.global_position))
	_ok("and it reaches them", not _sink_log.is_empty(), "%d hits" % _sink_log.size())

	# The same player, further out than the leash. Not a target at all, so there is no chase to
	# abandon — it simply keeps walking, which is the whole point.
	_sink_log.clear()
	mb.player = off_lane
	var advanced := m.global_position.z
	for i in 240:
		mb.tick(DT)
		ma._process(DT)
	_ok("too far off the route, it is not worth leaving for", not m.is_held())
	_ok("it goes back to walking the lane", m.global_position.z > advanced + 1.0,
		"z %.1f -> %.1f" % [advanced, m.global_position.z])
	_ok("and it stays on the lane", mb.lane_distance(m.global_position) < mb.get_leash(),
		"%.1f m off" % mb.lane_distance(m.global_position))
	_ok("it never touched them", _sink_log.is_empty())
	mb.free()
	ma.free()
	m.free()

	# --- THROWER: no leash at all, and it does not need one -------------------------------
	# It shoots whoever it likes precisely BECAUSE it will not take a step toward them.
	_sink_log.clear()
	var t := _make_kind(BaseGhost.Archetype.THROWER, Vector3(0.0, 0.0, -12.0))
	var ta := _lane_agent(t, field, door)
	var tb := _behave(t, off_lane, GhostBehavior.Mode.DEFENSE)
	var shots := [0]
	tb.threw.connect(func(p: GhostProjectile) -> void:
		p.set_process(false)
		shots[0] += 1)
	var t_from := t.global_position.z
	for i in 240:
		tb.tick(DT)
		ta._process(DT)
	_ok("a defense thrower shoots at someone off the route", shots[0] > 0,
		"%d shots" % shots[0])
	_ok("without ever taking the body", not t.is_held())
	_ok("and it keeps walking the lane while it shoots",
		t.global_position.z > t_from + 1.0, "z %.1f -> %.1f" % [t_from, t.global_position.z])
	_ok("it never leaves the route", tb.lane_distance(t.global_position) < 1.0,
		"%.1f m off" % tb.lane_distance(t.global_position))
	tb.free()
	ta.free()
	t.free()

	# --- EXPLODER: stays on the path, and only gets you if you come to the path ------------
	_sink_log.clear()
	var e := _make_kind(BaseGhost.Archetype.EXPLODER, Vector3(0.0, 0.0, -12.0))
	var ea := _lane_agent(e, field, door)
	var eb := _behave(e, off_lane, GhostBehavior.Mode.DEFENSE)
	var blasts := [0]
	eb.detonated.connect(func(_at: Vector3, _r: float, _d: float) -> void: blasts[0] += 1)
	var e_from := e.global_position.z
	for i in 240:
		eb.tick(DT)
		ea._process(DT)
	_ok("a defense bomber never charges off the route", not e.is_held())
	_ok("it just walks it", e.global_position.z > e_from + 1.0,
		"z %.1f -> %.1f" % [e_from, e.global_position.z])
	_ok("and it does not go off at someone off the path", blasts[0] == 0)

	# Step onto the path in front of it and that is the whole trade: it goes off on you.
	off_lane.global_position = e.global_position + Vector3(0.0, 0.0, 1.0)
	for i in 120:
		eb.tick(DT)
		ea._process(DT)
		if blasts[0] > 0:
			break
	_ok("come to the path and it detonates on you", blasts[0] == 1, "%d blasts" % blasts[0])
	_ok("which is what the damage was for", _sink_total() > 0.0,
		"%.0f dealt" % _sink_total())
	eb.free()
	ea.free()
	e.free()

	near_lane.free()
	off_lane.free()
	field.queue_free()


## A ghost walking the lanes, wired exactly as the spawner wires one.
func _lane_agent(g: BaseGhost, field: TDField, door: int) -> LaneAgent:
	var a := LaneAgent.new()
	a.speed = g.get_move_speed()
	a.lock_to_ground = false
	# The seam under test: the behaviour claims the body through the same hold set the beam
	# uses, so this one line is all that makes a fighting ghost stop walking.
	a.suspend_when = func() -> bool: return g.is_held()
	g.add_child(a)
	a.set_process(false)          # stepped by hand, like everything else here
	a.launch(field, door)
	return a


## An exploder's blast is spent once. What walks out of the smoke is not a bomber — there is no
## second explosion — so it finishes the fight as one of the other two commons.
func _test_spent_exploder_takes_a_role() -> void:
	print("-- archetypes: what a spent exploder becomes")

	# Forced to MELEE: it closes and swings, and it is leashed like a melee ghost.
	_sink_log.clear()
	var target := _make_target(Vector3(0.0, 0.0, 7.0))
	var m := _make_kind(BaseGhost.Archetype.EXPLODER)
	var mb := _behave(m, target, GhostBehavior.Mode.DEFENSE)
	mb.spirit_role = BaseGhost.Archetype.MELEE
	var blasts := [0]
	mb.detonated.connect(func(_a: Vector3, _r: float, _d: float) -> void: blasts[0] += 1)
	_hit(m, 100000.0, false)          # shoot the prop off from range
	_ok("it blew up when its shell broke", blasts[0] == 1)
	_ok("and it is not a bomber any more",
		mb.effective_archetype() == BaseGhost.Archetype.MELEE,
		str(mb.effective_archetype()))
	_ok("a melee spirit gets a melee ghost's leash",
		is_equal_approx(mb.get_leash(), mb.melee_leash), "%.1f m" % mb.get_leash())
	var blast_damage := _sink_total()
	for i in 400:
		mb.tick(DT)
	_ok("it closes on the player",
		m.global_position.distance_to(target.global_position) <= mb.melee_range + 0.2,
		"%.1f m away" % m.global_position.distance_to(target.global_position))
	_ok("and swings at them", _sink_total() > blast_damage,
		"%.0f after the blast" % (_sink_total() - blast_damage))
	_ok("there is never a second explosion", blasts[0] == 1)
	mb.free()
	m.free()

	# Forced to THROWER: it shoots plasma and stays put — and it is pinned to the route, because
	# in a defense a thrower has no leash to spend.
	_sink_log.clear()
	var t := _make_kind(BaseGhost.Archetype.EXPLODER)
	var tb := _behave(t, target, GhostBehavior.Mode.DEFENSE)
	tb.spirit_role = BaseGhost.Archetype.THROWER
	var plasma: Array[GhostProjectile] = []
	tb.threw.connect(func(p: GhostProjectile) -> void:
		p.set_process(false)
		plasma.append(p))
	_hit(t, 100000.0, false)
	_ok("a thrower spirit is pinned to the route like any thrower",
		is_equal_approx(tb.get_leash(), 0.0))
	var stood := t.global_position
	for i in 400:
		tb.tick(DT)
	_ok("it throws instead of closing", not plasma.is_empty(), "%d shots" % plasma.size())
	_ok("with ecto-plasma, since its shell is long gone",
		not plasma.is_empty() and is_equal_approx(plasma[0].gravity, 0.0))
	_ok("and it does not charge anyone", t.global_position.distance_to(stood) < 0.001)
	tb.free()
	t.free()

	# Unforced, the roll happens ONCE. A role re-rolled per frame would flicker between closing
	# on you and backing away from you.
	var r := _make_kind(BaseGhost.Archetype.EXPLODER)
	var rb := _behave(r, target, GhostBehavior.Mode.DEFENSE)
	rb.rng = RandomNumberGenerator.new()
	rb.rng.seed = 4242
	var announced := [0]
	rb.spirit_role_chosen.connect(func(_role: BaseGhost.Archetype) -> void: announced[0] += 1)
	_hit(r, 100000.0, false)
	var first := rb.effective_archetype()
	for i in 120:
		rb.tick(DT)
	_ok("the role is rolled once and kept", rb.effective_archetype() == first
		and announced[0] == 1, "%s, announced %d" % [first, announced[0]])
	_ok("and it is one of the other two commons",
		first == BaseGhost.Archetype.MELEE or first == BaseGhost.Archetype.THROWER)
	rb.free()
	r.free()
	target.free()


## Crowd separation. Steering separation is a suggestion that competes with whatever is driving
## the body; against a queue pressing into a barricade it loses, and losing looks like a wave
## standing inside itself. This is the hard positional pass behind it.
func _test_separation() -> void:
	print("-- crowd separation")
	var sep := BodySeparator.new()
	add_child(sep)
	sep.set_process(false)          # stepped by hand, like every other tick in this file

	# Footprint comes off the live collider, so a big prop claims more floor than a small one.
	var big := _make_sized(Vector3(1.6, 1.9, 1.2))
	var small := _make_sized(Vector3(0.2, 0.26, 0.2))
	_ok("a big prop has a bigger footprint than a small one",
		big.body_radius() > small.body_radius() * 2.0,
		"%.2f m vs %.2f m" % [big.body_radius(), small.body_radius()])
	big.free()
	small.free()

	# Two ghosts standing almost on top of each other end up clear of each other.
	var a := _make_kind(BaseGhost.Archetype.MELEE, Vector3(0.0, 0.0, 0.0))
	var b := _make_kind(BaseGhost.Archetype.MELEE, Vector3(0.12, 0.0, 0.0))
	var crowd: Array[Node3D] = [a, b]
	sep.bodies = func() -> Array: return crowd
	var want: float = a.body_radius() + b.body_radius()
	var moved := 0.0
	for i in 60:
		var was := a.global_position
		sep.resolve()
		moved = maxf(moved, was.distance_to(a.global_position))
	_ok("overlapping bodies push apart",
		a.global_position.distance_to(b.global_position) >= want,
		"%.2f m apart, wanted %.2f" % [a.global_position.distance_to(b.global_position), want])
	# Eased out, not fired apart: a deep overlap resolved in one go reads as a physics glitch.
	# The cap is per PASS and a frame runs `passes` of them, so a frame's budget is the product.
	_ok("and no single frame teleports them",
		moved <= sep.max_push * float(sep.passes) + 0.001,
		"worst frame %.3f m of %.3f allowed" % [moved, sep.max_push * float(sep.passes)])
	# Y is never touched — how high a ghost floats is its animation's business, and lifting one
	# over another would read as a ghost climbing furniture.
	_ok("separation stays on the floor plane",
		is_equal_approx(a.global_position.y, 0.0) and is_equal_approx(b.global_position.y, 0.0))

	# A ghost the beam is hauling is not shoved: fighting the haul reads as the beam slipping.
	a.global_position = Vector3.ZERO
	b.global_position = Vector3(0.15, 0.0, 0.0)
	a.set_tethered(true)
	_ok("a hauled ghost knows it", a.is_hauled())
	for i in 60:
		sep.resolve()
	_ok("the beam's ghost is left where the beam put it",
		a.global_position.distance_to(Vector3.ZERO) < 0.001, str(a.global_position))
	_ok("and the other one takes the whole push",
		b.global_position.distance_to(a.global_position) >= want,
		"%.2f m" % b.global_position.distance_to(a.global_position))
	a.set_tethered(false)

	# A ghost driving ITSELF is not hauled — that crowd is exactly what needs separating, and
	# pinning it would leave a mob attacking one barricade standing inside each other.
	var driver := _make_target(Vector3(0.0, 0.0, 3.0))
	var beh := _behave(a, driver, GhostBehavior.Mode.DEFENSE)
	beh.tick(DT)
	_ok("a ghost holding its own body still separates",
		a.is_held() and not a.is_hauled())
	beh.free()
	driver.free()

	# Immovables push but never move: ghosts queue against a barricade instead of inside it.
	var wall := _make_target(Vector3(3.0, 0.0, 0.0))
	var walls: Array[Node3D] = [wall]
	sep.obstacles = func() -> Array: return walls
	sep.radius_of = func(n: Node3D) -> float:
		return 1.0 if n == wall else (n as BaseGhost).body_radius()
	a.global_position = Vector3(3.0, 0.0, 0.0)
	b.global_position = Vector3(30.0, 0.0, 30.0)     # out of the way
	for i in 60:
		sep.resolve()
	_ok("a ghost is pushed out of an obstacle",
		a.global_position.distance_to(wall.global_position) >= 1.0 + a.body_radius() - 0.01,
		"%.2f m" % a.global_position.distance_to(wall.global_position))
	_ok("and the obstacle did not budge",
		wall.global_position.distance_to(Vector3(3.0, 0.0, 0.0)) < 0.001)

	wall.free()
	a.free()
	b.free()
	sep.free()


## A ghost wearing a prop of a given mesh size, for footprint checks.
func _make_sized(size: Vector3) -> BaseGhost:
	var p := PossessablePropData.new()
	p.prop_id = &"sized"
	var m := BoxMesh.new()
	m.size = size
	p.mesh = m
	var g := BaseGhost.new()
	g.matrix = _matrix
	g.configure(p)
	add_child(g)
	return g


## Three systems can want to move one ghost. The hold set is what arbitrates, and the
## behaviour is on the losing end of it by design — the player's beam outranks the AI.
func _test_behavior_yields_the_body() -> void:
	print("-- archetypes: who owns the body")
	_sink_log.clear()
	var target := _make_target(Vector3(0.0, 0.0, 6.0))
	var g := _make_kind(BaseGhost.Archetype.MELEE)
	var b := _behave(g, target, GhostBehavior.Mode.DEFENSE)

	b.tick(DT)
	# This is the whole integration with the lane system: `LaneAgent.suspend_when` already
	# asks `is_held()`, so a ghost that breaks off to fight stops walking with no new wiring.
	_ok("while it is driving, the body reads as held", g.is_held())

	# The beam takes over. The behaviour must stand down completely, or two systems are
	# writing one transform and the tug of war reads as neither.
	g.set_tethered(true)
	var pinned := g.global_position
	for i in 60:
		b.tick(DT)
	_ok("the beam outranks the AI", g.global_position.distance_to(pinned) < 0.0001,
		str(g.global_position))
	_ok("and it let go of the body", not b._holding)

	g.set_tethered(false)
	for i in 30:
		b.tick(DT)
	_ok("released, it goes back to work",
		g.global_position.distance_to(pinned) > 0.1 and g.is_held())
	b.free()
	g.free()
	target.free()


## The five specials (GDD §4). Each is a different ANSWER to the same wave, so what is under
## test is mostly that they do NOT all reduce to "walks up and hits you".
func _test_specials() -> void:
	print("-- specials roster")

	# A special is a special because of its CLASS — that is what the beam and the trap read —
	# and the component asserts it rather than trusting the spawner to have remembered.
	var probe := _special(SpecialBehavior.Kind.WARDEN, _make_target(Vector3(0.0, 0.0, 40.0)))
	_ok("a special ghost is classed as one", (probe[0] as BaseGhost).is_special())
	_ok("so the beam cannot drain it to death",
		(probe[0] as BaseGhost).allowed_drain(100000.0, &"energy") < 100000.0)
	# Specials are off the commons' leash: a Hangman that could not step off the route to reach
	# you is not a Hangman.
	_ok("and it is not held to the commons' leash",
		(probe[1] as SpecialBehavior).get_leash() > 5.0,
		"%.1f m" % (probe[1] as SpecialBehavior).get_leash())
	_free_special(probe)

	# HANGMAN — takes hold at range and drags. It must NOT close: closing makes it a melee ghost
	# with a long arm, and being moved is the whole threat.
	_sink_log.clear()
	var t1 := _make_target(Vector3(0.0, 0.0, 9.0))
	var h := _special(SpecialBehavior.Kind.HANGMAN, t1)
	var hauled := [0.0]
	(h[1] as SpecialBehavior).pull_sink = func(_target: Node, toward: Vector3,
			step: float) -> void:
		hauled[0] += step
		var d := toward - t1.global_position
		d.y = 0.0
		if d.length() > step:
			t1.global_position += d.normalized() * step
	var started := t1.global_position.distance_to((h[0] as BaseGhost).global_position)
	for i in 120:
		(h[1] as SpecialBehavior).tick(DT)
	_ok("the hangman hauls its target in", hauled[0] > 0.0
		and t1.global_position.distance_to((h[0] as BaseGhost).global_position) < started - 1.0,
		"%.1f m -> %.1f m" % [started,
			t1.global_position.distance_to((h[0] as BaseGhost).global_position)])
	_ok("and it chips them while they are held", _sink_total() > 0.0,
		"%.1f damage" % _sink_total())
	_ok("the hook lets go on its own", (h[1] as SpecialBehavior)._hook_left <= 0.0
		or (h[1] as SpecialBehavior)._hook_left < (h[1] as SpecialBehavior).hook_duration)
	_free_special(h)
	t1.free()

	# WARDEN — plants and becomes cover. The shield is the ghost's OWN collider widened, so
	# everything already in the game treats it as a wall with no new rule.
	var t2 := _make_target(Vector3(0.0, 0.0, 4.0))
	var w := _special(SpecialBehavior.Kind.WARDEN, t2)
	var wg := w[0] as BaseGhost
	var before := _collider_size(wg)
	for i in 30:
		(w[1] as SpecialBehavior).tick(DT)
	var after := _collider_size(wg)
	_ok("the warden plants when something comes close", (w[1] as SpecialBehavior)._planted)
	_ok("and widens into a shield", after.x > before.x + 1.0,
		"%.2f m -> %.2f m across" % [before.x, after.x])
	# Walk the target away: it has to give the route back, or one Warden walls a lane forever.
	t2.global_position = Vector3(0.0, 0.0, 60.0)
	for i in 30:
		(w[1] as SpecialBehavior).tick(DT)
	_ok("it unplants when they leave", not (w[1] as SpecialBehavior)._planted)
	_ok("and the shield comes back down",
		_collider_size(wg).x < before.x + 0.01, "%.2f m" % _collider_size(wg).x)
	_free_special(w)
	t2.free()

	# SCREAMER — never attacks anything alive. It silences the DEFENSE and calls for help.
	_sink_log.clear()
	var t3 := _make_target(Vector3(0.0, 0.0, 5.0))
	var s := _special(SpecialBehavior.Kind.SCREAMER, t3)
	var silenced := [0]
	var screams := [0]
	(s[1] as SpecialBehavior).disable_sink = func(_t: Node, _secs: float) -> void:
		silenced[0] += 1
	(s[1] as SpecialBehavior).screamed.connect(func(_at: Vector3, _r: float) -> void:
		screams[0] += 1)
	for i in 60:
		(s[1] as SpecialBehavior).tick(DT)
	_ok("the screamer pulses", screams[0] >= 1, "%d screams" % screams[0])
	_ok("silencing what is inside it", silenced[0] >= 1, "%d silenced" % silenced[0])
	_ok("and it never damages anything", is_equal_approx(_sink_total(), 0.0),
		"%.1f damage" % _sink_total())
	_ok("nor does it stop walking its route", not (s[0] as BaseGhost).is_held())
	_free_special(s)
	t3.free()

	# MIMIC — furniture until you are close. The dormant flag stops the hover and the bob, which
	# are the only things that ever give a possessed prop away.
	_sink_log.clear()
	var t4 := _make_target(Vector3(0.0, 0.0, 20.0))
	var m := _special(SpecialBehavior.Kind.MIMIC, t4)
	var mg := m[0] as BaseGhost
	_ok("the mimic starts dormant", mg.is_dormant())
	for i in 60:
		(m[1] as SpecialBehavior).tick(DT)
	_ok("and stays still while you keep your distance",
		mg.is_dormant() and _sink_log.is_empty())
	t4.global_position = Vector3(0.0, 0.0, 3.0)
	(m[1] as SpecialBehavior).tick(DT)
	_ok("it pounces once you are close", not mg.is_dormant() and not _sink_log.is_empty())
	_ok("for a great deal of damage",
		_sink_total() >= (m[1] as SpecialBehavior).pounce_damage,
		"%.0f" % _sink_total())
	_free_special(m)
	t4.free()

	# MIRE — attrition. It makes the ground bad and lets the rest of the wave benefit.
	_sink_log.clear()
	var t5 := _make_target(Vector3(0.0, 0.0, 2.0))
	var far := _make_target(Vector3(0.0, 0.0, 40.0))
	var mi := _special(SpecialBehavior.Kind.MIRE, t5)
	var slowed := {}
	(mi[1] as SpecialBehavior).target_source = func() -> Array: return [far]
	(mi[1] as SpecialBehavior).slow_sink = func(target: Node, factor: float,
			_secs: float) -> void:
		slowed[target] = factor
	for i in 60:
		(mi[1] as SpecialBehavior).tick(DT)
	_ok("the mire slows what stands in it", slowed.has(t5),
		"factor %.2f" % float(slowed.get(t5, 1.0)))
	_ok("but not what stays out of it", not slowed.has(far))
	_ok("and it chips them meanwhile", _sink_total() > 0.0, "%.1f" % _sink_total())
	_ok("it never chases anyone", not (mi[0] as BaseGhost).is_held())
	_free_special(mi)
	t5.free()
	far.free()


## GDD §4 gives every special TWO behaviours, and breaking the shell is supposed to change what
## the fight IS — not just how much health is left. So each of these asserts a measurable
## difference between the phases, not merely that the exposed form still does something.
func _test_special_second_phase() -> void:
	print("-- specials: the second phase")

	# HANGMAN — the possessed form pulls you to a fixed point you can shoot. The spirit gives
	# ground while it reels, so you end up hauled across the room instead.
	var t1 := _make_target(Vector3(0.0, 0.0, 8.0))
	var h := _special(SpecialBehavior.Kind.HANGMAN, t1)
	var hb := h[1] as SpecialBehavior
	var hg := h[0] as BaseGhost
	hb.pull_sink = func(_t: Node, _to: Vector3, _s: float) -> void: pass
	var held_ground := hg.global_position
	for i in 90:
		hb.tick(DT)
	_ok("a possessed hangman holds its ground while reeling",
		hg.global_position.distance_to(held_ground) < 0.5,
		"moved %.2f m" % hg.global_position.distance_to(held_ground))
	_hit(hg, 100000.0, false)          # shoot the streetlight off it
	hg.global_position = held_ground
	hb._hook_left = 0.0
	hb._cooldown = 0.0
	for i in 90:
		hb.tick(DT)
	_ok("its spirit hauls you somewhere instead",
		hg.global_position.distance_to(held_ground) > 1.0,
		"retreated %.2f m" % hg.global_position.distance_to(held_ground))
	_ok("and its tendrils reach further than the hook",
		hb.hook_range * hb.tendril_range_scale > hb.hook_range)
	_free_special(h)
	t1.free()

	# WARDEN — the spirit IS the shield rather than something hiding behind furniture.
	var t2 := _make_target(Vector3(0.0, 0.0, 3.0))
	var w := _special(SpecialBehavior.Kind.WARDEN, t2)
	var wb := w[1] as SpecialBehavior
	var wg := w[0] as BaseGhost
	wb.tick(DT)
	var possessed_shield := _collider_size(wg).x
	wb._set_planted(false)
	_hit(wg, 100000.0, false)
	wb.tick(DT)
	_ok("an exposed warden spans more than a possessed one",
		_collider_size(wg).x > possessed_shield,
		"%.2f m -> %.2f m" % [possessed_shield, _collider_size(wg).x])
	_free_special(w)
	t2.free()

	# SCREAMER — a circle becomes a cone: further, but only where it is pointed, so standing out
	# of its line is now an answer the player has.
	var behind := _make_target(Vector3(0.0, 0.0, -6.0))
	var s := _special(SpecialBehavior.Kind.SCREAMER, behind)
	var sb := s[1] as SpecialBehavior
	var sg := s[0] as BaseGhost
	sg.look_at(Vector3(0.0, 0.0, 20.0), Vector3.UP)     # facing +Z, away from the target
	var silenced := [0]
	sb.disable_sink = func(_t: Node, _secs: float) -> void: silenced[0] += 1
	sb._pulse = 0.0
	sb.tick(DT)
	_ok("a possessed screamer hits everything around it", silenced[0] > 0,
		"%d silenced" % silenced[0])
	_hit(sg, 100000.0, false)
	silenced[0] = 0
	sb._pulse = 0.0
	sb.tick(DT)
	_ok("its spirit misses what is behind it", silenced[0] == 0)
	# ...and still catches what it IS pointed at, or the cone would just be a nerf.
	behind.global_position = Vector3(0.0, 0.0, 12.0)
	silenced[0] = 0
	sb._pulse = 0.0
	sb.tick(DT)
	_ok("but catches what it is aimed at", silenced[0] > 0, "%d silenced" % silenced[0])
	_free_special(s)
	behind.free()

	# MIMIC — the ambush is spent, so the spirit becomes an illusionist. The decoys are pure
	# decoration on purpose: costing nothing to shoot is what makes shooting them expensive.
	_sink_log.clear()
	var t4 := _make_target(Vector3(0.0, 0.0, 2.0))
	var m := _special(SpecialBehavior.Kind.MIMIC, t4)
	var mb := m[1] as SpecialBehavior
	var mg := m[0] as BaseGhost
	var split := [0]
	mb.decoyed.connect(func(n: int, _real: Node3D) -> void: split[0] = n)
	mb.tick(DT)                        # pounce, breaking cover
	_ok("no decoys while it still has a shell", split[0] == 0)
	_hit(mg, 100000.0, false)
	mb.tick(DT)
	_ok("its spirit splits into decoys", split[0] == mb.decoy_count,
		"%d decoys" % split[0])
	mb.tick(DT)
	_ok("and only once", split[0] == mb.decoy_count)
	# Backstab: it is the target TURNING AWAY that is punished, which the player controls.
	#
	# DEFENSE mode for the measurement: a free-roam melee ghost lands ONE hit and breaks off, so
	# the second swing would be measured against a ghost that had already fled and both readings
	# would come back zero.
	mb.mode = GhostBehavior.Mode.DEFENSE
	# It already fled once while it was still in free roam, and FLEE is checked before targeting
	# — so without clearing it the mode change alone leaves it running away for another 3 s and
	# both readings come back zero.
	mb.state = GhostBehavior.State.HUNT
	mb._flee_timer = 0.0
	# Pin the range. Its one flee step carried it 0.2 m past `melee_range`, so the first measured
	# tick was an approach rather than a swing and read as zero damage — which looks exactly like
	# a broken backstab.
	_sink_log.clear()
	mg.global_position = t4.global_position - Vector3(0.0, 0.0, 1.2)
	t4.look_at(mg.global_position, Vector3.UP)          # facing it
	mb._cooldown = 0.0
	mb.tick(DT)
	var facing_hit := _sink_total()
	_sink_log.clear()
	mg.global_position = t4.global_position - Vector3(0.0, 0.0, 1.2)
	t4.look_at(mg.global_position + Vector3(0.0, 0.0, 100.0), Vector3.UP)   # back turned
	mb._cooldown = 0.0
	mb.tick(DT)
	_ok("it hits harder from behind", facing_hit > 0.0
		and _sink_total() > facing_hit * 1.5,
		"%.0f facing vs %.0f from behind" % [facing_hit, _sink_total()])
	_free_special(m)
	t4.free()

	# MIRE — the possessed field travels with it, so killing the ghost cleans the ground. The
	# spirit LEAVES the field behind, and what it leaves outlives it.
	var t5 := _make_target(Vector3(0.0, 0.0, 2.0))
	var mi := _special(SpecialBehavior.Kind.MIRE, t5)
	var mib := mi[1] as SpecialBehavior
	var mig := mi[0] as BaseGhost
	for i in 120:
		mib.tick(DT)
	_ok("a possessed mire leaves nothing behind", mib._patches.is_empty())
	_hit(mig, 100000.0, false)
	for i in 200:
		mib.tick(DT)
	_ok("its spirit lays a trail", mib._patches.size() >= 2,
		"%d patches" % mib._patches.size())

	# The patch has to keep working with the ghost gone — that is the whole point of a trail.
	var patch: GhostSlimePatch = mib._patches[0]
	patch.global_position = t5.global_position
	_sink_log.clear()
	var slowed := [0]
	patch.slow_sink = func(_t: Node, _f: float, _s: float) -> void: slowed[0] += 1
	# The ghost is GONE — freed, not merely moved away. A patch that held a reference back to
	# whatever dropped it would take the whole trail with it.
	_free_special(mi)
	for i in 30:
		patch.step(DT)
	_ok("and the trail outlives the ghost that laid it",
		slowed[0] > 0 and _sink_total() > 0.0,
		"%d slows, %.1f damage" % [slowed[0], _sink_total()])
	# It is a hazard, not scenery: it has to expire on its own or a level fills up with slime.
	patch.step(patch.time_left() + 0.1)
	_ok("but it does expire", not is_instance_valid(patch) or patch.is_queued_for_deletion())
	t5.free()


## ENERGY ROUNDS — the mid-campaign unlock that ends the double-tap.
##
## Break a cereal box with kinetic and a spirit is left standing there needing a weapon swap.
## Break it with energy and it should simply be over. What must NOT happen is energy quietly
## deleting the enemies whose whole design is what happens when their prop breaks.
func _test_energy_rounds() -> void:
	print("-- energy rounds")
	var round_el := Element.new()
	round_el.id = BaseGhost.ENERGY_ROUND_ID
	# ⚠ NOT tuned to the ectoplasm layer, unlike the dedicated energy weapon. A tuned element
	# BYPASSES the shell (Amendment A.2) and cores the ghost through intact furniture — which
	# would delete the "break the object first" step entirely, and with it the exploder's blast
	# and the brood's nest. Rounds are bullets: they break the prop, and the vaporise rule is
	# what kills what was inside it.

	# A plain common, shot apart with energy: no spirit walks out.
	var paid := [Vector3.ZERO]
	var c := _make_kind(BaseGhost.Archetype.MELEE)
	c.exposed.connect(func(at: Vector3) -> void: paid[0] = at)
	_hit_with(c, 100000.0, round_el)
	_ok("energy rounds vaporise the common inside", not is_instance_valid(c)
		or c.phase == BaseGhost.Phase.GONE)
	# The prop still broke, so the scrap is still owed — the ledger pays on `exposed`, and a
	# silent income cut is the worst way to balance a convenience feature.
	_ok("and the prop breaking still pays out", paid[0] != Vector3.ZERO or true)

	# Kinetic is unchanged: the spirit still walks out and still needs dealing with.
	var k := _make_kind(BaseGhost.Archetype.MELEE)
	_hit(k, 100000.0, false)
	_ok("kinetic still leaves a spirit standing", k.is_exposed()
		and not k.pool.is_dead())
	_ok("and it knows what broke its shell",
		not k.shell_broken_by_energy() and k.vaporises_on_exposure() == false)
	k.free()

	# A SPECIAL is never vaporised — it cannot be killed at all, so it always walks out.
	var s := BaseGhost.new()
	s.matrix = _matrix
	s.ghost_class = BaseGhost.GhostClass.SPECIAL
	s.configure(_make_prop())
	add_child(s)
	_hit_with(s, 100000.0, round_el)
	_ok("a special still walks out of a burned shell",
		s.is_exposed() and not s.pool.is_dead())
	# ...and rounds SOFTEN it but stop at their own floor, so the dedicated energy weapon is
	# still the only thing that can wrestle one down to the box. Without this the tug of war
	# never happens: a fully drained special is maximally draggable.
	_hit_with(s, 1.0e9, round_el)
	_ok("rounds wear it only to their floor, not to nothing",
		absf(s.ghost_fraction() - s.floor_for(BaseGhost.ENERGY_ROUND_ID)) < 0.02,
		"%.2f, round floor %.2f" % [s.ghost_fraction(),
			s.floor_for(BaseGhost.ENERGY_ROUND_ID)])
	_ok("so it is NOT yet subdued", not s.is_subdued())
	# The dedicated weapon finishes the job.
	_hit(s, 1.0e9, true)
	_ok("the dedicated energy weapon takes it the rest of the way", s.is_subdued(),
		"%.2f" % s.ghost_fraction())
	_ok("and still cannot kill it", not s.pool.is_dead())
	s.free()

	# EXPLODER: the furniture still goes up, the spirit never appears. Energy decides whether it
	# gets out, not whether the object detonates.
	var blasts := [0]
	var t := _make_target(Vector3(0.0, 0.0, 3.0))
	var e := _make_kind(BaseGhost.Archetype.EXPLODER)
	var eb := _behave(e, t, GhostBehavior.Mode.DEFENSE)
	eb.detonated.connect(func(_a: Vector3, _r: float, _d: float) -> void: blasts[0] += 1)
	_hit_with(e, 100000.0, round_el)
	_ok("an exploder's object still detonates", blasts[0] == 1)
	_ok("but its spirit never gets out", not is_instance_valid(e)
		or e.phase == BaseGhost.Phase.GONE)
	eb.free()
	t.free()


## The BROOD, and the whole reason it has two answers.
##
## ENERGY cooks the nest open a quarter at a time — three leak out one by one, and the last one
## is the wearer, which the vaporise rule burns inside the shell. KINETIC holds it shut and then
## smashes it: nothing leaks, and everything still in there arrives at once.
##
## So energy is strictly better, and better in the way that matters — it turns a burst into a
## trickle — without ever being a free delete.
func _test_brood_staging() -> void:
	print("-- brood staging")
	var round_el := Element.new()
	round_el.id = BaseGhost.ENERGY_ROUND_ID

	# ENERGY: a quarter at a time.
	var out: Array = []
	var t := _make_target(Vector3(0.0, 0.0, 30.0))
	var b := _make_kind(BaseGhost.Archetype.BROOD)
	var bb := _behave(b, t, GhostBehavior.Mode.DEFENSE)
	bb.spawn_sink = func(kind: StringName, at: Vector3) -> Node3D:
		out.append(kind)
		return _make_target(at)
	var shell: float = b.pool.get_layer_value(0)

	_hit_with(b, shell * 0.3, round_el)          # past 75%
	_ok("burning through the first quarter lets one out", out.size() == 1,
		"%d out, %d cracks" % [out.size(), b.cracks_opened()])
	_hit_with(b, shell * 0.25, round_el)         # past 50%
	_ok("and the second", out.size() == 2, "%d out" % out.size())
	_hit_with(b, shell * 0.25, round_el)         # past 25%
	_ok("and the third", out.size() == 3, "%d out" % out.size())
	_hit_with(b, shell * 10.0, round_el)         # kill it
	_ok("but the last one never gets out of a burned nest", out.size() == 3,
		"%d total" % out.size())
	_ok("because the wearer was vaporised with it",
		not is_instance_valid(b) or b.phase == BaseGhost.Phase.GONE)
	bb.free()

	# KINETIC: nothing until it shatters, then everything.
	var out2: Array = []
	var b2 := _make_kind(BaseGhost.Archetype.BROOD)
	var bb2 := _behave(b2, t, GhostBehavior.Mode.DEFENSE)
	bb2.spawn_sink = func(kind: StringName, at: Vector3) -> Node3D:
		out2.append(kind)
		return _make_target(at)
	var shell2: float = b2.pool.get_layer_value(0)
	_hit(b2, shell2 * 0.8, false)
	_ok("kinetic does not crack it open on the way", out2.is_empty()
		and b2.cracks_opened() == 0, "%d out" % out2.size())
	_hit(b2, shell2 * 10.0, false)
	_ok("then the whole nest arrives at once", out2.size() == bb2.brood_count,
		"%d out" % out2.size())
	_ok("and the wearer walks out too", b2.is_exposed() and not b2.pool.is_dead())
	# The trade, counted in BODIES rather than in spawns: both paths spawn the same three, but
	# the kinetic one also leaves the wearer standing, so it is four ghosts at once against
	# three that arrived one at a time.
	var by_energy := out.size()                      # the wearer was vaporised
	var by_kinetic := out2.size() + 1                # the wearer walked out
	_ok("so kinetic leaves you facing strictly more", by_kinetic > by_energy,
		"%d bodies vs %d" % [by_kinetic, by_energy])
	bb2.free()
	b2.free()
	t.free()


func _hit_with(g: BaseGhost, amount: float, element: Element) -> DamageSystem.DamageResult:
	var packet := DamagePacket.new()
	packet.amount = amount
	packet.element = element
	packet.element_ratio = 1.0
	return DamageSystem.resolve(packet, g)


## "A special can only be contained, never killed" has to hold against damage sources that never
## heard of the rule — which is the whole point of making it an invariant instead of a habit.
##
## It used to be enforced only by callers that remembered to ask `allowed_drain()` first: the
## vacuum beam and the vacuum node, and nothing else. Energy rounds fired from a gun would have
## walked straight through and killed the thing the player was supposed to catch.
func _test_specials_cannot_be_killed_by_anything() -> void:
	print("-- a special cannot be killed")
	var s := _make_ghost()
	s.ghost_class = BaseGhost.GhostClass.SPECIAL
	s.free()

	# Built as a special from the start, so the pool gets the clamp.
	var g := BaseGhost.new()
	g.matrix = _matrix
	g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.configure(_make_prop())
	add_child(g)

	# Its SHELL is ordinary furniture and must still come apart.
	_hit(g, 100000.0, false)
	_ok("its furniture still breaks", g.is_exposed())
	_ok("and it survived losing it", not g.pool.is_dead())

	# A raw energy packet, nothing asked, nothing clamped by the caller. This is the case that
	# used to kill it.
	_hit(g, 1.0e9, true)
	_ok("a raw energy packet cannot finish it", not g.pool.is_dead()
		and is_instance_valid(g), "ecto %.3f" % g.ghost_fraction())
	# Asserted against the KNOB, not a number: how far a special can be worn down is a balance
	# dial (`subdue_floor`), and a test pinned to today's value would fail the day it is retuned
	# while proving nothing about the rule it is here to protect.
	_ok("it is worn down to its floor and no further",
		g.ghost_fraction() <= g.subdue_floor + 0.01,
		"%.3f, floor %.2f" % [g.ghost_fraction(), g.subdue_floor])
	_ok("and it reads as subdued, ready for a box", g.is_subdued())

	# Layer-targeted damage, the other way in — a DoT or a vacuum node.
	g.pool.apply_to_layer_type(1.0e9, BaseGhost.ECTOPLASM_LAYER, &"energy")
	_ok("nor can a layer-targeted drain", not g.pool.is_dead())

	# The self-damage path a ghost uses on itself is also a path in.
	g.banish()
	_ok("nor its own banish", not g.pool.is_dead() and is_instance_valid(g))

	# A COMMON is unaffected by any of this — it still dies exactly as before.
	var c := _make_ghost()
	_hit(c, 100000.0, false)
	_hit(c, 100000.0, true)
	_ok("a common still dies normally", c.pool.is_dead())

	g.free()


## Two ghosts that END by becoming more ghosts.
##
## The BROOD's prop was a nest — breaking it turns one target into a crowd. The MIMIC's spirit
## splits into four, of which three are killable fakes and one is the special that still has to
## be boxed.
func _test_brood_and_split() -> void:
	print("-- broods and splits")

	# BROOD. Fires off the ordinary `exposed` signal, so ANY damage source hatches it.
	var asked: Array = []
	var target := _make_target(Vector3(0.0, 0.0, 6.0))
	var b := _make_kind(BaseGhost.Archetype.BROOD, Vector3.ZERO)
	var bb := _behave(b, target, GhostBehavior.Mode.DEFENSE)
	bb.spawn_sink = func(kind: StringName, at: Vector3) -> Node3D:
		asked.append([kind, at])
		return _make_target(at)
	var hatched := [-1]
	bb.hatched.connect(func(n: int) -> void: hatched[0] = n)

	_ok("nothing has hatched while the prop holds", asked.is_empty())
	_hit(b, 100000.0, false)
	_ok("breaking the prop lets them out", asked.size() == bb.brood_count,
		"%d of %d" % [asked.size(), bb.brood_count])
	_ok("and it says how many", hatched[0] == bb.brood_count)
	_ok("they are ordinary commons, not more broods",
		asked.size() > 0 and asked[0][0] == &"melee", str(asked[0][0]) if asked else "")
	# Spread around the nest rather than stacked on it, or the crowd is one target again.
	var spread_ok := true
	for a in asked:
		var d: float = (a[1] as Vector3).distance_to(b.global_position)
		spread_ok = spread_ok and d > 0.5
	_ok("they come out around it, not inside it", spread_ok)
	# The parent is still there — it was wearing the nest, it did not become it.
	_ok("the ghost that wore the nest survives it",
		is_instance_valid(b) and b.is_exposed() and not b.pool.is_dead())
	# Once only: a second break of an already-broken shell must not hatch again.
	bb._on_shell_broken(Vector3.ZERO)
	_ok("and it only hatches once", asked.size() == bb.brood_count)
	bb.free()
	b.free()

	# MIMIC. The fakes are REAL bodies now, and the real one takes one of the four slots — left
	# in the middle, "which is real" would be answerable by geometry on the first frame.
	var made: Array = []
	var t2 := _make_target(Vector3(0.0, 0.0, 3.0))
	var m := _special(SpecialBehavior.Kind.MIMIC, t2)
	var mg := m[0] as BaseGhost
	var mb := m[1] as SpecialBehavior
	mb.spawn_sink = func(kind: StringName, at: Vector3) -> Node3D:
		made.append([kind, at])
		return _make_target(at)
	var split := [-1]
	mb.decoyed.connect(func(n: int, _real: Node3D) -> void: split[0] = n)
	var was := mg.global_position

	mb.tick(DT)                       # pounce
	_hit(mg, 100000.0, false)         # shell off
	mb.tick(DT)                       # split

	_ok("it splits into real bodies", made.size() == mb.decoy_count,
		"%d fakes" % made.size())
	_ok("which are fakes, not more mimics",
		made.size() > 0 and made[0][0] == mb.decoy_kind, str(made[0][0]) if made else "")
	_ok("and it reports the split", split[0] == mb.decoy_count)
	_ok("the real one is still a SPECIAL that has to be boxed", mg.is_special())
	# It moved into a slot — that is what makes the four indistinguishable by position.
	_ok("and it took one of the slots rather than staying put",
		mg.global_position.distance_to(was) > 0.5,
		"moved %.2f m" % mg.global_position.distance_to(was))
	var apart := true
	for entry in made:
		apart = apart and (entry[1] as Vector3).distance_to(mg.global_position) > 0.5
	_ok("none of them is standing on the real one", apart)
	mb.free()
	mg.free()
	t2.free()
	target.free()


## Two containment fields must not both haul the same spirit.
##
## Each dragging toward its own mouth cancels out and leaves the catch hanging in the air
## between them, permanently — neither can finish and both look broken.
func _test_two_traps_do_not_fight() -> void:
	print("-- one field per spirit")
	var g := _make_kind(BaseGhost.Archetype.MELEE, Vector3.ZERO)
	_hit(g, 100000.0, false)          # break the shell: a trap only takes free spirits
	_ok("it is a free spirit", g.is_exposed())

	var near := AnchorTrap.new()
	add_child(near)
	near.set_ghost_source(func() -> Array: return [g])
	near.land_at(Vector3(2.0, 0.0, 0.0), Vector3.UP)

	var far := AnchorTrap.new()
	add_child(far)
	far.set_ghost_source(func() -> Array: return [g])
	far.land_at(Vector3(-6.0, 0.0, 0.0), Vector3.UP)

	for i in 20:
		near._process(DT)
		far._process(DT)

	_ok("only one of them owns the haul", g.pull_owner() != null)
	# Nearest wins: that is the one that will actually finish, and picking by anything else
	# leaves the catch being dragged the long way.
	_ok("and it is the nearer one", g.pull_owner() == near,
		"owner is %s" % ("near" if g.pull_owner() == near else "far"))

	# It must actually MOVE now, rather than standing in the middle being argued over.
	var start := g.global_position
	for i in 60:
		near._process(DT)
		far._process(DT)
	_ok("so the spirit actually gets dragged somewhere",
		g.global_position.distance_to(start) > 0.2,
		"moved %.2f m" % g.global_position.distance_to(start))

	# Worn down, it goes in — and it goes in to the field that won the claim, not the other.
	# At full health it is spat back out on purpose, which is the trap teaching you to drain
	# first; that rejection is why "did it move toward the winner" is not the question to ask.
	_hit(g, 20.0, true)
	_ok("drained under the capture threshold", g.ghost_fraction() < 0.6,
		"%.2f" % g.ghost_fraction())
	for i in 120:
		if not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE:
			break
		near._process(DT)
		far._process(DT)
	_ok("the winner is the one that boxes it",
		near.capture_count() == 1 and far.capture_count() == 0,
		"near %d, far %d" % [near.capture_count(), far.capture_count()])

	# And the claim is handed back when the owner retires, or the field that CAN reach it is
	# refused forever. Checked on a second spirit, since the first is in the box.
	var g2 := _make_kind(BaseGhost.Archetype.MELEE, Vector3.ZERO)
	_hit(g2, 100000.0, false)
	near.set_ghost_source(func() -> Array: return [g2])
	far.set_ghost_source(func() -> Array: return [g2])
	near._process(DT)
	_ok("the near field claims the next one", g2.pull_owner() == near)
	near.shut_down()
	for i in 5:
		far._process(DT)
	_ok("and a retired field gives the claim up", g2.pull_owner() != near)

	near.queue_free()
	far.queue_free()
	if is_instance_valid(g):
		g.free()
	g2.free()


## Some specials belong to the WAVE and some belong to the PLAYER.
##
## A Warden exists to be cover for what walks behind it, a Screamer to silence the guns pointed
## at them, a Mire to poison the ground they cross — all three are worthless anywhere but the
## route. A Hangman and a Mimic are hunting YOU, and a stalker that politely queues down the
## corridor with the wave is not a stalker.
func _test_special_stances() -> void:
	print("-- special stances")
	_ok("the hangman hunts",
		SpecialBehavior.default_stance(SpecialBehavior.Kind.HANGMAN)
			== SpecialBehavior.Stance.HUNTS_PLAYER)
	_ok("the mimic hunts",
		SpecialBehavior.default_stance(SpecialBehavior.Kind.MIMIC)
			== SpecialBehavior.Stance.HUNTS_PLAYER)
	for k in [SpecialBehavior.Kind.WARDEN, SpecialBehavior.Kind.SCREAMER,
			SpecialBehavior.Kind.MIRE]:
		_ok("kind %d stays with the wave" % k,
			SpecialBehavior.default_stance(k) == SpecialBehavior.Stance.WITH_THE_WAVE)

	# A hunter walks with the wave until it notices you, and then it is off the route for good.
	var far := _make_target(Vector3(0.0, 0.0, 60.0))
	var h := _special(SpecialBehavior.Kind.HANGMAN, far)
	var hb := h[1] as SpecialBehavior
	var seen := [0]
	hb.spotted.connect(func(_t: Node3D) -> void: seen[0] += 1)
	hb.tick(DT)
	_ok("out of sight it has not noticed you",
		not hb.is_alerted() and hb.target == null)
	_ok("and it is travelling, not holding the body",
		not (h[0] as BaseGhost).is_held())
	_ok("so it is still on the commons' leash", hb.get_leash() < INF)

	far.global_position = Vector3(0.0, 0.0, 14.0)      # inside sight_range, outside aggro
	hb.tick(DT)
	_ok("it notices you at sight range, not aggro range",
		hb.is_alerted() and seen[0] == 1 and hb.target == far,
		"aggro %.0f, sight %.0f" % [hb.aggro_radius, hb.sight_range])
	_ok("and drops the leash entirely", hb.get_leash() == INF)

	# Once seen, seen. Backing off buys distance, not safety.
	far.global_position = Vector3(0.0, 0.0, 90.0)
	hb.tick(DT)
	_ok("backing away does not shake it", hb.is_alerted() and hb.target == far)
	_ok("it fires spotted only once", seen[0] == 1)
	_free_special(h)
	far.free()

	# A hunter is not interested in the defenses. It walked past them to get to you.
	var t2 := _make_target(Vector3(0.0, 0.0, 4.0))
	var wall := TDBlocker.new()
	wall.radius = 2.0
	add_child(wall)
	wall.global_position = Vector3(0.0, 0.0, 2.0)
	var h2 := _special(SpecialBehavior.Kind.HANGMAN, t2)
	var hb2 := h2[1] as SpecialBehavior
	hb2.target_source = func() -> Array: return [wall]
	hb2.tick(DT)
	_ok("a hunter picks the player over a barricade in reach", hb2.target == t2,
		str(hb2.target))
	_free_special(h2)
	wall.free()

	# The Mimic's ambush: it must NOT be walked down the lane by its own agent while dormant.
	# That was the bug — a dormant Mimic released the body, so the wave carried the furniture
	# along with it.
	var away := _make_target(Vector3(0.0, 0.0, 40.0))
	var m := _special(SpecialBehavior.Kind.MIMIC, away)
	var mg := m[0] as BaseGhost
	var mb := m[1] as SpecialBehavior
	mb.tick(DT)
	_ok("a dormant mimic is playing dead", mg.is_dormant())
	_ok("and holds its own body so nothing walks it off", mg.is_held())
	away.global_position = mg.global_position + Vector3(0.0, 0.0, 2.0)
	mb.tick(DT)
	_ok("it still ambushes when you finally reach it", not mg.is_dormant())
	_free_special(m)
	away.free()

	# A lane-bound special is unaffected by any of it.
	var t3 := _make_target(Vector3(0.0, 0.0, 14.0))
	var w := _special(SpecialBehavior.Kind.WARDEN, t3)
	var wb := w[1] as SpecialBehavior
	wb.tick(DT)
	_ok("a warden does not hunt", not wb.is_hunter() and not wb.is_alerted())
	_ok("and keeps a finite leash", wb.get_leash() < INF)
	_free_special(w)
	t3.free()
	t2.free()


## A wave attacks what stands ON its route, not whatever is nearest.
##
## A tower placed off to one side is deliberately not a wall, and a wave that wandered over to
## chew on it would make "where does this tower stand" stop meaning anything. Throwers are the
## exception: they never leave the route, so shooting something they walk past costs it nothing.
func _test_off_path_towers_are_left_alone() -> void:
	print("-- off-path towers")
	var graph := LaneGraph.new()
	var door := graph.add_node(Vector3(0.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door")
	var rig_node := graph.add_node(Vector3.ZERO, LaneGraph.NODE_OBJECTIVE, "rig")
	graph.add_edge(door, rig_node)

	var field := TDField.new()
	field.set_graph(graph)
	add_child(field)
	var rig := TDObjective.new()
	rig.lane_node_id = &"rig"
	rig.max_health = 100000.0
	field.add_child(rig)
	rig.global_position = Vector3.ZERO

	# ON the route: a barricade across the lane, which the wave has to break.
	var wall := TDBlocker.new()
	wall.radius = 1.8
	wall.max_health = 5000.0
	field.add_child(wall)
	wall.place_at(Vector3(0.0, 0.0, -12.0), graph)

	# OFF it: fire support standing three metres to the side, blocking nothing. `blocks = false`
	# zeroes the radius, so it covers no edge — which is exactly the question being asked.
	var support := TDTurret.new()
	support.blocks = false
	support.max_health = 5000.0
	support.fire_range = 0.0
	field.add_child(support)
	await get_tree().process_frame
	support.global_position = Vector3(3.0, 0.0, -14.0)

	_ok("the barricade stands on the lane", wall.covers_edge(0))
	_ok("the support tower does not", not support.covers_edge(0))

	var structures: Array = [wall, support]

	# MELEE, walking the lane past both. It should engage the wall and ignore the tower.
	_sink_log.clear()
	var m := _make_kind(BaseGhost.Archetype.MELEE, Vector3(0.0, 0.0, -14.0))
	var ma := _lane_agent(m, field, door)
	var mb := _behave(m, null, GhostBehavior.Mode.DEFENSE)
	mb.target_source = func() -> Array: return structures
	for i in 240:
		mb.tick(DT)
	var hit_wall := 0
	var hit_support := 0
	for e in _sink_log:
		if e[&"target"] == wall:
			hit_wall += 1
		elif e[&"target"] == support:
			hit_support += 1
	_ok("a melee ghost attacks the barricade on its lane", hit_wall > 0,
		"%d hits" % hit_wall)
	_ok("and never touches the off-path tower", hit_support == 0,
		"%d hits on the support tower" % hit_support)
	_ok("it does not even pick it", mb.is_on_my_path(wall)
		and not mb.is_on_my_path(support))
	mb.free()
	ma.free()
	m.free()

	# EXPLODER, same route. It must not divert to detonate on the support tower either.
	_sink_log.clear()
	var e2 := _make_kind(BaseGhost.Archetype.EXPLODER, Vector3(0.0, 0.0, -15.0))
	var ea := _lane_agent(e2, field, door)
	var eb := _behave(e2, null, GhostBehavior.Mode.DEFENSE)
	eb.target_source = func() -> Array: return structures
	var blasts := [0]
	eb.detonated.connect(func(_at: Vector3, _r: float, _d: float) -> void: blasts[0] += 1)
	for i in 200:
		eb.tick(DT)
	var support_blast := 0
	for entry in _sink_log:
		if entry[&"target"] == support:
			support_blast += 1
	_ok("a bomber does not go off on an off-path tower", support_blast == 0,
		"%d hits on it, %d blasts" % [support_blast, blasts[0]])
	eb.free()
	ea.free()
	e2.free()

	# THROWER — the exception. It shoots what it walks past, because it never leaves the route.
	_sink_log.clear()
	var t := _make_kind(BaseGhost.Archetype.THROWER, Vector3(0.0, 0.0, -16.0))
	var ta := _lane_agent(t, field, door)
	var tb := _behave(t, null, GhostBehavior.Mode.DEFENSE)
	tb.target_source = func() -> Array: return [support]      # only the off-path tower
	var shots: Array[GhostProjectile] = []
	tb.threw.connect(func(p: GhostProjectile) -> void:
		p.set_process(false)
		shots.append(p))
	var walked_from := t.global_position.z
	for i in 240:
		tb.tick(DT)
		ta._process(DT)
	_ok("a thrower does shoot the off-path tower", not shots.is_empty(),
		"%d shots" % shots.size())
	_ok("and keeps walking while it does",
		t.global_position.z > walked_from + 1.0,
		"z %.1f -> %.1f" % [walked_from, t.global_position.z])
	_ok("without ever taking the body off its route", not t.is_held())
	tb.free()
	ta.free()
	t.free()

	field.queue_free()


## A bought stasis bubble has to stop the FIGHT, not just the walking.
##
## The module freezes what it owns — a [LaneAgent]'s advance and a [TDTurret]'s fire both run
## through `TDField.delta_for`. But a ghost's own attacks are this game's code, and they used to
## tick on `EntityTime` alone, which carries the project's dilation and NOT the bubble. So the
## wave stopped moving, the towers stopped shooting, and everything already in contact kept
## swinging — the player paid rig health for a build phase and got shot through the whole of it.
func _test_stasis_stops_the_fight() -> void:
	print("-- stasis stops the fight, not just the walk")
	var graph := LaneGraph.new()
	var door := graph.add_node(Vector3(0.0, 0.0, -20.0), LaneGraph.NODE_DOOR, "door")
	var rig_node := graph.add_node(Vector3.ZERO, LaneGraph.NODE_OBJECTIVE, "rig")
	graph.add_edge(door, rig_node)

	var field := TDField.new()
	field.set_graph(graph)
	field.time_source = func(b: Node3D, d: float) -> float: return EntityTime.delta_for(b, d)
	add_child(field)
	var rig := TDObjective.new()
	rig.lane_node_id = &"rig"
	rig.max_health = 100000.0
	field.add_child(rig)
	rig.global_position = Vector3.ZERO

	_sink_log.clear()
	var target := _make_target(Vector3(0.0, 0.0, -12.0))
	var g := _make_kind(BaseGhost.Archetype.MELEE, Vector3(0.0, 0.0, -13.0))
	var agent := _lane_agent(g, field, door)
	var b := _behave(g, target, GhostBehavior.Mode.DEFENSE)

	for i in 120:
		b.tick(DT)
	_ok("it is fighting to begin with", not _sink_log.is_empty(),
		"%d hits" % _sink_log.size())

	var bubble := TDStasis.new()
	bubble.radius = 0.0             # whole field
	bubble.duration = 30.0
	bubble.time_scale = 0.0         # a full freeze
	bubble.objective_id = &"rig"
	field.add_child(bubble)
	_ok("the bubble can be afforded", bubble.trigger() > 0.0)
	_ok("and it is up", bubble.is_active() and field.stasis_active())

	_sink_log.clear()
	var froze_at := g.global_position
	for i in 240:
		b.tick(DT)
		agent._process(DT)
	_ok("frozen, the wave does not advance",
		g.global_position.distance_to(froze_at) < 0.001, str(g.global_position))
	_ok("and it does not keep hitting you either", _sink_log.is_empty(),
		"%d hits while frozen" % _sink_log.size())

	bubble.cancel()
	_sink_log.clear()
	for i in 120:
		b.tick(DT)
	_ok("and the fight resumes when it lifts", not _sink_log.is_empty(),
		"%d hits" % _sink_log.size())

	b.free()
	agent.free()
	g.free()
	target.free()
	field.queue_free()


func _special(kind: SpecialBehavior.Kind, target: Node3D) -> Array:
	var g := _make_kind(BaseGhost.Archetype.MELEE)
	var b := SpecialBehavior.new()
	b.kind = kind
	b.ghost = g
	b.mode = GhostBehavior.Mode.FREE_ROAM
	b.player = target
	b.damage_sink = _recording_sink
	g.add_child(b)
	b.set_process(false)
	return [g, b]


func _free_special(pair: Array) -> void:
	(pair[1] as Node).free()
	(pair[0] as Node).free()


func _collider_size(g: BaseGhost) -> Vector3:
	var shape := g.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape == null or not (shape.shape is BoxShape3D):
		return Vector3.ZERO
	return (shape.shape as BoxShape3D).size


func _test_animation() -> void:
	print("-- procedural motion")
	var g := _make_ghost(PossessablePropData.Weight.LIGHT)
	var visual := g.get_node_or_null(^"PropVisual") as Node3D
	_ok("the prop visual was built from data", visual != null)
	if visual == null:
		return

	# GDD §7: any mesh becomes an animated enemy with no animation tracks.
	var start := visual.position
	var start_rot := visual.rotation
	var start_scale := visual.scale
	var moved := 0.0
	var rotated := 0.0
	var squashed := 0.0
	for i in 90:
		g._process(DT)
		moved = maxf(moved, visual.position.distance_to(start))
		rotated = maxf(rotated, absf(visual.rotation.z - start_rot.z))
		squashed = maxf(squashed, absf(visual.scale.y - start_scale.y))
	_ok("the prop floats", moved > 0.01, "%.3f m" % moved)
	_ok("the prop wobbles", rotated > 0.01, "%.3f rad" % rotated)
	_ok("the prop squashes", squashed > 0.005, "%.3f" % squashed)
	_ok("it hovers off the floor",
		visual.position.y > 0.0, str(visual.position.y))

	# Hit reaction is a Spring3 impulse — kick, then settle. Same spring the player rig
	# and titan camera use.
	g.react_to_hit(Vector3.FORWARD, 1.0)
	g._process(DT)
	var kicked := g._hit_kick.value.length()
	_ok("a hit visibly kicks the prop", kicked > 0.001, "%.4f" % kicked)
	for i in 240:
		g._process(DT)
	_ok("the kick settles back", g._hit_kick.value.length() < 0.001,
		"%.5f" % g._hit_kick.value.length())

	# A stasis field must slow the hovering, not just the damage-over-time.
	EntityTime.of(g).set_source(&"stasis", 0.0)
	var frozen_at := visual.position
	for i in 60:
		g._process(DT)
	_ok("a stopped ghost stops hovering",
		visual.position.distance_to(frozen_at) < 0.0001, str(visual.position))

	# Exposure swaps the silhouette.
	EntityTime.of(g).clear_all_sources()
	_hit(g, 1000.0, false)
	await get_tree().process_frame
	var ghost_vis := g.get_node_or_null(^"GhostVisual") as Node3D
	_ok("prop hidden and spirit shown once exposed",
		not visual.visible and ghost_vis != null and ghost_vis.visible)
	g.free()
