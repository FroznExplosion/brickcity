class_name HauntRoomScene
extends Node3D
## The first haunted room (scenes/estate/haunt_room.tscn, Docs/HauntRun.md 6 steps 1-2):
## a parlour off a dark hall, its furniture made of bricks, some of it possessed.
##
##     godot --path . res://scenes/estate/haunt_room.tscn
##     godot --headless --path . --fixed-fps 60 res://scenes/estate/haunt_room.tscn -- --gate
##
## The room is DORMANT (HauntRoom): the possessed chair, table and lamp sit still
## as furniture, and now and then one gives itself away with a jolt. Walking up to
## the piano (or hitting a resident) WAKES it: bricks slam across both doorways,
## the lights stutter, and every resident flies at the player (GhostBehavior,
## FREE_ROAM: hit once and scatter). The gun breaks the furniture (WornBuild: bricks
## fly off as the object is worn down, and it falls apart into rubble that stays),
## the plasma beam on F burns the spirit that comes out (it only chips furniture,
## Docs/HauntRun.md 8.1). The last one put down CLEARS the room: the doors open and
## the lights come on.
##
## Each player's two purses, as in the defense (their flashback pools,
## EstateWallets): a broken piece of furniture pays its breaker bricks, a
## spirit put down pays plasma; the beam burns plasma while it is on.
##
## Keys: the player's own (move, fire, guns) . F (held) plasma beam . P restart (the scene played on its own; R reloads the gun).
##
## Co-op, 1-4 (Docs/EstateNet.md 6): `-- --host[=port]` hosts, `-- --join=address[:port]`
## joins; neither is solo, a host with no clients. The host runs the ghosts and
## decides the room, the purses and every break; clients draw the ghosts from
## snapshots and send their hits as requests. tools/probes/estate_net_probe.gd
## runs this scene as host + clients in one process.

const PLAYER_START := Vector3(0.0, 0.0, 7.0)
## The parlour: x -5..5, z -9..0; doorways in the south wall (to the hall) and
## the east wall.
const ROOM := AABB(Vector3(-5.0, 0.0, -9.0), Vector3(10.0, 3.2, 9.0))
const WALL := 0.3
const DOOR_WIDTH := 1.6
const DOOR_HEIGHT := 2.4
const BEAM_KEY := KEY_F
const BEAM_PLASMA_PER_SECOND := 6.0
const START_PLASMA := 60.0
const BRICKS_PER_SHELL := [6.0, 10.0, 18.0]
const PLASMA_PER_BURN := 12.0
const RESPAWN_AFTER := 4.0
## Ghost snapshots: host -> clients, unreliable.
const GHOST_HZ := 20.0
const GHOST_STREAM := &"ghosts"
## Gold (a score, in a flashback) for each spirit put down. To tune.
const GOLD_PER_SPIRIT := 5.0
## The lives pool this room starts with (HauntRun 8.2: solo three, to tune).
const START_LIVES := 3
## This room as a flashback, for the wallets' chest.
const RELIC := "haunt_room"

## The co-op link. Set before the scene enters the tree (a probe's loopback),
## else made from the command line (solo when nothing is asked).
var net: EstateNet
var players: EstatePlayers
## Scripted (a gate or a probe): no mouse, no autosave, the beam by beam_forced.
var scripted := false
## Ghosts by id: the same id names the same ghost on every machine (made in the
## same order from the same seed). null once gone.
var ghost_by_id: Array = []
var _tracks := {}         # ghost id -> EstateTrack (clients)
var wallets: EstateWallets
## This machine's first player's id (split screen adds more).
var my_pid := 0
var _hitter := {}         # host: ghost id -> pid of the last player to hit it
var _frame := 0

var bricks: DefenseBricks
var room: HauntRoom
var matrix: EffectivenessMatrix
var plasma: Element
var ghosts: Array[BaseGhost] = []
var worn := {}            # BaseGhost -> WornBuild
var cam: PlayerCamera
var pawn: Pawn
var player: PlayerController
var gun: GunController
var view: PlayerView
var kit: PlayerKit
var services: AIServices
var beam: VacuumBeam
var beam_forced := false
## This machine's player's purses (their flashback pools), read-only.
var purse_bricks: float:
	get:
		return wallets.get_value(my_pid, wallets.bricks_field()) if wallets != null else 0.0
var purse_plasma: float:
	get:
		return wallets.get_value(my_pid, wallets.plasma_field()) if wallets != null else 0.0
var beam_spent := 0.0
## For the gate: furthest any resident got outside the room while it was awake.
var worst_escape := 0.0

