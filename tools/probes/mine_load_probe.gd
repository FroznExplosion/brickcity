extends SceneTree

## THE MINE WORLD'S SHORE FIELD AT LOAD (Docs/MineWater.md 12.2), headless.
##
##     godot --headless --path . --script res://tools/probes/mine_load_probe.gd
##
## The world set up as MineWorld.generate sets it (the default preset, its
## fitted ground bricks), then BrickWave.compute_shore_field as
## MineWater.reset_world asks it: 3072 studs each way, every 8 (590k
## samples). On 2026-12-16 it was 75 s of the world's ~2.5 min load (each
## sample scanned the column's exact top: the jagged surface, a river's
## whole bricks); it now takes the noise's top where no edit is near.
## What each check is for:
##
##   * fast: the field round the spawn and round a coast, each under
##     BUDGET_MS. The load regression itself; a timing check, so it is
##     generous (~0.13 s on the 7700X), and only trustworthy with the
##     editor closed and no other run going (CLAUDE.md).
##   * the same sea: wet/dry as the exact rule has it (surface_plate, dug
##     pits dry) at all but MAX_DIFF of the samples, not counting floating
##     islands -- the field may move the shoreline by a sample, not more.
##   * the sea under a floating island: the exact top was the island's, so
##     the old field cut a hole in the sea under every island over it.
##   * no flooded column takes seconds: one deep under a flood's water, its
##     bricks asking those over them (Docs/TerrainGen2.md 27), was 12-34 s; a
##     tile there never came. Places of the default seed.
##   * dug pits stay dry: ground dug below the sea where the world was dry
##     is a pool, not sea (the edited columns still scan).
##
## It also prints what one column costs the other readers (tiles, the far
## tier): surface_plate and generated_plate, for comparison over time.

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")
const HALF := 3072
const STEP := 8
const BUDGET_MS := 2000.0
const MAX_DIFF := 0.01
const FLOOD_MS := 3000.0

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _expect(ok: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _setup() -> void:
	var s := Presets.load_settings(ContentPacks.resolve("worldgen/default.json"))
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	var fill: Dictionary = (s.bricks as Dictionary).merged(Presets.fit_top_flag(), true)
	TerrainFit.configure(fill)
	TerrainFit.set_enabled(bool(fill.get("fitted", false)))
	BrickWave.set_sea_level(float(s.gen.get("sea_m", 20.0)))


## The exact rule's ground at a column: its top, or over the sea when it
## was dug below the sea from dry ground.
func _exact(x: int, z: int, sea: float, plate: float) -> float:
	var g := float(BrickTerrain.surface_plate(x, z) + 1) * plate
	if g < sea and float(BrickTerrain.generated_plate(x, z) + 1) * plate >= sea:
		return sea + 100.0
	return g


func _run() -> void:
	_setup()
	var sea := BrickWave.get_sea_level()
	var plate := BrickWorld.get_plate_metres()
	var sea_p := floori(sea / plate)
	var n := 2 * HALF / STEP

	# What a column costs its other readers (info).
	var t0 := Time.get_ticks_usec()
	var cols := 0
	for z in range(-256, 256, 8):
		for x in range(-256, 256, 8):
			BrickTerrain.surface_plate(x, z)
			cols += 1
	var sp := float(Time.get_ticks_usec() - t0) / cols
	t0 = Time.get_ticks_usec()
	for z in range(-256, 256, 8):
		for x in range(-256, 256, 8):
			BrickTerrain.generated_plate(x, z)
	print("    a column: surface_plate %.1f us, generated_plate %.1f us (warm after the first)" % [
			sp, float(Time.get_ticks_usec() - t0) / cols])

	# Flooded ground beside a river (TerrainGen2.md 27).
	for c: Vector2i in [Vector2i(-2256, 1824), Vector2i(-2208, 1968), Vector2i(-2928, 1872)]:
		t0 = Time.get_ticks_usec()
		BrickTerrain.surface_plate(c.x, c.y)
		var flood_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		_expect(BrickTerrain.river_kind(c.x, c.y) == 3 and flood_ms < FLOOD_MS,
				"a flooded column %s in %.0f ms (budget %.0f)" % [c, flood_ms, FLOOD_MS])

	# A coast: out from the middle until the ground is well under the sea.
	var coast := Vector2i.ZERO
	for a in 16:
		var d := Vector2(cos(a * TAU / 16.0), sin(a * TAU / 16.0))
		for r in range(0, 12000, 16):
			var p := Vector2i(d * r)
			if BrickTerrain.surface_plate(p.x, p.y) < sea_p - 9:
				coast = p
				break
		if coast != Vector2i.ZERO:
			break
	_expect(coast != Vector2i.ZERO, "a coast within 12000 studs of the middle")

	var island_wet := 0
	var islands := 0
	for c: Vector2i in [Vector2i.ZERO, coast]:
		t0 = Time.get_ticks_usec()
		var f := BrickWave.compute_shore_field(c.x, c.y, HALF, STEP)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		_expect(ms < BUDGET_MS, "fast: the field round %s in %.0f ms (%d samples; budget %.0f)" % [
				c, ms, n * n, BUDGET_MS])
		var diff := 0
		var checked := 0
		var wet := 0
		for iz in range(0, n, 6):
			for ix in range(0, n, 6):
				var gx := ix * STEP - HALF + c.x
				var gz := iz * STEP - HALF + c.y
				var got: float = f[(iz * n + ix) * 2]
				var ex := _exact(gx, gz, sea, plate)
				if BrickTerrain.sky_island_at(gx, gz).x > 0:
					# The ground under the island (generated_plate) under the
					# sea: the sea goes on under it.
					if float(BrickTerrain.generated_plate(gx, gz) + 1) * plate < sea:
						islands += 1
						if got < sea:
							island_wet += 1
					continue
				checked += 1
				if got < sea:
					wet += 1
				if (ex < sea) != (got < sea):
					diff += 1
		_expect(float(diff) <= MAX_DIFF * checked, "the same sea round %s: wet/dry differs at %d of %d samples (%d wet)" % [
				c, diff, checked, wet])
	if islands > 0:
		_expect(island_wet == islands, "the sea under a floating island: %d of %d samples under islands over ground under the sea are sea" % [
				island_wet, islands])
	else:
		print("    (no floating island over the sea in the samples)")

	# Dug pits stay dry: a dry column near the middle dug to under the sea.
	var pit := Vector2i(-(1 << 30), 0)
	for r in range(0, 12000, 8):
		var p := coast - Vector2i((Vector2(coast).normalized() * r).round())
		var h := BrickTerrain.surface_plate(p.x, p.y)
		if h > sea_p + 6 and h < sea_p + 40 and BrickTerrain.sky_island_at(p.x, p.y).x == 0:
			pit = p
			break
	if pit.x == -(1 << 30):
		_expect(false, "dug pits stay dry: no dry column a few bricks over the sea inland of the coast")
	else:
		var top := BrickTerrain.surface_plate(pit.x, pit.y)
		BrickTerrain.fill_box(Vector3i(pit.x - 2, sea_p - 12, pit.y - 2), Vector3i(pit.x + 2, top, pit.y + 2), 0, false)
		var f := BrickWave.compute_shore_field(pit.x, pit.y, 256, STEP)
		var m := 2 * 256 / STEP
		var k := (m / 2) * m + m / 2   # the sample at the pit
		_expect(f[k * 2] >= sea, "dug pits stay dry: a pit dug to %.1f m (sea %.1f) reads %.1f m" % [
				float(BrickTerrain.surface_plate(pit.x, pit.y) + 1) * plate, sea, f[k * 2]])
		BrickTerrain.clear_terrain_edits()

	BrickTerrain.set_generator(0)
	BrickTerrain.set_deep_tier(false)
	BrickTerrain.reset_gen_params()
	print("[mine_load] %s" % ("all passed" if failures == 0 else "%d FAILED" % failures))
	quit(1 if failures > 0 else 0)
