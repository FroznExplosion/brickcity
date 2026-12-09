extends RefCounted
## -- --gate=studshadow (Docs/HandoffVoxelDigPerf.md 6, asks 2-4): the stud
## shadows the ground shader paints (terrain.gdshader, `stud_shadows_enabled`).
##
##   godot --path . scenes/terrain_test.tscn -- --gate=studshadow
##
## For a walker's view down at the ground, one at the horizon and one in a
## dark roofed room: how many studs are in view by distance (the CPU's count,
## every column's top in the view's frustum, no occlusion), and how many
## pixels work a shadow out, by distance (the shader's `stud_shadow_debug`
## paint, counted in the picture). Then close pictures of the shadows at
## morning, noon and evening (their shape and where they fall):
## user://dev/studshadow_<view>.png and _<view>_debug.png.
##
## Each view is counted twice: as the shader worked them out before
## 2026-12-08 (`stud_shadow_debug` 2, every studded pixel) and now (1).
##
## Checks (the user, 2026-12-08): in the sun, near studs cast (at least
## 0.5 % of the walk view's pixels); no pixel works a shadow out past
## `stud_shadow_end` + a margin; none in the dark room (the sun does not
## reach it: only real light there, and the sky's ambient casts none).

var _w: Node
var _fails := 0
var _cam: Camera3D


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("[studshadow] %s  %s" % ["ok  " if ok else "FAIL", what])
	_fails += 0 if ok else 1


## Every ground material (the near surfaces, the overlay's boxes, deep
## sections: whatever draws with terrain.gdshader) gets `key`.
func _param(key: StringName, value: Variant) -> void:
	var seen := {}
	var stack: Array[Node] = [_w]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var gi := n as GeometryInstance3D
		if gi == null:
			continue
		var m := gi.material_override as ShaderMaterial
		if m == null or seen.has(m) or m.shader == null:
			continue
		seen[m] = true
		if m.get_shader_parameter(&"stud_shadows_enabled") != null or m.shader.code.contains("stud_shadow_debug"):
			m.set_shader_parameter(key, value)
	if _w._mat != null:
		(_w._mat as ShaderMaterial).set_shader_parameter(key, value)


func _run() -> void:
	var w := _w
	await w._frames(10)
	var vp: Viewport = w.get_viewport()
	vp.use_taa = false
	w._time = 0.42
	w.set_on_foot(false)
	w.view.process_mode = Node.PROCESS_MODE_DISABLED
	w.view.rig.visible = false
	if w.view.arms != null:
		w.view.arms.visible = false
	w._hud_layer.visible = false
	if w.kit != null:
		for layer: CanvasLayer in [w.kit.hud, w.kit._aggro_layer]:
			if layer != null:
				layer.visible = false
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var e: Vector3 = w._eye()
	var c := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var gy: float = w._ground_m(c.x, c.y)
	var cam0: Camera3D = vp.get_camera_3d()
	_cam = Camera3D.new()
	w.add_child(_cam)
	_cam.attributes = cam0.attributes
	_cam.near = 0.02
	_cam.fov = cam0.fov
	_cam.current = true
	var eye := Vector3(e.x, gy + 1.7, e.z)
	w._streamer.settle(Vector2(eye.x, eye.z))
	await w._frames(60)
	var away := Vector3(1, 0, -1).normalized()
	await _view("walk", Transform3D(Basis(), eye).looking_at(eye + away * 3.0 + Vector3(0, -1.6, 0)))
	await _view("horizon", Transform3D(Basis(), eye).looking_at(eye + away * 10.0 + Vector3(0, -0.6, 0)))
	# Close, straight down at an angle: the shapes, morning to evening.
	var near_eye := Vector3(e.x, gy + 1.1, e.z)
	for t in [0.30, 0.42, 0.55, 0.68]:
		w._time = t
		await w._frames(8)
		_cam.global_transform = Transform3D(Basis(), near_eye).looking_at(near_eye + away * 0.8 + Vector3(0, -1.0, 0))
		await w._frames(6)
		await w._shot(UserPaths.DEV + "studshadow_close_%02d.png" % int(t * 100))
	w._time = 0.42
	# The dark room (the bricks gate's): roofed over, its floor seen from inside.
	var site: Array = w._build_gate_room()
	var o: Vector2i = site[0]
	var b: int = site[1]
	var mid := Vector3((o.x + 7.5) * stud, (b + 9) * plate, (o.y + 0.5) * stud)
	w._fly_to(Vector3(mid.x, b * plate + 0.05, mid.z), Vector3(0, 0, -1))
	await w._frames(30)
	w.collapse.process_mode = Node.PROCESS_MODE_DISABLED
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(o.x, b + 18, o.y - 9), Vector3i(o.x + 14, b + 20, o.y + 9), 4, true))
	w._flush_edits()
	w._streamer.settle(Vector2(mid.x, mid.z))
	await w._frames(90)
	await _view("room", Transform3D(Basis(), mid + Vector3(0, 0.6, 0)).looking_at(
			Vector3(mid.x + 1.5, b * plate, mid.z + 1.0)))
	print("[studshadow] %s" % ["PASS" if _fails == 0 else "%d FAILED" % _fails])
	w.get_tree().quit()


