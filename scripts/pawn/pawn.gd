class_name Pawn
extends Node
## A character that walks the city: the player, and every soldier the AI runs.
##
## A COMPONENT, never a base class (Docs/Plan.md D7): it sits under the body it
## drives, because GDScript has single inheritance and a pawn has to be able to
## live under a CharacterBody3D today and something else tomorrow. It reads
## `intents` -- filled by PlayerController or by an AI brain, it does not know
## which -- and moves the body at the physics rate, so the same request makes the
## same move on every machine and for every brain.
##
## Every length is derived from the grid rather than from a human: a stud is
## 0.35 m and a plate 0.14 m, so a brick course is 0.42 m and the figure that
## walks this city is measured in bricks like everything else it walks on. The
## movement rules came from the debug walker (DebugCamera), which now drives one
## of these; `-- --walk` is the gate for both.

const PLATE_M := 0.14
const BRICK_M := PLATE_M * 3.0
## Four bricks: 38.4 mm in print, 1.68 m here. The height real brick buildings
## are designed around, so what is built here fits what is built for them
## (Docs/Parts/README.md section 5). The SIZE only -- the figure's shape is our
## own: a bigger head and a slimmer body than the trademarked one.
const BODY_HEIGHT := BRICK_M * 4.0
## The head is a brick and a quarter of it. Eyes at its middle.
const HEAD_HEIGHT := BRICK_M * 1.25
## Crouched: a whole brick shorter, which is exactly the clearance the floor
## under you costs. A room is a fixed number of courses tall, so what you stand ON
## decides whether you fit: a tile floor is one plate, a brick three, and the two
## plates between them are the difference between walking under a beam and being
## stopped dead by it. A brick of crouch covers that with a plate to spare.
const CROUCH_HEIGHT := BODY_HEIGHT - BRICK_M
## A stud and a half across (0.525 m), slimmer than a two-stud figure.
const BODY_RADIUS := 0.35 * 0.75
const EYE_HEIGHT := BODY_HEIGHT - HEAD_HEIGHT * 0.5
## In bricks per second, so they stay honest if the figure is resized: 6.7, 13.3
## and 2.9 courses a second.
const WALK_SPEED := BRICK_M * 6.7
const RUN_SPEED := BRICK_M * 13.3
const CROUCH_SPEED := BRICK_M * 2.9
## Aiming down the sights: a careful walk, 4.4 courses a second.
const AIM_SPEED := BRICK_M * 4.4
## Clears one course and no more, at this gravity.
const JUMP_SPEED := 4.2
const GRAVITY := 20.0
## One brick course plus a hair. A city full of rubble is a city full of kerbs,
## and a body that stops dead on any of them cannot cross its own debris -- so a
## step up to one course is walked over rather than jumped.
const STEP_HEIGHT := BRICK_M + 0.03
## Two courses: a drop walked off without a thought.
const DROP_EASED := STEP_HEIGHT * 2.0
## Coming into a new down (Docs/RoomModules.md 7.12) the body rights itself at
## this many rad/s, crouched REORIENT_CROUCH times faster (zylanntest's player).
const REORIENT_RATE := 4.0
const REORIENT_CROUCH := 4.0

signal landed
## A melee was thrown (intents.melee). `info` is MeleeStrike.strike's: {} on a whiff.
signal meleed(info: Dictionary)

## Pawns get a head crit spot (CritSpots). DEFERRED: off until the enemies are figures
## rather than capsules; tools/probes/crit_probe.gd switches it on to test the system.
static var head_crits := false