var _gate := false
var _rng := RandomNumberGenerator.new()
var _hud: Label
var _banner: Label
var _event := ""
var _event_until := 0.0


func _ready() -> void:
	_gate = "--gate" in OS.get_cmdline_user_args()
	var net_check := "--net-check" in OS.get_cmdline_user_args()
	scripted = scripted or _gate or net_check
	_rng.seed = 0x4A47
	_make_net()
	_build_world()
	_build_house()
	_build_player()
	_build_beam()
	_build_room()
	_build_players()
	_listen()
	_build_hud()
	if _gate:
		_run_gate.call_deferred()
	elif net_check:
		var c := EstateNetCheck.new()
		c.name = "NetCheck"
		c.scene = self
		add_child(c)


# --------------------------------------------------------------------------- net

func _make_net() -> void:
	if net == null:
		net = EstateNet.new()
		for a in OS.get_cmdline_user_args():
			if a == "--host" or a.begins_with("--host="):
				var port := int(a.get_slice("=", 1)) if "=" in a else EstateNet.DEFAULT_PORT
				var err := net.host(port)
				print("[haunt] hosting on %d: %s" % [port, error_string(err)])
			elif a.begins_with("--join="):
				var where := a.get_slice("=", 1)
				var port := int(where.get_slice(":", 1)) if ":" in where else EstateNet.DEFAULT_PORT
				var err := net.join(where.get_slice(":", 0), port)
				print("[haunt] joining %s: %s" % [where, error_string(err)])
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
	# One local player today; split screen registers more slots the same way.
	my_pid = players.add_local(0, pawn.body,
			func() -> Vector2:
				var a := cam.look_angles()
				return Vector2(pawn.body.global_rotation.y + a.y, a.x),
			func() -> int:
				return (EstatePlayers.BEAM if beam != null and beam.active else 0) \
						| (EstatePlayers.DOWN if pawn.health.is_dead() else 0),
			_hurt_local, [gun, beam])
	if net.decides():
		wallets.flashback_start(RELIC, 0.0, START_PLASMA, START_LIVES)
	room.players = func() -> Array:
		return players.bodies().filter(func(b: Node3D) -> bool:
			return not (b.has_method("is_dead") and b.is_dead()))


## The commands, requests and streams of this scene (Docs/EstateNet.md 6).
func _listen() -> void:
	net.handle(&"room_set", func(args: Array, _from: int) -> void:
		if String(args[0]) == String(room.name):
			room.apply_state(int(args[1]) as HauntRoom.State, String(args[2])))
	net.handle(&"room_tell", func(args: Array, _from: int) -> void:
		if String(args[0]) == String(room.name):
			room.apply_tell(ghost(int(args[1])), float(args[2])))
	net.handle(&"ghost_exposed", func(args: Array, _from: int) -> void:
		var id := int(args[0])
		net.state.set_value("ghost/%d" % id, 1)
		var g := ghost(id)
		if g != null and g.phase == BaseGhost.Phase.POSSESSED:
			g.break_shell())
	net.handle(&"ghost_gone", func(args: Array, _from: int) -> void:
		var id := int(args[0])
		net.state.set_value("ghost/%d" % id, 2)
		var g := ghost(id)
		if g != null and g.phase != BaseGhost.Phase.GONE:
			g.banish())
	net.on_request(&"ghost_hit", _on_ghost_hit)
	net.on_request(&"ghost_drain", func(args: Array, from: int) -> void:
		# A beam's hits summed: the energy back into a ratio.
		var row := args.duplicate()
		row[3] = float(args[3]) / float(args[1]) if float(args[1]) > 0.0 else 0.0
		_on_ghost_hit(row, from))
	net.on_request(&"player_down", func(args: Array, from: int) -> void:
		if EstatePlayers.peer_of(int(args[0])) == from:
			wallets.lose_life())
	net.on_stream(GHOST_STREAM, _on_ghost_snapshot)
	net.joined.connect(_catch_up)


## The ghost `id` names, or null if it is gone.
func ghost(id: int) -> BaseGhost:
	if id < 0 or id >= ghost_by_id.size():
		return null
	var g: Variant = ghost_by_id[id]
	if g == null or not is_instance_valid(g):
		return null
	return g as BaseGhost


func _id_of(g: BaseGhost) -> int:
	return ghost_by_id.find(g)


