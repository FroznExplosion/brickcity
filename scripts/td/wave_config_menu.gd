## wave_config_menu.gd — in-game editor for a level's rounds.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## Builds its whole UI in code for the same reason [LaneAuthor] does: the module has to drop
## into a project without dragging a `.tscn`, a theme and a set of node paths that only line up
## in the scene it was authored against.
##
## ─── What you are editing: round → gate → wave → ghost ───────────────────────────────
##
## A ROUND is a night's beat. Inside it, each GATE runs its own chain of WAVES, and a wave is a
## list of GHOSTS with an amount each. So "round 4, north gate, wave 2: four melee and one
## Hangman, arriving once wave 1 is dead" is four nested things, and the menu shows them nested.
##
## The old row said the same thing on ONE line of a dozen spin boxes — count, min, max, cadence
## min, cadence max, delay, spread, then a weight per enemy kind — and reading a wave off it meant
## decoding a strip of numbers with no labels near them. The nesting is the fix: a wave shows the
## handful of numbers that describe the whole wave, and each ghost row shows the numbers that
## describe that ghost.
##
## **Ghosts are ADDED FROM A DROPDOWN, never listed with a zero beside them.** Every kind the host
## offers used to have a permanent spin box on every wave, so a wave with one Hangman in it was a
## row of nine zeroes and a one. Now a wave contains the ghosts a designer put in it, and the
## dropdowns (one per category the host declares — commons and specials here) are how you put one
## in. Two dropdowns rather than one because they are different decisions: commons are the volume
## you tune, specials are placed one at a time.
##
## ─── It edits the resources directly ─────────────────────────────────────────────────
##
## Every widget writes straight into the [WaveSpec] / [SpawnGroup] / [SpawnEntry] it is showing.
## There is no staging copy to keep in sync, and no "apply" step that could disagree with what is
## on screen — [signal applied] means "I am done editing", not "now copy the fields across". The
## editable list is a duplicate of what the game is running, taken in [method open], so cancelling
## is simply not emitting.
##
## Rows are rebuilt wholesale whenever the STRUCTURE changes (a round, wave or ghost added or
## removed) and never for a value edit — a rebuild frees the spin box the player is dragging, so
## live totals are patched in place instead ([method _refresh_totals]).
##
## ─── What it does not know ───────────────────────────────────────────────────────────
##
## Doors come from the graph and enemy ids from [member kind_groups], handed in by the host. So is
## [member entry_options] — the per-ghost settings that are not "how many". This project declares
## one ("what fraction arrive possessing a prop"); the menu renders it, writes it into
## [member SpawnEntry.params], and never learns what possession is.
##
## ─── Three tabs, three questions ─────────────────────────────────────────────────────
##
##   MAP     where the doors are and what they feed. A route is authored by walking around the
##           level clicking, which is the right way to place a lane and the wrong way to reason
##           about a night — "is anything coming through the back" is a question about the whole
##           level at once, and you cannot see the whole level from inside it.
##   ROUNDS  the night as a list: every round, every wave, every gate. The overview.
##   DOOR    one gate across ALL rounds — the transpose of the Rounds tab, and where the nesting
##           above is actually authored. "What does the north door do over the night" is the
##           question a defender asks, and answering it on the Rounds tab means reading one row
##           out of each of six panels.
##
## Both editing tabs build their wave panels with the SAME function against the SAME objects, so
## there is no syncing between them: an amount changed on the door tab is already changed on the
## rounds tab.
class_name WaveConfigMenu
extends Control

## The user finished editing. `rounds` is the edited list, ready to hand to a [TDWaveDirector].
signal applied(rounds: Array[WaveSpec])
## Apply, then start the night immediately.
signal start_requested
signal closed
## A gate was renamed. The menu has already rewired its own groups and the graph; the host still
## has to rebind anything ELSE bound to the old id — a live director's rounds, a placed spawner.
signal door_renamed(old_id: StringName, new_id: StringName)
## An objective was renamed. Same deal, and [TDObjective.lane_node_id] is the binding to fix.
signal objective_renamed(old_id: StringName, new_id: StringName)
## The player set an objective's health. The menu cannot apply this itself — an objective may
## carry the module's plain float OR a host health delegate, and only the host knows which.
signal objective_health_set(id: StringName, max_health: float)
## The rounds were written to `path`. A host that keeps a level manifest, or uploads to a
## workshop, hangs off this rather than polling the file.
signal level_saved(path: String)
## A level was read back. The GRAPH may have changed under everything holding it, so this is the
## host's cue to `TDField.rebind()` and refresh its view — the menu cannot do either, because
## rebinding is about objects and spawners it does not own.
signal level_loaded(path: String)

## Lane node ids of every doorway, from `LaneGraph.doors()`. Only used when there is no graph —
## with one, the live graph is asked, because a gate renamed here has to appear under its new
## name everywhere on the next rebuild.
var door_choices: Array[StringName] = []

## Enemy ids a wave may contain, in CATEGORIES: `[{"label": "Common", "ids": [&"melee", …]}, …]`.
## One "+" dropdown per entry, in this order.
##
## Categories rather than one flat list because the two questions are different — a common is
## volume, a special is a placement — and because a single dropdown of fifteen ids is a menu
## nobody reads to the bottom of. A host with one kind of enemy leaves this empty and gets one
## dropdown built from [member kind_choices].
var kind_groups: Array[Dictionary] = []

## Every id the host offers, flat. The fallback when [member kind_groups] is empty, and what the
## menu falls back on to decide whether an id it finds in a saved wave is still real.
var kind_choices: Array[StringName] = []

## Per-ghost settings beyond "how many", declared by the host and stored in
## [member SpawnEntry.params]:
## [codeblock]
## {"key": "possess", "label": "possessing", "type": "percent", "default": 1.0,
##  "kinds": [&"melee", &"thrower"], "suffix": "%"}
## [/codeblock]
## `type` is one of `percent` (stored 0-1, shown 0-100), `float`, `int`, `bool`. `kinds` empty
## means every kind. A value equal to the declared default is NOT written to the file — a level
## should record what the author changed, not the state of every option this build happened to
## offer.
var entry_options: Array[Dictionary] = []

## Where [method save] and [method load_saved] read and write when [member level_path] is unset.
var config_path: String = "user://workshop/wave_config.json"

## A Forge-shaped `level.json` this level's waves belong to. Set it and Save/Load go through
## [TDLevelIO] — the lanes, the gates, the objectives and the rounds all land in the one file a
## map IS, which is the file a workshop item ships. See [TDLevelIO].
var level_path: String = ""

## The level, for the map tab and for renaming gates. Optional — without it the map tab shows
## an empty level and doors can still be edited by id on the rounds tab.
var graph: LaneGraph:
	set(value):
		graph = value
		if _map != null:
			_map.graph = value

var rounds: Array[WaveSpec] = []
## Lane node index the third tab is showing, door or objective, or -1.
var selected_door: int = -1
## Objective id -> max health, as edited here. The menu keeps this because it is what gets saved
## alongside the rounds; the HOST is what actually applies it to a live objective.
var objective_health: Dictionary = {}
## `func(id: StringName) -> float` — what an objective's health is right now, for showing a
## value the player did not type. Optional; without it the field starts at whatever was saved.
var objective_health_source: Callable

var _tabs: TabContainer
var _map: LaneMapView
var _map_hint: Label
var _list: VBoxContainer
var _door_page: VBoxContainer
var _status: Label

## [label, group, round] rows whose text tracks a live amount. Swept as it goes — a rebuild frees
## the labels, and holding freed Controls here would be the same class of bug as a lambda holding
## a freed node.
var _totals: Array = []
## [label, group, entry] rows showing a proportional share as a percentage. Swept like `_totals`.
var _shares: Array = []