## One view: the studs in it by distance (CPU), its picture, its debug
## picture and the pixels in it working a shadow out, by distance.
func _view(tag: String, t: Transform3D) -> Dictionary:
	var w := _w
	_cam.global_transform = t
	w._streamer.settle(Vector2(t.origin.x, t.origin.z))
	await w._frames(20)
	await w._shot(UserPaths.DEV + "studshadow_%s.png" % tag)
	var bands := [10.0, 25.0, 60.0, 1e9]
	# The studs: every column's top within 100 m, in the frustum.
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var eye_l: Vector3 = w.to_local(t.origin)
	var c := Vector2i(floori(eye_l.x / stud), floori(eye_l.z / stud))
	const R := 286   # 100 m
	var n_studs := [0, 0, 0, 0]
	for z in range(c.y - R, c.y + R + 1):
		for x in range(c.x - R, c.x + R + 1):
			var p := Vector3((x + 0.5) * stud, BrickTerrain.surface_plate(x, z) * plate, (z + 0.5) * stud)
			var gp: Vector3 = w.to_global(p)
			if not _cam.is_position_in_frustum(gp):
				continue
			var d := gp.distance_to(t.origin)
			for i in 4:
				if d < bands[i]:
					n_studs[i] += 1
					break
	var studs_all: int = n_studs[0] + n_studs[1] + n_studs[2] + n_studs[3]
	print("[studshadow] %-8s studs in view %d: <10 m %d, 10-25 %d, 25-60 %d, 60-100 %d" % [
			tag, studs_all, n_studs[0], n_studs[1], n_studs[2], n_studs[3]])
	var before: Array = await _count(tag, 2, "before")
	var now: Array = await _count(tag, 1, "now")
	var px: Array = now[0]
	var all: int = now[1]
	var px_all: int = px[0] + px[1] + px[2] + px[3]
	var past: int = px[1] + px[2] + px[3]
	_check(past * 1000 <= all, "%s: no shadow worked out past 10 m (%.2f %% of pixels)" % [tag, 100.0 * past / all])
	if tag == "walk":
		# Outdoors at noon the near studs DO cast (the sun reaches them).
		_check(px[0] * 200 >= all, "walk: shadows worked out near the eye in the sun (%.2f %% of pixels)" % [100.0 * px[0] / all])
	if tag == "room":
		_check(px_all * 1000 <= all, "room: no stud shadow in the dark (%.2f %% of pixels)" % [100.0 * px_all / all])
	return {"studs": n_studs, "px": px, "before": before[0], "all": all}


## The pixels painted by `stud_shadow_debug` = mode (1 now, 2 the shader
## before 2026-12-08), by distance band; [counts, pixels looked at].
func _count(tag: String, mode: int, what: String) -> Array:
	var w := _w
	_param(&"stud_shadow_debug", mode)
	await w._frames(4)
	await RenderingServer.frame_post_draw
	var img: Image = w.get_viewport().get_texture().get_image()
	img.save_png(UserPaths.DEV + "studshadow_%s_debug_%s.png" % [tag, what])
	_param(&"stud_shadow_debug", 0)
	var px := [0, 0, 0, 0]
	var all := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			all += 1
			var k := img.get_pixel(x, y)
			var r := k.r
			var g := k.g
			var bb := k.b
			if r > 0.15 and r > 2.0 * g and bb > 0.15 and bb > 2.0 * g:
				px[3] += 1
			elif r > 0.15 and r > 2.0 * g and r > 2.0 * bb:
				px[0] += 1
			elif g > 0.15 and g > 2.0 * r and g > 2.0 * bb:
				px[1] += 1
			elif bb > 0.15 and bb > 2.0 * r and bb > 2.0 * g:
				px[2] += 1
	var px_all: int = px[0] + px[1] + px[2] + px[3]
	print("[studshadow] %-8s %-6s pixels working a shadow out %.1f %% of the screen: <10 m %.1f, 10-25 %.1f, 25-60 %.1f, past 60 %.1f" % [
			tag, what, 100.0 * px_all / all, 100.0 * px[0] / all, 100.0 * px[1] / all, 100.0 * px[2] / all,
			100.0 * px[3] / all])
	return [px, all]
