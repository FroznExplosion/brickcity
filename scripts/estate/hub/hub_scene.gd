class_name HubScene
extends Node3D
## The estate hub you walk round (Docs/EstateHub.md 1, step 3): House's level
## in play mode with the hub's build, the player, the caretaker's lines, and
## the hub's state drawn on it.
##
##     godot --path . res://scenes/estate/hub.tscn
##     godot --path . res://scenes/estate/hub.tscn -- --host[=port]
##     godot --path . res://scenes/estate/hub.tscn -- --join=address[:port]
##
## The first time, it makes the EstateNet, HubState (loaded from the save on
## the host) and HubDirector, and hands them to MissionRun at the root, which
## keeps them while a relic's mission runs and makes this scene again after
## (Docs/EstateHub.md 5). A scene made again takes them from MissionRun.
##
## What it draws follows the state, so every machine draws the same:
##   panels   House's EstatePanels, attached to HubState (requests go to the
##            host; committed panel_set shows on them);
##   lamps    a circuit lit when its fuse is ok and its wing lit
##            (HubState.circuit_on -> EstateLevel.set_circuit), dimmer and
##            colder by its wing's decay (EstateLevel.set_decay);
##   lines    the caretaker's line for each committed op (HubCaretaker),
##            under his name.
##
## E at a thing: a relic's pedestal takes the team on its mission; a blown
## fuse box is mended; a broken window gets planks (every player always has
## them, user 2026-12-04). All asked of the host (HubState.request).

const LAYOUT_REL := "data/estate_hub.json"
const LEVEL_SCENE := "res://scenes/estate/estate_level.tscn"
const SELF_SCENE := "res://scenes/estate/hub.tscn"
const LEVEL_LAYOUT := "hub"
## How near (metres, from the player's feet) a thing must be for E.
const REACH := 2.5
## How long a caretaker's line stays up.
const LINE_SECONDS := 7.0

## Set by a probe before the scene enters the tree: hands off, no input.
var scripted := false
## Where the host loads and saves the hub. A probe sets a user://dev/ path.
var save_path := HubState.save_path()
## A probe may hand in a net before the scene enters the tree.
var net: EstateNet
var hub: HubState
var director: HubDirector
var run: MissionRun
var layout := {}
var level: EstateLevel
var caretaker: HubCaretaker
var cam: PlayerCamera
var pawn: Pawn
var player: PlayerController
var gun: GunController
var view: PlayerView
var kit: PlayerKit
var services: AIServices
var players: EstatePlayers
## What load_or_new said ("" loaded, or "missing", "broken", "newer").
var loaded := ""
## The caretaker's last line, and what E would do now ({} for nothing).
var line := ""
var offer := {}

var _hud: CanvasLayer
var _line_label: Label
var _offer_label: Label
var _line_left := 0.0


func _ready() -> void:
	level = (load(LEVEL_SCENE) as PackedScene).instantiate() as EstateLevel
	level.layout_name = LEVEL_LAYOUT
	level.play = true
	add_child(level)
	caretaker = HubCaretaker.load_lines()
	_build_player()
	level.set_view(cam)
	_build_hud()
	var existing := get_tree().root.get_node_or_null(MissionRun.NAME) as MissionRun
	if existing != null and existing.net != null:
		_take(existing)
	else:
		# The root is still adding this scene: MissionRun joins it next frame.
		_boot.call_deferred()


## The first hub of a session: the net, the state (loaded on the host), the
## director, handed to MissionRun.
func _boot() -> void:
	layout = _load_layout()
	_make_net()
	hub = HubState.new(net, layout)
	director = HubDirector.new(hub, layout, HubDirector.load_story())
	run = MissionRun.of(get_tree())
	if net.decides():
		loaded = hub.load_or_new(save_path)
		print("[hub] save %s: %s" % [save_path, loaded if loaded != "" else "loaded"])
	run.adopt(net, hub, director, load(SELF_SCENE) as PackedScene)
	# A save from a newer game is played in memory, never saved over.
	run.save_path = "" if loaded == "newer" else save_path
	_take(run)
	if net.decides():
		director.arrive()


