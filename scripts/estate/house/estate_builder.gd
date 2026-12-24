class_name EstateBuilder
extends Node3D
## The estate's house builder (Docs/EstateHouse.md 6.1, 9.3 step 4):
##
##     godot --path . res://scenes/estate/estate_builder.tscn
##
## The building workshop's bench (BrickBench, every tool) with what the house
## needs on top, through the bench's hooks (never by overriding it):
##
##   Y          the panel tool on / off. On: LMB on a wall brick sets one
##              corner, LMB again the opposite corner -> a panel over that
##              box, through the wall's thickness. RMB on a panel removes it.
##   Shift+Y    the next panel's kind (window, weak wall, rebuild gap, rot,
##              tool lock; a tool lock's tool round with each press after).
##   F3         the lamp tool on / off: LMB puts a lamp in the empty cell in front
##              of the face clicked (under a ceiling, on a wall), RMB takes the
##              nearest away. Shift+F3: its circuit (the circuits there are,
##              then a new one). A circuit is what a fuse switches.
##   F4         the point tool: LMB a point of the kind chosen (spawn, relic,
##              fuse, loot) in the cell in front, RMB takes it away. Shift+F4: kind.
##   F7         the furniture tool: LMB a piece of the kind chosen (HauntFurniture:
##              chair, table, lamp, bookcase, piano) in the cell in front, RMB takes
##              the nearest away. Shift+F7 the kind, Ctrl+F7 turns the next piece.
##   F8         the room tool: LMB on the floor at one corner, again at the
##              opposite one -> a room a storey tall (ROOM_PLATES); RMB in a room
##              removes it. Rooms are what furniture and lamps stream by.
##   F12        USE IN THE LEVEL: save the build (into the house folder, under
##              its name) and make it wing 0 of the layout (`layout_name`,
##              content/estate/layouts/<layout>.json), where the stand-in was:
##              its place and turn kept. Shift+F12 adds it as a new wing beside
##              the last. Then estate_level.tscn -- --layout=<layout> shows it.
##   F11        the controls panel (top right, on from the start) hidden / shown.
##   F2         the bake preview: the build as the game draws it (EstateShell:
##              closed tiles, studs, panels out), beside the build, with its
##              counts.
##   save       into content/estate/builds/house/ (the player's library in an
##              exported game, where res:// cannot be written).
##
## Panels are kept in recipe.meta["estate"]["panels"] (EstateShell.panel_marks),
## lamps in ["lamps"] (EstateLamps), points in ["points"] (EstateLevel.point).

const HOUSE_DIR := "res://content/estate/builds/house/"
const KIND_COLOURS := {"window": Color(0.45, 0.75, 1.0), "weak_wall": Color(1.0, 0.6, 0.2),
		"rebuild_gap": Color(0.4, 1.0, 0.4), "rot": Color(0.6, 0.3, 0.8), "tool_lock": Color(1.0, 0.25, 0.3)}
const TOOLS := ["torch", "freeze", "tether", "plasma"]
## Metres between the build and its preview.
const PREVIEW_GAP := 3.0

var bench := BrickBench.new()
var panel_tool := false
var lamp_tool := false
var point_tool := false
var circuit := "circuit_1"
var point_kind := "spawn"
const POINT_KINDS := ["spawn", "relic", "fuse", "loot"]
## The layout F12 puts this build into.
@export var layout_name := "manor"
var furniture_tool := false
var room_tool := false
var furniture_kind := "chair"
var furniture_turn := 0
## A room's height when made with F8, in plates (7 courses).
const ROOM_PLATES := 21
var panel_kind := "window"
var lock_tool := "torch"
var preview: EstateShell = null
var message := ""

