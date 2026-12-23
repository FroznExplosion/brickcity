class_name Soldier
extends Node
## An infantry agent (Docs/AI.md 5, AIPlan P4): a Pawn with a gun and a brain.
##
## A component under the pawn's body, like Pawn itself. The BRAIN is a LimboAI
## tree (SoldierTree) whose tasks are thin: they read this node and the shared
## services and write the pawn's PawnIntents, never the body -- the same struct
## the player's keys fill. This node carries what every task needs:
##
##   * SENSING, 5 Hz, as a PERCEPTION job on the scheduler: sight of each enemy
##     (range, a cone, a physics ray, then AIWorld's smoke, which physics cannot
##     see) into the side's FactionKnowledge; noises arrive there too;
##   * THINKING, 10 Hz, as a TREES job: one update of the tree;
##   * AIM AND FIRE, every tick and never deferred (AI.md 10.1): the aim model
##     puts the error in where to point, and a round goes only if AIWorld says the
##     line to the target is clear this tick -- no shooting through a wall;
##   * MOVING, for the tasks: a path from AINav, requested through the queue,
##     followed a waypoint at a time, re-requested when the city changes under it
##     or the pawn stops getting anywhere.
##
## In a SQUAD (P6) it also carries the squad's Assignment and answers it with
## Status; a MASKED move is held, every physics tick, whenever Masking says the
## enemy could see it go; a SUPPRESS point is fired at when there is nothing to
## aim at; and it fires at a target only while it holds one of the target's
## attack tokens, never with a squadmate in the line.

const SENSE_HZ := 5.0
const THINK_HZ := 10.0
## DIRECTED (Docs/AI.md 10.2, AIPlan P8): a reduced tree, slower, and slower eyes.
const DIRECTED_SENSE_HZ := 2.0
const DIRECTED_THINK_HZ := 3.0
const SIGHT_RANGE := 60.0
const SIGHT_CONE_DEG := 70.0
## Close enough to feel someone behind you.
const NEAR_SENSE := 4.0
const WAYPOINT_REACHED := 0.35
## How far above or below a waypoint still counts as at it: more than a step
## up (0.42 m), less than any drop that matters.
const WAYPOINT_LEVEL := 1.0
## Further than this between two looks and it was not walked: placed, or shoved.
const WAYPOINT_STRIDE := 1.5
## A ladder looked for when the nav has no way to another level (Docs/RoomModules.md
## 7.13): this far off at most, m; its foot or top this near level with where the
## soldier stands and where it goes, m.
const LADDER_LOOK := 40.0
const LADDER_LEVEL := 1.0
const STUCK_SECONDS := 1.6
## Bursts: seconds on, seconds off.
const BURST_ON := 0.5
const BURST_OFF := 0.35

var services: AIServices
var pawn: Pawn
## Its tier (AgentTier): SMART or DIRECTED, and the HSM that holds it. The
## ImportanceBudget moves it; set_tier swaps the tree and the rates.
var tier: int = AgentTier.SMART
var tier_hsm: AgentTier
## Came out of a swarm row: may go back to one when nobody is near (P8).
var swarm_born := false
## Walk the side's shared flow field toward this (a directed soldier closing on
## a contact), every physics tick. INF: not.
var field_goal := Vector3.INF
var brain: BTPlayer
var aim: AimModel
var team := 1
## Importance (AI.md 10.2), the priority of its jobs.
var importance := 5.0
## What the tree is doing, for overlays and gates.
var state := "idle"
## Set by the tasks: may the soldier fire at what it sees.
var fire_ok := false

## For gates: rounds fired, rounds fired with the line to the target blocked.
var shots := 0
var blocked_shots := 0
var peeks := 0
## Times it left cover because the cover was being shot away, and how many
## seconds the cover had left when it went.
var relocations := 0
var cover_left_with := -1.0

## Times in a row the current move has stopped getting anywhere and been
## re-pathed. A path the nav believes in and the body cannot follow comes back
## the same every time; a task watching this gives the goal up (MAX_STUCK).
var stuck := 0
const MAX_STUCK := 2
## Times it was pinned for good and put on the nearest free spot (_unstick).
var unsticks := 0

## The engage decision (CombatPolicy): the tactic it is carrying out, when it
## was chosen, and until when it is held unless something happens. `tactic_done`
## is set by a task that finished it or could not do it: decide again.
var tactic := -1
var tactic_at := -INF
var tactic_until := -INF
var tactic_done := false
## Hand grenades (Grenade): how many it carries, when it may throw the next,
## and a "then grenade" waiting to be thrown (BookCombatPolicy).
const GRENADES := 2
const GRENADE_GAP := 6.0
const THROW_RANGE := [4.0, 28.0]
var grenades := GRENADES
var grenade_ready_at := 0.0
var grenade_after := INF
## Every grenade it threw, for gates.
var thrown: Array = []
## Melee: reach, what a blow does, how often.
const MELEE_REACH := 1.7
const MELEE_DAMAGE := 45.0
const MELEE_GAP := 0.9
var melee_ready_at := 0.0
var melee_hits := 0
## What it is (Roster, AIRoster.md): its recipe, the casebook facts the recipe
## brings (we_marksman, we_leader...), and the name shown over its head.
var type_id := ""
var type_facts: Array = []
var name_tag: Label3D
## Its attack and role (the recipe's), and what follows from them: a melee type or
## a bomber holds no gun; fodder never runs the smart tree (ImportanceBudget).
var attack_kind := "shooter"
var role := "line"
var no_gun := false
var tier_cap: int = AgentTier.SMART
## A spot it is running a path to on the directed tier (BTDirectedEngage: a type
## with no gun closing in), followed every tick; INF for none.
var chase_goal := Vector3.INF
## Its size of body, the map a body that size walks (null: the person's), and
## how far its arm reaches.
var body_size := "person"
## A size's own map (nav_for), or null for the person's: an AINav, or on a
## planet a nav net map (PlanetNavMap).
var nav = null
var melee_reach := MELEE_REACH
## A mech of its own side to get into (Docs/AIRoster.md 4.4; go_board): walked to,
## to its hatch's side, and boarded. Null for none. While it goes, the tree waits.
var board_mech: Mech
## Why the last boarding stopped short: "" (it got in), "blocked", "no way",
## "taken", "gone".
var board_failed := ""
## Our heavy (a Tank or a Mech) this soldier is screening -- the casebook's
## screen_heavy, on its flank towards the threat -- or following in the lee of
## (heavy_leads): BTManoeuvre goes there. Null for neither.
var screen_of: Object
var screen_move := ""
## The rodeo mod (4.5, R8): it goes round behind a hostile mech, climbs on and
## plants a charge on its hatch -- or onto a hostile tank's back deck and pries
## its hatch open (VehicleDeck: the tank is then its side's). The mech or tank
## it is after, and when it may try again after being thrown off.
var rodeo := false
var rodeo_target: Object
var _rodeo_retry_at := 0.0
## A vehicle of its side to ride on (VehicleDeck): walked to and got on. Null
## for none; given up after BOARD_VEHICLE_GIVE_UP or when there is no way.
## The casebook's "breach": it walks the breaching map (AIServices.
## foot_breach_nav) and plants a charge where its path goes into bricks.
var breach_way := false
## The casebook's "guard the ways out" / "wait": where to watch from cover --
## the door the player would come out of -- or INF.
var watch_point := Vector3.INF
## Charges blown on the way in, for gates.
var charges := 0
## Seconds a charge takes to plant; it blows this big.
const PLANT_SECONDS := 2.0
const CHARGE_RADIUS := 1.3
var _breaches := PackedVector3Array()
var _bi := 0
var _plant_since := -INF
## The map its path in hand is on: an AINav, or on a planet the nav net
## (PlanetNavNet, the same calls for paths).
var _path_nav = null
var board_vehicle: Node3D
## A seat in `board_vehicle` (Tank.Seat) to take rather than its deck, or -1.
var board_seat := -1
var _board_vehicle_since := 0.0
const BOARD_VEHICLE_GIVE_UP := 15.0
const RODEO_RANGE := 35.0
const RODEO_RETRY := 3.0
## A bomber: it lights its fuse within DETONATE_REACH and goes off FUSE later, for
## up to BLAST_DAMAGE within BLAST_RADIUS. Shot dead first, it does not go off --
## unless its recipe has the "explodes" mod (a smaller blast).
const DETONATE_REACH := 2.6
const FUSE := 0.7
const BLAST_DAMAGE := 80.0
const BLAST_RADIUS := 4.5
const DEATH_BLAST := [40.0, 3.0]
var fuse_at := INF
var explodes := false
var blast_hits: Array = []
var _went_off := false
## Phases (AIRoster.md 2.8): what it becomes, and when; how many it has been through.
var phases: Array = []
var phase_changes := 0
var _phase_i := 0
signal phased(index: int)
const PHASE_LINES := {
	"melee": ["RAAAGH!", "I'll tear you apart!", "Come here!"],
	"bomber": ["If I go, you go!", "Take this with you!"],
	"_": ["New plan!", "Change of plan!"],
}
## How far the name can be read from, and how high over the body's middle it sits.
const TAG_RANGE := TypeKit.TAG_RANGE
const TAG_ABOVE := 0.32
const TAG_ENEMY := TypeKit.TAG_ENEMY
const TAG_FRIEND := TypeKit.TAG_FRIEND
## The Tactics Casebook's plan behind the tactic, when the book decides
## (BookCombatPolicy): {moment, facts, amounts, move, asked, extras, wanted_extras}.
var book := {}
## Health it has at full, when it was last hurt, and what it had then.
var max_health := 100.0
var hurt_at := -INF
var _hp_seen := -1.0
## When its gun last fired, and the damage its rounds have done in all.
var last_shot_at := -INF
var dealt := 0.0
## Cover given up on -- no way there, or shot through -- as [spot, until]: not
## to be taken again for BAD_COVER_SECONDS (CoverSearch.find_for).
var bad_cover: Array = []
## Cover searches it has queued, by what asked (CoverSearch.find_queued).
var cover_jobs := {}
const BAD_COVER_SECONDS := 10.0
## A buddy's call for help: where to go, and until when it is worth going.
var help_point := Vector3.INF
var help_until := -INF
var _called_help_at := -INF
## Seconds between calls for help from the same soldier.
const HELP_EVERY := 8.0
## How far a call for help carries to its own side.
const HELP_RANGE := 30.0
const HELP_LINES: Array[String] = ["I'm stuck! Somebody get over here!",
		"Can't get through -- need help!", "I'm pinned in here, cover me!",
		"No way out this side! Help!"]
