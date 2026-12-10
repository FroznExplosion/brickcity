class_name CaptureRoomScene
extends Node3D
## A placeholder room to play the capture in (Docs/EstateCapture.md 5):
## a guardian in a brick chair, the vessel, and four tool locks.
##
##     godot --path . res://scenes/estate/capture_room.tscn
##     godot --headless --path . --fixed-fps 60 res://scenes/estate/capture_room.tscn -- --gate
##
## Shoot the chair apart (the gun), then hold F on the spirit: the bar at the top is the
## tug. Pull against its lunge (sweep the view the other way) to win it faster; brace when
## it flares (a surge comes). Bar to the right end = captured (its Seal piece is yours), to
## the left = it throws your beam off for a moment. T steps the beam's mode (plasma,
## torch, freeze, tether); each lock on the north wall opens only for its own mode.
##
## Keys: the player's own (move, fire) . F (held) beam . T next mode . P restart (the scene played on its own; R reloads the gun).

const PLAYER_START := Vector3(0.0, 0.0, 6.0)
const ROOM := AABB(Vector3(-7.0, 0.0, -8.0), Vector3(14.0, 3.4, 16.0))
const WALL := 0.3
const BEAM_KEY := KEY_F
const MODE_KEY := KEY_T
const GUARDIAN_AT := Vector3(0.0, 0.0, -2.0)
## The locks, on the north wall: tool, x.
const LOCKS := [[&"torch", -5.0], [&"freeze", -1.8], [&"tether", 1.8], [&"plasma", 5.0]]

var bricks: DefenseBricks
var matrix: EffectivenessMatrix
var plasma: Element
var capture: GuardianCapture
var guardian: GuardianSpirit
var vessel: Node3D
var locks: Array[ToolLock] = []
var cam: PlayerCamera
var pawn: Pawn
var player: PlayerController
var gun: GunController
var view: PlayerView
var kit: PlayerKit
var services: AIServices
var beam: VacuumBeam
var tool: BeamTool
var beam_forced := false
var seal_pieces: Array[StringName] = []

var _gate := false
var _rng := RandomNumberGenerator.new()
var _hud: Label
var _bar: Label
var _banner: Label
var _event := ""
var _event_until := 0.0


func _ready() -> void:
	_gate = "--gate" in OS.get_cmdline_user_args()
	_rng.seed = 0xCA97
	_build_world()
	_build_house()
	_build_player()
	_build_beam()
	_build_capture()
	_build_locks()
	_build_hud()
	if _gate:
		_run_gate.call_deferred()


# --------------------------------------------------------------------------- world

func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.02, 0.02, 0.035)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.4, 0.42, 0.6)
	e.ambient_light_energy = 0.35
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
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


func _build_house() -> void:
	var floor_col := DefenseLooks.as_brick(DefenseLooks.WARM_GREY)
	var wall_col := Color(0.36, 0.3, 0.42)
	var lo := ROOM.position
	var hi := ROOM.end
	var h := ROOM.size.y
	var mid := ROOM.get_center()
	_box(Vector3(mid.x, -0.5, mid.z), Vector3(ROOM.size.x + 2.0, 1.0, ROOM.size.z + 2.0), floor_col, "Floor")
	_box(Vector3(mid.x, h * 0.5, lo.z), Vector3(ROOM.size.x, h, WALL), wall_col, "WallN")
	_box(Vector3(mid.x, h * 0.5, hi.z), Vector3(ROOM.size.x, h, WALL), wall_col, "WallS")
	_box(Vector3(lo.x, h * 0.5, mid.z), Vector3(WALL, h, ROOM.size.z), wall_col, "WallW")
	_box(Vector3(hi.x, h * 0.5, mid.z), Vector3(WALL, h, ROOM.size.z), wall_col, "WallE")
	for at in [Vector3(-3.5, 3.0, -4.0), Vector3(3.5, 3.0, -4.0), Vector3(0.0, 3.0, 4.0)]:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.86, 0.65)
		l.omni_range = 9.0
		l.light_energy = 0.8
		add_child(l)
		l.position = at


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


# --------------------------------------------------------------------------- player

func _build_player() -> void:
	var parts := FpsRig.make_player(self, PLAYER_START, 200.0, _gate)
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


func _build_beam() -> void:
	beam = VacuumBeam.new()
	beam.name = "PlasmaBeam"
	beam.aim_source = cam
	beam.element = plasma
	beam.beam_color = DefenseGhosts.BEAM_COLOR
	cam.add_child(beam)
	beam.position = Vector3(-0.2, -0.22, -0.45)
	beam.set_ghost_source(func() -> Array:
		return [guardian] if is_instance_valid(guardian) else [])
	tool = BeamTool.attach(beam)
	tool.lock_source = func() -> Array: return locks
	# Every wing's attachment, for the test room.
	for m in BeamTool.Mode.values():
		tool.unlock(m)
	tool.mode_changed.connect(func(m: BeamTool.Mode) -> void:
		_say("beam: %s" % String(BeamTool.MODE_IDS[m]).to_upper(), 1.5))
	tool.overloaded.connect(func(s: float) -> void:
		_say("THE GUARDIAN THREW YOUR BEAM OFF -- %.1f s" % s))


