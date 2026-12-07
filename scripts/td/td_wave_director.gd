## wave_director.gd — runs a level's rounds: build phase, release, clear, next.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## [TDSpawner] answers "how do I feed one doorway". This answers "what is a night made of":
## which groups come out of which doors, in what order, with which pauses, and when the round
## is over. They are separate because the spawner is the part a project might want on its own
## (a level with one endless entrance needs no rounds at all), and because keeping the timing
## of a single stream out of the structure of a night is what makes both testable.
##
## ─── One spawner per group, built and thrown away ────────────────────────────────────
##
## Each running group gets its own [TDSpawner], configured from the group and freed when it has
## released its last body. The obvious alternative — one long-lived spawner per door, reused —
## breaks the moment two groups want the same door with different intervals, which is a wave
## shape a designer will reach for immediately ("a steady trickle from the north AND a burst
## through it"). Nodes are cheap; a scheduling conflict that only appears in one authored round
## is not.
##
## ─── The round ends when the field is CLEAR, not when spawning stops ────────────────
##
## Releasing the last body is not the end of a round — the player still has to deal with it.
## So SPAWNING is followed by CLEARING, which waits on [member alive_count]. That is a Callable
## rather than a hard call into [TDField] so a host can define "clear" its own way: ignoring
## something being carried off, counting a boss twice, whatever the game needs.
##
## ─── Waves are a chain PER DOORWAY ───────────────────────────────────────────────────
##
## A group's [member SpawnGroup.trigger] can say "after the previous wave", and the previous wave
## is the one before it AT THE SAME GATE — that is the sentence a designer is writing ("then
## twelve more out of the north once that lot is inside"), and it is not the same as "the previous
## group in the round", which might be coming out of a door on the other side of the level.
##
## So the round is walked as a set of chains, one per doorway, derived from the group order
## ([method WaveSpec.predecessors_of]). Two things follow from doing it that way rather than with
## a stored wave index:
##
##   * a group naming three gates belongs to three chains and waits for the previous wave in
##     ALL of them, launching once. A launch per door at its own time would silently turn one
##     authored wave into three with nothing on screen to say so.
##   * a wave whose count rolls to zero counts as already done, so the wave behind it is not left
##     waiting on a beat that never happened.
##
## Ordinary time-triggered groups are untouched by any of this: they still count down from the top
## of the round, exactly as they did before triggers existed.
class_name TDWaveDirector
extends Node

## A round's build phase has begun. `seconds` is 0 for a round that waits for [method begin].
signal build_started(index: int, seconds: float)
## Bodies are being released.
signal round_started(index: int, spec: WaveSpec)
## One group began releasing. Useful for a "north door!" callout.
signal group_started(index: int, group: SpawnGroup, count: int)
## Everything this round released is gone. The round is over.
signal round_cleared(index: int)
## Last round cleared. The night is won.
signal all_rounds_cleared
## Everything the wave was walking at is gone. The night is lost.
signal defeated(at_round: int)
## A body was released. Forwarded from the spawners so a host has one place to watch.
signal released(body: Node3D, group: SpawnGroup)

enum Phase {
	IDLE,       ## not running
	BUILD,      ## between rounds: the player is spending scrap
	SPAWNING,   ## groups are releasing
	CLEARING,   ## everything is out; waiting for the field to empty
	COMPLETE,   ## every round cleared
	DEFEAT,     ## the objectives are gone; the night is over the other way
}

@export var rounds: Array[WaveSpec] = []
## Roll straight into the next round's build phase when one clears. False leaves the director
## in BUILD until [method begin] is called, which is the "press Space when you are ready" loop.
@export var auto_advance: bool = true
## Seconds of grace after the field empties before the round is declared cleared. Stops a
## momentary gap — the last body captured while the next has not spawned — ending a round early.
@export var clear_grace: float = 0.6