const TAB_MAP := 0
const TAB_ROUNDS := 1
const TAB_DOOR := 2

## Health, and the file key it saves under.
const HEALTH_KEY := "objective_health"


func _ready() -> void:
	# Eats clicks so dragging a spin box does not also shoot the gun behind the menu.
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_frame()
	# Anchors alone are not enough for a Control built in code under a CanvasLayer: it comes up
	# at its MINIMUM size, so the scroll area gets no height and the round list is laid out with
	# nowhere to appear — the menu renders as a title and a button bar over an empty screen.
	# Size it explicitly, and again whenever the window changes.
	get_viewport().size_changed.connect(_fit)
	_fit()
	visible = false


## Anchors AND offsets. `set_anchors_preset` alone leaves a code-built Control under a
## CanvasLayer at its minimum size, so the scroll area gets no height and the menu renders as a
## title and a button bar over an empty screen. Assigning `size` on top of full-rect anchors is
## redundant — the layout pass overrides it and Godot warns about exactly that.
func _fit() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## Open on a COPY of the running list, so closing without applying changes nothing. Passing an
## empty list opens with one blank round rather than an empty screen with no way forward.
func open(current: Array[WaveSpec]) -> void:
	rounds.clear()
	for r in current:
		if r != null:
			rounds.append(r.duplicate_spec())
	if rounds.is_empty():
		_add_round()
	visible = true
	_fit()
	_rebuild()


func close() -> void:
	visible = false
	closed.emit()


## Jump to a tab by its TAB_* constant. For a host that knows what the player was doing —
## walking up to a gate means the Door page, not the map they were already looking at.
func show_tab(tab: int) -> void:
	if _tabs != null and tab >= 0 and tab < _tabs.get_tab_count():
		_tabs.current_tab = tab


func is_open() -> bool:
	return visible


## Scroll both editing tabs to round `i`, so a host can open the editor AT the round it is
## talking about ("you lost on 4") instead of at the top of a night with twelve of them.
##
## Deferred, because a row's position is meaningless until the container has laid it out — asking
## on the same frame the rows were built returns 0 for every one of them.
func focus_round(i: int) -> void:
	_focus_round = i
	_focus_tries = 8
	_apply_focus.call_deferred()


var _focus_round: int = -1
var _focus_tries: int = 0


## Retried until the rows have actually been placed. One deferred call is not enough: the
## container lays out on its own schedule, and asking before it has run reports every row at y=0
## — which silently scrolls to the top instead of to the round the host asked for.
func _apply_focus() -> void:
	if _focus_round < 0:
		return
	var placed := _scroll_to(_list, _focus_round)
	# The door page's first child is the gate header, so its round blocks are offset by one.
	placed = _scroll_to(_door_page, _focus_round + 1) or placed
	_focus_tries -= 1
	if placed or _focus_tries <= 0:
		_focus_round = -1
		return
	_apply_focus.call_deferred()


## True once the row was found WITH a real position — which is what tells the retry above that
## the layout has happened.
func _scroll_to(box: VBoxContainer, child: int) -> bool:
	if box == null or child <= 0 or child >= box.get_child_count():
		return false
	var scroll := box.get_parent() as ScrollContainer
	var row := box.get_child(child) as Control
	if scroll == null or row == null or row.position.y <= 0.0:
		return false
	scroll.scroll_vertical = int(row.position.y)
	return true


# ---------------------------------------------------------------------------- the frame

func _build_frame() -> void:
	var dim := ColorRect.new()
	# Nearly opaque: the HUD underneath is on a lower CanvasLayer and reads through a lighter
	# scrim, which puts two overlapping blocks of text in the top-left corner.
	dim.color = Color(0.04, 0.04, 0.06, 0.985)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	margin.add_child(col)

	var title := Label.new()
	title.text = "WAVE CONFIGURATION"
	title.add_theme_font_size_override("font_size", 22)
	col.add_child(title)

	var hint := Label.new()
	hint.text = ("Each GATE runs its own chain of WAVES per round. A wave holds the ghosts you "
		+ "add to it, with an amount each.\n"
		+ "Pick a gate on the map (or press the world key at one) to author its night.")
	hint.add_theme_font_size_override("font_size", 13)
	hint.modulate = Color(0.75, 0.78, 0.85)
	col.add_child(hint)

	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(_tabs)
	_tabs.add_child(_build_map_page())
	_tabs.add_child(_build_rounds_page())
	_tabs.add_child(_build_door_page())
	_tabs.set_tab_title(TAB_MAP, "Map")
	_tabs.set_tab_title(TAB_ROUNDS, "All rounds")
	_tabs.set_tab_title(TAB_DOOR, "Door")
	# Nothing picked yet: the door tab has nothing to show, and an empty tab a player can sit on
	# reads as a broken screen rather than as "you have not chosen a gate".
	_tabs.set_tab_disabled(TAB_DOOR, true)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 13)
	_status.modulate = Color(0.7, 0.9, 0.75)
	col.add_child(_status)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	col.add_child(bar)
	bar.add_child(_button("+ Round", _add_round_and_rebuild))
	bar.add_child(_button("Save", _on_save))
	bar.add_child(_button("Load", _on_load))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	bar.add_child(_button("Apply", _on_apply))
	bar.add_child(_button("Apply + Start", _on_apply_start))
	bar.add_child(_button("Close", func() -> void: close()))


# --------------------------------------------------------------------------- the pages

func _build_map_page() -> Control:
	var page := VBoxContainer.new()
	page.name = "Map"
	page.add_theme_constant_override("separation", 6)

	_map_hint = Label.new()
	_map_hint.add_theme_font_size_override("font_size", 13)
	_map_hint.modulate = Color(0.75, 0.78, 0.85)
	_map_hint.text = "Click a green square to configure that gate."
	page.add_child(_map_hint)

	_map = LaneMapView.new()
	_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_map.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map.graph = graph
	_map.node_picked.connect(_on_map_picked)
	page.add_child(_map)

	var key := Label.new()
	key.add_theme_font_size_override("font_size", 12)
	key.modulate = Color(0.65, 0.68, 0.75)
	key.text = "green square = door    red diamond = objective    dot = junction"
	page.add_child(key)
	return page


func _build_rounds_page() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "All rounds"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 10)
	scroll.add_child(_list)
	return scroll


func _build_door_page() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Door"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_door_page = VBoxContainer.new()
	_door_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_door_page.add_theme_constant_override("separation", 10)
	scroll.add_child(_door_page)
	return scroll


func _on_map_picked(node: int, kind: int) -> void:
	if kind != LaneGraph.NODE_DOOR and kind != LaneGraph.NODE_OBJECTIVE:
		_status.text = "%s is a waypoint — pick a gate or an objective" % graph.node_id(node)
		return
	select_door_node(node)


## Show the third tab for `node` — a gate or an objective; -1 clears the selection.
##
## ONE tab rather than two, retitled to whatever is selected. A map with two things worth
## clicking should not open two different screens depending on which you hit: the selection is
## the subject, and the tab is where the subject's settings live.
##
## Public because the WORLD is the other way in: a player standing in front of a doorway can
## pick it there and gets the same tab they would have got from the map.
func select_door_node(node: int) -> void:
	selected_door = node
	if _map != null:
		_map.selected = node
	var named := node >= 0 and graph != null
	_tabs.set_tab_disabled(TAB_DOOR, not named)
	if named:
		_tabs.set_tab_title(TAB_DOOR, "%s: %s" % [
			"Objective" if _selection_is_objective() else "Door", graph.node_id(node)])
		_tabs.current_tab = TAB_DOOR
	else:
		_tabs.set_tab_title(TAB_DOOR, "Selected")
	_rebuild_door_page()


