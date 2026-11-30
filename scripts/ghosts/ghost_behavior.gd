## ghost_behavior.gd — what a common ghost DOES. One component, three archetypes.
##
## A COMPONENT, not a base class, for exactly the reason [LaneAgent] is one: [BaseGhost] is
## already a health pool, a phase machine, a procedural animator and a thing that can be
## drained, shattered, hauled and captured. Bolting a combat state machine onto it would make
## every one of those harder to reason about, and would put "attack the player" inside a class
## whose whole job is "be an object that a ghost is hiding in".
##
## ─── The three commons (GDD §4) ──────────────────────────────────────────────────────
##
##   MELEE     closes and hits. In DEFENSE it keeps hitting — it is a wave enemy and it is
##             supposed to be a problem you deal with. In FREE ROAM it lands ONE hit and breaks
##             off, because a haunted house is not a fight, it is a room full of things that
##             jump at you and scatter.
##   THROWER   never closes at all. In FREE ROAM it holds [member preferred_range] and kites;
##             in a DEFENSE it does not manoeuvre at all, it just shoots as it walks. Clutter
##             while it wears its ball of props, ecto-plasma once the ball is broken.
##   EXPLODER  fuses and detonates. In FREE ROAM it charges what it picked; in a DEFENSE it
##             never charges — it walks its lane and goes off at whatever comes within reach of
##             it. And if you break its shell first it detonates ANYWAY, where it stands, so
##             shooting one is not "kill it", it is a decision about where the explosion is.
##             Once the blast is spent the spirit is no longer a bomber — it has nothing left to
##             detonate — so it picks up one of the other two roles at random and finishes the
##             fight as a melee ghost or a thrower ([member spirit_role]).
##
## ─── THE LANE IS THE CONTRACT (defense mode) ─────────────────────────────────────────
##
## In a defense, the route is the promise the whole tower-defense layer rests on: a player picks
## where to build by looking at where the ghosts will walk. An enemy that abandons that route to
## chase whoever wandered past makes every turret placement a guess, so **breaking off the path
## is not a thing common ghosts do** — the leash is what says how much they may bend it:
##
##   THROWER / EXPLODER  leash 0. They never steer themselves at all in a defense. The
##                       [LaneAgent] owns the body for the entire wave and they fight from
##                       wherever the path has taken them. A bomber therefore only ever gets the
##                       player if the player comes to the path, which is the trade the player
##                       is being offered.
##   MELEE               a real leash ([member leash_radius]). It may step off the route to
##                       swing at someone standing near it, and it goes back the moment they are
##                       further off the path than that. Nothing worth leaving the lane for is
##                       ever more than a leash away from it.
##
## Both halves are enforced in one place — a target further off the lane than the leash is not a
## target at all — so "it lost interest" and "it walked home" are the same event: it releases
## the body, and the lane agent that was suspended underneath resumes the route.
##
## FREE ROAM has no lanes and therefore no leash, and every archetype manoeuvres freely.
##
## ─── How it shares a body ────────────────────────────────────────────────────────────
##
## Three systems can want to move one ghost at once: this, a [LaneAgent] walking it to the
## Ecto-Rig, and the player's vacuum beam or a trap hauling on it. The existing hold set is
## what arbitrates, with no new mechanism:
##   * While this component is driving, it registers `ghost.set_hold(self, true)`. The lane
##     agent's `suspend_when` already asks `is_held()`, so it stands down with no wiring.
##   * While ANYTHING ELSE holds the body (`is_held_by_other`), this stands down instead. The
##     beam outranks the AI: a ghost that keeps charging while you are hauling it backwards is
##     a tug of war the player cannot read.
## Releasing the hold hands the ghost straight back to its lane, which is why a melee ghost
## that finishes with the player resumes walking at the objective without being told to.
class_name GhostBehavior
extends Node

## Landed a melee hit. `amount` is what the sink reported actually applying.
signal attacked(target: Node, amount: float)
## Threw something. Handed out so a bed can play a sound or count shots.
signal threw(projectile: GhostProjectile)
## Went off. `at` is where, `radius`/`damage` are what it did.
signal detonated(at: Vector3, radius: float, damage: float)
## Hit once and broke off (FREE ROAM melee only).
signal fled(from: Vector3)
## A BROOD's prop came apart and the things inside came out. `count` is how many.
signal hatched(count: int)
## An exploder's blast is spent and the spirit has taken up a new role — MELEE or THROWER.
signal spirit_role_chosen(role: BaseGhost.Archetype)