## Filled by whoever drives this pawn.
var intents := PawnIntents.new()
## Faction. 0 = the players' side.
var team := 0
## The body this drives: the parent.
var body: CharacterBody3D
## Its health, when it has one (spawn(with_health = true)). A child of the body,
## so a bullet that strikes the body finds it (GunController._living).
var health: HealthPool
## Its gun, when it holds one. The motor passes `fire` and `reload` on.
var gun: GunController
## Where it looks from, turned to `intents.look_yaw` / `look_pitch` every tick: a
## gun held by a brain aims down this (a player's gun aims down the camera).
var eye: Node3D
## The player's movement on top of the walk -- momentum, slide, wall-run, mantle,
## grapple (PawnMoves). Null for a soldier, whose walk is the plain one below.
var moves: PawnMoves
## The story tier its melee hits at (CombatScale.melee): the player's current tier,
## which whoever runs the fight sets (the arena's level).
var melee_tier := 1
## Seconds until the next melee may start (MeleeStrike.RECOVERY).
var _melee_cool := 0.0
## The player's skill tree's melee (PlayerArsenal.apply_skills, COMBAT_DESIGN 4.2); the
## plain blow for anyone else. `melee_speed` shortens the recovery; `melee_reach` and
## `melee_lunge` are Kinetic Lunge's (a blow past MeleeStrike.REACH carries the pawn in);
## `melee_backstab` multiplies a blow from behind (Backstab), 1 for none.
var melee_speed := 1.0
var melee_reach := 1.0
var melee_lunge := false
var melee_backstab := 1.0
## Element statuses (ElementStatus, COMBAT_DESIGN 5): a chill or a shock slows the legs
## by this; a freeze stops the pawn where it stands -- no moving, firing or turning.
var speed_mult := 1.0
var frozen := false
## Staggered (the Brawler's Shockwave, COMBAT_DESIGN 4.2): this long more of standing
## reeling -- no moving, firing or turning, as frozen, but short. Never a player.
var stagger_left := 0.0
## The player's skill tree's move speed (PlayerArsenal.apply_skills): 1 for anyone else.
var move_mult := 1.0
## The floor under the feet (Docs/MineWiring.md 42.8, set each tick by the
## mine world's wiring): a glue tile's legs (floor_speed under 1), an ice
## tile's grip (floor_grip under 1: the feet slide on). 1 elsewhere.
var floor_speed := 1.0
var floor_grip := 1.0
## What turns under the feet (Docs/MineKinetics.md 4, set each tick by the
## wiring): the floor's own motion where the feet stand, m/s (world), and
## its turn about up, rad/s. Applied while on the floor; zero elsewhere.
var floor_move := Vector3.ZERO
var floor_turn := 0.0
## A fan's wind (Docs/MineKinetics.md 8, set each tick by the wiring), m/s
## (world): along the ground it moves the pawn, walls stopping it; up, it
## lifts the pawn at that speed (a fan lift). Zero out of the wind.
var air_push := Vector3.ZERO
## A player's pawn: slowed by ice, never frozen (PlayerController sets it).
var is_player := false

var _capsule: CapsuleShape3D
var _height := BODY_HEIGHT
## What it stands and crouches at: the constants, unless resize() made it another
## size of body (Roster's sizes, Docs/AIRoster.md 2.2).
var stand_height := BODY_HEIGHT
var crouch_height := CROUCH_HEIGHT
var _auto_crouched := false
## Asking to crouch does nothing (Docs/AI.md A21: no soldier crouches). Ducking
## under something too low to stand under still happens: that is the body, not
## a choice.
var no_crouch := false
## A push from outside -- wind, for now (Docs/Disasters.md, the tornado). Added
## to the walk each step and bled off, so whoever sets it sets it every tick
## they are pushing. Its y lifts: the body rises at least that fast, on the
## tick it is set -- then the lift is spent and gravity has the body again
## (a lift that only decayed never reached zero and held the body in the air
## for good: a zombie's blow left the player floating). Only the flat part
## bleeds off over the next ticks.
var shove := Vector3.ZERO
const SHOVE_DECAY := 3.0
var _was_on_floor := true
## Falls: dropping further than SAFE_FALL hurts, FALL_DAMAGE hp a metre past it
## (Docs/Collapse.md 4.4) -- one storey (2.66 m) is ~30 hp, four storeys kill.
const SAFE_FALL := 1.5
const FALL_DAMAGE := 26.0
var _fall_from := 0.0
## Rising under its own jump: that height was climbed, not fallen from, so it
## does not count towards the fall (a high jump on the flat lands unhurt).
## Set by PawnMoves; cleared at the top of the jump.
var rising_jump := false
## What the last jump rose, taken off every height the fall is measured from.
var _jump_gain := 0.0
## How far the legs are pulled up in the air (a head-anchored crouch or tuck):
## the feet rose that much without the body rising, so a fall does not count it.
var _tuck := 0.0
## Eye height changes the camera must take rather than ease, all so far: a crouch
## in the air keeps the head where it is, so the eye's height over the feet jumps
## while the eye itself does not move. PlayerController adds them
## (eye_snapped_interpolated), in time with the feet: taken at once, a tick before
## the feet got there, the view jumped 17 cm down and back (2027-01-01).
var _eye_snap := 0.0
var _eye_snap_was := 0.0
## The height at the last physics tick, for the same reason.
var _height_was := BODY_HEIGHT
var _placed := false
## The height gained by steps so far, downs taken off: what the camera eases
## over (StepEase). Only what was walked up or down on a floor in steps, and the
## first DROP_EASED of a drop walked off; not a slope, a lift, a jump or the rest
## of a longer fall.
var stepped := 0.0
var _stepped_was := 0.0
## What is left of that drop to count; 0 on a floor or in a jump.
var _drop_left := 0.0
## How far the last landing dropped, for the probe.
var last_fall := 0.0
## Up where the body stands (Gravity.up_at; +Y in the flat game), refreshed
## every tick. The body is carried so its own Y is this (Docs/Planets.md 11.7),
## at REORIENT_RATE when it changes by more than a tick's worth. Where nothing
## pulls, the body's own Y.
var up := Vector3.UP
## Aboard a ship's ghost hull (Docs/Hulls.md 7b, GhostHulls.board): that ship (a
## SpaceStation -- untyped, so the pawn does not name the space scripts). Its
## body is in the ghost's physics space then, its positions the ghost's: up is
## the ship's deck up, never a planet's or a field's at those points.
var ghost = null
## Every pawn, for whoever carries them (the ghost hulls, Docs/Hulls.md 7b).
const GROUP := &"pawns"
## Water for every pawn (Docs/MineWater.md 10), set by a scene that has some:
## `water_probe.call(point) -> float` the top of the water over the point
## (-INF when the point is dry), `water_flow.call(point) -> Vector3` the push
## of running water there, m/s. Unset, the world is dry and nothing swims.
static var water_probe := Callable()
static var water_flow := Callable()
## `water_drag.call(point) -> float`: how freely a body moves in the fluid
## there, 1 in water, less in lava. Unset: 1.
static var water_drag := Callable()
## Nothing pulls where it is (Gravity.pulls_at): it floats (PawnMoves) or drifts.
var floating := false
## A ladder the plain walk climbs (no PawnMoves -- a soldier; Docs/RoomModules.md
## 7.13), and which way: 1 up and over its top, -1 off its top and down to its
## foot. Its brain sets them (Soldier's ladder leg); the walk lets go at the end.
var ladder: Ladder = null
var ladder_way := 0
## The gravity field it was in last tick (Gravity.field_at), to start a fall over
## when it changes: heights in two fields are over two datums.
var _field: Gravity.Field


