class_name BeamTool
extends Node
## The beam's attachments (Docs/EstateCapture.md 3): one [VacuumBeam], four modes, switched
## through the beam's hooks only (`effect_hook`, `pull_hook`, `idle_hook`, `can_target`) --
## the beam itself is the defense scene's, unchanged.
##
##   PLASMA  the beam as it always was: burns a spirit, hauls it; burns ROT back
##   TORCH   cuts: furniture (a possessed object's layer) fast, a spirit not at all; opens
##           torch locks (welded grates)
##   FREEZE  chills a ghost (its time slows, then stops for a moment): a frozen guardian
##           neither surges nor pulls, so one player freezes while the others haul; opens
##           freeze locks (a vent, a turning gear)
##   TETHER  gravity: hauls anything, furniture too, burns nothing; on a guardian it pulls
##           the bar harder than plasma; opens tether locks (a heavy slab pulled out)
##
## Each wing of the estate hands one over (Estate.md 5): [member unlocked].
## A beam thrown off by a guardian's escape is [method overload]ed: dead for a while.
##
## Use: `BeamTool.attach(beam)`, then `tool.press(on)` instead of `beam.set_active(on)`.

signal mode_changed(mode: Mode)
signal overloaded(seconds: float)

enum Mode { PLASMA, TORCH, FREEZE, TETHER }

const MODE_IDS := [&"plasma", &"torch", &"freeze", &"tether"]
const MODE_COLORS := [Color(0.45, 0.9, 1.0), Color(1.0, 0.55, 0.15), Color(0.7, 0.92, 1.0),
	Color(0.75, 0.45, 1.0)]

## Torch damage a second on a possessed object's layer (the gun runs ~2x the beam's 200).
@export var torch_dps := 320.0
## Seconds of freeze to chill a ghost solid; it thaws twice as slow as that.
@export var freeze_seconds := 1.5
@export var freeze_hold := 2.5
## A chilled ghost's time at full chill (0.1 = a tenth of normal speed).
@export var frozen_scale := 0.1
## Metres a second the tether drags furniture at, before the object's weight.
@export var tether_speed := 3.0
## How much harder the tether pulls a guardian's bar than plasma does.
@export var tether_tug := 1.6

var beam: VacuumBeam
var mode: Mode = Mode.PLASMA
## Modes this player has (the hub's wings give them). PLASMA always.
var unlocked: Array[Mode] = [Mode.PLASMA]
## `() -> Array` of [ToolLock]s the stream can work on. Unset: the group `estate_tool_lock`.
var lock_source: Callable

var _locked_left := 0.0
var _on_lock: ToolLock      # the lock this press works; kept until let go
var _want := false
var _plasma_color := MODE_COLORS[0]


## Put a tool on `beam` (a child of it, and the beam's meta `estate_tool`, which is how
## [GuardianCapture] finds it to overload).
static func attach(b: VacuumBeam) -> BeamTool:
	var t := BeamTool.new()
	t.name = "BeamTool"
	t.beam = b
	b.add_child(t)
	b.set_meta(&"estate_tool", t)
	return t


func _ready() -> void:
	if beam == null:
		beam = get_parent() as VacuumBeam
	_plasma_color = beam.beam_color
	beam.idle_hook = _idle
	_apply_mode()


func mode_id() -> StringName:
	return MODE_IDS[mode]


func unlock(m: Mode) -> void:
	if not unlocked.has(m):
		unlocked.append(m)


## Switch to a mode this player has. False if it is not unlocked.
func set_mode(m: Mode) -> bool:
	if not unlocked.has(m):
		return false
	if m == mode:
		return true
	beam.set_active(false)        # let go of what the old mode held
	mode = m
	_apply_mode()
	mode_changed.emit(mode)
	return true


## The next unlocked mode (a wheel or a key).
func cycle(step: int = 1) -> void:
	var ordered: Array[Mode] = []
	for m in Mode.values():
		if unlocked.has(m):
			ordered.append(m)
	var i := ordered.find(mode)
	set_mode(ordered[(i + step + ordered.size()) % ordered.size()])


## Trigger held / released. The beam comes on only while not overloaded.
func press(on: bool) -> void:
	_want = on
	if not on:
		_on_lock = null
	_sync_active()


func overload(seconds: float) -> void:
	_locked_left = maxf(_locked_left, seconds)
	beam.set_active(false)
	overloaded.emit(seconds)


func is_overloaded() -> bool:
	return _locked_left > 0.0


func overload_left() -> float:
	return _locked_left


func _process(delta: float) -> void:
	if _locked_left > 0.0:
		_locked_left = maxf(_locked_left - delta, 0.0)
	_sync_active()


func _sync_active() -> void:
	var on := _want and _locked_left <= 0.0
	if beam.active != on:
		beam.set_active(on)


func _apply_mode() -> void:
	beam.set_beam_color(_plasma_color if mode == Mode.PLASMA else MODE_COLORS[mode])
	match mode:
		Mode.PLASMA:
			beam.effect_hook = Callable()
			beam.pull_hook = Callable()
			beam.can_target = Callable()
		Mode.TORCH:
			beam.effect_hook = _torch
			beam.pull_hook = _no_pull
			# Furniture only: a torch does nothing to a spirit, so it never grabs one.
			beam.can_target = func(g: BaseGhost) -> bool: return not g.is_exposed()
		Mode.FREEZE:
			beam.effect_hook = _freeze
			beam.pull_hook = _no_pull
			beam.can_target = Callable()
		Mode.TETHER:
			beam.effect_hook = _no_drain
			beam.pull_hook = _tether
			beam.can_target = Callable()


