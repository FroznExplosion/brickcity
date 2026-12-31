extends RefCounted
## -- --gate=held (Docs/Inventory.md 17): what the hands hold in first person.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=held
##
## Each check is for:
##   * an empty hand shows no gun and no item (the starter gun that no slot
##     owned hung in the view for ever);
##   * the selected slot's item is the one in the right hand, and only it;
##   * a gun and an item take each other's place, neither left behind;
##   * a swing goes by and comes home; RMB with an item zooms nothing;
##   * the off-hand's item is on the left, up only, and gone when lowered.
## Pictures: user://dev/held_<item>.png, and all of them on held_all.png.

const ITEMS := [&"stone", &"pickaxe", &"mega_pickaxe", &"hoe", &"scythe", &"wrench", &"bucket", &"chest",
	&"carrot", &"watering_can", &"bow", &"arrow", &"key_red", &"iron_ingot", &"shield", &"water_source",
	&"oak_sapling", &"lever", &"grenade", &"workbench", &"wheat_seeds", &"cable", &"spawn_zombie", &"piece_slope",
	&"piece_slope_curved", &"piece_slope_tall3", &"piece_corner_in", &"piece_corner_out", &"piece_corner_inv_in", &"piece_corner_inv_out", &"piece_bracket",
	&"piece_spike", &"fence", &"tall_fence", &"fence_gate",
	&"and_gate", &"motor", &"cog", &"mechanical_drill", &"raw_pork"]

var _w: Node
var _fails := 0
var _all: Array[Image] = []


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _check(what: String, ok: bool) -> void:
	print("[held] %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1


## The picture, and a half-size copy for the sheet of them all (held_all.png).
func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = _w.get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	img.save_png(UserPaths.DEV + file)
	img.convert(Image.FORMAT_RGB8)
	img.resize(400, 225, Image.INTERPOLATE_LANCZOS)
	_all.append(img)


func _sheet() -> void:
	const ACROSS := 5
	var out := Image.create(400 * ACROSS, 225 * ceili(float(_all.size()) / ACROSS), false, Image.FORMAT_RGB8)
	for i in _all.size():
		@warning_ignore("integer_division")
		out.blit_rect(_all[i], Rect2i(0, 0, 400, 225), Vector2i(i % ACROSS * 400, i / ACROSS * 225))
	out.save_png(UserPaths.DEV + "held_all.png")
	print("[held] pictures: %s" % ProjectSettings.globalize_path(UserPaths.DEV + "held_all.png"))


## The guns drawn in the view.
func _guns() -> int:
	return _w.view.rig.find_children("*", "Node3D", true, false).filter(
			func(n): return n is GunInstance and n.is_visible_in_tree()).size()


## The items drawn on the view's rig.
func _items() -> int:
	return _w.view.rig.get_children().filter(func(n): return n.has_meta(&"view_holds") and not n is GunInstance and n.visible).size()


func _run() -> void:
	var w := _w
	var view: PlayerView = w.view
	var inv: Inventory = w.builder.inv
	await w._frames(60)
	w.cam.global_transform.basis = Basis.from_euler(Vector3(-0.15, 0.4, 0))
	var guns: Array = []
	for a in inv.all_addrs():
		if MineHands.is_gun(inv.get_slot(a)):
			guns.append(inv.get_slot(a))
	for i in 9:
		inv.hotbars[inv.active_hotbar][i] = null
	inv.offhand_up = false
	inv.select_slot(0)
	inv.changed.emit()
	await w._frames(60)
	_check("an empty hand: no gun, no item", _guns() == 0 and _items() == 0 and w.gun.gun == null)
	await _shot("held_empty.png")
	for id: StringName in ITEMS:
		_check("%s is in the catalog" % id, ItemCatalog.has(id))
		inv.hotbars[inv.active_hotbar][0] = ItemStack.make(id, 1)
		inv.changed.emit()
		await w._frames(45)
		_check("%s in the hand, alone" % id, w.hands.item_id == id and view.item_held() != null
				and _items() == 1 and _guns() == 0)
		await _shot("held_%s.png" % id)
	inv.hotbars[inv.active_hotbar][0] = ItemStack.make(&"pickaxe", 1)
	inv.changed.emit()
	await w._frames(45)
	var home: Vector3 = view.item_held().global_transform.origin - w.cam.global_position
	view.swing()
	var far := 0.0
	for i in 40:
		await w._frames(1)
		var d: float = (view.item_held().global_transform.origin - w.cam.global_position).distance_to(home)
		if d > far:
			far = d
		if i == 6:
			await _shot("held_swing.png")
	var back: float = (view.item_held().global_transform.origin - w.cam.global_position).distance_to(home)
	_check("a swing goes out (%.2f m) and comes home (%.3f)" % [far, back], far > 0.05 and back < 0.03)
	_check("an item has no sights", w.player.hold_aim)
	_check("the kit has a gun to take", not guns.is_empty())
	if not guns.is_empty():
		inv.hotbars[inv.active_hotbar][1] = guns[0]
		inv.select_slot(1)
		inv.changed.emit()
		await w._frames(60)
		_check("a gun in its place: one gun, no item", _guns() == 1 and _items() == 0 and view.item_held() == null)
		await _shot("held_gun.png")
		inv.select_slot(0)
		await w._frames(60)
		_check("and the item again: no gun left", _guns() == 0 and _items() == 1)
	# Slots flicked through faster than a swap: the last one is what is held.
	inv.hotbars[inv.active_hotbar][2] = ItemStack.make(&"bucket", 1)
	inv.changed.emit()
	for i in 9:
		inv.select_slot(i % 3)
		await w._frames(3)
	inv.select_slot(2)
	await w._frames(60)
	_check("flicked through: the last one, alone", w.hands.item_id == &"bucket" and _items() == 1 and _guns() == 0)
	inv.offhands[inv.active_offhand] = ItemStack.make(&"wood", 5)
	inv.offhand_up = true
	inv.select_slot(0)
	inv.changed.emit()
	await w._frames(45)
	_check("the off-hand's block on the left, the left arm on it", w.hands.off_item_view.get_child_count() == 1
			and view.off_held != null and _items() == 1)
	await _shot("held_offhand.png")
	inv.offhand_up = false
	inv.changed.emit()
	await w._frames(10)
	_check("lowered, it is gone", w.hands.off_item_view.get_child_count() == 0 and view.off_held == null)
	_sheet()
	print("[held] %s" % ("passed" if _fails == 0 else "%d FAILED" % _fails))
	w.get_tree().quit(1 if _fails > 0 else 0)