func _selection_is_objective() -> bool:
	return (graph != null and selected_door >= 0
		and graph.node_kind(selected_door) == LaneGraph.NODE_OBJECTIVE)


## Select an objective by id. The counterpart to [method select_door].
func select_objective(id: StringName) -> bool:
	if graph == null:
		return false
	var n := graph.find_node_by_id(id)
	if n < 0 or graph.node_kind(n) != LaneGraph.NODE_OBJECTIVE:
		return false
	select_door_node(n)
	return true


## What the player set this objective to, falling back to what the level says it is.
func health_of(id: StringName) -> float:
	if objective_health.has(id):
		return float(objective_health[id])
	if objective_health_source.is_valid():
		return float(objective_health_source.call(id))
	return 0.0


## Select by authored id rather than index — what a caller holding a `door_id` has.
func select_door(id: StringName) -> bool:
	if graph == null:
		return false
	var n := graph.find_node_by_id(id)
	if n < 0 or graph.node_kind(n) != LaneGraph.NODE_DOOR:
		return false
	select_door_node(n)
	return true


func selected_door_id() -> StringName:
	if graph == null or selected_door < 0:
		return &""
	return graph.node_id(selected_door)


## The doors to offer in a picker. Read off the GRAPH when there is one, because that is the
## live truth — a gate renamed on the door tab has to appear under its new name everywhere on
## the next rebuild, and a list handed in at construction time would still be showing the old.
func _doors() -> Array[StringName]:
	if graph == null:
		return door_choices
	var out: Array[StringName] = []
	for n in graph.doors():
		out.append(graph.node_id(n))
	return out


## The enemy dropdowns to offer, as `[{label, ids}]`. A host that declared no categories gets one
## dropdown holding everything, which is the right shape for a project with three enemies.
func _kind_menus() -> Array[Dictionary]:
	if not kind_groups.is_empty():
		return kind_groups
	if kind_choices.is_empty():
		return []
	var ids: Array[StringName] = []
	for k in kind_choices:
		ids.append(k)
	return [{"label": "Ghost", "ids": ids}]


## Every id the host offers, whichever way it declared them.
func _all_kinds() -> Array[StringName]:
	var out: Array[StringName] = []
	for menu in _kind_menus():
		for id in menu.get("ids", []):
			var k := StringName(id)
			if not out.has(k):
				out.append(k)
	return out


# ----------------------------------------------------------------------------- the rows

func _rebuild() -> void:
	_totals.clear()          # the labels it tracked are about to be freed
	_shares.clear()
	for c in _list.get_children():
		c.queue_free()
	for i in rounds.size():
		_list.add_child(_round_panel(i))
	_rebuild_door_page()
	if _map != null:
		_map.queue_redraw()


func _round_panel(i: int) -> Control:
	var spec := rounds[i]
	var panel := _panel()
	var col := panel.get_child(0) as VBoxContainer

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	col.add_child(head)

	var n := Label.new()
	n.text = "%d." % (i + 1)
	n.custom_minimum_size.x = 28
	head.add_child(n)

	var name_edit := LineEdit.new()
	name_edit.text = spec.label
	name_edit.custom_minimum_size.x = 180
	name_edit.text_changed.connect(func(t: String) -> void: spec.label = t)
	head.add_child(name_edit)

	head.add_child(_label("build phase"))
	head.add_child(_spin(0.0, 300.0, 1.0, spec.build_seconds,
		func(v: float) -> void: spec.build_seconds = v, 64))
	head.add_child(_label("s"))

	var total := Label.new()
	total.text = "   total %s" % spec.count_text()
	total.modulate = Color(0.7, 0.85, 1.0)
	head.add_child(total)

	var pad := Control.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(pad)

	head.add_child(_button("+ Wave", func() -> void:
		spec.add_group(_default_group(&""))
		_rebuild()))
	head.add_child(_button("Duplicate", func() -> void:
		rounds.insert(i + 1, spec.duplicate_spec())
		_rebuild()))
	head.add_child(_button("Up", func() -> void: _move_round(i, -1)))
	head.add_child(_button("Down", func() -> void: _move_round(i, 1)))
	head.add_child(_button("Delete", func() -> void:
		rounds.remove_at(i)
		_rebuild()))

	if spec.groups.is_empty():
		col.add_child(_label("(no waves — this round releases nothing)"))
	for gi in spec.groups.size():
		col.add_child(_wave_panel(spec, gi, &""))
	return panel


## ONE WAVE, on either editing tab.
##
## `at_door` is the gate whose page this is, or &"" on the rounds tab. It changes the HEADING
## only — "Wave 2" is a fact about a gate, not about the round, so on the overview the panel is
## numbered by its place in the round instead.
func _wave_panel(spec: WaveSpec, gi: int, at_door: StringName) -> Control:
	var g: SpawnGroup = spec.groups[gi]
	if g == null:
		return _label("(empty wave)")

	var panel := _panel()
	var col := panel.get_child(0) as VBoxContainer

	# The sentence the two timing controls add up to, built once and shown in the HEADING: the
	# controls say "after / 4.0", the heading says what that means. Patched in place by the delay
	# spin box, so the two can never disagree and dragging the number does not free the row.
	var says := _label(g.trigger_text())
	says.modulate = Color(0.62, 0.80, 0.95)

	col.add_child(_wave_header(spec, gi, g, at_door, says))
	col.add_child(_wave_timing_row(spec, g, at_door, says))
	col.add_child(_wave_source_row(g))
	# GATES, then GHOSTS: the two lists a wave IS, in the order the sentence runs — this wave
	# comes out of these gates carrying these ghosts.
	if not g.is_perimeter():
		col.add_child(_gates_box(g))
	col.add_child(_entries_box(spec, g))
	return panel


func _wave_header(spec: WaveSpec, gi: int, g: SpawnGroup, at_door: StringName,
		says: Label) -> Control:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)

	var title := Label.new()
	if at_door != &"":
		title.text = "Wave %d" % spec.wave_number_at(gi, at_door)
	elif g.is_perimeter():
		title.text = "Outbreak"
	else:
		title.text = "Wave %d" % (gi + 1)
	title.add_theme_font_size_override("font_size", 16)
	head.add_child(title)
	head.add_child(says)

	# ⚠ Editing a SHARED wave from one gate's page edits it at every gate it names. Said here,
	# on the panel, because the Door tab's whole promise is "this is what comes out of THIS gate"
	# — and a wave that also feeds two others quietly breaks that promise while looking identical
	# to one that does not.
	if at_door != &"" and g.is_multi_door():
		var also := PackedStringArray()
		for d in g.door_list():
			if StringName(d) != at_door:
				also.push_back(d)
		var shared := _label("shared wave — also out of %s" % ", ".join(also))
		shared.modulate = Color(0.95, 0.8, 0.55)
		head.add_child(shared)

	var pad := Control.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(pad)

	# Order IS the chain: wave 2 waits for wave 1 because it comes after it in the round's list.
	# So moving a wave up or down is not cosmetic, and the buttons belong on the panel that the
	# ordering is about rather than buried in a menu.
	head.add_child(_button("Up", func() -> void: _move_group(spec, gi, -1)))
	head.add_child(_button("Down", func() -> void: _move_group(spec, gi, 1)))
	head.add_child(_button("Copy", func() -> void:
		spec.groups.insert(gi + 1, g.duplicate_group())
		_rebuild()))
	head.add_child(_button("Remove", func() -> void:
		spec.groups.remove_at(gi)
		_rebuild()))
	return head


