extends RefCounted
## -- --gate=looks (Docs/RenderPlan.md 9, step 1): the same views under each
## picture option, to pick the defaults from.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=looks [--looks-time]
##
## The options: full render scale, MSAA in FXAA's place, drawing over the
## screen's size, screen-space shading (SSAO + SSIL), the 2K brick textures;
## each alone, then together. The window is the player's own
## screen's size (--looks-size=WxH, 1360x768): what a render scale loses hangs
## on it. The 2K set is not in the repo: it is swapped in from
## res://textures/pbr2k/ when that is there (the files of ecffc6ef^ with their
## .import), else its rows are left out.
## Pictures: user://dev/looks_<view>_<option>.png. --looks-time measures each
## option instead (alone on the machine; no pictures).

const TEX := ["wood_albedo_rough", "wood_normal", "metal_albedo_rough", "metal_normal", "stone_albedo_rough",
	"stone_normal", "leaf_albedo_rough", "leaf_normal", "print_bead"]
## name: [render scale, screen-space shading, 2K, MSAA (0 off, 1 2x, 2 4x), FXAA].
## 1.4 is as far as the 1080-line cap (3D Resolution Cap) lets 768 lines go.
## "yours": a player who has set full scale and the shading in Options.
const OPTIONS := {
	"now": [0.75, false, false, 0, true],
	"scale": [1.0, false, false, 0, true],
	"yours": [1.0, true, false, 0, true],
	"msaa": [1.0, true, false, 2, false],
	"super": [1.4, true, false, 0, true],
	"best": [1.4, true, false, 1, false],
	"all": [1.4, true, true, 1, false],
}

var _w: Node
var _sets := [{}, {}]


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _option(o: Array) -> void:
	var ms := _w.get_node(^"/root/MenuSettings")
	ms.set_value(&"render_scale", o[0], false)
	ms.set_value(&"gi_level", 1 if o[1] else 0, false)
	ms.set_value(&"msaa", o[3], false)
	ms.set_value(&"fxaa", o[4], false)
	LightRig.set_gi(LightRig.GI_SCREEN if o[1] else LightRig.GI_OFF)
	var set_now: Dictionary = _sets[1 if o[2] else 0]
	for k: String in set_now:
		RenderingServer.global_shader_parameter_set(k, set_now[k])


