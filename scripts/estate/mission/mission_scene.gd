class_name MissionScene
extends Node3D
## One relic mission, all six acts, in placeholder box rooms
## (scenes/estate/mission_test.tscn, Docs/HauntRun.md 12).
##
##     godot --path . res://scenes/estate/mission_test.tscn
##     godot --headless --path . --fixed-fps 60 res://scenes/estate/mission_test.tscn -- --gate
##
## APPROACH up the garden path (RUSH: possessed garden things, a horde at a
## peak) -> ENTRY: past the porch the front door slams and the foyer wakes
## (one big peak) -> EXPLORE when it is cleared (CP1): rooms off the hall
## wake when disturbed; three of them hold the Seal's pieces, each guarded by
## a special that is worn down and boxed; the parlour's grandfather clock is a
## noise trap -> HOLDOUT: the pieces set in the frame in the conservatory
## (CP2 at its door), 60 s of assembly while ghosts come down three lanes ->
## DESCENT (CP3): the house wakes, the cellar door opens, the lights die; carry
## the Seal through the hordes to the portal room -> DEFENSE (CP4 at its
## door): the Seal on the portal, four rounds, a lane more each round, the
## boiler in the last (CP5 before it) -> WON when the Seal is full.
##
## The mission's state is HauntDirector's, changed only through its apply():
## this scene asks (the named functions) and shows what the commands say
## (`committed`, `act_changed`, `restored`). What a machine draws -- lights,
## bars across doors, the pieces, the HUD -- follows from the state, so a
## client fed the same commands draws the same (the Net chat's work).
##
## Keys: the player's own . F (held) plasma beam . B build (kinetic, plasma,
## off) . LMB place . RMB scrap . U upgrade . Enter send the wave . R restart.

const BEAM_KEY := KEY_F
const BEAM_PLASMA_PER_SECOND := 6.0
const START_BRICKS := 180.0
const START_PLASMA := 120.0
const PEER := "1"           # this machine's player (solo: the host's)
const NEAR := 8.0
const MAX_FREE := 24
const PICKUP_RADIUS := 1.6
const FRAME_RADIUS := 2.6
## A guard worn down and held this long by the beam is boxed: a stand-in for
## the thrown trap and the tug-of-war (Docs/EstateCapture.md, the Capture chat).
const BOX_AFTER := 1.5
const BUILD_REACH := 30.0
const SECTIONS := [
	{"name": "Kinetic", "ids": [&"wall", &"blaster"]},
	{"name": "Plasma", "ids": [&"ward", &"trapper"]},
]

var director: HauntDirector
var house: MissionHouse
var bricks: DefenseBricks
var stand: HauntStand
var matrix: EffectivenessMatrix
var plasma: Element
var cam: PlayerCamera
var pawn: Pawn
var player: PlayerController
var gun: GunController
var view: PlayerView
var kit: PlayerKit
var services: AIServices
var beam: VacuumBeam
var beam_forced := false
var env: Environment

## Room id -> HauntRoom.
var rooms := {}
## Free-roaming ghosts (RUSH hordes, EXPLORE wanderers).
var free_ghosts: Array[BaseGhost] = []
## Room residents, every room.
var residents: Array[BaseGhost] = []
## Guard -> piece id.
var guards := {}
var piece_nodes := {}       # piece id -> Node3D
var seal_node: Node3D
var frame_node: Node3D
var portal_node: Node3D
var _bars := {}             # door id -> laid bar (DefenseBricks.lay dict)
var _boxing := {}           # guard -> seconds held subdued
var _section := -1
var _picked := [0, 0]
var _purse_seen := {"bricks": 0.0, "plasma": 0.0}
var _beam_owed := 0.0
var _restoring := false
var _hud: Label
var _banner: Label
var _event := ""
var _event_until := 0.0
var _gate := false
var _gate_runner: MissionGate
var _rng := RandomNumberGenerator.new()
## Counters the gate reads.
var spawned_by_want := {}
var noise_trips := 0
var cues: Array[String] = []


func _ready() -> void:
	_gate = "--gate" in OS.get_cmdline_user_args()
	_rng.seed = 0x5EA15
	_build_world()
	house = MissionHouse.new()
	house.name = "House"
	add_child(house)
	_build_director()
	_build_player()
	_build_beam()
	_build_stand()
	_build_rooms()
	_build_seal()
	_build_hud()
	_bar("front", false)
	_bar("cellar", true)
	_purse_from_state()
	director.checkpoint_reached("cp0")
	_cue_act(MissionState.Act.APPROACH)
	if _gate:
		_gate_runner = MissionGate.new()
		_gate_runner.run.call_deferred(self)


