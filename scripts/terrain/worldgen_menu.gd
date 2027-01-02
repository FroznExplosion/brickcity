extends MenuScreen

## THE WORLD GENERATION MENU (M in the mine world, or the pause menu). Docs/MineWorld.md 6.
##
## Edits a COPY of the world's settings; nothing changes in the world until
## "Generate world". Tabs follow the zylanntest world builder: World, Shape,
## Sea & Beach, Caves, Ores, Biomes, Underground, Map. Presets come from
## worldgen_presets.gd (shipped ones and the player's own).
##
## The map is drawn by C++ (BrickTerrain.gen_preview) from these settings
## without touching the live world's, so it can be redrawn while the world
## keeps streaming. Click it to choose where you start.
##
## Sized to the screen the way the Options menu is: a MenuScreen
## (menu/core/MenuScreen.gd). The presets bar is in the header, the status,
## Close and Generate world in the footer -- both outside the scrolling body,
## so they are always on screen; each tab page scrolls on its own, and the
## map shrinks (or goes under the tabs on a narrow window) to fit.
##
## What the host gives it: `settings`, `spawn_xz`, `generate(settings)`,
## `menu_closed()`, `forget_edits()`. Call `setup(host)` BEFORE adding it to
## the tree; the host opens it on a layer of its own (MineWorld.toggle_menu),
## so it alone takes input.

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")
const Design := preload("res://scripts/terrain/world_design.gd")
const Checks := preload("res://scripts/terrain/design_checks.gd")
const View3D := preload("res://scripts/terrain/gen_view_3d.gd")
const Designer := preload("res://scripts/terrain/world_designer.gd")

const MAP_SIZE := 256

var host: Node = null
var s: Dictionary = {}

var _tabs: TabContainer
var _status: Label
var _preset_pick: OptionButton
var _presets: Array = []
var _map: TextureRect
var _map_mode := 0
var _map_step := 24
var _map_centre := Vector2i.ZERO
var _spawn_label: Label
var _materials: PackedStringArray
var _name_edit: LineEdit
var _seed_box: SpinBox
var _main: BoxContainer
var _bar: HFlowContainer
var _generate_button: Button
## Tabs not built yet: title -> its builder. A tab is built the first time it
## is shown (all eleven at once were ~4500 controls and 132 material
## dropdowns: seconds to lay out in a window, 2026-12-22).
var _pending := {}
## The map is drawn on a worker (BrickTerrain.gen_preview, ~0.2 s): the menu
## opens at once and the map follows; a change while it draws draws again.
var _map_task := -1
var _map_out: Array = []
var _map_t0 := 0
var _map_again := false
## What the map, the 3D view and the designer look at (Docs/WorldDesigner.md):
## these settings and their design, apart from the live world.
var pv := WorldPreview.new()
var _view: View3D
var _designer: Designer
var _ask: Control
var _check_task := -1
var _check_out: Array = []


func _init() -> void:
	screen_title = "World generation"
	opaque_backdrop = false
	dim_backdrop = true


func setup(p_host: Node) -> void:
	host = p_host
	s = (host.settings as Dictionary).duplicate(true)
	s["design"] = Design.complete(s.get("design", {}))
	pv.set_world(int(s.seed), s.gen, s.design)
	s.design.erase("tiles")   # the preview's, until the world is made (_whole)
	_materials = BrickTerrain.material_names()
	var stud := BrickWorld.get_stud_metres()
	_map_centre = Vector2i(int(host.spawn_xz.x / stud), int(host.spawn_xz.y / stud))


func _build_content() -> void:
	_build()
	_refresh_map()


## The Generate world button (the menu gate checks it is on screen).
func generate_button() -> Button:
	return _generate_button


func _build() -> void:
	# --- presets bar, in the header beside the title (never scrolls away)
	_bar = HFlowContainer.new()
	_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bar.add_theme_constant_override("separation", 6)
	header.add_child(_bar)
	_bar.add_child(_label("Preset"))
	_preset_pick = OptionButton.new()
	_preset_pick.fit_to_longest_item = false
	_preset_pick.custom_minimum_size = Vector2(160, 0)
	_bar.add_child(_preset_pick)
	_button(_bar, "Load", _on_load)
	_button(_bar, "Save", _on_save)
	_button(_bar, "Duplicate", _on_duplicate)
	_button(_bar, "Delete", _on_delete)
	_button(_bar, "Reset", _on_reset)
	_fill_presets()

	# --- tabs and map, in the scrolling body
	_main = BoxContainer.new()
	_main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_main.add_theme_constant_override("separation", 12)
	content.add_child(_main)

	_tabs = TabContainer.new()
	_tabs.clip_tabs = true
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_main.add_child(_tabs)
	_tabs.tab_changed.connect(_on_tab_changed)
	_pending = {}
	_build_world_tab()
	for e in [["Continents", _build_shape_tab], ["Landforms", _build_landforms_tab],
			["Sea & Water", _build_sea_tab], ["Rivers", _build_rivers_tab],
			["Caves", _build_caves_tab], ["Ores", _build_ores_tab],
			["Biomes", _build_biomes_tab], ["Floating Islands", _build_sky_tab],
			["Underground", _build_underground_tab],
			["Underground Biomes", _build_cave_biomes_tab], ["Bricks", _build_bricks_tab]]:
		_scroll(str(e[0]))
		_pending[str(e[0])] = e[1]

	# --- the map, beside the tabs (under them on a narrow window)
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", 6)
	_main.add_child(side)
	side.add_child(_label("Map (click to choose the spawn)"))
	_map = TextureRect.new()
	_map.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map.custom_minimum_size = Vector2(MAP_SIZE * 1.5, MAP_SIZE * 1.5)
	_map.stretch_mode = TextureRect.STRETCH_SCALE
	_map.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_map.mouse_filter = Control.MOUSE_FILTER_STOP
	_map.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_map.gui_input.connect(_on_map_input)
	side.add_child(_map)
	_view = View3D.new()
	_view.pv = pv
	_view.visible = false
	_view.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_view.picked.connect(func(at: Vector2i, y_m: float, kind: int) -> void:
		var c := pv.column(at.x, at.y)
		var what: String = BrickTerrain.biome_names()[int(c.biome)] if kind < 16 else (
				"plain cave" if kind == 16 else String(BrickTerrain.cave_biome_names()[kind - 17]))
		_set_status("%s, %.0f m under the ground" % [what, maxf(0.0, float(c.height_m) + float(s.gen.sea_m) - y_m)]))
	_view.drawn.connect(func(ms: float) -> void: _set_status("3D: %d m across, sampled in %.0f ms" % [roundi(128 * _view.step * 0.35), ms]))
	side.add_child(_view)
	var mrow := HFlowContainer.new()
	side.add_child(mrow)
	var mode := OptionButton.new()
	mode.add_item("Ground", 0)
	mode.add_item("Biomes", 1)
	mode.add_item("3D underground", 2)
	mode.add_item("3D caves only", 3)
	mode.select(_map_mode)
	mode.item_selected.connect(func(i: int) -> void:
		_map_mode = i
		_refresh_map())
	mrow.add_child(mode)
	_button(mrow, "Zoom in", func() -> void:
		_map_step = maxi(4, int(_map_step / 2.0))
		_view.step = maxi(2, int(_view.step / 2.0))
		_refresh_map())
	_button(mrow, "Zoom out", func() -> void:
		_map_step = mini(256, _map_step * 2)
		_view.step = mini(32, _view.step * 2)
		_refresh_map())
	_button(mrow, "Redraw", _refresh_map)
	_spawn_label = MenuFit.fit_label(_label(""), true)
	side.add_child(_spawn_label)
	_button(side, "Design this world...", func() -> void: open_designer())
	_button(side, "Random spawn", func() -> void:
		s["spawn"] = null
		_update_spawn_label())
	_update_spawn_label()

	# --- footer: status, Close, Generate world (outside the scroll: always seen)
	_status = MenuFit.fit_label(_label(""), false)
	_status.custom_minimum_size = Vector2(120, 0)
	footer.add_child(_status)
	_button(footer, "Close", _close)
	_button(footer, "Apply to this world", apply).tooltip_text = "This world, changed: what you dug, built and own stays with it."
	_generate_button = _button(footer, "Generate world", _on_generate)


