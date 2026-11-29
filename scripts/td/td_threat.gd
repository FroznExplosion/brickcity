## td_threat.gd — answers "is a lane about to break, and is anything already through".
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## Pure ANALYSIS. It registers with the field, scans on a cadence, and emits. It never moves
## an agent, never spends a resource, and never decides what a warning MEANS — a HUD tints a
## bar with it, [TDBuilder] pays a breach bounty off it, and a project that wants neither can
## leave this node out of the scene entirely.
##
## ─── Why a breach needs its own definition ──────────────────────────────────────────────
##
## "A barricade died" is not a breach. Barricades die behind other barricades all the time
## and the lane stays shut. What matters is whether anything can now WALK from where it
## stands to something alive without meeting a wall.
##
## So openness is computed the way [method TDField.edge_leads_to_live] computes live routes —
## a backward flood from every live objective — except this flood STOPS at live blockers
## instead of passing through them.
##
## And openness is per (edge, distance along it), never per edge: a blocker standing halfway
## down an edge leaves the second half open, and the agents already past it are precisely the
## ones that broke through.
##
## ─── Why the forecast is not just a health bar ──────────────────────────────────────────
##
## Blocking is binary here (see the spec's locked decisions): a barricade holds completely
## until it holds not at all. That makes warning time the only thing standing between the
## player and an unrecoverable surprise, so a warning has to fire while there is still time
## to CROSS THE MAP — which a health threshold alone cannot do. A wall at 90% with thirty
## ghosts on it is in more trouble than a wall at 30% with one, and only the incoming damage
## rate knows that. Both are checked; the worse one wins.
class_name TDThreat
extends Node

## Fired when a blocker's warning level changes, never per frame. `level` is a [enum Warn].
signal blocker_warning(blocker: TDBlocker, level: int)
## A lane that was shut is now open. `blocker` is what died to open it — null when the change
## came from a periodic rescan rather than from a death. `opened` is the edges affected.
signal breached(blocker: TDBlocker, opened: PackedInt32Array)
## At least one agent now has a clear walk to a live objective. Fires once per breach, not
## once per agent.
signal breach_started
## Everything that was through is dead, contained, or walled in again.
signal breach_ended

enum Warn {
	NONE,      ## holding
	PRESSURE,  ## under load — leave now and you arrive in time
	FAILING,   ## about to go
}

## "Never open" — an edge from which no live objective is reachable at all.
const CLOSED := INF
## "Open along its whole length" — nothing live stands on this edge.
const FULLY_OPEN := -1.0

## Seconds between scans. This is a HUD feed and a bounty trigger, not a physics step; a
## quarter second is far below what a player can read and far above what the scan costs.
@export var refresh_interval: float = 0.25

## Health fraction below which a blocker is under [enum Warn] PRESSURE / FAILING.
@export_range(0.0, 1.0, 0.01) var soft_fraction: float = 0.40
@export_range(0.0, 1.0, 0.01) var hard_fraction: float = 0.15
## Projected seconds-to-failure below which the same two levels trigger. Separate from the
## fractions on purpose — see the class comment.
@export var soft_seconds: float = 20.0
@export var hard_seconds: float = 6.0

## Whose route this forecast is about — a [member LaneAgent.channel] id. Empty means "anything
## that is stopped by anything", which is what this node meant before walls became selective.
##
## One scanner answers for one channel, because openness is a MAP over the level and a lane that
## is shut to furniture and open to spirits has two different maps. A host that wants both
## forecasts adds a second [TDThreat] and sets this — cheaper and far clearer than a scanner that
## carries a map per channel and has to be asked which one it means at every call site.
@export var channel: StringName = &""

var field: TDField

## edge -> [constant FULLY_OPEN] | distance beyond which it is open | absent = [constant CLOSED].
var _open_from: Dictionary = {}
## blocker -> last emitted [enum Warn], so the signal fires on change only.
var _warn: Dictionary = {}
var _is_breached: bool = false
var _timer: float = 0.0


func _ready() -> void:
	if field == null:
		field = _find_field()
	if field == null:
		return
	field.register_threat(self)
	# Both events change the flood: a dead blocker opens a lane, a dead objective removes the
	# reason to walk one. Recomputed on the event as well as on the tick so a bounty is paid
	# the instant the wall falls rather than up to `refresh_interval` late.
	field.blocker_destroyed.connect(_on_blocker_destroyed)
	field.objective_destroyed.connect(_on_objective_destroyed)
	_refresh(null)


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


## Plain engine delta, deliberately. This is a readout: during a stasis bubble the player
## still needs the HUD to update, and it will correctly show zero incoming damage because the
## agents feeding that number have stopped swinging.
func _process(delta: float) -> void:
	if field == null:
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = refresh_interval
	_refresh(null)


