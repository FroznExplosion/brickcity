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
	var w := _w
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
