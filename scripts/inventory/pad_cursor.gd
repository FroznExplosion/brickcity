class_name PadCursor
extends Control
## A controller's cursor for a screen made for the mouse (Docs/Controller.md
## stage 2), Minecraft Bedrock's console way: the left stick moves a pointer,
## slower over a slot; the d-pad jumps to the next slot or button that way;
##   A   left click (held: a drag, which spreads a stack)
##   X   right click (half a stack / one)
##   Y   shift + left click (to the other side)
##   right stick   scrolls (wheel) under the pointer
## The other buttons go out as `pad_button` for the screen (B back, View
## close, LB / RB its tabs).
##
## The clicks and the motion are real mouse events, at the pointer
## (Input.parse_input_event), so every rule of the screen -- slots, tabs, the
## result, drags, the tooltip -- works as with the mouse, and nothing of the
## screen had to change. They carry device PAD_DEVICE, so a real mouse moving
## is told apart: it hides this pointer and takes over. The OS cursor is
## never moved (a test window, or the user's own mouse, is left alone).
##
## `targets` returns the Controls the d-pad may jump to; `slot_px` sizes the
## speeds and the pointer.

signal pad_button(button: int)

const PAD_DEVICE := 77
## Pointer speed, slots a second at full tilt; over a slot, this much of it.
const SPEED_SLOTS := 13.0
const OVER_SLOT := 0.45
const DEADZONE := 0.22
## Two A presses this close (seconds) at one place are a double click (gather).
const DOUBLE := 0.35
const SCROLL_EVERY := 0.12

