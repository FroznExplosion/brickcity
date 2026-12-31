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

enum Tool { LOOK, MOVE, RAISE, SMOOTH, FLATTEN, MOUNTAIN, BIOME, RIVER, DRY, CARVE, FILL, CAVES, CAVE_BIOME, TUNNEL, TOWN, TRAIL, ERASE }
## [tool, name, what to do with it]; a string alone is a heading.
const TOOLS := [
	[Tool.LOOK, "Look", "Click anything, on the map or in 3D, to see what it is."],
	[Tool.MOVE, "Move", "Drag a carved or filled place, a tunnel, a hill, a painted patch, a river or a town. In 3D what is dug moves up and down too. Delete removes the one chosen."],
	"Underground",
	[Tool.CARVE, "Carve", "Hold and drag: a ball is dug out. In 3D it goes where you point, also on a sliced face, and all of the ball is cut, the half you cannot see too. On the map it is dug at the depth shown."],
	[Tool.FILL, "Fill in", "Hold and drag: caves inside the ball become rock again. In 3D point at a cave's wall."],
	[Tool.TUNNEL, "Tunnel", "Click along its way, then double-click or press Enter. In 3D it goes through the points you click; on the map each goes to the depth set (0 is a mouth)."],
	[Tool.CAVE_BIOME, "Cave biome", "Hold and drag. In 3D: the caves inside the ball. On the map: all the way down, at the depths it lives at."],
	[Tool.CAVES, "More caves", "Hold and drag: the generator makes more or fewer caves here, all the way down. To dig one yourself use Carve."],
	"Ground",
	[Tool.RAISE, "Raise, lower", "Hold and drag. A height under 0 digs valleys; below the sea line they fill with water."],
	[Tool.SMOOTH, "Blend", "Hold and drag over an edge to blend it into the land round it."],
	[Tool.FLATTEN, "Flatten", "Hold and drag: the ground goes to the height set here."],
	[Tool.MOUNTAIN, "Mountain", "Click to set one down. Rough makes ridges and cliffs, 0 a smooth hill."],
	[Tool.BIOME, "Biome", "Hold and drag. Its edge comes out ragged by itself."],
	"Water and places",
	[Tool.RIVER, "River", "Click along its way, from source to mouth. Double-click, or Enter, to end it."],
	[Tool.DRY, "No rivers", "Click: rivers, streams and lakes inside the circle go."],
	[Tool.TOWN, "Town", "Click empty land for a new town, or a town to choose it; drag a town to move it."],
	[Tool.TRAIL, "Trail", "Click where it starts, then where it ends (a town, or anywhere). It finds its own way round cliffs and water."],
	[Tool.ERASE, "Erase", "Hold and drag: your own changes go and the generator's world comes back. In 3D what is dug goes only where the ball touches it."],
]
const UNDER := [Tool.CARVE, Tool.FILL, Tool.TUNNEL, Tool.CAVE_BIOME, Tool.CAVES]
const SIZED := [Tool.RAISE, Tool.SMOOTH, Tool.FLATTEN, Tool.MOUNTAIN, Tool.BIOME, Tool.DRY, Tool.CAVES, Tool.CAVE_BIOME, Tool.ERASE, Tool.CARVE, Tool.FILL]
## The balls' sizes (Carve, Fill), metres across their half.
const BALLS := [1.5, 2.5, 4.0, 6.0, 9.0, 13.0, 20.0, 30.0, 45.0, 60.0, 90.0]
const AMOUNTS := [["No caves", 0.0], ["Fewer (half)", 0.5], ["As generated", 1.0], ["Twice as many", 2.0], ["Three times", 3.0], ["Four times", 4.0]]
const HINT_3D := "Left: the tool    Right drag: turn    Middle drag: move    Wheel: zoom    Shift+wheel: slice    Ctrl+wheel: size"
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
var caves := 2.0
var ball := 6.0                  ## Carve and Fill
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
var _stage: HSplitContainer
var _map_pane: Control
var _view_pane: Control
var _mode_pick: OptionButton
var _area_pick: OptionButton
var _depth_slider: HSlider
var _top_slider: HSlider
var _side_sliders: Array = []
var _size_slider: HSlider
var _layout_buttons: Array = []

