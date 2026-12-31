extends RefCounted
## -- --gate=design (Docs/WorldDesigner.md): the world designer driven the
## player's way, by clicks and drags, then the world it made looked at.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=design [--part=draw|world]
##
## draw   the menu's 3D view; every tool used once on the map; undo and redo;
##        the 3D cutaway and the x-ray; towns joined by trails. Pictures.
## world  a design applied: the world stands on it with the player's digging
##        kept; the trails walked in the built world; a built town moved -- the
##        question asked, its blocks gone; the world opened again from its file.
##
## user://dev/design_*.png; each check printed, "[design-gate] PASS" at the end.

const Checks := preload("res://scripts/terrain/design_checks.gd")

var _w: Node
var _fails := 0


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func check(what: String, ok: bool) -> void:
	print("[design-gate] %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	_w.mobs.auto = false
	await _w._frames(20)
	if not "--part=world" in OS.get_cmdline_user_args():
		await _draw()
	if not "--part=draw" in OS.get_cmdline_user_args():
		await _world()
	print("[design-gate] %s" % ("PASS" if _fails == 0 else "%d FAILED" % _fails))
	_w.get_tree().quit(mini(_fails, 1))


func _open() -> Node:
	_w.toggle_menu()
	await _w._menu_map_drawn()
	await _w._frames(5)
	_w._menu.open_designer()
	await _w._frames(5)
	await _quiet()
	return _w._menu._designer


## Until nothing is being worked out or drawn (at most ~20 s).
func _quiet() -> void:
	for i in 1200:
		await _w.get_tree().process_frame
		var z = _w._menu._designer if _w._menu != null else null
		if z == null or z.settled():
			await _w._frames(3)
			if z == null or z.settled():
				return
	check("the designer settled", false)


func _at(z, stud: Vector2) -> Vector2:
	return z.map.get_global_transform_with_canvas() * z.map.to_px(stud)


func _drag(from: Vector2, to: Vector2) -> void:
	var b := InputEventMouseButton.new()
	b.button_index = MOUSE_BUTTON_LEFT
	b.position = from
	b.global_position = from
	b.pressed = true
	b.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(b)
	await _w._frames(2)
	for i in 8:
		var m := InputEventMouseMotion.new()
		m.position = from.lerp(to, (i + 1) / 8.0)
		m.global_position = m.position
		m.relative = (to - from) / 8.0
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		Input.parse_input_event(m)
		await _w._frames(2)
	b = b.duplicate()
	b.position = to
	b.global_position = to
	b.pressed = false
	b.button_mask = 0
	Input.parse_input_event(b)
	await _w._frames(2)


func _draw() -> void:
	_w.toggle_menu()
	await _w._menu_map_drawn()
	var menu = _w._menu
	menu._map_mode = 2
	menu._refresh_map()
	var t := Time.get_ticks_msec()
	await _w._menu_map_drawn()
	print("[design-gate] the menu's 3D view: %d ms" % (Time.get_ticks_msec() - t))
	await _w._frames(5)
	await _w._shot(UserPaths.DEV + "design_menu_3d.png")
	check("the menu's 3D view has its cells", not menu._view._cells.is_empty())
	menu._map_mode = 0
	menu.open_designer()
	await _w._frames(5)
	await _quiet()
	var z = menu._designer
	menu.s["towns"] = true
	z.map.scale_studs = 4.0
	z.map.centre = Vector2i(0, 0)
	z.changed()
	await _quiet()
	z.set_layout(0)
	await _quiet()
	var T: Dictionary = z.Tool
	var c := Vector2(0, 0)
	# Brushes by hand.
	var h0 := float(z.pv.column(-300, -200).height_m)
	z._set_tool(T.RAISE)
	z.radius = 35.0
	z.height = 20.0
	await _drag(_at(z, c + Vector2(-400, -200)), _at(z, c + Vector2(-200, -200)))
	await _quiet()
	var h1 := float(z.pv.column(-300, -200).height_m)
	check("the brush raised the ground (%.1f -> %.1f m)" % [h0, h1], h1 > h0 + 4.0)
	z.undo()
	await _quiet()
	check("undo took it back", is_equal_approx(float(z.pv.column(-300, -200).height_m), h0))
	z.redo()
	await _quiet()
	check("redo did it again", is_equal_approx(float(z.pv.column(-300, -200).height_m), h1))
	z._set_tool(T.BIOME)
	z.biome = BrickTerrain.biome_names().find("Desert")
	z.radius = 60.0
	await _drag(_at(z, Vector2(350, -350)), _at(z, Vector2(550, -250)))
	z._set_tool(T.MOUNTAIN)
	z.radius = 100.0
	z.height = 90.0
	await _w._click(_at(z, Vector2(500, 350)))
	z._set_tool(T.CAVE_BIOME)
	z.cave_biome = BrickTerrain.cave_biome_names().find("Crystal Caves")
	z.radius = 60.0
	await _drag(_at(z, Vector2(-100, 100)), _at(z, Vector2(100, 100)))
	z._set_tool(T.CAVES)
	z.caves = 3.0
	z.radius = 60.0
	await _drag(_at(z, Vector2(-100, 100)), _at(z, Vector2(100, 100)))
	z._set_tool(T.RIVER)
	for p in [Vector2(450, 250), Vector2(300, 150), Vector2(200, 0), Vector2(100, -150)]:
		await _w._click(_at(z, p))
	await _w._key(KEY_ENTER)
	z._set_tool(T.TUNNEL)
	z.depth = 0.0
	await _w._click(_at(z, Vector2(-60, 0)))
	z.depth = 25.0
	await _w._click(_at(z, Vector2(20, 60)))
	await _w._key(KEY_ENTER)
	z._set_tool(T.TOWN)
	var free := Vector2(-350, 250)
	while not z._town_at(Vector2i(free)).is_empty():
		free += Vector2(20, -30)
	await _w._click(_at(z, free))
	await _quiet()
	print("[design-gate] rivers %d, tunnels %d, features %d, towns %d" % [z.d.rivers.size(), z.d.tunnels.size(), z.d.features.size(), z.d.towns.extra.size()])
	check("river, tunnel, mountain and town are in it", z.d.rivers.size() == 1 and z.d.tunnels.size() == 1
			and z.d.features.size() == 1 and z.d.towns.extra.size() == 1)
	z.map.zoom_by(2.0)
	await _quiet()
	z._set_tool(T.TRAIL)
	z.join_towns()
	await _quiet()
	print("[design-gate] report:\n%s" % z._report.get_parsed_text())
	check("trails join the towns in view (%d)" % z.d.trails.size(), z.d.trails.size() > 0)
	await _w._shot(UserPaths.DEV + "design_map.png")
	z.map.mode = 1
	z.map.refresh()
	await _quiet()
	await _w._shot(UserPaths.DEV + "design_map_biomes.png")
	z.map.mode = 2
	z.map.cut_m = 18.0
	z.map.scale_studs = 2.0
	z.map.refresh()
	await _quiet()
	await _w._shot(UserPaths.DEV + "design_map_caves.png")
	z.map.mode = 0
	z.map.centre = Vector2i(100, 100)
	await _edit_3d(z)
	var cut: Array = MenuFit.audit(z, _w.get_viewport().get_visible_rect())
	check("nothing of the page is cut off (%d)" % cut.size(), cut.is_empty())
	if not cut.is_empty():
		print(MenuFit.describe(cut.slice(0, 6)))
	_w.toggle_menu()
	if _w._menu != null:
		_w.toggle_menu()
	await _w._frames(5)


## Editing in the 3D view (Docs/WorldDesigner.md 6), by the mouse.
func _edit_3d(z) -> void:
	var T: Dictionary = z.Tool
	z._set_tool(T.LOOK)
	z.map.scale_studs = 3.0
	z.set_layout(1)
	await _quiet()
	check("the 3D view starts where the map is (%s, %s)" % [z.view.centre, z.map.centre], z.view.centre == z.map.centre)
	check("and its area is on the map", z.map.view_rect().encloses(z.view.area()))
	await _w._shot(UserPaths.DEV + "design_both.png")
	var tab: Rect2 = z._box_tab()
	var from: Vector2 = z.map.get_global_transform_with_canvas() * tab.get_center()
	await _drag(from, from + Vector2(-60, 40))
	await _quiet()
	var want: Vector2 = Vector2(z.map.centre) + Vector2(-60, 40) * z.map.scale_studs
	check("the box is dragged on the map: %s" % z.view.centre, Vector2(z.view.centre).distance_to(want) < 12.0
			and int(z.view._made.x0) == z.view.area().position.x)
	z.set_layout(2)
	await _quiet()
	await _w._shot(UserPaths.DEV + "design_3d.png")
	# A click before any of the view's boxes was touched (it failed once).
	var mid: Vector2 = z.view.get_global_rect().get_center()
	z._status.text = ""
	await _w._click(mid)
	check("a click in the 3D view says what is there: '%s'" % z._status.text, z._status.text != "")
	# Sliced, then a ball carved on the cut face: all of it is dug.
	(z._side_sliders[0] as HSlider).value = 0.5
	(z._side_sliders[1] as HSlider).value = 0.3
	await _w._frames(3)
	var lo: Vector3 = z.view._lo
	var hi: Vector3 = z.view._hi
	z._set_tool(T.CARVE)
	z.ball = 13.0
	var digs: int = z.d.tunnels.size()
	var spot: Vector2 = mid + Vector2(30, 60)
	var hit: Dictionary = z.view.hit_at(z.view.get_global_transform_with_canvas().affine_inverse() * spot)
	var t := Time.get_ticks_msec()
	await _w._click(spot)
	await _quiet()
	print("[design-gate] carved and shown in %d ms (with the click's own frames): %s" % [Time.get_ticks_msec() - t, z._status.text])
	check("a click with Carve digs a ball where it points", z.d.tunnels.size() == digs + 1
			and Vector3(z.d.tunnels.back().pts[0], z.d.tunnels.back().pts[2], z.d.tunnels.back().pts[1]).distance_to(hit.at) < 0.6)
	var open := 0
	var hidden := 0
	for i in 8:
		var o := Vector3(1 if i & 1 else -1, 1 if i & 2 else -1, 1 if i & 4 else -1) * 5.5
		var q: Vector3 = hit.at + Vector3(o.x / 0.35, o.y, o.z / 0.35)
		var kind: int = z.pv.block(int(q.x), int(q.z), 1, 1, floori(q.y / 0.42), 1, 1, 0, 1)[3]
		open += int(kind == 0 or kind >= 16 or kind == 5)
		var cell: Vector3 = z.view.to_block(q) / Vector3(z.view._made.step * 0.35, 1, z.view._made.step * 0.35)
		hidden += int(cell.x < z.view._lo.x or cell.x >= 128 - z.view._hi.x or cell.z < z.view._lo.z or cell.z >= 128 - z.view._hi.z)
	check("all of the ball is dug, the half the slice hides too (%d of 8 corners, %d of them hidden)" % [open, hidden], open == 8 and hidden > 0)
	check("the slice stayed as it was", z.view._lo == lo and z.view._hi == hi)
	await _drag(spot + Vector2(-90, -40), spot + Vector2(-20, -5))
	await _quiet()
	check("a drag digs a run (%d points)" % (z.d.tunnels.back().pts.size() / 3), z.d.tunnels.size() == digs + 2
			and z.d.tunnels.back().pts.size() >= 6)
	# On the face it began on: not into the hole the first ball left.
	var dug: Array = z.d.tunnels.back().pts
	var flat := [0.0, 0.0]
	for i in range(0, dug.size(), 3):
		flat[0] = maxf(flat[0], absf(dug[i] - dug[0]))
		flat[1] = maxf(flat[1], absf(dug[i + 1] - dug[1]))
	check("and keeps to the face it began on (%.1f, %.1f studs off it)" % [flat[0], flat[1]], minf(flat[0], flat[1]) < 0.2)
	var turned: Vector2 = z.view._turn
	z.view._zoom = 0.6
	z.view._place()
	await _w._frames(2)
	await _w._shot(UserPaths.DEV + "design_3d_carve.png")
	z.view._zoom = 1.2
	z.view._place()
	await _w._frames(2)
	# Moved.
	z._set_tool(T.MOVE)
	var p0: Array = z.d.tunnels[digs].pts.duplicate()
	var p1: Array = z.d.tunnels[digs + 1].pts.duplicate()
	await _drag(spot + Vector2(0, 0), spot + Vector2(70, 10))
	await _quiet()
	check("a carved place is dragged elsewhere (%s)" % z._sel_name(), z.d.tunnels[digs].pts != p0 or z.d.tunnels[digs + 1].pts != p1)
	await _w._key(KEY_DELETE)
	await _quiet()
	check("Delete takes it away", z.d.tunnels.size() == digs + 1)
	z.undo()
	await _quiet()
	check("undo brings it back", z.d.tunnels.size() == digs + 2)
	check("editing never turned the view", z.view._turn == turned)
	# The ground's tools work there too.
	z.view.unslice()
	z._set_tool(T.RAISE)
	z.radius = 20.0
	z.height = 40.0
	await _w._frames(3)
	var top: Dictionary = z.view.hit_at(z.view.size * Vector2(0.4, 0.42))
	if not top.is_empty():
		var h0 := float(z.pv.column(top.stud.x, top.stud.y).height_m)
		await _w._click(z.view.get_global_transform_with_canvas() * (z.view.size * Vector2(0.4, 0.42)))
		await _quiet()
		var h1 := float(z.pv.column(top.stud.x, top.stud.y).height_m)
		check("Raise works in 3D (%.1f -> %.1f m)" % [h0, h1], h1 > h0 + 5.0)
	z._xray_box.button_pressed = true
	await _w._frames(3)
	await _w._shot(UserPaths.DEV + "design_3d_xray.png")
	z._xray_box.button_pressed = false
	# The map's caves tool says what it did.
	z.set_layout(1)
	z._set_tool(T.CAVES)
	z.caves = 4.0
	z.radius = 60.0
	await _quiet()
	check("a cave tool opens the map at its depth", z.map.mode == 2)
	await _w._click(_at(z, Vector2(z.map.centre)))
	await _quiet()
	check("Cave amount says what it did: '%s'" % z._status.text, "% now" in z._status.text)
	await _w._shot(UserPaths.DEV + "design_both_caves.png")
	z._set_tool(T.LOOK)
	check("and the picture goes back after", z.map.mode == 0)


func _made() -> void:
	# A generate runs in one frame's call; then the ground streams in.
	for i in 900:
		await _w.get_tree().process_frame
		if _w._menu == null and i > 30:
			break
	await _w._frames(60)


func _world() -> void:
	var stud := BrickWorld.get_stud_metres()
	var home := Vector2i(roundi(_w.spawn_xz.x / stud), roundi(_w.spawn_xz.y / stud))
	# Something the player made: a pillar near the spawn.
	var mark := home + Vector2i(40, 40)
	var top := BrickTerrain.surface_plate(mark.x, mark.y)
	_w.terrain_edited(BrickTerrain.fill_box(Vector3i(mark.x, top + 1, mark.y), Vector3i(mark.x + 3, top + 12, mark.y + 3), 12, true))
	await _w._frames(10)
	var id0: String = _w.world_id()
	var z = await _open()
	z.map.centre = home
	z.map.scale_studs = 3.0
	var a: Dictionary = z.d.towns
	# Ground a town stands on, 90 m or so from the spawn, clear of the pillar.
	var sea0 := floori(float(_w.settings.gen.sea_m) / 0.14)
	var spot := home + Vector2i(260, 0)
	for i in 64:
		var c := home + Vector2i((Vector2.from_angle(i * 0.5) * (250 + i * 6)).round())
		if MineBuildings.town_extra_plan({"mid": [c.x, c.y], "n": 2, "seed": 5}).plots.size() == \
				Checks.plots_standing(z.pv, MineBuildings.town_extra_plan({"mid": [c.x, c.y], "n": 2, "seed": 5}), sea0):
			spot = c
			break
	var far := spot
	for i in 64:
		var c := spot + Vector2i((Vector2.from_angle(i * 0.7) * 480).round())
		if c.distance_to(home) > 120 and Checks.plots_standing(z.pv, MineBuildings.town_extra_plan({"mid": [c.x, c.y], "n": 1, "seed": 9}), sea0) == 1:
			far = c
			break
	a.extra.append({"id": 11, "mid": [spot.x, spot.y], "n": 2, "seed": 5, "floors": 4})
	a.extra.append({"id": 12, "mid": [far.x, far.y], "n": 1, "seed": 9, "floors": 3})
	_w._menu.s["towns"] = true
	z.changed()
	await _quiet()
	for t: Dictionary in z._towns.filter(func(q: Dictionary) -> bool: return str(q.key).begins_with("x")):
		print("[design-gate] town %s at %s: %d of %d plots stand" % [t.key, t.mid, int(z._stands.get(t.key, -1)), t.plots.size()])
	var tt := {}
	for t: Dictionary in z._towns:
		tt[t.key] = t
	z.route([[{"key": "x12", "at": Vector2i(tt.x12.mid), "r": 30}, {"key": "x11", "at": Vector2i(tt.x11.mid), "r": 46}]])
	await _quiet()
	check("a trail between the two (%s)" % z._report.get_parsed_text().replace("\n", " / "), z.d.trails.size() == 1 and not z._bad(0))
	var tiles0: int = z.pv.tile_count()
	_w._menu.apply()
	await _made()
	check("applied: the same world by its id (%s)" % id0, _w.world_id() == id0 and _w._menu == null)
	check("what the player built is still there", BrickTerrain.solid_at(mark.x + 1, top + 6, mark.y + 1) == 12)
	check("its file is kept", FileAccess.file_exists(_w.save_path().get_basename() + ".world"))
	check("the trail is in the ground", BrickTerrain.trail_at(int(_w.settings.design.trails[0].pts[40]), int(_w.settings.design.trails[0].pts[41])))
	# The town built, as if the player came near.
	var sea := floori(float(_w.settings.gen.sea_m) / 0.14)
	var laid := 0
	for i in 16:
		laid += MineBuildings.tend_towns(_w, int(_w.settings.seed), spot, sea)
		await _w._frames(2)
	print("[design-gate] %d towers laid" % laid)
	check("the designed town is built", laid > 0 and MineBuildings.towns_done.has("x11"))
	# A picture along the trail to it.
	var p: Array = _w.settings.design.trails[0].pts
	@warning_ignore("integer_division")
	var k: int = p.size() / 2 - 26
	var at := Vector3(p[k * 2] * stud, _w._ground_m(int(p[k * 2]), int(p[k * 2 + 1])) + 7.0, p[k * 2 + 1] * stud)
	var to := Vector3(spot.x * stud, at.y - 5.0, spot.y * stud)
	_w.set_on_foot(false)
	_w._time = 0.4
	_w._fly_to(at, (to - at).normalized())
	_w.walker.pitch = -0.2
	await _w._frames(200)
	await _w._shot(UserPaths.DEV + "design_world_trail.png")
	# Walked for real.
	_w.save_edits(true)
	z = await _open()
	z.map.centre = home
	z.changed()
	await _quiet()
	check("nothing waits to be applied", not _w._menu.unapplied())
	z.walk_trails()
	for i in 3000:
		await _w.get_tree().process_frame
		if z._walk_task == -1:
			break
	print("[design-gate] walked: %s" % str(z._walks))
	check("the trail is walked end to end in the built world", z._walks.size() == 1 and bool(z._walks[0].ok))
	check("and to a built house's door", z._walks.size() == 1 and int(z._walks[0].doors_of) == 1 and int(z._walks[0].doors) == 1)
	await _w._shot(UserPaths.DEV + "design_walked.png")
	# The built town moved: the player is asked, then its blocks go.
	var tower: Dictionary = MineBuildings.registry[0]
	var inside := Vector3i(tower.lo.x, tower.lo.y + 9, tower.lo.z)
	check("a tower stands there", BrickTerrain.solid_at(inside.x, inside.y, inside.z) != 0)
	z._pick_town = "x11"
	z._last = spot
	z._move_town(spot + Vector2i(60, 330))
	await _quiet()
	check("its trail went with it", z.d.trails.size() == 1 and str(z.d.trails[0].to).begins_with("x") and str(z.d.trails[0].to) != "x11")
	# and ground raised under the pillar, so the edits question is asked too
	z.d.features.append({"kind": "raise", "x": mark.x, "z": mark.y, "r": 14.0, "soft": 1.0, "amount": 6.0})
	z.changed()
	await _quiet()
	_w._menu.apply()
	for i in 600:
		await _w.get_tree().process_frame
		if _w._menu == null or _w._menu._ask != null:
			break
	check("moving a built town asks first", _w._menu != null and _w._menu._ask != null)
	await _w._frames(5)
	await _w._shot(UserPaths.DEV + "design_ask.png")
	var go: Button = null
	for b: Button in _w._menu._ask.find_children("*", "Button", true, false):
		if b.text.begins_with("Apply, keep"):
			go = b
	check("it offers to keep what was made", go != null)
	if go != null:
		await _w._click(go.get_global_rect().get_center())
	await _made()
	check("the old tower is gone", BrickTerrain.solid_at(inside.x, inside.y, inside.z) == 0)
	check("the player's pillar is still there", BrickTerrain.solid_at(mark.x + 1, top + 6, mark.y + 1) == 12)
	# Opened again from its file, by the plain settings it began as.
	var full: Dictionary = _w.settings.duplicate(true)
	var plain := full.duplicate(true)
	plain.erase("world_id")
	plain.erase("design")
	_w.generate(plain)
	await _w._frames(30)
	check("the plain settings open the designed world", _w.world_id() == id0 and _w.settings.design.trails.size() == 1
			and _w.settings.design.features.size() == 1)
	check("saved and opened, its design is the same", var_to_str(_w.settings.design) == var_to_str(full.design))
	check("listed in My worlds", _w.designed_worlds().size() == 1)
	print("[design-gate] tiles %d" % tiles0)
