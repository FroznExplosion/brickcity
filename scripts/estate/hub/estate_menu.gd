class_name EstateMenu
extends Node3D
## The Estate's main menu (Docs/EstateHub.md 12; Docs/EstateStory.md 3): the
## live 3D estate seen from the grounds, never a video, with the buttons and
## the lobby over it.
##
##     godot --path . res://scenes/estate/menu.tscn
##     godot --path . res://scenes/estate/menu.tscn -- --host[=port]
##     godot --path . res://scenes/estate/menu.tscn -- --join=address[:port]
##     godot --path . res://scenes/estate/menu.tscn -- --menu-shot [--look=abandoned]
##
## The house behind the buttons says whether there is a save:
##   no save   KEPT: the couple's home, every lamp lit (a flicker now and then).
##             Start, Invite Players, Options, Quit.
##   a save    ABANDONED: windows boarded, lamps dark, decayed. Resume, New
##             Game, Invite Players, Options, Quit. New Game asks first, then
##             the house fades back to kept and the game starts as from Start.
## (A restored house after the ending is parked, user 2026-12-08.) Both looks
## are drawn on the hub's own level, look only: nothing here is the hub's state.
##
## The SESSION starts here, not in the hub: the EstateNet, HubState and
## HubDirector are made at once on every machine and handed to MissionRun, so
## a friend can join in the menu (the lobby), and every handler is registered
## before the host's first command. The host loads the save now (Resume plays
## it); Start and New Game start the estate new. Then MissionRun.enter: every
## machine changes to the hub together, and the host's director counts the
## visit. A friend joining a team already in the game goes straight in
## (MissionRun.catch_up). Start and New Game play the story scenes first
## (the prologue, then the robbers: EstateStory.md 4-5); Resume goes on with
## the first one the save has not finished (MissionRun.next_story), or the
## hub; a save with a visit to the hub is past them all.
##
## Invite Players is LAN / IP for now (Estate.md 8.5; Steam later): open the
## game to friends (host on a port, the addresses shown), or join one.

const LEVEL_SCENE := "res://scenes/estate/estate_level.tscn"
const HUB_SCENE := "res://scenes/estate/hub.tscn"
const SELF_SCENE := "res://scenes/estate/menu.tscn"
const LAYOUT_REL := "data/estate_hub.json"
const LEVEL_LAYOUT := "hub"
const MAX_PLAYERS := 4
## The host's command: which house the menu shows ("kept" | "abandoned"),
## kept in the state so a friend who joins sees the host's.
const LOOK := &"estate_menu_look"
const LOOK_KEY := "estate/menu_look"
## The camera's place when the build marks none: metres out, metres up,
## and how far the house sits right of the middle (a share of the distance).
const CAMERA_BACK := 15.0
const CAMERA_UP := 2.5
const CAMERA_SHIFT := 0.2
## Seconds of the New Game fade, each way.
const FADE := 0.6

## Set by a probe before the scene enters the tree: no flicker, no fades, no
## waiting a frame (everything happens at once).
var scripted := false
## Where the host's estate is saved. A probe sets a user://dev/ path.
var save_path := HubState.save_path()

var net: EstateNet
var hub: HubState
var director: HubDirector
var run: MissionRun
var layout := {}
var level: EstateLevel
var camera: Camera3D
## Did the host have a save when the menu opened (or still, before New Game)?
var has_save := false
## The house shown: "kept" or "abandoned".
var look := ""
## The buttons shown, by id, in order (start, resume, new_game, invite,
## options, quit, leave): what a probe reads.
var shown: PackedStringArray = []
## A line under the buttons: joining, hosting, lost.
var status := ""
## What load_or_new said on the host ("" loaded, or missing / broken / newer).
var loaded := ""

var _ui: Control
var _buttons: VBoxContainer
var _lobby: Label
var _status: Label
var _invite: VBoxContainer
var _address: LineEdit
var _fade: ColorRect
var _fade_text: Label
var _rng := RandomNumberGenerator.new()
var _flicker_in := 3.0
var _flicker_left := -1.0
var _flicker_circuit := ""
var _going := false


