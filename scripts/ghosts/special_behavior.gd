## special_behavior.gd — the five SPECIAL ghosts (GDD §4), on the same body as the commons.
##
## Extends [GhostBehavior] rather than sitting beside it, because everything above the actual
## fighting is identical and must stay identical: how a target is chosen, the lane leash, the
## hold arbitration that makes the player's beam outrank the AI, how damage leaves through a
## sink the module cannot see. A special is a different ROSTER, not a different kind of thing —
## it is still a ghost wearing a prop with the same two health layers, and the difference the
## player feels is `ghost_class`, which the beam and the trap already read.
##
## ─── The roster, and its second half ─────────────────────────────────────────────────
##
## GDD §4 gives every special TWO behaviours, one per phase, and they are not the same trick at
## different strengths — breaking the shell is supposed to change what the fight is, not merely
## how much health is left. A special whose spirit did what its object did would make shooting
## the prop off a chore rather than a decision.
##
##                POSSESSED (wearing the object)        EXPOSED (raw spirit)
##   HANGMAN   hooks you and reels you in           tendrils: hauls you ACROSS the room by
##                                                  retreating while it reels
##   WARDEN    plants and becomes cover             a broader shield — it blocks the doorway
##                                                  itself rather than shielding the wave
##   SCREAMER  a pulse in every direction           a directional CONE, longer and narrower
##   MIMIC     plays dead, then pounces             illusions: decoys, and it hits harder from
##                                                  behind
##   MIRE      a slowing field that follows it      it LEAVES the field behind as trails, which
##                                                  outlive it
##
## ─── Three optional seams ────────────────────────────────────────────────────────────
##
## Hauling a player, silencing a tower and slowing something are all things this file cannot do
## itself — they belong to the host's player controller, its tower code and its time system. So
## each is a Callable ([member pull_sink], [member disable_sink], [member slow_sink]), unset by
## default, exactly like [member damage_sink]. A special with no sink wired still runs; it just
## does the part of its job that is plain damage.
class_name SpecialBehavior
extends GhostBehavior

## The Screamer went off. `at` is where, `radius` is how far it reached. The host decides what a
## scream summons — this file has no idea what a wave is.
signal screamed(at: Vector3, radius: float)
## The Warden planted or unplanted.
signal shielding(on: bool)
## The Mimic broke cover.
signal pounced(target: Node)
## The Mimic's spirit split into decoys. `real` is which of them is the actual ghost.
signal decoyed(count: int, real: Node3D)
## A hunter has seen the player and left the route. Fires once.
signal spotted(target: Node3D)

enum Kind { HANGMAN, WARDEN, SCREAMER, MIMIC, MIRE }

## Does this special belong to the WAVE or to the PLAYER?
##
## The split is not flavour, it is what each one's job is. A Warden exists to be cover for the
## things walking behind it, a Screamer to silence the guns pointed at them, a Mire to poison the
## ground they cross — all three are worthless anywhere but the route, and a lane defense needs
## its route to stay meaningful. A Hangman and a Mimic are hunting YOU, and a stalker that
## politely queues down the corridor with the wave is not a stalker.
##
##   WITH_THE_WAVE  walks its lane like everything else and fights what stands on it.
##   HUNTS_PLAYER   ignores the route and the leash entirely once it has seen the player, and
##                  ignores the defenses — it is not here for the towers.
enum Stance { WITH_THE_WAVE, HUNTS_PLAYER }

@export var kind: Kind = Kind.HANGMAN
## -1 derives from [member kind] via [method default_stance].
@export var stance_override: int = -1

@export_group("Hunting")
## How far a hunter can notice the player. Deliberately well beyond `aggro_radius`: the point is
## that it comes for you from somewhere you were not looking.
@export var sight_range: float = 22.0
## Once it has seen you it does not lose interest. Backing off buys distance, not safety — a
## stalker you can shake by stepping behind a crate is a patrol.
@export var alert_is_permanent: bool = true

