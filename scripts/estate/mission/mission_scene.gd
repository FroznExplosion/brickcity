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
## Co-op (Docs/EstateNet.md 8): `-- --host[=port]` / `-- --join=address[:port]`.
## The mission's commands go through EstateNet (HauntDirector.attach_net);
## each player's bricks, plasma and score are EstateWallets'; what a player
## does that changes the game (E, a build, going down) is asked of the host.
## Not yet sent: the ghosts' snapshots (EstateNet.md 9): a client sees the
## house, the bars, the Seal, the towers and the HUD, not the ghosts.
##
## Keys: the player's own . E interact (pick up, set, revive) . F (held)
## plasma beam . B build (kinetic, plasma, off) . LMB place . RMB scrap .
## U upgrade . Enter send the wave . P restart (the scene played on its own; R reloads the gun).

const BEAM_KEY := KEY_F
const BEAM_PLASMA_PER_SECOND := 6.0
const START_BRICKS := 180.0
const START_PLASMA := 120.0
const RELIC := "brickwell"
## The mission's stands as budget plans (SpawnPlanner, HauntRun.md 13.3).
const ROUNDS_FILE := "data/brickwell_rounds.json"
## Modifiers on every round of every stand (a gate; a weekly seed later).
var forced_mods: Array = []
## What this scene plays: the relic (its flashback and chest), its stands'
## plans and the purses it starts with. A scene built on this one sets them in
## its _init (the prologue, PrologueScene, Docs/EstateStory.md 4).
var relic := RELIC
var rounds_file := ROUNDS_FILE
var start_bricks := START_BRICKS
var start_plasma := START_PLASMA
## Gold earned (a score in a flashback, Estate.md 8.2). To tune.
const GOLD_PER_SPIRIT := 2.0
const GOLD_PER_BOX := 5.0
const GOLD_PER_PIECE := 25.0
const REVIVE_RADIUS := 2.2
## Carrying the whole Seal slows the carrier (HauntRun.md 10.1 beat 4); one
## blow this hard knocks it out of their hands.
const CARRY_SPEED := 0.7
const KNOCK_DAMAGE := 15.0
## The rebuild spot: bricks from the player's own purse, one a brick, one
## every REBUILD_EVERY s while E is held.
const BRICKS_PER_STAIR_BRICK := 1.0
const REBUILD_EVERY := 0.2
const NEAR := 8.0
const MAX_FREE := 24
const PICKUP_RADIUS := 1.6
const FRAME_RADIUS := 2.6
const BUILD_REACH := 30.0
const SECTIONS := [
	{"name": "Kinetic", "ids": [&"wall", &"blaster", &"cannon"]},
	{"name": "Plasma", "ids": [&"ward", &"trapper"]},
]
## Holding H on a tower repairs it every REPAIR_EVERY s.
const REPAIR_EVERY := 0.5
## Looking at a tower (aimed_tower): its post this tall, the aim this near it,
## this far at most.
const TOWER_AIM_TOP := 2.5
const TOWER_AIM_RADIUS := 0.9
const TOWER_AIM_REACH := 12.0
## The ghosts' snapshots to clients (EstateNet.md 6, the haunt room's way).
const GHOST_STREAM := &"mission_ghosts"
const GHOST_HZ := 20.0

var director: HauntDirector
var net: EstateNet
var players: EstatePlayers
var wallets: EstateWallets
## This machine's player: its player id, and as the director's string key.
var my_pid := 1
var me := "1"
## Ghost ids the same on every machine (room residents, in the order made).
var ghost_by_id: Array = []
## Host: ghost id -> the player id whose gun or beam hit it last (payouts).
var _hitter := {}
## Host: peer -> clock of its last guard_pull. A puppet's aim stands in for its
## beam only while its machine sends none (PULL_FRESH).
var _pulled_at := {}
const PULL_FRESH := 0.4
## Client: ghost id -> EstateTrack of the host's snapshots.
var _tracks := {}
var _frame := 0
## Set by a probe before the scene enters the tree: hands off, no gate.
var scripted := false
## For the probes: snapshots received, ghosts made from spawn commands.
var snapshots_in := 0
var copies_made := 0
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
## The guards' tug-of-war (Docs/EstateCapture.md 2): stepped by the host only.
var capture: GuardianCapture
## Slows and shakes on this machine's player (the Mire, the Screamer).
var _mire_until := 0.0
var _mire_factor := 1.0
var _distort_until := 0.0
var _slowed := false
## For the gate.
var knocks := 0
## The rebuild spot's laid bricks (DefenseBricks.lay), and E held.
var _stair_laid := {}
var _e_held := 0.0
## Room id -> what lives there: [[furniture, archetype, at, special or -1, piece or ""]].
var _room_specs := {}
var screams := 0
## The towers this machine's player has unlocked and brings (EstateTowers).
var towers: EstateTowers
var map: MissionMap
var music: MissionMusic
var _h_held := 0.0
var unlocked_now := &""
## The house's panels (House's EstateShell + EstatePanels) and their state
## over the net (EstatePanelState, EstateNet.md 8.2).
var panel_state: EstatePanelState
var panel_shell: EstateShell
var panels: EstatePanels
const BOARD_BRICKS := 4.0
const BOARD_REACH := 2.4
## The local player's beam modes; it is what holds the beam off after a guard breaks free.
var tool: BeamTool
var _section := -1
var _picked := [0, 0]
var _restoring := false
var _hud: Label
var _banner: Label
var _event := ""
var _event_until := 0.0
var _gate := false
var _gate_runner: MissionGate
var _rng := RandomNumberGenerator.new()
## The difficulty tier (Docs/HauntRun.md 13.1): `--tier=<easy|medium|hard|extreme|0-3>`,
## else the hub's pick (mission_start). The state's copy is the one every machine reads.
var tier: int = EstateDifficulty.MEDIUM
## The emergency build (HauntRun.md 13.7): this long, at this world speed.
const EMERGENCY_SECONDS := 15.0
const EMERGENCY_SCALE := 0.2
const EMERGENCY_KEY := KEY_X
## One more, bought in a stand: plasma, doubling each time.
const EMERGENCY_PRICE := 60.0
## Fast forward (13.3): the world at this speed; every player must ask.
const FAST_SCALE := 1.5
const FAST_KEY := KEY_Y
## Call early (Enter in combat, 13.3): bricks to whoever called.
const CALL_EARLY_BONUS := 5.0
## The Seal's one pulse (13.7): under this share of its health, ghosts this
## near are stunned this long.
const PULSE_AT := 0.25
const PULSE_REACH := 8.0
const PULSE_STUN := 3.0
## Host: real seconds left of an emergency build on.
var emergency_left := 0.0
## Host: players asking for fast forward.
var fast_votes := {}
var _refund_was := 0.65
## Counters the gate reads.
var calls_early := 0
var pulses := 0
var spawned_by_want := {}
var noise_trips := 0
var cues: Array[String] = []


func _ready() -> void:
	_gate = "--gate" in OS.get_cmdline_user_args()
	_rng.seed = 0x5EA15
	_build_world()
	music = MissionMusic.new()
	music.name = "Music"
	add_child(music)
	house = MissionHouse.new()
	house.name = "House"
	add_child(house)
	_make_net()
	_build_director()
	_build_player()
	_build_players()
	_build_beam()
	towers = EstateTowers.load_from(UserPaths.DEV + "estate_towers_gate.json" if _gate else "")
	_build_stand()
	_build_rooms()
	_build_seal()
	_build_hud()
	_bar("front", false)
	_bar("cellar", true)
	_listen()
	_listen_ghosts()
	_build_panels()
	var party := maxi(players.all_pids().size(), 1)
	director.scale = EstateScaling.value("wave_size", party)
	_send_loadout()
	tier = _tier_wanted()
	if director.is_host:
		director.state.tier = tier
		director.state.lives = maxi(EstateScaling.ivalue("lives", party)
				+ EstateDifficulty.ivalue("lives_add", tier), 1)
		wallets.flashback_start(relic, start_bricks, start_plasma, int(director.state.lives))
		for pid in players.all_pids():
			director.player_join(str(pid))
	_show_wallet()
	_begin()


## The scene is built: the mission starts (the host's first checkpoint, the
## first act's cue). A scene built on this one starts its own way.
func _begin() -> void:
	if director.is_host:
		director.checkpoint_reached("cp0")
	_cue_act(MissionState.Act.APPROACH)
	if _gate:
		_gate_runner = MissionGate.new()
		_gate_runner.run.call_deferred(self)


## The lanes of a stand (`kind` holdout or defense): the house's.
func _lanes(kind: String) -> Array:
	return house.holdout_lanes() if kind == "holdout" else house.defense_lanes()


## May this machine's player fire and use the beam? (The prologue: once they
## have the gear.)
func _armed() -> bool:
	return true


## The tier asked for: `--tier=` on the command line, else the hub's pick
## (the relic loop's mission_start), else medium. Untyped: MissionRun.of would
## make a run in a scene played on its own.
func _tier_wanted() -> int:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tier="):
			return EstateDifficulty.parse(a.substr(7))
	var run = get_tree().root.get_node_or_null(NodePath(MissionRun.NAME))
	if run != null and run.get("hub") != null and run.hub.in_mission():
		return clampi(int(run.hub.mission().get("tier", EstateDifficulty.MEDIUM)),
				EstateDifficulty.EASY, EstateDifficulty.EXTREME)
	return EstateDifficulty.MEDIUM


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
	director.state = MissionState.fresh(MissionState.START_LIVES)
	add_child(director)
	director.attach_net(net)
	director.senses = _senses
	director.wants.connect(_on_wants)
	director.committed.connect(_on_committed)
	director.act_changed.connect(func(_old: int, act: int) -> void: _cue_act(act))
	director.restored.connect(_on_restored)