func _ready() -> void:
	level = (load(LEVEL_SCENE) as PackedScene).instantiate() as EstateLevel
	level.layout_name = LEVEL_LAYOUT
	level.play = true
	add_child(level)
	camera = Camera3D.new()
	camera.name = "MenuCamera"
	camera.fov = 60.0
	add_child(camera)
	_place_camera()
	camera.make_current()
	_evening()
	level.set_view(camera)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_build_ui()
	_rng.randomize()
	_boot.call_deferred()


## The session: net, state, director, handed to MissionRun on every machine.
func _boot() -> void:
	layout = _load_layout()
	run = MissionRun.of(get_tree())
	if run.net == null:
		net = EstateNet.new()
		net.name = "Net"
		hub = HubState.new(net, layout)
		director = HubDirector.new(hub, layout, HubDirector.load_story())
		run.adopt(net, hub, director, load(HUB_SCENE) as PackedScene)
	else:
		net = run.net
		hub = run.hub
		director = run.director
	# The handler outlives the menu (the net lives on in MissionRun): it holds
	# only the state, never the menu. The menu draws from net.applied.
	var st := net.state
	net.handle(LOOK, func(args: Array, _from: int) -> void:
		st.set_value(LOOK_KEY, String(args[0])))
	net.applied.connect(_on_applied)
	net.peer_joined.connect(_on_peers)
	net.peer_left.connect(_on_peers)
	net.joined.connect(_on_joined)
	net.lost.connect(_on_lost)
	if net.decides():
		has_save = FileAccess.file_exists(save_path)
		# The host's estate is loaded now: Resume plays it, and a friend who
		# joins in the menu is welcomed with it.
		loaded = hub.load_or_new(save_path) if has_save else "missing"
		if not has_save:
			hub.start_new()
		run.save_path = "" if loaded == "newer" else save_path
		net.act(LOOK, ["abandoned" if has_save else "kept"])
	_args()
	_show_buttons()
	_show_lobby()


func _exit_tree() -> void:
	if net == null:
		return
	for pair in [[net.applied, _on_applied], [net.peer_joined, _on_peers],
			[net.peer_left, _on_peers], [net.joined, _on_joined], [net.lost, _on_lost]]:
		if (pair[0] as Signal).is_connected(pair[1]):
			(pair[0] as Signal).disconnect(pair[1])


## Not over a game: the pause menu has nothing to pause here.
func pause_allowed() -> bool:
	return false


func _process(delta: float) -> void:
	if scripted or look == "":
		return
	_flicker(delta)


# --------------------------------------------------------------------------- the buttons

## A button pressed (by id). Probes call this.
func press(id: String) -> void:
	if _going:
		return
	match id:
		"start":
			go(false)
		"resume":
			go(true)
		"new_game":
			if scripted:
				start_over()
			else:
				var m := MenuModal.ask(_ui, "Start over?", "This erases the estate.",
						"Start over", "Keep it", true)
				m.confirmed.connect(start_over)
		"invite":
			_invite.visible = not _invite.visible
		"options":
			# The menu kit's autoload, by path (not a class: a --script probe
			# has no autoload names).
			var mm := get_node_or_null("/root/MenuManager")
			if mm != null:
				mm.call("open_options_overlay", _ui)
		"quit":
			get_tree().quit()
		"leave":
			leave()


## Host: into the game. `resume` plays the estate loaded at boot; otherwise a
## new estate (Start), from the prologue. Every machine follows
## (MissionRun.enter).
func go(resume: bool) -> void:
	if not net.decides() or _going:
		return
	_going = true
	if not resume:
		hub.start_new()
		run.save_path = save_path
		run.save_now()
	_set_fade(1.0, "Loading...")
	if not scripted:
		# Let the loading screen draw before the hub's level is made.
		await get_tree().process_frame
		await get_tree().process_frame
	run.enter(where_to(resume))