var _corner := Vector3i(-1, -1, -1)
var _has_corner := false
var _marks_mesh: MeshInstance3D
var _labels: Array[Label3D] = []
var _hud: Label
var _help: PanelContainer
## The estate's keys, shown in the panel at the top right (F11 hides it). The
## workshop's own keys (building, tools, O rooms, menus) work as in the workshop.
const CONTROLS := """ESTATE BUILDER  (F11 hides this)
Y          panel tool: LMB corner, LMB opposite corner; RMB removes
Shift+Y    panel kind (window, weak wall, rebuild gap, rot,
           tool lock + its tool, bars)
F3         lamp tool: LMB places, RMB removes
Shift+F3   lamp circuit (what a fuse switches)
F4         point tool (spawn, relic, fuse, loot); Shift+F4 kind
F7         furniture tool: LMB places, RMB removes
Shift+F7   furniture kind     Ctrl+F7  turn
F8         room tool: LMB two floor corners; RMB removes
O          the workshop's rooms tool (click a room's floor)
F2         bake preview (the house as the game draws it)
F12        save + use as wing 0 of the layout
Shift+F12  save + add as a new wing
Everything else: the workshop's keys"""
var _drawn_version := -1


func _ready() -> void:
	bench.name = "Bench"
	add_child(bench)
	bench.bind_host(self)
	bench.bench_ready()
	_marks_mesh = MeshInstance3D.new()
	_marks_mesh.name = "PanelMarks"
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.no_depth_test = true
	_marks_mesh.material_override = m
	add_child(_marks_mesh)
	var layer := CanvasLayer.new()
	add_child(layer)
	_hud = Label.new()
	_hud.position = Vector2(12, 120)
	_hud.add_theme_color_override("font_shadow_color", Color.BLACK)
	layer.add_child(_hud)
	# The estate's keys, always on screen (F11 hides them): top right.
	_help = PanelContainer.new()
	_help.name = "EstateControls"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.06, 0.09, 0.78)
	sb.set_content_margin_all(10)
	sb.set_corner_radius_all(6)
	_help.add_theme_stylebox_override("panel", sb)
	var text := Label.new()
	text.text = CONTROLS
	text.add_theme_font_size_override("font_size", 13)
	_help.add_child(text)
	layer.add_child(_help)
	_help.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)


func _process(dt: float) -> void:
	bench.bench_process(dt)
	_draw_marks()
	_update_hud()


func _input(e: InputEvent) -> void:
	if _builder_input(e):
		get_viewport().set_input_as_handled()
		return
	bench.bench_input(e)


func _unhandled_input(e: InputEvent) -> void:
	bench.bench_unhandled_input(e)


func pause_allowed() -> bool:
	return bench.pause_allowed()


# --------------------------------------------------------------------------- keys