# --------------------------------------------------------------------------- world

func _build_world() -> void:
	var we := WorldEnvironment.new()
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.03, 0.03, 0.05)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.38, 0.55)
	env.ambient_light_energy = 0.3
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	add_child(we)
	var moon := DirectionalLight3D.new()
	moon.light_color = Color(0.55, 0.6, 0.85)
	moon.light_energy = 0.25
	moon.rotation = Vector3(deg_to_rad(-55.0), deg_to_rad(30.0), 0.0)
	add_child(moon)
	bricks = DefenseBricks.new()
	bricks.rubble_seconds = 600.0
	add_child(bricks)
	matrix = EffectivenessMatrix.new()
	matrix.table = {&"energy": {&"ectoplasm": 1.6, &"object": BaseGhost.PLASMA_ON_OBJECT}}
	plasma = Element.new()
	plasma.id = &"energy"
	plasma.display_name = "Plasma"
	plasma.color = DefenseLooks.as_brick(DefenseLooks.VIOLET)
	plasma.tuned_layer_type = BaseGhost.ECTOPLASM_LAYER


func _build_director() -> void:
	director = HauntDirector.new()
	director.name = "HauntDirector"
	director.state = MissionState.fresh(MissionState.START_LIVES, START_BRICKS, START_PLASMA)
	add_child(director)
	director.senses = _senses
	director.wants.connect(_on_wants)
	director.committed.connect(_on_committed)
	director.act_changed.connect(func(_old: int, act: int) -> void: _cue_act(act))
	director.restored.connect(_on_restored)


func _senses() -> Dictionary:
	var near := 0
	var at := pawn.body.global_position
	for g in _all_ghosts():
		if g.global_position.distance_to(at) <= NEAR:
			near += 1
	return {"near": near, "firing": Input.is_action_pressed(&"fire"),
			"wanderers": _live(free_ghosts).size()}


func _all_ghosts() -> Array:
	var out := _live(free_ghosts)
	out.append_array(_live(residents).filter(func(g: BaseGhost) -> bool: return not g.is_dormant()))
	if stand != null:
		out.append_array(stand.live_ghosts())
	return out


static func _live(list: Array) -> Array:
	return list.filter(func(g) -> bool:
		return is_instance_valid(g) and (g as BaseGhost).phase != BaseGhost.Phase.GONE)


# --------------------------------------------------------------------------- player

func _build_player() -> void:
	var parts := FpsRig.make_player(self, MissionHouse.PLAYER_START, 200.0, _gate)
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
	pawn.health.died.connect(func() -> void:
		_drop_what_is_carried()
		director.player_down(PEER))


func _build_beam() -> void:
	beam = VacuumBeam.new()
	beam.name = "PlasmaBeam"
	beam.aim_source = cam
	beam.element = plasma
	beam.beam_color = DefenseGhosts.BEAM_COLOR
	cam.add_child(beam)
	beam.position = Vector3(-0.2, -0.22, -0.45)
	beam.set_ghost_source(_all_ghosts)


func hurt_player(amount: float) -> float:
	if pawn.health.is_dead():
		return 0.0
	var before := pawn.health.total_current()
	pawn.health.apply_impact(amount, &"")
	var took := before - pawn.health.total_current()
	director.add_damage(took)
	return took


func _ghost_damage(target: Node, amount: float, _element: StringName) -> float:
	return hurt_player(amount) if target == pawn.body else 0.0


# --------------------------------------------------------------------------- rooms

## The rooms that wake (HauntRoom): the foyer's entry fight, the pieces' rooms
## with their guards, the parlour's clock.
func _build_rooms() -> void:
	_room("foyer", [
		[&"coat_rack", BaseGhost.Archetype.MELEE, Vector3(-5, 0, 6)],
		[&"umbrella_stand", BaseGhost.Archetype.MELEE, Vector3(5, 0, 8)],
		[&"portrait", BaseGhost.Archetype.MELEE, Vector3(-6, 0, -1)],
		[&"chandelier", BaseGhost.Archetype.EXPLODER, Vector3(3, 0, 2)],
	], [])
	_room("library", [[&"lamp", BaseGhost.Archetype.MELEE, Vector3(-11, 0, -8)]],
			[[Vector3(-12.0, 0.0, -14.0), 1.4, "a book was taken from the shelf"]])
	_room("nursery", [[&"chair", BaseGhost.Archetype.MELEE, Vector3(11, 0, -8)]],
			[[Vector3(12.0, 0.0, -14.0), 1.4, "the wardrobe creaked open"]])
	_room("attic", [[&"lamp", BaseGhost.Archetype.EXPLODER, Vector3(-11, 0, -22)]],
			[[Vector3(-12.0, 0.0, -28.0), 1.4, "a trunk was opened"]])
	_room("parlour", [
		[&"grandfather_clock", BaseGhost.Archetype.MELEE, Vector3(12, 0, -28)],
		[&"plates", BaseGhost.Archetype.MELEE, Vector3(6, 0, -24)],
	], [])
	for id in MissionHouse.PIECE_ROOMS:
		var rid: String = MissionHouse.PIECE_ROOMS[id]
		var gd: Array = MissionHouse.GUARDS[rid]
		var b: AABB = house.rooms[rid].box
		var g := _resident(rooms[rid], gd[0], BaseGhost.Archetype.MELEE,
				b.get_center() + Vector3(0, 0, -2), gd[1])
		if g != null:
			guards[g] = id
			g.captured.connect(func(at: Vector3) -> void:
				director.seal_piece_found(id, Vector3(at.x, 0.0, at.z)))