## Where Start or Resume takes the team: the first story scene not finished,
## else the hub. (A save from before the story scenes existed has visits but
## no beats: it goes to the hub.)
func where_to(resume: bool) -> String:
	if not resume:
		return MissionRun.STORY[0]
	if hub.visits() > 0:
		return "hub"
	var next := run.next_story()
	return next if next != "" else "hub"


## New Game with a save, after the question: the house fades from abandoned
## to kept (a look swap on the same level), then it starts as from Start.
func start_over() -> void:
	if not net.decides() or _going:
		return
	if scripted:
		net.act(LOOK, ["kept"])
		go(false)
		return
	_going = true
	var t := create_tween()
	t.tween_method(func(a: float) -> void: _set_fade(a, ""), 0.0, 1.0, FADE)
	await t.finished
	net.act(LOOK, ["kept"])
	t = create_tween()
	t.tween_method(func(a: float) -> void: _set_fade(a, ""), 1.0, 0.0, FADE * 1.4)
	await t.finished
	await get_tree().create_timer(0.4).timeout
	_going = false
	go(false)


## A client leaves the host's team: back to a menu of its own.
func leave() -> void:
	var tree := get_tree()
	if run != null:
		run.net.leave()
		run.queue_free()
	tree.change_scene_to_file(SELF_SCENE)


# --------------------------------------------------------------------------- invite / lobby

## Host: open the game to friends on `port`. The addresses they join at.
func open_to_friends(port := EstateNet.DEFAULT_PORT) -> Error:
	var err := net.host(port)
	if err == OK:
		status = "Friends join at: %s (port %d)" % [", ".join(addresses()), port]
	else:
		status = "Could not open the game: %s" % error_string(err)
	_show_status()
	_show_buttons()
	return err


## Join a friend's game at "address" or "address:port".
func join(where: String) -> Error:
	where = where.strip_edges()
	if where == "":
		return ERR_INVALID_PARAMETER
	var port := int(where.get_slice(":", 1)) if ":" in where else EstateNet.DEFAULT_PORT
	var err := net.join(where.get_slice(":", 0), port)
	status = ("Joining %s..." % where) if err == OK else ("Could not join: %s" % error_string(err))
	_show_status()
	_show_buttons()
	return err


## This machine's LAN addresses (IPv4, not loopback).
static func addresses() -> PackedStringArray:
	var out := PackedStringArray()
	for a in IP.get_local_addresses():
		if a.count(".") == 3 and not a.begins_with("127.") and not a.begins_with("169.254."):
			out.append(a)
	return out if not out.is_empty() else PackedStringArray(["127.0.0.1"])


## The team in the lobby: the host first, then the friends by peer id.
func team() -> PackedStringArray:
	var out := PackedStringArray()
	var ids: Array = [EstateNet.HOST_ID]
	for id in net.peers():
		if int(id) != EstateNet.HOST_ID:
			ids.append(int(id))
	for i in ids.size():
		var who := "Player %d" % (i + 1)
		if int(ids[i]) == EstateNet.HOST_ID:
			who += " (host)"
		if int(ids[i]) == net.peer_id:
			who += " - you"
		out.append(who)
	return out


func _on_peers(_id: int) -> void:
	_show_lobby()


func _on_joined() -> void:
	status = "Joined. Waiting for the host to start."
	_show_status()
	if run.in_game():
		run.catch_up()       # the team is already playing: straight in
		return
	_show_look(String(net.state.get_value(LOOK_KEY, "kept")))
	_show_buttons()
	_show_lobby()


func _on_lost() -> void:
	status = "Lost the connection."
	_show_status()
	_show_buttons()


func _on_applied(cmd: StringName, args: Array, _from: int) -> void:
	if cmd == LOOK:
		_show_look(String(args[0]))
		if net.decides():
			has_save = String(args[0]) == "abandoned"
			_show_buttons()


func _args() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--host" or a.begins_with("--host="):
			open_to_friends(int(a.get_slice("=", 1)) if "=" in a else EstateNet.DEFAULT_PORT)
		elif a.begins_with("--join="):
			join(a.get_slice("=", 1))
		elif a.begins_with("--look="):
			_show_look(a.get_slice("=", 1))
		elif a == "--menu-shot":
			_shot.call_deferred()


