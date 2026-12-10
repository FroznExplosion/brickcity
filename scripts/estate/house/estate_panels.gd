class_name EstatePanels
extends Node3D
## The house's breakable wall panels (Docs/EstateHouse.md 5 and 9.4): window,
## weak wall, rebuild gap, rot, tool lock. Each is a box of cells marked in
## the build; EstateShell leaves its bricks out of the shell and hands them
## over as a recipe. Here they are laid as a chunk in DefenseBricks (the same
## mesher and shader as the shell and the furniture), thrown when broken, and
## replaced by boards when a window is boarded.
##
## The STATE is not kept here. It belongs to whoever commits the game's
## state (HubState in the hub, EstateNet's state in a mission): a panel is
## "intact", "broken" or "boarded" (HubState.PANEL_STATES). Two sides:
##
##   requests, any machine:  panel_set(id, broken), panel_board(id),
##                           panel_hit(id, amount, element)
##       -> `commit.call("panel_set", [id, state])` when `commit` is set (the
##          host decides and sends it to every machine), else the look is
##          set at once (solo, probes).
##   the look, every machine: show_state(id, state) -- what the committed op
##       calls. Bricks flying are each machine's own.
##
## Added as a child of the shell (its space is the shell's).
##
## A tool lock (kind tool_lock, field `tool`) gets a ToolLock (Capture's,
## Docs/EstateCapture.md 4): aimed at the panel's centre, its open_sink our
## panel_set(id, true); show_state(id, "broken") opens it on every machine.

signal panel_shown(id: String, state: String)

## `bars`: bars across a wing door (Docs/EstateHub.md 8): no hit opens them;
## the hub asks for "broken" when the wing's relic is stabilised (wing_set).
const KINDS := ["window", "weak_wall", "rebuild_gap", "rot", "tool_lock", "bars"]
const STATES := ["intact", "broken", "boarded"]
## A panel's health a brick (panel_hit), in the defense's numbers.
const HP_PER_BRICK := 12.0
## At most this many of a breaking panel's bricks fly as pieces; the rest go.
const MAX_THROWN := 24
const THROW_SPEED := 3.5

var shell: EstateShell
var bricks: DefenseBricks
## func(op: String, args: Array): the state's committer. Unset: looks change at once.
var commit: Callable
## id -> {mark, kind, tool, recipe, lo, hi, look, laid, hp, lock}
var panels := {}

var _rng := RandomNumberGenerator.new()


func _init() -> void:
	name = "Panels"
	_rng.seed = 0x9A1E


## Laid panels own a body each in DefenseBricks' world: freed with the panels.
func _exit_tree() -> void:
	if bricks == null or not is_instance_valid(bricks):
		return
	for p: Dictionary in panels.values():
		_clear(p)


## Take the shell's panels and show each in the state it starts in (the
## mark's "starts", or `states` -- a committed state -- where it has one).
func setup(p_shell: EstateShell, p_bricks: DefenseBricks, states: Dictionary = {}) -> void:
	shell = p_shell
	bricks = p_bricks
	for id: String in shell.panels:
		var sp: Dictionary = shell.panels[id]
		var m: Dictionary = sp.mark
		var panel_kind := str(m.get("panel", "window"))
		if not KINDS.has(panel_kind):
			push_warning("EstatePanels: panel '%s' has an unknown kind '%s'" % [id, panel_kind])
		var start := str(m.get("starts", "broken" if panel_kind == "rebuild_gap" else "intact"))
		panels[id] = {"mark": m, "kind": panel_kind, "tool": str(m.get("tool", "")),
				"recipe": sp.recipe, "lo": sp.lo, "hi": sp.hi, "look": "",
				"laid": {}, "hp": 0.0, "lock": null}
		if panel_kind == "tool_lock":
			_make_lock(id)
		show_state(id, str(states.get(id, start)))


func kind(id: String) -> String:
	return str(panels.get(id, {}).get("kind", ""))


