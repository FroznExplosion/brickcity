## vacuum_beam.gd
## The energy pack: a held beam that drains ghosts and hauls them around.
##
## The right-hand half of the GDD's "Kinetic Breakers vs Energy Trappers" split. The
## kinetic gun is the existing [TestGun] and needs nothing new; this is the other tool.
##
## Two jobs, and they are the same action:
##   DRAIN  — continuous energy damage. Because the energy [Element] is tuned to the
##            ectoplasm layer, it bypasses a possessed prop's shell entirely and hits
##            the ghost inside intact furniture (SPEC Amendment A.2). No special-casing.
##   WRANGLE — an EXPOSED spirit is tethered and dragged toward a point in front of the
##            player.
##
## THE FEEL (Ghostbusters): pull authority is a function of remaining health, so a fresh
## special fights the beam and wins, and every second of drain makes it easier to steer.
## Draining is not damage-as-a-means-to-death; on a special it is literally how you gain
## control. See `BaseGhost.wrangle_strength()`.
##
## Commons and specials diverge at the bottom of the bar:
##   COMMON  — drains to zero and bursts.
##   SPECIAL — clamps at `subdue_floor`, stays alive, and becomes trivially draggable so
##             you can steer it into a deployed [AnchorTrap]. Killing a special is not
##             the win condition; walking it into the box is.
class_name VacuumBeam
extends Node3D

## A ghost entered/left the beam.
signal tether_changed(ghost: BaseGhost)
## A common was drained to nothing.
signal ghost_burst(at: Vector3)
## A special hit its subdue floor and is ready to be walked into a trap.
signal ghost_subdued(ghost: BaseGhost)

## What the beam AIMS along. Usually the PlayerRig's camera.
@export var aim_source: Node3D
## What the beam VISUALLY comes out of — the gun's muzzle. Separate from `aim_source`
## on purpose: aiming from the camera keeps targeting honest, but a stream that spawns
## at the player's eye looks wrong. Falls back to this node's own position.
@export var muzzle: Node3D
## Energy element — must be tuned to the ectoplasm layer or the beam will hammer the
## prop shell instead of passing through it.
@export var element: Element

@export_group("Drain")
## The number the whole ghost balance is set against:
##
##     COMMON   shell ~100 -> broken in ~0.5 s   ghost  50 -> pops almost at once
##     SPECIAL  shell ~800 -> broken in ~4 s     ghost 500 -> wrestled down, then trapped
##
## A kinetic gun runs about twice this against furniture, so shooting the prop off is the
## fast way in and the beam is the thorough one.
@export var damage_per_second: float = 200.0
@export var max_range: float = 22.0
## Fraction of the beam's output that is KINETIC rather than energy, used ONLY while the
## target is still inside its prop. DamageSystem splits it off `element_ratio`
## (Amendment A.2); there is no second damage path.
##
## 0 since 2026-12-01 (Docs/HauntRun.md 8.1): the beam is plasma, and plasma does only a
## fraction of kinetic's damage to a possessed object (the ghost routes it there while it is
## possessed, [method BaseGhost.take_packet], at the matrix's energy-vs-object rate). So
## the gun is the fast way to break furniture and the beam a slow one. It was 1.0 in
## BoomerBorder: the beam chewed furniture at full kinetic rate.
##
## Applied only while possessed. A free spirit is immune to kinetic ([BaseGhost] zeroes
## that matrix cell), so a kinetic share aimed at an exposed ghost would be a silent DPS cut.
@export_range(0.0, 1.0, 0.05) var shell_damage_ratio: float = 0.0