## The map and the tab rows follow the window: beside the tabs when there is
## room, under them on a narrow window; never taller than the body can show.
func _on_relayout(vp_size: Vector2) -> void:
	if _main == null:
		return
	var narrow := MenuFit.is_narrow(vp_size)
	_main.vertical = narrow
	var avail_w := available_width(vp_size)
	# Header, separator, footer and padding take about this much of the height.
	var chrome := 190.0 if MenuFit.is_short(vp_size) else 230.0
	var room_h := vp_size.y - float(MenuFit.page_padding(vp_size)) * 2.0 - chrome
	var side_px := minf(MAP_SIZE * 1.5, avail_w * (0.9 if narrow else 0.34))
	if not narrow:
		side_px = minf(side_px, room_h - 110.0)
	side_px = maxf(side_px, 128.0)
	_map.custom_minimum_size = Vector2(side_px, side_px)
	_view.custom_minimum_size = Vector2(side_px, side_px)
	# Under the map the tabs need a height of their own (their pages scroll).
	_tabs.custom_minimum_size = Vector2(0, maxf(room_h, 200.0) if narrow else 0.0)
	var label_w := clampf(avail_w * (0.3 if narrow else 0.18), 110.0, 300.0)
	for l in _tabs.find_children("*", "Label", true, false):
		if (l as Label).has_meta(&"row_label"):
			(l as Label).custom_minimum_size.x = label_w


func _on_back() -> bool:
	_close()
	return true


# ---------------------------------------------------------------------------
# Tabs

## A tab's scroll, empty until the tab is built.
func _scroll(title: String) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tabs.add_child(scroll)
	return scroll


func _on_tab_changed(i: int) -> void:
	var c := _tabs.get_tab_control(i)
	if c != null:
		_build_tab(str(c.name))


func _build_tab(title: String) -> void:
	if not _pending.has(title):
		return
	var f: Callable = _pending[title]
	_pending.erase(title)
	f.call()
	_relayout()


## Every tab built now (the gates read the whole menu).
func build_all_tabs() -> void:
	for title in _pending.keys():
		_build_tab(str(title))


func _page(title: String) -> VBoxContainer:
	var scroll: ScrollContainer = null
	for c in _tabs.get_children():
		if str(c.name) == title:
			scroll = c
	if scroll == null:
		scroll = _scroll(title)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 4)
	scroll.add_child(box)
	return box


func _build_world_tab() -> void:
	var p := _page("World")
	var r := _row(p, "Name")
	_name_edit = LineEdit.new()
	_name_edit.text = str(s.name)
	_name_edit.custom_minimum_size = Vector2(120, 0)
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.text_changed.connect(func(t: String) -> void: s["name"] = t)
	r.add_child(_name_edit)
	r = _row(p, "Seed")
	_seed_box = SpinBox.new()
	_seed_box.min_value = -2147483647
	_seed_box.max_value = 2147483647
	_seed_box.step = 1
	_seed_box.value = int(s.seed)
	_seed_box.custom_minimum_size = Vector2(120, 0)
	_seed_box.value_changed.connect(func(v: float) -> void:
		s["seed"] = int(v)
		_refresh_map())
	r.add_child(_seed_box)
	_button(r, "Random", func() -> void:
		_seed_box.value = randi() % 2000000000)
	# How the world is DRAWN (detail, cave and far distances, real brick
	# edges, cave darkness) is the World view menu's, applied in play
	# (Docs/MineWorld.md 22); everything here takes effect on Generate world.
	var vr := _row(p, "")
	_button(vr, "World view (distances, brick edges, caves)...", func() -> void:
		host.open_view_menu(get_parent() as CanvasLayer))
	p.add_child(_note("View settings apply at once, in this world, with their own Apply. Everything on these tabs is the world itself: it takes effect when you press Generate world."))
	# Towns: city towers stamped into the ground (Docs/TerrainBuildings.md 8).
	_check(p, "Towns (city buildings)", s, "towns")
	# Temples: a shrine and puzzle halls under it (Docs/MinePuzzles.md 21.11).
	_check(p, "Temples (puzzle halls under a shrine)", s, "temples")
	# Dungeons: trap rooms and a vault under the ground (Docs/MineWiring.md 46.10).
	_check(p, "Dungeons (trap rooms and a vault underground)", s, "dungeons")
	_float_slider(p, "World height scale", s.gen, "height_scale", 0.2, 3.0, 0.05)
	# The worlds with a design or changed settings of their own.
	var mine: Array = host.designed_worlds()
	if not mine.is_empty():
		_section(p, "My worlds")
		var wr := _row(p, "World")
		var pick := OptionButton.new()
		pick.fit_to_longest_item = false
		pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for w: Dictionary in mine:
			pick.add_item("%s (seed %d)%s" % [w.name, w.seed, "  - this one" if str(w.id) == host.world_id() else ""])
		wr.add_child(pick)
		_button(wr, "Open", func() -> void:
			var w: Dictionary = mine[pick.selected]
			var full := Presets.complete(Design.load_world(w.path))
			full["design"] = Design.load_world(w.path).get("design", {})
			full["world_id"] = w.id
			_make(full))
	_section(p, "Game mode")
	# Not part of the settings being edited: it changes THIS world at once,
	# no Generate (Docs/Inventory.md 7), and is saved with the world's changes.
	var mode := CheckBox.new()
	mode.name = "Survival"
	mode.text = "Survival"
	mode.button_pressed = bool(host.get("survival"))
	mode.toggled.connect(func(on: bool) -> void: host.set_survival(on))
	p.add_child(mode)
	p.add_child(_note("Survival: placing uses up what you hold and breaking gives you the bricks; no Creative tab. Creative: nothing runs out. For this world only, at once. Your inventory is your character's and comes with you from world to world."))
	# Farm trouble (Docs/MineFarming.md 18): also this world's, at once.
	var trouble := CheckBox.new()
	trouble.name = "FarmTrouble"
	trouble.text = "Farm trouble"
	trouble.button_pressed = FarmPlant.trouble
	trouble.toggled.connect(func(on: bool) -> void: host.set_farm_trouble(on))
	p.add_child(trouble)
	p.add_child(_note("Farm trouble: animals get into fields that are not closed in, birds peck ripe grain and beans, weeds come up, and one-crop fields can get blight. Off: crops only grow. For this world only, at once."))
	_section(p, "Your changes")
	p.add_child(_note("Blocks you break and place are saved every 30 s and when you leave or generate. \"Generate world\" with other settings makes a different world with its own changes; \"Apply to this world\" changes this one and keeps yours."))
	_button(p, "Forget changes to this world", func() -> void:
		_close()
		host.forget_edits())
	p.add_child(_note("The world has no edge: the far rings move with you, and the world is moved back under you every 4 km so positions stay precise."))


