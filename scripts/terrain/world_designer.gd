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
const Shapes := preload("res://scripts/terrain/design_shapes.gd")
const Sites := preload("res://scripts/terrain/design_sites.gd")
const Stamps := preload("res://scripts/terrain/design_stamps.gd")

enum Tool { LOOK, MOVE, RAISE, SMOOTH, FLATTEN, MOUNTAIN, BIOME, RIVER, DRY, CARVE, FILL, CAVES, CAVE_BIOME, TUNNEL, TOWN, TRAIL, ERASE,
		WALK, BIG_CAVE, SHAPE, OVERHANG, ARCH, BRIDGE, BOAT, STAMP, SITE }
## [tool, name, what to do with it]; a string alone is a heading.
const TOOLS := [
	[Tool.LOOK, "Look", "Click anything, on the map or in 3D, to see what it is."],
	[Tool.MOVE, "Move", "Drag a cave, a bridge, a tunnel, a hill, a painted patch, a river, a boat, a town, a temple or a dungeon. In 3D what is dug moves up and down too. R turns the one chosen, Delete removes it."],
	[Tool.WALK, "Walk here", "Click a place, on the ground or in a cave: the world is made as it is here and you stand there. M brings you back to this page, as you left it."],
	[Tool.STAMP, "Stamps", "Keep a piece of the world, with its caves, bridges and towns, and put it down again anywhere, turned or flipped (R turns it)."],
	"Big shapes",
	[Tool.BIG_CAVE, "Big cave", "Click where its opening is, then where the middle of its hall is. With the opening at the water's edge it is a sea cave: the sea fills it and a boat can sail in."],
	[Tool.OVERHANG, "Overhang", "Click along the foot of a cliff, then double-click or press Enter: a long hollow is cut in under it."],
	[Tool.ARCH, "Arch", "Click one side of a ridge, then the other: an arch goes through. Through a headland, the sea does too."],
	[Tool.BRIDGE, "Bridge", "Click one end, then the other, on the ground or in a cave. (A trail makes its own: see Trail.)"],
	[Tool.SHAPE, "Cave shapes", "Click: a whole cave at once. On the map it is dug at the depth set; in 3D where you point."],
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
	[Tool.SITE, "Temple, dungeon", "Click empty land to put one down, or one that is there to choose it. Drag it to move it, R turns it, Delete removes it. Its halls lie under the ground: the outlines show where."],
	[Tool.TRAIL, "Trail", "Click where it starts, then where it ends (a town, or anywhere). It finds its own way round cliffs, and over water and gaps by bridge."],
	[Tool.BOAT, "Boat", "Click water -- the sea, a sea cave, a lake, a river: a boat lies there. The small one is for ponds and narrow rivers. In the world, step onto it and press H to sail it."],
	[Tool.ERASE, "Erase", "Hold and drag: your own changes go and the generator's world comes back. In 3D what is dug goes only where the ball touches it."],
]
const UNDER := [Tool.CARVE, Tool.FILL, Tool.TUNNEL, Tool.CAVE_BIOME, Tool.CAVES, Tool.SHAPE]
## Tools told the exact place clicked, its height too.
const EXACT := [Tool.WALK, Tool.BIG_CAVE, Tool.OVERHANG, Tool.ARCH, Tool.BRIDGE, Tool.SHAPE, Tool.STAMP, Tool.BOAT]
## The entries of a design that are one thing with a place.
const THINGS := ["tunnels", "spans", "springs", "features", "boats", "rivers"]
const SHAPES := ["Hall", "Shaft", "Spiral ramp", "Cave network"]
const BRIDGES := [["Rock", "rock"], ["Wood", "wood"], ["Stone", "stone"], ["Rope", "rope"]]
const SIZED := [Tool.RAISE, Tool.SMOOTH, Tool.FLATTEN, Tool.MOUNTAIN, Tool.BIOME, Tool.DRY, Tool.CAVES, Tool.CAVE_BIOME, Tool.ERASE, Tool.CARVE, Tool.FILL, Tool.STAMP]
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
var trail_bridges := 1           ## 0 none (fords), else BRIDGES' (rock first)
var trail_reach := 60.0          ## its longest bridge, metres
## The big cave's settings (Shapes.big_cave).
var cave := {"mouth_w": 12.0, "mouth_h": 7.0, "hall_w": 26.0, "hall_h": 11.0, "depth": 3.4, "rough": 0.7, "light": 0.5, "pillars": 2,
		"hanging": 8, "beach": true, "ledge": false, "skylight": false, "side": false, "fall": false, "hill": true}
var cave_sea := 0                ## 0 by the opening, 1 a sea cave, 2 dry
var cave_boat := true
var shape_kind := 0
var shape_wide := 24.0
var shape_deep := 20.0
var over_deep := 6.0
var over_high := 5.0
var arch_wide := 10.0
var arch_high := 8.0
var bridge := {"kind": 0, "width": 3.0, "rise": 1.5, "thick": 2.0, "gap": 8.0}
var wild := 0.0                  ## how much a tunnel wanders
var boat_yaw := 0.0
var boat_model := ""            ## BoatBuild.MODELS
var stamp_pick := ""             ## the piece in hand, "" to keep a new one
var stamp_turn := 0
var stamp_flip := false
var stamp_land := true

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
var _looks := {}                 ## "kind|key" -> Sites.look's, over the ground as designed
var _site_new := false           ## one was just put down or moved: say how it stands
var site_kind := "temples"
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
var _find_task := -1
var _find_out: Array = []
var _problems: Array = []
var _problem_box: VBoxContainer
var _cursor := Vector3.INF       ## under the mouse in 3D: studs, metres up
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
	_button(top, "Find problems", find_problems).tooltip_text = "Trails that do not arrive, caves with no way in, thin roofs, bridges in the air ..."

	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)
	col.add_child(row)
	# The tools over, the one in hand and what is found under: its settings are
	# on screen without scrolling past all the others.
	var side := VSplitContainer.new()
	side.custom_minimum_size = Vector2(286, 0)
	row.add_child(side)
	var tools := _side_list(side, 1.0)
	var hand := _side_list(side, 1.15)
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
	_hint = _wrapped(hand)
	_opts = VBoxContainer.new()
	hand.add_child(_opts)
	hand.add_child(HSeparator.new())
	_problem_box = VBoxContainer.new()
	hand.add_child(_problem_box)
	_report = RichTextLabel.new()
	_report.fit_content = true
	_report.bbcode_enabled = true
	_report.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hand.add_child(_report)
	_legend = VBoxContainer.new()
	hand.add_child(_legend)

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


