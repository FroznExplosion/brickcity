class_name DefenseGhosts
extends Node
## The defense scene's enemies (Docs/Defense.md 7): BoomerBorder's ghosts
## (scripts/ghosts/) possessing bricks.
##
## A ghost comes in INSIDE a brick -- the brick is its shell (the HealthPool's
## object layer), the ghost its core (the ectoplasm layer). Kinetic damage (the
## blaster, the cannon, the player's gun) breaks the brick and lets the spirit out;
## it can never hurt the spirit. Plasma (the Trapper's beam) only chips the brick
## (Docs/HauntRun.md 8.1); it burns the spirit once the brick is broken, and
## boxes what it wears down. So the two halves
## of the roster each need the other -- BoomerBorder's Breakers and Trappers
## (Docs/Ghosts/DEFENSE_LANES_SPEC.md there) -- and they pay two purses: a broken
## brick pays BRICKS (scrap), a spirit put down pays PLASMA.
##
## Walls and wards split the same way, by the lane agent's channel: a possessed
## brick is an OBJECT, which a brick wall stops and a spirit walks through; a free
## spirit is a SPIRIT, which a plasma ward stops and a brick rolls through.
##
## Everything here is wiring behind the module's seams, as in BoomerBorder's own
## defense bed (test/td_test.gd there): the wave director's factory and configure,
## the behaviour's targets and damage sink, the separator, and the Trapper's beam.

## A brick broke and its ghost is out: pays bricks. `at` is where it was.
signal shell_broken(at: Vector3, weight: PossessablePropData.Weight)
## A ghost is gone for good: burnt out (captured false) or boxed by a trapper.
signal ghost_down(at: Vector3, captured: bool)

const CH_OBJECT := &"object"
const CH_SPIRIT := &"spirit"
## What a wave may ask for. `spirit` is a ghost wearing nothing: a brick wall and a
## blaster are nothing to it.
const KINDS := [&"melee", &"thrower", &"exploder", &"spirit"]

## The Trapper's beam (BoomerBorder's Vacuum Node numbers): it thins a wave, it
## does not clear it.
const TRAPPER_DPS := 130.0
const TRAPPER_RANGE := 9.0
## Plasma's colour, the player's beam and the trappers' alike.
const BEAM_COLOR := Color(0.72, 0.5, 1.0)

## The scene's: who and where.
var field: TDField
## The player's body -- what a ghost may step off its lane to hit.
var player: Node3D
## `func(amount: float) -> float`: a ghost's hit on the player.
var hurt_player: Callable

var ghosts: Array[BaseGhost] = []
var matrix: EffectivenessMatrix
## The plasma: the energy element, tuned to the ghost's ectoplasm layer.
var plasma: Element
var props: GhostPropPool
var separator: BodySeparator
var rng := RandomNumberGenerator.new()

var spawned := 0
var shells_broken := 0
var burnt := 0
var boxed := 0

var _trappers: Array[Node3D] = []


func _ready() -> void:
	rng.seed = 0x6057
	matrix = EffectivenessMatrix.new()
	matrix.table = {&"energy": {&"ectoplasm": 1.6, &"object": 0.25}}
	plasma = Element.new()
	plasma.id = &"energy"
	plasma.display_name = "Plasma"
	plasma.color = DefenseLooks.as_brick(DefenseLooks.VIOLET)
	plasma.tuned_layer_type = BaseGhost.ECTOPLASM_LAYER
	props = _brick_props()
	separator = BodySeparator.new()
	separator.name = "Separator"
	separator.bodies = func() -> Array: return ghosts
	# Only what stops every ghost pushes them: walls and wards hold one kind each,
	# and the other kind walks through them.
	separator.obstacles = func() -> Array:
		return targets().filter(func(t: Node) -> bool:
			return not (t is TDBlocker) or (t as TDBlocker).stops.is_empty())
	add_child(separator)