enum State {
	IDLE,      ## nothing worth attacking; whatever normally drives the body has it
	HUNT,      ## closing on a target
	STRIKE,    ## in range, swinging
	KITE,      ## holding range, throwing
	CHARGE,    ## running it down (exploder)
	FUSE,      ## committed, counting down to the blast
	FLEE,      ## hit and run, backing off
	SPENT,     ## detonated; nothing left to do
}

## DEFENSE is a lane-defense wave, FREE ROAM is a haunted room. The only archetype that reads
## it is MELEE, and it is the difference between a wave enemy and a jump scare.
##
## AUTO decides by asking whether this body has a [LaneAgent] — a ghost that was given a route
## to walk is by definition in a defense, and a bed that wants to override that can.
enum Mode { AUTO, DEFENSE, FREE_ROAM }

@export var mode: Mode = Mode.AUTO

@export_group("Targeting")
## How far this ghost cares about anything. Beyond it a defense ghost simply keeps walking its
## lane, which is what stops a wave from abandoning the route to chase a distant turret.
@export var aggro_radius: float = 13.0
## Metres/second. 0 = the ghost's own weight-derived speed (a fridge lumbers, a can scurries).
@export var move_speed: float = 0.0

@export_group("Brood")
## How many come out when a BROOD's prop breaks.
@export var brood_count: int = 3
## What they are. An opaque id handed to [member spawn_sink] — the host decides what it builds,
## so a brood of throwers or a brood of anything else is content, not code.
@export var brood_kind: StringName = &"melee"
@export var brood_radius: float = 1.6

@export_group("Lane leash (defense mode only)")
## How far off its lane this ghost will go for a target, in metres. -1 derives from the
## archetype: a melee ghost gets [member melee_leash], a thrower and an exploder get 0.
##
## 0 means it never steers itself in a defense at all — the [LaneAgent] owns the body for the
## whole wave. That is not a restriction bolted on top of the AI, it IS the AI for those two:
## they fight from wherever the route has put them.
@export var leash_radius: float = -1.0
## The melee ghost's leash. Roughly a room's width off the route — far enough that standing
## just to one side of a lane is not safe, short enough that the wave still visibly walks the
## path the player built against.
@export var melee_leash: float = 5.0

@export_group("Melee")
@export var melee_range: float = 2.1
@export var attack_damage: float = 16.0
@export var attack_interval: float = 1.1
## Element for attacks made while POSSESSED — a flying crate is kinetic.
@export var element_id: StringName = &""
## Element for attacks made as a raw spirit. Different on purpose: the thing hitting you is
## not the furniture any more.
@export var ecto_element_id: StringName = &"energy"
## FREE ROAM only: how long it keeps running after its one hit before it dares come back.
@export var flee_duration: float = 3.2
@export var flee_speed_multiplier: float = 1.7

@export_group("Thrower")
@export var throw_range: float = 15.0
## Where it wants to stand. Closes to here, and backs off if you push inside it.
@export var preferred_range: float = 8.5
## Any nearer and it retreats. A thrower that lets you walk up to it is a melee ghost with
## extra steps.
@export var min_range: float = 5.0
@export var throw_interval: float = 1.7
@export var projectile_speed: float = 17.0
## Damage of a thrown object (POSSESSED). Physical, so it arcs.
@export var throw_damage: float = 13.0
## Damage of an ecto-plasma ball (EXPOSED). Flat trajectory, no gravity.
@export var plasma_damage: float = 10.0
@export var plasma_speed: float = 22.0

@export_group("Exploder")
@export var charge_speed_multiplier: float = 2.0
## How close it has to get before it commits.
@export var trigger_range: float = 2.4
## Telegraph. The ghost swells and stops steering — long enough to back out of the blast, short
## enough that backing out has to be a reaction rather than a stroll.
@export var fuse_time: float = 0.55
@export var blast_radius: float = 4.5
@export var blast_damage: float = 85.0
## What the spirit becomes once its blast is spent. -1 rolls MELEE or THROWER per ghost.
##
## It cannot stay a bomber: the explosion WAS the enemy, and there is not a second one. Rather
## than inventing a third spirit behaviour for a ghost the player has already beaten the point
## out of, it finishes as one of the other two commons — so a broken exploder is still a threat,
## and which threat is not knowable from having shot it.
@export var spirit_role: int = -1
## What is left of the blast at the very edge of it, as a fraction. Not zero: an explosion you
## can stand at the rim of and ignore teaches the player the wrong distance.
@export_range(0.0, 1.0, 0.05) var blast_edge_fraction: float = 0.35
## Seeded rolls (currently just [member spirit_role]). Set it from the bed's own generator and
## a seeded contract reproduces exactly; unset, one is built per ghost. Never global `randf()` —
## same rule as [GhostPropPool].
var rng: RandomNumberGenerator

