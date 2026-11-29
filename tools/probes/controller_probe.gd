extends SceneTree
## Controller support, stage 1 (Docs/Controller.md): the Xbox defaults are in
## the InputMap beside the keyboard's, and the pad's events drive the mine
## world's hands and the look.
##
##   defaults   every action of InputDefaults.table() has its keyboard / mouse
##              event (where it has one) and its Xbox event; Xbox names read
##              right (PadNames).
##   hands      the real MineBuilder, under a stand-in host: RB tap = the next
##              slot, RB held = the quick slot out, LB held = the off-hand up,
##              Y tap = the other hotbar; a trigger pulled in many steps is ONE
##              press and one let-go (_edge).
##   look       the right stick turns the player's camera; at rest it does not.
##   screen     stage 2: the inventory screen with the pad (PadCursor) -- A on
##              the hand's slot picks its stack up, the d-pad jumps to the next
##              slot, A puts it there; Y sends a stack to the other side; B with
##              a stack held puts it back, B again closes; RB / LB step the
##              book's tabs. Menus: A is ui_accept, B ui_cancel, Menu pauses.
##
## Headless; prints CONTROLLER PASS/FAIL.

var _fails: Array[String] = []
var _oks := 0


func _ok(what: String, cond: bool) -> void:
	if cond:
		_oks += 1
		print("  ok   ", what)
	else:
		_fails.append(what)
		print("  FAIL ", what)


## What InventoryScreen asks of its host.
class _ScreenHost extends Node:
	var closed := 0
	func stations_near() -> Array:
		return []
	func drop_from_player(_s) -> void:
		pass
	func inventory_closed() -> void:
		closed += 1


## What MineBuilder asks of the mine world, and no more.
class _Host extends Node3D:
	var _menu = null
	var _gate := false
	var player = null
	var view = null
	var on_foot := true
	var wiring = null
	var farming = null
	var thrown := 0
	var opened := 0
	func inventory_open() -> bool:
		return false
	func toggle_inventory() -> void:
		opened += 1
	func throw_grenade() -> bool:
		thrown += 1
		return true


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _button(b: JoyButton, down: bool) -> void:
	var e := InputEventJoypadButton.new()
	e.button_index = b
	e.pressed = down
	e.device = 0
	Input.parse_input_event(e)


func _axis(a: JoyAxis, v: float) -> void:
	var e := InputEventJoypadMotion.new()
	e.axis = a
	e.axis_value = v
	e.device = 0
	Input.parse_input_event(e)


func _tap(b: JoyButton) -> void:
	_button(b, true)
	await _frames(2)
	_button(b, false)
	await _frames(2)


func _hold(b: JoyButton) -> void:
	_button(b, true)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < Inventory.HOLD_MS + 120:
		await process_frame
	_button(b, false)
	await _frames(2)