# ------------------------------------------------------------------------ ghost hooks

func _no_pull(_g: BaseGhost, _to: Vector3, _d: float, _c: float) -> bool:
	return true


func _no_drain(_g: BaseGhost, _d: float, _z: int, _c: float) -> bool:
	return true


## Heat on the object layer, as kinetic damage (a cut, not plasma): the matrix's
## energy-vs-object fraction does not apply.
func _torch(g: BaseGhost, delta: float, zone: int, _c: float) -> bool:
	if g.is_exposed():
		return true
	var p := DamagePacket.new()
	p.amount = torch_dps * delta * (1.0 if zone == VacuumBeam.Zone.INNER else beam.outer_drain_factor)
	DamageSystem.resolve(p, g)
	return true


func _freeze(g: BaseGhost, delta: float, zone: int, _c: float) -> bool:
	var rate := 1.0 if zone == VacuumBeam.Zone.INNER else beam.outer_drain_factor
	Chill.on(g).add(delta * rate / maxf(freeze_seconds, 0.01), freeze_hold, frozen_scale)
	return true


func _tether(g: BaseGhost, to: Vector3, delta: float, counter: float) -> bool:
	if g is GuardianSpirit:
		g.apply_pull(to, delta * tether_tug, counter)
		return true
	if g.is_exposed():
		return false               # a free spirit: the beam's own haul
	# Furniture: dragged, heavier things slower (the prop's recoil factor is its lightness).
	var light: float = g.prop.get_recoil_factor() if g.prop != null else 1.0
	var off := to - g.global_position
	off.y = 0.0                    # along the floor: furniture is not lifted
	var stepm := tether_speed * clampf(light, 0.15, 1.0) * delta
	if off.length() > 0.05:
		g.global_position += off.normalized() * minf(stepm, off.length())
	return true


# ------------------------------------------------------------------------ world (locks)

## The stream with no ghost on it: the lock nearest the crosshair inside the outer cone
## gets this mode's work. Returns where to draw the stream (INF = nothing). The stream stays
## on that lock until the trigger is let go: once it opens, the stream goes to nothing rather
## than jumping to the next lock in the cone (and saying "wrong tool" there).
func _idle(delta: float, from: Vector3, dir: Vector3) -> Vector3:
	if is_instance_valid(_on_lock):
		if _on_lock.is_open():
			return Vector3.INF
		if _in_cone(_on_lock, from, dir):
			_on_lock.apply_tool(mode_id(), delta)
			return _on_lock.aim_point()
	_on_lock = null
	var best: ToolLock = null
	var best_ang := deg_to_rad(beam.outer_cone_degrees)
	for l in _locks():
		if not is_instance_valid(l) or l.is_open():
			continue
		var p: Vector3 = l.aim_point()
		var d := p - from
		if d.length() > beam.max_range or d.length() < 0.01:
			continue
		var ang := dir.angle_to(d)
		if ang < best_ang:
			best_ang = ang
			best = l
	if best == null:
		return Vector3.INF
	_on_lock = best
	best.apply_tool(mode_id(), delta)
	return best.aim_point()


func _in_cone(l: ToolLock, from: Vector3, dir: Vector3) -> bool:
	var d := l.aim_point() - from
	return d.length() <= beam.max_range and d.length() >= 0.01 		and dir.angle_to(d) < deg_to_rad(beam.outer_cone_degrees)


func _locks() -> Array:
	if lock_source.is_valid():
		return lock_source.call()
	return beam.get_tree().get_nodes_in_group(&"estate_tool_lock")


## A ghost's chill from the freezing nozzle: builds while frozen, holds, thaws. Lives on the
## ghost (so several nozzles share one chill) and owns the ghost's EntityTime source.
class Chill extends Node:
	const SOURCE := &"estate_freeze"
	var chill := 0.0
	var hold := 0.0
	var frozen_scale := 0.1
	var _fed := false

	static func on(g: Node) -> Chill:
		var c := g.get_node_or_null(^"EstateChill") as Chill
		if c == null:
			c = Chill.new()
			c.name = "EstateChill"
			g.add_child(c)
		return c

	func add(amount: float, hold_for: float, scale: float) -> void:
		chill = minf(chill + amount, 1.0)
		frozen_scale = scale
		_fed = true
		if chill >= 1.0:
			hold = hold_for
		_apply()

	func _process(delta: float) -> void:
		# Thaws only while no nozzle is on it.
		if hold > 0.0:
			hold -= delta
		elif chill > 0.0 and not _fed:
			chill = maxf(chill - delta * 0.33, 0.0)
		_fed = false
		_apply()

	func _apply() -> void:
		var et = get_parent().get(&"entity_time")
		if et == null:
			return
		if chill <= 0.0:
			et.clear_source(SOURCE)
		else:
			et.set_source(SOURCE, lerpf(1.0, frozen_scale, chill))