var _layout := 0                 ## 0 the map, 1 both, 2 the 3D view
var _box_pinned := false         ## the 3D view's box was put somewhere by hand
var _step_set := false           ## ... and its size chosen
var _box_from := Vector2.ZERO    ## where on the box it was taken
var _dig := {}                   ## the ball or tunnel being dug by it
var _share0 := 0.0               ## the caves' share before a Cave amount stroke
var _sel := {}                   ## what Move chose: {"what", "i" or "key"}
var _sel_from := Vector3.ZERO
var _sel_to := Vector3.ZERO
var _over_mode := -1             ## the map's picture before an underground tool changed it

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
	map.scale_studs = 4.0
	_follow()
	_set_tool(Tool.LOOK)
	set_layout(1 if get_viewport_rect().size.x >= 1000.0 else 0, false)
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
	for i in 3:
		var lb := _button(top, ["Map", "Map and 3D", "3D"][i], set_layout.bind(i))
		lb.toggle_mode = true
		_layout_buttons.append(lb)
	_undo_button = _button(top, "Undo", undo)
	_redo_button = _button(top, "Redo", redo)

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
	var grid: GridContainer = null
	for t in TOOLS:
		if t is String:
			var head := Label.new()
			head.text = t
			head.add_theme_color_override("font_color", Color(1.0, 0.8, 0.5))
			tools.add_child(head)
			grid = null
			continue
		if grid == null:
			grid = GridContainer.new()
			grid.columns = 2
			tools.add_child(grid)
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

	_stage = HSplitContainer.new()
	_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(_stage)
	_build_map_pane()
	_build_view_pane()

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


func _pane() -> VBoxContainer:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.custom_minimum_size = Vector2(150, 100)
	_stage.add_child(v)
	return v


func _build_map_pane() -> void:
	_map_pane = _pane()
	_barmap = HFlowContainer.new()
	_map_pane.add_child(_barmap)
	_mode_pick = OptionButton.new()
	for t in ["Ground", "Biomes", "Caves at depth"]:
		_mode_pick.add_item(t)
	_mode_pick.item_selected.connect(func(i: int) -> void:
		_over_mode = -1
		_set_mode(i))
	_barmap.add_child(_mode_pick)
	_depth_slider = _slider(_barmap, "Depth", 2.0, 120.0, 1.0, 20.0, func(v: float) -> void:
		map.cut_m = v
		if map.mode == 2:
			map.refresh(), "m")
	map = DesignMap.new()
	map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map.overlay = _draw_over
	map.pressed.connect(_on_press)
	map.dragged.connect(_on_drag)
	map.released.connect(_on_release)
	map.grab = _grab_box
	map.grabbed = _drag_box
	map.moved_view.connect(func() -> void:
		_look_for_sites()
		if not _box_pinned:
			_follow()
			_look_again())
	map.resized.connect(func() -> void:
		if not _box_pinned:
			_follow()
			_look_again())
	map.drawn.connect(func(ms: float) -> void:
		if _layout == 0:
			say("%s across. Drawn in %.0f ms." % [_length(map.size.x * map.scale_studs * 0.35), ms]))
	_map_pane.add_child(map)