func _room(id: String, who: Array, triggers: Array) -> void:
	var r := HauntRoom.new()
	r.name = "Room_%s" % id
	r.bounds = house.rooms[id].box
	r.bricks = bricks
	r.player = pawn.body
	r.doors = house.rooms[id].doors
	add_child(r)
	for l in house.lights[id]:
		r.add_light(l)
	for t in triggers:
		r.add_trigger(t[0], t[1], t[2])
	for w in who:
		_resident(r, w[0], w[1], w[2])
	rooms[id] = r
	r.woke.connect(func(why: String) -> void:
		director.room_set(id, HauntRoom.State.AWAKE)
		_say("%s WAKES -- %s" % [id.to_upper(), why]))
	r.cleared.connect(func() -> void:
		director.room_set(id, HauntRoom.State.CLEARED)
		_say("the %s is quiet -- the lights come on" % id))


## A possessed piece of furniture living in room `r`. `special` >= 0 makes it
## a special (SpecialBehavior.Kind) that has to be worn down and boxed.
func _resident(r: HauntRoom, id: StringName, kind: BaseGhost.Archetype, at: Vector3,
		special := -1) -> BaseGhost:
	var made := WornBuild.prop_for(bricks, id, _rng.randi())
	if made.is_empty():
		return null
	var g := BaseGhost.new()
	g.name = "Haunted%s" % String(id).capitalize()
	g.matrix = matrix
	g.collision_layer = Layers.PAWN
	g.collision_mask = 0
	g.archetype = kind
	if special >= 0:
		g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.configure(made.prop)
	var w: WornBuild = made.worn
	g.add_child(w)
	add_child(g)
	g.global_position = at + Vector3.UP * w.half_height
	g.rotation.y = _rng.randf() * TAU
	var b: GhostBehavior
	if special >= 0:
		var s := SpecialBehavior.new()
		s.kind = special
		b = s
	else:
		b = GhostBehavior.new()
	b.name = "GhostBehavior"
	b.ghost = g
	b.mode = GhostBehavior.Mode.FREE_ROAM
	b.player = pawn.body
	b.damage_sink = _ghost_damage
	b.rng = _rng
	b.attack_damage = 10.0
	g.add_child(b)
	_pay_on(g)
	if id == &"grandfather_clock":
		g.exposed.connect(func(_a: Vector3) -> void: _clock_strikes())
	residents.append(g)
	r.add_resident(g, b)
	return g


## Broken furniture pays bricks, a spirit put down plasma (the purses).
func _pay_on(g: BaseGhost) -> void:
	g.exposed.connect(func(_a: Vector3) -> void:
		var w := int(g.prop.weight) if g.prop != null else 1
		director.purse_add(HauntStand.BRICKS_PER_SHELL[clampi(w, 0, 2)], 0.0))
	g.banished.connect(func(_a: Vector3) -> void: director.purse_add(0.0, HauntStand.PLASMA_PER_BURN))
	g.captured.connect(func(_a: Vector3) -> void: director.purse_add(0.0, HauntStand.PLASMA_PER_BOX))


## The noise trap (HauntRun.md 10.3): the clock strikes and every dormant room
## wakes at once; in RUSH it calls a peak.
func _clock_strikes() -> void:
	noise_trips += 1
	_say("THE CLOCK STRIKES -- the whole floor wakes", 4.0)
	director.noise()
	for id in rooms:
		var r: HauntRoom = rooms[id]
		if r.is_dormant():
			r.wake("the clock struck")


# --------------------------------------------------------------------------- free ghosts