var field: TDField
## Required. `func(group: SpawnGroup, entry: SpawnEntry) -> Node3D` — builds one body, unparented.
##
## Takes the GROUP and the ENTRY, which is the whole reason this seam is not just
## [TDSpawner.factory]: the host needs to know what to build, and the module must not know what
## a "melee" is. `entry.kind` is that opaque id; `entry.params` is whatever else the host
## declared about this kind in the menu (here, what fraction arrive possessing a prop) and which
## this module carries without looking inside.
##
## The entry is dealt HERE rather than by the host asking the group, because an exact roster
## ("three melee and one Hangman") is a property of the whole group and cannot be answered one
## body at a time — the director rolls the roster when the group starts and deals from it.
var factory: Callable
## Optional. `func(body: Node3D, agent: LaneAgent, group: SpawnGroup) -> void`.
var configure: Callable
## Optional. `func(group: SpawnGroup, at: Vector3) -> bool` — forwarded to every spawner as
## [member TDSpawner.release], with the group folded in.
##
## Return true and no node is built for that release. The Outbreak case: a perimeter group is
## naked spirits, which belong in the C++ horde as SoA rows rather than as node entities, and
## everything else about the group — count, cadence, delay, scatter, the ring roll — should
## still drive them.
##
## Set this and [member alive_count] together, or a round clears while the horde is alive.
var release: Callable
## Where released bodies are parented. Defaults to this node's parent.
var container: Node
## `func() -> int`. Defaults to the field's live agent count.
var alive_count: Callable
## Optional. `func(group: SpawnGroup) -> int` — how many of THAT group's bodies are still up.
##
## Only AFTER_PREVIOUS_CLEARED asks. The default counts the nodes the group released and are
## still in the tree, which is exactly right for node bodies and blind to anything released
## through [member release] (a horde row is not a node and cannot be counted this way). A host
## running raw releases behind a "wait until it is dead" trigger has to answer this itself, or
## the wave behind it starts the moment the spawner finishes.
var group_alive_count: Callable
## `func() -> Vector3` — the middle of a PERIMETER group's ring. Defaults to the centre of the
## graph's objective nodes, which is what a wave coming over the wall is coming for.
var perimeter_center: Callable

## ─── Pacing by what is alive (Docs/HauntRun.md 13.3; brick city's haunt stands) ──────
## All off by default: a night that never sets them runs exactly as before.
##
## [member early_share] > 0: when every spawner has finished and what the round has released is
## down to that share alive, the time-triggered waves still waiting are pulled forward — all of
## them by the same amount, so a wave's doors keep their stagger and later waves their spacing —
## never sooner than [member early_gap] after the last launch. A defense that kills fast gets
## less dead time; one that only holds the wave waits for the clock as authored.
@export_range(0.0, 1.0, 0.05) var early_share: float = 0.0
@export var early_gap: float = 3.0
## > 0: while the bodies alive cost this much or more, no spawner releases (their timers wait).
## The cost of one body is [member body_cost], or 1.
@export var live_cap: float = 0.0
## Optional. `func(body: Node3D) -> float` — what one live body counts against [member live_cap].
var body_cost: Callable
## Optional. `func() -> float` — scales every timer here and in the spawners (a world slow
## motion or fast forward). Defaults to 1.
var time_scale: Callable

var phase: Phase = Phase.IDLE
var index: int = -1

var _rng := RandomNumberGenerator.new()
var _timer: float = 0.0
var _waves: Array[Wave] = []      ## one per group of the current round, in beat order
var _running: Array[TDSpawner] = []
var _clear_timer: float = 0.0
var _since_launch: float = 0.0
## How many times waiting waves were pulled forward by [member early_share] (a readout).
var early_launches: int = 0


## One group of the current round, and how far along it is.
##
## Held per round rather than per group so a [SpawnGroup] stays pure authored data — the same
## resource can be in a menu's edit copy and in a running night at once, and a `launched` flag
## on it would leak one into the other.
class Wave extends RefCounted:
	var group: SpawnGroup
	## Bodies out of ONE doorway, rolled at the top of the round. A roster re-rolls per door at
	## launch (see [method TDWaveDirector._launch_one]); this is what the readout budgets against.
	var count: int = 0
	## Indices into `_waves` this one waits for. Empty for a time-triggered wave.
	var preds: Array[int] = []
	## The trigger is satisfied and `timer` is counting down the group's delay.
	var armed: bool = false
	var timer: float = 0.0
	var launched: bool = false
	## Bodies this wave has put in the level so far (alive or not): the pacing's "released".
	var sent: int = 0
	var spawners: Array[TDSpawner] = []
	## Nodes this wave put in the level, for AFTER_PREVIOUS_CLEARED. Pruned as they die.
	var bodies: Array = []

	func is_releasing() -> bool:
		for s in spawners:
			if is_instance_valid(s) and s.is_running():
				return true
		return false

	## Bodies of this wave still standing. Freed and out-of-tree nodes are dropped as we go, so
	## the array cannot grow into a round-long leak of dead references.
	func alive() -> int:
		var i := bodies.size() - 1
		while i >= 0:
			# Variant, never a typed `Node`: assigning an already-freed instance to a typed
			# variable is an error in itself, so the validity test would never be reached.
			var b: Variant = bodies[i]
			if not is_instance_valid(b) or not (b as Node).is_inside_tree():
				bodies.remove_at(i)
			i -= 1
		return bodies.size()


