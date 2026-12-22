class_name PadCursor
extends Control
## A controller's cursor for a screen made for the mouse (Docs/Controller.md
## stage 2 and 8): the left stick moves a pointer, slower over a slot, and let
## go it settles on the nearest slot (never while it moves: no fight with the
## snapping); the d-pad jumps to the next slot or button that way, held it goes
## on, past a row's end it comes back at the other end;
##   A   left click (held: a drag, which spreads a stack)
##   X   right click (half a stack / one; held: one in each)
##   Y   shift + left click (to the other side; held: every slot passed;
##       twice: all of that item)
##   LT  `pad_action` throw_one, held throw_stack      RT  `pad_action` section
##   right stick   scrolls (wheel) under the pointer
## The other buttons go out as `pad_button` for the screen (B back, View
## close, LB / RB its tabs, the sticks' clicks).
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
## &"throw_one", &"throw_stack" (LT tapped, held), &"section" (RT).
signal pad_action(what: StringName)

const PAD_DEVICE := 77
## Pointer speed, slots a second at full tilt; over a slot, this much of it.
const SPEED_SLOTS := 13.0
const OVER_SLOT := 0.45
const DEADZONE := 0.22
## Two A presses this close (seconds) at one place are a double click (gather).
const DOUBLE := 0.35
const SCROLL_EVERY := 0.12
## The d-pad held: the first repeat after, then every.
const REPEAT_AFTER := 0.35
const REPEAT_EVERY := 0.1
## The stick let go this near (slots) a slot's middle: the pointer goes there.
const SETTLE := 0.8
const DPAD := {JOY_BUTTON_DPAD_UP: Vector2.UP, JOY_BUTTON_DPAD_DOWN: Vector2.DOWN,
		JOY_BUTTON_DPAD_LEFT: Vector2.LEFT, JOY_BUTTON_DPAD_RIGHT: Vector2.RIGHT}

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
var _last_y := -10.0
var _last_y_at := Vector2(-1000, -1000)
var _repeat := 0.0
var _stick_on := false
## Where the pointer is settling, or INF.
var _glide := Vector2.INF
## A target being scrolled into view: the pointer goes to it once it is there.
var _follow: Control = null
var _follow_frames := 0
## LT held since (ms; -1 not held, -2 its hold already acted), RT held.
var _lt_ms := -1
var _rt := false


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
		var jm := event as InputEventJoypadMotion
		if absf(jm.axis_value) > 0.5:
			_wake()
		_trigger(jm)


## The triggers: pressed past half, let go under a third (one press a pull).
func _trigger(e: InputEventJoypadMotion) -> void:
	if e.axis == JOY_AXIS_TRIGGER_RIGHT:
		if e.axis_value > 0.5 and not _rt:
			_rt = true
			pad_action.emit(&"section")
		elif e.axis_value < 0.35:
			_rt = false
	elif e.axis == JOY_AXIS_TRIGGER_LEFT:
		if e.axis_value > 0.5 and _lt_ms == -1:
			_lt_ms = Time.get_ticks_msec()
		elif e.axis_value < 0.35 and _lt_ms != -1:
			if _lt_ms >= 0:
				pad_action.emit(&"throw_one")
			_lt_ms = -1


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
			var twice := false
			if down:
				var now := Time.get_ticks_msec() / 1000.0
				twice = now - _last_y < DOUBLE and pos.distance_to(_last_y_at) < slot_px * 0.3
				_last_y = now
				_last_y_at = pos
			_click(MOUSE_BUTTON_LEFT, down, true, twice)
		JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT:
			if down:
				_repeat = REPEAT_AFTER
				jump(DPAD[b])
		_:
			if down:
				pad_button.emit(b)


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	if _follow_frames > 0:
		_follow_frames -= 1
		if _follow_frames == 0:
			if is_instance_valid(_follow) and _follow.is_visible_in_tree():
				go_to(_follow.get_global_rect().get_center())
			_follow = null
	if _lt_ms >= 0 and Time.get_ticks_msec() - _lt_ms >= Inventory.HOLD_MS:
		_lt_ms = -2
		pad_action.emit(&"throw_stack")
	for b in DPAD:
		if bool(_held.get(b, false)):
			_repeat -= delta
			if _repeat <= 0.0:
				_repeat = REPEAT_EVERY
				jump(DPAD[b])
			break
	if _glide != Vector2.INF:
		var to := _glide - pos
		if to.length() < 1.0:
			_motion(to)
			_glide = Vector2.INF
		else:
			_motion(to * clampf(18.0 * delta, 0.0, 1.0))
	var pad := _pad_id()
	if pad < 0:
		return
	stick(Vector2(Input.get_joy_axis(pad, JOY_AXIS_LEFT_X), Input.get_joy_axis(pad, JOY_AXIS_LEFT_Y)), delta)
	var sy := Input.get_joy_axis(pad, JOY_AXIS_RIGHT_Y)
	_scroll_wait = maxf(_scroll_wait - delta, 0.0)
	if absf(sy) > 0.5 and _scroll_wait <= 0.0:
		_wake()
		_scroll_wait = SCROLL_EVERY
		var w := MOUSE_BUTTON_WHEEL_DOWN if sy > 0.0 else MOUSE_BUTTON_WHEEL_UP
		_click(w, true, false, false)
		_click(w, false, false, false)


