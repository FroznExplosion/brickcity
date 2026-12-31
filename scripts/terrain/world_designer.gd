extends PanelContainer

## THE WORLD DESIGNER (Docs/WorldDesigner.md): the world menu's drawing board.
## The generator's world on a map or in 3D, and tools that lay hills, biomes,
## rivers, caves, towns and trails over it. Nothing in the world changes until
## the menu applies it.
##
## Opened by worldgen_menu.gd over its own page. `setup(menu)`: it works on the
## menu's settings (`s.design`, its lists) and its WorldPreview (`pv`, which
## holds the brush tiles).
##
## A change goes: the lists or tiles -> the preview -> on the workers, every
## trail measured again and the towns' plots tried (`_settle`) -> the map or
## the 3D view drawn.

const Design := preload("res://scripts/terrain/world_design.gd")
const Checks := preload("res://scripts/terrain/design_checks.gd")
const DesignMap := preload("res://scripts/terrain/design_map.gd")
const View3D := preload("res://scripts/terrain/gen_view_3d.gd")

enum Tool { LOOK, RAISE, SMOOTH, FLATTEN, MOUNTAIN, BIOME, RIVER, DRY, CAVES, CAVE_BIOME, TUNNEL, TOWN, TRAIL, ERASE }
const TOOLS := [
	[Tool.LOOK, "Look", "Click the map to see what is there. Drag with the right button to move, wheel to zoom."],
	[Tool.RAISE, "Raise, lower", "Hold and brush. A height under 0 digs valleys; below the sea line they fill with water."],
	[Tool.SMOOTH, "Blend", "Hold and brush over an edge to blend it into the land round it."],
	[Tool.FLATTEN, "Flatten", "Hold and brush: the ground goes to the height set here."],
	[Tool.MOUNTAIN, "Mountain", "Click to set one down. Rough makes ridges and cliffs, 0 a smooth hill."],
	[Tool.BIOME, "Biome", "Hold and brush. Its edge comes out ragged by itself."],
	[Tool.RIVER, "River", "Click along its way, from source to mouth. Double-click, or Finish, to end it."],
	[Tool.DRY, "No rivers", "Click: rivers, streams and lakes inside the circle go."],
	[Tool.CAVES, "Caves", "Hold and brush: 0 no caves, 1 as generated, up to 4 times as many."],
	[Tool.CAVE_BIOME, "Cave biome", "Hold and brush: the underground here is this biome, at the depths it lives at."],
	[Tool.TUNNEL, "Tunnel", "Click along its way; each point goes to the depth set. A point at depth 0 is a mouth. Double-click to end it."],
	[Tool.TOWN, "Town", "Click empty land for a new town, or a town to choose it; drag a town to move it."],
	[Tool.TRAIL, "Trail", "Click where it starts, then where it ends (a town, or anywhere). It finds its own way round cliffs and water."],
	[Tool.ERASE, "Erase", "Hold and brush: the generator's own world comes back."],
]
## Over this radius a brush is one shape, not painted dots (world_design.h).
const BRUSH_MAX := 400.0
const RADII := [5.0, 10.0, 20.0, 35.0, 60.0, 100.0, 170.0, 280.0, 400.0, 700.0, 1200.0, 2000.0, 3500.0, 6000.0, 10000.0, 20000.0]

var menu: Node = null
var pv: WorldPreview = null
var d: Dictionary = {}
var map: DesignMap
var view: View3D

var tool: int = Tool.LOOK
var radius := 60.0
var soft := 0.6
var height := 12.0
var rough := 0.7
var flat_to := 10.0
var caves := 0.0
var biome := 4
var cave_biome := 0
var line_width := 8.0
var depth := 12.0
var tunnel_r := 2.5
var town_n := 2
var town_floors := 0
var trail_width := 3.0

var _opts: VBoxContainer
var _hint: Label
var _status: Label
var _report: RichTextLabel
var _tool_buttons := {}
var _bar3d: Control
var _barmap: Control
var _undo_button: Button
var _redo_button: Button
var _legend: Control
var _xray_box: CheckBox

var _undo: Array = []
var _redo: Array = []
var _stroke := false
var _last := Vector2i.ZERO
var _line: Array = []            ## the river, tunnel or trail being drawn
var _from := {}                  ## the trail's start: {"key", "at", "r"}
var _pick_town := ""             ## the chosen town's key
var _moving := false
var _towns: Array = []           ## the towns in view (towns_near's), "stand" when known
var _sites: Array = []           ## temples and dungeons in view
var _town_view := ""
var _stands := {}                ## town key -> plots that would be built
var _profiles: Array = []        ## each trail's
var _walks: Array = []           ## each trail walked in the built world
var _regions: Array = []         ## the player's edited regions
var _shown_mask := 0xFFFF
var _no_tiles := -1              ## a mark with no brush tiles (clearing)

var _settle_task := -1
var _settle_out: Array = []
var _settle_again := false
var _settle_for := 0
var _version := 0
var _route_task := -1
var _route_out: Array = []
var _route_jobs: Array = []
var _walk_task := -1
var _walk_out: Array = []
var _walk_progress: Array = [0]
var _walk_of := 1


func setup(p_menu: Node) -> void:
	menu = p_menu
	pv = menu.pv
	d = menu.s.design


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.05, 0.055, 0.07, 1.0)
	bg.set_content_margin_all(8)
	add_theme_stylebox_override("panel", bg)
	_regions = menu.host.edited_regions() if menu.host.has_method("edited_regions") else []
	_build()
	map.pv = pv
	view.pv = pv
	_no_tiles = pv.keep_no_tiles()
	map.centre = menu._map_centre
	view.centre = map.centre
	map.scale_studs = 5.0
	_set_tool(Tool.LOOK)
	changed()


# ---------------------------------------------------------------------------
# The page