## Continents and landforms (Docs/TerrainGen2.md 1, after ReTerraForged).
func _build_shape_tab() -> void:
	var p := _page("Continents")
	var g: Dictionary = s.gen
	p.add_child(_note("Each continent is one cell of a jittered grid; the coast is where its border is near. Skipped cells are open ocean."))
	_section(p, "Continents")
	_float_slider(p, "Continent cell size (m)", g, "continent_size_m", 1000, 40000, 250)
	_float_slider(p, "Jitter (0 a square grid)", g, "continent_jitter", 0, 1, 0.01)
	_float_slider(p, "Skipped (share left as ocean)", g, "continent_skip", 0, 0.95, 0.01)
	_float_slider(p, "Size variance", g, "continent_variance", 0, 1, 0.01)
	_float_slider(p, "Warp (bent shapes)", g, "continent_warp", 0, 1, 0.01)
	_float_slider(p, "Coast roughness (bays, capes)", g, "coast_roughness", 0, 1.5, 0.01)
	_float_slider(p, "Coast detail size (m)", g, "coast_detail_m", 100, 5000, 50)
	_section(p, "From the sea floor to inland")
	p.add_child(_note("Points on the way from a continent's border (0) to its middle (1), in order. Their gaps are the ocean slope, the shelf, the beach and the coast."))
	_float_slider(p, "Deep ocean ends", g, "deep_ocean_pt", 0, 0.9, 0.005)
	_float_slider(p, "Shelf starts", g, "shelf_pt", 0, 0.9, 0.005)
	_float_slider(p, "Shore", g, "shore_pt", 0, 0.95, 0.005)
	_float_slider(p, "Coast ends", g, "coast_pt", 0, 0.95, 0.005)
	_float_slider(p, "Inland", g, "inland_pt", 0, 0.99, 0.005)
	_float_slider(p, "Land height inland (m)", g, "land_height_m", -5, 40, 0.5)
	_float_slider(p, "Uplift toward the middle (m)", g, "uplift_m", 0, 120, 1)
	_float_slider(p, "Shelf depth (m)", g, "ocean_depth_m", 1, 60, 0.5)
	_float_slider(p, "Deep ocean depth (m)", g, "deep_ocean_m", 0, 110, 1)
	_float_slider(p, "Trench depth (m)", g, "trench_m", 0, 60, 1)
	_section(p, "Islands")
	_float_slider(p, "Islands in the ocean", g, "island_amount", 0, 1, 0.01)
	_float_slider(p, "Island cell size (m)", g, "island_size_m", 100, 5000, 50)
	_section(p, "Smooth land")
	_float_slider(p, "Smooth land (0: off)", g, "smooth_ground", 0, 4, 1)
	_check(p, "Slopes on steps and in caves", s, "slopes")
	p.add_child(_note("Smooth land: the hills without their small bumps, and overhangs at cliffs only."))
	_float_slider(p, "Shelves on hillsides (0: off)", g, "shelves", 0, 1, 0.05)
	_float_slider(p, "Shelf height (m)", g, "shelf_m", 0.84, 6.72, 0.42, 1.68)
	p.add_child(_note("Shelves: level ground with short banks between, on smooth land. The steepest hillsides keep their even steps."))
	_check(p, "Rock where hills are steep", g, "steep_rock")
	_float_slider(p, "Patches of other greens in the grass", s, "patches", 0, 1, 0.05)
	_section(p, "Cliffs and overhangs")
	_float_slider(p, "Cliff amount", g, "cliff_amount", 0, 1, 0.01)
	_float_slider(p, "Cliff step (m)", g, "cliff_step_m", 1, 20, 0.5)
	_float_slider(p, "Cliffs start (m over the sea)", g, "cliff_floor_m", 0, 30, 0.5)
	p.add_child(_note("Cliff amount: how much of the ground the cliff pattern reaches (1: all of it). How steep each biome's are: its Cliffs on the Biomes tab."))
	_float_slider(p, "Overhang amount", g, "overhang_amount", 0, 1, 0.01)
	_float_slider(p, "Overhang size (m)", g, "overhang_size_m", 0, 20, 0.5)
	_section(p, "Far Lands (alien distortion)")
	_check(p, "Far lands", g, "far_lands")
	_float_slider(p, "Far lands intensity", g, "far_lands_intensity", 0, 1, 0.01)


func _build_landforms_tab() -> void:
	var p := _page("Landforms")
	var g: Dictionary = s.gen
	p.add_child(_note("The land is split into regions; each takes one landform, picked by weight (0: never). Borders blend."))
	_float_slider(p, "Region size (m)", g, "landform_region_m", 100, 5000, 50)
	_float_slider(p, "Border blend", g, "landform_blend", 0.01, 1, 0.01)
	_float_slider(p, "Horizontal scale (x)", g, "landform_scale", 0.2, 4, 0.05)
	_float_slider(p, "Mountain variety", g, "mountain_variety", 0, 1, 0.01)
	_float_slider(p, "Small bumps (m, x a biome's hilliness)", g, "detail_height_m", 0, 15, 0.1)
	for lf in g.get("landforms", []):
		_section(p, str(lf.name))
		_float_slider(p, "Weight", lf, "weight", 0, 5, 0.05)
		_float_slider(p, "Raised (m)", lf, "base_m", -10, 60, 0.5)
		_float_slider(p, "Height (m)", lf, "height_m", 0, 250, 1)
		_float_slider(p, "Size (m)", lf, "size_m", 50, 3000, 10)
		_float_slider(p, "Cliffs (x)", lf, "cliffs", 0, 2, 0.05)


func _build_sea_tab() -> void:
	var p := _page("Sea & Water")
	var g: Dictionary = s.gen
	p.add_child(_note("With water on, the basins and river valleys under the sea line are sea "
			+ "(Docs/MineWater.md); caves under it are sealed. Off: dry, sand-floored basins."))
	_check(p, "Water", g, "water")
	_float_slider(p, "Wave height (x)", g, "wave_scale", 0, 3, 0.05)
	_check(p, "Lava pools in deep caves", g, "lava_pools")
	_float_slider(p, "Lava line, from the sea line (m)", g, "lava_m", -126, 20, 0.5)
	_check(p, "Springs out of cliff faces", g, "springs")
	_float_slider(p, "Spring chance a cliff column", g, "spring_chance", 0, 0.05, 0.001)
	_check(p, "Lakes over the sea", g, "lakes")
	_float_slider(p, "Lake chance a region", g, "lake_chance", 0, 1, 0.05)
	_check(p, "Pools in caves", g, "cave_pools")
	_float_slider(p, "Cave pool chance a region", g, "cave_pool_chance", 0, 1, 0.05)
	_float_slider(p, "Sea line height (m)", g, "sea_m", -50, 100, 0.5)
	_float_slider(p, "Beach width above the sea line (m)", g, "beach_width_m", 0, 8, 0.1)
	_int_slider(p, "Basin sand depth (bricks)", g, "basin_sand_depth", 1, 16)