## No way anywhere, several times running: cut off (see _path_failed).
var trapped := false
const TRAP_FAILS := 3
const TRAP_WINDOW := 10.0
const TRAP_RETRY := 5.0
var _fails: Array[float] = []
## When the path being waited on was asked for (_path_failed chains failures by it).
var _asked_at := 0.0
var _trap_retry_at := 0.0
var _trapped_since := 0.0
var _duck_until := 0.0
var _ducking := false
## Its squad (P6), when it has one, and what the squad has told it to do.
var squad: Squad
var assignment: SquadMsg.Assignment
## Set by the assignment task: the current move goes only while masked.
var masked_move := false
## Fire at this when there is no target in sight (suppression). INF: none.
var suppress_point := Vector3.INF
## Why the last masked-move check let it go, "" if it did not (Masking).
var mask_state := ""
## For gates: ticks a masked move was held, metres moved while it should have
## been, metres moved while masked.
var held_ticks := 0
var unmasked_moved := 0.0
var masked_moved := 0.0
var friendly_holds := 0
var _want_move := Vector3.ZERO
var _was_held := false
## Ticks in a row it has been held: the first is the tick the hold was decided,
## and the body's step for it was already under way (_measure_masked).
var _held_ticks_run := 0
var _was_masked_moving := false
var _last_feet := Vector3.INF
var _replied := {}

var _next_sense := -INF
var _next_think := -INF
var _last_think := 0.0
var _sense_queued := false
var _think_queued := false
var _goal := Vector3.INF
## A way to another level by a ladder, where the nav has none: {ladder, way (1 up,
## -1 down), start (its foot or its top), goal, climbed}; empty for none.
var _ladder_leg := {}
var _path_id := -1
var _path := PackedVector3Array()
var _wp := 0
var _repath := false
## Where it was the last time it looked for its next waypoint (_move_to).
var _walked_from := Vector3.INF
var _stuck_from := Vector3.ZERO
var _stuck_at := 0.0
var _burst_from := 0.0
var _aim_target: Pawn
var _dead := false


static func spawn(s: AIServices, parent: Node, feet: Vector3, p_team: int,
		gun: GunInstance) -> Soldier:
	var p := Pawn.spawn(parent, feet, p_team, true, 100.0)
	# Nobody crouches (A21), whatever a task, a play or a duck asks for.
	p.no_crouch = true
	var so := Soldier.new()
	so.max_health = 100.0
	so.name = "Soldier"
	so.services = s
	so.pawn = p
	so.team = p_team
	so.aim = AimModel.new(s.rng)
	# Before the Pawn: intents are written, then the motor reads them.
	so.process_physics_priority = -5
	p.body.add_child(so)
	_greybox(p, p_team)
	var g := GunController.new()
	g.name = "Gun"
	g.aim = p.eye
	g.rng = s.rng
	g.exclude = [p.body.get_rid()] as Array[RID]
	g.on_structure_hit = s.on_structure_hit
	# Its gun's alt-fire goes on its own while it fires (GunController.ai_alt).
	g.ai_alt = true
	p.body.add_child(g)
	if gun != null:
		gun.visible = false
		p.eye.add_child(gun)
		g.equip(gun)
		# An AI's gun hits as hard as before the time-to-kill rebalance (WeaponClass.ENEMY_DPS).
		if gun.weapon_class != null:
			g.damage_mult = WeaponClass.enemy_damage_scale(gun.weapon_class.id)
	p.gun = g
	g.fired.connect(so._on_fired)
	g.hold_round = so._line_shut
	g.reload_started.connect(so._on_reload)
	so.brain = BTPlayer.new()
	so.brain.name = "Brain"
	so.brain.update_mode = BTPlayer.MANUAL
	so.brain.behavior_tree = SoldierTree.build()
	so.brain.set_scene_root_hint(p.body)
	p.body.add_child(so.brain)
	s.add_pawn(p)
	s.ai_nav.nav_changed.connect(so._on_nav_changed)
	p.health.died.connect(so._on_died)
	so.tier_hsm = AgentTier.attach(so, AgentTier.SMART)
	return so


## Its tier, from AgentTier's state: the tree and the rates that go with it.
func set_tier(t: int) -> void:
	if t == tier:
		return
	tier = t
	var parent := brain.blackboard.get_parent()
	brain.behavior_tree = SoldierTree.build() if t == AgentTier.SMART else SoldierTree.build_directed()
	if parent != null:
		brain.blackboard.set_parent(parent)
	field_goal = Vector3.INF
	chase_goal = Vector3.INF
	fire_ok = false


func _sense_hz() -> float:
	return SENSE_HZ if tier == AgentTier.SMART else DIRECTED_SENSE_HZ


func _think_hz() -> float:
	return THINK_HZ if tier == AgentTier.SMART else DIRECTED_THINK_HZ


## For the ImportanceBudget.
func budget_pos() -> Vector3:
	return pawn.feet()


func budget_bonus(now: float) -> float:
	var b := 0.0
	if now - last_shot_at < 3.0:
		b += 25.0
	if now - hurt_at < 3.0:
		b += 20.0
	if squad != null:
		var a := squad.alive()
		if not a.is_empty() and a[0] == self:
			b += 15.0
	return b