func _build() -> void:
	var col := VBoxContainer.new()
	add_child(col)
	var top := HFlowContainer.new()
	col.add_child(top)
	var title := Label.new()
	title.text = "World designer"
	title.add_theme_font_size_override("font_size", 20)
	top.add_child(title)
	_button(top, "Map", func() -> void: show_3d(false))
	_button(top, "3D view", func() -> void: show_3d(true))
	_undo_button = _button(top, "Undo", undo)
	_redo_button = _button(top, "Redo", redo)
	_barmap = HFlowContainer.new()
	top.add_child(_barmap)
	var mode := OptionButton.new()
	for t in ["Ground", "Biomes", "Caves at depth"]:
		mode.add_item(t)
	mode.item_selected.connect(func(i: int) -> void:
		map.mode = i
		map.refresh())
	_barmap.add_child(mode)
	_slider(_barmap, "Depth", 2.0, 120.0, 1.0, map_cut, func(v: float) -> void:
		map.cut_m = v
		if map.mode == 2:
			map.refresh(), "m")
	_bar3d = HFlowContainer.new()
	_bar3d.visible = false
	top.add_child(_bar3d)
	_xray_box = CheckBox.new()
	_xray_box.text = "X-ray (caves only)"
	_xray_box.toggled.connect(func(on: bool) -> void: view.set_look(on))
	_bar3d.add_child(_xray_box)
	var ores := CheckBox.new()
	ores.text = "Ores"
	ores.toggled.connect(func(on: bool) -> void: view.set_ores(on))
	_bar3d.add_child(ores)
	var cuts := [0.0, 0.0]
	_slider(_bar3d, "Slice from the top", 0.0, 150.0, 1.0, 0.0, func(v: float) -> void:
		cuts[0] = v
		view.set_cuts(cuts[0], cuts[1]), "m")
	_slider(_bar3d, "Slice from the side", 0.0, 0.95, 0.01, 0.0, func(v: float) -> void:
		cuts[1] = v
		view.set_cuts(cuts[0], cuts[1]))
	var area := OptionButton.new()
	for t in ["90 m across", "180 m across", "360 m across", "720 m across", "1.4 km across"]:
		area.add_item(t)
	area.select(2)
	area.item_selected.connect(func(i: int) -> void:
		view.step = 2 << i
		view.refresh())
	_bar3d.add_child(area)

	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)
	col.add_child(row)
	var left := ScrollContainer.new()
	left.custom_minimum_size = Vector2(270, 0)
	left.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	row.add_child(left)
	var tools := VBoxContainer.new()
	tools.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(tools)
	var grid := GridContainer.new()
	grid.columns = 2
	tools.add_child(grid)
	for t: Array in TOOLS:
		var b := Button.new()
		b.text = t[1]
		b.toggle_mode = true
		b.clip_text = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(112, 0)
		b.pressed.connect(_set_tool.bind(int(t[0])))
		grid.add_child(b)
		_tool_buttons[int(t[0])] = b
	_hint = _wrapped(tools)
	_opts = VBoxContainer.new()
	tools.add_child(_opts)
	tools.add_child(HSeparator.new())
	_legend = VBoxContainer.new()
	tools.add_child(_legend)
	_report = RichTextLabel.new()
	_report.fit_content = true
	_report.bbcode_enabled = true
	_report.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(_report)

	var stage := Control.new()
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.custom_minimum_size = Vector2(160, 120)
	row.add_child(stage)
	map = DesignMap.new()
	map.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	map.overlay = _draw_over
	map.pressed.connect(_on_press)
	map.dragged.connect(_on_drag)
	map.released.connect(_on_release)
	map.moved_view.connect(_look_for_sites)
	map.drawn.connect(func(ms: float) -> void: say("%s across. Drawn in %.0f ms." % [_length(map.size.x * map.scale_studs * 0.35), ms]))
	stage.add_child(map)
	view = View3D.new()
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.visible = false
	view.picked.connect(_on_picked_3d)
	view.drawn.connect(_on_view_drawn)
	stage.add_child(view)

	var foot := HFlowContainer.new()
	col.add_child(foot)
	_status = Label.new()
	_status.custom_minimum_size = Vector2(300, 0)
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(_status)
	_button(foot, "Clear design...", _ask_clear)
	_button(foot, "Back to settings", close)
	_button(foot, "Make a new world of it", func() -> void: menu.make_new())
	_button(foot, "Apply to this world", func() -> void: menu.apply())


const map_cut := 20.0


func say(t: String) -> void:
	_status.text = t


func close() -> void:
	menu.close_designer()


func _button(p: Control, t: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(f)
	p.add_child(b)
	return b


func _wrapped(p: Control) -> Label:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", Color(0.72, 0.76, 0.82))
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_child(l)
	return l


func _slider(p: Control, t: String, lo: float, hi: float, st: float, v: float, f: Callable, unit := "") -> HSlider:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 10)
	p.add_child(r)
	var l := Label.new()
	l.text = t
	r.add_child(l)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = st
	s.value = v
	s.custom_minimum_size = Vector2(90, 20)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(s)
	var n := Label.new()
	n.text = "%s %s" % [String.num(v, 2), unit]
	n.custom_minimum_size = Vector2(52, 0)
	r.add_child(n)
	s.value_changed.connect(func(x: float) -> void:
		n.text = "%s %s" % [String.num(x, 2), unit]
		f.call(x))
	return s


func _pick(p: Control, t: String, names: PackedStringArray, at: int, f: Callable) -> void:
	var r := HBoxContainer.new()
	p.add_child(r)
	var l := Label.new()
	l.text = t
	r.add_child(l)
	var o := OptionButton.new()
	o.fit_to_longest_item = false
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for n in names:
		o.add_item(n)
	o.select(clampi(at, 0, names.size() - 1))
	o.item_selected.connect(f)
	r.add_child(o)


func _length(m: float) -> String:
	return "%.1f km" % (m / 1000.0) if m >= 1000.0 else "%d m" % roundi(m)


