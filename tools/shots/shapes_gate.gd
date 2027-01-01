extends RefCounted
## -- --gate=shapes (Docs/WorldDesigner.md 9-13): the designer's big shapes used
## the player's way, then the world they made stood in.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=shapes [--part=tools|sea|land|bridges|sites|boat|pool|drain|small|lava|lake|little|dregs|creek|moor]
##
## tools  every new tool clicked once: a cave shape, an overhang, an arch, a
##        bridge, a trail over a river, a stamp kept, turned and put down; moved,
##        turned, deleted, undone; problems found and fixed.
## sea    a pirate cave made at the coast by two clicks, Walk here into it, its
##        boat boarded, the helm taken and the boat sailed out to sea; turned
##        against the rock, it stays out of it; M back to the page as it was.
## land   a great cavern stood in and seen from outside.
## bridges  one of each kind over a valley, each walked over by the player's keys.
##
## sites  a temple and a dungeon put down by a click, turned, moved, built; moved
##        once built: asked, the old rooms gone, the new built. One on a slope fixed.
## boat   in a plain world: the boat item put on the sea, sailed bow first, shot, the
##        world opened again with the hole still in it, mended with wood, taken up;
##        one sunk is given up.
##
## pool   a boat on water poured by hand, from sources; the world opened again.
## drain  on finite water; drained, it comes down on the floor; a brick deep; poured
##        full again, it rises.
## small  on a pool smaller than it.
## lava   the same on lava, sources and finite; its crew does not burn.
## lake   on the nearest lake or river the generator made.
## little the small boat: on a pool the big one cannot sail, boarded, sailed, the
##        world opened again, holed and mended, taken up.
## dregs  the small boat on finite water, drained, then on lava.
## moor   the designer's Boat tool: a small boat on a river and on a lake, moved,
##        turned, kept in a stamp, found when its water has gone; in the world they float.
## creek  the small boat on the nearest river too narrow for the big one.
##
## user://dev/shapes_*.png; "[shapes-gate] PASS" at the end.

const Shapes := preload("res://scripts/terrain/design_shapes.gd")
const Sites := preload("res://scripts/terrain/design_sites.gd")
const Stamps := preload("res://scripts/terrain/design_stamps.gd")

var _w: Node
var _fails := 0
var z   ## the designer


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func check(what: String, ok: bool, note := "") -> void:
	print("[shapes-gate] %s %s %s" % ["ok  " if ok else "FAIL", what, note])
	if not ok:
		_fails += 1


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	_w.mobs.auto = false
	_w._hud_layer.visible = false
	await _w._frames(20)
	var part := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--part="):
			part = a.get_slice("=", 1)
	for p: Array in [["tools", _tools], ["sea", _sea], ["land", _land], ["bridges", _bridges], ["sites", _sites], ["boat", _boat], ["pool", _pool], ["drain", _drain], ["small", _small], ["lava", _lava], ["lake", _lake], ["little", _little], ["dregs", _dregs], ["creek", _creek], ["moor", _moor]]:
		if part == "" or part == p[0]:
			await (p[1] as Callable).call()
	print("[shapes-gate] %s" % ("PASS" if _fails == 0 else "%d FAILED" % _fails))
	_w.get_tree().quit(mini(_fails, 1))


func _shot(name: String) -> void:
	await _w._shot(UserPaths.DEV + "shapes_%s.png" % name)


func _open() -> void:
	_w.toggle_menu()
	await _w._menu_map_drawn()
	await _w._frames(3)
	_w._menu.open_designer()
	z = _w._menu._designer
	await _quiet()


func _quiet() -> void:
	for i in 1500:
		await _w.get_tree().process_frame
		if z == null or not is_instance_valid(z):
			return
		if z.settled():
			await _w._frames(3)
			if z.settled():
				return
	check("the designer settled", false)


## A real click on the map at a stud.
func _click(stud: Vector2) -> void:
	await _w._frames(3)   # (a tool's options just made may move the map)
	var at: Vector2 = z.map.get_global_transform_with_canvas() * z.map.to_px(stud)
	var b := InputEventMouseButton.new()
	b.button_index = MOUSE_BUTTON_LEFT
	b.position = at
	b.global_position = at
	b.pressed = true
	Input.parse_input_event(b)
	await _w._frames(2)
	b = b.duplicate()
	b.pressed = false
	Input.parse_input_event(b)
	await _w._frames(2)


func _key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		Input.parse_input_event(e)
		await _w._frames(2)


func _look(at: Vector2i, scale := 2.0) -> void:
	z.map.centre = at
	z.map.scale_studs = scale
	z._box_pinned = false
	z._forget_sites()
	z.map.refresh()
	z._follow()
	z._look_again()
	await _quiet()


func _wait_ground(at: Vector3) -> void:
	for i in 900:
		await _w.get_tree().process_frame
		if not _w.portal_busy and _w.portal_loaded(at):
			break
	await _w._frames(20)


func _flat() -> Vector2i:
	for r in range(200, 6000, 120):
		for a in 12:
			var p := Vector2i(int(r * cos(a * TAU / 12)), int(r * sin(a * TAU / 12)))
			var ok := true
			for o in [Vector2i.ZERO, Vector2i(150, 0), Vector2i(-150, 0), Vector2i(0, 150), Vector2i(0, -150)]:
				var c: Dictionary = z.pv.column(p.x + o.x, p.y + o.y)
				ok = ok and not bool(c.basin) and not bool(c.river) and float(c.height_m) > 8.0 and float(c.height_m) < 40.0
			if ok:
				return p
	return Vector2i.ZERO


func _coast() -> Array:
	for r in range(200, 14000, 160):
		for a in 48:
			var p := Vector2(r * cos(a * TAU / 48), r * sin(a * TAU / 48))
			if float(z.pv.column(int(p.x), int(p.y)).height_m) > -2.5:
				continue
			for k in 8:
				var to := Vector2.RIGHT.rotated(k * TAU / 8)
				var m := p
				while m.distance_to(p) < 560.0 and float(z.pv.column(int(m.x), int(m.y)).height_m) < 0.2:
					m += to * 4.0
				var ok := m.distance_to(p) < 560.0
				for s in [40, 80, 120, 160, 200]:
					ok = ok and float(z.pv.column(int(m.x + to.x * s), int(m.y + to.y * s)).height_m) > 0.8
				if ok:
					return [Vector2i(m), to]
	return []


## Land nearly level for 60 studs round, well away from `from`.
func _level(from: Vector2i) -> Vector2i:
	for r in range(500, 6000, 100):
		for a in 16:
			var p := from + Vector2i(int(r * cos(a * TAU / 16)), int(r * sin(a * TAU / 16)))
			var lo := 1e9
			var hi := -1e9
			for i in 25:
				var c: Dictionary = z.pv.column(p.x + (i % 5 - 2) * 40, p.y + (floori(i / 5.0) - 2) * 25)
				var h := -99.0 if bool(c.basin) or bool(c.river) else float(c.height_m)
				lo = minf(lo, h)
				hi = maxf(hi, h)
			if lo > 5.0 and hi - lo < 3.0 and hi < 50.0:
				return p
	return from + Vector2i(620, 0)


func _river() -> Array:
	for r in range(60, 9000, 40):
		for a in 24:
			var p := Vector2i(int(r * cos(a * TAU / 24)), int(r * sin(a * TAU / 24)))
			if BrickTerrain.river_at(p.x, p.y) == -2147483648 or BrickTerrain.river_kind(p.x, p.y) != 1:
				continue
			for k in 8:
				var to := Vector2.RIGHT.rotated(k * TAU / 16)
				var lo := 0
				var hi := 0
				while lo > -90 and BrickTerrain.river_at(p.x + int(to.x * lo), p.y + int(to.y * lo)) != -2147483648:
					lo -= 2
				while hi < 90 and BrickTerrain.river_at(p.x + int(to.x * hi), p.y + int(to.y * hi)) != -2147483648:
					hi += 2
				if hi - lo > 14 and hi - lo < 70:
					return [p + Vector2i((to * (lo - 14)).round()), p + Vector2i((to * (hi + 14)).round())]
	return []


func _tools() -> void:
	await _open()
	var T: Dictionary = z.Tool
	var at := _flat()
	await _look(at)
	for i in 4:
		z._set_tool(T.SHAPE)
		z.shape_kind = i
		await _click(Vector2(at) + Vector2(-150 + i * 90, -120))
		await _quiet()
	check("four cave shapes by a click each", z._undo.size() == 4 and z.d.tunnels.size() > 8, "%d digs" % z.d.tunnels.size())
	z._set_tool(T.OVERHANG)
	for i in 3:
		await _click(Vector2(at) + Vector2(-60 + i * 50, 0))
	await _key(KEY_ENTER)
	await _quiet()
	z._set_tool(T.ARCH)
	await _click(Vector2(at) + Vector2(-60, 90))
	await _click(Vector2(at) + Vector2(60, 90))
	await _quiet()
	check("an overhang and an arch", z._undo.size() == 6)
	z._set_tool(T.BRIDGE)
	z.bridge.kind = 2
	await _click(Vector2(at) + Vector2(100, 20))
	await _click(Vector2(at) + Vector2(100, 110))
	await _quiet()
	check("a bridge by two clicks", z.d.spans.size() == 1)
	# Moved, turned and deleted as one thing.
	z._set_tool(T.MOVE)
	var was: Array = z.d.spans[0].pts.duplicate()
	z._take(Vector3(at.x + 100, 0, at.y + 60), false)
	check("Move takes the whole bridge", str(z._sel.get("what", "")) == "group", z._sel_name())
	await _key(KEY_R)
	await _quiet()
	var now: Array = z.d.spans[0].pts
	check("R turns it a quarter", absf(float(now[0]) - float(now[3])) > 60.0 and absf(float(was[0]) - float(was[3])) < 5.0, str(now))
	await _key(KEY_DELETE)
	await _quiet()
	check("Delete removes it", z.d.spans.is_empty())
	z.undo()
	z.undo()
	await _quiet()
	check("undo brings it back as it was", z.d.spans.size() == 1 and z.d.spans[0].pts == was)
	await _shot("tools")
	# A stamp of all that, elsewhere.
	z._set_tool(T.STAMP)
	z.radius = 60.0
	z.keep_stamp(at, "gate piece")
	var n: int = z.d.tunnels.size()
	z._turn()
	var to := at + Vector2i(500, 0)
	await _look(to)
	await _click(Vector2(to))
	await _quiet()
	check("a stamp puts the caves down again", z.d.tunnels.size() > n + 5 and z.d.spans.size() == 2, "%d -> %d digs" % [n, z.d.tunnels.size()])
	await _shot("stamp")
	Stamps.drop("gate piece")
	# A trail over a river, by itself.
	var rv := _river()
	if rv.is_empty():
		check("a river near", false)
	else:
		await _look(Vector2i((Vector2(rv[0]) + Vector2(rv[1])) * 0.5), 1.5)
		z._set_tool(T.TRAIL)
		z.trail_bridges = 3
		await _click(Vector2(rv[0]))
		await _click(Vector2(rv[1]))
		await _quiet()
		check("a trail bridges the river", z.d.trails.size() == 1 and z.d.trails[0].bridges.size() == 1, "%s %s" % [rv, z.d.trails])
		await _shot("trail_bridge")
	# Something wrong, found, and fixed.
	z.d.clear()
	z.d.merge(z.Design.blank())
	z.d.tunnels.append(Shapes.ball_run("carve", [Vector3(at.x, z._top_y(at.x, at.y) - 25.0, at.y)], 4.0))
	z.d.spans.append(Shapes.bridge("wood", Vector3(at.x + 60, z._top_y(at.x + 60, at.y) + 6.0, at.y), Vector3(at.x + 120, z._top_y(at.x + 120, at.y), at.y), {}, 1).spans[0])
	z.changed()
	await _look(at)
	z.find_problems()
	await _quiet()
	var texts: Array = z._problems.map(func(p: Dictionary) -> String: return str(p.fix))
	check("a shut cave and a bridge in the air are found", "ramp" in texts and "ends" in texts, str(z._problems.map(func(p: Dictionary) -> String: return p.text)))
	await _shot("problems")
	for i in 4:
		if z._problems.is_empty():
			break
		z.fix(z._problems[0])
		print("[shapes-gate]   %s: %s" % [z._problems[0].fix, z.d.tunnels.map(func(t: Dictionary) -> Array: return [t.r, t.pts])])
		await _quiet()
	check("... and fixed by their buttons", z._problems.is_empty(), str(z._problems))
	_w.toggle_menu()
	await _w._frames(5)