# --------------------------------------------------------------------------- capture

func _build_capture() -> void:
	vessel = Node3D.new()
	vessel.name = "Vessel"
	add_child(vessel)
	vessel.position = Vector3(5.5, 1.0, 5.5)
	var urn := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.25
	cyl.bottom_radius = 0.35
	cyl.height = 0.8
	urn.mesh = cyl
	var um := StandardMaterial3D.new()
	um.albedo_color = Color(0.55, 0.45, 0.25)
	um.emission_enabled = true
	um.emission = Color(0.5, 0.9, 1.0)
	um.emission_energy_multiplier = 0.4
	urn.material_override = um
	vessel.add_child(urn)
	urn.position.y = -0.6

	capture = GuardianCapture.new()
	capture.name = "GuardianCapture"
	capture.vessel = vessel
	add_child(capture)
	capture.on_won = func(carries: StringName, _at: Vector3) -> void:
		seal_pieces.append(carries)
	capture.state_changed.connect(_on_guardian_state)
	_spawn_guardian()


func _spawn_guardian() -> void:
	var made := WornBuild.prop_for(bricks, &"chair", _rng.randi())
	var g := GuardianSpirit.new()
	g.name = "Guardian"
	g.guardian_id = &"guardian"
	g.carries = &"seal_piece_1"
	g.matrix = matrix
	g.collision_layer = Layers.PAWN
	g.collision_mask = 0
	g.configure(made.prop, &"guardian")
	var w: WornBuild = made.worn
	g.add_child(w)
	add_child(g)
	g.global_position = GUARDIAN_AT + Vector3.UP * w.half_height
	g.exposed.connect(func(_at: Vector3) -> void:
		_say("the guardian is out -- hold F on it"))
	guardian = g
	capture.add_guardian(g)


func _on_guardian_state(_id: StringName, state: GuardianCapture.State) -> void:
	match state:
		GuardianCapture.State.TUG:
			_say("TUG -- pull against its lunge", 2.0)
		GuardianCapture.State.CAPTURED:
			_say("CAPTURED -- the Seal piece is yours  (R for another)", 6.0)
		GuardianCapture.State.ESCAPED:
			_say("it broke free!")


func _build_locks() -> void:
	for spec in LOCKS:
		var l := ToolLock.new()
		l.tool = spec[0]
		l.name = "Lock_%s" % String(spec[0])
		l.size = Vector3(2.0, 2.4, 0.3)
		add_child(l)
		l.position = Vector3(float(spec[1]), 0.0, ROOM.position.z + 0.35)
		l.opened.connect(func(_id: StringName) -> void:
			_say("%s lock open" % String(l.tool)))
		l.wrong_tool.connect(func(with: StringName, needs: StringName) -> void:
			_say("%s does nothing here -- it needs the %s" % [with, needs], 1.5))
		locks.append(l)


# --------------------------------------------------------------------------- input

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).physical_keycode:
			KEY_P:
				get_tree().reload_current_scene()
			MODE_KEY:
				tool.cycle(-1 if (event as InputEventKey).shift_pressed else 1)


func _process(_delta: float) -> void:
	var on := beam_forced or (not pawn.health.is_dead() and Input.is_physical_key_pressed(BEAM_KEY))
	tool.press(on)
	player.hold_fire = on
	player.hold_aim = on
	_update_hud()


# --------------------------------------------------------------------------- HUD

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_hud = _label(layer, Control.PRESET_TOP_RIGHT)
	_hud.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hud.offset_right = -14.0
	_hud.offset_top = 12.0
	_bar = _label(layer, Control.PRESET_CENTER_TOP)
	_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_bar.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar.offset_top = 72.0          # under the player kit's key help
	_bar.add_theme_font_size_override("font_size", 22)
	_banner = _label(layer, Control.PRESET_CENTER)
	_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.offset_top = 80.0


func _label(layer: CanvasLayer, preset: Control.LayoutPreset) -> Label:
	var l := Label.new()
	l.set_anchors_and_offsets_preset(preset)
	l.add_theme_color_override("font_color", Color(1.0, 0.95, 0.75))
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 4)
	layer.add_child(l)
	return l


func _update_hud() -> void:
	var mode := String(tool.mode_id()).to_upper()
	if tool.is_overloaded():
		mode += "  (overloaded %.1f s)" % tool.overload_left()
	var open := locks.filter(func(l: ToolLock) -> bool: return l.is_open()).size()
	_hud.text = "Beam: %s\nLocks open %d / %d\nSeal pieces %d\n[F] beam  [T] mode  [P] restart" % [
		mode, open, locks.size(), seal_pieces.size()]
	var st := capture.state_of(&"guardian")
	if st == GuardianCapture.State.TUG and is_instance_valid(guardian):
		var n := 30
		var k := roundi(capture.bar_of(&"guardian") * n)
		var warn := ""
		if guardian.is_surging():
			warn = "   SURGE!"
		elif guardian.surge_in() < guardian.surge_tell:
			warn = "   brace..."
		_bar.text = "free [%s%s] caught%s" % ["#".repeat(k), "-".repeat(n - k), warn]
	else:
		_bar.text = ""
	_banner.text = _event if Time.get_ticks_msec() / 1000.0 < _event_until else ""