## What the director's pacing asks for (host).
func _on_wants(kind: StringName, count: int) -> void:
	spawned_by_want[kind] = int(spawned_by_want.get(kind, 0)) + count
	match kind:
		&"door_slam":
			_say("somewhere a door slams", 2.5)
			return
	for i in count:
		if _live(free_ghosts).size() >= MAX_FREE:
			return
		var at := _spawn_point(kind)
		if at == Vector3.INF:
			return
		_free_ghost(_furniture_for(kind), at)


## RUSH haunts spawn ahead of the player, out of reach; EXPLORE's wanderers in
## the hall away from the player; the descent's hordes out of rooms already
## explored (HauntRun.md 10.2).
func _spawn_point(kind: StringName) -> Vector3:
	var p := pawn.body.global_position
	match director.act():
		MissionState.Act.APPROACH:
			var z := maxf(p.z - _rng.randf_range(14.0, 22.0), 13.0)
			return Vector3(_rng.randf_range(-3.0, 3.0), 0.0, z)
		MissionState.Act.ENTRY:
			var b: AABB = house.rooms.foyer.box
			return Vector3(_rng.randf_range(b.position.x + 1, b.end.x - 1), 0.0,
					_rng.randf_range(b.position.z + 1, b.end.z - 1))
		MissionState.Act.EXPLORE:
			for tries in 8:
				var z := _rng.randf_range(-38.0, -5.0)
				if absf(z - p.z) > 10.0:
					return Vector3(_rng.randf_range(-1.5, 1.5), 0.0, z)
			return Vector3(0.0, 0.0, -38.0 if p.z > -20.0 else -6.0)
		MissionState.Act.DESCENT:
			var cleared: Array = []
			for id in ["library", "nursery", "attic", "parlour", "foyer"]:
				if (rooms[id] as HauntRoom).is_cleared():
					cleared.append(id)
			var rid: String = cleared[_rng.randi() % cleared.size()] if not cleared.is_empty() else "foyer"
			var b: AABB = house.rooms[rid].box
			return b.get_center() + Vector3(_rng.randf_range(-2, 2), 0.0, _rng.randf_range(-2, 2))
	var _k := kind
	return Vector3.INF


func _furniture_for(_kind: StringName) -> StringName:
	var where := "garden" if director.act() == MissionState.Act.APPROACH else "foyer"
	var ids: Array = []
	for id in EstateFurniture.USE:
		var u: Dictionary = EstateFurniture.USE[id]
		if u.where == where and u.role == "melee":
			ids.append(id)
	if director.act() == MissionState.Act.DESCENT:
		ids = [&"chair", &"lamp", &"barrel", &"plates", &"umbrella_stand"]
	return ids[_rng.randi() % ids.size()] if not ids.is_empty() else &"chair"


func _free_ghost(id: StringName, at: Vector3) -> BaseGhost:
	var made := WornBuild.prop_for(bricks, id, _rng.randi())
	if made.is_empty():
		return null
	var g := BaseGhost.new()
	g.name = "Free%s" % String(id).capitalize()
	g.matrix = matrix
	g.collision_layer = Layers.PAWN
	g.collision_mask = 0
	g.archetype = BaseGhost.Archetype.EXPLODER if id == &"barrel" else BaseGhost.Archetype.MELEE
	g.configure(made.prop)
	g.add_child(made.worn)
	add_child(g)
	g.global_position = at + Vector3.UP * (made.worn as WornBuild).half_height
	var b := GhostBehavior.new()
	b.name = "GhostBehavior"
	b.ghost = g
	b.mode = GhostBehavior.Mode.FREE_ROAM
	b.player = pawn.body
	b.damage_sink = _ghost_damage
	b.rng = _rng
	b.attack_damage = 8.0
	g.add_child(b)
	_pay_on(g)
	free_ghosts.append(g)
	return g


# --------------------------------------------------------------------------- the Seal

func _build_seal() -> void:
	for id in MissionState.PIECES:
		var n := MeshInstance3D.new()
		n.name = "Piece_%s" % id
		n.mesh = DefenseLooks.brick_mesh(Vector2i(2, 2), 3, DefenseLooks.YELLOW)
		n.visible = false
		add_child(n)
		piece_nodes[id] = n
	frame_node = _marker(MissionHouse.FRAME, Color(0.6, 0.5, 0.9), "SealFrame")
	portal_node = _marker(MissionHouse.PORTAL, Color(0.5, 0.2, 0.8), "PortalRunes")
	seal_node = MeshInstance3D.new()
	seal_node.name = "Seal"
	(seal_node as MeshInstance3D).mesh = DefenseLooks.brick_mesh(Vector2i(4, 4), 6, DefenseLooks.YELLOW, true)
	seal_node.visible = false
	add_child(seal_node)
	_show_seal()


