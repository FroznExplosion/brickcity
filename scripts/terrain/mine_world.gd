extends Node3D

## THE MINE WORLD: the terrain test as a flat, endless, Minecraft-like world.
## Docs/MineWorld.md.
##
##     godot --path . scenes/terrain_test.tscn
##     godot --path . scenes/terrain_test.tscn -- --gate     (scripted pass, pictures)
##     godot --path . scenes/terrain_test.tscn -- --bench    (the old destruction bench)
##
## Nothing here is a copy of another scene's machinery:
##
##   ground     the biome generator (BrickTerrain.set_generator(1),
##              terrain_biomes.cpp); water OFF -- basins are dry sand
##   near       TerrainStreamer, full detail round the player
##   far        TerrainCoarse, BLOCKY at every ring (coarse_smooth_step 0),
##              laid out round the player's tile and rebuilt there as they go
##   trees      TerrainTrees, streamed, by biome (Trees.scatter's callables)
##   player     FpsRig: planet.tscn's pawn on foot and PlanetWalker flying
##   light      LightRig, with the sun turning: day and night
##
## Keys: F fly/walk · M world generation menu (also in the pause menu, Escape)
##       · F3 readout · T skip an hour. NOT F9: in the editor's embedded game
##       view F9 is the editor's "Suspend/Resume Embedded Project", and a
##       suspended tree takes no clicks at all.
##       1-9 / wheel: the hotbar slot in the hands -- a gun fires, anything else
##       builds (MineHands, mine_builder.gd; Docs/Inventory.md 10). No arsenal here.
##       left mouse (on foot, not building): shoot -- the ground breaks where hit

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")
const Design := preload("res://scripts/terrain/world_design.gd")
const Menu := preload("res://scripts/terrain/worldgen_menu.gd")
const Builder := preload("res://scripts/terrain/mine_builder.gd")
const Debris := preload("res://scripts/terrain/terrain_debris.gd")
const Collapse := preload("res://scripts/terrain/ground_collapse.gd")
const Water := preload("res://scripts/water/mine_water.gd")

## A whole day, seconds (Minecraft's is 20 minutes).
const DAY_SECONDS := 1200.0
## Far rings are rebuilt round the player once they are this many tiles from
## the tile the current rings were laid out round.
const REANCHOR_TILES := 16
const DRY_AMBIENT := 0.6

var settings: Dictionary = {}
## THE PLAIN TERRAIN (the user, 2026-11-28: "the terrain test got too bloated
## before specific systems actually worked"): the ground alone, to dial in
## the base terrain and its destruction. Set by scenes/terrain_plain.tscn
## (TerrainScene.plain) or -- --plain, before _ready. KEPT: the ground (near
## tiles, brick overlay, behind faces, deep tier, far tier), the cells' sky
## light, breaking (guns, pickaxes, blocks), the collapse and its pieces,
## the HUD. OFF: trees, grass and pebbles, water and the sea, creatures,
## farming, wiring, chests, dropped items, stamped buildings and towns,
## survival, day and night (the sun held at noon) and the sun's shadows.
## Its saves are its own (user://dev/mine_plain/), never the player's world.
## Every --gate runs here too: terrain_plain.tscn -- --gate=multibreak.
var plain := false
var spawn_xz := Vector2.ZERO

var _mat: ShaderMaterial = null
var _brick_mat: ShaderMaterial = null
var _streamer: TerrainStreamer = null
var _far: TerrainCoarse = null
var _far_next: TerrainCoarse = null
## -- --far-smooth=N / --far-blocky (N, 0), else -1: the plain far rings.
var _far_smooth_arg := -1
var _trees: TerrainTrees = null
const TREE_NEAR_M := 25.0
## The full-detail tiles round the spawn that loading waits for.
const SETTLE_TILES := 4
## The band the tree cards dither in over, before their reach.
const TREE_FADE_M := 30.0
## The underground under the surface tiles (Docs/MineWorld.md 16).
var _deep: TerrainDeep = null
## The floating islands, a piece a tile (Docs/TerrainGen2.md 18), streamed
## further out than the ground's detailed tiles. Null with
## `-- --no-island-pieces` (the islands then in the ground's tiles, as before).
var _islands: TerrainIslands = null
## Islands past the near pieces, and every island's sun shadow
## (TerrainGen2.md 23). `-- --no-far-islands`: none (A/B).
var _far_islands: TerrainFarIslands = null
var _rig: LightRig = null

var walker: PlanetWalker
var cam: PlayerCamera
var pawn: Pawn
var player: PlayerController
var gun: GunController
var view: PlayerView
var kit: PlayerKit
var on_foot := true

var _time := 0.30           ## of a day: 0 midnight, 0.25 sunrise, 0.5 noon
var _hud: Label = null
var _hud_layer: CanvasLayer = null
## The metrics panel (F4; scripts/render/metrics_panel.gd).
var _metrics: MetricsPanel = null
var _show_readout := true
var _hud_in := 0.0
var _frame_ms := 0.0
var _menu: Control = null
var _menu_layer: CanvasLayer = null
var _menu_prev_mouse := Input.MOUSE_MODE_VISIBLE
var builder: Node3D = null
var debris: Node3D = null
## The ground coming down where an edit leaves it hanging (ground_collapse.gd,
## Docs/TerrainCollapse.md).
var collapse: Collapse = null
## Water and lava (mine_water.gd, Docs/MineWater.md).
var water: Node3D = null
## Shots waiting for their brick: [task id, holder, origin]. Which brick a
## shot breaks takes a tile's sample and packing, ~10 ms -- a worker's job
## (Docs/WhereWorkRuns.md); the main thread only clears the cells it found.
var _break_jobs: Array = []
const MAX_BREAK_JOBS := 12
## A shot's (and the pickaxe's) brick found on the main thread, in its own
## frame, from the live cells (Docs/HandoffEditCells.md step 3); `-- --find-
## on-worker` = the old worker job (A/B).
var find_on_main := not ("--find-on-worker" in OS.get_cmdline_user_args())
## Shots that found their brick on the main thread, and their worst ms.
var main_finds := 0
var main_find_worst_ms := 0.0
## --gate=breaklag: each shot's time and when its brick was found and cleared.
var break_log: Array = []
var _menu_cam_captured := false
## The inventory screen (Docs/Inventory.md 4, stage 3) and its layer, or null.
var _inv_screen: InventoryScreen = null
var _inv_layer: CanvasLayer = null
var _inv_cam_captured := false
var _inv_prev_mouse := Input.MOUSE_MODE_VISIBLE
var _inv_walker_frozen := false
## Chests and the items lying in the world (Docs/Inventory.md 4, stage 5).
var chests: MineChests = null
## Cable tiles, levers, lamps (Docs/MineWiring.md).
var wiring: MineWiring = null
var buildings_far: MineBuildingsFar = null
var drops: DroppedItems = null
## Farming (Docs/MineFarming.md): tilled plots, crops on the world clock.
var farming: MineFarming = null
## Creatures: a zombie, pigs, fences' reason to be (Docs/MineCreatures.md).
var mobs: MineMobs = null
## Health, death, coming back (Docs/MineCreatures.md 11).
var survival_rules: MineSurvival = null
## THE WORLD CLOCK (Docs/MineFarming.md 4): seconds played in this world,
## saved with it (the world file's "time"). The sky's hour is its day part;
## crops grow by it. Runs only while the world is open.
var world_time := 0.30 * DAY_SECONDS
var _time_saved := 0.0
## The look line over the hotbar: the plot or crop looked at.
var _farm_label: Label = null
## --gate=farm's runner, held while it runs (a RefCounted).
var _farm_gate: RefCounted = null
## What is in the hands: the selected slot, a gun or not (Docs/Inventory.md 10).
var hands: MineHands = null
## Sky light on collapse pieces, drops and chests (Docs/MineWorld.md 19);
## null with --no-sky-light.
var sky_lit: MineSkyLit = null
## THE BRICK OVERLAY (Docs/BrickOverlay.md): real bevelled bricks over the
## flat ground near the eye. On with World view's Real brick edges near you
## (WorldView "chamfer"; off: the flat ground alone).
var bricks: TerrainBricks = null
var _overlay_on := false

## Saving the world's changes (Docs/MineWorld.md 9): one file per seed and
## generator settings, under UserPaths.SAVES (a scripted pass: user://dev/).
const SAVE_MAGIC := "BCME"
## The edits by region (Docs/MineWorld.md 9): `<save>.regions/r_<rx>_<rz>.edits`,
## zstd, REGION_MAGIC, format, field version, rx, rz, count, the 13-byte records.
const REGION_MAGIC := "BCMR"
const REGION_FORMAT := 1
## A one-file save was loaded: the next save writes every region and drops it.
var _migrate_old := false
## The main thread's part of the last save, ms (the readout; --gate=save).
var last_save_ms := 0.0


static func _regions_dir(edits_path: String) -> String:
	return edits_path.get_basename() + ".regions"


func path_for_regions() -> String:
	return save_path()


## A folder and the files in it (a save's region folder).
static func _remove_dir(dir_path: String) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(dir_path)
const SAVE_FORMAT := 1
const AUTOSAVE_SECONDS := 30.0
var _edits_dirty := false
var _save_task := -1
var _save_in := AUTOSAVE_SECONDS
var _save_status := ""
## A/B for the edit hitch: `-- --sync-far` re-bakes the far tier the old,
## waiting way after every edit.
var _sync_far := false
## Edits gathered and handed to the tiers at most every REFRESH_EVERY: a
## rifle's shots each marked tiles stale while their re-bake was in flight,
## and every one of them was baked and swapped in again. `-- --no-coalesce`
## hands each edit over at once (the A/B).
##
## 0 now (2026-11-21, --gate=breaklag): every edit is handed over the frame
## it lands, and the edits of one frame still make one bake a tile (the
## streamer starts its bakes once a frame). Bakes of one tile may overlap
## (TerrainStreamer's edit generations: the newest that lands is shown), so
## nothing is stale any more; at 0.1 s the second and third of three bricks
## broken at once waited a tenth of a second before their tiles were marked.
const REFRESH_EVERY := 0.0
var _coalesce := true
var _pending_tiles := Rect2i()
var _refresh_in := 0.0
## BLOCK LIGHT (Docs/MineWorld.md 18): the tiles the water says lava lit or
## went dark round (BrickFluid.take's "lava_light") -> Vector2i(first, last
## plate), rebaked at most every LAVA_RELIGHT_EVERY: running lava changes
## cells twice a second.
const LAVA_RELIGHT_EVERY := 0.5
var _lava_relight := {}
var _lava_relight_in := 0.0
var lava_relit_tiles := 0
var _gen_ms := 0.0
## Engine start to this world's _ready, ms (--gate=load).
var _ready_at_ms := 0
var _reanchors := 0
var _last_reanchor_ms := 0.0
var _reanchor_parts := ""
var _gate := false
var _water_gate := false
var _biome_names: PackedStringArray
var _tree_chance: Array[float] = []
var _tree_variants: Array = []


func _ready() -> void:
	_ready_at_ms = Time.get_ticks_msec()
	# LB is the hotbar and B fly here: the grapple's and melee's pad buttons
	# are muted (their keys still work; Docs/Controller.md 7).
	InputDefaults.pad_muted = [&"grapple", &"melee"] as Array[StringName]
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--gate"):
			_gate = true
		if arg == "--gate=water":
			_water_gate = true
	# The shader-instance buffer's users every 10 s (InstanceCensus).
	if "--census" in OS.get_cmdline_user_args():
		var census := Timer.new()
		census.wait_time = 10.0
		census.autostart = true
		census.timeout.connect(func() -> void:
				print(InstanceCensus.report(get_tree().root, TerrainTile._mmi_pool)))
		add_child(census)
	_sync_far = "--sync-far" in OS.get_cmdline_user_args()
	_coalesce = not "--no-coalesce" in OS.get_cmdline_user_args()
	warm_light_on = not "--no-warm-light" in OS.get_cmdline_user_args()
	# A cave edit names no surface tile it is wholly under
	# (Docs/HandoffEditCells.md 7); `-- --deep-names-tiles`: as before.
	BrickTerrain.set_below_floor_unnamed(not "--deep-names-tiles" in OS.get_cmdline_user_args())
	if "--edit-batch" in OS.get_cmdline_user_args():
		edit_batch = true
	if "--no-edit-batch" in OS.get_cmdline_user_args():
		edit_batch = false
	if "--fast-pick" in OS.get_cmdline_user_args():
		TerrainBricks.pick_fast = true
	if "--old-pick" in OS.get_cmdline_user_args():
		TerrainBricks.pick_fast = false
	if "--wiring-scan-check" in OS.get_cmdline_user_args():
		WiringLinks.check_scan = true
	if _gate:
		# A pass starts from the world as generated: last run's test saves go.
		# The brick calibration stays: it is made from the generator alone
		# (kept or made, the same bricks; Docs/TerrainRegions.md 13.2), and a
		# gate run after the first must find it as a player's world does.
		var old := DirAccess.open(_save_dir())
		if old != null:
			for f in old.get_files():
				if not f.ends_with(".bricks"):
					old.remove(f)
			for sub in old.get_directories():
				_remove_dir(_save_dir().path_join(sub))
		# ... and its character: the pass starts from the starting kit.
		if FileAccess.file_exists(GATE_CHARACTER):
			DirAccess.remove_absolute(GATE_CHARACTER)
	if _gate:
		PlayerCamera.hands_off = true
		var tw := get_node_or_null(^"/root/TestWindow")
		if tw != null:
			tw.use_default_settings()
	# Flat ground: a planet left behind by another scene must not pull here.
	Gravity.planet = null
	# Blocky brick ground, the way the Minecraft look wants it.
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_slope_pieces(false)
	# Slope pieces in front of one-course steps, their own faded layer
	# (Docs/TerrainRegions.md 14); -- --no-edge-slopes for an A/B.
	BrickTerrain.set_edge_slopes(not "--no-edge-slopes" in OS.get_cmdline_user_args())
	# Calm ground (Docs/TerrainGen2.md 31): slopes, tiles, rocks and tufts by
	# the place; -- --busy-ground for the old rolls a piece.
	BrickTerrain.set_calm_ground(not "--busy-ground" in OS.get_cmdline_user_args())
	# The ramp test (Docs/TerrainRegions.md 14.13): the surface's slopes follow
	# the land, every step a ramp; -- --ramps, off without it. Drawn only.
	BrickTerrain.set_ramps("--ramps" in OS.get_cmdline_user_args())
	TerrainTile.ramps_enabled = not "--no-ramps" in OS.get_cmdline_user_args()
	# The top course laid on the ground's bond, so it sits staggered on the
	# courses under it like real LEGO (Docs/TerrainBond.md).
	BrickTerrain.set_bond_top(true)
	# Far blocks: the first ring blocky and brick-exact, every ring past it
	# PLAIN -- a smooth sheet from the columns' noise, no tiles, no course
	# terraces or ramps (the user, 2026-12-21; Docs/TerrainGen2.md 22). The
	# threshold follows Distant Ground Detail (_new_far). -- --far-smooth=N:
	# the old smooth-from-step-N instead (0: blocky at every ring);
	# -- --far-blocky: blocky at every ring, as before.
	_far_smooth_arg = -1
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--far-smooth="):
			_far_smooth_arg = maxi(int(arg.get_slice("=", 1)), 0)
		elif arg == "--far-blocky":
			_far_smooth_arg = 0
	BrickTerrain.set_coarse_plain(_far_smooth_arg < 0)
	BrickTerrain.set_coarse_smooth_step(_far_smooth_arg if _far_smooth_arg >= 0 else 0)
	# The sun moves, so nothing bakes it into the ground (set_sun_direction
	# zero); the detail tiles cast into the shadow map instead.
	BrickTerrain.set_sun_direction(Vector3.ZERO)
	# Light in the cells (Docs/MineWorld.md 18): the bake spreads the sky's
	# light into caves and the ground's shader draws it per pixel.
	BrickTerrain.set_sky_light(_sky_light_on)
	# One static body a 16 x 16-stud collider region, not one a tile: an edit
	# rebuilds only the regions whose boxes changed (Docs/HandoffEditCells.md
	# step 1). `-- --collider-region=N`: 8, 16, or 32 (one body a tile, A/B).
	var coll_r := 16
	for arg in OS.get_cmdline_user_args():
		# Crews of bake helpers (5g): 2, or 1 as before (A/B).
		if arg.begins_with("--bake-crews="):
			BrickTerrain.set_bake_crews(int(arg.get_slice("=", 1)))
		if arg.begins_with("--collider-region="):
			coll_r = int(arg.get_slice("=", 1))
	BrickTerrain.set_collider_region(coll_r)
	# The bake by region: the pattern library's squares, those round the eye
	# kept and baked again only where what they read changed (Docs/
	# HandoffEditCells.md 5a). `-- --mesh-region=0`: the whole tile (A/B).
	var mesh_r := 16
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--mesh-region="):
			mesh_r = int(arg.get_slice("=", 1))
	BrickTerrain.set_mesh_region(mesh_r)
	# The deep sections the same way (Docs/HandoffEditCells.md 7): regions
	# kept round the eye. `-- --sec-region=0`: the whole section (A/B).
	var sec_r := 16
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--sec-region="):
			sec_r = int(arg.get_slice("=", 1))
	BrickTerrain.set_section_region(sec_r)
	# Height bands (an edit bakes its band again): off -- not faster in the
	# bench's cave or the handover gate's cave shots (Docs/HandoffEditCells.md
	# 7). `-- --sec-band=16` to try them.
	var sec_band := 0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--sec-band="):
			sec_band = int(arg.get_slice("=", 1))
	BrickTerrain.set_section_band(sec_band)

	_rig = LightRig.new()
	_rig.build_day(self, Vector3(-40, -30, 0), LightRig.SUN_ENERGY, DRY_AMBIENT)
	_rig.sun.directional_shadow_max_distance = SUN_SHADOW_M
	# Two cascades, the first 12 m (a tenth): fine shadows round the player,
	# the rest soft. Four cost 1.1-1.4 ms more of GPU for cascades nobody
	# could tell apart (--gate=gpu, 2026-11-20, Docs/MineWorld.md 17).
	_rig.sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_rig.sun.directional_shadow_split_1 = 0.1
	_mat = TerrainTile.ground_material(-_rig.sun.global_transform.basis.z, _sky_light_on)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--sky-debug="):
			_mat.set_shader_parameter("sky_debug", int(a.get_slice("=", 1)))
	_brick_mat = ShaderMaterial.new()
	# No rim: the engine's takes no notice of shadows (Docs/Lighting.md 10).
	_brick_mat.set_shader_parameter("surface_rim", 0.0)
	_brick_mat.shader = load("res://shaders/brick.gdshader")
	WeatherFx.register(_brick_mat)
	if _sky_light_on:
		sky_lit = MineSkyLit.new()
		sky_lit.name = "SkyLit"
		add_child(sky_lit)
		sky_lit.setup(self)
	_build_hud()
	builder = Builder.new()
	builder.name = "Builder"
	add_child(builder)
	builder.setup(self, _hud_layer)
	builder.inv.changed.connect(_on_inventory_changed)
	drops = DroppedItems.new()
	drops.name = "DroppedItems"
	add_child(drops)
	drops.setup(self, builder.inv)
	drops.sky = sky_lit
	chests = MineChests.new()
	chests.name = "Chests"
	add_child(chests)
	chests.setup(self, builder.inv, drops)
	chests.sky = sky_lit
	wiring = MineWiring.new()
	wiring.name = "Wiring"
	add_child(wiring)
	wiring.setup(self, drops)
	# Stamped buildings' far facades (Docs/TerrainBuildings.md 7).
	buildings_far = MineBuildingsFar.new()
	buildings_far.name = "BuildingsFar"
	add_child(buildings_far)
	buildings_far.setup(self)
	wiring.set_hud(_hud_layer)
	# Puzzles (Docs/MinePuzzles.md 2.6): a locked chest opens while something
	# powered touches it; the seal says why a shot or a pickaxe did nothing.
	chests.lock_fn = func(key: String) -> bool:
		var b: Vector3i = chests.chests[key].block
		var lo := chests.lo_cell(b)
		return not PuzzleSites.powered_beside(wiring, lo,
				lo + Vector3i(MineChests.STUDS - 1, MineChests.PLATES - 1, MineChests.STUDS - 1))
	var said := [0]
	PuzzleSites.on_refuse = func() -> void:
		if Time.get_ticks_msec() - said[0] > 1500:
			said[0] = Time.get_ticks_msec()
			PuzzleSites.say(wiring, "[sealed -- solve the puzzle first]")
	farming = MineFarming.new()
	farming.name = "Farming"
	add_child(farming)
	farming.setup(self)
	mobs = MineMobs.new()
	add_child(mobs)
	mobs.setup(self)
	survival_rules = MineSurvival.new()
	add_child(survival_rules)
	survival_rules.setup(self)
	_build_item_icons()
	debris = Debris.new()
	debris.name = "Debris"
	add_child(debris)
	collapse = Collapse.new()
	collapse.name = "Collapse"
	add_child(collapse)
	collapse.setup(self, _brick_mat)
	# A piece coming to rest changes what a save holds.
	collapse.pieces.ground_changed.connect(func(_box: AABB) -> void: _edits_dirty = true)
	water = Water.new()
	water.name = "Water"
	add_child(water)
	water.setup(self)

	# The game starts in the Smooth world (the user, 2027-01-01; Docs/
	# TerrainGen2.md 32). A gate, and the plain scene, keep Default: their
	# places and numbers are that ground's. `-- --preset=<name>`: another.
	var start := Presets.load_settings(ContentPacks.resolve(
			"worldgen/default.json" if _gate or plain else "worldgen/smooth.json"))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--preset="):
			for p in Presets.list():
				if str(p.name).to_lower() == arg.split("=")[1].to_lower():
					start = Presets.load_settings(p.path)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			start["seed"] = int(arg.split("=")[1])
	if plain:
		start["towns"] = false
		start["temples"] = false
		_plain_setup()
	# How the world is drawn (Docs/MineWorld.md 22): the player's, or the
	# defaults for a gate; the old world settings seed it the first time.
	WorldView.load_for(_gate, start)
	# -- --ground-off: Distant Ground Off for this run (in memory, never saved).
	if "--ground-off" in OS.get_cmdline_user_args():
		WorldView.values["far_detail"] = 3
	# -- --sun-shadows=0..2: the Sun shadows choice for this run (in memory).
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--sun-shadows="):
			WorldView.values["sun_shadows"] = clampi(int(arg.get_slice("=", 1)), 0, 2)
	generate(start)
	if _gate:
		if _water_gate:
			_run_water_gate()
		elif "--gate=sea" in OS.get_cmdline_user_args():
			_run_sea_gate()
		elif "--gate=load" in OS.get_cmdline_user_args():
			_run_load_gate()
		elif "--gate=ocean" in OS.get_cmdline_user_args():
			_run_ocean_gate()
		elif "--gate=gen" in OS.get_cmdline_user_args():
			_run_gen_gate()
		elif "--gate=menu" in OS.get_cmdline_user_args():
			_run_menu_gate()
		elif "--gate=farm" in OS.get_cmdline_user_args():
			# Farming (Docs/MineFarming.md): scripts/farming/farm_gate.gd.
			_farm_gate = preload("res://scripts/farming/farm_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=mobs" in OS.get_cmdline_user_args():
			# Creatures (Docs/MineCreatures.md): scripts/mobs/mobs_gate.gd.
			_farm_gate = preload("res://scripts/mobs/mobs_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=wiring" in OS.get_cmdline_user_args():
			# Wiring (Docs/MineWiring.md): scripts/wiring/wiring_gate.gd.
			_farm_gate = preload("res://scripts/wiring/wiring_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=kinetic" in OS.get_cmdline_user_args():
			# Kinetics (Docs/MineKinetics.md): scripts/kinetics/kinetics_gate.gd.
			_farm_gate = preload("res://scripts/kinetics/kinetics_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=puzzles" in OS.get_cmdline_user_args():
			# Puzzles (Docs/MinePuzzles.md): scripts/puzzles/puzzles_gate.gd.
			_farm_gate = preload("res://scripts/puzzles/puzzles_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=inventory" in OS.get_cmdline_user_args():
			_run_inventory_gate()
		elif "--gate=pbrwood" in OS.get_cmdline_user_args():
			_run_pbrwood_gate()
		elif "--gate=cliff" in OS.get_cmdline_user_args():
			# A cliff face's picture (Docs/TerrainRegions.md 15.10).
			_farm_gate = preload("res://tools/shots/cliff_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=ramps" in OS.get_cmdline_user_args():
			# One hillside, for ramps on and off (Docs/TerrainRegions.md 14.13).
			_farm_gate = preload("res://tools/shots/ramps_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=light" in OS.get_cmdline_user_args():
			# The daylight, one thing changed at a time (Docs/Lighting.md 14).
			_farm_gate = preload("res://tools/shots/light_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=caves" in OS.get_cmdline_user_args():
			# Caves: how wide, how tall, pictures (Docs/TerrainGen2.md 35).
			_farm_gate = preload("res://tools/shots/caves_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=looks" in OS.get_cmdline_user_args():
			# The picture options side by side (Docs/RenderPlan.md 9).
			_farm_gate = preload("res://tools/shots/looks_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=held" in OS.get_cmdline_user_args():
			# What is held in first person (Docs/Inventory.md 17).
			_farm_gate = preload("res://tools/shots/held_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=bigfall" in OS.get_cmdline_user_args():
			# Where a big fall's frames go (Docs/HandoffExportPerf.md 3.5).
			_farm_gate = preload("res://tools/shots/big_fall_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=studshadow" in OS.get_cmdline_user_args():
			# The studs' painted shadows (Docs/HandoffVoxelDigPerf.md 6).
			_farm_gate = preload("res://tools/shots/stud_shadow_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=tgen" in OS.get_cmdline_user_args():
			# The generated land's pictures (Docs/TerrainGen2.md).
			_farm_gate = preload("res://tools/shots/tgen_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=shapes" in OS.get_cmdline_user_args():
			_farm_gate = preload("res://tools/shots/shapes_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=design" in OS.get_cmdline_user_args():
			# The world designer (Docs/WorldDesigner.md).
			_farm_gate = preload("res://tools/shots/design_gate.gd").new()
			_farm_gate.run(self)
		elif "--gate=look" in OS.get_cmdline_user_args():
			_run_look_gate()
		elif "--gate=cave" in OS.get_cmdline_user_args():
			_run_cave_gate()
		elif "--gate=collapse" in OS.get_cmdline_user_args():
			_run_collapse_gate()
		elif "--gate=flight" in OS.get_cmdline_user_args():
			_run_flight_gate()
		elif "--gate=spawn" in OS.get_cmdline_user_args():
			_run_spawn_gate()
		elif "--gate=stop" in OS.get_cmdline_user_args():
			_run_stop_gate()
		elif "--gate=breakwater" in OS.get_cmdline_user_args():
			_run_breakwater_gate()
		elif "--gate=gpu" in OS.get_cmdline_user_args():
			_run_gpu_gate()
		elif "--gate=breaklag" in OS.get_cmdline_user_args():
			_run_breaklag_gate()
		elif "--gate=mega" in OS.get_cmdline_user_args():
			_run_mega_gate()
		elif "--gate=multibreak" in OS.get_cmdline_user_args():
			_run_multibreak_gate()
		elif "--gate=cpu" in OS.get_cmdline_user_args():
			_run_cpu_gate()
		elif "--gate=shift" in OS.get_cmdline_user_args():
			_run_shift_gate()
		elif "--gate=deep" in OS.get_cmdline_user_args():
			_run_deep_gate()
		elif "--gate=entrance" in OS.get_cmdline_user_args():
			_run_entrance_gate()
		elif "--gate=details" in OS.get_cmdline_user_args():
			_run_details_gate()
		elif "--gate=mouth" in OS.get_cmdline_user_args():
			_run_mouth_gate()
		elif "--gate=handover" in OS.get_cmdline_user_args():
			_run_handover_gate()
		elif "--gate=skylit" in OS.get_cmdline_user_args():
			_run_skylit_gate()
		elif "--gate=seams" in OS.get_cmdline_user_args():
			_run_seams_gate()
		elif "--gate=view" in OS.get_cmdline_user_args():
			_run_view_gate()
		elif "--gate=slits" in OS.get_cmdline_user_args():
			_run_slits_gate()
		elif "--gate=bricks" in OS.get_cmdline_user_args():
			_run_bricks_gate()
		elif "--gate=buildings" in OS.get_cmdline_user_args():
			_run_buildings_gate()
		elif "--gate=mem" in OS.get_cmdline_user_args():
			# Where the memory goes (Docs/TerrainRegions.md 2, A0).
			set_meta(&"mem_probe", load("res://tools/probes/terrain_mem_probe.gd").new())
			get_meta(&"mem_probe").run(self)
		else:
			_run_gate()


func _exit_tree() -> void:
	InputDefaults.pad_muted = [] as Array[StringName]
	# A worker still in BrickTerrain at quit crashed the engine (TerrainStreamer).
	if _warm_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_warm_task)
		_warm_task = -1
	# The currents' generator warm-ups too, before the params are reset below.
	GenWarm.finish()
	save_edits(true)
	for old in _far_dying:
		if is_instance_valid(old):
			old.free()
	_far_dying.clear()
	TerrainCoarse._graveyard.clear()
	# Every other scene expects the classic field.
	_teardown()
	BrickTerrain.set_generator(0)
	MineBuildings.set_design({})
	PuzzleTemple.set_design({})
	DungeonWorld.set_design({})
	BrickTerrain.set_deep_tier(false)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_coarse_smooth_step(8)
	BrickTerrain.set_coarse_plain(false)
	BrickTerrain.set_bond_top(false)
	BrickTerrain.set_world_slopes(true)
	BrickTerrain.set_green_patches(0.0)
	BrickTerrain.set_sky_light(false)
	BrickTerrain.set_behind_faces(false)
	BrickTerrain.set_collider_region(0)
	BrickTerrain.set_mesh_region(0)
	BrickTerrain.set_section_region(0)
	BrickTerrain.set_section_band(0)


# ---------------------------------------------------------------------------
# Generating

## A new world from `s` (Presets.complete's shape): everything that was baked
## from the old field goes first, so no worker is reading the params while
## they change.
func generate(s: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	# The world being left keeps its changes: saved under ITS settings.
	if not settings.is_empty():
		save_edits(true)
	settings = s.duplicate(true)
	_open_design()
	if waypoints != null:
		waypoints._left = 0.0   # the new world's structures at the next look
	_teardown()
	if mobs != null:
		mobs.reset()
	_pending_tiles = Rect2i()
	_pending_light.clear()
	_pending_cut.clear()
	_reanchors = 0
	_last_reanchor_ms = 0.0
	collapse.reset()
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(settings.seed))
	BrickTerrain.set_generator(1)
	# Surface tiles stop at their floor; the deep tier draws under it
	# (Docs/MineWorld.md 16).
	BrickTerrain.set_deep_tier(true)
	# The floor a 5 m skin under the tile's lowest surface: the caves under it
	# are the deep tier's (Docs/TerrainVisibility.md A1). `-- --skin=<m>`:
	# another depth; 0, down to the deepest cave as before (A/B).
	var skin := 5.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--skin="):
			skin = float(a.get_slice("=", 1))
	BrickTerrain.set_skin_depth(skin)
	# Off (Docs/TerrainVisibility.md 6, A/B of 2026-12-13): a surface tile's
	# cave faces more than 3 bricks under their column's top drawn apart
	# (B1) gave no gain on the walk -- same GPU, same triangles -- and cave
	# sight hides deep sections, never surface tiles' parts: 185 extra meshes
	# for nothing. `-- --under=1.26` turns it on (for B2, if ever built).
	var under := 0.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--under="):
			under = float(a.get_slice("=", 1))
	BrickTerrain.set_under_split(under)
	# Islands as their own piece (Docs/TerrainGen2.md 18): the ground tiles
	# stop under them, TerrainIslands bakes them apart and draws them further
	# out. `-- --no-island-pieces`: in the ground's tiles as before (A/B).
	BrickTerrain.set_island_pieces(not ("--no-island-pieces" in OS.get_cmdline_user_args()))
	BrickTerrain.reset_gen_params()
	# `-- --gen-set=key=value,key=value`: generator settings over the world's
	# for one run (A/Bs: river_area_km2=0.5,river_tie=false). A gate's world
	# is not saved, so they do not stick.
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--gen-set="):
			for kv in a.trim_prefix("--gen-set=").split(","):
				var k := kv.get_slice("=", 0)
				var v := kv.get_slice("=", 1)
				@warning_ignore("incompatible_ternary")
				settings.gen[k] = (v == "true") if v in ["true", "false"] else float(v)
			print("[mine] gen-set %s" % a.trim_prefix("--gen-set="))
	# A world made before the walkable tunnels (Docs/TerrainGen2.md 30) saved
	# its tunnels' size but not their squash and pinch: its caves as made
	# (the old 1.4 and 0.5), so its digs and builds still meet them.
	if settings.gen.has("spaghetti_size_m") and not settings.gen.has("spaghetti_squash"):
		settings.gen["spaghetti_squash"] = 1.4
		settings.gen["spaghetti_pinch"] = 0.5
	BrickTerrain.set_gen_params(settings.gen)
	BrickTerrain.set_world_slopes(bool(settings.get("slopes", true)))
	# `-- --patches=0.8`: the grass's drifts of colour for one run (A/B).
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--patches="):
			settings["patches"] = float(a.get_slice("=", 1))
	BrickTerrain.set_green_patches(float(settings.get("patches", 0.0)))
	# What the player drew over it (Docs/WorldDesigner.md), before any column.
	BrickTerrain.set_design(settings.design)
	if boats == null:
		boats = MineBoats.new()
		boats.name = "Boats"
		add_child(boats)
	if hall_lights == null:
		hall_lights = preload("res://scripts/terrain/hall_lights.gd").new()
		hall_lights.name = "HallLights"
		add_child(hall_lights)
	hall_lights.open(settings.design)
	boats.open(self, settings.design, save_path().get_basename() + ".boats")
	MineBuildings.set_design(settings.design.towns)
	PuzzleTemple.set_design(settings.design.temples)
	DungeonWorld.set_design(settings.design.dungeons)
	if waypoints != null:
		waypoints._dungeons.clear()
	# The ground's brick fill (Docs/TerrainRegions.md 11). Stage B: held, not
	# drawn yet; region_fit_probe reads the same settings.
	var fill: Dictionary = settings.get("bricks", Presets.DEFAULT_BRICKS)
	fill = fill.merged(Presets.fit_top_flag(), true)
	# The fill's calibration kept with the world (Docs/TerrainRegions.md 13.2):
	# ~1.5 s the first time a world is made, none after.
	var kept := _load_brick_calibration(fill)
	TerrainFit.configure(fill if kept.is_empty() else fill.merged({"calibrated": kept}, true))
	# The game's ground bricks from the pattern library (Docs/TerrainRegions.md
	# 13): the preset's "fitted", or --fitted for a gate. Off: the old pattern.
	TerrainFit.set_enabled(bool(fill.get("fitted", false)) or "--fitted" in OS.get_cmdline_user_args())
	_save_brick_calibration(fill)
	# Before anything bakes: the tiles are made from the field WITH them.
	# Broken detail pieces (Docs/TerrainRegions.md 14.4), before any tile.
	_load_details()
	var loaded := _load_edits()
	_load_pieces()
	_load_placed()
	_load_inventory()
	var plots := farming.load_world(_regions_dir(path_for_regions())) if farming != null else 0
	# A one-file save to move to regions: the first save writes them all.
	_edits_dirty = _migrate_old
	_save_status = "%d changes loaded" % loaded if loaded > 0 else "new world"
	if plots > 0:
		_save_status += ", %d farm plots" % plots
	var sea := float(settings.gen.get("sea_m", 20.0))
	# The sea line is where trees stop; the water snaps it to a course below.
	BrickWave.set_sea_level(sea)
	_biome_names = BrickTerrain.biome_names()
	_cache_tree_rules()

	var sp = settings.get("spawn", null)
	var want := Vector2i.ZERO
	if sp is Array and (sp as Array).size() == 2:
		want = Vector2i(int(sp[0]), int(sp[1]))
	var cell := _find_spawn(want)
	if _walk_to.is_finite():   # the designer's Walk here: laid out round that place
		cell = Vector2i(floori(_walk_to.x / 0.35), floori(_walk_to.z / 0.35))
	# The sea is water unless the settings say not (Docs/MineWater.md 9); its
	# first shore field round the spawn.
	water.reset_world(sea, int(WorldView.get_value("detail_tiles")),
			bool(settings.gen.get("water", true)), float(settings.gen.get("wave_scale", 1.0)), cell)
	# The water's meshes carry each vertex's sky light (COLOR.b): a cave pool
	# as dark as its cave (MineWorld.md 19).
	water._water_mat.set_shader_parameter("sky_light", _sky_light_on)
	# The water's own changes, after the ground's (it reads its solids).
	var fluid_cells := _load_fluid()
	_fluid_saved_at = BrickFluid.change_count()
	if fluid_cells > 0:
		_save_status += ", %d water cells" % fluid_cells
	var stud := BrickWorld.get_stud_metres()
	spawn_xz = Vector2((cell.x + 0.5) * stud, (cell.y + 0.5) * stud)
	var feet := Vector3(spawn_xz.x, _ground_m(cell.x, cell.y) + 0.05, spawn_xz.y)

	var near := int(WorldView.get_value("detail_tiles"))
	# Real bevels near the camera (Chamfered brick edges): the brick overlay.
	_overlay_on = bool(WorldView.get_value("chamfer"))
	# -- --no-overlay-facing: the overlay keeps bricks turned away (A/B).
	BrickTerrain.set_overlay_facing(not "--no-overlay-facing" in OS.get_cmdline_user_args())
	TerrainCoarse.detail = mini(int(WorldView.get_value("far_detail")), 2)
	TerrainTile.detail_scale = TerrainTile.DETAIL_SCALES[int(WorldView.get_value("ground_detail"))]
	_apply_cave_light()
	# The solid behind the overlay's bricks, baked inside the ground, so a
	# shot brick's hole shows real bricks the frame it is hit
	# (Docs/BrickOverlay.md 6b); `-- --no-behind` = the stand-in box instead.
	BrickTerrain.set_behind_faces(_overlay_on and not ("--no-behind" in OS.get_cmdline_user_args()))
	# ...only on tiles within BEHIND_REACH_M of the eye (the overlay's reach
	# and a margin for the bake as you walk in), not 2 tiles round its tile:
	# a 20 m shot's tile baked faces nobody could see (Docs/HandoffEditCells.md
	# 5d). `-- --behind-ring`: the ring, for A/B.
	var behind_reach := 0 if "--behind-ring" in OS.get_cmdline_user_args() \
			else ceili(BEHIND_REACH_M / BrickWorld.get_stud_metres())
	BrickTerrain.set_behind_reach(behind_reach)
	if bricks == null:
		bricks = TerrainBricks.new()
		bricks.name = "Bricks"
		add_child(bricks)
		bricks.setup(self, _mat, _sky_light_on)
	bricks.set_enabled(_overlay_on)
	_streamer = TerrainStreamer.new()
	_streamer.name = "Streamer"
	# Loading waits for the nearest SETTLE_TILES only; the rest of the
	# full-detail ground fills in as the game runs (8 tiles waited for was
	# 5.4 s of loading instead of 1.6, 2026-12-22). The far ground shows there
	# until then.
	_streamer.near_radius = mini(near, SETTLE_TILES)
	_streamer.keep_radius = near + 2
	# Hills hide what is behind them (TerrainVisibility.md 8, B3):
	# `-- --occlusion` (A/B while measured).
	if "--occlusion" in OS.get_cmdline_user_args():
		_streamer.occluders = true
		get_viewport().use_occlusion_culling = true
	_streamer.world_half = 1 << 20
	# The ground's sun shadows (_apply_ground_shadows); underground the sun
	# fades instead (the cells' sky light).
	_streamer.shadow_radius = 99 if _ground_shadows() else -1
	# Grass and pebbles only on tiles whose centre can come within their
	# draw range (TerrainTile.SCATTER_RANGE + RANGE_FADE): the outer ring of
	# the near square made scatter nobody could see.
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	_streamer.scatter_radius = -2 if plain else floori((TerrainTile.SCATTER_RANGE + TerrainTile.RANGE_FADE) / tile_m)
	print("[mine] scatter on tiles within %d of the camera's (%.1f m tiles, drawn to %.0f m)" % [
			_streamer.scatter_radius, tile_m, TerrainTile.SCATTER_RANGE + TerrainTile.RANGE_FADE])
	# The detail layer: its own ring, made from a queue a budget a frame,
	# none while fast (Docs/TerrainRegions.md 14.12). `-- --detail-old`: made
	# where asked, on every scatter tile, the way before (A/B).
	_detail_old = "--detail-old" in OS.get_cmdline_user_args()
	TerrainTile.detail_queue_on = not _detail_old
	_streamer.detail_radius = -2 if plain else _detail_radius()
	print("[mine] ground detail on tiles within %d of the camera's%s" % [_streamer.detail_radius,
			" (old way)" if _detail_old else ""])
	# Its overlay is this world's own (`bricks`: deep sections too, shots).
	_streamer.auto_overlay = false
	_streamer.overlay = bricks   # picked again when an edit's bake lands late (5d)
	# An edit's rebuild goes into the tile drawn, on screen in one frame, no
	# new node (Docs/HandoffEditCells.md 5b). `-- --swap-nodes`: the old way
	# (a new hidden tile swapped with the old one), for A/B.
	_streamer.in_place = not ("--swap-nodes" in OS.get_cmdline_user_args())
	_streamer.batch_coupled = "--batch-coupled" in OS.get_cmdline_user_args()
	# Tiles whose light alone changed are relit, not baked (5c). `-- --no-
	# light-only`: baked whole as before, for A/B.
	_streamer.light_only = _streamer.in_place and not ("--no-light-only" in OS.get_cmdline_user_args())
	# An edge region's reads past its tile by block serials, the old way
	# (`-- --edge-serials`, A/B): else the cells it read, and the cell log.
	BrickTerrain.set_edge_serials("--edge-serials" in OS.get_cmdline_user_args())
	# A kept region's behind walks: checked by the cells they stepped through
	# (`-- --walk-box`, A/B: every behind cell in their box, the old way).
	BrickTerrain.set_walk_cells(not ("--walk-box" in OS.get_cmdline_user_args()))
	# Deep sections bake their regions on the bake crew (`-- --no-sec-crew`,
	# A/B: one after another).
	BrickTerrain.set_section_crew(not ("--no-sec-crew" in OS.get_cmdline_user_args()))
	add_child(_streamer)
	_streamer.setup(_mat)
	_streamer.settle(spawn_xz)
	_streamer.near_radius = near

	_deep = TerrainDeep.new()
	_deep.name = "Deep"
	# How far caves are drawn (World view's Cave view distance; it was 2,
	# ~25 m: a long cave ended in nothing while
	# its water, drawn further, hung in the air). Past it, a black fade
	# (_cave_fog).
	_deep.radius = int(WorldView.get_value("cave_tiles"))
	# Up and down too: one section each way (~11 m) left a deep hole empty
	# below while the fade only reached across. Half the radius in sections
	# (a section is ~11 m, a tile 11.2 m), so 4 tiles -> 2, 8 -> 4.
	_deep.up = clampi(ceili(_deep.radius / 2.0), 1, 4)
	_deep.down = _deep.up
	# An edit's section bake into the section drawn (Docs/HandoffEditCells.md
	# 7, as 5b for tiles). `-- --deep-swap-nodes`: a new node swapped (A/B).
	_deep.in_place = not ("--deep-swap-nodes" in OS.get_cmdline_user_args())
	# ...and its bake started at the edit (`-- --deep-start-late`: at the
	# next frame's follow, as before).
	_deep.start_at_edit = not ("--deep-start-late" in OS.get_cmdline_user_args())
	# Sections whose light alone changed are relit, not baked (5c for
	# sections). `-- --deep-no-light-only`: baked whole (A/B).
	_deep.light_only = _deep.in_place and not ("--deep-no-light-only" in OS.get_cmdline_user_args())
	# The sections under a cave mouth near the eye, before it goes under
	# (Docs/TerrainVisibility.md A1). `-- --no-prefetch`: off (A/B).
	_deep.prefetch = not ("--no-prefetch" in OS.get_cmdline_user_args())
	# Underground, only the sections (and fluid tiles) a line of sight through
	# air reaches are drawn (Docs/TerrainVisibility.md 7). `-- --no-sight`:
	# every one in range (A/B).
	_sight_on = not ("--no-sight" in OS.get_cmdline_user_args())
	_deep.entrances = _streamer.entrances
	_deep.halls = _design_halls()
	add_child(_deep)
	_deep.setup(_mat)
	if BrickTerrain.get_island_pieces():
		_islands = TerrainIslands.new()
		_islands.name = "Islands"
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--island-radius="):
				_islands.radius = int(a.get_slice("=", 1))
		_islands.collide_radius = _streamer.collide_radius
		add_child(_islands)
		_islands.setup(_mat)
		if not ("--no-far-islands" in OS.get_cmdline_user_args()):
			_far_islands = TerrainFarIslands.new()
			_far_islands.name = "FarIslands"
			_far_islands.near = _islands
			_far_islands.shadows = not ("--no-island-shadows" in OS.get_cmdline_user_args())
			add_child(_far_islands)
			_far_islands.setup(_mat)

	_far = _new_far(_tile_of(feet))
	if "--far-wait" in OS.get_cmdline_user_args():
		_far.build(_far_tiles(), _mat, Rect2i(), _streamer.align)
		_far.cover(_streamer)
	else:
		# NOT WAITED FOR (the user, 2026-12-21; Docs/TerrainGen2.md 22): it
		# was 3 s of the load. An empty tier now; the real one baked over the
		# first frames and swapped in as a re-anchor's is (_follow_far).
		_far_next = _new_far(_tile_of(feet))
		_far_next.visible = false
		if not _far_next.build_begin(_far_tiles(), _mat, Rect2i(), _streamer.align):
			_far_next.queue_free()
			_far_next = null
	_far.visible = not ground_off()
	_apply_shadow_reach()

	_place_player(feet)
	_trees = TerrainTrees.new()
	_trees.name = "Trees"
	# `-- --trees-main`: tree cells scatter on the main thread, as before
	# TerrainGen2.md 19 (its A/B).
	_trees.warm = not ("--trees-main" in OS.get_cmdline_user_args())
	add_child(_trees)
	_trees.setup(_eye_camera(), _brick_mat)
	# Real brick trees to 25 m, cards past it: at 45 m the near trees were
	# half the GPU (Docs/MineWorld.md 17). -- --tree-near=N for a comparison.
	_trees.near_m = TREE_NEAR_M
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--tree-near="):
			_trees.near_m = float(arg.split("=")[1])
	# Trees to World view's Tree view distance (~717 m; ~180 m, the far
	# tier's first ring, from 2026-11-28 to 2026-12-22), dithered in over the
	# last TREE_FADE_M like the scatter, and streamed only that far.
	var tree_reach := _tree_reach()
	_trees.cull_m = tree_reach
	_trees.cull_fade_m = TREE_FADE_M
	# A cell is kept by its middle: half its diagonal past the reach.
	_trees.stream(int(settings.seed), _tree_chance_at, _tree_variant_at, _tree_keep(tree_reach))
	_trees.solid_m = 64.0   # trunks the player and rounds meet
	# Trees on a floating island only while its piece is drawn (islands
	# reach ~112 m, trees further): a far island's trees hung in the air.
	if _islands != null:
		_trees.isle_shown = _islands.drawn_at
	# The trees this world's player cut down stay down (Docs/Inventory.md 13).
	_trees.set_felled(_felled_load)
	_trees.set_planted(_planted_load)
	# The instance pool, filled now rather than by the first new ground's
	# never-drawn nodes (the spawn spike, Docs/MineWorld.md 14).
	if _prewarm_on:
		var e := _eye_render()
		var tw := Time.get_ticks_usec()
		var kinds: Dictionary = PREWARM_PER_KIND.duplicate()
		if _sky_light_on:
			# The ground's studs carry their light (TerrainTile sky studs).
			kinds["StudsSky"] = kinds["Studs"]
			kinds["StudsSkyFar"] = kinds["StudsFar"]
			kinds.erase("Studs")
			kinds.erase("StudsFar")
		_warm = TerrainTile.prewarm_begin(_streamer, e - _eye_camera().global_transform.basis.z * 1.5,
				kinds)
		prewarm_ms = float(Time.get_ticks_usec() - tw) / 1000.0
		_warm_frame_ms = 0.0
		_warm_frames = 3
	_gen_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	print("[mine] generated '%s' seed %d in %.0f ms; spawn %s (%s)" % [settings.name,
			int(settings.seed), _gen_ms, cell, _biome_names[BrickTerrain.biome_at(cell.x, cell.y)]])


## TOWNS (Docs/TerrainBuildings.md 8): a world with "towns" on lays the
## city's towers in some regions as the player comes near, one a half second
## (MineBuildings.tend_towns). Never in a gate: their worlds are measured.
var _town_in := 1.0
var _trace_big: Array = []


## A terrain material's name; a building colour's by its filament.
func _material_name(m: int) -> String:
	var names := BrickTerrain.material_names()
	if m >= 0 and m < names.size():
		return names[m]
	return "%s bricks" % BrickWorld.get_material_colour_name(0, BrickTerrain.material_filament_index(m))


## WAYPOINTS (Docs/MinePuzzles.md 21.15): the structures near marked, N on
## and off (scripts/terrain/world_waypoints.gd). Made the first time.
var waypoints: WorldWaypoints = null


func toggle_waypoints() -> String:
	if waypoints == null:
		waypoints = WorldWaypoints.new()
		waypoints.setup(self)
		add_child(waypoints)
	var line := waypoints.toggle()
	if wiring != null:
		wiring.say(line)
	return line


## TEMPLES (Docs/MinePuzzles.md 21.11): a world with "temples" on lays a
## puzzle temple in some regions as the player comes near, a piece a quarter
## second (PuzzleTemple.tend_world). Never in a gate.
var _temple_in := 1.0


func _tend_temples(delta: float, eye: Vector3) -> void:
	if _gate or wiring == null or not bool(settings.get("temples", false)):
		return
	_temple_in -= delta
	if _temple_in > 0.0:
		return
	_temple_in = 0.25 if not PuzzleTemple.queue.is_empty() else 2.0
	var stud := BrickWorld.get_stud_metres()
	var sea := floori(float(settings.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres())
	if PuzzleTemple.tend_world(wiring, int(settings.seed), Vector2i(floori(eye.x / stud), floori(eye.z / stud)), sea):
		_world_dirty = true


## DUNGEONS (Docs/MineWiring.md 46.10): a world with "dungeons" on lays a
## trap dungeon under the ground in some regions as the player comes near:
## its mouth at once, its rooms a piece a wiring tick (DungeonWorld.tend_world).
## Never in a gate.
var _dungeon_in := 1.0


func _tend_dungeons(delta: float, eye: Vector3) -> void:
	if _gate or wiring == null or not bool(settings.get("dungeons", false)):
		return
	_dungeon_in -= delta
	if _dungeon_in > 0.0:
		return
	_dungeon_in = 0.5 if not DungeonWorld.queue.is_empty() else 2.0
	var stud := BrickWorld.get_stud_metres()
	var sea := floori(float(settings.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres())
	if DungeonWorld.tend_world(wiring, int(settings.seed), Vector2i(floori(eye.x / stud), floori(eye.z / stud)), sea):
		_world_dirty = true


func _tend_towns(delta: float, eye: Vector3) -> void:
	if _gate or not bool(settings.get("towns", false)):
		return
	_town_in -= delta
	if _town_in > 0.0:
		return
	_town_in = 0.5 if MineBuildings.towns_queued() > 0 else 2.0
	var stud := BrickWorld.get_stud_metres()
	var sea := floori(float(settings.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres())
	if MineBuildings.tend_towns(self, int(settings.seed), Vector2i(floori(eye.x / stud), floori(eye.z / stud)),
			sea) > 0:
		_world_dirty = true


func _teardown() -> void:
	GenWarm.finish()   # no worker in the generator while its settings change
	MineBuildings.registry.clear()
	MineBuildings.towns_from_save([])
	PuzzleTemple.from_save({})
	DungeonWorld.from_save({})
	if buildings_far != null:
		for c in buildings_far.get_children():
			c.queue_free()
	fast_hold = false
	_speed = 0.0
	_speed_from = Vector3.INF
	_wait_breaks()
	# Removing a tier from the tree waits for its bakes (their _exit_tree).
	for n in [_trees, _far_next, _far, _streamer, _deep, _islands, _far_islands] + _far_retired:
		if n != null and is_instance_valid(n):
			remove_child(n)
			n.queue_free()
	_islands = null
	_far_islands = null
	_deep = null
	_trees = null
	_far_next = null
	_far = null
	_far_retired.clear()
	_streamer = null


func _new_far(tile: Vector2i) -> TerrainCoarse:
	if _far_smooth_arg < 0:
		# Plain from the second ring at the detail the tier is built at.
		BrickTerrain.set_coarse_smooth_step(TerrainCoarse.detail_step(TerrainCoarse.STEP * 2, 1 << 20))
	var f := TerrainCoarse.new()
	f.name = "Far"
	# Snapped to the coarsest block, so the lattice lines up with the old one.
	var snap := 16
	f.anchor = Vector2i(floori(float(tile.x) / snap) * snap, floori(float(tile.y) / snap) * snap)
	add_child(f)
	return f


func _far_tiles() -> int:
	# Distant Ground Off: the tier is kept (hidden, the least reach) so
	# switching it back on is the usual re-lay, nothing new.
	if ground_off():
		return int(WorldView.RANGES.far_tiles[0])
	return int(WorldView.get_value("far_tiles"))


## DISTANT GROUND OFF (World view, Distant ground detail "Off"; for weaker
## PCs): no far tier drawn, the camera's far plane at the full-detail ground's
## edge (so the tree cards and sea past it go too), and a fog the sky's
## colour closing the view there (`_cave_fog`).
static func ground_off() -> bool:
	return int(WorldView.get_value("far_detail")) >= 3


## How far trees are drawn, metres. -- --tree-reach=M for another.
func _tree_reach() -> float:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--tree-reach="):
			return float(arg.split("=")[1])
	return float(int(WorldView.get_value("tree_tiles")) * BrickTerrain.get_tile_studs()) \
			* BrickWorld.get_stud_metres()


## ...and how far their cells are kept: half a cell's diagonal past that.
func _tree_keep(reach: float) -> float:
	return reach + float(TerrainTrees.STREAM_CELL) * BrickWorld.get_stud_metres() * 0.71


## Where the full-detail ground surely reaches from the eye: its square's
## near radius in tiles (the eye anywhere in the middle tile).
func _detail_reach_m() -> float:
	return float(WorldView.get_value("detail_tiles")) * float(BrickTerrain.get_tile_studs()) \
			* BrickWorld.get_stud_metres()


## How far the sun's shadow map reaches: SUN_SHADOW_M, or with Distant
## Ground Off no further than the fog lets anything be seen.
const SUN_SHADOW_M := 120.0


## SUN SHADOWS (World view, the user 2026-11-29: "near shadows should look
## correct, far shadows don't matter nearly as much"): 0 Near -- two
## cascades, the first sharp round the player, ending at the full-detail
## ground's edge (LOD 0); 1 Near, cheaper -- one cascade to the same edge;
## 2 Far -- two cascades to SUN_SHADOW_M (before). Distant Ground Off keeps
## any of them within the fog.
func _apply_shadow_reach() -> void:
	if _rig == null or _rig.sun == null:
		return
	var sun := _rig.sun
	var mode := int(WorldView.get_value("sun_shadows"))
	var reach := SUN_SHADOW_M if mode >= 2 else _detail_reach_m() * 1.1
	if ground_off():
		reach = minf(reach, _detail_reach_m() * 1.1)
	sun.directional_shadow_max_distance = reach
	if mode == 1:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	else:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		# The first cascade ~12 m either way: a tenth of 120, a quarter of ~48.
		sun.directional_shadow_split_1 = 0.1 if mode >= 2 else clampf(12.0 / reach, 0.1, 0.5)
	_apply_ground_shadows()


func _camera_far() -> float:
	if ground_off():
		return _detail_reach_m() * 1.15 + 4.0
	return _far_tiles() * BrickTerrain.get_tile_studs() * BrickWorld.get_stud_metres() + 300.0


func _tile_of(p: Vector3) -> Vector2i:
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	return Vector2i(floori(p.x / tile_m), floori(p.z / tile_m))


## The main thread's river-network and rill-patch builds and waits, for a gate.
func _gen_stalls_text() -> String:
	var g: Dictionary = BrickTerrain.gen_stalls()
	return "river nets built %d (%.0f ms), waited %d (%.0f ms); rill patches built %d (%.0f ms), waited %d (%.0f ms)" % [
			g.river_builds, g.river_ms, g.river_waits, g.river_wait_ms,
			g.rill_builds, g.rill_ms, g.rill_waits, g.rill_wait_ms]


func _ground_m(x: int, z: int) -> float:
	return float(BrickTerrain.surface_plate(x, z) + 1) * BrickWorld.get_plate_metres()


## Dry land near `want` (studs): not a basin, river or beach, above the sea
## line, and flat enough to stand on. A spiral out, a stud lattice of 24.
func _find_spawn(want: Vector2i) -> Vector2i:
	var bad := ["Dry Ocean", "Dry River", "River", "Beach", "Snowy Beach", "Stony Shore"]
	var sea_p := int(floor(float(settings.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres()))
	for ring in 200:
		var r := ring * 24
		var n := maxi(1, ring * 8)
		for i in n:
			var a := TAU * float(i) / float(n)
			var c := want + Vector2i(int(cos(a) * r), int(sin(a) * r))
			if _biome_names[BrickTerrain.biome_at(c.x, c.y)] in bad:
				continue
			var h := BrickTerrain.surface_plate(c.x, c.y)
			if h <= sea_p + 3:
				continue
			var flat := true
			for d in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
				if absi(BrickTerrain.surface_plate(c.x + d.x, c.y + d.y) - h) > 3:
					flat = false
					break
			if flat:
				return c
	return want


# ---------------------------------------------------------------------------
# Trees by biome

var _has_trails := false
var _has_bridges := false
var _has_digs := false


func _has_trail_bridge() -> bool:
	for t: Dictionary in settings.get("design", {}).get("trails", []):
		if not (t.get("bridges", []) as Array).is_empty():
			return true
	return false


func _cache_tree_rules() -> void:
	_has_digs = not (settings.get("design", {}).get("tunnels", []) as Array).is_empty()
	_has_bridges = not (settings.get("design", {}).get("spans", []) as Array).is_empty() or _has_trail_bridge()
	_has_trails = not (settings.get("design", {}).get("trails", []) as Array).is_empty()
	_tree_chance.clear()
	_tree_variants.clear()
	var trees: Dictionary = settings.get("trees", {})
	for n in _biome_names:
		_tree_chance.append(float(trees.get(n, 0.0)))
		_tree_variants.append(Presets.BIOME_VARIANTS.get(n, []))


## The plain terrain (`plain`): everything but the ground paused or hidden,
## the sun held at noon without shadows. The nodes stay (the edit path and
## the builder call them), they only do nothing.
func _plain_setup() -> void:
	print("[mine] PLAIN TERRAIN: ground, breaking and collapse only (scenes/terrain_plain.tscn)")
	for n in [farming, mobs, wiring, chests, drops, buildings_far, survival_rules, water]:
		if n != null:
			(n as Node).process_mode = Node.PROCESS_MODE_DISABLED
			if n is Node3D:
				(n as Node3D).visible = false
	_rig.sun.shadow_enabled = false
	_time = 0.42


func _tree_chance_at(x: int, z: int) -> float:
	if plain:
		return 0.0
	# Not in a lake (Docs/MineWater.md 14.8).
	if BrickFluid.lake_top(x, z) != -2147483648:
		return 0.0
	# Nor through a designed bridge, or before its ends.
	if _has_bridges and BrickTerrain.bridge_near(x, z):
		return 0.0
	# Nor over ground the design dug away, or at its edge.
	if _has_digs:
		for o in [Vector2i.ZERO, Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3)]:
			if BrickTerrain.dug_open_at(x + o.x, z + o.y):
				return 0.0
	# Nor on a designed trail, or against it.
	if _has_trails:
		for o in [Vector2i.ZERO, Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)]:
			if BrickTerrain.trail_at(x + o.x, z + o.y):
				return 0.0
	var b := BrickTerrain.biome_at(x, z)
	return _tree_chance[b] if b < _tree_chance.size() else 0.0


## `-- --stop-lakes` (TerrainGen2.md 19.4): over the trees' cells round the
## spawn, on the scatter's lattice -- the spots in water (lake_top: lakes and
## river channels and floods), and the biome's tree chance summed over the
## dry ones. Why the tree count moved with the rivers.
func _print_tree_ground() -> void:
	var sd := int(settings.seed)
	var ground := 0
	var dry := 0
	var biome := 0
	var full := 0
	var all := func(_x: int, _z: int) -> float: return 1.0
	var by_name := {}
	var not_wet := func(x: int, z: int) -> float:
		return 0.0 if BrickFluid.lake_top(x, z) != -2147483648 else 1.0
	var by_b := func(x: int, z: int) -> float:
		var b := BrickTerrain.biome_at(x, z)
		return _tree_chance[b] if b < _tree_chance.size() else 0.0
	for c in _trees._cells:
		var rect := Rect2i(c * TerrainTrees.STREAM_CELL, Vector2i(TerrainTrees.STREAM_CELL, TerrainTrees.STREAM_CELL))
		var spots: Array = Trees.scatter(rect, sd, 4000, all)
		ground += spots.size()
		for sp in spots:
			var bb := BrickTerrain.biome_at(sp.cell.x, sp.cell.z)
			var nm: String = _biome_names[bb] if bb < _biome_names.size() else str(bb)
			by_name[nm] = int(by_name.get(nm, 0)) + 1
		dry += Trees.scatter(rect, sd, 4000, not_wet).size()
		biome += Trees.scatter(rect, sd, 4000, by_b).size()
		full += Trees.scatter(rect, sd, 4000, _tree_chance_at, _tree_variant_at).size()
	print("[mine-stop] tree ground over the %d cells held: %d spots the ground takes, %d of them dry, %d by biome chance alone, %d placed (lake test, biome and kind)"
			% [_trees._cells.size(), ground, dry, biome, full])
	var chances := {}
	for i in _biome_names.size():
		chances[_biome_names[i]] = _tree_chance[i] if i < _tree_chance.size() else 0.0
	print("[mine-stop] tree ground by biome (spots): %s; tree chance %s" % [by_name, chances])


func _tree_variant_at(x: int, z: int, roll: float) -> int:
	var b := BrickTerrain.biome_at(x, z)
	var kinds: Array = _tree_variants[b] if b < _tree_variants.size() else []
	if kinds.is_empty():
		return int(roll * Trees.VARIANTS) % Trees.VARIANTS
	return int(kinds[int(roll * kinds.size()) % kinds.size()])


# ---------------------------------------------------------------------------
# The player (FpsRig: planet.tscn's own)

func _place_player(feet: Vector3) -> void:
	var far := _camera_far()
	if pawn == null:
		walker = PlanetWalker.new()
		walker.name = "Walker"
		walker.scripted = _gate
		add_child(walker)
		walker.camera.far = far
		walker.place(to_global(feet + Vector3.UP), Vector3.FORWARD)
		walker.frozen = false
		var parts := FpsRig.make_player(self, to_global(feet), far, _gate, false)
		cam = parts.cam
		pawn = parts.pawn
		player = parts.player
		# A fall onto a field tramples it (Docs/MineFarming.md).
		pawn.landed.connect(func() -> void:
				if farming != null and on_foot:
					farming.landed(pawn.last_fall, player_feet_local()))
		gun = parts.gun
		view = parts.view
		gun.on_structure_hit = _world_hit
		var s := AIServices.new()
		s.world3d = get_world_3d()
		# A grenade's blast reaches the ground through the services (Grenade.blast).
		s.on_structure_hit = _world_hit
		# No arsenal: the mine world's guns are hotbar items (MineHands,
		# Docs/Inventory.md 10); the city and planets keep theirs.
		kit = PlayerKit.attach(self, player, cam, gun, s, {"scripted": _gate, "arsenal": false})
		kit.enter(pawn, view)
		hands = MineHands.new()
		hands.name = "Hands"
		add_child(hands)
		hands.setup(self, gun, view, kit.library, builder)
		var loadout: Dictionary = {} if _gate else CharacterSave.load_from(character_path()).loadout
		if hands.ensure_guns(builder.inv, loadout):
			_inv_dirty = true
		hands.set_inventory(builder.inv)
		if kit.hud != null:
			refresh_hints()
		FpsRig.face(cam, pawn, Vector3.FORWARD)
	walker.camera.far = far
	cam.far = far
	set_on_foot(true, feet)


## On foot or flying. Flying has NO collision at all (through hills, into
## caves) and keeps the pawn's camera, arms and gun with the flight
## (FpsRig keep_view). Landing puts the pawn exactly where the flight is --
## unless that is inside the ground, then on top of it.
func set_on_foot(on: bool, feet := Vector3.INF) -> void:
	on_foot = on
	if on and feet == Vector3.INF:
		feet = to_local(walker.global_position)
		var stud := BrickWorld.get_stud_metres()
		var plate := BrickWorld.get_plate_metres()
		var c := Vector2i(floori(feet.x / stud), floori(feet.z / stud))
		var buried := false
		for h in [0.1, 0.9, 1.6]:
			if BrickTerrain.solid_at(c.x, floori((feet.y + h) / plate), c.y) != 0:
				buried = true
		if buried:
			feet.y = _ground_m(c.x, c.y) + 0.05
	FpsRig.switch_mode(on, to_global(feet) if feet != Vector3.INF else feet, walker, pawn,
			player, cam, view, kit, true)
	if not on:
		walker.collision_layer = 0
		walker.collision_mask = 0
	if _trees != null:
		_trees.camera = _eye_camera()


func _eye_camera() -> Camera3D:
	return cam if on_foot else walker.camera


var _sight_on := true


## CAVE SIGHT (Docs/TerrainVisibility.md 7): on while the deep tier is; its
## search runs on a worker, and what it hides changes only when it lands or
## the view turns past its cone.
func _sight_step(eye: Vector3) -> void:
	var sight := _deep.sight
	sight.enabled = _sight_on and _deep.active
	if water != null and water.get("sight") == null:
		water.set("sight", sight)
	var c := _eye_camera()
	var eye_basis := (global_transform.basis.inverse() * c.global_basis).orthonormalized()
	var vp := get_viewport().get_visible_rect().size
	var half := CaveSight.half_view(c, vp.x / maxf(vp.y, 1.0))
	var t0 := Time.get_ticks_usec()
	var applied := sight.step(eye, eye_basis, half, _deep.radius, _deep.up, _deep.down)
	t0 = Time.get_ticks_usec()
	if applied:
		_deep.apply_sight()
		if water != null:
			water.call("apply_sight")
	if _deep.sight_drain() > 0 or applied:
		sight.note_apply((Time.get_ticks_usec() - t0) / 1000.0)


## Deep sections inside the camera's frustum (what Godot would draw), drawn
## and hidden by cave sight: the draws it saves. CPU maths only (gates).
func sight_in_view() -> String:
	var planes := _eye_camera().get_frustum()
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var sec_m := float(BrickTerrain.get_deep_section_plates()) * BrickWorld.get_plate_metres()
	var shown := 0
	var hidden := 0
	for k in _deep._secs:
		var t = _deep._secs[k]
		if t == null:
			continue
		var lo := to_global(Vector3(k.x * tile_m, k.y * sec_m, k.z * tile_m))
		var hi := lo + Vector3(tile_m, sec_m, tile_m)
		var inside := true
		for pl in planes:
			# The box's corner furthest along the plane's inside (-normal).
			var c := Vector3(lo.x if pl.normal.x > 0.0 else hi.x, lo.y if pl.normal.y > 0.0 else hi.y,
					lo.z if pl.normal.z > 0.0 else hi.z)
			if pl.distance_to(c) > 0.0:
				inside = false
				break
		if inside:
			if (t as TerrainTile).visible:
				shown += 1
			else:
				hidden += 1
	return "in the camera's view: %d sections drawn, %d hidden by cave sight" % [shown, hidden]


## The deep sections in the camera's frustum that are hidden, by why: the
## answer in use hides them, or it says seen and they were not shown yet
## (waiting for TerrainDeep.sight_drain). Keys of the first, for a closer look.
func sight_hidden_why() -> Dictionary:
	var planes := _eye_camera().get_frustum()
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var sec_m := float(BrickTerrain.get_deep_section_plates()) * BrickWorld.get_plate_metres()
	var answer: Array[Vector3i] = []
	var lag := 0
	var waiting := 0
	for k in _deep._secs:
		var t = _deep._secs[k]
		if t == null or (t as TerrainTile).visible:
			continue
		var lo := to_global(Vector3(k.x * tile_m, k.y * sec_m, k.z * tile_m))
		var hi := lo + Vector3(tile_m, sec_m, tile_m)
		var inside := true
		for pl in planes:
			var c := Vector3(lo.x if pl.normal.x > 0.0 else hi.x, lo.y if pl.normal.y > 0.0 else hi.y,
					lo.z if pl.normal.z > 0.0 else hi.z)
			if pl.distance_to(c) > 0.0:
				inside = false
				break
		if not inside:
			continue
		if _deep.sight.seen(k):
			lag += 1
			if _deep._sight_wait.has(k):
				waiting += 1
		else:
			answer.append(k)
	return {"answer": answer, "lag": lag, "waiting": waiting}


func sight_report() -> String:
	return "%s; %d sections hidden, %d fluid tiles hidden" % [_deep.sight.report(), _deep.hidden_count(),
			int(water.call("sight_hidden")) if water != null else 0]


## The eye in the TERRAIN frame -- the one BrickTerrain, BrickFluid, the
## tiles, trees, water and pieces (all children of this node) are laid out
## in. It is the global position until the first origin shift moves this
## node (Docs/MineWorld.md 15).
func _eye() -> Vector3:
	return to_local(_eye_camera().global_position)


## Flying, at a TERRAIN-frame position (the gates' placements).
func _fly_to(at: Vector3, facing: Vector3) -> void:
	walker.place(to_global(at), facing)


# ---------------------------------------------------------------------------
# Portals (Docs/MineWiring.md 44): the player's jump

## A jump under way: the portals leave the player alone until it lands.
var portal_busy := false
## Jumps made, and how many had to wait for the far side's ground.
var portal_jumps := 0
var portal_waits := 0
## The longest wait for the far side's ground (s).
var portal_wait_s := 0.0
## How long a far jump waits for its ground at most (s).
const PORTAL_WAIT_MAX := 20.0
## The cart ridden (Docs/MineWiring.md 45), or null.
var riding_cart = null
## The design's boats (Docs/WorldDesigner.md 10).
var boats: MineBoats = null
var hall_lights: Node3D = null


## RMB on a cart: in it -- carried each frame, looking round freely, W / S
## pushing it on or braking it (WiringCart.step), jump to get out.
func enter_cart(cart) -> void:
	if riding_cart != null or not on_foot or pawn == null:
		return
	riding_cart = cart
	cart.rider = true
	pawn.floor_speed = 0.0     # the legs do not walk the cart


func _leave_cart() -> void:
	var cart = riding_cart
	riding_cart = null
	if pawn != null:
		pawn.floor_speed = 1.0
	if cart == null or not is_instance_valid(cart):
		return
	cart.rider = false
	# Out beside it, a step to its side.
	var side := Vector3(-cart.dir.z, 0, cart.dir.x) * 0.6
	pawn.place(to_global(cart.position + side + Vector3(0, 0.2, 0)))


## Carts each frame; the rider carried with theirs.
func _carts_step(delta: float) -> void:
	if wiring == null:
		return
	var feet := player_feet_local() if on_foot else Vector3.INF
	var vel := Vector3.ZERO
	if pawn != null and on_foot and riding_cart == null:
		vel = global_transform.basis.inverse() * pawn.body.velocity
	wiring.step_carts(delta, feet if riding_cart == null else Vector3.INF, vel)
	if riding_cart == null:
		return
	if not is_instance_valid(riding_cart) or not on_foot or Input.is_action_just_pressed(&"jump"):
		_leave_cart()
		return
	pawn.place(to_global(riding_cart.position + Vector3(0, WiringCart.SEAT, 0)))
	pawn.body.velocity = global_transform.basis * riding_cart.velocity()


## Pre-warm (section 44.3): within this many metres of a portal or pad, the
## ground round where it leads is held built (the streamer's `pinned`).
const PORTAL_WARM_NEAR := 12.0
var _portal_pin := Rect2i()
var _portal_warm_in := 0.0
## The far end being warmed now (Vector3i), or null; for the gate.
var portal_warming = null


## Pre-warm: the nearest portal or pad within PORTAL_WARM_NEAR whose far
## end is not built gets its 3 x 3 tiles pinned -- built with their
## colliders, not drawn (the coarse tier shows there) -- so the jump finds
## them built. One at a time; let go when the player walks away. The caves
## are not pre-warmed (the deep tier has no pin): a jump underground still
## waits for them behind the veil.
func _portal_warm_step(delta: float) -> void:
	_portal_warm_in -= delta
	if _portal_warm_in > 0.0 or _streamer == null or wiring == null:
		return
	_portal_warm_in = 0.25
	var want := Rect2i()
	portal_warming = null
	if bool(WorldView.get_value("portal_prewarm")):
		var f := player_feet_local()
		var best := PORTAL_WARM_NEAR
		for c in wiring.devices:
			var d: Dictionary = wiring.devices[c]
			if not WiringPortal.is_tele(d.item) or f == Vector3.INF:
				continue
			var dist: float = wiring.device_box(c).get_center().distance_to(f)
			if dist > best:
				continue
			var nx = WiringPortal.next_of(wiring, c)
			if nx == null:
				continue
			best = dist
			var ex: Vector3 = WiringPortal.exit_of(wiring, nx, wiring.devices[nx]).feet
			var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
			var t := Vector2i(floori(ex.x / tile_m), floori(ex.z / tile_m))
			want = Rect2i(t - Vector2i.ONE, Vector2i(3, 3))
			portal_warming = nx
	if want != _portal_pin:
		# Only the pin it set: never another's.
		if _streamer.pinned == _portal_pin:
			_streamer.pinned = want
		_portal_pin = want


## The design's halls wide enough to be seen across or into from afar.
func _design_halls() -> Array[AABB]:
	var out: Array[AABB] = []
	for t: Dictionary in settings.get("design", {}).get("tunnels", []):
		if str(t.get("op", "")) != "room" or float(t.get("r", 0.0)) < 4.0:
			continue
		var r := float(t.r) * 1.2
		for i in range(0, t.pts.size() - 5, 3):
			var a := Vector3(float(t.pts[i]) * 0.35, float(t.pts[i + 2]), float(t.pts[i + 1]) * 0.35)
			var b := Vector3(float(t.pts[i + 3]) * 0.35, float(t.pts[i + 5]), float(t.pts[i + 4]) * 0.35)
			var box := AABB(a, Vector3.ZERO).expand(b).grow(r)
			box.position.y = minf(a.y, b.y) - 1.0
			box.size.y = absf(a.y - b.y) + float(t.get("h", 5.0)) * 1.2 + 2.0
			# (A channel through the sea's shelf is open to the sky: no hall.)
			if box.get_center().y + 100.0 > 0.0 and box.size.x * box.size.z < 40000.0:
				out.append(box)
	return out


## THE DESIGNER'S WALK HERE (Docs/WorldDesigner.md 11): the player stood at a
## place (metres), in a cave or on the ground, in the world as built. `back`: how
## the designer was looking; M then opens it there again.
var _walk_to := Vector3.INF
var designer_back := {}


func walk_here(at: Vector3, back: Dictionary) -> void:
	_walk_to = Vector3.INF
	designer_back = back
	var nav := TerrainNav.new()
	nav.set_fluid(true)
	# A floor just over or under the place, then room near it.
	var feet := Vector3.INF
	for reach in [6, 14, 30]:
		for off in [0.3, 1.0, -0.8, 1.9, -2.0]:
			if not feet.is_finite():
				feet = nav.stand_near(at + Vector3.UP * off, Vector4i(2, 12, 3, 19), reach)
				if feet.is_finite() and absf(feet.y - at.y) > 3.0:
					feet = Vector3.INF
	if not feet.is_finite():
		# Water, or no room near: down from there to a floor, else on the ground.
		var c := Vector2i(floori(at.x / 0.35), floori(at.z / 0.35))
		feet = Vector3(at.x, _ground_m(c.x, c.y) + 0.05, at.z)
		for p in 60:
			var y := floori(at.y / 0.14) - p
			if BrickTerrain.solid_at(c.x, y, c.y) != 0:
				if p > 0:
					feet.y = (y + 1) * 0.14 + 0.05
				break
	if not on_foot:
		set_on_foot(true, feet)
	portal_jump(feet, Vector3.ZERO, Vector3.ZERO, 0.0)


## The player goes through a portal to `feet` (terrain frame), facing `dir`
## (ZERO: keeps the look) with `vel`. Loaded there: at once. Not loaded: the
## portal's veil over the screen, the view's radii lowered for the trip, the
## player flown there (no collision, no gravity) and held until the ground
## round it is built, then landed, the radii put back (WiringPortal.send).
func portal_jump(feet: Vector3, dir: Vector3, vel: Vector3, _yaw: float) -> void:
	if portal_busy:
		return
	portal_jumps += 1
	if portal_loaded(feet):
		_portal_land(feet, dir, vel)
		return
	portal_busy = true
	portal_waits += 1
	_portal_far(feet, dir, vel)


## Is the ground round `feet` built (the tile it is in and the eight round
## it; and the cave sections there when it is under the surface)?
func portal_loaded(feet: Vector3) -> bool:
	if _streamer == null:
		return true
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var t := Vector2i(floori(feet.x / tile_m), floori(feet.z / tile_m))
	var built: Array = _streamer.tiles_at()
	for dx in [-1, 0, 1]:
		for dz in [-1, 0, 1]:
			if not built.has(t + Vector2i(dx, dz)):
				return false
	if _deep != null:
		var stud := BrickWorld.get_stud_metres()
		var plate := BrickWorld.get_plate_metres()
		var c := Vector3i(floori(feet.x / stud), floori(feet.y / plate), floori(feet.z / stud))
		if not _deep.ready_box(c - Vector3i(8, 6, 8), c + Vector3i(8, 12, 8)):
			return false
	return _floor_in(feet)


## Is the floor under `feet` one to stand on yet? A tile's collision goes in a
## few boxes a frame after it is drawn: put down before it, the player fell
## through the ground (Walk here, 2026-12-31).
func _floor_in(feet: Vector3) -> bool:
	var c := Vector3i(floori(feet.x / BrickWorld.get_stud_metres()), floori(feet.y / BrickWorld.get_plate_metres()), floori(feet.z / BrickWorld.get_stud_metres()))
	var solid := false
	for p in range(-1, 5):
		solid = solid or BrickTerrain.solid_at(c.x, c.y - p, c.z) != 0
	if not solid:
		return true   # water, or a drop: nothing to wait for
	var from := to_global(feet + Vector3.UP * 0.6)
	return not get_world_3d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 1.8, 1)).is_empty()


func _portal_land(feet: Vector3, dir: Vector3, vel: Vector3) -> void:
	if on_foot and pawn != null:
		pawn.place(to_global(feet) + global_transform.basis.y * 0.05)   # by the feet, not the body's middle
		pawn.body.velocity = global_transform.basis * vel
		if dir != Vector3.ZERO:
			FpsRig.face(cam, pawn, global_transform.basis * dir)
	else:
		_fly_to(feet + Vector3.UP, dir if dir != Vector3.ZERO else Vector3.FORWARD)


func _portal_far(feet: Vector3, dir: Vector3, vel: Vector3) -> void:
	var veil := _portal_veil(true)
	var was_foot := on_foot
	var near: int = _streamer.near_radius if _streamer != null else 0
	var deep: int = _deep.radius if _deep != null else 0
	if was_foot:
		set_on_foot(false)
	# The view lowered for the trip: the few tiles round the far side first.
	if _streamer != null:
		_streamer.near_radius = 1
		_streamer.keep_radius = 3
	if _deep != null:
		_deep.radius = mini(deep, 2)
	_fly_to(feet + Vector3.UP * 1.6, dir if dir != Vector3.ZERO else Vector3.FORWARD)
	var t0 := Time.get_ticks_msec()
	while not portal_loaded(feet) and (Time.get_ticks_msec() - t0) / 1000.0 < PORTAL_WAIT_MAX:
		await get_tree().process_frame
		_fly_to(feet + Vector3.UP * 1.6, dir if dir != Vector3.ZERO else Vector3.FORWARD)
	portal_wait_s = maxf(portal_wait_s, (Time.get_ticks_msec() - t0) / 1000.0)
	# The radii back as they were (only those: apply_view lays the far tier out again).
	if _streamer != null:
		_streamer.near_radius = near
		_streamer.keep_radius = near + 2
	if _deep != null:
		_deep.radius = deep
	if was_foot:
		set_on_foot(true, feet)
		if pawn != null:
			pawn.body.velocity = global_transform.basis * vel
			if dir != Vector3.ZERO:
				FpsRig.face(cam, pawn, global_transform.basis * dir)
	portal_busy = false
	_portal_veil(false, veil)


## The portal's veil: the screen washed violet while a far jump loads.
func _portal_veil(on: bool, veil: CanvasLayer = null) -> CanvasLayer:
	if on:
		var layer := CanvasLayer.new()
		layer.layer = 90
		var r := ColorRect.new()
		r.color = Color(0.35, 0.15, 0.6, 0.0)
		r.set_anchors_preset(Control.PRESET_FULL_RECT)
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(r)
		add_child(layer)
		r.create_tween().tween_property(r, "color:a", 0.95, 0.25)
		return layer
	if veil != null and is_instance_valid(veil):
		var r2 := veil.get_child(0) as ColorRect
		var tw := r2.create_tween()
		tw.tween_property(r2, "color:a", 0.0, 0.35)
		tw.tween_callback(veil.queue_free)
	return null


## The eye where it is drawn (global): the one to place nodes from.
func _eye_render() -> Vector3:
	return _eye_camera().global_position


# ---------------------------------------------------------------------------
# Origin shift (Docs/MineWorld.md 15). Positions are float32: past ~20 km
# from the origin the precision shows. When the eye is SHIFT_AT from the
# global origin, this node and everything in it moves back by whole tiles
# (PlanetFrame.shift, the planet's own). Inside it nothing changes: every
# child keeps its local position, which is its terrain position, and the
# field (integer studs and plates) never knew. Only a global position used
# as a terrain one needs to_local, and a terrain one used to place a node
# to_global.

## Metres from the global origin that start a shift (a gate lowers it).
var shift_at := 4000.0
## The terrain-frame position of the global origin: the sum of the shifts.
var origin_shift := Vector3.ZERO
var shifts := 0


func _origin_step() -> void:
	var g := _eye_render()
	if Vector2(g.x, g.z).length() < shift_at:
		return
	# Whole tiles, so anything patterned on the stud lattice in world space
	# (the printed surface, the grid light) lines up as before.
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var d := Vector3(roundf(g.x / tile_m) * tile_m, 0.0, roundf(g.z / tile_m) * tile_m)
	PlanetFrame.shift(get_parent(), -d)
	origin_shift += d
	shifts += 1
	print("[mine] origin shift %d: %s m, the global origin is now terrain %s" % [shifts, -d, origin_shift])


## Something hit the world: a blast (a grenade, ordnance: StructuralDamage's
## `blast`) breaks the bricks round it; anything else is a shot (`_mine`).
func _world_hit(point: Vector3, dir: Vector3, info) -> void:
	if info is Dictionary and bool(info.get("blast", false)):
		var radius := clampf(float(info.get("radius", 1.2)), 0.8, 1.6)
		blast(point, radius)
		_blast_details(point, radius)
	elif not _break_detail(point, dir):
		# A detail piece on the shot's way takes it (14.4): only for hits
		# from the world's weapons -- the passes and gates that call _mine
		# themselves mean the brick there.
		_mine(point, dir, info)


## THE DETAIL LAYER BREAKS (Docs/TerrainRegions.md 14.4). The tiles and cave
## sections a stretch of the world (local) passes through.
func _detail_tiles_near(points: Array) -> Array:
	var out := []
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var sec := BrickTerrain.get_deep_section_plates()
	var plate := BrickWorld.get_plate_metres()
	for p: Vector3 in points:
		var k := Vector2i(floori(p.x / tile_m), floori(p.z / tile_m))
		if _streamer != null:
			var t = _streamer._tiles.get(k)
			if t != null and not out.has(t):
				out.append(t)
		if _deep != null:
			var s = _deep._secs.get(Vector3i(k.x, floori(float(floori(p.y / plate)) / sec), k.y))
			if s != null and not out.has(s):
				out.append(s)
	return out


## A shot (or a swing) meets a detail piece on its last 3 m before `point`
## (global): that one piece breaks, and nothing else. True if one did.
func _break_detail(point: Vector3, dir: Vector3) -> bool:
	if not BrickTerrain.get_edge_slopes():
		return false
	var at := to_local(point)
	var ldir := (global_transform.basis.inverse() * dir).normalized()
	var from := at - ldir * 3.0
	var to := at + ldir * 0.3
	var best := {}
	var best_t: TerrainTile = null
	for t: TerrainTile in _detail_tiles_near([from, at]):
		var h := t.detail_hit(t.to_local(to_global(from)), t.to_local(to_global(to)))
		if not h.is_empty() and (best.is_empty() or float(h.d) < float(best.d)):
			best = h
			best_t = t
	if best_t == null or not best_t.break_detail(best.kind, int(best.index)):
		return false
	_details_dirty = true
	_edits_dirty = true
	_details_fall(ldir * 1.5)
	return true


## The detail piece a stretch of the world (local) meets first: {tile, kind,
## index, at, d} or {} (MineBuilder's LMB: a piece in front of the ground is
## what the hand or pickaxe takes).
func detail_ray(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
	if not BrickTerrain.get_edge_slopes():
		return {}
	var to := from + dir * reach
	var pts := []
	for k in int(ceil(reach / 2.0)) + 1:
		pts.append(from + dir * minf(k * 2.0, reach))
	var best := {}
	for t: TerrainTile in _detail_tiles_near(pts):
		var h := t.detail_hit(t.to_local(to_global(from)), t.to_local(to_global(to)))
		if not h.is_empty() and (best.is_empty() or float(h.d) < float(best.d)):
			best = h
			best["tile"] = t
	return best


## Breaks detail_ray's piece by hand or tool: its item into the inventory
## (survival; what does not fit drops where it stood). True if it broke.
func take_detail(h: Dictionary) -> bool:
	var t: TerrainTile = h.get("tile")
	if t == null or not is_instance_valid(t) or not t.break_detail(h.kind, int(h.index)):
		return false
	_details_dirty = true
	_edits_dirty = true
	var got: Array = TerrainTile.broken_out.duplicate()
	TerrainTile.broken_out.clear()
	if builder == null or builder.inv.creative:
		return true
	for b: Dictionary in got:
		var id: StringName = TerrainTile.DETAIL_ITEMS.get(b.kind, &"")
		if id != &"" and ItemCatalog.has(id):
			var left: ItemStack = builder.inv.add_item(ItemStack.make(id, 1))
			if left != null and drops != null:
				drops.spawn(left, to_local((b.xf as Transform3D).origin))
	return true


## THE PIECES BROKEN by a shot or blast fall (Docs/TerrainRegions.md 14.6):
## each its own mesh, dropping from where it stood (the debris' cap and
## lifetime). A placed piece is the player's: it lands as its item instead
## (survival), to be picked up.
func _details_fall(push: Vector3) -> void:
	var got: Array = TerrainTile.broken_out.duplicate()
	TerrainTile.broken_out.clear()
	for b: Dictionary in got:
		var xf: Transform3D = b.xf
		if bool(b.placed):
			_drop_piece_item(b.kind, to_local(xf.origin))
			continue
		if debris != null:
			debris.spawn_piece(TerrainTile.detail_mesh(TerrainTile.DETAIL_KINDS[b.kind][1]), xf, b.colour,
					global_transform.basis * push)
			details_fell += 1


## Pieces that fell as debris (the gate's count).
var details_fell := 0


## A placed piece's item where it was (local), survival only.
func _drop_piece_item(kind: String, at: Vector3) -> void:
	var id: StringName = TerrainTile.DETAIL_ITEMS.get(kind, &"")
	if id == &"" or drops == null or builder == null or builder.inv.creative or not ItemCatalog.has(id):
		return
	drops.spawn(ItemStack.make(id, 1), at)


## An edit buried or undermined placed pieces (BrickTerrain.take_placed_in):
## each gives its item back where it stood.
func _placed_after_edit(res: Dictionary) -> void:
	if not res.has("box_lo"):
		return
	var out: PackedFloat32Array = BrickTerrain.take_placed_in(res.box_lo - Vector3i.ONE, res.box_hi + Vector3i.ONE)
	if out.is_empty():
		return
	_details_dirty = true
	var names := TerrainTile.DETAIL_KINDS.keys()
	for i in range(0, out.size(), 4):
		_drop_piece_item(names[int(out[i])], Vector3(out[i + 1], out[i + 2], out[i + 3]))


## A piece the player put down (MineBuilder): into the placed list, its tile
## (and the cave sections round it) baked again. {} if refused: a piece
## there already, or it would not stand (its cell solid, nothing under it).
func place_detail(kind: String, x: Vector3, y: Vector3, z: Vector3, o: Vector3, col: Color) -> Dictionary:
	var k := TerrainTile.DETAIL_KINDS.keys().find(kind)
	if k < 0:
		return {}
	for t: TerrainTile in _detail_tiles_near([o]):
		if t.detail_near(t.to_local(to_global(o)), 0.2):
			return {}
	var res: Dictionary = BrickTerrain.place_detail(k, x, y, z, o, col)
	if res.is_empty():
		return res
	if not bool(res.stands):
		BrickTerrain.remove_detail(int(res.key), 0, 0)
		return {}
	_details_dirty = true
	_edits_dirty = true
	var c := Vector2i(int(res.tx), int(res.tz))
	_pending_tiles = Rect2i(c, Vector2i.ONE) if not _pending_tiles.has_area() 			else _pending_tiles.merge(Rect2i(c, Vector2i.ONE))
	if not _coalesce or _refresh_in <= 0.0:
		_flush_edits()
	if _deep != null:
		_deep.refresh_box(res.lo, res.hi)
	if _islands != null:
		_islands.refresh_box(res.lo, res.hi)
	return res


## A blast breaks every piece in its reach.
func _blast_details(point: Vector3, radius: float) -> void:
	if not BrickTerrain.get_edge_slopes():
		return
	var at := to_local(point)
	var n := 0
	var pts := [at]
	for o in [Vector3(radius, 0, 0), Vector3(-radius, 0, 0), Vector3(0, 0, radius), Vector3(0, 0, -radius),
			Vector3(0, radius, 0), Vector3(0, -radius, 0)]:
		pts.append(at + o)
	for t: TerrainTile in _detail_tiles_near(pts):
		n += t.break_details_in(t.to_local(point), radius)
	if n > 0:
		_details_dirty = true
		_edits_dirty = true
	_details_fall(Vector3.ZERO)


var _details_dirty := false


## The broken pieces' file, beside the world's edits.
func _details_path() -> String:
	return save_path().get_basename() + ".details"


func _load_details() -> void:
	var keys := PackedInt64Array()
	if FileAccess.file_exists(_details_path()):
		var f := FileAccess.open(_details_path(), FileAccess.READ)
		if f != null:
			var v = f.get_var()
			if v is PackedInt64Array:
				keys = v
	BrickTerrain.set_detail_removed(keys)
	# The player's own pieces (14.6), beside them.
	var placed := PackedFloat32Array()
	if FileAccess.file_exists(_placed_details_path()):
		var f2 := FileAccess.open(_placed_details_path(), FileAccess.READ)
		if f2 != null:
			var v2 = f2.get_var()
			if v2 is PackedFloat32Array:
				placed = v2
	BrickTerrain.set_detail_placed(placed)


func _save_details() -> void:
	DirAccess.make_dir_recursive_absolute(_save_dir())
	var f := FileAccess.open(_details_path(), FileAccess.WRITE)
	if f != null:
		f.store_var(BrickTerrain.get_detail_removed())
	var f2 := FileAccess.open(_placed_details_path(), FileAccess.WRITE)
	if f2 != null:
		f2.store_var(BrickTerrain.get_detail_placed())


## The placed detail pieces' file (14.6), beside the broken list (".pieces"
## is the fallen ground's).
func _placed_details_path() -> String:
	return save_path().get_basename() + ".placed_details"


## A BLAST at `point` (global): every whole brick in the box `radius` round it
## goes, as the Mega Pickaxe's face does (BrickTerrain.find_bricks on a
## worker, cleared by `_land_breaks`), and the chests in reach break.
## The grenade itself (scripts/ai/grenade.gd) hurts the bodies near it.
func blast(point: Vector3, radius: float) -> void:
	var c := to_local(point)
	if chests != null:
		for key in chests.chests.keys():
			if chests.box_of(chests.chests[key].block).get_center().distance_to(c) <= radius + 0.3:
				chests.break_chest(key, builder != null and not builder.inv.creative)
	if wiring != null:
		wiring.blast(c, radius)
	if _break_jobs.size() >= MAX_BREAK_JOBS:
		return
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var lo := Vector3i(floori((c.x - radius) / stud), floori((c.y - radius) / plate), floori((c.z - radius) / stud))
	var hi := Vector3i(floori((c.x + radius) / stud), floori((c.y + radius) / plate), floori((c.z + radius) / stud))
	var holder := [{}]
	var task := WorkerThreadPool.add_task(func() -> void: holder[0] = BrickTerrain.find_bricks(lo, hi),
			false, "grenade blast")
	# The shots' job shape: [task, holder, origin, when, hole] (no pre-hole: -1).
	_break_jobs.append([task, holder, c, Time.get_ticks_usec()])
	blasts += 1


## Blasts set off (the gate's count).
var blasts := 0


## G, or LMB with grenades in the hand: one thrown where the crosshair is
## (the arsenal's throw, without the arsenal: Docs/Inventory.md 10). From the
## hand's stack if it holds grenades, else the first carried; creative never
## runs out. False with none.
func throw_grenade() -> bool:
	var inv: Inventory = builder.inv
	var from_at := {}
	if inv.hand() != null and inv.hand().id == &"grenade":
		from_at = inv.hand_addr()
	else:
		for a in inv.all_addrs():
			var s := inv.get_slot(a)
			if s != null and s.id == &"grenade" and a.area != &"chest":
				from_at = a
				break
	if from_at.is_empty() or kit == null or pawn == null:
		return false
	if not inv.creative:
		inv.take_from(from_at, false)
	var c := _eye_camera()
	var eye := c.global_position
	var fwd := -c.global_transform.basis.z
	var space := get_world_3d().direct_space_state
	var ex: Array[RID] = [pawn.body.get_rid()]
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + fwd * 25.0, Layers.GUN_MASK, ex))
	var to: Vector3 = hit.position if not hit.is_empty() else eye + fwd * 25.0
	if hit.is_empty():
		var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(to, to + Vector3.DOWN * 60.0,
				Layers.PAWN_MASK, ex))
		if not down.is_empty():
			to = down.position
	var g := Grenade.throw(kit.services, pawn, eye + fwd * 0.6, to, self)
	g.damage = CombatScale.melee(1) * 2.5
	grenades_thrown += 1
	return true


var grenades_thrown := 0


## The gun hit the ground: it breaks WHOLE BRICKS there -- the surface piece
## hit, or the one brick of a wall -- and throws it (BrickTerrain.break_brick,
## Docs/MineWorld.md 10). A sphere of plate cells cut bricks in pieces and the
## rebuilt tile re-laid the bricks round it, which read as the ground being
## regenerated rather than broken.
func _mine(point: Vector3, dir: Vector3, _info) -> void:
	if chests != null and chests.shot(to_local(point)):
		return
	if wiring != null and wiring.shot(to_local(point)):
		return
	if collapse != null and collapse.shoot(point, dir, _info):
		return
	if _break_jobs.size() >= MAX_BREAK_JOBS:
		return
	var holder := [{}]
	var n := -dir
	var at := to_local(point)
	# The hole is the rebuilt tile's, drawn the frame after the shot
	# (Docs/HandoffEditCells.md 5d: the instant holes that hid the brick
	# meanwhile are gone).
	if find_on_main:
		# The brick found now, from the live cells (step 3): a walk through the
		# cells from just before the physics hit, so a collider a frame old
		# (a brick already cleared, its box not rebuilt yet) does not make the
		# shot miss -- the walk goes on to the cell really there.
		var f0 := Time.get_ticks_usec()
		var ldir := (global_transform.basis.inverse() * dir).normalized()
		var hit: Dictionary = BrickTerrain.ray_cell(at - ldir * 0.3, ldir, 3.0)
		var found: Dictionary = BrickTerrain.find_brick_cell(hit.cell) if hit.has("cell") \
				else BrickTerrain.find_brick(at, n)
		var f1 := Time.get_ticks_usec()
		main_finds += 1
		main_find_worst_ms = maxf(main_find_worst_ms, (f1 - f0) / 1000.0)
		_land_break_job([-1, [found, f0, f1], at - dir * 0.6, f0])
		return
	# High priority: at low, the shot waited behind every streaming bake
	# (all high) before it knew what it hit (Docs/MineWorld.md 21).
	var task := WorkerThreadPool.add_task(
		func() -> void:
			var s0 := Time.get_ticks_usec()
			holder[0] = BrickTerrain.find_brick(at, n)
			holder.append(s0)
			holder.append(Time.get_ticks_usec()), true, "break brick")
	_break_jobs.append([task, holder, at - dir * 0.6, Time.get_ticks_usec()])


## Finished shots: clear the cells each found, throw its brick. Never waits.
func _land_breaks() -> void:
	var i := 0
	while i < _break_jobs.size():
		var job: Array = _break_jobs[i]
		if not WorkerThreadPool.is_task_completed(job[0]):
			i += 1
			continue
		WorkerThreadPool.wait_for_task_completion(job[0])
		_break_jobs.remove_at(i)
		_land_break_job(job)


## One shot's find landed (a worker's, or found on the main thread with task
## -1, Docs/HandoffEditCells.md step 3): its cells cleared, the world told.
## The hole is the rebuilt tile's (drawn the next frame, 5d).
func _land_break_job(job: Array) -> void:
	var found: Dictionary = job[1][0]
	var runs: PackedInt32Array = found.get("runs", PackedInt32Array())
	# A sealed puzzle's bricks stay (Docs/MinePuzzles.md 2.6).
	runs = PuzzleSites.filter_runs(runs)
	if runs.is_empty():
		return
	var res: Dictionary = BrickTerrain.clear_runs(runs)
	if int(res.get("removed", 0)) == 0:
		return
	var logged := {}
	if _streamer != null and _streamer.log_latency:
		logged = {"shot": job[3], "found": Time.get_ticks_usec(), "frame": Engine.get_process_frames()}
		var h: Array = job[1]
		if h.size() >= 3:
			logged["find_start"] = h[1]
			logged["find_end"] = h[2]
		break_log.append(logged)
	# What a shot destroys is gone (the user, 2026-11-20): no brick thrown.
	# What it leaves hanging falls -- the collapse, from terrain_edited.
	terrain_edited(res)
	if not logged.is_empty():
		# The generation each tile must be drawn at for the hole to show.
		var want := {}
		var tl: PackedInt32Array = res["tiles"]
		for k in range(0, tl.size(), 2):
			var c := Vector2i(tl[k], tl[k + 1])
			if _streamer.has_tile(c):
				want[c] = int(_streamer._gen.get(c, 0))
		logged["want"] = want


func _wait_breaks() -> void:
	for job in _break_jobs:
		WorkerThreadPool.wait_for_task_completion(job[0])
	_break_jobs.clear()


## The field changed (a shot, a block broken or placed): rebake the tiles it
## names behind the old ones, and the far blocks over them.
## --gate=multibreak: each edit's time and its parts' ms (only while on).
var edit_log_on := false
var edit_log: Array = []


func terrain_edited(res: Dictionary) -> void:
	if edit_batch:
		_edit_now(res)
		return
	var t0 := Time.get_ticks_usec()
	var parts := {}
	var tick := func(k: String) -> void:
		if edit_log_on:
			var now := Time.get_ticks_usec()
			parts[k] = (now - t0) / 1000.0 - float(parts.get("_sum", 0.0))
			parts["_sum"] = (now - t0) / 1000.0
	if farming != null:
		farming.terrain_changed()     # fields: a wall built or broken
	tick.call("farming")
	if mobs != null:
		mobs.terrain_edited(res)      # the creatures' nav forgets that box
	tick.call("mobs")
	water.terrain_changed(res)
	tick.call("water")
	# A stamped building undermined on one side tips (Docs/TerrainBuildings.md 4b).
	MineBuildings.after_edit(self, res)
	tick.call("buildings")
	if chests != null:
		chests.check()
	if wiring != null:
		if res.has("box_lo"):
			wiring.check(res.box_lo, res.box_hi)
		else:
			wiring.check()
	if drops != null:
		drops.wake()
	_placed_after_edit(res)
	tick.call("chests_wiring_drops")
	if sky_lit != null and res.has("box_lo"):
		sky_lit.dirty_box(res.box_lo, res.box_hi)
	# Where the edit changed the light (the kept light's update, Docs/
	# HandoffEditCells.md step 4): things there take it again.
	if sky_lit != null and res.has("light_lo"):
		sky_lit.dirty_box(res.light_lo, res.light_hi)
	tick.call("sky_lit")
	if _deep != null and res.has("box_lo"):
		_deep.refresh_box(res.box_lo, res.box_hi, res.get("cut_boxes", PackedInt32Array()))
	if _islands != null and res.has("box_lo"):
		_islands.refresh_box(res.box_lo, res.box_hi)
		# ...and the island pieces drawing a brick it cut over a tile edge.
		var cut: PackedInt32Array = res.get("cut_boxes", PackedInt32Array())
		for i in range(0, cut.size() - 5, 6):
			_islands.refresh_box(Vector3i(cut[i], cut[i + 1], cut[i + 2]), Vector3i(cut[i + 3], cut[i + 4], cut[i + 5]))
	if _islands != null and res.has("light_lo"):
		_islands.refresh_box(res.light_lo, res.light_hi)
	# ...and the deep sections whose cells' light it changed.
	if _deep != null and res.has("light_lo"):
		_deep.refresh_light_box(res.light_lo, res.light_hi)
	tick.call("deep")
	if collapse != null and not bool(res.get("anchored", false)):
		collapse.queue(res)
	tick.call("collapse")
	var tiles: PackedInt32Array = res["tiles"]
	var below := _tiles_rect(res.get("below_tiles", PackedInt32Array()))
	if below.has_area() and _far != null:
		_far.field_changed_soon(below)
	if edit_log_on:
		var st := get_stack()
		var who := ""
		for fr in range(1, mini(4, st.size())):
			who += "%s:%d<" % [str(st[fr].source).get_file().get_basename(), int(st[fr].line)]
		edit_log.append({"t": t0, "res": res, "parts": parts, "who": who})
	if tiles.is_empty():
		return
	var rect := _note_tiles(res)
	_edits_dirty = true
	if rect.has_area():
		_pending_tiles = rect if not _pending_tiles.has_area() else _pending_tiles.merge(rect)
	if not _coalesce or _refresh_in <= 0.0:
		_flush_edits()
	if edit_log_on:
		var e: Dictionary = edit_log[-1]
		e.parts["flush"] = (Time.get_ticks_usec() - t0) / 1000.0 - float(e.parts.get("_sum", 0.0))
		e.parts.erase("_sum")
		var want := {}
		for i in range(0, tiles.size(), 2):
			var c := Vector2i(tiles[i], tiles[i + 1])
			if _streamer.has_tile(c):
				want[c] = int(_streamer._gen.get(c, 0))
		e["want"] = want
		var deep := {}
		if _deep != null and res.has("box_lo"):
			for k in _deep._box_keys(res.box_lo, res.box_hi):
				if _deep._secs.has(k) and _deep._secs[k] != null:
					deep[k] = int(_deep._gen.get(k, 0))
		e["deep"] = deep


## The rectangle of a list of tiles (x, z pairs); none: no area.
func _tiles_rect(tl: PackedInt32Array) -> Rect2i:
	if tl.is_empty():
		return Rect2i()
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := -lo
	for i in range(0, tl.size() - 1, 2):
		lo = Vector2i(mini(lo.x, tl[i]), mini(lo.y, tl[i + 1]))
		hi = Vector2i(maxi(hi.x, tl[i]), maxi(hi.y, tl[i + 1]))
	return Rect2i(lo, hi - lo + Vector2i.ONE)


## ONE EDIT BATCH A FRAME (Docs/HandoffEditCells.md step 6). With
## `edit_batch` on, an edit does at once only what the same frame reads back:
## the water's own copy of what is solid (BrickFluid.terrain_changed), the
## tiles it names to the streamer, and its plate box (and the box whose light
## it changed) to the deep tier, so their edit generations are set before the
## gates' "drawn at" checks and a falling piece's hold (`ground_ready`)
## read them. Everything else that listens -- farming, mobs, buildings,
## chests, wiring, drops, the things' light (MineSkyLit),
## the collapse survey and the far tier -- is told once, at the end of the
## frame (a deferred call: after the physics step that made the edit, or
## after the frame's process), with the list of the frame's edits, each in
## the order it came and the listeners in their old order. `-- --no-edit-batch`
## is the old way, each listener at each edit (the A/B).
var edit_batch := true
var _batch: Array[Dictionary] = []
## Dispatches so far, and the edits they carried (the multibreak gate).
var edit_batches := 0
var edit_batched := 0


func _edit_now(res: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var parts := {}
	# The water's own copy of what is solid (BrickFluid): water placed or
	# flowing later this frame must see the new cells (the farm gate digs a
	# channel and fills it in one frame).
	water.terrain_changed(res)
	if edit_log_on:
		parts["water"] = (Time.get_ticks_usec() - t0) / 1000.0
	if _deep != null and res.has("box_lo"):
		_deep.refresh_box(res.box_lo, res.box_hi, res.get("cut_boxes", PackedInt32Array()))
	if _islands != null and res.has("box_lo"):
		_islands.refresh_box(res.box_lo, res.box_hi)
		# ...and the island pieces drawing a brick it cut over a tile edge.
		var cut: PackedInt32Array = res.get("cut_boxes", PackedInt32Array())
		for i in range(0, cut.size() - 5, 6):
			_islands.refresh_box(Vector3i(cut[i], cut[i + 1], cut[i + 2]), Vector3i(cut[i + 3], cut[i + 4], cut[i + 5]))
	if _islands != null and res.has("light_lo"):
		_islands.refresh_box(res.light_lo, res.light_hi)
	if _deep != null and res.has("light_lo"):
		_deep.refresh_light_box(res.light_lo, res.light_hi)
	if edit_log_on:
		parts["deep"] = (Time.get_ticks_usec() - t0) / 1000.0 - float(parts.water)
	var tiles: PackedInt32Array = res["tiles"]
	# Tiles an edit under their floor did not name (a cave in the deep tier,
	# Docs/HandoffEditCells.md 7): nothing of theirs to rebake, but the far
	# tier hears of the columns as before.
	var below := _tiles_rect(res.get("below_tiles", PackedInt32Array()))
	if below.has_area():
		_batch_far = below if not _batch_far.has_area() else _batch_far.merge(below)
	if not tiles.is_empty():
		var lo := Vector2i(1 << 30, 1 << 30)
		var hi := -lo
		for i in range(0, tiles.size(), 2):
			lo = Vector2i(mini(lo.x, tiles[i]), mini(lo.y, tiles[i + 1]))
			hi = Vector2i(maxi(hi.x, tiles[i]), maxi(hi.y, tiles[i + 1]))
		var all := Rect2i(lo, hi - lo + Vector2i.ONE)
		var rect := _note_tiles(res)
		_edits_dirty = true
		if rect.has_area():
			_pending_tiles = rect if not _pending_tiles.has_area() else _pending_tiles.merge(rect)
		_batch_far = all if not _batch_far.has_area() else _batch_far.merge(all)
		if not _coalesce or _refresh_in <= 0.0:
			_flush_tiles()
	if _batch.is_empty():
		_dispatch_edits.call_deferred()
	_batch.append(res)
	if edit_log_on:
		parts["flush"] = (Time.get_ticks_usec() - t0) / 1000.0 - float(parts.deep) - float(parts.water)
		var st := get_stack()
		var who := ""
		for fr in range(1, mini(4, st.size())):
			who += "%s:%d<" % [str(st[fr].source).get_file().get_basename(), int(st[fr].line)]
		var want := {}
		for i in range(0, tiles.size(), 2):
			var c := Vector2i(tiles[i], tiles[i + 1])
			if _streamer.has_tile(c):
				want[c] = int(_streamer._gen.get(c, 0))
		var deep := {}
		if _deep != null and res.has("box_lo"):
			for k in _deep._box_keys(res.box_lo, res.box_hi):
				if _deep._secs.has(k) and _deep._secs[k] != null:
					deep[k] = int(_deep._gen.get(k, 0))
		edit_log.append({"t": t0, "res": res, "parts": parts, "who": who, "want": want, "deep": deep})


## The far tier's tiles gathered over the frame (field_changed_soon once).
var _batch_far := Rect2i()


## The frame's edits, to every listener once (edit_batch). An edit a listener
## makes here (a building tipping) starts the next batch.
func _dispatch_edits() -> void:
	if _batch.is_empty():
		return
	var list := _batch
	_batch = []
	edit_batches += 1
	edit_batched += list.size()
	var t0 := Time.get_ticks_usec()
	var parts := {}
	var tick := func(k: String) -> void:
		if edit_log_on:
			var now := Time.get_ticks_usec()
			parts[k] = (now - t0) / 1000.0 - float(parts.get("_sum", 0.0))
			parts["_sum"] = (now - t0) / 1000.0
	if farming != null:
		farming.terrain_changed()     # fields: a wall built or broken
	tick.call("farming")
	if mobs != null:
		for res in list:
			mobs.terrain_edited(res)  # the creatures' nav forgets each box
	tick.call("mobs")
	# A stamped building undermined on one side tips (Docs/TerrainBuildings.md 4b).
	for res in list:
		MineBuildings.after_edit(self, res)
	tick.call("buildings")
	if chests != null:
		chests.check()
	tick.call("chests")
	if wiring != null:
		var whole := false
		for res in list:
			whole = whole or not res.has("box_lo")
		if whole:
			wiring.check()
		else:
			for res in list:
				wiring.check(res.box_lo, res.box_hi)
	tick.call("wiring")
	if drops != null:
		drops.wake()
	tick.call("drops")
	if sky_lit != null:
		# Each edit's box, and where its light changed (step 4's update).
		var boxes: Array[Vector3i] = []
		for res in list:
			if res.has("box_lo"):
				boxes.append_array([res.box_lo, res.box_hi])
			if res.has("light_lo"):
				boxes.append_array([res.light_lo, res.light_hi])
		sky_lit.dirty_boxes(boxes)
	tick.call("sky_lit")
	if collapse != null:
		for res in list:
			if not bool(res.get("anchored", false)):
				collapse.queue(res)
	tick.call("collapse")
	if _batch_far.has_area():
		if _sync_far:
			_far.field_changed(_batch_far)
		else:
			_far.field_changed_soon(_batch_far)
		_batch_far = Rect2i()
	tick.call("far")
	if edit_log_on and not edit_log.is_empty():
		# The batch's parts on its last edit (the gate sums them over a way).
		parts.erase("_sum")
		var e: Dictionary = edit_log[-1]
		for k in parts:
			e.parts[k] = float(e.parts.get(k, 0.0)) + float(parts[k])
		e["batch"] = list.size()


## No tile over `rect` (tiles) waits to be rebuilt: what fell from it is drawn
## on its own once the tile no longer draws it (ground_collapse.gd).
func tiles_fresh(rect: Rect2i) -> bool:
	if _streamer == null:
		return true
	if _pending_tiles.has_area() and rect.has_area() and _pending_tiles.intersects(rect):
		return false
	return _streamer.fresh(rect)


## WHAT FALLS FROM THE GROUND, AND THE GROUND (Docs/MineWorld.md 20). A
## falling piece or sand column holds the near tiles over `rect` and the deep
## sections over its plate box (`lo`..`hi`, null for none) from the moment its
## cells are cleared: built and collided, they are not swapped in until it
## can be drawn too (ground_ready, then swap_ground and its release, in one
## call). Released the moment the tiles stopped drawing it, it showed a frame
## or more of nothing while its mesh was made, or drew twice.
## `epoch`: its clear's number (BrickTerrain.next_clear_epoch, taken just
## before it): a bake sampled earlier still draws the piece and is not held.
func hold_ground(rect: Rect2i, lo, hi, who, epoch := 0) -> void:
	if _streamer != null:
		# Edits not flushed yet: those tiles' clear is the next generation.
		_streamer.hold_tiles(rect, who, _pending_tiles, epoch)
	if _deep != null and lo != null:
		_deep.hold_box(lo, hi, who, epoch)
	if _islands != null and lo != null:
		_islands.hold_box(lo, hi, who)


func unhold_ground(rect: Rect2i, who) -> void:
	if _streamer != null:
		_streamer.unhold(rect, who)
	if _deep != null:
		_deep.unhold(who)
	if _islands != null:
		_islands.unhold(who)


## Could the ground over it swap now, holds by others aside: every tile and
## section rebuilt without it, the edits all flushed.
func ground_ready(rect: Rect2i, lo, hi, who) -> bool:
	if _streamer == null:
		return true
	if _pending_tiles.has_area() and rect.has_area() and _pending_tiles.intersects(rect):
		return false
	if not _streamer.tiles_ready(rect, who):
		return false
	if _islands != null and lo != null and not _islands.ready_box(lo, hi, who):
		return false
	return _deep == null or lo == null or _deep.ready_box(lo, hi, who)


## Swap the ground over it now (after ground_ready and unhold_ground).
func swap_ground(rect: Rect2i, lo, hi) -> void:
	if _streamer != null:
		_streamer.swap_ready(rect)
	if _deep != null and lo != null:
		_deep.swap_ready_box(lo, hi)
	if _islands != null and lo != null:
		_islands.swap_ready_box(lo, hi)


## Is tile `t` in the near-detail tier (LOD 0)? Settled pieces elsewhere are
## unloaded (Docs/TerrainCollapse.md 5).
func near_tile(t: Vector2i) -> bool:
	return _streamer != null and _streamer.has_tile(t)


## The water's "lava_light" (tx, tz, first plate, last plate ...): gathered,
## handed to the tiers by _flush_lava_light. Only the light changed: no
## collapse, no far tier (it has no light in its cells).
func lava_relit(flat: PackedInt32Array) -> void:
	if not _sky_light_on:
		return
	var tile := BrickTerrain.get_tile_studs()
	for i in range(0, flat.size(), 4):
		var t := Vector2i(flat[i], flat[i + 1])
		var r: Vector2i = _lava_relight.get(t, Vector2i(flat[i + 2], flat[i + 3]))
		_lava_relight[t] = Vector2i(mini(r.x, flat[i + 2]), maxi(r.y, flat[i + 3]))
		# Things near the lava take its block light again (MineSkyLit).
		if sky_lit != null:
			sky_lit.dirty_box(Vector3i(t.x * tile, flat[i + 2], t.y * tile),
					Vector3i(t.x * tile + tile - 1, flat[i + 3], t.y * tile + tile - 1))


func _flush_lava_light(delta: float) -> void:
	_lava_relight_in -= delta
	if _lava_relight.is_empty() or _lava_relight_in > 0.0:
		return
	_lava_relight_in = LAVA_RELIGHT_EVERY
	var tile := BrickTerrain.get_tile_studs()
	for t: Vector2i in _lava_relight:
		var r: Vector2i = _lava_relight[t]
		# A drawn tile only when the lava is within its light grid's plates:
		# priming a deep lava pool must not rebake the ground's top over it.
		var d := _streamer.tile_data(t)
		if d.is_empty() or (d.has("light_lo") and r.y >= int(d.light_lo) and r.x <= int(d.light_hi)):
			_streamer.refresh(Rect2i(t, Vector2i.ONE))
			lava_relit_tiles += 1
		if _deep != null:
			# Inset: refresh_box reaches EDIT_MARGIN studs out (a sample's margin).
			var m := TerrainDeep.EDIT_MARGIN
			_deep.refresh_box(Vector3i(t.x * tile + m, r.x, t.y * tile + m),
					Vector3i(t.x * tile + tile - 1 - m, r.y, t.y * tile + tile - 1 - m))
	_lava_relight.clear()


func _flush_edits() -> void:
	if edit_batch:
		_flush_tiles()
		return
	if not _pending_tiles.has_area() and _pending_light.is_empty() and _pending_cut.is_empty():
		return
	var rect := _pending_tiles
	var far := _light_rect(rect)
	_pending_tiles = Rect2i()
	_refresh_in = REFRESH_EVERY
	_streamer.refresh(rect, _take_light())
	_refresh_cut(rect)
	_start_edits_soon()
	if _sync_far:
		_far.field_changed(far)
	else:
		_far.field_changed_soon(far)


## The edits' bakes start once this step's edits are all in: deferred, so after
## the physics step or the signal that made them, and once for all of them.
## `-- --start-at-follow`: at the next follow, the old way.
var _start_queued := false
var _start_early := not ("--start-at-follow" in OS.get_cmdline_user_args())
func _start_edits_soon() -> void:
	if _start_early and not _start_queued:
		_start_queued = true
		_start_edits.call_deferred()


func _start_edits() -> void:
	_start_queued = false
	if _streamer != null:
		_streamer.start_edits()


## edit_batch: the tiles to the streamer now; the far tier's at the batch.
func _flush_tiles() -> void:
	if not _pending_tiles.has_area() and _pending_light.is_empty() and _pending_cut.is_empty():
		return
	var rect := _pending_tiles
	_pending_tiles = Rect2i()
	_refresh_in = REFRESH_EVERY
	_streamer.refresh(rect, _take_light())
	_refresh_cut(rect)
	_start_edits_soon()


## LIGHT-ONLY TILES (Docs/HandoffEditCells.md 5c): an edit's `light_tiles`
## (named by its light alone) wait here for the streamer's relight, not in
## `_pending_tiles`' rectangle (whose tiles are baked whole). Vector2i -> true.
var _pending_light := {}
## An edit's `cut_tiles` (BrickTerrain name_cut_bricks: no cell of theirs
## changed, but a brick across their edge was cut) wait here, not in the
## rectangle: each is baked in a batch of its own, so the edit's hole is not
## held back for them. Vector2i -> true.
var _pending_cut := {}


## An edit's tiles: its light-only ones noted (streamer.light_only), the
## rectangle of the rest returned (no area: none).
func _note_tiles(res: Dictionary) -> Rect2i:
	var tiles: PackedInt32Array = res["tiles"]
	var light := {}
	if _streamer != null and _streamer.light_only:
		var lt: PackedInt32Array = res.get("light_tiles", PackedInt32Array())
		for i in range(0, lt.size() - 1, 2):
			light[Vector2i(lt[i], lt[i + 1])] = true
	var cut := {}
	var ct: PackedInt32Array = res.get("cut_tiles", PackedInt32Array())
	for i in range(0, ct.size() - 1, 2):
		cut[Vector2i(ct[i], ct[i + 1])] = true
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := -lo
	for i in range(0, tiles.size() - 1, 2):
		var c := Vector2i(tiles[i], tiles[i + 1])
		if light.has(c):
			_pending_light[c] = true
			continue
		if cut.has(c):
			_pending_cut[c] = true
			continue
		lo = Vector2i(mini(lo.x, c.x), mini(lo.y, c.y))
		hi = Vector2i(maxi(hi.x, c.x), maxi(hi.y, c.y))
	if lo.x > hi.x:
		return Rect2i()
	return Rect2i(lo, hi - lo + Vector2i.ONE)


## The cut tiles waiting, refreshed one by one (those in `rect` just were).
func _refresh_cut(rect: Rect2i) -> void:
	for c: Vector2i in _pending_cut:
		if not rect.has_point(c):
			_streamer.refresh(Rect2i(c, Vector2i.ONE))
	_pending_cut.clear()


## The light-only tiles waiting, as refresh takes them; cleared.
func _take_light() -> PackedInt32Array:
	var out := PackedInt32Array()
	for c: Vector2i in _pending_light:
		out.append(c.x)
		out.append(c.y)
	_pending_light.clear()
	return out


## `rect` with the light-only tiles waiting.
func _light_rect(rect: Rect2i) -> Rect2i:
	var r := rect
	for c: Vector2i in _pending_light:
		var one := Rect2i(c, Vector2i.ONE)
		r = one if not r.has_area() else r.merge(one)
	return r


# ---------------------------------------------------------------------------
# Every frame

## SLOW FRAMES, for the F3 readout (Docs/MineWorld.md 14): frames over
## SLOW_FRAME_MS in the last 10 s, and what the world's own systems took in
## the last one -- the previous frame's parts (_ptimes, trees, water, ground
## collapse), CPU clocks only (no renderer read-backs in play). Small parts in
## a slow frame mean the time went elsewhere: the GPU, the editor (playing in
## the editor's game view, its debugger mirrors every node the world adds), or
## a vsync miss.
const SLOW_FRAME_MS := 25.0
var _slow_at: Array[int] = []
var _slow_last := ""


func _note_slow(delta: float) -> void:
	var ms := delta * 1000.0
	var now := Time.get_ticks_msec()
	while not _slow_at.is_empty() and now - _slow_at[0] > 10000:
		_slow_at.pop_front()
	if ms < SLOW_FRAME_MS or _streamer == null:
		return
	_slow_at.append(now)
	var parts := {"near": float(_ptimes.get("near", 0.0)), "deep": float(_ptimes.get("deep", 0.0)),
			"far": float(_ptimes.get("far", 0.0)) + float(_ptimes.get("reanchor", 0.0)),
			"trees": _trees.last_us / 1000.0 if _trees != null else 0.0,
			"water": water.last_us / 1000.0, "ground": collapse.last_us / 1000.0 if collapse != null else 0.0}
	var sum := 0.0
	for k in parts:
		sum += float(parts[k])
	_slow_last = "%.0f ms: world %.1f ms (near %.1f deep %.1f far %.1f trees %.1f water %.1f ground %.1f)%s" % [
			ms, sum, parts.near, parts.deep, parts.far, parts.trees, parts.water, parts.ground,
			"" if sum > ms * 0.4 else " -- the rest outside the world: GPU / editor / vsync"]


func _slow_line() -> String:
	if _slow_at.is_empty():
		return "slow frames (> %.0f ms) in 10 s: none" % SLOW_FRAME_MS
	return "slow frames (> %.0f ms) in 10 s: %d; last %s" % [SLOW_FRAME_MS, _slow_at.size(), _slow_last]


## FAST FLIGHT HOLD (Docs/MineWorld.md 14), after zylanntest's
## DynamicLodController: above FAST_HOLD_MPS the near tier starts no new
## bakes (nor studs, chamfer, collision) and the far tier no new refines or
## relods; what is drawn stays. Below FAST_RESUME_MPS it all resumes. Flying
## at the default 50 m/s is not held; Shift (500 m/s) is. -- --no-fast-hold
## turns it off (A/B).
const FAST_HOLD_MPS := 80.0
const FAST_RESUME_MPS := 40.0
var fast_hold := false
## Pre-warmed instance nodes waiting to go into the pool (TerrainTile.prewarm).
## Sized by --gate=spawn (2026-11-19): from the first loaded square to the full
## resident set, 600 frames at 30 m/s made 194 far-stud, 185 pebble and 45
## near-stud nodes new.
const PREWARM_PER_KIND := {"StudsFar": 220, "Pebbles": 220, "Studs": 56, "Tufts": 220}
var prewarm_ms := 0.0
var _warm_frame_ms := 0.0
var _warm: Array = []
var _warm_frames := 0
var _prewarm_on := not ("--no-prewarm" in OS.get_cmdline_user_args())
## Light in the cells (Docs/MineWorld.md 18): the bake spreads the sky's
## light through the cells and the ground's shader draws it per pixel.
## `--no-sky-light` is the single factor from the eye's depth it replaced,
## for A/B.
var _sky_light_on := not ("--no-sky-light" in OS.get_cmdline_user_args())
## The light at the eye last frame (_day_night), 1 in the open: with sky light
## the brightness of the eye's own cell, eased (_eye_lights), which the
## exposure and the held gun follow; without it the depth factor that scaled
## the ambient, the sun and the sky.
var _cave_light := 1.0
## The light left deep underground (x the open-air light): the shader's
## `sky_light_floor` too. World view's Darkest cave light (WorldView).
static var CAVE_DEEP_LIGHT := 0.015
## The shader's `sky_light_curve`: Minecraft's 0.8 a level.
const SKY_LIGHT_CURVE := 0.8
## The eye's sky light level (0..15, BrickTerrain.sky_light_at), asked again
## when the eye changes cell or every EYE_SKY_EVERY seconds.
var _eye_sky := 15.0
var _eye_sky_cell := Vector3i(1 << 30, 0, 0)
var _eye_sky_in := 0.0
const EYE_SKY_EVERY := 0.5
## Seconds the eye's light takes to follow a new level.
const EYE_LIGHT_EASE := 0.25
var _reflecting := true
## --gate=gpu: the day/night left as it is (nothing written to the sky, the
## sun or the ambient) to read what writing them every frame costs.
var sky_hold := false
## The ambient and the sky's energy as set_sky last wrote them (_day_night).
var _sky_writes_seen := -1
var _amb_base := 0.6
var _sky_energy_base := 1.0
## This frame's main-thread costs, ms (the flight gate prints slow frames').
var _ptimes := {}
var _pworst := {}
var _speed := 0.0
var _speed_from := Vector3.INF
var _fast_hold_on := not ("--no-fast-hold" in OS.get_cmdline_user_args())


## QUEUED DETAIL (Docs/TerrainRegions.md 14.12): tiles' detail nodes made a
## budget a frame, nearest first; none while the camera is faster than
## DETAIL_DEFER_MPS (back under DETAIL_RESUME_MPS) -- a slope 20 m off is
## passed before it is seen, and the work waits for the stop.
const DETAIL_DEFER_MPS := 20.0
const DETAIL_RESUME_MPS := 15.0
const DETAIL_BUDGET_US := 300
var _detail_old := false
var _detail_deferred := false
## Tiles drained since the stop gate zeroed it.
var _details_drained := 0


func _detail_step() -> void:
	if _detail_old:
		return
	if _speed > DETAIL_DEFER_MPS:
		_detail_deferred = true
	elif _speed < DETAIL_RESUME_MPS:
		_detail_deferred = false
	if not _detail_deferred:
		_details_drained += TerrainTile.drain_details(_eye_render(), DETAIL_BUDGET_US)
	elif TerrainTile.details_waiting() > 256:
		TerrainTile.prune_details()


## The tiles round the camera's that get the ground's detail layer
## (TerrainStreamer.detail_radius): those whose centre can come within its
## longest kind's reach, 30 m x Ground detail + RANGE_FADE -- the scatter's
## rule (Medium 27 m: 2 tiles, against the scatter's 3). Off: none (-2).
func _detail_radius() -> int:
	if TerrainTile.detail_scale <= 0.0:
		return -2
	if _detail_old:
		return -1
	if BrickTerrain.get_ramps():
		return -1   # the ramp test's ramps, on every scatter tile
	var reach := 0.0
	for kind in TerrainTile.DETAIL_KINDS:
		reach = maxf(reach, float(TerrainTile.DETAIL_KINDS[kind][2]))
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	return floori((reach * TerrainTile.detail_scale + TerrainTile.RANGE_FADE) / tile_m)


func _speed_step(eye: Vector3, delta: float) -> void:
	var moved := eye.distance_to(_speed_from) if _speed_from != Vector3.INF else 0.0
	_speed_from = eye
	# A jump (placed, teleported, a new world) is not speed: the ground there
	# is wanted at once.
	var inst := 0.0 if moved > 150.0 else moved / maxf(delta, 0.001)
	_speed = lerpf(_speed, inst, 1.0 - exp(-delta / 0.2))
	var hold := fast_hold
	if _speed > FAST_HOLD_MPS:
		hold = _fast_hold_on
	elif _speed < FAST_RESUME_MPS:
		hold = false
	if hold != fast_hold:
		fast_hold = hold
		_streamer.hold = hold
		_deep.hold = hold
		if _islands != null:
			_islands.hold = hold
		_far.hold = hold
		if _far_next != null:
			_far_next.hold = hold


func _process(delta: float) -> void:
	_frame_ms = lerpf(_frame_ms, delta * 1000.0, 0.1)
	_note_slow(delta)
	if _streamer == null:
		return
	if _warm_frames > 0:
		_warm_frames -= 1
		_warm_frame_ms += delta * 1000.0
		if _warm_frames == 0:
			print("[mine] instance pool pre-filled: %d nodes, %.0f ms to add, %.0f ms over the next 3 frames"
					% [_warm.size(), prewarm_ms, _warm_frame_ms])
			TerrainTile.prewarm_end(_warm)
			_warm = []
	var q0 := Time.get_ticks_usec()
	_origin_step()
	var eye := _eye()
	_speed_step(eye, delta)
	_land_breaks()
	_refresh_in -= delta
	if _refresh_in <= 0.0:
		_flush_edits()
	_flush_lava_light(delta)
	var p0 := Time.get_ticks_usec()
	_behind_follow(eye)
	_warm_light_step(eye)
	_portal_warm_step(delta)   # portals' far sides loaded ahead (Docs/MineWiring.md 44.3)
	_carts_step(delta)   # minecarts, and the one ridden (Docs/MineWiring.md 45)
	_streamer.follow(Vector2(eye.x, eye.z))
	_detail_step()
	var pd := Time.get_ticks_usec()
	_deep.follow(eye)
	hall_lights.follow(eye, delta)
	if _islands != null:
		_islands.follow(eye)
	if _far_islands != null:
		_far_islands.follow(eye)
	_sight_step(eye)
	var p1 := Time.get_ticks_usec()
	_far.cover(_streamer, false)
	_far.relod(eye, false)
	var p2 := Time.get_ticks_usec()
	var re0 := _reanchors
	_follow_far(eye)
	var p3 := Time.get_ticks_usec()
	_ptimes = {"near": (pd - p0) / 1000.0, "deep": (p1 - pd) / 1000.0, "far": (p2 - p1) / 1000.0,
			"reanchor": (p3 - p2) / 1000.0, "swapped": _reanchors != re0,
			# Before the tiers: origin shift, speed, landed breaks, edits.
			"pre": (p0 - q0) / 1000.0}
	if not on_foot:
		FpsRig.follow_flight(cam, walker)
	if not on_foot and walker.global_position.y < -500.0:
		walker.place(to_global(Vector3(eye.x, 200.0, eye.z)), Vector3.FORWARD)
	if on_foot and pawn.feet().y < -500.0:
		set_on_foot(true, Vector3(eye.x, 0.0, eye.z) + Vector3.UP * 300.0)
	_day_night(delta, eye)
	_tend_towns(delta, eye)
	_tend_temples(delta, eye)
	_tend_dungeons(delta, eye)
	if waypoints != null:
		waypoints.tick(delta)
	if farming != null:
		farming.step(delta, eye)
	var m0 := Time.get_ticks_usec()
	if mobs != null:
		mobs.step(delta)
	_ptimes["mobs"] = (Time.get_ticks_usec() - m0) / 1000.0
	if survival_rules != null:
		survival_rules.step(delta)
	_autosave(delta)
	_hud_in -= delta
	if _hud_in <= 0.0:
		_hud_in = 0.2
		_update_hud()
		_update_farm_label()
	# After the tiers (day and night, autosave, HUD), and this whole _process:
	# a slow frame's process time past it is other nodes' (--gate=stop).
	var q1 := Time.get_ticks_usec()
	_ptimes["post"] = (q1 - p3) / 1000.0
	_ptimes["all"] = (q1 - q0) / 1000.0
	# The worst of each part since the F4 log's last line (_metrics_log_counts).
	for k in _ptimes:
		if _ptimes[k] is float:
			_pworst[k] = maxf(float(_pworst.get(k, 0.0)), _ptimes[k])


## An endless world: when the player is REANCHOR_TILES from where the far
## rings were laid out, bake a new set round them on the workers, swap it in
## when it is done, and drop the old.
## A gate's notes on the far tier's re-anchors (printed by the gate, not here:
## a console print is milliseconds on Windows).
var far_hitch_log: Array[String] = []


## Old far tiers, out of the tree, freed FAR_FREE_PER_FRAME nodes a frame.
var _far_dying: Array[Node] = []
const FAR_FREE_PER_FRAME := 12
## Old far tiers hidden, a split or relod of theirs still on the workers: out
## of the tree once it is done (TerrainCoarse._exit_tree waits: 85-180 ms).
var _far_retired: Array[TerrainCoarse] = []


func _free_old_far() -> void:
	for f: TerrainCoarse in _far_retired.duplicate():
		if f.idle():
			_far_retired.erase(f)
			remove_child(f)
			_far_dying.append(f)
	TerrainCoarse.free_some()
	var n := FAR_FREE_PER_FRAME
	while n > 0 and not _far_dying.is_empty():
		var old: Node = _far_dying[0]
		if not is_instance_valid(old):
			_far_dying.pop_front()
			continue
		if old.get_child_count() == 0:
			old.free()
			_far_dying.pop_front()
			continue
		old.get_child(old.get_child_count() - 1).free()
		n -= 1


func _follow_far(eye: Vector3) -> void:
	_free_old_far()
	var t := _tile_of(eye)
	if _far_next == null:
		var d := t - _far.anchor
		# Re-laid as well when Distant Ground Detail changed (TerrainCoarse.detail).
		if maxi(absi(d.x), absi(d.y)) >= REANCHOR_TILES or _far.built_detail != TerrainCoarse.detail \
				or _far._reach_tiles != _far_tiles():
			var bb := Time.get_ticks_usec()
			_far_next = _new_far(t)
			var bn := Time.get_ticks_usec()
			_far_next.hold = fast_hold
			_far_next.visible = false
			if not _far_next.build_begin(_far_tiles(), _mat, Rect2i(), _streamer.align):
				_far_next.queue_free()
				_far_next = null
			if _gate and (Time.get_ticks_usec() - bb) > 4000:
				far_hitch_log.append("[far-hitch] begin %.1f ms (new tier %.1f, build_begin %.1f)" % [
						(Time.get_ticks_usec() - bb) / 1000.0, (bn - bb) / 1000.0, (Time.get_ticks_usec() - bn) / 1000.0])
		return
	# A slice a frame: the new tier is hidden until it is all in.
	var b0 := Time.get_ticks_usec()
	var polled := _far_next.build_poll(2.0)
	if _gate and (Time.get_ticks_usec() - b0) > 4000:
		far_hitch_log.append("[far-hitch] poll %.1f ms:%s" % [(Time.get_ticks_usec() - b0) / 1000.0, _far_next.last_poll_note])
	if not polled:
		return
	# Its splits round the detail land while it is still hidden, one call a
	# frame that never waits. The swap's `cover(_streamer)` waited for them:
	# 29 ms on the main thread at every re-anchor, the walk's one slow frame
	# (CLAUDE.md: no waiting on a worker during play).
	var t0 := Time.get_ticks_usec()
	_far_next.cover(_streamer, false)
	if _far_next.refining():
		return
	var t1 := Time.get_ticks_usec()
	_far_next.visible = not ground_off()
	var t2 := Time.get_ticks_usec()
	_far.visible = false
	var t3 := Time.get_ticks_usec()
	var fr0 := Time.get_ticks_usec()
	# Freed a few blocks a frame (_free_old_far): all at once it was 2-3 ms,
	# and queue_free put it, and more, at the end of the swap's frame.
	_far_retired.append(_far)
	var fr1 := Time.get_ticks_usec()
	_far = _far_next
	_far.hold = fast_hold
	_far_next = null
	_reanchors += 1
	_last_reanchor_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	_reanchor_parts = "last poll %.1f, cover %.1f, show %.1f, remove %.1f ms" % [(t0 - b0) / 1000.0,
			(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0]
	if _gate:
		far_hitch_log.append("[far-hitch] swap frame: %s, free %.1f, all %.1f ms" % [_reanchor_parts,
				(fr1 - fr0) / 1000.0, (Time.get_ticks_usec() - b0) / 1000.0])


## The sun goes round once a DAY_SECONDS; the sky, the ambient and the eye's
## exposure follow (LightRig, the planet's own calls). Caves are dark by the
## light in their cells (Docs/MineWorld.md 18), the rest by the eye's
## (_eye_lights); `--no-sky-light`: the old single factor from the eye's
## depth.
func _day_night(delta: float, eye: Vector3) -> void:
	# The world clock runs whatever the sky does; a gate sets it itself (and
	# the plain terrain holds it at noon).
	if not _gate and not plain:
		world_time += delta
	if sky_hold:
		return
	if not _gate and not plain:
		_time = fposmod(world_time / DAY_SECONDS, 1.0)
	var a := (_time - 0.25) * TAU
	var to_sun := Vector3(cos(a), sin(a), 0.35).normalized()
	var height := sin(a)
	var seen := clampf(height * 6.0 + 0.4, 0.0, 1.0)
	var day := clampf(height * 2.5 + 0.4, 0.0, 1.0)
	_rig.set_sun(to_sun, seen, deg_to_rad(LightRig.DAY_SUN_ANGLE * 0.5), 1.0, 0.0)
	_rig.set_sky(day, 1.0, LightRig.HOME_ATMO, maxf(height, 0.0), Vector3.UP)
	_daylight(day)
	# What set_sky wrote, kept: it writes only when the sky changes (every
	# few seconds, or never at a fixed hour), so the cave factor below is
	# applied to these, not to last frame's already-faded values. It was
	# `*= cave` every frame: underground the ambient and the sky's energy
	# shrank frame by frame towards nothing, and stayed wrong after the cave
	# until the sky next changed.
	if _rig.sky_writes != _sky_writes_seen:
		_sky_writes_seen = _rig.sky_writes
		_amb_base = _rig.env.ambient_light_energy
		_sky_energy_base = _rig.sky_mat.sky_energy_multiplier
	if _sky_light_on:
		_eye_lights(eye, delta)
		return
	var c := Vector2i(floori(eye.x / BrickWorld.get_stud_metres()), floori(eye.z / BrickWorld.get_stud_metres()))
	var under := _ground_m(c.x, c.y) - eye.y
	var cave := clampf(1.0 - (under - 1.5) / 6.0, 0.12, 1.0)
	# On down past 7.5 m to CAVE_DEEP_LIGHT at 30 m. Only DOWN there: above
	# ground `under` is negative.
	if under > 7.5:
		cave = minf(cave, lerpf(0.12, CAVE_DEEP_LIGHT, clampf((under - 7.5) / 22.5, 0.0, 1.0)))
		cave = maxf(cave, CAVE_DEEP_LIGHT)
	_cave_light = cave
	_rig.env.ambient_light_energy = _amb_base * cave
	# The ground casts no sun shadow, so the sun would reach into caves.
	_rig.sun.light_energy *= cave
	# And the sky the bricks reflect. Written only when it changes: a write to
	# the sky's material redraws its radiance map (Docs/PlanetCost.md 5.1).
	var sky_e := _sky_energy_base * cave
	if absf(_rig.sky_mat.sky_energy_multiplier - sky_e) > 0.0005:
		_rig.sky_mat.sky_energy_multiplier = sky_e
	# The reflection map does not follow the sky's energy (--gate=deep
	# --light-sweep, 2026-11-19): underground, no reflections.
	var reflect := cave >= 0.3
	if reflect != _reflecting:
		_reflecting = reflect
		_rig.env.reflected_light_source = Environment.REFLECTION_SOURCE_BG if reflect \
				else Environment.REFLECTION_SOURCE_DISABLED
	# A third of the ambient came from the sky's own light map.
	_rig.env.ambient_light_sky_contribution = LightRig.AMBIENT_SKY \
			* clampf((cave - 0.12) / 0.88, 0.0, 1.0)
	_mat.set_shader_parameter("sun_dir", -_rig.sun.global_transform.basis.z)
	_rig.expose(eye, delta)


## THE DAYLIGHT'S LOOK (Docs/Lighting.md 10; the user, 2027-01-02: "all the
## lighting feels very flat"). The rig's own day has the even light from
## everywhere (ambient 1.2) as strong as the sun (1.1), so a brick's shaded
## side is nearly as bright as its lit one. Here, over the rig's numbers:
## a stronger, warmer sun; a weaker, bluer fill, more of it from the sky
## itself (so tops and sides differ) over a darker ground; a little more
## contrast and colour. By `day`: the night stays the rig's.
## `-- --old-light`: the rig's day, for an A/B.
const DAY_LOOK := {
	"sun": 1.7, "sun_tint": Color(1.0, 0.94, 0.84),
	"fill": 0.72, "fill_tint": Color(0.97, 0.99, 1.05), "sky_share": 0.5,
	"ground": Color(0.20, 0.24, 0.16), "top": Color(0.32, 0.51, 0.80),
	"exposure": 0.88, "contrast": 1.45, "saturation": 1.1,
}
var day_look := {} if "--old-light" in OS.get_cmdline_user_args() else DAY_LOOK
var _day_look_writes := -1
var _agx_contrast := -1.0


func _daylight(day: float) -> void:
	var env := _rig.env
	if _agx_contrast < 0.0:
		_agx_contrast = env.tonemap_agx_contrast
	if _sky_sun != null:
		_sky_sun.light_energy = _rig.sun.light_energy
		_sky_sun.light_color = _rig.sun.light_color
		_sky_sun.visible = _rig.sun.visible
		# The light itself turns every frame, or crisp shadows tick along; the
		# sky's disc in steps: each redraws the sky's light map.
		if _sky_sun.global_basis.z.angle_to(_rig.sun.global_basis.z) > 0.002:
			_sky_sun.global_basis = _rig.sun.global_basis
	_rig.sun.light_energy *= lerpf(1.0, float(day_look.get("sun", 1.0)), day)
	_rig.sun.light_color *= Color.WHITE.lerp(day_look.get("sun_tint", Color.WHITE), day)
	env.tonemap_exposure = lerpf(1.0, float(day_look.get("exposure", 1.0)), day)
	env.tonemap_agx_contrast = lerpf(_agx_contrast, float(day_look.get("contrast", _agx_contrast)), day)
	# Under water (or lava) the fill and the colour are the water's (MineDive).
	if water == null or int(water.get("_under_mode")) == 0:
		env.ambient_light_energy *= lerpf(1.0, float(day_look.get("fill", 1.0)), day)
		env.ambient_light_color *= Color.WHITE.lerp(day_look.get("fill_tint", Color.WHITE), day)
		env.ambient_light_sky_contribution = lerpf(LightRig.AMBIENT_SKY,
				float(day_look.get("sky_share", LightRig.AMBIENT_SKY)), day)
		var sat := lerpf(1.0, float(day_look.get("saturation", 1.0)), day)
		env.adjustment_enabled = sat != 1.0
		env.adjustment_saturation = sat
		env.adjustment_brightness = 1.0
	# The sky's own colours only when the rig wrote them (each write draws the
	# sky's light map again).
	if _rig.sky_writes == _day_look_writes:
		return
	_day_look_writes = _rig.sky_writes
	if day_look.has("ground"):
		_rig.sky_mat.ground_bottom_color = _rig.sky_mat.ground_bottom_color.lerp(day_look.ground, day)
	if day_look.has("top"):
		_rig.sky_mat.sky_top_color = _rig.sky_mat.sky_top_color.lerp(day_look.top, day)


## THE GROUND'S SUN SHADOWS (Lighting.md 10): a hill shades what is behind it.
## They were off (Docs/MineWorld.md 11: a fine grain on every lit brick). The
## grain was the soft edge: a low sun's shadow over brick steps is all edge,
## and a soft edge is drawn in dots. So here the sun casts crisp shadows (its
## size 0), and the disc in the sky, whose size that is too, is a light of its
## own that lights nothing. World view's cheaper Sun shadows choice, and
## `-- --no-ground-shadows`: the ground casts none, as before.
var _sky_sun: DirectionalLight3D = null


func _ground_shadows() -> bool:
	return int(WorldView.get_value("sun_shadows")) != 1 \
			and not "--no-ground-shadows" in OS.get_cmdline_user_args()


func _apply_ground_shadows() -> void:
	var on := _ground_shadows()
	var sun := _rig.sun
	if _sky_sun == null:
		_sky_sun = DirectionalLight3D.new()
		_sky_sun.name = "SkySun"
		_sky_sun.sky_mode = DirectionalLight3D.SKY_MODE_SKY_ONLY
		_sky_sun.light_angular_distance = sun.light_angular_distance
		_sky_sun.top_level = true   # turned in steps (_daylight)
		sun.add_child(_sky_sun)
		sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	sun.light_angular_distance = 0.0 if on else _rig.sun_angle
	# Soft: a caster further up the sun's way than this is drawn flat on the
	# shadow map's near side, and the soft edge, worked out from its distance,
	# spread over the whole shadow as dots (a floating island's, 130 m off).
	sun.directional_shadow_pancake_size = 20.0 if on else 300.0
	if _streamer != null:
		var r := 99 if on else -1
		if _streamer.shadow_radius != r:
			_streamer.shadow_radius = r
			_streamer.refresh_shadows()


## The light at the eye (Docs/MineWorld.md 18). The environment stays the open
## air's, so the sky, the trees, the water and everything else outdoors look
## the same from a cave mouth as from outside; the ground draws its own cells'
## light. What follows the eye's cell (BrickTerrain.sky_light_at): the
## exposure, so the eye opens up in a dark cave, and the first-person gun and
## arms (_held_light: they are always where the eye is).
func _eye_lights(eye: Vector3, delta: float) -> void:
	var stud := BrickWorld.get_stud_metres()
	var cell := Vector3i(floori(eye.x / stud), floori(eye.y / BrickTerrain.get_brick_metres()),
			floori(eye.z / stud))
	_eye_sky_in -= delta
	if cell != _eye_sky_cell or _eye_sky_in <= 0.0:
		_eye_sky_cell = cell
		_eye_sky_in = EYE_SKY_EVERY
		_eye_sky = BrickTerrain.sky_light_at(eye)
	# Eased: a level is a 20 % step, and the gun would flick at every cell.
	_cave_light = lerpf(_cave_light, sky_brightness(_eye_sky), 1.0 - exp(-delta / EYE_LIGHT_EASE))
	_cave_fog()
	# The sky's reflections stay on: the ground takes them down per pixel
	# (terrain.gdshader, SPECULAR); the held gun has its own dark box.
	_held_light(_cave_light, delta)
	_mat.set_shader_parameter("sun_dir", -_rig.sun.global_transform.basis.z)
	_rig.expose(eye, delta, false, _cave_light)


## The first-person gun and arms take the eye's light (Docs/MineWorld.md 18):
## everything else is lit by the open-air environment, and they are always
## where the eye is. Under the open sky nothing changes. Past that they move to
## their own render layer (HELD_LAYER), where an interior ReflectionProbe riding
## the camera gives them the eye's share of the ambient and no sky reflections
## (LightRig's ambient boxes do the same in rooms), and the sun skips them for
## a shadowless twin at the eye's share of the sun.
const HELD_LAYER := 1 << 11
var _held_box: ReflectionProbe = null
var _held_sun: DirectionalLight3D = null
var _held_on := false
var _held_scan := 0.0
const HELD_SCAN := 0.25


func _held_light(k: float, delta: float) -> void:
	if view == null or view.rig == null or view.camera == null:
		return
	if _held_box == null:
		_held_box = ReflectionProbe.new()
		_held_box.name = "HeldLight"
		_held_box.interior = true
		# Nothing drawn into it: no sky in the gun's reflections, no capture.
		_held_box.cull_mask = 0
		_held_box.update_mode = ReflectionProbe.UPDATE_ONCE
		_held_box.ambient_mode = ReflectionProbe.AMBIENT_COLOR
		_held_box.reflection_mask = HELD_LAYER
		_held_box.size = Vector3(4, 4, 4)
		_held_box.visible = false
		view.camera.add_child(_held_box)
		_held_sun = DirectionalLight3D.new()
		_held_sun.name = "HeldSun"
		_held_sun.shadow_enabled = false
		_held_sun.light_cull_mask = HELD_LAYER
		_held_sun.visible = false
		# A child with no transform of its own: the sun's direction.
		_rig.sun.add_child(_held_sun)
		_rig.sun.light_cull_mask &= ~HELD_LAYER
	var on := k < (0.97 if not _held_on else 0.985)
	if on:
		_held_box.ambient_color = _rig.env.ambient_light_color
		_held_box.ambient_color_energy = _rig.env.ambient_light_energy * k
		var raw := clampf((k - CAVE_DEEP_LIGHT) / (1.0 - CAVE_DEEP_LIGHT), 0.0, 1.0)
		_held_sun.light_color = _rig.sun.light_color
		_held_sun.light_energy = _rig.sun.light_energy * raw * raw
		_held_sun.visible = _rig.sun.visible
	_held_scan -= delta
	if on == _held_on and _held_scan > 0.0:
		return
	_held_scan = HELD_SCAN
	if on != _held_on:
		_held_on = on
		_held_box.visible = on
		if not on:
			_held_sun.visible = false
	# The gun's meshes change with the gun: looked for again each time.
	var mask := HELD_LAYER if on else 1
	for root: Node in [view.rig, view.arms, hands.off_item_view if hands != null else null]:
		if root == null:
			continue
		for n in root.find_children("*", "VisualInstance3D", true, false):
			if n is GeometryInstance3D:
				RenderLayers.set_layers(n as VisualInstance3D, mask)


## THE CAVE FADE (MineWorld.md 19): underground the caves are drawn only
## `_deep.radius` tiles round the eye, and past that a cave ends in nothing
## (the far tier has no caves). So in the dark the distance fades to black,
## ending where the drawn caves may end, by how dark the eye's cell is: none
## in the open, full in a closed cave. Under water or lava their own fog.
var _cave_fog_on := false
## Who laid the fog last: "" none, "cave", "view" (Distant Ground Off), or
## "water" (under water or lava: theirs; laid again on the way out).
var _fog_state := ""


func _cave_fog() -> void:
	if _rig == null or _rig.env == null or _deep == null:
		return
	var env: Environment = _rig.env
	if water != null and int(water.get("_under_mode")) != 0:
		_cave_fog_on = false
		if _fog_state == "view":
			env.fog_aerial_perspective = 0.0   # the water's fog is its own colour
		_fog_state = "water"
		return
	var k := clampf((1.0 - _cave_light) * 1.25 - 0.1, 0.0, 1.0) \
			if _deep.active and bool(WorldView.get_value("cave_fade")) and _deep.hall_reach(_eye()) <= 0.0 else 0.0
	if k <= 0.01:
		_cave_fog_on = false
		if ground_off():
			if _fog_state != "view":
				_view_fog(env)
				_fog_state = "view"
		elif _fog_state != "":
			env.fog_enabled = false
			_fog_state = ""
		return
	_fog_state = "cave"
	# The nearest place the drawn caves may end: across (tiles) or up/down
	# (sections, on their own grid: at least `down` whole sections below).
	var across := float(_deep.radius) * float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var updown := float(mini(_deep.up, _deep.down)) * float(BrickTerrain.get_deep_section_plates()) 			* BrickWorld.get_plate_metres()
	var reach := minf(across, updown)
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = Color.BLACK
	env.fog_light_energy = 0.0
	env.fog_density = k
	env.fog_depth_begin = reach * 0.55
	env.fog_depth_end = reach
	env.fog_depth_curve = 1.0
	env.fog_sky_affect = 0.0
	env.fog_sun_scatter = 0.0
	env.fog_aerial_perspective = 0.0
	_cave_fog_on = true


## Distant Ground Off's fog: by distance, the sky's own colour (aerial
## perspective 1: it is taken from the sky's radiance, so it follows the day),
## solid by the full-detail ground's edge.
func _view_fog(env: Environment) -> void:
	var reach := _detail_reach_m()
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = Color(0.75, 0.82, 0.9)
	env.fog_light_energy = 1.0
	env.fog_density = 1.0
	env.fog_depth_begin = reach * 0.45
	env.fog_depth_end = reach * 0.98
	env.fog_depth_curve = 1.0
	env.fog_sky_affect = 0.0
	env.fog_sun_scatter = 0.0
	env.fog_aerial_perspective = 1.0


## A level's brightness before the floor (0 at level 0, 1 at 15).
static func _sky_raw(level: float) -> float:
	var k0 := pow(SKY_LIGHT_CURVE, 15.0)
	return (pow(SKY_LIGHT_CURVE, 15.0 - level) - k0) / (1.0 - k0)


## A sky light level's brightness, as terrain.gdshader draws it.
static func sky_brightness(level: float) -> float:
	return lerpf(CAVE_DEEP_LIGHT, 1.0, _sky_raw(level))


func _unhandled_input(event: InputEvent) -> void:
	if _gate or event.is_echo():
		return
	# Fly / walk and the world menu are actions (F / B, M / Menu; rebindable,
	# Docs/Controller.md); the rest of these are developer keys.
	if InputMap.has_action(&"fly") and event.is_action_pressed(&"fly"):
		if _menu == null:
			set_on_foot(not on_foot)
			get_viewport().set_input_as_handled()
		return
	if InputMap.has_action(&"world_menu") and event.is_action_pressed(&"world_menu"):
		toggle_menu()
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action(&"helm") and event.is_action_pressed(&"helm") and boats != null and boats.aboard() != null:
		if boats.steering != null:
			boats.let_go()
		else:
			boats.take_helm()
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action(&"waypoints") and event.is_action_pressed(&"waypoints"):
		toggle_waypoints()
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey and event.pressed):
		return
	match (event as InputEventKey).keycode:
		KEY_F3:
			_show_readout = not _show_readout
			_update_hud()
		KEY_F4:
			_metrics.toggle()
		KEY_T:
			# An hour on: the crops get it too (the clock moves, not just the sky).
			world_time += DAY_SECONDS / 24.0
			_time = fposmod(world_time / DAY_SECONDS, 1.0)


## The world generation menu, opened the way the pause menu opens
## (menu/core/MenuManager.gd): a canvas layer of its own above everything,
## the tree PAUSED so nothing in the world -- camera, walker, pawn, gun,
## builder -- sees a click or a key, the mouse freed, and put back on close.
## On the HUD layer it was a PanelContainer, whose mouse filter passes a click
## on its empty parts on to the game: the walker took the mouse and the
## camera turned under the menu.
func toggle_menu() -> void:
	if _menu != null:
		_menu.call("_close")
		return
	_menu_prev_mouse = Input.mouse_mode
	_menu_layer = CanvasLayer.new()
	_menu_layer.name = "WorldGenMenuLayer"
	_menu_layer.layer = 80
	_menu_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_menu_layer)
	# A MenuScreen: full screen, dimmed backdrop that takes every click.
	_menu = Menu.new()
	_menu.name = "WorldGenMenu"
	_menu.setup(self)
	_menu_layer.add_child(_menu)
	if not designer_back.is_empty():
		_menu.open_designer.call_deferred(designer_back)
		designer_back = {}
	# The world stops here, not by pausing the tree: SceneTree.paused cannot
	# be set while the engine holds the tree suspended (run from the editor,
	# "Pause state cannot be modified while suspended"), and then nothing
	# stopped. Disabling this node stops every child of it -- camera, pawn,
	# walker, gun, builder, streaming -- and the menu's layer, ALWAYS, alone
	# takes input.
	process_mode = Node.PROCESS_MODE_DISABLED
	# PlayerCamera turns on mouse motion whenever it counts itself captured,
	# whatever the mouse mode says: release it the camera's own way.
	_menu_cam_captured = cam != null and bool(cam.get("_captured"))
	if cam != null:
		cam._set_captured(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## THE WORLD VIEW MENU (world_view_menu.gd; Docs/MineWorld.md 22): its own
## layer, over the world menu when opened from it.
func open_view_menu(over: CanvasLayer = null) -> void:
	var layer := CanvasLayer.new()
	layer.name = "WorldViewLayer"
	layer.layer = (over.layer + 1) if over != null else 80
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)
	var m: Control = load("res://scripts/terrain/world_view_menu.gd").new()
	m.name = "WorldViewMenu"
	m.setup(self, layer)
	layer.add_child(m)


## Put WorldView's values in, now, in play: the radii follow at once (the
## streamer and deep tier fill out or drop), the far tier is laid out again on
## the workers and swapped in, the overlay goes on or off, the cave light and
## fade change.
func apply_view() -> void:
	var near := int(WorldView.get_value("detail_tiles"))
	if water != null:
		water.set_near_tiles(near)
	if _streamer != null:
		_streamer.near_radius = near
		_streamer.keep_radius = near + 2
	if _deep != null:
		_deep.radius = int(WorldView.get_value("cave_tiles"))
		_deep.up = clampi(ceili(_deep.radius / 2.0), 1, 4)
		_deep.down = _deep.up
	if _trees != null and not is_equal_approx(_trees.cull_m, _tree_reach()):
		_trees.set_reach(_tree_reach(), _tree_keep(_tree_reach()))
	var on := bool(WorldView.get_value("chamfer"))
	if on != _overlay_on:
		_overlay_on = on
		BrickTerrain.set_behind_faces(on and not ("--no-behind" in OS.get_cmdline_user_args()))
		if bricks != null:
			bricks.set_enabled(on)
	TerrainCoarse.detail = mini(int(WorldView.get_value("far_detail")), 2)
	# Ground detail (Docs/TerrainRegions.md 14): every tile's and cave
	# section's detail layers drawn to the new reach.
	var ds: float = TerrainTile.DETAIL_SCALES[int(WorldView.get_value("ground_detail"))]
	if ds != TerrainTile.detail_scale:
		TerrainTile.detail_scale = ds
		var all: Array = _streamer.tiles() if _streamer != null else []
		if _deep != null:
			all.append_array(_deep.get_children())
		if _streamer != null and _streamer.scatter_radius >= -1:
			_streamer.detail_radius = _detail_radius()
			_streamer.apply_detail_ring()
		for t in all:
			if t is TerrainTile:
				(t as TerrainTile).apply_detail_scale()
		# The cave sections' reach follows the detail's (TerrainDeep.apply_reach).
		if _deep != null:
			_deep.apply_reach()
		if _islands != null:
			_islands.apply_reach()
	var far := _camera_far()
	if walker != null:
		walker.camera.far = far
	if cam != null:
		cam.far = far
	if _far != null:
		_far.visible = not ground_off()
	_apply_shadow_reach()
	_fog_state = ""   # the view fog laid again (its reach may have changed)
	_apply_cave_light()


## Darkest cave light: the ground's (and its studs') floor, and the exposure's.
func _apply_cave_light() -> void:
	var f := float(WorldView.get_value("cave_light"))
	CAVE_DEEP_LIGHT = maxf(f, 0.001)
	for m in [_mat, TerrainTile.sky_stud_material()]:
		if m != null:
			(m as ShaderMaterial).set_shader_parameter(&"sky_light_floor", f)


func menu_closed() -> void:
	_menu = null
	if _menu_layer != null:
		_menu_layer.queue_free()
		_menu_layer = null
	process_mode = Node.PROCESS_MODE_INHERIT
	if PlayerCamera.hands_off:
		return
	if _menu_cam_captured and cam != null:
		cam._set_captured(true)
	elif _menu_prev_mouse == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func menu_is_open() -> bool:
	return _menu != null


## The inventory screen (E or Tab from the items hands). Unlike the world
## generation menu the world keeps running, Minecraft's way: the screen takes
## every key while open (InventoryScreen._input), the mouse is freed the
## camera's own way (so the pawn's controller and the arsenal, which act only
## on a captured mouse, go quiet), and the flight is held (`walker.frozen`:
## it reads WASD itself). On foot the pawn still falls, swims, is hit.
func toggle_inventory() -> void:
	if _inv_screen != null:
		_inv_screen.close_screen()
		return
	if _menu != null:
		return
	_inv_prev_mouse = Input.mouse_mode
	_inv_layer = CanvasLayer.new()
	_inv_layer.name = "InventoryLayer"
	_inv_layer.layer = 70
	_inv_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_inv_layer)
	_inv_screen = InventoryScreen.new()
	_inv_screen.name = "InventoryScreen"
	_inv_screen.setup(builder.inv, self)
	_inv_layer.add_child(_inv_screen)
	# The hotbars are in the screen; the HUD behind it would only clutter it.
	_hud_layer.visible = false
	if walker != null:
		_inv_walker_frozen = walker.frozen
		if not on_foot:
			walker.frozen = true
	_inv_cam_captured = cam != null and bool(cam.get("_captured"))
	if cam != null:
		cam._set_captured(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func inventory_closed() -> void:
	_inv_screen = null
	builder.inv.close_chest()
	_hud_layer.visible = true
	if _inv_layer != null:
		_inv_layer.queue_free()
		_inv_layer = null
	if walker != null:
		walker.frozen = _inv_walker_frozen
	if PlayerCamera.hands_off:
		return
	if _inv_cam_captured and cam != null:
		cam._set_captured(true)
	elif _inv_prev_mouse == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func inventory_open() -> bool:
	return _inv_screen != null or (seq_panel != null and is_instance_valid(seq_panel))


## RMB on a sequencer: its program editor (Docs/MineWiring.md 25).
var seq_panel: SequencerPanel = null


func open_sequencer(c: Vector3i) -> void:
	if wiring == null or not wiring.devices.has(c) or _menu != null or inventory_open():
		return
	seq_panel = SequencerPanel.open_on(self, wiring, c)


func sequencer_closed(p: SequencerPanel) -> void:
	if seq_panel == p:
		seq_panel = null


## RMB on a chest: its slots borrowed by the inventory, the screen open on it.
func open_chest(key: String) -> void:
	if chests == null or not chests.chests.has(key):
		return
	if chests.locked(key):
		PuzzleSites.say(wiring, "[rattle -- the chest is locked]")
		return
	if _inv_screen != null:
		_inv_screen.close_screen()
	if MineChests.is_smelter(chests.item_of(key)):
		# A furnace: its input, fuel and output in the screen (Docs/Inventory.md 15).
		chests.settle_furnaces()
		builder.inv.open_chest(key, chests.slots_of(key),
				str(ItemCatalog.get_def(chests.item_of(key)).get("name", "Furnace")), "furnace", chests.item_of(key))
		toggle_inventory()
		return
	if not MineChests.is_container(chests.item_of(key)):
		# A station: the screen opens on what it makes, Minecraft's crafting
		# table / furnace screen (Docs/Inventory.md 12, 14).
		toggle_inventory()
		if _inv_screen != null:
			_inv_screen.open_station(chests.item_of(key))
		return
	builder.inv.open_chest(key, chests.slots_of(key),
			str(ItemCatalog.get_def(chests.item_of(key)).get("name", "Chest")), "", chests.item_of(key))
	toggle_inventory()


## RMB on a dispenser or dropper (Docs/MineWiring.md 19): its slots in the
## chest screen, borrowed under its own key (WiringTraps.slot_key).
func open_wire_slots(cell: Vector3i, slots: Array, title: String) -> void:
	if _inv_screen != null:
		_inv_screen.close_screen()
	builder.inv.open_chest(WiringTraps.slot_key(cell), slots, title)
	toggle_inventory()


## A dispenser taken while its slots are open: the screen lets go of them.
func close_wire_slots(key: String) -> void:
	if builder == null or builder.inv.chest_key != key:
		return
	if _inv_screen != null:
		_inv_screen.close_screen()
	builder.inv.close_chest()


## Shift + RMB on a backpack put down (zylanntest's): it is worn. If one was
## worn already they swap -- yours stands where the other stood, its contents
## in it. Its contents come along either way (they are the backpack's).
func take_backpack(key: String) -> void:
	if chests == null or not chests.chests.has(key):
		return
	var id := chests.item_of(key)
	var block: Vector3i = chests.chests[key].block
	var picked := ItemStack.make(id, 1)
	picked.contents = chests.slots_of(key)
	chests.remove(key)
	var inv: Inventory = builder.inv
	var old := inv.backpack
	inv.set_slot(Inventory.addr(&"backpack"), picked)
	if old != null:
		chests.place(block, old.contents, true, old.id)
	inv.changed.emit()
	world_items_changed()


## The fire and smelt of the furnace `key` (the screen's arrow and flame).
func furnace_state(key: String) -> Dictionary:
	return chests.furnace_state(key) if chests != null else {}


## The stations in reach of the player (the crafting list's).
func stations_near() -> Array:
	var feet := player_feet_local()
	if chests == null or feet == Vector3.INF:
		return []
	return chests.stations_near(feet + Vector3(0, 0.8, 0))


## Where the player stands, in the terrain frame (dropped items, chests).
func player_feet_local() -> Vector3:
	if on_foot and pawn != null:
		return to_local(pawn.feet())
	if walker != null:
		return to_local((walker as Node3D).global_position)
	return Vector3.INF


## Move the player by `by` (terrain frame): a piston's moving bricks carry or
## shove whoever is in their way (Docs/MineWiring.md 18).
func shove_player_local(by: Vector3) -> void:
	var g := global_transform.basis * by
	if on_foot and pawn != null:
		pawn.body.global_position += g
	elif walker != null:
		(walker as Node3D).global_position += g


## A stack thrown from the player (Q in the screen, a held stack with no
## room on close): it lands a little in front.
func drop_from_player(s: ItemStack) -> void:
	if drops == null or s == null:
		return
	var feet := player_feet_local()
	if feet == Vector3.INF:
		return
	var fwd := Vector3.FORWARD
	if cam != null:
		var f := to_local(cam.global_position - cam.global_transform.basis.z) - to_local(cam.global_position)
		fwd = Vector3(f.x, 0, f.z).normalized() if Vector3(f.x, 0, f.z).length() > 0.01 else fwd
	drops.spawn(s, feet + Vector3(0, 1.2, 0) + fwd * 0.4, fwd * 3.0 + Vector3(0, 1.5, 0))


## The world menu's Survival box (Docs/Inventory.md 7): this world's game
## mode, at once, saved with its changes.
## Farm trouble on or off for this world (Docs/MineFarming.md 18): every plot
## is brought up to now first, so the time already passed keeps the old rule.
func set_farm_trouble(on: bool) -> void:
	if on == FarmPlant.trouble:
		return
	if farming != null:
		farming.settle_all()
	FarmPlant.trouble = on
	_world_dirty = true
	print("[mine] farm trouble: %s" % ("on" if on else "off"))


func set_survival(on: bool) -> void:
	survival = on
	builder.inv.creative = not on
	builder.inv.changed.emit()
	_world_dirty = true
	print("[mine] game mode: %s" % ("survival" if on else "creative"))


## A chest or a dropped item changed: the save is out of date.
func world_items_changed() -> void:
	_world_dirty = true


## FELLING (Docs/Inventory.md 13). The tree a ray meets (terrain frame), as
## TerrainTrees.ray gives it, or {}.
func tree_ray(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
	return _trees.ray(from, dir, reach) if _trees != null else {}


## Cut down the tree whose trunk is at `cell`: gone from the world and its
## save. Returns what it was made of, {"wood": cells, "leaves": cells}, or {}
## if none stood there.
func fell_tree(cell: Vector2i) -> Dictionary:
	if _trees == null:
		return {}
	var variant := _trees.fell(cell)
	if variant < 0:
		return {}
	_world_dirty = true
	print("[mine] tree felled at %s (variant %d)" % [cell, variant])
	var got := Trees.yield_cells(variant).duplicate()
	got["variant"] = variant
	return got


## A sapling grown into a tree (MineFarming, Docs/MineFarming.md 17).
func plant_tree(cell: Vector3i, variant: int) -> bool:
	if _trees == null:
		return false
	_trees.plant_tree(cell, variant)
	_world_dirty = true
	print("[mine] tree grown at %s (variant %d)" % [cell, variant])
	return true


# ---------------------------------------------------------------------------
# The pause menu (Escape): the game's own (menu/core/MenuManager.gd), allowed
# here through terrain_scene.gd and BrickcityMenuHost's scene hooks.

## The menu gate turns this on to open the pause menu the player's way.
var _gate_pause_ok := false


func pause_allowed() -> bool:
	return (not _gate or _gate_pause_ok) and _menu == null and _inv_screen == null


## Entries this scene adds to the pause menu.
## The HUD's two lines of controls, from the bindings and the device in use
## (InputDefaults.prompt; Docs/Controller.md 3): the keys, or the pad's buttons
## once the pad is played. MineBuilder calls it again when the device changes.
func refresh_hints() -> void:
	if kit == null or kit.hud == null:
		return
	var P := func(a: StringName) -> String: return InputDefaults.prompt(a)
	var move := "Left Stick" if InputDefaults.pad_last else "WASD"
	kit.hud.hint_lines = PackedStringArray([
		"%s move · %s sprint · %s jump · %s fly · %s fire / break · %s aim / place · %s reload" % [move,
				P.call(&"sprint"), P.call(&"jump"), P.call(&"fly"), P.call(&"fire"), P.call(&"aim"), P.call(&"reload")],
		"%s / %s: the hand · %s other hotbar · %s off-hand up/down · %s quick slot · %s block shape · %s items · %s %s" % [
				P.call(&"hotbar_prev"), P.call(&"hotbar_next"), P.call(&"bar_swap"),
				InputDefaults.prompt_hold(&"offhand_up"), InputDefaults.prompt_hold(&"quick_slot"),
				P.call(&"shape_next"), P.call(&"items"),
				P.call(&"pause") if InputDefaults.pad_last else P.call(&"world_menu"),
				"pause" if InputDefaults.pad_last else "world"]])


func pause_menu_entries() -> Array:
	return [{"label": "World generation...", "tooltip": "Change how the world is generated (M).",
		"action": func() -> void:
			MenuManager.close_pause()
			toggle_menu()}]


## The pause menu closed: MenuManager has put the mouse mode back; the camera
## is told too, so its own idea of being captured agrees.
func pause_closed() -> void:
	if PlayerCamera.hands_off or _menu != null:
		return
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and on_foot and cam != null:
		cam._set_captured(true)


# ---------------------------------------------------------------------------
# Saving the world's changes

func _save_dir() -> String:
	if _gate:
		# One folder per checkout: every worktree's runs share user://, and
		# two chats' gates on the same world wrote and deleted each other's
		# region files (--gate's save check lost a region when another
		# chat's --gate=multibreak ran beside it, 2026-11-30).
		return UserPaths.DEV + "mine_saves/%08x/" % (ProjectSettings.globalize_path("res://").hash() & 0xffffffff)
	return (UserPaths.DEV + "mine_plain/") if plain else (UserPaths.SAVES + "mine_world/")


## One file per seed AND generator settings: an edit means nothing against
## a different field. A DESIGNED world has an id of its own instead
## (Docs/WorldDesigner.md): it keeps its edits while its design and settings
## change. The id of one designed over a plain world is that world's stem, so
## its saves stay its saves.
func save_path() -> String:
	var id := str(settings.get("world_id", ""))
	if id != "":
		return _save_dir() + id + ".edits"
	var key := "%s|%d" % [JSON.stringify(settings.get("gen", {}), "", true), int(settings.get("seed", 0))]
	return _save_dir() + "%d_%08x.edits" % [int(settings.get("seed", 0)), key.hash() & 0xffffffff]


## The world's id: its saves' stem.
func world_id() -> String:
	return save_path().get_file().get_basename()


## The designed worlds saved (the menu's My worlds).
func designed_worlds() -> Array:
	return Design.worlds(_save_dir())


## The regions of this world with saved edits (Vector2i, get_region_studs).
func edited_regions() -> Array:
	return Design.edited_regions(path_for_regions().get_basename())


func regions_dir() -> String:
	return _regions_dir(path_for_regions())


## Would `s` without an id open a plain world that was designed since?
func designed_plain(s: Dictionary) -> bool:
	var was := settings
	settings = s.duplicate(true)
	settings.erase("world_id")
	var stem := save_path().get_basename()
	settings = was
	return FileAccess.file_exists(stem + ".world")


## The towns built in this world that `now` (settings with a design) has not
## in the same place: each as MineBuildings.towns_near has it.
func built_towns_gone(now: Dictionary) -> Array:
	var off: Dictionary = now.design.towns.off
	var kept := {}
	for e: Dictionary in now.design.towns.extra:
		kept["x%s" % str(e.id)] = true
	var out: Array = []
	for key: String in MineBuildings.towns_done:
		var t := {}
		if key.begins_with("x"):
			if not kept.has(key):
				for e: Dictionary in MineBuildings.town_extra:
					if "x%s" % str(e.id) == key:
						t = MineBuildings.town_extra_plan(e)
		elif off.has(key) and not MineBuildings.town_off.has(key):
			var p := key.split(",")
			t = MineBuildings.town_at(int(settings.seed), Vector2i(int(p[0]), int(p[1])))
		if not t.is_empty():
			# Only plots something was built on.
			t.plots = t.plots.filter(func(pl: Array) -> bool: return building_at(pl[0], Vector2i(int(pl[1].x), int(pl[1].z))))
			if not (t.plots as Array).is_empty():
				t["key"] = key
				out.append(t)
	return out


## The temples and dungeons built here that `now`'s design takes away.
func built_sites_gone(now: Dictionary) -> Array:
	return preload("res://scripts/terrain/design_sites.gd").built(wiring, int(settings.seed), now.design,
			floori(float(settings.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres()))


## Did a town's tower go up on this plot?
func building_at(corner: Vector2i, size: Vector2i) -> bool:
	var plot := Rect2i(corner, size)
	for b: Dictionary in MineBuildings.registry:
		if plot.has_point(Vector2i(int((b.lo.x + b.hi.x) / 2.0), int((b.lo.z + b.hi.z) / 2.0))):
			return true
	return false


## generate(), first thing: the design the settings bring, or the one kept for
## a plain world that was designed since. Kept again in the world's file, and
## the areas the player gave up (`clear_rects`) taken out of its saves while
## nothing of it is loaded.
func _open_design() -> void:
	var rects: Array = settings.get("clear_rects", [])
	var sites: Array = settings.get("clear_sites", [])
	settings.erase("clear_rects")
	settings.erase("clear_sites")
	if str(settings.get("world_id", "")) == "":
		var stem := save_path().get_basename()
		var kept := Design.load_world(stem + ".world")
		if not kept.is_empty():
			var full := Presets.complete(kept)
			full["design"] = kept.get("design", {})
			full["world_id"] = stem.get_file()
			settings = full
	settings["design"] = Design.complete(settings.get("design", {}))
	if str(settings.get("world_id", "")) == "":
		return
	Design.save_world(save_path().get_basename() + ".world", settings)
	if not rects.is_empty() or not sites.is_empty():
		print("[mine] design: %d changed cells cleared in %d areas" % [
				Design.clear_saved(save_path().get_basename(), rects, sites), rects.size() + sites.size()])


## The brick fill's calibration file: per seed, generator AND fill settings
## (a calibration means nothing for other ground or other shares).
func _brick_calibration_path(fill: Dictionary) -> String:
	var f := fill.duplicate(true)
	f.erase("fitted")
	f.erase("calibrated")
	f.erase("fit_top")   # the top course is not in the calibration's sample
	var key := "%s|%d|%s" % [JSON.stringify(settings.get("gen", {}), "", true), int(settings.get("seed", 0)),
			JSON.stringify(f, "", true)]
	return _save_dir() + "%d_%08x.bricks" % [int(settings.get("seed", 0)), key.hash() & 0xffffffff]


func _load_brick_calibration(fill: Dictionary) -> Dictionary:
	var path := _brick_calibration_path(fill)
	if not FileAccess.file_exists(path):
		return {}
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d if d is Dictionary else {}


## A calibration just made (not one applied from the file) written beside the
## world's edits; TerrainFit says which (its "kept").
func _save_brick_calibration(fill: Dictionary) -> void:
	var cal: Dictionary = TerrainFit.get_calibration()
	if cal.has("library_ms"):
		print("[mine] ground bricks: calibration %s (%.0f ms), library %.0f ms" % [
				"kept" if bool(cal.get("kept", false)) else "made", float(cal.get("calibration_ms", 0.0)), float(cal.library_ms)])
	if not cal.has("scales") or bool(cal.get("kept", false)):
		return
	DirAccess.make_dir_recursive_absolute(_save_dir())
	var f := FileAccess.open(_brick_calibration_path(fill), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"scales": cal.scales, "version": cal.version}))


func _load_edits() -> int:
	var path := save_path()
	var n := 0
	_migrate_old = false
	# The one-file save worlds were made with: loaded, and every region left
	# changed, so the next save writes them all and drops this file.
	if FileAccess.file_exists(path):
		var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
		if f != null and f.get_buffer(4).get_string_from_ascii() == SAVE_MAGIC:
			var fmt := f.get_32()
			var field := f.get_32()
			if fmt != SAVE_FORMAT or field != BrickTerrain.get_field_version():
				push_warning("[mine] %s is from another format or field; not loaded" % path)
			else:
				n += BrickTerrain.set_edits(f.get_buffer(f.get_32() * 13))
				_migrate_old = true
	# Region files (Docs/MineWorld.md 9), newer than the one file if both.
	var rdir := _regions_dir(path)
	var d := DirAccess.open(rdir)
	if d != null:
		for file in d.get_files():
			if not file.ends_with(".edits"):
				continue
			var rf := FileAccess.open_compressed(rdir.path_join(file), FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
			if rf == null or rf.get_buffer(4).get_string_from_ascii() != REGION_MAGIC:
				continue
			if rf.get_32() != REGION_FORMAT or rf.get_32() != BrickTerrain.get_field_version():
				push_warning("[mine] %s is from another format or field; not loaded" % file)
				continue
			rf.get_32()   # rx
			rf.get_32()   # rz
			n += BrickTerrain.set_edits(rf.get_buffer(rf.get_32() * 13))
	if not _migrate_old:
		BrickTerrain.take_dirty_regions()   # what was loaded is what is saved
	return n


## The water, beside the edits (Docs/MineWater.md 11): each cell that differs
## from the world as generated (BrickFluid.get_save), loaded after the edits
## and every cell woken, so a river that was running runs on.
const FLUID_MAGIC := "BCWF"
const FLUID_FORMAT := 1
## BrickFluid.change_count() when the water was last written.
var _fluid_saved_at := -1


static func _fluid_path(edits_path: String) -> String:
	return edits_path.get_basename() + ".fluid"


func _load_fluid() -> int:
	var path := _fluid_path(save_path())
	if not FileAccess.file_exists(path):
		return 0
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null or f.get_buffer(4).get_string_from_ascii() != FLUID_MAGIC or f.get_32() != FLUID_FORMAT:
		push_warning("[mine] %s is from another format; not loaded" % path)
		return 0
	var n := f.get_32()
	return BrickFluid.set_save(f.get_buffer(n))


## The pieces that came off the ground, beside the edits (Docs/TerrainCollapse.md 5).
const PIECES_MAGIC := "BCMP"
const PIECES_FORMAT := 1


static func _pieces_path(edits_path: String) -> String:
	return edits_path.get_basename() + ".pieces"


## The blocks the player laid, each one brick (BrickTerrain.mark_placed,
## Docs/TerrainBond.md 1): 4 ints a cell, beside the edits. No file: none.
const PLACED_MAGIC := "BCPB"
const PLACED_FORMAT := 1


static func _placed_path(edits_path: String) -> String:
	return edits_path.get_basename() + ".placed"


func _load_placed() -> void:
	var path := _placed_path(save_path())
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null or f.get_buffer(4).get_string_from_ascii() != PLACED_MAGIC or f.get_32() != PLACED_FORMAT:
		push_warning("[mine] %s is from another format; not loaded" % path)
		return
	var n := f.get_32()
	var cells := f.get_buffer(n).to_int32_array()
	BrickTerrain.set_placed(cells)


func _load_pieces() -> void:
	var path := _pieces_path(save_path())
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null or f.get_buffer(4).get_string_from_ascii() != PIECES_MAGIC or f.get_32() != PIECES_FORMAT:
		push_warning("[mine] %s is from another format; not loaded" % path)
		return
	var n := f.get_32()
	var saved = bytes_to_var(f.get_buffer(n))
	if saved is Array:
		collapse.restore(saved)


## The player's items, beside the edits (Docs/Inventory.md 3.2): JSON, the
## inventory's own `to_dict`. No file: the starting kit.
var _inv_dirty := false
## The world's own items (chests, drops) or its mode changed (Docs/Inventory.md 6-7).
var _world_dirty := false
## The inventory came from the character already: a world generated after
## keeps it.
var _inv_loaded := false
## This world's game mode (Docs/Inventory.md 7): saved in its world file.
var survival := false
## The world file's felled trees, until the trees are made (generate).
var _felled_load: Array = []
## And its trees grown from saplings (Docs/MineFarming.md 17).
var _planted_load: Array = []


static func _inventory_path(edits_path: String) -> String:
	return edits_path.get_basename() + ".inv"


func _load_inventory() -> void:
	var path := _inventory_path(save_path())
	var world = null
	if FileAccess.file_exists(path):
		world = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (world is Dictionary):
		world = {}
	var inv: Inventory = builder.inv
	var first := not _inv_loaded
	if first:
		# The character's own (Docs/Inventory.md 6), once: after this the same
		# inventory goes from world to world with the player.
		inv = Inventory.new()
		var ok := inv.from_dict(CharacterSave.load_from(character_path()).items)
		var how := "the character's"
		if not ok and world.has("hotbar_0"):
			# A world file from before stage 6 held the inventory: it is the
			# character's now (once -- the character has one from then on).
			ok = inv.from_dict(world)
			how = "taken from the old world file"
			_inv_dirty = true
		if not ok:
			inv.seed_default()
			how = "the starting kit"
		print("[mine] inventory: %s" % how)
		if builder.inv.changed.is_connected(_on_inventory_changed):
			builder.inv.changed.disconnect(_on_inventory_changed)
		builder.set_inventory(inv)
		inv.changed.connect(_on_inventory_changed)
		if hands != null:
			hands.set_inventory(inv)
		_inv_loaded = true
	# The world's game mode (stage 7). A file from before kept the inventory's
	# own "creative" flag.
	survival = bool(world.get("survival", not bool(world.get("creative", true))))
	var fl = world.get("felled", [])
	_felled_load = fl if fl is Array else []
	# Farm trouble, this world's (on unless it was turned off). A gate keeps
	# its own (farm_gate.gd turns it off for its certain checks).
	if not _gate:
		FarmPlant.trouble = bool(world.get("farm_trouble", true))
	var pl = world.get("planted", [])
	_planted_load = pl if pl is Array else []
	# Buildings stamped into the ground (Docs/TerrainBuildings.md): their
	# balance records, and the towns already laid.
	MineBuildings.from_save(world.get("buildings", []))
	MineBuildings.towns_from_save(world.get("towns", []))
	PuzzleTemple.from_save(world.get("temples", {}))
	DungeonWorld.from_save(world.get("dungeon_world", {}))
	# The world clock (Docs/MineFarming.md 4); a world from before starts at
	# the old morning hour.
	world_time = maxf(float(world.get("time", 0.30 * DAY_SECONDS)), 0.0)
	_time_saved = world_time
	if not _gate:
		_time = fposmod(world_time / DAY_SECONDS, 1.0)
	inv.creative = not survival
	if first and how_kit_added(inv):
		_inv_dirty = true
	# A world file from before stage 11 (format < 3) counted blocks in bricks.
	Inventory.units_in_bricks = int(world.get("format", 3)) < 3 and not world.is_empty()
	if chests != null:
		chests.inv = inv
		chests.restore(world.get("chests", {}))
	if wiring != null:
		wiring.restore(world.get("wiring", {}))
	if drops != null:
		drops.inv = inv
		drops.restore(world.get("drops", []))
	if mobs != null:
		mobs.restore(world.get("mobs", {}))
	Inventory.units_in_bricks = false
	_world_dirty = false
	builder._refresh_bar()


## Kit added since a save was made (creative only: a survival player who
## used theirs up must not get more each load). True if anything was added.
func how_kit_added(inv: Inventory) -> bool:
	if not inv.creative:
		return false
	var added := false
	if inv.ensure_item(&"mega_pickaxe", &"pickaxe"):
		print("[mine] Mega Pickaxe added to the inventory")
		added = true
	if inv.ensure_item(&"chest", &"mega_pickaxe"):
		print("[mine] chests added to the inventory")
		added = true
	for st in [&"workbench", &"furnace", &"grenade"]:
		if inv.ensure_item(st):
			print("[mine] %s added to the inventory" % st)
			added = true
	# Farming (Docs/MineFarming.md 20): the tools, wheat seeds and compost --
	# the other seeds, saplings and farm things are in the Creative tab. Every
	# crop's seed in the kit filled a fresh character's bags, and a harvest
	# then fell on the ground.
	# Wiring (Docs/MineWiring.md): cable tiles, levers and lamps are in the
	# creative catalog, not the kit -- the kit's storage starts empty
	# (--gate=inventory counts on it).
	for it in [&"hoe", &"scythe", &"watering_can", &"wheat_seeds", &"compost"]:
		if ItemCatalog.has(it) and inv.ensure_item(it):
			print("[mine] %s added to the inventory" % it)
			added = true
	return added


## Where the character (and so the inventory) is kept: the player's file, or
## a scripted pass's own.
const GATE_CHARACTER := UserPaths.DEV + "character_gate.json"


func character_path() -> String:
	if _gate:
		return GATE_CHARACTER
	return (UserPaths.DEV + "character_plain.json") if plain else CharacterSave.PATH


## The inventory into the character file: read it, change only `items`,
## write it (PlayerKit does the same with the guns and the level, so neither
## loses the other's). A small file, on this thread, only when it changed.
func save_character() -> void:
	var s := CharacterSave.load_from(character_path())
	s.items = builder.inv.to_dict()
	DirAccess.make_dir_recursive_absolute(character_path().get_base_dir())
	s.save(character_path())


func _on_inventory_changed() -> void:
	_inv_dirty = true


## The items' icons and spin frames, rendered once as the scene loads
## (ItemIcons: one render, no read-back); the HUD redraws with them.
func _build_item_icons() -> void:
	var t0 := Time.get_ticks_usec()
	await ItemIcons.build(self)
	print("[mine] item icons: %s; main thread %.0f ms making them, %.0f reading them back; ready after %.0f ms (%.0f of it a worker's)" % [
			"%d items x %d frames" % [ItemCatalog.ids().size(), ItemIcons.FRAMES] if ItemIcons.ready
			else "none (no renderer)", ItemIcons.made_ms, ItemIcons.read_ms,
			(Time.get_ticks_usec() - t0) / 1000.0, ItemIcons.worker_ms])
	if builder != null:
		builder._refresh_bar()


## Write the changes if there are any unsaved. `wait`: now, on this thread
## (leaving, generating); otherwise on a worker, checked next frame.
## `fluid`: the water's part, made already (BrickFluid.take_save); without it
## it is made here, on this thread.
func save_edits(wait := false, fluid := {}) -> void:
	_water_wait = -1.0
	if boats != null and not settings.is_empty():
		boats.save(save_path().get_basename() + ".boats")
	if _save_task >= 0:
		if not wait and not WorkerThreadPool.is_task_completed(_save_task):
			return
		WorkerThreadPool.wait_for_task_completion(_save_task)
		_save_task = -1
	var fluid_at := int(fluid.get("count", BrickFluid.change_count()))
	var farm_dirty := farming != null and farming.store.has_dirty()
	# Creatures penned in or near the player are saved each time (section 11 of
	# Docs/MineCreatures.md): they move, so there is always something to write.
	var mobs_save := mobs.to_save() if mobs != null else {}
	var mobs_dirty := mobs != null and mobs.wants_save()
	if (not _edits_dirty and not _inv_dirty and not _world_dirty and fluid_at == _fluid_saved_at
			and not farm_dirty and not mobs_dirty) or settings.is_empty():
		return
	_edits_dirty = false
	_world_dirty = false
	if _details_dirty:
		_details_dirty = false
		_save_details()
	if hands != null:
		hands.sync_ammo()
	if _inv_dirty:
		_inv_dirty = false
		save_character()
	# The world file: only what is the world's (stage 6).
	var inv_save := {"format": 3, "survival": survival,
			"felled": _trees.felled_list() if _trees != null else _felled_load, "time": world_time,
			"planted": _trees.planted_list() if _trees != null else _planted_load,
			"farm_trouble": FarmPlant.trouble,
			"buildings": MineBuildings.to_save(), "towns": MineBuildings.towns_to_save(),
			"temples": PuzzleTemple.to_save(), "dungeon_world": DungeonWorld.to_save(),
			"mobs": mobs_save}
	_time_saved = world_time
	var farm_regions: Array = farming.store.take_dirty() if farming != null else []
	if chests != null:
		inv_save["chests"] = chests.to_save()
	if wiring != null:
		inv_save["wiring"] = wiring.to_save()
	if drops != null:
		inv_save["drops"] = drops.to_save()
	var inv_text := JSON.stringify(inv_save, "\t")
	_fluid_saved_at = fluid_at
	# Only the regions edited since the last save (Docs/MineWorld.md 9): it
	# packed every edit of the world here, on the main thread, each autosave.
	var t_save := Time.get_ticks_usec()
	var regions: Array = []
	var dirty := BrickTerrain.take_dirty_regions()
	for i in range(0, dirty.size(), 2):
		regions.append([dirty[i], dirty[i + 1], BrickTerrain.get_region_edits(dirty[i], dirty[i + 1])])
	var migrate := _migrate_old
	var rdir := _regions_dir(path_for_regions())
	var fluid_bytes: PackedByteArray = fluid.bytes if fluid.has("bytes") else BrickFluid.get_save()
	var piece_bytes := var_to_bytes(collapse.to_save())
	var placed_bytes := BrickTerrain.get_placed().to_byte_array()
	var path := save_path()
	var dir := _save_dir()
	var field := BrickTerrain.get_field_version()
	var write := func() -> void:
		DirAccess.make_dir_recursive_absolute(dir)
		# The regions first: a world moving off the one-file save drops that
		# file only once every region is written.
		if not regions.is_empty():
			DirAccess.make_dir_recursive_absolute(rdir)
		var all_written := true
		for r in regions:
			var rp := rdir.path_join("r_%d_%d.edits" % [r[0], r[1]])
			var rf := FileAccess.open_compressed(rp + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
			if rf == null:
				all_written = false
				continue
			var rb: PackedByteArray = r[2]
			rf.store_buffer(REGION_MAGIC.to_ascii_buffer())
			rf.store_32(REGION_FORMAT)
			rf.store_32(field)
			rf.store_32(r[0])
			rf.store_32(r[1])
			@warning_ignore("integer_division")
			rf.store_32(rb.size() / 13)
			rf.store_buffer(rb)
			rf.close()
			DirAccess.rename_absolute(rp + ".tmp", rp)
		if migrate and all_written and FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		FarmStore.write_regions(rdir, farm_regions)
		var ip := _inventory_path(path)
		var iv := FileAccess.open(ip + ".tmp", FileAccess.WRITE)
		if iv != null:
			iv.store_string(inv_text)
			iv.close()
			DirAccess.rename_absolute(ip + ".tmp", ip)
		var pp := _pieces_path(path)
		var g := FileAccess.open_compressed(pp + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
		if g == null:
			return
		g.store_buffer(PIECES_MAGIC.to_ascii_buffer())
		g.store_32(PIECES_FORMAT)
		g.store_32(piece_bytes.size())
		g.store_buffer(piece_bytes)
		g.close()
		DirAccess.rename_absolute(pp + ".tmp", pp)
		var bp := _placed_path(path)
		var pb := FileAccess.open_compressed(bp + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
		if pb != null:
			pb.store_buffer(PLACED_MAGIC.to_ascii_buffer())
			pb.store_32(PLACED_FORMAT)
			pb.store_32(placed_bytes.size())
			pb.store_buffer(placed_bytes)
			pb.close()
			DirAccess.rename_absolute(bp + ".tmp", bp)
		var fp := _fluid_path(path)
		var h := FileAccess.open_compressed(fp + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
		if h == null:
			return
		h.store_buffer(FLUID_MAGIC.to_ascii_buffer())
		h.store_32(FLUID_FORMAT)
		h.store_32(fluid_bytes.size())
		h.store_buffer(fluid_bytes)
		h.close()
		DirAccess.rename_absolute(fp + ".tmp", fp)
	_migrate_old = false
	last_save_ms = float(Time.get_ticks_usec() - t_save) / 1000.0
	_save_status = "%d changes saved (%d regions written)" % [BrickTerrain.get_edit_count(), regions.size()]
	if wait:
		write.call()
	else:
		_save_task = WorkerThreadPool.add_task(write, false, "mine world save")


## An autosave asks the water's thread for its part first (BrickFluid.request_save:
## it was 4-110 ms of the frame) and is made when that comes: seconds left to
## wait for it, or -1 when none is asked for. Past them (a world whose water
## stands still runs no ticks) it is made here.
const WATER_WAIT_S := 3.0
var _water_wait := -1.0


func _autosave(delta: float) -> void:
	if _save_task >= 0 and WorkerThreadPool.is_task_completed(_save_task):
		WorkerThreadPool.wait_for_task_completion(_save_task)
		_save_task = -1
	if _water_wait >= 0.0:
		_water_wait -= delta
		var fluid := BrickFluid.take_save()
		if not fluid.is_empty() or _water_wait < 0.0:
			save_edits(false, fluid)
	_save_in -= delta
	if _save_in <= 0.0:
		_save_in = AUTOSAVE_SECONDS
		# Time passing is a change: crops are settled against this clock, so a
		# reload must not wind it back.
		if absf(world_time - _time_saved) > 5.0:
			_world_dirty = true
		BrickFluid.request_save()
		_water_wait = WATER_WAIT_S


## The world as generated again: its saved changes thrown away (the menu's
## "Forget changes to this world").
func forget_edits() -> void:
	if _save_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_save_task)
		_save_task = -1
	var path := save_path()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	_remove_dir(_regions_dir(path))
	if FileAccess.file_exists(_pieces_path(path)):
		DirAccess.remove_absolute(_pieces_path(path))
	if FileAccess.file_exists(_placed_path(path)):
		DirAccess.remove_absolute(_placed_path(path))
	if FileAccess.file_exists(_fluid_path(path)):
		DirAccess.remove_absolute(_fluid_path(path))
	if FileAccess.file_exists(_inventory_path(path)):
		DirAccess.remove_absolute(_inventory_path(path))
	_edits_dirty = false
	var s2 := settings.duplicate(true)
	settings = {}
	generate(s2)


# ---------------------------------------------------------------------------
# The readout (F3)

## The metrics panel's counts (main thread, twice a second while it shows).
func _metrics_counts() -> Dictionary:
	return {"tiles": _streamer.tile_count() if _streamer != null else 0,
			"deep": _deep._secs.size() if _deep != null else 0,
			"trees": _trees.count if _trees != null else 0,
			"water drawn": water.drawn if water != null else 0}


## The F4 log's line (twice a second, main thread, cheap reads only): what is
## in flight, what landed so far, the speed, and the mine's parts at their worst
## since the last line (ms).
func _metrics_log_counts() -> Dictionary:
	var w := ""
	for k in ["all", "near", "deep", "far", "reanchor", "pre", "mobs", "post"]:
		w += "%s=%.1f " % [k, float(_pworst.get(k, 0.0))]
	_pworst.clear()
	return {"speed": "%.0f" % _speed, "hold": fast_hold,
			"tiles": "%d (%d baking, %d built)" % [_streamer.tile_count(), _streamer._tasks.size(), _streamer.built_count()],
			"deep": "%d (%d baking, %d built, %d hidden)" % [_deep._secs.size(), _deep._tasks.size(), _deep.built,
					_deep.hidden_count()],
			"far": "%d applies%s" % [_far.applies, " +next" if _far_next != null else ""],
			"water": "%.1f" % (water.last_us / 1000.0 if water != null else 0.0),
			"mobs": mobs.mobs.size() if mobs != null else 0,
			"worst": w.strip_edges()}


## On the panel's worker every 2 s: the water store under its own lock.
static func _metrics_slow_counts() -> Dictionary:
	var f: Dictionary = BrickFluid.memory_stats()
	var t: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	return {"water sections": "%d (%.0f MB, %d wet)" % [int(f.sections), float(f.bytes) / 1048576.0, int(f.wet)],
			"region cache": "%.0f MB" % (float(t.get("region_bytes", 0)) / 1048576.0)}

func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.layer = 5
	add_child(_hud_layer)
	_hud = Label.new()
	# Under the kit's own top-left panels (key help, aggro meters).
	_hud.position = Vector2(14, 280)
	_hud.add_theme_color_override("font_color", Color(0.96, 0.97, 0.99))
	_hud.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_hud.add_theme_constant_override("outline_size", 4)
	_hud.add_theme_font_size_override("font_size", 14)
	_hud_layer.add_child(_hud)
	_metrics = MetricsPanel.new()
	_metrics.counts = _metrics_counts
	_metrics.slow_counts = _metrics_slow_counts
	_metrics.log_counts = _metrics_log_counts
	add_child(_metrics)
	_farm_label = Label.new()
	_farm_label.name = "FarmLook"
	_farm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_farm_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_farm_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_farm_label.offset_top = -150
	_farm_label.offset_bottom = -104
	_farm_label.add_theme_color_override("font_color", Color(0.96, 0.97, 0.99))
	_farm_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_farm_label.add_theme_constant_override("outline_size", 4)
	_farm_label.add_theme_font_size_override("font_size", 15)
	_hud_layer.add_child(_farm_label)


## The plot or crop looked at, over the hotbar (Docs/MineFarming.md 3).
func _update_farm_label() -> void:
	if _farm_label == null or farming == null or builder == null:
		return
	_farm_label.text = farming.hud_text(builder.target) if builder.active else ""
	if boats != null and boats.hint != "":
		_farm_label.text = boats.hint
	elif not designer_back.is_empty() and _farm_label.text == "":
		_farm_label.text = "%s: back to the designer" % InputDefaults.prompt(&"world_menu")


func _update_hud() -> void:
	if _hud == null or _streamer == null:
		return
	if not _show_readout:
		_hud.text = "F3 readout  M world generation"
		return
	var eye := _eye()
	var stud := BrickWorld.get_stud_metres()
	var c := Vector2i(floori(eye.x / stud), floori(eye.z / stud))
	var b := BrickTerrain.biome_at(c.x, c.y)
	var sea := float(settings.gen.get("sea_m", 20.0))
	var hour := int(_time * 24.0)
	var minute := int(fposmod(_time * 24.0, 1.0) * 60.0)
	_hud.text = "\n".join([
		"%s   seed %d   %02d:%02d   %.1f ms" % [settings.name, int(settings.seed), hour, minute, _frame_ms],
		"XYZ  %.1f / %.1f / %.1f m   (%.1f m above the sea line)" % [eye.x, eye.y, eye.z, eye.y - sea],
		"biome  %s   ground %s" % [_biome_names[b] if b < _biome_names.size() else "?",
				_material_name(BrickTerrain.material_at(c.x, c.y))],
		# The nearest puzzle temple (Docs/MinePuzzles.md 21.14).
		PuzzleTemple.readout(int(settings.seed), c, floori(sea / BrickWorld.get_plate_metres()), stud, true)
				if bool(settings.get("temples", false)) else "temple  off in this world (M: Towns)",
		"near  %s" % _streamer.report(),
		"deep  %s" % _deep.report(),
		"isles %s" % (_islands.report() if _islands != null else "in the ground tiles (--no-island-pieces)"),
		_slow_line(),
		"far   %d blocks, %d hidden, %.0fk tris, anchor %s, re-centred %d (%.0f ms)" % [
				_far.block_count(), _far.hidden_count(), _far.triangle_count() / 1000.0,
				_far.anchor, _reanchors, _last_reanchor_ms],
		"trees %d   edits %d   generated in %.0f ms" % [_trees.count if _trees != null else 0,
				BrickTerrain.get_edit_count(), _gen_ms],
		"blocks placed %d  broken %d   %s" % [builder.placed, builder.broken, _save_status],
		"water %s" % water.report(),
		collapse.readout(),
		"%s   F fly/walk  1-9 hand  E items  M world generation  N waypoints  F3 readout  F4 metrics  T +1 hour" % ("ON FOOT" if on_foot
				else "FLYING %.0f m/s (wheel), moving %.0f m/s%s" % [walker.fly_speed, _speed,
				"  DETAIL HELD" if fast_hold else ""]),
	])


# ---------------------------------------------------------------------------
# The scripted pass: -- --gate. Pictures to user://dev/, numbers to the log.

## -- --gate=menu: the world generation menu clicked the way a player clicks
## it -- real mouse events through the engine's input -- and what the click
## reached. A button must act; a click on the panel's empty part must not
## turn the camera or reach the game.
func _run_menu_gate() -> void:
	await _frames(20)
	var t_open := Time.get_ticks_usec()
	toggle_menu()
	print("[mine-menu] M: menu built in %.0f ms" % (float(Time.get_ticks_usec() - t_open) / 1000.0))
	await _menu_map_drawn()
	print("[mine-menu] map drawn %.0f ms after M: drawing %s, status '%s'" % [
			float(Time.get_ticks_usec() - t_open) / 1000.0, _menu.call(&"map_drawing"),
			(_menu.get("_status") as Label).text])
	await _frames(10)
	# Opening the menu changes nothing; nor does a hill setting put to none and
	# back (Docs/TerrainGen2.md 34: a stray key would be another world's save).
	var clean: bool = not _menu.call(&"unapplied")
	var g: Dictionary = (_menu.get("s") as Dictionary).gen
	var was := g.duplicate(true)
	g["shelves"] = 0.5
	var seen: bool = _menu.call(&"unapplied")
	g["shelves"] = 0.0
	g["steep_rock"] = false
	var none: bool = not _menu.call(&"unapplied") or was.has("shelves")
	g.erase("shelves")
	g.erase("steep_rock")
	g.merge(was, true)
	print("[mine-menu] hill settings: unchanged as opened %s, a change seen %s, off again unchanged %s: %s" % [
			clean, seen, none, "PASS" if clean and seen and none else "FAIL"])
	var tabs: TabContainer = _menu.get("_tabs")
	for i in tabs.get_tab_count():
		if tabs.get_tab_title(i) == "Continents":
			tabs.current_tab = i
	await _frames(5)
	for l in tabs.find_children("*", "Label", true, false):
		if (l as Label).text == "Rock where hills are steep":
			var up: Node = l
			while up != null and not up is ScrollContainer:
				up = up.get_parent()
			if up != null:
				(up as ScrollContainer).ensure_control_visible(l)
	await _frames(5)
	await _shot(UserPaths.DEV + "mine_menu_hills.png")
	tabs.current_tab = 0
	await _frames(5)
	var zoom: Button = null
	for b in _menu.find_children("*", "Button", true, false):
		if (b as Button).text == "Zoom in":
			zoom = b
	var before: int = _menu.get("_map_step")
	var at := zoom.get_global_rect().get_center()
	await _click(at)
	var hovered := get_viewport().gui_get_hovered_control()
	print("[mine-menu] click on 'Zoom in' at %s: map step %d -> %d, hovered %s" % [at, before,
			_menu.get("_map_step"), str(hovered.get_path()) if hovered != null else "nothing"])
	var look := cam.global_transform.basis
	var empty := (_menu as Control).get_global_rect().position + Vector2(20, 300)
	await _click(empty)
	hovered = get_viewport().gui_get_hovered_control()
	print("[mine-menu] click on the panel's empty part at %s: camera turned %s, hovered %s, menu open %s"
			% [empty, not look.is_equal_approx(cam.global_transform.basis),
			str(hovered.get_path()) if hovered != null else "nothing", _menu != null])
	var key := InputEventKey.new()
	key.keycode = KEY_M
	key.physical_keycode = KEY_M
	key.pressed = true
	Input.parse_input_event(key)
	await _frames(2)
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	await _frames(2)
	print("[mine-menu] M again: menu open %s, world running %s" % [_menu != null, can_process()])
	# The pause menu: Escape, then its "World generation..." entry.
	_gate_pause_ok = true
	await _key(KEY_ESCAPE)
	var mm := get_node_or_null(^"/root/MenuManager")
	var paused_open: bool = mm != null and bool(mm.call("is_open"))
	var entry: Button = null
	for b in get_tree().root.find_children("*", "Button", true, false):
		if (b as Button).text.begins_with("World generation") and (b as Button).is_visible_in_tree():
			entry = b
	print("[mine-menu] Escape: pause menu open %s, tree paused %s, entry found %s" % [paused_open,
			get_tree().paused, entry != null])
	if entry != null:
		t_open = Time.get_ticks_usec()
		await _click(entry.get_global_rect().get_center())
		print("[mine-menu] clicked 'World generation...': pause menu open %s, generation menu open %s, tree paused %s (%.0f ms to open)"
				% [bool(mm.call("is_open")), _menu != null, get_tree().paused,
				float(Time.get_ticks_usec() - t_open) / 1000.0])
		if _menu != null:
			toggle_menu()
	await _menu_small_window_check()
	get_tree().quit()


## The world menu's map is drawn on a worker: wait for it (at most ~10 s).
func _menu_map_drawn() -> void:
	for i in 600:
		if _menu == null or not bool(_menu.call(&"map_drawing")):
			return
		await get_tree().process_frame


## The menu on a small window: Generate world inside the viewport, nothing
## cut off (MenuFit.audit, as the Options menu's fit test), and a real click
## on it builds a new world.
func _menu_small_window_check() -> void:
	var win := get_window()
	var size0 := win.size
	for small in [Vector2i(800, 450), Vector2i(640, 400)]:
		win.size = small
		await _frames(10)
		toggle_menu()
		await _frames(10)
		var vp := get_viewport().get_visible_rect()
		var gen: Button = _menu.call("generate_button")
		var r := gen.get_global_rect()
		var cut: Array = MenuFit.audit(_menu, vp)
		print("[mine-menu] window %s (viewport %s): Generate world at %s, inside %s, cut off %d%s" % [
				small, vp.size, r, vp.encloses(r), cut.size(),
				"" if cut.is_empty() else "
" + MenuFit.describe(cut)])
		await _shot(UserPaths.DEV + "mine_menu_%dx%d.png" % [small.x, small.y])
		if small.x == 640:
			var seed0 := int(settings.seed)
			var ms0 := _gen_ms
			_gen_ms = -1.0
			await _click(r.get_center())
			await _frames(5)
			print("[mine-menu] clicked Generate world: menu open %s, regenerated %s (%.0f ms, seed %d -> %d), world running %s"
					% [_menu != null, _gen_ms >= 0.0, _gen_ms, seed0, int(settings.seed), can_process()])
			if _gen_ms < 0.0:
				_gen_ms = ms0
		if _menu != null:
			toggle_menu()
			await _frames(3)
	win.size = size0
	await _frames(5)


## Round four in --gate=inventory (Docs/Inventory.md): a pistol in the
## off-hand, up -- RMB fires it, nothing is laid, the main gun's sights rest;
## a two-handed gun (the rifle, `rifle` in hotbar slot 7) lowers it and the
## off-hand comes back after; the quick slot -- B out, X / the wheel / 3 put
## it away; saved. Everything put back as it was found.
func _offhand_gun_checks(check: Callable, rifle: ItemStack) -> void:
	var inv: Inventory = builder.inv
	var pistol: ItemStack = null
	var pistol_at := -1
	for i in inv.main.size():
		var ps: ItemStack = inv.main[i]
		if ps != null and MineHands.is_gun(ps) and ItemCatalog.get_def(ps.id).hand == "any":
			pistol = ps
			pistol_at = i
	check.call("4b: a one-handed gun in the kit (%s)" % (String(pistol.id) if pistol != null else "none"), pistol != null)
	check.call("4b: the rifle is two-handed: not allowed in the off-hand", Inventory.two_handed(rifle)
			and not inv.slot_accepts(Inventory.addr(&"offhand", 1), rifle))
	if pistol == null:
		return
	inv.main[pistol_at] = null
	inv.offhands[1] = pistol
	inv.active_offhand = 1
	inv.offhand_up = true
	inv.changed.emit()
	await _frames(10)
	check.call("4b: the pistol up in the off-hand is drawn, the sights rest", hands.off_held == pistol
			and hands.off_gun.gun != null and player.hold_aim)
	var off0: int = hands.off_gun.ammo
	var placed0: int = builder.placed
	# Taps, not a hold: a pistol that charges fires on the release (GunFireMode).
	for t in 3:
		await _mouse_tap(MOUSE_BUTTON_RIGHT, 6)
		await _frames(12)
	check.call("4b: RMB fires the off-hand pistol (%d -> %d rounds, %s), nothing laid" % [off0, hands.off_gun.ammo,
			str(hands.off_gun.fire_mode())], hands.off_gun.ammo < off0 and builder.placed == placed0)
	await _shot(UserPaths.DEV + "inv_offhand_pistol.png")
	await _key(KEY_7)
	await _frames(20)
	check.call("4b: the rifle in the hand lowers the off-hand (up kept)", hands.held == rifle and inv.offhand_up
			and inv.offhand_lowered() and inv.offhand() == null and hands.off_held == null and not player.hold_aim)
	await _key(KEY_1)
	await _frames(10)
	check.call("4b: a block in the hand again: the pistol comes back up", hands.off_held == pistol
			and inv.offhand() == pistol and hands.held == null)
	# The quick slot, with the rifle in it.
	var bar_q := inv.active_hotbar
	var slot_q := inv.active_slot
	inv.hotbars[bar_q][6] = null
	inv.quick[0] = rifle
	inv.changed.emit()
	await _key(KEY_B)
	await _frames(20)
	check.call("4c: B pulls the quick slot out: the rifle in the hands, the off-hand lowered", inv.quick_out
			and hands.held == rifle and inv.offhand() == null)
	await _key(KEY_X)
	await _frames(5)
	check.call("4c: X puts it away -- the same bar and slot", not inv.quick_out and inv.active_hotbar == bar_q
			and inv.active_slot == slot_q and hands.held == null)
	await _key(KEY_B)
	await _mouse_tap(MOUSE_BUTTON_WHEEL_DOWN, 2)
	check.call("4c: the wheel puts it away -- the same slot", not inv.quick_out and inv.active_slot == slot_q)
	await _key(KEY_B)
	await _key(KEY_3)
	check.call("4c: 3 puts it away and takes slot 3", not inv.quick_out and inv.active_slot == 2)
	var copy := Inventory.new()
	check.call("4c: the quick slot and the off-hand up are saved", copy.from_dict(inv.to_dict())
			and copy.quick[0] != null and copy.quick[0].id == rifle.id and copy.offhand_up)
	# As it was.
	inv.quick[0] = null
	inv.hotbars[bar_q][6] = rifle
	inv.offhands[1] = null
	inv.main[pistol_at] = pistol
	inv.offhand_up = false
	inv.active_offhand = 0
	inv.select_slot(0)
	inv.changed.emit()
	await _key(KEY_B)
	check.call("4c: B with the quick slot empty does nothing", not inv.quick_out)
	await _frames(10)


## Round four's shield in --gate=inventory (Docs/Inventory.md): in the
## off-hand, up, held by the left arm; RMB held raises it; a hit from in front
## is blocked whole and wears it, one from behind lands; let go, a hit from in
## front lands; worn out, the next blocked hit breaks it. Real DamagePackets
## through DamageSystem; health and the hands put back after.
func _shield_checks(check: Callable) -> void:
	var inv: Inventory = builder.inv
	var pool: HealthPool = pawn.health
	var was_invulnerable := pool.invulnerable
	pool.invulnerable = false
	pool.reset()
	var sh := ItemStack.make(&"shield", 1)
	inv.offhands[0] = sh
	inv.active_offhand = 0
	inv.offhand_up = true
	inv.changed.emit()
	await _frames(10)
	check.call("4d: a shield up in the off-hand is held, not raised; the sights rest", hands.shield_held == sh
			and not hands.blocking and player.hold_aim and view.off_held != null)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_RIGHT
	press.pressed = true
	press.button_mask = MOUSE_BUTTON_MASK_RIGHT
	Input.parse_input_event(press)
	await _frames(15)
	var walk0: float = hands.get("_walk_base")
	check.call("4d: RMB held raises it (the pawn's guard set), walking slower (x%.2f)" % pawn.move_mult,
			hands.blocking and pool.guard.is_valid() and walk0 >= 0.0
			and is_equal_approx(pawn.move_mult, walk0 * MineHands.BLOCK_WALK))
	await _shot(UserPaths.DEV + "inv_shield.png")
	var src := Node3D.new()
	add_child(src)
	var c: Camera3D = gun.aim as Camera3D
	src.global_position = c.global_position - c.global_transform.basis.z * 5.0
	var before := pool.total_current()
	var r := DamageSystem.resolve(DamagePacket.new(20.0, null, src), pool)
	check.call("4d: a hit from in front is blocked whole (dealt %.1f, wear %s)" % [r.dealt, str(sh.data.get("wear", 0))],
			r.blocked and pool.total_current() == before and int(sh.data.get("wear", 0)) == 20)
	src.global_position = c.global_position + c.global_transform.basis.z * 5.0
	r = DamageSystem.resolve(DamagePacket.new(20.0, null, src), pool)
	check.call("4d: a hit from behind lands (dealt %.1f)" % r.dealt, not r.blocked and r.dealt > 0.0)
	# A zombie's blow (MineMobs.hurt_player): in front, the shield takes it --
	# no shove, no harm; behind, it shoves.
	if mobs != null and on_foot:
		var hitter := _GateHitter.new()
		hitter.at = to_local(c.global_position - c.global_transform.basis.z * 1.2 - Vector3(0, 1.2, 0))
		add_child(hitter)
		var b0: int = mobs.hits_blocked
		pawn.shove = Vector3.ZERO
		mobs.hurt_player(hitter, 3.0, c.global_transform.basis.z)
		check.call("4d: a zombie's blow from in front hits the shield: no shove", mobs.hits_blocked == b0 + 1
				and pawn.shove == Vector3.ZERO)
		hitter.at = to_local(c.global_position + c.global_transform.basis.z * 1.2 - Vector3(0, 1.2, 0))
		mobs.hurt_player(hitter, 3.0, -c.global_transform.basis.z)
		check.call("4d: ... from behind it shoves", mobs.hits_blocked == b0 + 1 and pawn.shove != Vector3.ZERO)
		pawn.shove = Vector3.ZERO
		hitter.queue_free()
	var up := press.duplicate()
	up.pressed = false
	up.button_mask = 0
	Input.parse_input_event(up)
	await _frames(10)
	src.global_position = c.global_position - c.global_transform.basis.z * 5.0
	r = DamageSystem.resolve(DamagePacket.new(20.0, null, src), pool)
	check.call("4d: let go, a hit from in front lands (dealt %.1f), the walk as it was" % r.dealt, not hands.blocking
			and not pool.guard.is_valid() and r.dealt > 0.0 and is_equal_approx(pawn.move_mult, walk0))
	sh.data["wear"] = int(ItemCatalog.get_def(&"shield").get("durability", 336)) - 5
	Input.parse_input_event(press)
	await _frames(15)
	r = DamageSystem.resolve(DamagePacket.new(20.0, null, src), pool)
	await _frames(5)
	check.call("4d: worn out, the blocked hit breaks it: gone from the off-hand", r.blocked
			and inv.offhands[0] == null and hands.shield_held == null)
	Input.parse_input_event(up)
	await _frames(5)
	src.queue_free()
	inv.offhand_up = false
	inv.changed.emit()
	pool.reset()
	pool.invulnerable = was_invulnerable
	await _frames(5)


## A stand-in for a zombie in _shield_checks: what MineMobs.hurt_player reads.
class _GateHitter extends Node:
	var kind := &"zombie"
	var at := Vector3.ZERO
	func feet() -> Vector3:
		return at


## A mouse button pressed for `frames` and let go, through the engine's input.
func _mouse_tap(button: MouseButton, frames: int) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = button
	press.pressed = true
	press.button_mask = 1 << (button - 1)
	Input.parse_input_event(press)
	await _frames(frames)
	var up := press.duplicate()
	up.pressed = false
	up.button_mask = 0
	Input.parse_input_event(up)
	await _frames(3)


func _key(code: Key) -> void:
	for down in [true, false]:
		var k := InputEventKey.new()
		k.keycode = code
		k.physical_keycode = code
		k.pressed = down
		Input.parse_input_event(k)
		await _frames(3)


## -- --gate=inventory (Docs/Inventory.md 5): the items hands and the
## inventory screen driven the player's way -- real key and mouse events
## through the engine's input. B, E; the Creative tab; a catalog item taken
## and put in hotbar 2; a stack spread over three slots by a drag; Escape puts
## the held stack back; 1-9 over a slot sends it to the hotbar; the screen
## fits 640x400 (MenuFit.audit); E closes; X and 3 put hotbar 2's item in the
## hand and RMB places it; the inventory comes back after saving and
## generating the world again; survival: a tree felled gives wood and leaves,
## a wood brick laid, the tree still gone after generating again (section
## 13). Prints INV-GATE PASS/FAIL.
func _run_inventory_gate() -> void:
	var fails: Array[String] = []
	var check := func(what: String, ok: bool) -> void:
		print("[inv-gate] %s %s" % ["ok  " if ok else "FAIL", what])
		if not ok:
			fails.append(what)
	await _frames(30)
	var e := _eye()
	var stud := BrickWorld.get_stud_metres()
	var c := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var g := _ground_m(c.x, c.y)
	set_on_foot(false)
	_fly_to(Vector3(e.x, g + 2.4, e.z), Vector3(0, 0, -1))
	walker.pitch = -0.75
	await _frames(20)
	builder.gate_keys = true
	# The tree beside the spawn is not what these checks aim at: trees are
	# looked at again for section 13 (_gate_fell_tree).
	builder.aim_trees = false
	var inv: Inventory = builder.inv
	var waited := 0
	# The sheet is compressed on a worker after its render (~1.3 s): wait for it.
	while not ItemIcons.ready and waited < 600:
		await _frames(1)
		waited += 1
	InventoryScreen.catalog_tab = "all"
	check.call("item icons rendered at load (stage 4)", ItemIcons.ready and ItemIcons.has_icon(&"coal_ore")
			and ItemIcons.has_icon(&"bucket"))
	# Stage 10: the kit's guns (MineHands.ensure_guns) -- moved to the end of
	# the storage here so the checks below find the hotbars as they were.
	var kit_guns: Array = []
	for a in inv.all_addrs():
		if MineHands.is_gun(inv.get_slot(a)):
			kit_guns.append(inv.get_slot(a))
			inv.set_slot(a, null)
	check.call("the kit has guns as items (%d)" % kit_guns.size(), kit_guns.size() >= 2)
	for i in kit_guns.size():
		inv.main[26 - i] = kit_guns[i]
	# The farming tools and seeds topped up into the first free slots (hotbar 2
	# slot 9, storage from slot 1) out again: the checks below want those empty.
	inv.hotbars[1][8] = null
	for i in 21:
		inv.main[i] = null
	inv.changed.emit()
	await _frames(2)
	# The sheet, for a look (a read-back: a gate's).
	if ItemIcons.ready and ItemIcons.texture != null:
		DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
		var sheet := ItemIcons.texture.get_image()
		if sheet.is_compressed():
			sheet.decompress()   # DXT5 since 2026-11-30 (TerrainRegions 2.4)
		sheet.save_png(UserPaths.DEV + "mine_item_icons.png")
	await _key(KEY_E)
	check.call("E: the inventory screen opens", inventory_open())
	await _frames(5)
	var scr := _inv_screen
	# Creative and survival are two views (Docs/Inventory.md 18): the two tabs
	# over the right panel.
	check.call("a creative world opens on the item list and the bin", scr.page == "creative"
			and (scr.get("_trash") as Control).is_visible_in_tree())
	var tab: Control = scr.get("_creative_btn")
	var tab_s: Control = scr.get("_here_tab")
	await _click(_inv_slot(scr, {}, &"coal_ore").get_global_rect().get_center())
	check.call("a catalog item comes onto the cursor, a full stack",
			inv.cursor != null and inv.cursor.id == &"coal_ore" and inv.cursor.count == 999)
	await _click(_inv_slot(scr, Inventory.addr(&"hotbar_1", 2)).get_global_rect().get_center())
	check.call("... and swaps with what hotbar 2 slot 3 held (water source now held)",
			inv.hotbars[1][2] != null and inv.hotbars[1][2].id == &"coal_ore"
			and inv.cursor != null and inv.cursor.id == &"water_source")
	await _shot(UserPaths.DEV + "inv_creative.png")
	var page0: String = scr.page
	scr.show_page("help")
	await _frames(3)
	await _shot(UserPaths.DEV + "inv_help.png")
	for cat_shown in ["blocks", "logic", "kinetics"]:
		InventoryScreen.catalog_tab = cat_shown
		scr.show_page("creative")
		await _frames(3)
		await _shot(UserPaths.DEV + "inv_tab_%s.png" % cat_shown)
	InventoryScreen.catalog_tab = "all"
	scr.show_page(page0)
	await _frames(3)
	# The slot under the mouse spins (zylanntest's hover): a moment later it
	# shows another frame.
	var spun: InvSlot = _inv_slot(scr, Inventory.addr(&"hotbar_1", 2))
	var a0: float = spun.get("_angle")
	await _frames(20)
	var a1: float = spun.get("_angle")
	check.call("the hovered slot spins (%.2f -> %.2f rad)" % [a0, a1], absf(wrapf(a1 - a0, -PI, PI)) > 0.2)
	await _shot(UserPaths.DEV + "inv_spin.png")
	await _click(_inv_slot(scr, {}, &"gravel").get_global_rect().get_center())
	check.call("a held stack clicked on the catalog is thrown away", inv.cursor == null)
	# A left drag spreads a stack: chests (64 to a stack) over the first three storage slots
	# (storage starts empty; the hotbars are the kit's).
	await _click(_inv_slot(scr, {}, &"chest").get_global_rect().get_center())
	var hold := InputEventMouseMotion.new()
	hold.position = _inv_slot(scr, Inventory.addr(&"main", 2)).get_global_rect().get_center() + Vector2(14, 10)
	hold.global_position = hold.position
	Input.parse_input_event(hold)
	await _frames(3)
	await _shot(UserPaths.DEV + "inv_held.png")
	# The inventory is always on the right; the survival view has the recipe book.
	await _click(tab_s.get_global_rect().get_center())
	check.call("the survival view: the recipe book, the stack still held", scr.page == "recipes" and inv.cursor != null)
	var pts: Array[Vector2] = []
	for i in [0, 1, 2]:
		pts.append(_inv_slot(scr, Inventory.addr(&"main", i)).get_global_rect().get_center())
	await _gate_drag(pts)
	var spread := [inv.main[0], inv.main[1], inv.main[2]]
	check.call("a left drag spreads 64 chests over 3 slots (21 each, 1 held)",
			spread.all(func(s): return s != null and s.id == &"chest" and s.count == 21)
			and inv.cursor != null and inv.cursor.count == 1)
	var held_before := inv.cursor != null
	await _key(KEY_ESCAPE)
	check.call("Escape with a stack held puts it back and keeps the screen open",
			held_before and inv.cursor == null and inventory_open())
	if not inventory_open():
		print("[inv-gate] INV-GATE FAIL: the screen closed early")
		get_tree().quit(1)
		return
	check.call("... onto its own kind first (storage slot 1: 22)",
			inv.main[0] != null and inv.main[0].count == 22)
	# Left click picks a stack up, left click on an empty slot puts it down.
	await _click(_inv_slot(scr, Inventory.addr(&"main", 2)).get_global_rect().get_center())
	await _click(_inv_slot(scr, Inventory.addr(&"main", 5)).get_global_rect().get_center())
	var moved: bool = inv.main[2] == null and inv.main[5] != null and inv.main[5].id == &"chest" and inv.cursor == null
	check.call("a stack picked up and put down in another slot", moved)
	if moved:
		var over := _inv_slot(scr, Inventory.addr(&"main", 5)).get_global_rect().get_center()
		var m := InputEventMouseMotion.new()
		m.position = over
		m.global_position = over
		Input.parse_input_event(m)
		await _frames(2)
		await _key(KEY_9)
		check.call("9 over a storage slot sends it to hotbar 1 slot 9 (its obsidian to storage)",
				inv.hotbars[0][8] != null and inv.hotbars[0][8].id == &"chest"
				and inv.main[5] != null and inv.main[5].id == &"obsidian")
	# Stage 8: backpacks, real clicks. Off: no storage; parked in a hotbar; a
	# Small one from the catalog on: 9 slots; the Large one back: 27, its
	# contents still in it.
	await _click(_inv_slot(scr, Inventory.addr(&"backpack"), &"", true).get_global_rect().get_center())
	await _frames(3)
	check.call("the backpack taken off: on the cursor, no storage (%d slots)" % int(scr.get("_storage_n")),
			inv.cursor != null and inv.cursor.id == &"large_backpack" and int(scr.get("_storage_n")) == 0)
	await _click(_inv_slot(scr, Inventory.addr(&"hotbar_1", 8)).get_global_rect().get_center())
	check.call("... put in hotbar 2 slot 9", inv.hotbars[1][8] != null and inv.hotbars[1][8].id == &"large_backpack")
	await _click(tab.get_global_rect().get_center())
	await _click(_inv_slot(scr, {}, &"small_backpack").get_global_rect().get_center())
	await _click(_inv_slot(scr, Inventory.addr(&"backpack"), &"", true).get_global_rect().get_center())
	await _click(tab_s.get_global_rect().get_center())
	await _frames(3)
	check.call("a Small backpack from the catalog put on: 9 storage slots",
			inv.backpack != null and inv.backpack.id == &"small_backpack" and int(scr.get("_storage_n")) == 9)
	await _shot(UserPaths.DEV + "inv_backpack.png")
	await _click(_inv_slot(scr, Inventory.addr(&"hotbar_1", 8)).get_global_rect().get_center())
	await _click(_inv_slot(scr, Inventory.addr(&"backpack"), &"", true).get_global_rect().get_center())
	await _click(_inv_slot(scr, Inventory.addr(&"hotbar_1", 8)).get_global_rect().get_center())
	await _frames(3)
	check.call("the Large one swapped back on: 27 slots, its obsidian still in slot 6, the Small one in the hotbar",
			inv.backpack != null and inv.backpack.id == &"large_backpack" and int(scr.get("_storage_n")) == 27
			and inv.main[5] != null and inv.main[5].id == &"obsidian"
			and inv.hotbars[1][8] != null and inv.hotbars[1][8].id == &"small_backpack" and inv.cursor == null)
	# Crafting, Bedrock's recipe book (Docs/Inventory.md 12, 14): gravel
	# picked in the book and made by a real click on the result; sandstone
	# red until a workbench is near.
	await _click(tab_s.get_global_rect().get_center())
	await _frames(3)
	check.call("the recipe book shows (All tab)", scr.page == "recipes" and scr.book_tab == "all"
			and (scr.get("_left_col") as Control).is_visible_in_tree())
	# The name beside the mouse (Minecraft's tooltip): over hotbar 1 slot 1.
	var hover_slot := _inv_slot(scr, Inventory.addr(&"hotbar_0", 0))
	var hm := InputEventMouseMotion.new()
	hm.position = hover_slot.get_global_rect().get_center()
	hm.global_position = hm.position
	Input.parse_input_event(hm)
	await _frames(4)
	var tip: Control = scr.get("_tip")
	var tip_lines: Array = tip.get("lines")
	var want_name := ItemCatalog.label(inv.hotbars[0][0])
	check.call("hovering a slot pops its name up beside the mouse (%s)" % (
			str(tip_lines[0][0]) if not tip_lines.is_empty() else "none"),
			tip.visible and not tip_lines.is_empty() and str(tip_lines[0][0]) == want_name
			and tip.get_global_rect().position.distance_to(hm.position) < 120.0)
	await _shot(UserPaths.DEV + "inv_tooltip.png")
	var gravel0 := _carried_count(inv, &"gravel")
	var stone0 := _carried_count(inv, &"stone")
	var mk := scr.recipe_cell("Gravel")
	check.call("Gravel can be made by hand: its book cell is grey (not red)", mk != null and not mk.bad)
	if mk != null:
		(scr.get("_book_scroll") as ScrollContainer).ensure_control_visible(mk)
		await _frames(3)
		await _click(mk.get_global_rect().get_center())
		await _frames(3)
	var g0: ItemStack = inv.craft_grid[0]
	check.call("picked: the book laid 12 stone in the 2x2 grid, the result shows gravel (Inventory.md 16)",
			not scr.picked.is_empty() and scr.picked.name == "Gravel" and scr.result_slot().item_id == &"gravel"
			and inv.craft_n == 2 and g0 != null and g0.count == 12)
	await _click(scr.result_slot().get_global_rect().get_center())
	await _frames(3)
	check.call("a click on the result: 12 gravel onto the cursor (Minecraft's)", inv.cursor != null
			and inv.cursor.id == &"gravel" and inv.cursor.count == 12 and inv.craft_grid[0] == null)
	await _key(KEY_ESCAPE)
	check.call("put back (Escape): 12 stone -> 12 gravel (gravel %d -> %d, stone %d -> %d)" % [gravel0,
			_carried_count(inv, &"gravel"), stone0, _carried_count(inv, &"stone")],
			_carried_count(inv, &"gravel") == gravel0 + 12 and _carried_count(inv, &"stone") == stone0 - 12)
	var sb := scr.recipe_cell("Sandstone")
	check.call("Sandstone needs a workbench: red in the book", sb != null and sb.bad)
	await _shot(UserPaths.DEV + "inv_craft.png")
	var only: Control = scr.get("_toggle")
	await _click(only.get_global_rect().get_center())
	await _frames(3)
	check.call("the craftable-only switch: Sandstone hidden, Gravel still there",
			scr.recipe_cell("Sandstone") == null and scr.recipe_cell("Gravel") != null)
	await _shot(UserPaths.DEV + "inv_craftable_only.png")
	await _click(only.get_global_rect().get_center())
	await _frames(3)
	check.call("... off again: Sandstone back", scr.recipe_cell("Sandstone") != null)
	# The recipe editor (16.3): its tab, the palette's wood clicked into a cell,
	# Shift-click: +12. Not saved here (a test writes no recipe tables).
	var ed_tab: Control = scr.get("_tabs")["editor"]
	await _click(ed_tab.get_global_rect().get_center())
	await _frames(5)
	var ed: RecipeEditorPanel = scr.get("_editor")
	check.call("the Editor tab shows the recipe editor and the palette", scr.page == "editor" and ed.is_visible_in_tree()
			and (scr.get("_creative_scroll") as Control).is_visible_in_tree())
	var wood_cat := _inv_slot(scr, {}, &"wood")
	if wood_cat != null:
		(scr.get("_creative_scroll") as ScrollContainer).ensure_control_visible(wood_cat)
		await _frames(3)
		await _click(wood_cat.get_global_rect().get_center())
	var cell0: InvSlot = ed.find_child("EditorCell0", true, false)
	if cell0 != null:
		await _click(cell0.get_global_rect().get_center())
		await _click(cell0.get_global_rect().get_center())
	var c0 = ed.cells[0]
	check.call("a held wood clicked into a cell: wood, then +1 (%s)" % str(c0), c0 != null and c0.id == &"wood"
			and int(c0.count) == 2)
	await _shot(UserPaths.DEV + "inv_editor.png")
	inv.cursor = null
	ed.clear_all()
	await _click(tab_s.get_global_rect().get_center())
	await _frames(3)
	var winr := get_window()
	var sizer := winr.size
	winr.size = Vector2i(640, 400)
	await _frames(10)
	var cutr: Array = MenuFit.audit(scr, get_viewport().get_visible_rect())
	check.call("the recipe book at 640x400: nothing cut off (%d)%s" % [cutr.size(),
			"" if cutr.is_empty() else "\n" + MenuFit.describe(cutr)], cutr.is_empty())
	winr.size = sizer
	await _frames(10)
	await _click(tab_s.get_global_rect().get_center())
	# Fits a small window.
	var win := get_window()
	var size0 := win.size
	for small in [Vector2i(800, 450), Vector2i(640, 400)]:
		win.size = small
		await _frames(10)
		var vp := get_viewport().get_visible_rect()
		var cut: Array = MenuFit.audit(scr, vp)
		var close: Control = scr.find_child("Close", true, false)
		check.call("window %s: nothing cut off (%d)%s, Close inside" % [small, cut.size(),
				"" if cut.is_empty() else "\n" + MenuFit.describe(cut)],
				cut.is_empty() and vp.encloses(close.get_global_rect()))
		await _shot(UserPaths.DEV + "inv_%dx%d.png" % [small.x, small.y])
	win.size = size0
	await _frames(10)
	await _key(KEY_E)
	check.call("E closes the screen", not inventory_open())
	# Stage 10: a gun in a hotbar slot is in the hands; LMB fires it; another
	# slot puts it away (on foot, as a player shoots).
	var gun_stack: ItemStack = inv.main[26]
	inv.swap_with_hotbar(Inventory.addr(&"main", 26), 6)
	set_on_foot(true)
	# Away from the tree beside the spawn: a gun against a wall is held back.
	FpsRig.face(cam, pawn, Vector3.RIGHT)
	await _frames(30)
	await _key(KEY_7)
	await _frames(20)
	check.call("7: the gun in that slot is in the hands (%s), the builder rests" % [gun.gun.gun_name if gun.gun != null else "none"],
			gun.gun != null and not builder.active and hands.held == gun_stack)
	var rounds0 := gun.ammo
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(press)
	await _frames(25)
	var up := press.duplicate()
	up.pressed = false
	up.button_mask = 0
	Input.parse_input_event(up)
	await _frames(5)
	var rounds1 := gun.ammo
	check.call("LMB fires it: %d -> %d rounds" % [rounds0, rounds1], rounds1 < rounds0)
	await _shot(UserPaths.DEV + "inv_gun.png")
	await _key(KEY_1)
	await _frames(20)
	check.call("1: a block in the hand -- the gun put away, the builder acts", gun.gun == null and builder.active
			and hands.held == null)
	check.call("... its rounds went back into its stack (%s)" % str(gun_stack.data.get("ammo", "?")),
			int(gun_stack.data.get("ammo", -1)) == rounds1)
	await _offhand_gun_checks(check, gun_stack)
	await _shield_checks(check)
	inv.swap_with_hotbar(Inventory.addr(&"main", 26), 6)
	set_on_foot(false)
	_fly_to(_eye() + Vector3(0, 0.8, 0), Vector3(0, 0, -1))
	walker.pitch = -0.75
	await _frames(20)
	# Hotbar 2 into the hand, its third slot, and place it.
	var bar0 := inv.active_hotbar
	await _key(KEY_X)
	await _frames(3)
	check.call("X (tap): the other hotbar", inv.active_hotbar == 1 - bar0)
	if inv.active_hotbar != 1:
		inv.toggle_hotbar()
	await _key(KEY_3)
	check.call("3: coal ore in the hand", inv.hand() != null and inv.hand().id == &"coal_ore")
	builder.update_target()
	var placed: bool = builder.place_target()
	await _frames(10)
	builder.update_target()
	var names := BrickTerrain.material_names()
	var m_id := int(builder.target.get("material", -1))
	check.call("RMB placed it: the block looked at is %s" % (names[m_id] if m_id >= 0 else "nothing"),
			placed and m_id >= 0 and names[m_id] == "coal ore")
	await _shot(UserPaths.DEV + "inv_hotbar.png")
	# Round four: a block in the off-hand is laid with RMB once it is up (C);
	# down, RMB is the main hand's.
	inv.offhands[0] = ItemStack.make(&"stone", ItemCatalog.max_stack(&"stone"))
	inv.active_offhand = 0
	inv.offhand_up = false
	inv.changed.emit()
	check.call("4a: stone in the off-hand, down: not in use", inv.offhand() == null and not builder.offhand_builds())
	await _key(KEY_C)
	check.call("4a: C puts the off-hand up", inv.offhand_up and builder.offhand_builds())
	var placed_a: int = builder.placed
	await _mouse_tap(MOUSE_BUTTON_RIGHT, 3)
	builder.update_target()
	var m_off := int(builder.target.get("material", -1))
	check.call("4a: RMB lays the off-hand's stone (%s looked at; %d -> %d placed), coal ore still in the hand" % [
			names[m_off] if m_off >= 0 else "nothing", placed_a, builder.placed],
			builder.placed == placed_a + 1 and m_off >= 0 and names[m_off] != "coal ore"
			and inv.hand() != null and inv.hand().id == &"coal_ore")
	await _shot(UserPaths.DEV + "inv_offhand_block.png")
	builder.break_target()
	await _key(KEY_C)
	check.call("4a: C again puts it down", not inv.offhand_up and inv.offhand() == null)
	inv.offhands[0] = null
	inv.changed.emit()
	# Stage 5: a chest from the kit (hotbar 2 slot 8), put down on the ground
	# looked straight down at, opened with RMB, filled with real clicks.
	await _key(KEY_8)
	check.call("8: a chest in the hand", inv.hand() != null and inv.hand().id == &"chest")
	walker.pitch = -1.45
	await _frames(10)
	builder.update_target()
	builder.place_target()
	check.call("RMB with a chest puts one down", chests.count() == 1)
	var ckey: String = chests.chests.keys()[0] if chests.count() > 0 else ""
	if ckey != "":
		# A look at it from the side, then back over it.
		var cb: AABB = chests.box_of(chests.chests[ckey].block)
		var over := _eye()
		_fly_to(cb.get_center() + Vector3(1.3, 0.3, 0.4), Vector3(-1, 0, -0.3))
		walker.pitch = -0.35
		await _frames(15)
		await _shot(UserPaths.DEV + "inv_chest_placed.png")
		_fly_to(over - Vector3(0, 1.6, 0), Vector3(0, 0, -1))
		walker.pitch = -1.45
	await _frames(10)
	builder.update_target()
	check.call("the chest is what is looked at", builder.target.get("chest", "") == ckey)
	builder.place_target()
	await _frames(5)
	check.call("RMB on the chest opens it in the screen", inventory_open() and inv.chest_key == ckey
			and ckey != "")
	if inventory_open():
		scr = _inv_screen
		await _click(_inv_slot(scr, Inventory.addr(&"hotbar_0", 0)).get_global_rect().get_center())
		await _click(_inv_slot(scr, Inventory.addr(&"chest", 0)).get_global_rect().get_center())
		var cs: Array = chests.slots_of(ckey)
		check.call("soil clicked from hotbar 1 into the chest", cs.size() > 0 and cs[0] != null
				and (cs[0] as ItemStack).id == &"soil")
		await _shot(UserPaths.DEV + "inv_chest.png")
		scr.set_view(true)
		await _frames(4)
		await _shot(UserPaths.DEV + "inv_chest_creative.png")
		win.size = Vector2i(640, 400)
		await _frames(10)
		var vp2 := get_viewport().get_visible_rect()
		var cut2: Array = MenuFit.audit(scr, vp2)
		check.call("the chest screen at 640x400: nothing cut off (%d)" % cut2.size(), cut2.is_empty())
		await _shot(UserPaths.DEV + "inv_chest_640x400.png")
		win.size = size0
		await _frames(10)
		await _key(KEY_E)
	check.call("E closes the chest", not inventory_open() and inv.chest_key == "")
	# Stage 12: a workbench from storage put down beside the chest; RMB on it
	# opens the Craft tab, where sandstone can now be made.
	var wb_at := -1
	for i in inv.main.size():
		if inv.main[i] != null and inv.main[i].id == &"workbench":
			wb_at = i
	check.call("the kit has a workbench in storage", wb_at >= 0)
	if wb_at >= 0:
		var held0 := inv.hand()
		inv.hotbars[inv.active_hotbar][inv.active_slot] = inv.main[wb_at]
		inv.main[wb_at] = held0
		inv.changed.emit()
		_fly_to(_eye() - Vector3(0, 1.6, 0) + Vector3(1.6, 0, 0), Vector3(0, 0, -1))
		walker.pitch = -1.45
		await _frames(10)
		var n0 := chests.count()
		builder.update_target()
		builder.place_target()
		await _frames(5)
		check.call("RMB with a workbench puts one down (%s near)" % str(stations_near()),
				chests.count() == n0 + 1 and stations_near().has(&"workbench"))
		builder.update_target()
		builder.place_target()
		await _frames(5)
		check.call("RMB on the workbench opens the crafting table screen", inventory_open()
				and _inv_screen.station == &"workbench" and _inv_screen.page == "recipes")
		if inventory_open():
			var sand0 := _carried_count(inv, &"sandstone")
			var sb2 := _inv_screen.recipe_cell("Sandstone")
			check.call("at the workbench Sandstone can be made (grey)", sb2 != null and not sb2.bad)
			if sb2 != null:
				(_inv_screen.get("_book_scroll") as ScrollContainer).ensure_control_visible(sb2)
				await _frames(3)
				await _click(sb2.get_global_rect().get_center())
				await _frames(3)
				check.call("at the workbench the grid is 3x3", inv.craft_n == 3)
				await _click(_inv_screen.result_slot().get_global_rect().get_center())
				await _frames(3)
				await _key(KEY_ESCAPE)
			check.call("a click on the result, put back: 12 sand -> 12 sandstone (%d -> %d)" % [sand0,
					_carried_count(inv, &"sandstone")], _carried_count(inv, &"sandstone") == sand0 + 12)
			await _shot(UserPaths.DEV + "inv_workbench.png")
			await _key(KEY_E)
		await _gate_furnace(check)
		# The workbench back into storage (the checks after count the chests).
		for key in chests.chests.keys():
			if chests.item_of(key) == &"workbench":
				chests.break_chest(key, false)
		inv.main[wb_at] = ItemStack.make(&"workbench", 1)
		inv.hotbars[inv.active_hotbar][inv.active_slot] = held0
		inv.changed.emit()
	await _shot(UserPaths.DEV + "inv_chest_world.png")
	# Saved with the world, back after generating it again.
	_edits_dirty = true
	save_edits(true)
	var again := settings.duplicate(true)
	settings = {}
	generate(again)
	await _frames(20)
	inv = builder.inv
	check.call("after generating again: coal ore in hotbar 2 slot 3, chests in hotbar 1 slot 9, obsidian in storage",
			inv.hotbars[1][2] != null and inv.hotbars[1][2].id == &"coal_ore"
			and inv.hotbars[0][8] != null and inv.hotbars[0][8].id == &"chest"
			and inv.main[5] != null and inv.main[5].id == &"obsidian")
	var back: Array = chests.slots_of(ckey)
	var gun_back: ItemStack = inv.main[26]
	check.call("after generating again: the rifle in storage, its rounds kept",
			MineHands.is_gun(gun_back) and int(gun_back.data.get("ammo", -1)) == rounds1)
	check.call("after generating again: the chest is there, the soil in it", chests.count() == 1
			and back.size() > 0 and back[0] != null and (back[0] as ItemStack).id == &"soil")
	if chests.count() == 1:
		# A shot breaks it; the soil falls out; flying over it picks it up.
		# Generating again put the player on foot at the spawn, maybe beside
		# the chest: fly 2.4 m over it, out of a drop's reach.
		var box: AABB = chests.box_of(chests.chests[ckey].block)
		set_on_foot(false)
		_fly_to(box.get_center() + Vector3(0, 2.4, 0), Vector3(0, 0, -1))
		walker.pitch = -1.45
		await _frames(10)
		# Only what the shot makes counts: generating again may have topped up
		# the farming kit, and what did not fit lies at the spawn already.
		var before_drops: Array = drops.drops.duplicate()
		_mine(to_global(box.get_center()), Vector3.DOWN, null)
		await _frames(5)
		var fresh: Array = drops.drops.filter(func(d): return not before_drops.has(d))
		check.call("a shot breaks the chest, its soil drops (creative: not the chest) (chests %d, new drops %s)" % [
				chests.count(), str(fresh.map(func(d): return (d.stack as ItemStack).id))],
				chests.count() == 0 and fresh.size() == 1
				and (fresh[0].stack as ItemStack).id == &"soil")
		await _frames(60)
		var soil_drop = fresh[0] if fresh.size() > 0 else null
		var drop_at: Vector3 = soil_drop.pos if soil_drop != null else box.get_center()
		check.call("the drop came to rest on the ground (%.2f m over the chest's floor)"
				% (drop_at.y - box.position.y), soil_drop != null and bool(soil_drop.rest)
				and absf(drop_at.y - box.position.y) < 0.5)
		await _shot(UserPaths.DEV + "inv_drop.png")
		var had := 0
		for a in inv.all_addrs():
			var s := inv.get_slot(a)
			if s != null and s.id == &"soil":
				had += s.count
		_fly_to(drop_at + Vector3(0, 0.1, 0), Vector3(0, 0, -1))
		await _frames(30)
		var now_has := 0
		for a in inv.all_addrs():
			var s := inv.get_slot(a)
			if s != null and s.id == &"soil":
				now_has += s.count
		var free_n := 0
		for a in inv.all_addrs():
			if a.area in [&"hotbar_0", &"hotbar_1", &"main"] and inv.get_slot(a) == null:
				free_n += 1
		check.call("walking over it picks it up (soil %d -> %d; %d free slots, drops %d)" % [had, now_has, free_n, drops.count()],
				soil_drop != null and not drops.drops.has(soil_drop) and now_has > had)
		# The ground under a second chest goes: it breaks.
		_fly_to(box.get_center() + Vector3(0, 2.4, 0), Vector3(0, 0, -1))
		walker.pitch = -1.45
		await _frames(10)
		inv.select_item(&"chest")
		builder.update_target()
		builder.place_target()
		check.call("a second chest put down", chests.count() == 1)
		if chests.count() == 1:
			var k2: String = chests.chests.keys()[0]
			var lo: Vector3i = chests.lo_cell(chests.chests[k2].block)
			var res: Dictionary = BrickTerrain.fill_box(lo + Vector3i(0, -3, 0),
					lo + Vector3i(MineChests.STUDS - 1, -1, MineChests.STUDS - 1), 0, false)
			terrain_edited(res)
			await _frames(5)
			check.call("the ground under it removed: the chest breaks", chests.count() == 0)
		_edits_dirty = true
		save_edits(true)
	# Stage 6: the inventory went into the character file, not the world's.
	_inv_dirty = true
	_edits_dirty = true
	save_edits(true)
	var ch := CharacterSave.load_from(GATE_CHARACTER)
	var cinv := Inventory.new()
	var wtext := FileAccess.get_file_as_string(_inventory_path(save_path()))
	var wsave = JSON.parse_string(wtext)
	check.call("the inventory is in the character file (coal ore in hotbar 2 slot 3)",
			cinv.from_dict(ch.items) and cinv.hotbars[1][2] != null and cinv.hotbars[1][2].id == &"coal_ore")
	check.call("the world file holds only the world's (no hotbars; chests, drops, mode)",
			wsave is Dictionary and not wsave.has("hotbar_0") and wsave.has("chests") and wsave.has("survival"))
	# Stage 7: the world menu's Survival box, clicked.
	toggle_menu()
	await _frames(10)
	var survival_box: CheckBox = _menu.find_child("Survival", true, false) if _menu != null else null
	if survival_box != null:
		await _click(survival_box.get_global_rect().get_center())
	check.call("the world menu's Survival box: survival on", survival_box != null and survival and not inv.creative)
	if _menu != null:
		toggle_menu()
		await _frames(5)
	_fly_to(_eye() - Vector3(0, 1.6, 0), Vector3(0, 0, -1))
	inv.select_item(&"coal_ore")
	var before := inv.hand().count if inv.hand() != null else -1
	builder.size_i = 0
	walker.pitch = -1.0
	await _frames(10)
	builder.update_target()
	var put: bool = builder.place_target()
	var after := inv.hand().count if inv.hand() != null else -1
	# One brick a stud column it fills: 4 for a 2x2 block on flat ground, fewer
	# where the ground already stood in a column (placing only fills air).
	check.call("survival: a 2x2 block uses coal ore up (%d -> %d)" % [before, after],
			put and after < before and after >= before - 12)
	await _frames(5)
	builder.update_target()
	var took: bool = builder.break_target()
	await _frames(5)
	var after2 := inv.hand().count if inv.hand() != null else -1
	check.call("survival: breaking it gives coal ore back (%d -> %d)" % [after, after2], took and after2 > after)
	# Stage 11: the material's colour (V), the shape (Z), turned (R); the cost
	# is the plate cells laid.
	inv.select_item(&"stone")
	await _frames(3)
	await _key(KEY_V)
	var lay: int = builder.lay_material(ItemCatalog.get_def(&"stone"))
	check.call("V: stone lays its next colour (%s)" % names[lay], names[lay] == "dark stone")
	for i in 4:
		await _key(KEY_Z)
	await _key(KEY_R)
	check.call("Z x4: a 2x4 brick; R: turned (%s)" % builder.dims(), builder.dims() == Vector3i(4, 3, 2))
	var s0: int = inv.hand().count
	builder.update_target()
	var laid: bool = builder.place_target()
	await _frames(10)
	var used: int = s0 - inv.hand().count
	builder.update_target()
	var looked := int(builder.target.get("material", 0))
	check.call("a turned 2x4 dark stone brick laid: %d plate cells used (24 at most), the brick looked at is %s"
			% [used, names[looked]], laid and used > 0 and used <= 24 and names[looked] == "dark stone")
	await _shot(UserPaths.DEV + "inv_shapes.png")
	builder.size_i = 0
	builder.turned = false
	# Section 13: a tree felled in survival gives wood and leaves in plate
	# cells, it is gone from the trees, and a wood brick is laid from them.
	var felled_cell: Vector2i = await _gate_fell_tree(check)
	save_edits(true)
	var again2 := settings.duplicate(true)
	settings = {}
	generate(again2)
	await _frames(20)
	check.call("after generating again: still survival", survival and not builder.inv.creative)
	check.call("... and the felled tree still gone (%s)" % felled_cell, felled_cell != Vector2i.MAX
			and _trees.felled.has(felled_cell))
	set_survival(false)
	inv = builder.inv
	# Grenades (the user, 2026-11-25): G throws one; its blast breaks the
	# bricks round it (it crashed: no AI world here, Grenade._clear).
	set_on_foot(false)
	var ge := _eye()
	var gc := Vector2i(floori(ge.x / stud), floori(ge.z / stud))
	_fly_to(Vector3(ge.x, _ground_m(gc.x, gc.y) + 3.0, ge.z), Vector3(0, 0, -1))
	walker.pitch = -0.7
	await _frames(10)
	var edits0 := BrickTerrain.get_edit_count()
	var blasts0 := blasts
	var thrown0 := grenades_thrown
	await _key(KEY_G)
	await _frames(150)
	check.call("G throws a grenade (creative: from the storage's stack)", grenades_thrown == thrown0 + 1)
	check.call("it went off: a blast in the bricks (%d -> %d edits), no crash" % [edits0, BrickTerrain.get_edit_count()],
			blasts > blasts0 and BrickTerrain.get_edit_count() > edits0)
	await _shot(UserPaths.DEV + "inv_grenade.png")
	# A backpack put down (the user): opened, picked up -- swapped for the one
	# worn -- and broken.
	walker.pitch = -1.45
	_fly_to(_eye() - Vector3(0, 1.6, 0) + Vector3(-2.0, 0, 0), Vector3(0, 0, -1))
	await _frames(10)
	var bag := Inventory.make_backpack(&"small_backpack")
	bag.contents[0] = ItemStack.make(&"coal_ore", 7)
	var held_b := inv.hand()
	inv.hotbars[inv.active_hotbar][inv.active_slot] = bag
	inv.changed.emit()
	await _frames(3)
	builder.update_target()
	builder.place_target()
	await _frames(5)
	var bkey := ""
	for k in chests.chests:
		if chests.item_of(k) == &"small_backpack":
			bkey = k
	check.call("RMB with a backpack puts it down, out of the hand (creative too)", bkey != "" and inv.hand() == null)
	builder.update_target()
	builder.place_target()
	await _frames(5)
	check.call("RMB on it opens it: 9 slots, 'Small Backpack', its coal", inventory_open() and inv.area_size(&"chest") == 9
			and inv.chest_title == "Small Backpack" and inv.chest_slots[0] != null and inv.chest_slots[0].count == 7)
	await _shot(UserPaths.DEV + "inv_bag_open.png")
	var worn0 := inv.backpack
	if bkey != "":
		var bblock: Vector3i = chests.chests[bkey].block
		if inventory_open():
			await _click((_inv_screen.get("_wear_btn") as Control).get_global_rect().get_center())
		check.call("its Wear button: worn, the screen shut", not inventory_open() and inv.chest_key == "")
		await _frames(3)
		var lkey := MineChests.key_of(bblock)
		check.call("picked up: the small one worn (its coal is the storage), the large one stands there with its things",
				inv.backpack != null and inv.backpack.id == &"small_backpack" and inv.main[0] != null
				and inv.main[0].id == &"coal_ore" and chests.item_of(lkey) == &"large_backpack"
				and chests.slots_of(lkey) == worn0.contents)
		take_backpack(lkey)
		await _frames(3)
		check.call("swapped back: the large one worn (27 slots), the small one down again",
				inv.backpack != null and inv.backpack.id == &"large_backpack" and inv.backpack.contents == worn0.contents
				and inv.area_size(&"main") == 27 and chests.item_of(lkey) == &"small_backpack")
		var d0 := drops.count()
		chests.break_chest(lkey, false)
		await _frames(3)
		var fell: ItemStack = drops.drops[-1].stack if drops.count() > d0 else null
		check.call("broken: it falls as the small backpack, the coal still in it",
				fell != null and fell.id == &"small_backpack" and fell.contents[0] != null and fell.contents[0].count == 7)
		drops.clear()
	inv.hotbars[inv.active_hotbar][inv.active_slot] = held_b
	inv.changed.emit()
	builder.set_active(false)
	builder.gate_keys = false
	print("[inv-gate] INV-GATE %s (%d failed)%s" % ["PASS" if fails.is_empty() else "FAIL",
			fails.size(), "" if fails.is_empty() else ": " + ", ".join(fails)])
	get_tree().quit(0 if fails.is_empty() else 1)


## --gate=inventory, section 13 (Docs/Inventory.md): the tree nearest the
## player looked at from beside its trunk, LMB (break_target), survival.
## Returns the felled trunk cell, or Vector2i.MAX.
func _gate_fell_tree(check: Callable) -> Vector2i:
	var inv: Inventory = builder.inv
	builder.aim_trees = true
	var here := _eye()
	var best: Dictionary = {}
	var best_d := INF
	for c in _trees._cells:
		for row in _trees._cells[c]:
			var d: float = ((row.xf as Transform3D).origin - here).length()
			if d < best_d:
				best_d = d
				best = row
	check.call("a tree stands near the player (%.0f m)" % best_d, not best.is_empty())
	if best.is_empty():
		return Vector2i.MAX
	var trunk: AABB = Trees.boxes(int(best.variant))[0]
	trunk.position += (best.xf as Transform3D).origin
	var aim := trunk.get_center()
	aim.y = trunk.position.y + minf(1.65, trunk.size.y * 0.5)   # standing eye height
	# From whichever side the ground leaves the trunk in sight.
	for side in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
		var at: Vector3 = aim + side * 2.5 - Vector3(0, 1.6, 0)
		_fly_to(at, -side)
		await _frames(3)
		var dir := (aim - _eye()).normalized()
		_fly_to(at, Vector3(dir.x, 0, dir.z))
		walker.pitch = asin(clampf(dir.y, -1.0, 1.0))
		await _frames(3)
		builder.update_target()
		if builder.target.has("tree"):
			break
	check.call("the trunk is what is looked at, outlined", builder.target.has("tree"))
	if not builder.target.has("tree"):
		return Vector2i.MAX
	var cell: Vector2i = builder.target.tree
	var variant := -1
	for c in _trees._cells:
		for row in _trees._cells[c]:
			if Vector2i(row.x, row.z) == cell:
				variant = int(row.variant)
	await _shot(UserPaths.DEV + "inv_tree.png")
	# Room for exactly what it gives: no wood or leaves carried.
	for a in inv.all_addrs():
		var s := inv.get_slot(a)
		if s != null and (s.id == &"wood" or s.id == &"leaves"):
			inv.set_slot(a, null)
	inv.select_item(&"pickaxe")
	# The trees standing round it, not the world's count: far ones are still
	# streaming in.
	var round_it := func() -> Array:
		return _trees._rows_near(aim).map(func(row: Dictionary) -> Vector2i: return Vector2i(row.x, row.z))
	var before: Array = round_it.call()
	var want: Dictionary = Trees.yield_cells(variant)
	var felled: bool = builder.break_target()
	await _frames(5)
	var wood := inv.count_of({"id": &"wood", "tag": "", "count": 1})
	var leaves := inv.count_of({"id": &"leaves", "tag": "", "count": 1})
	var after: Array = round_it.call()
	var lost: Array = before.filter(func(c: Vector2i) -> bool: return not after.has(c))
	check.call("LMB fells it and no other: of %d trees round it %s went, %s in the felled set" % [before.size(), lost, cell],
			felled and lost == [cell] and _trees.felled.has(cell))
	check.call("survival: its trunk as %d wood, its canopy as %d leaves (want %s)" % [wood, leaves, want],
			wood == int(want.wood) and leaves == int(want.leaves) and wood > 0)
	builder.update_target()
	check.call("the tree is no longer looked at", builder.target.get("tree", Vector2i.MAX) != cell)
	await _shot(UserPaths.DEV + "inv_tree_felled.png")
	# A wood brick laid from the stack: a 2x2 brick, on the ground below. The
	# hotbars are full, so the wood went to storage: onto hotbar 1 slot 1 with it.
	for a in inv.all_addrs():
		var s := inv.get_slot(a)
		if s != null and s.id == &"wood" and not String(a.area).begins_with("hotbar"):
			var bar_a := Inventory.addr(inv.hotbar_area(), 0)
			var was := inv.get_slot(bar_a)
			inv.set_slot(bar_a, s)
			inv.set_slot(a, was)
			inv.changed.emit()
			break
	check.call("the wood can be put in the hand", inv.select_item(&"wood"))
	builder.size_i = 0
	walker.pitch = -0.9
	await _frames(5)
	builder.update_target()
	var laid: bool = builder.place_target()
	await _frames(10)
	var used: int = wood - inv.count_of({"id": &"wood", "tag": "", "count": 1})
	builder.update_target()
	var names := BrickTerrain.material_names()
	var looked := int(builder.target.get("material", 0))
	check.call("a wood brick laid: %d plate cells of wood used, the brick looked at is %s"
			% [used, names[looked] if looked < names.size() else str(looked)],
			laid and used > 0 and used <= 12 and looked < names.size() and names[looked] == "wood")
	await _shot(UserPaths.DEV + "inv_wood_brick.png")
	return cell


func _inv_slot(scr: InventoryScreen, a: Dictionary, item := &"", shown := false) -> InvSlot:
	for s in scr.find_children("*", "InvSlot", true, false):
		var slot := s as InvSlot
		if slot.show_count > 0:
			continue        # the Recipes list's pictures, not the catalog's slots
		if shown and not slot.is_visible_in_tree():
			continue        # a furnace's slots are chest slots too: the one on screen
		if a.is_empty() and slot.addr.is_empty() and slot.item_id == item:
			return slot
		if not a.is_empty() and not slot.addr.is_empty() and slot.addr.area == a.area \
				and slot.addr.index == a.index:
			return slot
	return null


## How many of item `id` the inventory carries (the gate's crafting checks).
func _carried_count(inv: Inventory, id: StringName) -> int:
	return inv.count_of({"id": id, "tag": "", "count": 1})


## --gate=inventory, Docs/Inventory.md 15: a furnace from the kit put down
## beside the workbench; RMB opens its screen; the book's Iron ingot puts the
## carried ore on top, real clicks put the coal below; it smelts with the
## world's time (moved on here), the arrow and flame show it; the ingots
## clicked out; then, the screen shut, it catches up an absence at once.
func _gate_furnace(check: Callable) -> void:
	var inv: Inventory = builder.inv
	var fu_at := -1
	for i in inv.main.size():
		if inv.main[i] != null and inv.main[i].id == &"furnace":
			fu_at = i
	check.call("the kit has a furnace in storage", fu_at >= 0)
	if fu_at < 0:
		return
	var held0 := inv.hand()
	inv.hotbars[inv.active_hotbar][inv.active_slot] = inv.main[fu_at]
	inv.main[fu_at] = null
	inv.changed.emit()
	# Beside the workbench, over a spot it can stand on: the ground steps by
	# plates, and a step under its 2x2 studs refuses it.
	var from := _eye() - Vector3(0, 1.6, 0)
	for off in [Vector2(1.6, 0), Vector2(-1.6, 0), Vector2(0, 1.6), Vector2(0, -1.6), Vector2(2.4, 0),
			Vector2(-2.4, 0), Vector2(0, 2.4), Vector2(0, -2.4), Vector2(2.4, 2.4), Vector2(-2.4, -2.4),
			Vector2(3.2, 0), Vector2(-3.2, 0), Vector2(0, 3.2), Vector2(0, -3.2)]:
		_fly_to(from + Vector3(off.x, 0, off.y), Vector3(0, 0, -1))
		walker.pitch = -1.45
		await _frames(10)
		builder.update_target()
		if builder.target.has("cell") and not builder.target.has("chest") and chests.can_place(
				MineChests.block_of(Vector3i(builder.target.cell) + Vector3i(builder.target.normal))):
			break
	var n0 := chests.count()
	builder.place_target()
	await _frames(5)
	var fkey := ""
	for key in chests.chests:
		if chests.item_of(key) == &"furnace":
			fkey = key
	if fkey == "":
		@warning_ignore("incompatible_ternary")
		print("[inv-gate] no furnace down: hand %s, target %s" % [inv.hand().id if inv.hand() != null else "none", builder.target])
	check.call("RMB with a furnace puts one down, three slots", chests.count() == n0 + 1 and fkey != ""
			and chests.slots_of(fkey).size() == Smelting.SLOTS)
	builder.update_target()
	builder.place_target()
	await _frames(5)
	check.call("RMB on the furnace opens the furnace screen", inventory_open() and inv.chest_key == fkey
			and inv.chest_rules == "furnace" and (_inv_screen.get("_furnace_box") as Control).is_visible_in_tree())
	if inventory_open() and fkey != "":
		var scr := _inv_screen
		var fs: Array = chests.slots_of(fkey)
		inv.main[10] = ItemStack.make(&"iron_ore", 24)
		inv.main[11] = ItemStack.make(&"coal_ore", 12)
		inv.changed.emit()
		await _frames(3)
		var cell := scr.recipe_cell("Iron ingot")
		check.call("the book lists Iron ingot (grey: ore carried), not Sandstone", cell != null and not cell.bad
				and scr.recipe_cell("Sandstone") == null)
		if cell != null:
			await _click(cell.get_global_rect().get_center())
			await _frames(3)
		check.call("a click on it: the 24 iron ore on top", fs[Smelting.INPUT] != null
				and fs[Smelting.INPUT].id == &"iron_ore" and fs[Smelting.INPUT].count == 24 and inv.main[10] == null)
		await _click(_inv_slot(scr, Inventory.addr(&"main", 11)).get_global_rect().get_center())
		await _click(_inv_slot(scr, Inventory.addr(&"chest", Smelting.FUEL), &"", true).get_global_rect().get_center())
		await _frames(3)
		check.call("the coal picked up and put below", inv.cursor == null and (fs[Smelting.FUEL] != null
				and fs[Smelting.FUEL].id == &"coal_ore" or not chests.furnace_state(fkey).is_empty()
				and float(chests.furnace_state(fkey).burn) > 0.0))
		world_time += 2.5
		await _frames(30)
		var st: Dictionary = chests.furnace_state(fkey)
		var arrow: Control = scr.get("_farrow")
		check.call("2.5 s on: lit (%.1f s of fire), the smelt half done, the arrow shows it (%.2f)" % [
				float(st.get("burn", 0)), float(arrow.get("frac"))], float(st.get("burn", 0)) > 30.0
				and float(arrow.get("frac")) > 0.3 and fs[Smelting.OUTPUT] == null)
		await _shot(UserPaths.DEV + "inv_furnace.png")
		world_time += 10.0
		await _frames(30)
		check.call("10 s more: 2 iron ingots out, the ore all smelted", fs[Smelting.OUTPUT] != null
				and fs[Smelting.OUTPUT].id == &"iron_ingot" and fs[Smelting.OUTPUT].count == 2 and fs[Smelting.INPUT] == null)
		await _shot(UserPaths.DEV + "inv_furnace_done.png")
		var ing0 := _carried_count(inv, &"iron_ingot")
		await _click(_inv_slot(scr, Inventory.addr(&"chest", Smelting.OUTPUT), &"", true).get_global_rect().get_center())
		await _click(_inv_slot(scr, Inventory.addr(&"main", 12)).get_global_rect().get_center())
		check.call("the ingots clicked out into storage", _carried_count(inv, &"iron_ingot") == ing0 + 2
				and fs[Smelting.OUTPUT] == null and inv.cursor == null)
		await _key(KEY_E)
		check.call("E closes the furnace", not inventory_open() and inv.chest_key == "")
		# Shut: it goes on with the world's time (an absence caught up at once).
		fs[Smelting.INPUT] = ItemStack.make(&"gold_ore", 36)
		fs[Smelting.FUEL] = ItemStack.make(&"coal_ore", 12)
		world_time += 60.0
		await _frames(30)
		check.call("screen shut, a minute on: 3 gold ingots", fs[Smelting.OUTPUT] != null
				and fs[Smelting.OUTPUT].id == &"gold_ingot" and fs[Smelting.OUTPUT].count == 3)
		var sv: Dictionary = chests.to_save()
		check.call("the furnace is saved with its fire", sv.has(fkey) and sv[fkey].has("furnace"))
		for i in Smelting.SLOTS:
			fs[i] = null
		chests.break_chest(fkey, false)
	inv.main[fu_at] = ItemStack.make(&"furnace", 1)
	inv.hotbars[inv.active_hotbar][inv.active_slot] = held0
	inv.changed.emit()


## A click with `button`, real events (the gates' `_click` is the left one).
func _click_button(at: Vector2, button: MouseButton) -> void:
	var m := InputEventMouseMotion.new()
	m.position = at
	m.global_position = at
	Input.parse_input_event(m)
	await _frames(2)
	for down in [true, false]:
		var b := InputEventMouseButton.new()
		b.button_index = button
		b.position = at
		b.global_position = at
		b.pressed = down
		b.button_mask = (1 << (button - 1)) if down else 0
		Input.parse_input_event(b)
		await _frames(2)


## A left-button drag through `pts`, real events: press at the first, moves
## with the button held, release at the last.
func _gate_drag(pts: Array[Vector2]) -> void:
	var m := InputEventMouseMotion.new()
	m.position = pts[0]
	m.global_position = pts[0]
	Input.parse_input_event(m)
	await _frames(2)
	var b := InputEventMouseButton.new()
	b.button_index = MOUSE_BUTTON_LEFT
	b.position = pts[0]
	b.global_position = pts[0]
	b.pressed = true
	b.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(b)
	await _frames(2)
	for p in pts.slice(1):
		m = InputEventMouseMotion.new()
		m.position = p
		m.global_position = p
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		Input.parse_input_event(m)
		await _frames(2)
	b = b.duplicate()
	b.position = pts[-1]
	b.global_position = pts[-1]
	b.pressed = false
	b.button_mask = 0
	Input.parse_input_event(b)
	await _frames(3)


## -- --gate=look: the same close view of the ground four ways -- FXAA on and
## off, the printed lines on and off -- at render scale 1 and MSAA 2x (the
## user's saved video settings), to see what makes the bricks look soft.
## `--look=above`: grass and stone near the spawn from above, 4 and 9 m up
## (user://dev/mine_look_above_*.png; `--look=eye`: the same at eye height,
## mine_look_eye_*.png), for which way the
## bond's bricks run (TerrainGen2 29); `--bond-turn=X` for an A/B.
## -- --gate=pbrwood (Docs/PbrWood.md 8): the ground's wood and leaves in
## the PBR sets. The tree nearest the spawn felled; beside its site a wall of
## every wood and leaf colour, a column of three 2x2 bricks each, laid as the
## builder lays them; shot near, mid and far (user://dev/pbr_terrain_*.png),
## and near again with the sets off (pbr_far_range 0): the sets must change
## the wall's pixels. Prints PBRWOOD-GATE PASS/FAIL.
func _run_pbrwood_gate() -> void:
	var fails: Array[String] = []
	var check := func(what: String, ok: bool) -> void:
		print("[pbr-gate] %s %s" % ["ok  " if ok else "FAIL", what])
		if not ok:
			fails.append(what)
	var vp := get_viewport()
	vp.scaling_3d_scale = 1.0
	vp.use_taa = false
	_time = 0.42
	set_on_foot(false)
	await _frames(40)
	# -- --pbr-half: the PBR arrays at half size, for an A/B of the pictures
	# (test only, tools/passes/pbr_half.gd; Docs/TerrainRegions.md 2.4).
	if "--pbr-half" in OS.get_cmdline_user_args():
		var r: Array = await PbrHalf.swap(get_tree())
		print("[pbr-gate] arrays at half size: video textures %.1f -> %.1f MB (%.0f s to make)" % [r[0], r[1], r[2]])
	var here := _eye()
	var best: Dictionary = {}
	var best_d := INF
	for c in _trees._cells:
		for row in _trees._cells[c]:
			var d: float = ((row.xf as Transform3D).origin - here).length()
			if d < best_d:
				best_d = d
				best = row
	check.call("a tree near the spawn (%.0f m)" % best_d, not best.is_empty())
	if best.is_empty():
		print("[pbr-gate] PBRWOOD-GATE FAIL (no tree)")
		get_tree().quit(1)
		return
	var cell := Vector2i(best.x, best.z)
	check.call("it is felled", not fell_tree(cell).is_empty())
	var names := Array(BrickTerrain.material_names())
	var cols := ["wood", "pale wood", "birch wood", "leaves", "light leaves", "autumn leaves", "red leaves"]
	var x0 := cell.x + 4
	var laid := 0
	for i in cols.size():
		var m: int = names.find(cols[i])
		var x := x0 + i * 2
		var base := maxi(maxi(BrickTerrain.surface_plate(x, cell.y), BrickTerrain.surface_plate(x + 1, cell.y)),
				maxi(BrickTerrain.surface_plate(x, cell.y + 1), BrickTerrain.surface_plate(x + 1, cell.y + 1))) + 1
		for k in 3:
			var lo := Vector3i(x, base + k * 3, cell.y)
			var hi := lo + Vector3i(1, 2, 1)
			var res: Dictionary = BrickTerrain.fill_box(lo, hi, m, true)
			BrickTerrain.mark_placed(lo, hi, m)
			terrain_edited(res)
		if BrickTerrain.solid_at(x, base + 8, cell.y) == m:
			laid += 1
	check.call("a column of each colour laid (%d of %d)" % [laid, cols.size()], laid == cols.size())
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	# The wall's near face (-z), terrain frame: what every shot looks at.
	var y_lo := _ground_m(x0 + cols.size(), cell.y)
	var face_lo := Vector3(x0 * stud, y_lo, cell.y * stud)
	var face_hi := Vector3((x0 + cols.size() * 2) * stud, y_lo + 9.0 * plate, cell.y * stud)
	var aim := (face_lo + face_hi) * 0.5
	if _hud_layer != null:
		_hud_layer.visible = false
	var look := func(dist: float) -> void:
		var eye: Vector3 = aim + Vector3(dist * 0.25, dist * 0.3, -dist)
		_fly_to(eye - Vector3(0, 1.6, 0), Vector3(0, 0, 1))
		await _frames(3)
		# A little right of the wall's middle (screen right is -x looking
		# +z): the held item covers the bottom right.
		var dir: Vector3 = (aim - Vector3(dist * 0.12, 0, 0) - _eye()).normalized()
		_fly_to(eye - Vector3(0, 1.6, 0), Vector3(dir.x, 0, dir.z))
		walker.pitch = asin(clampf(dir.y, -1.0, 1.0))
	await look.call(3.0)
	await _frames(90)
	await _shot(UserPaths.DEV + "pbr_terrain_near.png")
	var near_on := vp.get_texture().get_image()
	# Where the wall's face is in that picture.
	var eye_cam := _eye_camera()
	var rect := Rect2(eye_cam.unproject_position(to_global(face_lo)), Vector2.ZERO)
	for corner in [Vector3(face_hi.x, face_lo.y, face_lo.z), Vector3(face_lo.x, face_hi.y, face_lo.z), face_hi]:
		rect = rect.expand(eye_cam.unproject_position(to_global(corner)))
	# The same view with the sets off (the overlay copies the ground's
	# parameters once a second); the camera has not moved.
	_mat.set_shader_parameter("pbr_far_range", 0.0)
	await _frames(90)
	await _shot(UserPaths.DEV + "pbr_terrain_near_off.png")
	var near_off := vp.get_texture().get_image()
	_mat.set_shader_parameter("pbr_far_range", 60.0)
	if "--measure" in OS.get_cmdline_user_args():
		await _pbrwood_measure(look)
	var shots := [["mid", 10.0], ["far", 40.0]]
	# -- --pbr-close: and from 1 m and 0.5 m, where the arrays' finest level
	# is what is drawn (at 3 m it is not).
	if "--pbr-close" in OS.get_cmdline_user_args():
		shots = [["close", 1.0], ["closest", 0.5]] + shots
	for sh in shots:
		await look.call(float(sh[1]))
		await _frames(90)
		await _shot(UserPaths.DEV + "pbr_terrain_%s.png" % sh[0])
	if _hud_layer != null:
		_hud_layer.visible = true
	# Texture detail (neighbouring pixels' difference) over the wall's part
	# of the picture, sets on against off: the photo's figure is detail the
	# flat colour lacks (the sea and clouds move between the two, so a plain
	# difference is noise). Down to the picture's foot: the wall's lower
	# courses run off it.
	var sz := near_on.get_size()
	rect = rect.intersection(Rect2(Vector2.ZERO, Vector2(sz)))
	rect.end.y = sz.y
	var detail := func(img: Image) -> float:
		var sum := 0.0
		var n := 0
		for y in range(int(rect.position.y), int(rect.end.y) - 1, 2):
			for x in range(int(rect.position.x), int(rect.end.x) - 1, 2):
				var a := img.get_pixel(x, y)
				var b := img.get_pixel(x + 1, y)
				var c := img.get_pixel(x, y + 1)
				sum += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) 						+ absf(a.r - c.r) + absf(a.g - c.g) + absf(a.b - c.b)
				n += 6
		return sum / maxf(float(n), 1.0)
	var on_d: float = detail.call(near_on)
	var off_d: float = detail.call(near_off)
	print("[pbr-gate] the wall on screen: %s" % rect)
	check.call("the wall fills a good part of the near picture (%.0f px)" % rect.get_area(),
			rect.get_area() > 40000.0)
	check.call("the sets give the wall its figure up close (detail %.4f on, %.4f off)" % [on_d, off_d],
			on_d > off_d * 1.5)
	print("[pbr-gate] PBRWOOD-GATE %s (%d failed)%s" % ["PASS" if fails.is_empty() else "FAIL",
			fails.size(), "" if fails.is_empty() else ": " + ", ".join(fails)])
	get_tree().quit(0 if fails.is_empty() else 1)


## --gate=pbrwood --measure: what the sets cost the GPU (Docs/PbrWood.md 8),
## flat out like --gate=gpu (vsync and the fps cap off, in memory only),
## from the near view and from a metre (the wall filling the picture): sets
## on against off (pbr_far_range 0), three times each way in turn so the
## heat's drift falls out. Only trustworthy with the editor closed and no
## other runs (CLAUDE.md).
func _pbrwood_measure(look: Callable) -> void:
	var menu_settings := get_node_or_null(^"/root/MenuSettings")
	if menu_settings != null:
		menu_settings.set_value(&"vsync", 0, false)      # in memory: never saved
		menu_settings.set_value(&"max_fps", 0, false)
	for view_d in [3.0, 1.0]:
		await look.call(view_d)
		var d_gpu := 0.0
		var d_frame := 0.0
		for r in 3:
			_mat.set_shader_parameter("pbr_far_range", 60.0)
			await _frames(70)      # the overlay copies the ground's parameters once a second
			var on: Dictionary = await _gpu_measure()
			_mat.set_shader_parameter("pbr_far_range", 0.0)
			await _frames(70)
			var off: Dictionary = await _gpu_measure()
			print(_gpu_line("%.0f m sets on, round %d" % [view_d, r + 1], on, {}))
			print(_gpu_line("%.0f m sets off, round %d" % [view_d, r + 1], off, on))
			d_gpu += float(on.gpu) - float(off.gpu)
			d_frame += float(on.frame) - float(off.frame)
		print("[pbr-cost] %.0f m: the sets cost %+.3f ms GPU, %+.3f ms frame (mean of 3)" % [view_d, d_gpu / 3.0, d_frame / 3.0])
	_mat.set_shader_parameter("pbr_far_range", 60.0)
	await look.call(3.0)


func _run_look_gate() -> void:
	var vp := get_viewport()
	vp.scaling_3d_scale = 1.0
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.msaa_3d = Viewport.MSAA_2X
	vp.use_taa = false
	_time = 0.42
	set_on_foot(false)
	var e := _eye()
	var stud := BrickWorld.get_stud_metres()
	var c := Vector2i(floori(e.x / stud), floori(e.z / stud))
	_fly_to(Vector3(e.x, _ground_m(c.x, c.y) + 1.6, e.z), Vector3(1, 0, -1).normalized())
	walker.pitch = -0.5
	await _frames(60)
	var eye_level := "--look=eye" in OS.get_cmdline_user_args()
	if "--look=above" in OS.get_cmdline_user_args() or eye_level:
		# The ground's bricks from above, near and higher (TerrainGen2 29:
		# which way the bond's bricks run); `--bond-turn=X` for an A/B.
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		var tag := "turn_%s" % str(TerrainFit.get_configured().get("bond_turn", 0.0))
		view.rig.visible = false
		if view.arms != null:
			view.arms.visible = false
		_hud.visible = false
		# The nearest grass and stone columns (sand and gravel are always 1x1:
		# no bond to see), each with a step or two round it.
		var names := Array(BrickTerrain.material_names())
		for want in ["grass", "stone"]:
			var m: int = names.find(want)
			var at := c
			for r in range(8, 400, 8):
				var hit := false
				for k in 16:
					var q := c + Vector2i(roundi(r * cos(k * TAU / 16.0)), roundi(r * sin(k * TAU / 16.0)))
					var pl := BrickTerrain.surface_plate(q.x, q.y)
					if BrickTerrain.solid_at(q.x, pl, q.y) != m:
						continue
					var steps := 0
					for d in [Vector2i(6, 0), Vector2i(-6, 0), Vector2i(0, 6), Vector2i(0, -6)]:
						var dp := absi(BrickTerrain.surface_plate(q.x + d.x, q.y + d.y) - pl)
						if dp >= 3 and dp <= 9:
							steps += 1
					if steps >= 2:
						at = q
						hit = true
						break
				if hit:
					break
			print("[mine-look] %s from above at %s" % [want, at])
			for h in ([1.6] if eye_level else [4.0, 9.0]):
				_fly_to(Vector3((at.x + 0.5) * stud, _ground_m(at.x, at.y) + h, (at.y + 0.5) * stud),
						Vector3(1, 0, -1).normalized())
				walker.pitch = -0.3 if eye_level else -1.25
				await _frames(90)
				await _shot(UserPaths.DEV + "mine_look_%s_%s_%s_%dm.png" % ["eye" if eye_level else "above", want, tag, int(h)])
		get_tree().quit()
		return
	if "--look=parts" in OS.get_cmdline_user_args():
		# Which painted effect is the grain: each off in turn, FXAA off.
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		var keys := ["print_lines_enabled", "seams_enabled", "chamfer_enabled",
				"stud_shadows_enabled", "studs_enabled"]
		for k in keys:
			_mat.set_shader_parameter(k, true)
		await _frames(12)
		await _shot(UserPaths.DEV + "mine_part_all_on.png")
		for k in keys:
			_mat.set_shader_parameter(k, false)
			await _frames(12)
			await _shot(UserPaths.DEV + "mine_part_no_%s.png" % k)
			_mat.set_shader_parameter(k, true)
		for k in keys:
			_mat.set_shader_parameter(k, false)
		await _frames(12)
		await _shot(UserPaths.DEV + "mine_part_all_off.png")
		for k in keys:
			_mat.set_shader_parameter(k, true)
		_rig.sun.shadow_enabled = false
		await _frames(12)
		await _shot(UserPaths.DEV + "mine_part_no_sun_shadow.png")
		_rig.sun.shadow_enabled = true
		# (a) the ground out of the shadow map
		for t in _streamer.tiles():
			(t as TerrainTile).set_casts_shadow(false)
		await _frames(12)
		await _shot(UserPaths.DEV + "mine_part_ground_no_cast.png")
		for t in _streamer.tiles():
			(t as TerrainTile).set_casts_shadow(true)
		# (b) casting, with more bias
		var b0 := _rig.sun.shadow_bias
		var n0 := _rig.sun.shadow_normal_bias
		_rig.sun.shadow_bias = 0.4
		_rig.sun.shadow_normal_bias = 4.0
		await _frames(12)
		await _shot(UserPaths.DEV + "mine_part_more_bias.png")
		_rig.sun.shadow_bias = b0
		_rig.sun.shadow_normal_bias = n0
		print("[mine-look] sun shadow bias %.3f normal bias %.3f, max distance %.0f, mode %d, terrain casts within %d tiles"
				% [_rig.sun.shadow_bias, _rig.sun.shadow_normal_bias, _rig.sun.directional_shadow_max_distance,
				_rig.sun.directional_shadow_mode, _streamer.shadow_radius])
		get_tree().quit()
		return
	for fx in [true, false]:
		for lines in [true, false]:
			vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if fx else Viewport.SCREEN_SPACE_AA_DISABLED
			_mat.set_shader_parameter("print_lines_enabled", lines)
			for m in [TerrainTile.instance_material(), TerrainTile.stud_material()]:
				m.set_shader_parameter("print_lines_enabled", lines)
			await _frames(12)
			await _shot(UserPaths.DEV + "mine_look_fxaa_%s_lines_%s.png" % ["on" if fx else "off", "on" if lines else "off"])
	get_tree().quit()


func _click(at: Vector2) -> void:
	var m := InputEventMouseMotion.new()
	m.position = at
	m.global_position = at
	Input.parse_input_event(m)
	await _frames(2)
	for down in [true, false]:
		var b := InputEventMouseButton.new()
		b.button_index = MOUSE_BUTTON_LEFT
		b.position = at
		b.global_position = at
		b.pressed = down
		b.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		Input.parse_input_event(b)
		await _frames(2)


func _run_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)

	_time = 0.42
	await _frames(20)
	await _shot(dev + "mine_spawn.png")
	# Fly up for the overview, then out along X far enough to re-centre the
	# far rings twice, then back down to stand.
	set_on_foot(false)
	walker.place(walker.global_position + Vector3(0, 60, 0), Vector3(1, -0.35, 0.4).normalized())
	walker.pitch = -0.45
	await _frames(30)
	print("[mine-gate] flying: collision layer %d mask %d, drawn camera is the pawn's %s, %.2f m from the flight camera, arms shown %s"
			% [walker.collision_layer, walker.collision_mask, cam.current,
			cam.global_position.distance_to(walker.camera.global_position), view.rig.visible])
	await _shot(dev + "mine_overview.png")
	await _gate_flight()
	await _frames(120)
	print("[mine-gate] holes round the camera after the flight: %d" % _holes())
	await _shot(dev + "mine_far_away.png")
	# A cliff or a mountain, for overhangs: the highest ground near here.
	var e := _eye()
	var stud := BrickWorld.get_stud_metres()
	var best := Vector2i.ZERO
	var best_h := -(1 << 30)
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	for dz in range(-300, 300, 12):
		for dx in range(-300, 300, 12):
			var h := BrickTerrain.surface_plate(c0.x + dx, c0.y + dz)
			if h > best_h:
				best_h = h
				best = c0 + Vector2i(dx, dz)
	var top := Vector3((best.x + 0.5) * stud, _ground_m(best.x, best.y), (best.y + 0.5) * stud)
	_fly_to(top + Vector3(-22, 6, -22), (top - (top + Vector3(-22, 6, -22))).normalized())
	walker.pitch = -0.2
	await _frames(90)
	await _shot(dev + "mine_mountain.png")
	# Night.
	_time = 0.02
	await _frames(20)
	await _shot(dev + "mine_night.png")
	_time = 0.42
	# The menu, then a new world from changed settings.
	toggle_menu()
	await _frames(10)
	print("[mine-gate] menu open: world stopped %s, mouse visible %s" % [not can_process(),
			Input.mouse_mode == Input.MOUSE_MODE_VISIBLE])
	await _menu_map_drawn()
	await _shot(dev + "mine_menu.png")
	var s := settings.duplicate(true)
	s["seed"] = int(s.seed) + 1
	s.gen["height_scale"] = 1.4
	toggle_menu()
	var g0 := Time.get_ticks_usec()
	generate(s)
	print("[mine-gate] regenerated in %.0f ms" % (float(Time.get_ticks_usec() - g0) / 1000.0))
	await _frames(40)
	await _shot(dev + "mine_regenerated.png")
	await _gate_build()
	# Landing in mid-air: the pawn is put where the flight is, not dropped
	# to the ground.
	var at := walker.global_position + Vector3(0, 12, 0)
	walker.global_position = at
	await _frames(2)
	at = walker.global_position
	set_on_foot(true)
	print("[mine-gate] landed %.2f m from where the flight was (ground %.1f m below)"
			% [pawn.feet().distance_to(at), at.y - _ground_m(floori(to_local(at).x / BrickWorld.get_stud_metres()),
			floori(to_local(at).z / BrickWorld.get_stud_metres()))])
	await _frames(60)
	await _gate_cave()
	await _gate_edits()
	print("[mine-gate] ramp bodies: worst build %.2f ms (TerrainTile.ramps_worst_ms)" % TerrainTile.ramps_worst_ms)
	print("[mine-gate] done")
	get_tree().quit()


## -- --gate=breaklag: HOW LONG A BROKEN BRICK TAKES TO GO from the ground
## (the user: "a hesitation when I break a brick"). Single shots spaced out,
## then three bricks at once; each stage timed: the brick found and cleared
## (find_brick on a worker), the tile marked,
## its bake started (a free slot), the bake landed, the new tile swapped in.
## Latency, not frame time: the frames are the edit gate's (--gate).
## `--streaming`: each shot fired with new ground streaming in, as when
## walking or flying (Docs/MineWorld.md 21): a strip of 18 tiles beside the
## player, 2-3 tiles off, is dropped and baked again as new ground just before
## it -- more than the streamer's slots, so the edit's bake competes with them.
func _run_breaklag_gate() -> void:
	await _frames(60)
	set_on_foot(true)
	await _frames(60)
	_streamer.log_latency = true
	var stud := BrickWorld.get_stud_metres()
	var e := _eye()
	var rows: Array = []
	var streaming := "--streaming" in OS.get_cmdline_user_args()
	var t_eye := _tile_of(e)
	if "--burst" in OS.get_cmdline_user_args():
		await _breaklag_burst(e, stud)
		_streamer.log_latency = false
		print("[breaklag] " + _light_only_line())
		print("[breaklag] done")
		get_tree().quit()
		return
	var shoot := func(k: int, n: int) -> void:
		break_log.clear()
		_streamer.latency_log.clear()
		if streaming:
			_streamer.invalidate(Rect2i(t_eye + Vector2i(-3 if k % 2 == 0 else 2, -4), Vector2i(2, 9)))
		var t0 := Time.get_ticks_usec()
		for j in n:
			var p := e + Vector3(1.6 + float((k * 3 + j) % 6) * 0.7, 0.0, -2.4 - floorf(float(k * 3 + j) / 6.0) * 0.7)
			var c := Vector2i(floori(p.x / stud), floori(p.z / stud))
			p.y = _ground_m(c.x, c.y) - 0.2
			_mine(p, Vector3.DOWN, null)
		# The hole is seen when the tile swaps in (the instant holes went in
		# 5d, Docs/HandoffEditCells.md): `total` below.
		for f in 45:
			await get_tree().process_frame
		var found := 0
		for b in break_log:
			found = maxi(found, int(b.found) - t0)
		var first_dirty := 1 << 62
		var first_bake := 1 << 62
		var last_land := 0
		var last_swap := 0
		for r in _streamer.latency_log:
			first_dirty = mini(first_dirty, int(r.dirty))
			first_bake = mini(first_bake, int(r.get("bake", r.dirty)))
			last_land = maxi(last_land, int(r.get("land", r.dirty)))
			last_swap = maxi(last_swap, int(r.swap))
		if _streamer.latency_log.is_empty():
			print("[breaklag] %d brick(s): no tile swapped (missed?)" % n)
			return
		var row := {"n": n, "tiles": _streamer.latency_log.size(), "find": found / 1000.0,
				"mark": (first_dirty - t0 - found) / 1000.0, "wait": (first_bake - first_dirty) / 1000.0,
				"bake": (last_land - first_bake) / 1000.0, "swap": (last_swap - last_land) / 1000.0,
				"total": (last_swap - t0) / 1000.0}
		rows.append(row)
		print("[breaklag] %d brick(s), %d tile(s): found %.0f ms, marked +%.0f, bake started +%.0f, baked +%.0f, swapped +%.0f = %.0f ms" % [
				n, row.tiles, row.find, row.mark, row.wait, row.bake, row.swap, row.total])
	var all_stamps: Array = []
	for k in 12:
		await shoot.call(k, 1)
		all_stamps.append_array(_streamer.latency_log)
	for k in 4:
		await shoot.call(12 + k, 3)
		all_stamps.append_array(_streamer.latency_log)
	_streamer.latency_log = all_stamps
	_print_bake_split("streaming" if streaming else "spaced")
	for n in [1, 3]:
		var sum := {}
		var worst := 0.0
		var cnt := 0
		for r in rows:
			if int(r.n) != n:
				continue
			cnt += 1
			worst = maxf(worst, float(r.total))
			for k in ["find", "mark", "wait", "bake", "swap", "total"]:
				sum[k] = float(sum.get(k, 0.0)) + float(r[k])
		if cnt == 0:
			continue
		print("[breaklag] %d brick(s), mean of %d: found %.0f, marked +%.0f, bake started +%.0f, baked +%.0f, swapped +%.0f = %.0f ms (worst %.0f)" % [
				n, cnt, sum.find / cnt, sum.mark / cnt, sum.wait / cnt, sum.bake / cnt, sum.swap / cnt, sum.total / cnt, worst])
	_streamer.log_latency = false
	print("[breaklag] " + _light_only_line())
	print("[breaklag] done")
	get_tree().quit()


## --gate=breaklag --burst: SUSTAINED FIRE (the user: "sometimes full
## seconds" before a broken brick goes, Docs/MineWorld.md 21). Ten shots a
## second for 3 s (`--burst-every=N` frames a shot, 6) into the ground in front, a few studs apart, then quiet;
## each shot is timed from the trigger to the frame its hole is DRAWN (every
## tile it changed swapped in at its generation or later).
func _breaklag_burst(e: Vector3, stud: float) -> void:
	break_log.clear()
	var shots := 30
	var f := 0
	var fired := 0
	var gone: Array[float] = []
	# Holes drawn in the shot's frame, the next, the one after, later.
	BrickTerrain.get_tile_pack_stats(true)   # counters from the burst's start
	var frames_late := [0, 0, 0, 0]
	var late_shots: Array[String] = []
	var every := 6
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--burst-every="):
			every = maxi(1, int(arg.split("=")[1]))
	while f < 600:
		if fired < shots and f % every == 0:
			var p := e + Vector3(1.2 + float(fired % 5) * 0.7, 0.0, -2.0 - floorf(float(fired) / 5.0) * 0.7)
			var c := Vector2i(floori(p.x / stud), floori(p.z / stud))
			p.y = _ground_m(c.x, c.y) - 0.2
			_mine(p, Vector3.DOWN, null)
			fired += 1
		# Checked just before this frame's picture is drawn (after every
		# node's process: the frame's swaps are in), so a hole is counted in
		# the frame it is drawn, not the next one (Docs/HandoffEditCells.md 5d).
		await RenderingServer.frame_pre_draw
		var pic := Engine.get_process_frames()
		for b in break_log:
			if not b.has("want") or b.has("gone"):
				continue
			var shown := true
			for c in b.want:
				if int(_streamer.drawn_gen.get(c, -1)) < int(b.want[c]):
					shown = false
			if shown:
				b["gone"] = Time.get_ticks_usec()
				gone.append((b.gone - b.shot) / 1000.0)
				var late := pic - int(b.get("frame", pic))
				frames_late[mini(late, 3)] += 1
				if late >= 2:
					late_shots.append("#%d %d frames, tiles %s%s" % [break_log.find(b), late, str(b.want),
							_gen_chain(b.want, int(b.get("frame", pic)))])
		await get_tree().process_frame
		f += 1
		if fired == shots and gone.size() >= break_log.size() and f > shots * every + 30:
			break
	var waiting := 0
	for b in break_log:
		if not b.has("gone"):
			waiting += 1
	gone.sort()
	var mean := 0.0
	for g in gone:
		mean += g
	mean /= maxf(1.0, gone.size())
	var over := func(ms: float) -> int:
		var n := 0
		for g in gone:
			if g > ms:
				n += 1
		return n
	print("[breaklag] burst: %d shots, %d broke, %d never drawn; trigger to hole drawn: mean %.0f ms, median %.0f, worst %.0f; over 100 ms %d, over 250 ms %d, over 1 s %d" % [
			fired, break_log.size(), waiting, mean, gone[floori(gone.size() * 0.5)] if not gone.is_empty() else 0.0,
			gone[-1] if not gone.is_empty() else 0.0, over.call(100.0), over.call(250.0), over.call(1000.0)])
	print("[breaklag] burst, each: %s" % ", ".join(gone.map(func(g: float) -> String: return "%.0f" % g)))
	print("[breaklag] burst: holes drawn in the shot's frame %d, the next %d, two frames on %d, later %d" % frames_late)
	print("[breaklag] burst, late: %s" % "; ".join(late_shots))
	var lst: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	print("[breaklag] burst: light warmed ahead %s: %d tiles, %d chunks made; edits' light updates %d, fallbacks %d; chunks made in the burst %d, refused %d" % [
			"on" if warm_light_on else "off", warm_tiles, warm_made, int(lst.get("light_updates", 0)),
			int(lst.get("light_fallbacks", 0)), int(lst.get("light_made", 0)), int(lst.get("light_refused", 0))])
	print("[breaklag] burst: regions relit as unkept %d, by the light log %d, by behind walks %d; rebaked for global %d, cells %d, behind %d, pieces %d, edges %d" % [
			int(lst.get("region_light_unkept", 0)), int(lst.get("region_light_log", 0)), int(lst.get("region_light_walk", 0)),
			int(lst.get("region_why_global", 0)), int(lst.get("region_why_cells", 0)), int(lst.get("region_why_behind", 0)),
			int(lst.get("region_why_pieces", 0)), int(lst.get("region_why_edges", 0))])
	# Every shot finds its brick on the main thread in the shot's frame
	# (Docs/HandoffEditCells.md step 3), or on a worker with --find-on-worker.
	print("[breaklag] burst: %d found on the main thread (worst %.2f ms), %d on a worker (%s)" % [main_finds,
			main_find_worst_ms, 0 if find_on_main else break_log.size(),
			bricks.readout() if bricks != null and _overlay_on else "overlay off"])
	# Where each shot's time went: queued for a worker, finding, waiting to
	# be landed, then the tile.
	var parts: Array[String] = []
	for b in break_log:
		if b.has("find_start") and b.has("gone"):
			parts.append("%.0f/%.0f/%.0f/%.0f" % [(int(b.find_start) - int(b.shot)) / 1000.0,
					(int(b.find_end) - int(b.find_start)) / 1000.0, (int(b.found) - int(b.find_end)) / 1000.0,
					(int(b.gone) - int(b.found)) / 1000.0])
	print("[breaklag] burst, queued/find/land/tile ms: %s" % ", ".join(parts))
	_print_bake_split("burst")


## A late shot's tiles: every bake of them from its frame on, as
## gen:start/done/swap frames after the shot (--gate=breaklag --burst, 5d).
func _gen_chain(want: Dictionary, f0: int) -> String:
	var out := ""
	for c in want:
		var ev: Array[String] = []
		for e in _streamer.gen_log:
			if e[0] == c and int(e[3]) >= f0 and int(e[3]) <= f0 + 5:
				ev.append("%d%s+%d" % [int(e[1]), String(e[2]).substr(0, 2), int(e[3]) - f0])
		out += " [%s want %d: %s]" % [str(c), int(want[c]), " ".join(ev)]
	return out


## Where each swapped tile's time went (Docs/HandoffEditCells.md 5d): marked
## to a slot, queued for a worker thread, the bake itself, done to landed,
## landed to swapped. Queue large: the bakes wait on threads; run large: the
## bake is the cost.
func _print_bake_split(tag: String) -> void:
	var sum := [0.0, 0.0, 0.0, 0.0, 0.0]
	var worst := [0.0, 0.0, 0.0, 0.0, 0.0]
	var n := 0
	for r in _streamer.latency_log:
		if not r.has("bake") or not r.has("land") or int(r.get("run0", 0)) == 0:
			continue
		var v := [(int(r.bake) - int(r.dirty)) / 1000.0, (int(r.run0) - int(r.bake)) / 1000.0,
				(int(r.run1) - int(r.run0)) / 1000.0, (int(r.land) - int(r.run1)) / 1000.0,
				(int(r.swap) - int(r.land)) / 1000.0]
		for i in 5:
			sum[i] += v[i]
			worst[i] = maxf(worst[i], v[i])
		n += 1
	if n == 0:
		print("[breaklag] %s split: no stamped bakes" % tag)
		return
	print("[breaklag] %s split of %d swaps, mean (worst) ms: to slot %.1f (%.0f), queued %.1f (%.0f), bake %.1f (%.0f), to land %.1f (%.0f), to swap %.1f (%.0f)" % [
			tag, n, sum[0] / n, worst[0], sum[1] / n, worst[1], sum[2] / n, worst[2], sum[3] / n, worst[3],
			sum[4] / n, worst[4]])
	# The bake's own stages (build_tile's stage_ms), mean over those swaps.
	var st := {}
	var sn := 0
	for r in _streamer.latency_log:
		var sm: Dictionary = r.get("stage_ms", {})
		if sm.is_empty():
			continue
		sn += 1
		for k in sm:
			st[k] = float(st.get(k, 0.0)) + float(sm[k])
	var parts: Array[String] = []
	for k in st:
		if float(st[k]) / sn >= 0.05:
			parts.append("%s %.1f" % [k, float(st[k]) / sn])
	print("[breaklag] %s bake stages, mean of %d ms: %s" % [tag, sn, ", ".join(parts)])
	# The slow ones: which tile, regions baked/relit, light, the queue.
	var slow: Array[String] = []
	for r in _streamer.latency_log:
		if int(r.get("run0", 0)) == 0 or (int(r.run1) - int(r.run0)) < 14000:
			continue
		var sm: Dictionary = r.get("stage_ms", {})
		slow.append("%s %.0f ms (rgn %s, light %.1f, behind %.1f, regions %.1f, sample+pack %.1f)" % [str(r.c),
				(int(r.run1) - int(r.run0)) / 1000.0, str(r.get("rgn", "")), float(sm.get("light", 0.0)),
				float(sm.get("behind", 0.0)), float(sm.get("regions", 0.0)),
				float(sm.get("sample", 0.0)) + float(sm.get("pack", 0.0))])
	print("[breaklag] %s slow bakes (14 ms+): %s" % [tag, "; ".join(slow) if not slow.is_empty() else "none"])


## -- --gate=gpu: WHERE THE GPU'S TIME GOES in the mine world (a report, not
## checks; the planet's --gate=cost method, Docs/PlanetCost.md). Flat out --
## vsync and the fps cap off, in memory only (never saved) -- because a
## vsynced iGPU clocks down to fill the frame and reads the same whatever it is
## given. From two views (on foot looking along the ground; over the land to
## the horizon), each suspect is switched off in turn and the GPU's own time
## read with it gone, against a baseline taken just before it (the heat's
## drift is out of each row). Only trustworthy with the editor closed and no
## other runs (CLAUDE.md).
const GPU_FRAMES := 150
var _gpu_saved := {}


func _gpu_measure() -> Dictionary:
	await _frames(20)
	var clock := FrameClock.new()
	add_child(clock)
	await _frames(GPU_FRAMES)
	var n := maxf(float(clock.frames), 1.0)
	var out := {"frame": clock.all_ms / n}
	for k in ["process", "draw", "gpu", "draws_k", "tris_M", "sh_draws_k", "sh_tris_M"]:
		out[k] = float(clock.all.get(k, 0.0)) / n
	clock.queue_free()
	return out


func _gpu_line(label: String, m: Dictionary, base: Dictionary) -> String:
	if bricks != null and "--gpu-overlay" in OS.get_cmdline_user_args():
		label += " [%d bricks]" % bricks.count
	var d := ""
	if not base.is_empty():
		d = "  dGPU %+6.2f  dframe %+6.2f" % [float(m.gpu) - float(base.gpu), float(m.frame) - float(base.frame)]
	return "[gpu] %-32s frame %6.2f  gpu %6.2f  draw(cpu) %5.2f  process %5.2f | %5.2fk draws %5.2fM tris, shadow %5.2fk draws %5.2fM tris%s" % [
			label, float(m.frame), float(m.gpu), float(m.draw), float(m.process), float(m.draws_k),
			float(m.tris_M), float(m.sh_draws_k), float(m.sh_tris_M), d]


func _gpu_hide(nodes: Array) -> void:
	for n in nodes:
		if n != null and is_instance_valid(n):
			if not _gpu_saved.has(n):
				_gpu_saved[n] = (n as Node3D).visible
			(n as Node3D).visible = false


func _gpu_shadows_off(roots: Array) -> void:
	for r in roots:
		if r == null or not is_instance_valid(r):
			continue
		var list: Array = (r as Node).find_children("*", "GeometryInstance3D", true, false)
		if r is GeometryInstance3D:
			list.append(r)
		for g in list:
			if not _gpu_saved_sh.has(g):
				_gpu_saved_sh[g] = (g as GeometryInstance3D).cast_shadow
			(g as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The sea's tiers drawn with the plain water shader (no depth pass, no
## blend) for --gate=gpu, and back.
var _gpu_sea_mats := {}


func _gpu_sea_opaque(on: bool) -> void:
	var sea = water.sea
	for tier in [sea.near, sea.mid, sea.sheet]:
		if tier == null:
			continue
		var m: ShaderMaterial = tier._mat
		if on:
			_gpu_sea_mats[tier] = [m.shader, m.next_pass]
			m.shader = load("res://shaders/water.gdshader")
			m.next_pass = null
		elif _gpu_sea_mats.has(tier):
			m.shader = _gpu_sea_mats[tier][0]
			m.next_pass = _gpu_sea_mats[tier][1]
	if not on:
		_gpu_sea_mats.clear()


## The sea pieces' four neighbours at every vertex, the way before
## 2026-12-04 (water.gdshader `neighbours_all`): the A/B in one run.
func _gpu_sea_neighbours(on: bool) -> void:
	for tier in [water.sea.near, water.sea.mid]:
		if tier != null and tier._mat != null:
			tier._mat.set_shader_parameter(&"neighbours_all", on)
			var d := tier._mat.next_pass as ShaderMaterial
			if d != null:
				d.set_shader_parameter(&"neighbours_all", on)


func _gpu_sea_cull(on: bool) -> void:
	for tier in [water.sea.near, water.sea.mid, water.sea.sheet]:
		if tier != null:
			WaterShaders.set_cull_back(tier._mat, "res://shaders/water.gdshader", water.sea.see_through, on)


func _gpu_back() -> void:
	for n in _gpu_saved:
		if is_instance_valid(n):
			(n as Node3D).visible = _gpu_saved[n]
	_gpu_saved.clear()
	for g in _gpu_saved_sh:
		if is_instance_valid(g):
			(g as GeometryInstance3D).cast_shadow = _gpu_saved_sh[g]
	_gpu_saved_sh.clear()


var _gpu_saved_sh := {}


## -- --gate=gpu --gpu-ladder: STRIPPED STEP BY STEP (the user, 2026-11-27:
## "disable a lot of things ... to see what really is the cost"). Each step
## is switched off ON TOP of the ones before, measured, and kept off: the
## last row is the sky alone. Each row: the frame left, and what that step
## took (against the row before). Then all back, and the render scale rows
## (FSR upscaling) with everything on.
## -- --gpu-sight-ab: the cave view with cave sight on, off and on again
## (Docs/TerrainVisibility.md 7), in one run so the chip's heat is the same.
func _gpu_sight_ab() -> void:
	var on1 := await _gpu_measure()
	print(_gpu_line("cave sight on", on1, {}))
	print("[gpu]   " + sight_in_view())
	_sight_on = false
	await _frames(60)
	var off := await _gpu_measure()
	print(_gpu_line("cave sight off", off, on1))
	print("[gpu] off: " + sight_report())
	print("[gpu]   " + sight_in_view())
	_sight_on = true
	await _frames(90)
	var on2 := await _gpu_measure()
	print(_gpu_line("cave sight on again", on2, off))
	print("[gpu] on again: " + sight_report())
	print("[gpu]   " + sight_in_view())
	await _shot(UserPaths.DEV + "mine_gpu_cave_sight.png")


func _gpu_ladder(view_name: String) -> void:
	print("[gpu] --- ladder: %s ---" % view_name)
	var vp := get_viewport()
	var env := _rig.env
	var sun := _rig.sun
	var env0 := {}
	for k in ["glow_enabled", "ssao_enabled", "ssil_enabled", "ssr_enabled", "sdfgi_enabled",
			"fog_enabled", "volumetric_fog_enabled"]:
		env0[k] = env.get(k)
	var aa0 := [vp.msaa_3d, vp.screen_space_aa, vp.use_taa]
	var steps: Array = [
		["post off (glow SSAO SSIL SSR SDFGI fog)", func():
			for k in env0:
				env.set(k, false)],
		["anti-aliasing off (MSAA FXAA TAA)", func():
			vp.msaa_3d = Viewport.MSAA_DISABLED
			vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
			vp.use_taa = false],
		["day/night not written (held)", func(): sky_hold = true],
		["sun shadows off", func(): sun.shadow_enabled = false],
		["other lights off (lamps, lava, torch)", func():
			var ls: Array = []
			for l in get_tree().root.find_children("*", "Light3D", true, false):
				if l != sun:
					ls.append(l)
			_gpu_hide(ls)],
		["water hidden", func(): _gpu_hide([water])],
		["trees hidden", func(): _gpu_hide([_trees])],
		["far tier (LOD 1+) hidden", func(): _gpu_hide([_far])],
		["deep tier hidden", func(): _gpu_hide([_deep])],
		["behind faces hidden", func(): _gpu_hide(_gpu_behind())],
		["brick overlay off", func():
			if bricks != null:
				bricks.set_enabled(false)],
		["studs/tufts/pebbles hidden", func(): _gpu_hide(_gpu_instances())],
		["near tiles hidden (sky only)", func(): _gpu_hide([_streamer])],
	]
	var prev := await _gpu_measure()
	print(_gpu_line("everything on", prev, {}))
	var first: Dictionary = prev
	for st in steps:
		(st[1] as Callable).call()
		var m := await _gpu_measure()
		print(_gpu_line("- " + str(st[0]), m, prev))
		prev = m
	print("[gpu] ladder: everything on %.2f ms GPU, sky only %.2f (frame %.2f -> %.2f)" % [
			float(first.gpu), float(prev.gpu), float(first.frame), float(prev.frame)])
	# All back.
	for k in env0:
		env.set(k, env0[k])
	vp.msaa_3d = aa0[0]
	vp.screen_space_aa = aa0[1]
	vp.use_taa = aa0[2]
	sky_hold = false
	sun.shadow_enabled = true
	if bricks != null:
		bricks.set_enabled(true)
	_gpu_back()
	await _frames(30)
	var scale0 := vp.scaling_3d_scale
	var mode0 := vp.scaling_3d_mode
	var base := await _gpu_measure()
	print(_gpu_line("all back (scale %.2f)" % scale0, base, {}))
	for sc in [0.85, 0.75, 0.67, 0.5]:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		vp.scaling_3d_scale = sc
		var m := await _gpu_measure()
		print(_gpu_line("render scale %.2f (FSR 1)" % sc, m, base))
	vp.scaling_3d_mode = mode0
	vp.scaling_3d_scale = scale0
	await _frames(10)
	# The shadow filter (Shadow Quality) and the sky's own shader, all else on.
	var ms_node := get_node_or_null(^"/root/MenuSettings")
	if ms_node != null:
		var q0: int = int(ms_node.get_value(&"shadow_quality"))
		base = await _gpu_measure()
		print(_gpu_line("all on, shadow quality %d" % q0, base, {}))
		for q in [1, 3]:
			if q == q0:
				continue
			ms_node.set_value(&"shadow_quality", q, false)     # in memory: never saved
			await _frames(10)
			var m := await _gpu_measure()
			print(_gpu_line("shadow quality %d" % q, m, base))
		ms_node.set_value(&"shadow_quality", q0, false)
		await _frames(10)
	var bg0 := env.background_mode
	base = await _gpu_measure()
	env.background_mode = Environment.BG_COLOR
	var msky := await _gpu_measure()
	env.background_mode = bg0
	print(_gpu_line("sky shader -> plain colour", msky, base))


## Every instance node (studs, tufts, pebbles, bricks) of the near tiles.
func _gpu_instances() -> Array:
	return _streamer.find_children("*", "MultiMeshInstance3D", true, false)


## The ground's detail layer (Docs/TerrainRegions.md 14.2): every tile's and
## cave section's slope, corner, tile, spike ... layers.
func _gpu_details() -> Array:
	var out: Array = []
	for root in [_streamer, _deep]:
		if root == null:
			continue
		for n in (root as Node).find_children("*", "MultiMeshInstance3D", true, false):
			if TerrainTile.DETAIL_KINDS.has(n.name):
				out.append(n)
	return out


## The trees' instance nodes, near (real brick trees) or far (cards), from
## every ImpostorLod under the trees.
func _gpu_tree_tier(tier: String) -> Array:
	var out: Array = []
	for n in _trees.find_children("*", "Node3D", true, false):
		if n is ImpostorLod:
			for c in (n as ImpostorLod)._chunks.values():
				if c[tier] != null:
					out.append(c[tier])
	return out


var _gpu_far_mats := {}

func _gpu_far_plain(on: bool) -> void:
	if on:
		var plain_mat := StandardMaterial3D.new()
		plain_mat.vertex_color_use_as_albedo = true
		plain_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
		plain_mat.roughness = 1.0
		for mi: MeshInstance3D in _far.find_children("*", "MeshInstance3D", true, false):
			_gpu_far_mats[mi] = mi.material_override
			mi.material_override = plain_mat
	else:
		for mi in _gpu_far_mats:
			if is_instance_valid(mi):
				(mi as MeshInstance3D).material_override = _gpu_far_mats[mi]
		_gpu_far_mats.clear()


## The near tiles' ground meshes (their "Surface" nodes).
func _gpu_surfaces() -> Array:
	return _streamer.find_children("Surface", "MeshInstance3D", true, false) \
			+ _streamer.find_children("SurfaceUnder", "MeshInstance3D", true, false)


var _gpu_surf_mats := {}

func _gpu_surface_plain(on: bool) -> void:
	if on:
		var plain_mat := StandardMaterial3D.new()
		plain_mat.vertex_color_use_as_albedo = true
		plain_mat.roughness = 1.0
		for mi: MeshInstance3D in _gpu_surfaces():
			_gpu_surf_mats[mi] = mi.material_override
			mi.material_override = plain_mat
	else:
		for mi in _gpu_surf_mats:
			if is_instance_valid(mi):
				(mi as MeshInstance3D).material_override = _gpu_surf_mats[mi]
		_gpu_surf_mats.clear()


## A terrain shader switch on every near surface's material (and back).
func _gpu_surface_param(key: String, value: bool) -> void:
	var seen := {}
	for mi: MeshInstance3D in _gpu_surfaces():
		var m := mi.material_override as ShaderMaterial
		if m != null and not seen.has(m):
			seen[m] = true
			m.set_shader_parameter(key, value)


## The PBR texture arrays (shader globals) as 1x1 arrays: what their reads
## cost; back from their project files.
func _gpu_pbr_tiny(on: bool) -> void:
	var tiny: Texture2DArray = null
	if on:
		tiny = Texture2DArray.new()
		tiny.create_from_images([Image.create(1, 1, false, Image.FORMAT_RGBA8)])
	for prop in ProjectSettings.get_property_list():
		var pn: String = prop.name
		if not pn.begins_with("shader_globals/"):
			continue
		var g: Dictionary = ProjectSettings.get_setting(pn)
		if str(g.get("type", "")) != "sampler2DArray":
			continue
		var v: Texture = tiny if on else load(str(g.get("value", "")))
		RenderingServer.global_shader_parameter_set(StringName(pn.get_slice("/", 1)), v)


## The faces behind the overlay's bricks (Docs/BrickOverlay.md 6b), tiles'
## and sections'.
func _gpu_behind() -> Array:
	return _streamer.find_children("SurfaceBehind", "MeshInstance3D", true, false) 			+ _deep.find_children("SurfaceBehind", "MeshInstance3D", true, false)


func _gpu_toggles() -> Array:
	var vp := get_viewport()
	var sun := _rig.sun
	var sky: Sky = _rig.env.sky
	var t: Array = []
	var dist0 := sun.directional_shadow_max_distance
	var mode0 := sun.directional_shadow_mode
	t.append(["sun shadows off", func(): sun.shadow_enabled = false, func(): sun.shadow_enabled = true])
	t.append(["sun shadow %.0f -> 60 m" % dist0, func(): sun.directional_shadow_max_distance = 60.0,
			func(): sun.directional_shadow_max_distance = dist0])
	t.append(["sun shadow splits -> 2", func(): sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
			func(): sun.directional_shadow_mode = mode0])
	# Shadow Quality's two halves apart: the soft filter (taps per lit pixel)
	# and the atlas (its size and depth bits). Put back by the menu's own
	# apply at the player's level (never saved).
	var ms_node := get_node_or_null(^"/root/MenuSettings")
	if ms_node != null:
		var q0 := int(ms_node.get_value(&"shadow_quality"))
		var back := func(): ms_node._apply_shadows(q0)
		t.append(["shadow filter -> hard", func():
				RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD), back])
		t.append(["shadow filter -> very low", func():
				RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW), back])
		t.append(["shadow atlas -> 2048", func():
				RenderingServer.directional_shadow_atlas_set_size(2048, true), back])
	var split0 := sun.directional_shadow_split_1
	t.append(["shadow first split %.2f -> 0.05" % split0, func(): sun.directional_shadow_split_1 = 0.05,
			func(): sun.directional_shadow_split_1 = split0])
	t.append(["sun shadow %.0f -> 80 m" % dist0, func(): sun.directional_shadow_max_distance = 80.0,
			func(): sun.directional_shadow_max_distance = dist0])
	t.append(["sun shadow 1 split (PSSM off)", func(): sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL,
			func(): sun.directional_shadow_mode = mode0])
	var split1_0 := sun.directional_shadow_split_1
	var lod0_m := _detail_reach_m()
	t.append(["shadow LOD 0 only: 1 split to %.0f m" % lod0_m, func():
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			sun.directional_shadow_max_distance = lod0_m, func():
			sun.directional_shadow_mode = mode0
			sun.directional_shadow_max_distance = dist0])
	t.append(["shadow LOD 0 only: 2 splits to %.0f m" % lod0_m, func():
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			sun.directional_shadow_split_1 = 0.25
			sun.directional_shadow_max_distance = lod0_m, func():
			sun.directional_shadow_mode = mode0
			sun.directional_shadow_split_1 = split1_0
			sun.directional_shadow_max_distance = dist0])
	t.append(["player and held items cast no shadow", func(): _gpu_shadows_off([walker, pawn, cam]), _gpu_back])
	t.append(["trees cast no shadow", func(): _gpu_shadows_off([_trees]), _gpu_back])
	t.append(["tree cards cast no shadow", func(): _gpu_shadows_off(_gpu_tree_tier("far")), _gpu_back])
	t.append(["tree box shadows off", func(): _gpu_hide(_trees.find_children("ShadowProxy", "", true, false)), _gpu_back])
	t.append(["near trees cast no shadow", func(): _gpu_shadows_off(_gpu_tree_tier("near")), _gpu_back])
	t.append(["day/night not written (held)", func(): sky_hold = true, func(): sky_hold = false])
	var rad0 := sky.radiance_size
	t.append(["sky radiance -> 32", func(): sky.radiance_size = Sky.RADIANCE_SIZE_32, func(): sky.radiance_size = rad0])
	var glow0 := _rig.env.glow_enabled
	t.append(["glow off", func(): _rig.env.glow_enabled = false, func(): _rig.env.glow_enabled = glow0])
	# The screen effects one by one (the ladder takes them off together).
	var env := _rig.env
	for k in ["ssao_enabled", "ssil_enabled", "ssr_enabled", "sdfgi_enabled", "fog_enabled",
			"volumetric_fog_enabled"]:
		if bool(env.get(k)):
			var key: String = k
			t.append([key.trim_suffix("_enabled") + " off", func(): env.set(key, false),
					func(): env.set(key, true)])
	var msaa0 := vp.msaa_3d
	if msaa0 != Viewport.MSAA_DISABLED:
		t.append(["MSAA off", func(): vp.msaa_3d = Viewport.MSAA_DISABLED, func(): vp.msaa_3d = msaa0])
	var saa0 := vp.screen_space_aa
	if saa0 != Viewport.SCREEN_SPACE_AA_DISABLED:
		t.append(["FXAA off", func(): vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED,
				func(): vp.screen_space_aa = saa0])
	if vp.use_taa:
		t.append(["TAA off", func(): vp.use_taa = false, func(): vp.use_taa = true])
	t.append(["trees hidden", func(): _gpu_hide([_trees]), _gpu_back])
	t.append(["tree cards hidden", func(): _gpu_hide(_gpu_tree_tier("far")), _gpu_back])
	t.append(["near trees hidden", func(): _gpu_hide(_gpu_tree_tier("near")), _gpu_back])
	t.append(["near tiles hidden", func(): _gpu_hide([_streamer]), _gpu_back])
	# The near ground's own mesh ("Surface") taken apart (2026-12-03): the mesh
	# alone, its shadow, its shader against a plain one, the shader's
	# features one by one (on the near surfaces' materials, which the far
	# tier may share), and the PBR arrays' texture reads.
	t.append(["near surface hidden", func(): _gpu_hide(_gpu_surfaces()), _gpu_back])
	t.append(["near surface casts no shadow", func(): _gpu_shadows_off(_gpu_surfaces()), _gpu_back])
	t.append(["near surface plain material", func(): _gpu_surface_plain(true), func(): _gpu_surface_plain(false)])
	for k in ["seams_enabled", "chamfer_enabled", "studs_enabled", "stud_shadows_enabled", "print_lines_enabled"]:
		var key: String = k
		t.append(["terrain shader " + key.trim_suffix("_enabled") + " off", func(): _gpu_surface_param(key, false),
				func(): _gpu_surface_param(key, true)])
	t.append(["PBR arrays 1x1", func(): _gpu_pbr_tiny(true), func(): _gpu_pbr_tiny(false)])
	t.append(["studs/tufts/pebbles hidden", func(): _gpu_hide(_gpu_instances()), _gpu_back])
	t.append(["detail layer hidden", func(): _gpu_hide(_gpu_details()), _gpu_back])
	if bricks != null and _overlay_on:
		# The brick overlay (Docs/BrickOverlay.md 5): its boxes and the sunken
		# flat ground, against the flat ground alone.
		t.append(["brick overlay off", func(): bricks.set_enabled(false), func(): bricks.set_enabled(true)])
		var r0 := bricks.range_m
		var m0 := bricks.max_bricks
		var c0 := bricks.cone_margin_deg
		# Against the overlay before 2026-12-07 (12 m, up to 6000 bricks).
		t.append(["overlay as before: %.0f m, %d -> 12 m, 6000" % [r0, m0], func():
			bricks.range_m = 12.0
			bricks.max_bricks = 6000
			bricks.refresh(), func():
			bricks.range_m = r0
			bricks.max_bricks = m0
			bricks.refresh()])
		t.append(["overlay facing cull off", func():
			BrickTerrain.set_overlay_facing(false)
			bricks.refresh(), func():
			BrickTerrain.set_overlay_facing(true)
			bricks.refresh()])
		t.append(["overlay cone margin %.0f -> 4 deg" % c0, func():
			bricks.cone_margin_deg = 4.0
			bricks.refresh(), func():
			bricks.cone_margin_deg = c0
			bricks.refresh()])
		t.append(["behind faces hidden", func(): _gpu_hide(_gpu_behind()), _gpu_back])
	t.append(["far tier hidden", func(): _gpu_hide([_far]), _gpu_back])
	# The far tier's shading against its draws (MineWorld.md 21, item 6): the
	# same blocks with a plain vertex-lit material.
	t.append(["far tier plain material", func(): _gpu_far_plain(true), func(): _gpu_far_plain(false)])
	t.append(["deep tier hidden", func(): _gpu_hide([_deep]), _gpu_back])
	t.append(["water (all) hidden", func(): _gpu_hide([water]), _gpu_back])
	if water.sea != null:
		t.append(["sea hidden", func(): _gpu_hide([water.sea]), _gpu_back])
		# The sea's parts (Docs/MineWater.md, the cost split 2026-11-26): its
		# 1x1 tier, its 2x2 tier, the sheet (their meshes: the sea shows the tiers
		# itself each frame), and drawn opaque (no depth pass).
		t.append(["sea 1x1 tier hidden", func(): _gpu_hide(water.sea.near.get_children()), _gpu_back])
		if water.sea.mid != null:
			t.append(["sea 2x2 tier hidden", func(): _gpu_hide(water.sea.mid.get_children()), _gpu_back])
		t.append(["sea sheet hidden", func(): _gpu_hide(water.sea.sheet.get_children()), _gpu_back])
		t.append(["sea opaque (no see-through)", func(): _gpu_sea_opaque(true), func(): _gpu_sea_opaque(false)])
		t.append(["sea both sides (cull off)" if water.sea._culled else "sea back faces culled", func(): _gpu_sea_cull(not water.sea._culled), func(): _gpu_sea_cull(water.sea._culled)])
		t.append(["sea pieces, all four neighbours a vertex (the old way)", func(): _gpu_sea_neighbours(true), func(): _gpu_sea_neighbours(false)])
	t.append(["lava lights hidden", func(): _gpu_hide(water._lights.values()), _gpu_back])
	var lod0 := vp.mesh_lod_threshold
	t.append(["mesh LOD threshold -> 4 px", func(): vp.mesh_lod_threshold = 4.0, func(): vp.mesh_lod_threshold = lod0])
	t.append(["shadow 2 splits, first 12 m", func():
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			sun.directional_shadow_split_1 = 0.1,
			func(): sun.directional_shadow_mode = mode0])
	var scale0 := vp.scaling_3d_scale
	t.append(["render scale -> 0.5", func(): vp.scaling_3d_scale = 0.5, func(): vp.scaling_3d_scale = scale0])
	return t


func _gpu_view(view_name: String) -> void:
	print("[gpu] --- view: %s ---" % view_name)
	var first := true
	# -- --gpu-rows=a,b: only the rows whose label holds one of these.
	var only := PackedStringArray()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--gpu-rows="):
			only = arg.get_slice("=", 1).split(",")
	for row in _gpu_toggles():
		if not only.is_empty():
			var keep := false
			for w in only:
				if str(row[0]).contains(w):
					keep = true
			if not keep:
				continue
		var base := await _gpu_measure()
		if first:
			first = false
			print(_gpu_line("baseline", base, {}))
		(row[1] as Callable).call()
		var m := await _gpu_measure()
		(row[2] as Callable).call()
		print(_gpu_line(row[0], m, base))


## -- --gate=gpu --gpu-adds: WHAT EACH BETTER-LOOKING OPTION COSTS (Docs/RenderPlan.md
## 2). The other rows switch what is drawn OFF; these switch what is not drawn
## ON -- full render scale, anti-aliasing, better and further sun shadows,
## screen-space and SDF global illumination, contact shadows, volumetric fog --
## each alone against a baseline taken just before it, with a picture of each
## (user://dev/mine_adds_<view>_<row>.png). Contact shadows need the project
## setting on from the start: override.cfg, [rendering]
## lights_and_shadows/contact_shadow/enabled=true; without it there is no row.
func _gpu_add_rows() -> Array:
	var vp := get_viewport()
	var sun := _rig.sun
	var env := _rig.env
	var ms := get_node_or_null(^"/root/MenuSettings")
	var t: Array = []
	var scale0 := vp.scaling_3d_scale
	t.append(["render scale 1", func(): vp.scaling_3d_scale = 1.0, func(): vp.scaling_3d_scale = scale0])
	var msaa0 := vp.msaa_3d
	t.append(["msaa 2x", func(): vp.msaa_3d = Viewport.MSAA_2X, func(): vp.msaa_3d = msaa0])
	t.append(["msaa 4x", func(): vp.msaa_3d = Viewport.MSAA_4X, func(): vp.msaa_3d = msaa0])
	t.append(["taa", func(): vp.use_taa = true, func(): vp.use_taa = false])
	if ms != null:
		var q0 := int(ms.get_value(&"shadow_quality"))
		for q in [2, 3]:
			var level: int = q
			t.append(["shadow quality %d" % level, func(): ms._apply_shadows(level), func(): ms._apply_shadows(q0)])
	var dist0 := sun.directional_shadow_max_distance
	var mode0 := sun.directional_shadow_mode
	t.append(["sun shadows to 250 m", func():
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			sun.directional_shadow_max_distance = 250.0, func():
			sun.directional_shadow_mode = mode0
			sun.directional_shadow_max_distance = dist0])
	if bool(ProjectSettings.get_setting("rendering/lights_and_shadows/contact_shadow/enabled", false)):
		sun.shadow_contact_shadows_allow = false
		t.append(["contact shadows", func(): sun.shadow_contact_shadows_allow = true,
				func(): sun.shadow_contact_shadows_allow = false])
	var gi0 := LightRig.gi_level
	t.append(["ssao and ssil", func(): LightRig.set_gi(LightRig.GI_SCREEN), func(): LightRig.set_gi(gi0)])
	t.append(["sdfgi", func(): LightRig.set_gi(LightRig.GI_SDFGI), func(): LightRig.set_gi(gi0)])
	t.append(["volumetric fog", func():
			env.volumetric_fog_enabled = true
			env.volumetric_fog_density = 0.01, func(): env.volumetric_fog_enabled = false])
	return t


func _gpu_adds(view_name: String, tag: String) -> void:
	# -- --gpu-settle=S: seconds waited first, for the ground and trees of a
	# longer view to stream in (the views' own waits are frames: half a second
	# on a fast PC, and the draws climb through the rows). -- --gpu-base: the
	# baseline alone.
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--gpu-settle="):
			await get_tree().create_timer(float(arg.get_slice("=", 1))).timeout
	print("[gpu] %d trees, %d near tiles built, video memory %.0f MB (textures %.0f, buffers %.0f)" % [
			_trees.count, _streamer.built_count(),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED) / 1048576.0,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED) / 1048576.0])
	if "--gpu-base" in OS.get_cmdline_user_args():
		print(_gpu_line("baseline", await _gpu_measure(), {}))
		await _shot(UserPaths.DEV + "mine_adds_%s_baseline.png" % tag)
		return
	print("[gpu] --- view: %s (options switched on, one at a time) ---" % view_name)
	var first := true
	var only := PackedStringArray()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--gpu-rows="):
			only = arg.get_slice("=", 1).split(",")
	for row in _gpu_add_rows():
		if not only.is_empty() and not Array(only).any(func(w: String) -> bool: return str(row[0]).contains(w)):
			continue
		var base := await _gpu_measure()
		if first:
			first = false
			print(_gpu_line("baseline", base, {}))
			await _shot(UserPaths.DEV + "mine_adds_%s_baseline.png" % tag)
		(row[1] as Callable).call()
		await _frames(90)   # what builds up over frames (SDFGI, TAA, the fog) is settled
		var m := await _gpu_measure()
		await _shot(UserPaths.DEV + "mine_adds_%s_%s.png" % [tag, str(row[0]).replace(" ", "_")])
		(row[2] as Callable).call()
		await _frames(20)
		print(_gpu_line("+ " + str(row[0]), m, base))


## A pass on the player's own video settings (render scale, anti-aliasing,
## shadows, near detail ...) read from their settings.cfg, in memory only --
## never saved. Not the window or the frame cap. Returns "key=value" of each.
## (--gate=gpu -- --gpu-user-settings, --gate=mem -- --mem-user-settings.)
func use_user_video_settings() -> PackedStringArray:
	var used := PackedStringArray()
	var menu_settings := get_node_or_null(^"/root/MenuSettings")
	var cfg := ConfigFile.new()
	if menu_settings == null or cfg.load(UserPaths.SETTINGS) != OK or not cfg.has_section("video"):
		return used
	for key in cfg.get_section_keys("video"):
		if key in ["display_mode", "resolution", "monitor", "vsync", "max_fps"]:
			continue
		menu_settings.set_value(StringName(key), cfg.get_value("video", key), false)
		used.append("%s=%s" % [key, str(cfg.get_value("video", key))])
	return used


func _run_gpu_gate() -> void:
	await _frames(60)
	# Distant Ground Detail for this pass: -- --far-detail=0..2 (a test window
	# runs on the settings' defaults, put in after the scene is up): the far
	# tier is laid out again at it and swapped in before anything is measured.
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--far-detail="):
			TerrainCoarse.detail = clampi(int(arg.split("=")[1]), 0, 2)
	for w in 600:
		if _far.built_detail == TerrainCoarse.detail and _far_next == null:
			break
		await get_tree().process_frame
	_time = 0.42
	var menu_settings := get_node_or_null(^"/root/MenuSettings")
	if menu_settings != null:
		# -- --gpu-user-settings: the player's own video settings (render
		# scale, anti-aliasing, shadows, near detail ...) read from their
		# settings.cfg, in memory only -- never saved. Not the window or the
		# frame cap: the pass runs flat out at --gpu-size.
		if "--gpu-user-settings" in OS.get_cmdline_user_args():
			print("[gpu] the player's video settings: %s" % ", ".join(use_user_video_settings()))
		menu_settings.set_value(&"vsync", 0, false)      # in memory: never saved
		menu_settings.set_value(&"max_fps", 0, false)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--gpu-size="):
			var wh := arg.get_slice("=", 1).split("x")
			if wh.size() == 2:
				get_window().size = Vector2i(int(wh[0]), int(wh[1]))
				await _frames(30)
	var vp := get_viewport()
	var size := vp.get_visible_rect().size
	print("[gpu] trees: real bricks to %.0f m, cards past it" % _trees.near_m)
	print("[gpu] far tier: %d meshes (%d hidden), %d blocks, %d rings, %d tris, blocks a node up to %d tiles, detail %d (built at %d)" % [_far.mesh_count(), _far.hidden_count(), _far.block_count(), _far.ring_count(), _far.triangle_count(), _far._split_to, TerrainCoarse.detail, _far.built_detail])
	if "--header-only" in OS.get_cmdline_user_args():
		# The far tier's blocks by size and by distance from the eye (it sat
		# after the picture's return from 2026-11-25 and never printed).
		var hist := {}
		var eye_t := _tile_of(_eye())
		var far_d := {}
		for i in _far._far_nodes.size():
			if _far._far_nodes[i] == null:
				continue
			var r: Rect2i = _far._far_rects[i]
			hist[r.size.x] = int(hist.get(r.size.x, 0)) + 1
			@warning_ignore("integer_division")
			var d := maxi(absi(r.get_center().x - eye_t.x), absi(r.get_center().y - eye_t.y)) / 8 * 8
			far_d[d] = int(far_d.get(d, 0)) + 1
		print("[gpu] far node blocks by size (tiles): %s; by distance from the eye (tiles, 8s): %s; anchor %s eye tile %s" % [hist, far_d, _far.anchor, eye_t])
		# A look at the far ground from just over the trees, across where the
		# detail hands over to it (Distant Ground Detail's pictures).
		_hud_layer.visible = false
		var eye_g := _eye_render()
		var look := Camera3D.new()
		add_child(look)
		look.attributes = get_viewport().get_camera_3d().attributes
		look.far = _camera_far() if ground_off() else 3000.0
		look.global_position = eye_g + Vector3(0, 14, 0)
		look.look_at(eye_g + Vector3(60, -6, 25))
		look.current = true
		await _frames(30)
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(UserPaths.DEV + ("mine_far_detail_off.png" if ground_off()
				else "mine_far_detail_%d.png" % TerrainCoarse.detail))
		get_tree().quit()
		return
	print("[gpu] mine world, %dx%d at render scale %.2f, msaa %d, GI %d, sun shadow %.0f m mode %d, radiance %d, glow %s, near %d tiles" % [
			int(size.x), int(size.y), vp.scaling_3d_scale, vp.msaa_3d, LightRig.gi_level,
			_rig.sun.directional_shadow_max_distance, _rig.sun.directional_shadow_mode,
			_rig.env.sky.radiance_size, _rig.env.glow_enabled, _streamer.near_radius])
	set_on_foot(false)
	var e := _eye()
	# 1: on foot, looking along the ground.
	_fly_to(e + Vector3(0, 0.2, 0), Vector3(1, 0, 0.3).normalized())
	walker.pitch = -0.15
	await _frames(180)
	var tag := "near%d" % roundi(_trees.near_m)
	await _shot(UserPaths.DEV + "mine_gpu_ground_%s.png" % tag)
	if "--gpu-ladder" in OS.get_cmdline_user_args():
		await _gpu_ladder("on foot, along the ground")
	elif "--gpu-adds" in OS.get_cmdline_user_args():
		await _gpu_adds("on foot, along the ground", "ground")
	else:
		await _gpu_view("on foot, along the ground")
	# 2: over the land to the horizon.
	_fly_to(e + Vector3(0, 25.0, 0), Vector3(1, 0, 0.3).normalized())
	walker.pitch = -0.12
	await _frames(240)
	await _shot(UserPaths.DEV + "mine_gpu_up_%s.png" % tag)
	if "--gpu-ladder" in OS.get_cmdline_user_args():
		await _gpu_ladder("25 m up, to the horizon")
	elif "--gpu-adds" in OS.get_cmdline_user_args():
		await _gpu_adds("25 m up, to the horizon", "up")
	else:
		await _gpu_view("25 m up, to the horizon")
	# 3 (-- --gpu-cave): in a cave room, as the stop gate's cave walk starts
	# (the user's caves at ~30 fps, Docs/HandoffExportPerf.md 3.4).
	if "--gpu-cave" in OS.get_cmdline_user_args():
		var st := BrickWorld.get_stud_metres()
		var pl := BrickWorld.get_plate_metres()
		var c := _find_walk_cave(Vector2i(floori(e.x / st), floori(e.z / st)))
		if c.x == 1 << 30:
			print("[gpu] no cave room within 900 studs: cave view SKIPPED")
		else:
			var cpos := Vector3((c.x + 0.5) * st, (c.y + 1) * pl, (c.z + 0.5) * st)
			var cdir: Vector3 = _cave_open_dir(c.x, c.y, c.z)[0]
			_fly_to(cpos + Vector3(0, 1.7, 0), cdir)
			walker.pitch = -0.1
			await _frames(360)
			print("[gpu] cave room at (%d, %d, %d), %.0f m under the ground: %d deep built, %d water tiles, %d lava lights" % [
					c.x, c.y, c.z, _ground_m(c.x, c.z) - cpos.y, _deep.built, water.drawn, water.lava_lights()])
			await _shot(UserPaths.DEV + "mine_gpu_cave_%s.png" % tag)
			print("[gpu] " + sight_report())
			if "--gpu-sight-ab" in OS.get_cmdline_user_args():
				await _gpu_sight_ab()
			if "--gpu-ladder" in OS.get_cmdline_user_args():
				await _gpu_ladder("in a cave room")
			elif "--gpu-adds" in OS.get_cmdline_user_args():
				await _gpu_adds("in a cave room", "cave")
			else:
				await _gpu_view("in a cave room")
	print("[gpu] sky writes %d over the pass (LightRig.sky_writes)" % _rig.sky_writes)
	if menu_settings != null:
		menu_settings.set_value(&"vsync", menu_settings.default_of(&"vsync"), false)
		menu_settings.set_value(&"max_fps", menu_settings.default_of(&"max_fps"), false)
	print("[gpu] done")
	get_tree().quit()


## -- --gate=breakwater: WHERE A FRAME GOES while bricks are broken beside
## running water (the user: "poor performance while breaking bricks and water
## is flowing"). Pours sources on the ground in front of the player, lets them
## run, then rapid-fires into the ground beside and under the water (the holes
## take the water, the collapse surveys, debris flies). Three windows -- water
## alone, shooting into it, settling -- each: frame mean / worst / slow, the
## main thread by the clock (scripts, physics step, process, draw, GPU, draws),
## the mine world's own parts (near, far, deep, trees, water, ground), the
## water's worker tick, debris bodies, surveys; and the worst frames, part by
## part. Measures, decides nothing: run it on a quiet, cool machine (CLAUDE.md).
func _run_breakwater_gate() -> void:
	await _frames(60)
	_time = 0.42
	var clock := FrameClock.new()
	add_child(clock)
	set_on_foot(true)
	await _frames(30)
	var stud := BrickWorld.get_stud_metres()
	var e := _eye()
	# Sources: a row of four on the ground 3-6 m ahead, each its own course.
	var sources := 0
	for i in 4:
		var p := e + Vector3(1.0 + float(i) * 1.2, 0.0, -4.5)
		var c := Vector2i(floori(p.x / stud), floori(p.z / stud))
		var top := BrickTerrain.surface_plate(c.x, c.y)
		BrickFluid.place(Vector3i(c.x, floori((top + 1) / 3.0), c.y), 1, BrickFluid.SOURCE, 3)
		sources += 1
	water.manual = false
	# Let it spread a little before anything is timed.
	await _frames(90)
	var win := func() -> Dictionary:
		return {"n": 0, "sum": 0.0, "worst": 0.0, "slow": 0, "parts": {}, "world": {},
				"water_tick": 0.0, "worst_frames": []}
	var sample := func(w: Dictionary) -> void:
		var ms := clock.last_ms
		w.n += 1
		w.sum += ms
		w.worst = maxf(w.worst, ms)
		if ms > 25.0:
			w.slow += 1
		for k in clock.last:
			w.parts[k] = float(w.parts.get(k, 0.0)) + float(clock.last[k])
		var world := {"near": float(_ptimes.get("near", 0.0)), "far": float(_ptimes.get("far", 0.0))
				+ float(_ptimes.get("reanchor", 0.0)), "deep": float(_ptimes.get("deep", 0.0)),
				"trees": _trees.last_us / 1000.0 if _trees != null else 0.0,
				"water": water.last_us / 1000.0,
				"ground": collapse.last_us / 1000.0 if collapse != null else 0.0}
		for k in world:
			w.world[k] = float(w.world.get(k, 0.0)) + float(world[k])
		var st: Dictionary = BrickFluid.stats()
		w.water_tick = maxf(w.water_tick, float(st.get("tick_ms", 0.0)))
		var wf: Array = w.worst_frames
		wf.append([ms, clock.last.duplicate(), world, debris.bodies.size()])
		wf.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
		if wf.size() > 5:
			wf.resize(5)
	var report := func(label: String, w: Dictionary) -> void:
		var n := maxf(float(w.n), 1.0)
		var parts := ""
		for k in ["scripts", "step", "process", "draw", "sync", "gpu", "draws_k", "tris_M"]:
			parts += " %s %.1f" % [k, float(w.parts.get(k, 0.0)) / n]
		var world := ""
		for k in ["near", "far", "deep", "trees", "water", "ground"]:
			world += " %s %.2f" % [k, float(w.world.get(k, 0.0)) / n]
		print("[breakwater] %s: %d frames, mean %.1f ms, worst %.1f ms, %d over 25 ms | clock mean:%s | world mean (ms):%s | water worker tick worst %.1f ms" % [
				label, w.n, float(w.sum) / n, w.worst, w.slow, parts, world, w.water_tick])
		for f in w.worst_frames:
			var cp: Dictionary = f[1]
			var wp: Dictionary = f[2]
			print("[breakwater]   worst %.1f ms: scripts %.1f step %.1f process %.1f draw %.1f sync %.1f gpu %.1f | near %.1f far %.1f deep %.1f trees %.1f water %.1f ground %.1f | debris %d" % [
					f[0], float(cp.get("scripts", 0.0)), float(cp.get("step", 0.0)), float(cp.get("process", 0.0)),
					float(cp.get("draw", 0.0)), float(cp.get("sync", 0.0)), float(cp.get("gpu", 0.0)),
					wp.near, wp.far, wp.deep, wp.trees, wp.water, wp.ground, f[3]])
	# A: water running, nothing shot.
	var a: Dictionary = win.call()
	for f in 240:
		await get_tree().process_frame
		sample.call(a)
	# B: rapid fire beside and under the water, a shot every 4 frames.
	var b: Dictionary = win.call()
	var surveys0 := collapse.surveys if collapse != null else 0
	var shots := 0
	var debris_peak := 0
	for i in 120:
		var p := e + Vector3(0.6 + float(i % 8) * 0.6, 0.0, -3.0 - floorf(float(i % 40) / 8.0) * 0.6)
		var c := Vector2i(floori(p.x / stud), floori(p.z / stud))
		p.y = _ground_m(c.x, c.y) - 0.2
		_mine(p, Vector3.DOWN, null)
		shots += 1
		for f in 4:
			await get_tree().process_frame
			sample.call(b)
			debris_peak = maxi(debris_peak, debris.bodies.size())
	# C: settling, nothing shot.
	var cw: Dictionary = win.call()
	for f in 240:
		await get_tree().process_frame
		sample.call(cw)
	print("[breakwater] %d sources, %d shots, %d tiles rebuilt, %d surveys, debris peak %d bodies, %d edits; %s" % [
			sources, shots, _streamer.built_count(), (collapse.surveys if collapse != null else 0) - surveys0,
			debris_peak, BrickTerrain.get_edit_count(), water.report()])
	report.call("A water only", a)
	report.call("B shooting into water", b)
	report.call("C settling", cw)
	print("[breakwater] done")
	get_tree().quit()


## -- --gate=stop: what the frame does after the player STOPS (the user:
## "after stopping, while still, the fps drops for a few seconds"). Flies at
## the default 50 m/s over new ground for 8 s, stops, and prints the next 8 s
## in quarter-second windows: the worst and mean frame, the GPU's worst, the
## main thread's parts (FrameClock), the mine world's own (near, deep, far,
## trees) and what each tier did in the window.
var _stop_pc := 0
var _stop_pc0 := -1
var _stop_pc_kinds := PackedInt32Array()
var _stop_overlay_most := 0
var _stop_overlay_sum := 0
var _stop_overlay_n := 0
var _stop_slow_notes: Array[String] = []


func _run_stop_gate() -> void:
	await _frames(60)
	var clock := FrameClock.new()
	add_child(clock)
	set_on_foot(false)
	# --walk: 6 m/s at eye height over the ground for 15 s, a player's walk;
	# else the default flight, 50 m/s 10 m up for 8 s.
	var walk := "--walk" in OS.get_cmdline_user_args()
	var speed := 6.0 if walk else 50.0
	var secs := 15000 if walk else 8000
	# -- --stop-user-settings: the player's own video settings (in memory,
	# never saved; their view settings go in as --view-<key>=<value>).
	# -- --stop-speed=N: that speed (m/s; past FAST_HOLD_MPS the streaming holds).
	if "--stop-user-settings" in OS.get_cmdline_user_args():
		print("[mine-stop] the player's video settings: %s" % ", ".join(use_user_video_settings()))
		await _frames(30)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--stop-speed="):
			speed = float(arg.get_slice("=", 1))
		# -- --stop-dynres=N: Dynamic Resolution holding N fps (in memory,
		# never saved), for its A/B (Docs/HandoffVoxelDigPerf.md item 3).
		# -- --stop-mobs: wild creatures and zombies spawn as in play (gates
		# have none); the spawns' parts are printed (MineMobs.spawn_ms).
		if arg == "--stop-mobs" and mobs != null:
			mobs._play_t = 5.0
			print("[mine-stop] creatures on (auto %s)" % mobs.auto)
		if arg.begins_with("--stop-dynres="):
			MenuSettings.set_value(&"dynamic_res", int(arg.get_slice("=", 1)), false)
			print("[mine-stop] dynamic resolution: holding %d fps" % int(arg.get_slice("=", 1)))
	print("[mine-stop] view: %s" % str(WorldView.values))
	# -- --metrics-log: the F4 panel open, so its log (user://dev/metrics_log.txt) runs.
	if "--metrics-log" in OS.get_cmdline_user_args():
		_metrics.set_shown(true)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	# --walk --cave: the walk is in a cave, 4-28 m under the ground, steered
	# along a route over the cave floor found first (_cave_path); its own cost
	# is printed apart.
	var cave := walk and "--cave" in OS.get_cmdline_user_args()
	var isle_walk := walk and not cave and "--stop-isle" in OS.get_cmdline_user_args()
	var dir := Vector3(1.0, 0.0, 0.3).normalized()
	var cpos := Vector3.ZERO
	var cfloor := 0
	var cave_us := 0
	var cave_turns := 0
	var cave_back := 0
	var cave_far := 0.0
	var cave0 := Vector3.ZERO
	var cave_t := 0.0
	var cave_i0 := -1
	# --sight-shots (with --cave): the pop-in check (Docs/TerrainVisibility.md
	# 7, open item 1). A few frames into each turn, and each second without
	# one, the walk stops on a walking frame's cave sight answer
	# (_sight_checkpoint). Its pictures stall frames: never time a run with it.
	var shots := cave and "--sight-shots" in OS.get_cmdline_user_args()
	var shot_frame := -1
	var shot_n := 0
	var shot_last := 0
	var shot_paused := 0
	var shot_xf := Transform3D()
	_sight_checks.clear()
	if cave:
		var e := _eye()
		var c := _find_walk_cave(Vector2i(floori(e.x / stud), floori(e.z / stud)))
		if c.x == 1 << 30:
			print("[mine-stop] no cave room within 900 studs: SKIPPED")
			get_tree().quit()
			return
		cfloor = c.y
		cpos = Vector3((c.x + 0.5) * stud, (c.y + 1) * plate, (c.z + 0.5) * stud)
		dir = Vector3(_walk_path[1].x - c.x, 0, _walk_path[1].z - c.z).normalized()
		cave0 = cpos
		print("[mine-stop] cave walk from (%d, %d, %d), %.0f m under the ground, a route of %d studs" % [c.x, c.y, c.z,
				_ground_m(c.x, c.z) - cpos.y, _walk_path.size()])
		_fly_to(cpos + Vector3(0, 1.7, 0), dir)
		walker.pitch = -0.1
	elif isle_walk:
		# --walk --stop-isle: the walk passes under the nearest floating island
		# (TerrainGen2.md 18), from 40 m before it, for the island pieces' A/B
		# (-- --no-island-pieces). Waits for the near tiles and the island
		# pieces there before the clock starts.
		var e := _eye()
		var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
		var isle := Vector2i(1 << 30, 0)
		for r in range(0, 9000, 30):
			var n := maxi(1, int(TAU * r / 30.0))
			for k in n:
				var a := TAU * k / n
				var c := c0 + Vector2i(int(r * cos(a)), int(r * sin(a)))
				if BrickTerrain.sky_island_at(c.x, c.y).x > 0:
					isle = c
					break
			if isle.x != 1 << 30:
				break
		if isle.x == 1 << 30:
			print("[mine-stop] no floating island within 9000 studs: SKIPPED")
			get_tree().quit()
			return
		var back := dir * (40.0 / stud)
		var s := Vector2i(isle.x - int(back.x), isle.y - int(back.z))
		var g := float(BrickTerrain.ground_surface_plate(s.x, s.y) + 1) * plate
		print("[mine-stop] island walk: an island over (%d, %d), %.0f m from the spawn; the walk starts 40 m before it" % [
				isle.x, isle.y, Vector2(isle - c0).length() * stud])
		_fly_to(Vector3((s.x + 0.5) * stud, g + 1.7, (s.y + 0.5) * stud), Vector3(dir.x, -0.1, dir.z).normalized())
		walker.pitch = -0.15
		var w0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - w0 < 30000:
			await _frames(10)
			var p := to_local(walker.global_position)
			if _streamer._wanted_missing(Vector2(p.x, p.z)) == 0 and (_islands == null or _islands._tasks.is_empty()):
				break
		print("[mine-stop] island walk: streamed in %.1f s" % ((Time.get_ticks_msec() - w0) / 1000.0))
	else:
		_fly_to(_eye() + Vector3(0, 1.0 if walk else 10.0, 0), Vector3(1, -0.1, 0.3).normalized())
		walker.pitch = -0.15 if walk else -0.3
	await _frames(30)
	var t0 := Time.get_ticks_msec()
	var mv_gpu: Array[float] = []
	var mv_tris := 0.0
	# While moving: the streamer's phases counted from here (not the load's
	# first tiles), the worst frames and what the world spent in them.
	_streamer.reset_stats()
	# The generator's first asks the main thread paid for (TerrainGen2.md 19):
	# river networks and rill patches it built or waited for, the load's
	# first, then the move's.
	print("[mine-stop] generator on the main thread, loading: %s" % _gen_stalls_text())
	var where0: Dictionary = BrickTerrain.gen_stalls()["where"]
	for k in where0:
		print("[mine-stop]   %dx %s" % [where0[k], k])
	BrickTerrain.gen_stalls_reset()
	TerrainTile.profile_instances = true
	TerrainTile.instance_ms.clear()
	TerrainTile.details_made = 0
	_details_drained = 0
	var mv_worst: Array = []
	var mv_slow := 0
	var mv_over25 := 0
	var mv_frames := 0
	var mv_mobs_worst := 0.0
	# The main thread while moving (vsynced: the frame is pinned, its parts are
	# not) and how far the near tier is behind (tiles wanted, not there).
	var mv_main: Array[float] = []
	var mv_frame: Array[float] = []
	var mv_missing := 0
	var mv_missing_most := 0
	var mv_missing_n := 0
	var mv_built0 := _streamer.built_count()
	var mv_deep0: int = _deep.built
	while Time.get_ticks_msec() - t0 < secs + shot_paused:
		# Walking time, the checkpoints' pauses left out.
		var wt := Time.get_ticks_msec() - t0 - shot_paused
		if shots and shot_n < SIGHT_CHECKS and (mv_frames == shot_frame
				or (shot_frame < 0 and wt - shot_last >= 1000)):
			var p0 := Time.get_ticks_msec()
			await _sight_checkpoint(shot_n, cave_turns, mv_frames == shot_frame, shot_xf)
			shot_n += 1
			shot_frame = -1
			shot_paused += Time.get_ticks_msec() - p0
			shot_last = wt
		if cave:
			var cu := Time.get_ticks_usec()
			# Along the route, a stud a node; back along it at its end.
			cave_t += speed * get_process_delta_time() / stud
			if cave_t >= _walk_path.size() - 1:
				_walk_path.reverse()
				cave_t = 0.0
				cave_back += 1
			var i0 := floori(cave_t)
			var a: Vector3i = _walk_path[i0]
			var b: Vector3i = _walk_path[i0 + 1]
			var f := cave_t - i0
			var nd := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
			if i0 != cave_i0 and i0 > 0:
				# A turn where the route's next step leaves its last one's way.
				var pa: Vector3i = _walk_path[i0 - 1]
				if Vector3(a.x - pa.x, 0, a.z - pa.z).normalized().dot(nd) < 0.5:
					cave_turns += 1
					# A few frames into the turn (the view swings over ~10 frames).
					if shots and shot_frame < 0:
						shot_frame = mv_frames + (cave_turns % 3) * 3 + 2
			cave_i0 = i0
			dir = dir.lerp(nd, 0.2).normalized()
			cfloor = a.y if f < 0.5 else b.y
			cpos = Vector3((lerpf(a.x, b.x, f) + 0.5) * stud, (cfloor + 1) * plate, (lerpf(a.z, b.z, f) + 0.5) * stud)
			cave_far = maxf(cave_far, Vector2(cpos.x - cave0.x, cpos.z - cave0.z).length())
			walker.place(to_global(cpos + Vector3(0, 1.7, 0)), dir)
			walker.pitch = -0.1
			shot_xf = walker.global_transform
			cave_us = maxi(cave_us, Time.get_ticks_usec() - cu)
		else:
			walker.global_position += dir * speed * get_process_delta_time()
		if walk and not cave:
			var tp := to_local(walker.global_position)
			var gy := _ground_m(floori(tp.x / stud), floori(tp.z / stud))
			if isle_walk:
				# Under the island: its ground, not its top.
				gy = float(BrickTerrain.ground_surface_plate(floori(tp.x / stud), floori(tp.z / stud)) + 1) * plate
			walker.global_position.y = gy + 1.7
		await get_tree().process_frame
		# Pipelines compiled this frame (a gate's read; never in play).
		# By kind (canvas, mesh, surface, draw, specialization): "draw" and
		# "specialization" are the ones compiled when first drawn.
		var pc := 0
		var pc_kinds := PackedInt32Array()
		for info in [RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS,
				RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
				RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE,
				RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
				RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION]:
			var k := RenderingServer.get_rendering_info(info)
			pc += k
			pc_kinds.append(k)
		var pc_new := pc - _stop_pc
		_stop_pc = pc
		var pc_by := ""
		if pc_new > 0 and _stop_pc_kinds.size() == 5:
			var names := ["canvas", "mesh", "surface", "draw", "spec"]
			var bits: Array[String] = []
			for i in 5:
				if pc_kinds[i] > _stop_pc_kinds[i]:
					bits.append("%s %d" % [names[i], pc_kinds[i] - _stop_pc_kinds[i]])
			pc_by = " (" + ", ".join(bits) + ")"
		_stop_pc_kinds = pc_kinds
		if bricks != null:
			_stop_overlay_most = maxi(_stop_overlay_most, bricks.count)
			_stop_overlay_sum += bricks.count
			_stop_overlay_n += 1
		if water.last_us > 5000 and clock.last_ms <= 25.0:
			_stop_slow_notes.append("%.0f ms (not slow): water %.1f ms: %s" % [clock.last_ms,
					water.last_us / 1000.0, water.last_parts])
		if _stop_pc0 < 0:
			_stop_pc0 = pc - pc_new
		# Slow, or a pipeline compiled (what was new on screen by then: the
		# first-sight freeze hunt, Docs/HandoffExportPerf.md 3.3).
		if clock.last_ms > 25.0 or pc_new > 0:
			_stop_slow_notes.append("%.0f ms (frame %d): draw %.0f, %d pipelines compiled%s, %d tiles built so far, %d creatures, %d deep built, %d water tiles, %d lava lights%s" % [
					clock.last_ms, mv_frames, float(clock.last.get("draw", 0.0)), pc_new, pc_by, _streamer.built_count(),
					mobs.mobs.size() if mobs != null else 0, _deep.built, water.drawn, water.lava_lights(),
					"; water %.0f ms: %s" % [water.last_us / 1000.0, water.last_parts] if water.last_us > 5000 else ""]
					+ ("; cave sight applied %.2f ms" % _deep.sight.last_apply_ms
					if Engine.get_process_frames() - _deep.sight.last_apply_frame <= 1 else ""))
		mv_frames += 1
		mv_mobs_worst = maxf(mv_mobs_worst, float(_ptimes.get("mobs", 0.0)))
		if clock.last_ms > 25.0:
			mv_over25 += 1
		if clock.last_ms > 33.3:
			mv_slow += 1
			mv_worst.append([clock.last_ms, float(clock.last.get("process", 0.0)), float(clock.last.get("draw", 0.0)),
					float(_ptimes.get("near", 0.0)), float(_ptimes.get("far", 0.0)), float(_ptimes.get("deep", 0.0)),
					float(clock.last.get("scripts", 0.0)), float(clock.last.get("step", 0.0)),
					_trees.last_us / 1000.0, water.last_us / 1000.0, collapse.last_us / 1000.0,
					float(_ptimes.get("reanchor", 0.0)), float(_ptimes.get("pre", 0.0)),
					float(_ptimes.get("post", 0.0)), float(_ptimes.get("all", 0.0))])
		mv_main.append(float(clock.last.get("process", 0.0)) + float(clock.last.get("scripts", 0.0))
				+ float(clock.last.get("city", 0.0)) + float(clock.last.get("step", 0.0)))
		mv_frame.append(clock.last_ms)
		if mv_frame.size() % 10 == 0:
			var e := to_local(walker.global_position)
			var miss := _streamer._wanted_missing(Vector2(e.x, e.z))
			mv_missing += miss
			mv_missing_most = maxi(mv_missing_most, miss)
			mv_missing_n += 1
		if Time.get_ticks_msec() - t0 > secs - 4000:
			mv_gpu.append(float(clock.last.get("gpu", 0.0)))
			mv_tris = maxf(mv_tris, float(clock.last.get("tris_M", 0.0)))
	TerrainTile.profile_instances = false
	print("[mine-stop] moving: detail nodes made %d, tiles drained %d, waiting at the stop %d (deferred %s)" % [
			TerrainTile.details_made, _details_drained, TerrainTile.details_waiting(), _detail_deferred])
	mv_main.sort()
	mv_frame.sort()
	var q := func(a: Array[float], f: float) -> float: return a[mini(int(a.size() * f), a.size() - 1)] if not a.is_empty() else 0.0
	var mean := func(a: Array[float]) -> float: return (a.reduce(func(s, x): return s + x, 0.0) / a.size()) if not a.is_empty() else 0.0
	print("[mine-stop] moving, main thread (process+scripts+step) mean %.2f, 90th %.2f, 99th %.2f ms; frame mean %.2f, 99th %.1f, worst %.1f ms; near tiles missing mean %.1f, most %d; built %d tiles, %d deep sections; streaming bakes %s"
			% [mean.call(mv_main), q.call(mv_main, 0.9), q.call(mv_main, 0.99), mean.call(mv_frame), q.call(mv_frame, 0.99),
			mv_frame[-1] if not mv_frame.is_empty() else 0.0, float(mv_missing) / maxf(1.0, mv_missing_n), mv_missing_most,
			_streamer.built_count() - mv_built0, _deep.built - mv_deep0, "LOW" if TerrainStreamer.low_priority_streaming else "high"])
	mv_worst.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
	var dyn: DynamicResolution = MenuSettings.dynamic_resolution()
	print("[mine-stop] moving: %d frames, %d over 25 ms; render scale %.2f now%s" % [mv_frames, mv_over25,
			get_tree().root.scaling_3d_scale, (", dynamic resolution %d fps: %d drops, %d raises, lowest %.2f"
			% [dyn.target_fps, dyn.drops, dyn.raises, dyn.lowest]) if dyn != null and dyn.target_fps > 0 else ""])
	if mobs != null and mobs.auto:
		print("[mine-stop] moving: creatures %d, their worst frame %.1f ms; spawns: %s" % [mobs.mobs.size(),
				mv_mobs_worst, mobs.spawn_report()])
	print("[mine-stop] moving: %d frames over 33 ms; the worst (ms, process, draw, near, far, deep, scripts, step, trees, water, collapse, reanchor, pre, post, all of the mine's _process): %s" % [
			mv_slow, mv_worst.slice(0, 6).map(func(r: Array) -> String: return "%.0f/%.0f/%.0f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f/%.1f" % r)])
	print("[mine-stop] moving: near tier %s" % _streamer.report())
	print("[mine-stop] %s" % sight_report())
	for l in far_hitch_log:
		print(l)
	for l in _stop_slow_notes:
		print("[mine-stop] slow frame " + l)
	print("[mine-stop] pipelines compiled while moving: %d" % (_stop_pc - _stop_pc0))
	print("[mine-stop] overlay bricks while moving: mean %.0f, most %d (cap %d), facing cull %s; %s" % [
			float(_stop_overlay_sum) / maxf(1.0, _stop_overlay_n), _stop_overlay_most,
			bricks.max_bricks if bricks != null else 0, BrickTerrain.get_overlay_facing(),
			bricks.readout() if bricks != null else ""])
	if _reanchors > 0:
		print("[mine-stop] moving: far rings re-anchored %d times, the last %.1f ms (%s)" % [_reanchors,
				_last_reanchor_ms, _reanchor_parts])
	if cave:
		print("[mine-stop] cave walk: reached %.0f m from the start, %d turns, %d times back along the route, steering worst %.2f ms (in process); deep tier %s"
				% [cave_far, cave_turns, cave_back, cave_us / 1000.0, _deep.report()])
	if shots:
		var popped := _sight_checks.filter(func(r: Dictionary) -> bool: return int(r.pop) > 0)
		var streamed := popped.filter(func(r: Dictionary) -> bool: return int(r.built) > 0)
		# The eye in rock (the route squeezes under a low roof): from inside,
		# culled back faces show the world beyond, which the rays rightly hide.
		var in_air := _sight_checks.filter(func(r: Dictionary) -> bool: return not r.rock)
		var air_pop := in_air.filter(func(r: Dictionary) -> bool: return int(r.pop) > 0)
		print("[sight-check] %d checkpoints (%d in turns, %d with the eye in rock): %d with pop-in blocks (%d of them with sections built between), worst %d blocks; eye in air: %d of %d with pop-in, worst %d blocks; most moved from the search %.2f m"
				% [_sight_checks.size(), _sight_checks.filter(func(r: Dictionary) -> bool: return r.at_turn).size(),
				_sight_checks.size() - in_air.size(), popped.size(), streamed.size(),
				_sight_checks.reduce(func(m, r): return maxi(m, int(r.pop)), 0), air_pop.size(), in_air.size(),
				in_air.reduce(func(m, r): return maxi(m, int(r.pop)), 0),
				_sight_checks.reduce(func(m, r): return maxf(m, float(r.moved)), 0.0)])
	# Worst ms per "<kind> <step>" only: the tallies (" n", " count", ...) are
	# in the same dictionary and, sorted with them, filled the top 10 alone.
	var inst_keys := TerrainTile.instance_ms.keys().filter(func(k) -> bool:
			return not (k.ends_with(" n") or k.ends_with(" count") or k.ends_with(" reused")
					or k.ends_with(" new") or k.ends_with(" >3ms")))
	var inst_slow := TerrainTile.instance_ms.keys().filter(func(k) -> bool: return k.ends_with(" >3ms"))
	if not inst_slow.is_empty():
		print("[mine-stop] moving: instance steps over 3 ms %s" % [inst_slow.map(func(k) -> String: return "%s %d" % [k, int(TerrainTile.instance_ms[k])])])
	inst_keys.sort_custom(func(x, y) -> bool: return float(TerrainTile.instance_ms[x]) > float(TerrainTile.instance_ms[y]))
	print("[mine-stop] moving: instance steps %s" % [inst_keys.slice(0, 10).map(func(k) -> String: return "%s %.1f" % [k, float(TerrainTile.instance_ms[k])])])
	mv_gpu.sort()
	print("[mine-stop] %s %d s at %.0f m/s (held %s), stopping; the last 4 s moving: gpu median %.1f, 90th %.1f ms, tris up to %.2fM"
			% ["walked" if walk else "flew", secs / 1000.0, speed, fast_hold,
			mv_gpu[mv_gpu.size() >> 1] if not mv_gpu.is_empty() else 0.0,
			mv_gpu[int(mv_gpu.size() * 0.9)] if not mv_gpu.is_empty() else 0.0, mv_tris])
	print("[mine-stop] generator on the main thread, moving: %s; trees %d (%d cells)" % [_gen_stalls_text(),
			_trees.count if _trees != null else 0, _trees._cells.size() if _trees != null else 0])
	var where: Dictionary = BrickTerrain.gen_stalls()["where"]
	for k in where:
		print("[mine-stop]   %dx %s" % [where[k], k])
	print("[mine-stop] isles %s" % (_islands.report() if _islands != null else "in the ground tiles (--no-island-pieces)"))
	if _far_islands != null:
		print("[mine-stop] far isles %s" % _far_islands.report())
	if _streamer.occluders:
		print("[mine-stop] occluders: %d tiles, bake mean %.1f ms" % [_streamer.occ_n, _streamer.occ_ms / maxf(1.0, float(_streamer.occ_n))])
	if "--stop-lakes" in OS.get_cmdline_user_args():
		_print_tree_ground()
	if _trees != null:
		var ic := _trees.isle_counts()
		print("[mine-stop] island trees: %d shown, %d held back (island not drawn), %d shown with no island drawn" % [ic.x, ic.y, ic.z])
	# The tiles' underground parts (Docs/TerrainVisibility.md B1): how many
	# and their triangles, against the skins'.
	var parts := [0, 0, 0, 0]
	for tile in _streamer.get_children():
		for k in 2:
			var mi := tile.get_node_or_null(NodePath(["Surface", "SurfaceUnder"][k])) as MeshInstance3D
			if mi != null and mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).get_surface_count() > 0:
				parts[k] += 1
				@warning_ignore("integer_division")
				parts[k + 2] += (mi.mesh as ArrayMesh).surface_get_array_index_len(0) / 3
	print("[mine-stop] under split %.2f m: %d skins (%.2fM triangles), %d underground parts (%.2fM)"
			% [BrickTerrain.get_under_split(), parts[0], parts[2] / 1e6, parts[1], parts[3] / 1e6])
	var windows := []
	var w := {}
	var tw := Time.get_ticks_msec()
	var built0 := _streamer.built_count()
	var far0 := _far.applies
	var deep0 := _deep.built
	while Time.get_ticks_msec() - tw < 8000:
		await get_tree().process_frame
		var ms := clock.last_ms
		var p: Dictionary = clock.last
		if w.is_empty():
			w = {"n": 0, "worst": 0.0, "sum": 0.0, "gpu": 0.0, "process": 0.0, "scripts": 0.0,
					"step": 0.0, "draw": 0.0, "sync": 0.0, "near": 0.0, "deep": 0.0, "far": 0.0,
					"trees": 0.0, "tris": 0.0, "water": 0.0, "coll": 0.0, "water_max": 0.0}
		w.n += 1
		w.sum += ms
		if ms > w.worst:
			w.worst = ms
			for k in ["process", "scripts", "step", "draw", "sync"]:
				w[k] = float(p.get(k, 0.0))
			w.near = float(_ptimes.get("near", 0.0))
			w.deep = float(_ptimes.get("deep", 0.0))
			w.far = float(_ptimes.get("far", 0.0)) + float(_ptimes.get("reanchor", 0.0))
			w.trees = _trees.last_us / 1000.0
			w.water = water.last_us / 1000.0
			w.coll = collapse.last_us / 1000.0
		w.gpu = maxf(w.gpu, float(p.get("gpu", 0.0)))
		w.water_max = maxf(w.water_max, water.last_us / 1000.0)
		w.draws = maxf(float(w.get("draws", 0.0)), float(p.get("draws_k", 0.0)))
		w.sh = maxf(float(w.get("sh", 0.0)), float(p.get("sh_tris_M", 0.0)))
		w.tris = maxf(w.tris, float(p.get("tris_M", 0.0)))
		var el := Time.get_ticks_msec() - tw
		if el >= (windows.size() + 1) * 250:
			w["built"] = _streamer.built_count() - built0
			w["far_n"] = _far.applies - far0
			w["deep_n"] = _deep.built - deep0
			w["lava"] = water.lava_lights()
			w["wtiles"] = water.drawn
			built0 = _streamer.built_count()
			far0 = _far.applies
			deep0 = _deep.built
			windows.append(w)
			w = {}
	for i in windows.size():
		var x: Dictionary = windows[i]
		print("[mine-stop] %4.2f s  tris %.2fM sh %.2fM draws %.1fk lava %d wtiles %d" % [(i + 1) * 0.25,
				x.tris, x.get("sh", 0.0), x.get("draws", 0.0), x.lava, x.wtiles])
		print("[mine-stop] %4.2f s  worst %5.1f mean %4.1f gpu %4.1f | worst frame: process %4.1f scripts %4.1f step %4.1f draw %4.1f; near %4.1f deep %4.1f far %4.1f trees %4.1f water %4.1f collapse %4.1f | water max %4.1f | built %d far %d deep %d"
				% [(i + 1) * 0.25, x.worst, x.sum / maxf(x.n, 1), x.gpu, x.process, x.scripts, x.step,
				x.draw, x.near, x.deep, x.far, x.trees, x.water, x.coll, x.water_max, x.built, x.far_n, x.deep_n])
	print("[mine-stop] %s | water %s" % [_streamer.report(), water.report()])
	print("[mine-stop] after the stop: detail nodes made %d in all, tiles drained %d, waiting %d" % [
			TerrainTile.details_made, _details_drained, TerrainTile.details_waiting()])
	get_tree().quit()


## --sight-shots: checkpoints a walk takes at most, and what each found.
const SIGHT_CHECKS := 30
var _sight_checks: Array[Dictionary] = []


## The cave walk's pop-in check (--sight-shots; Docs/TerrainVisibility.md 7,
## open item 1). Called on the frame after a walking frame was drawn, before
## the world's _process: cave sight's answer is held as that frame drew it
## (CaveSight.frozen), the walker stands still, and pictures are taken:
##   A  the held answer (what the player saw on that frame);
##   A2 the same 4 frames later (what changes on its own: water, flicker);
##   B  cave sight off, everything drawn.
## 8x8-pixel blocks that differ A to B but not A to A2 are something cave
## sight hid that was on screen: pop-in. A section built between A and B is
## streaming, not sight; the checkpoint says so.
func _sight_checkpoint(n: int, turns: int, at_turn: bool, xf: Transform3D) -> void:
	var sight := _deep.sight
	sight.frozen = true
	# The walker held where that frame drew it (the flight drifts on its own),
	# the HUD hidden (its text changes every frame).
	var was_frozen := walker.frozen
	walker.frozen = true
	walker.global_transform = xf
	walker.velocity = Vector3.ZERO
	var layers: Array[CanvasLayer] = []
	for l in get_tree().root.find_children("*", "CanvasLayer", true, false):
		if (l as CanvasLayer).visible:
			layers.append(l)
			(l as CanvasLayer).visible = false
	# And what is in the hands (it sways on its own).
	var hands_shown := hands != null and hands.visible
	if hands_shown:
		hands.visible = false
	# The gun and arms on the camera sway and bob on their own clock (their
	# lights stay: hiding one would change the picture).
	var held_meshes: Array[GeometryInstance3D] = []
	for c in [cam, walker.camera if walker != null else null]:
		if c == null:
			continue
		for g in (c as Node).find_children("*", "GeometryInstance3D", true, false):
			if (g as GeometryInstance3D).visible:
				held_meshes.append(g)
				(g as GeometryInstance3D).visible = false
	var eye := _eye()
	var eye_basis := (global_transform.basis.inverse() * _eye_camera().global_basis).orthonormalized()
	var age := sight.ray_age(eye, eye_basis)
	var mode := sight.mode
	var built0: int = _deep.built
	await _held_frames(3, xf)
	await RenderingServer.frame_post_draw
	var a := get_viewport().get_texture().get_image()
	var in_a := sight_in_view()
	var why := sight_hidden_why()
	var ek := TerrainDeep.section_of(eye)
	var ans: Array[Vector3i] = why.answer
	in_a += "; hidden in view: %d by the answer (%s), %d the answer says seen (%d waiting to drain); eye's section %s, %d landed waiting for an answer" % [
			ans.size(), ", ".join(ans.slice(0, 6).map(func(k: Vector3i) -> String: return str(k - ek))),
			why.lag, why.waiting, ek, sight.landed_count()]
	# The same rays cast now, from this eye, in one piece: does a fresh pass
	# draw what the answer in use hides?
	var fresh := BrickTerrain.cave_rays(eye, -eye_basis.z, 180.0, 180.0, CaveSight.AROUND_STEP_DEG,
			_deep.radius, _deep.up, _deep.down, 0, 1)
	var fs: PackedInt32Array = fresh.sections
	var fset := {}
	for i in range(0, fs.size(), 3):
		fset[Vector3i(fs[i], fs[i + 1], fs[i + 2])] = true
	var in_fresh := ans.filter(func(k: Vector3i) -> bool: return fset.has(k)).size()
	# What is not built yet round the eye (the near tier's tiles; deep
	# sections within one of the eye's that own ground but are not drawn).
	var deep_missing := 0
	for dz in range(-1, 2):
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var k := ek + Vector3i(dx, dy, dz)
				if not _deep._secs.has(k):
					deep_missing += 1
	# Fluid tiles hidden inside the frustum, and how many a ray crossing the
	# cell just above their mesh would have shown.
	var fl_hidden := 0
	var fl_above := 0
	if water != null:
		var planes := _eye_camera().get_frustum()
		var tiles: Dictionary = water.get("_tiles")
		for t in tiles:
			var mi := tiles[t] as MeshInstance3D
			if mi == null or mi.visible:
				continue
			var box := (mi.mesh as ArrayMesh).get_aabb()
			var gb := mi.global_transform * box
			var inside := true
			for pl in planes:
				var c := Vector3(gb.position.x if pl.normal.x > 0.0 else gb.end.x,
						gb.position.y if pl.normal.y > 0.0 else gb.end.y, gb.position.z if pl.normal.z > 0.0 else gb.end.z)
				if pl.distance_to(c) > 0.0:
					inside = false
					break
			if not inside:
				continue
			fl_hidden += 1
			var cell_m := CaveSight.CELL_PLATES * BrickWorld.get_plate_metres()
			if sight.fluid_seen(t, box.position.y, box.end.y + cell_m):
				fl_above += 1
	in_a += "; fluid tiles hidden in view %d (%d seen one cell higher)" % [fl_hidden, fl_above]
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var eye_rock := BrickTerrain.solid_at(floori(eye.x / stud), floori(eye.y / plate), floori(eye.z / stud)) != 0
	in_a += "; a fresh pass draws %d sections, %d of the %d hidden in view; near tiles missing %d, deep sections round the eye not built %d of 27; eye %s" % [
			fset.size(), in_fresh, ans.size(), _streamer._wanted_missing(Vector2(eye.x, eye.z)), deep_missing,
			"IN ROCK" if eye_rock else "in air"]
	await _held_frames(4, xf)
	await RenderingServer.frame_post_draw
	var a2 := get_viewport().get_texture().get_image()
	built0 = _deep.built
	sight.frozen = false
	_sight_on = false
	await _held_frames(4, xf)
	await RenderingServer.frame_post_draw
	var b := get_viewport().get_texture().get_image()
	var built1: int = _deep.built
	for l in layers:
		if is_instance_valid(l):
			l.visible = true
	if hands_shown:
		hands.visible = true
	for g in held_meshes:
		if is_instance_valid(g):
			g.visible = true
	walker.frozen = was_frozen
	var noise := _img_diff(a, a2)
	var off := _img_diff(a, b)
	# Blocks that differ with sight off and not on their own -- nor beside
	# one that does (an edge shimmering, a mote drifting, spill over).
	var ob: PackedByteArray = off.mask
	var bx := int(off.bx)
	var nb := PackedByteArray()
	nb.resize(ob.size())
	var nm: PackedByteArray = noise.mask
	for i in nm.size():
		if nm[i] == 0:
			continue
		var x := i % bx
		@warning_ignore("integer_division")
		var y := i / bx
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var j := (y + dy) * bx + x + dx
				if x + dx >= 0 and x + dx < bx and j >= 0 and j < nb.size():
					nb[j] = 1
	var pop := 0
	for i in ob.size():
		if ob[i] != 0 and nb[i] == 0:
			pop += 1
	var r := {"n": n, "turns": turns, "at_turn": at_turn, "mode": mode, "moved": age.x, "turned": age.y,
			"pop": pop, "off_blocks": int(off.blocks), "noise_blocks": int(noise.blocks),
			"built": built1 - built0, "rock": eye_rock}
	_sight_checks.append(r)
	print("[sight-check] #%d %s (turn %d): answer %s, %.2f m and %.0f deg from its search; blocks differing: sight off %d, on their own %d, POP-IN %d%s; %s"
			% [n, "in a turn" if at_turn else "walking", turns, ["everything", "every way", "rays"][mode], age.x,
			age.y, off.blocks, noise.blocks, pop,
			" (%d sections built between: streaming)" % (built1 - built0) if built1 != built0 else "", in_a])
	if pop > 0 or n % 5 == 0:
		var dev := UserPaths.DEV + "sight_walk_%02d_" % n
		a.save_png(dev + "on.png")
		b.save_png(dev + "off.png")
		_diff_picture(a, ob, nb).save_png(dev + "diff.png")
		print("[sight-check] #%d pictures %s{on,off,diff}.png" % [n, dev])
	_sight_on = true
	for i in 120:
		await get_tree().process_frame
		if sight.mode == 2:
			break


## `n` frames with the walker put back at `xf` each one, still.
func _held_frames(n: int, xf: Transform3D) -> void:
	for i in n:
		await get_tree().process_frame
		walker.global_transform = xf
		walker.velocity = Vector3.ZERO
		walker.reset_physics_interpolation()


## Pixels whose colour moved more than 24/255 on a channel, a over b, and the
## 8x8 blocks with 16 or more of them (mask: 1 a block that differs).
static func _img_diff(a: Image, b: Image) -> Dictionary:
	a.convert(Image.FORMAT_RGB8)
	b.convert(Image.FORMAT_RGB8)
	var w := mini(a.get_width(), b.get_width())
	var h := mini(a.get_height(), b.get_height())
	var da := a.get_data()
	var db := b.get_data()
	var aw := a.get_width()
	var bw := b.get_width()
	@warning_ignore("integer_division")
	var bx := (w + 7) / 8
	@warning_ignore("integer_division")
	var by := (h + 7) / 8
	var counts := PackedInt32Array()
	counts.resize(bx * by)
	var px := 0
	for y in h:
		var ia := y * aw * 3
		var ib := y * bw * 3
		var row := (y >> 3) * bx
		for x in w:
			var j := x * 3
			if absi(da[ia + j] - db[ib + j]) > 24 or absi(da[ia + j + 1] - db[ib + j + 1]) > 24 \
					or absi(da[ia + j + 2] - db[ib + j + 2]) > 24:
				px += 1
				counts[row + (x >> 3)] += 1
	var mask := PackedByteArray()
	mask.resize(bx * by)
	var blocks := 0
	for i in counts.size():
		if counts[i] >= 16:
			mask[i] = 1
			blocks += 1
	return {"px": px, "blocks": blocks, "mask": mask, "bx": bx}


## Picture A darkened, pop-in blocks red, blocks that change on their own blue.
static func _diff_picture(a: Image, pop: PackedByteArray, noise: PackedByteArray) -> Image:
	var img := a.duplicate() as Image
	img.convert(Image.FORMAT_RGB8)
	var w := img.get_width()
	var h := img.get_height()
	@warning_ignore("integer_division")
	var bx := (w + 7) / 8
	img.adjust_bcs(0.5, 1.0, 0.6)
	for i in pop.size():
		var c := Color(1, 0, 0) if pop[i] != 0 and noise[i] == 0 else (Color(0.2, 0.4, 1) if noise[i] != 0 else Color())
		if c == Color():
			continue
		@warning_ignore("integer_division")
		var r := Rect2i((i % bx) * 8, (i / bx) * 8, 8, 8)
		img.fill_rect(r.intersection(Rect2i(0, 0, w, h)), c.lerp(Color(0, 0, 0), 0.3))
	return img


## --cave's start: a cave room 4-28 m under the ground (tall enough to
## stand in, a floor 3 x 3 studs) near `c0`, studs. x = 1 << 30: none.
func _find_walk_cave(c0: Vector2i) -> Vector3i:
	var tried := 0
	var best: Array[Vector3i] = []
	for r in range(0, 900, 6):
		for k in 8:
			var a := TAU * k / 8.0 + r * 0.37
			var x := c0.x + int(r * cos(a))
			var z := c0.y + int(r * sin(a))
			var top := BrickTerrain.surface_plate(x, z)
			var yp := top - 30
			while yp > top - 200 and BrickTerrain.solid_at(x, yp, z) != 0:
				yp -= 1
			if yp <= top - 200:
				continue
			while yp > top - 220 and BrickTerrain.solid_at(x, yp, z) == 0:
				yp -= 1
			if yp <= BrickTerrain.get_bedrock_plate() or not _cave_body_free(x, yp, z):
				continue
			var flat := true
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					if _cave_floor(x + dx, z + dz, yp) != yp:
						flat = false
			if not flat:
				continue
			# Not a pocket: a route over the cave floor at least 150 studs
			# (52 m) long. The new caves' floors are rough (TerrainGen2.md
			# 2): a heading held and a wall followed stayed in one room.
			tried += 1
			var path := _cave_path(Vector3i(x, yp, z), 4000)
			if path.size() >= 150:
				_walk_path = path
				return Vector3i(x, yp, z)
			if path.size() > best.size():
				best = path
			if tried >= 80:
				break
		if tried >= 80:
			break
	# None that long: the longest found, if it is a walk at all.
	print("[mine-stop] cave walk: no 150-stud route in %d rooms, the longest %d studs" % [tried, best.size()])
	if best.size() >= 60:
		_walk_path = best
		return best[0]
	return Vector3i(1 << 30, 0, 0)


## The cave walk's route (from _find_walk_cave): floor cells a stud apart.
var _walk_path: Array[Vector3i] = []


## The longest walk from `start` over the cave floor (a breadth-first search
## of up to `budget` columns, steps of _cave_floor's): the cells from start to
## the one farthest by steps, (x, floor plate, z) each.
func _cave_path(start: Vector3i, budget: int) -> Array[Vector3i]:
	var prev := {Vector2i(start.x, start.z): Vector3i(1 << 30, 0, 0)}
	var at := {Vector2i(start.x, start.z): start}
	var q: Array[Vector3i] = [start]
	var head := 0
	var last := start
	while head < q.size() and q.size() < budget:
		var c: Vector3i = q[head]
		head += 1
		last = c
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var k := Vector2i(c.x + d.x, c.z + d.y)
			if prev.has(k):
				continue
			var f := _cave_floor(k.x, k.y, c.y, 9)
			if f == -(1 << 30):
				continue
			var n := Vector3i(k.x, f, k.y)
			prev[k] = c
			at[k] = n
			q.append(n)
	var path: Array[Vector3i] = []
	var cur := last
	while cur.x != 1 << 30:
		path.push_front(cur)
		cur = prev[Vector2i(cur.x, cur.z)]
	return path


## Room for the walker over a floor brick at plate `fp`: 13 plates (1.8 m).
func _cave_body_free(x: int, fp: int, z: int) -> bool:
	if BrickTerrain.solid_at(x, fp, z) == 0:
		return false
	for k in range(1, 14, 2):
		if BrickTerrain.solid_at(x, fp + k, z) != 0:
			return false
	return true


## The floor a walker at floor `fp` reaches in column (x, z): a step up of
## `up` plates (6: 0.8 m; the cave walk's route search climbs 9) or down 6. Not more down: from a deeper pit it could not
## climb back. -(1 << 30): none.
func _cave_floor(x: int, z: int, fp: int, up := 6) -> int:
	for y in range(fp + up, fp - 7, -1):
		if _cave_body_free(x, y, z):
			return y
	return -(1 << 30)


## The way out of the start with the longest walk, of 16: [dir, studs].
func _cave_open_dir(x: int, fp: int, z: int) -> Array:
	var stud := BrickWorld.get_stud_metres()
	var best := Vector3(1, 0, 0)
	var best_n := -1
	for k in 16:
		var d := Vector3(cos(TAU * k / 16.0), 0, sin(TAU * k / 16.0))
		var f := fp
		var n := 0
		while n < 60:
			var q := Vector3((x + 0.5) * stud, 0, (z + 0.5) * stud) + d * (n + 1) * stud
			f = _cave_floor(floori(q.x / stud), floori(q.z / stud), f)
			if f == -(1 << 30):
				break
			n += 1
		if n > best_n:
			best_n = n
			best = d
	return [best, best_n]


## -- --gate=spawn: the first new ground after the world is made. Flying at
## 30 m/s (under the fast-flight hold) from the spawn, every new tile's studs
## and scatter need instance nodes, and until tiles are dropped the pool is
## empty: a never-drawn MultiMesh node stalls the render thread (TerrainTile,
## _mm_pool). Frame times, the near tier's worst instance step, and how many
## instance nodes were new and how many reused (Docs/MineWorld.md 14).
func _run_spawn_gate() -> void:
	await _frames(5)
	TerrainTile.profile_instances = true
	TerrainTile.instance_ms.clear()
	_streamer.reset_stats()
	set_on_foot(false)
	_fly_to(_eye() + Vector3(0, 8, 0), Vector3(1, -0.2, 0.3).normalized())
	var worst := 0.0
	var slow := 0
	var notes: Array[String] = []
	for i in 600:
		walker.global_position += Vector3(1.0, 0.0, 0.3).normalized() * 0.5
		var f0 := Time.get_ticks_usec()
		await get_tree().process_frame
		var ms := float(Time.get_ticks_usec() - f0) / 1000.0
		if i > 2:
			worst = maxf(worst, ms)
			if ms > 33.0:
				slow += 1
				if notes.size() < 8:
					notes.append("f%d %.0f ms (near %.1f)" % [i, ms, _ptimes.get("near", 0.0)])
	var nodes := []
	for k in ["Studs", "StudsFar", "StudsSky", "StudsSkyFar", "Tufts", "Pebbles", "Bricks"]:
		nodes.append("%s %d new / %d reused" % [k, int(TerrainTile.instance_ms.get(k + " new", 0.0)),
				int(TerrainTile.instance_ms.get(k + " reused", 0.0))])
	print("[mine-spawn] 600 frames at 30 m/s from the spawn: worst %.0f ms, %d over 33 ms; %s; %s"
			% [worst, slow, _streamer.report(), ", ".join(nodes)])
	for n in notes:
		print("[mine-spawn]   slow %s" % n)
	TerrainTile.profile_instances = false
	get_tree().quit()


## -- --gate=load: how long the world takes to come up (Docs/MineWater.md
## 12.2). Engine start to _ready, generating (the shore field apart), then
## each of the first frames with what _process spent in it, until 20 in a
## row are under 100 ms. On 2026-12-16 generating was 80 s (74 s of it the
## shore field); after the fix 6 s, 15 s in all. FAIL past LOAD_GEN_MS or
## LOAD_FIELD_MS (generous: they catch a regression of that size, not noise).
const LOAD_GEN_MS := 20000.0
const LOAD_FIELD_MS := 2000.0
func _run_load_gate() -> void:
	var t_gen := Time.get_ticks_msec()
	var frames: Array[String] = []
	var slow_ms := 0.0
	var calm := 0
	var f0 := Time.get_ticks_usec()
	var far_in := -1   # ms after generating that the far tier was swapped in
	for i in 600:
		await get_tree().process_frame
		if far_in < 0 and _far_next == null:
			far_in = Time.get_ticks_msec() - t_gen
		var ms := float(Time.get_ticks_usec() - f0) / 1000.0
		f0 = Time.get_ticks_usec()
		if ms > 100.0 and frames.size() < 16:
			frames.append("f%d %.0f ms (%s)" % [i, ms, ", ".join(_ptimes.keys().filter(
					func(k): return _ptimes[k] is float and _ptimes[k] > 5.0).map(
					func(k): return "%s %.0f" % [k, _ptimes[k]]))])
		if ms > 100.0:
			slow_ms += ms
			calm = 0
		else:
			calm += 1
		if i >= 30 and calm >= 20 and far_in >= 0:
			break
	var first := Time.get_ticks_msec() - t_gen
	var total := Time.get_ticks_msec()
	print("[mine-load] engine start to _ready %d ms; generated in %.0f ms (shore field %.0f ms); "
			% [_ready_at_ms, _gen_ms, water.last_field_ms]
			+ "running smoothly %d ms later (%.0f ms in frames over 100 ms); %d ms in all"
			% [first, slow_ms, total])
	print("[mine-load] far ground in %d ms after generating%s" % [far_in,
			" (waited for: --far-wait)" if "--far-wait" in OS.get_cmdline_user_args() else ""])
	for f in frames:
		print("[mine-load]   slow %s" % f)
	print("[mine-load] %s" % _streamer.report())
	# The rest of the view fills in while the player is already playing: how
	# long, and the frames of it.
	var fill_worst := 0.0
	var fill_slow := 0
	var tiles_in := -1
	var trees_in := -1
	var here := Vector2(walker.global_position.x, walker.global_position.z)
	for i in 6000:
		f0 = Time.get_ticks_usec()
		await get_tree().process_frame
		var ms := float(Time.get_ticks_usec() - f0) / 1000.0
		fill_worst = maxf(fill_worst, ms)
		fill_slow += int(ms > 33.0)
		if tiles_in < 0 and _streamer._wanted_missing(here) == 0:
			tiles_in = Time.get_ticks_msec() - t_gen
		if trees_in < 0 and _trees.waiting() == 0:
			trees_in = Time.get_ticks_msec() - t_gen
		if tiles_in >= 0 and trees_in >= 0:
			break
	print("[mine-load] the view filled in: ground %d ms, trees %d ms after generating (%d tiles, %d trees); worst frame meanwhile %.0f ms, %d over 33 ms"
			% [tiles_in, trees_in, _streamer.built_count(), _trees.count, fill_worst, fill_slow])
	var fails := 0
	if water.last_field_ms > LOAD_FIELD_MS:
		print("[mine-load] FAIL the shore field took %.0f ms (budget %.0f)" % [water.last_field_ms, LOAD_FIELD_MS])
		fails += 1
	if _gen_ms > LOAD_GEN_MS:
		print("[mine-load] FAIL generating took %.0f ms (budget %.0f)" % [_gen_ms, LOAD_GEN_MS])
		fails += 1
	print("[mine-load] %s" % ("passed" if fails == 0 else "%d FAILED" % fails))
	get_tree().quit(1 if fails > 0 else 0)


## Pipelines (shader variants) compiled so far, every kind: a slow frame
## with some was waiting on the driver's compiler.
func _pipelines() -> int:
	return int(Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_CANVAS)
			+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_MESH)
			+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SURFACE)
			+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_DRAW)
			+ Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SPECIALIZATION))


## -- --gate=flight: only the fast flight (below), from the spawn.
func _run_flight_gate() -> void:
	await _frames(30)
	set_on_foot(false)
	walker.place(walker.global_position + Vector3(0, 60, 0), Vector3(1, -0.35, 0.4).normalized())
	walker.pitch = -0.45
	await _frames(120)
	await _gate_flight()
	await _frames(120)
	print("[mine-gate] holes round the camera after the flight: %d" % _holes())
	await _shot(UserPaths.DEV + "mine_far_away.png")
	get_tree().quit()


## Fast flight into new ground: 1.6 m a frame (~100 m/s at 60 fps) along X
## for 900 frames, re-centring the far rings twice. The worst frame and the
## frames over 33 ms are the spike (Docs/MineWorld.md 14); then 1 s slow
## (0.3 m a frame) so the detail comes back, and the frames of THAT.
func _gate_flight() -> void:
	var t0 := Time.get_ticks_usec()
	var worst := 0.0
	var slow := 0
	var held := 0
	var from := walker.global_position
	_streamer.reset_stats()
	var notes: Array[String] = []
	# Where a slow frame's time went by the clock (scripts, physics step,
	# process, draw, GPU): the world's own parts are beside it.
	var clock := FrameClock.new()
	add_child(clock)
	for i in 900:
		walker.global_position = from + Vector3(1.0, 0.0, 0.3) * float(i) * 1.6
		var f0 := Time.get_ticks_usec()
		var built0 := _streamer.built_count()
		var trees0: int = _trees.count
		var pipes0 := _pipelines()
		await get_tree().process_frame
		var ms := float(Time.get_ticks_usec() - f0) / 1000.0
		worst = maxf(worst, ms)
		if ms > 33.0:
			slow += 1
			if notes.size() < 16:
				var cp: Dictionary = clock.last
				notes.append("f%d %.0f ms: near %.1f far %.1f reanchor %.1f%s trees %.1f (+%d) built +%d | scripts %.1f step %.1f process %.1f draw %.1f sync %.1f gpu %.1f" % [i, ms,
						_ptimes.get("near", 0.0), _ptimes.get("far", 0.0), _ptimes.get("reanchor", 0.0),
						" SWAPPED" if _ptimes.get("swapped", false) else "", _trees.last_us / 1000.0,
						_trees.count - trees0, _streamer.built_count() - built0,
						float(cp.get("scripts", 0.0)), float(cp.get("step", 0.0)), float(cp.get("process", 0.0)),
						float(cp.get("draw", 0.0)), float(cp.get("sync", 0.0)), float(cp.get("gpu", 0.0))]
						+ " | pipelines +%d" % (_pipelines() - pipes0))
		if fast_hold:
			held += 1
	print("[mine-gate] flew %.0f m in %.1f s, worst frame %.0f ms, %d over 33 ms, detail held %d of 900 frames%s, re-centred %d times (last %.0f ms), %s"
			% [900 * 1.6, float(Time.get_ticks_usec() - t0) / 1e6, worst, slow, held,
			"" if _fast_hold_on else " (--no-fast-hold)", _reanchors, _last_reanchor_ms,
			_streamer.report()])
	clock.queue_free()
	for n in notes:
		print("[mine-gate]   slow %s" % n)
	# Slowing down: the detail resumes round the camera.
	var at := walker.global_position
	worst = 0.0
	slow = 0
	for i in 120:
		walker.global_position = at + Vector3(1.0, 0.0, 0.3) * float(i) * 0.3
		var f0 := Time.get_ticks_usec()
		await get_tree().process_frame
		var ms := float(Time.get_ticks_usec() - f0) / 1000.0
		worst = maxf(worst, ms)
		if ms > 33.0:
			slow += 1
	print("[mine-gate] slowed down: held %s, 120 frames worst %.0f ms, %d over 33 ms, %s"
			% [fast_hold, worst, slow, _streamer.report()])


## -- --gate=shift: the origin shift (Docs/MineWorld.md 15) with its
## threshold lowered to 300 m, so a 1.2 km flight shifts several times. After
## it: the eye is near the global origin, the ground round it is all drawn,
## the pawn lands and stands on it (the colliders moved with their tiles),
## and a block placed lands where it is looked at.
func _run_shift_gate() -> void:
	await _frames(30)
	shift_at = 300.0
	set_on_foot(false)
	var e0 := _eye()
	_fly_to(e0 + Vector3(0, 30, 0), Vector3(1, -0.3, 0.2).normalized())
	await _frames(60)
	var step := Vector3(1.0, 0.0, 0.25).normalized() * 0.8
	for i in 1500:
		walker.global_position += step
		await get_tree().process_frame
	var e1 := _eye()
	var g1 := _eye_render()
	print("[mine-shift] flew %.0f m (terrain eye %s -> %s): %d shifts, the eye is %.0f m from the global origin, origin is terrain %s"
			% [Vector2(e1.x - e0.x, e1.z - e0.z).length(), e0, e1, shifts, Vector2(g1.x, g1.z).length(),
			origin_shift])
	shift_at = 1e9   # no more while it lands
	await _frames(150)
	print("[mine-shift] holes round the camera: %d" % _holes())
	await _shot(UserPaths.DEV + "mine_shift_far.png")
	# Down onto the ground and stand.
	var stud := BrickWorld.get_stud_metres()
	var c := Vector2i(floori(e1.x / stud), floori(e1.z / stud))
	var g := _ground_m(c.x, c.y)
	_fly_to(Vector3(e1.x, g + 1.0, e1.z), Vector3(1, 0, 0))
	await _frames(30)
	set_on_foot(true)
	var low := INF
	for f in 150:
		await get_tree().physics_frame
		low = minf(low, to_local(pawn.feet()).y)
	var feet := to_local(pawn.feet())
	print("[mine-shift] landed: feet %.2f m over the ground (lowest %.2f) -- %s"
			% [feet.y - g, low - g, "STANDING" if absf(feet.y - g) < 0.6 and low > g - 1.0 else "FELL"])
	# A block, as the build pass places it.
	set_on_foot(false)
	_fly_to(Vector3(e1.x, g + 2.4, e1.z), Vector3(0, 0, -1))
	walker.pitch = -0.75
	await _frames(20)
	builder.set_active(true)
	builder.update_target()
	var want: Dictionary = builder.target.duplicate()
	var placed: bool = builder.place_target()
	await _frames(10)
	var cell: Vector3i = want.get("cell", Vector3i.ZERO)
	print("[mine-shift] build: looked at %s, placed %s, outline at %s (terrain %s)"
			% [cell, placed, builder._outline.global_position, to_local(builder._outline.global_position)])
	builder.set_active(false)
	await _shot(UserPaths.DEV + "mine_shift_build.png")
	# Falling ground after the shifts: a floating dirt block lets go as a
	# piece, and the piece must be where the block was -- piece transforms
	# are global, the block's cells are terrain (ground_collapse.gd).
	var made0 := int(collapse.groups_let_go)
	var plate := BrickWorld.get_plate_metres()
	var d0 := Vector3i(c.x + 6, floori(g / plate) + 24, c.y)
	terrain_edited(BrickTerrain.fill_box(d0, d0 + Vector3i(1, 2, 1), 2, true))
	var want_at := to_global(Vector3((d0.x + 1) * stud, (d0.y + 1.5) * plate, (d0.z + 1) * stud))
	var tw := Time.get_ticks_msec()
	var n0: int = collapse.pieces.pieces.size()
	while Time.get_ticks_msec() - tw < 5000 and collapse.pieces.pieces.size() <= n0:
		await get_tree().process_frame
	await _frames(2)
	var near_m := INF
	for pc in collapse.pieces.pieces:
		var mid: Vector3 = collapse.pieces.world_box(pc).get_center()
		near_m = minf(near_m, Vector2(mid.x - want_at.x, mid.z - want_at.z).length())
	print("[mine-shift] falling ground: %d let go, the nearest piece %.2f m (across) from where the block was -- %s"
			% [int(collapse.groups_let_go) - made0, near_m, "IN PLACE" if near_m < 1.5 else "DISPLACED"])
	get_tree().quit()


## -- --gate=entrance: walking into a cave mouth (Docs/TerrainVisibility.md
## A1). Surface tiles keep a 5 m skin; the caves under a mouth are the deep
## tier's, which turns on only 4.2 m under, so the sections under a mouth
## are fetched while the eye is near (TerrainDeep.prefetch). A tile with an
## entrance near spawn (TerrainStreamer.entrances); the sky's air followed
## down into it at brick steps to its deepest cell; the eye 25 m off, at the
## mouth and 3 m in (the tier still off). The tile's floor section must be
## drawn by the time the eye stands at the mouth; a picture at each place
## (mine_entrance_*.png). `-- --no-prefetch`: the same without (A/B: the
## check then fails, the pictures show what the prefetch hides).
func _run_entrance_gate() -> void:
	await _frames(60)
	set_on_foot(false)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var sec := BrickTerrain.get_deep_section_plates()
	var tile_m := 32.0 * stud
	var pre := "" if _deep.prefetch else "_noprefetch"
	for i in 600:
		if _streamer.entrances.size() >= 3:
			break
		await get_tree().process_frame
	var e := _eye()
	var tiles: Array = _streamer.entrances.keys()
	tiles.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (Vector2(a) + Vector2(0.5, 0.5)).distance_squared_to(Vector2(e.x, e.z) / tile_m) \
				< (Vector2(b) + Vector2(0.5, 0.5)).distance_squared_to(Vector2(e.x, e.z) / tile_m))
	var at := func(c: Vector3i) -> Vector3:
		return Vector3((c.x + 0.5) * stud, (c.y * 3 + 1.5) * plate, (c.z + 0.5) * stud)
	var under := func(c: Vector3i) -> float:
		return BrickTerrain.generated_plate(c.x, c.z) * plate - (c.y * 3) * plate
	# The mouth: the first cell of the path with rock over it (a roof within
	# 4 bricks) -- a cave, not a pit open to the sky -- less than 3 m under
	# its column's generated top, so the tier is still off there.
	var roofed := func(c: Vector3i) -> bool:
		for dy in range(1, 5):
			if BrickTerrain.solid_at(c.x, (c.y + dy) * 3 + 1, c.z) != 0:
				return true
		return false
	var path: Array[Vector3i] = []
	var tile := Vector2i.ZERO
	var mouth := -1
	for t: Vector2i in tiles.slice(0, 24):
		var p := _mouth_path(t, int(_streamer.entrances[t]))
		for i in p.size():
			if roofed.call(p[i]):
				if under.call(p[i]) < 3.0 and p.size() - i >= 8:
					mouth = i
				break
		if mouth >= 0:
			path = p
			tile = t
			break
	if mouth < 0:
		print("[mine-entrance] no roofed cave mouth in %d of %d entrance tiles: SKIPPED" % [mini(24, tiles.size()), tiles.size()])
		get_tree().quit()
		return
	var floor_p := int(_streamer.entrances[tile])
	var key := Vector3i(tile.x, floori(float(floor_p - 1) / sec), tile.y)
	# In: 3 m down the path from the mouth (or its end).
	var inside := mouth
	while inside < path.size() - 1 and path[mouth].y - path[inside].y < 7:
		inside += 1
	var m0: Vector3 = at.call(path[mouth])
	var ahead: Vector3 = at.call(path[mini(mouth + 6, path.size() - 1)])
	var flat := Vector3(ahead.x - m0.x, 0.0, ahead.z - m0.z)
	if flat.length() < 0.1:
		flat = Vector3(1, 0, 0)
	flat = flat.normalized()
	print("[mine-entrance] tile %s (floor plate %d, section %s): path of %d bricks, mouth at %s, %.1f m deep at its end; %d of %d built tiles have an entrance"
			% [tile, floor_p, key, path.size(), path[mouth], under.call(path[-1]), _streamer.entrances.size(),
			_streamer.tile_count()])
	# 25 m off, back from the mouth, eye height over the ground.
	var off := m0 - flat * 25.0
	off.y = BrickTerrain.surface_plate(floori(off.x / stud), floori(off.z / stud)) * plate + 1.7
	set_on_foot(false)
	_fly_to(off, flat)
	walker.pitch = -0.1
	var waited := 0
	for f in 900:
		await get_tree().process_frame
		waited += 1
		if _deep._secs.has(key) and _deep._tasks.is_empty():
			break
	await _frames(20)
	await _shot(UserPaths.DEV + "mine_entrance_far%s.png" % pre)
	print("[mine-entrance] 25 m off: floor section %s after %d frames; tier %s, %d sections drawn, %d prefetched"
			% ["drawn" if _deep._secs.has(key) else "NOT drawn", waited, "on" if _deep.active else "off",
			_deep._secs.size(), _deep.prefetched])
	# At the mouth, then in it, looking along the path. The check is at the
	# mouth: in it the tier may be on, and then it loads them anyway.
	var ok := false
	for step in [["mouth", mouth, 6], ["in", inside, 8]]:
		var c0: Vector3 = at.call(path[int(step[1])])
		var c1: Vector3 = at.call(path[mini(int(step[1]) + int(step[2]), path.size() - 1)])
		var eye := c0 + Vector3(0, 0.6, 0) - flat * (2.0 if step[0] == "mouth" else 0.0)
		var look := c1 - eye
		var h := Vector3(look.x, 0, look.z)
		set_on_foot(false)
		_fly_to(eye, h.normalized() if h.length() > 0.1 else flat)
		walker.pitch = clampf(atan2(look.y, maxf(h.length(), 0.1)), -1.2, 0.3)
		await _frames(20)
		await _shot(UserPaths.DEV + "mine_entrance_%s%s.png" % [step[0], pre])
		var luma: float = await _mean_luma()
		if step[0] == "mouth":
			ok = _deep._secs.has(key)
		print("[mine-entrance] %s (%.1f m under): floor section %s, tier %s, %d sections drawn, picture mean %.3f"
				% [step[0], under.call(path[int(step[1])]), "drawn" if _deep._secs.has(key) else "NOT drawn",
				"on" if _deep.active else "off", _deep._secs.size(), luma])
	print("[mine-entrance] %s: the floor section under the mouth is %s when the eye reaches it (prefetch %s)"
			% ["PASS" if ok else "FAIL", "drawn" if ok else "not drawn", "on" if _deep.prefetch else "off"])
	get_tree().quit()


## From the sky down into tile t's caves, at brick steps: air over the ground
## (a brick's sheet over each column's top) and under it, inside the tile and
## 8 studs round, down to 6 bricks under its floor. The path from the sky to
## the deepest cell reached that is 2 bricks or more under its column's top.
func _mouth_path(t: Vector2i, floor_p: int) -> Array[Vector3i]:
	var x0 := t.x * 32 - 8
	var z0 := t.y * 32 - 8
	var lo_b := floori(float(floor_p) / 3.0) - 6
	var tops := {}
	var top_of := func(x: int, z: int) -> int:
		var k := Vector2i(x, z)
		if not tops.has(k):
			tops[k] = floori(float(BrickTerrain.surface_plate(x, z)) / 3.0)
		return tops[k]
	var from := {}
	var queue: Array[Vector3i] = []
	for z in range(z0, z0 + 48):
		for x in range(x0, x0 + 48):
			@warning_ignore("confusable_local_declaration")
			var c := Vector3i(x, int(top_of.call(x, z)) + 1, z)
			from[c] = c
			queue.append(c)
	var best := Vector3i(0, 1 << 30, 0)
	var head := 0
	while head < queue.size() and queue.size() < 60000:
		@warning_ignore("confusable_local_declaration")
		var c := queue[head]
		head += 1
		if c.y < int(top_of.call(c.x, c.z)) - 1 and c.y < best.y:
			best = c
		for d in [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1), Vector3i(0, -1, 0), Vector3i(0, 1, 0)]:
			var n: Vector3i = c + d
			if from.has(n) or n.x < x0 or n.z < z0 or n.x >= x0 + 48 or n.z >= z0 + 48 or n.y < lo_b:
				continue
			if n.y > int(top_of.call(n.x, n.z)) + 1:
				continue
			if BrickTerrain.solid_at(n.x, n.y * 3 + 1, n.z) != 0:
				continue
			from[n] = c
			queue.append(n)
	var out: Array[Vector3i] = []
	if best.y == 1 << 30:
		return out
	var c := best
	while from[c] != c:
		out.push_front(c)
		c = from[c]
	out.push_front(c)
	return out


## -- --gate=deep: the deep tier (Docs/MineWorld.md 16). A reachable cave
## well under a surface tile's floor (its floor inside a section's collider),
## flown into: the sections load round the eye, the frames while they do,
## the pawn lands and stands. Then a cave that crosses a tile's floor, looked
## at across the boundary, for seams.
func _run_deep_gate() -> void:
	await _frames(30)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var sec := BrickTerrain.get_deep_section_plates()
	var e := _eye()
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var found := Vector3.INF
	var cross := Vector3.INF
	var tops := {}
	for r in range(0, 600, 6):
		for k in 8:
			var a := TAU * k / 8.0 + r * 0.37
			var x := c0.x + int(r * cos(a))
			var z := c0.y + int(r * sin(a))
			var t := Vector2i(floori(float(x) / 32.0), floori(float(z) / 32.0))
			if not tops.has(t):
				tops[t] = BrickTerrain.deep_top(t.x, t.y)
			var floor_p: int = tops[t]
			if cross == Vector3.INF and BrickTerrain.solid_at(x, floor_p, z) == 0 					and BrickTerrain.solid_at(x, floor_p - 1, z) == 0 and BrickTerrain.solid_at(x, floor_p - 6, z) == 0:
				cross = Vector3((x + 0.5) * stud, floor_p * plate, (z + 0.5) * stud)
			if found != Vector3.INF:
				continue
			# A room at least 3 m tall, 20 m or more under the floor.
			var yp := floor_p - 140
			while yp > floor_p - 500 and BrickTerrain.solid_at(x, yp, z) != 0:
				yp -= 1
			var air := 0
			while yp > floor_p - 520 and BrickTerrain.solid_at(x, yp, z) == 0:
				yp -= 1
				air += 1
			if air < 22 or yp <= BrickTerrain.get_bedrock_plate():
				continue
			# A floor, not a ledge: the same top over 5 x 5 studs, and two
			# bricks thick: _deep_lava digs one beside it, and a slab one brick
			# thick came down with the walker on it.
			var flat := true
			for dz in range(-2, 3):
				for dx in range(-2, 3):
					if BrickTerrain.solid_at(x + dx, yp, z + dz) == 0 \
							or BrickTerrain.solid_at(x + dx, yp - 3, z + dz) == 0 \
							or BrickTerrain.solid_at(x + dx, yp + 1, z + dz) != 0 							or BrickTerrain.solid_at(x + dx, yp + 14, z + dz) != 0:
						flat = false
			if not flat:
				continue
			var s: Dictionary = BrickTerrain.build_section(t.x, floori(float(yp) / sec), t.y)
			var boxes: PackedFloat32Array = s.get("boxes", PackedFloat32Array())
			var pt := Vector3((x - t.x * 32 + 0.5) * stud, (yp + 1) * plate - 0.03, (z - t.y * 32 + 0.5) * stud)
			for o in range(0, boxes.size(), 6):
				if absf(pt.x - boxes[o]) <= boxes[o + 3] * 0.5 and absf(pt.y - boxes[o + 1]) <= boxes[o + 4] * 0.5 						and absf(pt.z - boxes[o + 2]) <= boxes[o + 5] * 0.5:
					found = Vector3((x + 0.5) * stud, (yp + 1) * plate, (z + 0.5) * stud)
					break
		if found != Vector3.INF and cross != Vector3.INF:
			break
	if found == Vector3.INF:
		print("[mine-deep] no reachable deep cave within 600 studs: SKIPPED")
		get_tree().quit()
		return
	set_on_foot(false)
	_fly_to(found + Vector3(0, 1.2, 0), Vector3(1, 0, 0.3).normalized())
	walker.pitch = -0.25
	var worst := 0.0
	var slow := 0
	var frames := 0
	for f in 600:
		var f0 := Time.get_ticks_usec()
		await get_tree().process_frame
		var ms := float(Time.get_ticks_usec() - f0) / 1000.0
		frames += 1
		if f > 2:
			worst = maxf(worst, ms)
			if ms > 33.0:
				slow += 1
		if f > 60 and _deep._tasks.is_empty() and _deep._collide_pending.is_empty():
			break
	print("[mine-deep] in a cave %.0f m under the surface (%.0f m under the sea line): %s; loaded in %d frames, worst %.0f ms, %d over 33 ms"
			% [_ground_m(floori(found.x / stud), floori(found.z / stud)) - found.y,
			float(BrickTerrain.get_gen_params()["sea_m"]) - found.y, _deep.report(), frames, worst, slow])
	await _shot(UserPaths.DEV + "mine_deep_cave.png")
	var luma: float = await _mean_luma()
	print("[mine-deep] light in the cave: picture mean %.3f, eye's sky light %.1f, eye brightness %.3f, ambient %.3f, sun %.3f, sky %.3f, exposure %.2f"
			% [luma, _eye_sky, _cave_light, _rig.env.ambient_light_energy, _rig.sun.light_energy,
			_rig.sky_mat.sky_energy_multiplier, _rig.exposure])
	await _deep_lava(found, luma)
	if "--light-sweep" in OS.get_cmdline_user_args():
		# What lights the cave: each in turn off.
		var env := _rig.env
		var res := []
		_hud_layer.visible = false
		view.rig.visible = false
		await _frames(8)
		res.append("no HUD/gun %.3f" % await _mean_luma())
		for k in ["ssil_enabled", "sdfgi_enabled", "ssao_enabled", "glow_enabled", "fog_enabled", "volumetric_fog_enabled"]:
			var was = env.get(k)
			env.set(k, false)
			await _frames(30)
			res.append("%s(was %s) off %.3f" % [k, was, await _mean_luma()])
			env.set(k, was)
		var rs = env.reflected_light_source
		# On, whatever the eye's rule left them: does the ground's AO keep
		# the sky's reflections off the cave's walls by itself?
		env.reflected_light_source = Environment.REFLECTION_SOURCE_BG
		await _frames(20)
		res.append("reflections on %.3f" % await _mean_luma())
		env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		await _frames(20)
		res.append("reflections off %.3f" % await _mean_luma())
		env.reflected_light_source = rs
		var hold := _rig.hold_exposure
		_rig.hold_exposure = true
		_rig.attributes.exposure_multiplier = 1.0
		await _frames(10)
		res.append("exposure 1 %.3f" % await _mean_luma())
		env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		await _frames(10)
		res.append("+ no reflections %.3f" % await _mean_luma())
		var amb := env.ambient_light_source
		var sun_was := _rig.sun.visible
		env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
		await _frames(10)
		res.append("+ no ambient %.3f" % await _mean_luma())
		_rig.sun.visible = false
		await _frames(10)
		res.append("+ no sun %.3f" % await _mean_luma())
		var lights := []
		for l in get_tree().root.find_children("*", "Light3D", true, false):
			if (l as Light3D).visible and l != _rig.sun:
				lights.append("%s(%s)" % [l.name, l.get_class()])
				(l as Light3D).visible = false
		await _frames(10)
		res.append("+ no other lights %.3f [%s]" % [await _mean_luma(), ", ".join(lights.slice(0, 6))])
		_rig.hold_exposure = hold
		env.ambient_light_source = amb
		_rig.sun.visible = sun_was
		print("[mine-deep] light sweep (gi level %s): %s" % [LightRig.gi_level, ", ".join(res)])
		_hud_layer.visible = true
	# What is under the landing spot, in the physics space.
	var under := to_global(found)
	var q := PhysicsRayQueryParameters3D.create(under + Vector3(0, 1.0, 0), under - Vector3(0, 3.0, 0), Layers.WORLD)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var key := TerrainDeep.section_of(found + Vector3(0, -0.05, 0))
	var st = _deep._secs.get(key)
	print("[mine-deep] under the landing spot: hit %s; its section %s drawn %s, collision done %s, %d boxes"
			% [hit.get("position", "nothing"), key, st != null,
			st != null and bool(st._collision_done), int((st._data.boxes as PackedFloat32Array).size() / 6.0) if st != null else 0])
	var wat := to_local(walker.global_position)
	set_on_foot(true)
	var t_land := to_local(pawn.feet())
	var low := INF
	for f in 200:
		await get_tree().physics_frame
		var fp := to_local(pawn.feet())
		low = minf(low, fp.y)
	var t1 := to_local(pawn.feet())
	print("[mine-deep] walker at %s, pawn put at %s, ended at %s, floor %s" % [wat, t_land, t1, found])
	print("[mine-deep] landed: feet %.2f m over the floor after 200 ticks (lowest %.2f) -- %s"
			% [t1.y - found.y, low - found.y, "STANDING" if absf(t1.y - found.y) < 0.6 and low > found.y - 1.0
			else ("SWIMMING (a flooded cave)" if low > found.y - 0.1 and float(water.surface_at(found + Vector3(0, 0.5, 0))) > found.y + 1.0
			else "FELL")])
	if cross != Vector3.INF:
		set_on_foot(false)
		_fly_to(cross + Vector3(-3.0, -1.0, -3.0), Vector3(1, 0, 1).normalized())
		walker.pitch = 0.35
		await _frames(240)
		print("[mine-deep] a cave across a tile's floor at %s: %s" % [cross, _deep.report()])
		await _shot(UserPaths.DEV + "mine_deep_seam.png")
	get_tree().quit()


## --gate=deep's lava (Docs/MineWorld.md 18): a pit of lava dug in the cave's
## floor ahead of the eye, its BLOCK LIGHT on the walls once the tiles round
## it are baked again; then the same with the water's per-tile lava lights
## hidden (do they still add anything?) and with the block light off.
func _deep_lava(found: Vector3, dark_luma: float) -> void:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var fx := floori(found.x / stud) + 5
	var fz := floori(found.z / stud) + 1
	var b := floori(float(roundi(found.y / plate) - 1) / 3.0)
	var r: Dictionary = BrickTerrain.fill_box(Vector3i(fx - 1, b * 3, fz - 1), Vector3i(fx + 1, b * 3 + 2, fz + 1), 0, false)
	terrain_edited(r)
	water.manual = true
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			BrickFluid.place(Vector3i(fx + dx, b, fz + dz), 2, 0, 3)
	water.step(1)
	var lava_n := int(BrickFluid.stats().get("lava_cells", 0))
	var relit0 := lava_relit_tiles
	for f in 400:
		await get_tree().process_frame
		if f > 90 and _lava_relight.is_empty() and _deep._tasks.is_empty() and _deep._dirty.is_empty() \
				and _deep._stale.is_empty():
			break
	await _frames(10)
	await _shot(UserPaths.DEV + "mine_deep_lava.png")
	var lit: float = await _mean_luma()
	_gpu_hide(water._lights.values())
	await _frames(4)
	await _shot(UserPaths.DEV + "mine_deep_lava_nolights.png")
	var no_omni: float = await _mean_luma()
	_gpu_back()
	_mat.set_shader_parameter("block_light_energy", 0.0)
	_mat.set_shader_parameter("block_light_ao", 0.0)
	await _frames(4)
	var no_block: float = await _mean_luma()
	_mat.set_shader_parameter("block_light_energy", 1.0)
	_mat.set_shader_parameter("block_light_ao", 0.5)
	await _frames(4)
	print("[mine-deep] lava in the cave: %d lava cells, %d tiles relit; picture mean %.3f (dark %.3f), lava lights hidden %.3f, block light off %.3f; %d lava lights"
			% [lava_n, lava_relit_tiles - relit0, lit, dark_luma, no_omni, no_block, water.lava_lights()])
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			BrickFluid.remove(Vector3i(fx + dx, b, fz + dz), -1)
	water.step(1)
	water.manual = false


## -- --gate=handover (Docs/MineWorld.md 20): what the ground draws and what
## leaves it change in the SAME frame. After every drawn frame
## (RenderingServer.frame_post_draw) it notes which tiles are the ones from
## before an edit and whether what fell is out:
##   1. a shot breaks a top brick that crosses a tile edge: frames with one
##      tile swapped and the other not are frames where half the brick (and
##      its studs) is drawn -- the stud flash;
##   2. a floating dirt block across a tile edge falls as a piece, and a sand
##      column pair as columns: a frame with the tiles swapped and nothing out
##      is a gap (the flash as it starts to fall); one with it out and a tile
##      not swapped draws it twice.
## Pictures of the frames round each change go to user://dev/handover/.
func _run_handover_gate() -> void:
	await _frames(30)
	var dev := UserPaths.DEV.path_join("handover/")
	DirAccess.make_dir_recursive_absolute(dev)
	var fails := 0
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var tile := BrickTerrain.get_tile_studs()
	_time = 0.42
	set_on_foot(false)
	# Pictures of the ground, not of the gun, the readout or a tree.
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	if _trees != null:
		_trees.visible = false
	var e := _eye()
	var edge_x := (floori(e.x / stud / tile) + 1) * tile
	var ez := floori(e.z / stud)
	var tile_of := func(x: int, z: int) -> Vector2i:
		return Vector2i(floori(float(x) / tile), floori(float(z) / tile))
	# 1. A top brick across the tile edge.
	var target := {}
	for dz in range(0, 40):
		for sgn in [1, -1]:
			var z: int = ez + dz * sgn
			var x0 := edge_x - 1
			var top := BrickTerrain.surface_plate(x0, z)
			var p := Vector3((x0 + 0.5) * stud, (top + 1) * plate - 0.03, (z + 0.5) * stud)
			var found: Dictionary = BrickTerrain.find_brick(p, Vector3.UP)
			var found_runs: PackedInt32Array = found.get("runs", PackedInt32Array())
			var lo_x := 1 << 30
			var hi_x := -(1 << 30)
			for i in range(0, found_runs.size(), 4):
				lo_x = mini(lo_x, found_runs[i])
				hi_x = maxi(hi_x, found_runs[i])
			if not found_runs.is_empty() and lo_x < edge_x and hi_x >= edge_x:
				target = {"p": p, "z": z, "top": top, "runs": found_runs}
				break
		if not target.is_empty():
			break
	if target.is_empty():
		print("[handover] FAIL  no top brick across a tile edge near x=%d" % edge_x)
		get_tree().quit()
		return
	var tz: int = target.z
	var aim := Vector3(edge_x * stud, (int(target.top) + 1) * plate, (tz + 0.5) * stud)
	await _aim_eye(aim + Vector3(0.3, 1.5, -1.6), aim)
	await _frames(120)
	_streamer.settle(Vector2(aim.x, aim.z))
	await _frames(20)
	var runs: PackedInt32Array = target.runs
	var tiles := {}
	for i in range(0, runs.size(), 4):
		tiles[tile_of.call(runs[i], runs[i + 1])] = true
	var old := {}
	var old_gen := {}
	for c in tiles:
		old[c] = _streamer._tiles.get(c)
		# A refresh in place keeps the node: swapped = drawn at a newer
		# generation (Docs/HandoffEditCells.md 5b).
		old_gen[c] = int(_streamer.drawn_gen.get(c, -1))
	var on_screen := _eye_camera().unproject_position(to_global(aim))
	print("[handover] the brick is at %.0f, %.0f on screen when shot" % [on_screen.x, on_screen.y])
	_mine(target.p, Vector3.DOWN, null)
	var seq: Array[int] = []
	var flash := 0
	var shots := 0
	var last := 0
	for f in 90:
		await RenderingServer.frame_post_draw
		var n := 0
		for c in tiles:
			if _streamer._tiles.get(c) != old[c] or int(_streamer.drawn_gen.get(c, -1)) != int(old_gen[c]):
				n += 1
		seq.append(n)
		if n > 0 and n < tiles.size():
			flash += 1
		# Pictures for a look only: 2026-11-22 these never showed the hole a
		# break leaves (the game does), so the check is the swap count above
		# and the cells below, not the pictures.
		if shots < 14:
			_shot(dev + "break_f%02d_%dof%d.png" % [f, n, tiles.size()])
			shots += 1
		last = n
		if n == tiles.size() and f > 4 and seq[f - 4] == n:
			break
	# And the brick really went: a swap of tiles still holding it is no break.
	var left := 0
	for i in range(0, runs.size(), 4):
		for yp in range(runs[i + 2], runs[i + 3] + 1):
			if BrickTerrain.solid_at(runs[i], yp, runs[i + 1]) != 0:
				left += 1
	var ok := flash == 0 and last == tiles.size() and left == 0
	print("[handover] %s  a brick across a tile edge (%d tiles) leaves in one frame: %d frame(s) half swapped, %d cell(s) of it left; swapped per frame %s" % [
			"ok  " if ok else "FAIL", tiles.size(), flash, left, seq])
	fails += 0 if ok else 1
	# 2. A floating dirt block, then sand, across the edge, over the ground.
	var hi_top := -(1 << 30)
	for dz in range(-1, 3):
		for dx in range(-2, 2):
			hi_top = maxi(hi_top, BrickTerrain.surface_plate(edge_x + dx, tz + 8 + dz))
	var b := (floori(float(hi_top + 1) / 3.0) + 3) * 3
	var aim2 := Vector3(edge_x * stud, b * plate, (tz + 8.5) * stud)
	await _aim_eye(aim2 + Vector3(0.4, 0.6, -3.2), aim2 + Vector3(0, -0.6, 0))
	await _frames(60)
	# Each twice: let fall as it is placed, then standing and drawn first (the
	# collapse held off), as ground dug under is.
	for kase in ["piece", "sand", "piece, standing", "sand, standing"]:
		var kind: String = kase.get_slice(",", 0)
		var p0: int = collapse.pieces.pieces.size()
		var mat := 2 if kind == "piece" else 3
		var lo := Vector3i(edge_x - 1, b, tz + 8)
		var hi := lo + (Vector3i(1, 2, 1) if kind == "piece" else Vector3i(1, 8, 0))
		# ON SCREEN: a spot on its near face, as it was with nothing there. Once
		# it is drawn, no frame till it has been out for two may show that again
		# (the sand blinked out in the frame it was let go, the counts all right).
		var px := Vector2i(_eye_camera().unproject_position(to_global(Vector3((lo.x + 0.5) * stud,
				(lo.y + hi.y + 1) * 0.5 * plate, lo.z * stud))))
		await RenderingServer.frame_post_draw
		var bare := _pixels(px)
		var seen := ""
		var out_for := 0
		if "standing" in kase:
			collapse.process_mode = Node.PROCESS_MODE_DISABLED
		terrain_edited(BrickTerrain.fill_box(lo, hi, mat, true))
		if "standing" in kase:
			await _frames(40)
			collapse.process_mode = Node.PROCESS_MODE_INHERIT
		var entry: Dictionary = {}
		var rect_tiles := {}
		var gap := 0
		var twice := 0
		var seen_out := false
		var trace: Array[String] = []
		var shots2 := 0
		var prev := ""
		for f in 400:
			await RenderingServer.frame_post_draw
			if out_for < 2:
				var now := _pixels(px)
				var off := maxf(absf(now.r - bare.r), maxf(absf(now.g - bare.g), absf(now.b - bare.b)))
				seen += "#" if off > 0.06 else "."
			if entry.is_empty():
				for w in collapse._waiting:
					if w.kind == kind:
						entry = w
				if entry.is_empty():
					continue
				var r: Rect2i = entry.rect
				for c in _streamer._tiles:
					if r.has_point(c):
						rect_tiles[c] = true
			# Swapped: drawn from a bake that knew the clear. One from before it
			# (the placing's own) still draws what falls, and is no swap.
			var n := 0
			for c in rect_tiles:
				if int(_streamer.drawn_epoch.get(c, -1)) >= int(entry.epoch):
					n += 1
			var out: bool = (collapse.pieces.pieces.size() > p0) if kind == "piece" \
					else not collapse._sand.is_empty()
			var all := n == rect_tiles.size()
			# Once out, sand lands and is ground again: only frames before.
			if not out and n > 0 and not seen_out:
				gap += 1
			seen_out = seen_out or out
			out_for += 1 if seen_out else 0
			if out and not all:
				twice += 1
			var st := "%d/%d%s" % [n, rect_tiles.size(), "+out" if out else ""]
			if st != prev:
				trace.append("f%d %s" % [f, st])
				prev = st
			if shots2 < 16:
				_shot(dev + "%s_f%03d_%s.png" % [kase.replace(", ", "_"), f, st.replace("/", "of").replace("+", "_")])
				shots2 += 1
			if out and all and shots2 >= 16:
				break
		ok = not entry.is_empty() and gap == 0 and twice == 0
		print("[handover] %s  falling %s: %d gap frame(s) (ground swapped, nothing out), %d drawn twice; %s" % [
				"ok  " if ok else "FAIL", kase, gap, twice, ", ".join(trace)])
		fails += 0 if ok else 1
		ok = "#" in seen and not "." in seen.substr(seen.find("#"))
		print("[handover] %s  falling %s: once drawn, on screen every frame till it falls (%s; # drawn)" % [
				"ok  " if ok else "FAIL", kase, seen])
		fails += 0 if ok else 1
		await _collapse_quiet(300)
		await _frames(30)
	fails += await _handover_deep(dev)
	print("[handover] %s (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit()


## 3. A BLOCK FALLING IN A DEEP CAVE (Docs/HandoffEditCells.md 7): the deep
## tier's sections hold for the piece as tiles do (hold_box / ready_box) and,
## with terrain_deep.in_place, take their refresh on the node drawn. Frame by
## frame by drawn generation: no frame with a section swapped and nothing
## out (a gap: the block gone), none with the piece out and a section not yet
## swapped (the block drawn twice). Returns the failures.
func _handover_deep(dev: String) -> int:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var tile := BrickTerrain.get_tile_studs()
	var sec := BrickTerrain.get_deep_section_plates()
	var e := _eye()
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	# A cave in the deep tier: a column whose air (24 plates or more) is under
	# its tile's floor, with room round a 2 x 2 block three courses over its
	# floor (nothing touching it, so it falls).
	var found := {}
	for r in range(0, 320, 3):
		for k in 8:
			var a := TAU * k / 8.0 + r * 0.37
			var cx := c0.x + int(r * cos(a))
			var cz := c0.y + int(r * sin(a))
			var t := Vector2i(floori(float(cx) / tile), floori(float(cz) / tile))
			var top := BrickTerrain.deep_top(t.x, t.y)
			var yp := top - 4
			var ylo := top - 2 * sec
			while yp > ylo and BrickTerrain.solid_at(cx, yp, cz) != 0:
				yp -= 1
			var yhi := yp
			while yp > ylo and BrickTerrain.solid_at(cx, yp, cz) == 0:
				yp -= 1
			if yp <= ylo or yhi - yp < 24:
				continue
			var band := (floori(float(yp + 1) / 3.0) + 3) * 3
			var room := true
			for dz in range(-1, 3):
				for dx in range(-1, 3):
					for py in range(band - 1, band + 7):
						if BrickTerrain.solid_at(cx + dx, py, cz + dz) != 0:
							room = false
			if not room or band + 12 > yhi:
				continue
			found = {"x": cx, "z": cz, "floor": yp, "b": band}
			break
		if not found.is_empty():
			break
	if found.is_empty():
		print("[handover] no deep cave with room near the eye: deep case SKIPPED")
		return 0
	var x: int = found.x
	var z: int = found.z
	var b: int = found.b
	var aim := Vector3((x + 1) * stud, (b + 3) * plate, (z + 1) * stud)
	# The eye over it in the cave (the deep tier loads underground only).
	await _aim_eye(Vector3((x + 1) * stud, (b + 12) * plate, (z - 0.5) * stud), aim)
	for f in 600:
		await get_tree().process_frame
		if f > 90 and _deep.active and _deep._tasks.is_empty() and _deep._collide_pending.is_empty() \
				and _deep._swaps.is_empty():
			break
	var lo := Vector3i(x, b, z)
	var hi := lo + Vector3i(1, 5, 1)
	var keys := {}
	var gens := {}
	for k in _deep._box_keys(lo, hi):
		if _deep._secs.get(k) != null:
			keys[k] = true
			gens[k] = int(_deep.drawn_gen.get(k, -1))
	if keys.is_empty():
		print("[handover] FAIL  falling block in a deep cave: no section drawn over it at %s (%s)" % [lo, _deep.report()])
		return 1
	var p0: int = collapse.pieces.pieces.size()
	terrain_edited(BrickTerrain.fill_box(lo, hi, 2, true))
	var placed := 0
	for i in 2:
		for j in 2:
			for py in range(b, b + 6):
				placed += 1 if BrickTerrain.solid_at(x + i, py, z + j) != 0 else 0
	# The block drawn first (its own refresh swapped), then let fall: the
	# collapse survey runs from the edit; count from the placing's swap on.
	var gap := 0
	var twice := 0
	var seen_out := false
	var trace: Array[String] = []
	var prev := ""
	var shots := 0
	var base := gens.duplicate()
	var placed_drawn := false
	for f in 400:
		await RenderingServer.frame_post_draw
		var out: bool = collapse.pieces.pieces.size() > p0
		if not placed_drawn:
			# The placing's own refresh: every section drawn at a newer
			# generation, or the piece already out (placed and loosed in one
			# batch).
			var all_new := true
			for k in keys:
				if int(_deep.drawn_gen.get(k, -1)) == int(gens[k]):
					all_new = false
			if all_new or out:
				placed_drawn = true
				for k in keys:
					base[k] = int(_deep.drawn_gen.get(k, -1)) if not out else int(gens[k])
			else:
				continue
		var n := 0
		for k in keys:
			if int(_deep.drawn_gen.get(k, -1)) != int(base[k]):
				n += 1
		if not out and n > 0 and not seen_out:
			gap += 1
		seen_out = seen_out or out
		if out and n < keys.size():
			twice += 1
		var st := "%d/%d%s" % [n, keys.size(), "+out" if out else ""]
		if st != prev:
			trace.append("f%d %s" % [f, st])
			prev = st
		if shots < 16:
			_shot(dev + "deep_f%03d_%s.png" % [f, st.replace("/", "of").replace("+", "_")])
			shots += 1
		if out and n == keys.size() and shots >= 16:
			break
	var left := 0
	for i in 2:
		for j in 2:
			for py in range(b, b + 6):
				left += 1 if BrickTerrain.solid_at(x + i, py, z + j) != 0 else 0
	var ok := placed > 0 and seen_out and gap == 0 and twice == 0 and left == 0
	print("[handover] %s  falling block in a deep cave at %s (%d sections, in place %s): %d gap frame(s), %d drawn twice, %d of %d cells left; %s; %s" % [
			"ok  " if ok else "FAIL", lo, keys.size(), "on" if _deep.in_place else "off", gap, twice, left, placed,
			", ".join(trace), _deep.report()])
	await _collapse_quiet(300)
	await _cave_shot_frames()
	return 0 if ok else 1


## CAVE SHOTS (a report, Docs/HandoffEditCells.md 7): from the eye in the
## cave, a brick of the wall a shot every 8 frames round the eye, cleared as
## a shot clears it; frames from the shot until every section it named is
## drawn at the edit's generation (checked before each frame is drawn: 0 =
## the shot's own frame), and the sections' bake times.
func _cave_shot_frames() -> void:
	var frames: Array[int] = []
	var named: Array[int] = []
	var bake0 := _deep.bake_ms_sum
	var bakes0 := _deep.bakes_landed
	for i in 16:
		var a := TAU * float(i) / 16.0
		var dir := Vector3(cos(a), -0.25, sin(a)).normalized()
		var hit: Dictionary = BrickTerrain.ray_cell(_eye(), dir, 10.0)
		if not hit.has("cell"):
			continue
		var found: Dictionary = BrickTerrain.find_brick_cell(hit.cell)
		var runs: PackedInt32Array = found.get("runs", PackedInt32Array())
		if runs.is_empty():
			continue
		var res: Dictionary = BrickTerrain.clear_runs(runs)
		if int(res.get("removed", 0)) == 0:
			continue
		var shot_f := Engine.get_process_frames()
		terrain_edited(res)
		var want := {}
		for k in _deep._box_keys(res.box_lo, res.box_hi):
			if _deep._secs.get(k) != null:
				want[k] = int(_deep._gen.get(k, 0))
		var f := 0
		while f < 120:
			await RenderingServer.frame_pre_draw
			var all := true
			for k in want:
				if int(_deep.drawn_gen.get(k, -1)) < int(want[k]):
					all = false
			if all:
				break
			await get_tree().process_frame
			f += 1
		frames.append(f)
		named.append(want.size())
		if f >= 3:
			var trail: Array[String] = []
			for k in want:
				var t: Array = _deep.trace.get(k, [-1, -1, -1])
				trail.append("%s start %+d land %+d drawn %+d stale-at %+d" % [k, int(t[0]) - shot_f, int(t[1]) - shot_f, int(t[2]) - shot_f,
						int(_deep.stale_trace.get(k, -100000)) - shot_f])
			print("[handover]    cave shot %d, %d frames: %s" % [frames.size(), f, "; ".join(trail)])
		await _frames(8)
	var n := maxi(frames.size(), 1)
	var sum := 0
	var worst := 0
	for f in frames:
		sum += f
		worst = maxi(worst, f)
	var landed := maxi(_deep.bakes_landed - bakes0, 1)
	print("[handover] cave shots (in place %s, started at the edit %s, section regions %d): %d shots, hole drawn %.2f frames after the shot on average, worst %d; per shot %s, sections named %s; section bakes %.1f ms mean (%d landed), worst %.1f; deep tier %s" % [
			"on" if _deep.in_place else "off", "on" if _deep.start_at_edit else "off", BrickTerrain.get_section_region(),
			frames.size(), float(sum) / n, worst,
			frames, named, (_deep.bake_ms_sum - bake0) / landed, _deep.bakes_landed - bakes0, _deep.bake_ms_worst,
			_deep.report()])
	for sb in _deep.slow_bakes:
		print("[handover]    slow section bake: " + sb)

## The eye at `from` (terrain frame) looking at `at`: placed, then moved by
## however far the eye landed from `from` (the walker's eye is not a fixed
## height over the feet it is placed by), and the pitch set from where the eye
## really is. Prints where `at` falls on the screen, so a gate's pictures can
## be trusted to show it.
func _aim_eye(from: Vector3, at: Vector3) -> void:
	var facing := ((at - from) * Vector3(1, 0, 1)).normalized()
	_fly_to(from - Vector3(0, 1.6, 0), facing)
	await _frames(2)
	_fly_to(from - Vector3(0, 1.6, 0) - (_eye() - from), facing)
	await _frames(2)
	var e := _eye()
	var d := at - e
	walker.pitch = atan2(d.y, Vector2(d.x, d.z).length())
	await _frames(2)
	var c := _eye_camera()
	var px := c.unproject_position(to_global(at))
	var size := get_viewport().get_visible_rect().size
	print("[gate] eye %s off by %.2f m; aim on screen at %.0f, %.0f of %.0f x %.0f" % [
			e, (_eye() - from).length(), px.x, px.y, size.x, size.y])


## -- --gate=cave: only the cave landing (below).
func _run_collapse_gate() -> void:
	await _frames(30)
	await _gate_collapse()
	get_tree().quit()


## The ground coming down (Docs/TerrainCollapse.md 7), built and shot where
## the camera looks: a floating dirt block falls as a piece, floating sand as
## columns that land as ground, a stone arm on a pillar stands until the
## pillar's foot is shot out, then pillar and arm fall as one piece; the
## pieces settle, are unloaded when the player flies off past the detail
## tiles and come back, and are saved and loaded with the world.
func _gate_collapse() -> void:
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	var fails := 0
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	_time = 0.42
	set_on_foot(false)
	var e := _eye()
	var o := Vector2i(floori(e.x / stud) + 14, floori(e.z / stud))
	var top := func(x: int, z: int) -> int:
		var yp := BrickTerrain.surface_plate(x, z) + 30
		while yp > -600 and BrickTerrain.solid_at(x, yp, z) == 0:
			yp -= 1
		return yp
	var t_max := -(1 << 30)
	for dz in range(-2, 4):
		for dx in range(-2, 16):
			t_max = maxi(t_max, int(top.call(o.x + dx, o.y + dz)))
	# Whole bricks, a course over the highest ground there.
	var b := (floori(float(t_max + 1) / 3.0) + 1) * 3
	var put := func(lo: Vector3i, hi: Vector3i, mat: int) -> void:
		terrain_edited(BrickTerrain.fill_box(lo, hi, mat, true))
	# The pillar (stone, 2x2) from the ground up, 8 bricks over the base.
	for dz in 2:
		for dx in 2:
			var t: int = top.call(o.x + dx, o.y + dz)
			put.call(Vector3i(o.x + dx, t + 1, o.y + dz), Vector3i(o.x + dx, b + 23, o.y + dz), 4)
	# The arm: stone, 2 courses, 10 studs out along +X.
	put.call(Vector3i(o.x + 2, b + 18, o.y), Vector3i(o.x + 11, b + 23, o.y + 1), 4)
	_fly_to(Vector3((o.x + 6) * stud, (b + 12) * plate + 1.0, (o.y - 22) * stud), Vector3(0, 0, 1))
	walker.pitch = -0.1
	await _frames(60)
	await _collapse_quiet(240)
	var arm_cell := Vector3i(o.x + 11, b + 20, o.y)
	var stands := BrickTerrain.solid_at(arm_cell.x, arm_cell.y, arm_cell.z) == 4
	print("[mine-collapse] %s  the stone arm stands on its pillar" % ("ok  " if stands else "FAIL"))
	fails += 0 if stands else 1
	# A shot into the ground: its brick is gone, nothing is thrown (2026-11-20).
	var gx := o.x + 20
	var gz := o.y + 8
	var gtop: int = top.call(gx, gz)
	var bodies0: int = debris.bodies.size()
	var edits0 := BrickTerrain.get_edit_count()
	_mine(Vector3((gx + 0.5) * stud, (gtop + 1) * plate + 0.01, (gz + 0.5) * stud) + Vector3.DOWN * 0.03,
			Vector3.DOWN, StructuralDamage.for_shot(null))
	await _frames(20)
	var gone_ok: bool = BrickTerrain.get_edit_count() > edits0 and debris.bodies.size() == bodies0
	print("[mine-collapse] %s  a shot deletes its brick, throws none (%d plates edited, %d bodies thrown)" % [
			"ok  " if gone_ok else "FAIL", BrickTerrain.get_edit_count() - edits0, debris.bodies.size() - bodies0])
	fails += 0 if gone_ok else 1
	# A floating dirt block and a floating sand block beside it.
	var made0 := int(collapse.groups_let_go)
	var d0 := Vector3i(o.x + 4, b + 30, o.y + 6)
	put.call(d0, d0 + Vector3i(1, 2, 1), 2)
	var s0 := Vector3i(o.x + 8, b + 30, o.y + 6)
	put.call(s0, s0 + Vector3i(1, 8, 1), 3)
	await _frames(4)
	_shot(dev + "mine_collapse_0_built.png")
	var clock := FrameClock.new()
	add_child(clock)
	clock.spoil()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 6000:
		await get_tree().process_frame
		if not collapse.busy() and Time.get_ticks_msec() - t0 > 1500:
			break
	clock.spoil()
	_shot(dev + "mine_collapse_1_fell.png")
	var ok := int(collapse.groups_let_go) > made0
	print("[mine-collapse] %s  the dirt block fell as a piece (%d let go)" % ["ok  " if ok else "FAIL", int(collapse.groups_let_go) - made0])
	fails += 0 if ok else 1
	ok = collapse.columns_landed >= 4 and BrickTerrain.solid_at(s0.x, s0.y, s0.z) == 0
	var landed_at := -1
	for yp in range(s0.y, s0.y - 200, -1):
		if BrickTerrain.solid_at(s0.x, yp, s0.z) == 3:
			landed_at = yp
			break
	ok = ok and landed_at >= 0
	print("[mine-collapse] %s  the sand fell as columns and landed as sand (%d landed, sand top at %d, left %d)" % [
			"ok  " if ok else "FAIL", collapse.columns_landed, landed_at, s0.y])
	fails += 0 if ok else 1
	# The pillar's foot shot out: what a shot does, two courses of it.
	var runs := PackedInt32Array()
	for dz in 2:
		for dx in 2:
			runs.append_array([o.x + dx, o.y + dz, b, b + 5])
	var made1 := int(collapse.groups_let_go)
	var bricks1 := int(collapse.bricks_let_go)
	terrain_edited(BrickTerrain.clear_runs(runs))
	t0 = Time.get_ticks_msec()
	var shots := 0
	while Time.get_ticks_msec() - t0 < 8000:
		await get_tree().process_frame
		if shots == 0 and Time.get_ticks_msec() - t0 > 700:
			clock.spoil()
			_shot(dev + "mine_collapse_2_falling.png")
			shots = 1
		if not collapse.busy() and Time.get_ticks_msec() - t0 > 2000:
			break
	clock.spoil()
	_shot(dev + "mine_collapse_3_down.png")
	# Frames while it all fell, the screenshots' read-backs left out.
	for line in clock.report_lines():
		print("[mine-collapse] " + line)
	clock.queue_free()
	ok = int(collapse.groups_let_go) > made1 and BrickTerrain.solid_at(arm_cell.x, arm_cell.y, arm_cell.z) == 0
	print("[mine-collapse] %s  foot shot out: pillar and arm fell (%d piece(s), %d bricks)" % [
			"ok  " if ok else "FAIL", int(collapse.groups_let_go) - made1, int(collapse.bricks_let_go) - bricks1])
	fails += 0 if ok else 1
	var settled := 0
	for p in collapse.pieces.pieces:
		settled += 1 if p.settled else 0
	ok = settled == collapse.pieces.pieces.size() and settled > 0
	print("[mine-collapse] %s  every piece settled (%d of %d)" % ["ok  " if ok else "FAIL", settled, collapse.pieces.pieces.size()])
	fails += 0 if ok else 1
	print("[mine-collapse] survey worst %.1f ms (worker), apply worst %.1f ms (main)" % [
			collapse.worst_survey_ms, collapse.worst_apply_ms])
	# A blast on a piece chips it (PlanetPieces.damage, through the gun's hook).
	var alive := func() -> int:
		var n := 0
		for p in collapse.pieces.pieces:
			n += collapse.bricks.get_alive_block_count(p.chunk)
		return n
	var before: int = alive.call()
	var hit_ok := false
	for p in collapse.pieces.pieces:
		var box := collapse.pieces.world_box(p)
		var q := PhysicsRayQueryParameters3D.create(box.get_center() + Vector3.UP * (box.size.y + 3.0),
				box.get_center() - Vector3.UP * (box.size.y + 3.0))
		var hit := get_world_3d().direct_space_state.intersect_ray(q)
		if hit.is_empty() or hit.collider != p.body:
			print("[mine-collapse]   ray over a piece met %s" % (hit.get("collider") if not hit.is_empty() else "nothing"))
			continue
		var shot := StructuralDamage.for_shot(WeaponClass.builtin(&"grenade"))
		hit_ok = collapse.shoot(hit.position + Vector3.DOWN * 0.05, Vector3.DOWN, shot)
		print("[mine-collapse]   blast at %s on a piece: %s, shot %s" % [hit.position, hit_ok, shot])
		break
	await _frames(30)
	ok = hit_ok and int(alive.call()) < before
	print("[mine-collapse] %s  a blast on a piece chips it (%d bricks -> %d)" % ["ok  " if ok else "FAIL", before, int(alive.call())])
	fails += 0 if ok else 1
	await _collapse_quiet(300)
	var size_of := func(p: PlanetPieces.Piece) -> int:
		return collapse.bricks.get_alive_block_count(p.chunk)
	# Studs: a piece of ground draws its open studs, as the ground does.
	var studded := 0
	for p in collapse.pieces.pieces:
		if p.mesh_node != null:
			for n in p.mesh_node.find_children("*", "MultiMeshInstance3D", true, false):
				if (n as MultiMeshInstance3D).multimesh.instance_count > 0:
					studded += 1
					break
	ok = studded == collapse.pieces.pieces.size() and studded > 0
	print("[mine-collapse] %s  pieces draw their studs (%d of %d)" % ["ok  " if ok else "FAIL", studded, collapse.pieces.pieces.size()])
	fails += 0 if ok else 1
	# Mined in build mode: the brick looked at on a piece goes.
	var arm: PlanetPieces.Piece = null
	for p in collapse.pieces.pieces:
		if arm == null or int(size_of.call(p)) > int(size_of.call(arm)):
			arm = p
	var abox := collapse.pieces.world_box(arm)
	# A point on one of its bricks: straight down onto it.
	var look_at_pt := abox.get_center()
	var dq := PhysicsRayQueryParameters3D.create(abox.get_center() + Vector3.UP * (abox.size.y + 3.0),
			abox.get_center() - Vector3.UP * (abox.size.y + 3.0), Layers.DEBRIS | Layers.FALLING)
	var dh := get_world_3d().direct_space_state.intersect_ray(dq)
	if not dh.is_empty():
		look_at_pt = dh.position
	var cam_at := look_at_pt + Vector3(0.0, 3.0, -2.0)
	var ecam := _eye_camera()
	var keep_xf := ecam.global_transform
	ecam.global_transform = Transform3D(Basis.looking_at(look_at_pt - cam_at, Vector3.UP), cam_at)
	var arm_n0 := int(size_of.call(arm))
	builder.update_target()
	var aimed: bool = not (builder.piece_target as Array).is_empty()
	var mined: bool = builder.break_target()
	ecam.global_transform = keep_xf
	ok = aimed and mined and int(size_of.call(arm)) < arm_n0
	print("[mine-collapse] %s  build mode mines a piece's brick (aimed %s, %d -> %d bricks)" % [
			"ok  " if ok else "FAIL", aimed, arm_n0, int(size_of.call(arm))])
	fails += 0 if ok else 1
	await _frames(10)
	# A pistol wears a piece's brick down and breaks it (StructuralDamage).
	var total := func() -> int:
		var n := 0
		for p in collapse.pieces.pieces:
			n += int(size_of.call(p))
		return n
	var pn0: int = total.call()
	var shots_n := 0
	var down := Vector3.DOWN
	for k in 80:
		var h2 := {}
		for p in collapse.pieces.pieces:
			var pb := collapse.pieces.world_box(p)
			var q2 := PhysicsRayQueryParameters3D.create(pb.get_center() + Vector3.UP * (pb.size.y + 3.0),
					pb.get_center() - Vector3.UP * (pb.size.y + 3.0), Layers.DEBRIS | Layers.FALLING)
			h2 = get_world_3d().direct_space_state.intersect_ray(q2)
			if not h2.is_empty():
				break
		if h2.is_empty():
			break
		var pt: Vector3 = h2.position + down * 0.05
		_mine(pt, down, StructuralDamage.for_shot(null))
		shots_n += 1
		if int(total.call()) < pn0:
			break
		await _frames(1)
	ok = int(total.call()) < pn0
	print("[mine-collapse] %s  pistol rounds break a piece's brick (%d shot(s), %d -> %d bricks in pieces)" % [
			"ok  " if ok else "FAIL", shots_n, pn0, int(total.call())])
	fails += 0 if ok else 1
	await _collapse_quiet(300)
	# Sand dropped onto the fallen arm: it lands ON the piece, as pieces.
	var big: PlanetPieces.Piece = null
	for p in collapse.pieces.pieces:
		if big == null or int(size_of.call(p)) > int(size_of.call(big)):
			big = p
	var on0 := collapse.columns_on_pieces
	if big != null:
		var bb := collapse.pieces.world_box(big)
		var cx := floori(bb.get_center().x / stud)
		var cz := floori(bb.get_center().z / stud)
		var sy := (floori(bb.end.y / plate / 3.0) + 4) * 3
		put.call(Vector3i(cx, sy, cz), Vector3i(cx + 1, sy + 5, cz + 1), 3)
		await _frames(30)
		await _collapse_quiet(400)
		var resting := 0
		for p in collapse.pieces.pieces:
			if p != big and p.settled and collapse.pieces.world_box(p).position.y > bb.position.y + 0.2:
				resting += 1
		ok = collapse.columns_on_pieces > on0 and resting > 0
		print("[mine-collapse] %s  sand dropped on a piece lands on it (%d column(s) met it, %d resting above its foot)" % [
				"ok  " if ok else "FAIL", collapse.columns_on_pieces - on0, resting])
		fails += 0 if ok else 1
		_shot(dev + "mine_collapse_4_sand_on_piece.png")
	else:
		print("[mine-collapse] FAIL  no piece to drop sand on")
		fails += 1
	# The cap: one piece laid, the nearest the player; the bigger rest put away,
	# the small rest deleted; the cap back, the put-away ones laid again.
	var eye0 := _eye()
	var nearest: PlanetPieces.Piece = null
	var big_n := 0
	for p in collapse.pieces.pieces:
		if int(size_of.call(p)) > Collapse.SMALL_MAX:
			big_n += 1
		if nearest == null or eye0.distance_to(collapse.pieces.world_box(p).get_center()) \
				< eye0.distance_to(collapse.pieces.world_box(nearest).get_center()):
			nearest = p
	var laid0 := collapse.pieces.pieces.size()
	var del0 := collapse.deleted
	collapse.max_loaded = 1
	collapse._tend()
	await _frames(60)
	ok = collapse.pieces.pieces.size() == 1 and collapse.pieces.pieces[0] == nearest \
			and collapse.deleted - del0 + collapse.dormant_count() == laid0 - 1
	print("[mine-collapse] %s  cap 1: the nearest kept, %d put away, %d deleted (of %d)" % [
			"ok  " if ok else "FAIL", collapse.dormant_count(), collapse.deleted - del0, laid0])
	fails += 0 if ok else 1
	collapse.max_loaded = Collapse.MAX_LOADED
	collapse._tend()
	await _frames(5)
	var want_laid := big_n + (0 if int(size_of.call(nearest)) > Collapse.SMALL_MAX else 1)
	ok = collapse.pieces.pieces.size() == want_laid and collapse.dormant_count() == 0
	print("[mine-collapse] %s  cap back: %d piece(s) laid (want %d: the big ones and the nearest)" % [
			"ok  " if ok else "FAIL", collapse.pieces.pieces.size(), want_laid])
	fails += 0 if ok else 1
	# Fly off past the detail tiles: big pieces unloaded, small ones deleted;
	# back: the big ones laid again.
	var kept := 0
	for p in collapse.pieces.pieces:
		kept += 1 if int(size_of.call(p)) > Collapse.SMALL_MAX else 0
	var home := walker.global_position
	walker.place(home + Vector3(260.0, 40.0, 0.0), Vector3(1, 0, 0))
	await _frames(180)
	collapse._tend()
	ok = collapse.dormant_count() == kept and collapse.pieces.pieces.is_empty()
	print("[mine-collapse] %s  flown off: %d piece(s) unloaded (want %d), %d laid" % ["ok  " if ok else "FAIL", collapse.dormant_count(), kept, collapse.pieces.pieces.size()])
	fails += 0 if ok else 1
	walker.place(home, Vector3(0, 0, 1))
	await _frames(180)
	collapse._tend()
	ok = collapse.pieces.pieces.size() == kept and collapse.dormant_count() == 0
	print("[mine-collapse] %s  back: %d piece(s) laid again" % ["ok  " if ok else "FAIL", collapse.pieces.pieces.size()])
	fails += 0 if ok else 1
	# Saved and loaded with the world.
	_edits_dirty = true
	save_edits(true)
	ok = FileAccess.file_exists(_pieces_path(save_path()))
	var s2 := settings.duplicate(true)
	settings = {}
	generate(s2)
	walker.place(home, Vector3(0, 0, 1))
	await _frames(180)
	collapse._tend()
	ok = ok and collapse.pieces.pieces.size() == kept
	print("[mine-collapse] %s  saved and loaded: %d piece(s) back of %d" % ["ok  " if ok else "FAIL", collapse.pieces.pieces.size(), kept])
	fails += 0 if ok else 1
	_shot(dev + "mine_collapse_5_reloaded.png")
	print("[mine-collapse] %s" % collapse.readout())
	print("[mine-collapse] %s (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])


## Until nothing is surveyed, waiting, falling or moving, at most `frames`.
func _collapse_quiet(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame
		if not collapse.busy():
			return


## -- --gate=details: the ground's detail layer in the scene (Docs/
## TerrainRegions.md 14.4). A near tile with its collider and a gentle slope:
## a ray down over the slope's middle stops on its ramp (not on the ground
## under it); a shot there (_world_hit) breaks that one piece -- its
## instance gone, the broken list one long -- and the same ray then reaches
## the ground; the world's save writes the broken list (.details).
## 14.6: the shot piece fell as debris (a body); a gentle slope put down
## where it was by the builder's rule (_piece_frame, place_detail) is in the
## rebaked tile with its ramp under the same ray; the hand takes it (survival:
## its item into the inventory, off the placed list); the save writes .pieces.
func _run_details_gate() -> void:
	await _frames(90)
	var fails: Array[String] = []
	var check := func(what: String, ok: bool) -> void:
		print("[details-gate] %s %s" % ["ok  " if ok else "FAIL", what])
		if not ok:
			fails.append(what)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var tile: TerrainTile = null
	for t in _streamer.tiles():
		var tt := t as TerrainTile
		if tt.has_collision() and (tt._data.get("slopes_long", PackedFloat32Array()) as PackedFloat32Array).size() > 0:
			tile = tt
			break
	check.call("a near tile with its collider has gentle slopes", tile != null)
	if tile == null:
		print("[details-gate] DETAILS-GATE FAIL")
		get_tree().quit(1)
		return
	var b: PackedFloat32Array = tile._data["slopes_long"]
	var o := Vector3(b[3], b[7], b[11])
	var z := Vector3(b[2], b[6], b[10]).normalized()
	var mid := o + z * stud   # the middle of its two studs
	var want := plate * 0.35 + (plate * 3.0 - plate * 0.35) * 0.5
	var down := func() -> float:
		await get_tree().physics_frame
		var from := tile.to_global(mid + Vector3(0, 1.5, 0))
		var hit := get_world_3d().direct_space_state.intersect_ray(
				PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0, Layers.WORLD))
		return INF if hit.is_empty() else tile.to_local(hit.position).y - o.y
	var h1: float = await down.call()
	check.call("a ray down stops on its ramp (%.3f m over the ground, the slope %.3f there)" % [h1, want],
			absf(h1 - want) < 0.04)
	var before := BrickTerrain.get_detail_removed().size()
	_world_hit(tile.to_global(mid + Vector3(0, want, 0)), Vector3.DOWN, null)
	var mi := tile.get_node_or_null(^"SlopesLong") as MultiMeshInstance3D
	# Gone from the tile's kept array (what every later fill draws from) and,
	# with a real renderer, from the instance drawn: headless the renderer keeps
	# no instance data, so the read-back is identity there whatever was set.
	var kept: PackedFloat32Array = tile._data["slopes_long"]
	var gone := mi != null and TerrainTile._instance_xf(kept, 0).basis.determinant() == 0.0
	if gone and DisplayServer.get_name() != "headless":
		gone = mi.multimesh.get_instance_transform(0).basis.determinant() == 0.0
	check.call("a shot breaks that one piece (broken %d -> %d, its instance gone %s)" % [before,
			BrickTerrain.get_detail_removed().size(), gone],
			BrickTerrain.get_detail_removed().size() == before + 1 and gone)
	var h2: float = await down.call()
	check.call("the ray then reaches the ground (%.3f m)" % h2, absf(h2) < 0.04)
	check.call("the shot piece fell as debris (%d)" % details_fell, details_fell == 1 and debris.bodies.size() >= 1)
	# PLACED (14.6): a gentle slope where the broken one was, as the builder
	# lays it on the top looked at, looking the way the old one fell.
	var m := to_local(tile.to_global(mid))
	var cell := Vector3i(floori(m.x / stud), roundi(o.y / plate) - 1, floori(m.z / stud))
	var look := global_transform.basis * (-z)
	var f: Array = builder._piece_frame("SlopesLong", cell, Vector3i.UP, look, stud, plate)
	var res: Dictionary = {} if f.is_empty() else place_detail("SlopesLong", f[0], f[1], f[2], f[3], Color(0.7, 0.3, 0.2))
	check.call("the builder's rule puts a gentle slope on that top (%s)" % [res], not res.is_empty())
	if not res.is_empty():
		var pmid: Vector3 = (f[3] as Vector3) + (f[2] as Vector3) * stud
		var t_key := Vector2i(int(res.tx), int(res.tz))
		var g0 := int(_streamer._gen.get(t_key, 0))
		for i in 240:
			await get_tree().process_frame
			var tt = _streamer._tiles.get(t_key)
			if tt != null and i > 20 and not _streamer._dirty.has(t_key) and not _streamer._tasks.has(t_key):
				break
		var down2 := func() -> float:
			await get_tree().physics_frame
			var from := to_global(pmid + Vector3(0, 1.5, 0))
			var ray := get_world_3d().direct_space_state.intersect_ray(
					PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0, Layers.WORLD))
			return INF if ray.is_empty() else to_local(ray.position).y - (f[3] as Vector3).y
		var h3: float = await down2.call()
		check.call("the placed slope is baked with its ramp (%.3f m over the ground; gen %d -> %d)" % [h3, g0,
				int(_streamer._gen.get(t_key, 0))], absf(h3 - want) < 0.04)
		var was_creative: bool = builder.inv.creative
		builder.inv.creative = false
		var n0: int = builder.inv.count_carried({"id": &"piece_slope_long"})
		var hit := detail_ray(pmid + Vector3(0, 1.0, 0), Vector3.DOWN, 2.0)
		var took := not hit.is_empty() and take_detail(hit)
		var n1: int = builder.inv.count_carried({"id": &"piece_slope_long"})
		builder.inv.creative = was_creative
		check.call("the hand takes it: off the placed list, its item into the inventory (%d -> %d)" % [n0, n1],
				took and BrickTerrain.get_detail_placed().is_empty() and n1 == n0 + 1)
		place_detail("SlopesLong", f[0], f[1], f[2], f[3], Color(0.7, 0.3, 0.2))
	save_edits(true)
	check.call("the save writes the broken list", FileAccess.file_exists(_details_path()))
	check.call("the save writes the placed list", FileAccess.file_exists(_placed_details_path()))
	print("[details-gate] DETAILS-GATE %s" % ("PASS" if fails.is_empty() else "FAIL"))
	get_tree().quit(0 if fails.is_empty() else 1)


func _run_cave_gate() -> void:
	await _frames(30)
	await _gate_cave()
	get_tree().quit()


## The cave's look (Docs/TerrainRegions.md 14.9), for the brick-jagged caves
## against the noise's (`-- --fitted --jagged` and without): how many cells
## round the landing the jagged rule changed, and four pictures from the same
## spot down the cave's longest open runs (16 ways tried through the cells as
## generated without jagged caves, so both runs look the same ways), lit by a
## lamp at the eye, no HUD -- mine_cave_view_<k>.png, mine_cave_view_<k>_jagged.png
## with the setting on.
func _cave_views(found: Vector3) -> void:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var cx := floori(found.x / stud)
	var cz := floori(found.z / stud)
	var cc := floori(found.y / plate / 3.0)
	var out := 0
	var notch := 0
	for c in range(cc - 4, cc + 12):
		for z in range(cz - 24, cz + 25):
			for x in range(cx - 24, cx + 25):
				var j := TerrainFit.jag_at(x, c, z)
				if j > 0:
					out += 1
				elif j < 0:
					notch += 1
	var jagged := bool(TerrainFit.get_configured().get("jagged_caves", false)) and TerrainFit.get_enabled()
	print("[mine-cave] round the landing (49 x 49 studs, 16 courses): %d cells stick out, %d cut out (jagged caves %s)"
			% [out, notch, "on" if jagged else "off"])
	# The ways to look: the longest open runs at eye height, read where a
	# jagged brick cannot change them (jag_at says what the rule did: a cell
	# it filled is open, one it cut is wall, as generated without it).
	var eye_c := floori((found.y + 1.0) / plate / 3.0)
	var runs := []
	for k in 16:
		var a := TAU * k / 16.0
		var d := 0
		while d < 60:
			var x := cx + roundi(sin(a) * (d + 1))
			var z := cz + roundi(cos(a) * (d + 1))
			var solid := BrickTerrain.solid_at(x, eye_c * 3 + 1, z) != 0
			var j := TerrainFit.jag_at(x, eye_c, z)
			if (solid and j <= 0) or (not solid and j < 0):
				break
			d += 1
		runs.append([d, a])
	runs.sort_custom(func(p: Array, q: Array) -> bool: return p[0] > q[0])
	var layers: Array[CanvasLayer] = []
	for n in get_tree().root.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl.visible:
			cl.visible = false
			layers.append(cl)
	# The player's own body and arms out of the pictures.
	var hidden: Array[Node3D] = []
	for n3 in [view.rig if view != null else null, view.arms if view != null else null, pawn]:
		var v3 := n3 as Node3D
		if v3 != null and v3.visible:
			v3.visible = false
			hidden.append(v3)
	var cam0 := get_viewport().get_camera_3d()
	var shot_cam := Camera3D.new()
	add_child(shot_cam)
	if cam0 != null:
		shot_cam.attributes = cam0.attributes
	shot_cam.near = 0.02
	shot_cam.fov = 75.0
	var lamp := OmniLight3D.new()
	lamp.omni_range = 16.0
	lamp.light_energy = 0.5
	lamp.omni_attenuation = 1.5
	shot_cam.add_child(lamp)
	shot_cam.current = true
	var eye := to_global(found + Vector3(0, 1.0, 0))
	for k in 4:
		var yaw: float = runs[k][1]
		shot_cam.global_transform = Transform3D(Basis(), eye).looking_at(
				eye + Vector3(sin(yaw) * stud, -0.12 * stud, cos(yaw) * stud))
		await _frames(20)
		await _shot(UserPaths.DEV + "mine_cave_view_%d%s.png" % [k, "_jagged" if jagged else ""])
	shot_cam.current = false
	if cam0 != null:
		cam0.current = true
	shot_cam.queue_free()
	for cl in layers:
		cl.visible = true
	for v3 in hidden:
		v3.visible = true


## Fly into a cave, land (F), and the pawn must still be standing on the
## cave floor a few seconds later: cave floors had no collider and the pawn
## fell through bricks it could see (Docs/MineWorld.md 13). The cave is one
## the player can reach: its floor is inside one of the tile's boxes (a
## sealed chamber has no faces and no collider, and nobody gets in).
func _gate_cave() -> void:
	set_on_foot(false)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var e := _eye()
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var found := Vector3.INF
	var tile_studs := BrickTerrain.get_tile_studs()
	var boxes_of := {}
	for r in range(0, 400, 4):
		for k in 8:
			var a := TAU * k / 8.0 + r * 0.37
			var x := c0.x + int(r * cos(a))
			var z := c0.y + int(r * sin(a))
			var top := BrickTerrain.surface_plate(x, z)
			var yp := top - 4
			var lo := top - 600
			while yp > lo and BrickTerrain.solid_at(x, yp, z) != 0:
				yp -= 1
			var air := 0
			while yp > lo and BrickTerrain.solid_at(x, yp, z) == 0:
				yp -= 1
				air += 1
			if yp <= lo or air < 22:
				continue
			var t := Vector2i(floori(float(x) / tile_studs), floori(float(z) / tile_studs))
			if not boxes_of.has(t):
				boxes_of[t] = (BrickTerrain.build_tile(t.x, t.y) as Dictionary).boxes
			var boxes: PackedFloat32Array = boxes_of[t]
			var p := Vector3((x - t.x * tile_studs + 0.5) * stud, (yp + 1) * plate - 0.03,
					(z - t.y * tile_studs + 0.5) * stud)
			for o in range(0, boxes.size(), 6):
				if absf(p.x - boxes[o]) <= boxes[o + 3] * 0.5 and absf(p.y - boxes[o + 1]) <= boxes[o + 4] * 0.5 						and absf(p.z - boxes[o + 2]) <= boxes[o + 5] * 0.5:
					found = Vector3((x + 0.5) * stud, (yp + 1) * plate, (z + 0.5) * stud)
					break
			if found != Vector3.INF:
				break
		if found != Vector3.INF:
			break
	if found == Vector3.INF:
		print("[mine-cave] no reachable cave within 400 studs: SKIPPED")
		return
	# Fly in, let the tiles round it build, land.
	_fly_to(found + Vector3(0, 0.4, 0), Vector3(1, 0, 0))
	walker.pitch = -0.3
	await _frames(90)
	set_on_foot(true)
	var t0 := to_local(pawn.feet())
	var low := t0.y
	for f in 200:
		await get_tree().physics_frame
		low = minf(low, pawn.feet().y)
	var t1 := to_local(pawn.feet())
	print("[mine-cave] landed in a cave %.0f m under the surface at %s: feet %.2f m above the floor at landing, %.2f m after 200 ticks (lowest %.2f) -- %s"
			% [_ground_m(floori(found.x / stud), floori(found.z / stud)) - found.y, found,
			t0.y - found.y, t1.y - found.y, low - found.y,
			"STANDING" if absf(t1.y - found.y) < 0.6 and low > found.y - 1.0 else "FELL"])
	await _shot(UserPaths.DEV + "mine_cave_landing.png")
	await _cave_views(found)
	# The overlay's pick in the cave (Docs/HandoffEditCells.md step 6): looking
	# round, a pick a frame, overlay_pick and overlay_pick_fast on the same
	# lists (TerrainBricks.pick_check): the time of each, and fills that differ.
	var vcam := get_viewport().get_camera_3d()
	if bricks != null and bricks.enabled and vcam != null:
		bricks.pick_check = true
		var eye := to_local(vcam.global_position)
		for f in 120:
			var a := TAU * f / 120.0
			var p := -0.5 if f % 2 == 1 else 0.1
			bricks.fill(eye, Vector3(cos(a) * cos(p), sin(p), sin(a) * cos(p)), vcam)
			await get_tree().process_frame
		bricks.pick_check = false
		var n := float(maxi(bricks.picks_checked, 1))
		print("[mine-cave] overlay pick, %d fills looking round: overlay_pick %.2f ms (worst %.2f), overlay_pick_fast %.2f ms (worst %.2f); %d differ -- %s; last: %s"
				% [bricks.picks_checked, bricks.pick_old_ms / n, bricks.pick_old_worst, bricks.pick_fast_ms / n,
				bricks.pick_fast_worst, bricks.picks_differ, "SAME" if bricks.picks_differ == 0 else "DIFFER",
				bricks.readout()])


## The water pass: -- --gate=water (Docs/MineWater.md 14, stage 2). On a
## walled stone platform laid above the ground near spawn (so the ground under
## each scene is known, and nothing runs off into the world): a stream down a
## stepped hill, a waterfall off a cliff, a pond, lava meeting water, then the
## stream drying once its source is taken. The water is ticked by the pass
## (water.step), so the pictures are the same every run.
func _run_water_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	water.manual = true
	# The platform floats: the ground's own collapse (ground_collapse.gd)
	# would bring it down. This pass is about the water.
	if collapse != null:
		collapse.process_mode = Node.PROCESS_MODE_DISABLED
	var stud := BrickWorld.get_stud_metres()
	var course := BrickWorld.get_plate_metres() * 3.0
	var e := _eye()
	var o := Vector2i(floori(e.x / stud) + 6, floori(e.z / stud) - 40)
	var top := -(1 << 30)
	for dz in range(-32, 33, 2):
		for dx in range(-32, 33, 2):
			top = maxi(top, BrickTerrain.surface_plate(o.x + dx, o.y + dz))
	var fl := floori(float(top) / 3.0) + 4          ## the platform's course
	var w := fl + 1                                ## water stands here
	var lay := func(x0: int, z0: int, x1: int, z1: int, b0: int, b1: int, mat: int) -> void:
		var r: Dictionary = BrickTerrain.fill_box(Vector3i(o.x + x0, b0 * 3, o.y + z0),
				Vector3i(o.x + x1, b1 * 3 + 2, o.y + z1), mat, false)
		terrain_edited(r)
	var stone := maxi(BrickTerrain.material_names().find("stone"), 1)
	var dark := maxi(BrickTerrain.material_names().find("dark stone"), 1)
	lay.call(-32, -32, 32, 32, fl, fl, stone)
	# The rim, two bricks tall: water spreads 14 studs, nothing gets out.
	lay.call(-32, -32, 32, -32, w, w + 1, dark)
	lay.call(-32, 32, 32, 32, w, w + 1, dark)
	lay.call(-32, -32, -32, 32, w, w + 1, dark)
	lay.call(32, -32, 32, 32, w, w + 1, dark)
	# A: a stepped hill, four steps down to the east.
	for i in 4:
		lay.call(-24 + i * 4, -26, -21 + i * 4, -18, w, w + 3 - i, dark)
	# B: a cliff six bricks tall with a source near its east edge.
	lay.call(-30, 0, -20, 22, w, w + 5, dark)
	# C: a pond, a wall one brick tall round 8 x 8.
	lay.call(4, 4, 13, 4, w, w, dark)
	lay.call(4, 13, 13, 13, w, w, dark)
	lay.call(4, 4, 4, 13, w, w, dark)
	lay.call(13, 4, 13, 13, w, w, dark)
	# D: a lava pit beside a water channel, in a walled box.
	lay.call(18, -26, 30, -26, w, w + 1, dark)
	lay.call(18, -14, 30, -14, w, w + 1, dark)
	lay.call(18, -26, 18, -14, w, w + 1, dark)
	await _frames(30)
	water.step(1)

	var src_a := Vector3i(o.x - 23, w + 4, o.y - 22)
	BrickFluid.place(src_a, 1, BrickFluid.SOURCE, 3)
	BrickFluid.place(Vector3i(o.x - 21, w + 6, o.y + 11), 1, BrickFluid.SOURCE, 3)
	for x in range(5, 13):
		for z in range(5, 13):
			BrickFluid.place(Vector3i(o.x + x, w, o.y + z), 1, BrickFluid.STILL, 2)
	BrickFluid.place(Vector3i(o.x + 21, w, o.y - 20), 2, BrickFluid.SOURCE, 3)
	BrickFluid.place(Vector3i(o.x + 28, w, o.y - 20), 1, BrickFluid.SOURCE, 3)
	var t0 := Time.get_ticks_usec()
	var worst := 0.0
	var ticks := 0
	for i in 300:
		water.step(1)
		ticks += 1
		var tick_ms := float(BrickFluid.stats().get("tick_ms", 0.0))
		worst = maxf(worst, tick_ms)
		if BrickFluid.active_count() == 0:
			break
		if i % 10 == 0:
			await get_tree().process_frame
	print("[water-gate] platform at course %d (%.1f m); settled in %d ticks (%.0f ms), worst tick %.2f ms; %s" % [
			fl, fl * course, ticks, float(Time.get_ticks_usec() - t0) / 1000.0, worst, water.report()])
	await _frames(30)

	set_on_foot(false)
	# Pictures of the water, not of the gun and the readout.
	# PlayerView shows its rig again every frame: it is paused meanwhile.
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	var pm := func(x: float, b: float, z: float) -> Vector3:
		return Vector3((o.x + x) * stud, b * course, (o.y + z) * stud)
	var look := func(from: Vector3, at: Vector3) -> void:
		_fly_to(from, ((at - from) * Vector3(1, 0, 1)).normalized())
		var d := at - from
		walker.pitch = atan2(d.y, Vector2(d.x, d.z).length())
	look.call(pm.call(-4.0, w + 7.0, -4.0), pm.call(-16.0, w + 1.0, -22.0))
	await _frames(40)
	await _shot(dev + "water_stream.png")
	look.call(pm.call(-6.0, w + 5.0, 14.0), pm.call(-20.0, w + 3.0, 11.0))
	await _frames(40)
	await _shot(dev + "water_fall.png")
	look.call(pm.call(18.0, w + 6.0, 20.0), pm.call(9.0, w, 9.0))
	await _frames(40)
	await _shot(dev + "water_pond.png")
	look.call(pm.call(24.0, w + 7.0, -4.0), pm.call(24.0, w, -20.0))
	await _frames(40)
	await _shot(dev + "water_lava.png")
	print("[water-gate] pond holds %d tiles (128 poured), lava laid %d rock cells" % [
			_pond_units(o, w), water.rock_laid])
	# The pond made a lake (S3, Docs/MineWaterNext.md R1): sources in every
	# cell, its open top rides a small wave, bigger away from its rim.
	for x in range(5, 13):
		for z in range(5, 13):
			BrickFluid.place(Vector3i(o.x + x, w, o.y + z), 1, BrickFluid.SOURCE, 3)
	water.step(5)
	look.call(pm.call(16.0, w + 3.0, 16.0), pm.call(9.0, w, 9.0))
	await _frames(40)
	await _shot(dev + "water_lake.png")
	await _frames(30)
	await _shot(dev + "water_lake_later.png")
	var lake_at := Vector3((o.x + 9.5) * stud, (w + 1) * course, (o.y + 9.5) * stud)
	var lw0: float = water.surface_at(lake_at)
	await _frames(20)
	print("[water-gate] lake: surface at its middle %.3f then %.3f m (flat top %.3f)" % [
			lw0, water.surface_at(lake_at), (w + 1) * course])

	# The stream cut off: it drains to its hollows, then dries.
	BrickFluid.remove(src_a, -1)
	water.step(40)
	look.call(pm.call(-4.0, w + 7.0, -4.0), pm.call(-16.0, w + 1.0, -22.0))
	await _frames(30)
	await _shot(dev + "water_draining.png")
	for i in 60:
		water.step(10)
		await get_tree().process_frame
	await _frames(20)
	await _shot(dev + "water_dried.png")
	var wet := 0
	for x in range(-30, 0):
		for z in range(-31, -10):
			for b in range(w, w + 5):
				var ci: Dictionary = BrickFluid.cell_info(Vector3i(o.x + x, b, o.y + z))
				if int(ci.fluid) != 0 and int(ci.kind) == BrickFluid.STILL:
					wet += 1
	# Still water only: the waterfall's running water reaches this far.
	print("[water-gate] stream area still cells after drying: %d (want 0); %s" % [wet, water.report()])
	view.process_mode = Node.PROCESS_MODE_INHERIT
	view.rig.visible = true
	_hud_layer.visible = true

	# Lava (stage 6): a walled pool on the east side, at night for its glow
	# and its lights; a pawn in it burns; cut off, it cools into stone.
	lay.call(19, 5, 29, 5, w, w, dark)
	lay.call(19, 13, 29, 13, w, w, dark)
	lay.call(19, 5, 19, 13, w, w, dark)
	lay.call(29, 5, 29, 13, w, w, dark)
	# A wood block in the pool: lava sets it alight and it burns away.
	var wood_id := BrickTerrain.material_names().find("wood")
	lay.call(24, 7, 24, 7, w, w, wood_id)
	lay.call(24, 7, 24, 7, w + 1, w + 1, wood_id)
	var lava_src := [Vector3i(o.x + 22, w, o.y + 9), Vector3i(o.x + 26, w, o.y + 9)]
	for c in lava_src:
		BrickFluid.place(c, 2, BrickFluid.SOURCE, 3)
	water.step(150)
	await _frames(20)
	_time = 0.02
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	look.call(pm.call(14.0, w + 6.0, 1.0), pm.call(24.0, w, 9.0))
	await _frames(40)
	await _shot(dev + "water_lava_night.png")
	var night_luma: float = await _mean_luma()
	print("[water-gate] lava pool: %d lava lights, %d burning, %s" % [water.lava_lights(), water.fires.burning.size(), water.report()])
	# The ground's block light (Docs/MineWorld.md 18) without the per-tile
	# lava lights: what they still add.
	_gpu_hide(water._lights.values())
	await _frames(4)
	await _shot(dev + "water_lava_night_nolights.png")
	var no_omni: float = await _mean_luma()
	_gpu_back()
	print("[water-gate] lava at night: picture mean %.3f, lava lights hidden %.3f (block light alone), %d tiles relit"
			% [night_luma, no_omni, lava_relit_tiles])
	_time = 0.42
	view.process_mode = Node.PROCESS_MODE_INHERIT
	_hud_layer.visible = true
	set_on_foot(true, pm.call(24.0, w + 0.2, 9.0))
	await _frames(5)
	var hp0: float = pawn.health.total_current()
	await _frames(60)
	var hp1: float = pawn.health.total_current()
	print("[water-gate] a pawn in lava: health %.0f -> %.0f over 60 frames (burning %s)" % [
			hp0, hp1, hp1 < hp0])
	pawn.health.reset()
	set_on_foot(false)
	for c in lava_src:
		BrickFluid.remove(c, -1)
	var rock0: int = water.rock_laid
	for i in 600:
		await get_tree().process_frame
		if water.fires.burning.is_empty() and water.fires.burned > 0:
			break
	print("[water-gate] fire: %d plates of wood burned away, %d still burning" % [water.fires.burned, water.fires.burning.size()])
	water.step(900)
	await _frames(30)
	var lava_left := 0
	for x in range(20, 29):
		for z in range(6, 13):
			if int(BrickFluid.cell_info(Vector3i(o.x + x, w, o.y + z)).fluid) == 2:
				lava_left += 1
	print("[water-gate] the pool cut off: %d cells cooled into stone, %d lava left (want 0), %d lights" % [
			water.rock_laid - rock0, lava_left, water.lava_lights()])
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	look.call(pm.call(14.0, w + 6.0, 1.0), pm.call(24.0, w, 9.0))
	await _frames(30)
	await _shot(dev + "water_lava_cooled.png")
	view.process_mode = Node.PROCESS_MODE_INHERIT
	_hud_layer.visible = true

	# Floating and sinking (stage 8): a tank three bricks deep, a wood brick
	# and a stone brick dropped in. By the majority rule, a piece mostly wood
	# floats and one mostly stone sinks.
	lay.call(21, 16, 31, 16, w, w + 2, dark)
	lay.call(21, 28, 31, 28, w, w + 2, dark)
	lay.call(21, 16, 21, 28, w, w + 2, dark)
	lay.call(31, 16, 31, 28, w, w + 2, dark)
	for x in range(22, 31):
		for z in range(17, 28):
			for b in range(w, w + 3):
				BrickFluid.place(Vector3i(o.x + x, b, o.y + z), 1, BrickFluid.STILL, 3)
	water.step(3)
	var names := BrickTerrain.material_names()
	var wood_col := BrickWorld.get_filament_colour(BrickTerrain.material_filament_index(names.find("wood")))
	var stone_col := BrickWorld.get_filament_colour(BrickTerrain.material_filament_index(names.find("stone")))
	var drop_at: Vector3 = pm.call(26.0, w + 5.0, 22.0)
	var buf := PackedFloat32Array([drop_at.x - 0.6, drop_at.y, drop_at.z, 0.35, 0.42, 0.35, wood_col.r, wood_col.g, wood_col.b,
			drop_at.x + 0.6, drop_at.y, drop_at.z, 0.35, 0.42, 0.35, stone_col.r, stone_col.g, stone_col.b])
	var n0: int = debris.bodies.size()
	debris.spawn(buf, drop_at + Vector3(0, 3, 0))
	var wood_b: RigidBody3D = debris.bodies[n0] if debris.bodies.size() > n0 else null
	var stone_b: RigidBody3D = debris.bodies[n0 + 1] if debris.bodies.size() > n0 + 1 else null
	if wood_b != null and stone_b != null:
		wood_b.linear_velocity = Vector3.ZERO
		stone_b.linear_velocity = Vector3.ZERO
	for i in 180:
		await get_tree().physics_frame
	var surf := (w + 3) * course
	var bed := w * course
	if wood_b != null and stone_b != null and is_instance_valid(wood_b) and is_instance_valid(stone_b):
		var wy := to_local(wood_b.global_position).y
		var sy := to_local(stone_b.global_position).y
		print("[water-gate] debris in a tank (surface %.2f m, bed %.2f m): wood at %.2f m (floating %s), stone at %.2f m (sunk %s); %s" % [
				surf, bed, wy, absf(wy - surf) < 0.35, sy, sy < bed + 0.5, water.report()])
	else:
		print("[water-gate] FAIL the debris bricks were not made")
	var fl8: Node = water.floaters
	print("[water-gate] majority: wood, wood, stone -> %.2f (floats %s); stone, stone, wood -> %.2f (sinks %s); leaves -> %.2f" % [
			fl8.majority_density(["wood", "wood", "stone"]), fl8.majority_density(["wood", "wood", "stone"]) < 1.0,
			fl8.majority_density(["stone", "stone", "wood"]), fl8.majority_density(["stone", "stone", "wood"]) > 1.0,
			fl8.majority_density(["leaves"])])
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	look.call(pm.call(26.0, w + 6.0, 31.0), pm.call(26.0, w + 2.0, 22.0))
	debris.spawn(buf, drop_at + Vector3(0, 3, 0))
	for i in 120:
		await get_tree().physics_frame
	await _shot(dev + "water_float.png")
	view.process_mode = Node.PROCESS_MODE_INHERIT
	_hud_layer.visible = true

	# Live ticks on the worker (the game's way), a source poured on the
	# platform: frames must not wait on it.
	water.manual = false
	BrickFluid.place(Vector3i(o.x - 5, w, o.y + 20), 1, BrickFluid.SOURCE, 3)
	var fw := 0.0
	for f in 120:
		var f0 := Time.get_ticks_usec()
		await get_tree().process_frame
		fw = maxf(fw, float(Time.get_ticks_usec() - f0) / 1000.0)
	print("[water-gate] live: 120 frames, worst %.1f ms; %s" % [fw, water.report()])
	# Far away the terrain lets the platform's tile go, and its water goes
	# with it; back, both come back (the user, 2026-11-23: flowing water
	# never unloaded).
	var pt := Vector2i(floori(float(o.x) / 32.0), floori(float(o.y) / 32.0))
	var home := _eye()
	# Water drops at the chosen terrain LOD (Options > Video > Water Drops
	# At): 160 m off, the platform's ground is coarse (LOD 1): at the default
	# (drop at LOD 2) its water still shows; set to drop at LOD 1, it goes.
	# Full detail 4 tiles for it: at 8 (WorldView's Far) with the block kept
	# past it, 160 m off is still detailed ground and LOD 1 has no room.
	var W := Water
	var near0: int = _streamer.near_radius
	var keep0: int = _streamer.keep_radius
	_streamer.near_radius = 4
	_streamer.keep_radius = 6
	_fly_to(home + Vector3(160, 0, 0), Vector3(1, 0, 0))
	var lw := 0
	while lw < 900 and _streamer.has_tile(pt):
		await get_tree().process_frame
		lw += 1
	await _frames(60)
	var shown_lod2: bool = water.has_tile_drawn(pt)
	var bare2: int = water.drawn_on_bare()
	W.drop_lod = 1
	await _frames(60)
	var shown_lod1: bool = water.has_tile_drawn(pt)
	W.drop_lod = -1
	await _frames(60)
	print("[water-gate] water LOD: 160 m off (ground LOD %d), platform water drawn at drop LOD 2 %s (want true), at LOD 1 %s (want false), back %s; past the drop LOD %d (want 0)" % [
			Water.tile_lod(pt, Vector2i(floori(_eye().x / (32.0 * stud)), floori(_eye().z / (32.0 * stud))), _streamer),
			shown_lod2, shown_lod1, water.has_tile_drawn(pt), bare2])
	_streamer.near_radius = near0
	_streamer.keep_radius = keep0
	_fly_to(home + Vector3(400, 0, 0), Vector3(1, 0, 0))
	var waited := 0
	while waited < 900 and (_streamer.has_tile(pt) or water.has_tile_drawn(pt)):
		await get_tree().process_frame
		waited += 1
	var gone: bool = not water.has_tile_drawn(pt)
	var bare: int = water.drawn_on_bare()
	_fly_to(home, Vector3(1, 0, 0))
	waited = 0
	while waited < 900 and not water.has_tile_drawn(pt):
		await get_tree().process_frame
		waited += 1
	print("[water-gate] unload: platform tile water gone far away %s, drawn on bare ground %d (want 0), %d parked; back again %s" % [
			gone, bare, water.parked_count(), water.has_tile_drawn(pt)])
	# Rain (R10, mine_rain.gd): a storm over the platform -- drawn round the
	# player, its drops landing as still water that pools in the pond.
	var rn: MineRain = water.rain
	var landed0 := BrickFluid.rain_landed()
	var pond0 := _platform_fluid(o, w)
	rn.add_storm(Vector2((o.x + 8) * stud, (o.y + 8) * stud), 45.0, 1.0, 600.0, 200.0)
	var rw := 0.0
	for f in 360:
		var f0 := Time.get_ticks_usec()
		await get_tree().process_frame
		rw = maxf(rw, float(Time.get_ticks_usec() - f0) / 1000.0)
	await _shot(dev + "mine_rain.png")
	print("[water-gate] rain: %s; %d drops landed (want > 0), platform water %s -> %s, worst frame %.1f ms" % [
			rn.report(), BrickFluid.rain_landed() - landed0, pond0, _platform_fluid(o, w), rw])
	rn.storms.clear()
	# Snow and ice (MineWaterNext.md 10), the cold forced on: the storm falls
	# as snow, the pond's open top freezes into ice bricks.
	BrickFluid.set_cold_test(true)
	look.call(pm.call(18.0, w + 6.0, 20.0), pm.call(9.0, w, 9.0))
	rn.add_storm(Vector2((o.x + 8) * stud, (o.y + 8) * stud), 45.0, 1.0, 600.0, 200.0)
	var frozen := 0
	for i in 30:
		frozen += rn.freeze_now(64, 24)
		await _frames(4)
	await _frames(90)
	await _shot(dev + "mine_snow_ice.png")
	var iced := 0
	for px in range(o.x + 5, o.x + 13):
		for pz in range(o.y + 5, o.y + 13):
			var ci: Dictionary = BrickFluid.cell_info(Vector3i(px, w, pz))
			if int(ci.fluid) == 0 and int(ci.solid) != 0:
				iced += 1
	print("[water-gate] snow and ice: %s; %d cells froze, pond cells ice %d of 64 (want > 0: it freezes a few at a time), platform water now %s" % [
			rn.report(), frozen, iced, _platform_fluid(o, w)])
	rn.storms.clear()
	BrickFluid.set_cold_test(false)
	# Saving (stage 7): the water written beside the edits, the world made
	# again from its settings, the same water back.
	water.manual = true
	water.step(1)
	var before := _platform_fluid(o, w)
	save_edits(true)
	var s2 := settings.duplicate(true)
	settings = {}
	generate(s2)
	water.manual = true
	# The saved cells applied, the rules paused: running water would run on
	# after a load (as it should) and the count would not be the save's.
	BrickFluid.set_simulating(false)
	water.step(2)
	var after := _platform_fluid(o, w)
	BrickFluid.set_simulating(true)
	print("[water-gate] save: water on the platform %s before, %s after generating again (%s)" % [
			before, after, _save_status])
	print("[water-gate] done")
	get_tree().quit()


## The sea pass: -- --gate=sea (Docs/MineWater.md 14, stages 3 and 4). The
## generated sea drawn by the wave tiers at a coast, a river mouth, a channel
## dug off the sea filling, then the player: swimming, under water, a bucket.
## THE DEEP OCEAN (Docs/MineOcean.md 4): deep water found, the look by
## depth, breath and drowning, a current carrying the swimmer.
func _run_ocean_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.45
	var stud := BrickWorld.get_stud_metres()
	var level := BrickFluid.get_sea_level()
	var e := _eye()
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	# The deepest column on rings out from the spawn, and how much of what
	# was sampled is sea, and deep sea.
	var deep := Vector2i(1 << 30, 0)
	var deepest := 0.0
	var sea_n := 0
	var deep_n := 0
	var all_n := 0
	for ring in range(1, 120):
		var r := ring * 64
		var n := ring * 8
		for i in n:
			var a := TAU * float(i) / float(n)
			var p := c0 + Vector2i(int(cos(a) * r), int(sin(a) * r))
			var d := level - _ground_m(p.x, p.y)
			all_n += 1
			if d > 0.5:
				sea_n += 1
			if d > 40.0:
				deep_n += 1
			if d > deepest:
				deepest = d
				deep = p
		if deepest > 75.0:
			break
	print("[ocean-gate] sampled %d columns: %d sea, %d deeper than 40 m; deepest %.1f m at %s (%.0f m out)" % [
			all_n, sea_n, deep_n, deepest, deep, Vector2(deep - c0).length() * stud])
	if deepest < 40.0:
		print("[ocean-gate] FAIL no sea deeper than 40 m")
		get_tree().quit()
		return
	var dm := Vector3((deep.x + 0.5) * stud, level, (deep.y + 0.5) * stud)
	var floor_m := level - deepest
	# Flying (no breath), the look at three depths.
	set_on_foot(false)
	_fly_to(dm + Vector3(0, 30, 0), Vector3(1, 0, 0))
	walker.pitch = -0.5
	await _frames(240)
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud.visible = false
	await _shot(dev + "ocean_above.png")
	# On the open sea, low: where the brick tiers hand over to the sheet
	# (Docs/MineOcean.md 2.5) -- no hard ring from a low eye.
	_fly_to(dm + Vector3(0, 2.0, 0), Vector3(1, 0, 0.3))
	walker.pitch = -0.2
	await _frames(90)
	await _shot(dev + "ocean_surface.png")
	walker.pitch = -0.6
	await _frames(20)
	await _shot(dev + "ocean_surface_down.png")
	var env: Environment = _rig.env
	var shades := []
	for want in [5.0, 30.0, 60.0]:
		var y := maxf(level - want, floor_m + 2.0)
		_fly_to(Vector3(dm.x, y, dm.z), Vector3(1, 0, 0.3))
		walker.pitch = -0.25
		await _frames(150)
		shades.append(water.dive.shade)
		print("[ocean-gate] at %.0f m: %s, fog %.3f, brightness %.2f; %s" % [
				want, water.dive.report(), env.fog_density, env.adjustment_brightness, water.report()])
		await _shot(dev + "ocean_%dm.png" % int(want))
	var darker: bool = shades[0] < shades[1] and shades[1] < shades[2]
	print("[ocean-gate] look by depth: shade %.2f, %.2f, %.2f (%s)" % [
			shades[0], shades[1], shades[2], "darker going down" if darker else "FAIL not darker going down"])
	# The floor from 4 m over it.
	_fly_to(Vector3(dm.x, floor_m + 4.0, dm.z), Vector3(1, 0, 0.3))
	walker.pitch = -0.4
	await _frames(120)
	await _shot(dev + "ocean_floor.png")
	# Breath: on foot 12 m down, breath nearly gone, survival.
	var was_survival := survival
	survival = true
	set_on_foot(true, Vector3(dm.x, level - 12.0, dm.z))
	await _frames(20)
	water.dive.breath = 0.5
	var hp0: float = pawn.health.total_current()
	await _frames(240)
	var hp1: float = pawn.health.total_current()
	print("[ocean-gate] survival, out of breath 3.5 s: health %.1f -> %.1f (%s); %s" % [
			hp0, hp1, "drowning" if hp1 < hp0 - 3.0 else "FAIL no drowning", water.dive.report()])
	pawn.health.reset()
	survival = false
	water.dive.breath = 0.0
	hp0 = pawn.health.total_current()
	await _frames(120)
	hp1 = pawn.health.total_current()
	print("[ocean-gate] creative, no breath 2 s: health %.1f -> %.1f (%s)" % [
			hp0, hp1, "no drowning" if hp1 >= hp0 - 0.01 else "FAIL drowned in creative"])
	set_on_foot(false)
	_fly_to(Vector3(dm.x, level + 4.0, dm.z), Vector3(1, 0, 0))
	await _frames(30)
	print("[ocean-gate] in air 0.5 s: breath %.1f s (want filling)" % water.dive.breath)
	survival = was_survival
	# A current: the nearest in the regions round the deep point.
	water.currents.gather_all(Vector3(dm.x, level - 20.0, dm.z))
	var cp: Vector3 = water.currents.nearest_point(Vector3(dm.x, level - 20.0, dm.z))
	print("[ocean-gate] %d current(s) within %d regions of %.0f m" % [
			water.currents.count_near(), MineCurrents.NEAR_REGIONS, MineCurrents.REGION_M])
	if cp == Vector3.INF:
		print("[ocean-gate] FAIL no current near the deep water")
	else:
		var push: Vector3 = water.flow_at(cp)
		print("[ocean-gate] current at %s (%.0f m from the deep point): flow %.1f m/s" % [
				cp, Vector2(cp.x - dm.x, cp.z - dm.z).length(), push.length()])
		set_on_foot(true, cp - Vector3.UP * 0.9)
		await _frames(30)
		var p0 := to_local(pawn.feet())
		await _frames(120)
		var p1 := to_local(pawn.feet())
		var v := (p1 - p0).length() / 2.0
		print("[ocean-gate] swimmer in the current: %.1f m/s over 2 s (%s), swimming %s" % [
				v, "carried" if v > 3.0 else "FAIL not carried", pawn.moves != null and pawn.moves.swimming])
		set_on_foot(false)
		var dir := push.normalized() if push.length() > 0.1 else Vector3(1, 0, 0)
		var side := dir.cross(Vector3.UP).normalized()
		_fly_to(cp - dir * 6.0 + side * 3.0 + Vector3.UP * 1.0, (dir - side * 0.4).normalized())
		walker.pitch = -0.05
		await _frames(120)
		await _shot(dev + "ocean_current.png")
	print("[ocean-gate] done; %s" % water.report())
	get_tree().quit()


func _run_sea_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	var stud := BrickWorld.get_stud_metres()
	var sea_b := BrickFluid.get_sea_course()
	var level := BrickFluid.get_sea_level()
	print("[sea-gate] sea on %s at %.2f m (course %d); first shore field %.0f ms" % [
			water.sea_on, level, sea_b, water.last_field_ms])
	# A coast: out from the spawn until the ground is a few bricks under the
	# sea, the last dry column before it the shore.
	var e := _eye()
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var coast := Vector2i(1 << 30, 0)
	var shore := Vector2i.ZERO          ## the last dry column before it
	var dir := Vector2.ZERO
	for a in 16:
		var d := Vector2(cos(a * TAU / 16.0), sin(a * TAU / 16.0))
		var dry := false
		var last_dry := Vector2i.ZERO
		for r in range(0, 12000, 4):
			var p := c0 + Vector2i(d * r)
			var h := BrickTerrain.surface_plate(p.x, p.y)
			if h >= sea_b * 3:
				dry = true
				last_dry = p
			elif dry and h < sea_b * 3 - 9:
				coast = p
				shore = last_dry
				dir = d
				break
		if coast.x != 1 << 30:
			break
	if coast.x == 1 << 30:
		print("[sea-gate] FAIL no coast within 12000 studs")
		get_tree().quit()
		return
	set_on_foot(false)
	var cm := Vector3((coast.x + 0.5) * stud, level, (coast.y + 0.5) * stud)
	var from := cm - Vector3(dir.x, 0, dir.y) * 26.0 + Vector3(0, 9, 0)
	_fly_to(from, Vector3(dir.x, 0, dir.y))
	walker.pitch = -0.3
	var moves0: int = water.field_moves
	for i in 600:
		await get_tree().process_frame
		if water.field_moves > moves0 and i > 120:
			break
	await _frames(60)
	print("[sea-gate] coast at %s (%.0f m out); field moved %d times, last %.0f ms; %s" % [
			coast, Vector2(coast - c0).length() * stud, water.field_moves - moves0,
			water.last_field_ms, water.report()])
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	await _shot(dev + "sea_coast.png")
	# The beach close by, three times a second apart: the swash running up
	# the sand and back (water.gdshader swash_delay).
	var shore_m := Vector3((shore.x + 0.5) * stud, level, (shore.y + 0.5) * stud)
	var along := Vector3(-dir.y, 0, dir.x)
	walker.place(to_global(shore_m - Vector3(dir.x, 0, dir.y) * 3.0 + along * 4.0 + Vector3(0, 1.6, 0)),
			(Vector3(dir.x, 0, dir.y) * 0.6 - along).normalized())
	walker.pitch = -0.35
	await _frames(40)
	for k in 3:
		await _shot(dev + "sea_beach_%d.png" % k)
		await _frames(60)
	# Low over the real band (Docs/MineWater.md 11.9), looking out along it:
	# its pieces must be flat tops riding the wave, as the tiers' are.
	walker.place(to_global(shore_m + Vector3(dir.x, 0, dir.y) * 1.5 + Vector3(0, 1.2, 0)),
			(Vector3(dir.x, 0, dir.y) * 0.5 + along).normalized())
	walker.pitch = -0.12
	await _frames(40)
	await _shot(dev + "sea_band_low.png")
	# Looking down at the shallows from 2.4 m (see-through water, MineWater.md
	# 7.4): near and far water alike tinted by the water looked through, no
	# line where one tier hands over to the next (the user, 2026-11-23).
	walker.place(to_global(shore_m + Vector3(dir.x, 0, dir.y) * 2.0 + Vector3(0, 2.4, 0)),
			Vector3(dir.x, 0, dir.y))
	walker.pitch = -0.75
	await _frames(40)
	await _shot(dev + "sea_look_down.png")
	# Along the shallows, low: past the real band's square the tiers draw
	# the sea; both must look alike (the user, 2026-11-23: clear past a line).
	walker.place(to_global(shore_m + Vector3(dir.x, 0, dir.y) * 2.0 + Vector3(0, 2.4, 0)),
			(Vector3(dir.x, 0, dir.y) * 0.3 + along).normalized())
	walker.pitch = -0.3
	await _frames(40)
	await _shot(dev + "sea_look_along.png")
	WaterShaders.set_debug(true)
	await _frames(2)
	await _shot(dev + "sea_look_along_alpha.png")
	WaterShaders.set_debug(false)
	# The user's video settings: MSAA 2x, FXAA.
	var vp := get_viewport()
	var msaa0 := vp.msaa_3d
	vp.msaa_3d = Viewport.MSAA_2X
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	await _frames(10)
	await _shot(dev + "sea_look_along_msaa.png")
	vp.msaa_3d = msaa0
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	walker.place(to_global(shore_m + Vector3(dir.x, 0, dir.y) * 1.0 + Vector3(0, 1.2, 0)),
			(Vector3(dir.x, 0, dir.y) + along * 0.4).normalized())
	walker.pitch = -0.15
	await _frames(20)
	await _shot(dev + "sea_band_out.png")
	water._water_mat.set_shader_parameter("debug_band", true)
	await _frames(2)
	await _shot(dev + "sea_band_out_tint.png")
	water._water_mat.set_shader_parameter("debug_band", false)
	# The same with big waves: the band's pieces must step like the tiers'.
	var gain0: float = water.sea.wave_gain
	water.sea.wave_gain = gain0 * 4.0
	water.sea.push_waves()
	await _frames(30)
	await _shot(dev + "sea_band_big.png")
	water._water_mat.set_shader_parameter("debug_band", true)
	await _frames(2)
	await _shot(dev + "sea_band_big_tint.png")
	water._water_mat.set_shader_parameter("debug_band", false)
	# A pillar in deep water, big waves: the band round it beside the tiers.
	var pc := coast + Vector2i((dir * 6.0).round())
	var plo := Vector3i(pc.x, (sea_b - 12) * 3, pc.y)
	var phi := Vector3i(pc.x + 1, (sea_b + 2) * 3, pc.y + 1)
	terrain_edited(BrickTerrain.fill_box(plo, phi, 4, false))
	var pm := Vector3((pc.x + 1) * stud, level, (pc.y + 1) * stud)
	walker.place(to_global(pm - Vector3(dir.x, 0, dir.y) * 5.0 + along * 2.0 + Vector3(0, 2.0, 0)),
			(Vector3(dir.x, 0, dir.y) - along * 0.3).normalized())
	walker.pitch = -0.3
	await _frames(60)
	await _shot(dev + "sea_pillar_big.png")
	water._water_mat.set_shader_parameter("debug_band", true)
	await _frames(2)
	await _shot(dev + "sea_pillar_big_tint.png")
	water._water_mat.set_shader_parameter("debug_band", false)
	# No bricks on water (R3, decision A): one laid sideways off the pillar
	# over deep water is refused; one on the sea floor goes.
	var size0: int = builder.size_i
	builder.size_i = 1          # the 1x1 brick (MineBuilder.SHAPES)
	var deep_to := Vector3i(pc.x + 2, sea_b - 1, pc.y)
	var fx := pc.x + 5
	var fp := BrickTerrain.surface_plate(fx, pc.y)
	var floor_to := Vector3i(fx, floori(fp / 3.0) + (1 if posmod(fp, 3) == 2 else 0), pc.y)
	var refused: bool = builder.floats_on_water(deep_to)
	var allowed: bool = not builder.floats_on_water(floor_to)
	builder.size_i = size0
	print("[sea-gate] no bricks on water: sideways over deep water refused %s, on the sea floor allowed %s" % [
			refused, allowed])
	water.sea.wave_gain = gain0
	water.sea.push_waves()
	# A river mouth: a river column under the sea line near the coast.
	var river := Vector2i(1 << 30, 0)
	for r in range(16, 6000, 16):
		for a in 24:
			var p := coast + Vector2i(Vector2(cos(a * TAU / 24.0), sin(a * TAU / 24.0)) * r)
			# Narrow sea (what plays as a river, whatever its biome): a
			# brick under the sea line, dry ground within 24 studs both ways
			# along x or along z (water 5-17 m wide).
			if BrickTerrain.surface_plate(p.x, p.y) >= (sea_b - 1) * 3:
				continue
			var dry := func(q: Vector2i) -> bool: return BrickTerrain.surface_plate(q.x, q.y) >= sea_b * 3
			var narrow_x := false
			var narrow_z := false
			for ax in 2:
				var stepv := Vector2i(1, 0) if ax == 0 else Vector2i(0, 1)
				var lo_dry := false
				var hi_dry := false
				for k in range(7, 25):
					lo_dry = lo_dry or dry.call(p - stepv * k)
					hi_dry = hi_dry or dry.call(p + stepv * k)
				if lo_dry and hi_dry:
					if ax == 0:
						narrow_x = true
					else:
						narrow_z = true
			if narrow_x != narrow_z:
				river = p
				break
		if river.x != 1 << 30:
			break
	if river.x != 1 << 30:
		var rm := Vector3((river.x + 0.5) * stud, level, (river.y + 0.5) * stud)
		_fly_to(rm + Vector3(-14, 10, -14), Vector3(1, 0, 1).normalized())
		walker.pitch = -0.45
		await _frames(150)
		print("[sea-gate] river mouth at %s, water there %d" % [river, water.fluid_at(rm - Vector3(0, 0.2, 0))])
		await _shot(dev + "sea_river.png")
		# Rivers calm (MineWaterNext.md 11): the river's surface over 4 s
		# moves a few cm (the ripple), where open sea a coast away swings
		# much more. The CPU's height, the one swimmers and floaters ride.
		# The search finds the mouth (open water one way, where the swell
		# rightly comes in): step up the river, along its open axis, to where
		# no open water is within 16 m any way -- the inside of the river.
		var inside := Vector2.INF
		var opens := []
		for o in [Vector2(16, 0), Vector2(-16, 0), Vector2(0, 16), Vector2(0, -16)]:
			opens.append(snappedf(BrickWave.shore_distance(rm.x + o.x, rm.z + o.y), 0.1))
		print("[sea-gate] the mouth: shore distance 16 m out four ways %s" % [opens])
		for o in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
			for k in range(1, 60):
				var q: Vector2 = Vector2(rm.x, rm.z) + o * k * 1.4
				var qs := Vector2i(floori(q.x / stud), floori(q.y / stud))
				if BrickTerrain.surface_plate(qs.x, qs.y) >= (sea_b - 1) * 3:
					break
				var widest := 0.0
				for d: Vector2 in [Vector2(16, 0), Vector2(-16, 0), Vector2(0, 16), Vector2(0, -16)]:
					widest = maxf(widest, BrickWave.shore_distance(q.x + d.x, q.y + d.y))
				if widest < 5.0 and BrickWave.shore_distance(q.x, q.y) > 0.5:
					inside = q
					break
			if inside != Vector2.INF:
				break
		if inside != Vector2.INF:
			print("[sea-gate] inside the river at %.1f, %.1f (%.0f m up from the mouth)" % [
					inside.x, inside.y, inside.distance_to(Vector2(rm.x, rm.z))])
			rm = Vector3(inside.x, level, inside.y)
		else:
			# Open water within 16 m everywhere up it: a bend of the coast
			# the search took for a river (the default seed's), not a river.
			print("[sea-gate] no point inside it with no open water in 16 m: a coast, not a river (its swing below is the sea's)")
		var rlo := INF
		var rhi := -INF
		var slo := INF
		var shi := -INF
		var sea_p := Vector2((coast.x + dir.x * 120.0) * stud, (coast.y + dir.y * 120.0) * stud)
		for i in 40:
			var tt := float(i) * 0.1
			var hr := BrickWave.height_at(rm.x, rm.z, tt)
			var hs := BrickWave.height_at(sea_p.x, sea_p.y, tt)
			rlo = minf(rlo, hr)
			rhi = maxf(rhi, hr)
			slo = minf(slo, hs)
			shi = maxf(shi, hs)
		print("[sea-gate] river calm: river swings %.3f m (want < 0.08), open sea %.3f m, shore distance %.1f m" % [
				rhi - rlo, shi - slo, BrickWave.shore_distance(rm.x, rm.z)])
		_fly_to(rm + Vector3(-6, 2.5, -6), Vector3(1, 0, 1).normalized())
		walker.pitch = -0.25
		await _frames(90)
		await _shot(dev + "sea_river_low.png")
		# Back to the coast: the channel below digs there.
		_fly_to(Vector3((coast.x + 0.5) * stud, level + 6.0, (coast.y + 0.5) * stud), Vector3(dir.x, 0, dir.y))
		await _frames(200)
	else:
		print("[sea-gate] no river under the sea line within 6000 studs of the coast")
	# A channel dug off the sea, 3 studs wide, 14 long, two bricks under the
	# sea line: from just off the shore into the dry land, and the sea runs in.
	var back := -dir
	var side := Vector2(-back.y, back.x)
	var start := shore + Vector2i((dir * 3.0).round())
	for i in 14:
		var p := start + Vector2i((back * i).round())
		for w in range(-1, 2):
			var q := p + Vector2i((side * w).round())
			var h := BrickTerrain.surface_plate(q.x, q.y)
			var r: Dictionary = BrickTerrain.fill_box(Vector3i(q.x, (sea_b - 2) * 3, q.y),
					Vector3i(q.x, maxi(h, (sea_b - 2) * 3), q.y), 0, false)
			terrain_edited(r)
	water.manual = true
	water.step(60)
	await _frames(30)
	var wet := 0
	var calm := 0
	for i in range(2, 14):
		var p := start + Vector2i((back * i).round())
		var ci: Dictionary = BrickFluid.cell_info(Vector3i(p.x, sea_b - 2, p.y))
		if int(ci.fluid) == 1:
			wet += 1
			if not bool(ci.ocean):
				calm += 1
	print("[sea-gate] channel: %d of 12 cells along it wet (%d calm, drawn by the fluid mesher), %s" % [
			wet, calm, water.report()])
	var chm := Vector3((start.x + back.x * 7 + 0.5) * stud, level, (start.y + back.y * 7 + 0.5) * stud)
	_fly_to(chm + Vector3(side.x, 0, side.y) * 4.0 + Vector3(0, 4, 0), -Vector3(side.x, 0, side.y))
	walker.pitch = -0.6
	await _frames(40)
	await _shot(dev + "sea_channel.png")
	# A SOURCE ON THE BEACH running into the sea (the user, 2026-12-04: "a
	# water source brick with water streaming into the ocean ... odd"): a
	# source six studs up the shore from the water, its stream left to run
	# into the sea, then how much of it lies on the sea (wet cells past the
	# shore that are not the ocean's) and pictures from above and low.
	# 20 studs along the coast from the channel dug above, so the stream
	# meets the open sea and not the channel's calm water.
	# The dry column nearest 20 studs along the coast whose neighbour is open
	# sea (a brick deep or more), and which way that sea lies.
	var want := shore + Vector2i((side * 20.0).round())
	var spill_at := shore
	var sea_dir := dir
	var best := 1 << 30
	for qz in range(-30, 31):
		for qx in range(-30, 31):
			var q := want + Vector2i(qx, qz)
			if BrickTerrain.surface_plate(q.x, q.y) < sea_b * 3:
				continue
			for nd in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var n: Vector2i = q + nd
				if BrickTerrain.surface_plate(n.x, n.y) < sea_b * 3 - 3 and qx * qx + qz * qz < best:
					best = qx * qx + qz * qz
					spill_at = q
					sea_dir = Vector2(nd)
	# Two studs up the beach from that waterline.
	spill_at -= Vector2i((sea_dir * 2.0).round())
	var spill_b := ceili(float(BrickTerrain.surface_plate(spill_at.x, spill_at.y)) / 3.0)
	var spill_m := Vector3((spill_at.x + 0.5) * stud, level, (spill_at.y + 0.5) * stud)
	var sd3 := Vector3(sea_dir.x, 0, sea_dir.y)
	# The same view before the source: what the beach and sea there are
	# without it.
	_fly_to(spill_m - sd3 * 3.0 + Vector3(0, 3.5, 0), sd3)
	walker.pitch = -0.55
	await _frames(40)
	await _shot(dev + "sea_spill_before.png")
	BrickFluid.place(Vector3i(spill_at.x, spill_b, spill_at.y), 1, BrickFluid.SOURCE, 3)
	water.step(150)
	await _frames(30)
	var on_sea := 0
	var on_sea_cells := []
	for dz in range(-12, 13):
		for dx in range(-12, 13):
			var q := spill_at + Vector2i(dx, dz)
			if BrickTerrain.surface_plate(q.x, q.y) >= sea_b * 3:
				continue   # dry land: the stream's own bed
			for b in range(sea_b - 1, sea_b + 2):
				var ci: Dictionary = BrickFluid.cell_info(Vector3i(q.x, b, q.y))
				if int(ci.fluid) == 1 and not bool(ci.ocean):
					on_sea += 1
					if on_sea_cells.size() < 6:
						on_sea_cells.append([q, b, int(ci.kind), int(ci.amount)])
	print("[sea-gate] spill: a source at %s course %d (the sea's %d); %d of its cells lie over the sea's columns %s" % [
			spill_at, spill_b, sea_b, on_sea, on_sea_cells])
	_fly_to(spill_m - sd3 * 3.0 + Vector3(0, 3.5, 0), sd3)
	walker.pitch = -0.55
	await _frames(40)
	await _shot(dev + "sea_spill.png")
	# Who draws what: the wave tiers orange, the fluid mesher blue.
	WaterShaders.set_debug(true)
	await _frames(10)
	await _shot(dev + "sea_spill_alpha.png")
	WaterShaders.set_debug(false)
	# Low, from out over the sea, looking back at the stream's mouth.
	_fly_to(Vector3(spill_m.x, level + 1.3, spill_m.z) + sd3 * 6.0, -sd3)
	walker.pitch = -0.15
	await _frames(40)
	await _shot(dev + "sea_spill_low.png")
	water.manual = false
	# Swimming: the pawn put three metres under the sea, off the coast.
	var dc := coast
	for r in range(0, 3000, 4):
		var p := coast + Vector2i(dir * r)
		if _ground_m(p.x, p.y) < level - 3.5:
			dc = p
			break
	var deep := Vector3((dc.x + 0.5) * stud, level - 3.0, (dc.y + 0.5) * stud)
	set_on_foot(true, deep)
	await _frames(20)
	var under: bool = water.fluid_at(_eye()) == 1
	var feet_t := to_local(pawn.feet())
	var fc := BrickFluid.cell_of(feet_t + Vector3.UP * 0.05)
	print("[sea-gate] swimmer put at %s, feet %s (ground %.1f m), cell %s %s, surface %.2f, probe set %s" % [
			deep, feet_t, _ground_m(fc.x, fc.z), fc, BrickFluid.cell_info(fc),
			water.surface_at(feet_t + Vector3.UP * 0.05), Pawn.water_probe.is_valid()])
	await _shot(dev + "sea_underwater.png")
	await _frames(150)
	var top: float = water.surface_at(to_local(pawn.feet()) + Vector3.UP * 0.05)
	print("[sea-gate] swim: under water at first %s, swimming %s, eye %.2f m over the surface after 3 s (want about +0.1)" % [
			under, pawn.moves != null and pawn.moves.swimming, _eye().y - top])
	# A bucket: filled from the sea, poured on dry land.
	set_on_foot(false)
	_fly_to(cm - Vector3(dir.x, 0, dir.y) * 2.0 + Vector3(0, 2.2, 0), Vector3(dir.x, 0, dir.y))
	walker.pitch = -0.8
	await _frames(10)
	builder.set_active(true)
	builder.select(&"bucket")
	var filled: bool = builder.take_fluid()
	var held: int = builder.bucket_tiles()
	var land := shore - Vector2i((dir * 10.0).round())
	_fly_to(Vector3((land.x + 0.5) * stud, _ground_m(land.x, land.y) + 2.0, (land.y + 0.5) * stud),
			-Vector3(dir.x, 0, dir.y))
	walker.pitch = -1.45
	await _frames(10)
	builder.update_target()
	print("[sea-gate] pour target %s" % builder.target)
	var poured: bool = builder.place_target()
	water.step(1)
	print("[sea-gate] bucket: filled from the sea %s (%d tiles), poured %s (%d left), %s" % [
			filled, held, poured, builder.bucket_tiles(), builder.log_blocks.slice(-3)])
	builder.set_active(false)
	view.process_mode = Node.PROCESS_MODE_INHERIT
	_hud_layer.visible = true
	print("[sea-gate] done")
	get_tree().quit()


## The generated-fluid pass: -- --gate=gen (Docs/MineWater.md stage 8).
## Springs out of cliff faces near the spawn once their tiles are primed,
## and a lava pool in a deep cave, seen down a shaft dug to it.
func _run_gen_gate() -> void:
	await _frames(10)
	# The ground's collapse is paused (this pass is about the water): with it,
	# the 120 m shaft dug to the lava crashed the scene about half the runs
	# (2026-11-19, no backtrace; not the water's thread, which reports its own
	# crashes now). `--with-collapse` runs it to reproduce that.
	if not "--with-collapse" in OS.get_cmdline_user_args() and collapse != null:
		collapse.process_mode = Node.PROCESS_MODE_DISABLED
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	var stud := BrickWorld.get_stud_metres()
	var course := BrickWorld.get_plate_metres() * 3.0
	set_on_foot(false)
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	for i in 240:
		await get_tree().process_frame
	print("[gen-gate] primed %d tiles; %s" % [water.primed_count, water.report()])
	# A spring: running water, not the sea, in a tile near the eye.
	var e := _eye()
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var spring := Vector3i(1 << 30, 0, 0)
	var sea_b := BrickFluid.get_sea_course()
	var best_d := 1 << 30
	for dz in range(-96, 97):
		for dx in range(-96, 97):
			var p := c0 + Vector2i(dx, dz)
			var top := floori(BrickTerrain.surface_plate(p.x, p.y) / 3.0)
			if top < sea_b + 2 or dx * dx + dz * dz >= best_d:
				continue
			for k in range(0, 3):
				var ci: Dictionary = BrickFluid.cell_info(Vector3i(p.x, top + k, p.y))
				if int(ci.fluid) == 1 and not bool(ci.ocean):
					spring = Vector3i(p.x, top + k, p.y)
					best_d = dx * dx + dz * dz
					break
	if spring.x != 1 << 30:
		var sm := Vector3((spring.x + 0.5) * stud, spring.y * course, (spring.z + 0.5) * stud)
		walker.place(to_global(sm + Vector3(-6, 5, -6)), Vector3(1, 0, 1).normalized())
		walker.pitch = -0.5
		await _frames(60)
		print("[gen-gate] water from a spring at %s (%.0f m from the spawn view)" % [
				spring, Vector2(spring.x - c0.x, spring.z - c0.y).length() * stud])
		await _shot(dev + "gen_spring.png")
	else:
		print("[gen-gate] FAIL no spring water within 160 studs")
	# A lava pool: cave air under the lava line near the spawn.
	var lava_b := floori((float(settings.gen.get("sea_m", 20.0)) + float(settings.gen.get("lava_m", -4.0))) / course)
	var pool := Vector2i(1 << 30, 0)
	for r in range(0, 2000, 4):
		for a in 16:
			var p := c0 + Vector2i(Vector2(cos(a * TAU / 16.0), sin(a * TAU / 16.0)) * r)
			if int(BrickFluid.cell_info(Vector3i(p.x, lava_b - 1, p.y)).fluid) == 2:
				pool = p
				break
		if pool.x != 1 << 30:
			break
	if pool.x == 1 << 30:
		print("[gen-gate] FAIL no lava pool within 2000 studs")
	else:
		if "--no-water" in OS.get_cmdline_user_args():
			# Bisecting a crash: the water stopped before the shaft is dug.
			water.process_mode = Node.PROCESS_MODE_DISABLED
			water.manual = true
		# A shaft 4 x 4 down to just over the lava, to look into the cave.
		var top := BrickTerrain.surface_plate(pool.x, pool.y)
		for z in range(pool.y - 2, pool.y + 2):
			var r: Dictionary = BrickTerrain.fill_box(Vector3i(pool.x - 2, lava_b * 3, z),
					Vector3i(pool.x + 1, top + 3, z), 0, false)
			terrain_edited(r)
		var pm := Vector3((pool.x + 0.5) * stud, lava_b * course, (pool.y + 0.5) * stud)
		walker.place(to_global(pm + Vector3(0.2, 3.0, 0.2)), Vector3(1, 0, 0))
		walker.pitch = -1.45
		# The deep tier (terrain_deep.gd) streams the caves round the eye once
		# it is under ground: time for it.
		for i in 420:
			await get_tree().process_frame
		print("[gen-gate] lava pool at %s course %d, %.0f m down from the surface; %s" % [
				pool, lava_b - 1, (top / 3.0 - lava_b) * course, water.report()])
		await _shot(dev + "gen_lava.png")
		walker.place(to_global(Vector3(pm.x + 0.2, (top + 6) * BrickWorld.get_plate_metres(), pm.z + 0.2)), Vector3(1, 0, 0))
		walker.pitch = -1.5
		await _frames(30)
		await _shot(dev + "gen_lava_top.png")

	# A lake over the sea (stage 8), nearest the spawn.
	var lake := Vector2i(1 << 30, 0)
	var lake_top := 0
	for r in range(0, 3000, 16):
		for a in 32:
			var p := c0 + Vector2i(Vector2(cos(a * TAU / 32.0), sin(a * TAU / 32.0)) * r)
			var lt := BrickFluid.lake_top(p.x, p.y)
			if lt != -2147483648:
				lake = p
				lake_top = lt
				break
		if lake.x != 1 << 30:
			break
	if lake.x == 1 << 30:
		print("[gen-gate] FAIL no lake within 3000 studs")
	else:
		var lm := Vector3((lake.x + 0.5) * stud, (lake_top + 1) * course, (lake.y + 0.5) * stud)
		walker.place(to_global(lm + Vector3(-14, 8, -14)), Vector3(1, 0, 1).normalized())
		walker.pitch = -0.45
		for i in 240:
			await get_tree().process_frame
		print("[gen-gate] lake at %s, level course %d (%.1f m over the sea), water there %d" % [
				lake, lake_top, (lake_top + 1) * course - BrickFluid.get_sea_level(),
				water.fluid_at(lm - Vector3(0, 0.2, 0))])
		await _shot(dev + "gen_lake.png")
	# A cave pool: water in cave air under the ground near the spawn, seen
	# down a shaft dug to just over it.
	var pool_at := Vector3i(1 << 30, 0, 0)
	for r in range(0, 400, 6):
		for a in 16:
			var p := c0 + Vector2i(Vector2(cos(a * TAU / 16.0), sin(a * TAU / 16.0)) * r)
			var top := floori(BrickTerrain.surface_plate(p.x, p.y) / 3.0)
			for b in range(top - 40, top - 4):
				var ci: Dictionary = BrickFluid.cell_info(Vector3i(p.x, b, p.y))
				if int(ci.fluid) != 1 or bool(ci.ocean) or int(ci.solid) != 0:
					continue
				# Cave air over it, four courses: room for the eye.
				var room := true
				for k in range(1, 5):
					var up: Dictionary = BrickFluid.cell_info(Vector3i(p.x, b + k, p.y))
					if int(up.fluid) != 0 or int(up.capacity) < 3:
						room = false
						break
				if room:
					pool_at = Vector3i(p.x, b, p.y)
					break
			if pool_at.x != 1 << 30:
				break
		if pool_at.x != 1 << 30:
			break
	if pool_at.x == 1 << 30:
		print("[gen-gate] FAIL no cave pool within 400 studs")
	else:
		var ptop := BrickTerrain.surface_plate(pool_at.x, pool_at.z)
		# In the cave over it (nothing dug: a shaft through the pools higher
		# up let their water pour down onto the eye).
		var pp := Vector3((pool_at.x + 0.5) * stud, (pool_at.y + 1) * course, (pool_at.z + 0.5) * stud)
		walker.place(to_global(pp + Vector3(0.0, 0.9, 0.0)), Vector3(1, 0, 0))
		walker.pitch = -0.7
		for i in 420:
			await get_tree().process_frame
		print("[gen-gate] cave pool at %s, %.0f m under the ground; deep tier %s" % [
				pool_at, (ptop / 3.0 - pool_at.y) * course, _deep.report()])
		await _shot(dev + "gen_pool.png")
	view.process_mode = Node.PROCESS_MODE_INHERIT
	_hud_layer.visible = true
	print("[gen-gate] done")
	get_tree().quit()


## Water and lava on the platform: [cells, tiles of water, tiles of lava].
func _platform_fluid(o: Vector2i, w: int) -> Array:
	var cells := 0
	var wt := 0
	var lt := 0
	for x in range(-31, 32):
		for z in range(-31, 32):
			for b in range(w, w + 7):
				var c: Dictionary = BrickFluid.cell_info(Vector3i(o.x + x, b, o.y + z))
				if int(c.fluid) == 0:
					continue
				cells += 1
				if int(c.fluid) == 1:
					wt += int(c.amount)
				else:
					lt += int(c.amount)
	return [cells, wt, lt]


func _pond_units(o: Vector2i, w: int) -> int:
	var n := 0
	for x in range(5, 13):
		for z in range(5, 13):
			var c: Dictionary = BrickFluid.cell_info(Vector3i(o.x + x, w, o.y + z))
			if int(c.fluid) == 1:
				n += int(c.amount)
	return n


## Build mode, as a player would: fly a little above the ground looking down
## at it, place a pillar, break a block out of it, picture it.
## -- --gate=mega: the Mega Pickaxe against the pickaxe, looking down at flat
## ground: the plate cells one break clears, and the hold repeat of each.
## -- --gate=multibreak: MANY BRICKS BROKEN AT ONCE against one (the user,
## 2026-11-27: one brick at a time is near instant, several at once lag from
## when they should go to when they do). Each way of breaking, on fresh ground
## a tile apart, timed from the trigger to: the edit landing in the field
## (terrain_edited; its parts' ms), every tile and deep section it changed
## DRAWN at the generation it set (the hole seen), and the frames meanwhile
## (worst, and over 25 ms). A report, not checks.
## The light-only rewrites (Docs/HandoffEditCells.md 5c) a gate saw.
func _light_only_line() -> String:
	var st: Dictionary = BrickTerrain.relight_stats()
	return "light-only rewrites %s: %d drawn, %d drawn from the relight's own bake (geometry changed), %d baked again instead %s; relight_tile calls %d (%d baked first, %d of them light only), regions relit %d" % [
			"on" if _streamer.light_only else "off", _streamer.light_rewrites, _streamer.light_baked,
			_streamer.light_fallbacks, _streamer.light_fallback_why, int(st.relight_calls),
			int(st.get("relight_rebakes", 0)), int(st.get("relight_rebake_light", 0)), int(st.relight_regions)] \
			+ "; light swaps on the main thread %.2f ms mean, worst %.2f" % [
			_streamer.light_apply_sum_ms / maxf(1.0, _streamer.light_rewrites), _streamer.light_apply_worst_ms]


## The nearest column to `c` (within 12 studs) with level ground round it: a
## gate that flies there and looks down has something in reach. On a cliff's
## edge the look went past the ledge and the hand broke nothing (2026-12-23).
func _level_spot(c: Vector2i) -> Vector2i:
	var best := c
	var best_rough := INF
	for ring in 13:
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				var lo := INF
				var hi := -INF
				for ox in range(-3, 4):
					for oz in range(-4, 4):
						var g := _ground_m(c.x + dx + ox, c.y + dz + oz)
						lo = minf(lo, g)
						hi = maxf(hi, g)
				if hi - lo < best_rough - 0.001:
					best_rough = hi - lo
					best = c + Vector2i(dx, dz)
		if best_rough <= BrickWorld.get_plate_metres() * 3.01:
			break
	return best


func _run_multibreak_gate() -> void:
	await _frames(60)
	set_on_foot(false)
	await _frames(30)
	var stud := BrickWorld.get_stud_metres()
	var e0 := _eye()
	var c0 := Vector2i(floori(e0.x / stud), floori(e0.z / stud))
	var tile := BrickTerrain.get_tile_studs()
	edit_log_on = true
	var ways := ["shot", "pickaxe", "hand_block", "mega_pickaxe", "grenade", "grenade", "mega_pickaxe"]
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--ways="):
			ways = Array(arg.get_slice("=", 1).split(","))
	var k := 0
	var summary: Array[String] = []
	for way in ways:
		k += 1
		# Fresh ground, a tile and a half on each time (mid tile: one tile's edit).
		@warning_ignore("integer_division")
		var c := _level_spot(c0 + Vector2i(k * tile + tile / 2, tile / 2))
		var g := _ground_m(c.x, c.y)
		_fly_to(Vector3((c.x + 0.5) * stud, g + 2.0, (c.y + 0.5) * stud), Vector3(0, 0, -1))
		walker.pitch = -1.45
		# Let streaming round the new spot settle: the edit must not wait
		# behind first bakes (that is a different lag, the flight gate's).
		for f in 600:
			await get_tree().process_frame
			if f > 60 and _streamer._tasks.is_empty() and _streamer._swaps.is_empty() and _streamer._dirty.is_empty():
				break
		await _frames(20)
		if "--multibreak-shots" in OS.get_cmdline_user_args():
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(UserPaths.DEV + "multibreak_%d_%s_before.png" % [k, way])
		edit_log.clear()
		var edits0 := BrickTerrain.get_edit_count()
		var t0 := Time.get_ticks_usec()
		var ok := false
		match way:
			"shot":
				_mine(Vector3((c.x + 0.5) * stud, g - 0.05, (c.y + 0.5) * stud), Vector3.DOWN, null)
				ok = true
			"grenade":
				blast(to_global(Vector3((c.x + 0.5) * stud, g, (c.y + 0.5) * stud)), 1.2)
				ok = true
			"mega_hold", "pick_hold":
				# Held down: a break every _break_repeat for a second (below).
				builder.set_active(true)
				builder.select(&"mega_pickaxe" if way == "mega_hold" else &"pickaxe")
				ok = true
			"hand_block":
				builder.set_active(true)
				builder.update_target()
				var id := ItemCatalog.block_item(int(builder.target.get("material", 0)))
				builder.select(id if id != &"" else &"dirt")
				builder.update_target()
				ok = builder.break_target()
			_:
				builder.set_active(true)
				builder.select(StringName(way))
				builder.update_target()
				var tk := str(builder.target.keys())
				ok = builder.break_target()
				print("[multibreak]    %s: hand %s, target %s, log %s" % [way, builder.hand_kind(), tk,
						builder.log_blocks.slice(-1)])
		var landed := -1.0
		var seen := -1.0
		var worst := 0.0
		var slow := 0
		var frames := 0
		var last := Time.get_ticks_usec()
		var held := 0
		for f in 300:
			if way.ends_with("_hold") and (Time.get_ticks_usec() - t0) < 1000000 					and (Time.get_ticks_usec() - t0) / 1000000.0 >= held * builder._break_repeat():
				builder.update_target()
				if builder.break_target():
					held += 1
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			var ms := (now - last) / 1000.0
			last = now
			frames += 1
			worst = maxf(worst, ms)
			if ms > 25.0:
				slow += 1
			if landed < 0.0 and not edit_log.is_empty():
				landed = (int(edit_log[0].t) - t0) / 1000.0
				if "--multibreak-shots" in OS.get_cmdline_user_args():
					# The frame it landed (the tile not yet rebuilt): what is seen.
					await RenderingServer.frame_post_draw
					get_viewport().get_texture().get_image().save_png(UserPaths.DEV + "multibreak_%d_%s_landed.png" % [k, way])
			if landed >= 0.0 and seen < 0.0 and (not way.ends_with("_hold") or now - t0 > 1000000):
				var all := true
				for ed: Dictionary in edit_log:
					for cc in ed.get("want", {}):
						if int(_streamer.drawn_gen.get(cc, -1)) < int(ed.want[cc]):
							all = false
					for dk in ed.get("deep", {}):
						if int(_deep.drawn_gen.get(dk, -1)) < int(ed.deep[dk]):
							all = false
				if all:
					seen = (now - t0) / 1000.0
					if "--multibreak-shots" in OS.get_cmdline_user_args():
						await _frames(3)
						await RenderingServer.frame_post_draw
						get_viewport().get_texture().get_image().save_png(UserPaths.DEV + "multibreak_%d_%s_drawn.png" % [k, way])
			if seen >= 0.0 and f > int(seen / 16.0) + 30:
				break
		builder.set_active(false)
		if held > 0:
			print("[multibreak]    %s: %d breaks in the second held (hole drawn = the LAST one's, from the first)" % [way, held])
		var cells := BrickTerrain.get_edit_count() - edits0
		var tiles_n := 0
		var deep_n := 0
		var parts := {}
		for ed: Dictionary in edit_log:
			tiles_n += (ed.get("want", {}) as Dictionary).size()
			deep_n += (ed.get("deep", {}) as Dictionary).size()
			for p in ed.parts:
				parts[p] = float(parts.get(p, 0.0)) + float(ed.parts[p])
		var pp: Array[String] = []
		for p in parts:
			if float(parts[p]) >= 0.005:
				pp.append("%s %.2f" % [p, parts[p]])
		var nb := 0
		for ed: Dictionary in edit_log:
			nb += 1 if ed.has("batch") else 0
		pp.append("batches %d" % nb if edit_batch else "each at once")
		var line := "%-13s ok %s, %d edit(s), %d field edits, %d tile(s) %d deep: landed %.0f ms, hole drawn %.0f ms; frames %d, worst %.1f ms, %d over 25 | terrain_edited: %s" % [
				way, ok, edit_log.size(), cells, tiles_n, deep_n, landed, seen, frames, worst, slow,
				", ".join(pp) if not pp.is_empty() else "-"]
		print("[multibreak] " + line)
		if edit_log.is_empty():
			print("[multibreak] FAIL  %s broke nothing: it says nothing about the time" % way)
		if slow > 0:
			print("[multibreak]    slowest: %s" % _slow_last)
		for ed: Dictionary in edit_log:
			print("[multibreak]    edit +%.0f ms, %d tiles, by %s" % [(int(ed.t) - t0) / 1000.0,
					(ed.get("want", {}) as Dictionary).size(), ed.who])
		summary.append(line)
		if collapse != null:
			for f in 120:
				if not collapse.busy():
					break
				await get_tree().process_frame
	edit_log_on = false
	print("[multibreak] " + _light_only_line())
	if WiringLinks.check_scan:
		print("[multibreak] wiring scan: %d boxes, %d differ; one call %.3f ms a box, the walk %.3f" % [WiringLinks.scans,
				WiringLinks.scan_differ, WiringLinks.call_us / 1000.0 / maxi(WiringLinks.scans, 1),
				WiringLinks.walk_us / 1000.0 / maxi(WiringLinks.scans, 1)])
	print("[multibreak] done")
	get_tree().quit()


## -- --gate=cpu: WHERE THE MAIN THREAD'S IDLE TIME GOES (the user,
## 2026-11-27: ~3 ms of "process" a frame standing still, left even with every
## drawn thing hidden). Flat out (vsync off, in memory), on foot, still: each
## node under the root and under the mine world is paused in turn
## (PROCESS_MODE_DISABLED: its _process, _physics_process and its children's)
## and the frame's parts read against a baseline just before. A report.
func _run_cpu_gate() -> void:
	await _frames(60)
	var menu_settings := get_node_or_null(^"/root/MenuSettings")
	if menu_settings != null:
		menu_settings.set_value(&"vsync", 0, false)      # in memory: never saved
		menu_settings.set_value(&"max_fps", 0, false)
	set_on_foot(true)
	await _frames(240)
	var measure := func() -> Dictionary:
		await _frames(15)
		var clock := FrameClock.new()
		add_child(clock)
		await _frames(240)
		var n := maxf(float(clock.frames), 1.0)
		var out := {"frame": clock.all_ms / n}
		for k in ["scripts", "step", "process", "draw", "gpu"]:
			out[k] = float(clock.all.get(k, 0.0)) / n
		clock.queue_free()
		return out
	var line := func(label: String, m: Dictionary, b: Dictionary) -> String:
		var d := ""
		if not b.is_empty():
			d = "  d: process %+5.2f scripts %+5.2f step %+5.2f frame %+5.2f" % [
				float(m.process) - float(b.process), float(m.scripts) - float(b.scripts),
				float(m.step) - float(b.step), float(m.frame) - float(b.frame)]
		return "[cpu] %-40s frame %6.2f process %5.2f scripts %5.2f step %5.2f draw %5.2f gpu %5.2f%s" % [
				label, m.frame, m.process, m.scripts, m.step, m.draw, m.gpu, d]
	var base: Dictionary = await measure.call()
	print(line.call("baseline (on foot, still)", base, {}))
	var cands: Array[Node] = []
	for c in get_tree().root.get_children():
		if c != self and not self.is_ancestor_of(c) and not c.is_ancestor_of(self):
			cands.append(c)
	for c in get_children():
		if c is FrameClock:
			continue
		cands.append(c)
	var rows: Array = []
	if "--cpu-ladder" in OS.get_cmdline_user_args():
		# Cumulative: each stays paused; the last row is the engine alone
		# (the mine world's own _process too, then).
		var prev := base
		cands.append(self)
		for c in cands:
			if not is_instance_valid(c) or c.process_mode == Node.PROCESS_MODE_DISABLED:
				continue
			if c == self:
				# Its children are paused already; its own _process off.
				set_process(false)
				set_physics_process(false)
			else:
				c.process_mode = Node.PROCESS_MODE_DISABLED
			var m: Dictionary = await measure.call()
			print(line.call("+ paused " + str(c.name), m, prev))
			prev = m
		print("[cpu] ladder: process+scripts+step %.2f -> %.2f ms with every script paused" % [
				float(base.process) + float(base.scripts) + float(base.step),
				float(prev.process) + float(prev.scripts) + float(prev.step)])
		get_tree().quit()
		return
	for c in cands:
		if not is_instance_valid(c) or c.process_mode == Node.PROCESS_MODE_DISABLED:
			continue
		var b: Dictionary = await measure.call()
		var pm := c.process_mode
		c.process_mode = Node.PROCESS_MODE_DISABLED
		var m: Dictionary = await measure.call()
		if is_instance_valid(c):
			c.process_mode = pm
		var dp := float(m.process) + float(m.scripts) + float(m.step) - float(b.process) - float(b.scripts) - float(b.step)
		rows.append([dp, "%s (%s, %d nodes)" % [c.name, c.get_class() if c.get_script() == null else str(c.get_script().resource_path).get_file(), c.get_child_count()]])
		print(line.call("paused " + str(c.name), m, b))
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	print("[cpu] biggest (main-thread ms saved when paused):")
	for r in rows.slice(0, 15):
		print("[cpu]   %+6.2f  %s" % [r[0], r[1]])
	# The mine world's own _process parts, as the F3 readout times them.
	print("[cpu] mine world parts last frame: %s" % str(_ptimes))
	print("[cpu] nodes in the tree: %d, physics bodies: %d" % [get_tree().get_node_count(),
			int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))])
	print("[cpu] done")
	get_tree().quit()


func _run_mega_gate() -> void:
	await _frames(30)
	set_on_foot(false)
	var stud := BrickWorld.get_stud_metres()
	var e := _eye()
	var c := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var res := {}
	for tool in [&"pickaxe", &"mega_pickaxe"]:
		var g := _ground_m(c.x, c.y)
		_fly_to(Vector3((c.x + 0.5) * stud, g + 2.0, (c.y + 0.5) * stud), Vector3(0, 0, -1))
		walker.pitch = -1.45
		await _frames(20)
		builder.set_active(true)
		var picked: bool = builder.select(tool)
		builder.update_target()
		var before := BrickTerrain.get_edit_count()
		var ok: bool = builder.break_target()
		await _frames(30)
		res[tool] = [picked, ok, BrickTerrain.get_edit_count() - before, builder._break_repeat()]
		await _shot(UserPaths.DEV + "mine_%s.png" % tool)
		c += Vector2i(40, 0)
	builder.set_active(false)
	var s: int = builder.block_studs()
	print("[mine-mega] block %d x %d studs; pickaxe: held %s, broke %s, %d cells, every %.2f s; Mega Pickaxe: held %s, broke %s, %d cells (a full 5 x 5 face is %d), every %.2f s"
			% [s, s, res.pickaxe[0], res.pickaxe[1], res.pickaxe[2], res.pickaxe[3],
			res.mega_pickaxe[0], res.mega_pickaxe[1], res.mega_pickaxe[2], 25 * s * s * 3, res.mega_pickaxe[3]])
	get_tree().quit()


func _gate_build() -> void:
	set_on_foot(false)
	var e := _eye()
	var stud := BrickWorld.get_stud_metres()
	var c := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var g := _ground_m(c.x, c.y)
	_fly_to(Vector3(e.x, g + 2.4, e.z), Vector3(0, 0, -1))
	walker.pitch = -0.75
	await _frames(20)
	builder.set_active(true)
	var ok_place := 0
	for i in 4:
		builder.update_target()
		if builder.place_target():
			ok_place += 1
		await _frames(8)
	builder.update_target()
	var ok_break: bool = builder.break_target()
	await _frames(40)
	builder.update_target()
	print("[mine-gate] build: placed %d of 4, broke %s, edits %d, %s"
			% [ok_place, ok_break, BrickTerrain.get_edit_count(), builder.log_blocks])
	await _shot(UserPaths.DEV + "mine_build_view.png")
	_fly_to(Vector3(e.x + 2.5, g + 3.2, e.z + 2.5), Vector3(-1, 0, -1))
	walker.pitch = -0.6
	await _frames(40)
	await _shot(UserPaths.DEV + "mine_build.png")
	builder.set_active(false)


## The edit hitch, measured: shots at the ground in front of the player, one
## every 15 frames, the worst frame of each window kept. Then the save: the
## changes written, the world generated again, the same changes back.
func _gate_edits() -> void:
	set_on_foot(true)
	await _frames(30)
	var e := _eye()
	var stud := BrickWorld.get_stud_metres()
	# Baseline: the same frames with nothing edited, so an edit's frames have
	# something to be compared with (vsync, other programs).
	var idle_worst := 0.0
	var idle_slow := 0
	for f in 180:
		var t0 := Time.get_ticks_usec()
		await get_tree().process_frame
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		idle_worst = maxf(idle_worst, ms)
		if ms > 20.0:
			idle_slow += 1
	print("[mine-gate] idle: 180 frames, worst %.1f ms, %d over 20 ms" % [idle_worst, idle_slow])
	_streamer.reset_stats()
	# Frames where a tile near the camera was drawn flat or without its
	# studs (the flicker round an edit): 0 since a refresh swaps whole.
	var bare := 0
	TerrainTile.profile_instances = true
	TerrainTile.instance_ms.clear()
	var worst := 0.0
	var sum := 0.0
	var frames := 0
	for i in 12:
		var p := e + Vector3(2.0 + float(i % 4) * 1.3, 0.0, -3.0 - floorf(float(i) / 4.0) * 1.3)
		var c := Vector2i(floori(p.x / stud), floori(p.z / stud))
		p.y = _ground_m(c.x, c.y) - 0.2
		_mine(p, Vector3.DOWN, null)
		for f in 15:
			var t0 := Time.get_ticks_usec()
			await get_tree().process_frame
			if _streamer.bare_near_tiles() > 0:
				bare += 1
			var ms := float(Time.get_ticks_usec() - t0) / 1000.0
			worst = maxf(worst, ms)
			sum += ms
			frames += 1
	print("[mine-gate] edits (%s far): 12 shots, worst frame %.1f ms, mean %.1f ms, %s" % [
			"waiting" if _sync_far else "no-wait", worst, sum / frames, _streamer.report()])
	# Sustained fire: a shot every 4 frames for 30 shots, as a rifle held down.
	var slow := 0
	var worst2 := 0.0
	var sum2 := 0.0
	var n2 := 0
	for i in 30:
		var p := e + Vector3(1.5 + float(i % 6) * 0.5, 0.0, -2.5 - floorf(float(i) / 6.0) * 0.5)
		var c := Vector2i(floori(p.x / stud), floori(p.z / stud))
		p.y = _ground_m(c.x, c.y) - 0.2
		_mine(p, Vector3.DOWN, null)
		for f in 4:
			var t0 := Time.get_ticks_usec()
			await get_tree().process_frame
			if _streamer.bare_near_tiles() > 0:
				bare += 1
			var ms := float(Time.get_ticks_usec() - t0) / 1000.0
			worst2 = maxf(worst2, ms)
			sum2 += ms
			n2 += 1
			if ms > 20.0:
				slow += 1
	for f in 60:
		var t0 := Time.get_ticks_usec()
		await get_tree().process_frame
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		worst2 = maxf(worst2, ms)
		if ms > 20.0:
			slow += 1
	print("[mine-gate] rapid fire (%s): 30 shots, worst frame %.1f ms, mean %.1f ms, %d of 180 frames over 20 ms, %s" % [
			"coalesced" if _coalesce else "each at once", worst2, sum2 / n2, slow, _streamer.report()])
	print("[mine-gate] swap parts, worst ms: %s" % TerrainTile.apply_worst)
	TerrainTile.profile_instances = false
	print("[mine-gate] %s flicker: %d of 300 edit frames drew a near tile flat or bare (want 0)" % [
			"ok  " if bare == 0 else "FAIL", bare])
	var keys := TerrainTile.instance_ms.keys()
	keys.sort()
	print("[mine-gate] instances phase, worst by step: %s" % ", ".join(keys.map(
			func(k: String) -> String: return "%s %.1f" % [k, TerrainTile.instance_ms[k]])))
	# A look at what the shots left: whole bricks gone, the rest as laid.
	set_on_foot(false)
	_fly_to(e + Vector3(5.5, 2.5, 0.5), Vector3(-0.3, 0.0, -1.0).normalized())
	walker.pitch = -0.55
	await _frames(30)
	await _shot(UserPaths.DEV + "mine_broken.png")
	var count := BrickTerrain.get_edit_count()
	save_edits(true)
	var path := save_path()
	var s2 := settings.duplicate(true)
	settings = {}
	generate(s2)
	print("[mine-gate] save: %d edits written to %s, %d back after generating again (%s)" % [
			count, path, BrickTerrain.get_edit_count(), _save_status])
	# A world saved before regions (Docs/MineWorld.md 9): its one file loads,
	# the next save writes every region, and only then is the file dropped.
	var one := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	var all := BrickTerrain.get_edits()
	one.store_buffer(SAVE_MAGIC.to_ascii_buffer())
	one.store_32(SAVE_FORMAT)
	one.store_32(BrickTerrain.get_field_version())
	@warning_ignore("integer_division")
	one.store_32(all.size() / 13)
	one.store_buffer(all)
	one.close()
	_remove_dir(_regions_dir(path))
	var s3 := settings.duplicate(true)
	settings = {}
	generate(s3)
	var back := BrickTerrain.get_edit_count()
	save_edits(true)
	var rfiles := DirAccess.get_files_at(_regions_dir(path)).size() if DirAccess.dir_exists_absolute(_regions_dir(path)) else 0
	var ok := back == count and rfiles > 0 and not FileAccess.file_exists(path)
	print("[mine-gate] %s one-file save moved to regions: %d edits back of %d, %d region files, old file %s (%s)" % [
			"ok  " if ok else "FAIL", back, count, rfiles, "gone" if not FileAccess.file_exists(path) else "STILL THERE", _save_status])


## Tiles within 12 of the camera that neither tier draws: a hole in the
## ground. Must be 0 once streaming has caught up.
func _holes() -> int:
	var c := _tile_of(_eye())
	var n := 0
	for dz in range(-12, 13):
		for dx in range(-12, 13):
			var t := c + Vector2i(dx, dz)
			if not _streamer.has_tile(t) and _far.drawing(t).is_empty():
				n += 1
	return n


## -- --gate=mouth (Docs/MineWorld.md 18): a stone tunnel built on the ground
## near spawn, its mouth open to the day. From 4 studs inside, looking out,
## the day outside must be as bright as the same view with no tunnel (the old
## depth factor darkened all of it: `--no-sky-light` shows it), and the walls
## by the back of the tunnel must be darker than the ones by its mouth.
func _run_mouth_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	set_on_foot(false)
	_hud_layer.visible = false
	# The roof spans the tunnel: the ground's collapse (ground_collapse.gd)
	# would bring it down. This pass is about the light.
	if collapse != null:
		collapse.process_mode = Node.PROCESS_MODE_DISABLED
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var e := _eye()
	var o := Vector2i(floori(e.x / stud) + 6, floori(e.z / stud))
	var t_max := -(1 << 30)
	for dz in range(-3, 4):
		for dx in range(-6, 17):
			t_max = maxi(t_max, BrickTerrain.surface_plate(o.x + dx, o.y + dz))
	# The tunnel's floor: whole courses, one over the highest ground there.
	var b := (floori(float(t_max + 1) / 3.0) + 1) * 3
	# The walker's feet: its eye is about 1.6 m over them.
	var look_out := Vector3((o.x + 4.5) * stud, b * plate + 0.05, (o.y + 0.5) * stud)
	_fly_to(look_out, Vector3(-1, 0, 0))
	walker.pitch = -0.05
	await _frames(90)
	var centre := Rect2(0.3, 0.3, 0.4, 0.4)
	var before: float = await _mean_luma_in(centre)
	await _shot(dev + "mine_mouth_before.png")
	# Stone shell, then the air inside it: 5 x 5 studs inside, 6 courses tall,
	# 15 studs deep, open at the low-X end. The roof ONE course thick: its
	# course is the columns' top, drawn as top pieces, whose underside the
	# face mesher now draws (it had none: terrain_probe's thin roof check).
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x, b - 3, o.y - 3), Vector3i(o.x + 16, b + 20, o.y + 3), 4, true))
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x, b, o.y - 2), Vector3i(o.x + 15, b + 17, o.y + 2), 0, false))
	_flush_edits()
	var roof := 0
	for x in range(o.x, o.x + 16):
		for z in range(o.y - 2, o.y + 3):
			if BrickTerrain.solid_at(x, b + 19, z) != 0:
				roof += 1
	print("[mine-mouth] the tunnel's roof: %d of 80 cells solid; floor plate %d, ground top %d" % [roof, b, t_max])
	for k in [2, 6, 10, 14]:
		print("[mine-mouth] sky_light_at %d studs in: %.0f" % [k, BrickTerrain.sky_light_at(Vector3((o.x + k + 0.5) * stud, (b + 4) * plate, (o.y + 0.5) * stud))])
	_fly_to(look_out, Vector3(-1, 0, 0))
	walker.pitch = -0.05
	await _frames(150)
	var inside: float = await _mean_luma_in(centre)
	var eye_in := _eye_sky
	var light_in := _cave_light
	await _shot(dev + "mine_mouth_inside.png")
	# Facing the side wall, by the mouth and by the back.
	_fly_to(Vector3((o.x + 2.5) * stud, b * plate + 0.05, (o.y + 0.5) * stud), Vector3(0, 0, 1))
	await _frames(60)
	var wall_mouth: float = await _mean_luma_in(centre)
	_fly_to(Vector3((o.x + 13.5) * stud, b * plate + 0.05, (o.y + 0.5) * stud), Vector3(0, 0, 1))
	await _frames(60)
	var wall_back: float = await _mean_luma_in(centre)
	var eye_back := _eye_sky
	await _shot(dev + "mine_mouth_back.png")
	for m in [1, 2]:
		_mat.set_shader_parameter("sky_debug", m)
		await _frames(4)
		await _shot(dev + "mine_mouth_back_dbg%d.png" % m)
	_mat.set_shader_parameter("sky_debug", 0)
	_fly_to(look_out + Vector3(9.0 * stud, 0, 0), Vector3(-1, 0, 0))
	await _frames(60)
	await _shot(dev + "mine_mouth_from_back.png")
	var out_ok := inside >= before * 0.85
	var wall_ok := wall_back < wall_mouth * 0.9
	print("[mine-mouth] %s  the day seen from 4 studs inside a tunnel: centre %.3f, with no tunnel %.3f (eye's sky light %.1f, brightness %.3f, exposure %.2f)%s"
			% ["ok  " if out_ok else "FAIL", inside, before, eye_in, light_in, _rig.exposure,
			"" if _sky_light_on else " [--no-sky-light]"])
	print("[mine-mouth] %s  the tunnel's wall by its back %.3f, by its mouth %.3f (eye's level at the back %.1f; exposure follows the eye, so this is the picture, not the light)"
			% ["ok  " if wall_ok else "FAIL", wall_back, wall_mouth, eye_back])
	get_tree().quit()


## -- --gate=skylit (Docs/MineWorld.md 19): a collapse piece, a chest and a
## dropped item in a stone room built on the ground near spawn. Open to the
## sky they take level 15 and look as they always did (run it again with
## `--no-sky-light` for the shared materials: the "open" numbers should
## match); roofed over, each must be about as dark as the floor beside it,
## and much darker than the same room with their level forced to 15 (the old
## look: lit by the open air in a closed cave).
func _run_skylit_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	set_on_foot(false)
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	# The kit's HUD too (key help, bars, aggro meters): the pictures show the room.
	if kit != null:
		for layer: CanvasLayer in [kit.hud, kit._aggro_layer]:
			if layer != null:
				layer.visible = false
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var site := _build_gate_room()
	var o: Vector2i = site[0]
	var b: int = site[1]
	# A floating dirt block (2 x 2 studs, a course): it falls as a piece.
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x + 2, b + 9, o.y - 5), Vector3i(o.x + 3, b + 11, o.y - 4), 2, true))
	chests.place(MineChests.block_of(Vector3i(o.x + 6, b, o.y - 5)), [], true)
	drops.spawn(ItemStack.make(&"grass", 1), Vector3((o.x + 11) * stud, (b + 4) * plate, (o.y - 4.5) * stud))
	var foot := Vector3((o.x + 7) * stud, b * plate + 0.05, (o.y + 6) * stud)
	_fly_to(foot, Vector3(0, 0, -1))
	walker.pitch = -0.45
	await _frames(60)
	await _collapse_quiet(400)
	await _frames(30)
	# The block's own piece (it may come down as two bricks: the nearest to
	# where it hung). Not just the last piece made: the room is dug into real
	# ground, and what its edits cut loose from the caves and slopes under it
	# falls too, metres below and out of view.
	var piece: PlanetPieces.Piece = null
	var hung := Vector2((o.x + 3) * stud, (o.y - 4) * stud)
	var best := 2.0 * stud
	for p in collapse.pieces.pieces:
		if not is_instance_valid(p.body):
			continue
		var pp := to_local(p.body.global_position)
		var off := Vector2(pp.x, pp.z).distance_to(hung)
		if pp.y > b * plate and pp.y < (b + 18) * plate and off < best:
			best = off
			piece = p
	var chest: Node3D = null
	for k in chests.chests:
		chest = chests.chests[k].node
	var drop: Node3D = drops.drops[0].node if drops.count() > 0 else null
	if piece == null or chest == null or drop == null:
		print("[mine-skylit] FAIL  not all made: piece %s, chest %s, drop %s" % [piece != null, chest != null, drop != null])
		get_tree().quit()
		return
	var things: Array = [["piece", piece.body], ["chest", chest], ["drop", drop]]
	# What is measured: each thing's middle on screen, and the floor a stud
	# in front of it (towards the camera), at 256 x 144.
	var spots := func() -> Array:
		var c := get_viewport().get_camera_3d()
		var out := []
		for t in things:
			var n: Node3D = t[1]
			var at: Vector3 = n.global_position
			var fl := to_global(Vector3(to_local(at).x, b * plate + 0.01, to_local(at).z + 2.0 * stud))
			out.append([c.unproject_position(at), c.unproject_position(fl)])
		return out
	var measure := func(tag: String) -> Array:
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var sz := Vector2(img.get_width(), img.get_height())
		img.resize(256, 144)
		var res := []
		var sp: Array = spots.call()
		for s in sp:
			var pair := []
			for q: Vector2 in s:
				var px := Vector2i(int(q.x / sz.x * 256), int(q.y / sz.y * 144))
				var sum := 0.0
				var n := 0
				for y in range(px.y - 2, px.y + 3):
					for x in range(px.x - 2, px.x + 3):
						if x >= 0 and y >= 0 and x < 256 and y < 144:
							sum += img.get_pixel(x, y).get_luminance()
							n += 1
				pair.append(sum / maxf(n, 1))
			res.append(pair)
		var line := "[mine-skylit] %-9s" % tag
		for i in things.size():
			line += "  %s %.3f (floor %.3f, level %.0f) at %s" % [things[i][0], res[i][0], res[i][1],
					sky_lit.level_of(things[i][1]) if sky_lit != null else -1.0, sp[i][0]]
		print(line + "  eye level %.1f, exposure %.2f" % [_eye_sky, _rig.exposure])
		return res
	var open: Array = await measure.call("open")
	await _shot(dev + "mine_skylit_open.png")
	if sky_lit == null:
		print("[mine-skylit] --no-sky-light: the shared materials, open to the sky only")
		get_tree().quit()
		return
	# The roof: the collapse stopped first (it would bring the slab down).
	await _freeze_collapse()
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x, b + 18, o.y - 9), Vector3i(o.x + 14, b + 20, o.y + 9), 4, true))
	_flush_edits()
	# The shell must be whole: every cell of its walls, floor and roof solid.
	var holes := []
	for y in range(b - 3, b + 21):
		for z in range(o.y - 9, o.y + 10):
			for x in range(o.x, o.x + 15):
				var inside := (x > o.x and x < o.x + 14 and z > o.y - 9 and z < o.y + 9 and y >= b and y <= b + 17) \
						or (x == o.x + 14 and z == o.y and y >= b and y <= b + 2)
				if not inside and BrickTerrain.solid_at(x, y, z) == 0:
					holes.append(Vector3i(x - o.x, y - b, z - o.y))
	print("[mine-skylit] the room's shell: %d holes %s" % [holes.size(), str(holes.slice(0, 12))])
	await _frames(150)
	var cave: Array = await measure.call("cave")
	await _shot(dev + "mine_skylit_cave.png")
	sky_lit.set_force(15.0)
	await _frames(4)
	var old: Array = await measure.call("cave, 15")
	await _shot(dev + "mine_skylit_cave_old.png")
	sky_lit.set_force(-1.0)
	await _frames(4)
	var fails := 0
	for i in things.size():
		var lvl := sky_lit.level_of(things[i][1])
		var obj: float = cave[i][0]
		var fl: float = cave[i][1]
		var was: float = old[i][0]
		var ok: bool = lvl <= 2.0 and obj <= maxf(fl * 2.0, 0.02) and obj < was * 0.5 \
				and sky_lit.level_of(things[i][1]) >= 0.0
		fails += 0 if ok else 1
		print("[mine-skylit] %s  %s in the closed room: %.3f, the floor beside it %.3f, lit by the open air %.3f (level %.0f; open to the sky %.3f)"
				% ["ok  " if ok else "FAIL", things[i][0], obj, fl, was, lvl, open[i][0]])
	# WATER in the dark room: its mesh carries the cells' sky light (COLOR.b,
	# brick::sky_levels_into), so a pool in the closed room is as dark as the
	# floor round it, not lit as the open sea is.
	water.manual = true
	var wpool := []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var cell := Vector3i(o.x + 3 + dx, floori(b / 3.0), o.y + 2 + dz)
			BrickFluid.place(cell, 1, 0, 2)
			wpool.append(cell)
	water.step(2)
	await _frames(60)
	await RenderingServer.frame_post_draw
	var wc := get_viewport().get_camera_3d()
	var wat := Vector3((o.x + 3.5) * stud, b * plate + 2.0 * plate, (o.y + 2.5) * stud)
	var wq := wc.unproject_position(to_global(wat))
	var wimg := get_viewport().get_texture().get_image()
	var wsz := Vector2(wimg.get_width(), wimg.get_height())
	wimg.resize(256, 144)
	var wpx := Vector2i(int(wq.x / wsz.x * 256), int(wq.y / wsz.y * 144))
	var wl := 0.0
	var wn := 0
	for y in range(wpx.y - 2, wpx.y + 3):
		for x in range(wpx.x - 2, wpx.x + 3):
			if x >= 0 and y >= 0 and x < 256 and y < 144:
				wl += wimg.get_pixel(x, y).get_luminance()
				wn += 1
	wl /= maxf(wn, 1)
	await _shot(dev + "mine_skylit_water.png")
	var wok := wl <= 0.08
	fails += 0 if wok else 1
	print("[mine-skylit] %s  water in the closed room: %.3f at %s (must be <= 0.08; the floor about 0.04)"
			% ["ok  " if wok else "FAIL", wl, wq])
	for cell: Vector3i in wpool:
		BrickFluid.remove(cell, -1)
	water.step(2)
	# LAVA in the dark room (BrickTerrain.block_light_at): a pool of 3 x 3
	# cells on the floor behind the things, by the back wall (not in front of
	# any); each must take block light and draw brighter than in the dark.
	water.manual = true
	var pool := []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var cell := Vector3i(o.x + 8 + dx, floori(b / 3.0), o.y - 7 + dz)
			BrickFluid.place(cell, 2, 0, 3)
			pool.append(cell)
	water.step(1)
	await _frames(90)
	sky_lit.ask_all()
	await _frames(30)
	var hot: Array = await measure.call("lava")
	await _shot(dev + "mine_skylit_lava.png")
	for i in things.size():
		var blk := sky_lit.block_of(things[i][1])
		var obj: float = hot[i][0]
		var ok: bool = blk >= 5.0 and obj > float(cave[i][0]) * 1.5 + 0.005
		fails += 0 if ok else 1
		print("[mine-skylit] %s  %s by the lava: %.3f (block level %.0f; in the dark %.3f)"
				% ["ok  " if ok else "FAIL", things[i][0], obj, blk, cave[i][0]])
	for cell: Vector3i in pool:
		BrickFluid.remove(cell, -1)
	print("[mine-skylit] %s; %s" % ["PASS" if fails == 0 else "%d FAILED" % fails, sky_lit.readout()])
	get_tree().quit()


## The gates' stone room (--gate=skylit, --gate=seams), built on the ground
## a few studs ahead of the eye: walls a stud thick round 13 x 17 studs, 6
## courses tall, open on top, on stone down to the lowest ground (a floor slab
## over a dip is let go by the collapse). Returns [o, b, t_min]: the corner
## column, the floor's plate, the lowest ground's plate. The roof is the
## caller's (a roof over open ground first would come down too).
func _build_gate_room() -> Array:
	var stud := BrickWorld.get_stud_metres()
	var e := _eye()
	var o := Vector2i(floori(e.x / stud) + 6, floori(e.z / stud))
	var t_max := -(1 << 30)
	var t_min := 1 << 30
	for dz in range(-10, 11):
		for dx in range(-1, 36):
			t_max = maxi(t_max, BrickTerrain.surface_plate(o.x + dx, o.y + dz))
			t_min = mini(t_min, BrickTerrain.surface_plate(o.x + dx, o.y + dz))
	# The room's floor: whole courses, one over the highest ground there.
	var b := (floori(float(t_max + 1) / 3.0) + 1) * 3
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x, mini(t_min, b - 3), o.y - 9), Vector3i(o.x + 14, b + 17, o.y + 9), 4, true))
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x + 1, b, o.y - 8), Vector3i(o.x + 13, b + 17, o.y + 8), 0, false))
	# Its way out: a tunnel a stud wide and a course tall, 20 studs long, up
	# to the sky at its end. A room with no way out is a sealed chamber,
	# which the mesher does not draw (nobody can be in it); light dies out
	# 15 cells along the tunnel, so the room is dark.
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x + 14, mini(t_min, b - 3), o.y - 1), Vector3i(o.x + 35, b + 5, o.y + 1), 4, true))
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x + 14, b, o.y), Vector3i(o.x + 34, b + 2, o.y), 0, false))
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x + 34, b, o.y), Vector3i(o.x + 34, b + 5, o.y), 0, false))
	return [o, b, t_min]


## The ground's collapse stopped for the rest of a gate, once what already
## falls has landed. Stopped with a piece still waiting for its tiles
## (GroundCollapse._wait holds them), nobody ever let those tiles go: every
## later bake of them landed and none was drawn. The bricks gate's roof was
## in the ground and not on screen, and its open room read as daylight in a
## sealed one, about half the runs (Docs/HandoffEditCells.md 5h).
func _freeze_collapse() -> void:
	var t0 := Time.get_ticks_msec()
	while collapse.busy() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	if collapse.busy():
		print("[mine] the collapse was still busy after 20 s: %s" % collapse.readout())
	collapse.process_mode = Node.PROCESS_MODE_DISABLED

## -- --gate=buildings (Docs/TerrainBuildings.md, stage 1): a city tower
## written INTO the ground (MineBuildings.stamp), then looked at near, from
## 40 m and from 120 m (pictures mine_building_near/mid/far.png), shot (its
## wall brick hidden the frame it is hit, as the ground's are), and dug out
## from under half its footprint: what is cut loose falls (ground_collapse),
## pictures mine_building_dug.png / _fallen.png. `--floors=N` (1-10, 6).
func _run_buildings_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	set_on_foot(false)
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	if kit != null:
		for layer: CanvasLayer in [kit.hud, kit._aggro_layer]:
			if layer != null:
				layer.visible = false
	var fails := 0
	var check := func(passed: bool, what: String) -> void:
		print("[mine-buildings] %s  %s" % ["ok  " if passed else "FAIL", what])
	var floors := 6
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--floors="):
			floors = clampi(int(a.get_slice("=", 1)), 1, 10)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var e := _eye()
	var p := {"x": 20, "z": 20, "courses": floors * TowerRecipe.COURSES_PER_FLOOR, "rooms": true,
			"windows": true, "stairs": true}
	var corner := Vector2i(floori(e.x / stud) + 14, floori(e.z / stud) - 10)
	var t0 := Time.get_ticks_usec()
	var info: Dictionary = MineBuildings.stamp(self, corner, p)
	var stamp_ms := (Time.get_ticks_usec() - t0) / 1000.0
	_flush_edits()
	var base: int = info.base
	var lo: Vector3i = info.lo
	var hi: Vector3i = info.hi
	print("[mine-buildings] %d floors, 20 x 20 studs: %d bricks, %d cells (%d course cells kept as placed bricks), base plate %d (ground %d..), %.1f m tall; stamped in %.0f ms"
			% [floors, info.bricks, info.cells, info.placed, base, info.ground, (hi.y - base + 1) * plate, stamp_ms])
	var ok: bool = int(info.cells) > 1000
	check.call(ok, "the tower is in the ground (%d cells)" % int(info.cells))
	fails += 0 if ok else 1
	# Stage 5: its windows glazed, in the GLASS material.
	# terrain.gdshader TERRAIN_GLASS is 41: the enum must agree.
	ok = int(info.glass) > 0 and MineBuildings.glass_material() == 41
	check.call(ok, "its windows are glass (%d cells; material %d, the shader's 41)" % [int(info.glass), MineBuildings.glass_material()])
	fails += 0 if ok else 1
	# Stage 6: its fittings are the wiring's devices -- doors in its
	# doorways, a lamp and lever in each room. A lever lights its lamp; a
	# door opens by hand.
	var in_box := func(c: Vector3i) -> bool:
		return c.x >= lo.x and c.x <= hi.x and c.z >= lo.z and c.z <= hi.z and c.y >= base and c.y <= hi.y
	var a_door := Vector3i.MAX
	var lit_lamps := 0
	for c: Vector3i in wiring.devices.keys():
		if not in_box.call(c):
			continue
		var item: StringName = wiring.devices[c].item
		if item == &"door" and a_door == Vector3i.MAX:
			a_door = c
		# The first storey's levers on: its rooms lit for the inside picture.
		if item == &"lever" and c.y < base + 24:
			wiring.use_device(c)
	wiring.tick()
	for c: Vector3i in wiring.devices.keys():
		if in_box.call(c) and wiring.devices[c].item == &"lamp" and wiring.is_lit(c):
			lit_lamps += 1
	ok = int(info.get("doors", 0)) > 0 and int(info.get("lamps", 0)) > 0 and lit_lamps > 0
	check.call(ok, "fitted out: %d doors, %d lamps with levers; the first storey's levers light %d" % [
			int(info.get("doors", 0)), int(info.get("lamps", 0)), lit_lamps])
	fails += 0 if ok else 1
	ok = a_door != Vector3i.MAX and wiring.use_device(a_door) and wiring.is_open(a_door)
	check.call(ok, "a door opens by hand")
	fails += 0 if ok else 1
	# Its way in: an opening in the front wall's ground storey, a door in it.
	var ent := MineBuildings.entrance(p)
	var e0: Vector3i = ent[0]
	var e1: Vector3i = ent[1]
	var e_mid := Vector3i(corner.x + ((e0.x + e1.x) >> 1), base + e0.y + 6, corner.y)
	var e_door := Vector3i(corner.x + e0.x, base + e0.y, corner.y + e0.z)
	ok = BrickTerrain.solid_at(e_mid.x, e_mid.y, e_mid.z) == 0 and wiring.devices.has(e_door) 			and wiring.devices[e_door].item == &"door"
	check.call(ok, "a way in: the front wall open on the ground storey, a door hung in it")
	fails += 0 if ok else 1
	# Stage 4c: a building brick, mined, is an item -- plastic bricks of its
	# colour; glass is its own block.
	var bmat := MineBuildings.BUILDING_MATERIAL_BASE + 8
	ok = ItemCatalog.block_item(bmat) == &"plastic_bricks" \
			and ItemCatalog.block_item(MineBuildings.glass_material()) == &"glass"
	check.call(ok, "mined, its bricks are items (plastic bricks %s, glass %s)" % [
			ItemCatalog.block_item(bmat), ItemCatalog.block_item(MineBuildings.glass_material())])
	fails += 0 if ok else 1
	# Stage 8: a workshop build stamped the same way (the cottage), beside it.
	var cottage := MineBuildings.stamp_build(self, corner + Vector2i(-40, 0), BuildRecipe.shipped("cottage"))
	ok = not cottage.is_empty() and int(cottage.cells) > 100
	check.call(ok, "a workshop build (cottage) stamped into the ground (%d bricks, %d cells)" % [
			int(cottage.get("bricks", 0)), int(cottage.get("cells", 0))])
	fails += 0 if ok else 1
	# ... and towns from the world's seed: some regions hold one, the same
	# every time.
	var towns := 0
	var plots := 0
	for rz in 5:
		for rx in 5:
			var t := MineBuildings.town_at(int(settings.seed), Vector2i(rx, rz))
			if not t.is_empty():
				towns += 1
				plots += (t.plots as Array).size()
	ok = towns > 0 and towns < 25 and JSON.stringify(MineBuildings.town_at(int(settings.seed), Vector2i(1, 1))) \
			== JSON.stringify(MineBuildings.town_at(int(settings.seed), Vector2i(1, 1)))
	check.call(ok, "towns from the seed: %d of 25 regions, %d towers" % [towns, plots])
	fails += 0 if ok else 1
	_flush_edits()
	# It is ground now: the field says so.
	var mid_cell := Vector3i(lo.x, base + 6, lo.z + 10)
	ok = BrickTerrain.solid_at(mid_cell.x, mid_cell.y, mid_cell.z) != 0
	check.call(ok, "its wall is solid ground (BrickTerrain.solid_at)")
	fails += 0 if ok else 1
	var centre := Vector3((lo.x + 10) * stud, base * plate, (lo.z + 10) * stud)
	var height := (hi.y - base + 1) * plate
	var cam0 := get_viewport().get_camera_3d()
	var shot_cam := Camera3D.new()
	add_child(shot_cam)
	shot_cam.attributes = cam0.attributes
	shot_cam.near = 0.05
	shot_cam.fov = cam0.fov
	shot_cam.current = true
	var shoot_pic := func(tag: String, from: Vector3, at: Vector3) -> void:
		shot_cam.global_transform = Transform3D(Basis(), to_global(from)).looking_at(to_global(at))
		_streamer.settle(Vector2(from.x, from.z))
		await _frames(30)
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(dev + "mine_building_%s.png" % tag)
	var look := centre + Vector3(0, height * 0.45, 0)
	await shoot_pic.call("near", centre + Vector3(-12.0, 1.8, -9.0), centre + Vector3(0, 3.0, 0))
	# 5b: near, its glass is drawn blended on a node of its own (split out
	# of the opaque mesh), casting no shadow.
	var glass_nodes := 0
	for n: Node in _streamer.find_children("SurfaceGlass", "MeshInstance3D", true, false):
		var gmi := n as MeshInstance3D
		if gmi.material_override == TerrainTile.glass_material() and gmi.mesh != null \
				and gmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			glass_nodes += 1
	ok = glass_nodes > 0
	check.call(ok, "its glass is drawn blended (%d glass surfaces)" % glass_nodes)
	fails += 0 if ok else 1
	await shoot_pic.call("mid", centre + Vector3(-40.0, 6.0, -22.0), look)
	await shoot_pic.call("far", centre + Vector3(-110.0, 25.0, -60.0), look)
	# Stage 7, the far view: from well past the near tiles the coarse tier
	# draws it, and its facade (MineBuildingsFar) is drawn over that.
	var far_from := centre + Vector3(-420.0, 70.0, -260.0)
	shot_cam.global_transform = Transform3D(Basis(), to_global(far_from)).looking_at(to_global(look))
	# The eye the tiles follow is the player's (the walker): taken there too.
	_fly_to(far_from, look - far_from)
	_streamer.settle(Vector2(far_from.x, far_from.z))
	var far_built0 := buildings_far.built
	for k in 12:
		buildings_far.tend()
		await _frames(10)
	await _frames(30)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dev + "mine_building_far_facade.png")
	var fnode: MeshInstance3D = MineBuildings.registry[0].get("far_node") if not MineBuildings.registry.is_empty() else null
	ok = fnode != null and fnode.visible and fnode.mesh != null and fnode.mesh.get_surface_count() > 0
	check.call(ok, "from %.0f m its far facade is drawn (%d made, %d triangles)" % [far_from.distance_to(centre),
			buildings_far.built - far_built0,
			0 if fnode == null or fnode.mesh == null or fnode.mesh.get_surface_count() == 0
			else int(fnode.mesh.surface_get_array_len(0) / 3.0)])
	fails += 0 if ok else 1
	# Near again: the facade hidden, the real bricks drawn.
	_fly_to(e, Vector3.FORWARD)
	_streamer.settle(Vector2(centre.x, centre.z))
	await _frames(10)
	buildings_far.tend()
	ok = fnode != null and not fnode.visible
	check.call(ok, "near, the facade is hidden (the real bricks drawn)")
	fails += 0 if ok else 1
	# Room streaming (6d): its fittings drawn only near.
	var ranged := 0
	for c: Vector3i in wiring.devices.keys():
		var dn: Node = wiring.devices[c].get("node")
		if dn != null and in_box.call(c):
			for g in dn.find_children("*", "GeometryInstance3D", true, false):
				if (g as GeometryInstance3D).visibility_range_end > 0.0:
					ranged += 1
					break
	ok = ranged >= int(info.get("doors", 0)) + int(info.get("lamps", 0)) * 2
	check.call(ok, "its fittings are drawn only near (%d of %d)" % [ranged,
			int(info.get("doors", 0)) + int(info.get("lamps", 0)) * 2])
	fails += 0 if ok else 1
	# Inside, its first floor: furniture and the windows' light (stages 5, 6).
	var floor1 := (base + 3) * plate + 1.2
	await shoot_pic.call("inside", Vector3((lo.x + 3.5) * stud, floor1, (lo.z + 3.5) * stud),
			Vector3((lo.x + 16) * stud, floor1 - 0.4, (lo.z + 12) * stud))
	# The entrance from outside, its door opened.
	if wiring.devices.has(e_door):
		wiring.use_device(e_door)
	await shoot_pic.call("entrance", Vector3((corner.x + 10) * stud, (base + 9) * plate, (corner.y - 14) * stud),
			Vector3((corner.x + 10) * stud, (base + 8) * plate, (corner.y + 4) * stud))
	await shoot_pic.call("cottage", centre + Vector3(-40.0 * stud - 10.0, 4.0, -12.0),
			centre + Vector3(-40.0 * stud + 3.0, 1.5, 0.0))
	# A shot at its west wall, 3 m up, from outside.
	shot_cam.global_transform = Transform3D(Basis(), to_global(centre + Vector3(-12.0, 3.0, 0))).looking_at(
			to_global(Vector3(lo.x * stud, base * plate + 3.0, centre.z)))
	_streamer.settle(Vector2(centre.x - 12.0, centre.z))
	await _frames(20)
	await _warm_wait("wall shot")   # the gate jumped here, from 500 m off
	var gens0: Dictionary = _streamer._gen.duplicate()
	var wall_at := Vector3(lo.x * stud - 0.01, base * plate + 3.0, centre.z)
	var f_shot := _shot_log_start()
	_mine(to_global(wall_at), Vector3(1, 0, 0), null)
	var late: int = await _edit_drawn_after(gens0)
	await _shot_log_print("wall shot", gens0, f_shot)
	await _more_shots("wall", func(i: int) -> void:
		_mine(to_global(wall_at + Vector3(0, (i % 3) * 3 * plate, ((i * 5) % 17 - 8) * stud)), Vector3(1, 0, 0), null))
	ok = late >= 0 and late <= 1
	check.call(ok, "a shot at its wall: its hole drawn by the next frame (%d frames)" % late)
	fails += 0 if ok else 1
	await _frames(20)
	ok = BrickTerrain.solid_at(lo.x, roundi(3.0 / plate) + base, roundi(centre.z / stud)) == 0
	check.call(ok, "and the field has the hole")
	fails += 0 if ok else 1
	# 4b: its weight follows the damage -- the shot column recounted.
	ok = MineBuildings.recounted > 0
	check.call(ok, "its weight follows the damage (%d columns recounted)" % MineBuildings.recounted)
	fails += 0 if ok else 1
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dev + "mine_building_shot.png")
	# DIG out the ground under its west half: the foundation and the ground
	# under it, down past the lowest ground, so the west half hangs.
	var let0: int = collapse.groups_let_go
	var bricks0: int = collapse.bricks_let_go
	var land0: int = collapse.pieces.landings
	var off0: int = collapse.pieces.broke_off
	var g_lo := Vector3i(lo.x - 2, int(info.ground) - 30, lo.z - 2)
	# `--dig-all`: the whole footprint, so nothing but its own bricks hold it.
	var g_hi := Vector3i((hi.x + 2) if "--dig-all" in OS.get_cmdline_user_args() else (lo.x + 13), base - 1, hi.z + 2)
	var tipped0 := MineBuildings.toppled
	terrain_edited(BrickTerrain.fill_box(g_lo, g_hi, 0, false))
	_flush_edits()
	shot_cam.global_transform = Transform3D(Basis(), to_global(centre + Vector3(-34.0, 8.0, -26.0))).looking_at(
			to_global(centre + Vector3(0, height * 0.3, 0)))
	_streamer.settle(Vector2(centre.x - 34.0, centre.z - 26.0))
	await _frames(10)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dev + "mine_building_dug.png")
	# Long enough for an 18 m tower to tip over and land (~6 s).
	var biggest := 0
	var put_away_whole := false
	_trace_big = []
	for f in 600:
		await get_tree().process_frame
		var seen_big = null
		for pc in collapse.pieces.pieces:
			if pc.bricks > 500:
				seen_big = pc
		if seen_big != null:
			_trace_big = [f, seen_big.bricks, seen_big.settled, seen_big.impacts,
					seen_big.body.global_position if is_instance_valid(seen_big.body) else Vector3.INF,
					seen_big.body.linear_velocity if is_instance_valid(seen_big.body) else Vector3.INF]
		elif not _trace_big.is_empty():
			print("[mine-buildings] the building's piece gone at frame %d; last [frame, bricks, settled, impacts, at, v] %s" % [f, str(_trace_big)])
			# Gone while lying still, never having landed: put away (the
			# pieces' cap), not broken.
			if bool(_trace_big[2]) and int(_trace_big[3]) == 0:
				put_away_whole = true
			_trace_big = []
		if f % 120 == 60 or f == 599:
			var bg := 0
			for pc in collapse.pieces.pieces:
				bg = maxi(bg, pc.bricks)
			biggest = bg
			print("[mine-buildings] frame %d: %d pieces, biggest %d bricks, waiting %d, landings %d" % [f,
					collapse.pieces.pieces.size(), bg, collapse._waiting.size(), collapse.pieces.landings])
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dev + "mine_building_fallen.png")
	var let := collapse.groups_let_go - let0
	var fell := collapse.bricks_let_go - bricks0
	print("[mine-buildings] dug under %s: %d piece(s), %d brick(s) let go; %s" % ["all of it" if "--dig-all" in OS.get_cmdline_user_args()
			else "its west half", let, fell, collapse.readout()])
	# Dug out from under all of it, it falls; past half, its middle is off
	# what holds it and it tips (MineBuildings.after_edit, Docs/
	# TerrainBuildings.md 4b).
	ok = let > 0 and fell > 0
	check.call(ok, "cut loose, it falls (%d pieces, %d bricks)" % [let, fell])
	fails += 0 if ok else 1
	if "--dig-all" in OS.get_cmdline_user_args():
		# Let go by MineBuildings, not the survey (whose fitted ground floats
		# big groups): no support at all is a topple straight down.
		ok = MineBuildings.toppled == tipped0 + 1
		check.call(ok, "nothing under it, it is let go whole by its own balance check")
		fails += 0 if ok else 1
	if not "--dig-all" in OS.get_cmdline_user_args():
		ok = MineBuildings.toppled == tipped0 + 1
		check.call(ok, "undermined past its middle, it tips (%d balance checks)" % MineBuildings.checks)
		fails += 0 if ok else 1
		# ... in its own bricks, at a city brick's strength: it breaks where
		# it lands (PlanetPieces' landing rule).
		var lands: int = collapse.pieces.landings - land0
		var off: int = collapse.pieces.broke_off - off0
		# Broken off pieces may go as crumbs (PlanetPieces: past MAX_MOVING
		# moving pieces they do), so the measure is the piece itself: no
		# piece left as big as the building was.
		ok = lands > 0 and biggest < MineBuildings.last_parts and not put_away_whole
		check.call(ok, "it breaks as it lands (%d hard landings, %d bricks went (%d odd cells cleared), biggest piece left %d; %d pieces broke off, %d bricks sheared)"
				% [lands, MineBuildings.last_parts, MineBuildings.left_over, biggest, off, collapse.pieces.sheared])
		fails += 0 if ok else 1
	print("[mine-buildings] %s" % ["PASS" if fails == 0 else "%d FAILED" % fails])
	get_tree().quit()


## -- --gate=bricks: THE BRICK OVERLAY (Docs/BrickOverlay.md 4, stage 2). The
## stone room (_build_gate_room) roofed over, seen from inside (its corners,
## walls, floor and roof edges at the normal lens) and the open ground
## outside it, each view drawn with the overlay ON and OFF (pictures
## mine_bricks_<view>_on/off.png in user://dev). Counts: instances, bricks in
## reach, how far the overlay reached; the fill's cost over a full turn (24
## picks, one a frame). Checks: bricks are laid (inside and out), within
## max_bricks, every picked brick within range, a fill under 2 ms.
func _run_bricks_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	set_on_foot(false)
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	if kit != null:
		for layer: CanvasLayer in [kit.hud, kit._aggro_layer]:
			if layer != null:
				layer.visible = false
	var fails := 0
	var check := func(passed: bool, what: String) -> void:
		print("[mine-bricks] %s  %s" % ["ok  " if passed else "FAIL", what])
	if bricks == null or not _overlay_on:
		print("[mine-bricks] FAIL  the overlay is off (Chamfered brick edges off)")
		get_tree().quit()
		return
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var site := _build_gate_room()
	var o: Vector2i = site[0]
	var b: int = site[1]
	var mid := Vector3((o.x + 7.5) * stud, (b + 9) * plate, (o.y + 0.5) * stud)
	_fly_to(Vector3(mid.x, b * plate + 0.05, mid.z), Vector3(0, 0, -1))
	await _frames(60)
	await _freeze_collapse()
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x, b + 18, o.y - 9), Vector3i(o.x + 14, b + 20, o.y + 9), 4, true))
	_flush_edits()
	_streamer.settle(Vector2(mid.x, mid.z))
	await _frames(90)
	var cam0 := get_viewport().get_camera_3d()
	var shot_cam := Camera3D.new()
	add_child(shot_cam)
	shot_cam.attributes = cam0.attributes
	shot_cam.near = 0.02
	shot_cam.fov = cam0.fov
	shot_cam.current = true
	# Inside: two corners, a wall straight on, floor and roof edges.
	var views := []
	var c0 := Vector3((o.x + 1) * stud, (b + 3) * plate, (o.y - 8) * stud)
	var c1 := Vector3((o.x + 14) * stud, (b + 15) * plate, (o.y + 9) * stud)
	views.append(["room_corner", Transform3D(Basis(), mid.lerp(Vector3(c0.x, mid.y, c0.z), 0.4)).looking_at(c0)])
	views.append(["room_roof", Transform3D(Basis(), mid.lerp(Vector3(c1.x, mid.y, c1.z), 0.4)).looking_at(c1)])
	views.append(["room_wall", Transform3D(Basis(), mid).looking_at(mid + Vector3(0, -0.3, -4.0))])
	views.append(["room_floor", Transform3D(Basis(), mid + Vector3(0, 0.6, 0)).looking_at(
			Vector3(mid.x + 1.5, b * plate, mid.z + 1.0))])
	# Outside: the open ground beside the room, from a walker's height.
	var gx := o.x - 12
	var gz := o.y
	var gy := BrickTerrain.surface_plate(gx, gz)
	var eye_out := Vector3(gx * stud, (gy + 1) * plate + 1.7, gz * stud)
	views.append(["ground", Transform3D(Basis(), eye_out).looking_at(eye_out + Vector3(-3.0, -1.6, 1.0))])
	views.append(["ground_far", Transform3D(Basis(), eye_out).looking_at(eye_out + Vector3(-4.0, -0.4, -2.0))])
	# Over the horizon: the view's middle meets no brick within reach, so none
	# is laid (view only, the user 2026-12-08), not those at the view's foot.
	views.append(["sky", Transform3D(Basis(), eye_out).looking_at(eye_out + Vector3(-4.0, 1.2, -2.0))])
	# The dark room's own bricks, from each room view's pick: none lit by the
	# sky on a face inside it (the light is the bake's, of the faces it drew),
	# and no box reaching into its air.
	var rlo := Vector3((o.x + 1) * stud, b * plate, (o.y - 8) * stud)
	var rhi := Vector3((o.x + 14) * stud, (b + 18) * plate, (o.y + 9) * stud)
	var lit := 0
	var intrude := 0
	var scan := func(tag: String) -> Array:
		var n_lit := 0
		var n_in := 0
		var rb := bricks.buffer
		for i in bricks.count:
			var k := i * TerrainBricks.STRIDE
			var size := Vector3(rb[k], rb[k + 5], rb[k + 10])
			var c := Vector3(rb[k + 3], rb[k + 7], rb[k + 11])
			var blo := c - size * 0.5
			var bhi := c + size * 0.5
			var lv := []
			var any := false
			for f in 6:
				for corner in 4:
					var n := f * 4 + corner
					var l := (int(rb[k + 16 + int(n / 6.0)]) >> (4 * (n % 6))) & 15
					lv.append(l)
					# Every face's corner that is a corner of the box on the
					# room's surface (edges in), hidden faces too: a bevel
					# facet leaning to a hidden face draws its light there
					# (2026-12-08: a wall brick's top and left read the
					# outside's 15, white lines in the dark). Its corners
					# deeper in the wall may be the far side's light.
					var hi := f % 2 == 0
					var cu := corner & 1
					var cv := (corner >> 1) & 1
					var vx := (1 if hi else 0) if f < 2 else cu
					var vy := cv if f < 2 else ((1 if hi else 0) if f < 4 else cv)
					var vz := cu if f < 2 else (cv if f < 4 else (1 if hi else 0))
					var vp := Vector3(bhi.x if vx == 1 else blo.x, bhi.y if vy == 1 else blo.y, bhi.z if vz == 1 else blo.z)
					var on_room := vp.x > rlo.x - 0.01 and vp.x < rhi.x + 0.01 and vp.y > rlo.y - 0.01 \
							and vp.y < rhi.y + 0.01 and vp.z > rlo.z - 0.01 and vp.z < rhi.z + 0.01
					if on_room and l >= 6:
						any = true
			# Into the room's air (it is all air, 1 cm in from its faces)?
			if blo.x < rhi.x - 0.01 and bhi.x > rlo.x + 0.01 and blo.y < rhi.y - 0.01 and bhi.y > rlo.y + 0.01 \
					and blo.z < rhi.z - 0.01 and bhi.z > rlo.z + 0.01:
				n_in += 1
				if n_in <= 4:
					print("[mine-bricks]   %s: in the room's air: box %s..%s" % [tag, blo, bhi])
			if any:
				n_lit += 1
				if n_lit <= 6:
					print("[mine-bricks]   %s: lit in the room: box %s..%s faces' corners %s" % [tag, blo, bhi, lv])
		return [n_lit, n_in]
	var bright: Array[int] = []   # a room view's brightest: on, off, on, off ...
	var room_count := 0
	var out_count := 0
	var past_laid := 0      # bricks laid in views whose middle looked past the reach
	var past_views := 0
	var off_middle := 0     # laid bricks (not the one looked at) outside the look angle
	for v: Array in views:
		var t: Transform3D = v[1]
		shot_cam.global_transform = t
		if str(v[0]) == "ground":
			_streamer.settle(Vector2(t.origin.x, t.origin.z))
		for on in [true, false]:
			bricks.set_enabled(on)
			await _frames(6)
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			img.save_png(dev + "mine_bricks_%s_%s.png" % [v[0], "on" if on else "off"])
			if str(v[0]).begins_with("room"):
				# Its brightest pixel but twenty, with and without the bricks.
				img.convert(Image.FORMAT_L8)
				var grey := img.get_data()
				grey.sort()
				bright.append(grey[grey.size() - 21])
		bricks.set_enabled(true)
		await _frames(3)
		print("[mine-bricks] %-11s %s" % [v[0], bricks.readout()])
		if bricks.look_m < 0.0:
			past_views += 1
			past_laid += bricks.count
		var e0 := to_local(shot_cam.global_position)
		var f0 := (global_transform.basis.inverse() * -shot_cam.global_transform.basis.z).normalized()
		var off_here := 0
		for i in bricks.count:
			var k := i * TerrainBricks.STRIDE
			var to := Vector3(bricks.buffer[k + 3], bricks.buffer[k + 7], bricks.buffer[k + 11]) - e0
			if rad_to_deg(to.angle_to(f0)) > bricks.look_deg + 0.01:
				off_here += 1
		off_middle += maxi(off_here - 1, 0)   # the brick hit may sit off-angle (a big box close by)
		if str(v[0]).begins_with("room"):
			room_count = maxi(room_count, bricks.count)
			var got: Array = scan.call(str(v[0]))
			lit += int(got[0])
			intrude += int(got[1])
		else:
			out_count = maxi(out_count, bricks.count)
	var ok: bool = past_views >= 1 and past_laid == 0
	check.call(ok, "looking past %.0f m lays no brick (%d views, %d laid)" % [bricks.range_m, past_views, past_laid])
	fails += 0 if ok else 1
	ok = off_middle == 0
	check.call(ok, "every brick laid within %.0f deg of the view's middle (%d outside)" % [bricks.look_deg, off_middle])
	fails += 0 if ok else 1
	ok = lit == 0
	check.call(ok, "no sky light at the dark room's brick corners, hidden faces too (%d bricks lit)" % lit)
	fails += 0 if ok else 1
	# ...and seen: the bricks laid light up nothing the flat walls do not. The
	# corners above are not the whole of it: a corner brick runs on through the
	# wall, and its far end's daylight showed along its bevel in the room as a
	# bright slit (63 and 82 of 255 where the walls are 13; HandoffEditCells 5h).
	ok = not bright.is_empty()
	for i in range(0, bright.size() - 1, 2):
		ok = ok and bright[i] <= bright[i + 1] + 10
	check.call(ok, "no bright slit on the dark room's bricks (brightest of 255, laid then not: %s)" % [bright])
	fails += 0 if ok else 1
	ok = intrude == 0
	check.call(ok, "no brick's box in the room's air (%d)" % intrude)
	fails += 0 if ok else 1
	# A handful by design since 2026-12-07 (TerrainBricks.max_bricks 10).
	ok = room_count >= mini(bricks.max_bricks, 5)
	check.call(ok, "bricks laid in the room (%d)" % room_count)
	fails += 0 if ok else 1
	ok = out_count >= mini(bricks.max_bricks, 5)
	check.call(ok, "bricks laid on the open ground (%d)" % out_count)
	fails += 0 if ok else 1
	# The turn: 24 picks, one a frame, from the room's middle.
	bricks.worst_fill_ms = 0.0
	var sum := 0.0
	var most := 0
	for i in 24:
		var yaw := TAU * i / 24.0
		shot_cam.global_transform = Transform3D(Basis(), mid).looking_at(mid + Vector3(sin(yaw), -0.2, cos(yaw)))
		await get_tree().process_frame
		sum += bricks.fill_ms
		most = maxi(most, bricks.count)
	print("[mine-bricks] turn: fill %.2f ms mean, %.2f worst; up to %d instances" % [sum / 24.0, bricks.worst_fill_ms, most])
	ok = bricks.worst_fill_ms < 2.0
	check.call(ok, "a fill under 2 ms (worst %.2f)" % bricks.worst_fill_ms)
	fails += 0 if ok else 1
	ok = most <= bricks.max_bricks
	check.call(ok, "within max_bricks (%d <= %d)" % [most, bricks.max_bricks])
	fails += 0 if ok else 1
	# Every instance within range of the eye (its box), from the buffer this
	# script wrote: the transform's origin and scale.
	var buf: PackedFloat32Array = bricks.buffer
	var e := to_local(shot_cam.global_position)
	var worst_d := 0.0
	for i in bricks.count:
		var k := i * TerrainBricks.STRIDE
		var size := Vector3(buf[k], buf[k + 5], buf[k + 10])
		var c := Vector3(buf[k + 3], buf[k + 7], buf[k + 11])
		var q := e.clamp(c - size * 0.5, c + size * 0.5)
		worst_d = maxf(worst_d, q.distance_to(e))
	ok = worst_d <= bricks.range_m + 0.01
	check.call(ok, "every brick within range (farthest %.2f m of %.1f)" % [worst_d, bricks.range_m])
	fails += 0 if ok else 1
	# A shot (stage 6): the brick goes the frame it is hit, its hole drawn by
	# the overlay till the rebuilt tile is; pictures the next frame and once
	# the hole is the ground's own (mine_bricks_shot_now / _later).
	shot_cam.global_transform = views[4][1]
	_streamer.settle(Vector2(shot_cam.global_position.x, shot_cam.global_position.z))
	await _frames(20)
	var aim := to_local(shot_cam.global_position) + (-shot_cam.global_transform.basis.z) * 2.5
	var sc := Vector2i(floori(aim.x / stud), floori(aim.z / stud))
	var shot_at := Vector3((sc.x + 0.5) * stud, _ground_m(sc.x, sc.y) - 0.02, (sc.y + 0.5) * stud)
	# The gate jumped here: as at the far shot, the cold second after is not
	# what this checks (a walker's ring is warm before they shoot).
	await _warm_wait("near shot")
	var gens0: Dictionary = _streamer._gen.duplicate()
	var n_shot := _shot_log_start()
	_mine(to_global(shot_at), Vector3.DOWN, null)
	# 5d: no instant hole -- the rebuilt tile, drawn the frame after the shot.
	var late: int = await _edit_drawn_after(gens0)
	await _shot_log_print("near shot", gens0, n_shot)
	await _more_shots("near", func(i: int) -> void:
		var x := sc.x + (i * 5) % 11 - 5
		var z := sc.y + (i * 3) % 7 - 3
		_mine(to_global(Vector3((x + 0.5) * stud, _ground_m(x, z) - 0.02, (z + 0.5) * stud)), Vector3.DOWN, null))
	ok = late >= 0 and late <= 1
	check.call(ok, "a shot brick's hole is drawn by the next frame (%d frames)" % late)
	fails += 0 if ok else 1
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dev + "mine_bricks_shot_now.png")
	await _frames(4)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dev + "mine_bricks_shot_later.png")
	# A FAR shot, past the laid bricks (~20 m): its tile's bake is bigger (the
	# behind cells, more regions), and must land by the next frame too.
	var far_at := to_local(cam.global_position) + Vector3(-cam.global_transform.basis.z.x, 0.0,
			-cam.global_transform.basis.z.z).normalized() * 20.0
	var fc := Vector2i(floori(far_at.x / stud), floori(far_at.z / stud))
	var far_shot := Vector3((fc.x + 0.5) * stud, _ground_m(fc.x, fc.y) - 0.02, (fc.y + 0.5) * stud)
	# The light ring warmed round where the camera now is (it moved: a
	# teleport's first second is the cold case, Docs/HandoffEditCells.md 5d).
	await _warm_wait("far shot")
	gens0 = _streamer._gen.duplicate()
	_streamer.log_latency = true
	_streamer.latency_log.clear()
	_streamer.gen_log.clear()
	BrickTerrain.get_tile_pack_stats(true)
	var f_shot := Engine.get_process_frames()
	_mine(to_global(far_shot), Vector3.DOWN, null)
	late = await _edit_drawn_after(gens0)
	await _frames(2)
	_print_bake_split("far shot")
	var fst: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	var fw := {}
	for c in _streamer._gen:
		if int(_streamer._gen[c]) > int(gens0.get(c, 0)):
			fw[c] = int(_streamer._gen[c])
	print("[mine-bricks] far shot: eye tile %s, tiles %s%s; light fallbacks %d, chunks made %d; rebaked for global %d, cells %d, behind %d, pieces %d, edges %d" % [
			str(_tile_of(_eye())), str(fw), _gen_chain(fw, f_shot), int(fst.get("light_fallbacks", 0)),
			int(fst.get("light_made", 0)), int(fst.get("region_why_global", 0)), int(fst.get("region_why_cells", 0)),
			int(fst.get("region_why_behind", 0)), int(fst.get("region_why_pieces", 0)), int(fst.get("region_why_edges", 0))])
	print("[mine-bricks] far shot: global changed by field %d, flags %d (tile bakes)" % [int(fst.get("region_global_field", 0)),
			int(fst.get("region_global_flags", 0))])
	_streamer.log_latency = false
	# The first shot there pays once for what changed round it since its
	# tiles were last baked (the room built next door: their kept regions'
	# fill serial, every region baked again): reported, not checked. The
	# next shot beside it is the steady case.
	print("[mine-bricks] far shot, first there: drawn after %d frames" % late)
	await _frames(10)
	await get_tree().process_frame
	gens0 = _streamer._gen.duplicate()
	_streamer.log_latency = true
	_streamer.latency_log.clear()
	_streamer.gen_log.clear()
	BrickTerrain.get_tile_pack_stats(true)
	_mine(to_global(Vector3((fc.x + 2.5) * stud, _ground_m(fc.x + 2, fc.y) - 0.02, (fc.y + 0.5) * stud)), Vector3.DOWN, null)
	late = await _edit_drawn_after(gens0)
	await _frames(2)
	# The steady case's own split: which stage keeps it past one frame.
	_print_bake_split("far shot, next")
	var nst: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	print("[mine-bricks] far shot, next: late landed %d (all bakes so far); rebaked for global %d, cells %d, behind %d, pieces %d, edges %d" % [
			_streamer.late_landed, int(nst.get("region_why_global", 0)), int(nst.get("region_why_cells", 0)),
			int(nst.get("region_why_behind", 0)), int(nst.get("region_why_pieces", 0)), int(nst.get("region_why_edges", 0))])
	_streamer.log_latency = false
	ok = late >= 0 and late <= 1
	check.call(ok, "a far brick's (%.0f m) hole, the next shot there, is drawn by the next frame (%d frames)" % [
			to_local(cam.global_position).distance_to(far_shot), late])
	fails += 0 if ok else 1
	print("[mine-bricks] %s; %s" % ["PASS" if fails == 0 else "%d FAILED" % fails, bricks.readout()])
	get_tree().quit()


## What follows the eye (kept light, live cells) made round where it is now: a
## gate jumps, a player walks (Docs/HandoffEditCells.md 5d, the cold case).
func _warm_wait(tag: String) -> void:
	var n := 0
	while not warm_done() and n < 600:
		await get_tree().process_frame
		n += 1
	print("[shot] %s: light ring warm after %d frames" % [tag, n])
	await get_tree().process_frame   # a shot comes before the frame's process


## A gate's shot, where its frames went: the streamer's clock on (start) and
## each tile it marked printed with its bakes' frames and ms (print).
func _shot_log_start() -> int:
	print("[shot] eye tile %s, light ring warm %s" % [str(_tile_of(_eye())), str(warm_done())])
	_streamer.log_latency = true
	_streamer.latency_log.clear()
	_streamer.gen_log.clear()
	BrickTerrain.get_tile_pack_stats(true)
	return Engine.get_process_frames()


func _shot_log_print(tag: String, gens0: Dictionary, f0: int) -> void:
	await _frames(4)
	var want := {}
	for c in _streamer._gen:
		if int(_streamer._gen[c]) > int(gens0.get(c, 0)):
			want[c] = int(_streamer._gen[c])
	print("[shot] %s: frame %.1f ms; tiles %s" % [tag, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			_gen_chain(want, f0)])
	var t0 := -1
	for r in _streamer.latency_log:
		t0 = int(r.dirty) if t0 < 0 else mini(t0, int(r.dirty))
	for r in _streamer.latency_log:
		var at: Array[String] = []
		for k in ["dirty", "bake", "run0", "run1", "land", "swap"]:
			if r.has(k):
				at.append("%s %.1f" % [k, (int(r[k]) - t0) / 1000.0])
		print("[shot]   %s: %s" % [str(r.c), ", ".join(at)])
	_print_bake_split(tag)
	var st: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	var why := {}
	for k in st:
		if (str(k).begins_with("region_") or str(k).begins_with("light_")) and str(st[k]) != "0":
			why[k] = st[k]
	print("[shot] %s: %s" % [tag, str(why)])
	_streamer.log_latency = false


## `--shots=N`: N more shots after a gate's own, half a second apart, and how
## many frames each hole took: a report (one shot a run is too noisy to
## compare two builds by).
func _more_shots(tag: String, shoot: Callable) -> void:
	var n := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			n = int(a.get_slice("=", 1))
	if n <= 0:
		return
	var took: Array[int] = []
	_streamer.log_latency = true
	_streamer.latency_log.clear()
	BrickTerrain.get_tile_pack_stats(true)
	for i in n:
		await _frames(30)
		await get_tree().process_frame
		var g0: Dictionary = _streamer._gen.duplicate()
		shoot.call(i)
		took.append(await _edit_drawn_after(g0))
	await _frames(4)
	_print_bake_split(tag + " shots")
	_streamer.log_latency = false
	var by := {}
	for t in took:
		by[t] = int(by.get(t, 0)) + 1
	print("[shot] %s, %d more: frames %s = %s" % [tag, n, str(took), str(by)])


## Frames after the edit just made until every tile it marked (its `_gen`
## past `gens0`) is drawn at that generation: 0 its own frame, 1 the next
## (Docs/HandoffEditCells.md 5d); -1 when it marked none, 999 never.
func _edit_drawn_after(gens0: Dictionary) -> int:
	var want := {}
	for c in _streamer._gen:
		if int(_streamer._gen[c]) > int(gens0.get(c, 0)):
			want[c] = int(_streamer._gen[c])
	if want.is_empty():
		return -1
	var f0 := Engine.get_process_frames()
	for i in 300:
		await RenderingServer.frame_pre_draw
		var all := true
		for c in want:
			if int(_streamer.drawn_gen.get(c, -1)) < int(want[c]):
				all = false
		if all:
			return Engine.get_process_frames() - f0
		await get_tree().process_frame
	return 999


## -- --gate=seams: does the near tier's chamfer open the walls of a room?
## The stone room roofed over, an unlit MAGENTA box round its outside, and
## close views of its walls, inside corners, floor and roof edges through a
## narrow lens: any magenta pixel is a slit through a wall (the bright dotted
## lines up a dark room's wall seams, MineWorld.md 19). Counted with the
## geometry chamfer off and on; on must add none.
func _run_seams_gate() -> void:
	if "--deep" in OS.get_cmdline_user_args():
		await _run_seams_deep()
		return
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	set_on_foot(false)
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	if kit != null:
		for layer: CanvasLayer in [kit.hud, kit._aggro_layer]:
			if layer != null:
				layer.visible = false
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var site := _build_gate_room()
	var o: Vector2i = site[0]
	var b: int = site[1]
	var t_min: int = site[2]
	var mid := Vector3((o.x + 7.5) * stud, (b + 9) * plate, (o.y + 0.5) * stud)
	_fly_to(Vector3(mid.x, b * plate + 0.05, mid.z), Vector3(0, 0, -1))
	await _frames(60)
	await _freeze_collapse()
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x, b + 18, o.y - 9), Vector3i(o.x + 14, b + 20, o.y + 9), 4, true))
	_flush_edits()
	# The magenta box, half a stud outside the shell all round.
	var lo := Vector3(o.x * stud - stud * 0.5, mini(t_min, b - 3) * plate - 0.2, (o.y - 9) * stud - stud * 0.5)
	var hi := Vector3((o.x + 15) * stud + stud * 0.5, (b + 21) * plate + 0.2, (o.y + 10) * stud + stud * 0.5)
	var box := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = hi - lo
	box.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1, 0, 1)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	box.material_override = mat
	box.position = (lo + hi) * 0.5
	add_child(box)
	# The tunnel runs out through the box: a black card across it, just inside
	# the shell's outer face, so looking down the tunnel is not a hole.
	var card := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(0.01, 3.0 * plate + 0.1, stud + 0.1)
	card.mesh = cm
	var black := StandardMaterial3D.new()
	black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	black.albedo_color = Color.BLACK
	card.material_override = black
	card.position = Vector3((o.x + 15.0) * stud, (b + 1.5) * plate, (o.y + 0.5) * stud)
	add_child(card)
	# Views from inside: the four inside corners at three heights, each wall
	# straight on, the floor's and roof's edges; 14 degrees, like a scope.
	var views := []
	var corners := [Vector3(o.x + 1, 0, o.y - 8), Vector3(o.x + 14, 0, o.y - 8),
			Vector3(o.x + 14, 0, o.y + 9), Vector3(o.x + 1, 0, o.y + 9)]
	for k in corners.size():
		var cxz: Vector3 = corners[k] * stud
		for h in [b + 2, b + 9, b + 16]:
			var at := Vector3(cxz.x, h * plate, cxz.z)
			var from := mid.lerp(Vector3(at.x, mid.y, at.z), 0.55)
			views.append(Transform3D(Basis(), from).looking_at(at))
	for a in 8:
		var yaw := TAU * a / 8.0
		var dir := Vector3(sin(yaw), 0, cos(yaw))
		for tilt in [-0.5, 0.0, 0.5]:
			views.append(Transform3D(Basis(), mid).looking_at(mid + dir * 4.0 + Vector3(0, tilt * 4.0, 0)))
	# Its own camera: the walker's is posed from the walker every frame.
	var cam0 := get_viewport().get_camera_3d()
	var shot_cam := Camera3D.new()
	add_child(shot_cam)
	shot_cam.attributes = cam0.attributes
	shot_cam.near = 0.02
	shot_cam.current = true
	var fov0 := shot_cam.fov
	var count := func(tag: String) -> Array:
		shot_cam.fov = 14.0
		var total := 0
		var worst := 0
		var lines := 0
		for i in views.size():
			shot_cam.global_transform = views[i]
			await _frames(4)
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			var n := 0
			for y in img.get_height():
				for x in img.get_width():
					var c := img.get_pixel(x, y)
					if c.r > 0.45 and c.b > 0.45 and c.g < 0.6 * minf(c.r, c.b):
						n += 1
			total += n
			lines += 1 if n > 0 else 0
			if i % 9 == 0:
				img.save_png(dev + "mine_seams_%s_view%d.png" % [tag, i])
			if n > worst:
				worst = n
				img.save_png(dev + "mine_seams_%s.png" % tag)
		print("[mine-seams] %-3s magenta %d px over %d views (%d views with any, worst %d)" % [tag, total, views.size(), lines, worst])
		shot_cam.fov = fov0
		return [total, lines]
	var settle := func() -> void:
		_streamer.invalidate(Rect2i(-(1 << 20), -(1 << 20), 1 << 21, 1 << 21))
		_streamer.settle(Vector2(mid.x, mid.z))
		await _frames(90)
	# The chamfer is the brick overlay's real bricks over the sunken flat
	# ground (Docs/BrickOverlay.md): off, then on.
	if _overlay_on:
		bricks.set_enabled(false)
	await settle.call()
	var off: Array = await count.call("off")
	if _overlay_on:
		bricks.set_enabled(true)
	await settle.call()
	var on: Array = await count.call("on")
	# Both tiers whole: the chamfer's slits and the flat tier's T-junction
	# cracks were both seen as dots in a dark cave.
	var ok: bool = on[0] == 0 and off[0] == 0
	print("[mine-seams] %s  %s on %d px, off %d px" % ["PASS" if ok else "FAIL",
			"overlay" if _overlay_on else "chamfer", on[0], off[0]])
	get_tree().quit()


## THE KEPT LIGHT WARMED AHEAD (Docs/HandoffEditCells.md 5d): the light
## ring's tiles (2 round the eye's), nearest first, have their kept light
## chunks made on a worker (BrickTerrain.warm_light), one tile at a time, at
## low priority, never waited on. Without it the first edit on ground never
## edited found no chunks, named its whole reach and every region there was
## relit in that edit's bakes: its hole 3-4 frames late. `-- --no-warm-light`
## is the old way (the A/B).
## The light ring (2) and a tile past it: a ring-edge tile's bake reads the
## light a few studs into the next tile (the far shot made 6 chunks in its bake).
const WARM_RING := 3
var warm_light_on := true
var _warm_task := -1
var _warm_tile := Vector2i.ZERO
var _warmed := {}
var _warm_out := [0]
var _warmed_secs := {}
var _warm_key := Vector3i.ZERO
var _warm_sec := false
## The task out makes a tile's live cells (_warm_cells_step), and when each
## tile was last tried: an edit meanwhile keeps none, tried again after a while.
var _warm_cells := false
var _cells_tried := {}
const CELLS_AGAIN_MS := 1000
var warm_secs := 0
var warm_made := 0
var warm_tiles := 0


## Every tile of the light ring round the eye warmed, the near ones' cells and
## generated tops kept (and no task out).
func warm_done() -> bool:
	if not warm_light_on or _warm_task >= 0:
		return not warm_light_on
	var span := BrickTerrain.get_tile_studs() * BrickWorld.get_stud_metres()
	var e := _eye()
	var c := Vector2i(floori(e.x / span), floori(e.z / span))
	for dz in range(-WARM_RING, WARM_RING + 1):
		for dx in range(-WARM_RING, WARM_RING + 1):
			var t := c + Vector2i(dx, dz)
			if not _warmed.has(t):
				return false
			# And the near tiles' cells (_warm_cells_step).
			if absi(dx) <= 2 and absi(dz) <= 2 and _streamer.has_tile(t) and not BrickTerrain.cells_kept(t.x, t.y):
				return false
	return true


func _warm_light_step(eye: Vector3) -> void:
	if _warm_task >= 0:
		if not WorkerThreadPool.is_task_completed(_warm_task):
			return
		WorkerThreadPool.wait_for_task_completion(_warm_task)
		_warm_task = -1
		# Warm once a pass has nothing left to make (a chunk refused because
		# an edit ran meanwhile is made on the next visit).
		if int(_warm_out[0]) == 0 and not _warm_cells:
			if _warm_sec:
				_warmed_secs[_warm_key] = true
				warm_secs += 1
			else:
				_warmed[_warm_tile] = true
				warm_tiles += 1
		warm_made += int(_warm_out[0])
		_warm_cells = false
	if not warm_light_on or not BrickTerrain.get_kept_light():
		return
	var span := BrickTerrain.get_tile_studs() * BrickWorld.get_stud_metres()
	var c := Vector2i(floori(eye.x / span), floori(eye.z / span))
	if _warm_cells_step(c):
		return
	var best := Vector2i.ZERO
	var best_d := 1 << 30
	for dz in range(-WARM_RING, WARM_RING + 1):
		for dx in range(-WARM_RING, WARM_RING + 1):
			var t := c + Vector2i(dx, dz)
			if _warmed.has(t):
				continue
			var d := dx * dx + dz * dz
			if d < best_d:
				best_d = d
				best = t
	if best_d == 1 << 30:
		_warm_section_step(eye, c)
		return
	# Tiles left behind are forgotten (their chunks age out of the store).
	if _warmed.size() > 100:
		for t in _warmed.keys():
			if absi(t.x - c.x) > WARM_RING or absi(t.y - c.y) > WARM_RING:
				_warmed.erase(t)
	_warm_tile = best
	_warm_sec = false
	var out := [0]
	_warm_out = out
	_warm_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = BrickTerrain.warm_light(best.x, best.y), false, "warm light")


## The tiles round the eye whose live cells are not kept (walked to, or out of
## the store while the eye was away): made on a worker, nearest first, so the
## next shot there finds its brick in under a ms (it made them itself, a
## 10-50 ms frame). Those kept stay while the eye is near (live_keep).
## True: a task is out.
func _warm_cells_step(c: Vector2i) -> bool:
	var best := Vector2i.ZERO
	var best_d := 1 << 30
	var now := Time.get_ticks_msec()
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var t := c + Vector2i(dx, dz)
			var d := dx * dx + dz * dz
			if d >= best_d or not _streamer.has_tile(t) or BrickTerrain.cells_kept(t.x, t.y) \
					or now - int(_cells_tried.get(t, -CELLS_AGAIN_MS)) < CELLS_AGAIN_MS:
				continue
			best_d = d
			best = t
	if best_d == 1 << 30:
		return false
	if _cells_tried.size() > 100:
		_cells_tried.clear()
	_cells_tried[best] = now
	_warm_cells = true
	_warm_out = [0]
	_warm_task = WorkerThreadPool.add_task(func() -> void:
		BrickTerrain.warm_cells(best.x, best.y), false, "warm cells")
	return true


## The ring's tiles warm: the deep tier's sections in it, from the eye's
## section one up and one down, nearest first (warm_light_section: the
## surface band leaves caves out, and a first edit in a cave fell back to
## naming its whole reach).
func _warm_section_step(eye: Vector3, c: Vector2i) -> void:
	if _deep == null:
		return
	var sy := floori(eye.y / BrickWorld.get_plate_metres() / float(BrickTerrain.get_deep_section_plates()))
	var best := Vector3i.ZERO
	var best_d := 1 << 30
	for k: Vector3i in _deep._secs:
		if _deep._secs[k] == null or _warmed_secs.has(k):
			continue
		if absi(k.x - c.x) > WARM_RING or absi(k.z - c.y) > WARM_RING or absi(k.y - sy) > 1:
			continue
		var d := (k.x - c.x) * (k.x - c.x) + (k.z - c.y) * (k.z - c.y) + (k.y - sy) * (k.y - sy) * 4
		if d < best_d:
			best_d = d
			best = k
	if best_d == 1 << 30:
		return
	if _warmed_secs.size() > 300:
		for k: Vector3i in _warmed_secs.keys():
			if absi(k.x - c.x) > WARM_RING or absi(k.z - c.y) > WARM_RING or absi(k.y - sy) > 1:
				_warmed_secs.erase(k)
	_warm_key = best
	_warm_sec = true
	var out := [0]
	_warm_out = out
	_warm_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = BrickTerrain.warm_light_section(best.x, best.y, best.z), false, "warm light")


## THE FACES BEHIND THE OVERLAY'S BRICKS, only round the eye
## (Docs/BrickOverlay.md 6b): the bake makes them for tiles within 2 of the
## eye's tile (and sections within 128 plates of it); here, as the eye moves,
## a tile or section that came into that ring without them is baked again,
## and one 2 tiles (or 64 plates) past it drops them. Every tile and section
## carrying them was ~200 MB more and the machine paged.
var _behind_at := Vector3i(1 << 30, 0, 0)
var _behind_eye_at := Vector2i(1 << 30, 0)
## With the reach on (BrickTerrain.set_behind_reach): the overlay's 12 m and
## 4 m for a tile's bake to land as the eye walks toward it (checked every
## BEHIND_STEP studs the eye moves).
const BEHIND_REACH_M := 16.0
const BEHIND_STEP := 4

func _behind_follow(eye: Vector3) -> void:
	var stud := BrickWorld.get_stud_metres()
	var span := BrickTerrain.get_tile_studs() * stud
	var c := Vector3i(floori(eye.x / span), floori(eye.y / BrickWorld.get_plate_metres()), floori(eye.z / span))
	# The kept light round the eye too (Docs/HandoffEditCells.md step 4).
	BrickTerrain.set_light_centre(Vector2i(c.x, c.z))
	if not BrickTerrain.get_behind_faces():
		return
	BrickTerrain.set_behind_centre(c)
	var es := Vector2i(floori(eye.x / stud), floori(eye.z / stud))
	BrickTerrain.set_behind_eye(es)
	var by_reach := BrickTerrain.get_behind_reach() > 0
	if c.x == _behind_at.x and c.z == _behind_at.z and absi(c.y - _behind_at.y) < 32 \
			and (not by_reach or maxi(absi(es.x - _behind_eye_at.x), absi(es.y - _behind_eye_at.y)) < BEHIND_STEP):
		return
	_behind_at = c
	_behind_eye_at = es
	for k in _streamer._tiles:
		var tile: TerrainTile = _streamer._tiles[k]
		if tile == null:
			continue
		if BrickTerrain.behind_wanted(k.x, -2147483648, k.y):
			if not tile.behind_baked:
				_streamer.refresh(Rect2i(k, Vector2i.ONE))
		elif tile.behind_baked and maxi(absi(k.x - c.x), absi(k.y - c.z)) > 3:
			tile.drop_behind()
	var sp := BrickTerrain.get_deep_section_plates()
	for k in _deep._secs:
		var sec: TerrainTile = _deep._secs[k]
		if sec == null:
			continue
		if BrickTerrain.behind_wanted(k.x, k.y, k.z):
			if not sec.behind_baked:
				_deep.rebake(k)
		elif sec.behind_baked and (maxi(absi(k.x - c.x), absi(k.z - c.z)) > 3
				or k.y * sp > c.y + 192 or (k.y + 1) * sp < c.y - 192):
			sec.drop_behind()


## Until every tile and tree the view asks for is in and every one past it
## gone (40 s at most).
func _view_filled() -> void:
	await _frames(20)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 40000 and (_trees.waiting() > 0 or _streamer._drops_pending > 0
			or _streamer._wanted_missing(Vector2(walker.global_position.x, walker.global_position.z)) > 0):
		await get_tree().process_frame


## -- --gate=view (Docs/MineWorld.md 22): the World view menu. Opened from the
## world menu's button (whose World tab no longer has the view settings),
## View distance set to Low (ground and trees draw in), then
## every value changed, Apply clicked: the world takes each at once -- the
## detail and cave radii, the overlay off, the cave light, the far ground's
## detail (its tier laid out again and swapped in) -- and a gate writes no
## player file.
func _run_view_gate() -> void:
	await _frames(90)
	# The whole view in first (it fills in during play), so Low has something
	# to take away.
	await _view_filled()
	var fails := [0]
	var check := func(passed: bool, what: String) -> void:
		print("[mine-view] %s  %s" % ["ok  " if passed else "FAIL", what])
		if not passed:
			fails[0] += 1
	var had_file := FileAccess.file_exists(WorldView.PATH)
	var file_time := FileAccess.get_modified_time(WorldView.PATH) if had_file else 0
	toggle_menu()
	await _frames(10)
	_menu.call(&"build_all_tabs")   # tabs are built when first shown
	var labels := []
	for l: Label in _menu.find_children("*", "Label", true, false):
		labels.append(l.text)
	check.call(not labels.has("Full detail radius (tiles)") and not labels.has("Chamfered brick edges")
			and not labels.has("Cave view distance (tiles)"),
			"the world menu has no view settings left (they apply only on Generate there)")
	var open_b: Button = null
	for b: Button in _menu.find_children("*", "Button", true, false):
		if b.text.begins_with("World view"):
			open_b = b
	check.call(open_b != null, "the world menu has a World view button")
	if open_b != null:
		await _click(open_b.get_global_rect().get_center())
		await _frames(10)
	var vm := find_child("WorldViewMenu", true, false)
	check.call(vm != null, "it opens the World view menu")
	if vm == null:
		get_tree().quit()
		return
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(UserPaths.DEV + "mine_view_menu.png")
	# The View distance choice: Low sets all four distances, and on Apply the
	# ground and the trees draw in to it.
	var trees_far := _trees.count
	var tiles_far: int = _streamer._tiles.size()
	var sim_far: float = water.sim_radius_m
	var pick := vm.find_child("ViewDistance", true, false) as OptionButton
	check.call(pick != null and pick.get_item_text(pick.selected) == "Far", "View distance shows Far, the default")
	if pick != null:
		pick.select(1)
		pick.item_selected.emit(1)
	await _frames(5)
	check.call(WorldView.distance_of(vm.v) == "Low", "picking Low sets the distances to Low's")
	for b: Button in vm.find_children("*", "Button", true, false):
		if b.text == "Apply":
			await _click(b.get_global_rect().get_center())
			break
	# The world stands still while the menus are open. Then 40 tiles on: where
	# the eye stands, the block kept round the edge covers all that Far had.
	vm.call("_close")
	_menu.call("_close")
	set_on_foot(false)
	walker.place(walker.global_position + Vector3(450.0, 40.0, 0.0), Vector3.RIGHT)
	await _view_filled()
	check.call(_streamer.near_radius == 4 and _streamer._tiles.size() < tiles_far,
			"Apply Low: full detail 4 tiles (radius %d, %d -> %d tiles)" % [_streamer.near_radius, tiles_far, _streamer._tiles.size()])
	check.call(is_equal_approx(sim_far, water.sim_radius_m),
			"water runs as far at Far as at Low (%.0f m, %.0f m)" % [sim_far, water.sim_radius_m])
	# No cell of trees kept past the new reach (a count would say how wooded
	# the place is; a cell's quarter: the plan is made again only that often).
	var cell_m := float(TerrainTrees.STREAM_CELL) * BrickWorld.get_stud_metres()
	var furthest := 0.0
	for c: Vector2i in _trees._cells:
		var mid := (Vector2(c) + Vector2(0.5, 0.5)) * cell_m
		furthest = maxf(furthest, mid.distance_to(Vector2(walker.global_position.x, walker.global_position.z)))
	check.call(is_equal_approx(_trees.cull_m, _tree_reach()) and _tree_reach() < 200.0
			and furthest <= _trees.drop_m + cell_m * 0.25
			and (_trees._sets.values() as Array).all(func(t: ImpostorLod) -> bool: return is_equal_approx(t.cull_range, _tree_reach())),
			"Apply Low: trees to %.0f m, the furthest cell kept %.0f m off (%d -> %d trees)" % [
			_trees.cull_m, furthest, trees_far, _trees.count])
	var before_tiles: int = _streamer._tiles.size()
	open_view_menu()
	await _frames(10)
	vm = find_child("WorldViewMenu", true, false)
	vm.v["detail_tiles"] = 6
	vm.v["cave_tiles"] = 6
	vm.v["far_detail"] = 2
	vm.v["chamfer"] = false
	vm.v["cave_light"] = 0.05
	vm.v["cave_fade"] = false
	var apply_b: Button = null
	for b: Button in vm.find_children("*", "Button", true, false):
		if b.text == "Apply":
			apply_b = b
	await _click(apply_b.get_global_rect().get_center())
	await _frames(5)
	check.call(_streamer.near_radius == 6 and _deep.radius == 6,
			"Apply: detail and cave radii 6 (streamer %d, caves %d)" % [_streamer.near_radius, _deep.radius])
	check.call(not _overlay_on and bricks != null and not bricks.enabled and not BrickTerrain.get_behind_faces(),
			"Apply: real brick edges off (overlay %s, behind faces %s)" % [_overlay_on, BrickTerrain.get_behind_faces()])
	check.call(is_equal_approx(float(_mat.get_shader_parameter(&"sky_light_floor")), 0.05)
			and is_equal_approx(CAVE_DEEP_LIGHT, 0.05), "Apply: darkest cave light 0.05 on the ground and the exposure")
	check.call(TerrainCoarse.detail == 2 and not bool(WorldView.get_value("cave_fade")),
			"Apply: distant ground Low, cave fade off")
	vm.call("_close")
	await _frames(5)
	for w in 900:
		if _far.built_detail == 2 and _far_next == null:
			break
		await get_tree().process_frame
	check.call(_far.built_detail == 2 and _far.triangle_count() < 100000,
			"the far ground laid out again at Low and swapped in (%d tris)" % _far.triangle_count())
	await _view_filled()
	check.call(_streamer._tiles.size() > before_tiles,
			"more detail tiles round the eye after a radius of 6 (%d -> %d)" % [before_tiles, _streamer._tiles.size()])
	var now_time := FileAccess.get_modified_time(WorldView.PATH) if FileAccess.file_exists(WorldView.PATH) else 0
	check.call(FileAccess.file_exists(WorldView.PATH) == had_file and now_time == file_time,
			"a gate writes no player view file")
	# Back on: the overlay returns.
	WorldView.values["chamfer"] = true
	apply_view()
	await _frames(30)
	check.call(_overlay_on and bricks.enabled, "real brick edges back on")
	print("[mine-view] %s (%d failures)" % ["PASS" if fails[0] == 0 else "FAIL", fails[0]])
	get_tree().quit()


## -- --gate=slits: see-through slits in the OPEN ground near the eye (the
## user, 2026-11-24: "see through seams at the grid", gone with the chamfer
## off). The sky is a flat MAGENTA; scoped views look down across tile edges
## and corners from 2-10 m, so every pixel is ground: a magenta one is a slit.
## Counted three ways: the overlay off (flat ground, nothing sunk), the
## overlay's recess with its bricks hidden (what is open where no brick is
## laid: behind the eye, past the view), and the overlay whole. Fixed by
## the recess along the eye's ray (terrain.gdshader): 39359 px whole and
## 600288 px with its bricks hidden before, as the flat ground (~46) after.
func _run_slits_gate() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	set_on_foot(false)
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	if kit != null:
		for layer: CanvasLayer in [kit.hud, kit._aggro_layer]:
			if layer != null:
				layer.visible = false
	collapse.process_mode = Node.PROCESS_MODE_DISABLED
	var env: Environment = _rig.env
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(1, 0, 1)
	env.fog_enabled = false
	env.volumetric_fog_enabled = false
	var stud := BrickWorld.get_stud_metres()
	var ts := BrickTerrain.get_tile_studs()
	var e := _eye()
	var t := Vector2i(floori(e.x / (ts * stud)), floori(e.z / (ts * stud)))
	# The edges and corner of the eye's tile: points on the ground there.
	var marks: Array[Vector2i] = []
	for k in 4:
		marks.append(Vector2i((t.x + 1) * ts, t.y * ts + 4 + k * 8))   # +x edge
		marks.append(Vector2i(t.x * ts + 4 + k * 8, (t.y + 1) * ts))   # +z edge
	marks.append(Vector2i((t.x + 1) * ts, (t.y + 1) * ts))             # corner
	var views := []
	for m in marks:
		var at := Vector3(m.x * stud, _ground_m(m.x, m.y), m.y * stud)
		for a in 6:
			var yaw := TAU * (a + 0.5) / 6.0
			for d in [2.0, 5.0, 9.0]:
				var from := at + Vector3(sin(yaw) * d, 1.7 + d * 0.25, cos(yaw) * d)
				views.append(Transform3D(Basis(), from).looking_at(at))
	var centre := Vector3((t.x + 1) * ts * stud, e.y, (t.y + 1) * ts * stud)
	_fly_to(centre + Vector3(0, 3, 0), Vector3(0, 0, -1))
	_streamer.settle(Vector2(centre.x, centre.z))
	await _frames(90)
	var cam0 := get_viewport().get_camera_3d()
	var shot_cam := Camera3D.new()
	add_child(shot_cam)
	shot_cam.attributes = cam0.attributes
	shot_cam.near = 0.02
	shot_cam.fov = 20.0
	shot_cam.current = true
	var count := func(tag: String) -> int:
		var total := 0
		var hit := 0
		var worst := 0
		for i in views.size():
			shot_cam.global_transform = to_global_t(views[i])
			await _frames(4)
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			var n := 0
			for y in img.get_height():
				for x in img.get_width():
					var c := img.get_pixel(x, y)
					if c.r > 0.45 and c.b > 0.45 and c.g < 0.6 * minf(c.r, c.b):
						n += 1
			total += n
			hit += 1 if n > 0 else 0
			if n > worst:
				worst = n
				img.save_png(dev + "mine_slits_%s.png" % tag)
		print("[mine-slits] %-8s magenta %d px over %d views (%d views with any, worst %d)" % [tag, total, views.size(), hit, worst])
		return total
	var on_ := _overlay_on
	if on_:
		bricks.set_enabled(false)
	await _frames(30)
	var off: int = await count.call("off")
	var recess := -1
	var whole := -1
	if on_:
		bricks.set_enabled(true)
		await _frames(30)
		whole = await count.call("whole")
		bricks._mmi.visible = false
		await _frames(10)
		recess = await count.call("recess")
		bricks._mmi.visible = true
	# The flat ground alone keeps a few 1-3 px pinholes (T-junctions, ~50 over
	# the 162 views, too small to see); the overlay must add none: whole, or
	# sunk with its bricks hidden, within a few pixels of it.
	var ok := whole <= off + 10 and recess <= off + 10
	print("[mine-slits] %s  off %d px, overlay whole %d px, recess with no bricks %d px" % [
			"PASS" if ok else "FAIL", off, whole, recess])
	get_tree().quit()


func to_global_t(t: Transform3D) -> Transform3D:
	return global_transform * t


## -- --gate=seams --deep: the same count in a hall cut deep underground,
## drawn by the DEEP sections (unchamfered, MineWorld.md 16), seen from
## across it: 13 x 41 studs inside, 6 courses tall, 60 plates under the
## lowest ground, a 1-stud shaft up to the sky from its roof's middle (a
## sealed chamber is not drawn). An unlit magenta box half a stud outside its
## shell (a black card across the shaft); 36 scoped views from each end at
## its far corners, wall feet, roof edges. The user's dashed line along a
## cave's wall foot, seen from a distance, would show here.
func _run_seams_deep() -> void:
	await _frames(10)
	var dev := UserPaths.DEV
	DirAccess.make_dir_recursive_absolute(dev)
	_time = 0.42
	set_on_foot(false)
	view.process_mode = Node.PROCESS_MODE_DISABLED
	view.rig.visible = false
	if view.arms != null:
		view.arms.visible = false
	_hud_layer.visible = false
	if kit != null:
		for layer: CanvasLayer in [kit.hud, kit._aggro_layer]:
			if layer != null:
				layer.visible = false
	collapse.process_mode = Node.PROCESS_MODE_DISABLED
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var e := _eye()
	var o := Vector2i(floori(e.x / stud) + 4, floori(e.z / stud) - 20)
	var t_min := 1 << 30
	var t_max := -(1 << 30)
	for dz in range(-2, 44):
		for dx in range(-2, 17):
			t_min = mini(t_min, BrickTerrain.surface_plate(o.x + dx, o.y + dz))
			t_max = maxi(t_max, BrickTerrain.surface_plate(o.x + dx, o.y + dz))
	var b := (floori(float(t_min - 60) / 3.0)) * 3
	# --at-top: across the plate where the surface tiles stop and the deep
	# sections start (BrickTerrain.deep_top), 9 plates up the walls.
	var tile := BrickTerrain.get_tile_studs()
	var dtop := BrickTerrain.deep_top(floori(float(o.x + 6) / tile), floori(float(o.y + 20) / tile))
	if "--at-top" in OS.get_cmdline_user_args():
		b = floori(float(dtop - 9) / 3.0) * 3
	print("[mine-seams] deep_top %d, ground %d..%d, hall floor %d" % [dtop, t_min, t_max, b])
	if "--flat" in OS.get_cmdline_user_args() and bricks != null:
		bricks.set_enabled(false)
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x - 1, b - 3, o.y - 1), Vector3i(o.x + 14, b + 20, o.y + 42), 4, true))
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x, b, o.y), Vector3i(o.x + 13, b + 17, o.y + 41), 0, false))
	terrain_edited(BrickTerrain.fill_box(Vector3i(o.x + 6, b + 18, o.y + 20), Vector3i(o.x + 6, t_max + 6, o.y + 20), 0, false))
	_flush_edits()
	var near_end := Vector3((o.x + 6.5) * stud, b * plate + 0.05, (o.y + 1.5) * stud)
	_fly_to(near_end, Vector3(0, 0, 1))
	for f in 900:
		await get_tree().process_frame
		if f > 120 and _deep.active and _deep._tasks.is_empty() and _deep._dirty.is_empty() 				and _deep._swaps.is_empty():
			break
	await _frames(30)
	var lo := Vector3((o.x - 1) * stud - stud * 0.5, (b - 3) * plate - 0.2, (o.y - 1) * stud - stud * 0.5)
	var hi := Vector3((o.x + 15) * stud + stud * 0.5, (b + 21) * plate + 0.2, (o.y + 43) * stud + stud * 0.5)
	var box := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = hi - lo
	box.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1, 0, 1)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	box.material_override = mat
	box.position = (lo + hi) * 0.5
	add_child(box)
	var card := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(stud + 0.1, 0.01, stud + 0.1)
	card.mesh = cm
	var black := StandardMaterial3D.new()
	black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	black.albedo_color = Color.BLACK
	card.material_override = black
	card.position = Vector3((o.x + 6.5) * stud, (b + 21) * plate + 0.1, (o.y + 20.5) * stud)
	add_child(card)
	var views := []
	for end in [0, 1]:
		var ez := o.y + 1.5 if end == 0 else o.y + 39.5
		var fz := o.y + 41 if end == 0 else o.y
		var from := Vector3((o.x + 6.5) * stud, (b + 9) * plate, ez * stud)
		for tx in [o.x, o.x + 14]:
			for h in [b, b + 9, b + 18]:
				views.append(Transform3D(Basis(), from).looking_at(Vector3(tx * stud, h * plate, fz * stud)))
		for tz in [0.3, 0.6]:
			var zz: float = lerpf(ez, fz, tz)
			for tx in [o.x, o.x + 14]:
				for h in [b, b + 18]:
					views.append(Transform3D(Basis(), from).looking_at(Vector3(tx * stud, h * plate, zz * stud)))
		views.append(Transform3D(Basis(), from).looking_at(Vector3((o.x + 7) * stud, b * plate, fz * stud)))
		views.append(Transform3D(Basis(), from).looking_at(Vector3((o.x + 7) * stud, (b + 18) * plate, fz * stud)))
	var cam0 := get_viewport().get_camera_3d()
	var shot_cam := Camera3D.new()
	add_child(shot_cam)
	shot_cam.attributes = cam0.attributes
	shot_cam.near = 0.02
	shot_cam.fov = 10.0
	shot_cam.current = true
	var total := 0
	var hit := 0
	var worst := 0
	for i in views.size():
		shot_cam.global_transform = views[i]
		await _frames(4)
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var n := 0
		for y in img.get_height():
			for x in img.get_width():
				var c := img.get_pixel(x, y)
				if c.r > 0.45 and c.b > 0.45 and c.g < 0.6 * minf(c.r, c.b):
					n += 1
		total += n
		hit += 1 if n > 0 else 0
		if n > 0:
			img.save_png(dev + "mine_seams_deep_hit%d.png" % i)
			print("[mine-seams] view %d: %d px, from %s to %s" % [i, n, views[i].origin, views[i].origin - views[i].basis.z])
		if n > worst:
			worst = n
			img.save_png(dev + "mine_seams_deep.png")
	print("[mine-seams] deep hall: %d sections drawn, floor plate %d (%d under the ground), overlay %s" % [_deep._secs.size(), b, t_min - b,
			bricks.readout() if _overlay_on else "off"])
	print("[mine-seams] %s  deep: magenta %d px over %d views (%d views with any, worst %d)"
			% ["PASS" if total == 0 else "FAIL", total, views.size(), hit, worst])
	get_tree().quit()


## The viewport's mean brightness over `r` (fractions of the picture).
func _mean_luma_in(r: Rect2) -> float:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.resize(64, 36)
	var s := 0.0
	var n := 0
	for y in range(int(r.position.y * 36), int(r.end.y * 36)):
		for x in range(int(r.position.x * 64), int(r.end.x * 64)):
			s += img.get_pixel(x, y).get_luminance()
			n += 1
	return s / maxf(n, 1)


## The viewport's mean brightness (0..1), for the gates' light checks.
func _mean_luma() -> float:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.resize(64, 36)
	var s := 0.0
	for y in 36:
		for x in 64:
			s += img.get_pixel(x, y).get_luminance()
	return s / (64.0 * 36.0)


## The mean colour of the 5 x 5 pixels round `at`, of the frame just drawn.
func _pixels(at: Vector2i) -> Color:
	var img := get_viewport().get_texture().get_image()
	var sum := Vector3.ZERO
	for y in range(-2, 3):
		for x in range(-2, 3):
			var c := img.get_pixel(clampi(at.x + x, 0, img.get_width() - 1), clampi(at.y + y, 0, img.get_height() - 1))
			sum += Vector3(c.r, c.g, c.b)
	return Color(sum.x / 25.0, sum.y / 25.0, sum.z / 25.0)


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("[mine-gate] shot %s" % path)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