## The player body. Optional — a defense with no player in it still works, the ghosts simply
## fight the towers.
var player: Node3D
## `func() -> Array` of the other things worth attacking: towers, barricades, objectives. Kept
## as a callable so nothing in `scripts/ghosts/` has to name a single type from the
## tower-defense module.
var target_source: Callable
## `func(target: Node, amount: float, element_id: StringName) -> float` returning damage
## actually dealt. Unset, this duck-types `hit()` / `take_damage()`, same as [TDTurret].
var damage_sink: Callable
## `func(kind: StringName, at: Vector3) -> Node3D` — put another ghost in the world.
##
## Some ghosts END by becoming more ghosts, and none of them can do it themselves: a new body has
## to be built from the district's prop pool, registered with whatever is tracking the wave, and
## given a lane agent bound to the right field. That is all host knowledge. Unset, a ghost that
## would have split simply does not, which is the right degradation — the free-roam bed has no
## wave to add to.
var spawn_sink: Callable

var state: State = State.IDLE
var ghost: BaseGhost
var target: Node3D

var _cooldown: float = 0.0
var _flee_timer: float = 0.0
var _fuse_timer: float = 0.0
var _holding: bool = false
var _mode_resolved: int = -1
var _agent: LaneAgent
## The shell already went off, so breaking it again must not.
var _shell_blast_done: bool = false
var _flee_from: Vector3 = Vector3.ZERO
## What a spent exploder became. -1 = not rolled yet.
var _spirit_role: int = -1
var _hatched: bool = false
## How many of the nest are already out, through cracks or otherwise.
var _released: int = 0


func _ready() -> void:
	if ghost == null:
		ghost = get_parent() as BaseGhost
	if ghost == null:
		push_warning("GhostBehavior needs a BaseGhost parent")
		set_process(false)
		return
	# An exploder is armed the moment it exists: whatever breaks its shell — a turret, a
	# shotgun, the player's beam chewing through the prop — sets it off where it stands. That
	# is the enemy, and routing it through the ordinary `exposed` signal means every one of
	# those damage sources triggers it without knowing exploders exist.
	# Two archetypes have something to do the moment their shell comes off, and both hang off the
	# ordinary `exposed` signal so EVERY damage source triggers them — a turret, a shotgun, the
	# beam chewing through the prop — without any of them knowing these archetypes exist.
	if (ghost.is_exploder() or ghost.archetype == BaseGhost.Archetype.BROOD) \
			and not ghost.exposed.is_connected(_on_shell_broken):
		ghost.exposed.connect(_on_shell_broken)
	if ghost.archetype == BaseGhost.Archetype.BROOD \
			and not ghost.shell_cracked.is_connected(_on_shell_cracked):
		ghost.shell_cracked.connect(_on_shell_cracked)


## True while this is a lane-defense wave rather than a free-roam room.
func is_defense_mode() -> bool:
	if mode != Mode.AUTO:
		return mode == Mode.DEFENSE
	if _mode_resolved < 0:
		# Re-asked until it finds one: a spawner may attach the agent after the behaviour,
		# and resolving to "no lanes" on frame zero would make every wave ghost a jump scare.
		var agent := _find_agent()
		if agent != null:
			_mode_resolved = 1
	return _mode_resolved == 1


func _find_agent() -> LaneAgent:
	if _agent != null and is_instance_valid(_agent):
		return _agent
	if ghost == null:
		return null
	for c in ghost.get_children():
		if c is LaneAgent:
			_agent = c
			return _agent
	return null


# ----------------------------------------------------------------------------- the leash

## How far off its lane this ghost is willing to go. 0 = it never steers itself in a defense.
func get_leash() -> float:
	if leash_radius >= 0.0:
		return leash_radius
	if ghost == null:
		return 0.0
	# The EFFECTIVE role, so a spent exploder that came out as a melee ghost gets a melee
	# ghost's leash and one that came out as a thrower stays pinned to the route.
	return melee_leash if effective_archetype() == BaseGhost.Archetype.MELEE else 0.0


## Does this ghost drive its own body right now, or does the route?
##
## Free roam: always, there is no route to protect. Defense: only if it has a leash to spend.
## Everything else follows from this one answer — a ghost that does not drive never holds the
## body, so the lane agent underneath it simply never stops walking.
func _may_steer() -> bool:
	if not is_defense_mode():
		return true
	return get_leash() > 0.0


## Metres from `p` to the nearest point on ANY lane, measured flat.
##
## Flat on purpose: `LaneGraph.nearest` measures in 3D, and every aim point in this system sits
## about a metre up ([method _point_of]), so a target standing exactly on the lane would read as
## a metre off it and a tight leash would reject everything.
##
## No graph — free roam, or a bed that never wired one — means no lane to be off, so everything
## is on the path and the leash cannot reject anything.
func lane_distance(p: Vector3) -> float:
	var g := _graph()
	if g == null:
		return 0.0
	var n: Dictionary = g.nearest(p)
	if float(n.get("distance", -1.0)) < 0.0:
		return 0.0
	var pt: Vector3 = n.get("point", p)
	return Vector2(p.x - pt.x, p.z - pt.z).length()