func _set_tool(t: int) -> void:
	tool = t
	_line = []
	_from = {}
	_moving = false
	for k in _tool_buttons:
		(_tool_buttons[k] as Button).set_pressed_no_signal(k == t)
	for e: Array in TOOLS:
		if int(e[0]) == t:
			_hint.text = e[2]
	for c in _opts.get_children():
		c.queue_free()
	if t in [Tool.RAISE, Tool.SMOOTH, Tool.FLATTEN, Tool.MOUNTAIN, Tool.BIOME, Tool.DRY, Tool.CAVES, Tool.CAVE_BIOME, Tool.ERASE]:
		var top := RADII.size() - 1
		if t == Tool.SMOOTH:
			top = 6
		radius = minf(radius, RADII[top])
		var at := 0
		for i in RADII.size():
			if RADII[i] <= radius:
				at = i
		var rl := Label.new()
		rl.text = "Size: %s across" % _length(radius * 2.0)
		_opts.add_child(rl)
		var rs := HSlider.new()
		rs.max_value = top
		rs.value = at
		rs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rs.custom_minimum_size = Vector2(0, 20)
		rs.value_changed.connect(func(v: float) -> void:
			radius = RADII[int(v)]
			rl.text = "Size: %s across%s" % [_length(radius * 2.0), "" if radius <= BRUSH_MAX else " (one click)"]
			map.queue_redraw())
		_opts.add_child(rs)
	if t in [Tool.RAISE, Tool.SMOOTH, Tool.FLATTEN, Tool.MOUNTAIN, Tool.CAVES, Tool.BIOME, Tool.CAVE_BIOME]:
		_slider(_opts, "Soft edge", 0.0, 1.0, 0.05, soft, func(v: float) -> void: soft = v)
	match t:
		Tool.RAISE:
			_slider(_opts, "Height", -60.0, 60.0, 1.0, clampf(height, -60.0, 60.0), func(v: float) -> void: height = v, "m")
		Tool.MOUNTAIN:
			_slider(_opts, "Height", -80.0, 200.0, 5.0, maxf(height, 60.0), func(v: float) -> void: height = v, "m")
			height = maxf(height, 60.0)
			_slider(_opts, "Rough", 0.0, 1.0, 0.05, rough, func(v: float) -> void: rough = v)
		Tool.FLATTEN:
			_slider(_opts, "Over the sea", -20.0, 120.0, 0.5, flat_to, func(v: float) -> void: flat_to = v, "m")
		Tool.BIOME:
			_pick(_opts, "Biome", BrickTerrain.biome_names(), biome, func(i: int) -> void: biome = i)
		Tool.CAVES:
			_slider(_opts, "Caves x", 0.0, 4.0, 0.1, caves, func(v: float) -> void: caves = v)
		Tool.CAVE_BIOME:
			_pick(_opts, "Biome", BrickTerrain.cave_biome_names(), cave_biome, func(i: int) -> void: cave_biome = i)
		Tool.RIVER:
			_slider(_opts, "Width", 3.0, 40.0, 1.0, line_width, func(v: float) -> void: line_width = v, "m")
			_button(_opts, "Finish the river", _finish_line)
			var re := CheckBox.new()
			re.text = "Re-route the world's rivers"
			re.tooltip_text = "On: every river finds its way again over the ground you shaped; far ones may move.\nOff: they keep their courses and cut through what you raise."
			re.button_pressed = bool(d.reroute)
			re.toggled.connect(func(on: bool) -> void:
				push_undo()
				d.reroute = on
				changed())
			_opts.add_child(re)
		Tool.TUNNEL:
			_slider(_opts, "Depth", 0.0, 100.0, 1.0, depth, func(v: float) -> void: depth = v, "m")
			_slider(_opts, "Half width", 1.0, 15.0, 0.5, tunnel_r, func(v: float) -> void: tunnel_r = v, "m")
			_button(_opts, "Finish the tunnel", _finish_line)
		Tool.TOWN:
			if not bool(menu.s.get("towns", false)):
				_button(_opts, "Turn towns on in this world", func() -> void:
					menu.s["towns"] = true
					_set_tool(Tool.TOWN)
					_forget_sites())
			_slider(_opts, "Houses a side", 1, 5, 1, town_n, func(v: float) -> void: town_n = int(v))
			_slider(_opts, "Most floors (0: any)", 0, 10, 1, town_floors, func(v: float) -> void: town_floors = int(v))
			_button(_opts, "Other houses (re-roll)", func() -> void: _change_town("roll"))
			_button(_opts, "Give it this size", func() -> void: _change_town("size"))
			_button(_opts, "Remove this town", func() -> void: _change_town("off"))
		Tool.TRAIL:
			_slider(_opts, "Width", 1.0, 8.0, 0.5, trail_width, func(v: float) -> void: trail_width = v, "m")
			_button(_opts, "Join all towns in view", join_towns)
			_button(_opts, "Walk the trails in the built world", walk_trails)
	map.queue_redraw()


func show_3d(on: bool) -> void:
	view.visible = on
	map.visible = not on
	_bar3d.visible = on
	_barmap.visible = not on
	if on:
		view.centre = map.centre
		_draw_view()
	else:
		_build_legend({})
		map.refresh()


# ---------------------------------------------------------------------------
# Changes

func push_undo() -> void:
	_undo.append(_state())
	if _undo.size() > 60:
		_undo.pop_front()
	_redo.clear()
	_buttons()


func _state() -> Dictionary:
	return {"d": d.duplicate(true), "tiles": pv.keep_tiles()}


func _buttons() -> void:
	_undo_button.disabled = _undo.is_empty()
	_redo_button.disabled = _redo.is_empty()


func undo() -> void:
	_step_back(_undo, _redo)


func redo() -> void:
	_step_back(_redo, _undo)


func _step_back(from: Array, to: Array) -> void:
	if from.is_empty() or _stroke:
		return
	to.append(_state())
	var st: Dictionary = from.pop_back()
	d.clear()
	d.merge(st.d)
	pv.restore_tiles(int(st.tiles))
	changed()


## The lists changed (or the tiles did): the preview has them, the trails and
## towns are looked at again, the picture is drawn again.
func changed(lists := true) -> void:
	if lists:
		pv.set_lists(d)
	_version += 1
	_walks = []
	_buttons()
	_forget_sites()
	_settle()
	if view.visible:
		_draw_view()
	else:
		map.refresh()


func _forget_sites() -> void:
	_town_view = ""
	_stands = {}
	_look_for_sites()