func _marker(at: Vector3, col: Color, label: String) -> Node3D:
	var mi := MeshInstance3D.new()
	mi.name = label
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.6
	cyl.bottom_radius = 1.6
	cyl.height = 0.06
	mi.mesh = cyl
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = 0.6
	mi.material_override = m
	add_child(mi)
	mi.position = at + Vector3.UP * 0.03
	return mi


## Pieces and the Seal where the state says (every machine).
func _show_seal() -> void:
	var s := director.state
	for id in piece_nodes:
		var p: Dictionary = s.pieces[id]
		var n: Node3D = piece_nodes[id]
		match String(p.where):
			MissionState.DROPPED:
				n.visible = true
				n.position = MissionState.vec(p.at) + Vector3.UP * 0.6
			MissionState.IN_FRAME:
				n.visible = not bool(s.seal.whole)
				var k := MissionState.PIECES.find(id)
				n.position = MissionHouse.FRAME + Vector3((k - 1) * 0.8, 0.7, 0.0)
			_:
				n.visible = false
	seal_node.visible = bool(s.seal.whole) and String(s.seal.carrier) == ""
	if seal_node.visible:
		seal_node.position = MissionState.vec(s.seal.at) + Vector3.UP * 0.4


## The host's checks of where players are: pieces picked up and set, the Seal
## carried, the doors and checkpoints walked through.
func _check_player() -> void:
	if pawn.health.is_dead() or _restoring or not director.is_host:
		return
	var p := pawn.body.global_position
	var s := director.state
	var act := director.act()
	for id in s.pieces:
		var pc: Dictionary = s.pieces[id]
		if pc.where == MissionState.DROPPED and _flat(p, MissionState.vec(pc.at)) <= PICKUP_RADIUS:
			director.seal_piece_taken(id, PEER)
			_say("a piece of the Seal (%d of 3)" % MissionState.pieces_found(s), 3.0)
	match act:
		MissionState.Act.APPROACH:
			if p.z < MissionHouse.PORCH_Z:
				director.enter_act(MissionState.Act.ENTRY)
		MissionState.Act.EXPLORE:
			var carried := MissionState.pieces_in(s, MissionState.CARRIED)
			var held := MissionState.pieces_in(s, MissionState.IN_FRAME) + carried
			if held == 3 and s.checkpoint != "cp2" and _flat(p, MissionHouse.CONSERVATORY_DOOR) < 2.5:
				director.checkpoint_reached("cp2")
			if carried > 0 and _flat(p, MissionHouse.FRAME) <= FRAME_RADIUS:
				for id in s.pieces:
					if s.pieces[id].where == MissionState.CARRIED and String(s.pieces[id].by) == PEER:
						director.seal_piece_set(id)
		MissionState.Act.DESCENT:
			if bool(s.seal.whole) and String(s.seal.carrier) == "" \
					and _flat(p, MissionState.vec(s.seal.at)) <= PICKUP_RADIUS:
				director.seal_carry(PEER)
			if String(s.seal.carrier) == PEER and _flat(p, MissionHouse.PORTAL_DOOR) < 2.5:
				director.checkpoint_reached("cp4")
				director.enter_act(MissionState.Act.DEFENSE)


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## A player down drops what they carry where they fell.
func _drop_what_is_carried() -> void:
	var at := pawn.body.global_position
	var s := director.state
	for id in s.pieces:
		if s.pieces[id].where == MissionState.CARRIED and String(s.pieces[id].by) == PEER:
			director.seal_piece_lost(id, Vector3(at.x, 0.0, at.z))
	if String(s.seal.carrier) == PEER:
		director.seal_carry("", Vector3(at.x, 0.0, at.z))


## Guards worn down by the beam are boxed after BOX_AFTER s (a stand-in for
## the thrown trap / tug-of-war: Docs/HauntRun.md 12.2).
func _box_guards(delta: float) -> void:
	for g in guards.keys():
		if not is_instance_valid(g) or (g as BaseGhost).phase == BaseGhost.Phase.GONE:
			guards.erase(g)
			continue
		var bg := g as BaseGhost
		if bg.is_subdued() and beam.active:
			_boxing[bg] = float(_boxing.get(bg, 0.0)) + delta
			if float(_boxing[bg]) >= BOX_AFTER:
				_boxing.erase(bg)
				bg.capture_into(bg.global_position)
		else:
			_boxing.erase(bg)


# --------------------------------------------------------------------------- the stands

