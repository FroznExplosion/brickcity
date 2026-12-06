extends SceneTree

## Writes content/estate/builds/house/test_wing.json: a stand-in wing for the
## estate level until the real house is built in estate_builder.tscn
## (Docs/EstateHouse.md 9.9).
##
##     godot --headless --path . --script res://tools/make/estate_test_wing.gd
##
## One room, 24 x 16 studs inside: a floor of 2x4 bricks under 2x2 tiles with a
## few tiles missing (bricks and studs show there), walls of 1x4 bricks in
## running bond, 7 courses (2.9 m), a doorway in the south wall, a glass window
## panel in the west and the north wall, a weak wall panel in the east wall and
## a tool lock (torch) beside the door.

const W := 26          # outside, studs (x)
const D := 18          # outside, studs (z)
const COURSES := 7
const FLOOR_COLOUR := 4
const TILE_COLOUR := 1
const WALL_COLOUR := 2
const DOOR := Vector2i(11, 4)        # x from, width (south wall, z = D-1)
const MISSING_TILES := [Vector2i(5, 5), Vector2i(15, 9), Vector2i(19, 3), Vector2i(9, 13)]


func _glass() -> int:
	for m in 64:
		if BrickWorld.is_material_translucent(m):
			return m
	return 0


func _initialize() -> void:
	var r := BuildRecipe.new()
	r.name = "test_wing"
	# Floor: 2x4 bricks, one course.
	for z in range(0, D, 2):
		for x in range(0, W, 4):
			r.add("brick_2x4_x" if x + 4 <= W else "brick_2x2", Vector3i(x, 0, z), FLOOR_COLOUR)
	# Tiles inside the walls, some missing.
	for z in range(1, D - 1 - 1, 2):
		for x in range(1, W - 1 - 1, 2):
			if MISSING_TILES.has(Vector2i(x, z)):
				continue
			r.add("tile_2x2", Vector3i(x, 3, z), TILE_COLOUR)
	# Walls: 1x4 in running bond; corners by alternating which wall runs through.
	var glass := _glass()
	var west_window := [Vector3i(0, 9, 6), Vector3i(0, 14, 11)]     # lo, hi (cells)
	var north_window := [Vector3i(9, 9, 0), Vector3i(16, 14, 0)]
	for c in COURSES:
		var y := 3 + c * 3
		var off := 2 if c % 2 == 1 else 0
		# north (z = 0) and south (z = D-1) walls along x
		for zw in [0, D - 1]:
			var x := -off
			while x < W:
				var a := maxi(x, 0)
				var b := mini(x + 4, W)
				var len := b - a
				if zw == D - 1 and c < 6 and a < DOOR.x + DOOR.y and b > DOOR.x:
					# the doorway: lay only what is outside it
					for xs in range(a, b):
						if xs < DOOR.x or xs >= DOOR.x + DOOR.y:
							r.add("brick_1x1", Vector3i(xs, y, zw), WALL_COLOUR)
				else:
					_run_x(r, a, len, y, zw, WALL_COLOUR)
				x += 4
		# west (x = 0) and east (x = W-1) walls along z, between the long walls
		for xw in [0, W - 1]:
			var z := 1 - off
			while z < D - 1:
				var a := maxi(z, 1)
				var b := mini(z + 4, D - 1)
				_run_z(r, xw, y, a, b - a, WALL_COLOUR)
				z += 4
	# The ceiling: plates on top of the walls, the whole footprint (a flat
	# roof outside: its studs are open).
	_ceiling(r, 3 + COURSES * 3)
	# Glass in the window boxes: what was laid there becomes glass.
	for i in r.size():
		var cell := r.cell_of(i)
		for box in [west_window, north_window]:
			if _in(cell, box[0], box[1]) and glass > 0:
				r.set_material(i, glass)
	r.meta["estate"] = {
		"rooms": [{"id": "room", "lo": [1, 3, 1], "hi": [W - 2, 3 + COURSES * 3 - 1, D - 2]}],
		"lamps": [{"id": "room_l1", "circuit": "room", "at": [12, 3 + COURSES * 3 - 2, 8]}],
		"furniture": [
			{"id": "table", "kind": "table", "at": [12, 4, 8], "turn": 0},
			{"id": "chair_1", "kind": "chair", "at": [9, 4, 8], "turn": 1},
			{"id": "chair_2", "kind": "chair", "at": [16, 4, 9], "turn": 3},
			{"id": "bookcase", "kind": "bookcase", "at": [2, 4, 12], "turn": 1},
		],
		"panels": [
		{"id": "window_1", "panel": "window", "lo": _arr(west_window[0]), "hi": _arr(west_window[1]), "starts": "intact"},
		{"id": "window_2", "panel": "window", "lo": _arr(north_window[0]), "hi": _arr(north_window[1]), "starts": "intact"},
		{"id": "weak_wall_1", "panel": "weak_wall", "lo": [W - 1, 3, 6], "hi": [W - 1, 14, 11], "starts": "intact"},
		{"id": "tool_lock_1", "panel": "tool_lock", "tool": "torch", "lo": [17, 3, D - 1], "hi": [20, 17, D - 1],
				"starts": "intact"},
	]}
	var path := "res://content/estate/builds/house/test_wing.json"
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var err := r.save_to(path)
	print("estate_test_wing: %d bricks, glass material %d -> %s (%s)" % [r.size(), glass, path, error_string(err)])
	quit(0 if err == OK else 1)


static func _in(c: Vector3i, lo: Vector3i, hi: Vector3i) -> bool:
	return c.x >= lo.x and c.y >= lo.y and c.z >= lo.z and c.x <= hi.x and c.y <= hi.y and c.z <= hi.z


static func _arr(v: Vector3i) -> Array:
	return [v.x, v.y, v.z]


static func _run_x(r: BuildRecipe, a: int, len: int, y: int, z: int, col: int) -> void:
	var x := a
	while len > 0:
		var l := 4 if len >= 4 else (2 if len >= 2 else 1)
		r.add("brick_1x%d_x" % l if l > 1 else "brick_1x1", Vector3i(x, y, z), col)
		x += l
		len -= l


static func _run_z(r: BuildRecipe, x: int, y: int, a: int, len: int, col: int) -> void:
	var z := a
	while len > 0:
		var l := 4 if len >= 4 else (2 if len >= 2 else 1)
		r.add("brick_1x%d_z" % l if l > 1 else "brick_1x1", Vector3i(x, y, z), col)
		z += l
		len -= l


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