@export_group("Homing")
## Mirrors the gun's two homing zones so both weapons aim the same way — inside the
## INNER cone the beam locks on hard; between inner and outer it curves toward the ghost
## but only gets a weak hold. Values match TestGun's AIM_CONE_DEG / OUTER_CONE_DEG.
## NOT read off TestGun directly: that lives in test/, and scripts/ must not depend on
## it. If those constants move, move these too.
@export var inner_cone_degrees: float = 10.0
@export var outer_cone_degrees: float = 30.0
## Retention cone for an EXPOSED spirit once the beam has hold of it. Deliberately huge:
## a wrangled ghost thrashes across a wide arc, and losing it because it lunged past the
## acquisition cone is the opposite of a tug of war. Objects get no such generosity —
## `object_retain_scale` below — because a possessed prop does not fight back.
@export var ghost_retain_degrees: float = 65.0
## Retention multiplier on the outer cone for a POSSESSED prop. It sits still; a modest
## widening is all a shaky hand needs.
@export var object_retain_scale: float = 1.4
## Degrees of "off centre" each metre of range is worth when choosing between candidates.
## Angle alone happily locks a soda can across the room over the ghost at arm's length,
## which is not what anyone means by "nearest".
@export var distance_bias_degrees: float = 0.9
## Drain and grip multipliers while the target is only in the OUTER zone. The beam still
## connects — you can see it bend onto the ghost — it just does not bite properly until
## you put the ghost in the middle of the reticle.
@export_range(0.0, 1.0, 0.05) var outer_drain_factor: float = 0.45
@export_range(0.0, 1.0, 0.05) var outer_grip_factor: float = 0.35
## Counter a holder gets for free, before any earned by pulling against the lunge.
##
## 0 for the player: countering is the skill, and handing it out would give away the fight.
##
## NON-ZERO FOR A MACHINE, and it is the difference between a Vacuum Node that works and
## one that does not. Counter is earned by sweeping the aim AGAINST the ghost's lunge — but
## a tower's head TRACKS its target, so it sweeps the same way the ghost is running and
## scores a flat zero forever. With no counter it gets no drain bonus and no pull bonus, so
## a healthy special lunges away at ~3.2 m/s against ~0.7 m/s of haul and simply leaves;
## the node looks like it is doing nothing, because it is. A machine cannot read a lunge,
## but it does not tire either — this is it holding steady.
@export_range(0.0, 1.0, 0.05) var base_counter: float = 0.0

@export_group("Capacity")
## Free spirits the stream can hold at once.
##
## Objects are NOT included in this — see [member max_objects]. A room full of clutter
## should be hooverable in one sweep; a room full of furniture should not.
@export var max_targets: int = 3
## Of those, how many may be SPECIALS. One: a special is the whole fight, and letting the
## stream hold two would mean neither is ever wrestled down.
@export var max_specials: int = 1
## A possessed prop takes the WHOLE stream. Boring through furniture is a single-file job,
## so grabbing an object means grabbing nothing else — that asymmetry is the reason to
## break props first and hoover the spirits after.
@export var max_objects: int = 1
## Sideways spacing between held ghosts at the hold point, so three do not stack into one
## blob in front of the player.
@export var multi_hold_spacing: float = 1.1

@export_group("Wrangle")
## How far in front of the aim source a tethered ghost is hauled to.
@export var hold_distance: float = 3.2
@export var hold_height: float = -0.2
## Set = haul held ghosts INTO this node instead of to a point in front of the aim source.
## What makes a fixed emplacement (a Vacuum Node tower) out of the same beam the player
## carries: the tower reels its catch in to itself rather than steering it around.
## See [method _hold_point].
@export var hold_anchor: Node3D
## Extra drain while the player is perfectly countering the ghost's lunge. Countering is
## not just faster hauling — fighting it properly hurts it, which is what makes wrangling
## an attack rather than a chore.
@export var counter_damage_bonus: float = 1.2
## How much of the counter reading comes from SWEEPING THE AIM versus walking backwards.
## Aim dominates: the stream is what has hold of the ghost, so hauling with the stream is
## the verb. Body movement contributes so backpedalling against a lunge also reads.
@export var counter_aim_weight: float = 14.0
## Smoothing on the counter reading, per second. Raw frame-to-frame aim delta is far too
## noisy to drive damage off — unsmoothed it flickers between 0 and 1 every frame.
@export var counter_smoothing: float = 8.0

@export_group("Look")
@export var beam_color: Color = Color(0.45, 0.9, 1.0)
@export var beam_radius: float = 0.05
## Segments in the curved stream. More = smoother arc, and it is rebuilt every frame.
@export var beam_segments: int = 18
## How far along the aim direction the curve's control point sits, as a fraction of the
## muzzle-to-ghost distance. This is what makes the stream LEAVE THE BARREL STRAIGHT and
## bend onto the target, instead of being an obviously wrong straight line to the side.
@export_range(0.0, 1.0, 0.05) var curve_bias: float = 0.55

## Which homing zone the current target sits in.
enum Zone { NONE, OUTER, INNER }

var active: bool = false

