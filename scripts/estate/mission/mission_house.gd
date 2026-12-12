class_name MissionHouse
extends Node3D
## The first relic mission's house as PLACEHOLDER BOX ROOMS (Docs/HauntRun.md
## 10.1, 12.5), until the House chat's static shell lands (Docs/Estate.md 3).
## Everything the mission reads from the house is data here: rooms and their
## doorways, checkpoints, triggers, the Seal's frame and the portal, the
## stands' lanes. The real house will give the same data from its markers.
##
## One floor, at y = 0 (the attic and nursery "upstairs" and the cellar
## "downstairs" are flat for now):
##
##     z +60  garden path (CP0) ............ porch z +12 (front door)
##     z  -4..+12  foyer (x -8..8) -- west door to the cellar (z +4)
##     z -40..-4  hall (x -2..2); off it: library W, nursery E (z -16..-6),
##                attic W, parlour E (z -30..-20)
##     z -56..-40 conservatory (x -8..8): the holdout, the Seal's frame
##     x -30..-8  cellar (z 0..8)  ->  x -52..-30 portal room (z -10..18)

const WALL := 0.3
const H := 3.2
const DOOR_W := 1.8
const DOOR_H := 2.4

## Rooms: id -> {box: AABB (floor box), doors: [{at, along, width}]}.
var rooms := {}
## Checkpoint id -> where a player comes back.
var checkpoints := {
	"cp0": Vector3(0.0, 0.05, 56.0),
	"cp1": Vector3(0.0, 0.05, 2.0),
	"cp2": Vector3(0.0, 0.05, -38.0),
	"cp3": Vector3(0.0, 0.05, -44.0),
	"cp4": Vector3(-28.5, 0.05, 4.0),
	"cp5": Vector3(-34.0, 0.05, 4.0),
}
const PLAYER_START := Vector3(0.0, 0.05, 56.0)
## Walking past here enters the foyer: the entry act (the door slams).
const PORCH_Z := 10.0
const FRONT_DOOR := {"at": Vector3(0.0, 0.0, 12.0), "along": Vector3.RIGHT, "width": DOOR_W + 0.4}
## The conservatory's door from the hall: CP2 with every piece in hand.
const CONSERVATORY_DOOR := Vector3(0.0, 0.0, -40.0)
const FRAME := Vector3(0.0, 0.0, -49.0)
const CELLAR_DOOR := {"at": Vector3(-8.0, 0.0, 4.0), "along": Vector3.BACK, "width": DOOR_W + 0.4}
## The portal room's door: CP4 and the defense.
const PORTAL_DOOR := Vector3(-30.0, 0.0, 4.0)
const PORTAL := Vector3(-44.0, 0.0, 4.0)
## The pieces' rooms and guards (HauntRun.md 10.3).
const PIECE_ROOMS := {"p1": "library", "p2": "nursery", "p3": "attic"}
## The attic stands a stair above the hall (three brick courses, 1.26 m): the
## REBUILD SPOT (HauntRun.md 10.3) is its collapsed stair, built back from the
## players' bricks one brick at a time in front of the attic door.
const ATTIC_FLOOR := 1.26
const STAIR_ID := "attic_stair"
## The stair's low corner (west end against the attic wall, south side).
const STAIR_CORNER := Vector3(-1.85, 0.0, -25.875)
const STAIR_CENTRE := Vector3(-0.8, 0.0, -25.0)
const STAIR_REACH := 2.6
## The house's panels (Docs/EstateHouse.md 5, Estate.md 3), as House's
## EstateShell takes them: one brick build in world cells (a cell is a stud
## by a plate by a stud), its panel marks in meta. The attic stair is a
## REBUILD GAP (starts broken); the conservatory's north wall has two WINDOWS.
const CELL := Vector3(0.35, 0.14, 0.35)
const WINDOWS := {"window_w": -4.0, "window_e": 4.0}
const WINDOW_WALL_Z := -56.0
const WINDOW_SILL := 7          # plates: 0.98 m
const WINDOW_COURSES := 3       # 1.26 m of glass
const GUARDS := {"library": [&"armchair", SpecialBehavior.Kind.MIMIC],
		"nursery": [&"wardrobe", SpecialBehavior.Kind.HANGMAN],
		"attic": [&"chair", SpecialBehavior.Kind.WARDEN]}

var lights := {}            # room id -> Array[OmniLight3D]
var _mat_cache := {}

