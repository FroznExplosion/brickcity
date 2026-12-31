extends RefCounted
## -- --gate=tgen (Docs/TerrainGen2.md): pictures of the generated land.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=tgen [--seed=N] [--preset=name]
##
## From the spawn: a view from 60 m up and one from 220 m up (the far tier,
## the continent's shape); then six places on a ring 700 m out, each from
## 45 m over its ground looking across it; then the highest ground within
## 1.5 km, from beside it. user://dev/tgen_<name>.png; each one's biome and
## height printed. Caves: --gate=cave.
##
## `-- --gate=tgen --caves`: the underground biomes (TerrainGen2.md 3)
## instead. A scan out from the spawn finds, for each cave biome, a cave room
## in it (air over a floor, 8 bricks tall or more, under a roof); the camera flies there
## and takes two pictures down the room's longest runs, lit by a lamp at the
## eye: user://dev/tgen_cave_<biome>_<k>.png, each spot printed.
##
## `-- --gate=tgen --sky`: floating islands (TerrainGen2.md 4). A scan out
## from the spawn finds the three nearest islands; each is pictured from
## beside it, from under it, from over it and from ~95 m off (the islands'
## own ring, TerrainGen2.md 18): user://dev/tgen_sky_<k>_<view>.png.
##
## `-- --gate=tgen --rivers`: rivers (TerrainGen2.md 5). A scan out from the
## spawn finds a river channel and a waterfall (two channel columns side by
## side whose water differs by 3 courses or more); each is pictured from
## its bank, after the water has run a while: user://dev/tgen_river_*.png.

var _w: Node


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _run() -> void:
	var w := _w
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	var stud := BrickWorld.get_stud_metres()
	var names: PackedStringArray = BrickTerrain.biome_names()
	w._time = 0.40
	w.set_on_foot(false)
	# No HUD, gun or hints in the pictures (as --gate=gen hides them).
	w.view.process_mode = Node.PROCESS_MODE_DISABLED
	w.view.rig.visible = false
	if w.view.arms != null:
		w.view.arms.visible = false
	for n in w.get_tree().root.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	await w._frames(30)
	var e: Vector3 = w._eye()
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	if "--caves" in OS.get_cmdline_user_args():
		await _caves(c0)
		print("[tgen] done")
		w.get_tree().quit()
		return
	if "--rivers" in OS.get_cmdline_user_args():
		await _rivers(c0)
		print("[tgen] done")
		w.get_tree().quit()
		return
	if "--sky" in OS.get_cmdline_user_args():
		await _sky(c0)
		print("[tgen] done")
		w.get_tree().quit()
		return
	# The spawn, from 60 m and 220 m up.
	await _view(e + Vector3(0, 60, 0), Vector3(1, -0.45, 0.35), "spawn_60m", 200)
	await _view(e + Vector3(0, 220, 0), Vector3(1, -0.5, 0.35), "spawn_220m", 260)
	# A ring 700 m out (2000 studs): six places.
	for k in 6:
		var a := TAU * k / 6.0 + 0.3
		var c := c0 + Vector2i(int(cos(a) * 2000), int(sin(a) * 2000))
		var g: float = w._ground_m(c.x, c.y)
		var at := Vector3((c.x + 0.5) * stud, maxf(g, 20.0) + 45.0, (c.y + 0.5) * stud)
		var look := Vector3(-cos(a), -0.4, -sin(a)).normalized()
		print("[tgen] ring %d at %s: %s, ground %.0f m" % [k, c, names[BrickTerrain.biome_at(c.x, c.y)], g - 20.0])
		await _view(at, look, "ring_%d" % k, 200)
	# The highest ground within 1.5 km (4300 studs), every 40 studs.
	var best := c0
	var best_h := -(1 << 30)
	for dz in range(-4300, 4300, 40):
		for dx in range(-4300, 4300, 40):
			var h := BrickTerrain.surface_plate(c0.x + dx, c0.y + dz)
			if h > best_h:
				best_h = h
				best = c0 + Vector2i(dx, dz)
	var top := Vector3((best.x + 0.5) * stud, w._ground_m(best.x, best.y), (best.y + 0.5) * stud)
	print("[tgen] highest at %s: %s, %.0f m over the sea line" % [best, names[BrickTerrain.biome_at(best.x, best.y)], top.y - 20.0])
	var from := top + Vector3(-90, -10, -90)
	await _view(from, (top - from).normalized(), "highest", 220)
	print("[tgen] done")
	w.get_tree().quit()