func _sea() -> void:
	await _open()
	var T: Dictionary = z.Tool
	var c := _coast()
	if c.is_empty():
		check("a coast", false)
		return
	var mouth: Vector2i = c[0]
	var to: Vector2 = c[1]
	var inside := mouth + Vector2i((to * 105).round())
	await _look(Vector2i((Vector2(mouth) + Vector2(inside)) * 0.5), 1.2)
	z._set_tool(T.BIG_CAVE)
	z.cave.merge(z.CAVES_READY[0][1], true)
	z.cave.fall = true
	z.cave_sea = int(z.CAVES_READY[0][2])
	await _click(Vector2(mouth))
	await _click(Vector2(inside))
	await _quiet()
	check("two clicks make a sea cave a boat gets into", z._status.text.contains("gets in"), z._status.text)
	check("... with a boat in it", z.d.boats.size() == 1)
	check("... and a waterfall", z.d.springs.size() == 1)
	await _shot("sea_page")
	z.find_problems()
	await _quiet()
	print("[shapes-gate] problems: %s" % str(z._problems.map(func(p: Dictionary) -> String: return p.text)))
	z.set_layout(1)
	z.view.set_top(6.0)
	await _quiet()
	# Walk here: the ledge, or the beach.
	z._set_tool(T.WALK)
	var line := Shapes.sea_m(z.menu.s.gen)
	var back := Vector2(inside) + to * (17.0 * 2.0 / 0.35)
	var centre: Vector2i = z.map.centre
	z._walk_there(Vector3(back.x, line + 1.4, back.y))
	z = null
	for i in 1200:
		await _w.get_tree().process_frame
		if _w._menu == null and _w.pawn != null and _w.origin_shift != Vector3.INF:
			break
	var here := Vector3(back.x * 0.35, line + 1.0, back.y * 0.35)
	await _wait_ground(here)
	var feet: Vector3 = _w.player_feet_local()
	check("Walk here stands in the cave", feet.distance_to(here) < 2.5 and BrickTerrain.surface_plate(floori(feet.x / 0.35), floori(feet.z / 0.35)) * 0.14 > feet.y + 3.0,
			"%s, asked %s" % [feet, here])
	FpsRig.face(_w.cam, _w.pawn, Vector3(-to.x, 0.05, -to.y))
	await _w._frames(90)
	print("[shapes-gate] feet %s top %.1f gen %.1f deep: %s" % [feet, BrickTerrain.surface_plate(floori(feet.x / 0.35), floori(feet.z / 0.35)) * 0.14,
			BrickTerrain.generated_plate(floori(feet.x / 0.35), floori(feet.z / 0.35)) * 0.14, _w._deep.report()])
	await _shot("sea_inside")
	await _w._frames(500)
	feet = _w.player_feet_local()
	var fc := Vector3i(floori(feet.x / 0.35), floori(feet.y / 0.14), floori(feet.z / 0.35))
	print("[shapes-gate] later feet %s, solid from %d plates under to 60 over: %s" % [feet, 6, "".join(range(-6, 60).map(func(e: int) -> String: return "#" if BrickTerrain.solid_at(fc.x, fc.y + e, fc.z) != 0 else "."))])
	print("[shapes-gate] later deep: %s" % _w._deep.report())
	await _shot("sea_inside2")
	var bs: MineBoats = _w.boats
	check("its boat is there", bs.live.size() == 1)
	if bs.live.is_empty():
		return
	var boat: Boat = bs.live.values()[0]
	await _w._frames(120)
	check("... afloat and level in still water", boat.afloat and boat.global_basis.y.y > 0.995, "%.4f" % boat.global_basis.y.y)
	var deck := int(boat.recipe.meta.boat.deck_y)
	_w.pawn.place(boat.global_transform * boat.cell_point(boat.seat_cell) + Vector3(0, 0.4, 0))
	await _w._frames(30)
	check("the player stands on its deck", bs.aboard() == boat, "deck %d" % deck)
	_w._gate = false   # (its keys are the game's only out of a gate)
	await _key(KEY_H)
	check("H takes the helm", bs.steering == boat)
	bs.thrust_for_test = Vector2(0, -1)
	var p0 := boat.global_position
	var worst := 0
	var m: Vector3 = _w.to_global(Vector3(mouth.x * 0.35, line, mouth.y * 0.35))
	FpsRig.face(_w.cam, _w.pawn, Vector3(-to.x, 0.0, -to.y))
	var shot := false
	var out := 0.0
	for i in 2400:
		await _w.get_tree().physics_frame
		worst = maxi(worst, bs.bumps)
		var gone := Vector2(boat.global_position.x - p0.x, boat.global_position.z - p0.z).length()
		out = -(Vector2(boat.global_position.x - m.x, boat.global_position.z - m.z).dot(to))
		if not shot and out > -14.0:
			shot = true
			await _shot("sea_leaving")
		if out > 45.0 or (i > 600 and gone < 2.0):
			break
	check("... bow first", boat.vel.normalized().dot(MineBoats.bow(boat.global_basis)) > 0.97, "%.3f" % boat.vel.normalized().dot(MineBoats.bow(boat.global_basis)))
	check("the boat is sailed out of the cave to the sea", out > 40.0 and bs.aboard() == boat, "%.0f m past the opening, %d touches of the rock" % [out, worst])
	FpsRig.face(_w.cam, _w.pawn, Vector3(to.x, 0.06, to.y))
	bs.thrust_for_test = Vector2(0, 0.001)
	await _w._frames(150)
	await _shot("sea_from_boat")
	# Into the rock beside the opening on purpose.
	var side := Vector3(-to.y, 0, to.x)
	var start := Vector3(m.x, boat.global_position.y, m.z) + side * 16.0 - Vector3(to.x, 0, to.y) * 14.0
	while start.distance_to(m) < 60.0 and not bs.has_room(Transform3D(MineBoats.facing(atan2(-to.y, to.x)), _w.to_local(start)), BoatBuild.size_of("")):
		start -= Vector3(to.x, 0, to.y) * 2.0   # (land there: from further out)
	boat.global_transform = Transform3D(MineBoats.facing(atan2(-to.y, to.x)), start)
	boat.vel = Vector3.ZERO
	bs.thrust_for_test = Vector2(0, -1)
	bs.bumps = 0
	var lost_at := -1
	for i in 420:
		await _w.get_tree().physics_frame
		if lost_at < 0 and bs.steering != boat:
			lost_at = i
			print("[shapes-gate]   helm lost at %d: ghost %s swim %s in its frame %s up %.3f y %.2f" % [i, _w.pawn.ghost != null, _w.pawn.moves.swimming, boat.global_transform.affine_inverse() * _w.pawn.feet(), boat.global_basis.y.y, boat.global_position.y])
	check("... and the helm is kept", lost_at < 0)
	var w: Vector3 = _w.to_local(boat.global_transform * boat.cell_point(Vector3i(20, 8, 7)))
	check("sailed at the rock it stops against it", bs.bumps > 0 and BrickTerrain.solid_at(floori(w.x / 0.35), floori(w.y / 0.14), floori(w.z / 0.35)) == 0
			and boat.afloat, "%d touches, vel %.2f" % [bs.bumps, boat.vel.length()])
	bs.thrust_for_test = Vector2.ZERO
	await _key(KEY_H)
	check("H lets go", bs.steering == null)
	_w._gate = true
	# Back to the page.
	_w.toggle_menu()
	await _w._frames(20)
	z = _w._menu._designer
	check("M opens the designer again, as it was", z != null and z.map.centre == centre and z._layout == 1 and z.view._cut_m > 5.0)
	if z != null:
		await _quiet()
		await _shot("sea_back")
	_w.toggle_menu()
	await _w._frames(5)


func _bridges() -> void:
	await _land(true)