func is_dead() -> bool:
	return _dead


func knowledge() -> FactionKnowledge:
	return services.knowledge_of(team)


func contact() -> FactionKnowledge.Contact:
	return knowledge().best(services.now())


## This soldier has `c` in its own sight (not only somebody on its side).
func sees(c: FactionKnowledge.Contact) -> bool:
	return c != null and c.visible and c.seen_by.has(get_instance_id())


## The squad's order for this soldier, or null to fight on its own.
func set_assignment(a: SquadMsg.Assignment) -> void:
	assignment = a
	if a == null:
		masked_move = false
		suppress_point = Vector3.INF


## Reply to the current assignment -- once per kind.
func report(kind: int) -> void:
	if assignment == null or squad == null:
		return
	var key := assignment.id * 8 + kind
	if _replied.has(key):
		return
	_replied[key] = true
	squad.on_status(self, assignment.id, kind)


func eye_pos() -> Vector3:
	return pawn.eye.global_position


# --- the tick -------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if _dead or pawn == null:
		return
	services.focus(pawn.feet())
	var now := services.now()
	# Frozen or staggered (Pawn.is_held): the body stands, and the mind waits with it --
	# no sensing, no thinking, no aim, no fire. Its think clock stops too, so it picks
	# up where it was rather than with the frozen seconds as one long step.
	if pawn.is_held():
		pawn.intents.move = Vector3.ZERO
		pawn.intents.fire = false
		if _last_think > 0.0:
			_last_think = now
		return
	# Ducking (duck()): low, whatever the task wants, until it is over.
	if now < _duck_until:
		# The one crouch let through (A21 says nobody crouches): a duck from a
		# lightning stroke (Docs/Collapse.md), the disasters area's -- a rule
		# for the two to settle, not one to break silently.
		pawn.no_crouch = false
		pawn.intents.crouch = true
	elif _ducking:
		_ducking = false
		pawn.intents.crouch = false
		pawn.no_crouch = true
	if now >= _next_sense and not _sense_queued:
		_sense_queued = true
		services.sched.submit(AIScheduler.PERCEPTION, importance, _sense)
	if now >= _next_think and not _think_queued:
		_think_queued = true
		services.sched.submit(AIScheduler.TREES, importance, _think)
	if pawn.has_meta(&"riding"):
		_ride()
		return
	if pawn.has_meta(&"aboard"):
		_aboard(now)
		return
	if board_vehicle != null:
		_board_vehicle_step(now)
	elif board_mech != null:
		_board_step()
	elif rodeo_target != null:
		_rodeo_step(now)
	elif field_goal != Vector3.INF:
		_steer_field()
	elif chase_goal != Vector3.INF:
		# Followed every tick: at a run, a path steered at the cheap tier's think
		# rate overshoots its waypoints and swings back and forth across them.
		move_to(chase_goal, true)
	_measure_masked()
	_gate_masked()
	if no_gun:
		fire_ok = false
	if now >= fuse_at:
		go_off()
		return
	_aim_and_fire(now)


func _sense() -> void:
	_sense_queued = false
	if pawn != null:
		services.focus(pawn.feet())
	var now := services.now()
	_next_sense = now + 1.0 / (_sense_hz() * services.sched.rate_scale(AIScheduler.PERCEPTION))
	var k := knowledge()
	for h in services.hostiles_of(team):
		if can_see(h):
			var before := k.of(h)
			var known := before != null and (before.visible or now - before.seen_at < 6.0)
			k.saw(h, h.feet(), now, self)
			if not known and squad != null:
				squad.say(self, "contact", "Contact!")
		else:
			k.lost_sight(h, self)


## The shared field's way toward `field_goal`, read every tick: a node is a stud,
## and at a run a third of a second between thinks is two metres of corner.
func _steer_field() -> void:
	var d := Gravity.flat(services.field_dir(field_goal, pawn.feet()), pawn.up)
	pawn.intents.move = d.normalized() if d.length() > 0.01 else Vector3.ZERO
	_want_move = pawn.intents.move


func _think() -> void:
	_think_queued = false
	if pawn != null:
		services.focus(pawn.feet())
	var now := services.now()
	_next_think = now + 1.0 / (_think_hz() * services.sched.rate_scale(AIScheduler.TREES))
	var dt := now - _last_think if _last_think > 0.0 else 1.0 / _think_hz()
	_last_think = now
	var hp := pawn.health.total_current()
	if _hp_seen >= 0.0 and hp < _hp_seen:
		hurt_at = now
	_hp_seen = hp
	if now >= grenade_after:
		grenade_after = INF
		var c := contact()
		if c != null:
			throw_grenade(c.pos)
	_check_phase()
	if rodeo and rodeo_target == null and now >= _rodeo_retry_at:
		rodeo_target = _rodeo_pick()
	if board_mech == null and rodeo_target == null and board_vehicle == null \
			and not pawn.has_meta(&"riding") and not pawn.has_meta(&"aboard"):
		brain.update(dt)
	if services.judge != null:
		services.judge.watch(self, dt)


func can_see(h: Pawn) -> bool:
	var eye := eye_pos()
	var aim_at := h.chest()
	var d := eye.distance_to(aim_at)
	if d > SIGHT_RANGE * services.sight_mul:
		return false
	if d > NEAR_SENSE:
		var look := pawn.look_dir()
		var to := Gravity.flat(aim_at - eye, pawn.up)
		if to.length() > 0.01 and rad_to_deg(look.angle_to(to.normalized())) > SIGHT_CONE_DEG:
			return false
	var q := PhysicsRayQueryParameters3D.create(eye, aim_at, Layers.HITSCAN_MASK,
			[pawn.body.get_rid(), h.body.get_rid()] as Array[RID])
	if not ShipRays.cast(services.world3d.direct_space_state, q).is_empty():
		return false
	# The ground has colliders only where the terrain's detail tier is; the
	# field is everywhere, so a hill out past the city still hides a body
	# (Docs/Terrain.md §21.7). Free when there is no terrain.
	if services.ai_world.ground_blocks(eye, aim_at):
		return false
	# Physics cannot see smoke; AIWorld can.
	return not services.ai_world.smoke_blocks(eye, aim_at)


func _aim_and_fire(now: float) -> void:
	var c := contact()
	var it := pawn.intents
	var eye := eye_pos()
	# Only so many shoot one target at once (AI.md 5.1): a token is asked for only
	# when it would fire, and without one it aims and waits -- or, told to
	# suppress, suppresses.
	# The line has to be clear THIS tick -- sensing is 5 Hz, and a target that
	# stepped behind a wall 150 ms ago is behind a wall. And a soldier that cannot
	# shoot does not take a token another could use.
	var seen := c != null and c.visible and c.pawn != null and is_instance_valid(c.pawn)
	# At a mech with a door off on this side: the pilot or the cell behind it.
	var at := MechLayers.aim_point(c.pawn, eye_pos()) if seen else Vector3.ZERO
	# And from where the eye will be when the gun steps: on the move, the
	# round leaves a tick later from a hand's breadth on -- past a wall's edge.
	var next_eye := eye + pawn.body.velocity / float(Engine.physics_ticks_per_second)
	var clear := seen and services.ai_world.bricks_between(eye, at) == 0 \
			and services.ai_world.bricks_between(next_eye, at) == 0 \
			and not services.ai_world.smoke_blocks(eye, at)
	var mine := clear and fire_ok and services.token(c.pawn, self)
	if seen and (mine or suppress_point == Vector3.INF):
		_aim_target = c.pawn
		aim.track(c.pawn, now)
		aim.weather = services.aim_mul
		var ang := aim.aim(eye, at, now)
		if Gravity.planet != null:
			ang = pawn.frame_look(ang.x, ang.y)
		it.look_yaw = ang.x
		it.look_pitch = ang.y
		it.fire = fire_ok and clear and mine and aim.ready_to_fire(now) and _burst(now) \
				and not _friend_in_line(eye, at)
	elif suppress_point != Vector3.INF:
		# Suppression: rounds into where the enemy is, not at a body -- over its
		# cover, round its head. Still never through bricks, nor through a friend.
		_aim_target = null
		aim.track(null, now)
		var ang := aim.aim(eye, suppress_point, now)
		if Gravity.planet != null:
			ang = pawn.frame_look(ang.x, ang.y)
		it.look_yaw = ang.x
		it.look_pitch = ang.y
		it.fire = fire_ok and services.ai_world.bricks_between(eye, suppress_point) == 0 \
				and _burst(now) and not _friend_in_line(eye, suppress_point)
	else:
		_aim_target = null
		aim.track(null, now)
		it.fire = false