func _build_stand() -> void:
	stand = HauntStand.new()
	stand.name = "Stand"
	stand.bricks = bricks
	stand.player_body = pawn.body
	stand.hurt_player = hurt_player
	add_child(stand)
	stand.reported.connect(func(f: Dictionary) -> void: director.stand_set(f))
	stand.seal_hit.connect(func(amount: float) -> void: director.seal_hit(amount))
	stand.paid.connect(func(b: float, pl: float) -> void: director.purse_add(b, pl))
	stand.builder.built.connect(func(item: TDDamageable, id: StringName) -> void:
		if _restoring:
			return
		var tid := "t%d" % item.get_instance_id()
		item.set_meta(&"tower_id", tid)
		director.tower_add(tid, String(id), item.global_position, item.rotation.y)
		item.destroyed.connect(func() -> void: director.tower_remove(tid)))


## Host: the stand runs where the ghosts do (clients get them as snapshots).
func _start_stand() -> void:
	if not director.is_host:
		return
	var s := director.state
	match director.act():
		MissionState.Act.HOLDOUT:
			stand.begin("holdout", house.holdout_lanes(), HauntStand.holdout_rounds(),
					MissionHouse.FRAME, float(s.seal.health), float(s.seal.max))
		MissionState.Act.DEFENSE:
			var from := 0
			if String(s.stand.kind) == "defense" and int(s.stand.round) >= 0:
				from = int(s.stand.round) + (1 if String(s.stand.phase) == "cleared" else 0)
			director.seal_set_on_portal(MissionHouse.PORTAL)
			stand.begin("defense", house.defense_lanes(), HauntStand.defense_rounds(),
					MissionHouse.PORTAL, float(s.seal.health), float(s.seal.max), from)


# --------------------------------------------------------------------------- what the commands say

## Every command, on every machine: what is drawn follows from it.
func _on_committed(c: Dictionary) -> void:
	match String(c.do):
		"piece", "seal", "restore":
			_show_seal()
		"door":
			_bar(String(c.id), not bool(c.open))
		"purse":
			_purse_from_state()
		"checkpoint":
			_say("checkpoint %s" % String(c.id).to_upper(), 2.5)
		"up":
			if String(c.peer) == PEER:
				_respawn()
		"down":
			if String(c.peer) == PEER and not bool(c.get("wipe", false)):
				_say("you are down -- %d lives left" % int(director.state.lives), 4.0)


## The act changed: the change is LOUD (HauntRun.md 10.8): lights, doors, the
## room's colour, a banner. (Music: a cue name here for when there is any.)
func _cue_act(act: int) -> void:
	var name := MissionState.act_name(act)
	cues.append(name)
	match act:
		MissionState.Act.APPROACH:
			_ambient(Color(0.45, 0.4, 0.6), 0.35)
			_say("THE BRICKWELL HOUSE -- get to the door", 5.0)
		MissionState.Act.ENTRY:
			_bar("front", true)
			_ambient(Color(0.9, 0.35, 0.3), 0.35)
			_say("THE DOOR SLAMS BEHIND YOU", 4.0)
			if director.is_host:
				var foyer: HauntRoom = rooms.foyer
				foyer.wake("the front door slams")
				if foyer.is_cleared():
					# Fought from outside before the door: the gear change now.
					director.enter_act(MissionState.Act.EXPLORE)
					director.checkpoint_reached(director.cp_entry)
		MissionState.Act.EXPLORE:
			_ambient(Color(0.3, 0.4, 0.7), 0.22)
			_say("the house settles... find the three pieces of the Seal", 6.0)
		MissionState.Act.HOLDOUT:
			_ambient(Color(0.6, 0.35, 0.85), 0.3)
			_say("THE SEAL ASSEMBLES -- hold the conservatory", 5.0)
			_start_stand()
		MissionState.Act.DESCENT:
			stand.finish()
			_ambient(Color(0.9, 0.2, 0.2), 0.2)
			for id in rooms:
				for l in house.lights[id]:
					(l as OmniLight3D).light_color = Color(1.0, 0.25, 0.2)
					(l as OmniLight3D).light_energy = 0.3
			if director.is_host and String(director.state.seal.carrier) == "":
				director.seal_carry(PEER)
			_say("THE HOUSE WAKES -- carry the Seal to the cellar", 5.0)
		MissionState.Act.DEFENSE:
			_ambient(Color(0.55, 0.3, 0.8), 0.3)
			_say("THE PORTAL -- set the Seal, build, hold", 5.0)
			_start_stand()
		MissionState.Act.WON:
			stand.finish()
			_ambient(Color(0.9, 0.85, 0.7), 0.6)
			_say("THE PORTAL FOLDS SHUT -- the relic is contained", 999.0)