func _ready() -> void:
	if container == null:
		container = get_parent()
	# Losing is a state the director has to own, not something the host notices and works
	# around. Without it a dead rig leaves the night still running — the next round's build
	# phase opens on a level with nothing left to defend, and the wave keeps arriving to attack
	# a wreck. Connected here rather than polled: the field already knows the moment it happens.
	if field != null and not field.all_objectives_destroyed.is_connected(_on_all_lost):
		field.all_objectives_destroyed.connect(_on_all_lost)


func _on_all_lost() -> void:
	if phase == Phase.DEFEAT or phase == Phase.IDLE:
		return
	var lost_at := index
	stop()
	phase = Phase.DEFEAT
	index = lost_at          # `stop` clears it, and which round beat you is the whole readout
	defeated.emit(lost_at)


func set_seed(s: int) -> void:
	_rng.seed = s


func round_count() -> int:
	return rounds.size()


func current_spec() -> WaveSpec:
	return rounds[index] if index >= 0 and index < rounds.size() else null


func is_running() -> bool:
	return phase != Phase.IDLE and phase != Phase.COMPLETE and phase != Phase.DEFEAT


func is_over() -> bool:
	return phase == Phase.COMPLETE or phase == Phase.DEFEAT


# --------------------------------------------------------------------------------- drive

## Start the night at round 0 (or `from`). Puts the director in that round's build phase; the
## round itself begins when the timer runs out or [method begin] is called.
func start(from: int = 0) -> void:
	stop()
	if rounds.is_empty():
		return
	index = clampi(from, 0, rounds.size() - 1)
	_enter_build()


## Skip the rest of the build phase and release the round now. This is the Space bar.
func begin() -> void:
	if phase != Phase.BUILD:
		return
	_enter_round()


## Halt everything and drop back to IDLE. Bodies already in the level are left alone — killing
## them is the host's business, and a director that deleted the wave on stop would be unusable
## as a pause.
func stop() -> void:
	for s in _running:
		if is_instance_valid(s):
			s.stop()
			s.queue_free()
	_running.clear()
	_waves.clear()
	phase = Phase.IDLE
	index = -1
	_timer = 0.0
	_clear_timer = 0.0


func time_left() -> float:
	return maxf(_timer, 0.0)


## How many bodies this round still has to release. The other half of a wave readout — the
## first half is how many are alive, which the host already knows.
func left_to_release() -> int:
	var n := 0
	for s in _running:
		if is_instance_valid(s):
			n += s.remaining()
	for w in _waves:
		# A wave that has not been fanned out into spawners yet has a count that is PER DOOR, so
		# it has to be multiplied here. Launched waves need no such fix: each of their doors
		# already owns a spawner reporting its own remainder.
		if not w.launched:
			n += w.count * w.group.stream_count()
	return n


## Which beat of `id` is running, counting from 1, or 0 when that gate is quiet. What a HUD says
## as "north gate — wave 2 of 3".
func wave_number_at(id: StringName) -> int:
	var n := 0
	for w in _waves:
		if not w.group.uses_door(id):
			continue
		n += 1
		if not w.launched or w.is_releasing():
			return n
	return 0


func wave_total_at(id: StringName) -> int:
	var n := 0
	for w in _waves:
		if w.group.uses_door(id):
			n += 1
	return n


