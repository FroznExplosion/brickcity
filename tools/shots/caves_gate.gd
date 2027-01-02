extends RefCounted
## -- --gate=caves (Docs/TerrainGen2.md 35): a world's caves as a walker meets
## them, for an A/B of the generator's cave settings.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=caves --preset=Smooth
##       [--gen-set=spaghetti_size_m=40] [--no-jagged] [--tag=wide]
##
## Every place to stand (2 x 2 studs, 5 courses of air, 5 to 45 m down) on a
## grid of columns within 220 studs of the spawn: the room's width there (the
## narrowest way through the spot, of 8) and its height, in metres; how rough
## its walls are (the open runs of neighbouring rays, how much they differ).
## Then pictures from five of them down the longest run, by a lamp at the eye:
## the ones at 20, 35, 50, 65 and 80 % by width. user://dev/caves_<tag>_<k>.png.

var _w: Node
var _stud := 0.0
var _plate := 0.0


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _open(x: int, c: int, z: int) -> bool:
	return BrickTerrain.solid_at(x, c * 3 + 1, z) == 0


## Studs of air from (x, z) at course c toward angle a.
func _ray(x: int, c: int, z: int, a: float) -> int:
	for d in range(1, 90):
		if not _open(x + roundi(sin(a) * d), c, z + roundi(cos(a) * d)):
			return d - 1
	return 90


func _run() -> void:
	var w := _w
	_stud = BrickWorld.get_stud_metres()
	_plate = BrickWorld.get_plate_metres()
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	var tag := "now"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tag="):
			tag = a.trim_prefix("--tag=")
	w._time = 0.40
	w.set_on_foot(false)
	w.view.process_mode = Node.PROCESS_MODE_DISABLED
	w.view.rig.visible = false
	if w.view.arms != null:
		w.view.arms.visible = false
	for n in w.get_tree().root.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	await w._frames(10)
	var e: Vector3 = w._eye()
	var c0 := Vector2i(floori(e.x / _stud), floori(e.z / _stud))
	var spots: Array = []
	var cells := 0
	var air := 0
	for z in range(c0.y - 220, c0.y + 221, 11):
		for x in range(c0.x - 220, c0.x + 221, 11):
			@warning_ignore("integer_division")
			var top := BrickTerrain.surface_plate(x, z) / 3
			var run := 0
			for c in range(top - 105, top - 11):
				cells += 1
				if _open(x, c, z):
					air += 1
					run += 1
					continue
				if run >= 5 and _open(x + 1, c - run, z) and _open(x, c - run, z + 1) and _open(x + 1, c - run, z + 1):
					var eye := c - run + mini(3, run - 1)
					var rays: Array = []
					for k in 16:
						rays.append(_ray(x, eye, z, TAU * k / 16.0))
					var wide := 999
					var rough := 0.0
					for k in 8:
						wide = mini(wide, int(rays[k]) + int(rays[k + 8]) + 1)
					# The wall's own roughness: a ray and the next course's.
					for k in 16:
						rough += absf(float(_ray(x, eye + 1, z, TAU * k / 16.0) - int(rays[k])))
					var best: int = rays.find(rays.max())
					spots.append({"x": x, "z": z, "floor": c - run, "wide": wide * _stud, "tall": run * 3 * _plate,
							"rough": rough / 16.0 * _stud, "yaw": TAU * best / 16.0, "long": int(rays[best]) * _stud})
				run = 0
	if spots.is_empty():
		print("[caves] %s: none found" % tag)
		w.get_tree().quit()
		return
	spots.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return p.wide < q.wide)
	var at := func(key: String, f: float) -> float:
		var v := spots.map(func(s: Dictionary) -> float: return s[key])
		v.sort()
		return v[int(f * (v.size() - 1))]
	print("[caves] %s: air %.1f %% of the rock, %d places to stand; wide (m) 20%% %.1f, middle %.1f, 80%% %.1f; tall %.1f, %.1f, %.1f; under 2 m wide %.0f %%; rough %.2f m" % [
			tag, 100.0 * air / cells, spots.size(), at.call("wide", 0.2), at.call("wide", 0.5), at.call("wide", 0.8),
			at.call("tall", 0.2), at.call("tall", 0.5), at.call("tall", 0.8),
			100.0 * spots.filter(func(s: Dictionary) -> bool: return s.wide < 2.0).size() / spots.size(), at.call("rough", 0.5)])
	# The world's own camera (what caves are drawn goes by where it is).
	var lamp := OmniLight3D.new()
	lamp.omni_range = 22.0
	lamp.light_energy = 1.0
	lamp.omni_attenuation = 1.2
	w.add_child(lamp)
	# `--cost`: the frame's time at those places instead, at the player's own
	# video settings (in memory), nothing else running.
	var cost = null
	if "--cost" in OS.get_cmdline_user_args():
		cost = preload("res://tools/shots/ramps_gate.gd").new()
		cost._w = w
		cost._flat_out()
		cost._tiles(c0, tag)
	var i := 0
	for f: float in [0.2, 0.35, 0.5, 0.65, 0.8]:
		var s: Dictionary
		var p := Vector3.ZERO
		for more in 8:   # the next one where this one is flooded
			s = spots[mini(int(f * (spots.size() - 1)) + more, spots.size() - 1)]
			p = Vector3((int(s.x) + 1.0) * _stud, int(s.floor) * 3 * _plate + 1.55, (int(s.z) + 1.0) * _stud)
			var dir := Vector3(sin(float(s.yaw)), -0.06, cos(float(s.yaw)))
			w._streamer.settle(Vector2(p.x, p.z))
			w._fly_to(p - Vector3(0, 1.6, 0), Vector3(dir.x, 0, dir.z).normalized())
			w.walker.pitch = -0.06
			lamp.position = p + Vector3(0.3, 0.3, 0.0)
			# Until the caves round it are all built: 30 quiet frames, 6 s at most.
			var quiet := 0
			for k in 360:
				await w._frames(1)
				quiet = quiet + 1 if w._deep._tasks.is_empty() and TerrainTile.details_waiting() == 0 else 0
				if k > 60 and quiet >= 30:
					break
			if int(w.water.get("_under_mode")) == 0 and float(w.water.surface_at(p)) <= p.y:
				break
		if cost != null:
			await w._frames(30)
			var m: Dictionary = await cost._time_frames(1.5, func(_t: float) -> void: pass)
			print("[caves-cost] %s %d%% by width: gpu %.2f ms, frame p10 %.2f p50 %.2f p99 %.2f worst %.1f, draw %.2f, draws %.2fk, tris %.2fM" % [
					tag, int(f * 100), m.gpu50, m.p10, m.p50, m.p99, m.worst, m.draw, m.draws_k, m.tris_M])
			continue
		await w._shot(UserPaths.DEV + "caves_%s_%d.png" % [tag, i])
		print("[caves] %s picture %d: %.1f m wide, %.1f tall, sees %.0f m" % [tag, i, s.wide, s.tall, s.long])
		i += 1
	print("[caves] done")
	w.get_tree().quit()