## `-- --menu-shot` (a dev picture, Docs/Content.md 10): after the grounds settle,
## the screen to user://dev/estate_menu_<look>.png, then quit.
func _shot() -> void:
	await get_tree().create_timer(6.0).timeout
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	var path := UserPaths.DEV + "estate_menu_%s.png" % look
	img.save_png(path)
	print("[estate-menu] shot ", ProjectSettings.globalize_path(path))
	get_tree().quit()


# --------------------------------------------------------------------------- the house

## The house behind the menu: "kept" (lit, whole) or "abandoned" (dark,
## boarded, decayed). Look only, on this machine's level.
func _show_look(which: String) -> void:
	look = which
	var kept := which == "kept"
	for f in layout.get("fuses", []):
		level.set_circuit(String(f.id), kept)
		level.set_decay(String(f.id), 0.0 if kept else 1.0)
	for p in layout.get("panels", []):
		if p.get("kind", "window") != "window":
			continue
		var panels := level.panels_with(String(p.id))
		if panels != null:
			panels.show_state(String(p.id), "intact" if kept else "boarded")
	_flicker_left = -1.0


## Window lights that come and go: a kept house's lamps blink off for a
## moment; an abandoned house's come on, dim, for a moment.
func _flicker(delta: float) -> void:
	var fuses: Array = layout.get("fuses", [])
	if fuses.is_empty():
		return
	if _flicker_left >= 0.0:
		_flicker_left -= delta
		if _flicker_left < 0.0:
			level.set_circuit(_flicker_circuit, look == "kept")
		return
	_flicker_in -= delta
	if _flicker_in > 0.0:
		return
	_flicker_circuit = String(fuses[_rng.randi() % fuses.size()].id)
	level.set_circuit(_flicker_circuit, look != "kept")
	_flicker_left = _rng.randf_range(0.06, 0.25) if look == "kept" else _rng.randf_range(0.3, 1.2)
	_flicker_in = _rng.randf_range(3.0, 9.0) if look == "kept" else _rng.randf_range(6.0, 14.0)


## From the grounds in front of the house. The hub build may mark
## "menu_camera" and "menu_look" points; else CAMERA_BACK metres out from the
## relic's room on the spawn's side, the house a little right of the middle
## (the buttons are on the left).
func _place_camera() -> void:
	var at := level.point("menu_camera")
	var target := level.point("menu_look")
	if target == Vector3.INF:
		target = level.point("relic_brickwell")
	if target == Vector3.INF and not level.wings.is_empty():
		target = (level.wings[0].shell as Node3D).global_position
	if target == Vector3.INF:
		target = Vector3.ZERO
	var spawn := level.spawn_point()
	if at == Vector3.INF:
		var back := (spawn - target) * Vector3(1.0, 0.0, 1.0)
		back = back.normalized() if back.length() > 0.1 else Vector3(0.0, 0.0, 1.0)
		at = target + back * CAMERA_BACK
		at.y = maxf(target.y, EstateLevel.ground_height(Vector2(at.x, at.z))) + CAMERA_UP
	camera.global_position = at
	var aim := target + Vector3(0.0, 1.5, 0.0)
	if at.distance_to(aim) < 0.5:
		return
	camera.look_at(aim)
	var right := camera.global_basis.x
	camera.look_at(aim - right * at.distance_to(aim) * CAMERA_SHIFT)


## The menu's evening (EstateStory.md 3 wants lit windows that read): the
## grounds' sun low and warm, the sky dark, the ambient down. The sun keeps
## its direction (the terrain's shadows are baked for it). Look only.
func _evening() -> void:
	var g := level.grounds
	if g == null:
		return
	var sun = g.get("_sun")
	if sun is DirectionalLight3D:
		(sun as DirectionalLight3D).light_energy *= 0.3
		(sun as DirectionalLight3D).light_color = Color(1.0, 0.62, 0.42)
	var env = g.get("_env")
	if env is Environment:
		var e := env as Environment
		e.ambient_light_energy *= 0.4
		if e.sky != null and e.sky.sky_material is ProceduralSkyMaterial:
			var m := e.sky.sky_material as ProceduralSkyMaterial
			m.sky_top_color = Color(0.07, 0.08, 0.17)
			m.sky_horizon_color = Color(0.55, 0.33, 0.3)
			m.ground_horizon_color = Color(0.25, 0.18, 0.18)
			m.ground_bottom_color = Color(0.05, 0.05, 0.07)


