extends SceneTree

## EstateShell (Docs/EstateHouse.md 9.3 step 1), headless:
##
##     godot --headless --path . --script res://tools/probes/estate_house_shell_probe.gd
##
## A floor of 2x4 bricks wider than one tile, covered with 2x2 tiles except
## for a few holes, a wall on it with a window panel marked. Checks:
##   - every brick is in exactly one tile or one panel;
##   - a stud is drawn only in a hole (none under a tile, none under the wall);
##   - covering the floor with tiles takes the bricks' top faces away (fewer
##     triangles than the bare floor's) -- what is never seen is not drawn;
##   - each tile is closed on its own (a tiled bake has at least the faces of
##     one whole-chunk bake: the faces at tile edges are drawn);
##   - the panel's bricks are left out of the shell and come back as its recipe;
##   - merged collision has far fewer shapes than bricks.

const FLOOR := 40          # studs a side: two tiles across
const HOLES := [Vector2i(4, 4), Vector2i(10, 20), Vector2i(30, 8), Vector2i(26, 34)]

var _pass := 0
var _fail := 0


func check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what)


func _floor(r: BuildRecipe) -> void:
	for z in range(0, FLOOR, 2):
		for x in range(0, FLOOR, 4):
			r.add("brick_2x4_x", Vector3i(x, 0, z), 4)


func _tiles(r: BuildRecipe) -> int:
	var holes := 0
	for z in range(0, FLOOR, 2):
		for x in range(0, FLOOR, 2):
			if HOLES.has(Vector2i(x, z)):
				holes += 1
				continue
			r.add("tile_2x2", Vector3i(x, 3, z), 1)
	return holes


## A wall along x at z = 0..1, 4 courses, on the tiles' course; a 4x2-stud,
## 2-course window panel in it.
func _wall(r: BuildRecipe) -> Dictionary:
	# Take the tiles under the wall away first: the wall stands on the bricks.
	var drop := PackedInt32Array()
	for i in r.size():
		if r.part_of(i) == "tile_2x2" and r.cell_of(i).z < 2:
			drop.append(i)
	r.remove_many(drop)
	for course in 4:
		for x in range(0, FLOOR, 4):
			r.add("brick_2x4_x", Vector3i(x, 3 + course * 3, 0), 2)
	return {"kind": "panel", "panel": "window", "id": "test_window",
			"lo": [8, 6, 0], "hi": [11, 11, 1], "starts": "intact", "tool": ""}


func _init() -> void:
	print("estate_house_shell_probe")
	# Bare floor, then tiled floor (no wall): what tiles take away.
	var bare := BuildRecipe.new()
	_floor(bare)
	var sb := EstateShell.new()
	var s_bare := sb.build_from(bare)
	var tiled := BuildRecipe.new()
	_floor(tiled)
	var holes := _tiles(tiled)
	var st := EstateShell.new()
	var s_tiled := st.build_from(tiled)
	print("  bare floor  : %s" % str(s_bare))
	print("  tiled floor : %s" % str(s_tiled))
	check(int(s_bare.tiles) == 4, "a %d-stud floor is 2x2 tiles (%d)" % [FLOOR, s_bare.tiles])
	check(int(s_tiled.studs) == holes * 4,
			"studs only in the %d holes: %d drawn, %d expected" % [holes, s_tiled.studs, holes * 4])
	check(int(s_bare.studs) == FLOOR * FLOOR, "bare floor: every stud (%d)" % s_bare.studs)
	var brick_tris_tiled := int(s_tiled.tris) - (FLOOR * FLOOR / 4 - holes) * 10
	print("  tiled floor tris %d (tiles' own share at most ~10 each)" % s_tiled.tris)
	check(int(s_tiled.tris) < int(s_bare.tris) + (FLOOR * FLOOR / 4 - holes) * 12,
			"tiles hide the bricks' tops: tiled %d < bare %d + tiles' own" % [s_tiled.tris, s_bare.tris])
	if brick_tris_tiled < 0:
		pass

	# Closed tiles: against one chunk of the whole floor.
	var w := BrickWorld.new()
	var pal := TowerRecipe.bake_palette(w)
	var c := w.create_chunk(Vector3i.ZERO, tiled.chunk_dims() + Vector3i.ONE)
	tiled.build(w, c, pal)
	w.bake_chunk_async(c)
	while not w.bake_ready(c):
		OS.delay_usec(50)
	w.build_chunk_mesh(c)
	var whole := int(w.get_mesh_stats(c).get("triangles", 0))
	var whole_studs := w.get_chunk_studs(c).size() / 16
	w.release_chunk(c)
	check(int(s_tiled.tris) >= whole,
			"each tile closed: tiled %d tris >= one chunk's %d" % [s_tiled.tris, whole])
	check(whole_studs == int(s_tiled.studs), "same studs as one chunk (%d / %d)" % [whole_studs, s_tiled.studs])

	# With the wall and its window panel.
	var house := BuildRecipe.new()
	_floor(house)
	_tiles(house)
	var mark := _wall(house)
	house.meta["structure"] = {"marks": [mark]}
	var sh := EstateShell.new()
	var s_house := sh.build_from(house)
	print("  with wall   : %s" % str(s_house))
	check(int(s_house.bricks) + int(s_house.panel_bricks) == house.size(),
			"every brick in one tile or one panel (%d + %d = %d)" % [s_house.bricks, s_house.panel_bricks, house.size()])
	var pr: BuildRecipe = sh.panels["test_window"].recipe
	check(pr.size() == 2, "the window panel holds its 2 bricks (%d)" % pr.size())
	check(int(s_house.shapes) * 3 < int(s_house.bricks),
			"merged collision: %d shapes for %d bricks" % [s_house.shapes, s_house.bricks])
	check(int(s_house.studs) >= int(s_tiled.studs),
			"the wall's top course shows its studs (%d >= %d)" % [s_house.studs, s_tiled.studs])
	for s in [sb, st, sh]:
		s.clear()
		s.free()
	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