## The room a panel is in (the mark's "room"; "" when not given).
func room(id: String) -> String:
	return str(panels.get(id, {}).get("mark", {}).get("room", ""))


func look(id: String) -> String:
	return str(panels.get(id, {}).get("look", ""))


## The panel's middle, world space (an aim point, the hub's "where").
func centre(id: String) -> Vector3:
	var p: Dictionary = panels[id]
	var cell := BrickWorld.get_cell_size()
	var lo: Vector3i = p.lo
	var hi: Vector3i = p.hi
	var mid := shell.cell_position(lo) + Vector3(hi - lo + Vector3i.ONE) * cell * 0.5
	return shell.global_transform * mid if shell.is_inside_tree() else shell.transform * mid


## The way out of the wall: along the box's thinnest side (world space).
func outward(id: String) -> Vector3:
	var p: Dictionary = panels[id]
	var size: Vector3i = (p.hi as Vector3i) - (p.lo as Vector3i)
	var n := Vector3.FORWARD if size.z <= size.x else Vector3.RIGHT
	return (shell.global_basis if shell.is_inside_tree() else shell.basis) * n


# --------------------------------------------------------------------------- requests

## Break (true) or mend (false) a panel: the host-run function (Estate.md 9).
func panel_set(id: String, broken: bool) -> void:
	_request(id, "broken" if broken else "intact")


## Lay planks into a broken window.
func panel_board(id: String) -> void:
	_request(id, "boarded")


## A hit on a panel: kinetic (element "" or "kinetic") breaks a weak wall,
## anything breaks a window or boards, plasma (element "energy") burns rot;
## a tool lock only opens to its tool (ToolLock). Health from its bricks.
func panel_hit(id: String, amount: float, element: String = "") -> void:
	var p: Dictionary = panels.get(id, {})
	if p.is_empty() or str(p.look) == "broken" or not _hurts(str(p.kind), element):
		return
	p.hp = float(p.hp) - amount
	if float(p.hp) <= 0.0:
		panel_set(id, true)


static func _hurts(k: String, element: String) -> bool:
	match k:
		"weak_wall":
			return element == "" or element == "kinetic"
		"rot":
			return element == "energy"
		"window":
			return true
	return false


## Whether `state` may follow the panel's look (as HubState.legal has it).
func legal(id: String, state: String) -> bool:
	var p: Dictionary = panels.get(id, {})
	if p.is_empty() or not STATES.has(state):
		return false
	var now := str(p.look)
	if state == "boarded":
		return now == "broken" and str(p.kind) == "window"
	if state == "broken":
		return now != "broken"
	return now != "intact"


func _request(id: String, state: String) -> void:
	if commit.is_valid():
		commit.call("panel_set", [id, state])
	elif legal(id, state):
		show_state(id, state)


# --------------------------------------------------------------------------- the look

## Every machine: show panel `id` as `state` (intact, broken, boarded).
func show_state(id: String, state: String) -> void:
	var p: Dictionary = panels.get(id, {})
	if p.is_empty() or str(p.look) == state:
		return
	match state:
		"intact":
			_clear(p)
			_lay(p, p.recipe)
		"boarded":
			_clear(p)
			_lay(p, board_recipe(p.lo, p.hi))
		"broken":
			_throw(id, p)
		_:
			push_warning("EstatePanels: '%s' is not a panel state" % state)
			return
	p.look = state
	var n := 0
	if not (p.laid as Dictionary).is_empty():
		n = bricks.world.get_alive_block_count(int(p.laid.chunk))
	p.hp = n * HP_PER_BRICK
	if p.lock != null:
		(p.lock as ToolLock).set_open(state == "broken")
	panel_shown.emit(id, state)