## A squadmate (or anyone on the side) close to the line of fire, nearer than
## what is aimed at.
func _friend_in_line(eye: Vector3, at: Vector3) -> bool:
	var d := eye.distance_to(at)
	for p in services.pawns:
		if p == pawn or not is_instance_valid(p) or p.team != team or p.health == null \
				or p.health.is_dead():
			continue
		var ch := p.chest()
		if eye.distance_to(ch) > d:
			continue
		var q := Geometry3D.get_closest_point_to_segment(ch, eye, at)
		if Gravity.flat(q - ch, pawn.up).length() < 0.6 and absf(Gravity.height_of(q) - Gravity.height_of(ch)) < 0.9:
			friendly_holds += 1
			return true
	return false


## Would a round from `eye` reach `at`: no bricks in the way, and no friend.
func clear_shot(eye: Vector3, at: Vector3) -> bool:
	return services.ai_world.bricks_between(eye, at) == 0 and not _friend_in_line(eye, at)


func _burst(now: float) -> bool:
	var cycle := BURST_ON + BURST_OFF
	return fmod(now - _burst_from, cycle) < BURST_ON


## The gun's last look before a round leaves (GunController.hold_round): the
## line to what it was aimed at may have closed since the trigger was pulled.
func _line_shut() -> bool:
	return _aim_target != null and is_instance_valid(_aim_target) \
			and services.ai_world.bricks_between(eye_pos(), _aim_target.chest()) > 0


func _on_fired(info: Dictionary) -> void:
	shots += 1
	last_shot_at = services.now()
	if not info.is_empty() and info.get("result") != null:
		dealt += (info.result as DamageSystem.DamageResult).dealt
	# The gate's check, from the gun's side: was the line to what it was aimed
	# at clear when the round left? (The noise, the suppression and the aggro a
	# round makes are AIServices', for every gun alike.)
	if _aim_target != null and is_instance_valid(_aim_target):
		if services.ai_world.bricks_between(eye_pos(), _aim_target.chest()) > 0:
			blocked_shots += 1


func _on_reload(_seconds: float) -> void:
	if squad != null:
		squad.say(self, "reload", "Reloading!")


# --- masked moves --------------------------------------------------------------

## A masked move goes only while Masking says so; otherwise the soldier stops
## where it is, down. Checked here every physics tick and in move_to, so it holds
## whichever runs first.
func _gate_masked() -> void:
	if not masked_move or _dead:
		mask_state = ""
		_was_held = false
		_held_ticks_run = 0
		_was_masked_moving = false
		return
	var why := Masking.why(services, pawn, contact())
	mask_state = why
	if why == Masking.NONE:
		pawn.intents.move = Vector3.ZERO
		pawn.intents.run = false
		pawn.intents.crouch = true
		held_ticks += 1
		_was_held = true
		_held_ticks_run += 1
		_was_masked_moving = false
	else:
		pawn.intents.move = _want_move
		pawn.intents.crouch = false
		_was_held = false
		_held_ticks_run = 0
		_was_masked_moving = _want_move != Vector3.ZERO


## How far it went last tick, and whether it was meant to be held then.
func _measure_masked() -> void:
	var f := pawn.feet()
	if _last_feet != Vector3.INF:
		var d := Gravity.flat(f - _last_feet, pawn.up).length()
		# From the second held tick on: on the first, the hold was decided with
		# the body already stepping -- a tick of reaction, not a move it made
		# while it knew to stay (0.19 m at a run, once per unmasking).
		if _was_held and _held_ticks_run >= 2:
			unmasked_moved += d
		elif _was_masked_moving:
			masked_moved += d
	_last_feet = f


# --- moving, for the tasks --------------------------------------------------------

## Walk to `goal`. 1 arrived, 0 on the way (or waiting for a path), -1 no way.
## Walk straight at `p`, no path: for a line already known to be walkable (a
## leader's trail). 1 there, 0 on the way, -1 stuck against something.
func walk_toward(p: Vector3, run := false) -> int:
	var feet := pawn.feet()
	var d := Gravity.flat(p - feet, pawn.up)
	if d.length() <= WAYPOINT_REACHED and absf(Gravity.height_of(p) - Gravity.height_of(feet)) <= WAYPOINT_LEVEL:
		pawn.intents.move = Vector3.ZERO
		return 1
	pawn.intents.move = d.normalized()
	pawn.intents.run = run
	var now := services.now()
	if feet.distance_to(_stuck_from) > 0.4:
		_stuck_from = feet
		_stuck_at = now
	elif now - _stuck_at > STUCK_SECONDS:
		_stuck_from = feet
		_stuck_at = now
		return -1
	return 0


## Go and get into `m` (4.4). Never another side's mech -- that would set it off
## (R14) -- nor one already lit, taken or dead. True if it set out.
func go_board(m: Mech) -> bool:
	if m == null or not is_instance_valid(m) or m.team != team or m.layers.dead \
			or m.layers.fuse_kind != "" or not m.is_empty() or _dead:
		return false
	board_mech = m
	board_failed = ""
	state = "to the mech"
	fire_ok = false
	return true


func _board_step() -> void:
	var m := board_mech
	var why := ""
	if not is_instance_valid(m) or m.layers.dead or m.layers.fuse_kind != "":
		why = "gone"
	elif not m.is_empty():
		why = "taken"
	elif not m.mount_spot_clear():
		why = "blocked"
	if why == "" and m.can_reach(pawn):
		stop()
		board_mech = null
		if not m.mount(pawn):
			board_failed = "taken"
		return
	if why == "" and move_to(m.mount_point(), true) == -1:
		why = "no way"
	if why != "":
		board_failed = why
		board_mech = null
		stop()
		state = "idle"


## A hostile mech near, known to the side, with its hatch still on and nobody
## on it -- or a hostile tank with a crew (or a player) in it and nobody on its
## deck: the one to climb.
func _rodeo_pick() -> Object:
	var k := knowledge()
	var now := services.now()
	var best: Object = null
	var best_d := RODEO_RANGE
	for h in services.hostiles_of(team):
		var c := k.of(h)
		if c == null or c.age(now) > 4.0:
			continue
		var ml := MechLayers.of(h.body)
		var target: Object = null
		var at := Vector3.INF
		if ml != null:
			if ml.dead or ml.hatch_off or ml.mech.rodeo.rider != null:
				continue
			target = ml.mech
			at = ml.mech.feet()
		else:
			var tk := h.get_meta(&"vehicle") as Tank if h.has_meta(&"vehicle") else null
			if tk == null or not _rodeo_ok(tk):
				continue
			target = tk
			at = tk.feet()
		var d := pawn.feet().distance_to(at)
		if d < best_d:
			best_d = d
			best = target
	return best


## Is `m` still one to climb: a mech with its hatch on, a tank someone is in,
## and nobody else on it.
static func _rodeo_ok(m: Object) -> bool:
	if m == null or not is_instance_valid(m):
		return false
	if m is Mech:
		var mm := m as Mech
		return not mm.layers.dead and not mm.layers.hatch_off and mm.rodeo.rider == null
	if m is Tank:
		var t := m as Tank
		return not t.is_wrecked() and not t.is_empty() and t.rodeo.rider == null
	return false


