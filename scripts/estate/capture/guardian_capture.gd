class_name GuardianCapture
extends Node
## The host side of the tug-of-war (Docs/EstateCapture.md 2): steps every guardian's bar
## and decides how each tug ends. Every change of a guardian's state goes through ONE
## function, [method guardian_set] (Estate.md 9), so the Net chat can make it a command.
##
##   FREE      nobody holds it; it does what its behaviour does
##   TUG       one or more beams on it; the bar moves
##   CAPTURED  the bar reached 1: it goes into the vessel, its Seal piece is handed over
##   ESCAPED   the bar reached 0: it throws every beam on it off (locked out for
##             [member lockout_seconds]) and is FREE again once that is over
##
## What a win hands over is the mission's business: [member on_won] (the Mission chat's
## `seal_piece_found(id)`), or the [signal won] signal.

signal state_changed(id: StringName, state: State)
signal won(id: StringName, carries: StringName, at: Vector3)
signal lost(id: StringName, at: Vector3)

enum State { FREE, TUG, CAPTURED, ESCAPED }

## A tug nobody has pulled on for this long ends quietly (FREE, bar back to the start).
const LET_GO_SECONDS := 0.75

## Beams thrown off by a loss are dead for this long.
@export var lockout_seconds := 2.5
## Where a captured guardian is pulled into (the vessel). Unset = where it is.
@export var vessel: Node3D
## Players in the game (1-4): the guardian pulls harder with more beams around
## ([method rate_out_for]). The Hub chat's EstateScaling table will set it.
@export_range(1, 4) var players := 1
## Step the tugs in _process. A probe turns it off and calls [method step].
var auto_step := true
## `func(carries: StringName, at: Vector3)` -- called on a win, as well as [signal won].
var on_won: Callable
## `func(beam: Object, seconds: float)` -- throw one beam off. Unset: the beam's own
## `overload(seconds)` if it has one (a [BeamTool] puts itself on the beam as the meta
## `estate_tool`), else `set_active(false)`.
var lockout_sink: Callable

var _guardians := {}     # id -> GuardianSpirit
var _state := {}         # id -> State
var _idle := {}          # id -> seconds since the last pull
var _escaped_left := {}  # id -> seconds of ESCAPED left


func add_guardian(g: GuardianSpirit) -> void:
	if g.guardian_id == &"":
		g.guardian_id = StringName(g.name)
	_guardians[g.guardian_id] = g
	_state[g.guardian_id] = State.FREE
	_idle[g.guardian_id] = 0.0
	g.tug.rate_out = rate_out_for(players, g.tug.rate_out)


## More players, more beams: the guardian's pull grows with the party, by less than the
## beams do, so a full team still wins faster than one player (Docs/EstateCapture.md 2.2).
static func rate_out_for(n: int, base: float) -> float:
	return base * (0.6 + 0.4 * float(clampi(n, 1, 4)))


func guardian(id: StringName) -> GuardianSpirit:
	var g = _guardians.get(id)
	return g if is_instance_valid(g) else null


func state_of(id: StringName) -> State:
	return _state.get(id, State.FREE)


func bar_of(id: StringName) -> float:
	var g := guardian(id)
	return g.tug.bar if g != null else 0.0


## A beam this machine has no VacuumBeam for (a client's player, seen on the host as a
## synced eye, aim and BEAM flag): it pulls every exposed guardian inside its cone the way a
## beam does (inner 10 deg full, outer 30 deg weak, 22 m), with no counter -- the host cannot
## read that player's sweeps. It does not drain: a client's hit is its own request (Net).
func pull_from_aim(eye: Vector3, dir: Vector3, delta: float) -> void:
	for id in _guardians:
		var g := guardian(id)
		if g == null or not g.is_exposed() or _state.get(id) == State.CAPTURED:
			continue
		var to := g.aim_center() - eye
		if to.length() > 22.0 or to.length() < 0.01:
			continue
		var ang := rad_to_deg(dir.angle_to(to))
		if ang > 30.0:
			continue
		g.apply_pull(eye + dir * 3.2, delta * (1.0 if ang < 10.0 else 0.35), 0.0)


func _process(delta: float) -> void:
	if auto_step:
		step(delta)


## Host step of every tug.
func step(dt: float) -> void:
	for id in _guardians.keys():
		var g := guardian(id)
		var st: State = _state[id]
		if g == null or st == State.CAPTURED:
			continue
		if st == State.ESCAPED:
			_escaped_left[id] = float(_escaped_left.get(id, 0.0)) - dt
			g.drop_pull()                   # beams still on it pull nothing while it is loose
			if float(_escaped_left[id]) <= 0.0:
				guardian_set(id, State.FREE)
			continue
		var pulled := g.is_pulled()
		var outcome := g.take_step(dt)
		if pulled:
			_idle[id] = 0.0
			if st == State.FREE:
				guardian_set(id, State.TUG)
		else:
			_idle[id] = float(_idle[id]) + dt
			if st == State.TUG and float(_idle[id]) >= LET_GO_SECONDS:
				guardian_set(id, State.FREE)
		if outcome == CaptureTug.Outcome.WON:
			guardian_set(id, State.CAPTURED)
		elif outcome == CaptureTug.Outcome.LOST:
			guardian_set(id, State.ESCAPED)


## THE host function for a guardian's state (Estate.md 9). Everything a state change does
## happens here, and only here.
func guardian_set(id: StringName, state: State) -> void:
	var g := guardian(id)
	if g == null or _state.get(id) == state:
		return
	_state[id] = state
	match state:
		State.FREE:
			g.tug_reset()
		State.TUG:
			pass
		State.CAPTURED:
			var at := vessel.global_position if vessel != null else g.global_position
			won.emit(id, g.carries, at)
			if on_won.is_valid():
				on_won.call(g.carries, at)
			g.capture_won(at)
		State.ESCAPED:
			_escaped_left[id] = lockout_seconds
			for h in g.holders():
				if h is VacuumBeam:
					_lock_out(h, lockout_seconds)
			g.react_to_hit(g.struggle_direction(), 3.0)
			lost.emit(id, g.global_position)
	state_changed.emit(id, state)


func _lock_out(beam: VacuumBeam, seconds: float) -> void:
	if lockout_sink.is_valid():
		lockout_sink.call(beam, seconds)
		return
	var tool = beam.get_meta(&"estate_tool", null)
	if tool != null and is_instance_valid(tool) and tool.has_method(&"overload"):
		tool.overload(seconds)
	else:
		beam.set_active(false)
