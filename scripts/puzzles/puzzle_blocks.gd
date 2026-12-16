class_name PuzzleBlocks
extends RefCounted
## THE PUSHABLE BLOCK (Docs/MinePuzzles.md 4.14, 13): a 2 x 2 stone block a
## brick tall. RMB pushes it a step (STEP studs: one square of a plate grid)
## away from you, along the way you stand from it; shift + RMB pulls it a
## step towards you (so a block pushed into a corner is never stuck). It steps
## up onto a plate or a pressure tile and down off one, and its weight presses
## it (`weighs_on`, read by MineWiring._pressed): the plate puzzles "hold them
## down" and "sum" are made of it (PuzzlePlates). It will not go where there
## is ground or a device, where nothing holds it up, or onto someone standing
## there.
##
## Reaches the world only through `w` (the wiring, untyped: MinePuzzles.md 11).

const ITEM := &"push_block"
## Studs a push or a pull moves it: the plate grids' pitch.
const STEP := 3
const COLOUR := Color(0.5, 0.47, 0.42)


## Where the player stands (terrain frame): the host's, else the first body
## the wiring knows of (a probe's). INF when there is none.
static func _player(w) -> Vector3:
	var h = w.host
	if h != null and h.has_method("player_feet_local"):
		return h.player_feet_local()
	var bodies: Array = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
	return bodies[0] if not bodies.is_empty() else Vector3.INF


static func use(w, c: Vector3i, _d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	var from := _player(w)
	if from == Vector3.INF:
		return false
	var mid: Vector3 = w.device_box(c).get_center()
	var away := Vector3(mid.x - from.x, 0, mid.z - from.z)
	var dir := Vector3i(int(signf(away.x)), 0, 0) if absf(away.x) >= absf(away.z) \
			else Vector3i(0, 0, int(signf(away.z)))
	if dir == Vector3i.ZERO:
		return false
	if how == "use2":
		dir = -dir
	return push(w, c, dir)


## Block `c` a step the way `dir` (a side): on the level, up onto a plate, or
## down off one. True if it went.
static func push(w, c: Vector3i, dir: Vector3i) -> bool:
	var bodies: Array = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
	var someone := false
	for dy in [0, 1, -1]:
		var nc: Vector3i = c + dir * STEP + Vector3i(0, dy, 0)
		if not _fits(w, c, nc, []):
			continue
		if not _fits(w, c, nc, bodies):
			someone = true
			continue
		PuzzleSites.relay(w, c, nc, 0, true)
		PuzzleSites.say(w, "[stone grinds]")
		PuzzleSites.touched(w, nc)
		return true
	PuzzleSites.say(w, "[step back to pull it]" if someone else "[it will not budge]")
	return false


## Would the block at `own` stand at `nc`: its cells free, held up under
## every stud?
static func _fits(w, own: Vector3i, nc: Vector3i, bodies: Array) -> bool:
	# The block's own size (a Sokoban crate is taller: PuzzleSokoban).
	var item: StringName = w.devices[own].item if w.devices.has(own) else ITEM
	var fp: Array = w.footprint(nc, item, 0)
	var lo: Vector3i = fp[0]
	var hi: Vector3i = fp[0]
	for k in fp:
		lo = PuzzleSites._min(lo, k)
		hi = PuzzleSites._max(hi, k)
	if not PuzzleSlide._cells_clear(w, lo, hi + Vector3i(0, w.plates_of(item) - 1, 0), own, bodies):
		return false
	for k in fp:
		if not _holds(w, k + Vector3i.DOWN, own):
			return false
	return true


## Does plate cell `k` hold a block up: ground, or a plate or pressure tile?
static func _holds(w, k: Vector3i, own := Vector3i(1 << 30, 0, 0)) -> bool:
	if w._solid(k):
		return true
	var dv = w._device_at(k)
	if dv == null or dv == own or not w.devices.has(dv):
		return false
	return w.devices[dv].item in [&"puzzle_plate", &"pressure_tile", &"weight_plate"]


## Placing: held up under every stud (ground, a plate, a pressure tile).
static func supported(w, c: Vector3i, item: StringName, facing: int) -> bool:
	for b in w.footprint(c, item, facing):
		if not _holds(w, b + Vector3i.DOWN):
			return false
	return true


## Is a block standing on the device at `c` (a plate, a pressure tile)?
static func weighs_on(w, c: Vector3i) -> bool:
	var d: Dictionary = w.devices[c]
	var top: int = c.y + int(w.plates_of(d.item))
	for k in w.footprint(c, d.item, int(d.facing)):
		var dv = w._device_at(Vector3i(k.x, top, k.z))
		if dv != null and w.devices.has(dv) and w.devices[dv].item in [ITEM, &"sokoban_crate", &"jug", &"statue"] and (dv as Vector3i).y == top:
			return true
	return false


# --- the look -----------------------------------------------------------------

## A stone block, a darker band, four studs on top.
static func build(w, root: Node3D, box: AABB, colour := COLOUR) -> void:
	var stud: float = w._stud
	var h := box.size.y
	w._add_box(root, Vector3(box.size.x * 0.97, h * 0.97, box.size.z * 0.97), Vector3(0, h * 0.485, 0),
			w._mat(colour, 0.8))
	# A dark band a brick up (a tall crate gets one a brick from its top too).
	var band: float = w._plate * 0.48
	for y in ([w._plate, h - w._plate * 1.5] if h > w._plate * 4.5 else [h * 0.3]):
		w._add_box(root, Vector3(box.size.x * 0.99, band, box.size.z * 0.99), Vector3(0, y, 0),
				w._mat(colour.darkened(0.35), 0.8))
	for x in [-0.5, 0.5]:
		for z in [-0.5, 0.5]:
			var cyl := CylinderMesh.new()
			cyl.top_radius = stud * 0.3
			cyl.bottom_radius = stud * 0.3
			cyl.height = w._plate * 0.5
			var mi := MeshInstance3D.new()
			mi.mesh = cyl
			mi.material_override = w._mat(colour, 0.8)
			mi.position = Vector3(x * stud, h + cyl.height * 0.5 - 0.005, z * stud)
			root.add_child(mi)


static func readout() -> Array[String]:
	var out: Array[String] = ["RMB: push it a step away from you; shift+RMB: pull it a step to you",
			"its weight presses a plate"]
	return out
