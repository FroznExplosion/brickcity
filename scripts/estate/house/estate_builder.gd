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
##   F2         the bake preview: the build as the game draws it (EstateShell:
##              closed tiles, studs, panels out), beside the build, with its
##              counts.
##   save       into content/estate/builds/house/ (the player's library in an
##              exported game, where res:// cannot be written).
##
## Panels are kept in recipe.meta["estate"]["panels"] (EstateShell.panel_marks).

const HOUSE_DIR := "res://content/estate/builds/house/"
const KIND_COLOURS := {"window": Color(0.45, 0.75, 1.0), "weak_wall": Color(1.0, 0.6, 0.2),
		"rebuild_gap": Color(0.4, 1.0, 0.4), "rot": Color(0.6, 0.3, 0.8), "tool_lock": Color(1.0, 0.25, 0.3)}
const TOOLS := ["torch", "freeze", "tether", "plasma"]
## Metres between the build and its preview.
const PREVIEW_GAP := 3.0

var bench := BrickBench.new()
var panel_tool := false
var panel_kind := "window"
var lock_tool := "torch"
var preview: EstateShell = null
var message := ""

var _corner := Vector3i(-1, -1, -1)
var _has_corner := false
var _marks_mesh: MeshInstance3D
var _labels: Array[Label3D] = []
var _hud: Label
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
			panel_tool = not panel_tool
			_has_corner = false
			message = "panel tool %s (%s)" % ["ON" if panel_tool else "off", _kind_text()]
			return true
		if k.keycode == KEY_F2:
			toggle_preview()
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
	var version := hash(marks) + (1 if _has_corner else 0) + (2 if panel_tool else 0)
	if version == _drawn_version:
		return
	_drawn_version = version
	for l in _labels:
		l.queue_free()
	_labels.clear()
	var im := ImmediateMesh.new()
	_marks_mesh.mesh = im
	if marks.is_empty() and not _has_corner:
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
	im.surface_end()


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
	_hud.text = "ESTATE BUILDER   Y panel tool: %s   Shift+Y kind: %s   F2 bake preview: %s   panels: %d\n%s" % [
			"ON" if panel_tool else "off", _kind_text(), "on" if preview != null else "off", n, message]