func _graph() -> LaneGraph:
	var a := _find_agent()
	if a == null or a.field == null:
		return null
	return a.field.graph


## The delta this ghost should actually fight on.
##
## Through the FIELD when there is one, not `EntityTime` directly. Both apply this project's own
## dilation — the field calls it through `time_source` — but only the field also folds in a live
## [TDStasis]. Ticking on `EntityTime` alone meant a stasis bubble stopped the wave WALKING and
## stopped the towers firing, while every ghost already in contact kept swinging, kept throwing,
## and kept counting down its fuse. That is the opposite of what the bubble is sold as: the
## player buys a moment to build, and the thing standing on them never paused.
##
## Falls back to `EntityTime` with no lane agent — the free-roam bed has no field at all, and a
## ghost there should still be slowable by an ordinary stasis effect.
func _dilated(delta: float) -> float:
	var a := _find_agent()
	if a != null and a.field != null:
		return a.field.delta_for(ghost, delta)
	return EntityTime.delta_for(ghost, delta)


# ---------------------------------------------------------------------------------- tick

func _process(delta: float) -> void:
	tick(delta)


## One step of the state machine. Public so a headless test can drive it without frames — the
## same shape [LaneAgent] and [AnchorTrap] use.
func tick(delta: float) -> void:
	if ghost == null or not is_instance_valid(ghost) or ghost.phase == BaseGhost.Phase.GONE \
			or state == State.SPENT:
		return
	# Host time, so a stasis bubble slows a charge and a throw cadence, not just the hovering.
	var dt: float = _dilated(delta)

	# The beam and the trap outrank the AI. A ghost that keeps charging while it is being
	# hauled backwards is two systems writing one transform, and it reads as neither.
	if ghost.is_held_by_other(self):
		_release()
		state = State.IDLE
		return

	_cooldown = maxf(_cooldown - dt, 0.0)

	if state == State.FUSE:
		_tick_fuse(dt)
		return
	if state == State.FLEE:
		_tick_flee(dt)
		return

	target = _pick_target()
	if target == null:
		_on_target_lost()
		if _idle_releases_body():
			_release()
		state = State.IDLE
		return

	_tick_role(dt)


## Nothing worth attacking any more. Anything a role turned ON has to be turned off here, or it
## outlives the reason for it — the common archetypes hold no such state, but a special that
## planted a shield or threw a line has to give both back.
func _on_target_lost() -> void:
	pass


## With nothing to attack, does this ghost hand the body back to whatever normally drives it?
##
## Almost always yes — that is how a ghost that finished with the player resumes its lane. The
## exception is anything that is deliberately NOT travelling: an ambusher lying in wait has to
## keep the body, or the lane agent walks it out of its own ambush.
func _idle_releases_body() -> bool:
	return true


## What this ghost does with the target it has. Overridden by [SpecialBehavior], which is a
## different roster on the same body — everything above this line (targeting, the leash, hold
## arbitration, damage delivery, standing down for the beam) is identical for a special and
## deliberately not duplicated.
func _tick_role(dt: float) -> void:
	match effective_archetype():
		BaseGhost.Archetype.THROWER: _tick_thrower(dt)
		BaseGhost.Archetype.EXPLODER: _tick_exploder(dt)
		_: _tick_melee(dt)


## How this ghost fights RIGHT NOW, which is not always what it spawned as.
##
## Only exploders differ, and only once: a spirit whose blast is spent is not a bomber any more,
## so it takes up one of the other two roles. Everything downstream reads this rather than
## `ghost.archetype` — targeting reach, the leash, the tick — so the changed role is a real
## change of enemy rather than a bomber that has stopped doing anything.
func effective_archetype() -> BaseGhost.Archetype:
	if ghost.archetype != BaseGhost.Archetype.EXPLODER or not ghost.is_exposed():
		return ghost.archetype
	if _spirit_role < 0:
		_roll_spirit_role()
	return _spirit_role as BaseGhost.Archetype


