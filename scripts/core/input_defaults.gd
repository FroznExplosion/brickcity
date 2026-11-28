class_name InputDefaults
extends RefCounted
## The game's default bindings for keyboard / mouse AND an Xbox pad
## (Docs/Controller.md 2), put into the InputMap at startup -- before the
## settings take their snapshot of the defaults (MenuSettings._ready asks
## MenuHost.register_actions), so "Reset to Defaults" in Controls restores
## these and a player's own changes are saved over them as before.
##
## In code, not in project.godot: project.godot keeps the actions it had
## (their keys), and this adds the pad's event to each and the mine world's
## actions, which used to be raw keys in MineBuilder. An action that already
## has an event of the same kind keeps it (nothing is doubled).
##
## Pad events are for any pad (device -1); sticks and triggers are axis
## events, so the settings' deadzone applies to them.

## action -> [keyboard / mouse event, pad event] (either may be null).
## Keys are physical keycodes (where they are on the keyboard, KeybindRow's way).
static func table() -> Dictionary:
	return {
		# Moving and looking.
		&"move_forward": [null, _axis(JOY_AXIS_LEFT_Y, -1.0)],
		&"move_back": [null, _axis(JOY_AXIS_LEFT_Y, 1.0)],
		&"move_left": [null, _axis(JOY_AXIS_LEFT_X, -1.0)],
		&"move_right": [null, _axis(JOY_AXIS_LEFT_X, 1.0)],
		&"look_left": [null, _axis(JOY_AXIS_RIGHT_X, -1.0)],
		&"look_right": [null, _axis(JOY_AXIS_RIGHT_X, 1.0)],
		&"look_up": [null, _axis(JOY_AXIS_RIGHT_Y, -1.0)],
		&"look_down": [null, _axis(JOY_AXIS_RIGHT_Y, 1.0)],
		&"jump": [null, _button(JOY_BUTTON_A)],
		&"sprint": [null, _button(JOY_BUTTON_LEFT_STICK)],
		&"crouch": [null, _button(JOY_BUTTON_RIGHT_STICK)],
		# The hands: RT the main hand, LT aim / place / the off-hand.
		&"fire": [null, _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)],
		&"aim": [null, _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)],
		&"reload": [null, _button(JOY_BUTTON_X)],
		&"grenade": [null, _button(JOY_BUTTON_DPAD_DOWN)],
		# The mine world (were raw keys in MineBuilder / the mine world).
		&"hotbar_next": [_mouse(MOUSE_BUTTON_WHEEL_DOWN), _button(JOY_BUTTON_RIGHT_SHOULDER)],
		&"hotbar_prev": [_mouse(MOUSE_BUTTON_WHEEL_UP), _button(JOY_BUTTON_LEFT_SHOULDER)],
		&"bar_swap": [_key(KEY_X), _button(JOY_BUTTON_Y)],
		&"offhand_up": [_key(KEY_C), null],
		&"quick_slot": [_key(KEY_B), null],
		&"shape_next": [_key(KEY_Z), _button(JOY_BUTTON_DPAD_UP)],
		&"shape_turn": [_key(KEY_R), _button(JOY_BUTTON_X)],
		&"colour_next": [_key(KEY_V), _button(JOY_BUTTON_DPAD_LEFT)],
		&"pick_block": [_mouse(MOUSE_BUTTON_MIDDLE), _button(JOY_BUTTON_DPAD_RIGHT)],
		&"fly": [_key(KEY_F), _button(JOY_BUTTON_B)],
		# The world menu is in the pause menu too ("World generation..."); the
		# pad's Menu button is the pause menu, as on any console.
		&"world_menu": [_key(KEY_M), null],
		&"pause": [null, _button(JOY_BUTTON_START)],
		# Menus: A takes, B goes back (the d-pad and left stick already move
		# the focus in Godot's own ui_ actions).
		&"ui_accept": [null, _button(JOY_BUTTON_A)],
		&"ui_cancel": [null, _button(JOY_BUTTON_B)],
		&"items": [_key(KEY_E), _button(JOY_BUTTON_BACK)],
	}


## The actions MineBuilder treats as tap-or-hold (Docs/Inventory.md round
## four): a tap on release, a hold (Inventory.HOLD_MS) the action named.
const HOLD_ACTIONS := {&"hotbar_prev": &"offhand_up", &"hotbar_next": &"quick_slot", &"bar_swap": &"offhand_slot"}


## Put the defaults in. Safe to call more than once.
static func apply() -> void:
	var t := table()
	for action in t:
		if not InputMap.has_action(action):
			InputMap.add_action(action, 0.25)
		var have := InputMap.action_get_events(action)
		for e in t[action]:
			if e == null:
				continue
			if not _has_kind(have, e):
				InputMap.action_add_event(action, e)


## Has `events` one of the same family as `e` (pad vs keyboard / mouse)?
## A project binding of that family wins over the default here.
static func _has_kind(events: Array, e: InputEvent) -> bool:
	var pad := is_pad(e)
	for x in events:
		if is_pad(x) == pad:
			return true
	return false


static func is_pad(e: InputEvent) -> bool:
	return e is InputEventJoypadButton or e is InputEventJoypadMotion


## The right stick's look, -1..1 each way (x right, y down), after the
## deadzone (the actions'), squared so small tilts aim finely.
static func look_vector() -> Vector2:
	if not InputMap.has_action(&"look_left"):
		return Vector2.ZERO
	var v := Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down")
	return v * v.length()


## An Xbox name for a pad event ("A", "LB", "RT", "Left Stick Up"): the menu's own
## (PadNames), so the Controls tab and the game say the same.
static func pad_name(e: InputEvent) -> String:
	return PadNames.of(e)


static func _key(code: Key) -> InputEventKey:
	var k := InputEventKey.new()
	k.physical_keycode = code
	return k


static func _mouse(b: MouseButton) -> InputEventMouseButton:
	var m := InputEventMouseButton.new()
	m.button_index = b
	return m


static func _button(b: JoyButton) -> InputEventJoypadButton:
	var j := InputEventJoypadButton.new()
	j.button_index = b
	j.device = -1
	return j


static func _axis(a: JoyAxis, v: float) -> InputEventJoypadMotion:
	var m := InputEventJoypadMotion.new()
	m.axis = a
	m.axis_value = v
	m.device = -1
	return m