func _view(at: Vector3, facing: Vector3, name: String, frames: int) -> void:
	var w := _w
	w._fly_to(at, facing.normalized())
	w.walker.pitch = asin(clampf(facing.normalized().y, -1.0, 1.0))
	await w._frames(frames)
	await w._shot(UserPaths.DEV + "tgen_%s.png" % name)


## A cave room in each underground biome, from the spawn outward (a spiral
## of columns 20 studs apart, out to 2000 studs), pictured.
func _caves(c0: Vector2i) -> void:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var names: PackedStringArray = BrickTerrain.cave_biome_names()
	var found := {}
	var t0 := Time.get_ticks_msec()
	var count := {}
	var asked := 0
	for r in range(0, 2000, 20):
		var n := maxi(1, int(TAU * r / 20.0))
		for k in n:
			var a := TAU * k / n
			var x := c0.x + int(r * cos(a))
			var z := c0.y + int(r * sin(a))
			@warning_ignore("integer_division")
			var top := BrickTerrain.surface_plate(x, z) / 3
			for d in range(6, 300, 3):
				var yb := top - d
				var b := BrickTerrain.cave_biome_at(x, yb, z)
				asked += 1
				count[b] = int(count.get(b, 0)) + 1
				if b < 0 or found.has(b) or BrickTerrain.solid_at(x, yb * 3 + 1, z) != 0:
					continue
				# Down to the floor: a room 8 bricks tall or more.
				var fl := yb
				while fl > yb - 40 and BrickTerrain.solid_at(x, fl * 3 - 2, z) == 0:
					fl -= 1
				var up := yb
				while up < yb + 40 and BrickTerrain.solid_at(x, up * 3 + 4, z) == 0:
					up += 1
				if up - fl < 8 or fl <= yb - 40 or not _roofed(x, z, yb):
					continue
				found[b] = Vector3((x + 0.5) * stud, fl * 3 * plate, (z + 0.5) * stud)
				print("[tgen] %s at %d, %d, course %d (%d m under the surface), room %d bricks tall" % [
						names[b], x, z, fl, int((top - fl) * 3 * plate), up - fl + 1])
			if found.size() >= names.size():
				break
		if found.size() >= names.size():
			break
	var share := ""
	for b in count:
		share += " %s %.0f%%" % ["plain" if b < 0 else names[b], 100.0 * count[b] / maxf(asked, 1)]
	print("[tgen] cave scan %d ms; underground by biome (6-300 bricks under):%s" % [Time.get_ticks_msec() - t0, share])
	for b in names.size():
		if not found.has(b):
			print("[tgen] %s: no room found within 2000 studs" % names[b])
	for b in found:
		await _cave_shots(found[b], str(names[b]).to_lower().replace(" ", "_"))


## A room under a roof: rock over (x, yb, z) and over four spots 8 studs
## round it, each well under the surface there -- not a crevice or a
## cavern open to the sky (the first pictures of Lush and Ice were).
func _roofed(x: int, z: int, yb: int) -> bool:
	for o in [Vector2i(0, 0), Vector2i(8, 0), Vector2i(-8, 0), Vector2i(0, 8), Vector2i(0, -8)]:
		@warning_ignore("integer_division")
		var top := BrickTerrain.surface_plate(x + o.x, z + o.y) / 3
		var y := yb
		while y < top - 4 and BrickTerrain.solid_at(x + o.x, y * 3 + 1, z + o.y) == 0:
			y += 1
		if y >= top - 4:
			return false
	return true