func _builder_input(e: InputEvent) -> bool:
	if e is InputEventKey and e.pressed and not e.echo:
		var k := e as InputEventKey
		if k.keycode == KEY_Y and k.shift_pressed:
			_next_kind()
			return true
		if k.keycode == KEY_Y:
			_only_tool("panel")
			_has_corner = false
			message = "panel tool %s (%s)" % ["ON" if panel_tool else "off", _kind_text()]
			return true
		if k.keycode == KEY_F2:
			toggle_preview()
			return true
		if k.keycode == KEY_F3 and k.shift_pressed:
			circuit = next_circuit(bench.recipe, circuit)
			message = "lamp circuit: " + circuit
			return true
		if k.keycode == KEY_F3:
			_only_tool("lamp")
			message = "lamp tool %s (circuit %s)" % ["ON" if lamp_tool else "off", circuit]
			return true
		if k.keycode == KEY_F4 and k.shift_pressed:
			point_kind = POINT_KINDS[(POINT_KINDS.find(point_kind) + 1) % POINT_KINDS.size()]
			message = "point kind: " + point_kind
			return true
		if k.keycode == KEY_F4:
			_only_tool("point")
			message = "point tool %s (%s)" % ["ON" if point_tool else "off", point_kind]
			return true
	if e is InputEventKey and e.pressed and not e.echo:
		var k := e as InputEventKey
		if k.keycode == KEY_F11:
			_help.visible = not _help.visible
			return true
		if k.keycode == KEY_F12:
			var nm := bench.recipe.name if bench.recipe.name != "untitled" else "house_wing"
			var path := _save_as(nm)
			if path == "":
				message = "could not save %s" % nm
			else:
				var lp := layout_path(layout_name)
				message = use_in_layout(lp, "house/" + path.get_file().get_basename(), k.shift_pressed)
			return true
		if k.keycode == KEY_F7 and k.shift_pressed:
			var kinds := HauntFurniture.IDS
			furniture_kind = String(kinds[(kinds.find(StringName(furniture_kind)) + 1) % kinds.size()])
			message = "furniture: %s, turn %d" % [furniture_kind, furniture_turn]
			return true
		if k.keycode == KEY_F7 and k.ctrl_pressed:
			furniture_turn = (furniture_turn + 1) % 4
			message = "furniture: %s, turn %d" % [furniture_kind, furniture_turn]
			return true
		if k.keycode == KEY_F7:
			_only_tool("furniture")
			message = "furniture tool %s (%s)" % ["ON" if furniture_tool else "off", furniture_kind]
			return true
		if k.keycode == KEY_F8:
			_only_tool("room")
			_has_corner = false
			message = "room tool %s" % ("ON" if room_tool else "off")
			return true
	if (furniture_tool or room_tool) and e is InputEventMouseButton and e.pressed:
		var mb := e as InputEventMouseButton
		var front := _cursor_front()
		if front.is_empty():
			message = "aim at a brick"
			return true
		var c: Vector3i = front.cell
		if furniture_tool and mb.button_index == MOUSE_BUTTON_LEFT:
			message = "furniture %s" % add_furniture(bench.recipe, c, furniture_kind, furniture_turn)
		elif furniture_tool and mb.button_index == MOUSE_BUTTON_RIGHT:
			var gone := remove_near(bench.recipe, "furniture", c)
			message = ("%s removed" % gone) if gone != "" else "nothing there"
		elif room_tool and mb.button_index == MOUSE_BUTTON_LEFT:
			if not _has_corner:
				_corner = c
				_has_corner = true
				message = "room corner %s: now the opposite corner" % str(c)
			else:
				var id := add_room(bench.recipe, _corner, c)
				_has_corner = false
				message = "room %s" % id
		elif room_tool and mb.button_index == MOUSE_BUTTON_RIGHT:
			var id := room_at(bench.recipe, c)
			if id != "":
				remove_room(bench.recipe, id)
				message = "room %s removed" % id
			_has_corner = false
		return true
	if (lamp_tool or point_tool) and e is InputEventMouseButton and e.pressed:
		var mb := e as InputEventMouseButton
		var front := _cursor_front()
		if front.is_empty():
			message = "aim at a brick"
			return true
		var c: Vector3i = front.cell
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if lamp_tool:
				var id := add_lamp(bench.recipe, c, circuit)
				message = "lamp %s on %s at %s" % [id, circuit, str(c)]
			else:
				var id := add_point(bench.recipe, c, point_kind)
				message = "point %s at %s" % [id, str(c)]
			return true
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			var gone := remove_near(bench.recipe, "lamps" if lamp_tool else "points", c)
			message = ("%s removed" % gone) if gone != "" else "nothing there"
			return true
	if panel_tool and e is InputEventMouseButton and e.pressed:
		var mb := e as InputEventMouseButton
		var hit := _cursor_cell()
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if hit.is_empty():
				message = "aim at a wall brick"
			elif not _has_corner:
				_corner = hit.cell
				_has_corner = true
				message = "corner %s: now the opposite corner" % str(_corner)
			else:
				var m := mark_panel(_corner, hit.cell)
				_has_corner = false
				message = "panel %s (%s) %s..%s" % [m.id, m.panel, str(BuildRecipe.cell_from(m.lo)),
						str(BuildRecipe.cell_from(m.hi))]
			return true
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			if not hit.is_empty():
				var id := panel_at(bench.recipe, hit.cell)
				if id != "" and EstateShell.remove_panel_mark(bench.recipe, id):
					message = "panel %s removed" % id
			_has_corner = false
			return true
	return false