## When this wave starts. A dropdown and one number, because that is the whole question — and the
## two "after the previous wave" answers are the ones a delay cannot express, since how long a
## wave takes to die is not knowable when it is authored.
func _wave_timing_row(spec: WaveSpec, g: SpawnGroup, at_door: StringName,
		says: Label) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)

	row.add_child(_label("starts"))
	var when := OptionButton.new()
	when.custom_minimum_size.x = 200
	when.add_item("at round start", SpawnGroup.Trigger.ROUND_START)
	when.add_item("after the previous wave", SpawnGroup.Trigger.AFTER_PREVIOUS)
	when.add_item("when previous wave is cleared", SpawnGroup.Trigger.AFTER_PREVIOUS_CLEARED)
	when.selected = int(g.trigger)
	when.item_selected.connect(func(idx: int) -> void:
		g.trigger = when.get_item_id(idx) as SpawnGroup.Trigger
		_rebuild())
	row.add_child(when)

	row.add_child(_label("+" if g.waits_for_previous() else "after"))
	# Patched in place rather than rebuilt: rebuilding on a delay change would free the spin box
	# being dragged and the player would lose the field on every increment — the same trap as the
	# live totals.
	row.add_child(_spin(0.0, 300.0, 0.5, g.delay, func(v: float) -> void:
		g.delay = v
		says.text = g.trigger_text(), 72))
	row.add_child(_label("s"))

	# A first wave has nothing to wait for. The director treats it as starting with the round —
	# saying so here is the difference between a rule and a mystery.
	if g.waits_for_previous() and at_door != &"" and spec.wave_number_at(
			spec.groups.find(g), at_door) <= 1:
		var note := _label("(nothing earlier here)")
		note.modulate = Color(0.95, 0.8, 0.55)
		row.add_child(note)

	row.add_child(_label("     every"))
	row.add_child(_spin(0.05, 20.0, 0.05, g.interval.x, func(v: float) -> void:
		g.interval.x = v
		if g.interval.y < v:
			g.interval.y = v, 64))
	row.add_child(_label("to"))
	row.add_child(_spin(0.05, 20.0, 0.05, g.interval.y,
		func(v: float) -> void: g.interval.y = v, 64))
	row.add_child(_label("s   spread"))
	row.add_child(_spin(0.0, 10.0, 0.1, g.spread, func(v: float) -> void: g.spread = v, 64))
	row.add_child(_label("m"))
	return row


## Where the wave comes FROM. A perimeter wave has no door, so the two controls swap rather than
## sitting beside each other greyed out — a disabled door picker on an outbreak wave invites
## people to keep trying to set it.
func _wave_source_row(g: SpawnGroup) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)

	row.add_child(_label("from"))
	var src := OptionButton.new()
	src.custom_minimum_size.x = 110
	src.add_item("doorway")
	src.add_item("perimeter")
	src.selected = 1 if g.is_perimeter() else 0
	src.item_selected.connect(func(idx: int) -> void:
		g.source = (SpawnGroup.Source.PERIMETER if idx == 1 else SpawnGroup.Source.DOOR)
		_rebuild())
	row.add_child(src)

	if g.is_perimeter():
		row.add_child(_label("radius"))
		row.add_child(_spin(2.0, 200.0, 1.0, g.radius.x, func(v: float) -> void:
			g.radius.x = v
			if g.radius.y < v:
				g.radius.y = v))
		row.add_child(_label("to"))
		row.add_child(_spin(2.0, 200.0, 1.0, g.radius.y,
			func(v: float) -> void: g.radius.y = v))
		row.add_child(_label("m   arc"))
		row.add_child(_spin(0.0, 360.0, 15.0, g.arc.x,
			func(v: float) -> void: g.arc.x = v))
		row.add_child(_label("to"))
		row.add_child(_spin(0.0, 360.0, 15.0, g.arc.y,
			func(v: float) -> void: g.arc.y = v))
		row.add_child(_label("°"))
	# The mix's own count only exists in proportional mode — a roster's total is its amounts.
	if not g.uses_exact_counts():
		row.add_child(_label("   bodies"))
		row.add_child(_spin_i(0, 999, g.count.x, func(v: int) -> void:
			g.count.x = v
			if g.count.y < v:
				g.count.y = v
			_refresh_totals()))
		row.add_child(_label("to"))
		row.add_child(_spin_i(0, 999, g.count.y, func(v: int) -> void:
			g.count.y = v
			_refresh_totals()))
		row.add_child(_label("each door"))
	return row


## THE GATES THIS WAVE COMES OUT OF, one per row, with a button that adds another.
##
## A list rather than a control that has to be opened to be read. The set used to live entirely
## inside a popup, so a wave's gates were invisible until you clicked something — and a feature
## you cannot see is a feature nobody has. Listed here, "this wave comes out of these three
## entrances" is the panel, and the round reads top to bottom: round, wave, gates, ghosts.
##
## Removing the last gate leaves the wave on "any gate", which is the module's own collapse rule
## ([method SpawnGroup.set_door_list]) — a wave bound to NO entrance would release nothing, and
## silently deleting a wave is never what taking a gate off it means.
func _gates_box(g: SpawnGroup) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	box.add_child(head)
	var title := Label.new()
	title.text = "GATES"
	title.add_theme_font_size_override("font_size", 14)
	head.add_child(title)
	# The count is PER GATE, so the total is the thing a designer is budgeting against and it
	# belongs beside the list rather than inside a button nobody has opened.
	var summary := _label(_door_button_text(g))
	summary.modulate = Color(0.7, 0.85, 1.0)
	head.add_child(summary)

	var chosen := g.door_list()
	if chosen.size() == 1 and chosen[0] == "":
		var any := _label("    any gate — ONE stream, rolling a fresh entrance per body")
		any.modulate = Color(0.95, 0.8, 0.55)
		box.add_child(any)
	else:
		var live := _doors()
		for id in chosen:
			box.add_child(_gate_row(g, StringName(id), live))

	var add := HBoxContainer.new()
	add.add_theme_constant_override("separation", 6)
	box.add_child(add)
	var indent := Control.new()
	indent.custom_minimum_size.x = 18
	add.add_child(indent)
	add.add_child(_door_picker(g))
	add.add_child(_button("All gates", func() -> void:
		var all := PackedStringArray()
		for d in _doors():
			if d != &"":
				all.push_back(String(d))
		g.set_door_list(all)
		_rebuild()))
	add.add_child(_button("Any gate", func() -> void:
		g.set_door_list(PackedStringArray())
		_rebuild()))
	return box


## One gate on one wave. `live` is what the level actually has right now.
func _gate_row(g: SpawnGroup, id: StringName, live: Array[StringName]) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var indent := Control.new()
	indent.custom_minimum_size.x = 18
	row.add_child(indent)

	var name_label := Label.new()
	name_label.text = String(id)
	name_label.custom_minimum_size.x = 160
	# A gate the graph no longer has — the lanes were re-authored under this round. Shown rather
	# than dropped, so the mismatch is visible instead of the wave quietly moving entrance.
	if not live.has(id):
		name_label.text = "%s  (no such gate any more)" % id
		name_label.modulate = Color(0.95, 0.7, 0.55)
	row.add_child(name_label)

	var pad := Control.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(pad)
	row.add_child(_button("x", func() -> void:
		g.toggle_door(id, false)
		_rebuild()))
	return row