func _side_list(p: Control, share: float) -> VBoxContainer:
	var s := ScrollContainer.new()
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	s.size_flags_stretch_ratio = share
	s.custom_minimum_size = Vector2(0, 90)
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p.add_child(s)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.add_child(v)
	return v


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
			_slider(_opts, "Winding", 0.0, 1.0, 0.1, wild, func(v: float) -> void: wild = v)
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
		Tool.SITE:
			_pick(_opts, "What", PackedStringArray(["Temple", "Dungeon"]), Sites.KINDS.find(site_kind), func(i: int) -> void:
				site_kind = Sites.KINDS[i]
				_set_tool(Tool.SITE))
			if not bool(menu.s.get(site_kind, false)):
				_button(_opts, "Turn %s on in this world" % site_kind, func() -> void:
					menu.s[site_kind] = true
					_set_tool(Tool.SITE)
					_forget_sites())
			_button(_opts, "Other halls (re-roll)" if site_kind == "temples" else "Other rooms (re-roll)", func() -> void: _change_site({"seed": randi() % 100000}))
			_button(_opts, "Turn it (R)", _turn)
			_button(_opts, "Remove it", _delete_sel)
		Tool.TRAIL:
			_slider(_opts, "Width", 1.0, 8.0, 0.5, trail_width, func(v: float) -> void: trail_width = v, "m")
			_pick(_opts, "Over water", PackedStringArray(["Fords only", "Rock bridges", "Wooden bridges", "Stone bridges", "Rope bridges"]),
					trail_bridges, func(i: int) -> void: trail_bridges = i)
			_slider(_opts, "Longest bridge", 20.0, 120.0, 5.0, trail_reach, func(v: float) -> void: trail_reach = v, "m")
			_button(_opts, "Join all towns in view", join_towns)
			_button(_opts, "Walk the trails in the built world", walk_trails)
		Tool.BIG_CAVE:
			_cave_options()
		Tool.SHAPE:
			_pick(_opts, "Shape", PackedStringArray(SHAPES), shape_kind, func(i: int) -> void: shape_kind = i)
			_slider(_opts, "Across", 6.0, 120.0, 2.0, shape_wide, func(v: float) -> void: shape_wide = v, "m")
			_slider(_opts, "Depth", 5.0, 100.0, 1.0, shape_deep, func(v: float) -> void: shape_deep = v, "m")
			_slider(_opts, "Tunnels", 1.4, 8.0, 0.2, tunnel_r, func(v: float) -> void: tunnel_r = v, "m")
		Tool.OVERHANG:
			_slider(_opts, "How far in", 2.0, 40.0, 1.0, over_deep, func(v: float) -> void: over_deep = v, "m")
			_slider(_opts, "Height", 2.0, 30.0, 0.5, over_high, func(v: float) -> void: over_high = v, "m")
			_button(_opts, "Cut it", _finish_line)
		Tool.ARCH:
			_slider(_opts, "Width", 3.0, 60.0, 1.0, arch_wide, func(v: float) -> void: arch_wide = v, "m")
			_slider(_opts, "Height", 3.0, 40.0, 1.0, arch_high, func(v: float) -> void: arch_high = v, "m")
		Tool.BRIDGE:
			_pick(_opts, "Kind", PackedStringArray(BRIDGES.map(func(e: Array) -> String: return e[0])), int(bridge.kind),
					func(i: int) -> void: bridge.kind = i)
			_slider(_opts, "Width", 1.5, 20.0, 0.5, bridge.width, func(v: float) -> void: bridge.width = v, "m")
			_slider(_opts, "Middle up", 0.0, 20.0, 0.5, bridge.rise, func(v: float) -> void: bridge.rise = v, "m")
			_slider(_opts, "Rock thick", 1.0, 15.0, 0.5, bridge.thick, func(v: float) -> void: bridge.thick = v, "m")
			_slider(_opts, "Legs every", 0.0, 40.0, 1.0, bridge.gap, func(v: float) -> void: bridge.gap = v, "m")
		Tool.BOAT:
			_pick(_opts, "Boat", PackedStringArray(["Big, 14 m", "Small, 6 m"]), int(boat_model == "small"), func(i: int) -> void:
				boat_model = "small" if i == 1 else ""
				map.queue_redraw())
			_slider(_opts, "Turned", 0.0, 345.0, 15.0, boat_yaw, func(v: float) -> void:
				boat_yaw = v
				map.queue_redraw())
		Tool.STAMP:
			_stamp_options()
	map.queue_redraw()


func _tick_box(t: String, on: bool, f: Callable) -> void:
	var c := CheckBox.new()
	c.text = t
	c.button_pressed = on
	c.toggled.connect(f)
	_opts.add_child(c)


## Whole caves to begin from: each only sets the sliders.
const CAVES_READY := [
	["Pirate cave", {"mouth_w": 13.0, "mouth_h": 8.0, "hall_w": 34.0, "hall_h": 14.0, "depth": 3.4, "rough": 0.8, "pillars": 3, "hanging": 14,
			"beach": true, "ledge": true, "skylight": true, "side": true, "fall": false}, 1],
	["Great cavern", {"mouth_w": 26.0, "mouth_h": 15.0, "hall_w": 60.0, "hall_h": 24.0, "rough": 0.9, "pillars": 7, "hanging": 24,
			"ledge": false, "skylight": true, "side": true, "fall": false}, 2],
	["Small cave", {"mouth_w": 5.0, "mouth_h": 4.0, "hall_w": 12.0, "hall_h": 5.0, "rough": 0.7, "pillars": 0, "hanging": 4,
			"ledge": false, "skylight": false, "side": true, "fall": false}, 0],
]


func _cave_options() -> void:
	var row := HFlowContainer.new()
	_opts.add_child(row)
	for e: Array in CAVES_READY:
		_button(row, e[0], func() -> void:
			cave.merge(e[1], true)
			cave_sea = int(e[2])
			_set_tool(Tool.BIG_CAVE))
	_pick(_opts, "Water", PackedStringArray(["By its opening", "Sea cave", "Dry"]), cave_sea, func(i: int) -> void: cave_sea = i)
	for e: Array in [["Opening width", "mouth_w", 3.0, 50.0], ["Opening height", "mouth_h", 2.5, 35.0], ["Hall width", "hall_w", 6.0, 110.0],
			["Hall height", "hall_h", 3.0, 50.0], ["Water depth", "depth", 2.0, 12.0]]:
		_slider(_opts, e[0], e[2], e[3], 0.5, cave[e[1]], func(v: float) -> void: cave[e[1]] = v, "m")
	_slider(_opts, "Rough", 0.0, 1.0, 0.05, cave.rough, func(v: float) -> void: cave.rough = v)
	_slider(_opts, "Light inside", 0.0, 1.5, 0.1, cave.light, func(v: float) -> void: cave.light = v)
	_slider(_opts, "Pillars", 0, 12, 1, cave.pillars, func(v: float) -> void: cave.pillars = int(v))
	_slider(_opts, "Hanging rock", 0, 40, 1, cave.hanging, func(v: float) -> void: cave.hanging = int(v))
	for e: Array in [["Beach at the back", "beach"], ["Ledge for a dock", "ledge"], ["Hole in the roof", "skylight"], ["Side tunnel", "side"],
			["Waterfall over the opening", "fall"], ["Raise rock over it if low", "hill"]]:
		_tick_box(e[0], cave[e[1]], func(on: bool) -> void: cave[e[1]] = on)
	_tick_box("Its roof holds, also when holed", cave.get("hold", true), func(on: bool) -> void: cave["hold"] = on)
	_tick_box("A boat in it (sea cave)", cave_boat, func(on: bool) -> void: cave_boat = on)


