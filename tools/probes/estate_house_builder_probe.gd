extends SceneTree

## EstateBuilder's logic without a window (Docs/EstateHouse.md 9.3 step 4):
##
##     godot --headless --path . --script res://tools/probes/estate_house_builder_probe.gd
##
##   - panel_box grows two clicked corners through the wall's thickness, and
##     no further than the wall;
##   - next_id / panel_at / set and remove panel marks on a recipe;
##   - the marks survive a save and load (recipe meta);
##   - the bake preview of a build with a panel leaves the panel out.
## The scene itself (keys, clicks, drawing) is checked by hand in a window.

var _pass := 0
var _fail := 0


func check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what)


func _initialize() -> void:
	print("estate_house_builder_probe")
	# A wall along x, 3 cells thick (z 4..6), 12 plates tall, x 0..19.
	var solid := func(c: Vector3i) -> bool:
		return c.x >= 0 and c.x < 20 and c.z >= 4 and c.z <= 6 and c.y >= 0 and c.y < 12
	var box: Array = EstateBuilder.panel_box(Vector3i(4, 3, 4), Vector3i(7, 8, 4), solid)
	check(box[0] == Vector3i(4, 3, 4) and box[1] == Vector3i(7, 8, 6),
			"clicked on the front face: grown through the wall to z 6 (%s..%s)" % [box[0], box[1]])
	box = EstateBuilder.panel_box(Vector3i(7, 8, 6), Vector3i(4, 3, 6), solid)
	check(box[0] == Vector3i(4, 3, 4) and box[1] == Vector3i(7, 8, 6), "clicked on the back face, corners swapped: the same box")
	# A wall along z.
	var solid_z := func(c: Vector3i) -> bool: return c.x >= 2 and c.x <= 3 and c.z >= 0 and c.z < 20
	box = EstateBuilder.panel_box(Vector3i(2, 0, 5), Vector3i(2, 5, 9), solid_z)
	check(box[0].x == 2 and box[1].x == 3, "a wall along z: grown in x (%s..%s)" % [box[0], box[1]])

	var r := BuildRecipe.new()
	for course in 4:
		for x in range(0, 16, 4):
			r.add("brick_2x4_x", Vector3i(x, course * 3, 0), 2)
	check(EstateBuilder.next_id(r, "window") == "window_1", "first id window_1")
	EstateShell.set_panel_mark(r, {"id": "window_1", "panel": "window", "lo": [4, 3, 0], "hi": [7, 5, 1]})
	check(EstateBuilder.next_id(r, "window") == "window_2", "then window_2")
	check(EstateBuilder.panel_at(r, Vector3i(5, 4, 1)) == "window_1", "panel_at finds it")
	check(EstateBuilder.panel_at(r, Vector3i(9, 4, 1)) == "", "and not outside it")
	EstateShell.set_panel_mark(r, {"id": "window_1", "panel": "window", "lo": [4, 3, 0], "hi": [7, 5, 1],
			"starts": "broken"})
	check(EstateShell.panel_marks(r).size() == 1, "the same id replaces, not adds")

	var path := UserPaths.DEV + "estate_builder_probe.json"
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	r.save_to(path)
	var back := BuildRecipe.load_from(path)
	var marks := EstateShell.panel_marks(back)
	check(marks.size() == 1 and BuildRecipe.cell_from(marks[0].hi) == Vector3i(7, 5, 1)
			and str(marks[0].starts) == "broken", "panel marks survive save and load")

	var shell := EstateBuilder.make_preview(back)
	check(int(shell.stats.panels) == 1 and int(shell.stats.panel_bricks) == 1
			and int(shell.stats.bricks) == back.size() - 1,
			"preview: the panel's brick out of the shell (%s)" % str(shell.stats))
	shell.free()
	check(EstateShell.remove_panel_mark(back, "window_1") and EstateShell.panel_marks(back).is_empty(),
			"a panel removed")
	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