## Which doorways this wave comes out of — one, several, or "any".
##
## A checkable popup rather than a dropdown, because the answer is a SET. A dropdown can only
## say one thing, which is why driving several entrances used to mean adding a wave per door
## and then keeping four rows of amounts and cadence in step by hand.
##
## The count is per door, so the button spells the total out. "3 doors" on a wave of 8 means
## 24 bodies, and a designer reading only the wave's own amounts would budget a third of what
## they are about to get.
func _door_picker(g: SpawnGroup) -> Control:
	var mb := MenuButton.new()
	mb.custom_minimum_size.x = 110
	mb.flat = false
	# A MenuButton draws no arrow of its own, so beside the two OptionButtons on this row it read
	# as a text field showing the gate's name rather than as the multi-select it is — which is why
	# "a wave can already come out of three doors" was invisible to the person using it. The
	# chevron in the text and the tooltip are the whole fix.
	mb.tooltip_text = ("Add a gate to this wave. Tick as many as you like — the wave releases its"
		+ " whole shape out of EACH of them, so the count is per gate.")
	var pop := mb.get_popup()
	# Toggling one door must not close the popup — picking a SET means several clicks, and a
	# menu that shuts after each one turns choosing three doors into three trips.
	pop.hide_on_checkable_item_selection = false

	var ids := _doors()
	var chosen := g.door_list()

	pop.add_item("Any doorway (one stream, random per body)", 0)
	pop.add_separator("tick as many as you like")
	for k in ids.size():
		var id := ids[k]
		if id == &"":
			continue
		pop.add_check_item(String(id), 100 + k)
		pop.set_item_checked(pop.get_item_index(100 + k), g.uses_door(id))
	# An id that is no longer in the graph — the lane was re-authored under this round. Shown
	# rather than silently dropped, so the mismatch is visible instead of the wave quietly
	# moving to a different entrance.
	var missing := PackedStringArray()
	for c in chosen:
		if c != "" and not ids.has(StringName(c)):
			missing.push_back(c)
	for m in missing:
		pop.add_item("%s  (missing)" % m)
		pop.set_item_disabled(pop.item_count - 1, true)
	pop.add_separator()
	pop.add_item("All %d gates" % _named_door_count(), 1)
	pop.add_item("Clear", 2)

	mb.text = "+ Gate  ▾"
	pop.id_pressed.connect(func(id: int) -> void:
		if id == 0:
			g.set_door_list(PackedStringArray())
		elif id == 1:
			var all := PackedStringArray()
			for d in _doors():
				if d != &"":
					all.push_back(String(d))
			g.set_door_list(all)
		elif id == 2:
			g.set_door_list(PackedStringArray())
		elif id >= 100:
			var k := id - 100
			if k < ids.size():
				g.toggle_door(ids[k], not g.uses_door(ids[k]))
		# A full rebuild rather than patching this one button: the round's total readout, the wave
		# chain numbering and the Door tab all change with the answer, and several places computing
		# that drift.
		_rebuild())
	return mb


## How many gates this level actually has, ignoring the empty "any door" id.
func _named_door_count() -> int:
	var n := 0
	for d in _doors():
		if d != &"":
			n += 1
	return n


## What the picker's button says. Names one or two gates outright — at three the list is longer
## than the button and a count reads better than a truncated sentence.
##
## Always ends in a chevron, because the button is the only thing on the row that has to advertise
## that it opens something. And when more than one gate is ticked it spells the TOTAL out: the
## count is per gate, so a wave of 8 out of three gates is 24 bodies, and a designer reading only
## the amounts would budget a third of what is coming.
func _door_button_text(g: SpawnGroup) -> String:
	var chosen := g.door_list()
	if chosen.size() == 1 and chosen[0] == "":
		return "any gate  ▾"
	var total := g.count_range().x * g.stream_count()
	if chosen.size() == 1:
		return "%s  ▾" % chosen[0]
	if chosen.size() == 2:
		return "%s + %s  (%d)  ▾" % [chosen[0], chosen[1], total]
	return "%d gates  (%d bodies)  ▾" % [chosen.size(), total]


# --------------------------------------------------------------------------- the ghosts

## The ghosts in this wave, one row each, and the dropdowns that add another.
func _entries_box(spec: WaveSpec, g: SpawnGroup) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)

	if _kind_menus().is_empty():
		return box          # a host with one enemy and no ids to choose between

	var mix := not g.uses_exact_counts()

	# The MODE, first and in words, above the rows it governs.
	#
	# It used to be a checkbox tucked in beside the buttons UNDER the rows, and that cost a real
	# authoring bug: a wave inherited from a level's defaults opened in proportional mode, the
	# rows said "share", and typing 8 and 4 into them produced ten random ghosts weighted 8:4
	# instead of eight exploders and four melee. The number you type means a completely different
	# thing in the two modes, so which mode you are in has to be the first thing on the panel and
	# has to say what the numbers below it are.
	#
	#   AMOUNTS      a roster. "Eight exploders and four melee" — exactly those, and the wave's
	#                total is whatever they add up to. What the editor is FOR, and the default.
	#   PROPORTIONS  shares of a separate body count. "Mostly melee, the odd thrower" — for
	#                filling a lane, where the total matters and the composition can wobble.
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	box.add_child(mode_row)
	var heading := Label.new()
	heading.text = "GHOSTS"
	heading.add_theme_font_size_override("font_size", 14)
	mode_row.add_child(heading)

	# A DROPDOWN, not a checkbox. An unticked box in this theme is a dark square on a dark panel —
	# the label beside it reads as a caption rather than as a control, so the mode looks like a
	# statement of fact and nobody thinks to click it. A dropdown always shows its chrome and
	# always names the state it is in.
	var mode := OptionButton.new()
	mode.custom_minimum_size.x = 190
	mode.add_item("exact amounts", 0)
	mode.add_item("proportions of a count", 1)
	mode.selected = 1 if mix else 0
	mode.item_selected.connect(func(idx: int) -> void:
		if idx == 1:
			_to_proportions(g)
		else:
			_to_amounts(g)
		_rebuild())
	mode_row.add_child(mode)

	var explain_text := "the wave is whatever these add up to"
	if mix:
		explain_text = "these are SHARES of %s bodies, not counts" % g.count_text()
	var explain := _label(explain_text)
	explain.modulate = (Color(0.95, 0.8, 0.55) if mix else Color(0.65, 0.85, 0.7))
	mode_row.add_child(explain)

	if g.entries.is_empty():
		box.add_child(_label("no ghosts yet — add one below"))
	for ei in g.entries.size():
		box.add_child(_entry_row(spec, g, ei, mix))

	var add := HBoxContainer.new()
	add.add_theme_constant_override("separation", 6)
	box.add_child(add)
	for menu in _kind_menus():
		add.add_child(_add_kind_button(g, menu, mix))

	var pad := Control.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.add_child(pad)

	var sum := _label("")
	sum.modulate = Color(0.7, 0.85, 1.0)
	add.add_child(sum)
	_totals.append([sum, g, spec])
	_refresh_totals()
	return box