func _land(walk := false) -> void:
	await _open()
	var T: Dictionary = z.Tool
	var at := _flat()
	var cave_at := at
	await _look(at, 1.5)
	z._set_tool(T.BIG_CAVE)
	z.cave.merge(z.CAVES_READY[1][1], true)
	z.cave_sea = 2
	await _click(Vector2(at) + Vector2(-170, 0))
	await _click(Vector2(at) + Vector2(20, 0))
	await _quiet()
	check("a great cavern by two clicks", z.d.tunnels.size() > 10, z._status.text)
	at = _level(at)
	var bx := at.x
	# Four bridges in a row, over a valley dug for them.
	z.d.features.append({"kind": "raise", "x": bx, "z": at.y, "r": 26.0, "soft": 0.45, "amount": -14.0, "rough": 0.0})
	z.changed()
	await _quiet()
	var i := 0
	for k in ["rock", "wood", "stone", "rope"]:
		var a := Vector2i(bx - 78, at.y - 45 + i * 30)
		var b := Vector2i(bx + 78, a.y)
		z.bridge.kind = [0, 1, 2, 3][i]
		z.put_bridge(Vector3(a.x, z._top_y(a.x, a.y), a.y), Vector3(b.x, z._top_y(b.x, b.y), b.y))
		i += 1
	await _quiet()
	z.find_problems()
	await _quiet()
	print("[shapes-gate] problems: %s" % str(z._problems.map(func(p: Dictionary) -> String: return p.text)))
	await _look(Vector2i(bx, at.y), 1.0)
	await _shot("land_page")
	var y: float = z._top_y(bx - 84, at.y - 20)
	z._walk_there(Vector3(bx - 84, y, at.y - 20))
	z = null
	var here := Vector3((bx - 84) * 0.35, y, (at.y - 20) * 0.35)
	await _wait_ground(here)
	check("Walk here stands at the bridges", _w.player_feet_local().distance_to(here) < 6.0, str(_w.player_feet_local()))
	# Seen from beside.
	_w.set_on_foot(false)
	_w._fly_to(here + Vector3(6, 8, -24), Vector3(0.75, -0.22, 0.6).normalized())
	await _w._frames(200)
	await _shot("land_bridges")
	# Walked over, each: the player's own body and keys.
	i = 0
	for k in ["rock", "wood", "stone", "rope"] if walk else []:
		if "--only-stone" in OS.get_cmdline_user_args() and k != "stone":
			i += 1
			continue
		var a := Vector3((bx - 84) * 0.35, 0, (at.y - 45 + i * 30 + 0.5) * 0.35)
		a.y = (BrickTerrain.surface_plate(floori(a.x / 0.35), floori(a.z / 0.35)) + 1) * 0.14 + 0.05
		_w.set_on_foot(true, a)
		FpsRig.face(_w.cam, _w.pawn, Vector3.RIGHT)
		await _wait_ground(a)
		Input.action_press(&"move_forward")
		Input.action_press(&"sprint")
		var low := 1e9
		for f in 60 * 22:
			await _w.get_tree().physics_frame
			var now: Vector3 = _w.player_feet_local()
			low = minf(low, now.y)
			if now.x > (bx + 80) * 0.35:
				break
		var p: Vector3 = _w.player_feet_local()
		if p.x < (bx + 76) * 0.35:
			await _shot("land_stuck_%s" % k)
			var st: PhysicsDirectSpaceState3D = _w.get_world_3d().direct_space_state
			for h in 11:
				var from: Vector3 = _w.to_global(p + Vector3(0, 0.05 + h * 0.18, 0))
				var hit := st.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3(1.2, 0, 0), 1, [_w.pawn.body.get_rid()]))
				print("[shapes-gate]     %.2f m up: %s" % [0.05 + h * 0.18, "clear" if hit.is_empty() else "%.2f m %s %s" % [hit.position.x - from.x, hit.normal, hit.collider]])
			print("[shapes-gate]   stopped at stud %d, %d; ground there %d, ahead %s" % [floori(p.x / 0.35), floori(p.z / 0.35), BrickTerrain.surface_plate(floori(p.x / 0.35), floori(p.z / 0.35)),
					range(4).map(func(e: int) -> int: return BrickTerrain.surface_plate(floori(p.x / 0.35) + e, floori(p.z / 0.35)))])
		Input.action_release(&"move_forward")
		Input.action_release(&"sprint")
		check("the player walks over the %s bridge" % k, p.x > (bx + 76) * 0.35 and low > a.y - 6.0, "to %.0f of %.0f m, lowest %.1f m" % [p.x - a.x, 160 * 0.35, low - a.y])
		i += 1
	if walk:
		return
	# In the cavern.
	at = cave_at
	var hall := Vector3((at.x + 20) * 0.35, Shapes.ground(WorldPreview.new(), {}, 0, 0) * 0.0, at.y * 0.35)
	var mouth_y := (BrickTerrain.surface_plate(at.x - 170, at.y) + 1) * 0.14
	hall.y = mouth_y + 1.0
	_w.designer_back = {}
	_w.walk_here(hall - Vector3(3, 0, 0), {})
	await _wait_ground(hall)
	FpsRig.face(_w.cam, _w.pawn, Vector3(-1, 0.08, 0))
	await _w._frames(120)
	check("the great cavern is stood in", BrickTerrain.surface_plate(floori(_w.player_feet_local().x / 0.35), floori(_w.player_feet_local().z / 0.35)) * 0.14
			> _w.player_feet_local().y + 10.0, str(_w.player_feet_local()))
	await _shot("land_cavern")
	_w.set_on_foot(false)
	_w._fly_to(Vector3((at.x - 170) * 0.35 - 24, mouth_y + 9, at.y * 0.35 + 8), Vector3(1, -0.12, -0.2).normalized())
	await _w._frames(240)
	await _shot("land_opening")


func _look_of(kind: String) -> Dictionary:
	return z._looks.get("%s|x%s" % [kind, str(z.d[kind].extra[0].id)], {})


func _drag(from: Vector2, to: Vector2) -> void:
	await _w._frames(3)
	var xf: Transform2D = z.map.get_global_transform_with_canvas()
	var a: Vector2 = xf * z.map.to_px(from)
	var b: Vector2 = xf * z.map.to_px(to)
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = a
	e.global_position = a
	e.pressed = true
	Input.parse_input_event(e)
	await _w._frames(2)
	for i in 6:
		var m := InputEventMouseMotion.new()
		m.position = a.lerp(b, (i + 1) / 6.0)
		m.global_position = m.position
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		Input.parse_input_event(m)
		await _w._frames(1)
	e = e.duplicate()
	e.position = b
	e.global_position = b
	e.pressed = false
	Input.parse_input_event(e)
	await _w._frames(3)
	await _quiet()


## Changed cells in a site's boxes.
func _edits_in(boxes: PackedInt32Array) -> int:
	var n := 0
	var size := BrickTerrain.get_region_studs()
	var seen := {}
	for i in range(0, boxes.size(), 6):
		for rx in range(floori(boxes[i] / float(size)), floori(boxes[i + 3] / float(size)) + 1):
			for rz in range(floori(boxes[i + 2] / float(size)), floori(boxes[i + 5] / float(size)) + 1):
				seen[Vector2i(rx, rz)] = true
	for r: Vector2i in seen:
		var e: PackedByteArray = BrickTerrain.get_region_edits(r.x, r.y)
		@warning_ignore("integer_division")
		n += (e.size() - WorldPreview.drop_boxes(e, 13, boxes).size()) / 13
	return n


## The world's own laying, as when the player comes near (a gate's is off).
func _lay(at: Vector2i, dungeon_at: Vector2i) -> void:
	var sea := floori(float(_w.settings.gen.sea_m) / 0.14)
	for i in 900:
		PuzzleTemple.tend_world(_w.wiring, int(_w.settings.seed), at, sea)
		DungeonWorld.tend_world(_w.wiring, int(_w.settings.seed), dungeon_at, sea)
		await _w.get_tree().process_frame
		if i > 20 and PuzzleTemple.queue.is_empty() and DungeonWorld.queue.is_empty() and not WiringDungeon.laying(_w.wiring):
			break


