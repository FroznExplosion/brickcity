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
		# Waypoints on the structures near (WorldWaypoints, MinePuzzles.md 21.15).
		&"waypoints": [_key(KEY_N), null],
		# A boat's helm, taken and let go (MineBoats; only on its deck).
		&"helm": [_key(KEY_H), null],
		&"pause": [null, _button(JOY_BUTTON_START)],
		# Menus: A takes, B goes back (the d-pad and left stick already move
		# the focus in Godot's own ui_ actions).
		&"ui_accept": [null, _button(JOY_BUTTON_A)],
		&"ui_cancel": [null, _button(JOY_BUTTON_B)],
		# The shooter (city, planets; Docs/Controller.md 7), Titanfall's way where
		# it fits the mine world's: Y swaps (hold: the other group), RB ordnance,
		# LB the grapple, B melee, X reload (hold: take a gun, get in).
		&"swap_weapon": [null, _button(JOY_BUTTON_Y)],
		&"ordnance": [null, _button(JOY_BUTTON_RIGHT_SHOULDER)],
		&"grapple": [null, _button(JOY_BUTTON_LEFT_SHOULDER)],
		&"melee": [null, _button(JOY_BUTTON_B)],
		&"inventory": [null, _button(JOY_BUTTON_BACK)],
		&"use_vehicle": [null, _button(JOY_BUTTON_DPAD_UP)],
		&"mech_order": [null, _button(JOY_BUTTON_DPAD_RIGHT)],
		&"flashlight": [null, _button(JOY_BUTTON_DPAD_LEFT)],
		# In a mech: LB dash, RB smoke. In a vehicle: Y the other seat, the
		# right stick's click the other view (on foot those are other things).
		&"mech_dash": [null, _button(JOY_BUTTON_LEFT_SHOULDER)],
		&"mech_smoke": [null, _button(JOY_BUTTON_RIGHT_SHOULDER)],
		&"vehicle_seat": [null, _button(JOY_BUTTON_Y)],
		&"vehicle_view": [null, _button(JOY_BUTTON_RIGHT_STICK)],
		# The planets' ship (were raw keys in PlanetScene): roll, board, the
		# star map, the autopilot, the gravity generator. Flying it is move_*,
		# jump / crouch (up, down), sprint (cruise) and the look.
		&"roll_left": [_key(KEY_Z), _button(JOY_BUTTON_LEFT_SHOULDER)],
		&"roll_right": [_key(KEY_C), _button(JOY_BUTTON_RIGHT_SHOULDER)],
		&"board": [_key(KEY_E), _button(JOY_BUTTON_DPAD_UP)],
		&"star_map": [_key(KEY_M), null],
		&"autopilot": [_key(KEY_H), _button(JOY_BUTTON_DPAD_RIGHT)],
		&"gravity_gen": [_key(KEY_G), null],
		&"items": [_key(KEY_E), _button(JOY_BUTTON_BACK)],
	}


## The player used the pad last (a button, or a stick or trigger pushed past
## half) -- false again on a key, a click or a real mouse move. The HUD's hints
## and the rumble follow it (note_event, from PlayerCamera and PadCursor).
static var pad_last := false
## Options: Controller Vibration.
static var vibration := true


## Actions whose PAD binding this scene ignores (its own use of the button
## wins): the mine world mutes the grapple (LB is its hotbar) and melee (B is
## fly). Their keyboard keys still work. Set by the scene, cleared on its exit.
static var pad_muted: Array[StringName] = []


## Is `event` a pad press of a muted action (to be ignored)?
static func muted(event: InputEvent, action: StringName) -> bool:
	return pad_muted.has(action) and is_pad(event)


## Held, for a polled action: a muted one only by its keyboard / mouse keys.
static func down(action: StringName) -> bool:
	if not InputMap.has_action(action):
		return false
	if not pad_muted.has(action):
		return Input.is_action_pressed(action)
	for e in InputMap.action_get_events(action):
		if e is InputEventKey:
			var k := e as InputEventKey
			if (k.physical_keycode != 0 and Input.is_physical_key_pressed(k.physical_keycode)) \
					or (k.keycode != 0 and Input.is_key_pressed(k.keycode)):
				return true
		elif e is InputEventMouseButton and Input.is_mouse_button_pressed((e as InputEventMouseButton).button_index):
			return true
	return false


## "The other use" held (Shift + RMB in the mine world: wear a backpack put
## down, take a device back, a puzzle tile the other way): Shift, or on the pad
## the crouch button (the right stick's click), Minecraft's sneak + use.
static func alt_use() -> bool:
	return Input.is_key_pressed(KEY_SHIFT) or (pad_last and InputMap.has_action(&"crouch")
			and Input.is_action_pressed(&"crouch"))


## Watch one event for the device in use.
static func note_event(e: InputEvent) -> void:
	if e is InputEventJoypadButton:
		pad_last = true
	elif e is InputEventJoypadMotion:
		if absf((e as InputEventJoypadMotion).axis_value) > 0.5:
			pad_last = true
	elif e is InputEventKey or e is InputEventMouseButton:
		if e.device != 77:          # PadCursor's own clicks
			pad_last = false
	elif e is InputEventMouseMotion and e.device != 77:
		if (e as InputEventMouseMotion).relative.length() > 3.0:
			pad_last = false


## A buzz on the pad in use: `weak` / `strong` motors 0..1 for `seconds`
## (a shot, a blocked hit, a hard landing). Only with the pad played last and
## Controller Vibration on.
static func rumble(weak: float, strong: float, seconds: float) -> void:
	if not vibration or not pad_last:
		return
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		return
	Input.start_joy_vibration(int(pads[0]), clampf(weak, 0.0, 1.0), clampf(strong, 0.0, 1.0), seconds)


## What to press for `action` on the device in use: its own binding (so a
## rebinding shows), "LB", "E", "LMB"; "" if it has none there.
static func prompt(action: StringName) -> String:
	if not InputMap.has_action(action):
		return ""
	for e in InputMap.action_get_events(action):
		if is_pad(e) == pad_last:
			return pad_name(e) if pad_last else key_name(e)
	return ""


## A hold action's prompt: its own binding, else "hold" and the tap-or-hold
## button it rides on (the pad's LB for the off-hand).
static func prompt_hold(hold_action: StringName) -> String:
	var own := prompt(hold_action)
	if own != "":
		return own
	for a in HOLD_ACTIONS:
		if HOLD_ACTIONS[a] == hold_action:
			var base := prompt(a)
			return ("hold " + base) if base != "" else ""
	return ""


## A short name for a keyboard / mouse binding: "E", "Shift", "LMB", "Wheel Up".
static func key_name(e: InputEvent) -> String:
	if e is InputEventKey:
		var k := e as InputEventKey
		var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
		if k.physical_keycode != 0 and DisplayServer.get_name() != "headless":
			code = DisplayServer.keyboard_get_keycode_from_physical(code)
		return OS.get_keycode_string(code)
	if e is InputEventMouseButton:
		match (e as InputEventMouseButton).button_index:
			MOUSE_BUTTON_LEFT: return "LMB"
			MOUSE_BUTTON_RIGHT: return "RMB"
			MOUSE_BUTTON_MIDDLE: return "MMB"
			MOUSE_BUTTON_WHEEL_UP: return "Wheel Up"
			MOUSE_BUTTON_WHEEL_DOWN: return "Wheel Down"
		return "Mouse %d" % (e as InputEventMouseButton).button_index
	return ""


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