## Pick what a spent exploder becomes. Rolled once and remembered — re-rolling per frame would
## have it flickering between closing on you and backing away from you.
func _roll_spirit_role() -> void:
	if spirit_role >= 0:
		_spirit_role = spirit_role
	else:
		if rng == null:
			rng = RandomNumberGenerator.new()
			rng.seed = ghost.get_instance_id()
		_spirit_role = (BaseGhost.Archetype.THROWER if rng.randf() < 0.5
			else BaseGhost.Archetype.MELEE)
	# A fresh role starts with a fresh clock: inheriting the fuse's leftover cooldown would
	# make the first swing or throw land at an arbitrary moment after the blast.
	_cooldown = 0.0
	spirit_role_chosen.emit(_spirit_role as BaseGhost.Archetype)


# --------------------------------------------------------------------------------- melee

## Close, hit, and then it depends on where we are. In a defense it keeps hitting; in a room
## it lands one and bolts.
func _tick_melee(dt: float) -> void:
	var to := _point_of(target)
	var dist := _flat_distance(to)
	if dist > melee_range:
		if not _may_steer():
			# Leashed to zero: it fights from wherever the route put it and nothing else.
			state = State.HUNT
			_release()
			return
		# End of the leash. Let go and the suspended lane agent walks it back onto the route —
		# "it lost interest" and "it went home" are deliberately the same event, because a
		# second homing behaviour here would be a rule that could disagree with the route.
		if lane_distance(ghost.global_position) > get_leash():
			state = State.HUNT
			_release()
			return
		state = State.HUNT
		_drive(dt)
		_step_toward(to, _speed(), dt)
		return

	state = State.STRIKE
	_drive(dt)
	if _cooldown > 0.0:
		return
	_cooldown = attack_interval
	var dealt := _apply_damage(target, attack_damage)
	attacked.emit(target, dealt)
	# One hit, then gone. The whole difference between the two modes, and it is deliberately
	# on the LANDED hit rather than the attempt: a ghost that flees from a swing that missed
	# would never actually be a threat in a room.
	if not is_defense_mode():
		_begin_flee(to)


func _begin_flee(from: Vector3) -> void:
	state = State.FLEE
	_flee_timer = flee_duration
	_flee_from = from
	fled.emit(from)


## Runs away from where it hit, then goes back to hunting. Not away forever: a room whose
## ghosts all end up pressed against the far wall has stopped being a haunted room.
func _tick_flee(dt: float) -> void:
	_flee_timer -= dt
	_drive(dt)
	_step_away(_flee_from, _speed() * flee_speed_multiplier, dt)
	if _flee_timer <= 0.0:
		state = State.HUNT


# ------------------------------------------------------------------------------- thrower

## Holds a band, not a point. Closing to a single distance makes a pair of throwers oscillate
## against each other; a band with a hard inner edge gives "backs off if you push it" for free.
func _tick_thrower(dt: float) -> void:
	var to := _point_of(target)
	var dist := _flat_distance(to)
	state = State.KITE

	# In a defense it does not manoeuvre AT ALL: it shoots while the route carries it, and the
	# lane agent under it never stops. Kiting there would have it backing away from the wall it
	# is supposed to be walking into, which is the one thing a lane defense cannot have — the
	# player built against a route, and a ranged enemy that reverses along it is not on it.
	if not _may_steer():
		_release()
		if _cooldown <= 0.0 and dist <= throw_range:
			_cooldown = throw_interval
			_throw(to)
		return

	_drive(dt)
	if dist < min_range:
		_step_away(to, _speed() * 1.15, dt)
	elif dist > preferred_range:
		_step_toward(to, _speed(), dt)

	# It shoots while repositioning. A thrower that has to stand still to throw spends the
	# whole fight walking, and never actually threatens anything.
	if _cooldown > 0.0 or dist > throw_range:
		return
	_cooldown = throw_interval
	_throw(to)


## Out of the middle of the ball, never off one of the orbiting pieces — see
## [method BaseGhost.cluster_origin]. Once the ball is broken the same hole in the middle is
## where the spirit is, so the launch point needs no phase check.
func _throw(to: Vector3) -> void:
	var exposed := ghost.is_exposed()
	var from := ghost.cluster_origin()
	var speed: float = plasma_speed if exposed else projectile_speed
	# Plasma is fired, clutter is lobbed. That single number is the whole difference in how
	# the two shots read, and it is also what makes the object shot dodgeable by moving.
	var g: float = 0.0 if exposed else 9.0
	var vel := GhostProjectile.aim_at(from, to, speed, g, _velocity_of(target))
	var visual: Node3D = null if exposed else ghost.make_thrown_piece()
	var p := GhostProjectile.launch(_world(), from, vel, visual)
	if p == null:
		return
	p.gravity = g
	p.damage = plasma_damage if exposed else throw_damage
	p.element_id = ecto_element_id if exposed else element_id
	p.spin = 0.0 if exposed else 6.0
	# Only what this ghost was aiming at can be hit, so a swarm cannot shoot itself apart and
	# a stray throw cannot chip a barricade the thrower never engaged.
	p.victims = [target]
	p.damage_sink = damage_sink
	threw.emit(p)