func _next_kind() -> void:
	var kinds := EstatePanels.KINDS
	if panel_kind == "tool_lock" and lock_tool != TOOLS[TOOLS.size() - 1]:
		lock_tool = TOOLS[TOOLS.find(lock_tool) + 1]
	else:
		panel_kind = kinds[(kinds.find(panel_kind) + 1) % kinds.size()]
		lock_tool = TOOLS[0]
	message = "next panel: " + _kind_text()


func _kind_text() -> String:
	return panel_kind + (" (%s)" % lock_tool if panel_kind == "tool_lock" else "")


## The recipe cell of the brick under the cursor, frame 0 only: {cell} or {}.
func _cursor_cell() -> Dictionary:
	var ray := bench._mouse_ray()
	var hit: Dictionary = bench._first_hit(ray[0], ray[1])
	if hit.is_empty() or int(hit.get("block", -1)) < 0 or int(hit.frame) != int(bench.asm.frames[0]):
		return {}
	return {"cell": bench._cell_in(int(hit.frame), hit.point)}


## The empty cell in front of the face under the cursor (the ray backed off
## the brick it hit): where a lamp or a point goes. {cell} or {}.
func _cursor_front() -> Dictionary:
	var ray := bench._mouse_ray()
	var hit: Dictionary = bench._first_hit(ray[0], ray[1])
	if hit.is_empty() or int(hit.get("block", -1)) < 0 or int(hit.frame) != int(bench.asm.frames[0]):
		return {}
	var back: Vector3 = hit.point - (ray[1] as Vector3) * BrickWorld.get_cell_size().y * 0.6
	return {"cell": bench._cell_in(int(hit.frame), back)}


## One tool on at a time: `which` toggled, the others off.
func _only_tool(which: String) -> void:
	var was := {"panel": panel_tool, "lamp": lamp_tool, "point": point_tool,
			"furniture": furniture_tool, "room": room_tool}
	panel_tool = which == "panel" and not was.panel
	lamp_tool = which == "lamp" and not was.lamp
	point_tool = which == "point" and not was.point
	furniture_tool = which == "furniture" and not was.furniture
	room_tool = which == "room" and not was.room


# --------------------------------------------------------------------------- the level

## Where layout `name` is written: the pack's file if there is one (in the
## editor), else the estate pack's own path.
static func layout_path(layout_id: String) -> String:
	var found := ContentPacks.resolve("layouts/%s.json" % layout_id)
	return found if found != "" else "res://content/estate/layouts/%s.json" % layout_id