## A standing pawn with its feet at `feet`, under `parent`. Returns the pawn;
## its body is `pawn.body`.
static func spawn(parent: Node, at_feet: Vector3, p_team := 0, with_health := true,
		max_health := 100.0) -> Pawn:
	var b := CharacterBody3D.new()
	b.name = "PawnBody"
	b.collision_layer = Layers.PAWN
	b.collision_mask = Layers.PAWN_MASK
	b.floor_max_angle = deg_to_rad(50.0)
	b.floor_snap_length = STEP_HEIGHT
	b.slide_on_ceiling = true
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.height = BODY_HEIGHT
	capsule.radius = BODY_RADIUS
	shape.shape = capsule
	b.add_child(shape)
	var p := Pawn.new()
	p.name = "Pawn"
	p.team = p_team
	p._capsule = capsule
	b.add_child(p)
	var e := Node3D.new()
	e.name = "Eye"
	e.position = Vector3.UP * (BODY_HEIGHT * 0.5 - HEAD_HEIGHT * 0.5)
	b.add_child(e)
	p.eye = e
	# The head is the crit spot (Docs/Weapons/COMBAT_DESIGN.md 4.3): a sphere round
	# the eye, which already sits mid-head and moves with the crouch. Off for now --
	# the enemies are still capsules -- and switched on with real figures.
	if head_crits:
		var crits := CritSpots.new()
		crits.name = "CritSpots"
		crits.add(&"head", e, HEAD_HEIGHT * 0.5 + 0.03)
		b.add_child(crits)
	if with_health:
		var pool := HealthPool.new()
		pool.name = "HealthPool"
		var layer := DefenseLayer.new()
		layer.max_value = max_health
		pool.layer_configs = [layer]
		b.add_child(pool)
		p.health = pool
	# Where it stands before it is in the world, as well as after: added first,
	# the body sat at the origin for a physics tick, and a tank parked there
	# snapped onto it and rode away on its head.
	p.place(at_feet)
	parent.add_child(b)
	p.add_to_group(GROUP)
	p.place(at_feet)
	return p


func _ready() -> void:
	body = get_parent() as CharacterBody3D
	if _capsule == null and body != null:
		for c in body.get_children():
			if c is CollisionShape3D and (c as CollisionShape3D).shape is CapsuleShape3D:
				_capsule = (c as CollisionShape3D).shape
				_height = _capsule.height
				break