@export_group("Hangman")
## How far it can take hold. Well beyond melee: the threat is that it reaches you first.
@export var hook_range: float = 13.0
## Metres/second the SPIRIT backs off while reeling. The possessed form pulls you to itself; the
## spirit hauls you somewhere — it gives ground as it takes yours, so the net effect is being
## dragged across the room and away from whatever you were standing behind (GDD: "drag players
## toward high hazards or ledges"). 0 makes both phases identical.
@export var tendril_retreat_speed: float = 2.2
## How much further the spirit's tendrils reach than the possessed form's hook.
@export var tendril_range_scale: float = 1.45
## Metres/second it reels a held target in.
@export var reel_speed: float = 3.4
## Seconds a hook holds before it has to be re-thrown. A hold with no end is a stun-lock.
@export var hook_duration: float = 2.6
@export var hook_cooldown: float = 3.0
## Damage per second while held. Low — the danger is being moved, not the chip.
@export var hook_damage_per_second: float = 6.0

@export_group("Warden")
## How near a target has to be before it plants and becomes a wall.
@export var plant_range: float = 9.0
## Metres the shield spans once planted. This widens the real collider, so it eats shots aimed
## at what is behind it — the blocking is physical, not a rule.
@export var shield_width: float = 3.2
@export var shield_thickness: float = 0.7
## The spirit is the shield now, rather than a thing hiding behind furniture — GDD's "broad
## ectoplasmic shield ghost that physically blocks narrow doorways".
@export var exposed_shield_scale: float = 1.6

@export_group("Screamer")
@export var scream_interval: float = 6.0
@export var scream_radius: float = 11.0
## Seconds a defense inside the pulse stays silenced.
@export var silence_seconds: float = 3.5
## The SPIRIT screams in a cone instead of a circle: further, but only where it is facing, so it
## has to be pointed at what it wants silenced and the player can stand out of it.
@export_range(10.0, 180.0, 5.0) var cone_degrees: float = 55.0
@export var cone_range_scale: float = 1.7

@export_group("Mimic")
## How close a target gets before it stops pretending.
@export var pounce_range: float = 6.5
@export var pounce_speed_multiplier: float = 3.4
## The ambush hit. Big on purpose: walking past a Mimic is meant to be a mistake you make once.
@export var pounce_damage: float = 55.0
## Illusions the spirit splits into (GDD: "creates illusionist duplicates of itself to confuse
## players while attacking from behind"). They are decoration with a purpose — they cost nothing
## to shoot at, which is exactly what makes shooting at them expensive.
@export var decoy_count: int = 3
@export var decoy_lifetime: float = 6.0
## What a fake IS, handed to [member spawn_sink]. The host builds it — and builds it as a common
## on reduced health, which is what makes a fake killable while the real one still has to be
## boxed.
@export var decoy_kind: StringName = &"decoy"
## Metres from the split point each of the four stands up at.
@export var decoy_spread: float = 2.6
## Extra damage multiplier when the spirit strikes a target that is facing away from it.
@export var backstab_multiplier: float = 2.2

@export_group("Mire")
@export var mire_radius: float = 5.5
## How much of normal speed something inside the field keeps.
@export_range(0.05, 1.0, 0.05) var mire_slow: float = 0.45
## Damage per second inside it. The GDD's acidic slime — attrition, not a threat on its own.
@export var mire_damage_per_second: float = 4.0
## Seconds between the SPIRIT dropping a patch behind it. The possessed form carries its field
## around; the spirit leaves it lying there, and what it leaves outlives it.
@export var trail_interval: float = 1.3
@export var trail_lifetime: float = 7.0
@export var trail_radius: float = 2.2

## `func(target: Node, toward: Vector3, delta: float) -> void` — drag a target. The Hangman.
var pull_sink: Callable
## `func(target: Node, seconds: float) -> void` — silence a defense. The Screamer.
var disable_sink: Callable
## `func(seconds: float, strength: float) -> void` — scramble the player's HUD. The POSSESSED
## Screamer only (GDD §4: "emits sonic waves that distort player UI"); once the spirit is out it
## is a cone aimed at the defenses instead, which is a different problem to solve.
var ui_distort_sink: Callable
## `func(target: Node, factor: float, seconds: float) -> void` — slow something. The Mire.
var slow_sink: Callable

var _hook: Node3D
var _hook_left: float = 0.0
var _planted: bool = false
var _pounced: bool = false
var _decoyed: bool = false
## A hunter has seen the player. Latches — see [member alert_is_permanent].
var _alerted: bool = false
var _pulse: float = 0.0
## Trails this Mire has laid. Kept only so a test can count them — the patches own themselves
## and must keep working after this component is gone.
var _patches: Array[GhostSlimePatch] = []


