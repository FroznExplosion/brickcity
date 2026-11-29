class_name DefenseScene
extends Node3D
## The defense scene (scenes/defense.tscn, Docs/Defense.md): tower defense on a
## baseplate. Waves of brick zombies come in at three gates and walk the lanes to
## the core; the player builds walls and towers in their way and fights beside
## them on foot with the game's own gun.
##
##     godot --path . res://scenes/defense.tscn
##     godot --headless --path . --fixed-fps 60 res://scenes/defense.tscn -- --gate
##
## Everything tower-defense is the module in scripts/td/ (its README): lanes,
## the field, blockers and turrets, the builder and its purse, the waves. What is
## this game's is behind the module's seams: the player is FpsRig's (pawn, gun,
## HUD -- PlayerKit), an enemy is a Pawn walked by its LaneAgent (DefenseEnemy),
## and a turret's shot is damage to that pawn's HealthPool (_turret_damage).
##
## Keys: B build (again: next item, then off) . LMB place, again to set a wall's
## facing . RMB scrap (65% back) . U upgrade the tower looked at . Enter send the
## wave now . R restart after a loss.

const LEVEL := "baseplate"
const GROUND_SIZE := 150.0
const START_BRICKS := 260.0
const CORE_HEALTH := 3000.0
const PLAYER_START := Vector3(0.0, 0.0, 26.0)
const RESPAWN_AFTER := 4.0
const BUILD_SECONDS := 30.0
const BUILD_SECONDS_LATER := 18.0
## Ground under the crosshair, no farther than this.
const BUILD_REACH := 40.0

var field: TDField
var graph: LaneGraph
var lanes: LaneView
var builder: TDBuilder
var director: TDWaveDirector
var core: TDObjective
var bricks: DefenseBricks
var services: AIServices
var cam: PlayerCamera
var pawn: Pawn
var player: PlayerController
var gun: GunController
var view: PlayerView
var kit: PlayerKit

var kills := 0
var turret_kills := 0
var turret_shots := 0
var blocker_hits := 0.0
var core_hits := 0.0
var spawned := 0
var rounds_cleared := 0
var guns_dropped := 0

var _gate := false
var _building := false
var _over := false
var _event := ""
var _event_until := 0.0
var _hud: Label
var _banner: Label
var _holder: Node3D
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_gate = "--gate" in OS.get_cmdline_user_args()
	_rng.seed = 0xDEF3
	_build_world()
	_build_field()
	_build_core()
	_build_builder()
	_build_director()
	_build_player()
	_build_hud()
	if _gate:
		_run_gate.call_deferred()
	else:
		director.start()


# --------------------------------------------------------------------------- world

func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color("4f8fd8")
	sm.sky_horizon_color = Color("b9d6f2")
	sm.ground_horizon_color = Color("b9d6f2")
	sky.sky_material = sm
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -35.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	add_child(sun)

	# The baseplate: a slab you stand on, green, studs drawn by its shader.
	var ground := StaticBody3D.new()
	ground.name = "Baseplate"
	ground.collision_layer = Layers.WORLD
	ground.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(GROUND_SIZE, 2.0, GROUND_SIZE)
	shape.shape = box
	shape.position.y = -1.0
	ground.add_child(shape)
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(GROUND_SIZE, GROUND_SIZE)
	mi.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = DefenseLooks.as_brick(DefenseLooks.GREEN)   # a green baseplate
	gm.roughness = 0.7
	gm.albedo_texture = _stud_texture()
	gm.uv1_scale = Vector3(GROUND_SIZE / DefenseLooks.STUD, GROUND_SIZE / DefenseLooks.STUD, 1.0)
	gm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mi.material_override = gm
	ground.add_child(mi)
	add_child(ground)
	_holder = Node3D.new()
	_holder.name = "Holder"
	add_child(_holder)
	bricks = DefenseBricks.new()
	add_child(bricks)