func _stamp_options() -> void:
	var names := Stamps.all()
	if not stamp_pick in names:
		stamp_pick = ""
	_pick(_opts, "Piece", PackedStringArray(["Keep a new one"] + names), names.find(stamp_pick) + 1, func(i: int) -> void:
		stamp_pick = "" if i == 0 else str(names[i - 1])
		_set_tool(Tool.STAMP))
	if stamp_pick == "":
		var l := _wrapped(_opts)
		l.text = "Click the middle of what to keep. The circle is what it takes."
		return
	_button(_opts, "Turn it (R)", _turn)
	_tick_box("Flipped", stamp_flip, func(on: bool) -> void: stamp_flip = on)
	_tick_box("With its land", stamp_land, func(on: bool) -> void: stamp_land = on)
	_button(_opts, "Forget this piece...", func() -> void:
		var was := stamp_pick
		menu.ask("Delete the piece \"%s\" from your library? What you already put down with it stays." % was, [["Delete it", func() -> void:
			Stamps.drop(was)
			stamp_pick = ""
			_set_tool(Tool.STAMP)], ["Cancel", func() -> void: pass]]))


## The sizes the tool in hand comes in, metres of half its width.
func _sizes() -> Array:
	if tool in [Tool.CARVE, Tool.FILL]:
		return BALLS
	if tool == Tool.STAMP:
		return RADII.slice(1, 9)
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
	_looks = {}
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
	_sites = Sites.near(menu.s, d, c, ceili(maxi(r.size.x, r.size.y) * 0.5))
	if _towns.any(func(t: Dictionary) -> bool: return not _stands.has(t.key)) \
			or _sites_to_look().any(func(t: Dictionary) -> bool: return not _looks.has(_site_key(t))):
		_settle()


func _site_key(t: Dictionary) -> String:
	return "%s|%s" % [t.kind, t.key]


## Those looked at over the designed ground: the nearest, not a whole country's.
func _sites_to_look() -> Array:
	var c := Vector2(map.centre)
	var out := _sites.duplicate()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Vector2(a.x, a.z).distance_squared_to(c) < Vector2(b.x, b.z).distance_squared_to(c))
	return out.slice(0, 40)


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
	var sites := _sites_to_look().duplicate(true)
	var out: Array = [[], {}, {}]
	_settle_out = out
	_settle_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = Checks.settle(w, trails)
		for t: Dictionary in towns:
			out[1][t.key] = Checks.plots_standing(w, t, sea)
		for t: Dictionary in sites:
			out[2]["%s|%s" % [t.kind, t.key]] = Sites.look(t, sea, Checks.ground_of(w, t.kind)), true, "designer checks")


func settled() -> bool:
	return _settle_task == -1 and _find_task == -1 and _route_task == -1 and _route_jobs.is_empty() and not map.busy() and not view.busy()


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
	if _find_task != -1 and WorkerThreadPool.is_task_completed(_find_task):
		WorkerThreadPool.wait_for_task_completion(_find_task)
		_find_task = -1
		_problems = _find_out[0]
		_show_problems()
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
	_looks = _settle_out[2]
	if _site_new and str(_sel.get("what", "")) == "site":
		_site_new = false
		var l: Dictionary = _looks.get("%s|%s" % [_sel.kind, _sel.key], {})
		if not l.is_empty():
			var turned := ""
			for e: Dictionary in d[_sel.kind].extra:
				if "x%s" % str(e.id) == str(_sel.key):
					if bool(e.get("fixed", false)) and int(e.f) != int(l.f):
						turned = " (It cannot face the other way here.)"
					# As it is drawn is how the world lays it.
					e["f"] = int(l.f)
					e["fixed"] = true
			var meets := ""
			for key: String in _looks:
				if key != "%s|%s" % [_sel.kind, _sel.key] and bool(_looks[key].ok) and Checks._boxes_meet(l.boxes, _looks[key].boxes):
					meets = " But it runs into another one: move it."
			say("%s: it will stand here.%s%s" % [Sites.NAMES[_sel.kind], turned, meets] if bool(l.ok)
					else "It cannot be built here: %s. Find problems can flatten the ground for it." % l.why)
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
			if int(p.get("bridges", 0)) > 0:
				line += ", %d bridge%s" % [int(p.bridges), "" if int(p.bridges) == 1 else "s"]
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


func _site_at(at: Vector2i) -> Dictionary:
	var best := {}
	var bd := maxf(map.scale_studs * 12.0, 24.0)
	for t: Dictionary in _sites:
		var e := Vector2(t.x, t.z).distance_to(Vector2(at))
		for r: Rect2i in _looks.get(_site_key(t), {}).get("rects", []):
			if r.has_point(at):
				e = minf(e, 1.0)
		if e < bd:
			bd = e
			best = t
	return best


## The chosen temple or dungeon as one of the design's own, changed by `with`: as
## a town (_own_town), a new one each time, for a built one is not changed in place.
func _change_site(with: Dictionary) -> void:
	if str(_sel.get("what", "")) != "site":
		say("Choose one first: click it.")
		return
	for t: Dictionary in _sites:
		if t.kind == _sel.kind and str(t.key) == str(_sel.key):
			push_undo()
			var e := {"id": randi() & 0x3FFFFFFF, "x": int(t.x), "z": int(t.z), "f": int(t.f), "seed": int(t.seed), "fixed": bool(t.get("fixed", false))}
			e.merge(with, true)
			_drop_site(t.kind, str(t.key))
			_add_site(t.kind, e)
			return


func _add_site(kind: String, e: Dictionary) -> void:
	d[kind].extra.append(e)
	_sel = {"what": "site", "kind": kind, "key": "x%s" % str(e.id)}
	_site_new = true
	changed()


func _drop_site(kind: String, key: String) -> void:
	if key.begins_with("x"):
		d[kind].extra = d[kind].extra.filter(func(e: Dictionary) -> bool: return "x%s" % str(e.id) != key)
	else:
		d[kind].off[key] = true