func _senses() -> Dictionary:
	var near := 0
	for g in _all_ghosts():
		for b in _alive_bodies():
			if g.global_position.distance_to(b.global_position) <= NEAR:
				near += 1
				break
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
	var parts := FpsRig.make_player(self, MissionHouse.PLAYER_START, 200.0, _gate or scripted)
	cam = parts.cam
	pawn = parts.pawn
	player = parts.player
	gun = parts.gun
	view = parts.view
	services = AIServices.new()
	services.world3d = get_world_3d()
	kit = PlayerKit.attach(self, player, cam, gun, services, {"scripted": _gate or scripted})
	kit.enter(pawn, view)
	FpsRig.face(cam, pawn, Vector3(0.0, 0.0, -1.0))
	pawn.health.died.connect(func() -> void:
		if director.is_host:
			player_down(my_pid)
		else:
			net.ask(&"mission_down", [my_pid]))


func _build_beam() -> void:
	beam = VacuumBeam.new()
	beam.name = "PlasmaBeam"
	beam.aim_source = cam
	beam.element = plasma
	beam.beam_color = DefenseGhosts.BEAM_COLOR
	cam.add_child(beam)
	beam.position = Vector3(-0.2, -0.22, -0.45)
	beam.set_ghost_source(_all_ghosts)
	tool = BeamTool.attach(beam)
	capture = GuardianCapture.new()
	capture.name = "GuardianCapture"
	capture.auto_step = false       # the host steps it, in _physics_process
	add_child(capture)


func hurt_player(amount: float) -> float:
	if pawn.health.is_dead():
		return 0.0
	var before := pawn.health.total_current()
	pawn.health.apply_impact(amount, &"")
	var took := before - pawn.health.total_current()
	director.add_damage(took)
	return took


func _ghost_damage(target: Node, amount: float, element: StringName) -> float:
	_knock(target, amount)
	if target == pawn.body:
		return hurt_player(amount)
	return players.hurt(target, amount, element) if players != null else 0.0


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
		_room_specs[rid].append([gd[0], BaseGhost.Archetype.MELEE,
				b.get_center() + Vector3(0, 0, -2), gd[1], id])
	for rid in _room_specs:
		_spawn_residents(rid)


## Everything that lives in room `rid`, made from its spec (again, when a
## checkpoint puts the room back).
func _spawn_residents(rid: String) -> void:
	for w in _room_specs[rid]:
		var piece: String = w[4]
		if piece != "" and director.state.pieces[piece].where != MissionState.HIDDEN:
			continue      # its piece is out already: its guard is gone
		var g := _resident(rooms[rid], w[0], w[1], w[2], w[3])
		if g == null or piece == "":
			continue
		guards[g] = piece
		# Named by its piece, so one made again replaces the old in the tug.
		(g as GuardianSpirit).guardian_id = StringName(piece)
		(g as GuardianSpirit).carries = StringName(piece)
		capture.add_guardian(g as GuardianSpirit)
		g.captured.connect(func(at: Vector3) -> void:
			if director.is_host:
				director.seal_piece_found(piece, Vector3(at.x, house.floor_at(at), at.z)))


func _room(id: String, who: Array, triggers: Array) -> void:
	var r := HauntRoom.new()
	r.name = "Room_%s" % id
	r.bounds = house.rooms[id].box
	r.bricks = bricks
	r.players = _alive_bodies
	r.net = net
	r.doors = house.rooms[id].doors
	add_child(r)
	for l in house.lights[id]:
		r.add_light(l)
	for t in triggers:
		r.add_trigger(t[0], t[1], t[2])
	_room_specs[id] = []
	for w in who:
		_room_specs[id].append([w[0], w[1], w[2], -1, ""])
	rooms[id] = r
	r.woke.connect(func(why: String) -> void:
		if director.is_host:
			director.room_set(id, HauntRoom.State.AWAKE)
		_say("%s WAKES -- %s" % [id.to_upper(), why]))
	r.cleared.connect(func() -> void:
		if director.is_host:
			director.room_set(id, HauntRoom.State.CLEARED)
		_say("the %s is quiet -- the lights come on" % id))


## A possessed piece of furniture living in room `r`. `special` >= 0 makes it
## a special (SpecialBehavior.Kind) that has to be worn down and boxed.
func _resident(r: HauntRoom, id: StringName, kind: BaseGhost.Archetype, at: Vector3,
		special := -1) -> BaseGhost:
	var made := WornBuild.prop_for(bricks, id, _rng.randi())
	if made.is_empty():
		return null
	# A guard (special >= 0) is a GuardianSpirit: special, captured by the tug-of-war.
	var g: BaseGhost = GuardianSpirit.new() if special >= 0 else BaseGhost.new()
	g.name = "Haunted%s" % String(id).capitalize()
	g.matrix = matrix
	g.collision_layer = Layers.PAWN
	g.collision_mask = 0
	g.archetype = kind
	g.configure(made.prop)
	var w: WornBuild = made.worn
	g.add_child(w)
	add_child(g)
	g.global_position = at + Vector3.UP * (w.half_height + house.floor_at(at))
	g.rotation.y = _rng.randf() * TAU
	var b: GhostBehavior
	if special >= 0:
		var s := SpecialBehavior.new()
		s.kind = special as SpecialBehavior.Kind
		_wire_special(s)
		b = s
	else:
		b = GhostBehavior.new()
	b.name = "GhostBehavior"
	b.ghost = g
	b.mode = GhostBehavior.Mode.FREE_ROAM
	b.player = pawn.body
	b.target_source = _puppet_bodies
	b.damage_sink = _ghost_damage
	b.rng = _rng
	b.attack_damage = 10.0
	g.add_child(b)
	if not director.is_host:
		# A client's ghost is drawn from the host's snapshots: no mind of its own.
		b.process_mode = Node.PROCESS_MODE_DISABLED
	_pay_on(g)
	if id == &"grandfather_clock":
		g.exposed.connect(func(_a: Vector3) -> void: _clock_strikes())
	residents.append(g)
	var gid := _register(g, {})
	r.add_resident(g, b, gid)
	return g


## Broken furniture pays bricks, a spirit put down plasma and gold (a score
## here): to the player nearest it, in their own wallet (Estate.md 8.3).
func _pay_on(g: BaseGhost) -> void:
	g.exposed.connect(func(_a: Vector3) -> void:
		var w := int(g.prop.weight) if g.prop != null else 1
		_pay(_by(g), HauntStand.BRICKS_PER_SHELL[clampi(w, 0, 2)], 0.0))
	g.banished.connect(func(_a: Vector3) -> void:
		_pay(_by(g), 0.0, HauntStand.PLASMA_PER_BURN, GOLD_PER_SPIRIT))
	g.captured.connect(func(_a: Vector3) -> void:
		_pay(_by(g), 0.0, HauntStand.PLASMA_PER_BOX, GOLD_PER_BOX))


## Who gets paid for ghost `g`: the player whose gun or beam hit it last
## (players.pid_of_source, as the haunt room does), else the nearest.
func _by(g: BaseGhost) -> int:
	var gid := int(g.get_meta(&"gid", -1))
	if _hitter.has(gid):
		return int(_hitter[gid])
	return _nearest_pid(g.global_position)


## Host: into a player's flashback pools and score (EstateWallets).
func _pay(pid: int, bricks_paid: float, plasma_paid: float, gold := 0.0) -> void:
	if not director.is_host or pid < 0:
		return
	if bricks_paid != 0.0:
		wallets.add(pid, wallets.bricks_field(), bricks_paid)
	if plasma_paid != 0.0:
		wallets.add(pid, wallets.plasma_field(), plasma_paid)
	if gold > 0.0:
		wallets.earn_gold(pid, gold)


## The noise trap (HauntRun.md 10.3): the clock strikes and every dormant room
## wakes at once; in RUSH it calls a peak.
func _clock_strikes() -> void:
	noise_trips += 1
	_say("THE CLOCK STRIKES -- the whole floor wakes", 4.0)
	if director.is_host:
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
	var p := _lead_body().global_position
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


func _free_ghost(id: StringName, at: Vector3, seed_value := -1, gid := -1) -> BaseGhost:
	if seed_value < 0:
		seed_value = _rng.randi() & 0x7fffffff
	var made := WornBuild.prop_for(bricks, id, seed_value)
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
	b.player = _nearest_body(at)
	b.target_source = _puppet_bodies
	b.damage_sink = _ghost_damage
	b.rng = _rng
	b.attack_damage = 8.0
	g.add_child(b)
	if not director.is_host:
		b.process_mode = Node.PROCESS_MODE_DISABLED
	_pay_on(g)
	free_ghosts.append(g)
	_register(g, {"free": String(id), "seed": seed_value}, gid)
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


## The host's checks of where players are: the porch, the conservatory door
## with every piece, the portal door with the Seal. (Picking up and setting
## are the interact key: `interact`.)
func _check_players() -> void:
	if _restoring or not director.is_host:
		return
	var s := director.state
	for pid in players.all_pids():
		var body := body_of(pid)
		var key := str(pid)
		if body == null or bool(s.players.get(key, {}).get("down", false)):
			continue
		# A remote player not heard from yet stands at the origin: not there.
		var trk: Variant = body.get("track")
		if trk is EstateTrack and (not (trk as EstateTrack).has_samples()
				or body.global_position.length() < 0.01):
			continue
		var p := body.global_position
		match director.act():
			MissionState.Act.APPROACH:
				if p.z < MissionHouse.PORCH_Z:
					director.enter_act(MissionState.Act.ENTRY)
			MissionState.Act.EXPLORE:
				var held := MissionState.pieces_in(s, MissionState.IN_FRAME) \
						+ MissionState.pieces_in(s, MissionState.CARRIED)
				if held == 3 and s.checkpoint != "cp2" and _flat(p, MissionHouse.CONSERVATORY_DOOR) < 2.5:
					director.checkpoint_reached("cp2")
			MissionState.Act.DESCENT:
				if String(s.seal.carrier) == key and _flat(p, MissionHouse.PORTAL_DOOR) < 2.5:
					director.checkpoint_reached("cp4")
					director.enter_act(MissionState.Act.DEFENSE)


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## E: this machine's player does the nearest thing (host decides).
func press_interact() -> void:
	if director.is_host:
		interact(my_pid)
	else:
		net.ask(&"mission_interact", [my_pid])