## One stud seen from above, for the baseplate: a ring of shade round a disc.
static func _stud_texture() -> ImageTexture:
	var n := 32
	var img := Image.create(n, n, true, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var d := Vector2(x + 0.5 - n * 0.5, y + 0.5 - n * 0.5).length() / (n * 0.5)
			var v := 1.0
			if d < 0.6:
				v = 1.08 - 0.12 * smoothstep(0.0, 0.6, d)
			elif d < 0.7:
				v = 0.78
			img.set_pixel(x, y, Color(v, v, v))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Some brick scenery off the lanes, so the plate is a place.
func _scenery() -> void:
	var spots := [Vector3(-22, 0, -32), Vector3(20, 0, -36), Vector3(-34, 0, 14),
			Vector3(34, 0, 12), Vector3(14, 0, 34), Vector3(-14, 0, 36), Vector3(-6, 0, -44)]
	var colours := [DefenseLooks.GREY, DefenseLooks.DARK, DefenseLooks.LIGHT_GREY, DefenseLooks.WARM_GREY]
	for s in spots:
		var p := Node3D.new()
		add_child(p)
		p.position = s
		p.rotation.y = _rng.randf() * TAU
		for i in _rng.randi_range(3, 7):
			var w := _rng.randi_range(2, 6)
			var d := _rng.randi_range(2, 4)
			var at := Vector3(_rng.randf_range(-1.5, 1.5), 0.0, _rng.randf_range(-1.5, 1.5))
			var h := _rng.randi_range(0, 2)
			DefenseLooks.brick(p, Vector2i(w, d), 3, at + Vector3.UP * h * DefenseLooks.BRICK,
					colours[_rng.randi() % colours.size()])


# --------------------------------------------------------------------------- lanes

## Three gates. North and east meet at a junction before the core; west comes
## round on its own. Long final legs on purpose: a broken wall must leave time
## to build again (the module's "no fallback" warning, LaneAuthor.validate_defense).
func _level_graph() -> LaneGraph:
	var g := LaneGraph.new()
	var dn := g.add_node(Vector3(0.0, 0.0, -60.0), LaneGraph.NODE_DOOR, "gate_north")
	var de := g.add_node(Vector3(56.0, 0.0, -24.0), LaneGraph.NODE_DOOR, "gate_east")
	var dw := g.add_node(Vector3(-56.0, 0.0, -10.0), LaneGraph.NODE_DOOR, "gate_west")
	var j := g.add_node(Vector3(4.0, 0.0, -18.0), LaneGraph.NODE_JUNCTION, "crossing")
	var c := g.add_node(Vector3(0.0, 0.0, 10.0), LaneGraph.NODE_OBJECTIVE, "core")
	_lane(g, dn, j, [Vector3(-8.0, 0.0, -46.0), Vector3(8.0, 0.0, -32.0)])
	_lane(g, de, j, [Vector3(40.0, 0.0, -30.0), Vector3(22.0, 0.0, -14.0)])
	_lane(g, j, c, [Vector3(-2.0, 0.0, -6.0)])
	_lane(g, dw, c, [Vector3(-40.0, 0.0, 2.0), Vector3(-30.0, 0.0, 18.0), Vector3(-14.0, 0.0, 16.0)])
	return g


func _lane(g: LaneGraph, from: int, to: int, markers: Array) -> int:
	var e := g.add_edge(from, to)
	g.set_edge_marker_list(e, PackedVector3Array(markers))
	g.set_edge_width(e, 2.2)
	return e


func _build_field() -> void:
	graph = _level_graph()
	field = TDField.new()
	field.name = "TDField"
	field.set_graph(graph)
	field.time_source = func(b: Node3D, d: float) -> float: return EntityTime.delta_for(b, d)
	add_child(field)
	field.agent_arrived.connect(func(_a: LaneAgent, _o: TDObjective) -> void:
		_say("they are at the core!"))
	lanes = LaneView.new()
	lanes.name = "Lanes"
	add_child(lanes)
	lanes.set_graph(graph)
	for d in graph.doors():
		var g := DefenseLooks.gate()
		add_child(g)
		var at := graph.node_position(d)
		g.position = at
		var to := graph.node_position(graph.edge_to(graph.outgoing(d)[0])) - at
		g.rotation.y = atan2(to.x, to.z)
	_scenery()


func _build_core() -> void:
	core = TDObjective.new()
	core.name = "Core"
	core.lane_node_id = &"core"
	core.max_health = CORE_HEALTH
	core.attack_radius = 2.9
	core.critical = true
	core.add_child(DefenseBuild.make(bricks, &"core", CORE_HEALTH))
	field.add_child(core)
	core.global_position = graph.node_position(graph.find_node_by_id("core"))
	core.damaged.connect(func(amount: float, left: float) -> void:
		core_hits += amount
		if left < 0.3:
			_say("the core is failing -- %d%%" % roundi(left * 100.0)))
	core.destroyed.connect(_on_lost)


## A turret's gun on top of its brick column: the block-out head, which turns
## (a static chunk cannot), at the height of the build's top.
func _gun_on_top(t: TDTurret, id: StringName, look: Node3D, head: Node3D) -> void:
	look.remove_child(head)
	look.free()
	var r := DefenseBricks.recipe(id)
	head.position = Vector3.UP * (r.chunk_dims().y * BrickWorld.get_plate_metres() if r != null else 2.0)
	t.add_child(head)
	t.head = head


# --------------------------------------------------------------------------- building

func _build_builder() -> void:
	builder = TDBuilder.new()
	builder.name = "TDBuilder"
	builder.set_balance(TDBuilder.MAIN, START_BRICKS)
	builder.refund_fraction = 0.65
	builder.salvage_fraction = 0.4
	builder.breach_bounty = 120.0
	builder.min_spacing = 2.4
	builder.min_agent_gap = 1.2
	field.add_child(builder)
	builder.add_entry(&"wall", "Brick Wall", 40.0,
			func() -> TDDamageable: return _make_wall(false),
			func() -> Node3D: return _make_wall(true), 1, true,
			PackedFloat32Array([30.0, 70.0]))
	builder.add_entry(&"blaster", "Stud Blaster", 100.0,
			func() -> TDDamageable: return _make_blaster(false),
			func() -> Node3D: return _make_blaster(true), 0, false,
			PackedFloat32Array([90.0, 200.0]))
	builder.add_entry(&"cannon", "Brick Cannon", 180.0,
			func() -> TDDamageable: return _make_cannon(false),
			func() -> Node3D: return _make_cannon(true), 0, false,
			PackedFloat32Array([160.0, 340.0]))
	builder.upgrade_sink = _apply_level
	builder.built.connect(func(_i: TDDamageable, id: StringName) -> void:
		_say("%s built" % builder.entry_by_id(id).get("name", id)))
	builder.refunded.connect(func(_id: StringName, amount: float) -> void:
		_say("scrapped, +%d bricks" % roundi(amount)))
	builder.salvaged.connect(func(_id: StringName, amount: float) -> void:
		_say("a tower fell -- %d bricks salvaged" % roundi(amount)))
	builder.bounty_granted.connect(func(amount: float) -> void:
		_say("THEY ARE THROUGH -- %d bricks to build again" % roundi(amount)))
	builder.upgraded.connect(func(_i: TDDamageable, level: int, _c: float) -> void:
		_say("upgraded to level %d" % level))
	builder.aiming_started.connect(func(_at: Vector3) -> void:
		_say("turn to face the wall's way, click again"))
	builder.rejected.connect(func(reason: StringName) -> void:
		_say({
			&"cost": "not enough bricks",
			&"off_lane": "a wall has to stand on a lane",
			&"too_close": "too close to something already built",
			&"occupied": "something is standing there",
			&"max_level": "already at its top level",
			&"not_yours": "that is not yours",
		}.get(reason, "cannot build there")))


func _make_wall(preview: bool) -> Node3D:
	var b := TDBlocker.new()
	b.name = "Wall"
	b.max_health = 600.0
	b.radius = 1.6
	b.stop_gap = 0.9
	b.footprint = Vector2(1.4, 0.35)
	if preview:
		b.add_child(DefenseLooks.barricade(true))
	else:
		b.add_child(DefenseBuild.make(bricks, &"wall", b.max_health))
		_wire_blocker(b)
	return b


func _make_blaster(preview: bool) -> Node3D:
	var t := TDTurret.new()
	t.name = "StudBlaster"
	t.max_health = 400.0
	t.radius = 1.3
	t.stop_gap = 0.9
	t.fire_range = 11.0
	t.fire_damage = 9.0
	t.fire_interval = 0.22
	var parts := DefenseLooks.blaster(preview)
	if preview:
		t.add_child(parts[0])
	else:
		_gun_on_top(t, &"blaster", parts[0], parts[1])
		t.add_child(DefenseBuild.make(bricks, &"blaster", t.max_health))
		t.set_meta(&"muzzle", 0.35)
		_wire_turret(t)
	return t


func _make_cannon(preview: bool) -> Node3D:
	var t := TDTurret.new()
	t.name = "BrickCannon"
	t.max_health = 700.0
	t.radius = 1.6
	t.stop_gap = 1.0
	t.fire_range = 15.0
	t.fire_damage = 70.0
	t.fire_interval = 1.6
	t.set_meta(&"splash", 2.2)
	var parts := DefenseLooks.cannon(preview)
	if preview:
		t.add_child(parts[0])
	else:
		_gun_on_top(t, &"cannon", parts[0], parts[1])
		t.add_child(DefenseBuild.make(bricks, &"cannon", t.max_health))
		t.set_meta(&"muzzle", 0.45)
		_wire_turret(t)
	return t


func _wire_blocker(b: TDBlocker) -> void:
	b.damaged.connect(func(amount: float, _left: float) -> void: blocker_hits += amount)
	b.destroyed.connect(func() -> void:
		_say("%s down" % b.name)
		b.queue_free())


func _wire_turret(t: TDTurret) -> void:
	_wire_blocker(t)
	t.destroyed.connect(_drop_gun.bind(t))
	t.damage_sink = _turret_damage.bind(t)
	t.fired.connect(func(target: Node3D, _amount: float) -> void:
		turret_shots += 1
		if t.head != null and is_instance_valid(target):
			_tracer(t.head.global_position + Vector3.UP * float(t.get_meta(&"muzzle", 0.3)),
					target.global_position, t.has_meta(&"splash")))


## A fallen turret's gun comes off whole and tumbles: a loose rigid piece, gone
## with the rest of the rubble.
func _drop_gun(t: TDTurret) -> void:
	var head := t.head
	if head == null or not is_instance_valid(head):
		return
	var at := head.global_transform
	var piece := RigidBody3D.new()
	piece.name = "FallenGun"
	piece.collision_layer = Layers.DEBRIS
	piece.collision_mask = Layers.WORLD | Layers.STRUCTURE | Layers.DEBRIS
	piece.mass = 4.0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.7, 0.45, 0.9)
	shape.shape = box
	shape.position.y = 0.22
	piece.add_child(shape)
	t.head = null
	head.get_parent().remove_child(head)
	piece.add_child(head)
	head.transform = Transform3D.IDENTITY
	add_child(piece)
	piece.global_transform = at
	var push := Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0)).normalized()
	piece.linear_velocity = push * 1.5 + Vector3.UP * 1.0
	piece.angular_velocity = Vector3(_rng.randf_range(-3, 3), _rng.randf_range(-2, 2), _rng.randf_range(-3, 3))
	guns_dropped += 1
	get_tree().create_timer(DefenseBricks.RUBBLE_SECONDS).timeout.connect(piece.queue_free)