## The bricks a ghost may possess: the game's own shapes, in filament colours.
## Light ones for the throwers' swirl, a 2x4 for the walkers, a big stack for the
## heavies, and a round brick only the exploders wear (the shape is the tell).
func _brick_props() -> GhostPropPool:
	var pool := GhostPropPool.new()
	pool.props = [
		_prop(&"brick_2x2", "2x2 brick", PossessablePropData.Weight.LIGHT,
				DefenseLooks.brick_mesh(Vector2i(2, 2), 3, DefenseLooks.YELLOW)),
		_prop(&"brick_1x2", "1x2 brick", PossessablePropData.Weight.LIGHT,
				DefenseLooks.brick_mesh(Vector2i(1, 2), 3, DefenseLooks.GREEN)),
		_prop(&"brick_2x4", "2x4 brick", PossessablePropData.Weight.MEDIUM,
				DefenseLooks.brick_mesh(Vector2i(2, 4), 3, DefenseLooks.RED)),
		_prop(&"brick_2x4_blue", "2x4 brick", PossessablePropData.Weight.MEDIUM,
				DefenseLooks.brick_mesh(Vector2i(2, 4), 3, DefenseLooks.BLUE)),
		_prop(&"brick_big", "4x4 tall brick", PossessablePropData.Weight.HEAVY,
				DefenseLooks.brick_mesh(Vector2i(4, 4), 9, DefenseLooks.DARK)),
		_prop(&"brick_round", "round brick", PossessablePropData.Weight.MEDIUM,
				DefenseLooks.brick_mesh(Vector2i(3, 3), 6, DefenseLooks.ORANGE, true),
				[&"exploder"] as Array[StringName]),
	]
	return pool


func _prop(id: StringName, label: String, w: PossessablePropData.Weight, m: Mesh,
		only: Array[StringName] = [] as Array[StringName]) -> PossessablePropData:
	var p := PossessablePropData.new()
	p.prop_id = id
	p.display_name = label
	p.weight = w
	p.mesh = m
	p.allowed_ghost_types = only
	return p


# --------------------------------------------------------------------------- waves

## The wave director's factory: one ghost, in a brick unless the wave asked for a
## free spirit. A group's `elite_chance` makes specials -- they cannot be burnt
## out, only boxed by a trapper.
##
## `weight` (a PossessablePropData.Weight, -1 = the archetype's own pick) and
## `special` let a caller that bought a heavy or a special get one (the haunt
## stands' budget director, Docs/HauntRun.md 13.3).
func make(group: SpawnGroup, entry: SpawnEntry, weight := -1, special := false) -> Node3D:
	var g := BaseGhost.new()
	g.matrix = matrix
	g.collision_layer = Layers.PAWN     # the player's gun hits it, the player walks through
	g.collision_mask = 0
	spawned += 1
	var kind: StringName = entry.kind if entry != null else &""
	if kind == &"":
		kind = group.roll_kind(rng) if group != null else &"melee"
	if kind == &"spirit":
		g.archetype = BaseGhost.Archetype.THROWER if rng.randf() < 0.35 else BaseGhost.Archetype.MELEE
		g.configure_naked()
		return g
	var archetype := BaseGhost.Archetype.MELEE
	match kind:
		&"thrower":
			archetype = BaseGhost.Archetype.THROWER
		&"exploder":
			archetype = BaseGhost.Archetype.EXPLODER
	if (special or (group != null and group.elite_chance > 0.0 and group.roll_elite(rng))) \
			and archetype != BaseGhost.Archetype.EXPLODER:
		g.ghost_class = BaseGhost.GhostClass.SPECIAL
	g.archetype = archetype
	var prop: PossessablePropData = null
	if weight >= 0:
		var of_weight := props.candidates_of_weight(BaseGhost.archetype_name(archetype), weight)
		if of_weight.is_empty():
			of_weight = props.candidates_of_weight(&"common", weight)
		if not of_weight.is_empty():
			prop = of_weight[rng.randi_range(0, of_weight.size() - 1)]
	if prop == null:
		prop = props.pick_for(rng, archetype)
	if prop == null:
		g.free()
		return null
	g.configure(prop)
	return g