# --------------------------------------------------------------------------- the layout
## What the mission reads, per house (HauntRun.md 12.10). Each starts as the
## box house's constant above; `read_layout` replaces it from a house build's
## marks. The mission reads these, never the constants.
var player_start := PLAYER_START
var porch_z := PORCH_Z
## A house build's entry room: walking into it is the entry act. "" = the
## box house's porch line (`porch_z`).
var entry_room := ""
var front_door: Dictionary = FRONT_DOOR
var cellar_door: Dictionary = CELLAR_DOOR
var conservatory_door := CONSERVATORY_DOOR
var frame := FRAME
var portal_door := PORTAL_DOOR
var portal := PORTAL
var piece_rooms: Dictionary = PIECE_ROOMS
var guards: Dictionary = GUARDS
var attic_floor := ATTIC_FLOOR
var stair_id := STAIR_ID
var stair_corner := STAIR_CORNER
var stair_centre := STAIR_CENTRE
var stair_reach := STAIR_REACH
var windows: Dictionary = WINDOWS
## Room id -> [[furniture kind, BaseGhost.Archetype, where]]: what wakes there.
var residents := {}
## Room id -> [[where, radius, text]]: what tells the player a room is awake.
var room_triggers := {}
## The house build's cells to the world (identity for the box house).
var xf := Transform3D()
## True once `read_layout` filled the above from a build: no boxes are made.
var from_build := false
## What the build lacked (mark names); those kept the box house's values.
var missing: Array[String] = []
var _lanes := {"holdout": [], "defense": []}
var _stair_r: BuildRecipe
var _stair_cell := Vector3i.ZERO
var _panel_r: BuildRecipe


func _init() -> void:
	residents = {
		"foyer": [[&"coat_rack", BaseGhost.Archetype.MELEE, Vector3(-5, 0, 6)],
			[&"umbrella_stand", BaseGhost.Archetype.MELEE, Vector3(5, 0, 8)],
			[&"portrait", BaseGhost.Archetype.MELEE, Vector3(-6, 0, -1)],
			[&"chandelier", BaseGhost.Archetype.EXPLODER, Vector3(3, 0, 2)]],
		"library": [[&"lamp", BaseGhost.Archetype.MELEE, Vector3(-11, 0, -8)]],
		"nursery": [[&"chair", BaseGhost.Archetype.MELEE, Vector3(11, 0, -8)]],
		"attic": [[&"lamp", BaseGhost.Archetype.EXPLODER, Vector3(-11, 0, -22)]],
		"parlour": [[&"grandfather_clock", BaseGhost.Archetype.MELEE, Vector3(12, 0, -28)],
			[&"plates", BaseGhost.Archetype.MELEE, Vector3(6, 0, -24)]],
	}
	room_triggers = {
		"library": [[Vector3(-12.0, 0.0, -14.0), 1.4, "a book was taken from the shelf"]],
		"nursery": [[Vector3(12.0, 0.0, -14.0), 1.4, "the wardrobe creaked open"]],
		"attic": [[Vector3(-12.0, 0.0, -28.0), 1.4, "a trunk was opened"]],
	}


func _ready() -> void:
	if from_build:
		return
	_rooms()
	_build()


## Has a player at `p` walked into the house (the entry act)?
func entered(p: Vector3) -> bool:
	return in_room(entry_room, p) if entry_room != "" else p.z < porch_z