## A joiner: the host's state, all at once and quietly.
func _catch_up() -> void:
	var r: Variant = net.state.get_value("room/" + String(room.name))
	if r is Array:
		room.apply_state(int(r[0]) as HauntRoom.State, String(r[1]), true)
	for key in net.state.keys_under("ghost/"):
		var id := int(String(key).get_slice("/", 1))
		var g := ghost(id)
		if g == null:
			continue
		match int(net.state.get_value(key)):
			1:
				if g.phase == BaseGhost.Phase.POSSESSED:
					g.break_shell()
			2:
				ghosts.erase(g)
				ghost_by_id[id] = null
				g.queue_free()


## Host: a player's hit on a ghost, as their machine saw it.
func _on_ghost_hit(args: Array, from: int) -> void:
	var id := int(args[0])
	var g := ghost(id)
	if g == null or g.phase == BaseGhost.Phase.GONE:
		return
	var pid := int(args[8])
	_hitter[id] = pid if EstatePlayers.peer_of(pid) == from else EstatePlayers.pid_of(from, 0)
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


## Any hit on a ghost (DamageSystem's `takes_packet`): whose it was (the gun's
## or beam's player) is kept for the payout. On the host it lands at once; a
## client sends it to the host.
func _ask_hit(g: BaseGhost, packet: DamagePacket) -> DamageSystem.DamageResult:
	var pid := players.pid_of_source(packet.source) if players != null else my_pid
	if net.decides():
		_hitter[_id_of(g)] = pid
		return g.take_packet(packet)
	var el: StringName = packet.element.id if packet.element != null else &""
	var dir := Vector3.ZERO
	if cam != null:
		dir = -cam.global_transform.basis.z
	var row := [_id_of(g), packet.amount, el, packet.element_ratio,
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


## What a ghost hands DamageSystem instead of itself.
class HitProxy extends RefCounted:
	var scene: Object   # the HauntRoomScene; untyped, or the two classes cycle (exit crash)
	var g: BaseGhost

	func take_packet(packet: DamagePacket) -> DamageSystem.DamageResult:
		return scene.call(&"_ask_hit", g, packet)


## Host: where every ghost is and how worn, ~20 Hz.
func _send_ghosts() -> void:
	var list: Array = []
	for id in ghost_by_id.size():
		var g := ghost(id)
		if g == null or g.phase == BaseGhost.Phase.GONE:
			continue
		list.append([id, g.global_position, g.rotation.y,
				g.pool.get_layer_value(0) if g.pool != null else 0.0,
				g.pool.get_layer_value(1) if g.pool != null else 0.0])
	if not list.is_empty():
		net.stream(GHOST_STREAM, [EstateNet.clock(), list])


func _on_ghost_snapshot(_from: int, data: Variant) -> void:
	if net.decides() or not (data is Array):
		return
	var stamp := float(data[0])
	for row in data[1]:
		var id := int(row[0])
		var g := ghost(id)
		if g == null:
			continue
		var track: EstateTrack = _tracks.get(id)
		if track == null:
			track = EstateTrack.new()
			_tracks[id] = track
		track.push(stamp, row[1], float(row[2]), EstateNet.clock())
		_mirror_pool(g, float(row[3]), float(row[4]))


## Client: the host's health numbers, without the signals (a break comes as
## its own command, ghost_exposed). The shell is kept above zero until then.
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
	for id in _tracks:
		var g := ghost(int(id))
		var track: EstateTrack = _tracks[id]
		if g == null or not track.has_samples() or g.phase == BaseGhost.Phase.GONE:
			continue
		var s := track.at(now, delta)
		g.global_position = s[0]
		g.rotation.y = float(s[1])


## A player's purses, host only: the one place this scene changes them
## (Docs/Estate.md 9). The pools are the wallets' (flashback ones here).
func _pay(pid: int, bricks_paid: float, plasma_paid: float) -> void:
	if not net.decides():
		return
	wallets.add(pid, wallets.bricks_field(), bricks_paid)
	wallets.add(pid, wallets.plasma_field(), plasma_paid)


# --------------------------------------------------------------------------- world

func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.02, 0.02, 0.035)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.35, 0.38, 0.55)
	e.ambient_light_energy = 0.25
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	env.environment = e
	add_child(env)
	bricks = DefenseBricks.new()
	bricks.rubble_seconds = 600.0    # the house keeps its wreckage
	add_child(bricks)
	matrix = EffectivenessMatrix.new()
	matrix.table = {&"energy": {&"ectoplasm": 1.6, &"object": BaseGhost.PLASMA_ON_OBJECT}}
	plasma = Element.new()
	plasma.id = &"energy"
	plasma.display_name = "Plasma"
	plasma.color = DefenseLooks.as_brick(DefenseLooks.VIOLET)
	plasma.tuned_layer_type = BaseGhost.ECTOPLASM_LAYER