func _look_for_sites() -> void:
	var r := map.view_rect()
	var c := r.get_center()
	var rings := ceili(maxi(r.size.x, r.size.y) * 0.5 / MineBuildings.TOWN_REGION) + 1
	@warning_ignore("integer_division")
	var key := "%d,%d,%d" % [floori(float(c.x) / MineBuildings.TOWN_REGION), floori(float(c.y) / MineBuildings.TOWN_REGION), rings]
	if key == _town_view:
		return
	_town_view = key
	_towns = []
	_sites = []
	if rings > 14:
		map.queue_redraw()
		return   # too far out to tell one from another
	var sd := int(menu.s.seed)
	if bool(menu.s.get("towns", false)):
		for t: Dictionary in MineBuildings.towns_near(sd, c, rings, d.towns.off, d.towns.extra):
			if not (t.plots as Array).is_empty():
				_towns.append(t)
	for e in [["temples", PuzzleTemple.REGION, PuzzleTemple.site_at], ["dungeons", DungeonWorld.REGION, DungeonWorld.site_at]]:
		if not bool(menu.s.get(e[0], false)):
			continue
		var n := ceili(maxi(r.size.x, r.size.y) * 0.5 / int(e[1])) + 1
		var r0 := Vector2i(floori(float(c.x) / int(e[1])), floori(float(c.y) / int(e[1])))
		for dz in range(-n, n + 1):
			for dx in range(-n, n + 1):
				var t: Dictionary = (e[2] as Callable).call(sd, r0 + Vector2i(dx, dz))
				if not t.is_empty():
					_sites.append({"kind": e[0], "at": Vector2i(int(t.x), int(t.z))})
	for t: Dictionary in _towns:
		if not _stands.has(t.key):
			_settle()
			break


func _sea_plate() -> int:
	return floori(float(menu.s.gen.get("sea_m", 20.0)) / 0.14)


## On a worker: every trail's heights over the ground as it is now, and the
## plots of the towns in view.
func _settle() -> void:
	if _settle_task != -1:
		_settle_again = true
		return
	_settle_again = false
	_settle_for = _version
	var w := pv
	var trails: Array = d.trails.duplicate(true)
	var towns := _towns.duplicate(true)
	var sea := _sea_plate()
	var out: Array = [[], {}]
	_settle_out = out
	_settle_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = Checks.settle(w, trails)
		for t: Dictionary in towns:
			out[1][t.key] = Checks.plots_standing(w, t, sea), true, "designer checks")


func settled() -> bool:
	return _settle_task == -1 and _route_task == -1 and _route_jobs.is_empty() and not map.busy() and not view.busy()


func _process(_delta: float) -> void:
	if _settle_task != -1 and WorkerThreadPool.is_task_completed(_settle_task):
		WorkerThreadPool.wait_for_task_completion(_settle_task)
		_settle_task = -1
		if _settle_again or _settle_for != _version:
			_settle()
		else:
			_settled()
	if _route_task != -1 and WorkerThreadPool.is_task_completed(_route_task):
		WorkerThreadPool.wait_for_task_completion(_route_task)
		_route_task = -1
		_routed()
	if _walk_task != -1:
		if WorkerThreadPool.is_task_completed(_walk_task):
			WorkerThreadPool.wait_for_task_completion(_walk_task)
			_walk_task = -1
			_walks = _walk_out[0]
			_write_report()
			map.queue_redraw()
			say("Trails walked.")
		else:
			say("Walking the trails: %d of %d stretches" % [int(_walk_progress[0]), _walk_of])


func _settled() -> void:
	_profiles = _settle_out[0]
	_stands = _settle_out[1]
	# A trail lies on the ground as it is NOW: its heights follow every change.
	var moved := false
	for i in mini(_profiles.size(), d.trails.size()):
		var h := Array(_profiles[i].h)
		if d.trails[i].get("h", []) != h:
			d.trails[i]["h"] = h
			moved = true
	if moved:
		pv.set_lists(d)
		if view.visible:
			_draw_view()
		else:
			map.refresh()
	_write_report()
	map.queue_redraw()


func _bad(i: int) -> bool:
	return bool(d.trails[i].get("stopped", false)) or (i < _profiles.size() and not (_profiles[i].bad as Array).is_empty())


func _standing() -> Array:
	return _towns.filter(func(t: Dictionary) -> bool: return int(_stands.get(t.key, 1)) > 0)


func _write_report() -> void:
	var t := ""
	if not d.trails.is_empty():
		t += "[b]Trails[/b]\n"
		for i in d.trails.size():
			var e: Dictionary = d.trails[i]
			var nm := "%s - %s" % [_place_name(str(e.get("from", ""))), _place_name(str(e.get("to", "")))]
			if i >= _profiles.size():
				continue
			var p: Dictionary = _profiles[i]
			var line := "%s: %s" % [nm, _length(float(p.length_m))]
			if int(p.fords) > 0:
				line += ", %d ford%s" % [int(p.fords), "" if int(p.fords) == 1 else "s"]
			if bool(e.get("stopped", false)):
				t += "[color=#ff7a66]%s. Does not arrive: %s[/color]\n" % [line, str(e.get("why", ""))]
			elif not (p.bad as Array).is_empty():
				t += "[color=#ff7a66]%s. Trouble: %s[/color]\n" % [line, str(p.bad[0][1])]
			else:
				t += "[color=#9be29b]%s. Good[/color]\n" % line
			if i < _walks.size():
				var w: Dictionary = _walks[i]
				if not bool(w.ok):
					t += "[color=#ff7a66]   Walked: %s near %d, %d[/color]\n" % [w.why, w.at.x, w.at.y]
				else:
					t += "[color=#9be29b]   Walked: gets through%s[/color]\n" % (
							"" if int(w.doors_of) == 0 else ", to the door in %d of %d built towns" % [w.doors, w.doors_of])
	var up := _standing()
	if up.size() > 1 and not d.trails.is_empty():
		var g := Checks.groups(up.map(func(x: Dictionary) -> String: return x.key), d.trails, _bad)
		var alone := 0
		for i in range(1, g.size()):
			alone += (g[i] as Array).size()
		t += "\n%d of the %d towns in view are joined by trails.\n" % [up.size() - alone if (g[0] as Array).size() > 1 else 0, up.size()]
	var gone := _towns.size() - up.size()
	if gone > 0:
		t += "\n%d town%s in view would not be built: too steep, or in water (grey on the map).\n" % [gone, "" if gone == 1 else "s"]
	_report.text = t


func _place_name(key: String) -> String:
	return "open land" if key == "" else Checks.town_name(key)