func _build_view_pane() -> void:
	_view_pane = _pane()
	_bar3d = HFlowContainer.new()
	_view_pane.add_child(_bar3d)
	_area_pick = OptionButton.new()
	for t in ["90 m area", "180 m area", "360 m area", "720 m area", "1.4 km area"]:
		_area_pick.add_item(t)
	_area_pick.item_selected.connect(func(i: int) -> void:
		_step_set = true
		view.step = 2 << i
		_look_again())
	_bar3d.add_child(_area_pick)
	for w: Array in [["W", -1, 0], ["N", 0, -1], ["S", 0, 1], ["E", 1, 0]]:
		_button(_bar3d, w[0], func() -> void:
			_put_box(view.centre + Vector2i(w[1], w[2]) * 32 * view.step)).tooltip_text = "Move the 3D area"
	_xray_box = CheckBox.new()
	_xray_box.text = "X-ray"
	_xray_box.tooltip_text = "Only the caves, the ground faint over them"
	_xray_box.toggled.connect(func(on: bool) -> void: view.set_look(on))
	_bar3d.add_child(_xray_box)
	var ores := CheckBox.new()
	ores.text = "Ores"
	ores.toggled.connect(func(on: bool) -> void: view.set_ores(on))
	_bar3d.add_child(ores)
	_top_slider = _slider(_bar3d, "Slice top", 0.0, 200.0, 1.0, 0.0, func(v: float) -> void: view.set_top(v), "m")
	for i in 2:
		_side_sliders.append(_slider(_bar3d, ["Slice left", "Slice right"][i], 0.0, 0.95, 0.01, 0.0,
				func(v: float) -> void: view.set_side(i, v)))
	_button(_bar3d, "Whole", func() -> void:
		view.unslice()
		for s: HSlider in [_top_slider] + _side_sliders:
			s.value = 0.0
		view.unslice())
	view = View3D.new()
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.editing = true
	view.overlay = _draw_over_3d
	view.pressed.connect(_press_3d)
	view.dragged.connect(_drag_3d)
	view.released.connect(_release_3d)
	view.hovered.connect(_hover_3d)
	view.sized.connect(_resize_brush)
	view.sliced.connect(func(m: float) -> void: _top_slider.set_value_no_signal(m))
	view.drawn.connect(_on_view_drawn)
	_view_pane.add_child(view)


## 0 the map, 1 the map and the 3D view, 2 the 3D view.
func set_layout(i: int, show_now := true) -> void:
	_layout = i
	for k in 3:
		(_layout_buttons[k] as Button).set_pressed_no_signal(k == i)
	_map_pane.visible = i != 2
	_view_pane.visible = i != 0
	if i == 0:
		_build_legend({})
	if show_now:
		if i != 2:
			map.refresh()
		if i != 0:
			_draw_view()


func _set_mode(i: int) -> void:
	map.mode = i
	_mode_pick.select(i)
	map.refresh()


## The 3D view's area under the middle of the map, as big as fits in it.
func _follow() -> void:
	view.centre = map.centre
	if not _step_set:
		var across := minf(maxf(map.size.x, 300.0), maxf(map.size.y, 300.0)) * map.scale_studs * 0.75
		var i := 0
		while i < 4 and float((4 << i) * View3D.N) <= across:
			i += 1
		view.step = 2 << i
		_area_pick.select(i)


func _look_again() -> void:
	map.queue_redraw()
	if _layout != 0:
		_draw_view()


func _put_box(at: Vector2i) -> void:
	_box_pinned = true
	view.centre = at
	if _layout == 2:
		map.centre = at
		_look_for_sites()
	_look_again()


## The box's handle on the map, always on screen.
func _box_tab() -> Rect2:
	var a := view.area()
	var p := map.to_px(Vector2(a.position)) - Vector2(0, 20)
	return Rect2(p.clamp(Vector2.ZERO, (map.size - Vector2(112, 20)).max(Vector2.ZERO)), Vector2(112, 20))


func _grab_box(px: Vector2) -> bool:
	if _layout == 0 or not _box_tab().has_point(px):
		return false
	_box_from = px - map.to_px(Vector2(view.centre))
	return true