func _sites() -> void:
	await _open()
	var T: Dictionary = z.Tool
	# (The same places and rooms each run; `--dice=n`: others.)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--dice="):
			seed(int(a.get_slice("=", 1)))
	z.menu.s["temples"] = true
	z.menu.s["dungeons"] = true
	z._forget_sites()
	# Level, and no temple or dungeon of the generator's within 110 m.
	var at := _flat()
	for i in 12:
		at = _level(at)
		await _look(at, 1.0)
		if not z._sites.any(func(t: Dictionary) -> bool: return Vector2(t.x, t.z).distance_to(Vector2(at)) < 420.0):
			break
	print("[shapes-gate] in view: %s" % str(z._sites.map(func(t: Dictionary) -> Array: return [t.kind, t.key, t.x, t.z])))
	z._set_tool(T.SITE)
	z.site_kind = "temples"
	await _click(Vector2(at) + Vector2(-60, -40))
	await _quiet()
	check("a click puts a temple down", z.d.temples.extra.size() == 1 and bool(_look_of("temples").get("ok", false)), z._status.text)
	var f0 := int(z.d.temples.extra[0].f)
	await _key(KEY_R)
	await _quiet()
	check("R turns it", z.d.temples.extra.size() == 1 and int(z.d.temples.extra[0].f) == Shapes.QUARTER[f0])
	z.site_kind = "dungeons"
	z._sel = {}
	await _click(Vector2(at) + Vector2(70, 60))
	await _quiet()
	check("... and a dungeon", z.d.dungeons.extra.size() == 1 and bool(_look_of("dungeons").get("ok", false)), z._status.text)
	var e0: Dictionary = z.d.temples.extra[0].duplicate()
	await _drag(Vector2(e0.x, e0.z), Vector2(e0.x - 40, e0.z + 10))
	var e1: Dictionary = z.d.temples.extra[0]
	check("dragged, it moves", absi(int(e1.x) - int(e0.x) + 40) < 6 and absi(int(e1.z) - int(e0.z) - 10) < 6, "%s -> %s" % [e0, e1])
	z.undo()
	await _quiet()
	check("undo puts it back", int(z.d.temples.extra[0].x) == int(e0.x))
	await _shot("sites_map")
	z.set_layout(1)
	await _quiet()
	await _shot("sites_3d")
	z.set_layout(0)
	# One of the generator's, taken away and given back.
	var own: Array = z._sites.filter(func(t: Dictionary) -> bool: return not str(t.key).begins_with("x"))
	if not own.is_empty():
		z._sel = {"what": "site", "kind": own[0].kind, "key": own[0].key}
		z._delete_sel()
		await _quiet()
		check("Delete takes one of the generator's away", z.d[own[0].kind].off.has(own[0].key)
				and not z._sites.any(func(t: Dictionary) -> bool: return t.kind == own[0].kind and str(t.key) == str(own[0].key)))
		z.undo()
		await _quiet()
	# One on a mountainside: not built, and what the button does about it.
	var hill := at + Vector2i(420, 0)
	z.d.features.append({"kind": "raise", "x": hill.x, "z": hill.y, "r": 60.0, "soft": 1.0, "amount": 70.0, "rough": 0.5, "salt": 3})
	for k: String in ["temples", "dungeons"]:
		z.d.features.resize(1)
		z.d[k].extra.append({"id": 77, "x": hill.x + 70, "z": hill.y, "f": 0, "seed": 5, "fixed": false})
		z.changed()
		await _quiet()
		z.find_problems()
		await _quiet()
		var found: bool = z._problems.any(func(p: Dictionary) -> bool: return p.fix == "level")
		for i in 2:
			var bad: Array = z._problems.filter(func(p: Dictionary) -> bool: return p.fix == "level")
			if not bad.is_empty():
				z.fix(bad[0])
				await _quiet()
		check("%s on a mountainside: found and fixed" % k, not z._problems.any(func(p: Dictionary) -> bool: return p.fix == "level"),
				"found %s, left %s" % [found, z._problems])
		z.d[k].extra = z.d[k].extra.filter(func(e: Dictionary) -> bool: return int(e.id) != 77)
	z.d.features.clear()
	z.changed()
	await _quiet()
	# Built.
	var te: Dictionary = z.d.temples.extra[0].duplicate()
	var de: Dictionary = z.d.dungeons.extra[0].duplicate()
	var was: Dictionary = _look_of("temples")
	var was_d: Dictionary = _look_of("dungeons")
	z.menu.apply()
	z = null
	for i in 900:
		await _w.get_tree().process_frame
		if _w._menu == null and i > 30:
			break
	await _lay(Vector2i(te.x, te.z), Vector2i(de.x, de.z))
	check("the world builds the temple there", PuzzleTemple.records.has(int(te.id)) and _w.wiring.sites.size() >= 2, "%d puzzles" % _w.wiring.sites.size())
	print("[shapes-gate] laid: %s, asked %s" % [_w.wiring.dungeons.values().map(func(q: Dictionary) -> Array: return [q.seed, q.pieces[0][1], q.next, q.pieces.size()]), de])
	check("... and the dungeon", _w.wiring.dungeons.size() == 1 and _w.wiring.rooms.size() >= 4, "%d rooms" % _w.wiring.rooms.size())
	var shrine: Array = was.boxes[0]
	var wall := Vector3i(int((shrine[0].x + shrine[1].x) * 0.5), int(PuzzleTemple.floor_top(PuzzleTemple.ground_of(te.x, te.z, te.f, func(x: int, zz: int) -> int: return BrickTerrain.generated_plate(x, zz)))) - 2, int((shrine[0].z + shrine[1].z) * 0.5))
	check("its shrine is where the map drew it", BrickTerrain.solid_at(wall.x, wall.y, wall.z) == PuzzleSites.temple_material(), str(BrickTerrain.solid_at(wall.x, wall.y, wall.z)))
	_w.set_on_foot(false)
	var eye := Vector3(wall.x * 0.35 - 16, wall.y * 0.14 + 9, wall.z * 0.35 - 16)
	_w._fly_to(eye, (Vector3(wall.x * 0.35, wall.y * 0.14 + 1, wall.z * 0.35) - eye).normalized())
	await _w._frames(200)
	await _shot("sites_temple")
	_w.save_edits(true)
	check("the dungeon faces as the map drew it", _w.wiring.dungeons.values().any(func(q: Dictionary) -> bool: return int(q.facing) == int(was_d.f)))
	var built_at := str(_w.wiring.dungeons.values().map(func(q: Dictionary) -> Array: return [q.pieces[0][1], q.facing, q.get("depth")]))
	# Moved, built as they are.
	await _open()
	await _look(at, 1.0)
	check("nothing waits to be applied", not _w._menu.unapplied())
	z._set_tool(T.SITE)
	for i in 5:   # (on from a place where it cannot stand)
		var e: Dictionary = z.d.temples.extra[0]
		await _drag(Vector2(e.x, e.z), Vector2(te.x + 10 - 40 * i, te.z - 150))
		if bool(_look_of("temples").ok):
			break
	for i in 5:
		var e: Dictionary = z.d.dungeons.extra[0]
		await _drag(Vector2(e.x, e.z), Vector2(de.x - 20 + 40 * i, de.z + 130))
		if bool(_look_of("dungeons").ok):
			break
	var te2: Dictionary = z.d.temples.extra[0].duplicate()
	var de2: Dictionary = z.d.dungeons.extra[0].duplicate()
	print("[shapes-gate] moved: %s -> %s ok %s, %s -> %s ok %s" % [[te.x, te.z], [te2.x, te2.z], _look_of("temples").get("ok"), [de.x, de.z], [de2.x, de2.z], _look_of("dungeons").get("ok")])
	z.menu.apply()
	for i in 600:
		await _w.get_tree().process_frame
		if _w._menu == null or _w._menu._ask != null:
			break
	check("moving built ones asks first", _w._menu != null and _w._menu._ask != null)
	if _w._menu == null or _w._menu._ask == null:
		return
	await _w._frames(5)
	await _shot("sites_ask")
	for b: Button in _w._menu._ask.find_children("*", "Button", true, false):
		if b.text.begins_with("Apply"):
			await _w._click(b.get_global_rect().get_center())
			break
	z = null
	for i in 900:
		await _w.get_tree().process_frame
		if _w._menu == null and i > 30:
			break
	await _w._frames(30)
	var left := [0, 0]
	for i in 2:
		var boxes := PackedInt32Array()
		for b: Array in [was, was_d][i].boxes:
			boxes.append_array([b[0].x, b[0].y, b[0].z, b[1].x, b[1].y, b[1].z])
		left[i] = _edits_in(boxes)
	print("[shapes-gate] after: dungeons %s done %s" % [_w.wiring.dungeons.values().map(func(q: Dictionary) -> Array: return [q.seed, q.pieces[0][1], q.next, q.pieces.size()]), DungeonWorld.done])
	for i in 2:
		if left[i] > 0:
			var some := []
			var size := BrickTerrain.get_region_studs()
			for b: Array in [was, was_d][i].boxes:
				for rx in range(floori(b[0].x / float(size)), floori(b[1].x / float(size)) + 1):
					for rz in range(floori(b[0].z / float(size)), floori(b[1].z / float(size)) + 1):
						var e: PackedByteArray = BrickTerrain.get_region_edits(rx, rz)
						for o in range(0, e.size() - 12, 13):
							var p := Vector3i(e.decode_s32(o), e.decode_s32(o + 4), e.decode_s32(o + 8))
							if p.x >= b[0].x and p.y >= b[0].y and p.z >= b[0].z and p.x <= b[1].x and p.y <= b[1].y and p.z <= b[1].z and some.size() < 12:
								some.append([p, e[o + 12], BrickTerrain.generated_plate(p.x, p.z)])
			print("[shapes-gate]   left (cell, material, ground): %s; built %s" % [some, built_at])
	check("the old rooms are the ground again", left[0] < 4 and left[1] < 4, str(left))
	var all := PackedInt32Array()
	for b: Array in was.boxes + was_d.boxes:
		all.append_array([b[0].x, b[0].y, b[0].z, b[1].x, b[1].y, b[1].z])
	var rest := 0
	for c: Vector3i in _w.wiring.devices.keys() + _w.wiring.cables.keys() + _w.wiring.wires.keys() \
			+ PuzzleTemple.stone.map(func(q: Array) -> Vector3i: return q[0]) \
			+ _w.chests.chests.keys().map(func(k: String) -> Vector3i: return Vector3i(int(k.get_slice(",", 0)) * 2, int(k.get_slice(",", 1)), int(k.get_slice(",", 2)) * 2)):
		for i in range(0, all.size(), 6):
			if c.x >= all[i] and c.y >= all[i + 1] and c.z >= all[i + 2] and c.x <= all[i + 3] and c.y <= all[i + 4] and c.z <= all[i + 5]:
				rest += 1
				break
	check("... their puzzles, traps, stone and chests gone", rest == 0 and _w.wiring.rooms.is_empty() and _w.wiring.dungeons.is_empty()
			and not PuzzleTemple.records.has(int(te.id)) and not _w.wiring.sites.values().any(func(q: Dictionary) -> bool: return int(q.get("temple", -1)) == int(te.id)),
			"%d parts left" % rest)
	await _lay(Vector2i(te2.x, te2.z), Vector2i(de2.x, de2.z))
	print("[shapes-gate] dungeons now %s, rooms %s" % [_w.wiring.dungeons.values().map(func(q: Dictionary) -> Array: return [q.seed, q.pieces[0][1], q.pieces.size()]), _w.wiring.rooms.size()])
	if not PuzzleTemple.records.has(int(te2.id)):
		var tg := PuzzleTemple.ground_of(te2.x, te2.z, te2.f)
		print("[shapes-gate]   temple not built: done %s, ground %s, built on %s" % [PuzzleTemple.done, tg, PuzzleTemple.built_on(te2.x, te2.z, te2.f, tg)])
	check("built where they went", PuzzleTemple.records.has(int(te2.id)) and _w.wiring.dungeons.size() == 1 and _w.wiring.rooms.size() >= 4)
	var spots := PuzzleTemple.sites_near(int(_w.settings.seed), at, floori(float(_w.settings.gen.sea_m) / 0.14))
	check("the waypoints know it", spots.any(func(t: Dictionary) -> bool: return int(t.id) == int(te2.id) and bool(t.laid)))


