extends SceneTree
## THE RAIN'S CLOCK NEVER WAITS FOR FAR GROUND (Docs/FrameHunt.md 2 and 3).
##   --headless --path . --script res://tools/probes/mine_rain_probe.gd
## The biome under a storm is asked on a worker (GenWarm.ask): the answers are
## the ones the ground gives, storms are still born, and no step of the clock
## works a column out itself.

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")


class Host extends Node3D:
	var _gate := false
	func _eye() -> Vector3:
		return Vector3(0, 80, 0)
	func terrain_edited(_r: Dictionary) -> void:
		pass


var _fails := 0


func _ok(what: String, good: bool, more := "") -> void:
	print("[rain] %s %s %s" % ["ok  " if good else "FAIL", what, more])
	if not good:
		_fails += 1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var s: Dictionary = Presets.load_settings("res://content/base/worldgen/default.json")
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	var host := Host.new()
	root.add_child(host)
	var rain := MineRain.new()
	host.add_child(rain)
	rain.setup(host)
	rain.set_process(false)
	rain._freezing = false
	rain.reset_world()
	# Three storms far apart, their humidity spoilt: a look puts it right.
	var asked: Array = []
	for p in [Vector2(900, 200), Vector2(-1100, 700), Vector2(300, -1300)]:
		var st := rain.add_storm(p, 100.0, 1.0, 1e6)
		st.humid = 9.0
		asked.append(st)
	rain._birth_in = INF
	rain._burn_in = 0.0
	var worst := 0.0
	for i in 200:
		var t0 := Time.get_ticks_usec()
		rain.step(0.001)
		worst = maxf(worst, (Time.get_ticks_usec() - t0) / 1000.0)
		if float(asked[2].humid) != 9.0:
			break
		await create_timer(0.01).timeout
	var right := true
	for st in asked:
		right = right and is_equal_approx(float(st.humid), rain.humid_at(st.pos))
	_ok("every storm has the humidity of the ground under it", right, str(asked.map(func(x): return x.humid)))
	# Births: the odds are still rolled (many tries, no storm kept).
	var born := 0
	for i in 150:
		rain.storms.clear()
		rain._try_birth(Vector2.ZERO)
		for k in 400:
			rain._answers()
			if not GenWarm.asking(MineRain.ASK_BIRTH):
				break
			await create_timer(0.002).timeout
		born += rain.storms.size()
	_ok("storms are born, not at every try", born > 0 and born < 150, "%d of 150" % born)
	_ok("no step waited", worst < 8.0, "worst %.2f ms" % worst)
	# A world left with a question out: the answer is dropped.
	rain.add_storm(Vector2(5000, 5000), 100.0, 1.0, 1e6)
	rain._ask_storms()
	GenWarm.finish()
	rain.reset_world()
	rain._answers()
	_ok("the old world's answer is dropped", not GenWarm.asking(MineRain.ASK_STORMS) and rain.storms.is_empty())
	print("RAIN-PROBE %s" % ("PASS" if _fails == 0 else "FAIL"))
	host.queue_free()
	await process_frame
	BrickTerrain.set_generator(0)
	quit(0 if _fails == 0 else 1)