## Fill the layout from a house build's marks (recipe.meta.estate; Docs/
## HauntRun.md 12.10 lists them), its cells placed in the world by `p_xf`
## (world = p_xf * (cell * CELL)). Call before the house enters the tree. A
## mark the build lacks keeps the box house's value and is named in `missing`.
## The build's own shell (EstateShell) draws the house; this makes no boxes.
func read_layout(r: BuildRecipe, p_xf: Transform3D = Transform3D()) -> void:
	xf = p_xf
	from_build = true
	missing.clear()
	var e: Dictionary = r.meta.get("estate", {})
	rooms = {}
	residents = {}
	room_triggers = {}
	lights = {}
	for m in e.get("rooms", []):
		var lo := BuildRecipe.cell_from(m.lo)
		var hi := BuildRecipe.cell_from(m.hi) + Vector3i.ONE
		var box := xf * AABB(Vector3(lo) * CELL, Vector3(hi - lo) * CELL)
		rooms[str(m.id)] = {"box": box, "doors": []}
		lights[str(m.id)] = []
		residents[str(m.id)] = []
		room_triggers[str(m.id)] = []
	if rooms.is_empty():
		missing.append("rooms")
	var seen := {}
	var pieces := {}
	for m in e.get("rooms", []):
		if str(m.get("piece", "")) != "":
			pieces[str(m.piece)] = str(m.id)
	if not pieces.is_empty():
		piece_rooms = pieces
	else:
		missing.append("piece rooms")
	var cps := {}
	var lane_doors := {}
	var lane_marks := {}
	for p in e.get("points", []):
		var kind := str(p.get("kind", ""))
		var id := str(p.get("id", ""))
		var at := point_at(BuildRecipe.cell_from(p.at))
		seen[kind] = true
		match kind:
			"start":
				player_start = at + Vector3(0, 0.05, 0)
			"checkpoint":
				cps[id] = at + Vector3(0, 0.05, 0)
			"entry":
				entry_room = str(p.get("room", ""))
			"holdout_door":
				conservatory_door = at
			"portal_door":
				portal_door = at
			"seal_frame":
				frame = at
			"portal":
				portal = at
			"door":
				var along := xf.basis * (Vector3.BACK if str(p.get("along", "x")) == "z" else Vector3.RIGHT)
				var d := {"at": at, "along": along.normalized(),
						"width": float(p.get("width", 6)) * CELL.x}
				if id == "front":
					front_door = d
				elif id == "cellar":
					cellar_door = d
				for rid in rooms:
					if in_room(rid, at):
						(rooms[rid].doors as Array).append(d)
			"trigger":
				var rid := str(p.get("room", ""))
				if room_triggers.has(rid):
					(room_triggers[rid] as Array).append([at, float(p.get("radius", 1.4)), str(p.get("text", ""))])
			"lane_door":
				lane_doors["%s|%s" % [str(p.get("stand", "holdout")), str(p.get("lane", id))]] = [at, p]
			"lane_marker":
				var k := "%s|%s" % [str(p.get("stand", "holdout")), str(p.get("lane", ""))]
				if not lane_marks.has(k):
					lane_marks[k] = []
				(lane_marks[k] as Array).append([int(p.get("order", 0)), at])
	if not cps.is_empty():
		checkpoints = cps
		if not seen.has("start") and cps.has("cp0"):
			player_start = cps.cp0
	for need in ["start", "checkpoint", "entry", "holdout_door", "portal_door", "seal_frame", "portal", "door", "lane_door"]:
		if not seen.has(need):
			missing.append(need)
	for k in lane_doors:
		var marks: Array = lane_marks.get(k, [])
		marks.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
		var p: Dictionary = lane_doors[k][1]
		var kk := str(k).split("|")
		if not _lanes.has(kk[0]):
			_lanes[kk[0]] = []
		(_lanes[kk[0]] as Array).append({"id": kk[1], "door": lane_doors[k][0],
				"markers": marks.map(func(m: Array) -> Vector3: return m[1]),
				"opens": int(p.get("opens", 0)), "size": str(p.get("size", "M")),
				"weight": float(p.get("weight", 1.0))})
	var gd := {}
	for f in e.get("furniture", []):
		var at := point_at(BuildRecipe.cell_from(f.at))
		var rid := room_at(at)
		if rid == "":
			continue
		if str(f.get("guard", "")) != "":
			gd[rid] = [StringName(str(f.kind)), SpecialBehavior.Kind.get(str(f.guard).to_upper(), SpecialBehavior.Kind.MIMIC)]
		elif str(f.get("archetype", "")) != "":
			(residents[rid] as Array).append([StringName(str(f.kind)),
					BaseGhost.Archetype.get(str(f.archetype).to_upper(), BaseGhost.Archetype.MELEE), at])
	if not gd.is_empty():
		guards = gd
	else:
		missing.append("guards")
	_read_panels(r, e)