## Make it a body `height` tall and `radius` round, its feet where they are: a
## bigger or smaller figure than the person it is spawned as.
func resize(height: float, radius: float) -> void:
	if body == null:
		body = get_parent() as CharacterBody3D
	var at := feet_here() if body.is_inside_tree() else body.position - Vector3.UP * _height * 0.5
	stand_height = height
	crouch_height = maxf(height - BRICK_M, height * 0.6)
	_height = height
	if _capsule != null:
		_capsule.radius = minf(radius, height * 0.5)
		_capsule.height = height
	if eye != null:
		eye.position = Vector3.UP * eye_offset()
	place(at)


## Put the feet here, still. A teleport: interpolation is told so, or it would
## blend the body in from wherever it was.
func place(at_feet: Vector3) -> void:
	if ghost is Boat and is_instance_valid(ghost) and body.is_inside_tree():
		# Put somewhere in the world, off a deck: a respawn, a portal, Walk here.
		# (Its body is in the boat's own space: there the place was another.)
		GhostHulls.get_off(body, ghost, body.get_world_3d().space)
		ghost = null
	if body == null:
		body = get_parent() as CharacterBody3D
	# Put here, not fallen here: the drop to the first floor below is free.
	_placed = true
	up = Gravity.up_at(at_feet)
	floating = not Gravity.pulls_at(at_feet)
	# Before the tree is running (a probe's _init) there is no global transform
	# yet; the parent is then taken to sit at the origin.
	if body.is_inside_tree():
		body.global_position = at_feet + up * _height * 0.5
		_stand_up(INF)
	else:
		body.position = at_feet + up * _height * 0.5
	body.velocity = Vector3.ZERO
	if moves != null:
		moves.placed()
	_drop_left = 0.0
	_settle_ticks()
	body.reset_physics_interpolation()


## World look angles (yaw about +Y, pitch) as angles in this body's frame
## (Docs/Planets.md 11.7) -- what `intents.look_yaw/pitch` mean. Themselves
## off a planet, where the body's basis is the identity.
func frame_look(yaw: float, pitch: float) -> Vector2:
	var b := body.global_transform.basis
	if Gravity.planet == null or b == Basis.IDENTITY:
		return Vector2(yaw, pitch)
	var d := Basis.from_euler(Vector3(pitch, yaw, 0.0)) * Vector3.FORWARD
	var l := b.orthonormalized().inverse() * d
	return Vector2(atan2(-l.x, -l.z), atan2(l.y, Vector2(l.x, l.z).length()))


## The look angles, in this body's frame, that face along world vector `to`.
func look_angles_to(to: Vector3) -> Vector2:
	var b := body.global_transform.basis
	var l := to if Gravity.planet == null or b == Basis.IDENTITY else b.orthonormalized().inverse() * to
	return Vector2(atan2(-l.x, -l.z), atan2(l.y, Vector2(l.x, l.z).length()))


## Where the look yaw points, along the ground, in the world.
func look_dir() -> Vector3:
	var f := -Basis(Vector3.UP, intents.look_yaw).z
	var b := body.global_transform.basis
	return f if Gravity.planet == null or b == Basis.IDENTITY else b.orthonormalized() * f


## The middle of the body: what somebody aiming at this pawn aims at. In the world,
## always -- aboard a ship's ghost hull too (Docs/Hulls.md 7b), where the body is
## not: what an enemy aims at, a hit lands on, a pickup is near.
func chest() -> Vector3:
	# Six tenths of the way up, standing or crouched.
	return to_world() * (feet_here() + up * _height * 0.62)


## Its feet in the world (see chest).
func feet() -> Vector3:
	return to_world() * feet_here()


## Its feet where its body is: the world's, or its ghost's aboard one. What its own
## movement works in (PawnMoves), never what anyone else should be given.
func feet_here() -> Vector3:
	return body.global_position - up * _height * 0.5


## From its body's space to the world: nothing, but aboard a ghost hull the real
## ship's transform over its slot.
func to_world() -> Transform3D:
	if ghost != null and is_instance_valid(ghost):
		return ghost.ghost_to_real()
	return Transform3D.IDENTITY


## Body centre (a capsule's origin) up to the eye: the middle of the head,
## whatever height the body is -- EYE_HEIGHT above the feet standing, a brick
## lower crouched. (The debug walker put it a plate below the crown, 1.54 m, and
## its own gate, which expects EYE_HEIGHT, has failed on that since the figure was
## resized.)
func eye_offset() -> float:
	return _height * 0.5 - HEAD_HEIGHT * 0.5