## One ghost the stream currently has hold of.
##
## The beam holds a SET, not a single target: up to `max_targets` spirits (at most
## `max_specials` of them special), or exactly one possessed prop, never both. Each grip
## carries its own zone, aim point and counter reading, because the ghosts are in different
## places and struggling in different directions — a shared counter would credit a player
## for fighting a lunge that belongs to some other ghost.
class Grip:
	var ghost: BaseGhost
	var zone: Zone = Zone.NONE
	var point: Vector3 = Vector3.ZERO
	var counter: float = 0.0

	func _init(g: BaseGhost) -> void:
		ghost = g

var _grips: Array[Grip] = []
var _beam: MeshInstance3D
var _beam_mesh: ImmediateMesh
## Optional. `func(g: BaseGhost) -> bool` — may this beam lock onto that ghost at all?
##
## For an emitter that FEEDS something with a limit. A trapper node whose box is full can still
## burn commons down, but it can never finish a special — and a beam that goes on hauling one it
## cannot deliver pins the catch at the mouth of a dead box forever, which reads as the tower
## having broken. Ruling the target out is the honest version of "I cannot help you".
##
## Checked in [method _best_sample], which is the one place both acquisition and retention pass
## through, so a target that becomes ineligible mid-hold is dropped rather than merely not picked
## up again.
var can_target: Callable

## HOOKS for an owner that turns the stream into another tool (Docs/EstateCapture.md 3: the
## estate's cutting torch, freezing nozzle and gravity tether). All three unset = the beam
## exactly as the defense scene has always had it; nothing below changes when they are empty.
##
## `func(g: BaseGhost, delta: float, zone: Zone, counter: float) -> bool` -- what one held
## ghost gets this frame instead of (true) or as well as (false) the plasma drain. `delta` is
## already this grip's share of the stream.
var effect_hook: Callable
## `func(g: BaseGhost, to: Vector3, delta: float, counter: float) -> bool` -- true: the owner
## moved (or chose not to move) the ghost itself, so [method BaseGhost.apply_pull] is skipped.
## `delta` is already scaled by the grip's zone.
var pull_hook: Callable
## `func(delta: float, from: Vector3, dir: Vector3) -> Vector3` -- asked while the stream holds
## no ghost: a point in the world the stream is aimed at (a tool lock, rot on a wall), or
## `Vector3.INF` for none. The stream is drawn to a returned point.
var idle_hook: Callable

var _ghost_source: Callable      # () -> Array[BaseGhost]

var _prev_aim_dir: Vector3 = Vector3.ZERO
var _prev_aim_pos: Vector3 = Vector3.ZERO
var _have_prev: bool = false


func _ready() -> void:
	_build_beam()


## Supply the candidate list. A Callable rather than a group lookup so the scene decides
## what counts as targetable — a wave director will want a live list, not every ghost
## that has ever existed.
func set_ghost_source(source: Callable) -> void:
	_ghost_source = source


func set_active(on: bool) -> void:
	if active == on:
		return
	active = on
	if not on:
		_release()


## The primary grip — what a single-target HUD or reticle should read. Null when empty.
func get_target() -> BaseGhost:
	return _grips[0].ghost if not _grips.is_empty() else null


## Everything the stream is holding right now.
func get_targets() -> Array[BaseGhost]:
	var out: Array[BaseGhost] = []
	for gr in _grips:
		if is_instance_valid(gr.ghost):
			out.append(gr.ghost)
	return out


func target_count() -> int:
	return _grips.size()


func special_count() -> int:
	var n := 0
	for gr in _grips:
		if is_instance_valid(gr.ghost) and gr.ghost.is_special():
			n += 1
	return n


func _grip_of(g: BaseGhost) -> Grip:
	for gr in _grips:
		if gr.ghost == g:
			return gr
	return null


