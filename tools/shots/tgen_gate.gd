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