func _process(delta: float) -> void:
	if time_scale.is_valid():
		delta *= float(time_scale.call())
	match phase:
		Phase.BUILD: _tick_build(delta)
		Phase.SPAWNING: _tick_spawning(delta)
		Phase.CLEARING: _tick_clearing(delta)
		_: pass


func _tick_build(delta: float) -> void:
	if _timer <= 0.0:
		return              # 0 means "wait for begin()", not "start immediately"
	_timer -= delta
	if _timer <= 0.0:
		_enter_round()


func _tick_spawning(delta: float) -> void:
	_since_launch += delta
	_pace_early()
	# Waves waiting on their trigger, then on their delay. Counted down here rather than by giving
	# each spawner a warmup, so `left_to_release` can see them and a stop() cancels them.
	#
	# Forward order, so a chain of AFTER_PREVIOUS waves can advance more than one link in a frame
	# when the wave in front of it released nothing.
	for w in _waves:
		if w.launched:
			continue
		if not w.armed:
			if not _trigger_ready(w):
				continue
			w.armed = true
			w.timer = maxf(w.group.delay, 0.0)
		w.timer -= delta
		if w.timer <= 0.0:
			_launch(w)

	_prune_running()
	if _all_launched() and _running.is_empty():
		phase = Phase.CLEARING
		_clear_timer = clear_grace


## Has this wave's trigger fired? The delay is counted separately, afterwards — "ten seconds after
## the previous wave is cleared" is one number measured from an event, not two.
func _trigger_ready(w: Wave) -> bool:
	if w.group.trigger == SpawnGroup.Trigger.ROUND_START:
		return true          # armed at the top of the round; the delay is the whole wait
	for k in w.preds:
		var p: Wave = _waves[k]
		# Not launched yet is the important case: a chain must not skip ahead because the wave in
		# front of it happens to have no spawner running YET.
		if not p.launched or p.is_releasing():
			return false
		if w.group.trigger == SpawnGroup.Trigger.AFTER_PREVIOUS_CLEARED and _group_alive(p) > 0:
			return false
	return true


## How many of one wave's bodies are still up. The host seam first — only it can count anything
## that was released as something other than a node.
func _group_alive(w: Wave) -> int:
	if group_alive_count.is_valid():
		return int(group_alive_count.call(w.group))
	return w.alive()


func _all_launched() -> bool:
	for w in _waves:
		if not w.launched:
			return false
	return true


## Waits for the level to empty. The grace timer is what stops a round ending in the gap
## between the last body of one group dying and the first of the next appearing.
func _tick_clearing(delta: float) -> void:
	if _alive() > 0:
		_clear_timer = clear_grace
		return
	_clear_timer -= delta
	if _clear_timer > 0.0:
		return
	round_cleared.emit(index)
	if index + 1 >= rounds.size():
		phase = Phase.COMPLETE
		all_rounds_cleared.emit()
		return
	index += 1
	_enter_build()


func _alive() -> int:
	if alive_count.is_valid():
		return int(alive_count.call())
	return field.live_agent_count() if field != null else 0


func _enter_build() -> void:
	phase = Phase.BUILD
	var spec := current_spec()
	_timer = spec.build_seconds if spec != null else 0.0
	# auto_advance off means every round is a manual start, so the timer is ignored entirely
	# rather than silently firing behind a player who was told to press a key.
	if not auto_advance:
		_timer = 0.0
	build_started.emit(index, _timer)


func _enter_round() -> void:
	var spec := current_spec()
	if spec == null:
		phase = Phase.COMPLETE
		all_rounds_cleared.emit()
		return
	phase = Phase.SPAWNING
	_timer = 0.0
	_waves.clear()
	# Counts are rolled HERE, at the top of the round, not when each group starts. A HUD that
	# says "38 incoming" has to be able to say it before the third group has begun, and a count
	# rolled late would make that number change while the player watched it.
	for i in spec.groups.size():
		var g: SpawnGroup = spec.groups[i]
		if g == null:
			continue
		var w := Wave.new()
		w.group = g
		w.count = g.roll_count(_rng)
		_waves.append(w)
	# Predecessors are resolved against the WAVE list, which skipped any null group, so the
	# indices a spec hands back have to be mapped onto it rather than used directly.
	_resolve_predecessors(spec)
	# A wave that rolled nothing is DONE, not skipped: the wave behind it in the chain is waiting
	# for "the previous wave", and a beat that released zero bodies still happened.
	for w in _waves:
		if w.count <= 0:
			w.launched = true
	round_started.emit(index, spec)
	# Launch whatever is ready on frame zero rather than waiting for the next `_process`, so a
	# round with no delays has released its first body before anything can ask what is happening.
	_tick_spawning(0.0)
	# A round whose every group rolled zero is over before it began; without this it would sit
	# in SPAWNING forever waiting for spawners that were never created.
	if _all_launched() and _running.is_empty():
		phase = Phase.CLEARING
		_clear_timer = clear_grace