## A level makes a tower better at its own job: harder hitting, farther seeing,
## tougher. A wall only gets tougher.
func _apply_level(item: TDBlocker, level: int) -> void:
	var k := pow(1.35, level - 1)
	if item is TDTurret:
		var t := item as TDTurret
		if not t.has_meta(&"base_damage"):
			t.set_meta(&"base_damage", t.fire_damage)
			t.set_meta(&"base_range", t.fire_range)
		t.fire_damage = float(t.get_meta(&"base_damage")) * k
		t.fire_range = float(t.get_meta(&"base_range")) + (level - 1) * 1.5
	var b := item.get_node_or_null(^"Bricks") as DefenseBuild
	if b != null:
		b.scale_health(1.25)
		item.refresh_delegate_max()


## THE SEAM: a turret's shot is damage to the pawn's HealthPool, as the player's
## gun's is. A cannon's lands on everyone round the one it hit too.
func _turret_damage(body: Node3D, amount: float, _elem: StringName, t: TDTurret) -> float:
	var dealt := _hurt(body, amount)
	var splash := float(t.get_meta(&"splash", 0.0))
	if splash > 0.0 and is_instance_valid(body):
		for a in field.agents_near(body.global_position, splash):
			if a.body != body:
				dealt += _hurt(a.body, amount * 0.5)
	return dealt


