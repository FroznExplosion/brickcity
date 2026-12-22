extends SceneTree
## The inventory's controls and its two views (Docs/Inventory.md 18), driven
## the player's way: real mouse, key and pad events into the real screen.
##
##   kept       a backpack's contents (and the very stack) survive a right
##              click, Q, a right-drag: they were lost (18.5)
##   views      creative mode opens on the item list and the bin, the survival
##              tab has the crafting; survival mode has no creative tab
##   delete     a held stack on the list, on the panel beside the slots, on the
##              bin, by drag and drop; the bin gives it back; Shift + bin
##   mouse      click-and-carry, half, one, spreads (left, right, middle), a
##              press-move-release, the sweep, twice, the wheel, outside
##   keys       1-9 (also from the list), Shift + 1-9, Q, Ctrl + Q, Escape to
##              where it came from, R, T
##   chest      list beside it (creative), stack the same, take / put all, a
##              backpack put down worn from its screen
##   pad        Y twice, LT, RT, the d-pad held and round a row's end, the
##              stick let go settles on a slot, the sticks' clicks
##
## Headless; prints INV-CONTROLS PASS/FAIL.

var _fails: Array[String] = []
var _oks := 0
var host: _Host
var inv: Inventory
var scr: InventoryScreen


func _ok(what: String, cond: bool) -> void:
	if cond:
		_oks += 1
		print("  ok   ", what)
	else:
		_fails.append(what)
		print("  FAIL ", what)


class _Host extends Node:
	var thrown: Array = []
	var closed := 0
	var worn := ""
	func stations_near() -> Array:
		return []
	func drop_from_player(s) -> void:
		thrown.append(s)
	func inventory_closed() -> void:
		closed += 1
	func take_backpack(key: String) -> void:
		worn = key


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


static func A(area: StringName, i := 0) -> Dictionary:
	return Inventory.addr(area, i)


static func S(id: StringName, n := 1) -> ItemStack:
	return ItemStack.make(id, n)


## A fresh screen on an empty inventory.
func _open(creative: bool, chest: Array = [], item := &"chest", rules := "") -> void:
	if is_instance_valid(scr):
		scr.queue_free()
		await _frames(2)
	inv = Inventory.new()
	inv.creative = creative
	host.thrown.clear()
	host.closed = 0
	if not chest.is_empty():
		inv.open_chest("k", chest, "Chest", rules, item)
	InventoryScreen.creative_view = true
	InventoryScreen.catalog_tab = "all"
	scr = InventoryScreen.new()
	scr.setup(inv, host)
	root.add_child(scr)
	await _frames(5)


func _move(p: Vector2, mask := 0) -> void:
	var m := InputEventMouseMotion.new()
	m.position = p
	m.global_position = p
	m.button_mask = mask
	Input.parse_input_event(m)
	await _frames(1)