# ------------------------------------------------------------------------------ exploder

## Runs it down, then commits. Faster than it walks — the charge has to read as a decision the
## ghost made, not as it arriving.
func _tick_exploder(dt: float) -> void:
	var to := _point_of(target)
	var dist := _flat_distance(to)
	if dist <= trigger_range:
		state = State.FUSE
		_fuse_timer = fuse_time
		# The fuse always claims the body, leash or no leash. Standing still IS the telegraph,
		# and a bomber that kept being walked forward by its lane agent while it counted down
		# would remove the only frame the player has to get out of the blast.
		_drive(dt)
		return

	# A defense bomber never charges. It walks its lane like everything else and goes off at
	# whatever comes within reach of it — so it only ever gets the player if the player came to
	# the path. That is the trade being offered, and it is why this one has no leash to spend.
	if not _may_steer():
		state = State.HUNT
		_release()
		return

	state = State.CHARGE
	_drive(dt)
	_step_toward(to, _speed() * charge_speed_multiplier, dt)


## Committed. It stops steering for [member fuse_time] — that pause IS the telegraph, and it
## is what makes stepping out of the blast a thing the player can actually do.
func _tick_fuse(dt: float) -> void:
	_fuse_timer -= dt
	_drive(dt)
	_swell(1.0 - clampf(_fuse_timer / maxf(fuse_time, 0.001), 0.0, 1.0))
	if _fuse_timer <= 0.0:
		detonate()


## Go off. The blast is the FURNITURE going up — big, kinetic, and it leaves the spirit behind,
## so a kinetic-only defense STILL cannot finish an exploder and the Breakers/Trappers split
## holds without an exception for this enemy.
##
## There is exactly one blast per ghost. What walks out of it is not a bomber any more; it picks
## up another role ([method effective_archetype]) and is fought like whatever it became.
func detonate() -> void:
	if ghost == null or not is_instance_valid(ghost) or state == State.SPENT:
		return
	if ghost.is_exposed():
		return          # nothing left to detonate; the spirit is a melee ghost or a thrower now
	var at := ghost.aim_center()
	_blast(at, blast_radius, blast_damage, element_id)
	detonated.emit(at, blast_radius, blast_damage)
	# Flagged BEFORE breaking the shell: `break_shell` fires `exposed`, which is the very signal
	# that detonates an exploder. Without the guard it would go off twice on the same frame —
	# once for reaching you, once for its own blast.
	_shell_blast_done = true
	_release()
	ghost.break_shell()
	state = State.HUNT
	_roll_spirit_role()


## The shell broke and it was not this component that broke it — a turret, a shotgun, the beam
## chewing through the prop. It goes off where it stands, which is the point of the enemy: you
## do not get to choose whether it explodes, only where.
func _on_shell_broken(_at: Vector3) -> void:
	if ghost.archetype == BaseGhost.Archetype.BROOD:
		_hatch()
		return
	if _shell_blast_done or state == State.SPENT:
		return
	_shell_blast_done = true
	var at := ghost.aim_center()
	_blast(at, blast_radius, blast_damage, element_id)
	detonated.emit(at, blast_radius, blast_damage)
	state = State.HUNT
	# Same ending either way: the blast is spent, so the spirit standing in the smoke takes up
	# one of the other two roles. Shooting the prop off decided WHERE it went off, not what
	# comes out of it.
	_roll_spirit_role()


## The prop was not one ghost wearing furniture, it was several using it as a nest.
##
## Fires once, off the ordinary `exposed` signal, so anything that breaks the prop hatches it —
## and the ghost that was wearing it carries on as an ordinary spirit rather than vanishing. One
## shot turning one target into a crowd is the whole enemy: it punishes leaving a cheap-looking
## prop until last, and it is worst exactly where the player least wants a crowd.
## One gets out through a crack. Energy only — a nest that is being burned open leaks.
func _on_shell_cracked(_opened: int) -> void:
	if _released >= brood_count:
		return
	_released += 1
	if _release_one():
		hatched.emit(1)


## The shell finally gave. What comes out depends entirely on what broke it:
##
##   KINETIC — nothing leaked on the way, so EVERYTHING still in there comes out at once, and the
##             wearer walks out too. The full nest, in your face, at a moment you chose badly.
##   ENERGY  — three already leaked out one at a time, and the last one is the wearer, which the
##             vaporise rule burns inside the shell. Fewer, spread out, and the one you would
##             least like to meet never appears.
##
## So energy is strictly the better answer, and it is better in the way that matters — it turns a
## burst into a trickle — without ever being a free delete.
func _hatch() -> void:
	if _hatched:
		return
	_hatched = true
	var made := 0
	for i in maxi(brood_count - _released, 0):
		if _release_one():
			made += 1
	_released = brood_count
	hatched.emit(made)