func _say(text: String, seconds := 3.0) -> void:
	_event = text
	_event_until = Time.get_ticks_msec() / 1000.0 + seconds
	if _gate:
		print("[capture] ", text)


# --------------------------------------------------------------------------- gate

## `-- --gate --shot`: a picture into user://dev/capture_<name>.png (a window only).
func _shot(shot_name: String) -> void:
	if not "--shot" in OS.get_cmdline_user_args() or DisplayServer.get_name() == "headless":
		return
	for i in 3:
		await RenderingServer.frame_post_draw
	var path := UserPaths.DEV + "capture_%s.png" % shot_name
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	get_viewport().get_texture().get_image().save_png(path)
	print("[capture] shot ", ProjectSettings.globalize_path(path))


func _aim_at(point: Vector3) -> void:
	var d := (point - cam.global_position).normalized()
	FpsRig.face(cam, pawn, d)
	cam.add_look(0.0, asin(clampf(d.y, -1.0, 1.0)) - cam.look_angles().x)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


## `-- --gate`: the room's scripted check. What each check is for:
##   the chair      the guardian starts in its furniture, and the beam alone only chips it
##                  (plasma on an object, HauntRun.md 8.1)
##   the tug        once the chair is shot apart, the player's own beam (camera, F) on the
##                  spirit starts a TUG and moves the bar
##   captured       held on it (aim kept on it, no counter), it is captured: into the vessel,
##                  the Seal piece handed to the mission's on_won
##   the locks      each lock opens for its own mode through the player's beam, and only that
func _run_gate() -> void:
	var tally := [0, 0]
	var check := func(label: String, ok: bool) -> void:
		tally[0 if ok else 1] += 1
		print("[capture] %s  %s" % ["ok  " if ok else "FAIL", label])
	for c in pawn.health.layer_configs:
		c.max_value = 5000.0
	pawn.health.reset()
	await _frames(10)
	_aim_at(guardian.aim_center())
	await _shot("chair")

	var shell := guardian.shell_fraction()
	beam_forced = true
	await _frames(60)
	check.call("the guardian sits in its chair; the beam only chips it (%.2f -> %.2f)"
			% [shell, guardian.shell_fraction()],
			not guardian.is_exposed() and guardian.shell_fraction() > 0.5 and shell == 1.0)
	beam_forced = false
	# The gun's work, done by hand: break the chair.
	var p := DamagePacket.new()
	p.amount = guardian.get_shell_hp() + 1.0
	DamageSystem.resolve(p, guardian)
	await _frames(5)
	check.call("shot apart, the guardian is out", guardian.is_exposed())

	beam_forced = true
	var t := 0
	var bar_seen := 0.0
	while is_instance_valid(guardian) and capture.state_of(&"guardian") != GuardianCapture.State.CAPTURED \
			and t < Engine.physics_ticks_per_second * 60:
		if guardian.phase != BaseGhost.Phase.GONE:
			_aim_at(guardian.aim_center())
		await get_tree().physics_frame
		t += 1
		if capture.state_of(&"guardian") == GuardianCapture.State.TUG:
			bar_seen = maxf(bar_seen, capture.bar_of(&"guardian"))
		if t == 120:
			await _shot("tug")
	check.call("the player's beam pulls the bar (highest %.2f)" % bar_seen, bar_seen > CaptureTug.START)
	check.call("held on it, the guardian is captured (%.1f s)" % (float(t) / Engine.physics_ticks_per_second),
			capture.state_of(&"guardian") == GuardianCapture.State.CAPTURED)
	check.call("its Seal piece is handed over (%s)" % [seal_pieces],
			seal_pieces == [&"seal_piece_1"])
	beam_forced = false
	await _frames(60)

	# The locks: the wrong mode first, then the right one.
	for l in locks:
		_aim_at(l.aim_point())
		var right := BeamTool.MODE_IDS.find(l.tool)
		tool.set_mode((right + 1) % BeamTool.MODE_IDS.size())
		beam_forced = true
		await _frames(60)
		var wrong_shut := not l.is_open() and l.progress == 0.0
		beam_forced = false
		await _frames(2)
		tool.set_mode(right)
		beam_forced = true
		var n := 0
		while not l.is_open() and n < Engine.physics_ticks_per_second * 6:
			await get_tree().physics_frame
			n += 1
		beam_forced = false
		await _frames(2)
		check.call("the %s lock: the wrong mode does nothing, its own opens it (%.1f s)"
				% [l.tool, float(n) / Engine.physics_ticks_per_second], wrong_shut and l.is_open())
	await _shot("locks")
	print("[capture] %d ok, %d FAIL" % tally)
	get_tree().quit(1 if tally[1] > 0 else 0)