func _ready() -> void:
	super._ready()
	if ghost == null:
		return
	# A special is defined by its class, not by having this component — but a roster entry that
	# spawned as a common would be drained to death by a beam that should not have been able to
	# finish it, so make it true here rather than hoping the spawner remembered.
	ghost.ghost_class = BaseGhost.GhostClass.SPECIAL
	if kind == Kind.MIMIC:
		ghost.set_dormant(true)
	if kind == Kind.MIRE:
		_pulse = 0.0


## Which stance this special is in — the exported override, or its kind's default.
func stance() -> Stance:
	if stance_override >= 0:
		return stance_override as Stance
	return default_stance(kind)


## The Hangman and the Mimic hunt; the rest travel with the wave. See [enum Stance].
static func default_stance(k: Kind) -> Stance:
	match k:
		Kind.HANGMAN, Kind.MIMIC: return Stance.HUNTS_PLAYER
		_: return Stance.WITH_THE_WAVE


func is_hunter() -> bool:
	return stance() == Stance.HUNTS_PLAYER


## Has it seen the player? A hunter walks with the wave until this goes true.
func is_alerted() -> bool:
	return _alerted


## Specials are not on the commons' leash.
##
## They are the reason a defense has to be flexible: a Hangman that could not step off the route
## to reach the player is not a Hangman, and a Screamer parked exactly on the lane is trivially
## answered. The lane still shapes where they ARRIVE, which is what turret placement needs.
##
## A HUNTER that has seen you has no leash at all. That is the whole stance: it left the route.
func get_leash() -> float:
	if leash_radius >= 0.0:
		return leash_radius
	if is_hunter() and _alerted:
		return INF
	return maxf(melee_leash, hook_range)


## A hunter only ever wants the player. Towers are the wave's problem, and a stalker that stopped
## to chew on a barricade on the way to you would be a melee ghost with a longer aggro radius.
func _all_targets() -> Array[Node3D]:
	if not is_hunter():
		return super._all_targets()
	var out: Array[Node3D] = []
	if player != null and is_instance_valid(player) and _alive(player):
		out.append(player)
	return out


## A hunter sees at [member sight_range], not at `aggro_radius`, and once it has seen you it
## simply has you.
##
## Overridden here rather than bolted onto the base rule because the base picks the NEAREST of
## everything in reach — which for a stalker would mean stopping at whatever barricade it passed
## on the way to you.
##
## Distance rather than a real line of sight: a raycast would make the stalker lose you behind
## every crate, and "it noticed me and it is coming" is the read the whole enemy is built around.
func _pick_target() -> Node3D:
	if not is_hunter():
		return super._pick_target()
	if player == null or not is_instance_valid(player) or not _alive(player):
		return null
	var d := _flat_distance(_point_of(player))
	if not _alerted:
		if d > sight_range:
			return null          # still walking with the wave, waiting to notice you
		_alerted = true
		spotted.emit(player)
	elif not alert_is_permanent and d > sight_range:
		_alerted = false
		return null
	return player


## A dormant Mimic must not be walked down the lane by its own agent — furniture does not march,
## and an ambusher carried out of its ambush is just a slow melee ghost.
##
## Everything else that is waiting DOES hand the body back: an unalerted Hangman travelling with
## the wave is the point of that stance.
func _idle_releases_body() -> bool:
	return not (kind == Kind.MIMIC and not _pounced)


## Whatever it had hold of, it lets go.
##
## Both of these leak in a way that outlives the fight if they are not undone here: a planted
## Warden keeps a shield-width collider across the lane forever, walling a route nothing is
## defending any more; a Hangman keeps a line drawn to a target it can no longer reach.
func _on_target_lost() -> void:
	if _planted:
		_set_planted(false)
	if _hook_left > 0.0 or _hook != null:
		_hook_left = 0.0
		_clear_hook()
	# Lying in wait is an ACTIVE claim on the body, not an absence of one: without the hold the
	# lane agent underneath would carry the ambush off down the corridor.
	if kind == Kind.MIMIC and not _pounced:
		_drive(0.0)


func _tick_role(dt: float) -> void:
	match kind:
		Kind.WARDEN: _tick_warden(dt)
		Kind.SCREAMER: _tick_screamer(dt)
		Kind.MIMIC: _tick_mimic(dt)
		Kind.MIRE: _tick_mire(dt)
		_: _tick_hangman(dt)


