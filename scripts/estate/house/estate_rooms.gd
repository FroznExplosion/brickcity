class_name EstateRooms
extends Node
## A wing's rooms and what is streamed by room (Docs/EstateHouse.md 9.1, 9.13):
## the shell stays loaded, the CONTENTS come and go by room -- furniture (laid
## as breakable builds in DefenseBricks) and lamps (lit only while their room
## is up). The choice is the city's RoomStreaming rule (Interiors.md 8.15):
## the room the eye is in, then up to NEAR_PICKS rooms within NEAR_RANGE,
## nearest first, then VIEW_PICKS rooms in view; a room that drops out of the
## choice stays up LINGER_MS.
##
## A room is a box in the build, recipe.meta["estate"]["rooms"]:
##     {"id", "lo": [cell], "hi": [cell]}
## furniture is recipe.meta["estate"]["furniture"]:
##     {"id", "kind" (HauntFurniture id: chair, table, lamp, bookcase, piano),
##      "at": [cell], "turn": 0-3}
## in the room whose box holds its cell. A lamp belongs to the room holding it.
##
## Every RESCAN_MS from the viewport's camera; `choose` and `apply` take the
## eye, the frustum and the clock as arguments, for probes.
##
## Not yet: a piece of furniture that has been hit is released with its room
## like any other (furniture state is the mission's, when it has one).

const CAP := 8
const VIEW_PICKS := 2
const NEAR_PICKS := CAP - VIEW_PICKS
const NEAR_RANGE := 20.0
const LINGER_MS := 3000
const RESCAN_MS := 250

var shell: EstateShell
var bricks: DefenseBricks
var lamps: EstateLamps
## id -> {lo, hi, box (local AABB), furniture: [{id, kind, at, turn, laid}], lamps: [ids], up, seen_ms}
var rooms := {}
var laid_count := 0

var _next_scan := 0


func _init() -> void:
	name = "Rooms"


static func room_marks(r: BuildRecipe) -> Array:
	return (r.meta.get("estate", {}) as Dictionary).get("rooms", [])


func setup(p_shell: EstateShell, r: BuildRecipe, p_bricks: DefenseBricks, p_lamps: EstateLamps) -> void:
	shell = p_shell
	bricks = p_bricks
	lamps = p_lamps
	var cell := BrickWorld.get_cell_size()
	for m in room_marks(r):
		var lo := BuildRecipe.cell_from(m.lo)
		var hi := BuildRecipe.cell_from(m.hi)
		var a := shell.cell_position(lo)
		var b := shell.cell_position(hi + Vector3i.ONE)
		rooms[str(m.id)] = {"lo": lo, "hi": hi, "box": AABB(a, b - a), "furniture": [], "lamps": [],
				"up": false, "seen_ms": -LINGER_MS}
	for f in (r.meta.get("estate", {}) as Dictionary).get("furniture", []):
		var id := room_of(BuildRecipe.cell_from(f.at))
		if id != "":
			(rooms[id].furniture as Array).append({"id": str(f.id), "kind": str(f.kind),
					"at": BuildRecipe.cell_from(f.at), "turn": int(f.get("turn", 0)), "laid": {}})
	if lamps != null:
		for lid: String in lamps.lamps:
			var id := room_of(BuildRecipe.cell_from(lamps.lamps[lid].mark.at))
			if id != "":
				(rooms[id].lamps as Array).append(lid)
				lamps.set_up(lid, false)


func _exit_tree() -> void:
	for id: String in rooms:
		_set_up(id, false)


## The room whose box holds `cell`, or "".
func room_of(cell: Vector3i) -> String:
	for id: String in rooms:
		var r: Dictionary = rooms[id]
		if EstateShell._in_box(cell, r.lo, r.hi):
			return id
	return ""


func _process(_dt: float) -> void:
	var now := Time.get_ticks_msec()
	if now < _next_scan or shell == null:
		return
	_next_scan = now + RESCAN_MS
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		apply(choose(cam.global_position, cam.get_frustum(), now), now)


## The rooms to have up for an eye at `eye` (world), frustum `planes`, at `now_ms`.
func choose(eye: Vector3, planes: Array, now_ms: int) -> Dictionary:
	var local := shell.global_transform.affine_inverse() * eye if shell.is_inside_tree() \
			else shell.transform.affine_inverse() * eye
	var want := {}
	var near := []
	var view := []
	for id: String in rooms:
		var box: AABB = rooms[id].box
		var d := local.distance_to(local.clamp(box.position, box.end))
		if d <= 0.0:
			want[id] = true
		elif d < NEAR_RANGE:
			near.append([d, id])
		elif not planes.is_empty() and EstateShellNear._in_view(_world_box(box), planes):
			view.append([d, id])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	view.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for i in mini(near.size(), NEAR_PICKS):
		want[near[i][1]] = true
	for i in mini(view.size(), VIEW_PICKS):
		want[view[i][1]] = true
	for id: String in rooms:
		if want.has(id):
			rooms[id].seen_ms = now_ms
		elif rooms[id].up and now_ms - int(rooms[id].seen_ms) < LINGER_MS:
			want[id] = true      # lingers
	return want


func _world_box(box: AABB) -> AABB:
	return shell.global_transform * box if shell.is_inside_tree() else shell.transform * box


## Up exactly the rooms in `want`.
func apply(want: Dictionary, _now_ms: int) -> void:
	for id: String in rooms:
		var up: bool = want.has(id)
		if up != bool(rooms[id].up):
			_set_up(id, up)


func is_up(id: String) -> bool:
	return bool(rooms.get(id, {}).get("up", false))


func _set_up(id: String, up: bool) -> void:
	var r: Dictionary = rooms[id]
	r.up = up
	for f: Dictionary in r.furniture:
		if up and (f.laid as Dictionary).is_empty():
			f.laid = _lay_furniture(f)
			laid_count += 1
		elif not up and not (f.laid as Dictionary).is_empty():
			_clear(f.laid)
			f.laid = {}
			laid_count -= 1
	if lamps != null:
		for lid: String in r.lamps:
			lamps.set_up(lid, up)


func _lay_furniture(f: Dictionary) -> Dictionary:
	if bricks == null or not is_instance_valid(bricks):
		return {}
	var rec := HauntFurniture.recipe(StringName(f.kind))
	if rec == null or rec.is_empty():
		return {}
	var cell := BrickWorld.get_cell_size()
	var local := Transform3D(Basis(Vector3.UP, int(f.turn) * PI * 0.5),
			shell.cell_position(f.at) + Vector3(cell.x, 0.0, cell.z) * 0.5)
	var sx := shell.global_transform if shell.is_inside_tree() else shell.transform
	return bricks.lay(rec, sx * local)


func _clear(laid: Dictionary) -> void:
	if laid.is_empty() or bricks == null or not is_instance_valid(bricks):
		return
	PhysicsServer3D.free_rid(laid.body)
	if is_instance_valid(laid.mesh):
		(laid.mesh as Node).queue_free()
	bricks.world.release_chunk(int(laid.chunk))