## Host: player `pid` pressed E. In order: revive a downed teammate near them
## (Estate.md 8.4), pick up a piece, set their pieces in the frame, pick up
## the Seal. True if something happened.
func interact(pid: int) -> bool:
	var body := body_of(pid)
	var s := director.state
	var key := str(pid)
	if body == null or bool(s.players.get(key, {}).get("down", false)):
		return false
	var p := body.global_position
	for other in s.players:
		if other == key or not bool(s.players[other].get("down", false)):
			continue
		var ob := body_of(int(other))
		if ob != null and _flat(p, ob.global_position) <= REVIVE_RADIUS:
			director.player_revive(String(other), key)
			return true
	for id in s.pieces:
		var pc: Dictionary = s.pieces[id]
		if pc.where == MissionState.DROPPED and _flat(p, MissionState.vec(pc.at)) <= PICKUP_RADIUS:
			director.seal_piece_taken(id, key)
			wallets.earn_gold(pid, GOLD_PER_PIECE)
			_say("a piece of the Seal (%d of 3)" % MissionState.pieces_found(s), 3.0)
			return true
	for wid in MissionHouse.WINDOWS:
		if panel_state.state_of(wid) == "broken" and _flat(p, panels.centre(wid)) <= BOARD_REACH:
			if wallets.spend(pid, wallets.bricks_field(), BOARD_BRICKS):
				panel_state.panel_set(wid, "boarded")
				_say("boarded up", 1.5)
				return true
	if _flat(p, MissionHouse.STAIR_CENTRE) <= MissionHouse.STAIR_REACH and not stair_done():
		return _rebuild_one(pid)
	if director.act() == MissionState.Act.EXPLORE and _flat(p, MissionHouse.FRAME) <= FRAME_RADIUS:
		var set_any := false
		for id in s.pieces:
			if s.pieces[id].where == MissionState.CARRIED and String(s.pieces[id].by) == key:
				director.seal_piece_set(id)
				set_any = true
		return set_any
	if director.act() == MissionState.Act.DESCENT and bool(s.seal.whole) \
			and String(s.seal.carrier) == "" and _flat(p, MissionState.vec(s.seal.at)) <= PICKUP_RADIUS:
		return director.seal_carry(key)
	return false


## Host: player `pid` is down: they drop what they carry where they fell, and
## the pool loses a life (or it is a wipe).
func player_down(pid: int) -> void:
	var body := body_of(pid)
	var at := body.global_position if body != null else Vector3.ZERO
	var s := director.state
	var key := str(pid)
	for id in s.pieces:
		if s.pieces[id].where == MissionState.CARRIED and String(s.pieces[id].by) == key:
			director.seal_piece_lost(id, Vector3(at.x, 0.0, at.z))
	if String(s.seal.carrier) == key:
		director.seal_carry("", Vector3(at.x, 0.0, at.z))
	director.player_down(key)


# --------------------------------------------------------------------------- players

func _make_net() -> void:
	if net == null:
		net = EstateNet.new()
		for a in OS.get_cmdline_user_args():
			if a == "--host" or a.begins_with("--host="):
				var port := int(a.get_slice("=", 1)) if "=" in a else EstateNet.DEFAULT_PORT
				print("[mission] hosting on %d: %s" % [port, error_string(net.host(port))])
			elif a.begins_with("--join="):
				var where := a.get_slice("=", 1)
				var port := int(where.get_slice(":", 1)) if ":" in where else EstateNet.DEFAULT_PORT
				print("[mission] joining %s: %s" % [where, error_string(net.join(where.get_slice(":", 0), port))])
	net.name = "Net"
	if net.get_parent() == null:
		add_child(net)


func _build_players() -> void:
	players = EstatePlayers.new()
	players.name = "Players"
	players.net = net
	players.puppet_parent = self
	add_child(players)
	wallets = EstateWallets.new()
	wallets.name = "Wallets"
	wallets.net = net
	wallets.players = players
	add_child(wallets)
	my_pid = players.add_local(0, pawn.body,
			func() -> Vector2:
				var a := cam.look_angles()
				return Vector2(pawn.body.global_rotation.y + a.y, a.x),
			func() -> int:
				return (EstatePlayers.BEAM if beam != null and beam.active else 0) \
						| (EstatePlayers.DOWN if pawn.health.is_dead() else 0),
			func(amount: float, _e: StringName) -> float: return hurt_player(amount),
			[gun])
	me = str(my_pid)
	director.wallets = wallets
	director.snapshot_extra = func() -> Dictionary:
		var out := {}
		for pid in players.all_pids():
			out[str(pid)] = wallets.wallet(pid)
		var ps := {}
		if panel_state != null:
			for id in panel_state.kinds:
				ps[id] = panel_state.state_of(id)
		out["panels"] = ps
		return out


## The commands and requests of this scene beyond the director's.
func _listen() -> void:
	net.handle(&"room_set", func(args: Array, _from: int) -> void:
		for id in rooms:
			var r: HauntRoom = rooms[id]
			if String(r.name) == String(args[0]):
				r.apply_state(int(args[1]) as HauntRoom.State, String(args[2])))
	net.handle(&"room_tell", func(args: Array, _from: int) -> void:
		for id in rooms:
			var r: HauntRoom = rooms[id]
			if String(r.name) == String(args[0]):
				var gid := int(args[1])
				var g: BaseGhost = ghost_by_id[gid] if gid >= 0 and gid < ghost_by_id.size() \
						and is_instance_valid(ghost_by_id[gid]) else null
				r.apply_tell(g, float(args[2])))
	net.on_request(&"mission_interact", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			interact(int(args[0])))
	net.on_request(&"mission_down", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			player_down(int(args[0])))
	net.on_request(&"mission_build", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			build_for(int(args[0]), StringName(args[1]), args[2], float(args[3])))
	net.handle(&"mission_loadout", func(args: Array, _from: int) -> void:
		net.state.set_value("loadout/%d" % int(args[0]), args[1]), true)
	net.on_request(&"mission_repair", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			repair_for(int(args[0]), String(args[1])))
	net.on_request(&"mission_emergency", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			emergency_for(int(args[0])))
	net.on_request(&"mission_fast", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			fast_for(int(args[0]), bool(args[1])))
	net.on_request(&"mission_call", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			call_early_for(int(args[0])))
	net.on_request(&"mission_tower", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			tower_op(int(args[0]), String(args[1]), String(args[2])))
	net.state.changed.connect(func(k: String, _v: Variant) -> void:
		if k == "players" and director.is_host:
			for pid in players.all_pids():
				if not director.state.players.has(str(pid)):
					director.player_join(str(pid)))


func body_of(pid: int) -> Node3D:
	for b in players.bodies():
		if players.pid_of_body(b) == pid:
			return b
	return null


func _alive_bodies() -> Array:
	var out: Array = []
	for b in players.bodies():
		var pid := players.pid_of_body(b)
		if not bool(director.state.players.get(str(pid), {}).get("down", false)):
			out.append(b)
	return out


## The player furthest along (RUSH haunts spawn ahead of them).
func _lead_body() -> Node3D:
	var best: Node3D = pawn.body
	for b in _alive_bodies():
		if (b as Node3D).global_position.z < best.global_position.z:
			best = b
	return best


func _nearest_body(at: Vector3) -> Node3D:
	var best: Node3D = pawn.body
	var bd := INF
	for b in _alive_bodies():
		var d := (b as Node3D).global_position.distance_to(at)
		if d < bd:
			bd = d
			best = b
	return best


func _nearest_pid(at: Vector3) -> int:
	var b := _nearest_body(at)
	var pid := players.pid_of_body(b) if b != null else my_pid
	return pid if pid >= 0 else my_pid


## Host: a blow on the Seal's carrier hard enough knocks it out of their
## hands, where they stand (HauntRun.md 10.1 beat 4).
func _knock(target: Node, amount: float) -> void:
	if not director.is_host or amount < KNOCK_DAMAGE or not (target is Node3D):
		return
	var pid := players.pid_of_body(target)
	if pid < 0 or String(director.state.seal.carrier) != str(pid):
		return
	var at := (target as Node3D).global_position
	knocks += 1
	director.seal_carry("", Vector3(at.x, 0.0, at.z) + Vector3(0.8, 0.0, 0.0))
	_say("THE SEAL IS KNOCKED LOOSE -- pick it up [E]", 3.0)