func _btn(p: Vector2, b: MouseButton, down: bool, shift := false, twice := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = b
	e.position = p
	e.global_position = p
	e.pressed = down
	e.shift_pressed = shift
	e.double_click = twice
	e.button_mask = (1 << (b - 1)) if down else 0
	Input.parse_input_event(e)
	await _frames(1)


func _click(p: Vector2, b := MOUSE_BUTTON_LEFT, shift := false, twice := false) -> void:
	await _move(p)
	await _btn(p, b, true, shift, twice)
	await _btn(p, b, false, shift)


## Press at the first, straight to each of the rest, let go at the last.
func _drag(pts: Array, b := MOUSE_BUTTON_LEFT, shift := false, hold_ms := 0) -> void:
	await _move(pts[0])
	await _btn(pts[0], b, true, shift)
	if hold_ms > 0:
		await create_timer(hold_ms / 1000.0).timeout
	for p in pts.slice(1):
		await _move(p, 1 << (b - 1))
	await _btn(pts[-1], b, false, shift)


func _key(code: Key, shift := false, ctrl := false) -> void:
	for down in [true, false]:
		var k := InputEventKey.new()
		k.keycode = code
		k.physical_keycode = code
		k.pressed = down
		k.shift_pressed = shift
		k.ctrl_pressed = ctrl
		Input.parse_input_event(k)
		await _frames(1)


func _pad(b: JoyButton, down: bool) -> void:
	var e := InputEventJoypadButton.new()
	e.button_index = b
	e.pressed = down
	Input.parse_input_event(e)
	await _frames(2)


func _tap(b: JoyButton) -> void:
	await _pad(b, true)
	await _pad(b, false)


func _axis(a: JoyAxis, v: float) -> void:
	var e := InputEventJoypadMotion.new()
	e.axis = a
	e.axis_value = v
	Input.parse_input_event(e)
	await _frames(2)


func _at(a: Dictionary) -> Vector2:
	return (scr.call("_slot_for", a) as InvSlot).get_global_rect().get_center()


## A catalog slot in sight.
func _item(id: StringName) -> InvSlot:
	for c in (scr.get("_creative_grid") as Node).get_children():
		if (c as InvSlot).item_id == id and (c as InvSlot).visible:
			(scr.get("_creative_scroll") as ScrollContainer).ensure_control_visible(c)
			return c
	return null


func _item_at(id: StringName) -> Vector2:
	var s := _item(id)
	await _frames(2)
	return s.get_global_rect().get_center()


func _is(s: ItemStack, id: StringName, n: int) -> bool:
	return s != null and s.id == id and s.count == n


func _shown(node: String) -> bool:
	return (scr.get(node) as Control).is_visible_in_tree()


func _run() -> void:
	ItemCatalog.load_all()
	RecipeBook.load_all()
	root.size = Vector2i(1280, 720)
	host = _Host.new()
	root.add_child(host)
	await _frames(2)
	await _kept()
	await _views()
	await _categories()
	await _delete()
	await _mouse()
	await _keys()
	await _chest()
	await _pads()
	print("[inv-controls] INV-CONTROLS %s (%d ok, %d failed)%s" % ["PASS" if _fails.is_empty() else "FAIL", _oks,
			_fails.size(), "" if _fails.is_empty() else ": " + ", ".join(_fails)])
	quit(0 if _fails.is_empty() else 1)


func _kept() -> void:
	print("kept")
	await _open(false)
	var bag := Inventory.make_backpack(&"small_backpack", [S(&"stone", 7)])
	inv.hotbars[0][0] = bag
	inv.changed.emit()
	await _click(_at(A(&"hotbar_0", 0)), MOUSE_BUTTON_RIGHT)
	_ok("right click on a backpack holds that backpack, its stone in it", inv.cursor == bag and _is(bag.contents[0], &"stone", 7))
	await _click(_at(A(&"hotbar_0", 1)), MOUSE_BUTTON_RIGHT)
	_ok("... right click puts the same one down", inv.hotbars[0][1] == bag and _is(bag.contents[0], &"stone", 7))
	inv.cursor = S(&"sand", 5)
	await _click(_at(A(&"hotbar_0", 1)), MOUSE_BUTTON_RIGHT)
	_ok("right click on it with sand held: the sand goes in", inv.cursor == null and _is(bag.contents[1], &"sand", 5))
	var tip: Array = scr.tip_lines(scr.call("_slot_for", A(&"hotbar_0", 1)))
	_ok("its tooltip lists what is in it", str(tip).contains("Sand") and str(tip).contains("Stone"))
	await _move(_at(A(&"hotbar_0", 1)))
	await _key(KEY_Q)
	_ok("Q throws it with its contents", host.thrown.size() == 1 and host.thrown[0] == bag and _is(bag.contents[0], &"stone", 7))


func _views() -> void:
	print("views")
	await _open(true)
	_ok("creative mode opens on the item list, the bin on the right, no crafting", scr.page == "creative"
			and _shown("_creative_scroll") and _shown("_creative_box") and _shown("_trash") and not _shown("_craft_box"))
	await _click((scr.get("_here_tab") as Control).get_global_rect().get_center())
	_ok("the survival tab: the recipe book and the crafting grid, no bin", scr.page == "recipes" and _shown("_craft_box")
			and _shown("_book_scroll") and not _shown("_creative_box"))
	await _click((scr.get("_creative_btn") as Control).get_global_rect().get_center())
	_ok("... and back", scr.page == "creative" and _shown("_creative_box"))
	await _click((scr.get("_tabs")["tools"] as Control).get_global_rect().get_center())
	_ok("a category tab narrows the list (a pickaxe, no stone)", _item(&"pickaxe") != null and _item(&"stone") == null)
	inv.cursor = S(&"stone", 3)
	inv.creative = false
	inv.changed.emit()
	await _frames(3)
	_ok("the world set to survival while open: the list is gone, nothing lost", scr.page == "recipes"
			and not _shown("_creative_scroll") and _is(inv.cursor, &"stone", 3))
	await _open(false)
	_ok("survival mode: no creative tab, no list, no spawn or editor tab", not _shown("_creative_btn") and not _shown("_creative_box")
			and not (scr.get("_tabs")["spawn"] as Control).visible and not (scr.get("_tabs")["editor"] as Control).visible
			and _shown("_craft_box"))


## Docs/Inventory.md 19: small categories, a tab for each; a search looks in all.
func _categories() -> void:
	print("categories")
	var n := {}
	var loose: Array = []
	for id in ItemCatalog.ids():
		var d := ItemCatalog.get_def(id)
		if str(d.get("kind", "")) == "spawner":
			continue
		var c := RecipeBook.category_of_item(id)
		n[c] = int(n.get(c, 0)) + 1
		if str(d.get("kind", "")) == "device" and not RecipeBook._tab_of.has(id):
			loose.append(id)
	_ok("every category has items, none over 30 (%s)" % str(n), n.size() == RecipeBook.CATEGORIES.size()
			and n.values().all(func(k): return k <= 30))
	_ok("every device is named in the item_tabs table (not: %s)" % str(loose), loose.is_empty())
	var ghosts: Array = RecipeBook._tab_of.keys().filter(func(id): return not ItemCatalog.has(id))
	_ok("the table names no item that is not there (%s)" % str(ghosts), ghosts.is_empty())
	await _open(true)
	var tabs: Dictionary = scr.get("_tabs")
	var panel := (scr.get("_left") as Control).get_global_rect()
	for c in RecipeBook.CATEGORIES:
		var t := tabs[c] as Control
		await _click(t.get_global_rect().get_center())
		var shown: Array = (scr.get("_creative_grid") as Node).get_children().filter(func(s): return s.visible)
		_ok("%s: a click shows its %d items, only those, all in sight" % [c, n[c]], scr.book_tab == c and shown.size() == n[c]
				and shown.all(func(s): return RecipeBook.category_of_item(s.item_id) == c and panel.encloses(s.get_global_rect()))
				and (t as McStyle.Tab).on)
	var search := scr.get("_search") as LineEdit
	search.text = "pickaxe"
	search.text_changed.emit("pickaxe")
	await _frames(2)
	_ok("a search from the puzzles' tab finds a pickaxe", _item(&"pickaxe") != null and (tabs["all"] as McStyle.Tab).on)
	await _click((tabs["traps"] as Control).get_global_rect().get_center())
	_ok("... a tab clicked ends the search", search.text.is_empty() and _item(&"spike_strip") != null and _item(&"pickaxe") == null)
	scr.queue_free()
	await _frames(2)
	scr = InventoryScreen.new()
	scr.setup(inv, host)
	root.add_child(scr)
	await _frames(4)
	_ok("opened again: the same category", scr.book_tab == "traps")
	await _click((scr.get("_here_tab") as Control).get_global_rect().get_center())
	_ok("the recipe book has its own: all; no tab for crops, which no recipe makes", scr.book_tab == "all"
			and not (scr.get("_tabs")["food"] as Control).visible and (scr.get("_tabs")["logic"] as Control).visible)
	await _click((scr.get("_tabs")["logic"] as Control).get_global_rect().get_center())
	_ok("a category in the recipe book: the AND gate's recipe, no lever", scr.recipe_cell("AND gate") != null
			and scr.recipe_cell("Lever") == null)


func _delete() -> void:
	print("delete")
	await _open(true)
	var stone := await _item_at(&"stone")
	await _click(stone)
	_ok("a click on the list: a full stack in the hand", _is(inv.cursor, &"stone", 999) and _shown("_cursor"))
	await _move(_at(A(&"main", 4)))
	var cv: Control = scr.get("_cursor")
	_ok("... that follows the mouse", (cv.position + cv.size * 0.5).distance_to(_at(A(&"main", 4))) < 1.0)
	await _click(await _item_at(&"sand"))
	_ok("put on another item of the list: deleted", inv.cursor == null)
	inv.cursor = S(&"gravel", 9)
	var title := (scr.get("_book_title") as Control).get_global_rect()
	await _click(Vector2(title.position.x + 12, title.get_center().y))
	_ok("put on the panel beside the slots: deleted", inv.cursor == null)
	await _click(_at(A(&"trash")))
	_ok("a click on the bin takes it back", _is(inv.cursor, &"gravel", 9))
	await _click(_at(A(&"trash")), MOUSE_BUTTON_RIGHT)
	_ok("right click on the bin: one of it", _is(inv.cursor, &"gravel", 8))
	await _click(_at(A(&"trash")))
	inv.main[3] = S(&"clay", 40)
	inv.changed.emit()
	await _drag([_at(A(&"main", 3)), stone], MOUSE_BUTTON_LEFT, false, 230)
	_ok("dragged from a slot onto the list and let go: deleted", inv.cursor == null and inv.main[3] == null)
	await _click(await _item_at(&"stone"), MOUSE_BUTTON_LEFT, true)
	_ok("Shift + click on the list: straight into the inventory", inv.cursor == null and _is(inv.hotbars[0][0], &"stone", 999))
	await _click(stone, MOUSE_BUTTON_RIGHT)
	await _click(stone, MOUSE_BUTTON_RIGHT)
	_ok("right click takes one, again one more", _is(inv.cursor, &"stone", 2))
	await _click(_at(A(&"main", 8)))
	inv.main[2] = S(&"sand", 5)
	await _click(_at(A(&"trash")), MOUSE_BUTTON_LEFT, true)
	_ok("Shift + bin empties everything, the worn backpack stays", inv.hotbars[0][0] == null and inv.main[8] == null
			and inv.main[2] == null and inv.backpack != null)
	await _click(_at(A(&"trash")))
	_ok("... and the bin gives it all back where it was", _is(inv.hotbars[0][0], &"stone", 999) and _is(inv.main[8], &"stone", 2)
			and _is(inv.main[2], &"sand", 5) and inv.trash.is_empty())


func _mouse() -> void:
	print("mouse")
	await _open(false)
	inv.main[0] = S(&"stone", 64)
	inv.changed.emit()
	await _click(_at(A(&"main", 0)))
	_ok("a click picks the stack up, the slot is empty", _is(inv.cursor, &"stone", 64) and inv.main[0] == null)
	await _drag([_at(A(&"main", 0)), _at(A(&"main", 3))])
	_ok("dragged fast over four slots: 16 in each, none skipped", range(4).all(func(i): return _is(inv.main[i], &"stone", 16))
			and inv.cursor == null)
	await _click(_at(A(&"main", 0)), MOUSE_BUTTON_RIGHT)
	_ok("right click takes half", _is(inv.cursor, &"stone", 8) and _is(inv.main[0], &"stone", 8))
	await _drag([_at(A(&"main", 9)), _at(A(&"main", 11))], MOUSE_BUTTON_RIGHT)
	_ok("dragged with the right button: one in each", range(9, 12).all(func(i): return _is(inv.main[i], &"stone", 1))
			and _is(inv.cursor, &"stone", 5))
	await _move(_at(A(&"main", 18)))
	await _btn(_at(A(&"main", 18)), MOUSE_BUTTON_LEFT, true)
	await _move(_at(A(&"main", 20)), 1)
	_ok("while dragging the hand shows what would be left (5 over 3: 2)", inv.drag_left() == 2)
	await _btn(_at(A(&"main", 20)), MOUSE_BUTTON_RIGHT, true)
	await _btn(_at(A(&"main", 20)), MOUSE_BUTTON_RIGHT, false)
	await _btn(_at(A(&"main", 20)), MOUSE_BUTTON_LEFT, false)
	_ok("the other button calls the drag off", _is(inv.cursor, &"stone", 5) and inv.main[18] == null)
	await _key(KEY_ESCAPE)
	_ok("Escape: back onto the stack it came from", inv.cursor == null and _is(inv.main[0], &"stone", 13) and host.closed == 0)
	await _click(_at(A(&"main", 0)))
	await _click(_at(A(&"main", 0)), MOUSE_BUTTON_LEFT, false, true)
	_ok("a double click gathers all 64", _is(inv.cursor, &"stone", 64) or _is(inv.main[0], &"stone", 64))
	inv.cursor = null
	for i in 27:
		inv.main[i] = null
	inv.main[0] = S(&"sand", 3)
	inv.main[5] = S(&"clay", 4)
	inv.changed.emit()
	await _drag([_at(A(&"main", 0)), _at(A(&"main", 5))], MOUSE_BUTTON_LEFT, false, 230)
	_ok("press, move, let go on another item: the two change places", _is(inv.main[5], &"sand", 3) and _is(inv.main[0], &"clay", 4)
			and inv.cursor == null)
	await _drag([_at(A(&"main", 0)), _at(A(&"main", 1))])
	_ok("a quick click that slips onto the next slot still carries", _is(inv.cursor, &"clay", 4) and inv.main[1] == null)
	await _click(Vector2(6, 360), MOUSE_BUTTON_RIGHT)
	_ok("right click outside throws one", _is(inv.cursor, &"clay", 3) and host.thrown.size() == 1 and host.thrown[0].count == 1)
	await _click(Vector2(6, 360))
	_ok("a click outside throws the rest", inv.cursor == null and host.thrown.size() == 2 and host.thrown[1].count == 3)
	for i in 4:
		inv.main[i] = S([&"stone", &"sand", &"clay", &"gravel"][i], 10)
	inv.main[5] = null
	inv.changed.emit()
	await _drag([_at(A(&"main", 0)), _at(A(&"main", 2))], MOUSE_BUTTON_LEFT, true)
	_ok("Shift held over three slots moves the three, not the fourth", inv.main[0] == null and inv.main[1] == null and inv.main[2] == null
			and _is(inv.main[3], &"gravel", 10) and _is(inv.hotbars[0][0], &"stone", 10) and _is(inv.hotbars[0][2], &"clay", 10))
	inv.main[8] = ItemStack.make(&"gravel", 999)
	inv.changed.emit()
	await _click(_at(A(&"main", 3)), MOUSE_BUTTON_LEFT, true)
	await _click(_at(A(&"main", 3)), MOUSE_BUTTON_LEFT, true, true)
	_ok("Shift + double click: every stack of gravel", inv.main[3] == null and inv.main[8] == null)
	await _click(_at(A(&"hotbar_0", 0)), MOUSE_BUTTON_WHEEL_DOWN)
	_ok("wheel down: one stone to the other side", _is(inv.hotbars[0][0], &"stone", 9) and _is(inv.main[0], &"stone", 1))
	await _click(_at(A(&"hotbar_0", 0)), MOUSE_BUTTON_WHEEL_UP)
	_ok("wheel up: back", _is(inv.hotbars[0][0], &"stone", 10) and inv.main[0] == null)
	await _open(true)
	inv.cursor = S(&"chest", 1)
	await _drag([_at(A(&"main", 0)), _at(A(&"main", 2))], MOUSE_BUTTON_MIDDLE)
	_ok("creative, the middle button dragged: a full stack in each", range(3).all(func(i): return _is(inv.main[i], &"chest", 64))
			and _is(inv.cursor, &"chest", 1))


func _keys() -> void:
	print("keys")
	await _open(true)
	await _move(await _item_at(&"sand"))
	await _key(KEY_4)
	_ok("4 over the list: a full stack in hotbar slot 4", _is(inv.hotbars[0][3], &"sand", 999))
	await _move(_at(A(&"hotbar_0", 3)))
	await _key(KEY_6, true)
	_ok("Shift + 6: to slot 6 of the other bar", inv.hotbars[0][3] == null and _is(inv.hotbars[1][5], &"sand", 999))
	await _move(_at(A(&"hotbar_1", 5)))
	await _key(KEY_Q)
	await _key(KEY_Q, false, true)
	_ok("Q throws one, Ctrl + Q the rest", host.thrown.size() == 2 and host.thrown[0].count == 1 and host.thrown[1].count == 998
			and inv.hotbars[1][5] == null)
	inv.main[2] = S(&"clay", 5)
	inv.main[4] = S(&"pickaxe", 1)
	inv.main[7] = S(&"stone", 900)
	inv.main[9] = S(&"clay", 6)
	inv.main[20] = S(&"stone", 200)
	inv.hotbars[0][0] = S(&"gravel", 1)
	inv.changed.emit()
	await _move(_at(A(&"main", 12)))
	await _key(KEY_R)
	var first := inv.main.duplicate()
	var got := inv.main.filter(func(s): return s != null).map(func(s): return "%s %d" % [s.id, s.count])
	_ok("R sorts: stacks merged, biggest first, blocks before tools, the hotbar left alone (%s)" % str(got),
			got.size() == 4 and got[3] == "pickaxe 1" and got.has("clay 11") and got.has("stone 999")
			and got.find("stone 101") == got.find("stone 999") + 1 and inv.main[3] != null
			and _is(inv.hotbars[0][0], &"gravel", 1))
	await _key(KEY_R)
	_ok("... again: nothing moves", inv.main == first)
	await _click(_at(A(&"main", 0)))
	await _key(KEY_E)
	_ok("E with a stack held closes, the stack back in its slot", host.closed == 1 and inv.cursor == null and inv.main[0] == first[0])


func _chest() -> void:
	print("chest")
	var slots := Inventory._empty(27)
	slots[4] = S(&"stone", 10)
	slots[6] = S(&"sand", 2)
	await _open(true, slots)
	_ok("creative at a chest: the item list beside it, no bin, no crafting", _shown("_chest_box") and _shown("_creative_scroll")
			and not _shown("_creative_box") and not _shown("_craft_box"))
	await _click(await _item_at(&"gravel"), MOUSE_BUTTON_LEFT, true)
	_ok("Shift + click on the list fills the chest", _is(slots[0], &"gravel", 999) and inv.hotbars[0][0] == null)
	inv.main[0] = S(&"stone", 5)
	inv.main[1] = S(&"clay", 5)
	inv.hotbars[0][1] = S(&"sand", 5)
	inv.changed.emit()
	await _key(KEY_T)
	_ok("T: the stone joins the chest's, the clay and the hotbar's sand stay", _is(slots[4], &"stone", 15) and inv.main[0] == null
			and _is(inv.main[1], &"clay", 5) and _is(inv.hotbars[0][1], &"sand", 5))
	await _click((scr.find_child("TakeAll", true, false) as Control).get_global_rect().get_center())
	_ok("take all: the chest empty, the sand on the hotbar's sand", slots.all(func(s): return s == null)
			and _is(inv.hotbars[0][1], &"sand", 7))
	await _click((scr.find_child("PutAll", true, false) as Control).get_global_rect().get_center())
	_ok("put all: the storage empty, the hotbar kept", inv.main.all(func(s): return s == null) and _is(inv.hotbars[0][1], &"sand", 7)
			and slots.filter(func(s): return s != null).size() == 3)
	var at: int = range(27).filter(func(i): return slots[i] != null)[0]
	var took: ItemStack = slots[at]
	await _click(_at(A(&"chest", at)))
	await _key(KEY_ESCAPE)
	_ok("Escape puts a stack taken from the chest back in it", slots[at] == took)
	await _click(_at(A(&"chest", at)))
	await _key(KEY_E)
	_ok("closing takes it along instead", slots[at] == null and inv.main.has(took))
	_ok("a chest has no Wear button", not (scr.get("_wear_btn") as Control).visible)
	await _open(false, Inventory._empty(9), &"small_backpack")
	_ok("survival at a backpack put down: its 9 slots, no list", not _shown("_left_col") and _shown("_chest_box")
			and inv.area_size(&"chest") == 9)
	await _click((scr.get("_wear_btn") as Control).get_global_rect().get_center())
	_ok("... Wear puts it on", host.worn == "k")
	var fire := Inventory._empty(3)
	fire[2] = S(&"iron_ingot", 2)
	await _open(true, fire, &"furnace", "furnace")
	_ok("a furnace opens on its recipes, creative too", _shown("_furnace_box") and scr.page == "recipes" and _shown("_book_scroll"))
	await _key(KEY_R)
	_ok("... and is never sorted", _is(fire[2], &"iron_ingot", 2))


func _pads() -> void:
	print("pad")
	await _open(false)
	for i in 3:
		inv.main[i] = S(&"stone", 10)
	inv.main[3] = S(&"sand", 10)
	# Stacks of one kind that do not merge into one: Y twice must move both.
	inv.main[1] = S(&"stone", 999)
	inv.changed.emit()
	var pad: PadCursor = scr.get("_pad_cursor")
	pad.go_to(_at(A(&"main", 0)))
	await _frames(1)
	await _tap(JOY_BUTTON_Y)
	await _tap(JOY_BUTTON_Y)
	_ok("Y twice: all the stone, not the sand", range(3).all(func(i): return inv.main[i] == null) and _is(inv.main[3], &"sand", 10))
	pad.go_to(_at(A(&"main", 3)))
	await _frames(1)
	await _axis(JOY_AXIS_TRIGGER_LEFT, 0.8)
	await _axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
	_ok("LT throws one", host.thrown.size() == 1 and _is(inv.main[3], &"sand", 9))
	await _axis(JOY_AXIS_TRIGGER_LEFT, 0.8)
	await create_timer(0.45).timeout
	await _axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
	_ok("LT held throws the stack, once", host.thrown.size() == 2 and host.thrown[1].count == 9 and inv.main[3] == null)
	pad.go_to(_at(A(&"main", 8)))
	await _frames(1)
	var y0 := pad.pos.y
	await _tap(JOY_BUTTON_DPAD_RIGHT)
	_ok("the d-pad past a row's end comes round to its other end", absf(pad.pos.y - y0) < 1.0 and pad.pos.x < _at(A(&"main", 0)).x + 1.0)
	pad.go_to(_at(A(&"main", 0)))
	await _frames(1)
	await _pad(JOY_BUTTON_DPAD_RIGHT, true)
	await create_timer(0.62).timeout
	await _pad(JOY_BUTTON_DPAD_RIGHT, false)
	_ok("the d-pad held goes on (3 slots or more)", pad.pos.x > _at(A(&"main", 3)).x - 2.0)
	var rest := _at(A(&"main", 13))
	pad.go_to(rest + Vector2(9, -7))
	pad.stick(Vector2(0.5, 0), 0.0)
	pad.stick(Vector2.ZERO, 0.016)
	await create_timer(0.5).timeout
	_ok("the stick let go: the pointer settles on the slot (%.1f px off)" % pad.pos.distance_to(rest), pad.pos.distance_to(rest) < 1.5)
	var seen := []
	for i in 4:
		await _axis(JOY_AXIS_TRIGGER_RIGHT, 0.9)
		await _axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
		for n in ["_left", "_craft_box", "_storage_grid"]:
			if (scr.get(n) as Control).get_global_rect().has_point(pad.pos):
				seen.append(n)
		if (scr.find_child("Hands", true, false) as Control).get_global_rect().has_point(pad.pos):
			seen.append("hands")
	_ok("RT: the hands, the list, the crafting, the storage (%s)" % str(seen), seen == ["hands", "_left", "_craft_box", "_storage_grid"])
	_ok("... back where it was in the storage", pad.pos.distance_to(rest) < 1.5)
	inv.main[5] = S(&"clay", 5)
	inv.cursor = S(&"stone", 9)
	inv.changed.emit()
	pad.go_to(_at(A(&"main", 20)))
	await _frames(1)
	await _pad(JOY_BUTTON_X, true)
	await _tap(JOY_BUTTON_DPAD_RIGHT)
	await _tap(JOY_BUTTON_DPAD_RIGHT)
	await _pad(JOY_BUTTON_X, false)
	_ok("X held over three slots: one in each", range(20, 23).all(func(i): return _is(inv.main[i], &"stone", 1)) and _is(inv.cursor, &"stone", 6))
	await _tap(JOY_BUTTON_B)
	await _tap(JOY_BUTTON_RIGHT_STICK)
	_ok("the right stick's click sorts", inv.cursor == null and inv.main[0] != null and inv.main[1] != null and inv.main[5] == null)
	InputDefaults.pad_last = true
	_ok("the hint line names the pad's buttons", "\n".join(scr.call("_hints")).contains("B: close"))
	InputDefaults.pad_last = false
	_ok("... and the keyboard's", "\n".join(scr.call("_hints")).contains("E: close"))
	await _open(true)
	pad = scr.get("_pad_cursor")
	pad.go_to(await _item_at(&"stone"))
	await _frames(1)
	for i in 14:
		await _tap(JOY_BUTTON_DPAD_DOWN)
		await _frames(3)
	var sc: ScrollContainer = scr.get("_creative_scroll")
	_ok("the d-pad down the list scrolls it and stays in it (%d px)" % sc.scroll_vertical, sc.scroll_vertical > 0
			and sc.get_global_rect().has_point(pad.pos))
	await _tap(JOY_BUTTON_A)
	_ok("... and A takes the item there", inv.cursor != null)
	await _tap(JOY_BUTTON_A)
	await create_timer(0.4).timeout
	await _tap(JOY_BUTTON_A)
	_ok("A on the list again deletes it", inv.cursor == null)