## The build's panels: its windows, and its rebuild gap (the stair): the
## gap's bricks, bottom up, are what the players lay back.
func _read_panels(r: BuildRecipe, e: Dictionary) -> void:
	var wins := {}
	var marks: Array = []
	var pr := BuildRecipe.new()
	pr.name = "House panels"
	pr.kind = "building"
	var gap := {}
	for m in e.get("panels", []):
		var kind := str(m.get("panel", ""))
		if kind == "window":
			wins[str(m.id)] = true
		elif kind == "rebuild_gap" and gap.is_empty():
			gap = m
		else:
			continue
		marks.append(m)
	for i in r.size():
		var c := r.cell_of(i)
		for m in marks:
			if _in_box(c, m):
				pr.add(r.part_of(i), c, r.colour_of(i))
				break
	pr.meta["estate"] = {"panels": marks}
	_panel_r = pr
	if not wins.is_empty():
		windows = wins
	else:
		missing.append("windows")
	if gap.is_empty():
		missing.append("rebuild_gap")
		return
	var lo := BuildRecipe.cell_from(gap.lo)
	var hi := BuildRecipe.cell_from(gap.hi)
	var order: Array = []
	for i in r.size():
		if _in_box(r.cell_of(i), gap):
			order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool:
		return r.cell_of(a).y < r.cell_of(b).y or (r.cell_of(a).y == r.cell_of(b).y and a < b))
	_stair_r = BuildRecipe.new()
	_stair_r.name = "Rebuild gap"
	_stair_r.kind = "building"
	for i in order:
		_stair_r.add(r.part_of(i), r.cell_of(i) - lo, r.colour_of(i))
	_stair_cell = lo
	stair_id = str(gap.id)
	stair_corner = xf * (Vector3(lo) * CELL)
	stair_centre = xf * ((Vector3(lo + hi + Vector3i.ONE)) * 0.5 * CELL)
	stair_centre.y = stair_corner.y
	attic_floor = (xf * (Vector3(hi + Vector3i.ONE) * CELL)).y
	stair_reach = maxf(STAIR_REACH, Vector2((hi - lo).x, (hi - lo).z).length() * CELL.x * 0.5 + 1.0)


static func _in_box(c: Vector3i, m: Dictionary) -> bool:
	var lo := BuildRecipe.cell_from(m.lo)
	var hi := BuildRecipe.cell_from(m.hi)
	return c.x >= lo.x and c.y >= lo.y and c.z >= lo.z and c.x <= hi.x and c.y <= hi.y and c.z <= hi.z


## A build cell's floor centre in the world.
func point_at(c: Vector3i) -> Vector3:
	return xf * ((Vector3(c) + Vector3(0.5, 0.0, 0.5)) * CELL)


## The room `p` stands in, "" if none.
func room_at(p: Vector3) -> String:
	for id in rooms:
		if in_room(id, p):
			return id
	return ""


## The rebuild gap's bricks, bottom up (`extract(0, n)` = the first n laid).
func gap_recipe() -> BuildRecipe:
	return _stair_r if _stair_r != null else stair_recipe()


## Where the gap's bricks go: its low corner cell's transform in the world.
func gap_transform(part: BuildRecipe) -> Transform3D:
	var d := part.chunk_dims()
	var stud := BrickWorld.get_stud_metres()
	var c := _stair_cell if _stair_r != null else stair_cell()
	return xf * Transform3D(Basis(), Vector3(c) * CELL + Vector3(d.x * stud * 0.5, 0.0, d.z * stud * 0.5))


## The panels as one build for EstateShell, and where its shell stands.
func panels_build() -> BuildRecipe:
	return _panel_r if _panel_r != null else panel_recipe()


func panels_transform(r: BuildRecipe) -> Transform3D:
	var o := r.origin()
	return xf * Transform3D(Basis(), Vector3(o.x * CELL.x, o.y * CELL.y, o.z * CELL.z))


