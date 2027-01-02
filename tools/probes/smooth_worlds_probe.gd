extends SceneTree

## SMOOTH AND SMOOTH (OLD): TWO WORLDS, TWO SAVES (Docs/TerrainGen2.md 34).
##
##     godot --headless --path . --script res://tools/probes/smooth_worlds_probe.gd
##
## Smooth got other hills on 2027-01-02. The one from before stays in the list
## with the very settings it had, because a plain world's save is named by
## them: a key more or less and what was built there no longer opens. Also:
## the hill settings off in the menu leave no trace in the settings, and off
## they are the old ground, on they are not.
## Reads names only; no save is opened or written.

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")
## Smooth's save as the game named it from 2026-12-31 to 2027-01-02.
const OLD_SAVE := "20261116_355f80dc"

var failed := 0
## mine_world.gd, loaded once the autoloads it names are there.
var world: GDScript


func _initialize() -> void:
	await process_frame
	world = load("res://scripts/terrain/mine_world.gd")
	var by := {}
	for p in Presets.list():
		if bool(p.builtin):
			by[str(p.name)] = Presets.load_settings(p.path)
	_check("both are in the list", by.has("Smooth") and by.has("Smooth (old)"))
	var old: Dictionary = by["Smooth (old)"]
	var now: Dictionary = by["Smooth"]
	_check("Smooth (old) opens the save Smooth had (%s)" % _save(old), _save(old) == OLD_SAVE)
	_check("Smooth has one of its own (%s)" % _save(now), _save(now) != OLD_SAVE)
	_check("Smooth has the three hill settings on", float(now.gen.get("shelves", 0.0)) > 0.0
			and bool(now.gen.get("steep_rock", false)) and float(now.patches) > 0.0)
	_check("Smooth has the wider caves, without the jagged walls", float(now.gen.spaghetti_size_m) > float(old.gen.spaghetti_size_m)
			and float(now.gen.cheese_size_m) > float(old.gen.cheese_size_m) and not bool(now.bricks.jagged_caves))
	var off: Dictionary = old.duplicate(true)
	off.gen["shelf_m"] = 3.36
	off.gen["shelves"] = 0.0
	off.gen["steep_rock"] = false
	Presets.tidy_gen(off.gen)
	_check("the hill settings turned off: the old world's save (%s)" % _save(off), _save(off) == OLD_SAVE)
	var touched: Dictionary = old.duplicate(true)
	touched.gen["shelves"] = 0.0
	touched.gen["shelf_m"] = 1.68
	_check("... and read from a file with them off", _save(Presets.complete(touched)) == OLD_SAVE)
	var ho := _heights(old)
	_check("the old ground with them off, other ground with them on",
			ho == _heights(off) and ho != _heights(now))
	print("SMOOTH WORLDS PROBE: %s" % ("PASS" if failed == 0 else "FAIL (%d)" % failed))
	quit(0 if failed == 0 else 1)


func _save(s: Dictionary) -> String:
	var w = world.new()
	w.settings = s
	var out: String = w.world_id()
	w.free()
	return out


func _heights(s: Dictionary) -> PackedByteArray:
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	TerrainFit.configure(s.bricks)
	TerrainFit.set_enabled(true)
	var d: Dictionary = BrickTerrain.build_tile(0, 0)
	return var_to_bytes(d.mesh)


func _check(what: String, ok: bool) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failed += 1