func _release_one() -> bool:
	if not spawn_sink.is_valid():
		return false
	var angle := TAU * randf()
	var at := ghost.global_position + Vector3(cos(angle), 0.0, sin(angle)) * brood_radius
	return spawn_sink.call(brood_kind, at) != null


## Damage everything in range, falling off with distance. Only ever the declared targets, so
## a blast cannot chain through a wave of other ghosts.
func _blast(at: Vector3, radius: float, damage: float, element: StringName) -> void:
	_blast_flash(at, radius)
	for t in _all_targets():
		var d := at.distance_to(_point_of(t))
		if d > radius:
			continue
		var falloff: float = lerpf(1.0, blast_edge_fraction, clampf(d / maxf(radius, 0.001),
			0.0, 1.0))
		_apply_damage(t, damage * falloff, element)


## An expanding shell of light. Additive for the same reason the trap's field is: it can only
## brighten, so whatever is inside the blast stays readable through it.
func _blast_flash(at: Vector3, radius: float) -> void:
	var parent := _world()
	if parent == null:
		return
	var mi := MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = 1.0
	m.height = 2.0
	mi.mesh = m
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.75, 0.35, 0.6)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.6, 0.25)
	mat.emission_energy_multiplier = 3.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = mat
	parent.add_child(mi)
	mi.global_position = at
	mi.scale = Vector3.ONE * 0.2
	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE * radius, 0.18)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 0.24)
	tw.tween_callback(mi.queue_free)


## Fuse tell: the prop swells as it counts down.
##
## Applied to the visual only, exactly like the bob and the hit kick — the collider is synced
## from the animation each frame and must not be fought over from here. It also does not
## accumulate: [method BaseGhost._animate_prop] reassigns the scale every frame from the prop
## data, so this multiplies a fresh value rather than compounding one.
func _swell(t: float) -> void:
	var v: Node3D = ghost.get_node_or_null("PropVisual")
	if v == null:
		v = ghost.get_node_or_null("GhostVisual")
	if v != null:
		v.scale *= 1.0 + 0.35 * t * t


# -------------------------------------------------------------------------------- targets

## Nearest thing worth attacking inside [member aggro_radius], or null.
##
## Nearest, not "player first": a melee ghost that walks past the turret shooting it to reach a
## player across the room looks broken, and in a defense the towers ARE the fight.
##
## The leash is applied HERE and only here, and only to a ghost that would move for what it
## picks. Two consequences worth stating, because they are the design and not a side effect:
##   * A player standing further off the route than the leash is not a target, so the ghost
##     never starts the chase it would have to abandon. There is no "give up" rule anywhere
##     because there is nothing to give up on.
##   * A ghost that does not steer (thrower, exploder in a defense) is NOT leash-filtered. It
##     cannot leave the path to reach anything, so what it shoots at costs the route nothing —
##     a thrower may pelt someone standing well off the lane precisely because it will not
##     take a step toward them.
func _pick_target() -> Node3D:
	var reach: float = (throw_range if effective_archetype() == BaseGhost.Archetype.THROWER
		else aggro_radius)
	var leash: float = get_leash() if (is_defense_mode() and _may_steer()) else INF
	var best: Node3D = null
	var best_d := INF
	for t in _all_targets():
		var at := _point_of(t)
		var d := _flat_distance(at)
		if d > reach or d >= best_d:
			continue
		if leash < INF and lane_distance(at) > leash:
			continue
		if not _may_attack(t):
			continue
		best_d = d
		best = t
	return best


## May this ghost pick `t` at all?
##
## A wave walks a ROUTE, and the defenses standing on that route are the fight. A tower placed
## off to one side — fire support behind the line, a mortar covering a junction — is deliberately
## not a wall, and a wave that wandered over to chew on it would make "where does this tower
## stand" stop meaning anything: the player builds against a path, and a path whose traffic
## detours to whatever is nearest is not a path.
##
## THROWERS are the exception, and it is the whole reason they are a separate archetype: they
## never leave the route to reach anything, so pelting a tower they are walking past costs the
## route nothing. That is a ghost shooting over the barricade line, not a ghost abandoning it.
func _may_attack(t: Node3D) -> bool:
	if effective_archetype() == BaseGhost.Archetype.THROWER:
		return true
	return is_on_my_path(t)