## Round behind it and up: the spot behind its torso (a tank's tail), then on
## when in reach.
func _rodeo_step(now: float) -> void:
	var m := rodeo_target
	if not _rodeo_ok(m) or (m is Tank and (m as Tank).team == team):
		rodeo_target = null
		return
	state = "rodeo"
	fire_ok = false
	if m.rodeo.can_climb(pawn):
		stop()
		m.rodeo.climb(pawn)
		return
	var to: Vector3
	if m is Mech:
		var mm := m as Mech
		to = mm.feet() + mm.motor.torso_basis().z * (Mech.RADIUS + 1.0)
	else:
		var t := m as Tank
		to = t.feet() + t._yb().z * (Tank.HULL.z * 0.5 + 1.0)
	if move_to(_nav().snap(to), true) == -1:
		rodeo_target = null
		_rodeo_retry_at = now + RODEO_RETRY


## On a mech's back: hold on and plant -- on a tank's deck, pry its hatch.
## Thrown off, it tries again a little later.
func _ride() -> void:
	var m: Object = pawn.get_meta(&"riding")
	state = "riding"
	fire_ok = false
	pawn.intents.move = Vector3.ZERO
	pawn.intents.fire = false
	if m == null or not is_instance_valid(m):
		return
	m.rodeo.planting = true
	if m.rodeo.charge_at != INF:
		# The charge is on: off, before it goes.
		m.rodeo.drop("jumped")
		rodeo_target = null
		_rodeo_retry_at = services.now() + RODEO_RETRY


## On a vehicle of its side's deck (VehicleDeck): carried, it walks nowhere and
## shoots what it sees -- fire at will, no tactics until it is down again.
func _aboard(now: float) -> void:
	state = "aboard"
	pawn.intents.move = Vector3.ZERO
	pawn.intents.crouch = false
	fire_ok = true
	suppress_point = Vector3.INF
	_aim_and_fire(now)


## Walk to `board_vehicle` and get on its deck; given up when it drives off,
## fills, wrecks, or there is no way.
func _board_vehicle_step(now: float) -> void:
	var v := board_vehicle
	var deck: VehicleDeck = v.rodeo if is_instance_valid(v) else null
	var tank: Tank = v as Tank if is_instance_valid(v) else null
	var seat := board_seat if tank != null and board_seat >= 0 and tank.seat_free(board_seat) else -1
	if deck == null or v.is_wrecked() or v.team != team or (seat < 0 and deck.free_spot() < 0) \
			or now - _board_vehicle_since > BOARD_VEHICLE_GIVE_UP:
		board_vehicle = null
		board_seat = -1
		stop()
		return
	state = "boarding"
	if seat >= 0:
		# Its seat: in at the hatch.
		if tank.can_reach(pawn):
			stop()
			board_vehicle = null
			board_seat = -1
			tank.board(pawn, seat)
			return
		if move_to(_nav().snap(tank.mount_point()), true) == -1:
			board_vehicle = null
			board_seat = -1
			stop()
		return
	if deck.can_ride(pawn):
		stop()
		board_vehicle = null
		deck.ride(pawn)
		return
	# To its side nearest this soldier.
	var side: Vector3 = Basis(Vector3.UP, v.rotation.y).x if Gravity.planet == null else v.global_transform.basis.x
	var out := deck.half.x + 1.0
	var to: Vector3 = v.feet() + side * (out if (pawn.feet() - v.feet()).dot(side) >= 0.0 else -out)
	if move_to(_nav().snap(to), true) == -1:
		board_vehicle = null
		stop()


## Go and ride on `v` (a vehicle of this side) -- or in it, at `seat` of a tank.
func ride_on(v: Node3D, seat := -1) -> void:
	board_vehicle = v
	board_seat = seat
	_board_vehicle_since = services.now()


func move_to(goal: Vector3, run := false) -> int:
	if not _ladder_leg.is_empty():
		var r := _ladder_step(goal, run)
		if r != 2:
			return r
	return _move_to(goal, run)


## On a ladder leg: to its foot (or top), up (or down) it, then on to the goal.
## 2 when the leg is over and the walk to the goal takes on.
func _ladder_step(goal: Vector3, run: bool) -> int:
	var leg := _ladder_leg
	var l: Ladder = leg.ladder
	if pawn.ladder != null:
		# Climbing: the walk has it till it lets go, wherever it goes next.
		pawn.intents.move = Vector3.ZERO
		_stuck_from = pawn.feet()
		_stuck_at = services.now()
		return 0
	if not is_instance_valid(l) or not l.is_inside_tree() or goal.distance_to(leg.goal) > 0.5:
		_ladder_leg = {}
		return 2
	if bool(leg.climbed):
		_ladder_leg = {}
		_repath = true
		return 2
	var r := _move_to(leg.start, run)
	var at := pawn.feet()
	if r == 1 or (Gravity.flat(leg.start - at, pawn.up).length() < WAYPOINT_REACHED
			and absf(Gravity.height_of(leg.start) - Gravity.height_of(at)) < WAYPOINT_LEVEL):
		pawn.intents.move = Vector3.ZERO
		pawn.ladder = l
		pawn.ladder_way = int(leg.way)
		leg.climbed = true
		return 0
	if r == -1:
		_ladder_leg = {}
	return r


## The nav has no way to `goal` on another level: a ladder near whose foot is
## level with the soldier and top with the goal (or the other way round) makes
## one. With none, one that ends a level nearer the goal's (a chain: when its leg
## is done the path fails again and the next is looked for), the one leaving the
## least height still to go. Starts the leg; false when there is none.
func _start_ladder_leg(goal: Vector3) -> bool:
	# The plain walk climbs (Pawn.ladder); a body PawnMoves walks does not take one so.
	if not _ladder_leg.is_empty() or pawn.moves != null or pawn.body == null or not pawn.body.is_inside_tree():
		return false
	var feet := pawn.feet()
	var fh := Gravity.height_of(feet)
	var gh := Gravity.height_of(goal)
	if absf(gh - fh) < LADDER_LEVEL:
		return false
	var best := {}
	var best_cost := INF
	for n in pawn.body.get_tree().get_nodes_in_group(Ladder.GROUP):
		var l := n as Ladder
		if l == null or not l.is_inside_tree() or l.global_position.distance_to(feet) > LADDER_LOOK:
			continue
		var foot := l.global_transform * Vector3(0.0, 0.0, PawnMoves.LADDER_HOLD + 0.1)
		var top := l.global_transform * Vector3(0.0, l.height, -0.4)
		var hf := Gravity.height_of(foot)
		var ht := Gravity.height_of(top)
		var way := 0
		if absf(hf - fh) < LADDER_LEVEL:
			way = 1
		elif absf(ht - fh) < LADDER_LEVEL:
			way = -1
		if way == 0:
			continue
		# Still to go after it: none, or less than before by a level at least.
		var left := absf((ht if way > 0 else hf) - gh)
		if left >= LADDER_LEVEL and left > absf(fh - gh) - LADDER_LEVEL:
			continue
		var start := foot if way > 0 else top
		var end := top if way > 0 else foot
		var cost := feet.distance_to(start) + end.distance_to(goal)
		if left >= LADDER_LEVEL:
			cost += LADDER_LOOK * 4.0 + left * LADDER_LOOK
		if cost < best_cost:
			best_cost = cost
			best = {"ladder": l, "way": way, "start": start, "goal": goal, "climbed": false}
	if best.is_empty():
		return false
	_ladder_leg = best
	return true


