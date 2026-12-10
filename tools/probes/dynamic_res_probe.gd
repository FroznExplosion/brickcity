extends SceneTree

## DYNAMIC RESOLUTION (scripts/render/dynamic_resolution.gd; Docs/
## HandoffVoxelDigPerf.md item 3): the controller fed made-up GPU samples
## (ms, as viewport_get_measured_render_time_gpu gives them; 60 fps: 16.7).
##
##     godot --headless --path . --script tools/probes/dynamic_res_probe.gd
##
## What each check is for:
##   steady     a GPU with room changes nothing.
##   spike      one slow sample in four (a pipeline compile, an upload) does
##              not drop it: only a GPU behind most of the time does.
##   gpu late   a GPU over the budget drops the scale a step, never under
##              the floor.
##   back up    a GPU with room for the next step's pixels raises it a
##              step, never over the player's scale.
##   no pump    a raise that brings the drops back waits twice as long next.
##   off        target 0: the player's scale, nothing counted.
##   menu       MenuSettings' "dynamic_res" reaches the controller (set
##              without saving: a probe never writes the player's settings;
##              windowed only, the setting needs a RenderingDevice).

var _pass := 0
var _fail := 0


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _feed(d: DynamicResolution, n: int, gpu_ms: float) -> void:
	for i in n:
		d.sample(gpu_ms)


func _initialize() -> void:
	_run()


## A frame in first: the autoloads' _ready (MenuSettings' table) and the
## tree the controllers draw through.
func _run() -> void:
	await process_frame
	await process_frame
	print("dynamic resolution probe")
	var d := DynamicResolution.new()
	root.add_child(d)
	d.set_base(0.75)
	d.set_target(60)

	_feed(d, 60, 10.0)
	_ok("steady: a GPU at 10 ms of 16.7 changes nothing", is_equal_approx(d.scale, 0.75) and d.drops == 0,
			"scale %.2f, drops %d" % [d.scale, d.drops])
	for i in 15:
		d.sample(40.0)
		d.sample(10.0)
		d.sample(10.0)
		d.sample(10.0)
	_ok("spike: one slow sample in four drops nothing", d.drops == 0, "drops %d" % d.drops)

	_feed(d, 12, 18.0)
	_ok("gpu late: a GPU over the budget drops the scale", d.scale < 0.75 and d.drops >= 1,
			"scale %.2f, drops %d" % [d.scale, d.drops])
	_ok("and the root draws at that scale", is_equal_approx(root.scaling_3d_scale, d.scale),
			"root %.2f" % root.scaling_3d_scale)
	_feed(d, 400, 30.0)
	_ok("never under the floor (%.2f)" % DynamicResolution.FLOOR,
			is_equal_approx(d.scale, DynamicResolution.FLOOR), "scale %.2f" % d.scale)

	var low := d.scale
	_feed(d, DynamicResolution.UP_WAIT_MIN + DynamicResolution.HOLD + 2, 6.0)
	_ok("back up: a GPU with room raises it a step", d.scale > low and d.raises >= 1,
			"%.2f -> %.2f" % [low, d.scale])
	_feed(d, 2000, 4.0)
	_ok("never over the player's scale", is_equal_approx(d.scale, 0.75), "scale %.2f" % d.scale)

	# Pumping: down, up, behind again at once -> the next raise waits longer.
	var f := DynamicResolution.new()
	root.add_child(f)
	f.set_base(0.75)
	f.set_target(60)
	_feed(f, 12, 18.0)
	var wait0 := DynamicResolution.UP_WAIT_MIN + DynamicResolution.HOLD + 1
	_feed(f, wait0, 8.0)
	var r0 := f.raises
	_feed(f, 8, 18.0)
	var at := f.scale
	_feed(f, wait0, 8.0)
	_ok("no pump: after a raise that failed, the same wait raises nothing",
			r0 == 1 and f.drops == 2 and is_equal_approx(f.scale, at),
			"raises %d, drops %d, scale %.2f -> %.2f" % [f.raises, f.drops, at, f.scale])
	_feed(f, DynamicResolution.UP_WAIT_MIN + 2, 8.0)
	_ok("and twice the wait does", f.scale > at, "scale %.2f" % f.scale)

	f.set_target(0)
	_feed(f, 60, 40.0)
	_ok("off: the player's scale, nothing counted", is_equal_approx(f.scale, 0.75)
			and is_equal_approx(root.scaling_3d_scale, 0.75), "scale %.2f" % f.scale)

	var ms: Node = root.get_node_or_null("MenuSettings")
	if ms == null:
		print("  (no MenuSettings autoload in this run: menu check skipped)")
	elif RenderingServer.get_rendering_device() == null:
		# Like Render Scale, the setting needs a RenderingDevice: headless has none.
		print("  (no RenderingDevice, headless: menu check skipped; run it windowed to check it)")
	else:
		var was = ms.get_value(&"dynamic_res")
		ms.set_value(&"dynamic_res", 60, false)
		var dyn: DynamicResolution = ms.dynamic_resolution()
		_ok("menu: Dynamic Resolution 60 reaches the controller", dyn != null and dyn.target_fps == 60,
				"%s" % [dyn.target_fps if dyn != null else "no controller"])
		ms.set_value(&"dynamic_res", was, false)
		_ok("and back", dyn != null and dyn.target_fps == int(was))
	for n in [d, f]:
		n.queue_free()
	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