## Rivers (Docs/TerrainGen2.md 5): each continent's drainage, run downhill
## to the sea; the water steps up from the mouth, with falls where the
## ground climbs faster than the river may.
func _build_rivers_tab() -> void:
	var p := _page("Rivers")
	var g: Dictionary = s.gen
	p.add_child(_note("Rivers start where enough land drains to one spot and run downhill to the sea. Their water rises gently upstream; where the ground climbs faster, a waterfall. Needs water and lakes on."))
	_check(p, "Rivers", g, "rivers")
	_float_slider(p, "Drainage a river starts at (km²)", g, "river_area_km2", 0.2, 30, 0.1)
	# (TerrainGen2.md 19) Flat land drains one way over kilometres: longer rivers.
	_check(p, "Flats drain by the land's own lie", g, "river_tie")
	_float_slider(p, "Land's tilt over kilometres (m)", g, "river_tilt_m", 0, 10, 0.5)
	_float_slider(p, "Width at the source (m)", g, "river_width_m", 0.5, 20, 0.5)
	_float_slider(p, "Widest (m)", g, "river_width_max_m", 1, 60, 0.5)
	_float_slider(p, "Depth at the widest (m)", g, "river_depth_m", 0.4, 6, 0.1)
	_float_slider(p, "Banks (m)", g, "river_bank_m", 0, 20, 0.5)
	_float_slider(p, "Valley width (m)", g, "river_valley_m", 0, 120, 1)
	_float_slider(p, "Steepest water (rise a metre)", g, "river_gradient", 0, 0.2, 0.005)
	_float_slider(p, "Waterfall height at least (m)", g, "river_fall_m", 0.5, 20, 0.5)
	_float_slider(p, "Meanders", g, "river_meander", 0, 1.5, 0.05)
	_section(p, "Streams")
	p.add_child(_note("Smaller drainage than a river's: brooks down the hillsides, their water following the ground (cascades), each in the gully it has cut. Made with the world, there when the ground loads."))
	_check(p, "Streams", g, "streams")
	_float_slider(p, "Drainage a stream starts at (km²)", g, "stream_area_km2", 0.02, 1, 0.01)
	_float_slider(p, "Width at the source (m)", g, "stream_width_m", 0.35, 5, 0.05)
	_float_slider(p, "Gully width (m)", g, "stream_valley_m", 0, 60, 1)
	_section(p, "Rills")
	p.add_child(_note("Where water would run down a slope: cut a brick or two deep and wide, with the water in them. Made with the world, there when the ground loads; too small to see from far."))
	_check(p, "Rills", g, "rills")
	_int_slider(p, "Drainage a rill starts at (cells of 4x4 studs)", g, "rill_cells", 2, 400)


func _build_caves_tab() -> void:
	var p := _page("Caves")
	var g: Dictionary = s.gen
	_check(p, "Caves", g, "caves")
	_float_slider(p, "Shallowest cave (m under the surface)", g, "cave_min_depth_m", 0.5, 20, 0.1)
	_float_slider(p, "Deepest cave (m under the surface)", g, "cave_max_depth_m", 2, 60, 0.5)
	_check(p, "Deep caves (on below that, down to the bedrock)", g, "deep_caves")
	_float_slider(p, "Entrances (tunnels out to the surface)", g, "cave_entrances", 0, 1, 0.01)
	_float_slider(p, "Wander (m)", g, "cave_warp_m", 0, 20, 0.5)
	_check(p, "No one-brick-tall slivers of air", g, "cave_slivers")
	_section(p, "Tunnels")
	p.add_child(_note("Winding tunnels; each one swells and pinches along its length."))
	_float_slider(p, "Amount", g, "spaghetti", 0, 1, 0.01)
	_float_slider(p, "Bend size (m)", g, "spaghetti_size_m", 4, 60, 0.5)
	_float_slider(p, "Width", g, "spaghetti_width", 0, 1, 0.01)
	_section(p, "Narrow passages")
	_float_slider(p, "Amount", g, "noodles", 0, 1, 0.01)
	_float_slider(p, "Bend size (m)", g, "noodle_size_m", 2, 30, 0.5)
	_section(p, "Caverns")
	_float_slider(p, "Amount", g, "cheese", 0, 1, 0.01)
	_float_slider(p, "Size (m)", g, "cheese_size_m", 8, 100, 1)
	_float_slider(p, "None nearer the surface than (m)", g, "cheese_from_m", 0, 60, 0.5)
	_float_slider(p, "Rock pillars", g, "pillars", 0, 1, 0.01)
	_section(p, "Ravines")
	_check(p, "Ravines", g, "ravines")
	_float_slider(p, "Ravine width", g, "ravine_width", 0, 1, 0.01)
	_float_slider(p, "Ravine depth (m)", g, "ravine_depth_m", 2, 60, 0.5)


func _build_ores_tab() -> void:
	var p := _page("Ores")
	p.add_child(_note("Heights are metres relative to the sea line. Chance is veins per 8-brick cell."))
	for ore in s.gen.ores:
		_section(p, str(ore.name))
		_float_slider(p, "Chance", ore, "chance", 0, 1, 0.01)
		_float_slider(p, "Vein radius (studs)", ore, "size", 0.5, 3, 0.1)
		_float_slider(p, "From (m)", ore, "min_m", -200, 150, 1)
		_float_slider(p, "To (m)", ore, "max_m", -200, 150, 1)


## Biome kinds whose Cliffs slider does something: land, peaks, snowy peaks
## (terrain_biomes.h BiomeKind). Hills and water's edges are picked by the
## ground the cliffs already made: the land blend's cliffs are theirs.
const CLIFF_KINDS := [0, 6, 7]