## Does `t` stand on the lane this ghost is currently walking?
##
## Asked of the STRUCTURE, not measured in metres: `covers_edge` is the same lane-relative answer
## [LaneAgent] already stops on, so "what the wave attacks" and "what the wave stops at" cannot
## disagree. A distance test would also be wrong in both directions — it would catch a tower
## standing a metre off a lane it does not block, and miss a long barricade whose centre is far
## from the ghost but which spans the route ahead of it.
##
## Anything without `covers_edge` is not a lane-aware defense — the player, an objective at the
## end of the route — and is governed by the leash and by arrival instead.
func is_on_my_path(t: Node3D) -> bool:
	if not t.has_method("covers_edge"):
		return true
	var a := _find_agent()
	if a == null or a.walker == null or not a.walker.is_active():
		return true          # no route to be off: free roam, or already arrived
	return bool(t.covers_edge(a.walker.edge))


func _all_targets() -> Array[Node3D]:
	var out: Array[Node3D] = []
	if player != null and is_instance_valid(player) and _alive(player):
		out.append(player)
	if target_source.is_valid():
		for t in target_source.call():
			if t is Node3D and is_instance_valid(t) and _alive(t):
				out.append(t)
	return out


## Dead things are not targets. Duck-typed both ways because the two kinds of thing this hits
## answer different questions: a [TDDamageable] knows it is destroyed, a health pool knows it
## is dead, and a plain player body knows neither.
func _alive(t: Node) -> bool:
	if t.has_method("is_destroyed") and t.is_destroyed():
		return false
	if t.has_method("is_dead") and t.is_dead():
		return false
	return true


func _point_of(t: Node3D) -> Vector3:
	if t.has_method("aim_center"):
		return t.aim_center()
	return t.global_position + Vector3(0.0, 0.9, 0.0)


## Lead for a thrown object. Read off a [LaneAgent] when the target has one, because that is
## where a walking body's intent actually lives; a frame-to-frame position difference would
## also pick up the beam dragging it and make the thrower aim at where the player yanked it.
func _velocity_of(t: Node3D) -> Vector3:
	for c in t.get_children():
		if c is LaneAgent:
			return (c as LaneAgent).desired_velocity
	return Vector3.ZERO


func _apply_damage(t: Node, amount: float, element: StringName = &"") -> float:
	if element.is_empty():
		element = ecto_element_id if ghost.is_exposed() else element_id
	if damage_sink.is_valid():
		return float(damage_sink.call(t, amount, element))
	if t.has_method("hit"):
		return float(t.hit(amount, ghost, element))
	if t.has_method("take_damage"):
		return float(t.take_damage(amount))
	return amount


# --------------------------------------------------------------------------------- moving

func _speed() -> float:
	return move_speed if move_speed > 0.0 else ghost.get_move_speed()


## Claim the body so the lane agent stands down. Idempotent — the hold set is keyed by holder,
## so re-claiming is free, but the flag keeps this off the hot path.
func _drive(_dt: float) -> void:
	if _holding:
		return
	_holding = true
	ghost.set_hold(self, true)


## Hand the body back. A melee ghost that finishes with the player resumes walking its lane
## from here with nothing else being told anything: [LaneAgent] rejoins the nearest lane the
## moment `suspend_when` goes false.
func _release() -> void:
	if not _holding:
		return
	_holding = false
	if ghost != null and is_instance_valid(ghost):
		ghost.set_hold(self, false)


## Horizontal only. The body's Y is where the ghost STANDS; how high it floats above that is
## the prop animation's business, and steering into it would fight the hover every frame.
func _step_toward(to: Vector3, speed: float, dt: float) -> void:
	var d := to - ghost.global_position
	d.y = 0.0
	if d.length_squared() < 1e-6:
		return
	ghost.global_position += d.normalized() * speed * dt


func _step_away(from: Vector3, speed: float, dt: float) -> void:
	var d := ghost.global_position - from
	d.y = 0.0
	if d.length_squared() < 1e-6:
		# Standing exactly on it: pick a heading rather than dividing by zero, and keep it
		# stable by deriving it from the body instead of rolling one every frame.
		d = Vector3(cos(float(ghost.get_instance_id() % 628) * 0.01), 0.0,
			sin(float(ghost.get_instance_id() % 628) * 0.01))
	ghost.global_position += d.normalized() * speed * dt


func _flat_distance(to: Vector3) -> float:
	var d := to - ghost.global_position
	d.y = 0.0
	return d.length()


## Where world-space things (projectiles, blast flashes) get parented. Never the ghost: it can
## be shattered, captured or freed a frame later, and a shot already in the air outlives it.
func _world() -> Node:
	if ghost == null or not is_instance_valid(ghost):
		return null
	var tree := ghost.get_tree()
	if tree != null and tree.current_scene != null:
		return tree.current_scene
	return ghost.get_parent()


func _exit_tree() -> void:
	_release()