func _boat() -> void:
	var pv := WorldPreview.new()
	pv.set_world(int(_w.settings.seed), _w.settings.gen, {})
	z = {"pv": pv}
	var c := _coast()
	z = null
	var to: Vector2 = c[1]
	# Open water: 5 m deep and more for 60 m round.
	var p := Vector2(c[0])
	for i in 40000:
		var q := Vector2(c[0]) + Vector2.from_angle(i * 0.7) * (60.0 + i * 0.5)
		if range(9).all(func(e: int) -> bool: return float(pv.column(int(q.x + (e % 3 - 1) * 170), int(q.y + (floori(e / 3.0) - 1) * 170)).height_m) < -5.0):
			p = q
			break
	print("[shapes-gate] coast %s, water %.1f m deep at %s, %.0f studs out" % [c, -float(pv.column(int(p.x), int(p.y)).height_m), p, p.distance_to(Vector2(c[0]))])
	var sea := BrickWave.get_sea_level()
	var eye := Vector3(p.x * 0.35, sea + 3.0, p.y * 0.35)
	_w.set_on_foot(false)
	_w._fly_to(eye, Vector3(-to.x, -0.35, -to.y).normalized())
	await _wait_ground(eye)
	await _w._frames(60)
	var bs: MineBoats = _w.boats
	var inv: Inventory = _w.builder.inv
	inv.creative = false
	inv.set_slot(inv.hand_addr(), ItemStack.make(&"boat", 1))
	_w.builder.target = {}
	check("the boat item is a thing to hold and to make", _w.builder.hand_kind() == "boat"
			and RecipeBook.category_of_item(&"boat") == "travel")
	check("used at the sea it puts a boat there", _w.builder.place_target() and bs.live.size() == 1 and inv.hand() == null, bs.hint)
	if bs.live.is_empty():
		var c0: Camera3D = _w._eye_camera()
		var e0: Vector3 = _w.to_local(c0.global_position)
		for d in range(0, 16, 3):
			var q := e0 + Vector3(-to.x, 0, -to.y) * d
			print("[shapes-gate]   (eye %s) %d m on: ground %.1f sea %.1f water %d" % [e0, d, BrickTerrain.surface_plate(floori(q.x / 0.35), floori(q.z / 0.35)) * 0.14, sea, int(BrickFluid.fluid_at(Vector3(q.x, sea - 0.6, q.z)))])
		return
	var boat: Boat = bs.live.values()[0]
	await _w._frames(240)
	check("... afloat", boat.afloat and boat.global_basis.y.y > 0.88 and boat.bricked, "%.3f" % boat.global_basis.y.y)
	await _shot("boat_own")
	# Aboard, sailed.
	_w.set_on_foot(true, _w.to_local(boat.global_transform * boat.cell_point(boat.seat_cell)) + Vector3(0, 0.4, 0))
	await _w._frames(40)
	check("stood on", bs.aboard() == boat)
	bs.take_helm()
	bs.thrust_for_test = Vector2(0, -1)
	var from := boat.global_position
	var off := 0
	var wet := 0
	var deepest := 0.0
	var drop := 0.0
	var tilt := 0.0
	for i in 600:
		await _w.get_tree().physics_frame
		if bs.bumps > 0:
			break   # (another shore ahead: far enough)
		var fl: Vector3 = _w.player_feet_local()
		var over := float(_w.water.sea.surface_at(fl)) - fl.y
		wet += int(over > 0.0)
		deepest = maxf(deepest, over)
		drop = maxf(drop, absf(boat.vel.y))
		tilt = maxf(tilt, rad_to_deg(acos(clampf(boat.global_basis.y.y, -1.0, 1.0))))
		off += int(bs.aboard() != boat or bs.steering != boat)
	check("the player stays aboard at the helm in the swell, on their feet", off == 0 and not _w.pawn.moves.swimming, "%d ticks off" % off)
	var hs: Array = []
	for i in 400:
		hs.append(float(BrickWave.sample_heights(PackedVector2Array([Vector2(from.x + i * 0.7, from.z)]), boat.wave_t)[0]) - sea)
	var steep := 0.0
	for i in range(8, 400):
		steep = maxf(steep, absf(hs[i] - hs[i - 8]) / 5.6)
	print("[shapes-gate]   waves %.1f to %.1f m, a slope of %.2f over 6 m" % [hs.min(), hs.max(), steep])
	print("[shapes-gate]   drawn water over the deck in %d ticks, %.2f m at most; up and down at %.1f m/s, tilted %.0f degrees at most" % [wet, deepest, drop, tilt])
	check("the waves drawn do not stand over its deck", deepest < 0.4, "%.2f m" % deepest)
	var way := boat.global_position - from
	way.y = 0.0
	check("it sails bow first", way.length() > 15.0 and way.normalized().dot(MineBoats.bow(boat.global_basis)) > 0.95, "%.1f m, %.3f" % [way.length(), way.normalized().dot(MineBoats.bow(boat.global_basis))])
	print("[shapes-gate]   coming to rest: %s" % str(boat.vel))
	var bow_at := boat.global_transform * boat.cell_point(Vector3i(39, 6, 7)) - boat.global_position
	check("... its pointed end", Vector3(bow_at.x, 0, bow_at.z).normalized().dot(MineBoats.bow(boat.global_basis)) > 0.98)
	await _smooth(boat)
	bs.let_go()
	bs.thrust_for_test = Vector2.ZERO
	await _w._frames(60)
	# Forward goes where they look, whichever way the boat lies.
	for deg in [0, 90, 200]:
		_w.pawn.place(boat.global_transform * boat.cell_point(Vector3i(16, 13, 7)) + Vector3(0, 0.3, 0))
		await _w._frames(25)
		var look_to := Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(deg))
		FpsRig.face(_w.cam, _w.pawn, look_to)
		await _w._frames(3)
		var a0: Vector3 = boat.global_transform.affine_inverse() * _w.pawn.feet()
		_w._gate = false
		Input.action_press(&"move_forward")
		for i in 14:
			await _w.get_tree().physics_frame
		print("[shapes-gate]   move %s cam %s want %s ghost z %s boat z %s ghost %s vel %s" % [_w.pawn.intents.move, -_w.cam.global_basis.z, look_to, "" if _w.pawn.ghost == null else str(_w.pawn.ghost.ghost_to_real().basis.z), boat.global_basis.z, _w.pawn.ghost != null, _w.pawn.body.velocity])
		Input.action_release(&"move_forward")
		_w._gate = true
		var went: Vector3 = boat.global_basis * (boat.global_transform.affine_inverse() * _w.pawn.feet() - a0)
		went.y = 0.0
		check("aboard, forward goes where they look (%d)" % deg, went.length() > 0.5 and went.normalized().dot(look_to) > 0.85, "%.2f m, %.2f" % [went.length(), went.normalized().dot(look_to)])
	_w.pawn.place(boat.global_transform * boat.cell_point(boat.seat_cell) + Vector3(0, 0.4, 0))
	await _w._frames(20)
	bs.take_helm()
	bs.thrust_for_test = Vector2(0, 1.0)
	for i in 90:
		await _w.get_tree().physics_frame
	bs.let_go()
	bs.thrust_for_test = Vector2.ZERO
	await _w._frames(150)
	await _shot("boat_sailed")
	# Shot: a hole in its bulwark and deck edge, over the water.
	var hole := boat.global_transform * boat.cell_point(Vector3i(8, 13, 1))
	boat.damage(hole, {"blast": true, "radius": 0.8, "hp": 255})
	await _w._frames(60)
	var lost := boat.gone().size()
	var ids := boat.gone()
	ids.sort()
	check("a shot takes bricks out of it", lost > 2, "%d" % lost)
	_w.set_on_foot(false)
	await _w._frames(5)
	var rest: Vector3 = _w.to_local(boat.global_position)
	await _w._frames(120)
	var at := _w.to_local(boat.global_position) as Vector3
	print("[shapes-gate]   left alone for 120 frames it goes %.2f m, vel %s" % [Vector2(at.x - rest.x, at.z - rest.z).length(), boat.vel])
	# The world left and opened again.
	_w.generate(_w.settings.duplicate(true))
	for i in 20:   # (the start puts the eye at the spawn first)
		await _w._frames(10)
		_w.set_on_foot(false)
		_w._fly_to(at + Vector3(0, 6, 0), Vector3.FORWARD)
	_w._fly_to(at + Vector3(0, 6, 0) - Vector3(to.x, 0, to.y) * 12.0, Vector3(to.x, -0.4, to.y).normalized())
	await _wait_ground(at)
	await _w._frames(200)
	bs = _w.boats
	check("opened again, the boat is there", bs.live.size() == 1, "%d berths, eye %s" % [bs.berths.size(), _w._eye()])
	if bs.live.is_empty():
		return
	boat = bs.live.values()[0]
	var now := boat.gone()
	now.sort()
	check("... where it was left, with its hole", now == ids and _w.to_local(boat.global_position).distance_to(at) < 5.0,
			"%d of %d, %.1f m off" % [now.size(), lost, _w.to_local(boat.global_position).distance_to(at)])
	check("... and it floats", boat.afloat and boat.global_basis.y.y > 0.88 and boat.global_position.y > sea - 5.0)
	await _shot("boat_hole")
	# Taken up only when whole; mended through the builder, by the player's own look.
	inv = _w.builder.inv
	inv.creative = false
	check("a broken one is not taken up", not bs.take_up(boat))
	inv.set_slot(inv.hand_addr(), ItemStack.make(&"wood", 900))
	var tries := 0
	while not boat.gone().is_empty() and tries < 60:
		tries += 1
		var target_at := boat.global_transform * boat.cell_point(Vector3i(8, 11, 3))
		_w._fly_to(_w.to_local(target_at) + Vector3(0, 2.6, 0), Vector3.FORWARD)
		_w.walker.pitch = -1.5
		await _w._frames(3)
		_w.builder.update_target()
		if not _w.builder.target.has("boat"):
			continue
		_w.builder.place_target()
	check("wood mends it", boat.gone().is_empty(), "%d missing after %d, %s wood left" % [boat.gone().size(), tries, "no" if inv.hand() == null else str(inv.hand().count)])
	check("... and is used up", inv.hand() != null and inv.hand().count == 900 - lost * MineBoats.MEND_WOOD, str(inv.hand().count))
	await _w._frames(20)
	inv.set_slot(inv.hand_addr(), ItemStack.make(&"boat", 1))
	_w.builder.update_target()
	check("the boat item takes it up again", _w.builder.place_target() and bs.live.is_empty() and bs.berths.is_empty())
	# Another, sunk.
	_w.builder.target = {}
	check("put down again", bs.put_down(_w.to_local(_w._eye_camera().global_position), Vector3(-to.x, -0.4, -to.y).normalized()), bs.hint)
	if not bs.live.is_empty():
		# (Whole, it would float up again before it is looked at: held under.)
		var down: Boat = bs.live.values()[0]
		var deep := down.global_position.y - 9.0
		bs.berths[0]["under"] = MineBoats.SUNK_AFTER
		for i in 40:
			await _w.get_tree().physics_frame
			if bs.live.is_empty():
				break
			down.global_position.y = deep
			down.vel = Vector3.ZERO
		check("one sunk is given up", bs.live.is_empty() and bs.berths.is_empty())
	_w.save_edits(true)


const POOL := Vector2i(66, 34)   ## studs: a pool a boat can be sailed about in

## A stone block on the ground at `at` (its middle), a pool `size` studs and `deep`
## courses dug in its top. {lo, hi: the pool's cells}.
func _dig(at: Vector2i, size: Vector2i, deep: int) -> Dictionary:
	@warning_ignore("integer_division")
	var mid := size / 2
	var half := mid + Vector2i(6, 6)
	var low := 1 << 30
	var top := -(1 << 30)
	for x in range(at.x - half.x, at.x + half.x + 1, 4):
		for y in range(at.y - half.y, at.y + half.y + 1, 4):
			var s := BrickTerrain.surface_plate(x, y)
			low = mini(low, s)
			top = maxi(top, s)
	var b := floori(top / 3.0) + 2   # the pool's top course
	var stone := BrickTerrain.material_names().find("stone")
	low = mini(low, (b - deep + 1) * 3 - 5)   # (a floor of its own: no cave under it)
	for e: Array in [[Vector3i(at.x - half.x, low - 1, at.y - half.y), Vector3i(at.x + half.x, b * 3 + 2, at.y + half.y), stone],
			[Vector3i(at.x - mid.x, (b - deep + 1) * 3, at.y - mid.y), Vector3i(at.x + mid.x - 1, b * 3 + 2, at.y + mid.y - 1), 0]]:
		for x in range(e[0].x, e[1].x + 1, 8):   # (a fill takes 200,000 cells at most)
			var r: Dictionary = BrickTerrain.fill_box(Vector3i(x, e[0].y, e[0].z), Vector3i(mini(x + 7, e[1].x), e[1].y, e[1].z), e[2], false)
			if int(r.get("changed", 0)) > 0:
				r["anchored"] = true
				_w.terrain_edited(r)
	check("a pool with walls", BrickTerrain.solid_at(at.x + mid.x + 2, b * 3 + 1, at.y) == stone and BrickTerrain.solid_at(at.x, b * 3 + 1, at.y) == 0)
	return {"lo": Vector3i(at.x - mid.x, b - deep + 1, at.y - mid.y), "hi": Vector3i(at.x + mid.x - 1, b, at.y + mid.y - 1)}