func _build_biomes_tab() -> void:
	var p := _page("Biomes")
	var g: Dictionary = s.gen
	_section(p, "Climate")
	_float_slider(p, "Biome size (m)", g, "biome_scale_m", 100, 5000, 50)
	_float_slider(p, "Warmer / colder", g, "temp_offset", -1.5, 1.5, 0.05)
	_float_slider(p, "Wetter / drier", g, "humid_offset", -1.5, 1.5, 0.05)
	_float_slider(p, "Temperature contrast (more: more extremes)", g, "temp_contrast", 0.2, 3, 0.05)
	_float_slider(p, "Humidity contrast", g, "humid_contrast", 0.2, 3, 0.05)
	_float_slider(p, "Coldest", g, "temp_min", -1, 1, 0.05)
	_float_slider(p, "Hottest", g, "temp_max", -1, 1, 0.05)
	_float_slider(p, "Driest", g, "humid_min", -1, 1, 0.05)
	_float_slider(p, "Wettest", g, "humid_max", -1, 1, 0.05)
	_float_slider(p, "Wetter near the sea", g, "coast_humidity", 0, 1, 0.01)
	_float_slider(p, "Border bends (m)", g, "climate_warp_m", 0, 1000, 5)
	_float_slider(p, "Border raggedness (m)", g, "climate_edge_m", 0, 100, 1)
	_float_slider(p, "Snow line (m above the sea line)", g, "snow_line_m", 0, 200, 1)
	p.add_child(_note("Land biomes are picked by the nearest temperature/humidity/weirdness. Basins, beaches, shores, rivers, hills and peaks are picked by the ground."))
	var trees: Dictionary = s.trees
	for b in g.biomes:
		_section(p, str(b.name))
		var r := _row(p, "")
		var on := CheckBox.new()
		on.text = "Enabled"
		on.button_pressed = bool(b.enabled)
		on.toggled.connect(func(v: bool) -> void: b["enabled"] = v)
		r.add_child(on)
		if int(b.kind) == 0:
			_float_slider(p, "Temperature", b, "temp", -1, 1, 0.05)
			_float_slider(p, "Humidity", b, "humid", -1, 1, 0.05)
			_float_slider(p, "Weirdness", b, "weird", -1, 1, 0.05)
		_material_row(p, "Top block", b, "top")
		_material_row(p, "Under block", b, "under")
		_int_slider(p, "Under depth (bricks)", b, "under_depth", 0, 12)
		_material_row(p, "Second under block", b, "under2")
		_int_slider(p, "Second under depth (bricks)", b, "under2_depth", 0, 12)
		_material_row(p, "Stone", b, "stone")
		_float_slider(p, "Hilliness", b, "hilliness", 0, 3, 0.05)
		# Cliffs (Docs/TerrainRegions.md 15.11): land biomes blend theirs by
		# climate, the peaks' count on mountain ground.
		if int(b.kind) in CLIFF_KINDS:
			if not b.has("cliffs"):
				b["cliffs"] = 0.8
			_float_slider(p, "Cliffs", b, "cliffs", 0, 1, 0.01)
		var name_key := str(b.name)
		if not trees.has(name_key):
			trees[name_key] = 0.0
		_float_slider(p, "Trees", trees, name_key, 0, 1, 0.01)


## Floating islands (Docs/TerrainGen2.md 4): a setting of every biome. An
## island takes the biome under its middle: its amount, size, height and
## top blocks.
const SKY_UNDERSIDES := ["Flat", "Tapered", "Spiky", "Terraced"]


func _build_sky_tab() -> void:
	var p := _page("Floating Islands")
	var g: Dictionary = s.gen
	p.add_child(_note("Islands float over any biome that has some. Each island takes the biome under its middle: how often, how big and how high, and its top blocks."))
	_check(p, "Floating islands", g, "sky_islands")
	_float_slider(p, "Amount (every biome's, x)", g, "sky_amount", 0, 5, 0.05)
	_float_slider(p, "Density (island spots a km²)", g, "sky_density", 1, 100, 0.5)
	_float_slider(p, "Height variation", g, "sky_height_var", 0, 1, 0.01)
	_float_slider(p, "Underside depth (x)", g, "sky_thickness", 0.1, 3, 0.05)
	var ur := _row(p, "Underside")
	var uo := OptionButton.new()
	for i in SKY_UNDERSIDES.size():
		uo.add_item(SKY_UNDERSIDES[i], i)
	uo.select(clampi(int(g.get("sky_underside", 3)), 0, SKY_UNDERSIDES.size() - 1))
	uo.item_selected.connect(func(idx: int) -> void: g["sky_underside"] = idx)
	ur.add_child(uo)
	_int_slider(p, "Layers (islands over islands)", g, "sky_layers", 1, 3)
	_float_slider(p, "Layer gap (m)", g, "sky_layer_gap_m", 4, 100, 1)
	_float_slider(p, "Ragged rims", g, "sky_erosion", 0, 1, 0.01)
	_float_slider(p, "Waterfalls off rims (with springs on)", g, "sky_falls", 0, 1, 0.01)
	for b in g.biomes:
		_section(p, str(b.name))
		_float_slider(p, "Amount (share of spots with an island)", b, "sky", 0, 1, 0.01)
		_float_slider(p, "Size (m, radius)", b, "sky_size_m", 4, 200, 1)
		_float_slider(p, "Size variation", b, "sky_size_var", 0, 1, 0.01)
		_float_slider(p, "Height over the ground (m)", b, "sky_height_m", 6, 200, 1)


func _build_underground_tab() -> void:
	var p := _page("Underground")
	var g: Dictionary = s.gen
	_float_slider(p, "Bedrock floor (m relative to the sea line)", g, "bedrock_m", -200, 0, 1)
	_float_slider(p, "Granite, diorite and gravel patches", g, "stone_patches", 0, 1, 0.01)
	_section(p, "Deep layers (replace the stone below their top)")
	var list := VBoxContainer.new()
	p.add_child(list)
	_fill_bands(list)
	_button(p, "+ Add layer", func() -> void:
		(g.bands as Array).append({"top_m": -30.0, "material": _materials.find("dark stone"), "enabled": true})
		_fill_bands(list))


## Underground biomes (Docs/TerrainGen2.md 3): the underground's own climate
## and the cave biomes picked from it, each within its depth range.
const CAVE_FLUIDS := ["As the world (cave pools)", "Dry", "More pools", "Flooded", "Lava pools"]


func _build_cave_biomes_tab() -> void:
	var p := _page("Underground Biomes")
	var g: Dictionary = s.gen
	p.add_child(_note("The underground has its own climate; each spot takes the nearest cave biome whose depth range holds it. Near the surface the surface's climate reaches down (gone by 80 m)."))
	_check(p, "Underground biomes", g, "underground_biomes")
	_float_slider(p, "Coverage (the rest is plain rock)", g, "cave_biome_coverage", 0, 1, 0.01)
	_float_slider(p, "Horizontal size (m)", g, "cave_biome_size_m", 20, 1000, 5)
	_float_slider(p, "Vertical size (m)", g, "cave_biome_height_m", 5, 200, 1)
	_float_slider(p, "Surface climate influence", g, "cave_climate_influence", 0, 1, 0.01)
	_float_slider(p, "Banding (warmer with depth)", g, "cave_banding", -1, 1, 0.01)
	for b in g.get("cave_biomes", []):
		_section(p, str(b.name))
		var r := _row(p, "")
		var on := CheckBox.new()
		on.text = "Enabled"
		on.button_pressed = bool(b.get("enabled", true))
		on.toggled.connect(func(v: bool) -> void: b["enabled"] = v)
		r.add_child(on)
		_float_slider(p, "Temperature", b, "temp", -1, 1, 0.05)
		_float_slider(p, "Humidity", b, "humid", -1, 1, 0.05)
		_float_slider(p, "Weirdness", b, "weird", -1, 1, 0.05)
		_float_slider(p, "From (m under the surface)", b, "min_depth_m", 0, 400, 1)
		_float_slider(p, "To (m under the surface)", b, "max_depth_m", 0, 400, 1)
		_material_or_none(p, "Rock", b, "stone", "the world's")
		_material_or_none(p, "Deep rock", b, "deep", "the world's")
		_material_or_none(p, "Floor cover", b, "floor", "none")
		_material_or_none(p, "Ceiling cover", b, "ceiling", "none")
		_float_slider(p, "Covered share", b, "cover", 0, 1, 0.01)
		_material_or_none(p, "Spikes", b, "spike", "none")
		_float_slider(p, "Spike share", b, "spikes", 0, 1, 0.01)
		_int_slider(p, "Longest spike (bricks)", b, "spike_len", 1, 12)
		_float_slider(p, "Caverns (x)", b, "cheese", 0, 3, 0.05)
		_float_slider(p, "Tunnels (x)", b, "spaghetti", 0, 3, 0.05)
		_float_slider(p, "Narrow passages (x)", b, "noodles", 0, 3, 0.05)
		_float_slider(p, "Rock pillars (x)", b, "pillars", 0, 3, 0.05)
		var fr := _row(p, "Water / lava")
		var fo := OptionButton.new()
		for i in CAVE_FLUIDS.size():
			fo.add_item(CAVE_FLUIDS[i], i)
		fo.select(clampi(int(b.get("fluid", 0)), 0, CAVE_FLUIDS.size() - 1))
		fo.item_selected.connect(func(idx: int) -> void: b["fluid"] = idx)
		fr.add_child(fo)
		_float_slider(p, "Ores (x)", b, "ores", 0, 4, 0.05)