## The specials' reach into the player (SpecialBehavior's sinks): the
## Hangman reels, the Mire slows, the Screamer shakes the HUD and calls the
## house (a RUSH peak, the dormant rooms near wake). On this machine's player;
## a remote player's is theirs to feel when the ghosts are streamed.
func _wire_special(s: SpecialBehavior) -> void:
	s.pull_sink = func(target: Node, toward: Vector3, step: float) -> void:
		if target == pawn.body and step > 0.0:
			var d := toward - pawn.body.global_position
			d.y = 0.0
			if d.length() > 0.5:
				pawn.shove = d.normalized() * step * Engine.physics_ticks_per_second
	s.slow_sink = func(target: Node, factor: float, seconds: float) -> void:
		if target == pawn.body:
			_mire_factor = minf(factor, 1.0)
			_mire_until = EstateNet.clock() + seconds
	s.ui_distort_sink = func(seconds: float, _strength: float) -> void:
		_distort_until = EstateNet.clock() + seconds
	s.screamed.connect(func(at: Vector3, reach: float) -> void:
		screams += 1
		if director.is_host:
			director.noise()
		for id in rooms:
			var r: HauntRoom = rooms[id]
			if r.is_dormant() and r.bounds.get_center().distance_to(at) <= reach + 8.0:
				r.wake("a scream"))


## This machine's player's legs: the Seal's weight, the Mire's slime.
func _legs() -> void:
	var now := EstateNet.clock()
	var k := 1.0
	if String(director.state.seal.carrier) == me:
		k *= CARRY_SPEED
	if now < _mire_until:
		k *= _mire_factor
	if k < 1.0 or _slowed:
		pawn.speed_mult = k
	_slowed = k < 1.0


## The rebuild spot (HauntRun.md 10.3): how many of the stair's bricks.
func stair_total() -> int:
	return MissionHouse.stair_recipe().size()


func stair_done() -> bool:
	return int(director.state.rebuild.get(MissionHouse.STAIR_ID, 0)) >= stair_total()


## Host: player `pid` lays the stair's next brick from their own bricks.
func _rebuild_one(pid: int) -> bool:
	if not wallets.spend(pid, wallets.bricks_field(), BRICKS_PER_STAIR_BRICK):
		_say("no bricks to build with", 1.5)
		return false
	var n := int(director.state.rebuild.get(MissionHouse.STAIR_ID, 0)) + 1
	director.rebuild_set(MissionHouse.STAIR_ID, n)
	if n >= stair_total():
		# The rebuild gap is whole: House's panel takes over the bricks.
		panel_state.panel_set(MissionHouse.STAIR_ID, "intact")
		_say("the attic stair stands", 3.0)
	return true


## Every machine: the stair as far as it is built.
func _show_stair() -> void:
	var n := int(director.state.rebuild.get(MissionHouse.STAIR_ID, 0))
	if not _stair_laid.is_empty():
		PhysicsServer3D.free_rid(_stair_laid.body)
		if is_instance_valid(_stair_laid.mesh):
			_stair_laid.mesh.queue_free()
		if bricks.world.is_chunk_alive(int(_stair_laid.chunk)):
			bricks.world.release_chunk(int(_stair_laid.chunk))
		_stair_laid = {}
	# Built part way: the bricks laid so far, where House's panel lays them;
	# whole, the panel itself stands (EstatePanels, "intact").
	if n <= 0 or n >= stair_total():
		return
	var part := MissionHouse.stair_recipe().extract(0, n)
	var d := part.chunk_dims()
	var stud := BrickWorld.get_stud_metres()
	var at := Vector3(MissionHouse.stair_cell()) * MissionHouse.CELL \
			+ Vector3(d.x * stud * 0.5, 0.0, d.z * stud * 0.5)
	_stair_laid = bricks.lay(part, Transform3D(Basis(), at))


## A checkpoint loaded: each room as the state says (HauntRun.md 12.3). A room
## the snapshot has dormant that has woken since is put back, its residents
## made again (a guard only if its piece is still hidden); a cleared one stays
## cleared.
func _rooms_from_state() -> void:
	for id in rooms:
		var r: HauntRoom = rooms[id]
		var want := int(director.state.rooms.get(id, HauntRoom.State.DORMANT))
		if want == HauntRoom.State.CLEARED:
			if not r.is_cleared():
				r.apply_state(HauntRoom.State.CLEARED, "a checkpoint", true)
			continue
		if r.is_dormant() and r.alive_residents().size() == _expected(id):
			continue
		r.apply_state(HauntRoom.State.DORMANT, "", true)
		for g in r.alive_residents():
			guards.erase(g)
			residents.erase(g)
			g.queue_free()
		_spawn_residents(id)


func _expected(rid: String) -> int:
	var n := 0
	for w in _room_specs[rid]:
		if String(w[4]) == "" or director.state.pieces[String(w[4])].where == MissionState.HIDDEN:
			n += 1
	return n
## The guards' tug-of-war, on the host (Docs/EstateCapture.md 2, HauntRun.md 12.2): this
## machine's beam pulls through VacuumBeam itself; a client's beam the same way on its
## machine, its pull (grip zone and counter included) sent here as `guard_pull`
## (EstateNet.md 8.3). A puppet with the BEAM flag whose machine has sent none lately
## pulls by its synced eye and aim. A won tug ends in capture_into, whose `captured`
## drops the guard's piece (seal_piece_found).
func _tug_guards(delta: float) -> void:
	for g in guards.keys():
		if not is_instance_valid(g) or (g as BaseGhost).phase == BaseGhost.Phase.GONE:
			guards.erase(g)
	capture.players = maxi(players.all_pids().size(), 1)
	var now := EstateNet.clock()
	for pid in players.puppets:
		var p = players.puppets[pid]
		if not is_instance_valid(p) or not (p.flags & EstatePlayers.BEAM):
			continue
		if now - float(_pulled_at.get(EstatePlayers.peer_of(pid), -INF)) < PULL_FRESH:
			continue      # its own pulls arrive (guard_pull)
		var eye: Vector3 = p.global_position + Vector3(0.0, 1.55, 0.0)
		var dir := Basis.from_euler(Vector3(p.pitch, p.rotation.y, 0.0)) * Vector3.FORWARD
		capture.pull_from_aim(eye, dir, delta)
	capture.step(delta)


# --------------------------------------------------------------------------- ghosts on every machine

## Every ghost gets an id every machine knows (EstateNet.md 6, as the haunt
## room does). Room residents are made in the same order everywhere, so their
## ids agree without a word; a ghost the host makes later (a RUSH horde, a
## stand's wave, a brood) is announced with what a client needs to make the
## same one (`spec`). Hits go through the scene: whose they were (payouts),
## and on a client a request to the host. The host sends where each is and
## how worn ~20 Hz; a break and a death are commands.
func _register(g: BaseGhost, spec: Dictionary, gid := -1) -> int:
	if gid < 0:
		gid = ghost_by_id.size()
	if g is GuardianSpirit and not director.is_host:
		# This machine's beam on a guard: its pull is the host's to apply.
		(g as GuardianSpirit).pull_sink = func(to: Vector3, w: float) -> void:
			net.ask_merged(&"guard_pull", [gid, w, to], gid, 1)
	while ghost_by_id.size() <= gid:
		ghost_by_id.append(null)
	ghost_by_id[gid] = g
	g.set_meta(&"gid", gid)
	var proxy := MissionHitProxy.new()
	proxy.scene = self
	proxy.g = g
	g.set_meta(&"takes_packet", proxy)
	g.exposed.connect(func(_a: Vector3) -> void:
		if director.is_host:
			net.act(&"ghost_exposed", [gid]))
	g.banished.connect(func(_a: Vector3) -> void:
		if director.is_host:
			net.act(&"ghost_gone", [gid, false]))
	g.captured.connect(func(_a: Vector3) -> void:
		if director.is_host:
			net.act(&"ghost_gone", [gid, true]))
	if director.is_host and not spec.is_empty():
		net.act(&"ghost_spawn", [gid, spec, g.global_position])
	return gid


func ghost(gid: int) -> BaseGhost:
	if gid < 0 or gid >= ghost_by_id.size():
		return null
	var g: Variant = ghost_by_id[gid]
	if g == null or not is_instance_valid(g):
		return null
	return g as BaseGhost


func _puppet_bodies() -> Array:
	return players.puppets.values() if players != null else []


## The commands of the ghosts, on every machine.
func _listen_ghosts() -> void:
	net.handle(&"ghost_spawn", func(args: Array, _from: int) -> void:
		var gid := int(args[0])
		net.state.set_value("mghost/%d" % gid, [args[1], 0])
		if not director.is_host and ghost(gid) == null:
			_copy_ghost(gid, args[1], args[2]))
	net.handle(&"ghost_exposed", func(args: Array, _from: int) -> void:
		var gid := int(args[0])
		_mark(gid, 1)
		var g := ghost(gid)
		if not director.is_host and g != null and g.phase == BaseGhost.Phase.POSSESSED:
			g.break_shell())
	net.handle(&"ghost_gone", func(args: Array, _from: int) -> void:
		var gid := int(args[0])
		_mark(gid, 2)
		var g := ghost(gid)
		_tracks.erase(gid)
		if director.is_host or g == null or g.phase == BaseGhost.Phase.GONE:
			return
		if bool(args[1]):
			g.capture_into(g.global_position)
		else:
			g.banish())
	net.on_request(&"ghost_hit", _on_ghost_hit)
	net.on_request(&"ghost_drain", func(args: Array, from: int) -> void:
		# A beam's hits summed: the energy back into a ratio.
		var row := args.duplicate()
		row[3] = float(args[3]) / float(args[1]) if float(args[1]) > 0.0 else 0.0
		_on_ghost_hit(row, from))
	net.on_request(&"guard_pull", _on_guard_pull)
	net.on_stream(GHOST_STREAM, _on_ghost_snapshot)
	net.joined.connect(_catch_up_ghosts)


func _mark(gid: int, phase: int) -> void:
	var k := "mghost/%d" % gid
	var v: Variant = net.state.get_value(k)
	if v is Array:
		net.state.set_value(k, [v[0], phase])