## The floor, the parlour's walls with their two doorways, a hall to the south.
func _build_house() -> void:
	var floor_col := DefenseLooks.as_brick(DefenseLooks.WARM_GREY)
	var wall_col := Color(0.42, 0.3, 0.36)
	_box(Vector3(0.0, -0.5, -2.0), Vector3(30.0, 1.0, 30.0), floor_col, "Floor")
	var lo := ROOM.position
	var hi := ROOM.end
	var h := ROOM.size.y
	var mid_x := (lo.x + hi.x) * 0.5
	var mid_z := (lo.z + hi.z) * 0.5
	# North wall, whole.
	_box(Vector3(mid_x, h * 0.5, lo.z), Vector3(ROOM.size.x + WALL, h, WALL), wall_col, "WallN")
	# West wall, whole.
	_box(Vector3(lo.x, h * 0.5, mid_z), Vector3(WALL, h, ROOM.size.z), wall_col, "WallW")
	# South wall: a doorway at x = 0.
	_wall_with_door(Vector3(lo.x, 0.0, hi.z), Vector3(hi.x, 0.0, hi.z), 0.0, wall_col, "WallS")
	# East wall: a doorway at z = -4.5.
	_wall_with_door(Vector3(hi.x, 0.0, lo.z), Vector3(hi.x, 0.0, hi.z), -4.5 - lo.z, wall_col, "WallE")
	# The hall: two walls south of the parlour, open at its far end.
	_box(Vector3(-2.0, h * 0.5, 4.5), Vector3(WALL, h, 9.0), wall_col, "HallW")
	_box(Vector3(2.0, h * 0.5, 4.5), Vector3(WALL, h, 9.0), wall_col, "HallE")
	var hall_light := OmniLight3D.new()
	hall_light.light_color = Color(0.7, 0.75, 1.0)
	hall_light.light_energy = 0.4
	hall_light.omni_range = 6.0
	add_child(hall_light)
	hall_light.position = Vector3(0.0, 2.6, 6.0)


## A wall from `a` to `b` (on the floor) with a doorway centred `at` metres
## along it (from `a`; 0 along an x-wall means its middle).
func _wall_with_door(a: Vector3, b: Vector3, at: float, col: Color, label: String) -> void:
	var h := ROOM.size.y
	var along := (b - a)
	var length := along.length()
	var dir := along / length
	var door_mid := at if at > 0.0 else length * 0.5
	var left := door_mid - DOOR_WIDTH * 0.5
	var right := length - (door_mid + DOOR_WIDTH * 0.5)
	var thick := Vector3(WALL, 0.0, WALL)
	var size_of := func(run_len: float, height: float) -> Vector3:
		return Vector3(absf(dir.x) * run_len, height, absf(dir.z) * run_len) + Vector3(thick.x * absf(dir.z), 0.0, thick.z * absf(dir.x))
	_box(a + dir * left * 0.5 + Vector3.UP * h * 0.5, size_of.call(left, h), col, label + "a")
	_box(b - dir * right * 0.5 + Vector3.UP * h * 0.5, size_of.call(right, h), col, label + "b")
	_box(a + dir * door_mid + Vector3.UP * (DOOR_HEIGHT + (h - DOOR_HEIGHT) * 0.5),
			size_of.call(DOOR_WIDTH, h - DOOR_HEIGHT), col, label + "top")


func _box(centre: Vector3, size: Vector3, col: Color, label: String) -> void:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.85
	mi.material_override = m
	body.add_child(mi)
	add_child(body)
	body.position = centre


# --------------------------------------------------------------------------- the room