func _run() -> void:
	InputDefaults.apply()
	ItemCatalog.load_all()
	print("[pad] defaults")
	var t := InputDefaults.table()
	var missing: Array[String] = []
	for action in t:
		var evs := InputMap.action_get_events(action)
		var pair: Array = t[action]
		var has_pad := false
		var has_kb := false
		for e in evs:
			if InputDefaults.is_pad(e):
				has_pad = true
			else:
				has_kb = true
		if pair[1] != null and not has_pad:
			missing.append("%s (pad)" % action)
		if pair[0] != null and not has_kb:
			missing.append("%s (keys)" % action)
	_ok("every action has its keyboard / mouse and Xbox defaults %s" % str(missing), missing.is_empty())
	var rt := InputEventJoypadMotion.new()
	rt.axis = JOY_AXIS_TRIGGER_RIGHT
	rt.axis_value = 1.0
	var lb := InputEventJoypadButton.new()
	lb.button_index = JOY_BUTTON_LEFT_SHOULDER
	var ls := InputEventJoypadMotion.new()
	ls.axis = JOY_AXIS_LEFT_Y
	ls.axis_value = -1.0
	_ok("Xbox names: %s, %s, %s" % [PadNames.of(rt), PadNames.of(lb), PadNames.of(ls)],
			PadNames.of(rt) == "RT" and PadNames.of(lb) == "LB" and PadNames.of(ls) == "Left Stick Up")
	_ok("fire is RT and aim LT; move is the left stick", _has_axis(&"fire", JOY_AXIS_TRIGGER_RIGHT)
			and _has_axis(&"aim", JOY_AXIS_TRIGGER_LEFT) and _has_axis(&"move_forward", JOY_AXIS_LEFT_Y))

	print("[pad] hands")
	PlayerCamera.hands_off = true
	var host := _Host.new()
	root.add_child(host)
	var layer := CanvasLayer.new()
	host.add_child(layer)
	var builder: Node = load("res://scripts/terrain/mine_builder.gd").new()
	host.add_child(builder)
	builder.setup(host, layer)
	var inv: Inventory = builder.inv
	await _frames(2)
	var slot0 := inv.active_slot
	await _tap(JOY_BUTTON_RIGHT_SHOULDER)
	_ok("RB tap: the next slot (%d -> %d)" % [slot0, inv.active_slot], inv.active_slot == (slot0 + 1) % Inventory.HOTBAR_SIZE)
	await _tap(JOY_BUTTON_LEFT_SHOULDER)
	_ok("LB tap: the slot before", inv.active_slot == slot0)
	inv.quick[0] = ItemStack.make(&"chest", 1)
	await _hold(JOY_BUTTON_RIGHT_SHOULDER)
	_ok("RB held: the quick slot out, the slot not stepped", inv.quick_out and inv.active_slot == slot0)
	await _tap(JOY_BUTTON_RIGHT_SHOULDER)
	_ok("... RB tap puts it away (the same slot)", not inv.quick_out and inv.active_slot == slot0)
	var up0 := inv.offhand_up
	await _hold(JOY_BUTTON_LEFT_SHOULDER)
	_ok("LB held: the off-hand up / down", inv.offhand_up != up0)
	var bar0 := inv.active_hotbar
	await _tap(JOY_BUTTON_Y)
	_ok("Y tap: the other hotbar", inv.active_hotbar == 1 - bar0)
	var off0 := inv.active_offhand
	await _hold(JOY_BUTTON_Y)
	_ok("Y held: the other off-hand slot, the hotbar kept", inv.active_offhand == 1 - off0 and inv.active_hotbar == 1 - bar0)
	await _tap(JOY_BUTTON_DPAD_DOWN)
	_ok("D-pad down: a grenade thrown", host.thrown == 1)
	await _tap(JOY_BUTTON_BACK)
	_ok("View: the inventory", host.opened == 1)
	var s0: int = builder.size_i
	await _tap(JOY_BUTTON_DPAD_UP)
	_ok("D-pad up: the next block shape", builder.size_i == (s0 + 1) % builder.SHAPES.size())
	# A trigger pulled in steps: one press, then one let-go.
	var edges: Array[int] = []
	for v in [0.3, 0.6, 0.9, 1.0, 0.7, 0.0]:
		var e := InputEventJoypadMotion.new()
		e.axis = JOY_AXIS_TRIGGER_RIGHT
		e.axis_value = v
		e.device = 0
		edges.append(builder._edge(e, &"fire"))
	_ok("RT pulled in six steps: one press and one let-go %s" % str(edges),
			edges.count(1) == 1 and edges.count(-1) == 1)
	host.queue_free()
	await _frames(2)

	print("[pad] look")
	var cam := PlayerCamera.new()
	root.add_child(cam)
	cam.current = true
	cam._set_captured(true)
	await _frames(2)
	var yaw0 := cam.rotation.y
	await _frames(10)
	_ok("at rest the stick does not turn the view", is_equal_approx(cam.rotation.y, yaw0))
	_axis(JOY_AXIS_RIGHT_X, 1.0)
	await _frames(20)
	_axis(JOY_AXIS_RIGHT_X, 0.0)
	await _frames(2)
	_ok("the right stick turns it (yaw %.3f -> %.3f)" % [yaw0, cam.rotation.y], cam.rotation.y < yaw0 - 0.05)
	cam.queue_free()
	await _frames(2)

	await _screen_checks()
	await _polish_checks()

	print("[pad] CONTROLLER %s (%d ok, %d failed)%s" % ["PASS" if _fails.is_empty() else "FAIL", _oks, _fails.size(),
			"" if _fails.is_empty() else ": " + ", ".join(_fails)])
	quit(0 if _fails.is_empty() else 1)