## Where the eye is between physics ticks -- what a camera should follow, since
## the body moves 30 times a second under a faster picture.
func eye_interpolated() -> Vector3:
	return _origin_interpolated() + up * eye_offset()


## The body's interpolated origin -- unless it was just put somewhere (place,
## a landing, a respawn): for a few ticks after, the interpolation still
## answered the OLD place (seen 4 physics ticks after landing from a flight,
## with the body disabled while flying), and the camera flashed back there
## (Docs/MineWorld.md 16). Nothing a pawn does moves it 8 m in one tick.
func _origin_interpolated() -> Vector3:
	var o := body.get_global_transform_interpolated().origin
	if o.distance_squared_to(body.global_position) > 64.0:
		return body.global_position
	return o


## The feet between physics ticks.
func feet_interpolated() -> Vector3:
	return _origin_interpolated() - up * height_interpolated() * 0.5


func height_interpolated() -> float:
	return _between(_height_was, _height)


static func _between(was: float, now: float) -> float:
	return lerpf(was, now, clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0))


## `stepped` between physics ticks, in time with feet_interpolated.
func stepped_interpolated() -> float:
	return _between(_stepped_was, stepped)


## What of this tick's rise was a step: from `from`, on a floor (`on_floor`) or
## off one, walked off and not jumped.
func _note_step(from: Vector3, normal: Vector3, on_floor: bool, delta: float) -> void:
	if floating or ladder != null:
		_drop_left = 0.0
		return
	if not on_floor or not body.is_on_floor():
		if on_floor:
			_drop_left = DROP_EASED if Gravity.vert(body.velocity, up) <= 0.0 else 0.0
		var fell := clampf((from - feet_here()).dot(up), 0.0, _drop_left)
		stepped -= fell
		_drop_left = 0.0 if body.is_on_floor() else _drop_left - fell
		return
	var n := body.get_floor_normal()
	if n.dot(up) < 0.995 and n.dot(normal) > 0.995:
		return   # along a slope
	var rise := (feet_here() - from).dot(up) - body.get_platform_velocity().dot(up) * delta
	if absf(rise) <= STEP_HEIGHT + 0.05:
		stepped += rise


## Its height now, crouched or not.
func height_now() -> float:
	return _height


## Feet up to the eye: EYE_HEIGHT standing, a brick less crouched.
func eye_height() -> float:
	return _height - HEAD_HEIGHT * 0.5


func is_crouched() -> bool:
	return _height < stand_height


## Crouching nobody asked for: the ceiling did it.
func is_auto_crouched() -> bool:
	return _auto_crouched


func is_on_floor() -> bool:
	return body != null and body.is_on_floor()


func _physics_process(delta: float) -> void:
	if body == null or not body.is_inside_tree():
		return
	stagger_left = maxf(stagger_left - delta, 0.0)
	_settle_ticks()
	var at := body.global_position
	var aboard: bool = ghost != null and is_instance_valid(ghost)
	floating = not ghost.ghost_pulls() if aboard else not Gravity.pulls_at(at)
	var f := Gravity.field_at(at) if not aboard and not Gravity.fields.is_empty() else null
	if floating:
		up = body.global_transform.basis.y.normalized()
	else:
		up = ghost.ghost_up() if aboard else Gravity.up_at(at)
		var rate := REORIENT_RATE * (REORIENT_CROUCH if intents.crouch else 1.0)
		_stand_up(rate * delta)
	if is_held():
		intents.move = Vector3.ZERO
		intents.jump = false
		intents.fire = false
		intents.melee = false
		intents.reload = false
	# One down and one datum for the whole move: at a field's edge two points
	# a step apart are in two (a gangway up into a ship), and heights over two
	# datums do not compare.
	if aboard:
		Gravity.pin_up(up)
	else:
		Gravity.pin(at)
	if f != _field:
		_field = f
		_fall_from = Gravity.height_of(feet_here())
		_jump_gain = 0.0
	# An AI's move is the world's (its nav, its target); aboard a ghost the body
	# walks the ghost's frame. The player's is its body's already (PlayerController).
	var world_move := intents.move
	if aboard and not is_player:
		intents.move = to_world().basis.inverse() * world_move
	step(delta)
	if aboard and not is_player:
		intents.move = world_move
	Gravity.unpin()
	if eye != null:
		eye.position = Vector3.UP * eye_offset()
		if not is_held():
			eye.rotation = Vector3(intents.look_pitch, intents.look_yaw, 0.0)
	_melee_cool = maxf(_melee_cool - delta, 0.0)
	if intents.melee and _melee_cool <= 0.0:
		melee()
	intents.melee = false
	if gun != null:
		# The gun is down for the start of a blow.
		gun.set_trigger(intents.fire and not is_meleeing())
		if intents.reload:
			gun.reload()
	intents.reload = false