func _ambient(col: Color, energy: float) -> void:
	env.ambient_light_color = col
	env.ambient_light_energy = energy


## A checkpoint loaded (a wipe, a lost Seal): put the world back to the state.
func _on_restored(cp: String, why: String) -> void:
	_restoring = true
	stand.finish()
	for g in _live(free_ghosts):
		g.queue_free()
	free_ghosts.clear()
	for b in stand.field.blockers().duplicate():
		if is_instance_valid(b):
			b.queue_free()
	await get_tree().process_frame
	for t in director.state.towers:
		_place_free(StringName(t.kind), MissionState.vec(t.at), float(t.yaw), String(t.id))
	for id in ["front", "cellar"]:
		_bar(id, not bool(director.state.doors.get(id, false)) if id == "cellar"
				else director.act() >= MissionState.Act.ENTRY)
	_purse_from_state()
	_show_seal()
	pawn.health.reset()
	pawn.place(house.checkpoints.get(cp, MissionHouse.PLAYER_START))
	_restoring = false
	if director.mode() == MissionState.Mode.STAND:
		_start_stand()
	_say("%s -- back to %s" % [why.to_upper(), cp.to_upper()], 5.0)


## A tower of the state's, placed without its cost (a checkpoint loaded).
func _place_free(kind: StringName, at: Vector3, yaw: float, tid: String) -> void:
	var b := stand.builder
	var i := -1
	for k in b.catalog().size():
		if b.entry(k).get("id") == kind:
			i = k
	if i < 0:
		return
	b.select(i)
	b.grant_free(kind)
	var item := b.place(at)
	if item == null and b.is_aiming():
		b.aim_pending(Vector3(sin(yaw), 0.0, cos(yaw)))
		item = b.confirm()
	if item != null:
		item.set_meta(&"tower_id", tid)
		item.destroyed.connect(func() -> void: director.tower_remove(tid))


func _respawn() -> void:
	pawn.health.reset()
	pawn.place(house.checkpoints.get(String(director.state.checkpoint), MissionHouse.PLAYER_START))
	_say("back at %s" % String(director.state.checkpoint).to_upper(), 2.5)


## A bar of bricks across a doorway (shut), or none (open).
func _bar(id: String, shut: bool) -> void:
	if shut == _bars.has(id):
		return
	if not shut:
		var laid: Dictionary = _bars[id]
		PhysicsServer3D.free_rid(laid.body)
		if is_instance_valid(laid.mesh):
			laid.mesh.queue_free()
		if bricks.world.is_chunk_alive(int(laid.chunk)):
			bricks.world.release_chunk(int(laid.chunk))
		_bars.erase(id)
		return
	var d: Dictionary = MissionHouse.FRONT_DOOR if id == "front" else MissionHouse.CELLAR_DOOR
	var along: Vector3 = (d.along as Vector3).normalized()
	var basis := Basis(along, Vector3.UP, along.cross(Vector3.UP))
	var r := HauntRoom._bar_recipe(float(d.width))
	_bars[id] = bricks.lay(r, Transform3D(basis, d.at))


func _exit_tree() -> void:
	for id in _bars.keys():
		_bar(id, false)


func door_shut(id: String) -> bool:
	return _bars.has(id)


# --------------------------------------------------------------------------- purses

## The builder's balances show the state's purses; what the builder spent or
## a beam burnt goes back to the director as a purse command.
func _purse_from_state() -> void:
	var p: Dictionary = director.state.purses
	stand.builder.set_balance(TDBuilder.MAIN, float(p.bricks))
	stand.builder.set_balance(StandTowers.PLASMA, float(p.plasma))
	_purse_seen = {"bricks": float(p.bricks), "plasma": float(p.plasma)}


func _sync_purses() -> void:
	var b := stand.builder.balance(TDBuilder.MAIN) - float(_purse_seen.bricks)
	var pl := stand.builder.balance(StandTowers.PLASMA) - float(_purse_seen.plasma)
	if absf(b) > 0.001 or absf(pl) > 0.001:
		director.purse_add(b, pl)
		_purse_from_state()


# --------------------------------------------------------------------------- frame

func _physics_process(delta: float) -> void:
	if beam != null and beam.active:
		_beam_owed += BEAM_PLASMA_PER_SECOND * delta
		if _beam_owed >= 1.0:
			var pay := minf(floorf(_beam_owed), float(director.state.purses.plasma))
			_beam_owed -= floorf(_beam_owed)
			if pay > 0.0:
				director.purse_add(0.0, -pay)
	_box_guards(delta)