## Planks across the opening [lo, hi] (cells), on its outer face: a plate
## row every three plates, a gap between, laid along the wall's length.
static func board_recipe(lo: Vector3i, hi: Vector3i) -> BuildRecipe:
	var r := BuildRecipe.new()
	r.name = "boards"
	var along_x := (hi.x - lo.x) >= (hi.z - lo.z)
	var colour := board_colour()
	for y in range(lo.y + 1, hi.y + 1, 3):
		var a := lo.x if along_x else lo.z
		var b := hi.x if along_x else hi.z
		while a <= b:
			var left := b - a + 1
			var run_len := 1
			for l in [8, 6, 4, 3, 2, 1]:
				if l <= left:
					run_len = l
					break
			var part := "plate_1x1" if run_len == 1 else "plate_1x%d_%s" % [run_len, "x" if along_x else "z"]
			var cell := Vector3i(a, y, lo.z) if along_x else Vector3i(lo.x, y, a)
			r.add(part, cell, colour)
			a += run_len
	return r


## The palette's brown (plank wood), or colour 0.
static func board_colour() -> int:
	for c in BrickWorld.get_material_colour_count(0):
		var n := BrickWorld.get_material_colour_name(0, c).to_lower()
		if n.contains("brown") or n.contains("wood") or n.contains("tan"):
			return c
	return 0


func _lay(p: Dictionary, r: BuildRecipe) -> void:
	if r == null or r.is_empty():
		return
	var dims := r.chunk_dims()
	var stud := BrickWorld.get_stud_metres()
	var mid := Vector3(dims.x * stud * 0.5, 0.0, dims.z * stud * 0.5)
	var origin_local := shell.cell_position(r.origin())
	var sx := shell.global_transform if shell.is_inside_tree() else shell.transform
	var xform := Transform3D(sx.basis, sx * origin_local + sx.basis * mid)
	p.laid = bricks.lay(r, xform)


func _clear(p: Dictionary) -> void:
	var laid: Dictionary = p.laid
	if laid.is_empty():
		return
	PhysicsServer3D.free_rid(laid.body)
	if is_instance_valid(laid.mesh):
		(laid.mesh as Node).queue_free()
	bricks.world.release_chunk(int(laid.chunk))
	p.laid = {}


## Broken: the panel's bricks fly out of the wall as pieces (each machine its
## own; nothing about them is sent), the rest go at once.
func _throw(id: String, p: Dictionary) -> void:
	var laid: Dictionary = p.laid
	if laid.is_empty():
		return
	var w := bricks.world
	var chunk := int(laid.chunk)
	var out := outward(id)
	var thrown := 0
	for bid in w.get_block_count(chunk):
		if thrown >= MAX_THROWN:
			break
		if w.get_block_ticks(chunk, bid).is_empty():
			continue
		var split: Dictionary = w.split_island(chunk, PackedInt32Array([bid]))
		if split.is_empty():
			continue
		var side := 1.0 if _rng.randf() < 0.7 else -1.0
		var v := out * side * THROW_SPEED + Vector3(_rng.randf_range(-1, 1), _rng.randf_range(0, 1.5),
				_rng.randf_range(-1, 1))
		bricks.shed(split, v)
		thrown += 1
	_clear(p)


func _make_lock(id: String) -> void:
	var p: Dictionary = panels[id]
	var lock := ToolLock.new()
	lock.name = "Lock_" + id
	lock.panel_id = StringName(id)
	lock.tool = StringName(str(p.tool) if str(p.tool) != "" else "torch")
	var cell := BrickWorld.get_cell_size()
	lock.size = Vector3((p.hi as Vector3i) - (p.lo as Vector3i) + Vector3i.ONE) * cell
	# The panel's bricks are its look and its collision: no placeholder box.
	lock.placeholder = false
	add_child(lock)
	# In the shell's space (this node is the shell's child): its foot under the middle.
	var lo: Vector3i = p.lo
	var mid := shell.cell_position(lo) + lock.size * 0.5
	lock.position = transform.affine_inverse() * (mid - Vector3(0.0, lock.size.y * 0.5, 0.0))
	lock.open_sink = func(pid: StringName) -> void: panel_set(String(pid), true)
	p.lock = lock