## Client: a ghost the host made, from its spec, with no mind: it is drawn.
func _copy_ghost(gid: int, spec: Dictionary, at: Vector3) -> BaseGhost:
	var g: BaseGhost
	if spec.has("free"):
		g = _free_ghost(StringName(spec.free), Vector3(at.x, 0.0, at.z), int(spec.get("seed", 0)), gid)
	else:
		g = stand.make_copy(spec)
		if g == null:
			return null
		add_child(g)
		g.global_position = at
		_pay_on(g)
		_register(g, {}, gid)
	copies_made += 1
	return g


## A joiner: the ghosts made before it came, in their phases.
func _catch_up_ghosts() -> void:
	for key in net.state.keys_under("mghost/"):
		var gid := int(String(key).get_slice("/", 1))
		var v: Array = net.state.get_value(key)
		if ghost(gid) == null and int(v[1]) < 2:
			var g := _copy_ghost(gid, v[0], Vector3.ZERO)
			if g != null and int(v[1]) == 1:
				g.break_shell()


## Any hit on a ghost (DamageSystem's `takes_packet`): whose it was (the gun's
## or beam's player) is kept for the payout. On the host it lands at once; a
## client sends it to the host.
func ask_hit(g: BaseGhost, packet: DamagePacket) -> DamageSystem.DamageResult:
	var pid := players.pid_of_source(packet.source) if players != null else my_pid
	if pid < 0:
		pid = my_pid
	var gid := int(g.get_meta(&"gid", -1))
	if director.is_host:
		_hitter[gid] = pid
		return g.take_packet(packet)
	var el: StringName = packet.element.id if packet.element != null else &""
	var dir := -cam.global_transform.basis.z if cam != null else Vector3.ZERO
	var row := [gid, packet.amount, el, packet.element_ratio,
			packet.crit, packet.crit_multiplier, packet.melee, dir, pid]
	if packet.has_meta(&"beam"):
		# A beam hits every tick: summed and sent ~10 times a second (EstateNet.md 8.3).
		var drain := row.duplicate()
		drain[3] = packet.amount * packet.element_ratio      # energy, summed beside the total
		net.ask_merged(&"ghost_drain", drain, [row[0], el, pid], [1, 3])
	else:
		net.ask(&"ghost_hit", row)
	g.react_to_hit(dir, 0.6)
	return DamageSystem.DamageResult.new()


## Host: a client's beam pulled a guard (its pull since the last send, summed).
func _on_guard_pull(args: Array, from: int) -> void:
	var g := ghost(int(args[0])) as GuardianSpirit
	if g == null:
		return
	_pulled_at[from] = EstateNet.clock()
	g.apply_pull(args[2], float(args[1]), 0.0)


## Host: a player's hit, as their machine saw it.
func _on_ghost_hit(args: Array, from: int) -> void:
	var gid := int(args[0])
	var g := ghost(gid)
	if g == null or g.phase == BaseGhost.Phase.GONE:
		return
	var pid := int(args[8])
	_hitter[gid] = pid if EstatePlayers.peer_of(pid) == from else EstatePlayers.pid_of(from, 0)
	var p := DamagePacket.new()
	p.amount = float(args[1])
	if StringName(args[2]) == plasma.id:
		p.element = plasma
		p.element_ratio = float(args[3])
	p.crit = bool(args[4])
	p.crit_multiplier = float(args[5])
	p.melee = bool(args[6])
	g.take_packet(p)
	var dir: Vector3 = args[7]
	if dir != Vector3.ZERO:
		g.react_to_hit(dir, 1.0)


## Host: where every ghost is and how worn.
func _send_ghosts() -> void:
	var list: Array = []
	for gid in ghost_by_id.size():
		var g := ghost(gid)
		if g == null or g.phase == BaseGhost.Phase.GONE:
			continue
		list.append([gid, g.global_position, g.rotation.y,
				g.pool.get_layer_value(0) if g.pool != null else 0.0,
				g.pool.get_layer_value(1) if g.pool != null else 0.0])
	if not list.is_empty():
		net.stream(GHOST_STREAM, [EstateNet.clock(), list])


func _on_ghost_snapshot(_from: int, data: Variant) -> void:
	if director.is_host or not (data is Array):
		return
	snapshots_in += 1
	var stamp := float(data[0])
	for row in data[1]:
		var gid := int(row[0])
		var g := ghost(gid)
		if g == null:
			continue
		var track: EstateTrack = _tracks.get(gid)
		if track == null:
			track = EstateTrack.new()
			_tracks[gid] = track
		track.push(stamp, row[1], float(row[2]), EstateNet.clock())
		_mirror_pool(g, float(row[3]), float(row[4]))


## Client: the host's health numbers, without the signals (a break comes as
## its own command). The shell is kept above zero until then.
static func _mirror_pool(g: BaseGhost, shell: float, ecto: float) -> void:
	var pool := g.pool
	if pool == null or pool.layer_count() < 2 or g.phase == BaseGhost.Phase.GONE:
		return
	if g.phase == BaseGhost.Phase.POSSESSED:
		shell = maxf(shell, pool.layer_configs[0].max_value * 0.001)
	pool._current[0] = minf(shell, pool.layer_configs[0].max_value)
	pool._current[1] = maxf(minf(ecto, pool.layer_configs[1].max_value), 0.001)


func _draw_ghosts(delta: float) -> void:
	var now := EstateNet.clock()
	for gid in _tracks:
		var g := ghost(int(gid))
		var track: EstateTrack = _tracks[gid]
		if g == null or not track.has_samples() or g.phase == BaseGhost.Phase.GONE:
			continue
		var smp: Array = track.at(now, delta)
		g.global_position = smp[0]
		g.rotation.y = float(smp[1])


## The house's panels: House's shell and panels for the look, their state
## over the net (EstatePanelState.new(net), each panel added, attach).
func _build_panels() -> void:
	panel_state = EstatePanelState.new(net)
	var r := MissionHouse.panel_recipe()
	for m in EstateShell.panel_marks(r):
		panel_state.add(str(m.id), str(m.panel), str(m.get("starts", "intact")))
	panel_shell = EstateShell.new()
	panel_shell.name = "PanelShell"
	add_child(panel_shell)
	panel_shell.position = MissionHouse.shell_position(r)
	panel_shell.build_from(r)
	panels = EstatePanels.new()
	panel_shell.add_child(panels)
	var states := {}
	for id in panel_state.kinds:
		states[id] = panel_state.state_of(id)
	panels.setup(panel_shell, bricks, states)
	panel_state.attach(panels)
	panel_state.changed.connect(func(id: String, st: String) -> void:
		if id == MissionHouse.STAIR_ID:
			_show_stair()
		elif st == "broken":
			_say("glass bursts in -- board it up [E]", 2.5))


## A checkpoint loaded: each panel back to its state then (host).
func _panels_from_snapshot(want: Dictionary) -> void:
	if not director.is_host or panel_state == null:
		return
	for id in want:
		var to := str(want[id])
		var now := panel_state.state_of(id)
		if now == to:
			continue
		if to == "boarded" and now != "broken":
			panel_state.panel_set(id, "broken")
		panel_state.panel_set(id, to)


# --------------------------------------------------------------------------- the stands