func _drag_box(px: Vector2, done: bool) -> void:
	_box_pinned = true
	view.centre = map.to_stud(px - _box_from)
	map.queue_redraw()
	if done:
		_look_again()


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
	s.custom_minimum_size = Vector2(70, 20)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(s)
	var n := Label.new()
	n.text = "%s %s" % [String.num(v, 2), unit]
	n.custom_minimum_size = Vector2(46, 0)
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
	_sel = {}
	for k in _tool_buttons:
		(_tool_buttons[k] as Button).set_pressed_no_signal(k == t)
	for e in TOOLS:
		if e is Array and int(e[0]) == t:
			_hint.text = e[2]
	# An underground tool shows the map cut open where it works, and puts the
	# picture back after.
	if t in UNDER and map.mode != 2:
		_over_mode = map.mode
		_set_mode(2)
	elif not t in UNDER and _over_mode >= 0:
		_set_mode(_over_mode)
		_over_mode = -1
	for c in _opts.get_children():
		c.queue_free()
	_size_slider = null
	if t in SIZED:
		var sizes := _sizes()
		var now := _reach()
		var at := 0
		for i in sizes.size():
			if sizes[i] <= now:
				at = i
		var rl := Label.new()
		rl.text = _size_text(sizes[at])
		_opts.add_child(rl)
		_size_slider = HSlider.new()
		_size_slider.max_value = sizes.size() - 1
		_size_slider.value = at
		_size_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_size_slider.custom_minimum_size = Vector2(0, 20)
		_size_slider.value_changed.connect(func(v: float) -> void:
			_set_reach(sizes[int(v)])
			rl.text = _size_text(sizes[int(v)])
			map.queue_redraw())
		_opts.add_child(_size_slider)
		_set_reach(sizes[at])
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
			var at := 0
			for i in AMOUNTS.size():
				if is_equal_approx(AMOUNTS[i][1], caves):
					at = i
			_pick(_opts, "Caves", PackedStringArray(AMOUNTS.map(func(e: Array) -> String: return e[0])), at,
					func(i: int) -> void: caves = AMOUNTS[i][1])
		Tool.MOVE:
			_button(_opts, "Delete the chosen one", _delete_sel)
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


## The sizes the tool in hand comes in, metres of half its width.
func _sizes() -> Array:
	if tool in [Tool.CARVE, Tool.FILL]:
		return BALLS
	return RADII.slice(0, 7) if tool == Tool.SMOOTH else RADII


func _reach() -> float:
	return ball if tool in [Tool.CARVE, Tool.FILL] else radius


func _set_reach(v: float) -> void:
	if tool in [Tool.CARVE, Tool.FILL]:
		ball = v
	else:
		radius = v


func _size_text(v: float) -> String:
	var big: bool = v > BRUSH_MAX and not tool in [Tool.MOUNTAIN, Tool.DRY]
	return "Size: %s across%s" % [_length(v * 2.0), " (one click)" if big else ""]


## Ctrl + wheel, and the [ ] keys.
func _resize_brush(way: int) -> void:
	if _size_slider != null:
		_size_slider.value += way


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
	_sel = {}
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
	_redraw()


func _redraw() -> void:
	if _layout != 2:
		map.refresh()
	if _layout != 0:
		_draw_view()


## Something was dug or filled, nothing else: the ground, towns and trails are
## as they were, so only the cells it reaches are made again.
func _dug(op: Dictionary) -> void:
	pv.set_lists(d)
	_version += 1
	var lo := Vector3(1e9, 1e9, 1e9)
	var hi := -lo
	for i in range(0, op.pts.size() - 2, 3):
		var p := Vector3(op.pts[i], op.pts[i + 2], op.pts[i + 1])
		lo = lo.min(p)
		hi = hi.max(p)
	var r := float(op.r) * 1.3 + 1.0
	var s := ceili(r / 0.35)
	if _layout != 0:
		view.patch(Rect2i(int(lo.x) - s, int(lo.z) - s, int(hi.x - lo.x) + 2 * s, int(hi.z - lo.z) + 2 * s), lo.y - r, hi.y + r)
	if _layout != 2:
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
		_redraw()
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
			_share0 = pv.cave_share(at.x, at.y, radius) if tool == Tool.CAVES else 0.0
			_dab(at)
		Tool.CARVE, Tool.FILL:
			_start_dig(Vector3(at.x, _depth_y(at), at.y))
		Tool.MOVE:
			_take(Vector3(at.x, 0.0, at.y), false)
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
			_redraw_lines()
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
	if not _dig.is_empty():
		_dig_on(Vector3(at.x, _depth_y(at), at.y))
	elif not _sel.is_empty() and tool == Tool.MOVE:
		_sel_to = Vector3(at.x, _sel_from.y, at.y)
		_redraw_lines()
	elif _stroke:
		var gap := maxf(radius / 0.35 * 0.3, 8.0)
		var from := Vector2(_last)
		var n := int(from.distance_to(Vector2(at)) / gap)
		for i in mini(n, 8):
			_last = Vector2i(from.lerp(Vector2(at), float(i + 1) / n))
			_dab(_last)
	elif _moving:
		map.queue_redraw()