# ---------------------------------------------------------------------------
# The mouse

func _town_at(at: Vector2i) -> Dictionary:
	var best := {}
	var bd := 1e30
	for t: Dictionary in _towns:
		var e := Vector2(t.mid).distance_to(Vector2(at))
		if e < maxf(Checks.town_reach(int(t.n)), map.scale_studs * 14.0) and e < bd:
			bd = e
			best = t
	return best


func _on_press(at: Vector2i, twice: bool) -> void:
	match tool:
		Tool.LOOK:
			_tell(at)
		Tool.RAISE, Tool.SMOOTH, Tool.FLATTEN, Tool.BIOME, Tool.CAVES, Tool.CAVE_BIOME, Tool.ERASE:
			push_undo()
			if radius > BRUSH_MAX and tool != Tool.ERASE:
				_big(at)
				return
			_stroke = true
			_last = at
			_dab(at)
		Tool.MOUNTAIN:
			push_undo()
			d.features.append(_feature("raise", at, {"amount": height, "rough": rough, "salt": randi() & 0xFFFFFF}))
			changed()
		Tool.DRY:
			push_undo()
			d.features.append(_feature("no_river", at, {}))
			changed()
		Tool.RIVER, Tool.TUNNEL:
			if twice and _line.size() > 1:
				_finish_line()
				return
			var top := float(pv.column(at.x, at.y).height_m) + float(menu.s.gen.sea_m)
			_line.append([at.x, at.y, top + 0.6 if depth <= 0.0 else top - depth])
			map.queue_redraw()
		Tool.TOWN:
			var t := _town_at(at)
			if t.is_empty():
				if not bool(menu.s.get("towns", false)):
					say("Towns are off in this world: turn them on first (left).")
					return
				push_undo()
				_pick_town = "x%s" % _add_town(at, town_n, randi() % 100000000, town_floors)
				changed()
			else:
				_pick_town = str(t.key)
				_moving = true
				_last = at
				say("%s chosen. Drag to move it." % Checks.town_name(_pick_town))
				map.queue_redraw()
		Tool.TRAIL:
			var t := _town_at(at)
			var e := {"key": str(t.get("key", "")), "at": Vector2i(t.mid) if not t.is_empty() else at,
					"r": Checks.town_reach(int(t.n)) if not t.is_empty() else 6}
			if _from.is_empty():
				_from = e
				say("From %s. Now click where it goes." % _place_name(e.key))
				map.queue_redraw()
			else:
				route([[_from, e]])
				_from = {}


func _on_drag(at: Vector2i) -> void:
	if _stroke:
		var gap := maxf(radius / 0.35 * 0.3, 8.0)
		var from := Vector2(_last)
		var n := int(from.distance_to(Vector2(at)) / gap)
		for i in mini(n, 8):
			_last = Vector2i(from.lerp(Vector2(at), float(i + 1) / n))
			_dab(_last)
	elif _moving:
		map.queue_redraw()


func _on_release(at: Vector2i) -> void:
	if _stroke:
		_stroke = false
		changed(tool == Tool.ERASE)
	elif _moving:
		_moving = false
		if Vector2(at).distance_to(Vector2(_last)) > maxf(12.0, map.scale_studs * 5.0):
			_move_town(at)
		else:
			map.queue_redraw()


func _feature(kind: String, at: Vector2i, more: Dictionary) -> Dictionary:
	return {"kind": kind, "x": at.x, "z": at.y, "r": radius, "soft": soft}.merged(more)


## A shape kilometres wide for the brush's tools: one click.
func _big(at: Vector2i) -> void:
	match tool:
		Tool.RAISE:
			d.features.append(_feature("raise", at, {"amount": height, "rough": 0.0}))
		Tool.FLATTEN:
			d.features.append(_feature("flatten", at, {"amount": flat_to}))
		Tool.BIOME:
			d.features.append(_feature("biome", at, {"biome": BrickTerrain.biome_names()[biome], "salt": randi() & 0xFFFFFF}))
		Tool.CAVES:
			d.features.append(_feature("caves", at, {"amount": caves, "salt": randi() & 0xFFFFFF}))
		Tool.CAVE_BIOME:
			d.features.append(_feature("cave_biome", at, {"biome": BrickTerrain.cave_biome_names()[cave_biome], "salt": randi() & 0xFFFFFF}))
	changed()


func _dab(at: Vector2i) -> void:
	match tool:
		Tool.RAISE:
			pv.brush(WorldPreview.RAISE, at.x, at.y, radius, soft, height * 0.25, -1)
		Tool.SMOOTH:
			pv.brush(WorldPreview.SMOOTH, at.x, at.y, radius, soft, 0.6, -1)
		Tool.FLATTEN:
			pv.brush(WorldPreview.FLATTEN, at.x, at.y, radius, soft, flat_to, -1)
		Tool.BIOME:
			pv.brush(WorldPreview.BIOME, at.x, at.y, radius, 0.3, 0.0, biome)
		Tool.CAVES:
			pv.brush(WorldPreview.CAVES, at.x, at.y, radius, soft, caves, -1)
		Tool.CAVE_BIOME:
			pv.brush(WorldPreview.CAVE_BIOME, at.x, at.y, radius, 0.3, 0.0, cave_biome)
		Tool.ERASE:
			pv.brush(WorldPreview.ERASE, at.x, at.y, minf(radius, BRUSH_MAX), 0.3, 1.0, -1)
			_erase_shapes(at)
	map.refresh()


## The erasing brush over shapes, lines and added towns: one whose middle, or
## a point of it, is under it goes whole.
func _erase_shapes(at: Vector2i) -> void:
	var r := radius / 0.35
	var c := Vector2(at)
	d.features = d.features.filter(func(f: Dictionary) -> bool: return Vector2(f.x, f.z).distance_to(c) > r)
	for e in [["rivers", 2], ["trails", 2], ["tunnels", 3]]:
		d[e[0]] = d[e[0]].filter(func(l: Dictionary) -> bool:
			for i in range(0, l.pts.size() - 1, int(e[1])):
				if Vector2(l.pts[i], l.pts[i + 1]).distance_to(c) < r:
					return false
			return true)
	d.towns.extra = d.towns.extra.filter(func(t: Dictionary) -> bool: return Vector2(t.mid[0], t.mid[1]).distance_to(c) > r)
	for k: String in d.towns.off.keys():
		var p := k.split(",")
		if Vector2((int(p[0]) + 0.5) * MineBuildings.TOWN_REGION, (int(p[1]) + 0.5) * MineBuildings.TOWN_REGION).distance_to(c) < r:
			d.towns.off.erase(k)