func _build_stand() -> void:
	stand = HauntStand.new()
	stand.name = "Stand"
	stand.bricks = bricks
	stand.player_body = pawn.body
	stand.hurt_player = func(amount: float) -> float: return hurt_player(amount)
	stand.player_bodies = func() -> Array: return _alive_bodies()
	stand.hurt_body = func(b: Node3D, amount: float) -> float: return _ghost_damage(b, amount, &"energy")
	add_child(stand)
	stand.reported.connect(func(f: Dictionary) -> void: director.stand_set(f))
	stand.seal_hit.connect(func(amount: float) -> void: director.seal_hit(amount))
	stand.paid.connect(func(b: float, pl: float, g: BaseGhost) -> void:
		_pay(_by(g), b, pl, GOLD_PER_SPIRIT if pl > 0.0 else 0.0))
	stand.ghost_made.connect(func(g: BaseGhost, spec: Dictionary) -> void:
		_register(g, spec))
	stand.builder.built.connect(func(item: TDDamageable, id: StringName) -> void:
		if _restoring or not director.is_host:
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
	var plan := SpawnPlanner.load_plan(rounds_file)
	var party := maxi(players.all_pids().size(), 1)
	# The same tier, attempt and mission roll the same stand; a retry after a
	# wipe or a lost Seal rolls a new one (HauntRun.md 13.3).
	var attempt := int(s.stats.get("wipes", 0)) + int(s.stats.get("seals_lost", 0))
	var ctx := {"tier": int(s.get("tier", tier)), "party": party,
			"seed": hash([relic, int(s.get("tier", tier)), attempt]),
			"wave_size": EstateScaling.value("wave_size", party), "forced_mods": forced_mods}
	match director.act():
		MissionState.Act.HOLDOUT:
			if plan.has("holdout"):
				stand.begin_plan("holdout", _lanes("holdout"), plan.holdout, ctx,
						MissionHouse.FRAME, float(s.seal.health), float(s.seal.max))
			else:
				stand.begin("holdout", _lanes("holdout"), HauntStand.holdout_rounds(),
						MissionHouse.FRAME, float(s.seal.health), float(s.seal.max))
			_fresh_stand_extras()
		MissionState.Act.DEFENSE:
			var from := 0
			if String(s.stand.kind) == "defense" and int(s.stand.round) >= 0:
				from = int(s.stand.round) + (1 if String(s.stand.phase) == "cleared" else 0)
			director.seal_set_on_portal(MissionHouse.PORTAL)
			if plan.has("defense"):
				stand.begin_plan("defense", _lanes("defense"), plan.defense, ctx,
						MissionHouse.PORTAL, float(s.seal.health), float(s.seal.max), from)
			else:
				stand.begin("defense", _lanes("defense"), HauntStand.defense_rounds(),
						MissionHouse.PORTAL, float(s.seal.health), float(s.seal.max), from)
			if from == 0:
				_fresh_stand_extras()


## A stand's own pool of emergency builds and its Seal pulse, fresh (13.7). A
## stand resumed from a checkpoint keeps what the checkpoint had.
func _fresh_stand_extras() -> void:
	var t := int(director.state.get("tier", tier))
	emergency_left = 0.0
	fast_votes.clear()
	director.stand_set({"emergency": EstateDifficulty.ivalue("emergency_free", t), "bought": 0,
			"emergency_on": false, "speed": 1.0, "pulsed": false})


# --------------------------------------------------------------------------- the difficulty's tools (13.3, 13.7)

## Any player: start an emergency build (a request; the host decides). If none
## is left and the tier allows buying, the asker buys one for plasma.
func ask_emergency(pid: int) -> void:
	if director.is_host:
		emergency_for(pid)
	else:
		net.ask(&"mission_emergency", [pid])


## Host: 15 s of slow motion, weapons locked, build mode, full refunds.
func emergency_for(pid: int) -> bool:
	var st: Dictionary = director.state.stand
	if not stand.is_running() or bool(st.get("emergency_on", false)):
		return false
	if String(st.get("phase", "")) != "combat":
		_say("an emergency build is for a fight, not a build phase", 2.0)
		return false
	var left := int(st.get("emergency", 0))
	var bought := int(st.get("bought", 0))
	if left <= 0:
		if EstateDifficulty.ivalue("emergency_buy", int(director.state.get("tier", tier))) <= 0:
			_say("no emergency builds left (none to buy on this tier)", 2.5)
			return false
		var price := emergency_price(bought)
		if wallets.get_value(pid, wallets.plasma_field()) < price:
			_say("an emergency build costs %d plasma" % roundi(price), 2.5)
			return false
		wallets.add(pid, wallets.plasma_field(), -price)
		bought += 1
		left += 1
	emergency_left = EMERGENCY_SECONDS
	_refund_was = stand.builder.refund_fraction
	stand.builder.refund_fraction = 1.0
	director.stand_set({"emergency": left - 1, "bought": bought, "emergency_on": true})
	return true


## What the next bought emergency build costs (doubling).
func emergency_price(bought: int) -> float:
	return EMERGENCY_PRICE * pow(2.0, float(bought))


func _end_emergency() -> void:
	emergency_left = 0.0
	stand.builder.refund_fraction = _refund_was
	if bool(director.state.stand.get("emergency_on", false)):
		director.stand_set({"emergency_on": false})


## Any player: ask for fast forward, or take the ask back. On when every
## player asks (solo: at once).
func ask_fast(pid: int, on: bool) -> void:
	if director.is_host:
		fast_for(pid, on)
	else:
		net.ask(&"mission_fast", [pid, on])


func fast_for(pid: int, on: bool) -> void:
	if on:
		fast_votes[pid] = true
	else:
		fast_votes.erase(pid)
	var all_ask := not players.all_pids().is_empty()
	for p in players.all_pids():
		if not fast_votes.has(p):
			all_ask = false
	var want := FAST_SCALE if all_ask else 1.0
	if stand.is_running() and not is_equal_approx(float(director.state.stand.get("speed", 1.0)), want):
		director.stand_set({"speed": want})
	if on and not all_ask:
		_say("fast forward when every player asks (%d/%d)" % [fast_votes.size(), players.all_pids().size()], 2.5)


## Any player: send the next wave now (Enter in combat).
func ask_call_early(pid: int) -> void:
	if director.is_host:
		call_early_for(pid)
	else:
		net.ask(&"mission_call", [pid])


func call_early_for(pid: int) -> bool:
	if not stand.is_running():
		return false
	var in_combat := String(director.state.stand.get("phase", "")) == "combat"
	if not stand.call_early():
		return false
	if in_combat:
		calls_early += 1
		wallets.add(pid, wallets.bricks_field(), CALL_EARLY_BONUS)
		_say("the next wave is called early (+%d bricks)" % roundi(CALL_EARLY_BONUS), 2.0)
	return true


## Host: the Seal's one pulse in a stand when it falls under PULSE_AT.
func _maybe_pulse() -> void:
	if not director.is_host or not stand.is_running():
		return
	var st: Dictionary = director.state.stand
	var sm := maxf(float(director.state.seal.max), 1.0)
	if bool(st.get("pulsed", true)) or float(director.state.seal.health) / sm >= PULSE_AT \
			or float(director.state.seal.health) <= 0.0:
		return
	pulses += 1
	director.stand_set({"pulsed": true})
	_say("THE SEAL PULSES", 2.5)
	for g in stand.live_ghosts():
		var bg := g as BaseGhost
		var away := bg.global_position - stand.seal_at
		away.y = 0.0
		if away.length() > PULSE_REACH:
			continue
		bg.global_position += away.normalized() * 2.5 if away.length() > 0.01 else Vector3.ZERO
		if bg.entity_time != null:
			bg.entity_time.set_source(&"pulse", 0.0)
			# By id, not the node: a lambda holding a ghost freed before the
			# timer fires is an engine error.
			var gid := bg.get_instance_id()
			get_tree().create_timer(PULSE_STUN).timeout.connect(func() -> void:
				var again := instance_from_id(gid) as BaseGhost
				if again != null and again.entity_time != null:
					again.entity_time.clear_source(&"pulse"))


## Every machine: the world's speed from the state (slow in an emergency
## build, fast forward, else 1), and the local player's lock in one.
func _apply_world_speed() -> void:
	var st: Dictionary = director.state.stand
	var on_stand := String(st.get("kind", "")) != ""
	var emergency := on_stand and bool(st.get("emergency_on", false))
	var want := 1.0
	if emergency:
		want = EMERGENCY_SCALE
	elif on_stand:
		want = float(st.get("speed", 1.0))
	EntityTime.world_scale = want
	if emergency and _section < 0 and not pawn.health.is_dead():
		_set_section(0)
		_say("EMERGENCY BUILD -- %d s: instant towers, full refunds" % roundi(EMERGENCY_SECONDS), 3.0)


func in_emergency() -> bool:
	return bool(director.state.stand.get("emergency_on", false)) and String(director.state.stand.get("kind", "")) != ""


# --------------------------------------------------------------------------- what the commands say


# --------------------------------------------------------------------------- what the commands say

## Every command, on every machine: what is drawn follows from it.
func _on_committed(c: Dictionary) -> void:
	match String(c.do):
		"piece", "seal", "restore":
			_show_seal()
		"door":
			_bar(String(c.id), not bool(c.open))
		"rebuild":
			_show_stair()
		"pace":
			music.cue_pace(int(c.pace))
		"seal_hit":
			if director.is_host:
				_maybe_pulse()
		"tower":
			if not director.is_host:
				_tower_on_client(c)
		"checkpoint":
			_say("checkpoint %s" % String(c.id).to_upper(), 2.5)
		"up":
			if String(c.peer) == me:
				if String(c.get("by", "")) != "":
					pawn.health.reset()
					_say("revived", 2.0)
				else:
					_respawn()
		"down":
			if String(c.peer) == me and not bool(c.get("wipe", false)):
				_say("you are down -- %d lives left" % int(director.state.lives), 4.0)


## The act changed: the change is LOUD (HauntRun.md 10.8): lights, doors, the
## room's colour, a banner, a stinger and the mode's music (MissionMusic).
func _cue_act(act: int) -> void:
	var act_label := MissionState.act_name(act)
	cues.append(act_label)
	music.cue_act(act)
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
			if director.is_host:
				# The house sends its ghosts in through the glass.
				for wid in MissionHouse.WINDOWS:
					panel_state.panel_set(wid, "broken")
			_start_stand()
		MissionState.Act.DESCENT:
			stand.finish()
			_ambient(Color(0.9, 0.2, 0.2), 0.2)
			for id in rooms:
				for l in house.lights[id]:
					(l as OmniLight3D).light_color = Color(1.0, 0.25, 0.2)
					(l as OmniLight3D).light_energy = 0.3
			if director.is_host and String(director.state.seal.carrier) == "":
				director.seal_carry(_seal_setter())
			_say("THE HOUSE WAKES -- carry the Seal to the cellar", 5.0)
		MissionState.Act.DEFENSE:
			_ambient(Color(0.55, 0.3, 0.8), 0.3)
			_say("THE PORTAL -- set the Seal, build, hold", 5.0)
			_start_stand()
		MissionState.Act.WON:
			stand.finish()
			_ambient(Color(0.9, 0.85, 0.7), 0.6)
			unlocked_now = towers.mission_won(relic)
			towers.save()
			_say("THE PORTAL FOLDS SHUT -- the relic is contained (score %d)%s" % [roundi(
					wallets.get_value(my_pid, "score")),
					("  -- unlocked: %s" % unlocked_now) if unlocked_now != &"" else ""], 999.0)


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
	_wallets_from_snapshot(director.state.get("extra", {}))
	_panels_from_snapshot((director.state.get("extra", {}) as Dictionary).get("panels", {}))
	_show_stair()
	_rooms_from_state()
	_show_wallet()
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
	var bar_basis := Basis(along, Vector3.UP, along.cross(Vector3.UP))
	var r := HauntRoom._bar_recipe(float(d.width))
	_bars[id] = bricks.lay(r, Transform3D(bar_basis, d.at))


func _exit_tree() -> void:
	# The world speed is a static: a scene that leaves mid-emergency must not
	# leave the next one slowed.
	EntityTime.world_scale = 1.0
	for id in _bars.keys():
		_bar(id, false)
	if not _stair_laid.is_empty():
		PhysicsServer3D.free_rid(_stair_laid.body)
		_stair_laid = {}


func door_shut(id: String) -> bool:
	return _bars.has(id)


# --------------------------------------------------------------------------- wallets and builds

## The builder's balances show this machine's player's flashback pools.
func _show_wallet() -> void:
	stand.builder.set_balance(TDBuilder.MAIN, wallets.get_value(my_pid, wallets.bricks_field()))
	stand.builder.set_balance(StandTowers.PLASMA, wallets.get_value(my_pid, wallets.plasma_field()))


## A checkpoint loaded: each player's pools and score back to what they were.
func _wallets_from_snapshot(extra: Dictionary) -> void:
	if not director.is_host:
		return
	for key in extra:
		if key == "panels":
			continue
		var pid := int(key)
		var was: Dictionary = extra[key]
		for f in [wallets.bricks_field(), wallets.plasma_field(), "score"]:
			var d := float(was.get(f, 0.0)) - wallets.get_value(pid, f)
			if absf(d) > 0.0001:
				wallets.add(pid, f, d)


## Who carries the Seal down: whoever set the last piece (the first player).
func _seal_setter() -> String:
	for pid in players.all_pids():
		if not bool(director.state.players.get(str(pid), {}).get("down", false)):
			return str(pid)
	return me


func _ask_build(kind: StringName, at: Vector3, yaw: float) -> void:
	if director.is_host:
		build_for(my_pid, kind, at, yaw)
	else:
		net.ask(&"mission_build", [my_pid, String(kind), at, yaw])


## Host: player `pid` builds `kind` at `at`, facing `yaw`, from their own
## bricks or plasma (the builder runs on their balance for the moment).
func build_for(pid: int, kind: StringName, at: Vector3, yaw: float) -> TDDamageable:
	var b := stand.builder
	if not stand.is_running():
		return null
	if not kind in loadout_of(pid):
		_say("%s is not in your loadout" % kind, 2.0)
		return null
	if stand.field.blockers().size() >= build_limit():
		_say("the build limit: %d towers in this stand" % build_limit(), 2.5)
		return null
	var before_b := wallets.get_value(pid, wallets.bricks_field())
	var before_p := wallets.get_value(pid, wallets.plasma_field())
	b.set_balance(TDBuilder.MAIN, before_b)
	b.set_balance(StandTowers.PLASMA, before_p)
	for k in b.catalog().size():
		if b.entry(k).get("id") == kind:
			b.select(k)
	b.cancel()
	var item := b.place(at)
	if item == null and b.is_aiming():
		b.aim_pending(Vector3(sin(yaw), 0.0, cos(yaw)))
		item = b.confirm()
	_charge(pid, before_b, before_p)
	return item


## Host: refund or upgrade the tower `tid` for player `pid`.
func tower_op(pid: int, op: String, tid: String) -> void:
	var item: TDDamageable = null
	for t in stand.field.blockers():
		if is_instance_valid(t) and String(t.get_meta(&"tower_id", "")) == tid:
			item = t
	if item == null:
		return
	var before_b := wallets.get_value(pid, wallets.bricks_field())
	var before_p := wallets.get_value(pid, wallets.plasma_field())
	stand.builder.set_balance(TDBuilder.MAIN, before_b)
	stand.builder.set_balance(StandTowers.PLASMA, before_p)
	match op:
		"refund":
			stand.builder.refund(item)
			director.tower_remove(tid)
		"upgrade":
			stand.builder.upgrade(item)
	_charge(pid, before_b, before_p)


func _charge(pid: int, before_b: float, before_p: float) -> void:
	var db := stand.builder.balance(TDBuilder.MAIN) - before_b
	var dp := stand.builder.balance(StandTowers.PLASMA) - before_p
	if absf(db) > 0.0001:
		wallets.add(pid, wallets.bricks_field(), db)
	if absf(dp) > 0.0001:
		wallets.add(pid, wallets.plasma_field(), dp)
	_show_wallet()


## How many towers a stand may hold (HauntRun 10.5's build limit, like
## Dungeon Defenders' defense units): more per player. To tune.
func build_limit() -> int:
	var n := maxi(players.all_pids().size(), 1)
	return EstateScaling.ivalue("tower_cap_per_player", n) * n


## Player `pid`'s loadout (what they brought), as every machine has it.
func loadout_of(pid: int) -> Array:
	var l: Variant = net.state.get_value("loadout/%d" % pid)
	if l is Array:
		return (l as Array).map(func(x) -> StringName: return StringName(x))
	return towers.loadout if pid == my_pid else EstateTowers.FIRST


## This machine's loadout to everyone (a command a client may send as is).
func _send_loadout() -> void:
	towers.save()
	net.act(&"mission_loadout", [my_pid, towers.loadout.map(func(x: StringName) -> String: return String(x))])


## Host: player `pid` repairs tower `tid` from their own bricks.
func repair_for(pid: int, tid: String) -> bool:
	for t in stand.field.blockers():
		if not is_instance_valid(t) or String(t.get_meta(&"tower_id", "")) != tid:
			continue
		if t.health_fraction() >= 0.999:
			return false
		var kind := _kind_of(tid)
		var cost := StandTowers.repair_cost(t, kind)
		if not wallets.spend(pid, wallets.bricks_field(), cost):
			_say("not enough bricks to repair (%d)" % ceili(cost), 2.0)
			return false
		stand.towers.repair(t, kind)
		_say("repaired (%d bricks)" % roundi(cost), 1.5)
		return true
	return false


func _kind_of(tid: String) -> StringName:
	for t in director.state.towers:
		if String(t.id) == tid:
			return StringName(t.kind)
	return &""


## A client draws the host's towers from the commands.
func _tower_on_client(c: Dictionary) -> void:
	match String(c.op):
		"add":
			_place_free(StringName(c.get("kind", "")), MissionState.vec(c.get("at", [0, 0, 0])),
					float(c.get("yaw", 0.0)), String(c.id))
		"remove":
			for t in stand.field.blockers():
				if is_instance_valid(t) and String(t.get_meta(&"tower_id", "")) == String(c.id):
					t.queue_free()


# --------------------------------------------------------------------------- frame

func _physics_process(delta: float) -> void:
	_frame += 1
	if director.is_host:
		if _frame % maxi(roundi(Engine.physics_ticks_per_second / GHOST_HZ), 1) == 0 \
				and net.peers().size() > 1:
			_send_ghosts()
	else:
		_draw_ghosts(delta)
	if director.is_host:
		# Each player's beam burns their own plasma (EstateWallets), on the host.
		for pid in players.all_pids():
			if players.flags_of(pid) & EstatePlayers.BEAM:
				var cost := minf(BEAM_PLASMA_PER_SECOND * delta,
						wallets.get_value(pid, wallets.plasma_field()))
				if cost > 0.0:
					wallets.add(pid, wallets.plasma_field(), -cost)
		_tug_guards(delta)


func _process(_delta: float) -> void:
	if director.is_host and emergency_left > 0.0:
		emergency_left -= _delta
		if emergency_left <= 0.0 or not stand.is_running():
			_end_emergency()
	_apply_world_speed()
	_show_wallet()
	_check_players()
	_legs()
	# E held at the rebuild spot lays a brick every REBUILD_EVERY s.
	if Input.is_physical_key_pressed(KEY_E) and not pawn.health.is_dead() \
			and _flat(pawn.body.global_position, MissionHouse.STAIR_CENTRE) <= MissionHouse.STAIR_REACH:
		_e_held += _delta
		if _e_held >= REBUILD_EVERY:
			_e_held = 0.0
			press_interact()
	else:
		_e_held = 0.0
	if Input.is_physical_key_pressed(KEY_H) and stand.is_running() and not pawn.health.is_dead():
		_h_held += _delta
		if _h_held >= REPAIR_EVERY:
			_h_held = 0.0
			var item := aimed_tower()
			if item == null:
				_say("look at a tower to mend it", 1.5)
			elif item.health_fraction() >= 0.999:
				_say("that tower is whole", 1.5)
			else:
				var tid := String(item.get_meta(&"tower_id", ""))
				var cost := StandTowers.repair_cost(item, _kind_of(tid))
				if wallets.get_value(my_pid, wallets.bricks_field()) < cost:
					# Said here: the host's refusal would be said on the host's screen.
					_say("not enough bricks to mend it (%d)" % ceili(cost), 1.5)
				elif director.is_host:
					repair_for(my_pid, tid)
				else:
					net.ask(&"mission_repair", [my_pid, tid])
	else:
		_h_held = 0.0
	var on := beam_forced or (_section < 0 and not pawn.health.is_dead() and not in_emergency()
			and _armed() and Input.is_physical_key_pressed(BEAM_KEY))
	if on and wallets.get_value(my_pid, wallets.plasma_field()) <= 0.0:
		on = false
	tool.press(on)      # not beam.set_active: an escaped guard's lockout holds the beam off
	player.hold_fire = on or _section >= 0 or in_emergency() or not _armed()
	player.hold_aim = on or _section >= 0 or in_emergency()
	if _section >= 0:
		var at := _aim_ground()
		if stand.builder.is_aiming():
			var f := -cam.global_transform.basis.z
			stand.builder.aim_pending(Vector3(f.x, 0.0, f.z).normalized())
		elif at != Vector3.INF:
			stand.builder.update_preview(at)
	_update_hud()


## The tower this machine's player looks at (H mends it, U upgrades it, a
## right click in build mode scraps it): the nearest whose post (its foot up
## to TOWER_AIM_TOP) the aim passes within TOWER_AIM_RADIUS of, in reach;
## else the one by the spot on the floor the aim hits. (By the floor alone,
## aiming at a tower's body found nothing: the ray hits the floor behind it.)
func aimed_tower() -> TDDamageable:
	if cam == null or stand == null or stand.field == null:
		return null
	var from := cam.global_position
	var dir := -cam.global_transform.basis.z
	var best: TDDamageable = null
	var best_t := TOWER_AIM_REACH
	for b in stand.field.blockers():
		if not is_instance_valid(b) or not (b is TDDamageable) or not b.has_meta(&"td_cost") \
				or (b as TDDamageable).is_destroyed():
			continue
		var foot := (b as Node3D).global_position
		# The nearest point of the ray to the post: along the post, then along the ray.
		for k in 6:
			var q := foot + Vector3.UP * (TOWER_AIM_TOP * k / 5.0)
			var t := (q - from).dot(dir)
			if t <= 0.0 or t >= best_t:
				continue
			if (from + dir * t).distance_to(q) <= TOWER_AIM_RADIUS:
				best_t = t
				best = b
				break
	if best == null:
		var at := _aim_ground()
		best = stand.builder.item_at(at, 2.5) if at != Vector3.INF else null
	return best


func _aim_ground() -> Vector3:
	var from := cam.global_position
	var to := from - cam.global_transform.basis.z * BUILD_REACH
	var q := PhysicsRayQueryParameters3D.create(from, to, Layers.WORLD)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit["position"] if not hit.is_empty() else Vector3.INF


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).physical_keycode:
			KEY_P:
				if played_alone():
					get_tree().reload_current_scene()
			KEY_E:
				press_interact()
			KEY_M:
				map.visible = not map.visible
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
				# The loadout, picked before the first stand (HauntRun.md 8.3).
				if director.act() <= MissionState.Act.EXPLORE and not stand.is_running():
					var i := int((event as InputEventKey).physical_keycode - KEY_1)
					if i < towers.unlocked.size():
						if towers.toggle(towers.unlocked[i]):
							_send_loadout()
			KEY_B:
				if stand.is_running():
					_set_section(_section + 1 if _section + 1 < SECTIONS.size() else -1)
			KEY_ENTER, KEY_KP_ENTER:
				# A build phase ends early; in a fight, the next wave comes now.
				if String(director.state.stand.get("kind", "")) != "":
					ask_call_early(my_pid)
			EMERGENCY_KEY:
				if String(director.state.stand.get("kind", "")) != "":
					ask_emergency(my_pid)
			FAST_KEY:
				if String(director.state.stand.get("kind", "")) != "":
					ask_fast(my_pid, float(director.state.stand.get("speed", 1.0)) <= 1.0)
			KEY_U:
				var item := aimed_tower()
				if item != null:
					_ask_tower("upgrade", item)
	elif event is InputEventMouseButton and event.pressed and _section >= 0:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var b := stand.builder
			var kind: StringName = b.selected().get("id", &"")
			if b.is_aiming():
				var pos := b.pending_position()
				var yaw := b.pending_yaw()
				b.cancel()
				_ask_build(kind, pos, yaw)
			else:
				var at := _aim_ground()
				if at == Vector3.INF:
					return
				if bool(b.selected().get("rotatable", false)):
					b.place(at)          # starts aiming; the click after builds
				else:
					_ask_build(kind, at, 0.0)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			var item := aimed_tower()
			if item != null:
				_ask_tower("refund", item)
		elif mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_pick(_picked[_section] + (1 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1))