## One ghost: how many, whether that is approximate, and whatever else the host declared.
func _entry_row(spec: WaveSpec, g: SpawnGroup, ei: int, mix: bool) -> Control:
	var e: SpawnEntry = g.entries[ei]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)

	var indent := Control.new()
	indent.custom_minimum_size.x = 18
	row.add_child(indent)

	var name_label := Label.new()
	name_label.text = String(e.kind)
	name_label.custom_minimum_size.x = 96
	# An id in a saved wave that this build no longer offers. Shown, never silently dropped: a
	# wave quietly losing an enemy is the same class of bug as a group quietly changing doors.
	if not _all_kinds().has(e.kind) and not _all_kinds().is_empty():
		name_label.text = "%s (unknown)" % e.kind
		name_label.modulate = Color(0.95, 0.7, 0.55)
	row.add_child(name_label)

	if mix:
		row.add_child(_label("share"))
		var at := ei
		# The share as a PERCENTAGE of the wave, patched in place. A bare weight of 3 next to a
		# bare weight of 1 does not read as 75% and 25% — and it reads even less like it when the
		# kinds a designer never touched are sitting at the default 1 and quietly taking a slice.
		var pct := _label("")
		# Weight 0 mutes a kind without deleting it, so a designer can bring it back without
		# retyping the mix.
		row.add_child(_spin(0.0, 20.0, 0.5, e.weight, func(v: float) -> void:
			g.set_weight(at, v)
			_refresh_shares(g), 64))
		row.add_child(pct)
		_shares.append([pct, g, e])
		_refresh_shares(g)
	else:
		row.add_child(_label("×"))
		row.add_child(_spin_i(0, 999, e.amount, func(v: int) -> void:
			e.amount = v
			_refresh_totals(), 64))

		# "About that many" is stored as the wobble it actually applies, not as a bool beside a
		# second pair of numbers — see SpawnEntry.jitter.
		#
		# A CheckButton (a switch) rather than a CheckBox: an unticked box is invisible against
		# this panel, so an off toggle reads as a label and the player never finds it.
		var about := CheckButton.new()
		about.text = "about"
		about.button_pressed = e.is_about()
		about.toggled.connect(func(on: bool) -> void:
			e.jitter = SpawnEntry.ABOUT_JITTER if on else 0.0
			_refresh_totals()
			_refresh_entry_hint(row, e))
		row.add_child(about)

		var hint := _label("")
		hint.name = "AboutHint"
		row.add_child(hint)
		_refresh_entry_hint(row, e)

	for opt in _options_for(e.kind):
		_add_option_widget(row, e, opt)

	var pad := Control.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(pad)
	row.add_child(_button("x", func() -> void:
		g.entries.remove_at(ei)
		_rebuild()))
	return row


## Retitle every share percentage on `g` after one of its weights changed. Patched, not rebuilt,
## for the same reason the totals are: a rebuild frees the spin box being dragged.
func _refresh_shares(g: SpawnGroup) -> void:
	var total := 0.0
	for e in g.entries:
		if e != null:
			total += e.weight_value()
	var i := _shares.size() - 1
	while i >= 0:
		var row: Array = _shares[i]
		if not is_instance_valid(row[0]):
			_shares.remove_at(i)
		elif row[1] == g:
			var w := (row[2] as SpawnEntry).weight_value()
			(row[0] as Label).text = ("(muted)" if w <= 0.0
				else "(%.0f%%)" % (100.0 * w / total) if total > 0.0 else "")
		i -= 1


func _refresh_entry_hint(row: Control, e: SpawnEntry) -> void:
	var hint := row.get_node_or_null(^"AboutHint") as Label
	if hint == null:
		return
	var r := e.amount_range()
	hint.text = "(%d-%d)" % [r.x, r.y] if e.is_about() else ""