func _hurt(body: Node3D, amount: float) -> float:
	if body == null or not is_instance_valid(body):
		return 0.0
	var pool := body.get_node_or_null(^"HealthPool") as HealthPool
	if pool == null or pool.is_dead():
		return 0.0
	var before := pool.total_current()
	pool.apply_impact(amount, &"")
	if pool.is_dead():
		turret_kills += 1
	return maxf(before - pool.total_current(), 0.0)


func _tracer(from: Vector3, to: Vector3, heavy: bool) -> void:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_add_vertex(from)
	im.surface_add_vertex(to + Vector3.UP * 0.9)
	im.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	mi.material_override = DefenseLooks.mat(Color("ffb347") if heavy else Color("9fe3ff"), false, 3.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	get_tree().create_timer(0.12 if heavy else 0.05).timeout.connect(mi.queue_free)


# --------------------------------------------------------------------------- waves

func _build_director() -> void:
	director = TDWaveDirector.new()
	director.name = "Waves"
	director.field = field
	director.container = self
	director.auto_advance = true
	director.set_seed(20261128)
	director.factory = func(_g: SpawnGroup, entry: SpawnEntry) -> Node3D:
		return DefenseEnemy.make_body(_holder, entry.kind if entry != null else &"walker")
	director.configure = func(body: Node3D, agent: LaneAgent, _g: SpawnGroup) -> void:
		var e := body.get_node(^"DefenseEnemy") as DefenseEnemy
		e.take_agent(agent, body.global_position)
		e.died.connect(_on_enemy_died)
		spawned += 1
	director.rounds = _rounds()
	add_child(director)
	director.build_started.connect(func(i: int, secs: float) -> void:
		_say("BUILD -- round %d of %d in %ds  [Enter] send it now" % [i + 1,
				director.round_count(), roundi(secs)], 6.0))
	director.round_started.connect(func(i: int, spec: WaveSpec) -> void:
		_say("ROUND %d -- %s" % [i + 1, spec.label], 4.0))
	director.round_cleared.connect(func(i: int) -> void:
		rounds_cleared += 1
		builder.add_resources(40.0 + 15.0 * i)
		_say("round %d held  (+%d bricks)" % [i + 1, roundi(40.0 + 15.0 * i)], 5.0))
	director.all_rounds_cleared.connect(func() -> void:
		_over = true
		_say("THE CORE HOLDS -- every round cleared.  [R] again", 999.0))
	director.defeated.connect(func(_at: int) -> void: _on_lost())


## Six rounds: walkers, then runners down the long west road, then brutes that
## break walls, then everything from every gate.
func _rounds() -> Array[WaveSpec]:
	var out: Array[WaveSpec] = []
	out.append(_round("Walkers from the north", BUILD_SECONDS,
			[[&"gate_north", Vector2i(8, 8), {&"walker": 0}, 0.0]]))
	out.append(_round("North and east", BUILD_SECONDS_LATER,
			[[&"gate_north", Vector2i(8, 10), {&"walker": 0}, 0.0],
			[&"gate_east", Vector2i(6, 8), {&"walker": 0}, 6.0]]))
	out.append(_round("Runners round the west", BUILD_SECONDS_LATER,
			[[&"gate_west", Vector2i(10, 12), {&"runner": 0}, 0.0],
			[&"gate_north", Vector2i(8, 8), {&"walker": 0}, 8.0]]))
	out.append(_round("The first brutes", BUILD_SECONDS_LATER,
			[[&"gate_east", Vector2i(10, 10), {&"walker": 3, &"brute": 0}, 0.0],
			[&"gate_north", Vector2i(10, 12), {&"walker": 0, &"runner": 0}, 5.0]]))
	out.append(_round("All three gates", BUILD_SECONDS_LATER,
			[[&"gate_north", Vector2i(12, 14), {&"walker": 0, &"runner": 0}, 0.0],
			[&"gate_east", Vector2i(10, 12), {&"walker": 0, &"runner": 0}, 4.0],
			[&"gate_west", Vector2i(6, 6), {&"brute": 2, &"walker": 0}, 8.0]]))
	out.append(_round("The horde", BUILD_SECONDS_LATER,
			[[&"gate_north", Vector2i(16, 18), {&"walker": 0, &"runner": 0}, 0.0],
			[&"gate_east", Vector2i(14, 16), {&"walker": 0, &"runner": 0}, 0.0],
			[&"gate_west", Vector2i(12, 14), {&"runner": 0, &"walker": 0}, 3.0],
			[&"gate_north", Vector2i(4, 4), {&"brute": 4}, 14.0]]))
	return out


## `waves`: [gate, count, {kind: amount (0 = a share)}, delay].
func _round(label: String, build: float, waves: Array) -> WaveSpec:
	var spec := WaveSpec.new()
	spec.label = label
	spec.build_seconds = build
	for w in waves:
		var g := spec.add_group()
		g.door_id = w[0]
		g.count = w[1]
		g.interval = Vector2(0.7, 1.2)
		g.delay = float(w[3])
		g.spread = 1.2
		for k in (w[2] as Dictionary):
			g.add_kind(k, int(w[2][k]))
	return spec


func _on_enemy_died(e: DefenseEnemy) -> void:
	kills += 1
	builder.add_resources(e.bounty)


func _on_lost() -> void:
	if _over:
		return
	_over = true
	director.stop()
	_say("THE CORE HAS FALLEN on round %d.  [R] again" % (director.index + 1), 999.0)


# --------------------------------------------------------------------------- player

func _build_player() -> void:
	var parts := FpsRig.make_player(self, PLAYER_START, 600.0, _gate)
	cam = parts.cam
	pawn = parts.pawn
	player = parts.player
	gun = parts.gun
	view = parts.view
	services = AIServices.new()
	services.world3d = get_world_3d()
	kit = PlayerKit.attach(self, player, cam, gun, services, {"scripted": _gate})
	kit.enter(pawn, view)
	FpsRig.face(cam, pawn, Vector3(0.0, 0.0, -1.0))
	pawn.health.died.connect(_on_player_down)


func _on_player_down() -> void:
	_say("you are down -- back in %ds" % roundi(RESPAWN_AFTER))
	await get_tree().create_timer(RESPAWN_AFTER).timeout
	pawn.health.reset()
	pawn.place(PLAYER_START)


## The ground under the crosshair (only the ground: not a tower, not a zombie).
func _aim_ground() -> Vector3:
	var from := cam.global_position
	var to := from - cam.global_transform.basis.z * BUILD_REACH
	var q := PhysicsRayQueryParameters3D.create(from, to, Layers.WORLD)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit["position"] if not hit.is_empty() else Vector3.INF


func _set_building(on: bool) -> void:
	_building = on
	player.hold_fire = on
	player.hold_aim = on
	if not on:
		builder.cancel()
		builder.clear_preview()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).physical_keycode:
			KEY_B:
				if not _building:
					_set_building(true)
					builder.select(0)
				elif builder.selected_index() < builder.catalog().size() - 1:
					builder.select(builder.selected_index() + 1)
				else:
					_set_building(false)
				_say(("BUILD: %s (%d bricks)  LMB place, RMB scrap, B next"
						% [builder.selected().name, roundi(builder.selected().cost)])
						if _building else "build mode off")
			KEY_ENTER, KEY_KP_ENTER:
				director.begin()
			KEY_U:
				var at := _aim_ground()
				var item := builder.item_at(at, 2.5) if at != Vector3.INF else null
				if item == null:
					_say("look at a tower of yours to upgrade it")
				else:
					builder.upgrade(item)
			KEY_R:
				if _over:
					get_tree().reload_current_scene()
	elif event is InputEventMouseButton and event.pressed and _building:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if builder.is_aiming():
				builder.confirm()
			else:
				var at := _aim_ground()
				if at == Vector3.INF:
					_say("no ground there")
				else:
					builder.place(at)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if builder.is_aiming():
				builder.cancel()
				return
			var at := _aim_ground()
			var item := builder.item_at(at, 2.5) if at != Vector3.INF else null
			if item != null:
				builder.refund(item)