## The body's Y along `up`: carried by the least turn (Gravity.carry), at most
## `max_turn` radians of it, and its floor taken along it. Nothing at all in the
## flat game, where up never moves.
func _stand_up(max_turn: float) -> void:
	var b := body.global_transform.basis
	var nb := Gravity.carry_toward(b, up, max_turn)
	if nb != b:
		body.global_transform.basis = nb
	body.up_direction = up


## Frozen or staggered: the body stands where it is and does nothing, and a soldier's
## brain waits (Soldier).
func is_held() -> bool:
	return frozen or stagger_left > 0.0


## Reel for `seconds`, knocked by `push` (m/s, along the ground). Not a player.
func stagger(seconds: float, push := Vector3.ZERO) -> void:
	if is_player:
		return
	stagger_left = maxf(stagger_left, seconds)
	if push == Vector3.ZERO:
		return
	# The plain walk sets the velocity every tick: a knock goes on the shove, which decays.
	if moves == null:
		shove += Gravity.flat(push, up)
	elif body != null:
		body.velocity += Gravity.flat(push, up)


## Throw a melee down the eye now (MeleeStrike). The blow's damage is this pawn's
## melee_tier; what it reached goes out on `meleed`.
func melee() -> Dictionary:
	_melee_cool = MeleeStrike.RECOVERY / melee_speed
	if eye == null or not eye.is_inside_tree():
		return {}
	var ex: Array[RID] = [body.get_rid()]
	var dir := -eye.global_transform.basis.z
	var info := MeleeStrike.strike(body.get_world_3d(), eye.global_position,
			dir, melee_tier, ex, self, Layers.GUN_MASK, melee_reach, melee_backstab)
	# Kinetic Lunge: a blow that landed past the plain reach carries the pawn in.
	if melee_lunge and not info.is_empty() \
			and eye.global_position.distance_to(info.point) > MeleeStrike.REACH:
		var flat := Gravity.flat(dir, up).normalized()
		body.velocity = flat * MeleeStrike.LUNGE_SPEED + up * Gravity.vert(body.velocity, up)
		info["lunged"] = true
	meleed.emit(info)
	return info


## In the gun-down part of a blow.
func is_meleeing() -> bool:
	return _melee_cool > (MeleeStrike.RECOVERY - MeleeStrike.GUN_DOWN) / melee_speed


## One tick of movement from `intents`.
func step(delta: float) -> void:
	var wish := Gravity.flat(intents.move, up)
	if wish.length() > 1.0:
		wish = wish.normalized()

	# Stand if there is room to, crouch if there is not, and let the brain ask
	# for it either way. The test is along the motion rather than in place, so
	# walking at a beam ducks under it instead of stopping dead in front of it.
	# Not coming down off a step: the next one up is in front of the feet then, and
	# a walk over rough ground ducked and stood again at every other brick.
	var probe := wish * WALK_SPEED * delta if _drop_left <= 0.0 else Vector3.ZERO
	# A mantle owns the body's height from start to finish: it chose the height
	# that fits where it is going, and a stand-up half way would move the body.
	if moves == null or not moves.owns_height():
		_auto_crouched = false
		var low_h := crouch_height if intents.crouch and not no_crouch else 0.0
		if moves != null and moves.low_height() > 0.0:
			low_h = moves.low_height() if low_h == 0.0 else minf(low_h, moves.low_height())
		# In the air a crouch pulls the legs up and keeps the head where it is: what
		# a body tucking through a window does, and the view does not drop.
		var top := moves != null and not body.is_on_floor()
		if low_h > 0.0:
			_set_height(low_h, top)
		elif _fits(stand_height, probe, top):
			_set_height(stand_height, top)
		elif _fits(crouch_height, probe, top):
			_set_height(crouch_height, top)
			_auto_crouched = true

	var speed := WALK_SPEED
	if is_crouched():
		speed = CROUCH_SPEED
	elif intents.aim:
		speed = AIM_SPEED
	elif intents.run:
		speed = RUN_SPEED
	speed *= speed_mult * move_mult * floor_speed

	var on_floor := body.is_on_floor() and (moves == null or not moves.owns_height())
	var from := feet_here()
	var normal := body.get_floor_normal() if on_floor else up
	if moves != null:
		moves.step(delta, wish, speed)
	elif ladder != null:
		_ladder_walk()
	else:
		_walk(delta, wish, speed)
	if moves == null or not moves.owns_height():
		_note_step(from, normal, on_floor, delta)
	else:
		_drop_left = 0.0
	if floor_move != Vector3.ZERO and body.is_on_floor():
		# Carried by a turning part: moved with it, walls stopping it.
		body.move_and_collide(floor_move * delta)
	if air_push != Vector3.ZERO:
		_blown(delta)
	_track_fall()


