class_name EstateLevel
extends Node3D
## The estate as one level (Docs/EstateHouse.md 9.4, 9.9): the hand-built
## terrain and the house on it.
##
##     godot --path . res://scenes/estate/estate_level.tscn
##     godot --path . res://scenes/estate/estate_level.tscn -- --layout=manor
##     godot --path . res://scenes/estate/estate_level.tscn -- --play
##
## EDIT (the default) or PLAY. Play mode is for a game scene that hosts the
## level (the hub): no terrain editor, no free camera of its own, no dev keys;
## the terrain, water, trees and the house's near tier follow the player's
## camera, handed over with set_view(camera). Set `play` before the level
## enters the tree.
##
## The GROUNDS are the heightfield scene (scenes/heightfield_test.tscn) on the
## level's own world file (content/estate/worlds/<world>.json): its terrain,
## water, trees, camera and its terrain editor (Terrain.md 20: pads, paint,
## raise / lower / flatten / smooth brushes; Ctrl+S saves the world). So the
## terrain is shaped by hand with the house standing in it.
##
## The HOUSE is a layout (content/estate/rooms/<layout>.json):
##     {"world": "estate_grounds", "spawn": [x, y, z] metres, "far_tiles": n,
##      "wings": [{"build": "house/<name>", "at": [stud x, stud z], "turn": 0-3}]}
## Each wing is an EstateShell (closed tiles, studs, merged collision) with its
## near tier (bevelled bricks up close), its panels (EstatePanels, laid in
## one DefenseBricks for the level) and its lamps by circuit (EstateLamps).
## A wing stands on the ground under its middle: re-shape the pad and it follows on the next load.

const GROUNDS_SCENE := "res://scenes/heightfield_test.tscn"

@export var layout_name := "manor"
## Play mode (see above). `-- --play` too.
@export var play := false

var layout := {}
var grounds: Node3D
var bricks: DefenseBricks
## One entry a wing: {build, shell, near, panels}.
var wings: Array[Dictionary] = []
var status := ""


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--layout="):
			layout_name = arg.split("=")[1]
		elif arg == "--play" or arg == "--estate-bench":
			play = true
	layout = load_layout(layout_name)
	# How far the coarse ground reaches, in tiles (the layout's "far_tiles";
	# an estate is a fenced level: it need not see 560 m). Absent: the
	# heightfield scene's own (50), or its `-- --far=N`.
	var far := int(layout.get("far_tiles", 0))
	var packed := load(GROUNDS_SCENE) as PackedScene
	if far > 0 and not _arg_has("--far="):
		var script := load("res://scripts/terrain/heightfield_scene.gd")
		script.set("FAR_TILES", far)
	grounds = packed.instantiate() as Node3D
	grounds.name = "Grounds"
	grounds.set("world_name", str(layout.get("world", "estate_grounds")))
	grounds.set("play_mode", play)
	add_child(grounds)
	bricks = DefenseBricks.new()
	# The panels' windows are glass (PETG): their see-through pass.
	BrickMaterials.add_glass(bricks.material)
	add_child(bricks)
	for w: Dictionary in layout.get("wings", []):
		var made := lay_wing(w)
		if not made.is_empty():
			wings.append(made)
	if "--estate-bench" in OS.get_cmdline_user_args():
		add_child(EstateBench.new(self))
	var cam = grounds.get("_camera")
	if not play and cam is Node3D:
		(cam as Node3D).global_position = spawn_point()
		(cam as Node3D).look_at(wings[0].shell.global_position if not wings.is_empty() else Vector3.ZERO)
	print("[estate-level] %s%s" % ["PLAY: " if play else "", status])


static func _arg_has(prefix: String) -> bool:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return true
	return false


## Where a player starts: the layout's spawn, metres above the ground there.
func spawn_point() -> Vector3:
	var spawn: Array = layout.get("spawn", [0, 2, 0])
	var at := Vector3(float(spawn[0]), float(spawn[1]), float(spawn[2]))
	at.y += ground_height(Vector2(at.x, at.z))
	return at


## Play mode: the terrain, water and trees follow `node` (the player's pawn
## or camera) from now on. The house's near tier always follows the
## viewport's camera.
func set_view(node: Node3D) -> void:
	if grounds != null and grounds.has_method("set_view"):
		grounds.call("set_view", node)


## The layout `name` from the content packs, or {} (with a warning).
static func load_layout(layout_id: String) -> Dictionary:
	var path := ContentPacks.resolve("rooms/%s.json" % layout_id)
	if path == "":
		push_warning("EstateLevel: no layout rooms/%s.json" % layout_id)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


## Metres up to the top of the ground at (x, z) metres.
static func ground_height(xz: Vector2) -> float:
	var cell := BrickWorld.get_cell_size()
	var sp := BrickTerrain.surface_plate(roundi(xz.x / cell.x), roundi(xz.y / cell.z))
	return (sp + 1) * cell.y