func _move_to(goal: Vector3, run := false) -> int:
	var now := services.now()
	# Its own way in (breach_way): the breaching map, kept for the path in hand.
	var want_nav = services.foot_breach_nav() if breach_way and self.nav == null else _nav()
	# On a planet a person's paths go through the nav net: across regions.
	if services.nav_net != null and self.nav == null and not breach_way:
		want_nav = services.nav_net
	if _path_nav != want_nav:
		if _path_id >= 0 and _path_nav != null:
			_path_nav.release(_path_id)
			_path_id = -1
		_path_nav = want_nav
		_repath = true
	var path_nav = _path_nav
	# Trapped (no way anywhere, several times running): stop asking until it is
	# time to look again -- rubble may have made a way down since.
	if trapped:
		if now < _trap_retry_at:
			pawn.intents.move = Vector3.ZERO
			return -1
		# Time to look again: one fresh request. Failing, it traps again.
		trapped = false
		_repath = true
	if _goal == Vector3.INF or goal.distance_to(_goal) > 0.5 or _repath:
		_repath = false
		_goal = goal
		if _path_id >= 0:
			path_nav.release(_path_id)
		# What it may cost, by how far: a spot eight metres off does not get
		# twenty thousand nodes to prove it cannot be reached.
		var budget := clampi(int(pawn.feet().distance_to(goal) * 500.0), 3000, 20000)
		_path_id = path_nav.request_path(pawn.feet(), goal, importance, budget)
		_asked_at = services.now()
		_path = PackedVector3Array()
		_wp = 0
		# Not a reset of the stuck clock: a body pinned in place that keeps
		# picking new places to go (a strafe every second or two) is still
		# pinned, and resetting here meant it was never counted stuck at all.
	if _path.is_empty():
		var st: int = path_nav.get_status(_path_id)
		if st == AINav.PENDING:
			pawn.intents.move = Vector3.ZERO
			# Waiting for a path is not being stuck.
			_stuck_from = pawn.feet()
			_stuck_at = now
			return 0
		if st != AINav.DONE:
			pawn.intents.move = Vector3.ZERO
			# No way on foot to another level: a ladder may be one.
			if _start_ladder_leg(goal):
				return 0
			_path_failed(now)
			return -1
		_path = path_nav.get_path(_path_id)
		_breaches = path_nav.call(&"get_breaches", _path_id) if breach_way and path_nav.has_method(&"get_breaches") \
				else PackedVector3Array()
		_bi = 0
		_plant_since = -INF
		if not _fails.is_empty() and _fails.size() >= TRAP_FAILS:
			print("[soldier] a way out after %.0f s trapped" % (now - _trapped_since))
		_fails.clear()
		_wp = 1 if _path.size() > 1 else 0
	var feet := pawn.feet()
	if _plant_step(feet, now):
		return 0
	while _wp < _path.size():
		var w: Vector3 = _path[_wp]
		# Level with it too: the far side of a drop is a step away across and a
		# storey down, and counting it reached from the top sent a soldier on
		# to "arrive" a floor above its goal (Docs/Collapse.md 4.3).
		# Reached, or passed: at a run it goes 0.75 m between one look and the
		# next, and a point it had run through was behind it, so it turned back,
		# ran through it again, and so on -- ten seconds on the spot in front of
		# whoever it was running from, and never "stuck" (2026-12-23).
		var near := feet
		if _walked_from != Vector3.INF and _walked_from.distance_to(feet) < WAYPOINT_STRIDE:
			near = Geometry3D.get_closest_point_to_segment(w, _walked_from, feet)
		if Gravity.flat(w - near, pawn.up).length() > WAYPOINT_REACHED \
				or absf(Gravity.height_of(w) - Gravity.height_of(feet)) > WAYPOINT_LEVEL:
			break
		_wp += 1
	_walked_from = feet
	if _wp >= _path.size() and _path.size() > 0 \
			and Gravity.flat(_path[_path.size() - 1] - feet, pawn.up).length() > 1.0:
		# The path is walked but the body is not there: it was put somewhere
		# else (placed, unstuck, shoved). A path from where it is now.
		_repath = true
		pawn.intents.move = Vector3.ZERO
		return 0
	if _wp >= _path.size() and absf(Gravity.height_of(goal) - Gravity.height_of(feet)) > LADDER_LEVEL \
			and _start_ladder_leg(goal):
		# Walked as far as the nav goes, a level short of the goal: up a ladder.
		pawn.intents.move = Vector3.ZERO
		return 0
	if _wp >= _path.size():
		pawn.intents.move = Vector3.ZERO
		stuck = 0
		_stuck_from = feet
		_stuck_at = now
		_want_move = Vector3.ZERO
		return 1
	var next: Vector3 = _path[_wp]
	var dir := Gravity.flat(next - feet, pawn.up)
	# The foot of a drop is often a step across from its top, and a body walked
	# to it stops with its centre over the point and its rim still on the ledge
	# -- stood there for good. Keep walking the way it came until it falls.
	if Gravity.height_of(next) < Gravity.height_of(feet) - WAYPOINT_LEVEL:
		var from: Vector3 = _path[_wp - 1] if _wp > 0 else feet
		var way := Gravity.flat(next - from, pawn.up)
		if way.length() < 0.01:
			way = dir
		if way.length() > 0.01:
			dir = way
	pawn.intents.move = dir.normalized() if dir.length() > 0.01 else Vector3.ZERO
	pawn.intents.run = run
	_want_move = pawn.intents.move
	if masked_move:
		_gate_masked()
		if mask_state == Masking.NONE:
			# Held is not stuck.
			_stuck_from = feet
			_stuck_at = now
			return 0
	# Going nowhere: something is in the way that was not when the path was made.
	if feet.distance_to(_stuck_from) > 0.4:
		_stuck_from = feet
		_stuck_at = now
		stuck = 0
	elif now - _stuck_at > STUCK_SECONDS:
		_repath = true
		stuck += 1
		_stuck_at = now
		if stuck >= MAX_STUCK:
			call_for_help()
		if stuck > MAX_STUCK:
			_unstick(next)
	return 0


## Pinned for good -- a corner the path swears it can pass, a collider that
## does not match the bricks: put the body on the nearest spot it fits, toward
## where it was going first. The last resort, and what every shooter does.
func _unstick(toward: Vector3) -> void:
	var feet := pawn.feet()
	var ahead := Gravity.flat(toward - feet, pawn.up)
	# Round the feet in the ground's plane there (the world's XZ off a planet).
	var tb := Gravity.tangent_basis(feet)
	var al := tb.inverse() * ahead if Gravity.planet != null else ahead
	var a0 := atan2(al.z, al.x) if ahead.length() > 0.01 else 0.0
	for r in [0.35, 0.6, 0.9, 1.3]:
		for k in 8:
			# Toward the goal first, then fanning out either side.
			@warning_ignore("integer_division")
			var turn := (k + 1) / 2 * (PI / 4.0) * (1.0 if k % 2 == 0 else -1.0)
			var a: float = a0 + turn
			var ring: Vector3 = Vector3(cos(a), 0.0, sin(a)) * r
			var p: Vector3 = _nav().snap(feet + (tb * ring if Gravity.planet != null else ring))
			if absf(Gravity.height_of(p) - Gravity.height_of(feet)) > 0.5 or not _nav().can_stand(p):
				continue
			if not body_fits(services.world3d, p, pawn.body.get_rid()):
				continue
			pawn.place(p)
			unsticks += 1
			stuck = 0
			_stuck_from = p
			_stuck_at = services.now()
			_repath = true
			return


