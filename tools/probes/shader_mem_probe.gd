extends SceneTree
## Not headless. WHAT THE GAME'S SHADERS HOLD IN GODOT'S STATIC MEMORY
## (Docs/TerrainRegions.md 2.3: ~270 MB of static stays with no world left,
## taken for the renderer's). A report, no checks.
##
##     godot --path . --script res://tools/probes/shader_mem_probe.gd
##
## An empty window, then a 3D view (camera, sky, a shadowed sun), then every
## spatial and canvas_item shader in res://shaders/ put on a quad in view that
## casts a shadow, one at a time: static memory and private bytes before and
## after each compiles and draws (its variants for the colour and shadow
## passes are made the first time it is drawn).


func _initialize() -> void:
	_run.call_deferred()


func _s() -> float:
	return Performance.get_monitor(Performance.MEMORY_STATIC) / 1e6


func _p() -> float:
	if ClassDB.class_exists(&"ProcessMemory"):
		return float(ClassDB.class_call_static(&"ProcessMemory", &"private_mb")) * 1.048576
	return -1.0


## Pipelines the renderer has compiled so far, every source together.
func _pipes() -> int:
	var n := 0
	for i in 5:
		n += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS + i)
	return n


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	await _frames(30)
	var s0 := _s()
	var p0 := _p()
	print("[shader-mem] empty window: static %.1f MB, private %.0f MB" % [s0, p0])
	var cam := Camera3D.new()
	root.add_child(cam)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_SKY
	env.environment.sky = Sky.new()
	env.environment.sky.sky_material = ProceduralSkyMaterial.new()
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(sun)
	await _frames(30)
	var s1 := _s()
	print("[shader-mem] + a 3D view (camera, sky, shadowed sun): static %+.1f MB, private %+.0f MB" % [s1 - s0, _p() - p0])
	var rows := []
	var files := DirAccess.get_files_at("res://shaders")
	var t_all := _s()
	var p_all := _p()
	var q_all := _pipes()
	# -- --only=a,b: just these shader files (names without the folder).
	var only := PackedStringArray()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			only = arg.get_slice("=", 1).split(",")
	if not only.is_empty():
		files = only
	for f in files:
		if not f.ends_with(".gdshader"):
			continue
		var path := "res://shaders/" + f
		var src := FileAccess.get_file_as_string(path)
		var kind := ""
		for line in src.split("\n"):
			var l := line.strip_edges()
			if l.begins_with("shader_type"):
				kind = l.trim_prefix("shader_type").trim_suffix(";").strip_edges()
				break
		if kind != "spatial" and kind != "canvas_item":
			continue
		var b := _s()
		var bp := _p()
		var bq := _pipes()
		var t0 := Time.get_ticks_usec()
		var sh: Shader = load(path)
		var mat := ShaderMaterial.new()
		mat.shader = sh
		var node: Node
		if kind == "spatial":
			var mi := MeshInstance3D.new()
			var q := BoxMesh.new()
			mi.mesh = q
			mi.material_override = mat
			mi.position = Vector3(0, 0, -3)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			root.add_child(mi)
			node = mi
		else:
			var cl := CanvasLayer.new()
			var r := ColorRect.new()
			r.size = Vector2(64, 64)
			r.material = mat
			cl.add_child(r)
			root.add_child(cl)
			node = cl
		await _frames(6)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		rows.append([_s() - b, _p() - bp, ms, f, kind, _pipes() - bq])
		node.queue_free()
		await _frames(2)
	rows.sort_custom(func(a, b): return a[0] > b[0])
	var q := _pipes() - q_all
	print("[shader-mem] %d shaders drawn: static %+.1f MB, private %+.0f MB in all; %d pipelines compiled (%.2f MB private a pipeline)" % [
			rows.size(), _s() - t_all, _p() - p_all, q, (_p() - p_all) / maxf(float(q), 1.0)])
	print("[shader-mem]   static MB  private MB   first draw ms  pipelines  shader")
	for r in rows:
		print("[shader-mem]   %8.2f   %8.0f   %8.0f        %4d     %s (%s)" % [r[0], r[1], r[2], r[5], r[3], r[4]])
	print("[shader-mem] at the end: static %.1f MB, private %.0f MB" % [_s(), _p()])
	quit()