## Put build `build` (e.g. "house/east_wing") into the layout at `path`: as
## wing 0 (its place and turn kept: where the stand-in stood), or with `add`
## as a new wing beside the last (12 studs further along x). A build already
## in the layout is left where it is. Returns what happened, for the HUD.
static func use_in_layout(path: String, build: String, add: bool) -> String:
	var layout := {}
	if FileAccess.file_exists(path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			layout = parsed
	if layout.is_empty():
		layout = {"world": "estate_grounds", "spawn": [0, 2, 24], "far_tiles": 12, "wings": []}
	var wings: Array = layout.get("wings", [])
	for w in wings:
		if str(w.get("build", "")) == build:
			return "%s is already in %s" % [build, path.get_file()]
	if add or wings.is_empty():
		var at := [0, 0]
		if not wings.is_empty():
			var last: Array = wings[wings.size() - 1].get("at", [0, 0])
			at = [int(last[0]) + 48, int(last[1])]
		wings.append({"build": build, "at": at, "turn": 0})
	else:
		var was := str(wings[0].get("build", ""))
		wings[0]["build"] = build
		layout["wings"] = wings
		_write_layout(path, layout)
		return "%s replaces %s in %s" % [build, was, path.get_file()]
	layout["wings"] = wings
	_write_layout(path, layout)
	return "%s added to %s" % [build, path.get_file()]


static func _write_layout(path: String, layout: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(layout, "\t") + "\n")
		f.close()


# --------------------------------------------------------------------------- furniture and rooms

## A piece of estate furniture (HauntFurniture `kind`) at `cell`, turned. Returns its id.
static func add_furniture(r: BuildRecipe, cell: Vector3i, kind: String, turn: int) -> String:
	var est := _estate(r)
	var list: Array = est.get("furniture", [])
	var used := {}
	for f in list:
		used[str(f.get("id", ""))] = true
	var n := 1
	while used.has("%s_%d" % [kind, n]):
		n += 1
	var id := "%s_%d" % [kind, n]
	list.append({"id": id, "kind": kind, "at": [cell.x, cell.y, cell.z], "turn": turn})
	est["furniture"] = list
	return id


## A room from floor corner `a` to `b`, ROOM_PLATES tall. Returns its id.
static func add_room(r: BuildRecipe, a: Vector3i, b: Vector3i) -> String:
	var est := _estate(r)
	var list: Array = est.get("rooms", [])
	var lo := a.min(b)
	var hi := a.max(b)
	hi.y = lo.y + ROOM_PLATES - 1
	var used := {}
	for m in list:
		used[str(m.get("id", ""))] = true
	var n := 1
	while used.has("room_%d" % n):
		n += 1
	var id := "room_%d" % n
	list.append({"id": id, "lo": [lo.x, lo.y, lo.z], "hi": [hi.x, hi.y, hi.z]})
	est["rooms"] = list
	return id


static func room_at(r: BuildRecipe, cell: Vector3i) -> String:
	for m in (r.meta.get("estate", {}) as Dictionary).get("rooms", []):
		if EstateShell._in_box(cell, BuildRecipe.cell_from(m.lo), BuildRecipe.cell_from(m.hi)):
			return str(m.id)
	return ""


static func remove_room(r: BuildRecipe, id: String) -> void:
	var est := _estate(r)
	est["rooms"] = (est.get("rooms", []) as Array).filter(func(m) -> bool: return str(m.get("id", "")) != id)


static func _estate(r: BuildRecipe) -> Dictionary:
	if not r.meta.has("estate"):
		r.meta["estate"] = {}
	return r.meta["estate"]


# --------------------------------------------------------------------------- lamps and points

## The next circuit name: the ones the build's lamps use, in order, then a new one.
static func next_circuit(r: BuildRecipe, now: String) -> String:
	var names: Array[String] = []
	for m: Dictionary in EstateLamps.lamp_marks(r):
		if not names.has(str(m.circuit)):
			names.append(str(m.circuit))
	var n := 1
	while names.has("circuit_%d" % n):
		n += 1
	names.append("circuit_%d" % n)
	var i := names.find(now)
	return names[(i + 1) % names.size()]


## A lamp at `cell` on `circuit`. Returns its id.
static func add_lamp(r: BuildRecipe, cell: Vector3i, on_circuit: String) -> String:
	var used := {}
	for m: Dictionary in EstateLamps.lamp_marks(r):
		used[str(m.id)] = true
	var n := 1
	while used.has("%s_l%d" % [on_circuit, n]):
		n += 1
	var id := "%s_l%d" % [on_circuit, n]
	EstateLamps.set_lamp_mark(r, {"id": id, "circuit": on_circuit, "at": [cell.x, cell.y, cell.z]})
	return id


## A point of `kind` at `cell`. Returns its id ("spawn", "relic_1" ...: a
## point the game looks up by id is renamed in the file).
static func add_point(r: BuildRecipe, cell: Vector3i, kind: String) -> String:
	if not r.meta.has("estate"):
		r.meta["estate"] = {}
	var est: Dictionary = r.meta["estate"]
	var list: Array = est.get("points", [])
	var used := {}
	for p in list:
		used[str(p.get("id", ""))] = true
	var id := kind
	var n := 1
	while used.has(id):
		n += 1
		id = "%s_%d" % [kind, n]
	list.append({"id": id, "kind": kind, "at": [cell.x, cell.y, cell.z]})
	est["points"] = list
	return id


## Take away the lamp or point (`list` "lamps" / "points") nearest `cell`,
## within two cells. Returns its id, or "".
static func remove_near(r: BuildRecipe, list_name: String, cell: Vector3i) -> String:
	var est: Dictionary = r.meta.get("estate", {})
	var list: Array = est.get(list_name, [])
	var best := -1
	var best_d := 5
	for i in list.size():
		var d := (BuildRecipe.cell_from(list[i].get("at")) - cell).abs()
		var dd := d.x + d.y + d.z
		if dd < best_d:
			best_d = dd
			best = i
	if best < 0:
		return ""
	var id := str(list[best].get("id", ""))
	list.remove_at(best)
	est[list_name] = list
	return id


# --------------------------------------------------------------------------- panels

## A panel over the box with corners `a` and `b` (recipe cells), grown
## through the wall's thickness, in the kind chosen. Returns its mark.
func mark_panel(a: Vector3i, b: Vector3i) -> Dictionary:
	var f := int(bench.asm.frames[0])
	var solid := func(c: Vector3i) -> bool: return bench.world.is_solid(f, c)
	var box := panel_box(a, b, solid)
	var m := {"id": next_id(bench.recipe, panel_kind), "panel": panel_kind,
			"lo": [box[0].x, box[0].y, box[0].z], "hi": [box[1].x, box[1].y, box[1].z],
			"starts": "broken" if panel_kind == "rebuild_gap" else "intact"}
	if panel_kind == "tool_lock":
		m["tool"] = lock_tool
	EstateShell.set_panel_mark(bench.recipe, m)
	return m


## The box [lo, hi] spanned by `a` and `b`, grown along the wall's thin axis
## (x or z, whichever the two corners differ less in) for as long as the cells
## next to it are solid -- `solid(cell) -> bool` -- so the panel takes the
## whole thickness of the wall.
static func panel_box(a: Vector3i, b: Vector3i, solid: Callable) -> Array:
	var lo := a.min(b)
	var hi := a.max(b)
	var thin := Vector3i(0, 0, 1) if (hi.z - lo.z) <= (hi.x - lo.x) else Vector3i(1, 0, 0)
	for side in [-1, 1]:
		for step in 16:
			var probe: Vector3i = (lo if side < 0 else hi) + thin * side
			# The whole face of the box on that side must be wall.
			var all_solid := true
			var u0 := lo.z if thin.x == 1 else lo.x
			var u1 := hi.z if thin.x == 1 else hi.x
			for y in range(lo.y, hi.y + 1):
				for u in range(u0, u1 + 1):
					var c := Vector3i(probe.x, y, u) if thin.x == 1 else Vector3i(u, y, probe.z)
					if not solid.call(c):
						all_solid = false
						break
				if not all_solid:
					break
			if not all_solid:
				break
			if side < 0:
				lo += thin * side
			else:
				hi += thin * side
	return [lo, hi]


## An unused id for a panel of `kind`: "window_1", "window_2" ...
static func next_id(r: BuildRecipe, kind: String) -> String:
	var used := {}
	for m: Dictionary in EstateShell.panel_marks(r):
		used[str(m.id)] = true
	var n := 1
	while used.has("%s_%d" % [kind, n]):
		n += 1
	return "%s_%d" % [kind, n]


## The panel whose box holds `cell`, or "".
static func panel_at(r: BuildRecipe, cell: Vector3i) -> String:
	for m: Dictionary in EstateShell.panel_marks(r):
		if EstateShell._in_box(cell, BuildRecipe.cell_from(m.lo), BuildRecipe.cell_from(m.hi)):
			return str(m.id)
	return ""


# --------------------------------------------------------------------------- preview

## The bake preview on or off: the build as EstateShell draws it, beside it.
func toggle_preview() -> void:
	if preview != null:
		preview.queue_free()
		preview = null
		message = "bake preview off"
		return
	preview = make_preview(bench.recipe)
	add_child(preview)
	preview.global_transform = _preview_at()
	var s := preview.stats
	message = "bake preview: %d tiles, %d bricks, %d tris, %d studs (%d open), %d shapes, %d panels (%d bricks), %.0f ms" % [
			s.tiles, s.bricks, s.tris, s.studs, s.open_studs, s.shapes, s.panels, s.panel_bricks, s.ms]
	print("[estate-builder] ", message)


static func make_preview(r: BuildRecipe) -> EstateShell:
	var shell := EstateShell.new()
	shell.name = "BakePreview"
	shell.build_from(r)
	return shell


## Beside the build: its origin's place in the bench's frame 0, moved along x
## past the build's far side.
func _preview_at() -> Transform3D:
	var f := int(bench.asm.frames[0])
	var cell := BrickWorld.get_cell_size()
	var b: Array = bench.recipe.bounds()
	var lo: Vector3i = b[0]
	var size: Vector3i = b[1]
	var at := bench.world.get_chunk_transform(f) * Vector3(lo.x * cell.x, lo.y * cell.y, lo.z * cell.z)
	return Transform3D(Basis(), at + Vector3(size.x * cell.x + PREVIEW_GAP, 0.0, 0.0))


# --------------------------------------------------------------------------- saving

## Saved into the estate pack's house folder (a hook: BrickBench._save_as).
func _save_as(build_name: String, room_kind: String = "", tags: Dictionary = {}) -> String:
	var dir := HOUSE_DIR
	if not OS.has_feature("editor") and not DirAccess.dir_exists_absolute(HOUSE_DIR):
		dir = UserPaths.LIBRARY + "builds/estate/house/"
	bench.recipe.name = build_name
	var path := dir + BrickBench.slug(build_name) + ".json"
	if room_kind != "" or not tags.is_empty():
		pass   # rooms and items are the workshop's; a house build has neither
	return path if bench._write(path) else ""


# --------------------------------------------------------------------------- drawing

func _draw_marks() -> void:
	var marks := EstateShell.panel_marks(bench.recipe)
	var est: Dictionary = bench.recipe.meta.get("estate", {})
	var lamps: Array = est.get("lamps", [])
	var points: Array = est.get("points", [])
	var furn: Array = est.get("furniture", [])
	var room_list: Array = est.get("rooms", [])
	var version := hash([marks, lamps, points, furn, room_list]) + (1 if _has_corner else 0) + (2 if panel_tool else 0)
	if version == _drawn_version:
		return
	_drawn_version = version
	for l in _labels:
		l.queue_free()
	_labels.clear()
	var im := ImmediateMesh.new()
	_marks_mesh.mesh = im
	if marks.is_empty() and lamps.is_empty() and points.is_empty() and furn.is_empty() \
			and room_list.is_empty() and not _has_corner:
		return
	var f := int(bench.asm.frames[0])
	var xf := bench.world.get_chunk_transform(f)
	var cell := BrickWorld.get_cell_size()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for m: Dictionary in marks:
		var lo := BuildRecipe.cell_from(m.lo)
		var hi := BuildRecipe.cell_from(m.hi) + Vector3i.ONE
		var col: Color = KIND_COLOURS.get(str(m.panel), Color.WHITE)
		var a := Vector3(lo) * cell
		var b := Vector3(hi) * cell
		_wire(im, xf, a, b, col)
		var l := Label3D.new()
		l.text = "%s%s" % [m.id, (" [%s]" % m.tool) if m.has("tool") else ""]
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.no_depth_test = true
		l.modulate = col
		l.pixel_size = 0.004
		add_child(l)
		l.global_position = xf * ((a + b) * 0.5 + Vector3(0, (b.y - a.y) * 0.5 + 0.15, 0))
		_labels.append(l)
	if _has_corner:
		var a := Vector3(_corner) * cell
		_wire(im, xf, a, a + cell, Color.YELLOW)
	for l in lamps:
		var a := Vector3(BuildRecipe.cell_from(l.at)) * cell
		_wire(im, xf, a, a + cell, Color(1.0, 0.9, 0.3))
		_label(xf * (a + cell * 0.5 + Vector3(0, 0.2, 0)), "%s (%s)" % [l.id, l.circuit], Color(1.0, 0.9, 0.3))
	for fu in furn:
		var a := Vector3(BuildRecipe.cell_from(fu.at)) * cell
		_wire(im, xf, a, a + Vector3(cell.x * 2, cell.y * 6, cell.z * 2), Color(0.6, 0.4, 0.2))
		_label(xf * (a + Vector3(cell.x, cell.y * 7, cell.z)), "%s (%d)" % [fu.id, int(fu.get("turn", 0))],
				Color(0.9, 0.7, 0.4))
	for m in room_list:
		var a := Vector3(BuildRecipe.cell_from(m.lo)) * cell
		var b := Vector3(BuildRecipe.cell_from(m.hi) + Vector3i.ONE) * cell
		_wire(im, xf, a, b, Color(0.3, 1.0, 0.9))
		_label(xf * Vector3((a.x + b.x) * 0.5, b.y, (a.z + b.z) * 0.5), str(m.id), Color(0.3, 1.0, 0.9))
	for p in points:
		var a := Vector3(BuildRecipe.cell_from(p.at)) * cell
		_wire(im, xf, a, a + cell, Color(1.0, 0.3, 1.0))
		_label(xf * (a + cell * 0.5 + Vector3(0, 0.2, 0)), str(p.id), Color(1.0, 0.3, 1.0))
	im.surface_end()


func _label(at: Vector3, text: String, col: Color) -> void:
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.modulate = col
	l.pixel_size = 0.003
	add_child(l)
	l.global_position = at
	_labels.append(l)


static func _wire(im: ImmediateMesh, xf: Transform3D, a: Vector3, b: Vector3, col: Color) -> void:
	var c := [Vector3(a.x, a.y, a.z), Vector3(b.x, a.y, a.z), Vector3(b.x, a.y, b.z), Vector3(a.x, a.y, b.z),
			Vector3(a.x, b.y, a.z), Vector3(b.x, b.y, a.z), Vector3(b.x, b.y, b.z), Vector3(a.x, b.y, b.z)]
	for e in [[0, 1], [1, 2], [2, 3], [3, 0], [4, 5], [5, 6], [6, 7], [7, 4], [0, 4], [1, 5], [2, 6], [3, 7]]:
		im.surface_set_color(col)
		im.surface_add_vertex(xf * (c[e[0]] as Vector3))
		im.surface_set_color(col)
		im.surface_add_vertex(xf * (c[e[1]] as Vector3))


func _update_hud() -> void:
	var n := EstateShell.panel_marks(bench.recipe).size()
	_hud.text = ("ESTATE BUILDER   Y panels: %s (%s)   F3 lamps: %s (%s)   F4 points: %s (%s)\n"
			+ "F7 furniture: %s (%s, turn %d)   F8 rooms: %s   F2 preview: %s   F12 use in %s   panels: %d\n%s") % [
			"ON" if panel_tool else "off", _kind_text(), "ON" if lamp_tool else "off", circuit,
			"ON" if point_tool else "off", point_kind, "ON" if furniture_tool else "off", furniture_kind,
			furniture_turn, "ON" if room_tool else "off", "on" if preview != null else "off", layout_name, n, message]
