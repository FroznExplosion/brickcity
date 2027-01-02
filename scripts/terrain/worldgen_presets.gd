extends RefCounted

## World-gen presets for the mine world (Docs/MineWorld.md 6).
##
## A preset is a JSON file:
##
##     {"name": "Default", "seed": 1234,
##      "gen": {<BrickTerrain.get_gen_params keys, any subset>},
##      "trees": {"<biome name>": 0.0..1.0, ...},
##      (how it is drawn -- detail, cave and far distances, brick edges -- is
##      WorldView's, not a preset's; old files' keys for it are ignored),
##      "bricks": {<the ground's brick fill, DEFAULT_BRICKS' keys, any subset>}}
##
## Shipped ones are content (`worldgen/` in every pack, ContentPacks); the
## player's own are saved under user://library/worldgen/ (UserPaths). A
## player preset of a shipped one's name is listed instead of it.
##
## Preloaded by path, not named: a new class_name is not in the class cache
## until the editor rescans.

const FOLDER := "worldgen"

## Trees per candidate spot (Trees.SPACING studs apart), by biome name.
const DEFAULT_TREES := {
	"Plains": 0.03, "Forest": 0.55, "Birch Forest": 0.5, "Dark Forest": 0.85,
	"Taiga": 0.5, "Snowy Plains": 0.02, "Snowy Taiga": 0.4, "Savanna": 0.06,
	"Jungle": 0.8, "Meadow": 0.02, "Windswept Hills": 0.08,
}
## The ground's brick fill (Docs/TerrainRegions.md 11; TerrainFit.configure):
## shares of each footprint by count (loose: within about 5 points), aimed
## higher in proportion on the 2- and 3-wide ones (`aim`); tall bricks (2 and
## 3 courses) as shares; the stagger (0 = always the best; more = weaker),
## the caves' (near cave air); the chance a brick crosses a tile edge; and
## bands by depth under the surface with their own shapes and tall shares.
## Sand, red sand and gravel are always 1x1, whatever this says.
const DEFAULT_BRICKS := {
	"shapes": {
		"2x4": 0.20, "2x2": 0.20, "1x3": 0.03, "1x4": 0.03, "1x5": 0.02, "1x6": 0.02,
		"2x3": 0.04, "2x5": 0.02, "2x6": 0.03, "3x3": 0.02, "3x4": 0.02, "3x5": 0.01, "3x6": 0.01,
		"1x2": 0.25, "1x1": 0.10,
	},
	"tall2": 0.07, "tall3": 0.03,
	"aim": 0.3,
	## Shares scaled once a world, from a sample of its ground, so what is
	## laid lands near what is asked (TerrainFit calibrate, Docs/TerrainRegions.md 12.5).
	"calibrate": true,
	"stagger": 0.0, "cave_stagger": 0.35,
	## The stagger scored within each layer of 3 courses, not across layers
	## (Docs/TerrainRegions.md 12.7); the game's bricks come from a library of
	## solid regions fitted this way (section 13).
	"stagger_layers": false,
	"cross": 1.0,
	"mixed": true,
	## The game draws, breaks and holds these bricks, picked from the pattern
	## library (Docs/TerrainRegions.md 13; off: the old 2x4 pattern). On since
	## 2026-11-27: a new tile bakes as fast as with the old pattern.
	"fitted": true,
	## A connected group of ground this many cells or more, let go, floats
	## instead of falling (0: never). Building materials still fall.
	"float_cells": 500,
	## The surface's top course from the patterns too (Docs/TerrainRegions.md
	## 13.3; off: the old pattern's tops). On since 2026-11-29: a new tile
	## +1.7 ms (12.8 against 11.1), the same worst.
	"fit_top": true,
	## Brick-jagged caves (Docs/TerrainRegions.md 14.9): the caves' edges
	## follow the pattern bricks -- a brick mostly in the wall stands whole
	## and sticks out, one mostly in the air is cut out whole. Part of the
	## generated ground. On since 2026-12-22 (TerrainGen2 28.1): the 1x1s
	## 26 % -> 9 % of the visible bricks, bricks -30 %, for a new tile +15 %
	## (21.9 -> 25.0 ms) and a deep section +27 %.
	"jagged_caves": true,
	## The ground's bond (Docs/TerrainRegions.md 15): "quota" the pattern
	## library fitted to `shapes` (13); "running" a regular running bond of
	## 2x4s with the odd 2x2 and 2x6 (`bond_shapes`), on even studs, no seam
	## over a seam, nothing to calibrate. "running" since 2026-12-06 (user):
	## 4.7 stacked seams per 1000 joints against 434, 27 % fewer bricks, the
	## same cost a tile; every terrain probe passes with it.
	"bond": "running",
	"bond_shapes": {"2x4": 0.70, "2x2": 0.15, "2x6": 0.15},
	## The share of the bond's 2x4s and 2x6s turned across their layer's way
	## (TerrainGen2 29): 0 every course's rows one way; 0.5 bricks both ways
	## in every course, no four meeting at a corner. 0.5 since 2026-12-22
	## (the user: "bricks going in different directions").
	"bond_turn": 0.5,
	## The brick-jagged surface (TerrainRegions.md 15): where the ground's top
	## crosses a pattern brick, the brick stands whole (mostly under it) or is
	## left out whole (mostly over it), so the surface's bricks are whole and
	## steps have brick-shaped teeth. Part of the generated ground. On since
	## 2026-12-06 (the user's pick; TerrainRegions.md 15.9-15.11).
	"jagged_surface": true,
	"bands": [{
		"below_m": 12.0,
		"shapes": {
			"2x4": 0.22, "2x6": 0.10, "2x2": 0.15, "3x4": 0.06, "3x6": 0.05, "3x3": 0.04, "2x3": 0.05,
			"1x4": 0.04, "1x6": 0.03, "1x2": 0.18, "1x1": 0.08,
		},
		"tall2": 0.13, "tall3": 0.07,
	}],
}
## Which of Trees' four variants grow in a biome (none listed: any).
const BIOME_VARIANTS := {
	"Birch Forest": [2], "Dark Forest": [0, 1], "Taiga": [1], "Snowy Taiga": [1],
	"Savanna": [3], "Jungle": [0, 2, 3], "Windswept Hills": [1, 3],
}