var targets: Callable = Callable()
## Where the pointer starts when the pad first moves it (the hand's slot), or
## an invalid Callable for the middle of the screen.
var start: Callable = Callable()
var slot_px := 36.0
var _cache: Array = []
var _cache_ms := -100000
## The pad has driven the pointer since the mouse last moved.
var active := false
var pos := Vector2.ZERO
var _last_a := -10.0
var _last_a_at := Vector2(-1000, -1000)
var _scroll_wait := 0.0
var _held := {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	z_index = 100
	visible = true


## Put the pointer on `p` (the screen's opening: the hand's slot) without
## turning the pad on.
func place(p: Vector2) -> void:
	pos = p
	queue_redraw()


func _input(event: InputEvent) -> void:
	InputDefaults.note_event(event)
	if event is InputEventMouseMotion and event.device != PAD_DEVICE:
		if active:
			active = false
			queue_redraw()
		return
	if event is InputEventJoypadButton:
		get_viewport().set_input_as_handled()
		var jb := event as InputEventJoypadButton
		_wake()
		_button(jb.button_index, jb.pressed)
		return
	if event is InputEventJoypadMotion:
		get_viewport().set_input_as_handled()
		if absf((event as InputEventJoypadMotion).axis_value) > 0.5:
			_wake()


func _wake() -> void:
	if not active:
		active = true
		if pos == Vector2.ZERO:
			pos = start.call() if start.is_valid() else get_viewport_rect().get_center()
		_motion(Vector2.ZERO)
		queue_redraw()


## The targets, asked again at most twice a second (a screen has hundreds of
## controls; the pointer asks every frame whether it is over one).
func _targets() -> Array:
	var now := Time.get_ticks_msec()
	if now - _cache_ms > 500 and targets.is_valid():
		_cache = targets.call()
		_cache_ms = now
	return _cache


func _button(b: int, down: bool) -> void:
	# Repeats of a held button are not new presses.
	if down == bool(_held.get(b, false)):
		return
	_held[b] = down
	match b:
		JOY_BUTTON_A:
			var double := false
			if down:
				# A double press is a double click (gather) only at the same spot.
				var now := Time.get_ticks_msec() / 1000.0
				double = now - _last_a < DOUBLE and pos.distance_to(_last_a_at) < slot_px * 0.3
				_last_a = now
				_last_a_at = pos
			_click(MOUSE_BUTTON_LEFT, down, false, double)
		JOY_BUTTON_X:
			_click(MOUSE_BUTTON_RIGHT, down, false, false)
		JOY_BUTTON_Y:
			if down:
				_click(MOUSE_BUTTON_LEFT, true, true, false)
				_click(MOUSE_BUTTON_LEFT, false, true, false)
		JOY_BUTTON_DPAD_UP:
			if down: jump(Vector2.UP)
		JOY_BUTTON_DPAD_DOWN:
			if down: jump(Vector2.DOWN)
		JOY_BUTTON_DPAD_LEFT:
			if down: jump(Vector2.LEFT)
		JOY_BUTTON_DPAD_RIGHT:
			if down: jump(Vector2.RIGHT)
		_:
			if down:
				pad_button.emit(b)


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	var pad := _pad_id()
	if pad < 0:
		return
	var v := Vector2(Input.get_joy_axis(pad, JOY_AXIS_LEFT_X), Input.get_joy_axis(pad, JOY_AXIS_LEFT_Y))
	if v.length() > DEADZONE:
		_wake()
		var k := (v.length() - DEADZONE) / (1.0 - DEADZONE)
		var speed := SPEED_SLOTS * slot_px * k * k * (OVER_SLOT if _over_target() else 1.0)
		_motion(v.normalized() * speed * delta)
	var sy := Input.get_joy_axis(pad, JOY_AXIS_RIGHT_Y)
	_scroll_wait = maxf(_scroll_wait - delta, 0.0)
	if absf(sy) > 0.5 and _scroll_wait <= 0.0:
		_wake()
		_scroll_wait = SCROLL_EVERY
		var w := MOUSE_BUTTON_WHEEL_DOWN if sy > 0.0 else MOUSE_BUTTON_WHEEL_UP
		_click(w, true, false, false)
		_click(w, false, false, false)


## The first pad connected, or -1.
static func _pad_id() -> int:
	var pads := Input.get_connected_joypads()
	return int(pads[0]) if not pads.is_empty() else -1


## The d-pad: to the nearest target whose middle lies that way (within 60
## degrees of it), nearer along the way counting more than off to the side.
func jump(dir: Vector2) -> void:
	_wake()
	_cache_ms = -100000
	var best: Control = null
	var best_score := INF
	for c in _targets():
		var ctl := c as Control
		if ctl == null or not ctl.is_visible_in_tree():
			continue
		var to := ctl.get_global_rect().get_center() - pos
		var along := to.dot(dir)
		if along < slot_px * 0.4 or along < to.length() * 0.5:
			continue
		var side := absf(to.cross(dir))
		var score := along + side * 2.0
		if score < best_score:
			best_score = score
			best = ctl
	if best != null:
		_motion(best.get_global_rect().get_center() - pos)


func _over_target() -> bool:
	for c in _targets():
		var ctl := c as Control
		if ctl != null and ctl.is_visible_in_tree() and ctl.get_global_rect().has_point(pos):
			return true
	return false


## Move by `d` (kept on the screen) and say so with a mouse motion.
func _motion(d: Vector2) -> void:
	var r := get_viewport_rect()
	var to := (pos + d).clamp(r.position, r.end - Vector2.ONE)
	var e := InputEventMouseMotion.new()
	e.device = PAD_DEVICE
	e.position = to
	e.global_position = to
	e.relative = to - pos
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if bool(_held.get(JOY_BUTTON_A, false)) else 0
	pos = to
	Input.parse_input_event(e)
	queue_redraw()


func _click(button: MouseButton, down: bool, shift: bool, double: bool) -> void:
	var e := InputEventMouseButton.new()
	e.device = PAD_DEVICE
	e.button_index = button
	e.pressed = down
	e.position = pos
	e.global_position = pos
	e.shift_pressed = shift
	e.double_click = double
	e.button_mask = (1 << (button - 1)) if down else 0
	Input.parse_input_event(e)


func _draw() -> void:
	if not active:
		return
	# A ring with a dot, sized to a slot, white over a dark edge.
	var r := maxf(slot_px * 0.22, 6.0)
	draw_circle(pos, r + 2.0, Color(0, 0, 0, 0.55), false, 3.0)
	draw_circle(pos, r, Color(1, 1, 1, 0.95), false, 2.0)
	draw_circle(pos, 2.5, Color(1, 1, 1, 0.95))