func _build_room() -> void:
	room = HauntRoom.new()
	room.name = "Parlour"
	room.bounds = ROOM
	room.bricks = bricks
	room.net = net
	room.doors = [
		{"at": Vector3(0.0, 0.0, ROOM.end.z), "along": Vector3.RIGHT, "width": DOOR_WIDTH + 0.4},
		{"at": Vector3(ROOM.end.x, 0.0, -4.5), "along": Vector3.BACK, "width": DOOR_WIDTH + 0.4},
	]
	add_child(room)
	for at in [Vector3(-2.5, 2.8, -3.0), Vector3(2.5, 2.8, -6.5)]:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.85, 0.6)
		l.omni_range = 8.0
		l.shadow_enabled = true
		add_child(l)
		l.position = at
		room.add_light(l)
	# Plain furniture: laid, standing, not possessed.
	_lay_still(&"bookcase", Vector3(-4.3, 0.0, -5.5), PI * 0.5)
	_lay_still(&"piano", Vector3(1.5, 0.0, -8.4), 0.0)
	room.add_trigger(Vector3(1.5, 0.0, -7.6), 1.4, "the piano was touched")
	# The residents.
	_resident(&"chair", BaseGhost.Archetype.MELEE, Vector3(-2.5, 0.0, -2.5))
	_resident(&"table", BaseGhost.Archetype.MELEE, Vector3(0.5, 0.0, -4.5))
	_resident(&"lamp", BaseGhost.Archetype.EXPLODER, Vector3(3.8, 0.0, -1.5))
	room.woke.connect(func(why: String) -> void: _say("THE ROOM WAKES -- %s" % why))
	room.cleared.connect(func() -> void: _say("the room is quiet -- the lights come on"))


func _lay_still(id: StringName, at: Vector3, yaw: float) -> void:
	bricks.lay(HauntFurniture.recipe(id), Transform3D(Basis(Vector3.UP, yaw), at))


## A possessed piece of furniture, standing where it would stand.
func _resident(id: StringName, kind: BaseGhost.Archetype, at: Vector3) -> BaseGhost:
	var made := WornBuild.prop_for(bricks, id, _rng.randi())
	if made.is_empty():
		return null
	var g := BaseGhost.new()
	g.name = "Haunted%s" % String(id).capitalize()
	g.matrix = matrix
	g.collision_layer = Layers.PAWN     # the gun hits it, the player walks through
	g.collision_mask = 0
	g.archetype = kind
	g.configure(made.prop)
	var w: WornBuild = made.worn
	g.add_child(w)
	add_child(g)
	g.global_position = at + Vector3.UP * w.half_height
	g.rotation.y = _rng.randf() * TAU
	var b := GhostBehavior.new()
	b.name = "GhostBehavior"
	b.ghost = g
	b.mode = GhostBehavior.Mode.FREE_ROAM
	b.player = pawn.body
	b.target_source = func() -> Array:
		return players.puppets.values() if players != null else []
	b.damage_sink = _ghost_damage
	b.rng = _rng
	b.attack_damage = 10.0
	g.add_child(b)
	var gid := ghost_by_id.size()
	ghost_by_id.append(g)
	if not net.decides():
		# A client's ghost is drawn from the host's snapshots: no mind of its own.
		b.process_mode = Node.PROCESS_MODE_DISABLED
	# Every hit on it goes through the scene: whose it was, and on a client a
	# request to the host.
	var proxy := HitProxy.new()
	proxy.scene = self
	proxy.g = g
	g.set_meta(&"takes_packet", proxy)
	g.exposed.connect(func(_at: Vector3) -> void:
		if net.decides():
			net.act(&"ghost_exposed", [gid])
			_pay(int(_hitter.get(gid, my_pid)), BRICKS_PER_SHELL[int(made.prop.weight)], 0.0))
	g.banished.connect(func(_at: Vector3) -> void:
		if net.decides():
			net.act(&"ghost_gone", [gid])
			var by := int(_hitter.get(gid, my_pid))
			_pay(by, 0.0, PLASMA_PER_BURN)
			wallets.earn_gold(by, GOLD_PER_SPIRIT)
		ghosts.erase(g))
	g.captured.connect(func(_at: Vector3) -> void: ghosts.erase(g))
	ghosts.append(g)
	worn[g] = w
	room.add_resident(g, b, gid)
	return g


## Host: a ghost hit a player -- this machine's, or another's (a command to them).
func _ghost_damage(target: Node, amount: float, element: StringName) -> float:
	return players.hurt(target, amount, element) if players != null else 0.0


func _hurt_local(amount: float, _element: StringName) -> float:
	if pawn.health.is_dead():
		return 0.0
	var before := pawn.health.total_current()
	pawn.health.apply_impact(amount, &"")
	return before - pawn.health.total_current()


# --------------------------------------------------------------------------- player

func _build_player() -> void:
	var parts := FpsRig.make_player(self, PLAYER_START, 200.0, scripted)
	cam = parts.cam
	pawn = parts.pawn
	player = parts.player
	gun = parts.gun
	view = parts.view
	services = AIServices.new()
	services.world3d = get_world_3d()
	kit = PlayerKit.attach(self, player, cam, gun, services, {"scripted": scripted})
	kit.enter(pawn, view)
	FpsRig.face(cam, pawn, Vector3(0.0, 0.0, -1.0))
	pawn.health.died.connect(_on_player_down)


