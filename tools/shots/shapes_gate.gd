extends RefCounted
## -- --gate=shapes (Docs/WorldDesigner.md 9-13): the designer's big shapes used
## the player's way, then the world they made stood in.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=shapes [--part=tools|sea|land|bridges]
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
## user://dev/shapes_*.png; "[shapes-gate] PASS" at the end.

const Shapes := preload("res://scripts/terrain/design_shapes.gd")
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
	for p: Array in [["tools", _tools], ["sea", _sea], ["land", _land], ["bridges", _bridges]]:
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
				var c: Dictionary = z.pv.column(p.x + (i % 5 - 2) * 40, p.y + (i / 5 - 2) * 25)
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
		await _look((rv[0] + rv[1]) / 2, 1.5)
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
	await _look((mouth + inside) / 2, 1.2)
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
	check("Walk here stands in the cave", feet.distance_to(here) < 9.0 and BrickTerrain.surface_plate(floori(feet.x / 0.35), floori(feet.z / 0.35)) * 0.14 > feet.y + 3.0,
			"%s, asked %s" % [feet, here])
	FpsRig.face(_w.cam, _w.pawn, Vector3(-to.x, 0.05, -to.y))
	await _w._frames(90)
	print("[shapes-gate] feet %s top %.1f gen %.1f deep: %s" % [feet, BrickTerrain.surface_plate(floori(feet.x / 0.35), floori(feet.z / 0.35)) * 0.14,
			BrickTerrain.generated_plate(floori(feet.x / 0.35), floori(feet.z / 0.35)) * 0.14, _w._deep.report()])
	await _shot("sea_inside")
	await _w._frames(500)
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
	for i in 2400:
		await _w.get_tree().physics_frame
		worst = maxi(worst, bs.bumps)
		var gone := Vector2(boat.global_position.x - p0.x, boat.global_position.z - p0.z).length()
		var out := -(Vector2(boat.global_position.x - m.x, boat.global_position.z - m.z).dot(to))
		if not shot and out > -14.0:
			shot = true
			await _shot("sea_leaving")
		if out > 45.0 or (i > 600 and gone < 2.0):
			break
	var out := -(Vector2(boat.global_position.x - m.x, boat.global_position.z - m.z).dot(to))
	check("the boat is sailed out of the cave to the sea", out > 40.0 and bs.aboard() == boat, "%.0f m past the opening, %d touches of the rock" % [out, worst])
	FpsRig.face(_w.cam, _w.pawn, Vector3(to.x, 0.06, to.y))
	bs.thrust_for_test = Vector2(0, 0.001)
	await _w._frames(150)
	await _shot("sea_from_boat")
	# Into the rock beside the opening on purpose.
	var side := Vector3(-to.y, 0, to.x)
	boat.global_transform = Transform3D(Basis(Vector3.UP, atan2(-to.y, to.x)), Vector3(m.x, boat.global_position.y, m.z) + side * 16.0 - Vector3(to.x, 0, to.y) * 14.0)
	boat.vel = Vector3.ZERO
	bs.thrust_for_test = Vector2(0, -1)
	bs.bumps = 0
	for i in 420:
		await _w.get_tree().physics_frame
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
			var p: Vector3 = _w.player_feet_local()
			low = minf(low, p.y)
			if p.x > (bx + 80) * 0.35:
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
