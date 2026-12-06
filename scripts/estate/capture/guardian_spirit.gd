class_name GuardianSpirit
extends BaseGhost
## A guardian: the special that holds a Seal piece (Docs/EstateCapture.md 2, Estate.md 6).
##
## It is a [BaseGhost] special in every way the rest of the game asks about (two layers, the
## furniture breaks first, the plasma wears the spirit down to its floor and never kills it),
## with one difference: it is not hauled. A beam that holds it pulls on a BAR instead
## ([CaptureTug]), which [GuardianCapture] (the host) steps. So any beam -- the player's, a
## second player's, a trapper's -- feeds the tug through the call every beam already makes,
## [method BaseGhost.apply_pull], with no hook installed on any of them.
##
## While held it is anchored where it was grabbed: it drifts toward the beams as the bar
## rises and leans along its lunge (the struggle the beam's counter reads). Now and then it
## SURGES: a tell (it flares) and then [member surge_seconds] of pulling [member CaptureTug]
## `surge_mult` times as hard. A box ([AnchorTrap]) cannot take it: only the tug can.

## The Seal piece (or whatever it guards) a win hands over. Read by [GuardianCapture].
@export var carries: StringName = &""
## Its id for the host function (`GuardianCapture.guardian_set`); defaults to the node name.
@export var guardian_id: StringName = &""
@export_group("Tug")
## Ectoplasm: much more than a special's 500, so a beam takes ~7 s to wear it to its floor.
@export var guardian_hp: float = 2400.0
## Ectoplasm a second it gets back once nothing has drained it for [member regen_delay].
@export var regen_per_second: float = 160.0
@export var regen_delay: float = 1.5
@export var surge_every: float = 4.5
@export var surge_seconds: float = 1.2
## The flare before a surge, so a player can brace (pull against it) in time.
@export var surge_tell: float = 0.6
## How far toward the beams' hold point it has come at a full bar.
@export_range(0.0, 1.0, 0.05) var drift_at_full: float = 0.6

## Pull gathered from the beams since the host last stepped. Several beams add up.
var tug := CaptureTug.new()
## On a client (co-op): func(to: Vector3, weight: float). A beam's pull goes
## there -- a request to the host, whose tug it is -- instead of onto this copy.
var pull_sink := Callable()
var _anchor := Vector3.INF
var _hold_sum := Vector3.ZERO
var _hold_n := 0
var _surge_t := 0.0
var _surge_left := 0.0
var _may_capture := false
var _surge_rng := RandomNumberGenerator.new()


func _init() -> void:
	ghost_class = GhostClass.SPECIAL


func _ready() -> void:
	ghost_hp = guardian_hp
	super._ready()
	if guardian_id == &"":
		guardian_id = StringName(name)
	add_to_group(&"estate_guardian")
	var core = pool.layer_configs[_ecto_index]
	core.regen_rate = regen_per_second
	core.regen_delay = regen_delay
	_surge_rng.seed = hash(guardian_id)
	_surge_t = surge_every


## A beam pulls: onto the bar, not the body. Called by every [VacuumBeam] holding it.
func apply_pull(to: Vector3, delta: float, counter: float = 0.0) -> void:
	if phase != Phase.EXPOSED:
		return
	if pull_sink.is_valid():
		pull_sink.call(to, tug.weight(delta, counter))
		return
	_aim_struggle(to)          # the lunge stays "away from the beam", for the counter
	tug.add_pull(delta, counter)
	_hold_sum += to
	_hold_n += 1


## A box does not take a guardian: the tug does (Docs/EstateCapture.md 2.3).
func apply_suction(_to: Vector3, _delta: float, _speed: float) -> void:
	pass


func capture_into(point: Vector3, duration: float = 0.45) -> void:
	if not _may_capture:
		return
	super.capture_into(point, duration)


## The host's win: only [GuardianCapture] calls this.
func capture_won(point: Vector3) -> void:
	_may_capture = true
	capture_into(point, 0.8)


## Everything holding it now (beams, fields): who a loss throws off.
func holders() -> Array[Object]:
	_prune_holders()
	var out: Array[Object] = []
	for key in _holders:
		var h := instance_from_id(key)
		if h != null:
			out.append(h)
	return out


## Did any beam pull on it since the last [method take_step]?
func is_pulled() -> bool:
	return tug.pending_pull() > 0.0


func is_surging() -> bool:
	return _surge_left > 0.0


## Seconds to the next surge (the tell runs over the last [member surge_tell]).
func surge_in() -> float:
	return _surge_t


## The fight it puts into the tug, 0..1: what the plasma has left it, slowed with its time
## (the freezing nozzle: a frozen guardian barely pulls).
func fight() -> float:
	return struggle_power() * (entity_time.get_scale() if entity_time != null else 1.0)


## Throw away the pull gathered this step (an escaped guardian ignores beams for a while).
func drop_pull() -> void:
	tug.reset_pull()
	_hold_sum = Vector3.ZERO
	_hold_n = 0


## One host step of the tug: the surge clock, the bar, the drift. Returns the outcome.
func take_step(dt: float) -> CaptureTug.Outcome:
	var pulled := is_pulled()
	if pulled and _anchor == Vector3.INF:
		_anchor = global_position
	var hold := _hold_sum / float(_hold_n) if _hold_n > 0 else global_position
	_hold_sum = Vector3.ZERO
	_hold_n = 0
	if not pulled:
		_anchor = Vector3.INF
		return CaptureTug.Outcome.NONE
	_tick_surge(EntityTime.delta_for(self, dt))
	var outcome := tug.step(dt, fight(), is_surging())
	var lean := struggle_direction() * fight() * 0.4 * (2.0 if is_surging() else 1.0)
	var at := _anchor.lerp(hold, tug.bar * drift_at_full) + lean
	global_position = global_position.lerp(at, clampf(dt * 6.0, 0.0, 1.0))
	return outcome


func _tick_surge(dt: float) -> void:
	if _surge_left > 0.0:
		_surge_left -= dt
		if _surge_left <= 0.0:
			_surge_t = surge_every * _surge_rng.randf_range(0.8, 1.25)
		return
	var was := _surge_t
	_surge_t -= dt
	if was > surge_tell and _surge_t <= surge_tell:
		react_to_hit(struggle_direction(), 1.2)     # the tell: a visible kick toward its lunge
	if _surge_t <= 0.0:
		_surge_left = surge_seconds


## The tug ended without a win or a loss (nobody holding): start over next grab.
func tug_reset() -> void:
	tug.reset()
	_anchor = Vector3.INF
	_surge_left = 0.0
	_surge_t = surge_every
