extends SceneTree

## Writes the estate hub's stand-in build and its layout (Docs/EstateHub.md 1,
## EstateHouse.md 9.11), with the ids of content/estate/data/estate_hub.json:
##
##     godot --headless --path . --script res://tools/make/estate_hub_build.gd
##
##   content/estate/builds/house/hub.json   the build
##   content/estate/layouts/hub.json        the layout (EstateLevel -- --layout=hub)
##
## Plan (studs, outside 34 x 36, z grows south):
##
##     z 0  ┌──────── east_w1 ───────┐   EAST WING (dark): lamps on circuit "east"
##          │                        │
##     z 16 ├═══ [rot][bars] door ═══┤   2-stud wall: rot on the wing side
##          │ foyer_w1     foyer_w2  │   (east_door_rot), bars on the foyer side
##          │      relic pedestal    │   (east_door_bars)
##          │  fuse box     lamps    │   FOYER: lamps on circuit "foyer"
##     z 35 └──────── front door ────┘   (the spawn outside it)
##
## Panels carry their room ("foyer", "east"). Lamps: meta.estate.lamps.
## Points (meta.estate.points): relic_brickwell, fuse_foyer, fuse_east, spawn.

const W := 34
const D := 36
const DIVIDE := 16            # the dividing wall: z 16..17
const COURSES := 7
const FLOOR := 4
const TILE := 1
const WALL := 2
const ROT := 6
const BARS := 0
const DOOR_X := 15            # both doorways: x 15..18
const DOOR_W := 4
const DOOR_COURSES := 6


func _glass() -> int:
	for m in 64:
		if BrickWorld.is_material_translucent(m):
			return m
	return 0


func _initialize() -> void:
	var r := BuildRecipe.new()
	r.name = "hub"
	# Floors: 2x4 bricks; tiles on the foyer's, a few missing; the wing bare.
	for z in range(0, D, 2):
		for x in range(0, W, 4):
			r.add("brick_2x4_x" if x + 4 <= W else "brick_2x2", Vector3i(x, 0, z), FLOOR)
	var missing := [Vector2i(5, 21), Vector2i(27, 29), Vector2i(11, 31), Vector2i(23, 19)]
	for z in range(DIVIDE + 3, D - 1 - 1, 2):
		for x in range(1, W - 1 - 1, 2):
			if not missing.has(Vector2i(x, z)):
				r.add("tile_2x2", Vector3i(x, 3, z), TILE)
	var glass := _glass()
	for c in COURSES:
		var y := 3 + c * 3
		var off := 2 if c % 2 == 1 else 0
		# north (z 0) and south (z D-1) walls; the front door in the south one
		for zw in [0, D - 1]:
			_wall_x(r, zw, y, off, zw == D - 1 and c < DOOR_COURSES)
		# the dividing wall, two rows; its doorway is left for the panels
		for zw in [DIVIDE, DIVIDE + 1]:
			_wall_x(r, zw, y, (off + 2) % 4 if zw == DIVIDE + 1 else off, c < DOOR_COURSES)
		# west and east walls between the long ones, in two runs round the divide
		for xw in [0, W - 1]:
			_wall_z(r, xw, y, 1, DIVIDE - 1, off)
			_wall_z(r, xw, y, DIVIDE + 2, D - 1, off)
	# The wing door's panels: rot (wing side, z 16), bars (foyer side, z 17).
	for c in DOOR_COURSES:
		var y := 3 + c * 3
		for x in range(DOOR_X, DOOR_X + DOOR_W, 2):
			r.add("brick_1x2_x", Vector3i(x, y, DIVIDE), ROT)
		for x in range(DOOR_X, DOOR_X + DOOR_W, 2):
			r.add("brick_1x1", Vector3i(x, y, DIVIDE + 1), BARS)
	# The relic's pedestal in the middle of the foyer, 3 courses.
	for c in 3:
		r.add("brick_2x2", Vector3i(16, 3 + c * 3, 25), WALL)
	# Fuse boxes: a 1x2 on the wall's inside, 4 courses up.
	r.add("brick_1x2_z", Vector3i(W - 2, 15, 31), 0)
	r.add("brick_1x2_z", Vector3i(W - 2, 15, 4), 0)
	# The ceiling: plates on top of the walls, the whole footprint (a flat
	# roof outside: its studs are open).
	_ceiling(r, 3 + COURSES * 3)
	# Glass in the window boxes.
	var windows := {
		"foyer_w1": [Vector3i(0, 9, 22), Vector3i(0, 14, 27), "foyer"],
		"foyer_w2": [Vector3i(W - 1, 9, 22), Vector3i(W - 1, 14, 27), "foyer"],
		"east_w1": [Vector3i(13, 9, 0), Vector3i(20, 14, 0), "east"],
	}
	for i in r.size():
		for id in windows:
			var b: Array = windows[id]
			if _in(r.cell_of(i), b[0], b[1]) and glass > 0:
				r.set_material(i, glass)
	var panels := []
	for id in windows:
		var b: Array = windows[id]
		panels.append({"id": id, "panel": "window", "lo": _arr(b[0]), "hi": _arr(b[1]), "room": b[2],
				"starts": "intact"})
	var top := 3 + DOOR_COURSES * 3 - 1
	panels.append({"id": "east_door_rot", "panel": "rot", "room": "east", "starts": "broken",
			"lo": [DOOR_X, 3, DIVIDE], "hi": [DOOR_X + DOOR_W - 1, top, DIVIDE]})
	panels.append({"id": "east_door_bars", "panel": "bars", "room": "foyer", "starts": "intact",
			"lo": [DOOR_X, 3, DIVIDE + 1], "hi": [DOOR_X + DOOR_W - 1, top, DIVIDE + 1]})
	var lamp_y := 3 + COURSES * 3 - 2
	var lamps := [
		{"id": "foyer_l1", "circuit": "foyer", "at": [9, lamp_y, 26]},
		{"id": "foyer_l2", "circuit": "foyer", "at": [24, lamp_y, 26]},
		{"id": "east_l1", "circuit": "east", "at": [9, lamp_y, 8], "colour": [0.7, 0.8, 1.0]},
		{"id": "east_l2", "circuit": "east", "at": [24, lamp_y, 8], "colour": [0.7, 0.8, 1.0]},
	]
	var points := [
		{"id": "relic_brickwell", "kind": "relic", "at": [17, 12, 26]},
		{"id": "fuse_foyer", "kind": "fuse", "at": [W - 2, 15, 32]},
		{"id": "fuse_east", "kind": "fuse", "at": [W - 2, 15, 5]},
		{"id": "spawn", "kind": "spawn", "at": [DOOR_X + 2, 3, D + 4]},
	]
	# Rooms (EstateRooms streams their furniture and lamps) and the furniture
	# (HauntFurniture kinds; on the foyer's tiles a plate up, on the wing's bricks).
	var rooms := [
		{"id": "foyer", "lo": [1, 3, DIVIDE + 2], "hi": [W - 2, 3 + COURSES * 3 - 1, D - 2]},
		{"id": "east", "lo": [1, 3, 1], "hi": [W - 2, 3 + COURSES * 3 - 1, DIVIDE - 1]},
	]
	var furniture := [
		{"id": "foyer_bookcase", "kind": "bookcase", "at": [3, 4, 30], "turn": 1},
		{"id": "foyer_table", "kind": "table", "at": [25, 4, 30], "turn": 0},
		{"id": "foyer_chair_1", "kind": "chair", "at": [22, 4, 30], "turn": 1},
		{"id": "foyer_chair_2", "kind": "chair", "at": [28, 4, 30], "turn": 3},
		{"id": "east_piano", "kind": "piano", "at": [8, 3, 3], "turn": 0},
		{"id": "east_chair", "kind": "chair", "at": [12, 3, 7], "turn": 2},
		{"id": "east_lamp", "kind": "lamp", "at": [27, 3, 12], "turn": 0},
		{"id": "east_bookcase", "kind": "bookcase", "at": [3, 3, 9], "turn": 1},
	]
	r.meta["estate"] = {"panels": panels, "lamps": lamps, "points": points, "rooms": rooms,
			"furniture": furniture}
	var path := "res://content/estate/builds/house/hub.json"
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var err := r.save_to(path)
	# far_tiles: the coarse ground ends at ~135 m (user, 2026-12-06: an estate
	# is a fenced level; -35% triangles and draw calls, EstateHouse.md 9.15).
	var layout := {"world": "estate_grounds", "spawn": [0, 2, 24], "far_tiles": 12,
			"wings": [{"build": "house/hub", "at": [-17, -18], "turn": 0}]}
	var lf := FileAccess.open("res://content/estate/layouts/hub.json", FileAccess.WRITE)
	lf.store_string(JSON.stringify(layout, "\t"))
	lf.close()
	print("estate_hub_build: %d bricks, %d panels, %d lamps -> %s (%s)" % [
			r.size(), panels.size(), lamps.size(), path, error_string(err)])
	quit(0 if err == OK else 1)