## Does a standing body fit with its feet at `feet`, as physics sees it -- the
## capsule itself, against everything a pawn collides with? The bricks can say
## a spot is clear while a building's collision says it is not.
static func body_fits(space_world: World3D, feet: Vector3, skip: RID = RID()) -> bool:
	if space_world == null:
		return true
	var cap := CapsuleShape3D.new()
	cap.radius = Pawn.BODY_RADIUS
	cap.height = Pawn.BODY_HEIGHT
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = cap
	# A hair above the floor, and a hair thinner: touching is not overlapping.
	q.transform = Transform3D(Gravity.tangent_basis(feet), feet + Gravity.up_at(feet) * (Pawn.BODY_HEIGHT * 0.5 + 0.04))
	q.margin = -0.02
	q.collision_mask = Layers.PAWN_MASK
	if skip.is_valid():
		q.exclude = [skip] as Array[RID]
	return space_world.direct_space_state.intersect_shape(q, 1).is_empty()


## Stuck: shout for help (AI.md 6.5), and the side's soldiers in earshot who
## are not in a fight of their own come to it.
func call_for_help() -> void:
	var now := services.now()
	# A helper stuck on its way gives the errand up rather than calling in
	# turn: two stuck soldiers sending each other to help went nowhere at all.
	if help_point != Vector3.INF:
		help_point = Vector3.INF
		return
	if now - _called_help_at < HELP_EVERY:
		return
	_called_help_at = now
	services.say(pawn, "stuck", HELP_LINES[services.rng.randi() % HELP_LINES.size()],
			AIServices.SHOUT)
	for ally in allies():
		# Not one that needs help itself: stuck and calling, or cut off.
		if ally.trapped or now - ally._called_help_at < HELP_EVERY * 2.0:
			continue
		if ally.pawn.feet().distance_to(pawn.feet()) <= HELP_RANGE and ally.state in ["idle", "search"]:
			ally.help_point = pawn.feet()
			ally.help_until = now + 20.0


## A cover spot failed. Two strikes and it is out: one failure is often
## passing -- rubble underfoot that the next path gets over -- and a spot that
## was the only cover there is gets its second try.
func mark_bad_cover(p: Vector3) -> void:
	var now := services.now()
	for e in bad_cover:
		if (e[0] as Vector3).distance_to(p) < 1.0 and now <= float(e[1]):
			e[1] = now + BAD_COVER_SECONDS
			e[2] = int(e[2]) + 1
			return
	bad_cover.append([p, now + BAD_COVER_SECONDS, 1])


func is_bad_cover(p: Vector3) -> bool:
	var now := services.now()
	for i in range(bad_cover.size() - 1, -1, -1):
		if now > float(bad_cover[i][1]):
			bad_cover.remove_at(i)
		elif (bad_cover[i][0] as Vector3).distance_to(p) < 1.0 and int(bad_cover[i][2]) >= 2:
			return true
	return false


## The other living soldiers of its side.
func allies() -> Array[Soldier]:
	var out: Array[Soldier] = []
	for p in services.pawns:
		if not is_instance_valid(p) or p == pawn or p.team != team:
			continue
		var so := p.body.get_node_or_null(^"Soldier") as Soldier
		if so != null and not so.is_dead():
			out.append(so)
	return out


## A path request came back with no way. TRAP_FAILS of them inside TRAP_WINDOW
## and the soldier is TRAPPED (Docs/Collapse.md 4.3-4.4): cut off -- its stairs
## shot out, the only drop too far -- and it stops wandering. It holds where it
## is and fights from there (the tasks treat -1 as "stay"), and asks for a way
## out again every TRAP_RETRY seconds.
func _path_failed(now: float) -> void:
	# Failures running: each asked for within TRAP_WINDOW of the one before
	# failing. Measured from the asking, not the answer -- a far goal with no way
	# to it spends seconds of the nav's budget failing, and timed by the answers
	# three of those never fitted in the window: the soldier stood asking forever.
	if not _fails.is_empty() and _asked_at - _fails[_fails.size() - 1] > TRAP_WINDOW:
		_fails.clear()
	_fails.append(now)
	if _fails.size() >= TRAP_FAILS:
		if not trapped:
			_trapped_since = now
			# Cut off: say so, and whoever is near and free comes.
			call_for_help()
		trapped = true
		_trap_retry_at = now + TRAP_RETRY
		state = "trapped"


## Get low for `seconds`: the ground is about to be struck nearby (a lightning
## stroke's leader, Docs/Collapse.md 4.4).
func duck(seconds: float) -> void:
	_duck_until = maxf(_duck_until, services.now() + seconds)
	_ducking = true


## Make it the type `id` of `roster`: its facts for the casebook, its name over
## its head, its attack and role, its grenades, its size of body, its phases, and
## the best brain it may run. (Health and the gun are the spawner's: UnitCatalog.)
func set_type(id: String, roster: Roster) -> void:
	if roster == null or not roster.has(id):
		return
	type_id = id
	type_facts = roster.facts(id).duplicate()
	var d := roster.derived(id)
	set_name_tag(TypeKit.tag_text(d))
	role = str(d.get("role", "line"))
	grenades = int(d.get("grenades", GRENADES))
	explodes = (roster.recipe(id).get("mods", []) as Array).has("explodes")
	rodeo = (roster.recipe(id).get("mods", []) as Array).has("rodeo")
	phases = (d.get("phases", []) as Array).duplicate(true)
	_phase_i = 0
	_set_attack(str(d.get("attack", "shooter")))
	_set_tier_cap(str(d.get("tier", "smart")))
	set_size(str(roster.recipe(id).get("size", "person")), roster)


func _set_attack(kind: String) -> void:
	attack_kind = kind
	no_gun = kind == "melee" or kind == "bomber"
	if no_gun:
		fire_ok = false
		for c in pawn.eye.get_children():
			if c is GunInstance:
				(c as GunInstance).visible = false


## "smart", or the cheap tiers ("directed", "swarm"): capped, it is put on the
## directed tree now and the budget never promotes it.
func _set_tier_cap(tier_name: String) -> void:
	tier_cap = TypeKit.tier_cap(tier_name)
	if tier_cap == AgentTier.DIRECTED and tier_hsm != null:
		tier_hsm.demote()


## A body of another size (Roster's sizes): taller and wider, on that size's map.
func set_size(size: String, roster: Roster) -> void:
	body_size = size
	if size == "person" or size == "" or roster == null:
		return
	var sz: Dictionary = (roster.parts.get("sizes", {}) as Dictionary).get(size, {})
	if sz.is_empty():
		return
	var tall := float(sz.get("tall", Pawn.BODY_HEIGHT))
	var wide := float(sz.get("wide", Pawn.BODY_RADIUS * 2.0))
	var sy := tall / Pawn.BODY_HEIGHT
	var sx := wide / (Pawn.BODY_RADIUS * 2.0)
	pawn.resize(tall, wide * 0.5)
	for c in pawn.body.get_children():
		if c is MeshInstance3D:
			(c as MeshInstance3D).scale = Vector3(sx, sy, sx)
	nav = services.nav_for(size)
	melee_reach = MELEE_REACH * maxf(1.0, sx * 0.6)
	if name_tag != null:
		name_tag.position = Vector3.UP * (tall * 0.5 + TAG_ABOVE)


## At the next breach point of its path: stopped there, a charge planted for
## PLANT_SECONDS and blown (services.on_breach, the ordinary damage path), then on
## through the hole. True while it is planting.
func _plant_step(feet: Vector3, now: float) -> bool:
	if _bi >= _breaches.size():
		return false
	var b: Vector3 = _breaches[_bi]
	if Gravity.flat(b - feet, pawn.up).length() > 1.8 or absf(Gravity.height_of(b) - Gravity.height_of(feet)) > 1.5:
		return false
	var dir := Gravity.flat(b - feet, pawn.up)
	dir = dir.normalized() if dir.length() > 0.05 else -pawn.body.global_basis.z
	var at := Gravity.lift_to(b, Gravity.height_of(feet) + 1.0) + dir * 0.2
	# Bricks there still? Blown already, or never: on.
	if services.ai_world.line_clear(feet + pawn.up * 1.0, at + dir * 0.8):
		_bi += 1
		_plant_since = -INF
		return false
	pawn.intents.move = Vector3.ZERO
	state = "breaching"
	_stuck_from = feet
	_stuck_at = now
	if _plant_since == -INF:
		_plant_since = now
		services.say(pawn, "breach", "Breaching!")
	elif now - _plant_since >= PLANT_SECONDS:
		if services.on_breach.is_valid():
			services.on_breach.call(at, CHARGE_RADIUS)
		charges += 1
		_bi += 1
		_plant_since = -INF
		_repath = true
	return true