func _on_release(at: Vector2i) -> void:
	if not _dig.is_empty():
		_end_dig()
	elif not _sel.is_empty() and tool == Tool.MOVE:
		_drop_sel()
	elif _stroke:
		_stroke = false
		changed(tool == Tool.ERASE)
		if tool == Tool.CAVES:
			var now := pv.cave_share(at.x, at.y, radius)
			say("Caves here, down to 100 m: %.0f%% of the rock before, %.0f%% now." % [_share0 * 100.0, now * 100.0])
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
	var r := radius if tool != Tool.ERASE else minf(radius, BRUSH_MAX)
	_paint(at)
	if _layout != 2:
		map.refresh()
	if _layout != 0:
		var s := ceili(r / 0.35) + 24
		view.patch(Rect2i(at - Vector2i(s, s), Vector2i(s, s) * 2))


func _paint(at: Vector2i) -> void:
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
			pv.set_lists(d)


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


func _redraw_lines() -> void:
	map.queue_redraw()
	view._over.queue_redraw()


# ---------------------------------------------------------------------------
# Digging, in 3D and at the map's depth

## The height (metres, absolute) the map's cut shows at a stud.
func _depth_y(at: Vector2i) -> float:
	return float(pv.column(at.x, at.y).height_m) + float(menu.s.gen.sea_m) - map.cut_m


## `at`: studs across, metres up.
func _start_dig(at: Vector3) -> void:
	push_undo()
	_dig = {"op": {Tool.CARVE: "carve", Tool.FILL: "fill", Tool.CAVE_BIOME: "biome"}[tool],
			"r": _ball_r(), "pts": [snappedf(at.x, 0.1), snappedf(at.z, 0.1), snappedf(at.y, 0.01)]}
	if tool == Tool.CAVE_BIOME:
		_dig["biome"] = BrickTerrain.cave_biome_names()[cave_biome]
	d.tunnels.append(_dig)
	_dug(_dig)


func _ball_r() -> float:
	return ball if tool in [Tool.CARVE, Tool.FILL] else minf(radius, 90.0)


## The stroke goes on: the next ball once it is a good step from the last, so
## the run is smooth and its points few.
func _dig_on(at: Vector3) -> void:
	var p: Array = _dig.pts
	var n := p.size()
	var gone := Vector3((at.x - p[n - 3]) * 0.35, at.y - p[n - 1], (at.z - p[n - 2]) * 0.35).length()
	if gone < float(_dig.r) * 0.35:
		return
	p.append_array([snappedf(at.x, 0.1), snappedf(at.z, 0.1), snappedf(at.y, 0.01)])
	# (Only the last stretch is new, but a run is one thing: its cells again.)
	_dug({"r": _dig.r, "pts": p.slice(n - 3)})


func _end_dig() -> void:
	var was := _dig
	_dig = {}
	var p: Array = was.pts
	var c := pv.column(int(p[0]), int(p[1]))
	var under := float(c.height_m) + float(menu.s.gen.sea_m) - float(p[2])
	var yb := floori(float(p[2]) / 0.42)
	var kind := pv.block(int(p[0]), int(p[1]), 1, 1, yb, 1, 1, 0, 1)[3]
	if was.op == "carve" and kind != 0 and kind < 16 and kind != 5:
		say("Kept shut in part: this is too near the sea, a lake, a river or a trail, and water would pour in.")
	else:
		say("%s: %s across, its middle %s." % [{"carve": "Carved", "fill": "Filled in", "biome": str(was.get("biome", ""))}[was.op],
				_length(float(was.r) * 2.0), "%.0f m down" % under if under > 0.5 else "at the surface"])
	_buttons()


# ---------------------------------------------------------------------------
# The 3D view's mouse

func _press_3d(hit: Dictionary, twice: bool) -> void:
	match tool:
		Tool.LOOK:
			_on_picked_3d(hit.stud, float(hit.at.y), int(hit.kind))
		Tool.CARVE, Tool.FILL, Tool.CAVE_BIOME:
			view.on_face = true
			_start_dig(hit.at)
		Tool.MOVE:
			view.on_face = true
			_take(hit.at, true)
		Tool.TUNNEL:
			if twice and _line.size() > 1:
				_finish_line()
				return
			_line.append([hit.stud.x, hit.stud.y, float(hit.at.y)])
			_redraw_lines()
		Tool.ERASE:
			push_undo()
			_stroke = true
			_erase_3d(hit.at)
		_:
			_on_press(hit.stud, twice)