## A material pick whose first entry is 0: "none" or "the world's".
func _material_or_none(p: Control, t: String, d: Dictionary, key: String, zero: String) -> void:
	var ob := OptionButton.new()
	ob.add_item("(%s)" % zero, 0)
	for i in range(1, _materials.size()):
		ob.add_item(_materials[i], i)
	var at := ob.get_item_index(int(d.get(key, 0)))
	ob.select(at if at >= 0 else 0)
	ob.item_selected.connect(func(idx: int) -> void: d[key] = ob.get_item_id(idx))
	_row(p, t).add_child(ob)


func _fill_bands(list: VBoxContainer) -> void:
	for c in list.get_children():
		c.queue_free()
	var bands: Array = s.gen.bands
	for band in bands:
		var r := HBoxContainer.new()
		list.add_child(r)
		var on := CheckBox.new()
		on.button_pressed = bool(band.get("enabled", true))
		on.toggled.connect(func(v: bool) -> void: band["enabled"] = v)
		r.add_child(on)
		r.add_child(_label("below"))
		var top := SpinBox.new()
		top.min_value = -300
		top.max_value = 200
		top.step = 1
		top.suffix = "m"
		top.value = float(band.top_m)
		top.value_changed.connect(func(v: float) -> void: band["top_m"] = v)
		r.add_child(top)
		r.add_child(_material_pick(band, "material"))
		_button(r, "Remove", func() -> void:
			bands.erase(band)
			_fill_bands(list))


# ---------------------------------------------------------------------------
# Rows

## The ground's brick fill (Docs/TerrainRegions.md 11). Shares by count;
## the fill lands within about 5 points of them (the ground's gaps go to
## 1x2 and 1x1). Not drawn yet: the bricks switch over in stage B.
func _build_bricks_tab() -> void:
	var p := _page("Bricks")
	if not s.has("bricks"):
		s["bricks"] = Presets.complete_bricks({})
	var b: Dictionary = s.bricks
	_note_line(p, "Sand, red sand and gravel are always 1x1. A brick may hold several materials (stone with coal) and takes the main one's strength.")
	_section(p, "Sizes (share of bricks, 0-1)")
	var shapes: Dictionary = b.shapes
	for k in ["1x1", "1x2", "1x3", "1x4", "1x5", "1x6", "2x2", "2x3", "2x4", "2x5", "2x6", "3x3", "3x4", "3x5", "3x6"]:
		if not shapes.has(k):
			shapes[k] = 0.0
		_float_slider(p, k, shapes, k, 0, 0.6, 0.01)
	_float_slider(p, "Aim higher on 2- and 3-wide (x)", b, "aim", 0, 1, 0.05)
	_section(p, "Tall bricks (share)")
	_float_slider(p, "Two courses tall", b, "tall2", 0, 0.3, 0.01)
	_float_slider(p, "Three courses tall", b, "tall3", 0, 0.3, 0.01)
	_section(p, "Strength")
	_float_slider(p, "Stagger (0 strongest)", b, "stagger", 0, 1, 0.05)
	_float_slider(p, "Stagger near cave air (more = weaker caves)", b, "cave_stagger", 0, 1, 0.05)
	_float_slider(p, "Bricks across chunk edges (chance)", b, "cross", 0, 1, 0.05)
	_check(p, "Bricks may hold several materials", b, "mixed")
	_check(p, "Use these bricks in the game", b, "fitted")
	_float_slider(p, "Groups this big float (cells, 0 never)", b, "float_cells", 0, 5000, 50)
	var bands: Array = b.get("bands", [])
	if not bands.is_empty():
		_section(p, "Deep caves (own sizes from the preset)")
		var d: Dictionary = bands[0]
		_float_slider(p, "From (m under the surface)", d, "below_m", 1, 60, 0.5)
		_float_slider(p, "Two courses tall", d, "tall2", 0, 0.4, 0.01)
		_float_slider(p, "Three courses tall", d, "tall3", 0, 0.4, 0.01)


func _note_line(p: Control, t: String) -> void:
	var l := _note(t)
	p.add_child(l)


func _label(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _note(t: String) -> Label:
	var l := MenuFit.fit_label(_label(t), true)
	l.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	l.add_theme_font_size_override("font_size", 12)
	return l


func _section(p: Control, t: String) -> void:
	var l := _label(t)
	l.add_theme_color_override("font_color", Color(0.95, 0.82, 0.45))
	p.add_child(l)


func _row(p: Control, t: String) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 8)
	p.add_child(r)
	if t != "":
		# Wraps rather than widening the page; _on_relayout sizes it to the window.
		var l := MenuFit.fit_label(_label(t), true)
		l.size_flags_horizontal = Control.SIZE_FILL
		l.custom_minimum_size = Vector2(300, 0)
		l.set_meta(&"row_label", true)
		r.add_child(l)
	return r