func _on_press(at: Vector2i, twice: bool) -> void:
	if tool in EXACT:
		_click(Vector3(at.x, _top_y(at.x, at.y), at.y), false, twice)
		return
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
		Tool.SITE:
			var t := _site_at(at)
			_sel_from = Vector3(at.x, 0.0, at.y)
			_sel_to = _sel_from
			if not t.is_empty():
				_sel = {"what": "site", "kind": t.kind, "key": str(t.key)}
				site_kind = t.kind
				var l: Dictionary = _looks.get(_site_key(t), {"ok": true})
				say("%s chosen. Drag to move it, R turns it." % Sites.NAMES[t.kind] if bool(l.ok) else "%s: not built, %s." % [Sites.NAMES[t.kind], l.why])
				map.queue_redraw()
			elif not bool(menu.s.get(site_kind, false)):
				say("%s are off in this world: turn them on first (left)." % site_kind.capitalize())
			else:
				push_undo()
				_add_site(site_kind, {"id": randi() & 0x3FFFFFFF, "x": at.x, "z": at.y, "f": randi() % 4, "seed": randi() % 100000, "fixed": false})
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
	elif not _sel.is_empty() and tool in [Tool.MOVE, Tool.SITE]:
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
	elif not _sel.is_empty() and tool in [Tool.MOVE, Tool.SITE]:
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
	for k in ["springs", "boats"]:
		d[k] = d[k].filter(func(b: Dictionary) -> bool: return Vector2(b.x, b.z).distance_to(c) > r)
	for e in [["rivers", 2], ["trails", 2], ["tunnels", 3], ["spans", 3]]:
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
	if tool in EXACT:
		_click(hit.at, true, twice)
		return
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
	_cursor = hit.at if not hit.is_empty() else Vector3.INF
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
	n += d.spans.size()
	d.spans = d.spans.filter(func(t: Dictionary) -> bool: return _dig_dist(t, at) > r + float(t.width) * 0.5)
	var gone: bool = d.tunnels.size() + d.spans.size() != n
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
	for i in d.boats.size():
		if Vector2(d.boats[i].x, d.boats[i].z).distance_to(flat) * 0.35 < slack + BoatBuild.size_of(str(d.boats[i].get("model", ""))).x * 0.5:
			_sel = {"what": "boat", "i": i}
	for i in d.spans.size():
		var far := _dig_dist(d.spans[i], at, true) - float(d.spans[i].width) * 0.5
		if far < slack and far < best and _sel.get("what", "") != "boat":
			best = far
			_sel = {"what": "span", "i": i}
	# What was put down together is one thing.
	if not _sel.is_empty():
		var e: Dictionary = d[{"dig": "tunnels", "span": "spans", "boat": "boats"}[_sel.what]][_sel.i]
		if e.has("g") and _sel.what != "boat":
			_sel = {"what": "group", "g": int(e.g)}
	if _sel.is_empty() and not town.is_empty():
		_sel = {"what": "town", "key": str(town.key)}
		_pick_town = str(town.key)
	if _sel.is_empty():
		var site := _site_at(Vector2i(flat))
		if not site.is_empty():
			_sel = {"what": "site", "kind": site.kind, "key": str(site.key)}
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
			else "%s chosen: drag it, R turns it, Delete removes it." % _sel_name())
	_redraw_lines()


func _sel_name() -> String:
	match str(_sel.get("what", "")):
		"dig":
			return {"carve": "A carved place", "fill": "A filled place", "biome": "A cave biome", "tunnel": "A tunnel", "room": "A hall"}[
					str(d.tunnels[_sel.i].get("op", "tunnel"))]
		"town":
			return Checks.town_name(_sel.key)
		"site":
			return "The %s" % str(Sites.NAMES[_sel.kind]).to_lower()
		"river":
			return "A river"
		"span":
			return "A bridge"
		"boat":
			return "A small boat" if str(d.boats[_sel.i].get("model", "")) == "small" else "A boat"
		"group":
			for e: Dictionary in _sel_lists().tunnels + _sel_lists().spans:
				if e.has("called"):
					return str(e.called)
			return "A cave"
		"shape":
			return {"raise": "A hill", "flatten": "A flat", "biome": "A biome", "caves": "A cave amount", "cave_biome": "A cave biome",
					"no_river": "A place without rivers"}[str(d.features[_sel.i].kind)]
	return ""


func _drop_sel() -> void:
	var by := _sel_to - _sel_from
	if Vector3(by.x * 0.35, by.y, by.z * 0.35).length() < 0.5:
		return   # chosen, not dragged
	match str(_sel.what):
		"dig", "group", "span", "boat", "river", "shape":
			push_undo()
			_shift_sel(Vector2(by.x, by.z), 0, by.y)
		"town":
			_pick_town = str(_sel.key)
			for t: Dictionary in _towns:
				if str(t.key) == _pick_town:
					_move_town(Vector2i(t.mid) + Vector2i(int(by.x), int(by.z)))
					break
			_sel = {}
		"site":
			for t: Dictionary in _sites:
				if t.kind == _sel.kind and str(t.key) == str(_sel.key):
					_change_site({"x": int(t.x) + int(by.x), "z": int(t.z) + int(by.z)})
					break
	_sel_from = _sel_to


## The entries chosen, by list (the design's own, not copies).
func _sel_lists() -> Dictionary:
	var out := {}
	for k: String in THINGS:
		out[k] = []
	match str(_sel.get("what", "")):
		"group":
			for k: String in THINGS:
				out[k] = d[k].filter(func(e: Dictionary) -> bool: return int(e.get("g", -1)) == int(_sel.g))
		"dig":
			out.tunnels = [d.tunnels[_sel.i]]
		"span":
			out.spans = [d.spans[_sel.i]]
		"boat":
			out.boats = [d.boats[_sel.i]]
		"river":
			out.rivers = [d.rivers[_sel.i]]
		"shape":
			out.features = [d.features[_sel.i]]
	return out


## The chosen thing moved, turned by quarters about its middle, and up. What
## has to keep to the water or the ground does: a sea cave stays at the sea's
## level, a bridge goes to the ground at its new ends.
func _shift_sel(by: Vector2, turns: int, dy: float) -> void:
	var l := _sel_lists()
	var m := _sel_mid()
	var from := Vector2(m.x, m.z)
	var was := _top_y(m.x, m.z)
	if (l.tunnels as Array).any(func(t: Dictionary) -> bool: return bool(t.get("sea", false))):
		dy = 0.0
	elif str(_sel.what) == "group" and dy == 0.0 and by != Vector2.ZERO:
		dy = _top_y(m.x + by.x, m.z + by.y) - was
	Shapes.place(l, from, from + by, turns, false, dy)
	if str(_sel.what) == "span" and not bool(l.spans[0].get("inside", false)):
		_seat(l.spans[0])
	changed()
	_float_boats(l.boats)


## Boats moved or put down: on the water where they are now.
func _float_boats(boats: Array) -> void:
	for b: Dictionary in boats:
		var w := Shapes.float_boat(pv, menu.s.gen, b)
		if str(w.text) != "":
			say(w.text)
	if not boats.is_empty():
		changed()


## A bridge's two ends on the ground under them.
func _seat(t: Dictionary) -> void:
	for e in [0, 3]:
		t.pts[e + 2] = _top_y(t.pts[e], t.pts[e + 1]) - 0.21