func _pour(p: Dictionary, fluid: int, kind: int) -> void:
	# (Before the water has the ground there it takes none: a busy computer.)
	for turn in 20:
		for x in range(p.lo.x, p.hi.x + 1):
			for b in range(p.lo.y, p.hi.y + 1):
				for y in range(p.lo.z, p.hi.z + 1):
					BrickFluid.place(Vector3i(x, b, y), fluid, kind, 3)
		await _seconds(0.3)
		if int(BrickFluid.cell_info((p.lo + p.hi) / 2).fluid) == fluid:
			return


func _seconds(s: float) -> void:
	for i in int(s * Engine.physics_ticks_per_second):
		await _w.get_tree().physics_frame


## From the pool's rim, the way a player does it. Its boat, null for none.
func _launch(p: Dictionary, what: String, item := &"boat") -> Boat:
	var bs: MineBoats = _w.boats
	var mid := Vector3((p.lo.x + p.hi.x + 1) * 0.175, (p.hi.y + 1) * 0.42, (p.lo.z + p.hi.z + 1) * 0.175)
	var from := Vector3(mid.x, mid.y + 0.4, p.lo.z * 0.35 - 0.6)   # (the eye is 1.5 m over it)
	_w._fly_to(from, Vector3(0, 0, 1))
	_w.walker.pitch = -0.32
	await _w._frames(4)
	var inv: Inventory = _w.builder.inv
	inv.creative = false
	inv.set_slot(inv.hand_addr(), ItemStack.make(item, 1))
	_w.builder.target = {}
	var n := bs.live.size()
	check("%s: used at it the item puts a boat there" % what, _w.builder.place_target() and bs.live.size() == n + 1 and inv.hand() == null, bs.hint)
	if bs.live.size() == n:
		var c: Camera3D = _w._eye_camera()
		print("[shapes-gate]   pool %s, eye %s looking %s from %s, hit %s, its middle %s, top %s" % [p, _w.to_local(c.global_position), -c.global_basis.z, from,
				BrickFluid.ray_cell(_w.to_local(c.global_position), -c.global_basis.z, 14.0), BrickFluid.cell_info((p.lo + p.hi) / 2), BrickTerrain.surface_plate((p.lo.x + p.hi.x) / 2, (p.lo.z + p.hi.z) / 2)])
		await _shot("pool_none")
	return bs.live.values().back() if bs.live.size() > n else null


func _keel_y(b: Boat) -> float:
	var lo := INF
	for c in b.columns:
		lo = minf(lo, (b.global_transform * (c[0] as Vector3)).y)
	return lo


func _floats(b: Boat, what: String, kind: int) -> void:
	var under := b.level - _keel_y(b)
	check("%s: it floats, level, as deep as it should" % what, b.kind == kind and b.wet > 0.95 and b.global_basis.y.y > 0.998
			and absf(under - b.calm_draft()) < 0.1 and b.vel.length() < 0.1,
			"kind %d, %.2f m under of %.2f, %.0f%% over it, up %.4f, vel %.2f" % [b.kind, under, b.calm_draft(), b.wet * 100.0, b.global_basis.y.y, b.vel.length()])


## Boarded, sailed end to end and against the bank; its crew aboard and unhurt.
func _sail_pool(b: Boat, p: Dictionary, what: String, least: float) -> void:
	var bs: MineBoats = _w.boats
	_w.set_on_foot(true, _w.to_local(b.global_transform * b.cell_point(b.seat_cell)) + Vector3(0, 0.4, 0))
	var hp00 := float(_w.pawn.health.total_current())
	await _seconds(1.0)
	if float(_w.pawn.health.total_current()) < hp00:
		print("[shapes-gate]   hurt getting aboard: %.0f to %.0f" % [hp00, _w.pawn.health.total_current()])
	var hp := float(_w.pawn.health.total_current())
	check("%s: stood on" % what, bs.aboard() == b)
	bs.take_helm()
	var from := b.global_position
	var far := 0.0
	var fast := 0.0
	var off := 0
	for way in [-1.0, 1.0, -1.0]:
		bs.thrust_for_test = Vector2(0.0, way)
		for i in 110:
			await _w.get_tree().physics_frame
			far = maxf(far, Vector2(b.global_position.x - from.x, b.global_position.z - from.z).length())
			fast = maxf(fast, Vector2(b.vel.x, b.vel.z).length())
			off += int(bs.aboard() != b)
	bs.thrust_for_test = Vector2.ZERO
	var m := _w.to_local(b.global_position) as Vector3
	var inside: bool = m.x > p.lo.x * 0.35 - 2.0 and m.x < p.hi.x * 0.35 + 2.0 and m.z > p.lo.z * 0.35 - 2.0 and m.z < p.hi.z * 0.35 + 2.0
	check("%s: sailed" % what, far > least and off == 0 and inside, "%.1f m off, %.1f m/s at most, %d ticks not aboard, %d touches" % [far, fast, off, bs.bumps])
	var hp2 := float(_w.pawn.health.total_current())
	check("%s: its crew is dry and unhurt" % what, not _w.pawn.moves.swimming and hp2 >= hp, "%.0f of %.0f" % [hp2, hp])
	print("[shapes-gate]   a tick afloat %.2f ms, %.2f at worst, %d late" % [b.float_us / 1000.0, b.float_us_max / 1000.0, b.late_ticks])
	bs.let_go()
	await _seconds(2.5)


func _site(n: int) -> Array:
	var pv := WorldPreview.new()
	pv.set_world(int(_w.settings.seed), _w.settings.gen, {})
	z = {"pv": pv}
	var at := _flat()
	z = null
	var h := float(pv.column(at.x, at.y).height_m)
	var eye := Vector3(at.x * 0.35, h + 14.0, at.y * 0.35)
	_w.set_on_foot(false)
	_w._fly_to(eye, Vector3(0, -0.5, 1).normalized())
	await _wait_ground(eye)
	await _w._frames(40)
	var out := []
	for i in n:
		@warning_ignore("integer_division")
		out.append(at + Vector2i(0, (i - n / 2) * 60))
	return out


func _gone(b: Boat) -> void:
	_w.set_on_foot(false)
	await _w._frames(2)
	check("taken up again", _w.boats.take_up(b), _w.boats.hint)
	await _w._frames(3)


func _pool() -> void:
	var at: Array = await _site(1)
	var p := _dig(at[0], POOL, 5)
	await _seconds(1.5)   # (till the water knows its walls)
	await _pour(p, 1, 0)
	await _seconds(1.5)
	var b: Boat = await _launch(p, "water sources")
	if b == null:
		return
	await _seconds(3.0)
	_floats(b, "water sources", 1)
	await _shot("pool_source")
	await _sail_pool(b, p, "water sources", 4.0)
	_w.set_on_foot(false)
	# The world opened again: where it was, as high.
	var was: Vector3 = _w.to_local(b.global_position)
	_w.generate(_w.settings.duplicate(true))
	for i in 12:
		await _w._frames(10)
		_w.set_on_foot(false)
		_w._fly_to(was + Vector3(0, 6, 0), Vector3.FORWARD)
	_w._fly_to(was + Vector3(-9, 6, -9), Vector3(1, -0.5, 1).normalized())
	await _wait_ground(was)
	await _seconds(4.0)
	check("opened again, it is there", _w.boats.live.size() == 1)
	if _w.boats.live.size() == 1:
		b = _w.boats.live.values()[0]
		var now: Vector3 = _w.to_local(b.global_position)
		check("... where it was, afloat", now.distance_to(was) < 0.6 and b.kind == 1 and b.wet > 0.9, "%s from %s, level %.2f" % [now, was, b.level])
		await _shot("pool_again")
		await _gone(b)
	_w.save_edits(true)


func _drain() -> void:
	var at: Array = await _site(1)
	var p := _dig(at[0], POOL, 5)
	await _seconds(1.5)   # (till the water knows its walls)
	# Finite: poured brick by brick, a volume.
	await _pour(p, 1, 3)
	await _seconds(1.5)
	var b: Boat = await _launch(p, "finite water")
	if b == null:
		return
	await _seconds(3.0)
	_floats(b, "finite water", 1)
	await _sail_pool(b, p, "finite water", 4.0)
	_w.set_on_foot(false)
	var floor_y := float(p.lo.y) * 0.42
	BrickFluid.drain_box(p.lo, p.hi, 0)
	await _seconds(4.0)
	check("drained, it lies on the floor", absf(_keel_y(b) - floor_y) < 0.12 and b.global_basis.y.y > 0.99 and b.vel.length() < 0.1,
			"%.2f m over it, up %.3f, vel %.2f" % [_keel_y(b) - floor_y, b.global_basis.y.y, b.vel.length()])
	await _shot("pool_drained")
	var shallow := {"lo": p.lo, "hi": Vector3i(p.hi.x, p.lo.y, p.hi.z)}
	await _pour(shallow, 1, 3)
	await _seconds(2.0)
	print("[shapes-gate]   a brick deep: keel %.2f m over the floor, aground %.1f s ago, it rides at %.2f" % [_keel_y(b) - floor_y, b.aground, b.calm_draft()])
	await _sail_pool(b, p, "water a brick deep", 3.0)
	await _shot("pool_shallow")
	_w.set_on_foot(false)
	await _pour(p, 1, 3)
	await _seconds(5.0)
	_floats(b, "poured full again", 1)
	await _gone(b)
	_w.save_edits(true)


func _small() -> void:
	var at: Array = await _site(1)
	var p := _dig(at[0], Vector2i(24, 20), 4)
	await _seconds(1.5)   # (till the water knows its walls)
	await _pour(p, 1, 0)
	await _seconds(1.5)
	var b: Boat = await _launch(p, "a pool smaller than it")
	if b != null:
		await _seconds(4.0)
		check("... it lies over it, still", b.global_basis.y.y > 0.95 and b.vel.length() < 0.1 and b.ang.length() < 0.1, "up %.3f, vel %.3f, turning %.3f" % [b.global_basis.y.y, b.vel.length(), b.ang.length()])
		await _shot("pool_small")
		await _gone(b)
	_w.save_edits(true)