## Take what MissionRun keeps, and draw it.
func _take(r: MissionRun) -> void:
	run = r
	net = r.net
	hub = r.hub
	director = r.director
	layout = hub.layout
	# A mission on this net took the panels' command over: the hub's again.
	hub.listen()
	_build_players()
	var p := _hub_panels()
	if p != null:
		hub.attach_panels(p)
	else:
		push_warning("HubScene: the level has none of the hub's panels")
	hub.show_panels()
	# House's furniture (EstateRooms): a hit piece asks the hub; the hub's
	# furniture_set shows it broken on every machine, and in a save.
	level.set_furniture_commit(func(op: String, args: Array) -> void:
		if op == "furniture_set" and args.size() == 2:
			hub.request("furniture_set", [String(args[0]), String(args[1])]))
	_show_furniture()
	_show_lamps()
	hub.committed.connect(_on_committed)


func _exit_tree() -> void:
	if hub != null:
		if hub.committed.is_connected(_on_committed):
			hub.committed.disconnect(_on_committed)
		hub.detach_panels()
	if level != null and is_instance_valid(level):
		level.set_furniture_commit(Callable())


func _process(delta: float) -> void:
	if hub == null:
		return
	if net.decides():
		director.tick(delta)
	offer = what_is_near()
	if _offer_label != null:
		_offer_label.text = ("E: " + String(offer.text)) if not offer.is_empty() else ""
		# At a relic: the tiers, what each changes, the one picked (T steps).
		if String(offer.get("op", "")) == "mission_start":
			_offer_label.text += "\n" + EstateDifficulty.list_text(tier)
	if _line_left > 0.0:
		_line_left -= delta
		if _line_left <= 0.0 and _line_label != null:
			_line_label.text = ""


## The difficulty the team goes in at (Docs/HauntRun.md 13.1): T at a relic
## steps through the tiers; mission_start carries it.
var tier: int = EstateDifficulty.MEDIUM


func _unhandled_input(event: InputEvent) -> void:
	if scripted:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_E:
		interact()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_T:
		if String(what_is_near().get("op", "")) == "mission_start":
			step_tier()


## T at a relic: the next tier (easy -> medium -> hard -> extreme -> easy).
func step_tier() -> int:
	tier = (tier + 1) % EstateDifficulty.NAMES.size()
	return tier


## E: do what is offered here, asked of the host. True if there was something.
func interact() -> bool:
	var o := what_is_near()
	if o.is_empty():
		return false
	hub.request(String(o.op), o.args)
	return true


## What E would do where the player stands: {op, args, text}, or {}.
## The nearest thing in reach wins.
func what_is_near() -> Dictionary:
	if hub == null or pawn == null or hub.in_mission():
		return {}
	var feet := pawn.body.global_position
	var best := {}
	var best_d := REACH
	for r in layout.get("relics", []):
		var at := level.point("relic_" + String(r.id))
		if at != Vector3.INF and _flat_dist(feet, at) < best_d:
			best_d = _flat_dist(feet, at)
			best = {"op": "mission_start", "args": [String(r.id), tier],
					"text": "enter %s on %s  [T] tier" % [String(r.get("name", r.id)), EstateDifficulty.tier_name(tier)]}
	for f in layout.get("fuses", []):
		var at := level.point("fuse_" + String(f.id))
		if at != Vector3.INF and hub.fuse(String(f.id)) == "blown" and _flat_dist(feet, at) < best_d:
			best_d = _flat_dist(feet, at)
			best = {"op": "fuse_set", "args": [String(f.id), "ok"], "text": "mend the fuse"}
	if hub.panels != null:
		for id in hub.kinds:
			if hub.kinds[id] != "window" or hub.panel(id) != "broken" or not hub.panels.panels.has(id):
				continue
			var d := _flat_dist(feet, hub.panels.centre(id))
			if d < best_d:
				best_d = d
				best = {"op": "panel_set", "args": [id, "boarded"], "text": "board up the window"}
	return best


## The lamps as the state says, every circuit.
func _show_lamps() -> void:
	for f in layout.get("fuses", []):
		level.set_circuit(String(f.id), hub.circuit_on(String(f.id)))
		level.set_decay(String(f.id), hub.decay(String(f.get("wing", f.id))))