func _on_player_down() -> void:
	net.ask(&"player_down", [my_pid])
	_say("you are down -- back in %ds" % roundi(RESPAWN_AFTER))
	await get_tree().create_timer(RESPAWN_AFTER).timeout
	pawn.health.reset()
	pawn.place(PLAYER_START)


func _build_beam() -> void:
	beam = VacuumBeam.new()
	beam.name = "PlasmaBeam"
	beam.aim_source = cam
	beam.element = plasma
	beam.beam_color = DefenseGhosts.BEAM_COLOR
	cam.add_child(beam)
	beam.position = Vector3(-0.2, -0.22, -0.45)
	beam.set_ghost_source(func() -> Array:
		return ghosts.filter(func(g: BaseGhost) -> bool: return is_instance_valid(g)))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and (event as InputEventKey).physical_keycode == KEY_P \
			and get_tree().root.get_node_or_null(NodePath(MissionRun.NAME)) == null:
		# Only played on its own: a reload in a game from the menu would cut the
		# room off from the team and the way back to the hub.
		get_tree().reload_current_scene()


func _physics_process(delta: float) -> void:
	_frame += 1
	if net.decides():
		# Each player's beam burns their own plasma, on the host.
		for pid in players.all_pids():
			if players.flags_of(pid) & EstatePlayers.BEAM:
				var cost := minf(BEAM_PLASMA_PER_SECOND * delta,
						wallets.get_value(pid, wallets.plasma_field()))
				if cost > 0.0:
					if pid == my_pid:
						beam_spent += cost
					_pay(pid, 0.0, -cost)
		if _frame % maxi(roundi(Engine.physics_ticks_per_second / GHOST_HZ), 1) == 0 \
				and net.peers().size() > 1:
			_send_ghosts()
	else:
		_draw_ghosts(delta)
	if room != null and room.is_awake():
		for g in room.alive_residents():
			var p := g.global_position
			var out := Vector2(maxf(maxf(ROOM.position.x - p.x, p.x - ROOM.end.x), 0.0),
					maxf(maxf(ROOM.position.z - p.z, p.z - ROOM.end.z), 0.0)).length()
			worst_escape = maxf(worst_escape, out)


func _process(_delta: float) -> void:
	var on := beam_forced or (not pawn.health.is_dead() and Input.is_physical_key_pressed(BEAM_KEY))
	if on and purse_plasma <= 0.0:
		on = false
	if on != beam.active:
		beam.set_active(on)
	player.hold_fire = on
	player.hold_aim = on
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


func _update_hud() -> void:
	var state: String = ["dormant", "AWAKE", "cleared"][room.state]
	var who: String = ["solo", "host", "client"][net.mode]
	_hud.text = "Parlour: %s   (%d left)\nBricks %d    Plasma %d    Score %d    Lives %d\n%s, %d player(s)\n%s" % [
		state, room.alive_residents().size(), roundi(purse_bricks), roundi(purse_plasma),
		roundi(wallets.get_value(my_pid, "score")), wallets.lives(),
		who, players.all_pids().size(), "[F] plasma beam   [P] restart"]
	_banner.text = _event if Time.get_ticks_msec() / 1000.0 < _event_until else ""


func _say(text: String, seconds := 3.0) -> void:
	_event = text
	_event_until = Time.get_ticks_msec() / 1000.0 + seconds
	if _gate:
		print("[haunt] ", text)


# --------------------------------------------------------------------------- gate

## `-- --gate --shot`: a picture into user://dev/haunt_<name>.png (a window only;
## headless draws nothing). A screenshot is a read-back, which a test may do.
func _shot(shot_name: String) -> void:
	if not "--shot" in OS.get_cmdline_user_args() or DisplayServer.get_name() == "headless":
		return
	for i in 3:
		await RenderingServer.frame_post_draw
	var path := UserPaths.DEV + "haunt_%s.png" % shot_name
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	get_viewport().get_texture().get_image().save_png(path)
	print("[haunt] shot ", ProjectSettings.globalize_path(path))


## Look at `point`: turn (FpsRig.face) and tilt (the camera's own pitch).
func _aim_at(point: Vector3) -> void:
	var d := (point - cam.global_position).normalized()
	FpsRig.face(cam, pawn, d)
	cam.add_look(0.0, asin(clampf(d.y, -1.0, 1.0)) - cam.look_angles().x)