func _process(delta: float) -> void:
	if not active or aim_source == null:
		_beam.visible = false
		return

	_sync_grips(_acquire_all())
	if _grips.is_empty():
		_beam.visible = _draw_idle(delta)
		return

	# The haul vector is the PLAYER's motion and is shared by every grip; how well it
	# counters is per ghost, because each is lunging its own way.
	var haul := _haul_vector(delta)

	var i := _grips.size() - 1
	while i >= 0:
		var gr: Grip = _grips[i]
		if not is_instance_valid(gr.ghost):
			_grips.remove_at(i)
			i -= 1
			continue
		# Re-asserted every frame, not just on acquire: several beams can hold one ghost,
		# and whichever releases first clears the shared flag for all of them.
		gr.ghost.set_tethered(true)
		gr.ghost.set_hold(self, true)
		_update_counter(gr, haul, delta)
		# Split across everything held, so three streams are not three full-power beams.
		var share := delta / float(_grips.size())
		if not (effect_hook.is_valid()
				and bool(effect_hook.call(gr.ghost, share, gr.zone, gr.counter))):
			_drain(gr, share)
		if not is_instance_valid(gr.ghost):
			_grips.remove_at(i)
		i -= 1

	var count := _grips.size()
	for slot in count:
		var gr: Grip = _grips[slot]
		var to := _hold_point_for(slot, count)
		var step := delta * _zone_factor(gr.zone, outer_grip_factor)
		if pull_hook.is_valid() and bool(pull_hook.call(gr.ghost, to, step, gr.counter)):
			continue
		gr.ghost.apply_pull(to, step, gr.counter)
	_draw_beams()


## Bring the held set in line with what acquisition just chose: drop what fell out, claim
## what is new, refresh zone and aim point on what stayed.
func _sync_grips(found: Array) -> void:
	var wanted: Array[BaseGhost] = []
	for f in found:
		wanted.append(f["ghost"])

	var changed := false
	var i := _grips.size() - 1
	while i >= 0:
		var gr: Grip = _grips[i]
		# VALIDITY FIRST, before the reference is passed anywhere or compared against a
		# typed array. A common that burst inside this frame's drain has already freed
		# itself while this grip still points at it, and handing a freed instance to a
		# `BaseGhost`-typed parameter is an error in its own right — the check has to
		# happen at the call site, not inside the callee, because the argument is rejected
		# before the body ever runs.
		if not is_instance_valid(gr.ghost):
			_grips.remove_at(i)
			changed = true
		elif not wanted.has(gr.ghost):
			_let_go(gr.ghost)
			_grips.remove_at(i)
			changed = true
		i -= 1

	for f in found:
		var g: BaseGhost = f["ghost"]
		var gr := _grip_of(g)
		if gr == null:
			gr = Grip.new(g)
			_grips.append(gr)
			changed = true
		gr.zone = f["zone"]
		gr.point = f["point"]

	# Keep the primary slot stable in acquisition order, so a HUD reading get_target()
	# does not flicker between held ghosts frame to frame.
	_grips.sort_custom(func(a: Grip, b: Grip) -> bool:
		return wanted.find(a.ghost) < wanted.find(b.ghost))

	if changed:
		tether_changed.emit(get_target())


## Hand one ghost back. See [method _release] for why the tether is cleared outright.
##
## Deliberately UNTYPED: a typed parameter rejects a previously-freed instance before the
## body runs, so a guard inside a `BaseGhost`-typed version can never fire. Callers hold
## grips on ghosts that free themselves mid-frame, so this has to be able to be handed one.
func _let_go(g) -> void:
	if typeof(g) != TYPE_OBJECT or not is_instance_valid(g):
		return
	g.set_hold(self, false)
	g.set_tethered(false)


## Where a held ghost is hauled to. Several are fanned out sideways so three do not stack
## into one blob you cannot tell apart.
func _hold_point_for(slot: int, count: int) -> Vector3:
	var base := _hold_point()
	if count <= 1:
		return base
	var right := aim_source.global_transform.basis.x
	return base + right * ((float(slot) - float(count - 1) * 0.5) * multi_hold_spacing)


## The player's haul this frame: sweeping the aim plus walking, as one world vector.
##
## Shared by every grip — it is one pair of hands on one stream. Which ghost it COUNTERS is
## a separate question, answered per grip in [method _update_counter], because each is
## lunging its own way.
func _haul_vector(delta: float) -> Vector3:
	if aim_source == null or delta <= 0.0:
		return Vector3.ZERO
	var dir := -aim_source.global_transform.basis.z
	var pos := aim_source.global_position
	if not _have_prev:
		_prev_aim_dir = dir
		_prev_aim_pos = pos
		_have_prev = true
		return Vector3.ZERO
	var haul := (dir - _prev_aim_dir) * counter_aim_weight + (pos - _prev_aim_pos)
	_prev_aim_dir = dir
	_prev_aim_pos = pos
	return haul