func _on_blocker_destroyed(b: TDBlocker) -> void:
	_warn.erase(b)
	_refresh(b)


func _on_objective_destroyed(_o: TDObjective) -> void:
	_refresh(null)


# ------------------------------------------------------------------------------ openness

## Where along `edge` the route stops being guarded: [constant FULLY_OPEN] if nothing live
## stands on it, [constant CLOSED] if it leads nowhere alive, otherwise the distance past the
## deepest live blocker on it.
func open_from(edge: int) -> float:
	return float(_open_from.get(edge, CLOSED))


## Can something standing at `dist` along `edge` reach a live objective without meeting a wall?
##
## Strictly past the guard, not level with it: an agent stopped AT a barricade hitting it has
## not broken through, and a blocker sitting at the very start of an edge reports a stop
## distance of 0, which a `>=` test would read as "the whole edge is open".
func is_edge_open_at(edge: int, dist: float) -> bool:
	var from := open_from(edge)
	if from == CLOSED:
		return false
	if from == FULLY_OPEN:
		return true
	return dist > from


## Is anything through right now? The gate on panic-only actions like [method TDBuilder.scuttle].
func is_breached() -> bool:
	return _is_breached


## Agents with a clear walk to something alive. The number a HUD shows next to "leaked",
## which with the ghost/prop split is NOT implied by any barricade's health — a wall at full
## health can be letting phase-through bodies past it all round.
func leaked_agents() -> Array[LaneAgent]:
	var out: Array[LaneAgent] = []
	if field == null:
		return out
	for a in field.agents():
		if _is_through(a):
			out.append(a)
	return out


func leaked_count() -> int:
	return leaked_agents().size()


## An agent already swinging at an objective is through by definition — there is no wall left
## between it and the thing it is hitting, whatever the flood says about its edge.
func _is_through(a: LaneAgent) -> bool:
	if not is_instance_valid(a):
		return false
	if a.state == LaneAgent.State.ATTACKING:
		return true
	if a.walker == null or not a.walker.is_active():
		return false
	return is_edge_open_at(a.walker.edge, a.walker.dist)


# ------------------------------------------------------------------------------- forecast

## Agents currently stopped at `b` and hitting it.
func attackers_on(b: TDBlocker) -> int:
	if field == null or b == null:
		return 0
	var n := 0
	for a in field.agents():
		if is_instance_valid(a) and a.state == LaneAgent.State.BLOCKED and a.target_blocker == b:
			n += 1
	return n


## Incoming damage per second on `b`, summed from the agents actually swinging at it.
func pressure_on(b: TDBlocker) -> float:
	if field == null or b == null:
		return 0.0
	var dps := 0.0
	for a in field.agents():
		if not is_instance_valid(a) or a.state != LaneAgent.State.BLOCKED or a.target_blocker != b:
			continue
		if a.attack_interval > 0.0:
			dps += a.attack_damage / a.attack_interval
	return dps


## Projected seconds until `b` falls at the current rate, or [constant INF] when nothing is
## hitting it. A projection, not a promise — the rate changes as the crowd grows, which is
## exactly why the level is re-evaluated every scan rather than latched.
func seconds_to_fail(b: TDBlocker) -> float:
	if b == null or not is_instance_valid(b) or b.is_destroyed():
		return 0.0
	var dps := pressure_on(b)
	return b.health() / dps if dps > 0.0 else INF


## The worse of the health verdict and the time verdict. Two channels because a wall can be
## doomed while still looking healthy, and can look nearly dead while nothing is touching it.
func warn_level(b: TDBlocker) -> int:
	if b == null or not is_instance_valid(b) or b.is_destroyed():
		return Warn.NONE
	var by_health := Warn.NONE
	var f := b.health_fraction()
	if f <= hard_fraction:
		by_health = Warn.FAILING
	elif f <= soft_fraction:
		by_health = Warn.PRESSURE

	var by_time := Warn.NONE
	var s := seconds_to_fail(b)
	if s <= hard_seconds:
		by_time = Warn.FAILING
	elif s <= soft_seconds:
		by_time = Warn.PRESSURE

	return maxi(by_health, by_time)


## One row per live blocker, for a HUD that draws bars. Built on demand rather than cached:
## a caller that wants it every frame should read [method warn_level] for the one it cares
## about instead of asking for the whole table.
func blocker_report() -> Array:
	var out: Array = []
	if field == null:
		return out
	for b in field.blockers():
		if not is_instance_valid(b) or b.is_destroyed() or b.is_preview():
			continue
		out.append({
			"blocker": b,
			"attackers": attackers_on(b),
			"dps": pressure_on(b),
			"seconds": seconds_to_fail(b),
			"fraction": b.health_fraction(),
			"level": warn_level(b),
		})
	return out