func _finish_line() -> void:
	if _line.size() < 2:
		say("It needs two points at least.")
		return
	push_undo()
	var pts: Array = []
	if tool == Tool.RIVER:
		for p: Array in _line:
			pts.append_array([p[0], p[1]])
		d.rivers.append({"pts": pts, "width": line_width})
	else:
		for p: Array in _line:
			pts.append_array(p)
		d.tunnels.append({"pts": pts, "r": tunnel_r})
	_line = []
	changed()


func _tell(at: Vector2i) -> void:
	var c := pv.column(at.x, at.y)
	var t := "%d, %d: %s, %.0f m over the sea" % [at.x, at.y, BrickTerrain.biome_names()[int(c.biome)], float(c.height_m)]
	if bool(c.river):
		t += ", water"
	if bool(c.trail):
		t += ", a trail"
	var names: Array = []
	for i in c.cave_biomes:
		names.append(BrickTerrain.cave_biome_names()[i])
	if not names.is_empty():
		t += ". Below: %s" % ", ".join(names)
	var town := _town_at(at)
	if not town.is_empty():
		t = "%s, %d house%s. " % [Checks.town_name(town.key), town.plots.size(), "" if town.plots.size() == 1 else "s"] + t
	say(t)


func _on_picked_3d(at: Vector2i, y_m: float, kind: int) -> void:
	if kind >= 16:
		var n := "Plain cave" if kind == 16 else BrickTerrain.cave_biome_names()[kind - 17]
		var c := pv.column(at.x, at.y)
		say("%s, %.0f m under the ground, at %d, %d" % [n, float(c.height_m) + float(menu.s.gen.sea_m) - y_m, at.x, at.y])
	else:
		_tell(at)


# ---------------------------------------------------------------------------
# Towns

func _add_town(at: Vector2i, n: int, sd: int, floors: int) -> int:
	var id := randi() & 0x3FFFFFFF
	d.towns.extra.append({"id": id, "mid": [at.x, at.y], "n": n, "seed": sd, "floors": floors})
	return id


## The chosen town as one of the design's own: the generator's is switched off
## and one like it put there, a new one each time (a built town is not
## changed in place: Docs/WorldDesigner.md).
func _own_town(at, n: int, sd: int, floors: int) -> void:
	var was := _pick_town
	for t: Dictionary in _towns:
		if str(t.key) == was:
			var mid: Vector2i = t.mid if at == null else at
			_drop_town(was)
			var id := _add_town(mid, n if n > 0 else int(t.n), sd, floors)
			_pick_town = "x%d" % id
			# Its trails go with it, and find their way again.
			var jobs: Array = []
			for trail: Dictionary in d.trails.duplicate():
				if str(trail.get("from", "")) == was or str(trail.get("to", "")) == was:
					d.trails.erase(trail)
					var a := _end_of(trail, "from", was, _pick_town, mid, n if n > 0 else int(t.n))
					var b := _end_of(trail, "to", was, _pick_town, mid, n if n > 0 else int(t.n))
					jobs.append([a, b])
			changed()
			if not jobs.is_empty():
				route(jobs, false)
			return
	say("Choose a town first: click it on the map.")


func _end_of(trail: Dictionary, end: String, was: String, now: String, mid: Vector2i, n: int) -> Dictionary:
	var key := str(trail.get(end, ""))
	if key == was:
		return {"key": now, "at": mid, "r": Checks.town_reach(n)}
	for t: Dictionary in _towns:
		if str(t.key) == key:
			return {"key": key, "at": Vector2i(t.mid), "r": Checks.town_reach(int(t.n))}
	var p: Array = trail.pts
	var at := Vector2i(int(p[0]), int(p[1])) if end == "from" else Vector2i(int(p[p.size() - 2]), int(p[p.size() - 1]))
	return {"key": key, "at": at, "r": 6}


func _drop_town(key: String) -> void:
	if key.begins_with("x"):
		d.towns.extra = d.towns.extra.filter(func(e: Dictionary) -> bool: return "x%s" % str(e.id) != key)
	elif key != "":
		d.towns.off[key] = true


func _extra(key: String) -> Dictionary:
	for e: Dictionary in d.towns.extra:
		if "x%s" % str(e.id) == key:
			return e
	return {}


func _move_town(at: Vector2i) -> void:
	push_undo()
	var e := _extra(_pick_town)
	_own_town(at, 0, int(e.get("seed", absi(_pick_town.hash()) % 100000000)), int(e.get("floors", 0)))


func _change_town(what: String) -> void:
	if _pick_town == "" or not _towns.any(func(t: Dictionary) -> bool: return str(t.key) == _pick_town):
		say("Choose a town first: click it on the map.")
		return
	push_undo()
	match what:
		"off":
			var was := _pick_town
			_drop_town(was)
			d.trails = d.trails.filter(func(t: Dictionary) -> bool: return str(t.get("from", "")) != was and str(t.get("to", "")) != was)
			_pick_town = ""
			changed()
		"roll":
			_own_town(null, 0, randi() % 100000000, int(_extra(_pick_town).get("floors", 0)))
		"size":
			_own_town(null, town_n, int(_extra(_pick_town).get("seed", randi() % 100000000)), town_floors)


# ---------------------------------------------------------------------------
# Trails

## Ways found on a worker, one after another: [[from, to], ...], each end
## {"key", "at", "r"}.
func route(jobs: Array, undoable := true) -> void:
	if undoable:
		push_undo()
	_route_jobs.append_array(jobs)
	_next_route()