## R: the chosen thing, or the piece in hand, a quarter round.
func _turn() -> void:
	if tool == Tool.STAMP:
		stamp_turn = (stamp_turn + 1) % 4
		say("Turned %d degrees." % (stamp_turn * 90))
		_redraw_lines()
	elif tool == Tool.BOAT:
		boat_yaw = fposmod(boat_yaw + 45.0, 360.0)
		_set_tool(Tool.BOAT)
	elif str(_sel.get("what", "")) == "site":
		var f := int(_looks.get("%s|%s" % [_sel.kind, _sel.key], {}).get("f", 0))
		_change_site({"f": Shapes.QUARTER[f], "fixed": true})
	elif not _sel.is_empty() and str(_sel.what) != "town":
		push_undo()
		_shift_sel(Vector2.ZERO, 1, 0.0)


func _delete_sel() -> void:
	if _sel.is_empty():
		say("Choose something first: click it.")
		return
	match str(_sel.what):
		"dig", "group", "span", "boat", "river", "shape":
			push_undo()
			var l := _sel_lists()
			for k: String in THINGS:
				for e: Dictionary in l[k]:
					d[k].remove_at(d[k].find_custom(func(o: Dictionary) -> bool: return is_same(o, e)))
			changed()
		"town":
			_pick_town = str(_sel.key)
			_change_town("off")
		"site":
			push_undo()
			_drop_site(_sel.kind, str(_sel.key))
			changed()
	_sel = {}


func _finish_line() -> void:
	if _line.size() < 2:
		say("It needs two points at least.")
		return
	if tool == Tool.OVERHANG:
		var foot := _line.map(func(p: Array) -> Vector3: return Vector3(p[0], p[2], p[1]))
		_line = []
		_put_down(Shapes.overhang(foot, over_deep, over_high, 0.5), "An overhang")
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
		var dig := {"op": "tunnel", "pts": pts, "r": tunnel_r}
		if wild > 0.0:
			dig.pts = []
			for i in _line.size() - 1:
				var a: Array = _line[i]
				var b: Array = _line[i + 1]
				dig.pts.append_array(Shapes.winding(Vector3(a[0], a[2], a[1]), Vector3(b[0], b[2], b[1]), tunnel_r, wild, randi()).pts)
		d.tunnels.append(dig)
		_line = []
		_dug(d.tunnels.back())
		_redraw_lines()
		say("Tunnel dug.")
		return
	_line = []
	changed()


# ---------------------------------------------------------------------------
# Big shapes, bridges, boats, stamps

## Entries put into the design together: one thing to Move, turn and Delete.
func _put_down(lists: Dictionary, called: String, undoable := true) -> int:
	if undoable:
		push_undo()
	var g := randi() & 0x3FFFFFFF
	var first := true
	for k: String in THINGS:
		for e: Dictionary in lists.get(k, []):
			e["g"] = g
			if first:
				e["called"] = called
				first = false
			d[k].append(e)
	changed()
	return g


## The floor (or ground) nearest a place pointed at in 3D, whose cells are
## coarse: metres up.
func _floor_near(at: Vector3) -> float:
	var x := floori(at.x)
	var z := floori(at.z)
	var g := _top_y(x, z)
	var slack := maxf(2.5, 0.42 * float(view._step_b) * 1.5)
	if absf(at.y - g) < slack:
		return g
	var n := ceili(slack / 0.42) * 2 + 2
	var top := floori(at.y / 0.42) + ceili(slack / 0.42) + 1
	var c := pv.block(x, z, 1, 1, top, 1, n, 0, 1)
	var best := at.y
	var off := 1e9
	for i in range(1, n):
		var open: bool = c[i * 4 - 1] >= 16 or c[i * 4 - 1] in [0, 4, 5]
		var rock: bool = c[i * 4 + 3] < 16 and not c[i * 4 + 3] in [0, 4, 5]
		var y := (top - i + 1) * 0.42
		if open and rock and absf(y - at.y) < off:
			off = absf(y - at.y)
			best = y
	return best


## A click for the tools that want the exact place (studs, metres up).
func _click(at: Vector3, deep: bool, twice: bool) -> void:
	var stud := Vector2i(floori(at.x), floori(at.z))
	match tool:
		Tool.WALK:
			_walk_there(at)
		Tool.SHAPE:
			var y := _floor_near(at) if deep else at.y
			_drop_shape(Vector3(at.x, y, at.z), deep)
		Tool.BOAT:
			push_undo()
			var b := {"x": stud.x, "z": stud.y, "yaw": deg_to_rad(boat_yaw)}
			if boat_model != "":
				b["model"] = boat_model
			var w := Shapes.float_boat(pv, menu.s.gen, b)
			d.boats.append(b)
			changed()
			var called := "A small boat" if boat_model == "small" else "A boat"
			say(w.text if not bool(w.berth) else "%s lies here, but it cannot get out to the open sea." % called if not bool(w.ok)
					else "%s lies here." % called if bool(w.sea) else "%s lies here, %.0f m over the sea%s." % [called, float(w.y) - Shapes.sea_m(menu.s.gen),
					"" if is_equal_approx(fposmod(float(b.yaw), TAU), fposmod(deg_to_rad(boat_yaw), TAU)) else ", turned along the water"])
		Tool.STAMP:
			if stamp_pick == "":
				_ask_name(stud)
			else:
				_stamp_down(stud)
		Tool.OVERHANG:
			if twice and _line.size() > 1:
				_finish_line()
				return
			_line.append([stud.x, stud.y, (_floor_near(at) if deep else at.y) + 0.1])
			_redraw_lines()
		_:   # two clicks: the big cave, the arch, the bridge
			if twice and _line.size() == 1:
				return   # the first click's own second half
			_line.append([stud.x, stud.y, _floor_near(at) if deep else at.y])
			if _line.size() < 2:
				say({Tool.BIG_CAVE: "The opening. Now click the middle of its hall.", Tool.ARCH: "One side. Now click the other.",
						Tool.BRIDGE: "One end. Now click the other."}[tool])
				_redraw_lines()
				return
			var a := Vector3(_line[0][0], _line[0][2], _line[0][1])
			var b := Vector3(_line[1][0], _line[1][2], _line[1][1])
			_line = []
			if Vector2(a.x - b.x, a.z - b.z).length() < 8.0:
				say("The two places are the same. Start again.")
				_redraw_lines()
				return
			match tool:
				Tool.BIG_CAVE:
					big_cave(Vector2i(int(a.x), int(a.z)), Vector2i(int(b.x), int(b.z)))
				Tool.ARCH:
					_put_down(Shapes.arch(pv, menu.s.gen, Vector2i(int(a.x), int(a.z)), Vector2i(int(b.x), int(b.z)), arch_wide, arch_high, 0.6), "An arch")
					say("An arch cut through.")
				Tool.BRIDGE:
					put_bridge(a, b)


