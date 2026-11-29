extends SceneTree
## WHAT THE GROUND'S C++ HOLDS IN RAM, with no renderer: the process's private
## bytes as the mine world's generator is set up and a spawn's worth of tiles
## (12 x 12) are baked, kept (as the streamer keeps them), let go, and baked
## again. A report, no checks (2026-11-29: ~560 MB of the plain terrain's
## private memory was in neither Godot's count nor video memory; an empty
## window is 1.14 GB). Never writes a save.
##
##     godot --headless --path . --script res://tools/probes/terrain_ram_probe.gd

func _initialize() -> void:
	_run.call_deferred()


func _priv() -> float:
	var out := []
	OS.execute("powershell", ["-NoProfile", "-Command",
			"(Get-Process -Id %d).PrivateMemorySize64" % OS.get_process_id()], out)
	return float(str(out[0]).strip_edges()) / 1e6 if not out.is_empty() else 0.0


func _line(when: String, base: float) -> float:
	var p := _priv()
	print("[ram] %-44s private %6.0f MB (%+6.0f), Godot static %5.0f MB" % [when, p, p - base,
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1e6])
	return p


func _bake_all() -> Array:
	var out := []
	for z in range(-6, 6):
		for x in range(-6, 6):
			out.append(BrickTerrain.build_tile(x, z))
	return out


func _run() -> void:
	for i in 10:
		await process_frame
	var p0 := _line("start (autoloads in, headless)", 0.0)
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(12345)
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.set_sky_light(true)
	BrickTerrain.set_behind_faces(true)
	var p1 := _line("generator set up (mine world's)", p0)
	var kept := _bake_all()
	var p2 := _line("144 tiles baked and kept", p1)
	print("[ram]   memory_stats: %s" % str(BrickTerrain.memory_stats()))
	kept.clear()
	for i in 5:
		await process_frame
	var p3 := _line("their bakes let go", p1)
	kept = _bake_all()
	kept.clear()
	_line("baked again and let go (level = no leak)", p3)
	BrickTerrain.set_generator(0)
	BrickTerrain.set_deep_tier(false)
	BrickTerrain.set_sky_light(false)
	BrickTerrain.set_behind_faces(false)
	quit()