func _cave_shots(floor_at: Vector3, name: String) -> void:
	var w := _w
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var eye := floor_at + Vector3(0, 1.4, 0)
	w._fly_to(eye, Vector3(1, 0, 0))
	await w._frames(240)
	# The longest open runs at eye height, 16 ways.
	var cx := floori(eye.x / stud)
	var cz := floori(eye.z / stud)
	var ep := floori(eye.y / plate)
	var runs := []
	for k in 16:
		var a := TAU * k / 16.0
		var d := 0
		while d < 80 and BrickTerrain.solid_at(cx + roundi(sin(a) * (d + 1)), ep, cz + roundi(cos(a) * (d + 1))) == 0:
			d += 1
		runs.append([d, a])
	runs.sort_custom(func(p: Array, q: Array) -> bool: return p[0] > q[0])
	var cam := Camera3D.new()
	w.add_child(cam)
	var cam0: Camera3D = w.get_viewport().get_camera_3d()
	if cam0 != null:
		cam.attributes = cam0.attributes
	cam.near = 0.02
	cam.fov = 80.0
	var lamp := OmniLight3D.new()
	lamp.omni_range = 22.0
	lamp.light_energy = 1.0
	lamp.omni_attenuation = 1.2
	cam.add_child(lamp)
	cam.current = true
	var at: Vector3 = w.to_global(eye)
	# The longest run, and the longest one at least 90 degrees off it.
	var ways := [runs[0][1]]
	for r in runs:
		if absf(angle_difference(float(r[1]), float(ways[0]))) >= PI / 2.0:
			ways.append(r[1])
			break
	for k in ways.size():
		var yaw: float = ways[k]
		cam.global_transform = Transform3D(Basis(), at).looking_at(at + Vector3(sin(yaw), -0.15, cos(yaw)))
		await w._frames(30)
		await w._shot(UserPaths.DEV + "tgen_cave_%s_%d.png" % [name, k])
	cam.current = false
	if cam0 != null:
		cam0.current = true
	cam.queue_free()


## The three nearest floating islands, each from beside, under and over.
func _sky(c0: Vector2i) -> void:
	var w := _w
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var names: PackedStringArray = BrickTerrain.biome_names()
	var found: Array = []
	for r in range(0, 9000, 30):
		var n := maxi(1, int(TAU * r / 30.0))
		for k in n:
			var a := TAU * k / n
			var c := c0 + Vector2i(int(r * cos(a)), int(r * sin(a)))
			if BrickTerrain.sky_island_at(c.x, c.y).x == 0:
				continue
			# Its middle: halfway between its rims along x and z.
			var lo := c
			var hi := c
			while hi.x - c.x < 2000 and BrickTerrain.sky_island_at(hi.x + 4, c.y).x > 0:
				hi.x += 4
			while c.x - lo.x < 2000 and BrickTerrain.sky_island_at(lo.x - 4, c.y).x > 0:
				lo.x -= 4
			@warning_ignore("integer_division")
			var mx := (lo.x + hi.x) / 2
			lo.y = c.y
			hi.y = c.y
			while hi.y - c.y < 2000 and BrickTerrain.sky_island_at(mx, hi.y + 4).x > 0:
				hi.y += 4
			while c.y - lo.y < 2000 and BrickTerrain.sky_island_at(mx, lo.y - 4).x > 0:
				lo.y -= 4
			@warning_ignore("integer_division")
			var mid := Vector2i(mx, (lo.y + hi.y) / 2)
			var dup := false
			for f in found:
				if (f.mid as Vector2i).distance_to(mid) < 120:
					dup = true
			if dup:
				continue
			var s := BrickTerrain.sky_island_at(mid.x, mid.y)
			if s.x == 0:
				s = BrickTerrain.sky_island_at(c.x, c.y)
			var rad := maxf(hi.x - lo.x, hi.y - lo.y) * 0.5 * stud
			found.append({"mid": mid, "top": s.z, "bottom": s.y, "r": rad})
			print("[tgen] island %d at %s over %s: courses %d..%d, about %.0f m across, ground %.0f m under it" % [
					found.size() - 1, mid, names[BrickTerrain.biome_at(mid.x, mid.y)], s.y, s.z, rad * 2.0,
					(s.y * 3 - BrickTerrain.surface_plate(mid.x + int(rad / stud) + 40, mid.y)) * plate])
			if found.size() >= 3:
				break
		if found.size() >= 3:
			break
	if found.is_empty():
		print("[tgen] no floating island within 9000 studs")
		return
	for i in found.size():
		var f: Dictionary = found[i]
		var m := Vector3((f.mid.x + 0.5) * stud, 0.0, (f.mid.y + 0.5) * stud)
		var top_m := (int(f.top) * 3 + 3) * plate
		var bot_m := int(f.bottom) * 3 * plate
		var r := maxf(float(f.r), 8.0)
		var side := m + Vector3(r * 2.2 + 10.0, (top_m + bot_m) * 0.5 + 6.0, r * 1.2)
		await _view(side, Vector3(m.x, (top_m + bot_m) * 0.5, m.z) - side, "sky_%d_side" % i, 220)
		var under := m + Vector3(r * 1.1 + 6.0, bot_m - 16.0, r * 0.4)
		# Over the ground there (an island over a valley is only a few metres
		# up: the camera was in the ground).
		var ug := BrickTerrain.ground_surface_plate(floori(under.x / stud), floori(under.z / stud))
		under.y = maxf(under.y, (ug + 1) * plate + 2.0)
		await _view(under, Vector3(m.x, bot_m, m.z) - under, "sky_%d_under" % i, 160)
		var over := m + Vector3(-r * 1.2, top_m + 25.0, -r * 1.2)
		await _view(over, Vector3(m.x, top_m, m.z) - over, "sky_%d_over" % i, 160)
		# From ~95 m off, past the ground's detailed tiles (3 tiles, 34 m;
		# kept to 5): islands as their own piece (TerrainGen2.md 18) are
		# streamed further out and still there.
		var far := m + Vector3(-(r + 95.0) * 0.8, (top_m + bot_m) * 0.5 + 12.0, (r + 95.0) * 0.6)
		await _view(far, Vector3(m.x, (top_m + bot_m) * 0.5, m.z) - far, "sky_%d_far" % i, 260)
		if w.get("_islands") != null:
			print("[tgen] island %d from %.0f m: %s" % [i, Vector2(far.x - m.x, far.z - m.z).length(), w._islands.report()])