## How hard the player is hauling AGAINST this ghost's lunge, 0..1.
##
## Project the haul onto the direction opposite the lunge — pull the way it is trying to go
## and you get nothing; pull back against it and you get everything.
##
## Smoothed, because raw per-frame aim delta is far too noisy to drive damage off: it
## flickers between 0 and 1 every frame and the drain reads as random.
func _update_counter(gr: Grip, haul: Vector3, delta: float) -> void:
	var want := 0.0
	if is_instance_valid(gr.ghost) and haul.length() > 0.0005:
		# Normalised, so flailing the mouse fast does not score better than pulling the
		# right way — direction is the skill, not speed.
		want = clampf(haul.normalized().dot(-gr.ghost.struggle_direction()), 0.0, 1.0)
		# Nothing to fight once it is drained out; do not pay a bonus for shadow-boxing.
		want *= gr.ghost.struggle_power()
	# A machine's floor. Earned counter still beats it, so a player hauling on the same
	# ghost as a node is never made worse off by the node being there.
	want = maxf(want, base_counter)
	gr.counter = lerpf(gr.counter, want, clampf(counter_smoothing * delta, 0.0, 1.0))


func get_counter() -> float:
	return _grips[0].counter if not _grips.is_empty() else 0.0


## Counter reading for one specific held ghost.
func counter_for(g: BaseGhost) -> float:
	var gr := _grip_of(g)
	return gr.counter if gr != null else 0.0


## Everything the stream should be holding this frame, in priority order, as a list of
## {ghost, point, zone}.
##
## THE CAPACITY RULES, and they are the whole feature:
##   · up to `max_targets` free spirits at once, of which at most `max_specials` special
##   · a POSSESSED PROP takes the whole stream — one at a time, nothing alongside it
##
## Boring through furniture is single-file work, so grabbing an object costs you the sweep.
## That asymmetry is what makes "break the props first, then hoover what comes out" the
## efficient play rather than merely the flavourful one.
func _acquire_all() -> Array:
	var from := aim_source.global_position
	var dir := -aim_source.global_transform.basis.z
	# Anything the owner says this beam cannot finish is not a candidate — see `can_target`.
	var outer := deg_to_rad(outer_cone_degrees)
	var inner := deg_to_rad(inner_cone_degrees)

	# RETENTION FIRST, and it is absolute. Anything already held keeps its slot while it
	# stays inside its own (much wider) cone, no matter what drifts closer to the crosshair.
	#
	# Retention and "nearest to centre" are different questions; folded into one comparison
	# a held target outside the normal cone recorded a wider angle than any newcomer, so the
	# very next candidate stole the beam and the lock felt random.
	var kept: Array = []
	var held_object := false
	var specials := 0
	for gr in _grips:
		var g: BaseGhost = gr.ghost
		if not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE:
			continue
		var hold_limit: float = (deg_to_rad(ghost_retain_degrees) if g.is_exposed()
			else outer * object_retain_scale)
		var s := _best_sample(g, from, dir, hold_limit)
		if s.is_empty():
			continue
		kept.append({
			"ghost": g, "point": s["point"],
			"zone": Zone.INNER if float(s["angle"]) < inner else Zone.OUTER,
		})
		if not g.is_exposed():
			held_object = true
		elif g.is_special():
			specials += 1

	# An object fills the stream by itself, so nothing is added beside it.
	if held_object:
		for k in kept:
			if not (k["ghost"] as BaseGhost).is_exposed():
				return [k]

	# FRESH ACQUISITION, spirits first. Within a tier, score blends angle off the crosshair
	# with plain distance — angle alone happily locks a can across the room over the ghost
	# at arm's length, which is not what anyone means by "nearest".
	var spirits: Array = []
	var objects: Array = []
	for entry in _candidates():
		# Validity BEFORE the cast. `as` (like `is`) errors on a previously-freed instance,
		# and a candidate list absolutely will contain them.
		if typeof(entry) != TYPE_OBJECT or not is_instance_valid(entry):
			continue
		var g := entry as BaseGhost
		if g == null or g.phase == BaseGhost.Phase.GONE or _held(kept, g):
			continue
		var found := _best_sample(g, from, dir, outer)
		if found.is_empty():
			continue
		var ang := float(found["angle"])
		var pt: Vector3 = found["point"]
		var e := {
			"ghost": g, "point": pt,
			"zone": Zone.INNER if ang < inner else Zone.OUTER,
			"score": ang + from.distance_to(pt) * deg_to_rad(distance_bias_degrees),
		}
		if g.is_exposed():
			spirits.append(e)
		else:
			objects.append(e)

	spirits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["score"]) < float(b["score"]))
	for e in spirits:
		if kept.size() >= max_targets:
			break
		if (e["ghost"] as BaseGhost).is_special():
			if specials >= max_specials:
				continue
			specials += 1
		kept.append(e)

	# Only reach for furniture when there is no loose spirit to take instead — and then
	# exactly one, and only if the stream is otherwise empty.
	if kept.is_empty() and not objects.is_empty() and max_objects > 0:
		objects.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a["score"]) < float(b["score"]))
		kept.append(objects[0])
	return kept