func _rooms() -> void:
	rooms["foyer"] = {"box": AABB(Vector3(-8, 0, -4), Vector3(16, H, 16)), "doors": [
		{"at": Vector3(0, 0, 12), "along": Vector3.RIGHT, "width": DOOR_W + 0.4},
		{"at": Vector3(0, 0, -4), "along": Vector3.RIGHT, "width": DOOR_W + 0.4},
		CELLAR_DOOR]}
	rooms["library"] = {"box": AABB(Vector3(-14, 0, -16), Vector3(12, H, 10)), "doors": [
		{"at": Vector3(-2, 0, -11), "along": Vector3.BACK, "width": DOOR_W + 0.4}]}
	rooms["nursery"] = {"box": AABB(Vector3(2, 0, -16), Vector3(12, H, 10)), "doors": [
		{"at": Vector3(2, 0, -11), "along": Vector3.BACK, "width": DOOR_W + 0.4}]}
	rooms["attic"] = {"box": AABB(Vector3(-14, 0, -30), Vector3(12, H, 10)), "doors": [
		{"at": Vector3(-2, 0, -25), "along": Vector3.BACK, "width": DOOR_W + 0.4}]}
	rooms["parlour"] = {"box": AABB(Vector3(2, 0, -30), Vector3(12, H, 10)), "doors": [
		{"at": Vector3(2, 0, -25), "along": Vector3.BACK, "width": DOOR_W + 0.4}]}
	rooms["conservatory"] = {"box": AABB(Vector3(-8, 0, -56), Vector3(16, H, 16)), "doors": [
		{"at": Vector3(0, 0, -40), "along": Vector3.RIGHT, "width": DOOR_W + 0.4},
		{"at": Vector3(-8, 0, -48), "along": Vector3.BACK, "width": DOOR_W + 0.4},
		{"at": Vector3(8, 0, -48), "along": Vector3.BACK, "width": DOOR_W + 0.4}]}
	rooms["portal"] = {"box": AABB(Vector3(-52, 0, -10), Vector3(22, H, 28)), "doors": [
		{"at": Vector3(-30, 0, 4), "along": Vector3.BACK, "width": DOOR_W + 0.4}]}


## The holdout's lanes (HauntRun.md 10.4): the hall door, the two garden doors.
func holdout_lanes() -> Array:
	if not (_lanes.holdout as Array).is_empty():
		return _lanes.holdout
	return [
		{"id": "hall", "door": Vector3(0, 0, -30), "markers": [Vector3(0, 0, -40), Vector3(0, 0, -44)], "opens": 0, "size": "L", "weight": 1.5},
		{"id": "garden_w", "door": Vector3(-16, 0, -48), "markers": [Vector3(-8, 0, -48), Vector3(-4, 0, -48)], "opens": 0, "size": "M", "weight": 1.0},
		{"id": "garden_e", "door": Vector3(16, 0, -48), "markers": [Vector3(8, 0, -48), Vector3(4, 0, -48)], "opens": 0, "size": "M", "weight": 1.0},
	]


## The defense's lanes (HauntRun.md 10.5): the portal from round 1, the coal
## chute from 2, the cellar stair behind you from 3.
func defense_lanes() -> Array:
	if not (_lanes.defense as Array).is_empty():
		return _lanes.defense
	return [
		{"id": "portal", "door": Vector3(-44, 0, -8), "markers": [Vector3(-44, 0, -3)], "opens": 0, "size": "BOSS", "weight": 2.0},
		{"id": "chute", "door": Vector3(-50, 0, 14), "markers": [Vector3(-48, 0, 9)], "opens": 1, "size": "S", "weight": 1.0},
		{"id": "stair", "door": Vector3(-24, 0, 4), "markers": [Vector3(-31, 0, 4), Vector3(-38, 0, 4)], "opens": 2, "size": "M", "weight": 1.0},
	]


## The floor height at `p` (the attic is raised).
func floor_at(p: Vector3) -> float:
	if from_build:
		var rid := room_at(p)
		return (rooms[rid].box as AABB).position.y if rid != "" else xf.origin.y
	return ATTIC_FLOOR if in_room("attic", p) else 0.0


## The collapsed attic stair: three courses against the attic wall, each two
## studs shallower than the one below, five studs wide; bottom up, so a part
## of it (`extract(0, n)`) is the first n bricks laid.
static func stair_recipe() -> BuildRecipe:
	var r := BuildRecipe.new()
	r.name = "Attic stair"
	r.kind = "building"
	var col := HauntFurniture.colour("brown", 16)
	for c in 3:
		for x in 6 - 2 * c:
			r.add("brick_1x4_z", Vector3i(x, c * 3, 0), col)
			r.add("brick_1x1", Vector3i(x, c * 3, 4), col)
	return r