func _run() -> void:
	var w := _w
	await w._frames(30)
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	var timing := "--looks-time" in OS.get_cmdline_user_args()
	var size := Vector2i(1360, 768)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--looks-size="):
			var p := a.get_slice("=", 1).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	w.get_window().size = size
	var ms := w.get_node(^"/root/MenuSettings")
	ms.set_value(&"vsync", 0 if timing else 1, false)
	ms.set_value(&"max_fps", 0, false)
	for k: String in TEX:
		_sets[0][k] = load("res://textures/pbr/%s.webp" % k)
		if ResourceLoader.exists("res://textures/pbr2k/%s.webp" % k):
			_sets[1][k] = load("res://textures/pbr2k/%s.webp" % k)
	var has_2k: bool = _sets[1].size() == TEX.size()
	print("[looks] window %s, 2K set %s" % [size, has_2k])
	if w.collapse != null:
		w.collapse.process_mode = Node.PROCESS_MODE_DISABLED

	# A hut on a stone floor, open to the east, and a wall of material patches.
	var stud := BrickWorld.get_stud_metres()
	var course := BrickWorld.get_plate_metres() * 3.0
	var e: Vector3 = w._eye()
	var o := Vector2i(floori(e.x / stud) + 24, floori(e.z / stud) - 10)
	var top := -(1 << 30)
	for dz in range(-4, 28):
		for dx in range(-4, 34):
			top = maxi(top, BrickTerrain.surface_plate(o.x + dx, o.y + dz))
	var f := floori(float(top) / 3.0) + 1
	var names := BrickTerrain.material_names()
	var lay := func(x0: int, z0: int, x1: int, z1: int, b0: int, b1: int, mat: String) -> void:
		w.terrain_edited(BrickTerrain.fill_box(Vector3i(o.x + x0, b0 * 3, o.y + z0),
				Vector3i(o.x + x1, b1 * 3 + 2, o.y + z1), maxi(names.find(mat), 1), false))
	lay.call(-4, -4, 33, 27, f - 3, f, "stone")
	lay.call(0, 0, 15, 0, f + 1, f + 8, "wood")
	lay.call(0, 15, 15, 15, f + 1, f + 8, "wood")
	lay.call(0, 0, 0, 15, f + 1, f + 8, "granite")
	lay.call(15, 0, 15, 4, f + 1, f + 8, "birch wood")
	lay.call(15, 11, 15, 15, f + 1, f + 8, "birch wood")
	lay.call(8, -1, 16, 16, f + 9, f + 9, "pale wood")   # half a roof: a lit half, a shaded one
	lay.call(2, 2, 5, 5, f + 1, f + 2, "sandstone")      # things on the floor
	lay.call(2, 7, 3, 8, f + 1, f + 4, "dark stone")
	lay.call(9, 2, 12, 3, f + 1, f + 1, "birch wood")
	var patches := ["wood", "granite", "birch wood"]
	for i in patches.size():
		lay.call(17 + i * 6, 24, 22 + i * 6, 25, f + 1, f + 8, patches[i])
	await w._frames(20)
	w.set_on_foot(false)
	w.view.process_mode = Node.PROCESS_MODE_DISABLED
	w.view.rig.visible = false
	if w.view.arms != null:
		w.view.arms.visible = false
	for c: CanvasLayer in w.get_tree().root.find_children("*", "CanvasLayer", true, false):
		c.visible = false
	var pm := func(x: float, up: float, z: float) -> Vector3:
		return Vector3((o.x + x) * stud, (f + 1) * course + up, (o.y + z) * stud)
	# view: from, at. Eye height 1.7 m; the close ones stand 1.2 and 0.4 m off.
	var views := {
		"land": [e + Vector3(0, 1.0, 0), e + Vector3(-30, -2.0, 12)],
		"hut": [pm.call(30.0, 2.2, 20.0), pm.call(8.0, 1.0, 8.0)],
		"room": [pm.call(13.5, 1.7, 8.0), pm.call(1.5, 0.5, 5.0)],
		"wall": [pm.call(23.0, 1.4, 23.9) + Vector3(0, 0, -1.2), pm.call(23.0, 1.1, 24.0)],
		"wood": [pm.call(20.0, 1.2, 23.9) + Vector3(0, 0, -0.4), pm.call(20.0, 1.15, 24.0)],
		"plastic": [pm.call(26.0, 1.2, 23.9) + Vector3(0, 0, -0.4), pm.call(26.0, 1.15, 24.0)],
	}
	w._time = 0.42
	w.walker.place(w.to_global(views.hut[0]), Vector3(-1, 0, 0))
	await w._view_filled()
	for v: String in views:
		if timing and v not in ["land", "hut", "wood"]:
			continue
		var from: Vector3 = views[v][0]
		var d: Vector3 = (views[v][1] as Vector3) - from
		w._fly_to(from, (d * Vector3(1, 0, 1)).normalized())
		w.walker.pitch = atan2(d.y, Vector2(d.x, d.z).length())
		_option(OPTIONS.now)
		await w._frames(60)
		var base := {}
		for name: String in OPTIONS:
			if OPTIONS[name][2] and not has_2k:
				continue
			w._time = 0.42
			if timing:
				_option(OPTIONS.now)
				await w._frames(10)
				base = await w._gpu_measure()
				if name == "now":
					print(w._gpu_line(v + " now", base, {}))
					continue
			_option(OPTIONS[name])
			await w._frames(20)
			if timing:
				print(w._gpu_line("%s + %s" % [v, name], await w._gpu_measure(), base))
			else:
				await w._shot(UserPaths.DEV + "looks_%s_%s.png" % [v, name])
	print("[looks] video memory %.0f MB, textures %.0f" % [
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED) / 1048576.0])
	print("[looks] done")
	w.get_tree().quit()