func _drag_3d(hit: Dictionary) -> void:
	if not _dig.is_empty():
		_dig_on(hit.at)
	elif tool == Tool.MOVE:
		if not _sel.is_empty():
			_sel_to = hit.at
			_redraw_lines()
	elif tool == Tool.ERASE:
		if _stroke:
			_erase_3d(hit.at)
	else:
		_on_drag(hit.stud)


func _release_3d(hit: Dictionary) -> void:
	if tool == Tool.ERASE:
		_stroke = false
		changed()
		return
	_on_release(hit.stud if not hit.is_empty() else _last)


func _hover_3d(hit: Dictionary) -> void:
	if hit.is_empty() or not (tool in SIZED or tool == Tool.TUNNEL):
		view.set_brush({}, 0.0, 0)
	elif tool == Tool.TUNNEL:
		view.set_brush(hit, tunnel_r, 1, Color(0.9, 0.55, 1.0))
	else:
		var r := _ball_r() if tool in [Tool.CARVE, Tool.FILL, Tool.CAVE_BIOME, Tool.ERASE] else radius
		view.set_brush(hit, r, 1 if tool in [Tool.CARVE, Tool.FILL, Tool.CAVE_BIOME, Tool.ERASE] else 2,
				{Tool.CARVE: Color(1.0, 0.55, 0.2), Tool.FILL: Color(0.5, 0.95, 0.5), Tool.ERASE: Color(1.0, 0.3, 0.3)}.get(tool, Color(0.3, 0.9, 1.0)))
	if not _line.is_empty() or not _from.is_empty():
		_redraw_lines()


## The erasing ball: what was dug goes where it touches; the rest as on the map,
## when the ball is at the ground.
func _erase_3d(at: Vector3) -> void:
	var r := _ball_r()
	var n: int = d.tunnels.size()
	d.tunnels = d.tunnels.filter(func(t: Dictionary) -> bool: return _dig_dist(t, at) > r + float(t.r) * 0.5)
	var gone: bool = d.tunnels.size() != n
	var c := pv.column(int(at.x), int(at.z))
	if not gone and absf(float(c.height_m) + float(menu.s.gen.sea_m) - at.y) < 3.0:
		var keep: Array = d.tunnels
		_dab(Vector2i(int(at.x), int(at.z)))
		d.tunnels = keep
	pv.set_lists(d)
	if gone:
		_redraw()


## Metres from a place to a dig's line.
func _dig_dist(t: Dictionary, at: Vector3, flat := false) -> float:
	var best := 1e30
	var p: Array = t.pts
	var q := Vector3(at.x * 0.35, 0.0 if flat else at.y, at.z * 0.35)
	for i in range(0, p.size() - 2, 3):
		var a := Vector3(p[i] * 0.35, 0.0 if flat else float(p[i + 2]), p[i + 1] * 0.35)
		var e := a
		if i + 5 < p.size():
			e = Vector3(p[i + 3] * 0.35, 0.0 if flat else float(p[i + 5]), p[i + 4] * 0.35)
		best = minf(best, Geometry3D.get_closest_point_to_segment(q, a, e).distance_to(q))
	return best


# ---------------------------------------------------------------------------
# Moving things