## A hillside rill (TerrainGen2.md 17): the nearest 2-course rill on grass or
## dirt, away from rivers and streams, on ground falling 3 courses or more
## over 20 studs, from beside and above:
## user://dev/tgen_river_rill_side.png, _above.png. Its cut is whole bricks.
func _rill(c0: Vector2i) -> void:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var none := -2147483648
	var at := Vector2i(1 << 30, 0)
	var t0 := Time.get_ticks_msec()
	var river_b: int = Array(BrickTerrain.biome_names()).find("River")
	for r in range(0, 6000, 6):
		var n := maxi(1, int(TAU * r / 6.0))
		for k in n:
			var c := c0 + Vector2i(int(r * cos(TAU * k / n)), int(r * sin(TAU * k / n)))
			if BrickTerrain.rill_at(c.x, c.y) < 2 or not _soft_ground(c) or _near_channel(c, river_b):
				continue
			var hs := [BrickTerrain.surface_plate(c.x - 10, c.y), BrickTerrain.surface_plate(c.x + 10, c.y),
					BrickTerrain.surface_plate(c.x, c.y - 10), BrickTerrain.surface_plate(c.x, c.y + 10)]
			if int(hs.max()) - int(hs.min()) >= 9:
				at = c
				break
		if at.x != 1 << 30:
			break
	print("[tgen] rill scan %d ms" % (Time.get_ticks_msec() - t0))
	if at.x == 1 << 30:
		print("[tgen] no hillside rill within 6000 studs")
		return
	var top := BrickTerrain.surface_plate(at.x, at.y)
	var lv := BrickTerrain.river_at(at.x, at.y)
	print("[tgen] rill at %s, top plate %d, water %s" % [at, top, "none" if lv == none else str(lv)])
	var g := Vector3((at.x + 0.5) * stud, (top + 1) * plate, (at.y + 0.5) * stud)
	# Downhill: the lower side of the four, so the camera looks up the rill.
	var down := Vector2i(1, 0)
	var lowest := 1 << 30
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var h := BrickTerrain.surface_plate(at.x + d.x * 10, at.y + d.y * 10)
		if h < lowest:
			lowest = h
			down = d
	# From down the slope, a little aside and well over the ground.
	var side := Vector3(down.y, 0, -down.x)
	var from := g + Vector3(down.x, 0, down.y) * 9.0 + side * 4.0 + Vector3(0, 7.0, 0)
	await _view(from, g - from, "river_rill_side", 300)
	await _view(g + Vector3(-3, 12, -3), Vector3(0.25, -1.0, 0.25), "river_rill_above", 240)


## Grass or dirt 6 studs round (not a stony slope, where a cut barely shows).
func _soft_ground(c: Vector2i) -> bool:
	for d in [Vector2i(6, 0), Vector2i(-6, 0), Vector2i(0, 6), Vector2i(0, -6)]:
		var q: Vector2i = c + d
		var m := BrickTerrain.solid_at(q.x, BrickTerrain.surface_plate(q.x, q.y), q.y)
		if m == 4 or m == 5 or m == 7 or m == 8 or m == 0:   # stone, dark stone, snow, gravel, air
			return false
	return true