# ------------------------------------------------------------------------------- hangman

## Takes hold at range and drags. It never closes: closing would make it a melee ghost with a
## long arm, and the whole point is that it moves YOU.
func _tick_hangman(dt: float) -> void:
	var to := _point_of(target)
	var dist := _flat_distance(to)
	var spirit := ghost.is_exposed()
	var reach: float = hook_range * (tendril_range_scale if spirit else 1.0)

	if _hook_left > 0.0:
		_hook_left -= dt
		state = State.KITE
		_drive(dt)
		_draw_hook(to)
		# Reeling is the attack. The damage is almost incidental — being dragged out of position,
		# into the rest of the wave, is what actually kills a player.
		if pull_sink.is_valid():
			pull_sink.call(target, ghost.aim_center(), reel_speed * dt)
		_apply_damage(target, hook_damage_per_second * dt)
		# The spirit GIVES GROUND while it reels. That one line is the difference between the two
		# phases: the possessed form pulls you to a fixed point you can shoot, and the spirit
		# hauls you somewhere — you end up crossing the room, away from whatever you were
		# standing behind, which is the GDD's "drag toward high hazards or ledges".
		if spirit and tendril_retreat_speed > 0.0:
			_step_away(to, tendril_retreat_speed, dt)
		if _hook_left <= 0.0:
			_clear_hook()
			_cooldown = hook_cooldown
		return

	state = State.HUNT
	if dist > reach:
		_drive(dt)
		_step_toward(to, _speed(), dt)
		return
	_release()          # in range and waiting: it holds its ground rather than drifting in
	if _cooldown > 0.0:
		return
	_hook_left = hook_duration
	_draw_hook(to)