## The furniture as the state has it (after a load or a welcome).
func _show_furniture() -> void:
	for id in hub.broken_furniture():
		level.show_furniture(String(id), "broken")


func _on_committed(seq: int, op: String, args: Array) -> void:
	if op == "fuse_set" or op == "wing_set" or op == "decay_set":
		_show_lamps()
	if op == "furniture_set":
		level.show_furniture(String(args[0]), String(args[1]))
	var said := caretaker.line_for(seq, op, args, hub)
	if said != "":
		say(said)


func say(text: String) -> void:
	line = text
	_line_left = LINE_SECONDS
	if _line_label != null:
		_line_label.text = HubCaretaker.NAME + ": " + text


# --------------------------------------------------------------------------- making

func _load_layout() -> Dictionary:
	var path := ContentPacks.resolve(LAYOUT_REL)
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path)) if path != "" else null
	return parsed if parsed is Dictionary else {}


func _make_net() -> void:
	if net != null:
		return
	net = EstateNet.new()
	net.name = "Net"
	for a in OS.get_cmdline_user_args():
		if a == "--host" or a.begins_with("--host="):
			var port := int(a.get_slice("=", 1)) if "=" in a else EstateNet.DEFAULT_PORT
			print("[hub] hosting on %d: %s" % [port, error_string(net.host(port))])
		elif a.begins_with("--join="):
			var where := a.get_slice("=", 1)
			var port := int(where.get_slice(":", 1)) if ":" in where else EstateNet.DEFAULT_PORT
			print("[hub] joining %s: %s" % [where, error_string(net.join(where.get_slice(":", 0), port))])


## The level's EstatePanels holding the hub's panels (one wing in the hub's
## build; HubState draws on one).
func _hub_panels() -> EstatePanels:
	for id in hub.kinds:
		var p := level.panels_with(id)
		if p != null:
			return p
	return null


func _build_player() -> void:
	var parts := FpsRig.make_player(self, level.spawn_point(), 400.0, scripted)
	cam = parts.cam
	pawn = parts.pawn
	player = parts.player
	gun = parts.gun
	view = parts.view
	cam.make_current()
	services = AIServices.new()
	services.world3d = get_world_3d()
	kit = PlayerKit.attach(self, player, cam, gun, services, {"scripted": scripted})
	kit.enter(pawn, view)
	var relic_at := level.point("relic_brickwell")
	var facing := Vector3(0.0, 0.0, -1.0)
	if relic_at != Vector3.INF:
		facing = (relic_at - pawn.body.global_position) * Vector3(1.0, 0.0, 1.0)
	FpsRig.face(cam, pawn, facing.normalized() if facing.length() > 0.01 else Vector3(0.0, 0.0, -1.0))


func _build_players() -> void:
	players = EstatePlayers.new()
	players.name = "Players"
	players.net = net
	players.puppet_parent = self
	add_child(players)
	players.add_local(0, pawn.body,
			func() -> Vector2:
				var a := cam.look_angles()
				return Vector2(pawn.body.global_rotation.y + a.y, a.x),
			func() -> int: return 0,
			func(_amount: float, _e: StringName) -> float: return 0.0,
			[gun])


func _build_hud() -> void:
	_hud = CanvasLayer.new()
	_hud.name = "HubHud"
	add_child(_hud)
	_line_label = Label.new()
	_line_label.anchor_left = 0.1
	_line_label.anchor_right = 0.9
	_line_label.anchor_top = 0.78
	_line_label.anchor_bottom = 0.86
	_line_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_line_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_line_label.add_theme_font_size_override("font_size", 22)
	_line_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_line_label.add_theme_constant_override("outline_size", 6)
	_hud.add_child(_line_label)
	_offer_label = Label.new()
	_offer_label.anchor_left = 0.3
	_offer_label.anchor_right = 0.7
	_offer_label.anchor_top = 0.6
	_offer_label.anchor_bottom = 0.65
	_offer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_offer_label.add_theme_font_size_override("font_size", 18)
	_offer_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_offer_label.add_theme_constant_override("outline_size", 5)
	_hud.add_child(_offer_label)


static func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