## One wing of the layout laid: its shell placed on the ground, its near tier
## and its panels. {} when its build is missing.
func lay_wing(w: Dictionary) -> Dictionary:
	var rel := "builds/%s.json" % str(w.get("build", ""))
	var path := ContentPacks.resolve(rel)
	if path == "":
		push_warning("EstateLevel: no build %s" % rel)
		status += "missing %s; " % rel
		return {}
	var r := BuildRecipe.load_from(path)
	var turn := int(w.get("turn", 0))
	if turn != 0:
		r = r.turned(turn)
	var shell := EstateShell.new()
	shell.name = "Wing_" + str(w.build).get_file()
	var s := shell.build_from(r)
	var cell := BrickWorld.get_cell_size()
	var at: Array = w.get("at", [0, 0])
	var corner := Vector2(float(at[0]) * cell.x, float(at[1]) * cell.z)
	var b: Array = r.bounds()
	var size: Vector3i = b[1]
	var middle := corner + Vector2(size.x * cell.x, size.z * cell.z) * 0.5
	# Placed before it enters the tree: its bodies join the space where it stands.
	shell.position = Vector3(corner.x, ground_height(middle), corner.y)
	add_child(shell)
	var near := EstateShellNear.new(shell)
	shell.add_child(near)
	var panels := EstatePanels.new()
	shell.add_child(panels)
	panels.setup(shell, bricks)
	var lamps := EstateLamps.new()
	shell.add_child(lamps)
	lamps.setup(shell, r)
	var rooms := EstateRooms.new()
	shell.add_child(rooms)
	rooms.setup(shell, r, bricks, lamps)
	status += "%s: %d bricks, %d tiles, %d tris, %d panels; " % [w.build, s.bricks, s.tiles, s.tris, s.panels]
	return {"build": str(w.build), "shell": shell, "near": near, "panels": panels, "lamps": lamps,
			"rooms": rooms, "recipe": r}


## A named point of a wing's build (meta.estate.points: {id, kind, at: cell}),
## world space -- a relic's pedestal, a fuse box, a spawn. Vector3.INF if none.
func point(id: String) -> Vector3:
	for w: Dictionary in wings:
		var shell: EstateShell = w.shell
		for p in (w.recipe as BuildRecipe).meta.get("estate", {}).get("points", []):
			if str(p.get("id", "")) == id:
				var cell := BrickWorld.get_cell_size()
				var local := shell.cell_position(BuildRecipe.cell_from(p.at)) + Vector3(cell.x, 0.0, cell.z) * 0.5
				return shell.global_transform * local
	return Vector3.INF


## The EstatePanels holding panel `id` (ids are unique across a level), or null.
func panels_with(id: String) -> EstatePanels:
	for w: Dictionary in wings:
		if (w.panels as EstatePanels).panels.has(id):
			return w.panels
	return null


## The EstateRooms holding furniture `id`, or null.
func furniture_with(id: String) -> EstateRooms:
	for w: Dictionary in wings:
		if not (w.rooms as EstateRooms).find_furniture(id).is_empty():
			return w.rooms
	return null


## The state's committer for every wing's panels and furniture (the hub's
## HubState / the mission's state through EstateNet): func(op, args), op
## "panel_set" or "furniture_set". The committed op then calls
## panels_with(id).show_state / furniture_with(id).show_furniture on every machine.
func set_commit(c: Callable) -> void:
	for w: Dictionary in wings:
		(w.panels as EstatePanels).commit = c
		(w.rooms as EstateRooms).commit = c


## The furniture's committer alone, every wing (a scene whose panels already
## have theirs: the hub's HubState.attach_panels).
func set_furniture_commit(c: Callable) -> void:
	for w: Dictionary in wings:
		(w.rooms as EstateRooms).commit = c


## Every machine: show piece `id` as `state` wherever it is. False if no wing has it.
func show_furniture(id: String, state: String) -> bool:
	var rooms := furniture_with(id)
	if rooms == null:
		return false
	rooms.show_furniture(id, state)
	return true


## Every machine: a circuit's lamps on or off in every wing. Returns how many.
func set_circuit(circuit: String, on: bool) -> int:
	var n := 0
	for w: Dictionary in wings:
		n += (w.lamps as EstateLamps).set_circuit(circuit, on)
	return n


## Every machine: the ghost's decay (0..1) over a circuit's lamps in every
## wing (EstateLamps.set_decay). Returns how many lamps.
func set_decay(circuit: String, amount: float) -> int:
	var n := 0
	for w: Dictionary in wings:
		n += (w.lamps as EstateLamps).set_decay(circuit, amount)
	return n


# The pause menu's scene hooks: the grounds answer.
func pause_allowed() -> bool:
	return grounds != null and grounds.has_method("pause_allowed") and bool(grounds.call("pause_allowed"))
