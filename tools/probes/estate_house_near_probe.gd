extends SceneTree

## EstateShellNear (Docs/EstateHouse.md 9.3 step 2), headless:
##
##     godot --headless --path . --script res://tools/probes/estate_house_near_probe.gd
##
## The shell probe's house (a 40 x 40 floor of 2x4s under 2x2 tiles with
## holes, a wall with a window panel), then the near tier:
##   - the tile the eye stands in is near; one past BrickNear.radius is not;
##   - a near tile draws boxes and hides its flat mesh, and back;
##   - bricks with no face drawn (under the tiles) get no box;
##   - a tile out of view past ALWAYS_M stays flat; inside ALWAYS_M it is near
##     whether in view or not;
##   - the cap (BrickNear.max_tris) keeps the nearest tiles only;
##   - leaving: hysteresis keeps a tile near a metre past the radius.

const FLOOR := 40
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


func _house() -> BuildRecipe:
	var r := BuildRecipe.new()
	for z in range(0, FLOOR, 2):
		for x in range(0, FLOOR, 4):
			r.add("brick_2x4_x", Vector3i(x, 0, z), 4)
	for z in range(2, FLOOR, 2):
		for x in range(0, FLOOR, 2):
			if not HOLES.has(Vector2i(x, z)):
				r.add("tile_2x2", Vector3i(x, 3, z), 1)
	for course in 4:
		for x in range(0, FLOOR, 4):
			r.add("brick_2x4_x", Vector3i(x, 3 + course * 3, 0), 2)
	r.meta["estate"] = {"panels": [{"panel": "window", "id": "w",
			"lo": [8, 6, 0], "hi": [11, 11, 1]}]}
	return r


func _initialize() -> void:
	print("estate_house_near_probe")
	var shell := EstateShell.new()
	root.add_child(shell)
	var s := shell.build_from(_house())
	print("  shell: %s" % str(s))
	var near := EstateShellNear.new(shell)
	shell.add_child(near)
	var radius := BrickNear.radius
	var cell := BrickWorld.get_cell_size()
	var tile_m := EstateShell.TILE_STUDS * cell.x
	print("  tile %.2f m, near radius %.1f m, always %.1f m, cap %d tris" % [
			tile_m, radius, EstateShellNear.ALWAYS_M, BrickNear.max_tris])

	# In tile (0,0,0), far enough from the others.
	var eye := Vector3(2.0, 1.5, 2.0)
	var want := near.choose(eye, [])
	check(want.has(Vector3i.ZERO), "the tile the eye stands in is near")
	check(not want.has(Vector3i(1, 0, 1)), "the diagonal tile (%.1f m off) is not" % (Vector2(tile_m - 2.0, tile_m - 2.0).length()))
	near.apply(want, eye)
	var t: Dictionary = shell.tiles[Vector3i.ZERO]
	check(t.has("boxes") and (t.boxes as MultiMeshInstance3D).visible and not (t.mesh as MeshInstance3D).visible,
			"near: boxes drawn, flat mesh hidden")
	var hidden := int(t.box_hidden)
	print("  tile 0: %d bricks, %d with no face drawn, %d boxes live" % [t.bricks, hidden, t.box_live])
	check(hidden > 0 and int(t.box_live) + hidden <= int(t.bricks),
			"from above, bricks under the tiles get no box (%d hidden, %d live of %d)" % [hidden, t.box_live, t.bricks])
	check(int(t.box_live) < int(t.bricks) * 3 / 4, "most of a tiled floor's bricks are not drawn near")

	# Out of view past ALWAYS_M; in view or not inside it.
	var eye2 := Vector3(tile_m - 3.4, 1.5, 2.0)     # 3.4 m from tile (1,0,0)
	var behind := [Plane(Vector3(1, 0, 0), tile_m - 0.5)]   # x past this is out of view
	check(near.choose(eye2, []).has(Vector3i(1, 0, 0)), "a tile 3.4 m off in view is near")
	check(not near.choose(eye2, behind).has(Vector3i(1, 0, 0)), "the same tile out of view stays flat")
	var eye3 := Vector3(tile_m - 1.5, 1.5, 2.0)
	check(near.choose(eye3, behind).has(Vector3i(1, 0, 0)), "1.5 m off it is near even out of view")

	# The cap: at a corner of four tiles, room for one.
	var corner := Vector3(tile_m, 1.5, tile_m)
	check(near.choose(corner, []).size() == 4, "at a corner all four tiles are near (no cap hit)")
	var keep := BrickNear.max_tris
	BrickNear.max_tris = int(t.box_live) * BrickNear.BOX_BEVEL_TRIS + 10
	var capped := near.choose(corner, [])
	BrickNear.max_tris = keep
	check(capped.size() < 4 and capped.size() >= 1, "capped: %d tile(s) of 4" % capped.size())

	# Hysteresis, then back to flat.
	near.apply(near.choose(eye, []), eye)
	var edge := Vector3(-radius - 0.5, 1.5, 2.0)   # half a metre past the radius
	check(near.choose(edge, []).has(Vector3i.ZERO), "a near tile stays near a little past the radius")
	near.apply(near.choose(Vector3(-50, 1.5, 2.0), []), Vector3(-50, 1.5, 2.0))
	check(near.near.is_empty() and (t.mesh as MeshInstance3D).visible and not (t.boxes as MultiMeshInstance3D).visible,
			"far away: every tile flat again")
	# From below (the ceiling side) the floor's bricks get their boxes back.
	near.apply(near.choose(Vector3(2.0, -1.0, 2.0), []), Vector3(2.0, -1.0, 2.0))
	# From below only the floor bricks' undersides show (the tiles sit on them):
	# every floor brick of the tile gets its box, 6 x 12 of them in tile 0.
	var floor_bricks := (EstateShell.TILE_STUDS / 4) * (EstateShell.TILE_STUDS / 2)
	check(int(t.box_live) >= floor_bricks and int(t.box_live) < int(t.bricks),
			"from below, the floor's undersides are drawn near (%d live, %d floor bricks, %d in the tile)" % [
			t.box_live, floor_bricks, t.bricks])
	print("  swaps %d" % near.swaps)
	shell.queue_free()
	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