## The panels as one build for EstateShell (world cells; the shell is placed
## at its origin cell, `shell_position`).
static func panel_recipe() -> BuildRecipe:
	var r := BuildRecipe.new()
	r.name = "Brickwell panels"
	r.kind = "building"
	var marks: Array = []
	var s0 := stair_cell()
	var st := stair_recipe()
	var hi := Vector3i.ZERO
	for i in st.size():
		r.add(st.part_of(i), st.cell_of(i) + s0, st.colour_of(i))
	var d := st.chunk_dims()
	marks.append({"panel": "rebuild_gap", "id": STAIR_ID, "starts": "broken",
			"lo": [s0.x, s0.y, s0.z], "hi": [s0.x + d.x - 1, s0.y + d.y - 1, s0.z + d.z - 1]})
	var glass := HauntFurniture.colour("white", 0)
	var cz := floori(WINDOW_WALL_Z / CELL.z)
	for id in WINDOWS:
		var cx := roundi(float(WINDOWS[id]) / CELL.x) - 2
		for c in WINDOW_COURSES:
			r.add("brick_1x4_x", Vector3i(cx, WINDOW_SILL + c * 3, cz), glass)
		marks.append({"panel": "window", "id": id, "lo": [cx, WINDOW_SILL, cz],
				"hi": [cx + 3, WINDOW_SILL + WINDOW_COURSES * 3 - 1, cz]})
	r.meta["estate"] = {"panels": marks}
	var _h := hi
	return r


static func stair_cell() -> Vector3i:
	return Vector3i(roundi(STAIR_CORNER.x / CELL.x), 0, roundi(STAIR_CORNER.z / CELL.z))


## Where the shell goes for `panel_recipe` (its origin cell in the world).
static func shell_position(r: BuildRecipe) -> Vector3:
	var o := r.origin()
	return Vector3(o.x * CELL.x, o.y * CELL.y, o.z * CELL.z)


## A window's opening in its wall (x from, x to, y from, y to), metres.
static func window_opening(id: String) -> Array:
	var cx := roundi(float(WINDOWS[id]) / CELL.x) - 2
	return [cx * CELL.x, (cx + 4) * CELL.x, WINDOW_SILL * CELL.y,
			(WINDOW_SILL + WINDOW_COURSES * 3) * CELL.y]


## Is `p` inside room `id` (its floor box, a little grown)?
func in_room(id: String, p: Vector3) -> bool:
	if not rooms.has(id):
		return false
	var b: AABB = rooms[id].box
	return Rect2(b.position.x - 0.2, b.position.z - 0.2, b.size.x + 0.4, b.size.z + 0.4).has_point(Vector2(p.x, p.z))


# --------------------------------------------------------------------------- the boxes

func _build() -> void:
	var floor_col := Color(0.32, 0.3, 0.3)
	var wall_col := Color(0.42, 0.3, 0.36)
	var garden := Color(0.18, 0.28, 0.16)
	_box(Vector3(0, -0.5, 40), Vector3(40, 1, 60), garden, "Garden")
	_box(Vector3(-15, -0.5, -18), Vector3(80, 1, 84), floor_col, "Floor")
	# Garden path fences.
	_box(Vector3(-4, 0.4, 37), Vector3(0.2, 0.8, 50), Color(0.8, 0.8, 0.75), "FenceW")
	_box(Vector3(4, 0.4, 37), Vector3(0.2, 0.8, 50), Color(0.8, 0.8, 0.75), "FenceE")
	for id in rooms:
		_walls(id, wall_col)
	# The attic's raised floor, and the step face under its doorway.
	var ab: AABB = rooms.attic.box
	_box(Vector3(ab.get_center().x, ATTIC_FLOOR * 0.5, ab.get_center().z),
			Vector3(ab.size.x, ATTIC_FLOOR, ab.size.z), Color(0.36, 0.3, 0.28), "AtticFloor")
	_box(Vector3(-2.0, ATTIC_FLOOR * 0.5, -25.0), Vector3(WALL, ATTIC_FLOOR, DOOR_W), wall_col, "AtticStep")
	# The hall between foyer and conservatory.
	_wall_run(Vector3(-2, 0, -4), Vector3(-2, 0, -40), [-11.0, -25.0], wall_col, "HallW")
	_wall_run(Vector3(2, 0, -4), Vector3(2, 0, -40), [-11.0, -25.0], wall_col, "HallE")
	# The cellar corridor between foyer and portal room.
	_box(Vector3(-19, H * 0.5, 0), Vector3(22, H, WALL), wall_col, "CellarS")
	_box(Vector3(-19, H * 0.5, 8), Vector3(22, H, WALL), wall_col, "CellarN")
	for id in rooms:
		var b: AABB = rooms[id].box
		var l := OmniLight3D.new()
		l.name = "Light_%s" % id
		l.light_color = Color(1.0, 0.85, 0.6)
		l.omni_range = maxf(b.size.x, b.size.z) * 0.8
		add_child(l)
		l.position = b.get_center() + Vector3(0, H * 0.4, 0)
		lights[id] = [l]