func big_cave(mouth: Vector2i, inside: Vector2i) -> void:
	var o := cave.duplicate()
	var low := float(pv.column(mouth.x, mouth.y).height_m)
	o["sea"] = cave_sea == 1 or (cave_sea == 0 and low < 1.6 and bool(menu.s.gen.get("water", true)))
	if o.sea and low > 6.0:
		say("A sea cave's opening goes at the water's edge: click where the land meets the sea.")
		_redraw_lines()
		return
	var l := Shapes.big_cave(pv, menu.s.gen, mouth, inside, o, randi())
	if o.sea and cave_boat:
		var to := Vector2(inside - mouth).normalized()
		var at := Vector2(inside) - to * (float(o.hall_w) * 0.2 / 0.35)
		l["boats"] = [{"x": roundi(at.x), "z": roundi(at.y), "yaw": atan2(to.y, -to.x)}]
	var g := _put_down(l, "A sea cave" if o.sea else "A big cave")
	if bool(o.fall):
		var y := (Shapes.sea_m(menu.s.gen) if o.sea else _top_y(mouth.x, mouth.y)) + float(o.mouth_h)
		var f := Shapes.fall_over(pv, menu.s.gen, mouth, inside, y)
		if not f.is_empty():
			f["g"] = g
			d.springs.append(f)
			changed()
	var t := "A %s, %.0f m across" % ["sea cave" if o.sea else "cave", float(o.hall_w)]
	if not (l.features as Array).is_empty():
		t += ", with rock raised over it"
	if o.sea:
		var w := pv.boat_way(inside.x, inside.y, Shapes.BOAT_WIDTH, Shapes.BOAT_HIGH, Shapes.BOAT_DEEP)
		t += ". A boat gets in from the sea." if bool(w.ok) else ". A boat does not get in: make the opening wider or higher, or the water deeper."
	say(t)


func put_bridge(a: Vector3, b: Vector3) -> void:
	var kind: String = BRIDGES[int(bridge.kind)][1]
	var inside := absf(a.y - _top_y(a.x, a.z)) > 2.0 or absf(b.y - _top_y(b.x, b.z)) > 2.0
	var l := Shapes.bridge(kind, a - Vector3(0, 0.21, 0), b - Vector3(0, 0.21, 0), bridge, randi())
	if inside:
		l.spans[0]["inside"] = true
	_put_down(l, "A bridge")
	say("A %s bridge, %.0f m long." % [str(BRIDGES[int(bridge.kind)][0]).to_lower(), Vector2(a.x - b.x, a.z - b.z).length() * 0.35])


func _drop_shape(at: Vector3, deep: bool) -> void:
	var sd := randi()
	var l := {}
	match shape_kind:
		0:
			var r := shape_wide * 0.5
			var h := clampf(shape_wide * 0.42, 3.0, 30.0)
			var y := at.y if deep else at.y - shape_deep
			var a := randf() * TAU
			var e := Vector3(cos(a), 0, sin(a)) * (r * 0.3 / 0.35)
			var c := Vector3(at.x, y, at.z)
			l = {"tunnels": [Shapes.room([c - e, c + e], [r * 0.85, r * 0.8], [h, h * 0.9], {"rough": 0.9, "light": cave.light})]}
		1:
			l = Shapes.shaft(at, shape_deep, tunnel_r)
		2:
			l = Shapes.spiral(at, shape_deep, tunnel_r, sd)
		_:
			l = Shapes.network(pv, at if deep else at - Vector3(0, shape_deep, 0), shape_wide, tunnel_r, sd)
	_put_down(l, ["A hall", "A shaft", "A spiral ramp", "A cave network"][shape_kind])
	say("%s dug." % ["A hall", "A shaft", "A spiral ramp", "A cave network"][shape_kind])


func _ask_name(at: Vector2i) -> void:
	var box := LineEdit.new()
	box.text = "Piece %d" % (Stamps.all().size() + 1)
	box.select_all_on_focus = true
	menu.ask("Keep this piece, %s across, as:" % _length(radius * 2.0), [["Keep it", func() -> void: keep_stamp(at, box.text)],
			["Cancel", func() -> void: pass]], box)


func keep_stamp(at: Vector2i, called: String) -> void:
	called = called.strip_edges()
	if called == "":
		called = "Piece"
	var p := Stamps.take(pv, menu.s.gen, d, at, radius, _towns, called, _sites, _looks)
	if not Stamps.keep(p):
		say("It could not be written to %s" % Stamps.path(called))
		return
	stamp_pick = called.validate_filename()
	_set_tool(Tool.STAMP)
	say("Kept. Click where to put it down.")


func _stamp_down(at: Vector2i) -> void:
	var p := Stamps.read(stamp_pick)
	if p.is_empty():
		say("That piece cannot be read.")
		return
	push_undo()
	var out := Stamps.put(pv, menu.s.gen, p, at, stamp_turn, stamp_flip, stamp_land)
	if stamp_land:
		pv.stamp(p.land, at.x, at.y, stamp_turn, stamp_flip, float(out.dy))
	for t: Dictionary in out.lists.towns:
		if bool(menu.s.get("towns", false)):
			_add_town(Vector2i(int(t.mid[0]), int(t.mid[1])), int(t.n), int(t.seed), int(t.floors))
	for kind: String in Sites.KINDS:
		for t: Dictionary in out.lists.get(kind, []) if bool(menu.s.get(kind, false)) else []:
			d[kind].extra.append({"id": randi() & 0x3FFFFFFF, "x": int(t.x), "z": int(t.z), "f": int(t.f), "seed": int(t.seed), "fixed": true})
	d.trails.append_array(out.lists.trails)
	_put_down(out.lists, stamp_pick, false)
	_float_boats(out.lists.get("boats", []))
	say("%s put down." % stamp_pick)


# ---------------------------------------------------------------------------
# Walk here, and back

func _walk_there(at: Vector3) -> void:
	var to := Vector3(at.x * 0.35, at.y + 0.1, at.z * 0.35)
	if absf(at.y - _top_y(at.x, at.z)) < 2.0:
		to.y = _top_y(at.x, at.z) + 0.1
	var back := {"centre": map.centre, "scale": map.scale_studs, "mode": map.mode, "box": view.centre, "step": view.step,
			"pinned": _box_pinned, "step_set": _step_set, "layout": _layout, "view": view.looks()}
	var h = menu.host
	menu.after_make = func() -> void: h.walk_here(to, back)
	if menu.unapplied():
		h._walk_to = to
		say("Making the world ...")
	menu.apply()


func look_back(b: Dictionary) -> void:
	map.centre = b.centre
	map.scale_studs = float(b.scale)
	_set_mode(int(b.mode))
	_box_pinned = bool(b.pinned)
	_step_set = bool(b.step_set)
	view.centre = b.box
	view.step = int(b.step)
	_area_pick.select(clampi(roundi(log(view.step) / log(2.0)) - 1, 0, 4))
	view.look_as(b.view)
	_top_slider.set_value_no_signal(view._cut_m)
	set_layout(int(b.layout))
	_forget_sites()