## A river's or stream's channel or bank (their biome) within 30 studs.
func _near_channel(c: Vector2i, river_b: int) -> bool:
	for r in [0, 15, 30]:
		for k in 8:
			var a := TAU * k / 8.0
			if BrickTerrain.biome_at(c.x + int(r * cos(a)), c.y + int(r * sin(a))) == river_b:
				return true
	return false


## A river channel and a waterfall near the spawn, each from its bank.
func _rivers(c0: Vector2i) -> void:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var none := -2147483648
	var chan := Vector2i(1 << 30, 0)
	var fall := Vector2i(1 << 30, 0)
	var fall_d := Vector2i.ZERO
	var t0 := Time.get_ticks_msec()
	for r in range(0, 9000, 12):
		var n := maxi(1, int(TAU * r / 12.0))
		for k in n:
			var a := TAU * k / n
			var c := c0 + Vector2i(int(r * cos(a)), int(r * sin(a)))
			var lv := BrickFluid.lake_top(c.x, c.y)
			if lv == none:
				continue
			if chan.x == 1 << 30 and lv > BrickFluid.get_sea_course() + 4:
				chan = c
			if fall.x == 1 << 30:
				for d in [Vector2i(6, 0), Vector2i(-6, 0), Vector2i(0, 6), Vector2i(0, -6)]:
					var l2 := BrickFluid.lake_top(c.x + d.x, c.y + d.y)
					if l2 != none and lv - l2 >= 3:
						fall = c
						fall_d = d
						break
		if chan.x != 1 << 30 and fall.x != 1 << 30:
			break
	# A network lake (5b): water at one level 16 studs every way.
	var lake := Vector2i(1 << 30, 0)
	for r in range(0, 12000, 24):
		var n := maxi(1, int(TAU * r / 24.0))
		for k in n:
			var a := TAU * k / n
			var c := c0 + Vector2i(int(r * cos(a)), int(r * sin(a)))
			var lv := BrickFluid.lake_top(c.x, c.y)
			if lv == none or BrickFluid.lake_top(c.x + 16, c.y) != lv or BrickFluid.lake_top(c.x - 16, c.y) != lv \
					or BrickFluid.lake_top(c.x, c.y + 16) != lv or BrickFluid.lake_top(c.x, c.y - 16) != lv \
					or BrickTerrain.river_at(c.x, c.y) != lv:
				continue
			lake = c
			break
		if lake.x != 1 << 30:
			break
	print("[tgen] river scan %d ms" % (Time.get_ticks_msec() - t0))
	if chan.x == 1 << 30:
		print("[tgen] no river within 9000 studs")
		return
	var lv0 := BrickFluid.lake_top(chan.x, chan.y)
	print("[tgen] river at %s, water course %d (%.0f m over the sea)" % [chan, lv0, (lv0 - BrickFluid.get_sea_course()) * 3 * plate])
	var water := Vector3((chan.x + 0.5) * stud, (lv0 + 1) * 3 * plate, (chan.y + 0.5) * stud)
	var from := water + Vector3(14, 9, 10)
	await _view(from, water - from, "river_bank", 360)
	await _view(water + Vector3(0, 60, 0) + Vector3(-25, 0, -25), Vector3(0.4, -1.0, 0.4), "river_above", 240)
	# A stream (6): narrow water well over the sea, nothing 8 studs aside.
	var brook := Vector2i(1 << 30, 0)
	var sea_c := BrickFluid.get_sea_course()
	for r in range(0, 9000, 10):
		var n := maxi(1, int(TAU * r / 10.0))
		for k in n:
			var c := c0 + Vector2i(int(r * cos(TAU * k / n)), int(r * sin(TAU * k / n)))
			var lv := BrickTerrain.river_at(c.x, c.y)
			if lv == none or lv < sea_c + 20:
				continue
			if BrickTerrain.river_at(c.x + 8, c.y) == none and BrickTerrain.river_at(c.x - 8, c.y) == none \
					and BrickTerrain.river_at(c.x, c.y + 8) == none and BrickTerrain.river_at(c.x, c.y - 8) == none:
				brook = c
				break
		if brook.x != 1 << 30:
			break
	if brook.x != 1 << 30:
		var bl := BrickTerrain.river_at(brook.x, brook.y)
		print("[tgen] stream at %s, water course %d (%.0f m over the sea)" % [brook, bl, (bl - sea_c) * 3 * plate])
		var bw := Vector3((brook.x + 0.5) * stud, (bl + 1) * 3 * plate, (brook.y + 0.5) * stud)
		await _view(bw + Vector3(9, 7, 7), Vector3(-9, -7, -7), "river_stream", 300)
	else:
		print("[tgen] no stream within 9000 studs")
	await _rill(c0)
	# The far tier from high up: rivers as lines of water-coloured cells.
	await _view(water + Vector3(-60, 150, -60), Vector3(1, -0.55, 1), "river_far", 300)
	# A marsh (TerrainGen2.md 15, 19): ground flooded beside a channel, its
	# edge a wobbling line, not the segment's straight reach. From above.
	var marsh := Vector2i(1 << 30, 0)
	for r in range(0, 6000, 12):
		var n := maxi(1, int(TAU * r / 12.0))
		for k in n:
			var c := c0 + Vector2i(int(r * cos(TAU * k / n)), int(r * sin(TAU * k / n)))
			if BrickTerrain.river_kind(c.x, c.y) == 3:
				marsh = c
				break
		if marsh.x != 1 << 30:
			break
	# -- --marsh-at=x,z: that column instead (a before/after of one place).
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--marsh-at="):
			var v := arg.get_slice("=", 1).split(",")
			marsh = Vector2i(int(v[0]), int(v[1]))
	if marsh.x != 1 << 30:
		var ml := BrickTerrain.river_at(marsh.x, marsh.y)
		var mw := Vector3((marsh.x + 0.5) * stud, (ml + 1) * 3 * plate, (marsh.y + 0.5) * stud)
		print("[tgen] marsh at %s, water course %d" % [marsh, ml])
		await _view(mw + Vector3(-14, 34, -14), Vector3(0.4, -1, 0.4), "river_marsh", 300)
	else:
		print("[tgen] no marsh within 6000 studs")
	# The far tier from low down (TerrainGen2.md 19): a river 200-400 m off,
	# past the detailed tiles, from 40 m over the first one -- its cells at
	# the water, not blue shelves at the banks' height.
	var eye := Vector2i(floori(water.x / stud), floori(water.z / stud))
	var far_c := Vector2i(1 << 30, 0)
	for r in range(600, 1150, 25):
		var n := maxi(1, int(TAU * r / 25.0))
		for k in n:
			var c := eye + Vector2i(int(r * cos(TAU * k / n)), int(r * sin(TAU * k / n)))
			if BrickTerrain.river_at(c.x, c.y) != none:
				far_c = c
				break
		if far_c.x != 1 << 30:
			break
	if far_c.x != 1 << 30:
		var fl := BrickTerrain.river_at(far_c.x, far_c.y)
		var fw := Vector3((far_c.x + 0.5) * stud, (fl + 1) * 3 * plate, (far_c.y + 0.5) * stud)
		var at := water + Vector3(0, 40, 0)
		print("[tgen] far river at %s, %.0f m off" % [far_c, Vector2(far_c - eye).length() * stud])
		await _view(at, fw - at, "river_far_low", 300)
	if lake.x != 1 << 30:
		var ll := BrickFluid.lake_top(lake.x, lake.y)
		print("[tgen] network lake at %s, water course %d" % [lake, ll])
		var lw := Vector3((lake.x + 0.5) * stud, (ll + 1) * 3 * plate, (lake.y + 0.5) * stud)
		await _view(lw + Vector3(30, 14, 22), Vector3(-30, -14, -22), "river_lake", 360)
	else:
		print("[tgen] no network lake within 12000 studs")
	if fall.x == 1 << 30:
		print("[tgen] no waterfall within 9000 studs")
		return
	var lv1 := BrickFluid.lake_top(fall.x, fall.y)
	var lv2 := BrickFluid.lake_top(fall.x + fall_d.x, fall.y + fall_d.y)
	print("[tgen] waterfall at %s: water %d over %d (%.1f m)" % [fall, lv1, lv2, (lv1 - lv2) * 3 * plate])
	var top := Vector3((fall.x + 0.5) * stud, (lv1 + 1) * 3 * plate, (fall.y + 0.5) * stud)
	var side := Vector3(fall_d.y, 0, -fall_d.x).normalized()
	var look_from := top + Vector3(fall_d.x, 0, fall_d.y).normalized() * 14.0 + side * 10.0 + Vector3(0, 2, 0)
	await _view(look_from, top - look_from, "river_fall", 420)