func _ask_tower(op: String, item: TDDamageable) -> void:
	var tid := String(item.get_meta(&"tower_id", ""))
	if director.is_host:
		tower_op(my_pid, op, tid)
	else:
		net.ask(&"mission_tower", [my_pid, op, tid])


func _set_section(i: int) -> void:
	_section = i
	stand.builder.cancel()
	stand.builder.clear_preview()
	if i >= 0:
		_pick(_picked[i])
	else:
		_say("build mode off", 1.5)


func _pick(n: int) -> void:
	var ids: Array = SECTIONS[_section].ids.filter(func(id: StringName) -> bool:
		return id in loadout_of(my_pid))
	if ids.is_empty():
		_say("nothing of this kind in your loadout", 2.0)
		return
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
	map = MissionMap.new()
	map.name = "Map"
	map.house = house
	map.director = director
	map.bodies = func() -> Array: return players.bodies()
	map.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	map.custom_minimum_size = Vector2(360, 540)
	map.size = Vector2(360, 540)
	map.position = Vector2(40, 60)
	map.visible = false
	layer.add_child(map)


func _update_hud() -> void:
	var s := director.state
	var lines := PackedStringArray()
	var mode_name: String = ["RUSH", "EXPLORE", "STAND", ""][director.mode()]
	var pace := (" (%s)" % MissionState.PACE_NAMES[int(s.pace)]) if director.mode() == MissionState.Mode.RUSH else ""
	lines.append("%s -- %s%s%s" % [MissionState.act_name(int(s.act)).to_upper(), mode_name, pace,
			"  RESTLESS" if s.restless else ""])
	lines.append("%s    Lives %d    checkpoint %s" % [EstateDifficulty.tier_name(int(s.get("tier", tier))).to_upper(),
			int(s.lives), String(s.checkpoint).to_upper()])
	lines.append("Seal pieces %d/3 found, %d set" % [MissionState.pieces_found(s),
			MissionState.pieces_in(s, MissionState.IN_FRAME)])
	if director.act() == MissionState.Act.HOLDOUT:
		lines.append("Assembly %d%%   Seal %d" % [roundi(director.fill_now("assembly") * 100.0), roundi(float(s.seal.health))])
	elif director.act() == MissionState.Act.DEFENSE:
		lines.append("Round %d/%d %s   Charge %d%%   Seal %d" % [int(s.stand.round) + 1,
				int(s.stand.get("rounds", 4)), String(s.stand.phase), roundi(director.fill_now("charge") * 100.0),
				roundi(float(s.seal.health))])
	if String(s.stand.kind) != "" and String(s.stand.phase) == "build":
		lines.append("Next: " + wave_preview())
	if String(s.stand.kind) != "":
		var em := "EMERGENCY BUILD" if in_emergency() else "emergency builds %d [X]" % int(s.stand.get("emergency", 0))
		var sp := "  FAST" if float(s.stand.get("speed", 1.0)) > 1.0 else ""
		lines.append("%s%s   [Y] fast forward   [Enter] call early" % [em, sp])
	if director.act() <= MissionState.Act.EXPLORE:
		lines.append("Loadout (%d slots, keys 1-%d): %s" % [towers.slots(), towers.unlocked.size(),
				", ".join(towers.loadout.map(func(x: StringName) -> String: return String(x)))])
	lines.append("Bricks %d    Plasma %d    Score %d" % [
			roundi(wallets.get_value(my_pid, wallets.bricks_field())),
			roundi(wallets.get_value(my_pid, wallets.plasma_field())),
			roundi(wallets.get_value(my_pid, "score"))])
	var aimed := tower_hint()
	if aimed != "":
		lines.append(aimed)
	lines.append("[E] interact   [F] beam%s%s" % ["   [B] build  [Enter] send wave" if stand.is_running() else "",
			"   [P] restart" if played_alone() else ""])
	_hud.text = "\n".join(lines)
	_banner.text = _event if Time.get_ticks_msec() / 1000.0 < _event_until else ""
	# The Screamer's wail scrambles the HUD while it lasts.
	var shake := EstateNet.clock() < _distort_until
	_hud.position.x = _rng.randf_range(-14.0, 14.0) if shake else 0.0
	_hud.modulate.a = _rng.randf_range(0.3, 1.0) if shake else 1.0