## One row per live objective. `attacking` is what is already on it — the number that matters
## once a lane is open, when barricade health has stopped being the story.
func objective_report() -> Array:
	var out: Array = []
	if field == null:
		return out
	for o in field.objectives():
		if not is_instance_valid(o) or o.is_destroyed():
			continue
		var n := 0
		for a in field.agents():
			if is_instance_valid(a) and a.state == LaneAgent.State.ATTACKING \
					and a.target_objective == o:
				n += 1
		out.append({
			"objective": o,
			"attacking": n,
			"fraction": o.health_fraction(),
			"critical": o.critical,
		})
	return out


# -------------------------------------------------------------------------------- scanning

func _refresh(cause: TDBlocker) -> void:
	var before := _open_from
	_open_from = _build_open()
	_emit_breach(before, _open_from, cause)
	_update_warnings()
	_update_breach_state()


## Backward flood from every live objective, stopping at live blockers.
##
## Mirrors [method TDField._rebuild_reach] with one difference that is the whole point: an
## edge carrying a live blocker records the distance past it and does NOT propagate upstream,
## because everything behind that blocker is still protected by it.
func _build_open() -> Dictionary:
	var open: Dictionary = {}
	if field == null or field.graph == null:
		return open
	var graph := field.graph

	var reached: Dictionary = {}
	var stack: Array[int] = []
	for o in field.objectives():
		if not is_instance_valid(o) or o.is_destroyed() or o.lane_node < 0:
			continue
		if not reached.has(o.lane_node):
			reached[o.lane_node] = true
			stack.append(o.lane_node)

	while not stack.is_empty():
		var n: int = stack.pop_back()
		for e in graph.incoming(n):
			var guard := _deepest_guard(e)
			if guard < 0.0:
				open[e] = FULLY_OPEN
				var from := graph.edge_from(e)
				if not reached.has(from):
					reached[from] = true
					stack.append(from)
			else:
				open[e] = guard
	return open


## How far along `edge` the last live blocker stands, or -1 when none does. The DEEPEST one,
## not the nearest: a lane with three barricades is open only past the last of them.
func _deepest_guard(edge: int) -> float:
	var deepest := -1.0
	for b in field.blockers():
		# Not `is_destroyed`: a blocker still spinning up after a relocation guards nothing,
		# and the forecast has to agree with [method TDField.blocker_ahead] about that or a
		# lane reads as shut while the wave is walking straight through it.
		if not is_instance_valid(b) or not b.is_active() or b.is_preview():
			continue
		# …and about WHAT it stops. A wall that holds furniture and lets spirits through is an
		# open lane to a spirit, so a forecast that counted it would report a route as shut while
		# half the wave strolls down it.
		if not b.stops_channel(channel):
			continue
		var at := b.stop_distance_on(edge)
		if at >= 0.0 and at > deepest:
			deepest = at
	return deepest


## A breach is any edge whose open point moved CLOSER — the flood values are ordered
## [constant FULLY_OPEN] < guard distance < [constant CLOSED], so one numeric comparison
## covers all three transitions: closed becoming guarded, guarded becoming open, and a guard
## receding down the lane as the deepest barricade of several falls.
##
## Only a blocker dying can move a value down. Building one raises it; losing an objective
## removes edges from the flood entirely, which raises them to [constant CLOSED].
func _emit_breach(before: Dictionary, after: Dictionary, cause: TDBlocker) -> void:
	if before.is_empty():
		return          # first scan of the level is not a breach
	var opened := PackedInt32Array()
	for e in after.keys():
		if float(after[e]) < float(before.get(e, CLOSED)):
			opened.push_back(int(e))
	if opened.is_empty():
		return
	breached.emit(cause, opened)


func _update_warnings() -> void:
	if field == null:
		return
	for b in field.blockers():
		if not is_instance_valid(b) or b.is_preview():
			continue
		if b.is_destroyed():
			_warn.erase(b)
			continue
		var level := warn_level(b)
		if int(_warn.get(b, Warn.NONE)) == level:
			continue
		_warn[b] = level
		blocker_warning.emit(b, level)
	# Blockers freed outright rather than left as wreckage never fire `destroyed`, so the
	# table is swept here instead of relying on that signal alone.
	for b in _warn.keys():
		if not is_instance_valid(b):
			_warn.erase(b)


func _update_breach_state() -> void:
	var now := false
	if field != null:
		for a in field.agents():
			if _is_through(a):
				now = true
				break
	if now == _is_breached:
		return
	_is_breached = now
	if now:
		breach_started.emit()
	else:
		breach_ended.emit()