func _held(kept: Array, g: BaseGhost) -> bool:
	for k in kept:
		if k["ghost"] == g:
			return true
	return false


## Closest-to-aim-centre point on one ghost, as {point, angle}, or empty if nothing on it
## falls inside `limit` and in range.
##
## Samples the ghost's OWN vertical extent (see [method BaseGhost.aim_span]) so any part of
## it inside the circle homes to the part nearest the centre — a vending machine and a soda
## can aim the same way.
func _best_sample(g: BaseGhost, from: Vector3, dir: Vector3, limit: float) -> Dictionary:
	# The one gate every acquisition AND every retention path runs through, so a target the
	# owner has ruled out cannot be picked up and cannot be kept.
	if can_target.is_valid() and not bool(can_target.call(g)):
		return {}
	var span: Vector2 = g.aim_span()
	var best_ang := limit
	var best_pt := Vector3.ZERO
	var hit := false
	for i in 7:
		var pt: Vector3 = Vector3(g.global_position.x,
			lerpf(span.x, span.y, float(i) / 6.0), g.global_position.z)
		var d: Vector3 = pt - from
		var dist: float = d.length()
		if dist > max_range:
			continue
		# Right on top of the emitter. There is no meaningful direction to measure at that
		# range, and the old guard skipped the sample — which reads as "not acquired" and
		# DROPS the ghost. Harmless for the player, whose hold point is 3.2 m out in front
		# and never converges here; fatal for a tower that hauls into its own mouth, which
		# reeled a ghost all the way in, lost it on arrival, watched it walk off, and grabbed
		# it again — the "towers don't suck up specials" symptom. Nothing is more centred
		# than something touching you, so it scores a perfect angle instead.
		if dist < 0.1:
			return {"point": pt, "angle": 0.0}
		var ang: float = dir.angle_to(d / dist)
		if ang < best_ang:
			best_ang = ang
			best_pt = pt
			hit = true
	return {"point": best_pt, "angle": best_ang} if hit else {}


## Drain and pull are both scaled down while the ghost is only in the outer zone.
func _zone_factor(zone: Zone, outer_value: float) -> float:
	return 1.0 if zone == Zone.INNER else outer_value


func get_zone() -> Zone:
	return _grips[0].zone if not _grips.is_empty() else Zone.NONE


func zone_for(g: BaseGhost) -> Zone:
	var gr := _grip_of(g)
	return gr.zone if gr != null else Zone.NONE


func _candidates() -> Array:
	if _ghost_source.is_valid():
		return _ghost_source.call()
	return get_tree().get_nodes_in_group(&"enemy")


## Continuous energy damage through the normal combat path — the beam has no damage
## code of its own, it just builds a packet like every other weapon (INTEGRATION §5).
func _drain(gr: Grip, delta: float) -> void:
	var g: BaseGhost = gr.ghost
	# Countering the lunge does not merely haul faster, it hurts more: fighting the ghost
	# properly IS the attack, which is what turns wrangling from a chore into a fight.
	var want: float = damage_per_second * delta * _zone_factor(gr.zone, outer_drain_factor) \
		* (1.0 + gr.counter * counter_damage_bonus)
	if want <= 0.0:
		return
	var element_id: StringName = element.id if element != null else &""
	var was_subdued := g.is_subdued()

	# Split the tick into the part that passes through to the ghost and the part that
	# chews the shell on the way. Only the ENERGY half is clamped by the subdue floor —
	# a subdued special should still have its furniture stripped, or the beam would stop
	# doing anything visible the moment the ghost bottoms out.
	# Kinetic only counts while there is still a shell to chew — see shell_damage_ratio.
	var kinetic: float = want * (shell_damage_ratio if not g.is_exposed() else 0.0)
	var energy_want: float = want - kinetic
	var energy_amount: float = g.allowed_drain(energy_want, element_id)

	var total: float = kinetic + energy_amount
	if total <= 0.0:
		return

	var packet := DamagePacket.new()
	packet.amount = total
	packet.element = element
	# Recomputed rather than reusing shell_damage_ratio: once the energy half is clamped
	# the original ratio no longer describes this packet, and passing the stale one would
	# quietly re-inflate the drain past the floor.
	packet.element_ratio = energy_amount / total
	packet.set_meta(&"beam", true)     # a hit every tick (co-op sends these summed)
	var res := DamageSystem.resolve(packet, g)
	if res.killed:
		ghost_burst.emit(g.global_position)
		return

	if not was_subdued and g.is_subdued():
		ghost_subdued.emit(g)