func _take(at: Vector3, deep: bool) -> void:
	_sel = {}
	_sel_from = at
	_sel_to = at
	var flat := Vector2(at.x, at.z)
	var town := _town_at(Vector2i(flat))
	var slack := maxf(1.5, 8.0 / view.px_m() if deep else map.scale_studs * 0.35 * 8.0)
	var best := 1e30
	for i in d.tunnels.size():
		var t: Dictionary = d.tunnels[i]
		var far := _dig_dist(t, at, not deep) - float(t.r)
		if far < slack and far < best:
			best = far
			_sel = {"what": "dig", "i": i}
	if _sel.is_empty() and not town.is_empty():
		_sel = {"what": "town", "key": str(town.key)}
		_pick_town = str(town.key)
	if _sel.is_empty():
		for i in d.rivers.size():
			var p: Array = d.rivers[i].pts
			for k in range(0, p.size() - 3, 2):
				var c := Geometry2D.get_closest_point_to_segment(flat, Vector2(p[k], p[k + 1]), Vector2(p[k + 2], p[k + 3]))
				if c.distance_to(flat) * 0.35 < slack + float(d.rivers[i].width):
					_sel = {"what": "river", "i": i}
	if _sel.is_empty():
		var small := 1e30
		for i in d.features.size():
			var f: Dictionary = d.features[i]
			if Vector2(f.x, f.z).distance_to(flat) * 0.35 < float(f.r) and float(f.r) < small:
				small = float(f.r)
				_sel = {"what": "shape", "i": i}
	say("Nothing of yours here to move. (Painted strokes are not things: Erase or Undo them.)" if _sel.is_empty()
			else "%s chosen: drag it, or press Delete." % _sel_name())
	_redraw_lines()


func _sel_name() -> String:
	match str(_sel.get("what", "")):
		"dig":
			return {"carve": "A carved place", "fill": "A filled place", "biome": "A cave biome", "tunnel": "A tunnel"}[
					str(d.tunnels[_sel.i].get("op", "tunnel"))]
		"town":
			return Checks.town_name(_sel.key)
		"river":
			return "A river"
		"shape":
			return {"raise": "A hill", "flatten": "A flat", "biome": "A biome", "caves": "A cave amount", "cave_biome": "A cave biome",
					"no_river": "A place without rivers"}[str(d.features[_sel.i].kind)]
	return ""


func _drop_sel() -> void:
	var by := _sel_to - _sel_from
	if Vector3(by.x * 0.35, by.y, by.z * 0.35).length() < 0.5:
		return   # chosen, not dragged
	match str(_sel.what):
		"dig":
			push_undo()
			var t: Dictionary = d.tunnels[_sel.i]
			for i in range(0, t.pts.size() - 2, 3):
				t.pts[i] = float(t.pts[i]) + by.x
				t.pts[i + 1] = float(t.pts[i + 1]) + by.z
				t.pts[i + 2] = float(t.pts[i + 2]) + by.y
			changed()
		"river":
			push_undo()
			var p: Array = d.rivers[_sel.i].pts
			for i in range(0, p.size() - 1, 2):
				p[i] = int(p[i] + by.x)
				p[i + 1] = int(p[i + 1] + by.z)
			changed()
		"shape":
			push_undo()
			d.features[_sel.i].x = int(d.features[_sel.i].x + by.x)
			d.features[_sel.i].z = int(d.features[_sel.i].z + by.z)
			changed()
		"town":
			_pick_town = str(_sel.key)
			for t: Dictionary in _towns:
				if str(t.key) == _pick_town:
					_move_town(Vector2i(t.mid) + Vector2i(int(by.x), int(by.z)))
					break
			_sel = {}
	_sel_from = _sel_to


func _delete_sel() -> void:
	if _sel.is_empty():
		say("Choose something first: click it.")
		return
	match str(_sel.what):
		"dig":
			push_undo()
			d.tunnels.remove_at(_sel.i)
			changed()
		"river":
			push_undo()
			d.rivers.remove_at(_sel.i)
			changed()
		"shape":
			push_undo()
			d.features.remove_at(_sel.i)
			changed()
		"town":
			_pick_town = str(_sel.key)
			_change_town("off")
	_sel = {}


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
		_dug(d.tunnels.back())
		_redraw_lines()
		say("Tunnel dug.")
		return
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
	if tool == Tool.LOOK:
		say("The 3D view: %s across, made in %.0f ms." % [_length(View3D.N * view.step * 0.35), ms])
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
	if _layout != 0:
		# The 3D view's area, and its handle.
		var a := view.area()
		var br := Rect2(map.to_px(Vector2(a.position)), Vector2(a.size) * k)
		m.draw_rect(br, Color(1.0, 0.62, 0.2), false, 2.0)
		var tab := _box_tab()
		m.draw_rect(tab, Color(1.0, 0.62, 0.2))
		m.draw_string(font, tab.position + Vector2(6, 15), "3D area: drag", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.1, 0.06, 0.02))
	if not _sel.is_empty():
		var by := (_sel_to - _sel_from)
		var at := _sel_mid() + by
		m.draw_arc(px.call(at.x, at.z), maxf(_sel_r() / 0.35 * k, 10.0), 0, TAU, 48, Color.WHITE, 2.5)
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
	if map.mouse.x >= 0.0 and tool in SIZED:
		m.draw_arc(map.mouse, maxf(_reach() / 0.35 * k, 2.0), 0, TAU, 64, Color(1, 1, 1, 0.9), 1.5)