## A fan's wind: along the ground moved, walls stopping it; up lifted at
## the wind's speed; down pushed down.
func _blown(delta: float) -> void:
	var lift := air_push.dot(up)
	var side := air_push - up * lift
	if side != Vector3.ZERO:
		body.move_and_collide(side * delta)
	if lift > 0.0:
		if body.is_on_floor():
			body.move_and_collide(up * lift * delta)   # off the floor (the walk keeps a standing pawn's feet down)
		var vu := body.velocity.dot(up)
		if vu < lift:
			body.velocity += up * (lift - vu)
	elif lift < 0.0:
		body.move_and_collide(up * lift * delta)


## The plain walk: the velocity is the wish, every tick -- no momentum, which is
## what a soldier on a path wants.
func _walk(delta: float, wish: Vector3, speed: float) -> void:
	var v_up := Gravity.vert(body.velocity, up)
	if intents.jump:
		intents.jump = false
		if body.is_on_floor():
			v_up = JUMP_SPEED

	var before := body.global_position
	var shove_up := Gravity.vert(shove, up)
	if shove_up > 0.0 and v_up < shove_up:
		v_up = shove_up
	elif body.is_on_floor() and v_up <= Gravity.floor_rise():
		v_up = Gravity.standing_vert()
	elif not floating:
		v_up -= GRAVITY * delta
	var flat_v := wish * speed
	if floor_grip < 1.0 and body.is_on_floor():
		# On ice: the legs only slowly change what the body already does.
		flat_v = Gravity.flat(body.velocity - Gravity.flat(shove, up), up).lerp(flat_v, 1.0 - exp(-floor_grip * 20.0 * delta))
	body.velocity = flat_v + Gravity.flat(shove, up) + up * v_up
	shove = Gravity.flat(shove, up) * exp(-SHOVE_DECAY * delta)
	body.move_and_slide()

	# Stopped dead by something low -- a kerb of rubble, a course of brick, the lip
	# of a floor slab. Step over it rather than making anybody jump.
	if wish != Vector3.ZERO and body.is_on_wall():
		var wanted := wish * speed * delta
		var moved := body.global_position - before
		if Gravity.flat(moved, up).length() < Gravity.flat(wanted, up).length() * 0.5:
			_step_over(wanted)


## The plain walk on a ladder: held out of its face and across its middle, up
## it, over its top a body's width on to what it leads to; or out over its top
## and down it to the floor at its foot. Lets go (ladder = null) at the end, or
## when the ladder is gone.
func _ladder_walk() -> void:
	var l := ladder
	if not is_instance_valid(l) or not l.is_inside_tree() or ladder_way == 0:
		ladder = null
		return
	var lx := to_world().affine_inverse() * l.global_transform
	var lb := lx.basis
	var p := lx.affine_inverse() * feet_here()
	var hold := PawnMoves.LADDER_HOLD
	var v: Vector3
	var held := false
	if ladder_way > 0:
		if p.y < l.height + 0.15 and p.z >= hold - 0.1:
			v = lb.y * PawnMoves.LADDER_SPEED
			held = true
		else:
			# Over its top, clear of the lip: on to what it leads to.
			v = -lb.z * WALK_SPEED * 0.6
			if p.z < -PawnMoves.LADDER_OVER:
				ladder = null
	elif p.z < hold - 0.05 and p.y > l.height - 0.3:
		# Still on its top: out over the lip first, a little over it.
		v = lb.z * WALK_SPEED * 0.6 + lb.y * maxf(l.height + 0.1 - p.y, 0.0) * 4.0
	else:
		v = -lb.y * PawnMoves.LADDER_SPEED
		held = true
		if body.is_on_floor() and p.y < 0.2:
			ladder = null
	if held:
		v += lb.z * (hold - p.z) * 10.0 - lb.x * p.x * 6.0
	body.velocity = v
	body.move_and_slide()


