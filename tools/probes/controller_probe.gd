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

	print("[pad] CONTROLLER %s (%d ok, %d failed)%s" % ["PASS" if _fails.is_empty() else "FAIL", _oks, _fails.size(),
			"" if _fails.is_empty() else ": " + ", ".join(_fails)])
	quit(0 if _fails.is_empty() else 1)


func _has_axis(action: StringName, axis: JoyAxis) -> bool:
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadMotion and (e as InputEventJoypadMotion).axis == axis:
			return true
	return false