func _resolve_predecessors(spec: WaveSpec) -> void:
	var row_of := {}          # index in spec.groups -> index in _waves
	var at := 0
	for i in spec.groups.size():
		if spec.groups[i] != null:
			row_of[i] = at
			at += 1
	for i in spec.groups.size():
		if not row_of.has(i):
			continue
		var w: Wave = _waves[row_of[i]]
		if not w.group.waits_for_previous():
			continue          # a time-triggered wave waits for the clock, not for a gate
		for k in spec.immediate_predecessors_of(i):
			if row_of.has(k):
				w.preds.append(row_of[k])


## Build the spawner for one group and set it going.
## A group naming several doorways becomes several spawners — one per door, each running the
## group's whole shape.
##
## Fanned out HERE rather than taught to [TDSpawner], because a spawner that could feed more
## than one doorway would need its own idea of which door the next body belongs to, and that is
## a scheduling question the round already answers. One spawner still means one entrance, which
## is what keeps its interval, warmup and remaining-count honest.
func _launch(w: Wave) -> void:
	w.launched = true
	_since_launch = 0.0
	var group := w.group
	var ids := group.door_list()
	if group.is_perimeter() or ids.size() <= 1:
		_launch_one(w, w.count, group.door_id)
		return
	for id in ids:
		_launch_one(w, w.count, StringName(id))


func _launch_one(w: Wave, count: int, door_id: StringName) -> void:
	var group := w.group
	# Either seam is enough on its own: a night made only of Outbreak groups needs no factory,
	# because nothing it releases is ever a node.
	if field == null or not (factory.is_valid() or release.is_valid()):
		return
	var s := TDSpawner.new()
	s.name = "GroupSpawner"
	s.field = field
	s.door_id = door_id
	s.spread = group.spread
	if group.is_perimeter():
		# Rolled per body, not per group: a ring where every body appears at the same angle is
		# a door with extra steps, and 360° is the entire point of the mode.
		#
		# ⚠ THE CENTRE IS RESOLVED PER BODY TOO, inside the lambda. Captured into a local first,
		# it was sampled ONCE per wave launch — fine for a fixed objective, wrong the moment
		# [member perimeter_center] tracks something that moves (the vehicle game's whole night
		# rings a driving Elephant). A wave pinned to where the target was when the round started
		# is a wave you beat by driving away from it.
		s.origin = func() -> Vector3:
			return group.roll_perimeter_point(_rng, _ring_center())
	s.container = container if container != null else get_parent()
	# Interval is re-rolled per spawn below; this is the first gap only.
	s.interval = group.roll_interval(_rng)
	s.set_seed(_rng.randi())
	s.hold = over_cap
	if time_scale.is_valid():
		s.time_scale = time_scale
	# Dealt from, not re-rolled: in exact mode this list IS the authored roster, and asking the
	# group per body would hand out a fresh random kind every time and lose the amounts.
	#
	# Rolled PER DOOR, so "about four" out of three gates is three independent fours rather than
	# the same roll copied — which is what a group's shape being per-door means everywhere else.
	var roster := group.build_entry_roster(_rng, count)
	# The roster answers how many in exact mode: an entry that says "about four" decides its own
	# amount, so taking the count from anywhere else releases a different number of bodies than
	# there are kinds to give them.
	var releases := roster.size() if group.uses_exact_counts() else count
	var dealt := [0]
	# Only when the host actually has one. A wrapper lambda is ALWAYS valid, so assigning it
	# unconditionally hides an unset host factory from `TDSpawner.spawn_one`'s own
	# `factory.is_valid()` guard and turns "this night builds no nodes" into a call on an
	# invalid Callable. A release-only night (every group handled by [member release]) is a
	# supported configuration and must not need a factory to exist.
	if factory.is_valid():
		s.factory = func() -> Node3D:
			var i: int = dealt[0]
			dealt[0] = i + 1
			var entry: SpawnEntry = roster[i] if i < roster.size() else SpawnEntry.make(&"", 0)
			return factory.call(group, entry)
	s.configure = func(body: Node3D, agent: LaneAgent) -> void:
		if configure.is_valid():
			configure.call(body, agent, group)
	if release.is_valid():
		s.release = func(at: Vector3) -> bool: return bool(release.call(group, at))
	s.spawned.connect(func(body: Node3D, _a: LaneAgent) -> void:
		# Re-roll the gap after every release. Rolling once per group would give a group that
		# is uniformly fast or uniformly slow, which is not what "random interval" means to
		# anyone who asked for it — they want an uneven trickle.
		s.interval = group.roll_interval(_rng)
		# Remembered so a later wave can wait for THIS one to be dead. Nothing else reads it, and
		# `Wave.alive()` prunes as it counts, so it is not a round-long list of dead references.
		w.bodies.append(body)
		w.sent += 1
		released.emit(body, group))
	# The cadence must keep wobbling for a group that releases no nodes at all, or an Outbreak
	# wave arrives as a metronome while every other group trickles.
	s.released_raw.connect(func(_at: Vector3) -> void:
		s.interval = group.roll_interval(_rng))
	# Added to the field so TDSpawner's own parent walk finds it, exactly as a hand-placed
	# spawner would.
	field.add_child(s)
	s.start(releases)
	_running.append(s)
	w.spawners.append(s)
	group_started.emit(index, group, releases)