func _process(_delta: float) -> void:
	if _building:
		if builder.is_aiming():
			var f := -cam.global_transform.basis.z
			builder.aim_pending(Vector3(f.x, 0.0, f.z).normalized())
		else:
			var at := _aim_ground()
			if at != Vector3.INF:
				builder.update_preview(at)
	_update_hud()


# --------------------------------------------------------------------------- HUD

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_hud = Label.new()
	_hud.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_hud.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hud.offset_right = -14.0
	_hud.offset_top = 12.0
	_hud.add_theme_color_override("font_color", Color(1.0, 0.95, 0.75))
	_hud.add_theme_color_override("font_outline_color", Color.BLACK)
	_hud.add_theme_constant_override("outline_size", 4)
	layer.add_child(_hud)
	_banner = Label.new()
	_banner.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.offset_top = 70.0
	_banner.add_theme_font_size_override("font_size", 26)
	_banner.add_theme_color_override("font_color", Color.WHITE)
	_banner.add_theme_color_override("font_outline_color", Color.BLACK)
	_banner.add_theme_constant_override("outline_size", 6)
	layer.add_child(_banner)


func _say(text: String, seconds := 3.0) -> void:
	_event = text
	_event_until = Time.get_ticks_msec() / 1000.0 + seconds
	if _gate:
		print("[defense] ", text)


