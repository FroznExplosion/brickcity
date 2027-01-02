extends RefCounted
## -- --gate=light (Docs/Lighting.md 14): the mine world's daylight, one thing
## changed at a time, from the same spots.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=light --preset=Smooth
##       [--hours=0.40,0.72] [--only=now,sun,...] [--views=foot,wide]
##
## user://dev/light_<view>_<hour>_<variant>.png. Hours: 0.25 sunrise, 0.30 a new
## world's start, 0.5 noon, 0.75 sunset.

const Ramps := preload("res://tools/shots/ramps_gate.gd")
## [name, day_look ({}: the rig's own day), ground casts shadows, gi]
var variants := [
	["old", {}, false, 1],
	["sun", {"sun": 1.7, "fill": 0.66}, false, 1],
	["noshadow", "game", false, 1],
	["new", "game", true, 1],
	["sdfgi", "game", true, 2],
]
var _w: Node


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _arg(k: String, d: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % k):
			return a.get_slice("=", 1)
	return d


func _run() -> void:
	var w := _w
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	var vp := w.get_viewport()
	vp.scaling_3d_scale = 1.0
	vp.msaa_3d = Viewport.MSAA_4X
	w.set_on_foot(false)
	w.view.process_mode = Node.PROCESS_MODE_DISABLED
	w.view.rig.visible = false
	if w.view.arms != null:
		w.view.arms.visible = false
	for n in w.get_tree().root.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	await w._frames(20)
	var go := Ramps.new()
	go._w = w
	var env: Environment = w._rig.env
	var sun: DirectionalLight3D = w._rig.sun
	var up := Vector2i(0, 1)
	var foot := Vector2i.ZERO
	var side := Vector2i(1, 0)
	var spots := {"foot": [foot - up * 8 + side * 3, 1.6, foot + up * 12],
			"wide": [foot - up * 50 + side * 20, 20.0, foot + up * 32],
			"along": [foot + up * 12 - side * 14, 2.2, foot + up * 12 + side * 6],
			"back": [foot + up * 40, 3.0, foot - up * 20 - side * 20]}
	var only := _arg("only", "")
	if "--cost" in OS.get_cmdline_user_args():
		await _cost(go, spots)
		w.get_tree().quit()
		return
	for v: String in _arg("views", "foot,wide").split(","):
		var s: Array = spots[v]
		var first := true
		for h: String in _arg("hours", "0.40").split(","):
			w._time = float(h)
			if first:
				await go._go(s[0], s[1], s[2], 260 if v == "wide" else 120)
				first = false
			for k: Array in variants:
				if only != "" and not k[0] in only.split(","):
					continue
				_put(k)
				await w._frames(60 if k[3] == 2 else 16)
				if "--trace" in OS.get_cmdline_user_args():
					_trace(s[0])
				await w._shot(UserPaths.DEV + "light_%s_%s_%s.png" % [v, h, k[0]])
				print("[light] %s %s %s: sun %.2f ambient %.2f x %s exposure %.2f" % [v, h, k[0], sun.light_energy,
						env.ambient_light_energy, env.ambient_light_color, w._rig.exposure])
	print("[light] done")
	w.get_tree().quit()


func _put(k: Array) -> void:
	_w.day_look = k[1] if k[1] is Dictionary else _w.DAY_LOOK
	_w._rig._sky_key = []
	WorldView.values["sun_shadows"] = 0 if k[2] else 1
	_w._apply_shadow_reach()
	LightRig.set_gi(k[3])


## `--cost`: no pictures; the frame's and the GPU's time in each view, the
## variants in turn there and back (so other load falls on all alike), at the
## player's own video settings (in memory). p10: a window's undisturbed frames.
## "old" has the cheaper one-cascade shadow; "was" is the old light as it ran.
func _cost(go, spots: Dictionary) -> void:
	go._flat_out()
	var gi := LightRig.gi_level
	var all := [["was", {}, 0], ["no_ground", "game", 0], ["new", "game", 1]]
	for v: String in _arg("views", "foot,wide").split(","):
		var s: Array = spots[v]
		for h: String in _arg("hours", "0.31,0.50").split(","):
			_w._time = float(h)
			await go._go(s[0], s[1], s[2], 200)
			await go._seconds(1.0)
			var got := {}
			for k: Array in all + [all[2], all[1], all[0]] + all + [all[2], all[1], all[0]]:
				_put([k[0], k[1], true, gi])
				if k[2] == 0:   # the same two cascades, no ground in them
					_w._streamer.shadow_radius = -1
					_w._streamer.refresh_shadows()
					_w._rig.sun.light_angular_distance = _w._rig.sun_angle
				await _w._frames(12)
				var m: Dictionary = await go._time_frames(0.7, func(_t: float) -> void: pass)
				got.get_or_add(k[0], []).append(m)
			for k: Array in all:
				var line := ""
				for key in ["gpu10", "p10", "draw", "sh_draws_k", "sh_tris_M"]:
					line += " | %s" % key
					for m: Dictionary in got[k[0]]:
						line += " %.2f" % m[key]
				print("[light-cost] %s %s %-9s%s" % [v, h, k[0], line])


## Is the sun truly hidden there? Cells marched toward it (a check on the
## shadow map): metres to the first solid one, from 0.3, 1 and 5 m up.
func _trace(c: Vector2i) -> void:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var d: Vector3 = _w._rig.sun.global_basis.z
	var out := []
	for off: Vector2i in [Vector2i(0, -10), Vector2i(8, -20), Vector2i(-10, -25)]:
		var g := c + off
		for up: float in [0.3, 1.0, 5.0]:
			var p := Vector3((g.x + 0.5) * stud, _w._ground_m(g.x, g.y) + up, (g.y + 0.5) * stud)
			var hit := -1.0
			var t := 0.3
			while t < 400.0:
				var q := p + d * t
				if BrickTerrain.solid_at(floori(q.x / stud), floori(q.y / plate), floori(q.z / stud)) != 0:
					hit = t
					break
				t += 0.1
			out.append("%.1f" % hit)
	print("[light] sun %s, first solid (m): %s" % [d, out])