## Where a fall started and what landing from it costs.
func _track_fall() -> void:
	var on_floor := body.is_on_floor()
	# Where a fall started: the highest the feet were since they left a floor.
	var feet_y := Gravity.height_of(feet_here())
	if on_floor and _was_on_floor:
		_placed = false   # placed standing: the next fall is a real one
	if floating or ladder != null:
		# Nothing pulls, or holding on: no fall to start, none to land from.
		_fall_from = feet_y
		_jump_gain = 0.0
	if _was_on_floor and not on_floor:
		_fall_from = feet_y
		_jump_gain = 0.0
	elif not on_floor:
		if rising_jump and Gravity.vert(body.velocity, up) > 0.0:
			_jump_gain = maxf(_jump_gain, feet_y - _fall_from)
		else:
			_fall_from = maxf(_fall_from, feet_y - _jump_gain)
	if on_floor or Gravity.vert(body.velocity, up) <= 0.0:
		rising_jump = false
	if on_floor and not _was_on_floor:
		# Landed with the legs pulled up: they reach the ground that much higher
		# than they would have hanging down.
		var drop := _fall_from - feet_y - _tuck
		last_fall = drop
		# A storey is 2.66 m and the AI may now choose to drop one (AINav
		# MAX_DROP): it lands hurt, not dead. A jump off a roof does not.
		var placed := _placed
		_placed = false
		if drop > SAFE_FALL and not placed and health != null and not health.is_dead():
			var packet := DamagePacket.new((drop - SAFE_FALL) * FALL_DAMAGE, null, null)
			packet.hit_position = feet()
			DamageSystem.resolve(packet, health)
		landed.emit()
	if on_floor:
		_tuck = 0.0
	_was_on_floor = on_floor


## What the camera has had to add to its eye height so far (see _eye_snap).
func eye_snapped_interpolated() -> float:
	return _between(_eye_snap_was, _eye_snap)


## What the camera blends from: a tick begins here, or it was just put here.
func _settle_ticks() -> void:
	_stepped_was = stepped
	_eye_snap_was = _eye_snap
	_height_was = _height


## Resize the capsule with the FEET planted. A capsule grows about its centre, so
## changing the height alone would sink the body into the floor or lift it off.
##
## `from_top`: keep the HEAD where it is instead -- the legs pull up or drop down.
## For the air, where there is no floor to plant on. The feet move by the change;
## the fall does not count it, and the eye (which hangs from the head) stays put.
func _set_height(h: float, from_top := false) -> void:
	if is_equal_approx(h, _height) or _capsule == null:
		return
	var delta := h - _height
	_height = h
	_capsule.height = h
	if from_top:
		body.global_position -= up * (delta * 0.5)
		_tuck = maxf(_tuck - delta, 0.0)
		_fall_from -= delta
		_eye_snap += delta
	else:
		body.global_position += up * (delta * 0.5)


## Would the body fit at `h` if it moved by `motion`? The capsule has to be the
## size being asked about, so it is resized, tested and put back.
func _fits(h: float, motion: Vector3, from_top := false) -> bool:
	if _capsule == null:
		return true
	var was := _height
	var xf := body.global_transform
	xf.origin += up * ((h - was) * (-0.5 if from_top else 0.5))
	_capsule.height = h
	var blocked := body.test_move(xf, motion)
	_capsule.height = was
	return not blocked


## Raise, move, settle. Keeps the result only if the body came down on something
## -- otherwise that was a ledge to walk off, not a step to climb.
func _step_over(motion: Vector3) -> bool:
	var start := body.global_transform
	if body.test_move(start, up * STEP_HEIGHT):
		# No headroom to rise into. Crouching is what makes a step up onto a brick
		# possible under a low ceiling, so try it before giving up.
		if _height <= crouch_height or not _fits(crouch_height, up * STEP_HEIGHT):
			return false
		_set_height(crouch_height)
		_auto_crouched = true
		start = body.global_transform
		if body.test_move(start, up * STEP_HEIGHT):
			return false
	var lifted := start.translated(up * STEP_HEIGHT)
	if body.test_move(lifted, motion):
		return false
	body.global_transform = lifted.translated(motion)
	body.move_and_collide(-up * (STEP_HEIGHT + 0.02))
	# Not come down at all, that is: up to a step's height is a step. It was nine
	# tenths of one, 0.405 m, and a brick is 0.42 -- a walk caught its edge and
	# came down lower, a run came down on top of it and was put back, and ran
	# against it until it was moved past (2026-12-23).
	if Gravity.height_of(body.global_position) > Gravity.height_of(start.origin) + STEP_HEIGHT - 0.01:
		body.global_transform = start
		return false
	return true