## What the tower looked at needs, for the HUD ("" for none, or whole).
func tower_hint() -> String:
	if not stand.is_running():
		return ""
	var t := aimed_tower()
	if t == null or t.health_fraction() >= 0.999:
		return ""
	var cost := StandTowers.repair_cost(t, _kind_of(String(t.get_meta(&"tower_id", ""))))
	return "This tower: %d%% -- hold [H] to mend it (%d bricks)" % [roundi(t.health_fraction() * 100.0), ceili(cost)]


## Is this scene played on its own (a test), not in a game from the menu
## (MissionRun)? Only then does P restart it: a reload in a game would make a
## mission cut off from the team, its net and the way back to the hub.
func played_alone() -> bool:
	return get_tree().root.get_node_or_null(NodePath(MissionRun.NAME)) == null


## The round coming, by lane (HauntRun.md 10.5's wave preview): what comes
## and down which way, as Plants vs. Zombies shows it.
func wave_preview() -> String:
	# The host's roll, from the state, on every machine (HauntRun.md 13.3).
	var rolled := String(director.state.stand.get("preview", ""))
	if rolled != "":
		return rolled
	var spec := stand.waves.current_spec()
	if spec == null:
		return ""
	var by_lane := {}
	for g in spec.groups:
		if g == null:
			continue
		var kinds: Array = []
		for e in g.entries:
			kinds.append(String(e.kind))
		var line: Array = by_lane.get(String(g.door_id), [0, {}])
		line[0] = int(line[0]) + g.count.y
		for k in kinds:
			line[1][k] = true
		by_lane[String(g.door_id)] = line
	var parts: Array = []
	for lane in by_lane:
		parts.append("%s %d (%s)" % [lane, int(by_lane[lane][0]), ", ".join((by_lane[lane][1] as Dictionary).keys())])
	return "  ".join(parts)


func _say(text: String, seconds := 3.0) -> void:
	_event = text
	_event_until = Time.get_ticks_msec() / 1000.0 + seconds
	if _gate:
		print("[mission] ", text)