## The middle of what Move chose (studs, metres up), and its half width.
func _sel_mid() -> Vector3:
	match str(_sel.get("what", "")):
		"dig":
			var p: Array = d.tunnels[_sel.i].pts
			var sum := Vector3.ZERO
			for i in range(0, p.size() - 2, 3):
				sum += Vector3(p[i], p[i + 2], p[i + 1])
			return sum / (p.size() / 3.0)
		"river":
			return Vector3(d.rivers[_sel.i].pts[0], _top_y(d.rivers[_sel.i].pts[0], d.rivers[_sel.i].pts[1]), d.rivers[_sel.i].pts[1])
		"shape":
			var f: Dictionary = d.features[_sel.i]
			return Vector3(f.x, _top_y(f.x, f.z), f.z)
		"town":
			for t: Dictionary in _towns:
				if str(t.key) == str(_sel.key):
					return Vector3(t.mid.x, _top_y(t.mid.x, t.mid.y), t.mid.y)
	return _sel_from


func _sel_r() -> float:
	match str(_sel.get("what", "")):
		"dig":
			return float(d.tunnels[_sel.i].r)
		"shape":
			return float(d.features[_sel.i].r)
	return 12.0


func _top_y(x: float, z: float) -> float:
	return float(pv.column(int(x), int(z)).height_m) + float(menu.s.gen.sea_m)


## Lines, names and what is chosen, over the 3D view.
func _draw_over_3d(m: Control) -> void:
	var font := get_theme_default_font()
	if not _line.is_empty():
		var pts := PackedVector2Array()
		for p: Array in _line:
			pts.append(view.to_screen(Vector3(p[0], p[2], p[1])))
		for p in pts:
			m.draw_circle(p, 5.0, Color.WHITE)
		if pts.size() > 1:
			m.draw_polyline(pts, Color.WHITE, 2.0)
	for t: Dictionary in _towns:
		if view.area().has_point(t.mid):
			var y := _top_y(t.mid.x, t.mid.y)
			m.draw_string(font, view.to_screen(Vector3(t.mid.x, y + 22.0, t.mid.y)), Checks.town_name(t.key),
					HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.6, 0.9, 1.0))
	if not _sel.is_empty():
		var at := _sel_mid() + (_sel_to - _sel_from)
		m.draw_arc(view.to_screen(at), maxf(_sel_r() * view.px_m(), 10.0), 0, TAU, 48, Color.WHITE, 2.5)
	# North, as the block is turned.
	var a := view.area()
	var c := view.to_screen(Vector3(a.get_center().x, 0, a.get_center().y))
	var n := (view.to_screen(Vector3(a.get_center().x, 0, a.position.y)) - c).normalized()
	var o := Vector2(m.size.x - 30, 34)
	m.draw_line(o - n * 12, o + n * 14, Color(1.0, 0.62, 0.2), 2.0)
	m.draw_string(font, o + n * 22 + Vector2(-5, 5), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1.0, 0.62, 0.2))
	m.draw_multiline_string(font, Vector2(8, m.size.y - 26), HINT_3D, HORIZONTAL_ALIGNMENT_LEFT, m.size.x - 16, 12, 2, Color(0.8, 0.84, 0.9, 0.8))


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
	elif k.keycode == KEY_DELETE and not _sel.is_empty():
		_delete_sel()
	elif k.keycode in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT]:
		_resize_brush(-1 if k.keycode == KEY_BRACKETLEFT else 1)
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