## The host options that apply to `k`.
func _options_for(k: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for opt in entry_options:
		var only: Array = opt.get("kinds", [])
		if only.is_empty() or only.has(k) or only.has(String(k)):
			out.append(opt)
	return out


## Render one declared option into the row, writing to [member SpawnEntry.params].
##
## A value equal to the declared default is ERASED rather than stored — see
## [method SpawnEntry.set_param]. So a map records that the author wanted 40% possessed, and
## stays silent about every option they left alone.
func _add_option_widget(row: HBoxContainer, e: SpawnEntry, opt: Dictionary) -> void:
	var key := StringName(String(opt.get("key", "")))
	if key == &"":
		return
	var type := String(opt.get("type", "float"))
	var label := String(opt.get("label", String(key)))
	row.add_child(_label("   " + label))

	match type:
		"percent":
			var dflt: float = float(opt.get("default", 0.0))
			var cur: float = e.param_float(key, dflt)
			row.add_child(_spin(0.0, 100.0, float(opt.get("step", 5.0)), cur * 100.0,
				func(v: float) -> void: e.set_param(key, v / 100.0, dflt), 70))
			row.add_child(_label(String(opt.get("suffix", "%"))))
		"bool":
			var db: bool = bool(opt.get("default", false))
			# A switch, for the same reason `about` is one: an off CheckBox is invisible here.
			var cb := CheckButton.new()
			cb.button_pressed = e.param_bool(key, db)
			cb.toggled.connect(func(on: bool) -> void: e.set_param(key, on, db))
			row.add_child(cb)
		"int":
			var di: float = float(opt.get("default", 0.0))
			row.add_child(_spin_i(int(opt.get("min", 0)), int(opt.get("max", 999)),
				int(e.param_float(key, di)),
				func(v: int) -> void: e.set_param(key, v, int(di)), 64))
			row.add_child(_label(String(opt.get("suffix", ""))))
		_:
			var df: float = float(opt.get("default", 0.0))
			row.add_child(_spin(float(opt.get("min", 0.0)), float(opt.get("max", 100.0)),
				float(opt.get("step", 0.1)), e.param_float(key, df),
				func(v: float) -> void: e.set_param(key, v, df), 70))
			row.add_child(_label(String(opt.get("suffix", ""))))


## "+ Common" / "+ Special": pick a ghost, it joins this wave.
##
## Kinds already in the wave are listed but disabled rather than hidden — a dropdown whose
## contents change as you use it is a dropdown you have to re-read every time, and "melee is
## already in this wave" is worth saying.
func _add_kind_button(g: SpawnGroup, menu: Dictionary, mix: bool) -> Control:
	var mb := MenuButton.new()
	mb.text = "+ %s" % String(menu.get("label", "Ghost"))
	mb.flat = false
	mb.custom_minimum_size.x = 120
	var pop := mb.get_popup()
	var ids: Array = menu.get("ids", [])
	for i in ids.size():
		var id := StringName(ids[i])
		pop.add_item(String(id), i)
		if g.has_kind(id):
			pop.set_item_disabled(pop.item_count - 1, true)
			pop.set_item_text(pop.item_count - 1, "%s  (in this wave)" % id)
	pop.id_pressed.connect(func(i: int) -> void:
		if i < 0 or i >= ids.size():
			return
		# Amount 0 in proportional mode, or adding a ghost to a mix would silently flip the whole
		# wave into a roster and throw away the shares the designer just set.
		g.add_kind(StringName(ids[i]), 0 if mix else 1)
		_rebuild())
	return mb


## Turn a roster into proportions: the amounts become shares, so "8 melee, 4 thrower" reads back
## as twice as much melee rather than as a wave of nothing.
func _to_proportions(g: SpawnGroup) -> void:
	var total := g.exact_total()
	for e in g.entries:
		if e == null:
			continue
		if e.amount > 0:
			e.weight = float(e.amount)
		e.amount = 0
		e.jitter = 0.0
	if total > 0:
		g.count = Vector2i(total, total)


## Turn proportions into a roster, sharing the wave's count out by weight. An entry never
## disappears in the conversion — a kind with a share gets at least one body, because the
## alternative is a designer switching mode and silently losing an enemy from the wave.
func _to_amounts(g: SpawnGroup) -> void:
	var total_weight := 0.0
	for e in g.entries:
		if e != null:
			total_weight += e.weight_value()
	var bodies := maxi(g.count.x, 1)
	for e in g.entries:
		if e == null:
			continue
		if total_weight <= 0.0:
			e.amount = 1
			continue
		e.amount = maxi(int(round(bodies * e.weight_value() / total_weight)), 1)


## Retitle the live totals after an amount changed.
##
## A roster IS the wave's total, so editing one number changes both the wave's own sum and the
## round's header. Patched in place rather than rebuilt: a rebuild would free the spin box the
## player is currently clicking, and they would lose the field on every increment.
func _refresh_totals() -> void:
	var i := _totals.size() - 1
	while i >= 0:
		var row: Array = _totals[i]
		if not is_instance_valid(row[0]):
			_totals.remove_at(i)
		else:
			var g := row[1] as SpawnGroup
			var streams := g.stream_count()
			var per := g.count_text()
			var whole := (" x %d doors = %d" % [streams, g.count_range().x * streams]
				if streams > 1 else "")
			(row[0] as Label).text = "= %s bodies%s   (round: %s)" % [
				per, whole, (row[2] as WaveSpec).count_text()]
		i -= 1


# ------------------------------------------------------------------------- the door page

## One gate, every round — the transpose of the rounds tab, and where a night is actually built.
##
## Shows the waves feeding this door, one block per round, numbered as the CHAIN they are: wave 1
## then wave 2, which is what the "after the previous wave" trigger points at. A round with
## nothing from this door is still listed — "the north door is quiet on round 3" is information,
## and hiding the empty rounds would make it look like round 3 does not exist.
func _rebuild_door_page() -> void:
	if _door_page == null:
		return
	for c in _door_page.get_children():
		c.queue_free()
	var id := selected_door_id()
	if selected_door < 0 or graph == null:
		_door_page.add_child(_label("Pick a gate or an objective on the map,"
			+ " or look at one in the level."))
		return
	if _selection_is_objective():
		_door_page.add_child(_objective_page(id))
		return

	_door_page.add_child(_door_header(id))
	for i in rounds.size():
		_door_page.add_child(_door_round_block(i, id))


## An objective's own settings: what it is called, and how much it can take.
##
## Health is NOT applied here. An objective carries the module's plain float unless the host
## attached a health delegate — this project's Ecto-Rig runs a real layered HealthPool — and
## only the host knows which, so the menu emits and the host decides what "set health" means.
func _objective_page(id: StringName) -> Control:
	var panel := _panel()
	var col := panel.get_child(0) as VBoxContainer

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	col.add_child(head)
	var title := Label.new()
	title.text = "OBJECTIVE"
	title.add_theme_font_size_override("font_size", 17)
	head.add_child(title)

	var name_edit := LineEdit.new()
	name_edit.text = String(id)
	name_edit.custom_minimum_size.x = 220
	head.add_child(name_edit)
	head.add_child(_button("Rename", func() -> void: _rename_node(name_edit.text)))
	name_edit.text_submitted.connect(func(t: String) -> void: _rename_node(t))
	col.add_child(_label("Renaming rebinds the objective node this is standing on."))

	var hp := HBoxContainer.new()
	hp.add_theme_constant_override("separation", 8)
	col.add_child(hp)
	hp.add_child(_label("max health"))
	var current := health_of(id)
	var field := SpinBox.new()
	# min 0 so the step grid starts on a round number. With min 1 the reachable values are
	# 1, 101, 201 … and a million shows up as 1000001, which looks like a bug in the readout.
	# Zero is never applied — `Set` clamps — it is only where the grid begins.
	field.min_value = 0.0
	field.max_value = 100000000.0
	field.step = 100.0
	field.value = maxf(current, 0.0)
	field.custom_minimum_size.x = 160
	hp.add_child(field)
	hp.add_child(_button("Set", func() -> void:
		var hp_value: float = maxf(field.value, 1.0)
		objective_health[id] = hp_value
		objective_health_set.emit(id, hp_value)
		_status.text = "%s set to %.0f health" % [id, hp_value]))
	# One click for the value that makes a test run survive anything, because the point of most
	# of these sessions is to watch a wave behave rather than to lose to it.
	hp.add_child(_button("1,000,000 (test)", func() -> void:
		objective_health[id] = 1000000.0
		objective_health_set.emit(id, 1000000.0)
		field.value = 1000000.0
		_status.text = "%s set to 1,000,000 — it will not fall" % id))

	var routes := 0
	for e in graph.edge_count():
		if graph.edge_to(e) == selected_door:
			routes += 1
	col.add_child(_label("%d lane%s end here." % [routes, "" if routes == 1 else "s"]))
	return panel


func _door_header(id: StringName) -> Control:
	var panel := _panel()
	var col := panel.get_child(0) as VBoxContainer

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	col.add_child(head)
	var title := Label.new()
	title.text = "GATE"
	title.add_theme_font_size_override("font_size", 17)
	head.add_child(title)

	var name_edit := LineEdit.new()
	name_edit.text = String(id)
	name_edit.custom_minimum_size.x = 220
	head.add_child(name_edit)
	head.add_child(_button("Rename", func() -> void: _rename_door(name_edit.text)))
	# Enter renames too — a text field with a button beside it that ignores Enter is the kind of
	# thing people only notice by losing an edit to it.
	name_edit.text_submitted.connect(func(t: String) -> void: _rename_door(t))

	var pad := Control.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(pad)

	var total := 0
	var rounds_used := 0
	for r in rounds:
		var n := 0
		for g in r.groups:
			# `uses_door`, not an id comparison: a multi-door wave belongs to every gate it
			# names, and the Door tab exists to answer "what comes out of THIS one".
			if g != null and g.uses_door(id):
				n += g.count_range().y
		total += n
		if n > 0:
			rounds_used += 1
	var summary := Label.new()
	summary.text = "sends up to %d over %d of %d rounds" % [total, rounds_used, rounds.size()]
	summary.modulate = Color(0.7, 0.85, 1.0)
	head.add_child(summary)
	return panel


func _door_round_block(i: int, id: StringName) -> Control:
	var spec := rounds[i]
	var panel := _panel()
	var col := panel.get_child(0) as VBoxContainer

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	col.add_child(head)
	var title := Label.new()
	title.text = "Round %d — %s" % [i + 1, spec.label]
	title.add_theme_font_size_override("font_size", 16)
	head.add_child(title)
	var pad := Control.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(pad)
	head.add_child(_button("+ Wave from this gate", func() -> void:
		var g := _default_group(id)
		# A gate's SECOND wave defaults to waiting for its first. That is what a designer adding
		# one almost always means, and the alternative — two waves both firing at t=0 out of the
		# same doorway — is the shape they were trying to avoid by adding a second wave at all.
		if not spec.waves_at(id).is_empty():
			g.trigger = SpawnGroup.Trigger.AFTER_PREVIOUS
		spec.add_group(g)
		_rebuild()))

	var any := false
	for gi in spec.groups.size():
		var g: SpawnGroup = spec.groups[gi]
		if g == null or not g.uses_door(id):
			continue
		any = true
		# The SAME panel the rounds tab uses, editing the SAME object — so there is nothing to
		# keep in sync between the two views, and a fix to the panel is a fix in both.
		col.add_child(_wave_panel(spec, gi, id))
	if not any:
		col.add_child(_label("nothing from this gate this round"))
	return panel


# ------------------------------------------------------------------------------- renaming

## Rename the gate, and rewire everything that pointed at the old id.
##
## Ids are how groups bind to doors — never index, never position (a graph edit moves both). So
## a rename has to be a rewire or every group feeding this gate silently becomes "any door": the
## wave would still run, out of the wrong entrance, which is the worst kind of broken.
##
## Applied to the live graph immediately rather than on Apply. The graph is the LEVEL and the
## host owns it; deferring would leave the map showing one name and the world another. The
## signal is how anything else bound to the old id gets fixed — including a director already
## running the rounds this menu is editing a copy of.
func _rename_door(raw: String) -> void:
	_rename_node(raw)


## Rename whatever the third tab is showing, and rewire everything that pointed at the old id.
##
## Both kinds bind by id and neither can be renamed with a relabel:
##   a GATE      is named by every [SpawnGroup] that comes out of it, so a bare rename turns
##               those groups into "any door" — the wave still runs, out of the wrong entrance.
##   an OBJECTIVE is named by [TDObjective.lane_node_id], so a bare rename leaves the objective
##               bound to a node id that no longer exists and it stops being a destination.
## The menu fixes the graph and its own copy of the rounds; the signals are how the host fixes
## the things it owns — a live director's rounds, a placed objective's binding.
func _rename_node(raw: String) -> void:
	var to := StringName(raw.strip_edges())
	var from := selected_door_id()
	if graph == null or selected_door < 0 or to == &"" or to == from:
		return
	var clash := graph.find_node_by_id(to)
	if clash >= 0 and clash != selected_door:
		_status.text = "'%s' is already taken by another node" % to
		return
	var was_objective := _selection_is_objective()
	graph.set_node_id(selected_door, to)
	if was_objective:
		# Carry the edited health across with the name, or setting a rig to a million and then
		# renaming it silently drops back to the level's default.
		if objective_health.has(from):
			objective_health[to] = objective_health[from]
			objective_health.erase(from)
		objective_renamed.emit(from, to)
		_status.text = "renamed objective '%s' to '%s'" % [from, to]
	else:
		var moved := rewire_door(rounds, from, to)
		door_renamed.emit(from, to)
		_status.text = "renamed '%s' to '%s' (%d waves followed it)" % [from, to, moved]
	select_door_node(selected_door)
	_rebuild()


## Point every group bound to `from` at `to`. Returns how many moved.
##
## Static and taking the list, so a host can run the identical rewire over the rounds a director
## is already running — the menu edits a COPY, and fixing only the copy would leave the live
## night spawning out of a door that no longer exists.
static func rewire_door(list: Array[WaveSpec], from: StringName, to: StringName) -> int:
	var n := 0
	for r in list:
		if r == null:
			continue
		for g in r.groups:
			if g == null:
				continue
			# The multi-door set has to be carried too, or renaming a gate silently drops it
			# out of every group that named it alongside others — the wave still runs, one
			# entrance short, which is the worst kind of broken.
			var hit := false
			if not g.doors.is_empty():
				for k in g.doors.size():
					if g.doors[k] == String(from):
						g.doors[k] = String(to)
						hit = true
			if g.door_id == from:
				g.door_id = to
				hit = true
			if hit:
				n += 1
	return n


func _panel() -> PanelContainer:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.10, 0.11, 0.15, 0.95)
	style.border_color = Color(0.3, 0.34, 0.45)
	style.set_border_width_all(1)
	style.set_content_margin_all(8)
	panel.add_theme_stylebox_override("panel", style)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	panel.add_child(col)
	return panel