func _update_hud() -> void:
	var phase := "build %ds" % ceili(director.time_left()) if director.phase == TDWaveDirector.Phase.BUILD \
			else ("%d left to come, %d on the field" % [director.left_to_release(), field.live_agent_count()])
	_hud.text = "Round %d / %d   %s\nCore %d / %d\nBricks %d    Kills %d\n%s" % [
		mini(director.index + 1, director.round_count()), director.round_count(), phase,
		roundi(core.health()), roundi(core.total_max()), roundi(builder.balance()), kills,
		"[B] build  [U] upgrade  [Enter] send wave" if not _building
				else "BUILD: %s %d  [LMB] place [RMB] scrap [B] next" % [
					builder.selected().get("name", ""), roundi(builder.selected().get("cost", 0.0))]]
	_banner.text = _event if Time.get_ticks_msec() / 1000.0 < _event_until else ""


# --------------------------------------------------------------------------- gate

## `-- --gate`: the scripted check (Docs/Defense.md 5). Round 1 comes down the
## north lane at a wall built across it: the zombies walk the lane and stop at the
## wall and hit it. Then two blasters go up behind the wall: they shoot, they
## kill, kills pay, and the round ends (cleared, or the wall broke and the core
## was hit). Last, the player's own gun: a zombie shot by it dies.
## `-- --gate --shot`: a picture into user://dev/defense_<name>.png (a window
## only; headless draws nothing). A screenshot is a read-back, which a test may do.
func _shot(name: String) -> void:
	if not "--shot" in OS.get_cmdline_user_args() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var path := UserPaths.DEV + "defense_%s.png" % name
	get_viewport().get_texture().get_image().save_png(path)
	print("[defense] shot ", ProjectSettings.globalize_path(path))