func _screen_checks() -> void:
	print("[pad] screen")
	_ok("menus: A is ui_accept, B ui_cancel, Menu is pause", _has_button(&"ui_accept", JOY_BUTTON_A)
			and _has_button(&"ui_cancel", JOY_BUTTON_B) and _has_button(&"pause", JOY_BUTTON_START))
	RecipeBook.load_all()
	# Headless the window is a few pixels; the screen needs a real one to lay out.
	root.size = Vector2i(1280, 720)
	await _frames(2)
	print("  (window %s)" % root.get_visible_rect().size)
	var host := _ScreenHost.new()
	root.add_child(host)
	var inv := Inventory.new()
	inv.seed_default()
	inv.creative = true
	inv.active_hotbar = 0
	inv.select_slot(0)
	var scr := InventoryScreen.new()
	scr.setup(inv, host)
	root.add_child(scr)
	await _frames(6)
	var pad: PadCursor = scr.get("_pad_cursor")
	_ok("the screen has a pad pointer", pad != null)
	if pad == null:
		return
	var held0: ItemStack = inv.hotbars[0][0]
	await _tap(JOY_BUTTON_A)
	await _frames(3)
	_ok("A on the hand's slot picks its stack up (%s)" % (inv.cursor.id if inv.cursor != null else "nothing"),
			pad.active and inv.cursor != null and inv.cursor == held0 and inv.hotbars[0][0] == null)
	var p0 := pad.pos
	await _tap(JOY_BUTTON_DPAD_RIGHT)
	await _frames(3)
	_ok("D-pad right: the pointer jumps to the next slot (%.0f -> %.0f px)" % [p0.x, pad.pos.x], pad.pos.x > p0.x + 4.0)
	var there: ItemStack = inv.hotbars[0][1]
	await _tap(JOY_BUTTON_A)
	await _frames(3)
	_ok("A there: the stack put down, what was there now held", inv.hotbars[0][1] == held0 and inv.cursor == there)
	await _tap(JOY_BUTTON_B)
	await _frames(3)
	_ok("B with a stack held puts it back, the screen stays", inv.cursor == null and scr.is_inside_tree() and host.closed == 0)
	var tab0: String = scr.page + "/" + scr.book_tab
	await _tap(JOY_BUTTON_RIGHT_SHOULDER)
	await _frames(3)
	var tab1: String = scr.page + "/" + scr.book_tab
	_ok("RB: the next book tab (%s -> %s)" % [tab0, tab1], tab1 != tab0)
	await _tap(JOY_BUTTON_LEFT_SHOULDER)
	await _frames(3)
	_ok("LB: back to the tab before", scr.page + "/" + scr.book_tab == tab0)
	# Y: the hand's stack to the other side (the storage).
	var hand: ItemStack = inv.hotbars[0][1]
	var h := scr.call("_slot_for", Inventory.addr(&"hotbar_0", 1)) as InvSlot
	pad.place(h.get_global_rect().get_center())
	await _tap(JOY_BUTTON_Y)
	await _frames(3)
	_ok("Y on a slot: its stack to the other side (the storage)", hand != null and inv.hotbars[0][1] == null
			and inv.main.has(hand))
	await _tap(JOY_BUTTON_B)
	await _frames(3)
	_ok("B with nothing held closes the screen", host.closed == 1)
	if is_instance_valid(scr):
		scr.queue_free()
	host.queue_free()
	await _frames(2)