## The wave director's configure: the agent's numbers, the channel walls read, the
## behaviour, and the scene's tallies.
func configure(body: Node3D, agent: LaneAgent, _group: SpawnGroup) -> void:
	var g := body as BaseGhost
	if g == null:
		return
	agent.speed = rng.randf_range(1.6, 2.4)
	# The behaviour swings at what holds it as well (GhostBehavior.attack_damage,
	# set with it in _attach_behavior): the two together about a zombie's 15 a second.
	agent.attack_damage = 7.0
	agent.attack_interval = 0.9
	agent.element_id = &"object"
	agent.separation_radius = g.body_radius() * 2.2
	agent.separation_strength = 1.8
	# While a beam or a box has hold of it, the lane lets go of it.
	agent.suspend_when = func() -> bool: return g.is_held()
	agent.channel = CH_SPIRIT if g.is_exposed() else CH_OBJECT
	g.exposed.connect(func(at: Vector3) -> void:
		if is_instance_valid(agent):
			agent.channel = CH_SPIRIT
		shells_broken += 1
		shell_broken.emit(at, g.prop.weight if g.prop != null else PossessablePropData.Weight.MEDIUM))
	g.banished.connect(func(at: Vector3) -> void:
		burnt += 1
		ghost_down.emit(at, false))
	g.captured.connect(func(at: Vector3) -> void:
		boxed += 1
		ghost_down.emit(at, true))
	_attach_behavior(g)
	ghosts.append(g)


func _attach_behavior(g: BaseGhost) -> void:
	var b: GhostBehavior
	if g.is_special():
		var s := SpecialBehavior.new()
		var kinds := [SpecialBehavior.Kind.HANGMAN, SpecialBehavior.Kind.WARDEN,
				SpecialBehavior.Kind.SCREAMER, SpecialBehavior.Kind.MIRE]
		s.kind = kinds[rng.randi() % kinds.size()]
		s.disable_sink = _silence
		b = s
	else:
		b = GhostBehavior.new()
	b.name = "GhostBehavior"
	b.ghost = g
	b.mode = GhostBehavior.Mode.DEFENSE
	b.player = player
	b.target_source = targets_for.bind(g)
	b.damage_sink = _ghost_damage
	b.rng = rng
	b.attack_damage = 8.0
	g.add_child(b)


## What a ghost may attack and must queue against: every standing blocker, tower
## and the core.
func targets() -> Array:
	var out: Array = []
	if field == null:
		return out
	for b in field.blockers():
		if is_instance_valid(b) and not b.is_destroyed():
			out.append(b)
	for o in field.objectives():
		if is_instance_valid(o) and not o.is_destroyed():
			out.append(o)
	return out


## What `g` may attack: what can hold it -- a brick wall or a blaster holds a
## possessed brick, a ward or a trapper a spirit -- and the core. What cannot hold
## it is scenery to it: a spirit walks through a brick wall without a swing at it
## (BoomerBorder's rule; its behaviour asks only "is it on my lane").
func targets_for(g: BaseGhost) -> Array:
	if not is_instance_valid(g):
		return []
	var ch := CH_SPIRIT if g.is_exposed() else CH_OBJECT
	return targets().filter(func(t: Node) -> bool:
		var b := t as TDBlocker
		return b == null or b.stops.is_empty() or b.stops.has(ch))


func _ghost_damage(target: Node, amount: float, element: StringName) -> float:
	if target == player:
		return float(hurt_player.call(amount)) if hurt_player.is_valid() else 0.0
	if target != null and target.has_method("hit"):
		return float(target.hit(amount, self, element))
	return 0.0


## A Screamer silences a tower for a while.
func _silence(target: Node, seconds: float) -> void:
	var t := target as TDTurret
	if t == null or not is_instance_valid(t) or not t.is_processing():
		return
	t.set_process(false)
	get_tree().create_timer(seconds).timeout.connect(func() -> void:
		if is_instance_valid(t):
			t.set_process(true))