# ---------------------------------------------------------------------------
# Problems

func find_problems() -> void:
	if _find_task != -1:
		return
	say("Looking for problems ...")
	var w := pv
	var up := _standing()
	var s := {"d": d.duplicate(true), "sea": _sea_plate(), "looks": _looks.duplicate(true), "gen": menu.s.gen.duplicate(true), "profiles": _profiles.duplicate(true), "towns": up.duplicate(true),
			"gone": _towns.filter(func(t: Dictionary) -> bool: return not t in up).duplicate(true)}
	var out: Array = [[]]
	_find_out = out
	_find_task = WorkerThreadPool.add_task(func() -> void: out[0] = Checks.problems(w, s), false, "designer: problems")


func _show_problems() -> void:
	for c in _problem_box.get_children():
		c.queue_free()
	if _problems.is_empty():
		say("No problems found.")
		return
	say("%d problem%s found (left)." % [_problems.size(), "" if _problems.size() == 1 else "s"])
	var head := Label.new()
	head.text = "Problems"
	head.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
	_problem_box.add_child(head)
	for p: Dictionary in _problems.slice(0, 12):
		var l := _wrapped(_problem_box)
		l.text = str(p.text)
		var row := HBoxContainer.new()
		_problem_box.add_child(row)
		_button(row, "Show", go_to.bind(p.at))
		if str(p.fix) != "":
			_button(row, "Fix", fix.bind(p))
	if _problems.size() > 12:
		_wrapped(_problem_box).text = "... and %d more." % (_problems.size() - 12)


func go_to(at: Vector3) -> void:
	map.centre = Vector2i(int(at.x), int(at.z))
	map.scale_studs = minf(map.scale_studs, 2.0)
	_box_pinned = true
	view.centre = map.centre
	_look_for_sites()
	map.refresh()
	_look_again()


## What can be done about a problem, done; then they are looked for again.
func fix(p: Dictionary) -> void:
	push_undo()
	match str(p.fix):
		"route":
			var t: Dictionary = d.trails[p.i]
			var a := _end_of(t, "from", "-", "-", Vector2i.ZERO, 1)
			var b := _end_of(t, "to", "-", "-", Vector2i.ZERO, 1)
			d.trails.remove_at(p.i)
			if trail_bridges == 0:
				trail_bridges = 2
			trail_reach = maxf(trail_reach, 90.0)
			changed()
			route([[a, b]], false)
		"join":
			join_towns()
		"ramp":
			var t: Dictionary = d.tunnels[p.i]
			var r := clampf(float(t.r), 1.6, 2.6)
			var at := Vector3(t.pts[0], float(t.pts[2]) + (r * 0.75 if str(t.get("op", "")) == "room" else -float(t.r) + r * 0.8), t.pts[1])
			var way := Shapes.ramp(pv, at, float(t.r) if str(t.get("op", "tunnel")) != "tunnel" else 0.0, r, randi())
			if way.is_empty():
				_undo.pop_back()
				say("No open ground within 200 m to come out at.")
				return
			if t.has("g"):
				way["g"] = t.g
			d.tunnels.append(way)
		"level":
			d.features.append_array(p.flat)
		"thicken":
			var t: Dictionary = d.tunnels[p.i]
			var c := Vector2(p.at.x, p.at.z)
			var r := float(t.r)
			var hill := {"kind": "raise", "x": roundi(c.x), "z": roundi(c.y), "r": r * 1.9, "soft": 0.6, "amount": maxf(3.0, r * 0.4), "rough": 0.0}
			if t.has("g"):
				hill["g"] = t.g
			d.features.append(hill)
		"float":
			Shapes.float_boat(pv, menu.s.gen, d.boats[p.i])
		"ends":
			_seat(d.spans[p.i])
		"flat":
			var t: Dictionary = d.spans[p.i]
			var m := Vector2(float(t.pts[3]) - float(t.pts[0]), float(t.pts[4]) - float(t.pts[1])).length() * 0.35
			t.rise = clampf(float(t.rise), -m * 0.08, m * 0.08)
			var gap := float(t.pts[5]) - float(t.pts[2])
			if absf(gap) > m * 0.4:
				t.pts[5] = float(t.pts[2]) + signf(gap) * m * 0.4
		"rise":
			var t: Dictionary = d.spans[p.i]
			t.rise = float(t.rise) + float(p.by) + 0.5
	if not str(p.fix) in ["route", "join"]:
		changed()
	find_problems()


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
	var over := trail_reach if trail_bridges > 0 else 0.0
	var out: Array = [{}, j]
	_route_out = out
	_route_task = WorkerThreadPool.add_task(func() -> void:
		out[0] = w.route(a.at, int(a.r), b.at, int(b.r), shut, over), true, "designer trail")


func _routed() -> void:
	var r: Dictionary = _route_out[0]
	var j: Array = _route_out[1]
	if (r.pts as PackedInt32Array).size() >= 4:
		d.trails.append({"pts": Array(r.pts), "h": [], "width": trail_width, "from": j[0].key, "to": j[1].key,
				"stopped": not bool(r.ok), "why": str(r.get("why", "")), "bridges": Array(r.get("bridges", PackedInt32Array())),
				"style": BRIDGES[maxi(trail_bridges - 1, 0)][1], "clear": 1.5, "gap": float(bridge.gap)})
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
	for b: Dictionary in d.boats:
		var m := BoatBuild.of(str(b.get("model", "")))
		var tall := 5 if int(m.length) > 20 else 3
		var s := Vector3(int(m.length), tall, int(m.beam)) if absf(cos(float(b.yaw))) > 0.7 else Vector3(int(m.beam), tall, int(m.length))
		view.boxes.append(AABB(Vector3(b.x, floorf(_boat_y(b) / 0.42), b.z) - Vector3(s.x * 0.5, 0, s.z * 0.5), s))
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
		var op := str(l.get("op", "tunnel"))
		if op == "fill" and l.has("g"):
			continue   # a cave's pillars and hanging rock
		_draw_line(m, l.pts, 3, Color(0.9, 0.55, 1.0), 2.0)
		if op == "room":
			for i in range(0, l.pts.size() - 2, 3):
				m.draw_arc(px.call(l.pts[i], l.pts[i + 1]), float(l.rs[floori(i / 3.0)]) / 0.35 * k, 0, TAU, 32,
						Color(0.4, 0.75, 1.0, 0.6) if bool(l.get("sea", false)) else Color(0.9, 0.55, 1.0, 0.5), 1.5)
	for l: Dictionary in d.spans:
		_draw_line(m, l.pts, 3, Color(0.95, 0.92, 0.8), maxf(3.0, float(l.width) / 0.35 * k))
	for s: Dictionary in d.springs:
		m.draw_circle(px.call(s.x, s.z), 3.5, Color(0.3, 0.8, 1.0))
	for b: Dictionary in d.boats:
		_draw_boat(m, px.call(b.x, b.z), float(b.yaw), k, str(b.get("model", "")))
	if map.mouse.x >= 0.0 and tool == Tool.BOAT:
		_draw_boat(m, map.mouse, deg_to_rad(boat_yaw), k, boat_model)
	for i in d.trails.size():
		_draw_line(m, d.trails[i].pts, 2, Color(1.0, 0.82, 0.35), 3.0)
		for b: int in d.trails[i].get("bridges", []):
			if b * 2 + 3 < d.trails[i].pts.size():
				_draw_line(m, d.trails[i].pts.slice(b * 2, b * 2 + 4), 2, Color(0.95, 0.92, 0.8), 5.0)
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
		var l: Dictionary = _looks.get(_site_key(t), {"ok": true})
		var col: Color = Sites.COLOURS[t.kind] if bool(l.ok) else Color(0.55, 0.55, 0.58)
		var by := Vector2.ZERO
		if str(_sel.get("what", "")) == "site" and _sel.kind == t.kind and str(_sel.key) == str(t.key):
			by = Vector2(_sel_to.x - _sel_from.x, _sel_to.z - _sel_from.z) * k
		if map.scale_studs < 5.0:
			var rects: Array = l.get("rects", [])
			for i in rects.size():
				var box := Rect2((px.call(rects[i].position.x, rects[i].position.y) as Vector2) + by, Vector2(rects[i].size) * k)
				m.draw_rect(box, Color(col, 0.55 if i == 0 else 0.18))
				m.draw_rect(box, col, false, 1.5)
		var c: Vector2 = (px.call(t.x, t.z) as Vector2) + by
		m.draw_circle(c, 4.0, col)
		if map.scale_studs < 16.0:
			m.draw_string(get_theme_default_font(), c + Vector2(8, 4), Sites.NAMES[t.kind], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)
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