## A new wave starts EMPTY of ghosts, out of `door` (or any door), releasing at round start.
##
## Empty rather than pre-filled with one of everything: the dropdowns are how a wave is built,
## and a wave that arrives already holding nine kinds at weight 1 is the row this menu exists to
## get rid of. It does carry a sensible cadence, because nobody wants to set that first.
func _default_group(door: StringName) -> SpawnGroup:
	var g := SpawnGroup.new()
	g.count = Vector2i(8, 8)
	g.interval = Vector2(0.6, 0.6)
	if door != &"":
		g.door_id = door
	return g


func _add_round() -> WaveSpec:
	var w := WaveSpec.new()
	w.label = "Round %d" % (rounds.size() + 1)
	w.build_seconds = 20.0 if not rounds.is_empty() else 0.0
	w.add_group(_default_group(&""))
	rounds.append(w)
	return w


func _add_round_and_rebuild() -> void:
	_add_round()
	_rebuild()


func _move_round(i: int, by: int) -> void:
	var j := i + by
	if j < 0 or j >= rounds.size():
		return
	var tmp := rounds[i]
	rounds[i] = rounds[j]
	rounds[j] = tmp
	_rebuild()


## Move one wave within its round. The list's order IS the chain order, so this is what "make
## this the first wave at the gate" means.
func _move_group(spec: WaveSpec, i: int, by: int) -> void:
	var j := i + by
	if j < 0 or j >= spec.groups.size():
		return
	var tmp := spec.groups[i]
	spec.groups[i] = spec.groups[j]
	spec.groups[j] = tmp
	_rebuild()


# -------------------------------------------------------------------------------- actions

func _on_apply() -> void:
	applied.emit(_snapshot())
	_status.text = "applied %d rounds" % rounds.size()


func _on_apply_start() -> void:
	applied.emit(_snapshot())
	start_requested.emit()
	close()


## Hand out COPIES. The menu keeps editing its own list afterwards, and a director holding the
## same objects would see half-typed edits appear in a running night.
func _snapshot() -> Array[WaveSpec]:
	var out: Array[WaveSpec] = []
	for r in rounds:
		out.append(r.duplicate_spec())
	return out


## Where Save and Load go. A level file when the host named one — because a night belongs to a
## MAP, and a map is the thing that gets shared — and the standalone config otherwise.
func save_target() -> String:
	return level_path if not level_path.is_empty() else config_path


## Write the night out. Public because saving is not only a button: a host that autosaves on
## round end, or a workshop upload flow, needs the same call the button makes.
func save() -> bool:
	return _on_save()


## Read it back — the lanes too, when this is pointed at a level file.
func load_saved() -> bool:
	return _on_load()


func _on_save() -> bool:
	var ok := false
	if not level_path.is_empty():
		# The lanes go with it. A wave plan is bound to gates by id, so a level file holding the
		# rounds and not the graph they name would be half a map — and the half that cannot be
		# checked for sense.
		ok = TDLevelIO.save_level(level_path, graph, rounds, _health_for_save()) == OK
	else:
		ok = WaveSpec.save_list(rounds, config_path, {HEALTH_KEY: _health_for_save()})
	_status.text = ("saved to %s" % save_target() if ok
		else "could not write %s" % save_target())
	if ok:
		level_saved.emit(save_target())
	return ok


## StringName keys do not survive JSON, so the map is flattened to plain strings and floats.
func _health_for_save() -> Dictionary:
	var out := {}
	for id in objective_health:
		out[String(id)] = float(objective_health[id])
	return out


func _on_load() -> bool:
	var loaded: Array[WaveSpec] = []
	var health := {}
	if not level_path.is_empty():
		var level := TDLevelIO.load_level(level_path)
		# The graph is rebuilt in place, so everything already holding this LaneGraph — the view,
		# the field, a running director — keeps pointing at the same object.
		if graph != null:
			TDLevelIO.graph_from_level(level, graph)
		loaded = TDLevelIO.rounds_from_level(level)
		health = TDLevelIO.objective_health_from_level(level)
	else:
		loaded = WaveSpec.load_list(config_path)
		health = WaveSpec.load_extra(config_path, HEALTH_KEY)
	if loaded.is_empty() and health.is_empty():
		_status.text = "nothing saved at %s" % save_target()
		return false
	rounds = loaded
	if rounds.is_empty():
		_add_round()
	objective_health.clear()
	for id in health:
		var hp := float(health[id])
		objective_health[StringName(id)] = hp
		# Applied on load, not merely shown: a saved config that displayed the right number while
		# the level ran on the old one would be the most confusing possible outcome.
		objective_health_set.emit(StringName(id), hp)
	_rebuild()
	_status.text = "loaded %d rounds from %s" % [rounds.size(), save_target()]
	level_loaded.emit(save_target())
	return true


# -------------------------------------------------------------------------------- widgets

func _label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 13)
	l.modulate = Color(0.72, 0.75, 0.82)
	return l


func _button(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(on_press)
	return b


func _spin(lo: float, hi: float, step: float, value: float, on_change: Callable,
		width: int = 76) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	# Value BEFORE the connection, or building the row fires a change for every widget and a
	# rebuild writes the defaults back over the data it was built from.
	s.value = clampf(value, lo, hi)
	s.custom_minimum_size.x = width
	s.value_changed.connect(on_change)
	return s


func _spin_i(lo: int, hi: int, value: int, on_change: Callable, width: int = 70) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 1
	s.value = clampi(value, lo, hi)
	s.custom_minimum_size.x = width
	s.rounded = true
	s.value_changed.connect(func(v: float) -> void: on_change.call(int(v)))
	return s