## Stand the player `back` metres behind `at` along `dir`, looking at it.
func _stand_watching(at: Vector3, dir: Vector3, back: float, up := 1.5) -> void:
	pawn.place(at - dir * back + Vector3.UP * 0.05)
	for i in 3:
		await get_tree().physics_frame
	FpsRig.face(cam, pawn, (at + Vector3.UP * 0.6 - (cam.global_position + Vector3.UP * (up - 1.5))).normalized())


func _run_gate() -> void:
	var tally := [0, 0]
	var check := func(what: String, cond: bool) -> void:
		print("  %s  %s" % ["PASS" if cond else "FAIL", what])
		tally[0 if cond else 1] += 1
	check.call("the lanes are a valid graph", bool(graph.validate().get("ok", false)))
	check.call("three gates and one core", graph.doors().size() == 3 and graph.objectives().size() == 1)
	check.call("the core is bound to its lane node", field.objective_by_id(&"core") == core)
	# A wall across the north lane, three quarters of the way down it.
	var lane_n := graph.outgoing(graph.find_node_by_id("gate_north"))[0]
	var along := graph.edge_length(lane_n) * 0.75
	var wall_at := graph.sample_dist(lane_n, along)
	var side := graph.right_dist(lane_n, along)
	var ahead := graph.tangent_dist(lane_n, along)
	builder.set_balance(TDBuilder.MAIN, 1000.0)
	builder.select(0)
	builder.place(wall_at)
	# Facing down the lane, at what comes: the wall stands across it.
	builder.aim_pending(-ahead)
	var wall := builder.confirm()
	check.call("a wall is built on the north lane", wall != null)
	for id in DefenseBuilds.IDS:
		check.call("the %s is the shipped build (content/base/builds/defense)" % id,
				FileAccess.file_exists("res://content/base/builds/defense/%s.json" % id))
	await get_tree().physics_frame
	var wall_bricks := wall.get_node_or_null(^"Bricks") as DefenseBuild if wall != null else null
	check.call("the wall is bricks, laid (%d)" % (bricks.world.get_alive_block_count(int(wall_bricks.laid.chunk))
			if wall_bricks != null and not wall_bricks.laid.is_empty() else 0),
			wall_bricks != null and not wall_bricks.laid.is_empty() and wall.has_delegate())
	check.call("the core is bricks, its health the delegate's (%d)" % roundi(core.total_max()),
			core.has_delegate() and is_equal_approx(core.total_max(), CORE_HEALTH))
	# The player cannot walk through a wall: a ray along the ground meets its bricks.
	var across := PhysicsRayQueryParameters3D.create(wall_at + side * -0.0 - ahead * 2.0 + Vector3.UP * 0.6,
			wall_at + ahead * 2.0 + Vector3.UP * 0.6, Layers.STRUCTURE)
	check.call("the wall's bricks are solid", not get_world_3d().direct_space_state.intersect_ray(across).is_empty())
	await _stand_watching(core.global_position, Vector3(0, 0, -1), -9.0)
	await _shot("core")
	await _stand_watching(wall_at, ahead, -7.0)
	await _shot("wall")
	director.start()
	director.begin()
	var cleared := [false]
	director.round_cleared.connect(func(_i: int) -> void: cleared[0] = true, CONNECT_ONE_SHOT)
	var frames := 0
	while frames < 60 * 60 and blocker_hits <= 0.0 and not _over:
		await get_tree().physics_frame
		frames += 1
	check.call("zombies came out of the gate (%d)" % spawned, spawned > 0)
	await _shot("zombies_at_wall")
	check.call("they walked the lane, stopped at the wall and hit it (%.0f, %.0f s)"
			% [blocker_hits, frames / 60.0], blocker_hits > 0.0)
	# Blasters behind the wall, either side of the lane.
	builder.select(1)
	var t1 := builder.place(wall_at + side * 3.0 + ahead * 2.5)
	var t2 := builder.place(wall_at - side * 3.0 + ahead * 2.5)
	check.call("two blasters are built behind it", t1 != null and t2 != null)
	for i in 30:
		await get_tree().physics_frame
	await _shot("blasters")
	frames = 0
	while frames < 60 * 120 and not cleared[0] and not _over:
		await get_tree().physics_frame
		frames += 1
	check.call("all of round 1 came out (%d)" % spawned, spawned >= 8)
	check.call("the blasters fired (%d shots)" % turret_shots, turret_shots > 0)
	check.call("the blasters killed some (%d)" % turret_kills, turret_kills > 0)
	check.call("round 1 ended (cleared %s, core hit %.0f, %.0f s)" % [cleared[0], core_hits, frames / 60.0],
			cleared[0] or core_hits > 0.0)
	check.call("kills paid bricks (%d kills)" % kills, kills > 0)
	# Bricks follow health: knock the wall half down, and bricks come out of it.
	if wall != null and is_instance_valid(wall) and not wall.is_destroyed():
		var before_share := wall_bricks.standing_share()
		wall.take_damage(wall.health() * 0.5)
		await get_tree().physics_frame
		for i in 20:
			await get_tree().physics_frame
		var share := wall_bricks.standing_share()
		check.call("half its health off, the wall loses bricks (%.2f -> %.2f)"
				% [before_share, share], share < before_share)
		check.call("...and still stands (%.2f of its bricks)" % share,
				is_instance_valid(wall) and not wall.is_destroyed() and share > wall_bricks.dead_share)
	# A blaster's top course knocked off: the gun has nothing to stand on -- dead.
	var t2b := t2.get_node_or_null(^"Bricks") as DefenseBuild if t2 != null else null
	if t2b != null and not t2b.laid.is_empty():
		var top := t2.global_position + Vector3.UP * (float((t2b.laid.dims as Vector3i).y) - 1.5) 				* BrickWorld.get_plate_metres()
		bricks.hit(t2b, top, 0.3)
		for i in 30:
			await get_tree().physics_frame
	await _shot("blaster_topless")
	check.call("a blaster with its top course gone is destroyed", t2 == null or not is_instance_valid(t2)
			or t2.is_destroyed())
	# A blaster beaten down: it falls, in pieces, and leaves the field.
	var pieces_before := bricks.pieces_made
	if t1 != null and is_instance_valid(t1):
		t1.take_damage(t1.health() + 1.0)
	for i in 90:
		await get_tree().physics_frame
	await _shot("blaster_fallen")
	check.call("a blaster beaten down comes down in pieces (%d pieces, %d bricks)"
			% [bricks.pieces_made - pieces_before, bricks.bricks_fallen],
			bricks.pieces_made > pieces_before)
	check.call("...and is off the field", not is_instance_valid(t1) or not field.blockers().has(t1))
	check.call("fallen turrets' guns come off (%d)" % guns_dropped, guns_dropped >= 2)
	# The player's own gun on a zombie: through the Pawn's HealthPool like any soldier.
	var body := DefenseEnemy.make_body(_holder, &"walker")
	add_child(body)
	var e := body.get_node(^"DefenseEnemy") as DefenseEnemy
	pawn.place(PLAYER_START)
	e.pawn.place(PLAYER_START + Vector3(0.0, 0.0, -4.0))
	var down := [false]
	e.died.connect(func(_x: DefenseEnemy) -> void: down[0] = true)
	FpsRig.face(cam, pawn, Vector3(0.0, 0.0, -1.0))
	for i in 10:
		await get_tree().physics_frame
	var fired := [0]
	gun.fired.connect(func(_info) -> void: fired[0] += 1)
	var tries := 0
	while tries < 240 and not down[0]:
		var aim := e.pawn.chest() - cam.global_position
		FpsRig.face(cam, pawn, aim.normalized())
		player.hold_fire = false
		Input.action_press(&"fire")
		await get_tree().physics_frame
		Input.action_release(&"fire")
		await get_tree().physics_frame
		tries += 1
	check.call("the player's gun kills a zombie (%d shots, %d frames)" % [fired[0], tries * 2], down[0])
	print("[defense] %d ok, %d FAIL" % [tally[0], tally[1]])
	get_tree().quit(1 if tally[1] > 0 else 0)
