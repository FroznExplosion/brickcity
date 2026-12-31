class_name WiringLogic
extends RefCounted
## The logic parts of stage 5c (Docs/MineWiring.md 40.2 step 1, 41): gates
## like the counter, worked out in MineWiring._gate_next. Never names
## MineWiring: `w` is the wiring, untyped.
##
##   toggle       its back turning on flips its front on or off; RMB flips
##                it by hand. One button opens and shuts a door.
##   dice brick   its back turning on rolls: a level 1-15 (mode "level") or
##                on or off (mode "coin", RMB), held until the next roll. The
##                roll is shown on top.
##   timer brick  its back turning on starts a count down from its setting
##                (5-120 s, RMB; shift + RMB back), the seconds left on top;
##                at 0 a pulse of TIMER_PULSE ticks out of its front. Its
##                right side turning on stops it (the puzzle solved in time).
##                A turn-on while it runs is ignored.
##   counter      (section 28) its count is also a level out of its LEFT side
##                (`side_out`), so a number display shows it.

const LEVEL := 15
const TIMER_SECONDS := [5, 10, 15, 30, 60, 90, 120]
const TIMER_PULSE := 5
const TICKS_PER_SECOND := 10
const DICE_MODES := ["level", "coin"]
const OPS := ["toggle", "dice", "timer"]
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]

## A probe's dice: () -> int, instead of randi().
static var roll_fn := Callable()


static func is_logic(item: StringName) -> bool:
	return item == &"toggle" or item == &"dice_brick" or item == &"timer_brick"


static func seconds(d: Dictionary) -> int:
	if d.has("secs"):
		return int(d.secs)   # a timing lock's own (PuzzleTiming), held
	return int(TIMER_SECONDS[clampi(int(d.setting), 0, TIMER_SECONDS.size() - 1)])


# ---------------------------------------------------------------------------
# The next output (MineWiring._gate_next)

static func toggle_next(d: Dictionary, back: bool) -> int:
	if back and int(d.prev) == 0:
		d.on = not bool(d.on)
	d.prev = 1 if back else 0
	return LEVEL if bool(d.on) else 0


static func dice_next(d: Dictionary, back: bool) -> int:
	if back and int(d.prev) == 0:
		var r := int(roll_fn.call()) if roll_fn.is_valid() else randi()
		d["rolls"] = int(d.get("rolls", 0)) + 1
		if int(d.setting) == 1:
			d["roll"] = LEVEL if posmod(r, 2) == 0 else 0
		else:
			d["roll"] = posmod(r, LEVEL) + 1
	d.prev = 1 if back else 0
	return int(d.get("roll", 0))


static func timer_next(w, c: Vector3i, d: Dictionary, back: bool, right: bool) -> int:
	if right and int(d.get("rprev", 0)) == 0 and int(d.get("left", 0)) > 0:
		d["left"] = 0
		d["stopped"] = int(d.get("stopped", 0)) + 1
	d["rprev"] = 1 if right else 0
	if back and int(d.prev) == 0 and int(d.get("left", 0)) == 0 and not right:
		d["left"] = seconds(d) * TICKS_PER_SECOND
	d.prev = 1 if back else 0
	if int(d.get("left", 0)) > 0:
		d["left"] = int(d.left) - 1
		if int(d.left) == 0:
			d.timer = TIMER_PULSE
			d["rang"] = int(d.get("rang", 0)) + 1
	var out := 0
	if int(d.timer) > 0:
		out = LEVEL
		d.timer = int(d.timer) - 1
	var s := ceili(int(d.get("left", 0)) / float(TICKS_PER_SECOND))
	if s != int(d.get("shown", -1)):
		d["shown"] = s
		w._show_device(c)
	return out


# ---------------------------------------------------------------------------
# The counter's level out of its left side

static func left_of(w, d: Dictionary) -> Vector3i:
	return -SIDES[w.right_of(int(d.facing))]