func _next_route() -> void:
	if _route_task != -1 or _route_jobs.is_empty():
		return
	var j: Array = _route_jobs.pop_front()
	var a: Dictionary = j[0]
	var b: Dictionary = j[1]
	say("Finding a way from %s to %s ..." % [_place_name(a.key), _place_name(b.key)])
	# Every house near the way, seen or not.
	@warning_ignore("integer_division")
	var mid := (Vector2i(a.at) + Vector2i(b.at)) / 2
	var rings := mini(ceili(Vector2(a.at).distance_to(Vector2(b.at)) / MineBuildings.TOWN_REGION) + 1, 12)
	var shut := Checks.town_rects(MineBuildings.towns_near(int(menu.s.seed), mid, rings, d.towns.off, d.towns.extra)) \
			if bool(menu.s.get("towns", false)) else []
	var w := pv
	var out: Array = [{}, j]
	_route_out = out
	_route_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = w.route(a.at, int(a.r), b.at, int(b.r), shut), true, "designer trail")


func _routed() -> void:
	var r: Dictionary = _route_out[0]
	var j: Array = _route_out[1]
	if (r.pts as PackedInt32Array).size() >= 4:
		d.trails.append({"pts": Array(r.pts), "h": [], "width": trail_width, "from": j[0].key, "to": j[1].key,
				"stopped": not bool(r.ok), "why": str(r.get("why", ""))})
		if not bool(r.ok):
			say("It does not arrive: %s" % str(r.get("why", "")))
	else:
		say("No trail there: %s" % str(r.get("why", "the two places are the same")))
	if _route_jobs.is_empty():
		# Measured before it is laid (`_settled` gives it its heights).
		_version += 1
		_settle()
	else:
		_next_route()


func join_towns() -> void:
	var up := _standing()
	if up.size() < 2:
		say("Fewer than two towns in view.")
		return
	var have: Array = []
	for i in d.trails.size():
		if not _bad(i):
			have.append([d.trails[i].get("from", ""), d.trails[i].get("to", "")])
	var jobs: Array = []
	for l: Array in Checks.links(up, have).slice(0, 40):
		var e: Array = []
		for i: int in l:
			e.append({"key": str(up[i].key), "at": Vector2i(up[i].mid), "r": Checks.town_reach(int(up[i].n))})
		jobs.append(e)
	if jobs.is_empty():
		say("They are all joined already.")
		return
	route(jobs)


## The trails walked by a walker's path-finding in the world as BUILT: only
## true of a design that is applied.
func walk_trails() -> void:
	if _walk_task != -1:
		return
	if menu.unapplied():
		say("Apply the design first: this walks the world that is built.")
		return
	if d.trails.is_empty():
		say("There are no trails.")
		return
	var doors := {}
	for t: Dictionary in _towns:
		if MineBuildings.towns_done.has(t.key):
			for pl: Array in t.plots:
				if menu.host.building_at(pl[0], Vector2i(int(pl[1].x), int(pl[1].z))):
					var e: Array = MineBuildings.entrance(pl[1])
					@warning_ignore("integer_division")
					doors[t.key] = Vector2i(pl[0].x + (int(e[0].x) + int(e[1].x)) / 2, pl[0].y - 11)
					break
	var trails: Array = d.trails.duplicate(true)
	_walk_of = 0
	for t: Dictionary in trails:
		_walk_of += ceili(t.pts.size() / 14.0)
	var out: Array = [[]]
	_walk_out = out
	_walk_progress = [0]
	var prog := _walk_progress
	_walk_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = Checks.walk(trails, doors, prog), false, "designer walks the trails")


# ---------------------------------------------------------------------------
# The pictures

func _draw_view() -> void:
	view.boxes = []
	for t: Dictionary in MineBuildings.towns_near(int(menu.s.seed), view.centre, 2, d.towns.off, d.towns.extra) \
			if bool(menu.s.get("towns", false)) else []:
		for pl: Array in t.plots:
			var c: Vector2i = pl[0]
			var sz := Vector2i(int(pl[1].x), int(pl[1].z))
			if absi(c.x - view.centre.x) > 64 * view.step + 64 or absi(c.y - view.centre.y) > 64 * view.step + 64:
				continue
			var lo := 1 << 30
			var hi := -(1 << 30)
			@warning_ignore("integer_division")
			for b in pv.tops(c.x, c.y, 4, sz.x / 4, sz.y / 4):
				lo = mini(lo, b)
				hi = maxi(hi, b)
			@warning_ignore("integer_division")
			if (hi - lo) * 3 > MineBuildings.PLOT_SLOPE or lo * 3 + 2 <= _sea_plate() + 2 \
					or pv.wet(c.x, c.y, 4, sz.x / 4, sz.y / 4):
				continue
			view.boxes.append(AABB(Vector3(c.x, hi, c.y), Vector3(sz.x, int(pl[1].courses), sz.y)))
	view.refresh()


func _on_view_drawn(ms: float) -> void:
	say("%s across, sampled in %.0f ms. Drag to turn, wheel to zoom, right drag to move, click to see what is there." % [
			_length(128 * view.step * 0.35), ms])
	_build_legend(view.shares())


## The underground biomes: a colour, how much of the caves here, on or off.
func _build_legend(share: Dictionary) -> void:
	for c in _legend.get_children():
		c.queue_free()
	if share.is_empty():
		return
	var l := Label.new()
	l.text = "Caves here"
	_legend.add_child(l)
	var names := Array(BrickTerrain.cave_biome_names())
	names.push_front("Plain caves")
	var cols := pv.cave_colours()
	for i in names.size():
		var cb := CheckBox.new()
		cb.text = "%s  %d%%" % [names[i], roundi(100.0 * float(share.get(i, 0.0)))]
		cb.button_pressed = (_shown_mask >> i) & 1 == 1
		for st in ["font_color", "font_pressed_color", "font_hover_color", "font_hover_pressed_color"]:
			cb.add_theme_color_override(st, cols[i].lightened(0.25))
		cb.toggled.connect(func(on: bool) -> void:
			_shown_mask = (_shown_mask | (1 << i)) if on else (_shown_mask & ~(1 << i))
			view.set_shown(_shown_mask))
		_legend.add_child(cb)