func _lava() -> void:
	var at: Array = await _site(1)
	var p := _dig(at[0], POOL, 4)
	await _seconds(1.5)   # (till the water knows its walls)
	for kind in [0, 3]:
		var what: String = "lava sources" if kind == 0 else "finite lava"
		await _pour(p, 2, kind)
		await _seconds(2.5)
		var b: Boat = await _launch(p, what)
		if b == null:
			return
		await _seconds(3.0)
		_floats(b, what, 2)
		await _shot("lava_%d" % kind)
		await _sail_pool(b, p, what, 3.0)
		await _shot("lava_%d_aboard" % kind)
		if kind == 3:
			# Holed low in its side: the lava comes in, and it settles.
			_w.set_on_foot(false)
			var y0 := _keel_y(b)
			b.damage(b.global_transform * b.cell_point(Vector3i(14, 0, 7)), {"blast": true, "radius": 0.9, "hp": 0})
			await _seconds(8.0)
			print("[shapes-gate]   %d bricks gone, %d cells of water, up %s, level %.2f keel %.2f wet %.2f aground %.1f" % [b.gone().size(), b.hull_water.total(), b.global_basis.y, b.level, _keel_y(b), b.wet, b.aground])
			check("holed, it takes lava in and lies deeper", b.water_mass > 100.0 and _keel_y(b) < y0 - 0.02, "%.0f kg, %.2f m down" % [b.water_mass, y0 - _keel_y(b)])
			await _shot("lava_holed")
		else:
			await _gone(b)
			BrickFluid.drain_box(p.lo, p.hi, 0)
			await _seconds(0.5)
	_w.save_edits(true)


func _lake() -> void:
	var pv := WorldPreview.new()
	pv.set_world(int(_w.settings.seed), _w.settings.gen, {})
	for want in ["basin", "river"]:
		var found := Vector2i.ZERO
		var top := 0
		for r in range(100, 9000, 50):
			for a in 24:
				var q := Vector2i(int(r * cos(a * TAU / 24)), int(r * sin(a * TAU / 24)))
				if not bool(pv.column(q.x, q.y)[want]):
					continue
				var l := BrickFluid.lake_top(q.x, q.y)
				if l < -100000 or (l + 1) * 0.42 < BrickWave.get_sea_level() + 1.0:
					continue
				# Water all round: room for it.
				if [Vector2i(20, 0), Vector2i(-20, 0), Vector2i(0, 9), Vector2i(0, -9)].all(func(o: Vector2i) -> bool: return BrickFluid.lake_top(q.x + o.x, q.y + o.y) == l):
					found = q
					top = l
					break
			if found != Vector2i.ZERO:
				break
		if found == Vector2i.ZERO:
			print("[shapes-gate]   no %s with room here" % want)
			continue
		var mid := Vector3(found.x * 0.35, (top + 1) * 0.42, found.y * 0.35)
		_w.set_on_foot(false)
		_w._fly_to(mid + Vector3(0, 1.0, -7), Vector3(0, 0, 1))
		_w.walker.pitch = -0.32
		await _wait_ground(mid)
		await _seconds(2.0)
		var half := Vector3i(200, 0, 200)
		var p := {"lo": Vector3i(found.x, top, found.y) - half, "hi": Vector3i(found.x, top, found.y) + half}
		var inv: Inventory = _w.builder.inv
		inv.creative = false
		inv.set_slot(inv.hand_addr(), ItemStack.make(&"boat", 1))
		_w.builder.target = {}
		check("%s: a boat on it" % want, _w.builder.place_target() and _w.boats.live.size() == 1, "%s: %s" % [mid, _w.boats.hint])
		if _w.boats.live.is_empty():
			continue
		var b: Boat = _w.boats.live.values()[0]
		await _seconds(3.0)
		var under := b.level - _keel_y(b)
		check("%s: it floats or lies on its bed" % want, b.kind == 1 and b.global_basis.y.y > 0.97 and (absf(under - b.calm_draft()) < 0.15 or b.aground < 0.5), "%.2f m under of %.2f, aground %.1f s ago" % [under, b.calm_draft(), b.aground])
		await _shot("lake_" + want)
		await _sail_pool(b, p, want, 3.0)
		_w.set_on_foot(true, _w.to_local(b.global_transform * b.cell_point(b.seat_cell)) + Vector3(0, 0.4, 0))
		await _seconds(1.0)
		_w.boats.take_helm()
		_w.boats.thrust_for_test = Vector2(0, -1)
		await _seconds(2.0)   # (under way)
		await _smooth(b)
		_w.boats.thrust_for_test = Vector2.ZERO
		_w.boats.let_go()
		await _gone(b)
	_w.save_edits(true)


func _little() -> void:
	check("the small boat is a thing to hold and to make", RecipeBook.category_of_item(&"small_boat") == "travel"
			and str(ItemCatalog.get_def(&"small_boat").get("boat", "")) == "small")
	var at: Array = await _site(1)
	var p := _dig(at[0], Vector2i(30, 24), 4)
	await _seconds(1.5)
	await _pour(p, 1, 0)
	await _seconds(1.5)
	var b: Boat = await _launch(p, "small, water sources", &"small_boat")
	if b == null:
		return
	await _seconds(3.0)
	check("it is the small one, whole", b.data.model == "small" and b.gone().is_empty() and b.pieces.is_empty() and b.long < 6.1, "%d bricks, %.0f kg" % [b.bricks.get_alive_block_count(b.chunk), b.mass])
	_floats(b, "small, water sources", 1)
	await _shot("little")
	await _sail_pool(b, p, "small, water sources", 1.2)
	await _shot("little_aboard")
	# Walked about on, over its benches, by the player's keys.
	_w.set_on_foot(true, _w.to_local(b.global_transform * b.cell_point(b.seat_cell)) + Vector3(0, 0.4, 0))
	await _seconds(1.0)
	_w.boats.take_helm()
	_w.boats.thrust_for_test = Vector2(1, -0.4)   # (round and round)
	await _seconds(1.0)
	await _smooth(b, false)
	_w.boats.thrust_for_test = Vector2.ZERO
	_w.boats.let_go()
	_w.set_on_foot(false)
	# Holed; the world opened again; mended; taken up.
	b.damage(b.global_transform * b.cell_point(Vector3i(5, 8, 0)), {"blast": true, "radius": 0.45, "hp": 255})
	await _seconds(2.0)
	var lost := b.gone().size()
	var was: Vector3 = _w.to_local(b.global_position)
	check("small: shot, it loses bricks and floats", lost > 0 and b.last_submerged > 0.0 and b.global_basis.y.y > 0.9, "%d" % lost)
	_w.generate(_w.settings.duplicate(true))
	for i in 12:
		await _w._frames(10)
		_w.set_on_foot(false)
		_w._fly_to(was + Vector3(0, 6, 0), Vector3.FORWARD)
	_w._fly_to(was + Vector3(-5, 4, -5), Vector3(1, -0.6, 1).normalized())
	await _wait_ground(was)
	await _seconds(4.0)
	check("small: opened again, it is there", _w.boats.live.size() == 1)
	if _w.boats.live.size() != 1:
		return
	b = _w.boats.live.values()[0]
	check("... small, where it was, with its hole", b.data.model == "small" and b.gone().size() == lost and _w.to_local(b.global_position).distance_to(was) < 0.8,
			"%s, %d of %d, %.2f m off" % [b.data.model, b.gone().size(), lost, _w.to_local(b.global_position).distance_to(was)])
	for i in 20:
		if b.gone().is_empty():
			break
		_w.boats.mend(b, b.global_transform * b.cell_point(Vector3i(5, 8, 0)), 900)
	check("... mended", b.gone().is_empty(), "%d" % b.gone().size())
	await _seconds(1.0)
	# The big boat's item takes it up, and gives the small one back.
	var inv: Inventory = _w.builder.inv
	inv.creative = false
	inv.set_slot(inv.hand_addr(), ItemStack.make(&"boat", 1))
	var n0 := _held(inv, &"small_boat")
	_w.builder.target = {"boat": b, "position": _w.to_local(b.global_position)}
	check("taken up, it is the small one's item that comes back", _w.builder.place_target() and _w.boats.live.is_empty() and _held(inv, &"small_boat") == n0 + 1)
	_w.save_edits(true)


func _held(inv: Inventory, id: StringName) -> int:
	var n := 0
	for a in inv._carried():
		var s := inv.get_slot(a)
		n += s.count if s != null and s.id == id else 0
	return n


## Finite water, drained, filled with lava.
func _dregs() -> void:
	var at: Array = await _site(1)
	var p := _dig(at[0], Vector2i(30, 24), 4)
	await _seconds(1.5)
	await _pour(p, 1, 3)
	await _seconds(1.5)
	var b: Boat = await _launch(p, "small, finite water", &"small_boat")
	if b == null:
		return
	await _seconds(3.0)
	_floats(b, "small, finite water", 1)
	BrickFluid.drain_box(p.lo, p.hi, 0)
	await _seconds(4.0)
	check("small: drained, it lies on the floor", absf(_keel_y(b) - float(p.lo.y) * 0.42) < 0.12 and b.global_basis.y.y > 0.99 and b.vel.length() < 0.1,
			"%.2f m over it, up %.3f" % [_keel_y(b) - float(p.lo.y) * 0.42, b.global_basis.y.y])
	await _pour(p, 2, 3)
	await _seconds(5.0)
	_floats(b, "small, finite lava", 2)
	await _shot("little_lava")
	await _sail_pool(b, p, "small, finite lava", 1.0)
	await _gone(b)
	_w.save_edits(true)