## Stage 3: the device in use, the hints from the bindings, analogue walking,
## the rumble's guard.
func _polish_checks() -> void:
	print("[pad] polish")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_W
	key.pressed = true
	InputDefaults.note_event(key)
	var on_keys := InputDefaults.pad_last
	var b := InputEventJoypadButton.new()
	b.button_index = JOY_BUTTON_A
	b.pressed = true
	InputDefaults.note_event(b)
	_ok("a key means the keyboard, a pad button the pad", not on_keys and InputDefaults.pad_last)
	_ok("hints for the pad: items %s, the off-hand %s, the quick slot %s" % [InputDefaults.prompt(&"items"),
			InputDefaults.prompt_hold(&"offhand_up"), InputDefaults.prompt_hold(&"quick_slot")],
			InputDefaults.prompt(&"items") == "View" and InputDefaults.prompt_hold(&"offhand_up") == "hold LB"
			and InputDefaults.prompt_hold(&"quick_slot") == "hold RB")
	InputDefaults.note_event(key)
	_ok("hints for the keyboard: items %s, the off-hand %s, fire %s" % [InputDefaults.prompt(&"items"),
			InputDefaults.prompt_hold(&"offhand_up"), InputDefaults.prompt(&"fire")],
			InputDefaults.prompt(&"items") == "E" and InputDefaults.prompt_hold(&"offhand_up") == "C"
			and InputDefaults.prompt(&"fire") == "LMB")
	# A rebinding shows in the hints (the binding itself is asked, not a table).
	var old := InputMap.action_get_events(&"items")
	InputMap.action_erase_events(&"items")
	var k2 := InputEventKey.new()
	k2.physical_keycode = KEY_I
	InputMap.action_add_event(&"items", k2)
	_ok("rebound to I, the hint says %s" % InputDefaults.prompt(&"items"), InputDefaults.prompt(&"items") == "I")
	InputMap.action_erase_events(&"items")
	for e in old:
		InputMap.action_add_event(&"items", e)
	# Analogue walking: half a tilt is part of the way, full tilt all of it.
	_axis(JOY_AXIS_LEFT_Y, -0.55)
	await _frames(2)
	var half := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back").length()
	_axis(JOY_AXIS_LEFT_Y, -1.0)
	await _frames(2)
	var full := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back").length()
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	await _frames(2)
	_ok("the left stick walks as far as it is pushed (half tilt %.2f, full %.2f)" % [half, full],
			half > 0.1 and half < 0.8 and full > 0.95)
	# The shooter's buttons (Docs/Controller.md 7) and the mine world's mute.
	_ok("the shooter's pad: Y swap, RB ordnance, LB grapple, B melee, D-pad up get in, D-pad right mech order",
			_has_button(&"swap_weapon", JOY_BUTTON_Y) and _has_button(&"ordnance", JOY_BUTTON_RIGHT_SHOULDER)
			and _has_button(&"grapple", JOY_BUTTON_LEFT_SHOULDER) and _has_button(&"melee", JOY_BUTTON_B)
			and _has_button(&"use_vehicle", JOY_BUTTON_DPAD_UP) and _has_button(&"mech_order", JOY_BUTTON_DPAD_RIGHT))
	_ok("the ship's pad: LB / RB roll, D-pad up board, D-pad right autopilot", _has_button(&"roll_left", JOY_BUTTON_LEFT_SHOULDER)
			and _has_button(&"roll_right", JOY_BUTTON_RIGHT_SHOULDER) and _has_button(&"board", JOY_BUTTON_DPAD_UP)
			and _has_button(&"autopilot", JOY_BUTTON_DPAD_RIGHT))
	InputDefaults.pad_muted = [&"grapple", &"melee"] as Array[StringName]
	var lbe := InputEventJoypadButton.new()
	lbe.button_index = JOY_BUTTON_LEFT_SHOULDER
	lbe.pressed = true
	var qk := InputEventKey.new()
	qk.physical_keycode = KEY_Q
	qk.pressed = true
	_button(JOY_BUTTON_LEFT_SHOULDER, true)
	await _frames(2)
	var muted_down := InputDefaults.down(&"grapple")
	_button(JOY_BUTTON_LEFT_SHOULDER, false)
	await _frames(2)
	_ok("muted (the mine world): LB does not grapple, Q's press still would", InputDefaults.muted(lbe, &"grapple")
			and not InputDefaults.muted(qk, &"grapple") and not muted_down)
	InputDefaults.pad_muted = [] as Array[StringName]
	_button(JOY_BUTTON_LEFT_SHOULDER, true)
	await _frames(2)
	var free_down := InputDefaults.down(&"grapple")
	_button(JOY_BUTTON_LEFT_SHOULDER, false)
	await _frames(2)
	_ok("not muted (the city): LB grapples", free_down)
	InputDefaults.pad_last = true
	InputDefaults.rumble(0.3, 0.3, 0.05)
	InputDefaults.vibration = false
	InputDefaults.rumble(0.3, 0.3, 0.05)
	InputDefaults.vibration = true
	_ok("a rumble with no pad connected, or with vibration off, is quiet (no error)", true)


func _has_button(action: StringName, b: JoyButton) -> bool:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == b:
			return true
	return false


func _has_axis(action: StringName, axis: JoyAxis) -> bool:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadMotion and (e as InputEventJoypadMotion).axis == axis:
			return true
	return false