func _draw_over(m: Control) -> void:
	var px := func(x: float, z: float) -> Vector2: return map.to_px(Vector2(x, z))
	var k := 1.0 / map.scale_studs
	# Where the player has dug or built.
	var rs := BrickTerrain.get_region_studs()
	for r: Vector2i in _regions:
		m.draw_rect(Rect2(px.call(r.x * rs, r.y * rs), Vector2.ONE * rs * k), Color(1.0, 0.75, 0.2, 0.16))
	for f: Dictionary in d.features:
		m.draw_arc(px.call(f.x, f.z), float(f.r) / 0.35 * k, 0, TAU, 48, Color(1, 1, 1, 0.22), 1.0)
	for l: Dictionary in d.rivers:
		_draw_line(m, l.pts, 2, Color(0.35, 0.7, 1.0), 2.0)
	for l: Dictionary in d.tunnels:
		_draw_line(m, l.pts, 3, Color(0.9, 0.55, 1.0), 2.0)
	for i in d.trails.size():
		_draw_line(m, d.trails[i].pts, 2, Color(1.0, 0.82, 0.35), 3.0)
		if i < _profiles.size():
			for b: Array in _profiles[i].bad:
				if int(b[0]) * 2 + 1 < d.trails[i].pts.size():
					m.draw_circle(px.call(d.trails[i].pts[int(b[0]) * 2], d.trails[i].pts[int(b[0]) * 2 + 1]), 4.0, Color(1, 0.25, 0.2))
		if bool(d.trails[i].get("stopped", false)):
			var e: Array = d.trails[i].pts
			m.draw_circle(px.call(e[e.size() - 2], e[e.size() - 1]), 7.0, Color(1, 0.25, 0.2))
		if i < _walks.size() and not bool(_walks[i].ok):
			m.draw_circle(px.call(_walks[i].at.x, _walks[i].at.y), 7.0, Color(1, 0.25, 0.2))
	for t: Dictionary in _sites:
		var c: Vector2 = px.call(t.at.x, t.at.y)
		m.draw_circle(c, 4.0, Color(1.0, 0.78, 0.25) if t.kind == "temples" else Color(0.9, 0.35, 0.95))
	var font := get_theme_default_font()
	for t: Dictionary in _towns:
		var stands := int(_stands.get(t.key, 1)) > 0
		var col := Color(0.45, 0.85, 1.0) if stands else Color(0.55, 0.55, 0.58)
		var c: Vector2 = px.call(t.mid.x, t.mid.y)
		if _moving and str(t.key) == _pick_town and map.mouse.x >= 0.0:
			c = map.mouse
		if map.scale_studs < 6.0:
			for pl: Array in t.plots:
				m.draw_rect(Rect2(c + (Vector2(pl[0]) - Vector2(t.mid)) * k, Vector2(int(pl[1].x), int(pl[1].z)) * k), col)
		else:
			m.draw_rect(Rect2(c - Vector2(5, 5), Vector2(10, 10)), col)
		if str(t.key) == _pick_town:
			m.draw_arc(c, maxf(Checks.town_reach(int(t.n)) * k, 12.0), 0, TAU, 32, Color.WHITE, 2.0)
		if map.scale_studs < 16.0:
			m.draw_string(font, c + Vector2(9, -9), Checks.town_name(t.key), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col)
	if menu.s.get("spawn") is Array:
		var c: Vector2 = px.call(menu.s.spawn[0], menu.s.spawn[1])
		m.draw_line(c - Vector2(6, 0), c + Vector2(6, 0), Color.RED, 2.0)
		m.draw_line(c - Vector2(0, 6), c + Vector2(0, 6), Color.RED, 2.0)
	if not _line.is_empty():
		var flat: Array = []
		for p: Array in _line:
			flat.append_array([p[0], p[1]])
		if map.mouse.x >= 0.0:
			var at := map.to_stud(map.mouse)
			flat.append_array([at.x, at.y])
		_draw_line(m, flat, 2, Color.WHITE, 2.0)
	if not _from.is_empty():
		var c: Vector2 = px.call(_from.at.x, _from.at.y)
		m.draw_arc(c, 10.0, 0, TAU, 24, Color(1.0, 0.82, 0.35), 2.0)
		if map.mouse.x >= 0.0:
			m.draw_dashed_line(c, map.mouse, Color(1.0, 0.82, 0.35), 2.0)
	if map.mouse.x >= 0.0 and tool in [Tool.RAISE, Tool.SMOOTH, Tool.FLATTEN, Tool.MOUNTAIN, Tool.BIOME, Tool.DRY, Tool.CAVES, Tool.CAVE_BIOME, Tool.ERASE]:
		m.draw_arc(map.mouse, maxf(radius / 0.35 * k, 2.0), 0, TAU, 64, Color(1, 1, 1, 0.9), 1.5)


func _draw_line(m: Control, pts: Array, n: int, col: Color, w: float) -> void:
	var out := PackedVector2Array()
	for i in range(0, pts.size() - 1, n):
		out.append(map.to_px(Vector2(pts[i], pts[i + 1])))
	if out.size() > 1:
		m.draw_polyline(out, Color(0, 0, 0, 0.55), w + 2.0)
		m.draw_polyline(out, col, w)


func _ask_clear() -> void:
	menu.ask("Take the whole design away? The world goes back to what the generator makes. (Undo brings the design back.)",
			[["Clear it", func() -> void:
				push_undo()
				d.clear()
				d.merge(Design.blank())
				pv.restore_tiles(_no_tiles)
				_pick_town = ""
				changed()], ["Cancel", func() -> void: pass]])


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or not is_visible_in_tree():
		return
	if k.keycode == KEY_Z and k.ctrl_pressed:
		(redo if k.shift_pressed else undo).call()
	elif k.keycode == KEY_Y and k.ctrl_pressed:
		redo()
	elif k.keycode in [KEY_ENTER, KEY_KP_ENTER] and not _line.is_empty():
		_finish_line()
	else:
		return
	get_viewport().set_input_as_handled()


func _exit_tree() -> void:
	var tree := get_tree()
	for id: int in [_settle_task, _route_task, _walk_task]:
		if id == -1:
			continue
		var h: Array = []
		h.append(func() -> void:
			if WorkerThreadPool.is_task_completed(id):
				WorkerThreadPool.wait_for_task_completion(id)
				tree.process_frame.disconnect(h[0]))
		tree.process_frame.connect(h[0])
	_settle_task = -1
	_route_task = -1
	_walk_task = -1
