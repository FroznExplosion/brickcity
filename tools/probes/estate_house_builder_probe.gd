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

	# Lamps and points (F3, F4).
	var lr := BuildRecipe.new()
	check(EstateBuilder.next_circuit(lr, "") == "circuit_1", "no lamps: the first circuit is circuit_1")
	var l1 := EstateBuilder.add_lamp(lr, Vector3i(4, 20, 4), "foyer")
	var l2 := EstateBuilder.add_lamp(lr, Vector3i(8, 20, 4), "foyer")
	check(l1 == "foyer_l1" and l2 == "foyer_l2" and EstateLamps.lamp_marks(lr).size() == 2, "lamps foyer_l1, foyer_l2")
	check(EstateBuilder.next_circuit(lr, "foyer") == "circuit_1", "after foyer: a new circuit")
	check(EstateBuilder.next_circuit(lr, "circuit_1") == "foyer", "and round again")
	var p1 := EstateBuilder.add_point(lr, Vector3i(10, 3, 10), "spawn")
	var p2 := EstateBuilder.add_point(lr, Vector3i(12, 3, 10), "spawn")
	check(p1 == "spawn" and p2 == "spawn_2", "points spawn, spawn_2")
	check(EstateBuilder.remove_near(lr, "lamps", Vector3i(5, 20, 4)) == "foyer_l1", "RMB takes the nearest lamp")
	check(EstateBuilder.remove_near(lr, "points", Vector3i(40, 3, 10)) == "", "nothing near: nothing taken")

	# Furniture and rooms (F7, F8).
	var f1 := EstateBuilder.add_furniture(lr, Vector3i(6, 4, 6), "chair", 1)
	var f2 := EstateBuilder.add_furniture(lr, Vector3i(9, 4, 6), "chair", 0)
	check(f1 == "chair_1" and f2 == "chair_2", "furniture chair_1, chair_2")
	var room := EstateBuilder.add_room(lr, Vector3i(12, 4, 12), Vector3i(1, 4, 1))
	var rm: Dictionary = (lr.meta.estate.rooms as Array)[0]
	check(room == "room_1" and BuildRecipe.cell_from(rm.lo) == Vector3i(1, 4, 1)
			and BuildRecipe.cell_from(rm.hi) == Vector3i(12, 4 + EstateBuilder.ROOM_PLATES - 1, 12),
			"a room from two floor corners, a storey tall")
	check(EstateBuilder.room_at(lr, Vector3i(6, 10, 6)) == "room_1", "room_at finds it")
	# The level's rooms take them: the chairs are in room_1.
	var shell2 := EstateShell.new()
	lr.add("brick_2x4_x", Vector3i(0, 0, 0), 1)
	shell2.build_from(lr)
	var rooms := EstateRooms.new()
	rooms.setup(shell2, lr, null, null)
	check((rooms.rooms.room_1.furniture as Array).size() == 2, "EstateRooms puts both chairs in room_1")
	rooms.free()
	shell2.free()
	# F12: into a layout (a scratch copy under user://dev, never the pack's).
	var lp := UserPaths.DEV + "estate_builder_probe_layout.json"
	var f0 := FileAccess.open(lp, FileAccess.WRITE)
	f0.store_string(JSON.stringify({"world": "estate_grounds", "far_tiles": 12,
			"wings": [{"build": "house/test_wing", "at": [-20, -12], "turn": 1}]}))
	f0.close()
	var said := EstateBuilder.use_in_layout(lp, "house/my_wing", false)
	var lay = JSON.parse_string(FileAccess.get_file_as_string(lp))
	check(lay.wings.size() == 1 and lay.wings[0].build == "house/my_wing" and int(lay.wings[0].turn) == 1
			and int(lay.wings[0].at[0]) == -20, "F12: my wing replaces the stand-in where it stood (%s)" % said)
	EstateBuilder.use_in_layout(lp, "house/second_wing", true)
	lay = JSON.parse_string(FileAccess.get_file_as_string(lp))
	check(lay.wings.size() == 2 and lay.wings[1].build == "house/second_wing" and int(lay.far_tiles) == 12,
			"Shift+F12: a second wing beside it, the rest of the layout kept")
	check(EstateBuilder.use_in_layout(lp, "house/my_wing", true).contains("already"), "a wing already in it is left")
	# The controls panel names every estate key.
	for key in ["Y ", "Shift+Y", "F3", "F4", "F7", "F8", "F2", "F11", "F12", "Shift+F12", "O "]:
		check(EstateBuilder.CONTROLS.contains(key), "the controls panel names %s" % key.strip_edges())
	EstateBuilder.remove_room(lr, "room_1")
	check(EstateBuilder.room_at(lr, Vector3i(6, 10, 6)) == "", "a room removed")
	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