## Where a tethered ghost gets hauled to.
##
## Two answers, and the difference between them is the difference between the two things
## that mount this beam:
##
##   NO ANCHOR (the player) — a point floating in FRONT of the aim source, so steering the
##       view steers the ghost. The hold point is downstream of where you look; that is the
##       whole wrangling interface.
##   ANCHOR (a Vacuum Node tower) — the anchor itself. A tower is not aiming a ghost
##       somewhere, it is pulling one INTO its own mouth, so the destination is fixed to the
##       machine rather than to its facing. Sweeping the head then only changes what it has
##       hold of, never where that thing ends up.
func _hold_point() -> Vector3:
	if hold_anchor != null and is_instance_valid(hold_anchor):
		return hold_anchor.global_position + Vector3(0.0, hold_height, 0.0)
	var dir := -aim_source.global_transform.basis.z
	return aim_source.global_position + dir * hold_distance + Vector3(0.0, hold_height, 0.0)


## Drop everything the stream is holding.
##
## The tether is cleared OUTRIGHT rather than guarded by `is_held_by_other()`: that reports
## true whenever `_tethered` is set — including the tether THIS beam set — so asking it here
## is self-blocking and the flag could never come off. Any other beam still on this ghost
## re-asserts the tether on its own next frame (see `_process`), and its counted `set_hold`
## claim covers the one-frame gap, so the ghost never gets a chance to walk off.
func _release() -> void:
	for gr in _grips:
		if is_instance_valid(gr.ghost):
			_let_go(gr.ghost)
	_grips.clear()
	if _beam != null:
		_beam.visible = false


# ------------------------------------------------------------------------- visuals

func _build_beam() -> void:
	_beam = MeshInstance3D.new()
	_beam.name = "BeamMesh"
	# ImmediateMesh, not a stretched primitive: the stream is a CURVE, so it has to be
	# rebuilt vertex by vertex each frame. It also sidesteps the trap the straight
	# version fell into — vertices are written in world space, so there is no transform
	# to get wrong. (The old cylinder baked its length into the basis, and any later
	# `scale` assignment silently threw that away and left a stub at the midpoint.)
	_beam_mesh = ImmediateMesh.new()
	_beam.mesh = _beam_mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(beam_color.r, beam_color.g, beam_color.b, 0.55)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = beam_color
	mat.emission_energy_multiplier = 3.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_beam.material_override = mat
	mat.vertex_color_use_as_albedo = true
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD   # streams stack, they don't occlude
	_beam.material_override = mat
	_beam.visible = false
	# Top-level and pinned to the origin so the world-space vertices below land where
	# they are written, instead of being re-transformed by the weapon's sway.
	_beam.top_level = true
	add_child(_beam)
	_beam.global_transform = Transform3D.IDENTITY


## Rebuild the curved stream: a quadratic Bezier from the MUZZLE, through a control
## point out along the AIM direction, onto the sampled point on the ghost.
##
## The control point is what sells it. Without it the stream is a straight line from a
## gun that is not pointing at the ghost, which reads as a bug. With it, the beam leaves
## the barrel along the barrel and then bends onto the target — the same "curves toward
## what you are nearly aiming at" contract the gun's homing has.
##
## Drawn as a camera-facing ribbon so a flat strip always reads as a round stream.
## One ribbon per held ghost, all into the same [ImmediateMesh] as separate surfaces.
func _draw_beams() -> void:
	_beam_mesh.clear_surfaces()
	var drawn := 0
	for gr in _grips:
		if is_instance_valid(gr.ghost) and _draw_one(gr):
			drawn += 1
	_beam.visible = drawn > 0