## A kinetic hit on whatever a tower or the player struck: through the game's own
## DamageSystem, which hands a ghost its own rules (BaseGhost.take_packet) -- so a
## brick shell takes it and a spirit does not. Returns what it took.
func kinetic(body: Node3D, amount: float) -> float:
	var g := body as BaseGhost
	if g == null or not is_instance_valid(g) or g.pool == null or g.pool.is_dead():
		return 0.0
	var before := g.pool.total_current()
	var packet := DamagePacket.new()
	packet.amount = amount
	DamageSystem.resolve(packet, g)
	if is_instance_valid(g):
		g.react_to_hit(Vector3.UP, 0.35)
		return maxf(before - g.pool.total_current(), 0.0)
	return before


# --------------------------------------------------------------------------- trappers

## Make `node` a Plasma Trapper: BoomerBorder's VacuumBeam (the same beam a player
## would carry) burning and hauling from its `head`, and an AnchorTrap at its foot
## boxing what the beam wears down. Specials are only ever boxed.
func arm_trapper(node: TDBlocker, head: Node3D) -> void:
	var b := VacuumBeam.new()
	b.name = "VacuumBeam"
	b.aim_source = head
	b.muzzle = head
	b.element = plasma
	b.damage_per_second = TRAPPER_DPS
	b.max_range = TRAPPER_RANGE
	b.hold_anchor = node
	b.hold_distance = 1.6
	b.hold_height = 1.2
	# A machine cannot read a lunge to pull against, but it does not tire either.
	b.base_counter = 0.55
	b.beam_color = BEAM_COLOR
	node.add_child(b)
	b.set_ghost_source(func() -> Array: return ghosts)
	var trap := AnchorTrap.new()
	trap.name = "AnchorTrap"
	trap.capacity = 0
	trap.arm_duration = 14.0
	trap.recharge_time = 7.0
	trap.field_radius = 2.4
	trap.field_height = 4.0
	node.add_child(trap)
	trap.set_ghost_source(func() -> Array: return ghosts)
	# A special is only worth hauling while the box can take it.
	b.can_target = func(g: BaseGhost) -> bool: return not (g.is_special() and not trap.is_open())
	node.set_meta(&"beam", b)
	node.set_meta(&"head", head)
	node.set_meta(&"trap", trap)
	_land_trap.call_deferred(node, trap)
	_trappers.append(node)


## The builder positions a tower after it is made: the box opens where it ended up.
func _land_trap(node: Node3D, trap: AnchorTrap) -> void:
	if is_instance_valid(node) and is_instance_valid(trap):
		trap.land_at(node.global_position, Vector3.UP)


func trappers() -> Array[Node3D]:
	return _trappers


func _process(_delta: float) -> void:
	var i := ghosts.size() - 1
	while i >= 0:
		if not is_instance_valid(ghosts[i]) or ghosts[i].phase == BaseGhost.Phase.GONE:
			ghosts.remove_at(i)
		i -= 1
	_drive_trappers()


## Each trapper's head turns to the nearest ghost in reach and its beam does the
## rest: the beam owns lock-on, drain, the tug of war and the stream.
func _drive_trappers() -> void:
	var i := _trappers.size() - 1
	while i >= 0:
		var node := _trappers[i]
		if not is_instance_valid(node):
			_trappers.remove_at(i)
			i -= 1
			continue
		var b := node.get_meta(&"beam") as VacuumBeam
		var head := node.get_meta(&"head") as Node3D
		if is_instance_valid(b) and is_instance_valid(head):
			var target := _nearest(head.global_position, b.max_range)
			if target == null:
				b.set_active(false)
			else:
				var at := target.aim_center()
				if head.global_position.distance_to(at) > 0.15 \
						and absf((at - head.global_position).normalized().dot(Vector3.UP)) < 0.99:
					head.look_at(at, Vector3.UP)
				b.set_active(true)
		i -= 1


func _nearest(from: Vector3, range_m: float) -> BaseGhost:
	var best: BaseGhost = null
	var best_d := range_m * range_m
	for g in ghosts:
		if not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE:
			continue
		var d := g.aim_center().distance_squared_to(from)
		if d <= best_d:
			best_d = d
			best = g
	return best