func _process(_delta: float) -> void:
	_sync_purses()
	_check_player()
	var on := beam_forced or (_section < 0 and not pawn.health.is_dead()
			and Input.is_physical_key_pressed(BEAM_KEY))
	if on and float(director.state.purses.plasma) <= 0.0:
		on = false
	if on != beam.active:
		beam.set_active(on)
	player.hold_fire = on or _section >= 0
	player.hold_aim = on or _section >= 0
	if _section >= 0:
		var at := _aim_ground()
		if stand.builder.is_aiming():
			var f := -cam.global_transform.basis.z
			stand.builder.aim_pending(Vector3(f.x, 0.0, f.z).normalized())
		elif at != Vector3.INF:
			stand.builder.update_preview(at)
	_update_hud()


func _aim_ground() -> Vector3:
	var from := cam.global_position
	var to := from - cam.global_transform.basis.z * BUILD_REACH
	var q := PhysicsRayQueryParameters3D.create(from, to, Layers.WORLD)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit["position"] if not hit.is_empty() else Vector3.INF


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).physical_keycode:
			KEY_R:
				get_tree().reload_current_scene()
			KEY_B:
				if stand.is_running():
					_set_section(_section + 1 if _section + 1 < SECTIONS.size() else -1)
			KEY_ENTER, KEY_KP_ENTER:
				if stand.is_running():
					stand.waves.begin()
			KEY_U:
				var at := _aim_ground()
				var item := stand.builder.item_at(at, 2.5) if at != Vector3.INF else null
				if item != null:
					stand.builder.upgrade(item)
	elif event is InputEventMouseButton and event.pressed and _section >= 0:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if stand.builder.is_aiming():
				stand.builder.confirm()
			else:
				var at := _aim_ground()
				if at != Vector3.INF:
					stand.builder.place(at)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			var at := _aim_ground()
			var item := stand.builder.item_at(at, 2.5) if at != Vector3.INF else null
			if item != null:
				stand.builder.refund(item)
		elif mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_pick(_picked[_section] + (1 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1))


func _set_section(i: int) -> void:
	_section = i
	stand.builder.cancel()
	stand.builder.clear_preview()
	if i >= 0:
		_pick(_picked[i])
	else:
		_say("build mode off", 1.5)


func _pick(n: int) -> void:
	var ids: Array = SECTIONS[_section].ids
	n = posmod(n, ids.size())
	_picked[_section] = n
	var b := stand.builder
	for k in b.catalog().size():
		if b.entry(k).get("id") == ids[n]:
			b.cancel()
			b.clear_preview()
			b.select(k)
	_say("%s: %s" % [SECTIONS[_section].name, b.selected().get("name", "")], 2.0)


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


func _update_hud() -> void:
	var s := director.state
	var lines := PackedStringArray()
	var mode_name: String = ["RUSH", "EXPLORE", "STAND", ""][director.mode()]
	var pace := (" (%s)" % MissionState.PACE_NAMES[int(s.pace)]) if director.mode() == MissionState.Mode.RUSH else ""
	lines.append("%s -- %s%s%s" % [MissionState.act_name(int(s.act)).to_upper(), mode_name, pace,
			"  RESTLESS" if s.restless else ""])
	lines.append("Lives %d    checkpoint %s" % [int(s.lives), String(s.checkpoint).to_upper()])
	lines.append("Seal pieces %d/3 found, %d set" % [MissionState.pieces_found(s),
			MissionState.pieces_in(s, MissionState.IN_FRAME)])
	if director.act() == MissionState.Act.HOLDOUT:
		lines.append("Assembly %d%%   Seal %d" % [roundi(director.fill_now("assembly") * 100.0), roundi(float(s.seal.health))])
	elif director.act() == MissionState.Act.DEFENSE:
		lines.append("Round %d/%d %s   Charge %d%%   Seal %d" % [int(s.stand.round) + 1,
				int(s.stand.get("rounds", 4)), String(s.stand.phase), roundi(director.fill_now("charge") * 100.0),
				roundi(float(s.seal.health))])
	lines.append("Bricks %d    Plasma %d" % [roundi(float(s.purses.bricks)), roundi(float(s.purses.plasma))])
	lines.append("[F] beam%s   [R] restart" % ("   [B] build  [Enter] send wave" if stand.is_running() else ""))
	_hud.text = "\n".join(lines)
	_banner.text = _event if Time.get_ticks_msec() / 1000.0 < _event_until else ""


func _say(text: String, seconds := 3.0) -> void:
	_event = text
	_event_until = Time.get_ticks_msec() / 1000.0 + seconds
	if _gate:
		print("[mission] ", text)