## The top of the water a boat of the design's lies on, metres.
func _boat_y(b: Dictionary) -> float:
	return float(b.get("y", Shapes.sea_m(menu.s.gen)))


func _draw_boat(m: Control, c: Vector2, yaw: float, k: float, model := "") -> void:
	var f := Vector2(cos(yaw), -sin(yaw)) * (maxf(8.5 * k, 5.0) if model == "small" else maxf(20.0 * k, 7.0))
	var s := Vector2(-f.y, f.x) * 0.35
	var pts := PackedVector2Array([c + f, c + f * 0.3 + s, c - f + s, c - f - s, c + f * 0.3 - s, c + f])
	m.draw_colored_polygon(pts.slice(0, 5), Color(0.75, 0.45, 0.25))
	m.draw_polyline(pts, Color.WHITE, 1.5)


## The middle of what Move chose (studs, metres up), and its half width.
func _sel_mid() -> Vector3:
	match str(_sel.get("what", "")):
		"dig":
			var p: Array = d.tunnels[_sel.i].pts
			var sum := Vector3.ZERO
			for i in range(0, p.size() - 2, 3):
				sum += Vector3(p[i], p[i + 2], p[i + 1])
			return sum / (p.size() / 3.0)
		"group", "span", "boat":
			var sum := Vector3.ZERO
			var n := 0
			var l := _sel_lists()
			for t: Dictionary in l.tunnels + l.spans:
				for i in range(0, t.pts.size() - 2, 3):
					sum += Vector3(t.pts[i], t.pts[i + 2], t.pts[i + 1])
					n += 1
			for b: Dictionary in l.boats if n == 0 else []:
				sum += Vector3(b.x, _boat_y(b), b.z)
				n += 1
			return sum / maxf(n, 1.0)
		"river":
			return Vector3(d.rivers[_sel.i].pts[0], _top_y(d.rivers[_sel.i].pts[0], d.rivers[_sel.i].pts[1]), d.rivers[_sel.i].pts[1])
		"shape":
			var f: Dictionary = d.features[_sel.i]
			return Vector3(f.x, _top_y(f.x, f.z), f.z)
		"site":
			for t: Dictionary in _sites:
				if t.kind == _sel.kind and str(t.key) == str(_sel.key):
					return Vector3(t.x, _top_y(t.x, t.z), t.z)
		"town":
			for t: Dictionary in _towns:
				if str(t.key) == str(_sel.key):
					return Vector3(t.mid.x, _top_y(t.mid.x, t.mid.y), t.mid.y)
	return _sel_from


func _sel_r() -> float:
	match str(_sel.get("what", "")):
		"dig":
			return float(d.tunnels[_sel.i].r)
		"group", "span":
			var m := _sel_mid()
			var far := 4.0
			var l := _sel_lists()
			for t: Dictionary in l.tunnels + l.spans:
				for i in range(0, t.pts.size() - 2, 3):
					far = maxf(far, Vector2(float(t.pts[i]) - m.x, float(t.pts[i + 1]) - m.z).length() * 0.35)
			return far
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
	for t: Dictionary in _sites:
		if not view.area().has_point(Vector2i(int(t.x), int(t.z))):
			continue
		var l: Dictionary = _looks.get(_site_key(t), {})
		var col: Color = Sites.COLOURS[t.kind] if bool(l.get("ok", true)) else Color(0.55, 0.55, 0.58)
		m.draw_string(font, view.to_screen(Vector3(t.x, _top_y(t.x, t.z) + 6.0, t.z)), Sites.NAMES[t.kind], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col)
		for r: Rect2i in l.get("rects", []):
			var pts := PackedVector2Array()
			for e in [Vector2i.ZERO, Vector2i(r.size.x, 0), r.size, Vector2i(0, r.size.y), Vector2i.ZERO]:
				pts.append(view.to_screen(Vector3(r.position.x + e.x, float(l.deep), r.position.y + e.y)))
			m.draw_polyline(pts, col, 1.5)
	if not _sel.is_empty():
		var at := _sel_mid() + (_sel_to - _sel_from)
		m.draw_arc(view.to_screen(at), maxf(_sel_r() * view.px_m(), 10.0), 0, TAU, 48, Color.WHITE, 2.5)
	if tool == Tool.BRIDGE and _line.size() == 1 and _cursor.is_finite():
		m.draw_dashed_line(view.to_screen(Vector3(_line[0][0], _line[0][2], _line[0][1])), view.to_screen(_cursor), Color.WHITE, 2.0)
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
	elif k.keycode == KEY_R and (tool in [Tool.STAMP, Tool.BOAT] or not _sel.is_empty()):
		_turn()
	elif k.keycode == KEY_DELETE and not _sel.is_empty():
		_delete_sel()
	elif k.keycode in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT]:
		_resize_brush(-1 if k.keycode == KEY_BRACKETLEFT else 1)
	else:
		return
	get_viewport().set_input_as_handled()


func _exit_tree() -> void:
	var tree := get_tree()
	for id: int in [_settle_task, _route_task, _walk_task, _find_task]:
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
	_find_task = -1