static func user_dir() -> String:
	return UserPaths.library(FOLDER)


## Every preset: [{"name", "path", "builtin"}], shipped first, by name.
static func list() -> Array:
	var by_name := {}
	for path in ContentPacks.files(FOLDER):
		var d := read(path)
		var n := str(d.get("name", path.get_file().get_basename()))
		by_name[n] = {"name": n, "path": path, "builtin": true}
	var dir := DirAccess.open(user_dir())
	if dir != null:
		for f in dir.get_files():
			if f.ends_with(".json"):
				var path := user_dir() + f
				var d := read(path)
				var n := str(d.get("name", f.get_basename()))
				by_name[n] = {"name": n, "path": path, "builtin": false}
	var out := by_name.values()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.builtin != b.builtin:
			return a.builtin
		return str(a.name) < str(b.name))
	return out


static func read(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var v = JSON.parse_string(f.get_as_text())
	return v if v is Dictionary else {}


## A preset's full settings: the generator's defaults with the file on top,
## so a preset only has to say what it changes.
static func load_settings(path: String) -> Dictionary:
	return complete(read(path))


## Defaults filled in under whatever `d` says.
static func complete(d: Dictionary) -> Dictionary:
	# (Not reset_gen_params: a preset is read while a world runs.)
	var gen: Dictionary = BrickTerrain.default_gen_params()
	var over: Dictionary = d.get("gen", {})
	for k in over:
		if k == "biomes" or k == "ores" or k == "bands" or k == "landforms" or k == "cave_biomes":
			continue
		gen[k] = over[k]
	if over.has("bands"):
		gen["bands"] = (over["bands"] as Array).duplicate(true)
	# Water (Docs/MineWater.md 9): on unless a preset turns it off; the wave
	# height is the mine world's, not the generator's.
	if not over.has("water"):
		gen["water"] = true
	if not over.has("wave_scale"):
		gen["wave_scale"] = 1.0
	# Lava pools in deep caves and springs out of cliffs (MineWater.md stage 8).
	if not over.has("lava_pools"):
		gen["lava_pools"] = true
	if not over.has("springs"):
		gen["springs"] = true
	if not over.has("lakes"):
		gen["lakes"] = true
	if not over.has("cave_pools"):
		gen["cave_pools"] = true
	# Biomes, ores, landforms and underground biomes by NAME, so a preset can
	# name only the ones it changes and a file outlives a reordering.
	for key in ["biomes", "ores", "landforms", "cave_biomes"]:
		if not over.has(key):
			continue
		for row in over[key]:
			for have in gen[key]:
				if str(have.get("name", "")) == str(row.get("name", "")):
					for k in row:
						have[k] = row[k]
	tidy_gen(gen)
	var trees := DEFAULT_TREES.duplicate()
	var t: Dictionary = d.get("trees", {})
	for k in t:
		trees[k] = float(t[k])
	return {
		"name": str(d.get("name", "Custom")),
		"seed": int(d.get("seed", 20261116)),
		"gen": gen,
		"trees": trees,
		# The city's towers laid in some regions (Docs/TerrainBuildings.md 8):
		# off for a world from before.
		"towns": bool(d.get("towns", false)),
		# Puzzle temples in some regions (Docs/MinePuzzles.md 21.11): off for
		# a world from before, as towns (never stamped over a player's own).
		"temples": bool(d.get("temples", false)),
		# Trap dungeons under the ground in some regions (Docs/MineWiring.md
		# 46.10): off for a world from before, as towns and temples.
		"dungeons": bool(d.get("dungeons", false)),
		# The slopes and corners along steps, the caves' too (Docs/TerrainGen2.md
		# 32): off for plain steps. Drawn only: no part of a save's name.
		"slopes": bool(d.get("slopes", true)),
		# Drifts of lighter, darker and warmer green over the grass, 0-1
		# (TerrainGen2.md 34). Drawn only, as the slopes.
		"patches": float(d.get("patches", 0.0)),
		"spawn": d.get("spawn", null),
		"bricks": complete_bricks(d.get("bricks", {})),
	}


## The hill settings (TerrainGen2.md 34) taken out of `gen` when they are off,
## as the generator leaves them: a plain world's save is named by its `gen`, so
## one turned on and off again in the menu must be the world it was.
static func tidy_gen(gen: Dictionary) -> void:
	if float(gen.get("shelves", 0.0)) <= 0.0:
		gen.erase("shelves")
		gen.erase("shelf_m")
	if not bool(gen.get("steep_rock", false)):
		gen.erase("steep_rock")


## DEFAULT_BRICKS under whatever `b` says; `shapes` and `bands`, when given,
## replace the defaults' whole (a mix is one thing).
## A probe's `--fitted` (Docs/TerrainRegions.md 12): the default fill
## configured and the game's ground bricks taken from it. Probes that bake
## or break ground call this first; without the flag it does nothing.
static func apply_fitted_flag() -> void:
	if "--fitted" in OS.get_cmdline_user_args():
		TerrainFit.configure(complete_bricks(fit_top_flag()))
		TerrainFit.set_enabled(true)
		print("[fitted] the ground's bricks from the pattern library%s" % (
				"" if bool(complete_bricks(fit_top_flag()).fit_top) else ", the old top course"))


## `-- --no-fit-top` / `-- --fit-top`: the surface's top course the old
## pattern's / the patterns' (the preset's "fit_top", on by default;
## Docs/TerrainRegions.md 13.3), for a probe or a gate.
static func fit_top_flag() -> Dictionary:
	var args := OS.get_cmdline_user_args()
	var out := {}
	if "--no-fit-top" in args:
		out["fit_top"] = false
	elif "--fit-top" in args:
		out["fit_top"] = true
	# -- --jagged / --no-jagged: the brick-jagged caves for an A/B
	# (TerrainRegions.md 14.9).
	if "--jagged" in args:
		out["jagged_caves"] = true
	elif "--no-jagged" in args:
		out["jagged_caves"] = false
	# -- --running / --quota: the ground's bond; -- --jagged-surface /
	# --no-jagged-surface: the brick-jagged surface (TerrainRegions.md 15).
	if "--running" in args:
		out["bond"] = "running"
	elif "--quota" in args:
		out["bond"] = "quota"
	# -- --bond-turn=X: the share of the bond's bricks turned (TerrainGen2 29).
	for a in args:
		if a.begins_with("--bond-turn="):
			out["bond_turn"] = clampf(float(a.get_slice("=", 1)), 0.0, 1.0)
	if "--jagged-surface" in args:
		out["jagged_surface"] = true
	elif "--no-jagged-surface" in args:
		out["jagged_surface"] = false
	return out


static func complete_bricks(b: Dictionary) -> Dictionary:
	var out: Dictionary = DEFAULT_BRICKS.duplicate(true)
	for k in b:
		out[k] = b[k].duplicate(true) if (b[k] is Dictionary or b[k] is Array) else b[k]
	return out


## Save the settings as the player's preset of their name. Returns the path.
static func save(settings: Dictionary) -> String:
	DirAccess.make_dir_recursive_absolute(user_dir())
	var n := str(settings.get("name", "Custom")).strip_edges()
	if n == "":
		n = "Custom"
	var path := user_dir() + _file_name(n) + ".json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	var out := settings.duplicate(true)
	out["name"] = n
	# A preset is settings alone: a design and a world's id are that world's
	# (Docs/WorldDesigner.md; its .world file).
	out.erase("design")
	out.erase("world_id")
	f.store_string(JSON.stringify(out, "\t"))
	return path


static func remove(path: String) -> bool:
	if not path.begins_with(user_dir()):
		return false   # a shipped preset is not the player's to delete
	return DirAccess.remove_absolute(path) == OK


static func _file_name(n: String) -> String:
	var out := ""
	for ch in n.to_lower():
		out += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else "_"
	return out