## The designer's boats off the sea.
func _moor() -> void:
	await _open()
	var T: Dictionary = z.Tool
	var gen: Dictionary = z.menu.s.gen
	# A river, and a lake or pond, each with room for the small boat.
	var spots := {}
	for r in range(60, 9000, 40):
		for a in 32:
			var q := Vector2i(int(r * cos(a * TAU / 32)), int(r * sin(a * TAU / 32)))
			if not z.pv.wet(q.x, q.y, 1, 1, 1):
				continue
			var kind := "river" if bool(z.pv.column(q.x, q.y).river) else "lake"
			if spots.has(kind):
				continue
			var w := Shapes.boat_at(z.pv, gen, {"x": q.x, "z": q.y, "yaw": 0.0, "model": "small"})
			if not w.sea and w.ok and float(w.y) > Shapes.sea_m(gen) + 1.0:
				spots[kind] = q
		if spots.size() == 2:
			break
	print("[shapes-gate]   spots %s" % spots)
	check("a river and a lake with room", spots.size() == 2, str(spots))
	z._set_tool(T.BOAT)
	z.boat_model = "small"
	z._set_tool(T.BOAT)
	for kind: String in spots:
		var q: Vector2i = spots[kind]
		var n: int = z.d.boats.size()
		await _look(q, 0.5)
		await _click(Vector2(q))
		await _quiet()
		check("%s: a click puts a small boat there" % kind, z.d.boats.size() == n + 1 and str(z.d.boats[-1].get("model", "")) == "small" and z.d.boats[-1].has("y"),
				"%s | %s" % [z._status.text, z.d.boats])
		await _shot("moor_" + kind)
	z.find_problems()
	await _quiet()
	check("no trouble found with them", z._problems.is_empty(), str(z._problems.map(func(p: Dictionary) -> String: return p.text)))
	# On land it says so; undone.
	var dry := _flat()
	await _look(dry, 0.5)
	await _click(Vector2(dry))
	await _quiet()
	check("on land it says there is no room", z._status.text.contains("no room"), z._status.text)
	z.undo()
	await _quiet()
	# Taken, turned across and back, dragged off to the land and undone.
	if spots.has("lake"):
		z._set_tool(T.MOVE)
		z._take(Vector3(spots.lake.x, 0, spots.lake.y), false)
		check("Move takes the small boat", z._sel_name() == "A small boat", z._sel_name())
		z.push_undo()
		z._shift_sel(Vector2(dry - spots.lake), 0, 0.0)
		check("moved off the water it says so", z._status.text.contains("no room") and not z.d.boats[-1].has("y"), z._status.text)
		z.undo()
		await _quiet()
	check("... undone, both are as they were", z.d.boats.size() == spots.size() and z.d.boats.all(func(b: Dictionary) -> bool: return b.has("y")), str(z.d.boats))
	# In a stamp: with its land, put down on dry ground elsewhere.
	if spots.has("lake"):
		z.radius = 40.0
		z.keep_stamp(spots.lake, "gate boat")
		var kept := Stamps.read("gate boat")
		check("a stamp of the lake has its boat, and is not the sea's", not bool(kept.sea) and kept.lists.boats.size() == 1 and kept.lists.boats[0].has("y"), str(kept.lists.boats))
		z._set_tool(T.STAMP)
		z.stamp_pick = "gate boat"
		var n: int = z.d.boats.size()
		await _look(spots.lake, 0.5)
		await _click(Vector2(spots.lake))
		await _quiet()
		check("... put down there, it is on the water", z.d.boats.size() == n + 1 and z.d.boats[-1].has("y") and z.d.boats[-1].model == "small", "%s %s" % [z._status.text, z.d.boats])
		z.undo()
		await _quiet()
		Stamps.drop("gate boat")
	# Narrow water: laid along it, and not for the big one.
	var turned := 0
	var only := 0
	for r in range(60, 5000, 40):
		for a in 32:
			var q := Vector2i(int(r * cos(a * TAU / 32)), int(r * sin(a * TAU / 32)))
			if turned + only > 8 or not z.pv.wet(q.x, q.y, 1, 1, 1):
				continue
			var s := {"x": q.x, "z": q.y, "yaw": 0.0, "model": "small"}
			var w := Shapes.boat_at(z.pv, gen, s)
			if w.sea or not w.ok:
				continue
			turned += int(float(w.yaw) != 0.0)
			only += int(not Shapes.boat_at(z.pv, gen, {"x": q.x, "z": q.y, "yaw": 0.0}).ok)
	check("on narrow water it is turned along it, where the big one has no room", turned > 0 and only > 0, "%d turned, %d for the small one only" % [turned, only])
	# A wrong height is found and put right.
	if not z.d.boats.is_empty():
		var y := float(z.d.boats[0].y)
		z.d.boats[0].y = y + 5.0
		z.changed()
		z.find_problems()
		await _quiet()
		check("a boat over its water is found", z._problems.size() == 1 and z._problems[0].fix == "float", str(z._problems))
		if not z._problems.is_empty():
			z.fix(z._problems[0])
			await _quiet()
		check("... and fixed", is_equal_approx(float(z.d.boats[0].y), y))
	# In the world.
	var list: Array = z.d.boats.duplicate(true)
	z._walk_there(Vector3(list[0].x, float(list[0].y) + 3.0, list[0].z))
	z = null
	for i in 1200:
		await _w.get_tree().process_frame
		if _w._menu == null and _w.pawn != null and _w.origin_shift != Vector3.INF:
			break
	_w.mobs.auto = false
	for i in list.size():
		var b: Dictionary = list[i]
		var what: String = spots.keys()[i]
		var at := Vector3(b.x * 0.35, float(b.y), b.z * 0.35)
		_w.set_on_foot(false)
		_w._fly_to(at + Vector3(0, 4.0, -7.0), Vector3(0, -0.5, 1).normalized())
		await _wait_ground(at)
		await _seconds(5.0)
		var near: Array = _w.boats.live.values().filter(func(q: Boat) -> bool: return _w.to_local(q.global_position).distance_to(at) < 3.0)
		check("%s: in the world the boat is there" % what, near.size() == 1, "%s: %s" % [at, _w.boats.live.values().map(func(q: Boat) -> Vector3: return _w.to_local(q.global_position))])
		if near.is_empty():
			await _shot("moor_none")
			continue
		var o: Boat = near[0]
		var under := o.level - _keel_y(o)
		check("... small, afloat or on the bed, its water as high as the designer said", o.data.model == "small" and o.kind == 1 and o.wet > 0.9 and absf(o.level - _w.global_position.y - float(b.y)) < 0.45
				and o.global_basis.y.y > 0.97 and (absf(under - o.calm_draft()) < 0.15 or o.aground < 0.5), "%s, level %.2f of %.2f, %.0f%% over it, %.2f m under of %.2f" % [o.data.model, o.level - _w.global_position.y, b.y, o.wet * 100.0, under, o.calm_draft()])
		await _shot("moor_%s_world" % what)


## A river the small boat has room on and the big one has not.
func _creek() -> void:
	var pv := WorldPreview.new()
	pv.set_world(int(_w.settings.seed), _w.settings.gen, {})
	var found := Vector2i.ZERO
	var along := Vector2.ZERO
	var top := 0
	for r in range(100, 9000, 40):
		for a in 32:
			var q := Vector2i(int(r * cos(a * TAU / 32)), int(r * sin(a * TAU / 32)))
			if not bool(pv.column(q.x, q.y)["river"]):
				continue
			var l := BrickFluid.lake_top(q.x, q.y)
			if l < -100000 or (l + 1) * 0.42 < BrickWave.get_sea_level() + 1.0:
				continue
			for t in 8:
				var d := Vector2.from_angle(t * PI / 8)
				var has := func(s: float, c: float) -> bool:
					var o := Vector2(q) + d * s + Vector2(-d.y, d.x) * c
					return BrickFluid.lake_top(roundi(o.x), roundi(o.y)) == l
				if has.call(12, 0) and has.call(-12, 0) and has.call(0, 5) and has.call(0, -5) and not has.call(0, 11) and not has.call(0, -11):
					found = q
					along = d
					top = l
					break
			if found != Vector2i.ZERO:
				break
		if found != Vector2i.ZERO:
			break
	check("a narrow river", found != Vector2i.ZERO)
	if found == Vector2i.ZERO:
		return
	var mid := Vector3(found.x * 0.35, (top + 1) * 0.42, found.y * 0.35)
	var to := Vector3(-along.y, 0, along.x)
	_w.set_on_foot(false)
	_w._fly_to(mid + Vector3(0, 0.4, 0) - to * 3.5, to)
	_w.walker.pitch = -0.4
	await _wait_ground(mid)
	await _seconds(2.0)
	var inv: Inventory = _w.builder.inv
	inv.creative = false
	inv.set_slot(inv.hand_addr(), ItemStack.make(&"small_boat", 1))
	_w.builder.target = {}
	check("the small boat goes on it", _w.builder.place_target() and _w.boats.live.size() == 1, "%s: %s" % [mid, _w.boats.hint])
	if _w.boats.live.is_empty():
		await _shot("creek_none")
		return
	var b: Boat = _w.boats.live.values()[0]
	await _seconds(3.0)
	var under := b.level - _keel_y(b)
	check("... it floats or lies on its bed", b.kind == 1 and b.global_basis.y.y > 0.97 and (absf(under - b.calm_draft()) < 0.15 or b.aground < 0.5), "%.2f m under of %.2f, aground %.1f s ago, %.0f%% over it" % [under, b.calm_draft(), b.aground, b.wet * 100.0])
	await _shot("creek")
	var half := Vector3i(200, 0, 200)
	await _sail_pool(b, {"lo": Vector3i(found.x, top, found.y) - half, "hi": Vector3i(found.x, top, found.y) + half}, "the small boat on a narrow river", 3.0)
	await _gone(b)
	_w.save_edits(true)


## Ridden, drawn frame by frame: the view against the bricks as they are DRAWN, and
## how evenly the boat goes. (A boat drawn between the physics ticks and a view at
## them shook at 30 a second: the user, 2026-12-31.)
func _smooth(boat: Boat, evenly := true) -> void:
	var cam: Camera3D = _w._eye_camera()
	var last := Vector3.INF
	var way := Vector3.INF
	var moved := Vector3.ZERO
	var shake := 0.0
	var worst := 0.0
	var steps: Array = []
	var n := 0
	for i in 240:
		await RenderingServer.frame_pre_draw
		var drawn: Transform3D = boat._brick_node.get_global_transform_interpolated()
		var at := drawn.affine_inverse() * cam.global_position
		if last != Vector3.INF:
			# (Its change from frame to frame: they may slide a little on a tilting deck.)
			var move := at - last
			shake += move.distance_to(moved)
			worst = maxf(worst, move.distance_to(moved)) if n > 0 else 0.0
			moved = move
			steps.append(Vector2(drawn.origin.x - way.x, drawn.origin.z - way.z).length() / maxf(_w.get_process_delta_time(), 0.0001))
			n += 1
		last = at
		way = drawn.origin
	var mean: float = steps.reduce(func(a: float, b: float) -> float: return a + b, 0.0) / n
	var uneven: float = steps.reduce(func(a: float, b: float) -> float: return a + absf(b - mean), 0.0) / n
	print("[shapes-gate]   ridden at %.0f fps: the view shakes %.1f mm a frame against the bricks, %.1f at worst; drawn at %.1f m/s, uneven by %.1f" % [Engine.get_frames_per_second(), shake / n * 1000.0, worst * 1000.0, mean, uneven])
	check("the view does not shake against the boat", shake / n < 0.004 and worst < 0.03)
	if evenly:
		check("the boat is drawn going evenly", uneven < mean * 0.25)