## The line, drawn as a thin box stretched between the two. Cheap, and it is the only readable
## warning the player gets that they are the one being held.
func _draw_hook(to: Vector3) -> void:
	var from := ghost.aim_center()
	if _hook == null or not is_instance_valid(_hook):
		var mi := MeshInstance3D.new()
		var m := BoxMesh.new()
		m.size = Vector3(0.06, 0.06, 1.0)
		mi.mesh = m
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.8, 0.35, 1.0, 0.8)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.emission_enabled = true
		mat.emission = Color(0.75, 0.3, 1.0)
		mat.emission_energy_multiplier = 2.0
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mi.material_override = mat
		var world := _world()
		if world == null:
			return
		world.add_child(mi)
		_hook = mi
	var span := to - from
	if span.length() < 0.05:
		return
	# Length baked into the BASIS, never assigned to `scale` afterwards — setting `scale` rewrites
	# all three axes and would throw the stretch away, leaving a stub floating at the midpoint.
	# Same trap the vacuum beam hit.
	_hook.global_position = (from + to) * 0.5
	var fwd := span.normalized()
	var up := Vector3.UP if absf(fwd.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var right := up.cross(fwd).normalized()
	_hook.global_transform.basis = Basis(right, right.cross(fwd).normalized(),
		fwd * span.length())


func _clear_hook() -> void:
	if _hook != null and is_instance_valid(_hook):
		_hook.queue_free()
	_hook = null


# -------------------------------------------------------------------------------- warden

## Plants across the route and becomes cover.
##
## The shield is the ghost's OWN collider, widened. That is deliberate: it means everything
## already in the game treats it as a wall with no new rule — hitscan stops on it, the vacuum
## beam locks onto it, and a shot aimed at the ghost walking up behind it hits the Warden
## instead, because that is what standing in the way means.
func _tick_warden(dt: float) -> void:
	var dist := _flat_distance(_point_of(target))
	if dist > plant_range:
		if _planted:
			_set_planted(false)
		state = State.HUNT
		_drive(dt)
		_step_toward(_point_of(target), _speed(), dt)
		return

	if not _planted:
		_set_planted(true)
	state = State.STRIKE
	_drive(dt)          # planted means planted: it holds the body so nothing walks it onward
	if _cooldown > 0.0:
		return
	_cooldown = attack_interval
	# It still hits what is in reach, but a Warden that killed things would be a melee ghost
	# with a shield. The damage is small; the wall is the weapon.
	if dist <= melee_range:
		attacked.emit(target, _apply_damage(target, attack_damage * 0.5))


func _set_planted(on: bool) -> void:
	_planted = on
	var shape := ghost.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape != null and shape.shape is BoxShape3D:
		var box := shape.shape as BoxShape3D
		if on:
			_shield_was = box.size
			# The SPIRIT is the shield, rather than a thing hiding behind furniture, so it spans
			# more — GDD's "broad ectoplasmic shield ghost that physically blocks narrow
			# doorways". Same mechanism, wider.
			var w: float = shield_width * (exposed_shield_scale if ghost.is_exposed() else 1.0)
			# Face the shield across the route: the ghost is already turned along its travel by
			# the lane agent, so widening in local X is widening across the lane.
			box.size = Vector3(w, maxf(box.size.y, 2.0), shield_thickness)
		elif _shield_was != Vector3.ZERO:
			box.size = _shield_was
	shielding.emit(on)


var _shield_was: Vector3 = Vector3.ZERO


# ------------------------------------------------------------------------------ screamer

## Never attacks. Pulses, and the pulse is the attack — on the DEFENSE, not on anything alive.
func _tick_screamer(dt: float) -> void:
	state = State.HUNT
	# It keeps walking its route. A support that stopped to scream would be a stationary target
	# parked exactly where the turrets are pointed.
	_release()
	_pulse -= dt
	if _pulse > 0.0:
		return
	_pulse = scream_interval
	_scream()


## The possessed form screams in every direction; the spirit screams in a CONE — further, but
## only where it is pointed, so it has to be aimed and the player can stand out of it.
func _scream() -> void:
	var at := ghost.aim_center()
	var spirit := ghost.is_exposed()
	var reach: float = scream_radius * (cone_range_scale if spirit else 1.0)
	# Facing comes from the body, which the lane agent turns along its travel — so a cone
	# Screamer sweeps whatever it is walking toward, and stepping off its line works.
	var facing := -ghost.global_transform.basis.z
	_ring(at, reach if not spirit else scream_radius, Color(1.0, 0.9, 0.4))

	for t in _all_targets():
		if not _in_scream(at, facing, _point_of(t), reach, spirit):
			continue
		if disable_sink.is_valid():
			disable_sink.call(t, silence_seconds)
		# The UI distortion is the POSSESSED form's half of the same pulse: while it is still
		# wearing the speaker it is screaming at the PLAYER, and once the spirit is out it is
		# screaming at their equipment.
		if not spirit and t == player and ui_distort_sink.is_valid():
			ui_distort_sink.call(silence_seconds, 1.0)
	# The horde call is the host's business — this file has no idea what a wave is, and a
	# summon hard-coded here would be a rule the wave config could not see.
	screamed.emit(at, reach)


## Is `to` inside the scream? A circle while possessed, a cone once exposed.
func _in_scream(at: Vector3, facing: Vector3, to: Vector3, reach: float,
		cone: bool) -> bool:
	var d := to - at
	d.y = 0.0
	var dist := d.length()
	if dist > reach:
		return false
	if not cone or dist < 0.05:
		return true
	var f := Vector3(facing.x, 0.0, facing.z)
	if f.length_squared() < 1e-6:
		return true
	return rad_to_deg(f.normalized().angle_to(d / dist)) <= cone_degrees * 0.5


# --------------------------------------------------------------------------------- mimic

## Furniture until you are close. The dormant flag stops the hover and the bob, which are the
## only things that ever give a possessed prop away.
func _tick_mimic(dt: float) -> void:
	if not _pounced:
		var dist := _flat_distance(_point_of(target))
		if dist > pounce_range:
			state = State.IDLE
			_release()
			return
		_pounced = true
		ghost.set_dormant(false)
		pounced.emit(target)
		state = State.CHARGE
		_cooldown = 0.0
		attacked.emit(target, _apply_damage(target, pounce_damage))
		return
	# Shell off: the ambush is spent, so it becomes an illusionist instead (GDD §4). The decoys
	# are pure decoration — that is the point. They cost nothing to shoot, which is exactly what
	# makes shooting at them expensive.
	if ghost.is_exposed() and not _decoyed:
		_decoyed = true
		_spawn_decoys()

	move_speed = ghost.get_move_speed() * pounce_speed_multiplier
	_tick_melee(dt)


## Four spirits stand up where one was, and only one of them has to be boxed.
##
## The fakes are REAL bodies — ordinary commons on a fraction of the health — rather than the
## drifting pictures this used to make. That is the difference between a visual effect and a
## decision: pictures are ignored the moment a player notices they take no damage, whereas three
## things that shoot back, soak beam time and die like commons genuinely cost you the seconds the
## real one needed. And the real one is a SPECIAL, so it still cannot be killed — the player has
## to find it and box it.
##
## ⚠ The original TAKES ONE OF THE SLOTS rather than staying put in the middle. Leaving it at the
## centre would make "which is real" answerable by geometry on the first frame, and the whole
## enemy is that you cannot tell.
func _spawn_decoys() -> void:
	if spawn_sink.is_valid() and decoy_count > 0:
		_split_for_real()
		return
	_spawn_decoy_pictures()


func _split_for_real() -> void:
	var slots: Array[Vector3] = []
	var centre := ghost.global_position
	var n := decoy_count + 1                      # the fakes, plus the real one
	for i in n:
		var a := TAU * float(i) / float(n) + randf()
		slots.append(centre + Vector3(cos(a), 0.0, sin(a)) * decoy_spread)
	var mine := randi() % n
	var made := 0
	for i in n:
		if i == mine:
			ghost.global_position = slots[i]
			continue
		if spawn_sink.call(decoy_kind, slots[i]) != null:
			made += 1
	decoyed.emit(made, ghost)


## The fallback when no host is listening: copies that drift outward and fade. Kept because a
## free-roam room has no wave to add bodies to, and a Mimic there should still do SOMETHING.
func _spawn_decoy_pictures() -> void:
	var world := _world()
	var real := ghost.get_node_or_null("GhostVisual") as MeshInstance3D
	if world == null or real == null:
		return
	for i in maxi(decoy_count, 0):
		var mi := MeshInstance3D.new()
		mi.mesh = real.mesh
		# Its own material, so fading a decoy cannot fade the ghost — the visual's material is
		# shared with the thing it was copied from.
		var mat := (real.material_override as StandardMaterial3D)
		mi.material_override = mat.duplicate() if mat != null else null
		world.add_child(mi)
		var angle := TAU * float(i) / float(maxi(decoy_count, 1))
		var from := ghost.aim_center()
		mi.global_position = from
		var out := from + Vector3(cos(angle), 0.0, sin(angle)) * randf_range(2.5, 5.0)
		var tw := mi.create_tween()
		tw.tween_property(mi, "global_position", out, 0.6)
		tw.parallel().tween_property(mi, "scale", Vector3.ONE * 0.9, 0.6)
		tw.tween_interval(maxf(decoy_lifetime - 1.2, 0.1))
		tw.tween_property(mi, "scale", Vector3.ZERO, 0.6)
		tw.tween_callback(mi.queue_free)
	decoyed.emit(decoy_count, ghost)


## Strikes harder from behind. Reads the target's own facing, so it is the player turning their
## back that is punished rather than a timer the player cannot see.
func _apply_damage(t: Node, amount: float, element: StringName = &"") -> float:
	if kind == Kind.MIMIC and _decoyed and t is Node3D and _is_behind(t as Node3D):
		amount *= backstab_multiplier
	return super._apply_damage(t, amount, element)


func _is_behind(t: Node3D) -> bool:
	var facing := -t.global_transform.basis.z
	facing.y = 0.0
	var to_me := ghost.global_position - t.global_position
	to_me.y = 0.0
	if facing.length_squared() < 1e-6 or to_me.length_squared() < 1e-6:
		return false
	return facing.normalized().dot(to_me.normalized()) < -0.2


# ---------------------------------------------------------------------------------- mire

## Attrition. It does not chase and it barely hurts — it makes the ground around it bad, and
## everything else in the wave benefits from that.
func _tick_mire(dt: float) -> void:
	state = State.HUNT
	_release()          # it never leaves the route; the field is what matters, not where it is
	var at := ghost.aim_center()

	# POSSESSED: the field travels with it, so clearing the ghost clears the ground.
	# EXPOSED: it LEAVES the field behind instead. What it drops outlives it, which is what
	# turns a Mire from a slow enemy into a reason to care where the fight happens — killing it
	# does not clean the floor.
	if ghost.is_exposed():
		_pulse -= dt
		if _pulse <= 0.0:
			_pulse = trail_interval
			_drop_patch()
		return

	for t in _all_targets():
		if at.distance_to(_point_of(t)) > mire_radius:
			continue
		if slow_sink.is_valid():
			# Re-applied every tick with a short life, so walking OUT of the field ends it
			# quickly — a slow that outlives the thing causing it feels like a bug.
			slow_sink.call(t, mire_slow, 0.4)
		_apply_damage(t, mire_damage_per_second * dt)
	_pulse -= dt
	if _pulse <= 0.0:
		_pulse = 1.1
		_ring(at, mire_radius, Color(0.5, 1.0, 0.5))


## Leave a patch where it is standing.
##
## The patch is handed the same sinks and the same target list this behaviour uses, but it holds
## no reference BACK — the ghost that dropped it can be burst, captured or freed a frame later,
## and the slime is supposed to still be there.
func _drop_patch() -> GhostSlimePatch:
	var world := _world()
	if world == null:
		return null
	var p := GhostSlimePatch.drop(world, ghost.global_position, trail_radius)
	if p == null:
		return null
	p.lifetime = trail_lifetime
	p.slow_factor = mire_slow
	p.damage_per_second = mire_damage_per_second
	p.element_id = ecto_element_id
	# Captured as an ID, never as the node.
	#
	# A patch outlives the ghost AND can outlive what it was dropped near. A lambda holding a
	# freed Node3D is an engine-level error the moment it is CALLED — Godot reports "lambda
	# capture was freed" and substitutes null before the body runs, so guarding inside the body
	# is too late. An id resolves to null harmlessly instead. The Callable is safe to hold as-is:
	# `is_valid()` already goes false when its object dies.
	var who := target_source
	var me_id: int = (player.get_instance_id()
		if player != null and is_instance_valid(player) else 0)
	p.victims = func() -> Array:
		var out: Array = []
		if me_id != 0:
			var m := instance_from_id(me_id)
			if m is Node3D and is_instance_valid(m):
				out.append(m)
		if who.is_valid():
			for t in who.call():
				out.append(t)
		return out
	p.damage_sink = damage_sink
	p.slow_sink = slow_sink
	_patches.append(p)
	return p


# ------------------------------------------------------------------------------- shared

## An expanding ring on the floor. Additive, like every other effect here: it can only brighten,
## so whatever is standing inside it stays readable through it.
##
## One torus and one material a colour, shared by every ring (a Mire pulses one every 1.1 s:
## a fresh TorusMesh and StandardMaterial3D each time cost a 14-21 ms frame,
## Docs/EstateHouse.md 9.20); each ring fades by its own node's `transparency`. On the ghost's
## floor, not at world height 0, so it shows on an upper storey too.
##
## The shared torus and materials hang on the world node (meta), not in static vars: a static
## var keeps them past the scene, until the script itself goes at exit, after the renderer --
## and freeing their RIDs then segfaults the quit (exit 139, defense gate, 2026-12-11).
const RING_CACHE := &"_ghost_ring_cache"

func _ring(at: Vector3, radius: float, col: Color) -> void:
	var parent := _world()
	if parent == null:
		return
	var cache: Dictionary = parent.get_meta(RING_CACHE) if parent.has_meta(RING_CACHE) else {}
	if cache.is_empty():
		parent.set_meta(RING_CACHE, cache)
	var ring_mesh: TorusMesh = cache.get(&"mesh")
	if ring_mesh == null:
		ring_mesh = TorusMesh.new()
		ring_mesh.inner_radius = 0.86
		ring_mesh.outer_radius = 1.0
		cache[&"mesh"] = ring_mesh
	var mat: StandardMaterial3D = cache.get(col)
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.albedo_color = col
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.emission_enabled = true
		mat.emission = col
		mat.emission_energy_multiplier = 2.2
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		cache[col] = mat
	var mi := MeshInstance3D.new()
	mi.mesh = ring_mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	var floor_y := ghost.global_position.y if ghost != null and is_instance_valid(ghost) else 0.0
	mi.global_position = Vector3(at.x, floor_y + 0.08, at.z)
	mi.scale = Vector3(0.2, 1.0, 0.2)
	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", Vector3(radius, 1.0, radius), 0.5)
	tw.parallel().tween_property(mi, "transparency", 1.0, 0.6)
	tw.tween_callback(mi.queue_free)


func _exit_tree() -> void:
	_clear_hook()
	super._exit_tree()