## Does a ray at chest height through the south doorway hit bricks?
func _door_shut() -> bool:
	var from := Vector3(0.0, 1.2, ROOM.end.z + 1.5)
	var to := Vector3(0.0, 1.2, ROOM.end.z - 1.5)
	var q := PhysicsRayQueryParameters3D.create(from, to, Layers.STRUCTURE)
	return not get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _resident_named(id: String) -> BaseGhost:
	for g in ghosts:
		if is_instance_valid(g) and String(g.name).to_lower().contains(id):
			return g
	return null


func _hit(g: BaseGhost, amount: float, with_plasma: bool) -> void:
	var p := DamagePacket.new()
	p.amount = amount
	if with_plasma:
		p.element = plasma
		p.element_ratio = 1.0
	DamageSystem.resolve(p, g)


## The ghosts of `list` not yet gone.
static func _still_here(list: Array) -> Array:
	var out: Array = []
	for g in list:
		if is_instance_valid(g) and (g as BaseGhost).phase != BaseGhost.Phase.GONE:
			out.append(g)
	return out


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


## `-- --gate`: the scripted check (Docs/HauntRun.md 10.3).
func _run_gate() -> void:
	var tally := [0, 0]
	var check := func(label: String, ok: bool) -> void:
		tally[0 if ok else 1] += 1
		print("[haunt] %s  %s" % ["ok  " if ok else "FAIL", label])
	for c in pawn.health.layer_configs:
		c.max_value = 5000.0
	pawn.health.reset()
	await _frames(10)

	# Dormant: still furniture, dark, doors open.
	check.call("the room starts dormant, dark, its doors open",
			room.is_dormant() and not room.is_locked() and not _door_shut()
			and room.lights.all(func(l: OmniLight3D) -> bool: return not l.visible))
	var chair := _resident_named("chair")
	var table := _resident_named("table")
	var lamp := _resident_named("lamp")
	var wc: WornBuild = worn.get(chair)
	check.call("its residents are brick furniture (chair %d bricks, table %d, lamp %d)" % [
			wc.count if wc else -1, (worn.get(table) as WornBuild).count if table else -1,
			(worn.get(lamp) as WornBuild).count if lamp else -1],
			wc != null and wc.count >= 8 and table != null and lamp != null
			and (chair.get_node(^"PropVisual") as MeshInstance3D).mesh.get_surface_count() > 0)
	var still := chair.global_position
	var vis_at := (chair.get_node(^"PropVisual") as Node3D).position
	await _frames(40)
	check.call("dormant, they sit still on the floor",
			chair.is_dormant() and chair.global_position == still
			and (chair.get_node(^"PropVisual") as Node3D).position == vis_at
			and absf(still.y - wc.half_height) < 0.01)

	# A tell, with the player in the doorway.
	pawn.place(Vector3(0.0, 0.05, ROOM.end.z + 1.0))
	await _frames(3)
	_aim_at(Vector3(0.0, 0.6, -4.5))
	await _shot("dormant")
	var t := 0
	while room.tells == 0 and t < 60 * 8:
		await get_tree().physics_frame
		t += 1
	check.call("a dormant resident gives itself away (%d tells in %.1f s)" % [room.tells, t / 60.0],
			room.tells > 0 and room.is_dormant())

	# The piano wakes it.
	pawn.place(Vector3(1.5, 0.05, -7.4))
	await _frames(5)
	check.call("walking up to the piano wakes the room (%s)" % room.why_woke,
			room.is_awake() and room.why_woke.contains("piano"))
	check.call("...the doors lock with bricks", room.is_locked() and _door_shut())
	check.call("...and every resident fights", not chair.is_dormant() and not table.is_dormant()
			and (chair.get_node(^"GhostBehavior") as Node).is_processing())
	pawn.place(Vector3(-3.5, 0.05, -8.0))
	await _frames(20)
	_aim_at(Vector3(1.0, 1.0, -1.0))
	await _shot("awake")

	# Plasma only chips a possessed object (8.1): the beam on the table.
	pawn.place(Vector3(-1.5, 0.05, -1.0))
	await _frames(3)
	var plasma_before := purse_plasma
	beam_forced = true
	t = 0
	while t < 18 and is_instance_valid(table):
		_aim_at(table.aim_center())
		await get_tree().physics_frame
		t += 1
	beam_forced = false
	await _frames(2)
	check.call("the beam only chips the table (object %.2f, ghost %.2f)" % [
			table.shell_fraction() if is_instance_valid(table) else -1.0,
			table.ghost_fraction() if is_instance_valid(table) else -1.0],
			is_instance_valid(table) and table.shell_fraction() < 1.0 and table.shell_fraction() > 0.3
			and is_equal_approx(table.ghost_fraction(), 1.0) and not table.is_exposed())
	if not is_instance_valid(table):
		print("[haunt] %d ok, %d FAIL" % [tally[0], tally[1] + 1])
		get_tree().quit(1)
		return
	check.call("...and burnt plasma (%.1f)" % (plasma_before - purse_plasma), purse_plasma < plasma_before)

	# Kinetic knocks bricks off as the object wears, then it falls apart.
	var wt: WornBuild = worn.get(table)
	var table_bricks := wt.count
	var pieces_before := bricks.pieces_made
	var knocked_seen := 0
	while is_instance_valid(table) and not table.is_exposed():
		_hit(table, 6.0, false)
		await get_tree().process_frame
		if not table.is_exposed():
			knocked_seen = wt.knocked
	await _shot("table_broken")
	check.call("kinetic hits knock bricks off before it breaks (%d of %d)" % [knocked_seen, wt.count],
			knocked_seen > 0 and knocked_seen < wt.count)
	await _frames(2)
	check.call("broken, the table falls apart into its bricks (%d pieces, %d standing)" % [
			bricks.pieces_made - pieces_before, wt.standing()],
			wt.standing() == 0 and bricks.pieces_made - pieces_before >= wt.count - 1)
	check.call("...and the spirit is out", is_instance_valid(table) and table.is_exposed())

	# The player's gun on the chair.
	pawn.place(Vector3(-1.0, 0.05, -1.0))
	await _frames(3)
	var out := [false]
	chair.exposed.connect(func(_at: Vector3) -> void: out[0] = true)
	t = 0
	while t < 240 and not out[0] and is_instance_valid(chair):
		_aim_at(chair.aim_center())
		player.hold_fire = false
		Input.action_press(&"fire")
		await get_tree().physics_frame
		Input.action_release(&"fire")
		await get_tree().physics_frame
		t += 1
	check.call("the player's gun breaks the chair (%d shots)" % t, out[0])

	# The beam burns what came out.
	var spirits: Array = []
	for g in ghosts:
		if is_instance_valid(g) and g.is_exposed():
			spirits.append(g)
	beam_forced = true
	t = 0
	while t < 60 * 6 and not _still_here(spirits).is_empty():
		var live := _still_here(spirits)
		pawn.place((live[0] as BaseGhost).global_position + Vector3(0.0, 0.0, 3.0))
		_aim_at((live[0] as BaseGhost).aim_center())
		await get_tree().physics_frame
		t += 1
	beam_forced = false
	check.call("the beam burns the spirits out (%d, %.1f s)" % [spirits.size(), t / 60.0],
			spirits.size() >= 2 and _still_here(spirits).is_empty())
	check.call("...which paid bricks and plasma (%d, %d)" % [roundi(purse_bricks), roundi(purse_plasma)],
			purse_bricks > 0.0)

	# The lamp, last: put down, the room clears.
	if is_instance_valid(lamp) and lamp.phase != BaseGhost.Phase.GONE:
		_hit(lamp, 100000.0, false)
		await _frames(2)
		if is_instance_valid(lamp) and lamp.phase != BaseGhost.Phase.GONE:
			_hit(lamp, 100000.0, true)
	await _frames(5)
	pawn.place(Vector3(-4.0, 0.05, -8.3))
	await _frames(60)
	_aim_at(Vector3(1.0, 0.3, -1.5))
	await _shot("cleared")
	check.call("the last one down clears the room", room.is_cleared())
	check.call("...the doors open", not room.is_locked() and not _door_shut())
	check.call("...and the lights come on", room.lights.all(func(l: OmniLight3D) -> bool:
			return l.visible and l.light_energy >= HauntRoom.LIGHT_ON - 0.01))
	check.call("the residents stayed in the room while it fought (%.2f m out at worst)" % worst_escape,
			worst_escape < 0.6)
	var in_room := 0
	var grown := ROOM.grow(1.0)
	for isl in bricks.pieces:
		if isl.is_valid() and grown.has_point(isl.body.global_position):
			in_room += 1
	check.call("the wreckage lies in the room (%d pieces)" % in_room, in_room >= table_bricks)
	print("[haunt] %d ok, %d FAIL" % [tally[0], tally[1]])
	get_tree().quit(1 if tally[1] > 0 else 0)