## The level device `c` gives out of its side `s` (a gate: its front; the
## counter its count out of its left as well).
static func side_out(w, c: Vector3i, s: Vector3i) -> int:
	var d: Dictionary = w.devices[c]
	if d.item == &"counter" and s == left_of(w, d):
		return clampi(int(d.get("count", 0)), 0, LEVEL)
	return int(d.out)


# ---------------------------------------------------------------------------
# RMB

static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	match d.item:
		&"toggle":
			d.on = not bool(d.on)
			d.out = LEVEL if bool(d.on) else 0
		&"dice_brick":
			d.setting = 1 - clampi(int(d.setting), 0, 1)
		&"timer_brick":
			var n := TIMER_SECONDS.size()
			d.setting = posmod(clampi(int(d.setting), 0, n - 1) + (-1 if how == "use2" else 1), n)
		_:
			return false
	w._show_device(c)
	return true


# ---------------------------------------------------------------------------
# Looks, readout, saving

## A number over the dice and the timer (seen from any side).
static func add_label(root: Node3D, plate: float) -> void:
	var lab := Label3D.new()
	lab.name = "Number"
	lab.text = ""
	lab.pixel_size = 0.003
	lab.font_size = 48
	lab.outline_size = 8
	lab.modulate = Color(1.0, 0.92, 0.4)
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.position = Vector3(0, plate * 3.6, 0)
	root.add_child(lab)


static func show(d: Dictionary, node: Node3D) -> void:
	var lab := node.get_node_or_null("Number") as Label3D
	if lab == null:
		return
	if d.item == &"timer_brick":
		var left := int(d.get("left", 0))
		lab.text = ("%d" % ceili(left / float(TICKS_PER_SECOND))) if left > 0 else ("%ds" % seconds(d))
	elif d.item == &"dice_brick":
		var r := int(d.get("roll", 0))
		if int(d.setting) == 1:
			lab.text = "" if int(d.get("rolls", 0)) == 0 else ("on" if r > 0 else "off")
		else:
			lab.text = "" if int(d.get("rolls", 0)) == 0 else str(r)


static func readout(_w, _c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match d.item:
		&"toggle":
			out.append("%s (RMB flips it)" % ("on" if bool(d.on) else "off"))
		&"dice_brick":
			out.append("rolls a %s (RMB)" % ("coin: on or off" if int(d.setting) == 1 else "level 1-15"))
			if int(d.get("rolls", 0)) > 0:
				out.append("last roll %d" % int(d.get("roll", 0)))
		&"timer_brick":
			out.append("%d s (RMB +, shift + RMB -)" % seconds(d))
			if int(d.get("left", 0)) > 0:
				out.append("%d s left; its right side stops it" % ceili(int(d.left) / float(TICKS_PER_SECOND)))
			else:
				out.append("waiting for its back to turn on")
		&"counter":
			out.append("its count out of its left side: %d" % clampi(int(d.get("count", 0)), 0, LEVEL))
	return out


static func save_extra(d: Dictionary, e: Dictionary) -> void:
	if not is_logic(d.item):
		return
	# Its power as last seen: loading a powered one is no turn-on.
	e["prev"] = int(d.prev)
	if d.item == &"dice_brick":
		e["roll"] = int(d.get("roll", 0))
		e["rolls"] = int(d.get("rolls", 0))
	if d.item == &"timer_brick":
		e["left"] = int(d.get("left", 0))
		e["rprev"] = int(d.get("rprev", 0))


static func restore_extra(d: Dictionary, e: Dictionary) -> void:
	if not is_logic(d.item):
		return
	d.prev = int(e.get("prev", 0))
	if d.item == &"dice_brick":
		d["roll"] = int(e.get("roll", 0))
		d["rolls"] = int(e.get("rolls", 0))
		d.out = int(d.roll)
	if d.item == &"timer_brick":
		d["left"] = int(e.get("left", 0))
		d["rprev"] = int(e.get("rprev", 0))
	if d.item == &"toggle":
		d.out = LEVEL if bool(d.on) else 0