## The left stick at `v` for `delta`: the pointer moves; let go, it settles on
## the slot it is nearly on.
func stick(v: Vector2, delta: float) -> void:
	if v.length() > DEADZONE:
		_wake()
		_glide = Vector2.INF
		_stick_on = true
		var k := (v.length() - DEADZONE) / (1.0 - DEADZONE)
		var speed := SPEED_SLOTS * slot_px * k * k * (OVER_SLOT if _over_target() else 1.0)
		_motion(v.normalized() * speed * delta)
	elif _stick_on:
		_stick_on = false
		var best := SETTLE * slot_px
		for c in _targets():
			var ctl := c as Control
			if ctl == null or not ctl.is_visible_in_tree() or _clipped(ctl):
				continue
			var at := ctl.get_global_rect().get_center()
			if at.distance_to(pos) < best:
				best = at.distance_to(pos)
				_glide = at


## The pointer straight to `p`.
func go_to(p: Vector2) -> void:
	_wake()
	_glide = Vector2.INF
	_motion(p - pos)


## The ScrollContainer `c` is in, or null.
static func _scroller(c: Control) -> ScrollContainer:
	var n: Node = c.get_parent()
	while n is Control:
		# The page's own (MenuScreen's body) holds everything: not a list.
		if n is ScrollContainer and n.name != &"Body":
			return n
		n = n.get_parent()
	return null


## Scrolled out of its list's window (its middle).
static func _clipped(c: Control) -> bool:
	var sc := _scroller(c)
	return sc != null and not sc.get_global_rect().has_point(c.get_global_rect().get_center())


## The first pad connected, or -1.
static func _pad_id() -> int:
	var pads := Input.get_connected_joypads()
	return int(pads[0]) if not pads.is_empty() else -1


## The d-pad: to the nearest target whose middle lies that way (within 60
## degrees of it), nearer along the way counting more than off to the side. A
## list's own scrolled-out slots count only from inside it (it scrolls there).
## Sideways the row comes first: what is ahead in it, else round to the other
## end of its own grid; only then anything off to the side.
func jump(dir: Vector2) -> void:
	_wake()
	_cache_ms = -100000
	_glide = Vector2.INF
	var best: Control = null
	var best_score := INF
	var far: Control = null
	var far_along := 0.0
	var row: Control = null
	var row_along := INF
	var here := _target_at(pos)
	for c in _targets():
		var ctl := c as Control
		if ctl == null or not ctl.is_visible_in_tree():
			continue
		var clipped := _clipped(ctl)
		if clipped and not _scroller(ctl).get_global_rect().has_point(pos):
			continue
		var to := ctl.get_global_rect().get_center() - pos
		var along := to.dot(dir)
		var side := absf(to.cross(dir))
		if not clipped and side < slot_px * 0.5:
			if along < far_along and (here == null or ctl.get_parent() == here.get_parent()):
				far_along = along
				far = ctl
			if along > slot_px * 0.4 and along < row_along:
				row_along = along
				row = ctl
		if along < slot_px * 0.4 or along < to.length() * 0.5:
			continue
		var score := along + side * 2.0
		if score < best_score:
			best_score = score
			best = ctl
	var round_to := far if -far_along > slot_px * 0.4 else null
	if dir.x != 0.0 and row != null:
		best = row
	elif round_to != null and (best == null or dir.x != 0.0):
		best = round_to
	if best == null:
		return
	if _clipped(best):
		_scroller(best).ensure_control_visible(best)
		_follow = best
		_follow_frames = 2
		return
	_motion(best.get_global_rect().get_center() - pos)


func _over_target() -> bool:
	return _target_at(pos) != null


func _target_at(p: Vector2) -> Control:
	for c in _targets():
		var ctl := c as Control
		if ctl != null and ctl.is_visible_in_tree() and ctl.get_global_rect().has_point(p) and not _clipped(ctl):
			return ctl
	return null


## Move by `d` (kept on the screen) and say so with a mouse motion.
func _motion(d: Vector2) -> void:
	var r := get_viewport_rect()
	var to := (pos + d).clamp(r.position, r.end - Vector2.ONE)
	var e := InputEventMouseMotion.new()
	e.device = PAD_DEVICE
	e.position = to
	e.global_position = to
	e.relative = to - pos
	if bool(_held.get(JOY_BUTTON_A, false)) or bool(_held.get(JOY_BUTTON_Y, false)):
		e.button_mask = MOUSE_BUTTON_MASK_LEFT
	elif bool(_held.get(JOY_BUTTON_X, false)):
		e.button_mask = MOUSE_BUTTON_MASK_RIGHT
	e.shift_pressed = bool(_held.get(JOY_BUTTON_Y, false))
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