func _draw_one(gr: Grip) -> bool:
	var to: Vector3 = gr.point
	if to == Vector3.ZERO:
		to = gr.ghost.aim_center()
	# Thicker and brighter once it actually has a grip — the beam visibly bites when the
	# ghost is weak enough to steer, and stays thin/dim in the weak outer zone.
	var grip: float = gr.ghost.grip_strength() * _zone_factor(gr.zone, outer_grip_factor)
	var tint := beam_color
	if gr.zone == Zone.OUTER:
		tint = beam_color.darkened(0.35)
	# A special reads violet on the stream too, so a glance at the beams tells you which
	# one is the fight without reading a HUD.
	if gr.ghost.is_special():
		tint = tint.lerp(Color(0.85, 0.45, 1.0), 0.6)
	return _draw_stream(to, grip, tint)


## The stream with no ghost on it, aimed where [member idle_hook] says. False = nothing drawn.
func _draw_idle(delta: float) -> bool:
	if not idle_hook.is_valid():
		return false
	var dir := -aim_source.global_transform.basis.z
	var p: Vector3 = idle_hook.call(delta, aim_source.global_position, dir)
	if not p.is_finite():
		return false
	_beam_mesh.clear_surfaces()
	return _draw_stream(p, 0.0, beam_color)


## Change the stream's colour (a tool mode). The material is built once in [method _build_beam].
func set_beam_color(c: Color) -> void:
	beam_color = c
	if _beam != null and _beam.material_override is StandardMaterial3D:
		var mat := _beam.material_override as StandardMaterial3D
		mat.albedo_color = Color(c.r, c.g, c.b, 0.55)
		mat.emission = c


func _draw_stream(to: Vector3, grip: float, tint: Color) -> bool:
	var from: Vector3 = muzzle.global_position if muzzle != null else global_position
	var span: float = from.distance_to(to)
	if span < 0.05:
		return false

	# Control point: straight out of the barrel, then the curve does the rest.
	var aim_dir: Vector3 = -aim_source.global_transform.basis.z
	var ctrl: Vector3 = from + aim_dir * (span * curve_bias)

	var eye: Vector3 = aim_source.global_position
	var width: float = beam_radius * (1.0 + grip)

	var segs: int = maxi(beam_segments, 2)
	_beam_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in segs + 1:
		var t: float = float(i) / float(segs)
		var p: Vector3 = _bezier(from, ctrl, to, t)
		var nxt: Vector3 = _bezier(from, ctrl, to, minf(t + 0.02, 1.0))
		var tangent: Vector3 = nxt - p
		if tangent.length_squared() < 0.000001:
			tangent = aim_dir
		var to_eye: Vector3 = eye - p
		var side: Vector3 = tangent.cross(to_eye)
		if side.length_squared() < 0.000001:
			side = tangent.cross(Vector3.UP)
		# Taper: narrow at the muzzle, fattest where it grips the ghost.
		var w: float = width * lerpf(0.45, 1.0, t)
		side = side.normalized() * w
		# Fade the tail in so the stream does not start with a hard edge at the barrel.
		var a: float = clampf(t * 4.0, 0.0, 1.0)
		var col := Color(tint.r, tint.g, tint.b, a)
		_beam_mesh.surface_set_color(col)
		_beam_mesh.surface_add_vertex(p - side)
		_beam_mesh.surface_set_color(col)
		_beam_mesh.surface_add_vertex(p + side)
	_beam_mesh.surface_end()
	return true


static func _bezier(a: Vector3, b: Vector3, c: Vector3, t: float) -> Vector3:
	var u := 1.0 - t
	return a * (u * u) + b * (2.0 * u * t) + c * (t * t)


## The curve the stream is currently drawing, sampled. Exposed for tests and for
## anything that needs to follow the beam (impact sparks, audio position).
func get_beam_points(count: int = 8) -> PackedVector3Array:
	var out := PackedVector3Array()
	if _grips.is_empty() or not is_instance_valid(_grips[0].ghost):
		return out
	var from: Vector3 = muzzle.global_position if muzzle != null else global_position
	var to: Vector3 = _grips[0].point
	var span: float = from.distance_to(to)
	var ctrl: Vector3 = from + (-aim_source.global_transform.basis.z) * (span * curve_bias)
	for i in maxi(count, 2):
		out.append(_bezier(from, ctrl, to, float(i) / float(maxi(count, 2) - 1)))
	return out