## The map this body walks.
func _nav():
	return nav if nav != null else services.ai_nav


## A bomber's fuse: lit once, it goes off FUSE seconds later wherever it has got to.
func light_fuse() -> void:
	if fuse_at < INF or is_dead():
		return
	fuse_at = services.now() + FUSE
	var lines := ["Tick, tick, tick!", "Here it comes!", "Boom!"]
	services.say(pawn, "bomber", lines[services.rng.randi() % lines.size()], AIServices.SHOUT)


func go_off() -> void:
	if _went_off:
		return
	_went_off = true
	fuse_at = INF
	blast_hits = Grenade.blast(services, pawn.feet(), pawn, BLAST_DAMAGE, BLAST_RADIUS, pawn)
	pawn.health.apply_impact(1e9, &"")


## The next phase, if its moment has come: the parts that change, the new name
## over its head, a shout, and the tactic decided again at once.
func _check_phase() -> void:
	if _phase_i >= phases.size() or is_dead():
		return
	var ph: Dictionary = phases[_phase_i]
	if not _phase_due(str(ph.get("when", ""))):
		return
	_phase_i += 1
	phase_changes += 1
	type_facts = (ph.get("facts", []) as Array).duplicate()
	role = str(ph.get("role", role))
	_set_attack(str(ph.get("attack", attack_kind)))
	_set_tier_cap(str(ph.get("tier", "smart")))
	set_name_tag(str(ph.get("tag", "")))
	for c in pawn.body.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).material_override is StandardMaterial3D:
			((c as MeshInstance3D).material_override as StandardMaterial3D).albedo_color = Color(1.0, 0.45, 0.1)
	var lines: Array = PHASE_LINES.get(attack_kind, PHASE_LINES["_"])
	services.say(pawn, "phase", lines[services.rng.randi() % lines.size()], AIServices.SHOUT)
	tactic_done = true
	tactic_at = -INF
	tactic_until = -INF
	phased.emit(_phase_i)


func _phase_due(when: String) -> bool:
	return TypeKit.phase_due(when, pawn.health, max_health, squad)


## It wore a layer of `type` and that layer is down.
func _layer_gone(type: StringName) -> bool:
	return TypeKit.layer_gone(pawn.health, type)


## The words over its head (they follow a phase): seen by anyone within
## TAG_RANGE with a clear line -- it is hidden by walls, as the body is.
func set_name_tag(text: String) -> void:
	if name_tag == null or not is_instance_valid(name_tag):
		name_tag = TypeKit.make_tag(pawn.body, text, team, pawn.stand_height * 0.5 + TAG_ABOVE)
	name_tag.text = text


## Where to run to, to end up `stand_off` metres short of `at` on this side:
## a spot a body can stand on (the target's own feet are not one).
func approach_point(at: Vector3, stand_off: float) -> Vector3:
	var nv = _nav()
	var feet := pawn.feet()
	var back := Gravity.flat(feet - at, pawn.up)
	var d := back.length()
	var p := at + (back / d) * minf(stand_off, d) if d > 0.01 else feet
	p = nv.snap(p)
	if nv.can_stand(p):
		return p
	var q: Vector3 = nv.snap(at)
	return q if nv.can_stand(q) else Vector3.INF


## May it throw a grenade at `at` now: one left, not too soon after the last,
## in range, and no friend (nor itself) where it would land.
func can_throw_at(at: Vector3) -> bool:
	if grenades <= 0 or services.now() < grenade_ready_at or is_dead():
		return false
	var feet := pawn.feet()
	var d := Gravity.flat(at - feet, pawn.up).length()
	if d < THROW_RANGE[0] or d > THROW_RANGE[1]:
		return false
	for ally in allies():
		if ally.pawn.feet().distance_to(at) < Grenade.RADIUS + 1.0:
			return false
	return true


## Throw one at `at` (Grenade), shouting it. False when it may not.
func throw_grenade(at: Vector3) -> bool:
	if not can_throw_at(at):
		return false
	grenades -= 1
	grenade_ready_at = services.now() + GRENADE_GAP
	var g := Grenade.throw(services, pawn, eye_pos() + pawn.up * 0.2, at, pawn.get_parent())
	thrown.append(g)
	var lines := ["Grenade!", "Frag out!", "Fire in the hole!"]
	services.say(pawn, "grenade", lines[services.rng.randi() % lines.size()])
	return true


## Hit `target` if it is in reach and the last blow was long enough ago.
func melee(target: Pawn) -> bool:
	var now := services.now()
	if now < melee_ready_at or target == null or target.health == null or target.health.is_dead():
		return false
	if MechLayers.of(target.body) != null:
		return false   # a fist does nothing to a mech
	var f := pawn.feet()
	var t := target.feet()
	if Gravity.flat(t - f, pawn.up).length() > melee_reach or absf(Gravity.height_of(t) - Gravity.height_of(f)) > 1.2:
		return false
	melee_ready_at = now + MELEE_GAP
	var before := target.health.total_current()
	target.health.apply_impact(MELEE_DAMAGE, &"")
	# Counted as damage dealt, as a round that lands is (DecisionJudge).
	dealt += before - target.health.total_current()
	melee_hits += 1
	services.noise(f, 15.0, pawn)
	return true


func stop() -> void:
	pawn.intents.move = Vector3.ZERO
	pawn.intents.run = false
	# Standing still on purpose is not being stuck. The count only ever reset
	# on moving again, so a soldier that stopped to hide stayed "stuck" as
	# long as it hid, and the judge said so.
	stuck = 0
	_stuck_from = pawn.feet()
	_stuck_at = services.now()
	_want_move = Vector3.ZERO


## Point the head at something, when there is nothing in sight to aim at.
func look_at_point(p: Vector3) -> void:
	if _aim_target != null:
		return
	var to := p - eye_pos()
	var la := pawn.look_angles_to(to)
	pawn.intents.look_yaw = la.x
	pawn.intents.look_pitch = clampf(la.y, -0.6, 0.6)


func _on_nav_changed(box: AABB) -> void:
	for i in range(_wp, _path.size()):
		if box.grow(0.5).has_point(_path[i] + Gravity.up_at(_path[i]) * 0.5):
			_repath = true
			return


func _on_died() -> void:
	_dead = true
	fire_ok = false
	chase_goal = Vector3.INF
	fuse_at = INF
	if explodes and not _went_off:
		_went_off = true
		blast_hits = Grenade.blast(services, pawn.feet(), pawn, DEATH_BLAST[0], DEATH_BLAST[1], pawn)
	if services.judge != null:
		services.judge.close(self, "died")
	knowledge().forget_seer(self)
	# Somebody near says so.
	for ally in allies():
		if ally.pawn.feet().distance_to(pawn.feet()) < 25.0:
			services.say(ally.pawn, "man_down", ["Man down!", "We lost one!", "Man down, man down!"][
					services.rng.randi() % 3], AIServices.SHOUT)
			break
	masked_move = false
	suppress_point = Vector3.INF
	pawn.intents.clear()
	pawn.intents.fire = false
	state = "dead"
	knowledge().forget_seer(self)


static func _greybox(p: Pawn, p_team: int) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.75, 0.25, 0.2) if p_team != 0 else Color(0.25, 0.45, 0.8)
	var body := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = Pawn.BODY_RADIUS
	cap.height = Pawn.BODY_HEIGHT
	body.mesh = cap
	body.material_override = mat
	p.body.add_child(body)