func _button(p: Control, t: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.pressed.connect(f)
	p.add_child(b)
	return b


func _float_slider(p: Control, t: String, d: Dictionary, key: String, lo: float, hi: float,
		step: float, unset := NAN) -> void:
	var r := _row(p, t)
	var sl := HSlider.new()
	sl.min_value = lo
	sl.max_value = hi
	sl.step = step
	sl.custom_minimum_size = Vector2(90, 0)
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var box := SpinBox.new()
	box.min_value = lo
	box.max_value = hi
	box.step = step
	box.allow_greater = true
	box.allow_lesser = true
	# (`unset`: what a setting not in the dictionary stands for, if not `lo`.)
	var v := float(d.get(key, lo if is_nan(unset) else unset))
	sl.value = v
	box.value = v
	sl.value_changed.connect(func(x: float) -> void:
		d[key] = x
		box.set_value_no_signal(x))
	box.value_changed.connect(func(x: float) -> void:
		d[key] = x
		sl.set_value_no_signal(x))
	sl.drag_ended.connect(func(_changed: bool) -> void: _refresh_map())
	r.add_child(sl)
	r.add_child(box)


func _int_slider(p: Control, t: String, d: Dictionary, key: String, lo: int, hi: int) -> void:
	var r := _row(p, t)
	var box := SpinBox.new()
	box.min_value = lo
	box.max_value = hi
	box.step = 1
	box.value = int(d.get(key, lo))
	box.value_changed.connect(func(x: float) -> void: d[key] = int(x))
	r.add_child(box)


func _check(p: Control, t: String, d: Dictionary, key: String) -> void:
	var r := _row(p, t)
	var c := CheckBox.new()
	c.button_pressed = bool(d.get(key, false))
	c.toggled.connect(func(v: bool) -> void:
		d[key] = v
		_refresh_map())
	r.add_child(c)


func _material_row(p: Control, t: String, d: Dictionary, key: String) -> void:
	_row(p, t).add_child(_material_pick(d, key))


func _material_pick(d: Dictionary, key: String) -> OptionButton:
	var ob := OptionButton.new()
	for i in range(1, _materials.size()):
		ob.add_item(_materials[i], i)
	ob.select(ob.get_item_index(int(d.get(key, 1))))
	ob.item_selected.connect(func(idx: int) -> void:
		d[key] = ob.get_item_id(idx)
		_refresh_map())
	return ob


# ---------------------------------------------------------------------------
# The map

func _refresh_map() -> void:
	if _map == null:
		return
	pv.set_seed(int(s.seed), s.gen)
	_map.visible = _map_mode < 2
	_view.visible = _map_mode >= 2
	if _map_mode >= 2:
		_view.set_look(_map_mode == 3)
		_view.centre = _map_centre
		if s.get("spawn") is Array:
			_view.centre = Vector2i(int(s.spawn[0]), int(s.spawn[1]))
		_view.refresh()
		_set_status("Sampling the ground ...")
		return
	if _map_task != -1:
		_map_again = true
		return
	_map_again = false
	_map_t0 = Time.get_ticks_usec()
	# The worker gets its own copies and a holder of its own: it never
	# touches the menu, which may be closed before it is done.
	var out: Array = [PackedByteArray()]
	_map_out = out
	var world := pv
	var c := _map_centre
	var step := _map_step
	var mode := _map_mode
	_map_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = world.map(c.x, c.y, MAP_SIZE, MAP_SIZE, step, mode, 0.0),
		true, "world menu map")   # high priority: not behind the streaming queue
	_set_status("Drawing the map ...")


func _process(_delta: float) -> void:
	_check_done()
	if _map_task == -1 or not WorkerThreadPool.is_task_completed(_map_task):
		return
	WorkerThreadPool.wait_for_task_completion(_map_task)   # done: only releases it
	_map_task = -1
	if _map_again:
		_refresh_map()   # settings changed while it drew: this one is stale
		return
	if _map == null:
		return
	var px: PackedByteArray = _map_out[0]
	var img := Image.create_from_data(MAP_SIZE, MAP_SIZE, false, Image.FORMAT_RGB8, px)
	_mark_spawn(img)
	_map.texture = ImageTexture.create_from_image(img)
	var km := float(MAP_SIZE * _map_step) * BrickWorld.get_stud_metres() / 1000.0
	_set_status("Map: %.1f km across, drawn in %.0f ms" % [km, float(Time.get_ticks_usec() - _map_t0) / 1000.0])


## True while the map is being drawn (the gates wait for it).
func map_drawing() -> bool:
	return _map_task != -1 or (_view != null and _view.busy())


func _exit_tree() -> void:
	super()
	if _check_task != -1:
		var ck := _check_task
		_check_task = -1
		var tree_of := get_tree()
		var g: Array = []
		g.append(func() -> void:
			if WorkerThreadPool.is_task_completed(ck):
				WorkerThreadPool.wait_for_task_completion(ck)
				tree_of.process_frame.disconnect(g[0]))
		tree_of.process_frame.connect(g[0])
	if _map_task == -1:
		return
	# Closed while the map draws: release the task when it is done, from the
	# tree's frame (never a wait on an unfinished worker; CLAUDE.md).
	var id := _map_task
	_map_task = -1
	var tree := get_tree()
	var h: Array = []
	h.append(func() -> void:
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			tree.process_frame.disconnect(h[0]))
	tree.process_frame.connect(h[0])


func _mark_spawn(img: Image) -> void:
	var sp = s.get("spawn", null)
	if not (sp is Array):
		return
	var half := int(MAP_SIZE / 2.0)
	var px := Vector2i(floori(float(int(sp[0]) - _map_centre.x) / _map_step) + half,
			floori(float(int(sp[1]) - _map_centre.y) / _map_step) + half)
	for d in range(-3, 4):
		for p in [px + Vector2i(d, 0), px + Vector2i(0, d)]:
			if p.x >= 0 and p.y >= 0 and p.x < MAP_SIZE and p.y < MAP_SIZE:
				img.set_pixelv(p, Color.RED)


func _on_map_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed):
		return
	var mb := event as InputEventMouseButton
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	var uv := mb.position / _map.size
	var px := Vector2i(int(uv.x * MAP_SIZE), int(uv.y * MAP_SIZE))
	var half := int(MAP_SIZE / 2.0)
	s["spawn"] = [_map_centre.x + (px.x - half) * _map_step,
			_map_centre.y + (px.y - half) * _map_step]
	_update_spawn_label()
	_refresh_map()


func _update_spawn_label() -> void:
	var sp = s.get("spawn", null)
	_spawn_label.text = "Spawn: nearest dry land to 0, 0" if not (sp is Array) \
			else "Spawn: nearest dry land to %d, %d studs" % [int(sp[0]), int(sp[1])]


# ---------------------------------------------------------------------------
# Presets and buttons

func _fill_presets() -> void:
	_presets = Presets.list()
	_preset_pick.clear()
	var sel := 0
	for i in _presets.size():
		var p: Dictionary = _presets[i]
		_preset_pick.add_item("%s%s" % [p.name, "" if p.builtin else "  (yours)"], i)
		if str(p.name) == str(s.name):
			sel = i
	if not _presets.is_empty():
		_preset_pick.select(sel)


func _picked() -> Dictionary:
	var i := _preset_pick.selected
	return _presets[i] if i >= 0 and i < _presets.size() else {}


func _on_load() -> void:
	var p := _picked()
	if p.is_empty():
		return
	_take(Presets.load_settings(p.path))
	_rebuild_tabs()
	_set_status("Loaded '%s' -- press Generate world to build it" % p.name)


func _on_save() -> void:
	var path := Presets.save(s)
	_fill_presets()
	_set_status("Saved to %s" % path if path != "" else "Could not save")


func _on_duplicate() -> void:
	s["name"] = "%s copy" % str(s.name)
	_name_edit.text = s.name
	_on_save()


func _on_delete() -> void:
	var p := _picked()
	if p.is_empty() or p.builtin:
		_set_status("Shipped presets cannot be deleted")
		return
	Presets.remove(p.path)
	_fill_presets()
	_set_status("Deleted '%s'" % p.name)


func _on_reset() -> void:
	var p := _picked()
	_take(Presets.load_settings(p.path) if not p.is_empty() else Presets.complete({}))
	_rebuild_tabs()
	_set_status("Reset to '%s'" % s.name)


func _rebuild_tabs() -> void:
	# The scaffold (header, body, footer) stays; what _build put in it goes.
	_bar.free()
	_main.free()
	for c in footer.get_children():
		c.free()
	_map = null
	_build()
	_relayout()
	_refresh_map()


