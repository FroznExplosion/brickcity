extends SceneTree
## TEMPLE SITES (Docs/MinePuzzles.md 21.14): where the Default world's
## temples stand, without playing to them. Headless:
##   --headless --path . --script res://tools/probes/temple_sites_probe.gd
## For each region of PuzzleTemple.REGION studs round the origin (RINGS out):
## a temple spot by the seed or none, and whether the world would lay it
## there (dry land, the ground not too steep: tend_world's tests). Prints the
## laid ones nearest the origin first, in metres and studs, and the counts.
## Mostly a map for the user and the chats: PASS if the world has a temple
## within RINGS regions and the F3 readout's line (PuzzleTemple.readout)
## names the nearest.

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")
const RINGS := 6


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var s: Dictionary = Presets.load_settings("res://content/base/worldgen/default.json")
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	var stud := BrickWorld.get_stud_metres()
	var sea := floori(float(s.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres())
	print("temples: %s in the Default preset; seed %d; region %d studs (%.0f m), %d%% of regions, laid within %d studs (%.0f m) of the player" % [
			s.get("temples", false), int(s.seed), PuzzleTemple.REGION, PuzzleTemple.REGION * stud,
			roundi(PuzzleTemple.CHANCE * 100.0), PuzzleTemple.NEAR, PuzzleTemple.NEAR * stud])
	var laid: Array = []
	var none := 0
	var sea_n := 0
	var steep := 0
	for rz in range(-RINGS, RINGS + 1):
		for rx in range(-RINGS, RINGS + 1):
			var t := PuzzleTemple.site_at(int(s.seed), Vector2i(rx, rz))
			if t.is_empty():
				none += 1
				continue
			var g := PuzzleTemple.ground_of(int(t.x), int(t.z), int(t.f))
			if g.x <= sea + 2:
				sea_n += 1
			elif g.y - g.x > PuzzleTemple.SLOPE:
				steep += 1
			else:
				laid.append([Vector2(int(t.x), int(t.z)).length(), int(t.x), int(t.z), g])
	laid.sort_custom(func(a, b): return a[0] < b[0])
	var n := (2 * RINGS + 1) * (2 * RINGS + 1)
	print("%d regions: %d with no temple, %d over the sea, %d too steep, %d laid when come near" % [n, none, sea_n, steep, laid.size()])
	for e in laid.slice(0, 12):
		print("  temple at stud (%d, %d) = (%.0f m, %.0f m), %.0f m from the origin, ground %s" % [e[1], e[2],
				e[1] * stud, e[2] * stud, float(e[0]) * stud, str(e[3])])
	# The F3 readout's line, standing at the origin and by the nearest.
	var line0 := PuzzleTemple.readout(int(s.seed), Vector2i.ZERO, sea, stud)
	print("  the readout at the origin: %s" % line0)
	var ok := not laid.is_empty() and line0.begins_with("temple  %.0f m" % (float(laid[0][0]) * stud))
	# The game's way, ground looked at on a worker: never wrong on the way, the
	# same line in the end, and no call that does the looking itself.
	PuzzleTemple._sites.clear()
	var worst := 0.0
	var line1 := ""
	for i in 600:
		var u0 := Time.get_ticks_usec()
		line1 = PuzzleTemple.readout(int(s.seed), Vector2i.ZERO, sea, stud, true)
		worst = maxf(worst, (Time.get_ticks_usec() - u0) / 1000.0)
		if PuzzleTemple._looking == "":
			break
		await create_timer(0.02).timeout
	var same := line1 == line0
	print("  on a worker: %s, the slowest call %.1f ms: %s" % [line1, worst, "ok" if same else "FAIL, not the same"])
	# A world left while it looks: nothing stale, and it looks again.
	PuzzleTemple._sites.clear()
	PuzzleTemple.readout(int(s.seed), Vector2i.ZERO, sea, stud, true)
	GenWarm.finish()
	PuzzleTemple.readout(int(s.seed), Vector2i(1 << 20, 0), sea, stud, true)
	var again := PuzzleTemple._sites.size() <= 25 and (PuzzleTemple._looking == "" or GenWarm.asking(PuzzleTemple._look_key()))
	print("  left while looking: %s" % ("ok" if again else "FAIL"))
	# The design changed while it looks: the old answer is not taken.
	PuzzleTemple.set_design({"off": PuzzleTemple.off, "extra": PuzzleTemple.extra})
	PuzzleTemple.sites_near(int(s.seed), Vector2i.ZERO, sea, 2, true)
	var fresh := PuzzleTemple._sites.is_empty() and GenWarm.asking(PuzzleTemple._look_key())
	print("  design changed while looking: %s" % ("ok" if fresh else "FAIL"))
	again = again and fresh
	GenWarm.finish()
	ok = ok and same and again
	print("TEMPLE-SITES %s" % ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)