## A room's four walls, with a gap for each of its doorways.
func _walls(id: String, col: Color) -> void:
	var b: AABB = rooms[id].box
	var lo := b.position
	var hi := b.end
	var sides := [
		[Vector3(lo.x, 0, lo.z), Vector3(hi.x, 0, lo.z)],   # north (low z)
		[Vector3(lo.x, 0, hi.z), Vector3(hi.x, 0, hi.z)],   # south
		[Vector3(lo.x, 0, lo.z), Vector3(lo.x, 0, hi.z)],   # west
		[Vector3(hi.x, 0, lo.z), Vector3(hi.x, 0, hi.z)],   # east
	]
	for i in sides.size():
		var a: Vector3 = sides[i][0]
		var c: Vector3 = sides[i][1]
		var gaps: Array = []
		for d in rooms[id].doors:
			var at: Vector3 = d.at
			if i < 2 and absf(at.z - a.z) < 0.01:
				gaps.append(at.x)
			elif i >= 2 and absf(at.x - a.x) < 0.01:
				gaps.append(at.z)
		if id == "conservatory" and i == 0:
			_window_wall(a, c, col)
			continue
		_wall_run(a, c, gaps, col, "%s_%d" % [id, i])


## A straight wall from `a` to `b` with door gaps centred at the given x (for
## a wall along x) or z (along z) values.
func _wall_run(a: Vector3, b: Vector3, gaps: Array, col: Color, label: String) -> void:
	var along_x := absf(b.x - a.x) > absf(b.z - a.z)
	var s0 := minf(a.x, b.x) if along_x else minf(a.z, b.z)
	var s1 := maxf(a.x, b.x) if along_x else maxf(a.z, b.z)
	var fixed := a.z if along_x else a.x
	var cuts: Array = gaps.duplicate()
	cuts.sort()
	var cur := s0
	var n := 0
	for g in cuts:
		var g0 := float(g) - DOOR_W * 0.5
		var g1 := float(g) + DOOR_W * 0.5
		if g0 > cur:
			_segment(along_x, fixed, cur, g0, 0.0, H, col, "%s%d" % [label, n])
			n += 1
		_segment(along_x, fixed, g0, g1, DOOR_H, H, col, "%s%dtop" % [label, n])
		cur = g1
	if s1 > cur:
		_segment(along_x, fixed, cur, s1, 0.0, H, col, "%s%d" % [label, n])


## The conservatory's north wall: two window openings (the panels' bricks
## stand in them), boxes round them.
func _window_wall(a: Vector3, b: Vector3, col: Color) -> void:
	var z := a.z
	var cur := minf(a.x, b.x)
	var end := maxf(a.x, b.x)
	var n := 0
	var ops: Array = []
	for id in WINDOWS:
		ops.append(window_opening(id))
	ops.sort_custom(func(p: Array, q: Array) -> bool: return float(p[0]) < float(q[0]))
	for o in ops:
		_segment(true, z, cur, float(o[0]), 0.0, H, col, "ConsN%d" % n)
		_segment(true, z, float(o[0]), float(o[1]), 0.0, float(o[2]), col, "ConsSill%d" % n)
		_segment(true, z, float(o[0]), float(o[1]), float(o[3]), H, col, "ConsHead%d" % n)
		cur = float(o[1])
		n += 1
	_segment(true, z, cur, end, 0.0, H, col, "ConsN%d" % n)


func _segment(along_x: bool, fixed: float, s0: float, s1: float, y0: float, y1: float,
		col: Color, label: String) -> void:
	var mid := (s0 + s1) * 0.5
	var span := s1 - s0
	var centre := Vector3(mid, (y0 + y1) * 0.5, fixed) if along_x else Vector3(fixed, (y0 + y1) * 0.5, mid)
	var size := Vector3(span + WALL, y1 - y0, WALL) if along_x else Vector3(WALL, y1 - y0, span)
	_box(centre, size, col, label)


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
	if not _mat_cache.has(col):
		var m := StandardMaterial3D.new()
		m.albedo_color = col
		m.roughness = 0.85
		_mat_cache[col] = m
	mi.material_override = _mat_cache[col]
	body.add_child(mi)
	add_child(body)
	body.position = centre