## Other settings under the same design (a preset has none of its own).
func _take(now: Dictionary) -> void:
	now["design"] = s.design
	if s.has("world_id"):
		now["world_id"] = s.world_id
	s = now


## The settings with the whole design, its brush tiles too: what a world is
## made of and kept as.
func _whole() -> Dictionary:
	var out := s.duplicate(true)
	out["design"] = Design.complete(s.design)
	out.design["tiles"] = pv.get_tiles()
	Presets.tidy_gen(out.gen)
	return out


## Is anything here not in the world that is built?
func unapplied() -> bool:
	var a := _whole()
	var b: Dictionary = host.settings
	return var_to_str([a.seed, a.gen, a.design, a.get("towns"), a.get("temples", false), a.get("dungeons", false), a.get("slopes", true), a.get("patches", 0.0)]) != var_to_str([b.get("seed"), b.get("gen"),
			Design.complete(b.get("design", {})), b.get("towns"), b.get("temples", false), b.get("dungeons", false), b.get("slopes", true), b.get("patches", 0.0)])


## GENERATE: the world of these settings. The same as the one built: that one
## again. With a design: a new world of its own. Else the plain world of this
## seed and settings, with what was changed in it before.
func _on_generate() -> void:
	if not unapplied():
		_make(_whole())
	else:
		make_new()


func make_new() -> void:
	var w := _whole()
	w.erase("world_id")
	# (A plain world that was designed since opens with its design; wanting it
	# without is another world.)
	if not Design.is_blank(w.design) or host.designed_plain(w):
		w["world_id"] = "w%d_%x" % [int(w.seed), int(Time.get_unix_time_from_system())]
	_make(w)


## Called once the world is made (the designer's Walk here).
var after_make := Callable()


func _make(w: Dictionary) -> void:
	_set_status("Generating ...")
	_close()
	host.generate(w)
	if after_make.is_valid():
		after_make.call()


## APPLY: this world, changed. First, on a worker, what the change would do to
## what the player made: edited ground that moves, towns built that go.
func apply() -> void:
	if _check_task != -1:
		return
	if not unapplied():
		if after_make.is_valid():
			_close()
			after_make.call()
			return
		_set_status("Nothing to apply: the world is as it is here.")
		if _designer != null:
			_designer.say("Nothing to apply: the world is as it is here.")
		return
	host.save_edits(true)   # so every edited region is on the disk to be found
	var was := WorldPreview.new()
	was.set_world(int(host.settings.seed), host.settings.gen, host.settings.get("design", {}))
	var now := pv
	var rdir: String = host.regions_dir()
	var out: Array = [[]]
	_check_out = out
	_set_status("Looking at what you built ...")
	_check_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = Checks.moved_squares(was, now, rdir), true, "designer: moved ground")


func _check_done() -> void:
	if _check_task == -1 or not WorkerThreadPool.is_task_completed(_check_task):
		return
	WorkerThreadPool.wait_for_task_completion(_check_task)
	_check_task = -1
	var w := _whole()
	w["world_id"] = host.world_id()
	var moved: Array = _check_out[0]
	var towns: Array = host.built_towns_gone(w)
	var plots: Array = []
	for t: Dictionary in towns:
		for r: Rect2i in Checks.town_rects([t]):
			plots.append(r.grow(9))   # and the steps up to its door
	var sites: Array = host.built_sites_gone(w)
	var gone := plots.duplicate()
	for t: Dictionary in sites:
		for i in range(0, t.boxes.size(), 6):
			gone.append(Rect2i(t.boxes[i], t.boxes[i + 2], t.boxes[i + 3] - t.boxes[i] + 1, t.boxes[i + 5] - t.boxes[i + 2] + 1))
	# (A town that goes takes its own blocks with it.)
	moved = moved.filter(func(q: Rect2i) -> bool: return not gone.any(func(r: Rect2i) -> bool: return r.intersects(q)))
	if moved.is_empty() and plots.is_empty() and sites.is_empty():
		_make(w)
		return
	var text := ""
	if not plots.is_empty():
		text += "%d town%s you have visited %s moved or removed. The old buildings, and any changes you made inside them, will be cleared. Chests stay.\n\n" % [
				towns.size(), "" if towns.size() == 1 else "s", "was" if towns.size() == 1 else "were"]
	if not sites.is_empty():
		text += "%d temple%s or dungeon%s you have visited %s moved or removed. The old rooms will be filled in again. Chests you opened stay.\n\n" % [
				sites.size(), "" if sites.size() == 1 else "s", "" if sites.size() == 1 else "s", "was" if sites.size() == 1 else "were"]
	if not moved.is_empty():
		text += "The ground changes height in %d place%s where you have dug or built. What you made stays at its old height, so it may end up buried or floating.\n\n" % [
				Checks.places(moved), "" if Checks.places(moved) == 1 else "s"]
	var keep := func() -> void:
		w["clear_rects"] = plots
		w["clear_sites"] = sites
		_make(w)
	var choices: Array = [["Apply, keep what I made" if not moved.is_empty() else "Apply", keep]]
	if not moved.is_empty():
		choices.append(["Apply, clear those places", func() -> void:
			w["clear_rects"] = plots + moved
			w["clear_sites"] = sites
			_make(w)])
	choices.append(["Cancel", func() -> void:
		after_make = Callable()
		host._walk_to = Vector3.INF
		_set_status("Not applied.")])
	ask(text.strip_edges(), choices)


func open_designer(back := {}) -> void:
	if _designer != null:
		return
	_designer = Designer.new()
	_designer.setup(self)
	add_child(_designer)
	if not back.is_empty():
		_designer.look_back(back)


func close_designer() -> void:
	if _designer == null:
		return
	_designer.queue_free()
	_designer = null
	_rebuild_tabs()


## A question over everything: [[button, what it does], ...].
func ask(text: String, choices: Array, more: Control = null) -> void:
	if _ask != null:
		_ask.queue_free()
	_ask = ColorRect.new()
	(_ask as ColorRect).color = Color(0, 0, 0, 0.6)
	_ask.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ask.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_ask)
	var mid := CenterContainer.new()
	mid.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ask.add_child(mid)
	var box := PanelContainer.new()
	mid.add_child(box)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	box.add_child(v)
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(minf(460.0, size.x - 60.0), 0)
	v.add_child(l)
	if more != null:
		v.add_child(more)
		more.grab_focus.call_deferred()
	var row := HFlowContainer.new()
	v.add_child(row)
	for c: Array in choices:
		var f: Callable = c[1]
		_button(row, str(c[0]), func() -> void:
			_ask.queue_free()
			_ask = null
			f.call())


## M closes it too (Escape is MenuScreen's ui_cancel -> _on_back).
func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo and (k.keycode == KEY_M or k.keycode == KEY_ESCAPE):
		get_viewport().set_input_as_handled()
		if _designer != null:
			close_designer()   # back to the settings, not out of the menu
			return
		_close()
		return
	super(event)


var _closed := false


func _close() -> void:
	if _closed:
		return
	_closed = true
	host.menu_closed()
	queue_free()


func _set_status(t: String) -> void:
	if _status != null:
		_status.text = t