# --------------------------------------------------------------------------- the screen

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "MenuUi"
	add_child(layer)
	_ui = Control.new()
	_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.theme = MenuTheme.theme()
	layer.add_child(_ui)
	var col := VBoxContainer.new()
	col.anchor_left = 0.06
	col.anchor_right = 0.34
	col.anchor_top = 0.18
	col.anchor_bottom = 0.95
	col.add_theme_constant_override("separation", 10)
	_ui.add_child(col)
	var title := Label.new()
	title.text = "ESTATE"
	title.add_theme_font_size_override("font_size", MenuTheme.font_size(3.0))
	title.add_theme_color_override("font_outline_color", Color.BLACK)
	title.add_theme_constant_override("outline_size", 8)
	col.add_child(title)
	_buttons = VBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 8)
	col.add_child(_buttons)
	_invite = VBoxContainer.new()
	_invite.visible = false
	_invite.add_theme_constant_override("separation", 6)
	col.add_child(_invite)
	var open := Button.new()
	open.text = "Open my game to friends (LAN)"
	open.pressed.connect(func() -> void: open_to_friends())
	_invite.add_child(open)
	var row := HBoxContainer.new()
	_address = LineEdit.new()
	_address.placeholder_text = "friend's address[:port]"
	_address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_address.text_submitted.connect(func(t: String) -> void: join(t))
	row.add_child(_address)
	var go_join := Button.new()
	go_join.text = "Join"
	go_join.pressed.connect(func() -> void: join(_address.text))
	row.add_child(go_join)
	_invite.add_child(row)
	_status = _label(0.9)
	col.add_child(_status)
	_lobby = _label(0.95)
	col.add_child(_lobby)
	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_fade)
	_fade_text = Label.new()
	_fade_text.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_fade_text.add_theme_font_size_override("font_size", MenuTheme.font_size(1.4))
	_fade.add_child(_fade_text)


func _label(size_scale: float) -> Label:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", MenuTheme.font_size(size_scale))
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 5)
	return l


func _show_buttons() -> void:
	if net == null:
		return
	var ids: Array[String] = []
	if not net.decides():
		ids = ["leave", "options", "quit"]
	elif has_save:
		ids = ["resume", "new_game", "invite", "options", "quit"]
	else:
		ids = ["start", "invite", "options", "quit"]
	shown = PackedStringArray(ids)
	for c in _buttons.get_children():
		c.queue_free()
	var names := {"start": "Start", "resume": "Resume", "new_game": "New Game",
			"invite": "Invite Players", "options": "Options", "quit": "Quit", "leave": "Leave"}
	for i in ids.size():
		var b := Button.new()
		b.text = names[ids[i]]
		b.custom_minimum_size = Vector2(0, 44)
		b.add_theme_font_size_override("font_size", MenuTheme.font_size(1.1))
		if i == 0 and ids[i] != "leave":
			b.add_theme_stylebox_override("normal", MenuTheme.primary_box())
		var id: String = ids[i]
		b.pressed.connect(func() -> void: press(id))
		_buttons.add_child(b)


func _show_lobby() -> void:
	if _lobby == null or net == null:
		return
	var t := team()
	_lobby.text = "Team %d / %d\n%s" % [t.size(), MAX_PLAYERS, "\n".join(t)]


func _show_status() -> void:
	if _status != null:
		_status.text = status


func _set_fade(a: float, text: String) -> void:
	_fade.color = Color(0, 0, 0, a)
	_fade_text.text = text


func _load_layout() -> Dictionary:
	var path := ContentPacks.resolve(LAYOUT_REL)
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path)) if path != "" else null
	return parsed if parsed is Dictionary else {}