## Middle of the ring an outbreak arrives around. The objectives, because that is what a wave
## that ignores the routes is coming for — averaged rather than nearest, so a level with two
## anchors gets one ring around both instead of a ring around whichever was authored first.
## Send the next wave now (the player's "call early"): in a build phase that is [method begin];
## while spawning, every time-triggered wave still waiting moves forward by the earliest one's
## wait. False when there is nothing to send.
func launch_next() -> bool:
	if phase == Phase.BUILD:
		begin()
		return true
	if phase != Phase.SPAWNING:
		return false
	return _shift_waiting()


## Live bodies' cost is at or over [member live_cap].
func over_cap() -> bool:
	return live_cap > 0.0 and live_cost() >= live_cap


func live_cost() -> float:
	var sum := 0.0
	for w in _waves:
		w.alive()
		for b in w.bodies:
			sum += float(body_cost.call(b)) if body_cost.is_valid() else 1.0
	return sum


func _pace_early() -> void:
	if early_share <= 0.0 or _since_launch < early_gap:
		return
	_prune_running()
	if not _running.is_empty():
		return
	var sent := 0
	var alive := 0
	for w in _waves:
		if w.launched:
			sent += w.sent
			alive += w.alive()
	if sent <= 0 or float(alive) > early_share * float(sent):
		return
	if _shift_waiting():
		early_launches += 1


## Every armed, time-triggered wave still waiting moves forward by the shortest wait among them.
func _shift_waiting() -> bool:
	var least := INF
	for w in _waves:
		if not w.launched and w.armed and w.group.trigger == SpawnGroup.Trigger.ROUND_START:
			least = minf(least, w.timer)
	if least == INF:
		return false
	for w in _waves:
		if not w.launched and w.armed and w.group.trigger == SpawnGroup.Trigger.ROUND_START:
			w.timer -= least
	_since_launch = 0.0
	return true


func _ring_center() -> Vector3:
	if perimeter_center.is_valid():
		return perimeter_center.call()
	if field == null or field.graph == null:
		return Vector3.ZERO
	var sum := Vector3.ZERO
	var n := 0
	for node in field.graph.objectives():
		sum += field.graph.node_position(node)
		n += 1
	return sum / float(n) if n > 0 else Vector3.ZERO


func _prune_running() -> void:
	var i := _running.size() - 1
	while i >= 0:
		var s := _running[i]
		if not is_instance_valid(s):
			_running.remove_at(i)
		elif not s.is_running():
			s.queue_free()
			_running.remove_at(i)
		i -= 1