## A wall along x at row `z`, running bond offset `off`; `door` leaves the
## doorway (DOOR_X .. +DOOR_W) open.
func _wall_x(r: BuildRecipe, z: int, y: int, off: int, door: bool) -> void:
	var x := -off
	while x < W:
		var a := maxi(x, 0)
		var b := mini(x + 4, W)
		if door and a < DOOR_X + DOOR_W and b > DOOR_X:
			for xs in range(a, b):
				if xs < DOOR_X or xs >= DOOR_X + DOOR_W:
					r.add("brick_1x1", Vector3i(xs, y, z), WALL)
		else:
			_run(r, Vector3i(a, y, z), b - a, true)
		x += 4


func _wall_z(r: BuildRecipe, x: int, y: int, z0: int, z1: int, off: int) -> void:
	var z := z0 - off
	while z < z1:
		var a := maxi(z, z0)
		var b := mini(z + 4, z1)
		if b > a:
			_run(r, Vector3i(x, y, a), b - a, false)
		z += 4


static func _run(r: BuildRecipe, at: Vector3i, len: int, along_x: bool) -> void:
	var p := at
	while len > 0:
		var l := 4 if len >= 4 else (2 if len >= 2 else 1)
		var part := "brick_1x1" if l == 1 else "brick_1x%d_%s" % [l, "x" if along_x else "z"]
		r.add(part, p, WALL)
		if along_x:
			p.x += l
		else:
			p.z += l
		len -= l


static func _in(c: Vector3i, lo: Vector3i, hi: Vector3i) -> bool:
	return c.x >= lo.x and c.y >= lo.y and c.z >= lo.z and c.x <= hi.x and c.y <= hi.y and c.z <= hi.z


static func _arr(v: Vector3i) -> Array:
	return [v.x, v.y, v.z]


static func _ceiling(r: BuildRecipe, y: int) -> void:
	for z in range(0, D, 4):
		for x in range(0, W, 4):
			var w := mini(4, W - x)
			var d := mini(4, D - z)
			if w == 4 and d == 4:
				r.add("plate_4x4", Vector3i(x, y, z), 3)
			else:
				for zz in range(z, z + d):
					for xx in range(x, x + w):
						r.add("plate_1x1", Vector3i(xx, y, zz), 3)
