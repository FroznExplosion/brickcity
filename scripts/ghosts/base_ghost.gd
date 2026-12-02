## base_ghost.gd
## One common ghost. Spawns already hiding inside a prop; shoot the prop apart and the
## ghost comes out.
##
## ONE scene for every common ghost in the game. What it looks like and how it moves
## comes from a [PossessablePropData] read at spawn, so a new enemy is a .tres, not a
## prefab (GDD §7 "a generic BaseGhost scene queries these resources dynamically").
##
## ─── The shell and the ghost are two health layers, not two entities ──────────────
##
## The GDD's core combat rule is "kinetic weapons shatter objects and strip armor;
## energy packs burn the ghost itself". That is not a new system — it is the layered
## [HealthPool] that already exists:
##
##     layer 0  "object"     <- kinetic damage lands here (the possessed prop)
##     layer 1  "ectoplasm"  <- the vital layer (the ghost), what energy bypasses to
##
## So a shotgun chews the prop while a beam reaches past it to the thing inside, with no
## special-casing anywhere: `DamageSystem` already routes by `element_ratio`, and an
## energy element tuned to `ectoplasm` already bypasses via `apply_to_layer_type`
## (SPEC Amendment A.2). Depleting layer 0 is the moment of exposure; depleting the
## vital layer is the kill.
##
## Capture is the OTHER way this ends, and it is not a death: [AnchorTrap] calls
## `capture_into()`, which retires the ghost without ever touching the health pool. A
## banished ghost lost its vital layer; a captured one is in the box, still full of
## whatever ectoplasm it had left.
class_name BaseGhost
extends StaticBody3D

## The prop broke and the ghost is out. `at` is where the shell was.
signal exposed(at: Vector3)
## A BROOD's shell burned through another quarter and something got out early. `opened` is how
## many cracks have been made so far, so a listener can spawn exactly one per crack.
signal shell_cracked(opened: int)
## The ghost itself is gone (vital layer depleted).
signal banished(at: Vector3)
## Contained by a trap. NOT a death — the pool was never emptied.
signal captured(at: Vector3)
## Walked its lane all the way to an objective (the Ecto-Rig). `node` is the LaneGraph
## node index it reached. Whatever it does on arrival is the objective's business, not
## the ghost's.

enum Phase {
	POSSESSED,   ## hiding inside the prop; kinetic damage strips the shell
	EXPOSED,     ## shell broken, raw spirit form, no armour left
	GONE,
}

## Commons and specials end differently, and that difference is the whole reason the
## vacuum beam has two behaviours:
##   COMMON  — drain it to zero and it bursts. Disposable, no capture, no ceremony.
##   SPECIAL — cannot be drained to death. It bottoms out at `subdue_floor` and stays
##             alive to be wrangled into a trap. Draining it is how you WEAKEN it, not
##             how you kill it.
enum GhostClass { COMMON, SPECIAL }

## The three common ghosts (GDD §4 "Common Ghosts"). CLASS says how one ends; ARCHETYPE says
## how it fights, and the two are independent — a special is a special because of its health
## and its capture rules, not because of what it does with them.
##
## What lives HERE is only the part the body has to know: which silhouette to build and how
## fast it moves. The actual fighting is [GhostBehavior], a child component, for the same
## reason lane walking is [LaneAgent] — a ghost that is being shot, shattered, drained and
## hauled has enough to do without also owning a combat state machine.
##
##   MELEE    a medium prop that closes and hits things.
##   THROWER  a swirling ball of small clutter that keeps its distance and pelts you
##            (GDD's "Swarm / Poltergeist Clutter").
##   EXPLODER a medium cylinder that charges and detonates — and detonates anyway if you
##            break its shell, so shooting it is a decision about WHERE it goes off.
##   BROOD    a medium prop packed with the others. Break it and the things inside come out —
##            several ordinary commons at once, so one shot turns one target into a crowd.
enum Archetype { MELEE, THROWER, EXPLODER, BROOD }

const OBJECT_LAYER := &"object"
const ECTOPLASM_LAYER := &"ectoplasm"
## DamageSystem tags damage carrying no element with an empty element id, so this is the
## matrix row that describes plain bullets.
const KINETIC_ID := &""
## Element a ghost uses to damage ITSELF ([method break_shell], [method banish]).
##
## It needs its own row because both of those have to land exactly as asked, and every other
## element is scaled by the project's table — kinetic in particular is pinned to 0x against
## ectoplasm below, so an exploder spending its own spirit with a plain kinetic amount would
## silently do nothing at all. Pinned to 1.0 against both layers in [method _ghost_matrix],
## which also means no weapon can ever be given this element and bypass the table.
const SELF_ID := &"self"
## Energy rounds from a kinetic gun — the mid-campaign unlock. A distinct element from the
## dedicated `energy` weapon so the two can be tuned apart: rounds vaporise commons and SOFTEN
## specials (see [member source_floors]), the weapon is what actually subdues one.
const ENERGY_ROUND_ID := &"energy_round"


## Plasma (`energy`, the beam and the trapper) on a possessed object, when the project's
## matrix names no rate: a fraction of kinetic. While a ghost is possessed every element lands on
## the object, and on the spirit only once the object is broken (Docs/HauntRun.md 8.1, decided
## 2026-12-01). Kinetic never touches the spirit. Plasma bullets are [constant ENERGY_ROUND_ID]:
## full damage to the object, and the common inside burns as it breaks (the vaporise rule).
const PLASMA_ON_OBJECT := 0.25

## Elements that burn a spirit rather than merely breaking its furniture. Anything in here kills
## the common inside the moment the shell comes off — the QoL rule that ends the double-tap.
const ECTO_BURNING := [&"energy", ENERGY_ROUND_ID]

## One derived matrix per source matrix, shared by every ghost using it.
static var _matrix_cache: Dictionary = {}

@export var prop: PossessablePropData
@export var ghost_type: StringName = &"common"
@export var ghost_class: GhostClass = GhostClass.COMMON
## Which of the three common ghosts this is. Drives the silhouette here and the behaviour in
## [GhostBehavior]; left alone, [member ghost_type] is derived from it at spawn so
## [member PossessablePropData.allowed_ghost_types] filters the roster with no extra wiring.
@export var archetype: Archetype = Archetype.MELEE
## Health of the ghost itself, behind the shell. 0 = derive from [member ghost_class].
@export var ghost_hp: float = 0.0

## Fling shards of the prop's mesh when its shell breaks. Off when the prop is a real brick
## build that comes apart into its own bricks (WornBuild, Docs/HauntRun.md 2).
@export var fling_debris: bool = true

@export_group("Class balance")
## Ectoplasm of a COMMON. Clutter: half a second of beam and it pops.
@export var common_ghost_hp: float = 50.0
## Ectoplasm of a SPECIAL. It cannot be drained to death — this is how long it takes to
## wrestle it down to `subdue_floor` and get it into a trap.
@export var special_ghost_hp: float = 500.0
## What a SPECIAL does to the prop it is wearing.
##
## The whole difference between "smash the clutter" and "there is something serious in
## that vending machine" is how long the furniture lasts. A common's shell comes apart in
## well under a second; a possessed special's takes several, and that pause IS the tell.
@export var special_shell_multiplier: float = 8.0
## Ecto-Juice this ghost pays when contained ([EctoLedger]). 0 = derive from its class.
@export var ecto_value: float = 0.0
## Shared matrix so the element-vs-layer table is the project's, not this scene's.
@export var matrix: EffectivenessMatrix

@export_group("Wrangling (specials)")
## How hard a tethered ghost lunges AWAY from whatever is pulling it, at full fight.
##
## The struggle is a steady direction held for [member struggle_interval], not a per-frame
## wobble, precisely so the player can READ it and pull back against it. A ghost that
## twitched randomly every frame gave nothing to counter — it just looked like jitter.
@export var struggle_speed: float = 3.6
## Seconds a lunge holds before the ghost tries a new direction. Long enough to react to.
@export var struggle_interval: float = 0.85
## How far off "straight away from the puller" a lunge may swing. It is a ghost digging its
## heels in, not a ghost picking a random compass bearing — the lunge is always broadly
## AGAINST the beam, which is what makes countering it a readable act rather than a guess.
@export_range(0.0, 180.0, 5.0) var struggle_swing_degrees: float = 75.0
## Upward component blended into the lunge. Small: hauling for the ceiling is a flourish,
## not the whole struggle. A direction picked without reference to the puller read as the
## ghost simply floating straight up, which is nobody's idea of a fight.
@export_range(0.0, 1.0, 0.05) var struggle_rise: float = 0.3
## Extra hauling speed when the player is perfectly countering the lunge. The tug of war:
## match its pull and it comes in fast; let it lead and it drags you around.
@export var counter_pull_bonus: float = 2.4
## Floor the beam cannot drain a SPECIAL past. Keeps it alive and maximally draggable
## instead of killing the thing you were supposed to catch.
@export_range(0.0, 0.9, 0.01) var subdue_floor: float = 0.12
## Per-element overrides of [member subdue_floor] — see [method floor_for]. The one that matters:
## energy ROUNDS stop at 40%, so a gun softens a special and the dedicated energy weapon is still
## the only thing that can wrestle one down to the box.
@export var source_floors: Dictionary = {ENERGY_ROUND_ID: 0.4}
## How much the beam can shift a special at FULL health. Low on purpose — a fresh
## special should feel like it is fighting the beam and winning.
@export var pull_authority_min: float = 0.12
## Floor on a COMMON's grip. A common still fights, but it was never meant to be the wall a
## special is: at full health it drags noticeably, and a few seconds of beam wins.
@export var common_pull_authority_min: float = 0.45
## Metres per second the beam drags a fully subdued ghost.
@export var pull_speed: float = 6.0

@export_group("Thrower cluster")
## How many copies of the prop swirl in the ball. The THROWER is not one possessed object,
## it is a poltergeist wearing a dozen of them at once (GDD §4), so its prop is instanced
## rather than placed — one small prop resource becomes the whole silhouette.
@export var cluster_count: int = 9
## Radius of the swirling ball, in metres.
@export var cluster_radius: float = 0.42
## Each piece is drawn smaller than the prop's own scale, so a ball of nine cans reads as a
## ball of clutter rather than nine full-size cans in a heap.
@export var cluster_piece_scale: float = 0.6
## Radians/second the ball churns. Two axes at different rates, so it swirls rather than
## spinning like a wheel.
@export var cluster_swirl: float = 1.6

@export_group("Movement")
## Metres/second along its lane. 0 = derive: a possessed prop moves at its WEIGHT (a
## fridge lumbers, a soda can scurries) and a naked spirit drifts at its own pace.
@export var move_speed: float = 0.0

var phase: Phase = Phase.POSSESSED

var pool: HealthPool
var status: StatusManager
var entity_time: EntityTime

var _prop_visual: Node3D
var _ghost_visual: Node3D
var _shape: CollisionShape3D
## The individual props orbiting inside a THROWER's ball. Empty for every other archetype.
var _cluster: Array[Node3D] = []
## Layer indices, because a NAKED ghost has no object layer and everything that reads a
## bar by number would be off by one. -1 = this ghost has no shell and never had one.
var _shell_index: int = 0
var _ecto_index: int = 1

# Procedural motion (GDD §7): no animation tracks, just maths over the prop transform.

var _struggle_dir: Vector3 = Vector3.FORWARD
var _struggle_yaw: float = 0.0
var _struggle_t: float = 0.0
var _struggle_rng := RandomNumberGenerator.new()

var _phase_offset: float = 0.0     # desynchronises a crowd of the same prop
var _t: float = 0.0
var _base_y: float = 0.0
var _tethered: bool = false
## Playing dead: no hover, no bob, no wobble. See [method set_dormant].
var _dormant: bool = false
## The ONE containment field allowed to haul this spirit. See [method claim_pull].
var _puller: Object = null
var _puller_range: float = INF
## What last damaged the SHELL. The vaporise rule and the brood's cracks both key off it.
var _last_shell_element: StringName = &""
var _cracks: int = 0
## Everything that currently has a grip on this body, keyed by holder instance id. A SET,
## not a flag — see [method set_hold].
var _holders: Dictionary = {}
## Hit reaction. A shot should visibly knock the prop, then settle — that is a spring,
## and it is the same [Spring3] the player rig and titan camera use.
var _hit_kick: Spring3
var _hit_spin: Spring3


func _ready() -> void:
	add_to_group(&"enemy")           # EffectDispatch / gun targeting find enemies here
	# One id, two consumers: the prop pool filters on it and anything looking for "all the
	# throwers" reads the group. Only derived while it is still the default, so a level that
	# deliberately named a ghost keeps its name.
	if ghost_type == &"common":
		ghost_type = archetype_id()
	add_to_group(archetype_id())
	_phase_offset = randf() * TAU
	_hit_kick = Spring3.new(7.0, 0.35)
	_hit_spin = Spring3.new(6.0, 0.4)
	_base_y = position.y

	_build_health()
	_build_visuals()
	_build_shape()
	_apply_phase_visuals()
	# Pose it once before anyone can look at it. Everything that says "where is this ghost" —
	# the collider, `aim_span()`, `cluster_origin()` — is derived from the ANIMATED visual, and
	# until the first `_process` all of that reads the node origin instead: a prop that hovers
	# is drawn a metre up while its hitbox is still on the floor. Harmless in a slow room,
	# wrong for anything spawned into fire, and it made the throw origin of a fresh thrower
	# come out at its feet.
	if phase == Phase.POSSESSED:
		_animate_prop()
	else:
		_animate_ghost()


## Spawn-time configuration. Call BEFORE add_child so _ready() sees the prop, exactly
## like SwarmCore.configure (§1.2) — same reason, same failure mode if you don't.
##
## `p_prop` of null spawns a NAKED ghost: an outbreak-wave spirit that phases in through
## a wall with no object to hide in. Not a special case downstream — it is simply a ghost
## whose pool has no object layer, so it starts EXPOSED and stays that way.
func configure(p_prop: PossessablePropData, p_ghost_type: StringName = &"common") -> void:
	prop = p_prop
	ghost_type = p_ghost_type


## Spawn a raw spirit with no prop (GDD2 §4). Same call-before-add_child rule.
func configure_naked(p_ghost_type: StringName = &"common") -> void:
	configure(null, p_ghost_type)


## Archetype as the id used for prop allow-lists and node groups.
func archetype_id() -> StringName:
	return archetype_name(archetype)


static func archetype_name(a: Archetype) -> StringName:
	match a:
		Archetype.THROWER: return &"thrower"
		Archetype.EXPLODER: return &"exploder"
		Archetype.BROOD: return &"brood"
		_: return &"melee"


## The prop weight each archetype wants to be wearing.
##
## Not a hard filter — a district with no medium props still has to be able to spawn a melee
## ghost — but it is what makes the three read as different things across a room before the
## player has seen any of them attack:
##   MELEE     medium. A crate-sized thing walking at you.
##   THROWER   light. Small clutter, and there are nine of them in the ball.
##   EXPLODER  medium, and the beds give it a CYLINDER — same mass as a melee ghost, obviously
##             not the same shape, which is the only warning you get before it detonates.
static func preferred_weight(a: Archetype) -> PossessablePropData.Weight:
	match a:
		Archetype.THROWER: return PossessablePropData.Weight.LIGHT
		_: return PossessablePropData.Weight.MEDIUM


func is_thrower() -> bool:
	return archetype == Archetype.THROWER


func is_exploder() -> bool:
	return archetype == Archetype.EXPLODER


# --------------------------------------------------------------------------- build

## The project's matrix plus ONE ghost rule: kinetic does nothing to ectoplasm.
##
## Once the shell is off, the thing standing there is not a physical object any more —
## shooting a free spirit should do exactly nothing, and the vacuum is the only tool that
## touches it. Expressed as a matrix row rather than an `if` in the damage path because
## that is what the matrix is for, and it means the rule holds for EVERY damage source
## (guns, DoTs, splash, the beam's own kinetic share) with no per-source handling.
##
## Derived instead of edited in place: `matrix` is a shared project resource and a ghost
## must not mutate it for everything else in the game. Cached by source instance so a
## roomful of ghosts shares a single copy.
static func _ghost_matrix(source: EffectivenessMatrix) -> EffectivenessMatrix:
	var key: int = source.get_instance_id() if source != null else 0
	if _matrix_cache.has(key):
		return _matrix_cache[key]
	var derived := EffectivenessMatrix.new()
	if source != null:
		derived.default_multiplier = source.default_multiplier
		for element_id in source.table:
			derived.table[element_id] = (source.table[element_id] as Dictionary).duplicate()
	var row: Dictionary = derived.table.get(KINETIC_ID, {})
	row[ECTOPLASM_LAYER] = 0.0
	derived.table[KINETIC_ID] = row
	# Plasma on a possessed object: a fraction of kinetic (Docs/HauntRun.md 8.1), unless the
	# source table says otherwise.
	var erow: Dictionary = derived.table.get(&"energy", {})
	if not erow.has(OBJECT_LAYER):
		erow[OBJECT_LAYER] = PLASMA_ON_OBJECT
	derived.table[&"energy"] = erow
	# Self-inflicted damage is unscaled by construction, so `break_shell`/`banish` take off
	# exactly what they ask for whatever the project's table says.
	derived.table[SELF_ID] = {OBJECT_LAYER: 1.0, ECTOPLASM_LAYER: 1.0}
	_matrix_cache[key] = derived
	return derived


## Ectoplasm this ghost gets. An explicit [member ghost_hp] wins; 0 derives from class.
##
## The balance the whole loop hangs off, against a 200 dps beam and a ~400 dps kinetic gun:
##
##     COMMON   shell ~100   ghost  50    beam breaks the prop in ~0.5 s, then it pops
##     SPECIAL  shell ~800   ghost 500    ~4 s to open, then wrestled down and trapped
##
## A special cannot be drained to death at all (`subdue_floor`) — that 500 is not a health
## bar to empty, it is how long it fights before the box will take it.
func get_ghost_hp() -> float:
	if ghost_hp > 0.0:
		return ghost_hp
	return special_ghost_hp if is_special() else common_ghost_hp


## Object HP of the prop this ghost is wearing, scaled by class.
func get_shell_hp() -> float:
	if prop == null:
		return 0.0
	return prop.get_object_hp() * (special_shell_multiplier if is_special() else 1.0)


func _build_health() -> void:
	pool = HealthPool.new()
	pool.name = "HealthPool"
	pool.matrix = _ghost_matrix(matrix)

	var core := DefenseLayer.new()
	core.layer_type = ECTOPLASM_LAYER
	core.max_value = get_ghost_hp()
	core.display_color = Color(0.5, 0.9, 1.0)

	if is_naked():
		# NAKED (GDD2 §4 Outbreak Waves): no prop, therefore no object layer at all. It is
		# not a possessed thing that lost its shell — it never had one, and the missing
		# layer is exactly why kinetic turrets are useless against an outbreak wave.
		# Everything else about it is an ordinary exposed ghost.
		_shell_index = -1
		_ecto_index = 0
		pool.layer_configs = [core]
		phase = Phase.EXPOSED
	else:
		# Layer order is top-down: the prop is the outer shell, the ghost is the core.
		var shell := DefenseLayer.new()
		shell.layer_type = OBJECT_LAYER
		shell.max_value = get_shell_hp()
		shell.display_color = Color(0.75, 0.7, 0.6)
		_shell_index = 0
		_ecto_index = 1
		pool.layer_configs = [shell, core]

	# Explicit rather than the -1 default: the ghost is the vital layer, so emptying it is a
	# kill. Since 2026-12-01 nothing reaches it through an intact shell (take_packet,
	# Docs/HauntRun.md 8.1): the furniture has to break first.
	pool.vital_layer_index = _ecto_index
	add_child(pool)

	status = StatusManager.new()
	status.name = "StatusManager"
	add_child(status)

	# Ghosts are slowable by a stasis field like anything else.
	entity_time = EntityTime.new()
	entity_time.name = EntityTime.NODE_NAME
	add_child(entity_time)

	# "A SPECIAL CAN ONLY BE CONTAINED, NEVER KILLED" IS NOW AN INVARIANT, not a convention.
	#
	# It used to be enforced by whoever remembered to ask `allowed_drain()` first — which was the
	# vacuum beam and the vacuum node, and nothing else. Any other energy source (a gun firing
	# energy rounds, a DoT, splash) went straight through the pool and killed the thing the
	# player was supposed to catch. A rule that holds only for the damage sources that remembered
	# it is exactly as strong as no rule.
	#
	# Installed on the pool's single damage choke point, so it holds for every path in, including
	# ones nobody has written yet.
	# Installed on EVERY ghost, not just specials: the same hook is also the only place that can
	# see WHAT broke the shell, which is what decides whether the thing inside walks out of it.
	pool.damage_filter = _filter_damage
	# BRICK CITY: its DamageSystem lands an element on the TOP living layer (Weapons'
	# COMBAT_DESIGN 4.2) and counts plain bullets flat on every layer. A ghost keeps the
	# rule it was built on -- energy reaches the spirit through the shell, bullets never
	# hurt a spirit -- through the hook DamageSystem gives anything with rules of its own
	# for a hit (`takes_packet`, as a tank's armour). Docs/Defense.md 7.
	set_meta(&"takes_packet", self)
	pool.layer_depleted.connect(_on_layer_depleted)
	pool.died.connect(_on_died)


func _build_visuals() -> void:
	if prop != null:
		_prop_visual = _build_cluster() if is_thrower() else prop.build_visual()
		if _prop_visual != null:
			_prop_visual.name = "PropVisual"
			add_child(_prop_visual)

	if is_special():
		_mark_special_prop()

	_ghost_visual = _make_ghost_visual()
	_ghost_visual.name = "GhostVisual"
	add_child(_ghost_visual)


## The THROWER's silhouette: [member cluster_count] copies of the prop swirling in a ball,
## with the middle deliberately left empty — that hole is where its projectiles come out.
##
## Placed on a Fibonacci sphere rather than a ring or a random scatter. A ring reads as a
## wheel from the side and vanishes edge-on; a random scatter clumps, and with nine pieces a
## clump is very visible. The Fibonacci spiral is the cheap way to get points that look
## evenly spread from every angle, which is what "a swirling orb of clutter" has to do.
##
## Every piece is a separate instance of the SAME [PossessablePropData], so the thrower costs
## one resource like the other two and picks up whatever mesh the district's clutter uses.
func _build_cluster() -> Node3D:
	var ball := Node3D.new()
	_cluster.clear()
	var n: int = maxi(cluster_count, 1)
	# Golden-angle increment: the spiral that spaces points evenly over a sphere.
	var golden := PI * (3.0 - sqrt(5.0))
	for i in n:
		var piece := prop.build_visual()
		if piece == null:
			break
		# y walks the sphere top to bottom; the radius at that height is what turns the
		# spiral into a shell instead of a cone.
		var y: float = 1.0 - 2.0 * (float(i) + 0.5) / float(n)
		var r: float = sqrt(maxf(1.0 - y * y, 0.0))
		var theta: float = golden * float(i)
		piece.position = Vector3(cos(theta) * r, y, sin(theta) * r) * cluster_radius
		piece.scale *= cluster_piece_scale
		piece.rotation = Vector3(theta, theta * 1.7, theta * 0.4)
		ball.add_child(piece)
		_cluster.append(piece)
	return ball


## World point a thrown object leaves from — the empty middle of the ball, not the body
## origin. "The throw flies out of the centre" is the whole read on this enemy: an object
## appearing at one of the orbiting pieces just looks like a piece fell off.
func cluster_origin() -> Vector3:
	if _prop_visual != null and is_thrower():
		return _prop_visual.global_position
	return aim_center()


## How many props are orbiting. 0 for everything that is not a THROWER.
func cluster_size() -> int:
	return _cluster.size()


## A copy of one piece of clutter, for a projectile to wear. Caller owns it.
##
## Copied rather than detached: the ball has to keep looking like a ball. A thrower that
## visibly loses a can per shot would run out of silhouette in nine throws, and the count is
## a look, not an ammo count.
func make_thrown_piece() -> Node3D:
	if prop == null:
		return null
	var piece := prop.build_visual()
	if piece != null:
		piece.scale *= cluster_piece_scale
	return piece


## Violet glow over the furniture a SPECIAL is wearing.
##
## Without it the only tell is that the prop takes four seconds to break instead of half of
## one — which the player discovers by having already committed to shooting it. A haunted
## vending machine should be readable across the room.
##
## `material_overlay`, never `material_override`: prop meshes and their materials are shared
## between every ghost using that prop, so tinting the material itself would turn the whole
## room violet the moment one special spawned.
func _mark_special_prop() -> void:
	var glow := _special_glow()
	if glow == null:
		return
	# A cluster has to be tinted piece by piece: `_find_mesh_instance` returns the FIRST mesh
	# it finds, so a special thrower would otherwise have exactly one glowing can in a ball of
	# nine and read as a common with a rendering bug.
	if not _cluster.is_empty():
		for piece in _cluster:
			var pm := _find_mesh_instance(piece)
			if pm != null:
				pm.material_overlay = glow
		return
	var mi := _find_mesh_instance(_prop_visual)
	if mi != null:
		mi.material_overlay = glow


func _special_glow() -> StandardMaterial3D:
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.albedo_color = Color(0.8, 0.3, 1.0, 0.28)
	glow.emission_enabled = true
	glow.emission = Color(0.7, 0.25, 1.0)
	glow.emission_energy_multiplier = 1.4
	glow.grow_amount = 0.02
	glow.grow = true
	return glow


## Placeholder raw-spirit form: a translucent emissive blob. Swap for real art later —
## the phase machinery does not care what this node is.
func _make_ghost_visual() -> Node3D:
	# A special has to be legible as a special the moment its shell comes off, before the
	# player has had time to notice it is not dying: bigger, and a hot violet instead of the
	# common blue. The tell for a POSSESSED special is different and earlier — its furniture
	# takes several seconds to break instead of half of one.
	var special := is_special()
	var mi := MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = 0.46 if special else 0.32
	m.height = 1.3 if special else 0.9
	mi.mesh = m
	var mat := StandardMaterial3D.new()
	mat.albedo_color = (Color(0.85, 0.45, 1.0, 0.5) if special
		else Color(0.55, 0.9, 1.0, 0.45))
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = Color(0.75, 0.3, 1.0) if special else Color(0.4, 0.85, 1.0)
	mat.emission_energy_multiplier = 2.2 if special else 1.6
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = mat
	return mi


## Spirit-sized collider for a naked ghost, prop-sized for a possessed one. Same box an
## exposed ghost gets when its shell breaks, so a naked spirit and a freed one are the
## same target — they are the same thing.
const SPIRIT_EXTENTS := Vector3(0.7, 1.1, 0.7)


## Vertical span, in WORLD Y, that aiming code should sample when homing onto this ghost.
##
## Read off the LIVE collider rather than a constant, so it tracks the prop's real size, the
## resize when a shell breaks, AND the hover offset — one source of truth for "where is this
## thing", shared by the gun's homing and the vacuum beam's acquisition.
##
## Both of those used to sample a hardcoded 0.2-1.7 m column above the origin, which is a
## PERSON. A ghost is a soda can (0.26 m) or a crate (0.7 m): every sample point sat in
## empty air above the prop, so the beam visibly aimed high AND putting the crosshair on
## the object put the samples outside the homing cone, meaning it would not lock on at all.
func aim_span() -> Vector2:
	var half := 0.55
	var mid := 0.0
	if _shape != null and _shape.shape is BoxShape3D:
		half = maxf((_shape.shape as BoxShape3D).size.y, 0.2) * 0.5
		mid = _shape.position.y
	var y := global_position.y + mid
	return Vector2(y - half, y + half)


## Footprint radius on the floor plane, for crowd separation.
##
## Read off the LIVE collider for the same reason [method aim_span] is: it already tracks the
## prop's real size AND the shrink to spirit extents when a shell breaks. A flat radius makes a
## vending machine and a soda can push each other identically, which is what a crowd of mixed
## props visibly clipping through each other looks like.
##
## Half the diagonal of the box footprint rather than half its width: a circle inscribed in a
## 1.9 m fridge still leaves its corners overlapping everything.
func body_radius() -> float:
	if _shape != null and _shape.shape is BoxShape3D:
		var s := (_shape.shape as BoxShape3D).size
		return maxf(Vector2(s.x, s.z).length() * 0.5, 0.15)
	return 0.45


## Centre of the body — the single point to aim at when one is wanted.
func aim_center() -> Vector3:
	var s := aim_span()
	return Vector3(global_position.x, (s.x + s.y) * 0.5, global_position.z)


func _build_shape() -> void:
	_shape = CollisionShape3D.new()
	_shape.name = "CollisionShape3D"
	var box := BoxShape3D.new()
	box.size = SPIRIT_EXTENTS if is_naked() else _visual_extents()
	_shape.shape = box
	add_child(_shape)


## Collider sized off the prop's own AABB, so a fridge is not shot-for-shot the same
## target as a soda can. Falls back to a sane box for meshless props.
func _visual_extents() -> Vector3:
	var mi := _find_mesh_instance(_prop_visual)
	if mi != null and mi.mesh != null:
		var aabb := mi.mesh.get_aabb()
		var s: float = prop.mesh_scale if prop != null else 1.0
		# A cluster's hitbox is the BALL, not one can. `_find_mesh_instance` returns the first
		# piece it finds, and sizing the collider off that leaves a thrower with a 0.15 m box
		# in the middle of a metre-wide swirl — the same "the box is not where the thing is"
		# failure the hover offset caused, and just as unhittable.
		if not _cluster.is_empty():
			var piece: float = aabb.size.length() * maxf(s * cluster_piece_scale, 0.001)
			return Vector3.ONE * (cluster_radius * 2.0 + piece)
		return aabb.size * maxf(s, 0.001)
	return Vector3(0.7, 0.7, 0.7)


func _find_mesh_instance(n: Node) -> MeshInstance3D:
	if n == null:
		return null
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var found := _find_mesh_instance(c)
		if found != null:
			return found
	return null


# -------------------------------------------------------------------------- update

## Stop the procedural motion and sit still.
##
## A possessed prop is given away by the fact that it hovers, bobs and wobbles — that IS the
## tell, and it is the same tell for every ghost in the game. A ghost that wants to be mistaken
## for furniture has to give it up, which is the whole of the Mimic's first phase (GDD §4:
## "stands still until a player turns around"). It keeps its collider and its health; it simply
## stops advertising.
func set_dormant(on: bool) -> void:
	if _dormant == on:
		return
	_dormant = on
	if not on:
		return
	# Drop to the resting pose in one step rather than easing out of the bob, or the thing the
	# player is being invited to walk past visibly settles as they approach.
	if _prop_visual != null:
		_prop_visual.position = Vector3.ZERO
		_prop_visual.rotation = Vector3.ZERO
		_prop_visual.scale = Vector3.ONE * (prop.mesh_scale if prop != null else 1.0)
	_sync_shape(Vector3.ZERO)


func is_dormant() -> bool:
	return _dormant


func _process(delta: float) -> void:
	if phase == Phase.GONE or _dormant:
		return
	# Host time, not engine time: a stasis bubble should slow a possessed prop's
	# hovering, not just its damage-over-time.
	var dt: float = EntityTime.delta_for(self, delta)
	_t += dt
	_hit_kick.update(dt, Vector3.ZERO)
	_hit_spin.update(dt, Vector3.ZERO)
	if _tethered:
		_tick_struggle(dt)
	if phase == Phase.POSSESSED:
		_animate_prop()
	else:
		_animate_ghost()


## GDD §7 procedural transforms: float offset, rotation wobble, scale squash. No
## animation tracks — this is why any imported mesh becomes an enemy for free.
func _animate_prop() -> void:
	if _prop_visual == null or prop == null:
		return
	var t: float = _t * prop.get_bob_speed() + _phase_offset

	var bob: float = sin(t) * prop.get_bob_amount()
	_prop_visual.position = Vector3(0.0, prop.get_hover_height() + bob, 0.0) + _hit_kick.value

	# Squash on the beat, out of phase with the bob so it reads as effort rather than
	# a scaling loop: widest at the bottom of the bob.
	var squash: float = -cos(t) * prop.get_squash_amount()
	var s: float = prop.mesh_scale
	_prop_visual.scale = Vector3(s * (1.0 + squash), s * (1.0 - squash), s * (1.0 + squash))

	var wob: float = deg_to_rad(prop.get_wobble_degrees())
	_prop_visual.rotation = Vector3(
		sin(t * 0.9) * wob * 0.5 + _hit_spin.value.x,
		_t * prop.get_spin_speed() + _hit_spin.value.y,
		cos(t * 1.3) * wob + _hit_spin.value.z)

	if not _cluster.is_empty():
		_animate_cluster()

	_sync_shape(_prop_visual.position)


## The ball churns: the whole cluster tumbles about two axes at incommensurate rates, and
## each piece counter-spins on its own. Two rotations that share a period read as one rigid
## object being turned; these do not, so it reads as loose clutter held together by something
## that is not physics — which is exactly what a poltergeist is.
##
## The squash the parent applies is deliberately left on: it breathes the whole ball in and
## out, and that is the tell that the swarm is one creature rather than nine props.
func _animate_cluster() -> void:
	var swirl := _t * cluster_swirl
	for i in _cluster.size():
		var piece := _cluster[i]
		if not is_instance_valid(piece):
			continue
		# `spin_phase`, not `phase` — the class already has a `phase` (POSSESSED/EXPOSED/GONE)
		# and shadowing it here reads as if the animation were about the ghost's state.
		var spin_phase: float = _phase_offset + float(i) * 0.7
		piece.rotation = Vector3(swirl * 1.3 + spin_phase, swirl * 0.8 + spin_phase, spin_phase)
		# Each piece also breathes along its own radius, so the shell is never a clean sphere.
		var pulse: float = 1.0 + sin(swirl * 0.9 + spin_phase) * 0.12
		piece.position = piece.position.normalized() * cluster_radius * pulse \
			if piece.position.length_squared() > 1e-6 else piece.position
	_prop_visual.rotation += Vector3(swirl * 0.35, swirl * 0.6, 0.0)


## Keep the collider under the visual.
##
## The prop HOVERS (`get_hover_height`), bobs, and takes a hit kick — all applied to the
## visual only, while the collision shape sat at the node origin. So the box a shot has to
## hit was never where the object appeared: a small prop hovering 0.1-0.3 m up was, in
## practice, unhittable, and the vacuum's aim span (which reads this shape) pointed at the
## floor under it. Aim and collision must both be derived from where the thing IS.
func _sync_shape(offset: Vector3) -> void:
	if _shape != null:
		_shape.position = offset


func _animate_ghost() -> void:
	if _ghost_visual == null:
		return
	# Tethered and still strong = thrashing against the beam. Tethered and subdued =
	# limp. The struggle amplitude IS the health readout, so a player can see how much
	# more draining a special needs without looking at a bar.
	var struggle: float = 1.0
	var rate: float = 2.4
	if _tethered:
		struggle = lerpf(3.2, 0.35, 1.0 - ghost_fraction())
		rate = lerpf(7.0, 1.6, 1.0 - ghost_fraction())

	var t: float = _t * rate + _phase_offset
	# Symmetric wobble on every axis is what read as JITTER while a ghost was being hauled
	# in. A struggling ghost is not vibrating, it is straining in a DIRECTION — so while
	# tethered most of the amplitude goes into a lean along the current lunge, and the
	# omnidirectional shake is cut right back. The player can then see which way it is
	# pulling, which is the whole point: that is the thing they are countering.
	var lean := Vector3.ZERO
	var shake := struggle
	if _tethered:
		shake = minf(struggle, 1.0) * 0.35
		lean = _struggle_dir * (0.34 * struggle_power())

	_ghost_visual.position = Vector3(
		sin(t * 0.7) * 0.10 * shake,
		1.05 + sin(t) * 0.16 * shake,
		cos(t * 0.5) * 0.10 * shake) + lean + _hit_kick.value
	# Breathing scale — an exposed spirit should never look like a static ball.
	var b: float = 1.0 + sin(t * 1.6) * 0.09
	_ghost_visual.scale = Vector3(b, 1.0 / b, b)
	_ghost_visual.rotation.y = _t * 0.8 * (2.0 if _tethered else 1.0)

	# Same rule as the prop: the hitbox lives where the thing appears. An exposed spirit's
	# visual sits a full metre up, so a collider left at the origin is a metre of empty air.
	_sync_shape(_ghost_visual.position)


# ------------------------------------------------------------------------ reactions

## Call from the weapon on a confirmed hit, so the prop physically reacts. Direction is
## the shot direction; the impulse is scaled by the prop's weight, so a can gets slapped
## across the room and a safe barely twitches.
func react_to_hit(direction: Vector3, force: float = 1.0) -> void:
	if phase == Phase.GONE:
		return
	var f: float = force * (prop.get_recoil_factor() if prop != null else 1.0)
	var d := direction.normalized()
	_hit_kick.add_velocity(d * 1.6 * f)
	# Spin about the axis perpendicular to the shot: a hit off-centre should tumble it.
	_hit_spin.add_velocity(Vector3(d.z, 0.0, -d.x) * 4.0 * f)


func _on_layer_depleted(layer_type: StringName) -> void:
	if layer_type == OBJECT_LAYER and phase == Phase.POSSESSED:
		_expose()


## The shell breaks and the thing inside is left standing in the open. Note this is NOT
## a death: the entity, its statuses and its health pool all continue — only the armour
## and the silhouette changed.
func _expose() -> void:
	if phase != Phase.POSSESSED:
		return
	phase = Phase.EXPOSED
	_shatter_prop()
	_apply_phase_visuals()
	# The exposed spirit is a smaller target than the furniture it was hiding in.
	if _shape != null and _shape.shape is BoxShape3D:
		(_shape.shape as BoxShape3D).size = SPIRIT_EXTENTS
	# ALWAYS emitted, even when the thing inside is about to be vaporised. The prop still broke:
	# the scrap is still owed, an exploder's furniture still goes up, a brood's nest still
	# scatters what is left of it. Energy kills the GHOST, it does not undo the object breaking —
	# and hanging the vaporise off the far side of this signal is what keeps that true for every
	# listener without any of them knowing the rule exists.
	exposed.emit(global_position)
	if vaporises_on_exposure():
		_vaporise()


## Break the shell from outside the damage system — an EXPLODER whose charge connects has
## destroyed its own furniture, and nothing shot it.
##
## Routed through the pool rather than calling `_expose()` directly, so it is indistinguishable
## downstream from a shell broken by gunfire: [signal exposed] fires, the [EctoLedger] pays its
## scrap, the collider shrinks. A shortcut here would be a second way to lose a shell that
## every listener had to learn about separately.
func break_shell() -> void:
	if phase != Phase.POSSESSED or pool == null or _shell_index < 0:
		return
	var left: float = pool.get_layer_value(_shell_index)
	if left > 0.0:
		pool.apply_to_layer_type(left, OBJECT_LAYER, SELF_ID)
	# A pool that somehow declined the damage must not leave a detonated ghost still wearing
	# its furniture.
	if phase == Phase.POSSESSED:
		_expose()


## Spend the spirit itself. The EXPLODER's second ending: it went off, so there is nothing
## left to hose or to trap.
##
## Also routed through the pool, for the same reason as [method break_shell] — `banished` and
## the burst come from `_on_died`, so a self-detonation is the same event as being drained to
## nothing and pays out through the same ledger path.
func banish() -> void:
	if phase == Phase.GONE or pool == null:
		return
	var left: float = pool.get_layer_value(_ecto_index)
	if left > 0.0:
		pool.apply_to_layer_type(left, ECTOPLASM_LAYER, SELF_ID)
	if phase != Phase.GONE:
		_on_died()


## Did whatever finally broke this ghost's furniture also burn the thing inside it?
##
## The end of the double-tap. Shooting a cereal box with kinetic leaves a spirit standing there
## that you then have to switch weapons for; shooting it with energy rounds should just be over.
## A SPECIAL is never vaporised — it cannot be killed at all, so it always walks out.
func shell_broken_by_energy() -> bool:
	return ECTO_BURNING.has(_last_shell_element)


func vaporises_on_exposure() -> bool:
	return not is_special() and shell_broken_by_energy()


## The spirit died inside its own furniture. Distinct from `_burst()` on purpose: nothing was
## ever exposed, so this is the one ending with no ghost in it, and it needs to LOOK different
## or the player cannot tell "it died in there" from "it got away".
func _vaporise() -> void:
	if phase == Phase.GONE:
		return
	phase = Phase.GONE
	banished.emit(global_position)
	_vaporise_effect()
	if _ghost_visual != null:
		_ghost_visual.visible = false
	queue_free()


## A hard flash that collapses INWARD, against the burst's outward spray. The two endings have to
## read differently at a glance: one is a thing escaping, the other is a thing not escaping.
func _vaporise_effect() -> void:
	var parent := get_tree().current_scene if get_tree() != null else get_parent()
	if parent == null:
		return
	var origin := global_position + Vector3(0.0, prop.get_hover_height() if prop != null
		else 0.6, 0.0)
	for i in 10:
		var mi := MeshInstance3D.new()
		var m := SphereMesh.new()
		m.radius = randf_range(0.05, 0.1)
		m.height = m.radius * 2.0
		mi.mesh = m
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.7, 1.0, 0.9, 0.9)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.emission_enabled = true
		mat.emission = Color(0.6, 1.0, 0.85)
		mat.emission_energy_multiplier = 4.0
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mi.material_override = mat
		parent.add_child(mi)
		var dir := Vector3(randf_range(-1.0, 1.0), randf_range(0.0, 1.0),
			randf_range(-1.0, 1.0)).normalized()
		mi.global_position = origin + dir * randf_range(0.6, 1.1)
		# INWARD, and fast. A spray outward is something getting out; a collapse is something
		# being unmade.
		var tw := mi.create_tween()
		tw.tween_property(mi, "global_position", origin, 0.18)
		tw.parallel().tween_property(mi, "scale", Vector3.ZERO, 0.18)
		tw.tween_callback(mi.queue_free)


func _apply_phase_visuals() -> void:
	if _prop_visual != null:
		_prop_visual.visible = (phase == Phase.POSSESSED)
	if _ghost_visual != null:
		_ghost_visual.visible = (phase == Phase.EXPOSED)


## Fling the shell apart. Reuses the debris pattern the test bed's frozen shatter
## already uses — tweened ballistic chunks, self-freeing, no physics bodies. Cheap
## enough to do to a whole room of props at once, which is the point.
func _shatter_prop() -> void:
	var parent := get_tree().current_scene if get_tree() != null else get_parent()
	if not fling_debris:
		if _prop_visual != null:
			_prop_visual.visible = false
		return
	if parent == null or prop == null:
		return
	var origin := global_position + Vector3(0.0, prop.get_hover_height(), 0.0)
	# A cluster does not fragment, it SCATTERS: the pieces were always separate objects, so
	# breaking the poltergeist that was holding them together throws the actual clutter across
	# the room. Shard-sized crumbs would read as one prop breaking, which is the wrong enemy.
	var count: int = _cluster.size() if not _cluster.is_empty() else prop.get_debris_count()
	for i in count:
		var chunk := _make_chunk()
		if chunk == null:
			return
		parent.add_child(chunk)
		chunk.global_position = origin
		var dir := Vector3(randf_range(-1.0, 1.0), randf_range(0.2, 1.0),
			randf_range(-1.0, 1.0)).normalized()
		_fling(chunk, origin, dir * randf_range(2.5, 5.5))
	if _prop_visual != null:
		_prop_visual.visible = false


func _make_chunk() -> Node3D:
	if not _cluster.is_empty():
		return make_thrown_piece()
	if prop.debris_scene != null:
		return prop.debris_scene.instantiate() as Node3D
	var src := _find_mesh_instance(_prop_visual)
	if src == null or src.mesh == null:
		return null
	var mi := MeshInstance3D.new()
	mi.mesh = src.mesh
	if src.material_override != null:
		mi.material_override = src.material_override
	# Fragments of the original, at a fraction of its size — reads as "that broke"
	# without needing an authored break-up mesh per prop.
	mi.scale = Vector3.ONE * prop.mesh_scale * randf_range(0.16, 0.3)
	return mi


func _fling(node: Node3D, from: Vector3, velocity: Vector3) -> void:
	var spin := Vector3(randf_range(-8.0, 8.0), randf_range(-8.0, 8.0),
		randf_range(-8.0, 8.0))
	var tw := node.create_tween()
	tw.tween_method(_fling_step.bind(node, from, velocity, spin), 0.0, 1.1, 1.1)
	tw.parallel().tween_property(node, "scale", Vector3.ZERO, 1.1).set_delay(0.5)
	tw.chain().tween_callback(node.queue_free)


func _fling_step(t: float, node: Node3D, from: Vector3, vel: Vector3,
		spin: Vector3) -> void:
	if not is_instance_valid(node):
		return
	node.global_position = from + vel * t + Vector3(0.0, -9.0 * t * t, 0.0)
	node.rotation += spin * 0.016


func _on_died() -> void:
	phase = Phase.GONE
	banished.emit(global_position)
	# A common that runs out of ectoplasm bursts. A special should never reach here —
	# the beam clamps at `subdue_floor` — but if some other damage source kills one,
	# fall back to the same burst rather than leaving a corpse that can't be captured.
	_burst()


## Ectoplasm burst. Reuses the shell's debris flinger with a brighter, faster spray so
## it reads as "popped" rather than "broke".
func _burst() -> void:
	var parent := get_tree().current_scene if get_tree() != null else get_parent()
	if parent != null:
		var origin := global_position + Vector3(0.0, 1.05, 0.0)
		for i in 14:
			var mi := MeshInstance3D.new()
			var m := SphereMesh.new()
			m.radius = randf_range(0.05, 0.12)
			m.height = m.radius * 2.0
			mi.mesh = m
			var mat := StandardMaterial3D.new()
			mat.albedo_color = Color(0.55, 0.95, 1.0, 0.7)
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.emission_enabled = true
			mat.emission = Color(0.5, 0.95, 1.0)
			mat.emission_energy_multiplier = 2.5
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mi.material_override = mat
			parent.add_child(mi)
			mi.global_position = origin
			var dir := Vector3(randf_range(-1.0, 1.0), randf_range(0.1, 1.0),
				randf_range(-1.0, 1.0)).normalized()
			_fling(mi, origin, dir * randf_range(4.0, 8.0))
	if _ghost_visual != null:
		_ghost_visual.visible = false
	queue_free()


# ------------------------------------------------------------------------ movement

## Weight-derived travel speed, used by whatever is driving this ghost along a route.
##
## The lane-following itself lives in `LaneAgent` (res://scripts/td/), attached as a child
## component by the spawner. BaseGhost deliberately has no walker of its own: there were two
## implementations of the same thing and they were going to drift. What stays here is the
## part that is genuinely ghost knowledge — a possessed fridge lumbers, a soda can scurries.
func get_move_speed() -> float:
	if move_speed > 0.0:
		return move_speed
	if prop == null:
		return 2.6                       # a naked spirit drifts
	match prop.weight:
		PossessablePropData.Weight.LIGHT: return 3.0
		PossessablePropData.Weight.HEAVY: return 1.4
		_: return 2.2


# ------------------------------------------------------------------------ wrangling

func is_special() -> bool:
	return ghost_class == GhostClass.SPECIAL


## How much of `amount` the beam is allowed to actually apply. Specials stop at the
## subdue floor — draining one to death would destroy the thing you came to capture.
## Commons are unclamped and die normally.
##
## `element_id` is NOT optional decoration: the caller passes a RAW packet amount, and
## HealthPool multiplies it by the effectiveness matrix on the way in. Clamping the raw
## number against the raw headroom therefore overshoots by exactly the multiplier — with
## energy at 1.6x vs ectoplasm, a "clamped" drain sailed past the floor and killed the
## special. Convert the headroom back into raw terms first.
func allowed_drain(amount: float, element_id: StringName = &"") -> float:
	if not is_special() or pool == null:
		return amount
	var floor_value: float = pool.layer_configs[_ecto_index].max_value * subdue_floor
	var headroom: float = maxf(0.0, pool.get_layer_value(_ecto_index) - floor_value)
	var mult: float = 1.0
	if pool.matrix != null:
		mult = pool.matrix.get_multiplier(element_id, ECTOPLASM_LAYER)
	if mult <= 0.0:
		return amount
	return minf(amount, headroom / mult)


## How much of `amount` may actually land on `layer`. The invariant behind "a special can only be
## contained, never killed" — see where this is installed in [method _build_health].
##
## Only the ectoplasm layer is floored. A special's SHELL is ordinary furniture and is supposed to
## come apart; it is the spirit underneath that has to survive anything.
##
## The floor is a sliver rather than literally zero because the pool's vital layer reaching zero
## IS death — so "worn down to nothing but still there" has to be a hair above nothing. What the
## player is shown is the subdued state, not the sliver.
func _filter_damage(amount: float, layer: int, element: StringName) -> float:
	# Plain bullets never touch the spirit (the KINETIC row's 0 against ectoplasm in
	# _ghost_matrix). Here as well because brick city's HealthPool takes an empty element
	# id as 1.0 without asking the table.
	if layer == _ecto_index and element == KINETIC_ID:
		return 0.0
	# Remember what is chewing the furniture. `layer_depleted` says only WHICH layer went, so
	# without this the ghost cannot tell an object shot apart from one burned apart — and that
	# distinction is the whole of the vaporise rule.
	if layer == _shell_index:
		_last_shell_element = element
		_note_shell_damage(amount)
	if not is_special() or layer != _ecto_index or pool == null:
		return amount
	var floor_value: float = maxf(pool.layer_configs[_ecto_index].max_value
		* floor_for(element), SUBDUE_RESIDUE)
	return minf(amount, maxf(pool.get_layer_value(_ecto_index) - floor_value, 0.0))


## How far THIS damage source may wear a special down, as a fraction of its ectoplasm.
##
## Per source, because "energy rounds soften a special but cannot finish it" is the whole reason
## the dedicated energy weapon still has a job. Without a source floor, bullets that could drain
## a special to nothing would delete the tug of war: a fully drained special is maximally
## draggable, so the correct play would always be to zero it from safety and haul in a limp
## ghost. The struggle only exists in the window where it still has something left.
func floor_for(element: StringName) -> float:
	return float(source_floors.get(element, subdue_floor))


## The ectoplasm a special keeps no matter what. Small enough to read as empty, non-zero because
## zero on the vital layer means dead.
const SUBDUE_RESIDUE := 0.5


## A fully subdued special: drained as far as the beam can take it, and now trivial to
## drag. This is the "ready for the trap" state — [AnchorTrap] contains one on contact.
func is_subdued() -> bool:
	return is_special() and ghost_fraction() <= subdue_floor + 0.001


## 0..1 authority the beam has over this ghost. The Ghostbusters feel lives here: a
## healthy special barely budges, and every point of drain makes it easier to steer.
func wrangle_strength() -> float:
	return clampf(lerpf(pull_authority_min, 1.0, 1.0 - ghost_fraction()), 0.0, 1.0)


func set_tethered(on: bool) -> void:
	_tethered = on


## Claim or release this body, identified by WHO is claiming it.
##
## A SET of holders, not a flag, because several things pull on one ghost at once: the
## player's beam, two Vacuum Node towers and a containment field can all have a grip on the
## same special. With a single bool, whichever one let go first would free a ghost the
## others were still hauling, and it would walk off down its lane mid-drag.
##
## Keyed by instance id so a holder that is freed mid-pull cannot leave a permanent claim
## that pins the ghost forever.
func set_hold(holder: Object, on: bool) -> void:
	if holder == null:
		return
	var key := holder.get_instance_id()
	if on:
		_holders[key] = true
	else:
		_holders.erase(key)


## Anything at all has hold of this body, so whatever normally drives it must stand down.
## This is what a [LaneAgent]'s `suspend_when` should ask — a ghost that keeps pathing to
## the Ecto-Rig while a trap hauls on it simply out-walks the trap and is never caught.
##
## The beam's tether counts even though it does not go through [method set_hold]: it is the
## oldest claim in the game and the one every caller means first.
func is_held() -> bool:
	_prune_holders()
	return _tethered or not _holders.is_empty()


## Is anything OTHER than `who` holding this body?
##
## What a component that drives the ghost itself ([GhostBehavior]) has to ask before it
## steers: it registers its own hold so the lane agent stands down for it, and then two
## drivers would be fighting over one transform if it only asked [method is_held].
func is_held_by_other(who: Object) -> bool:
	_prune_holders()
	if _tethered:
		return true
	if who == null:
		return not _holders.is_empty()
	var key := who.get_instance_id()
	for k in _holders:
		if k != key:
			return true
	return false


func hold_count() -> int:
	_prune_holders()
	return _holders.size()


## EXCLUSIVE claim on hauling this spirit. Returns true if `who` may pull it this frame.
##
## Two containment fields overlapping used to apply their suction to the same ghost on the same
## frame, each dragging it toward its own mouth. The pulls cancel and the catch hangs in the air
## between them, permanently — neither trap can finish, and both look broken.
##
## Nearest wins, because that is the one that will actually get it, and `margin` stops the claim
## flapping between two fields at nearly equal range (which would be the same standoff at a
## higher frequency). First claimant wins a genuine tie, so a trap that already has hold of
## something is not robbed of it by one that just came into range.
##
## Deliberately NOT the `_holders` set: several things may HOLD a ghost at once (that is what
## stops its lane agent walking off), but only one may MOVE it.
func claim_pull(who: Object, distance: float, margin: float = 0.6) -> bool:
	if who == null:
		return false
	if _puller != null and not is_instance_valid(_puller):
		_puller = null
	if _puller == null or _puller == who:
		_puller = who
		_puller_range = distance
		return true
	if distance < _puller_range - margin:
		_puller = who
		_puller_range = distance
		return true
	return false


func release_pull(who: Object) -> void:
	if _puller == who:
		_puller = null
		_puller_range = INF


## Which field currently owns hauling this ghost, or null.
func pull_owner() -> Object:
	if _puller != null and not is_instance_valid(_puller):
		_puller = null
	return _puller


## Is something OUTSIDE this ghost physically dragging it — the beam, a containment field?
##
## Deliberately narrower than [method is_held]. The ghost's OWN components hold the body too
## (a [GhostBehavior] claims it so the lane agent stands down), and those holds mean "this
## ghost is driving itself", not "do not touch it". Crowd separation needs the second question:
## a room of ghosts attacking a barricade all hold their own bodies and is exactly the crowd
## that has to be pushed apart, while a ghost the player is hauling must not be shoved at all.
##
## "Outside" is decided by the scene tree rather than by a type, so this file still names
## nothing that holds it.
func is_hauled() -> bool:
	if _tethered:
		return true
	_prune_holders()
	for key in _holders:
		var h := instance_from_id(key)
		if not (h is Node) or not is_ancestor_of(h as Node):
			return true
	return false


## A holder that was freed without releasing (a tower destroyed mid-pull) would otherwise
## pin the ghost in place for the rest of the round.
func _prune_holders() -> void:
	if _holders.is_empty():
		return
	for key in _holders.keys():
		if not is_instance_valid(instance_from_id(key)):
			_holders.erase(key)


func is_tethered() -> bool:
	return _tethered


## Drag toward `to`. Only exposed spirits can be tethered — the beam bypasses a prop's
## shell to damage what is inside it, but it cannot haul the furniture around.
## Which way the ghost is currently trying to bolt, in world space. The beam shows this to
## the player and scores how well they pull back against it.
func struggle_direction() -> Vector3:
	return _struggle_dir


## The grip anything hauling this ghost actually gets, 0..1.
##
## `wrangle_strength()` is the raw health curve. This applies the CLASS on top: a special
## resists from `pull_authority_min` (0.12 — it fights the beam and wins until drained),
## a common from the much friendlier `common_pull_authority_min`. Both still have to be
## worn down; the difference is how far.
##
## One function so the beam's haul, the trap's suction and the struggle animation cannot
## disagree about how strong a given ghost is right now.
func grip_strength() -> float:
	var g := wrangle_strength()
	return g if is_special() else maxf(g, common_pull_authority_min)


## How much fight is left, 0..1. The inverse of the grip: a fresh SPECIAL is nearly all
## fight, a fresh common much less, a drained anything none. One number, so the struggle
## animation, the lunge speed and the counter window all agree without separate tuning.
func struggle_power() -> float:
	return clampf(1.0 - grip_strength(), 0.0, 1.0)


## New lunge every [member struggle_interval], held steady in between.
##
## Only the SWING is re-rolled here — the direction itself is resolved against the puller in
## [method _aim_struggle], because a lunge has to mean "away from whatever has hold of me".
## Rolling a free direction in world space is what made a hauled ghost appear to simply
## float straight up: nothing in the roll knew where the beam was.
func _tick_struggle(dt: float) -> void:
	_struggle_t -= dt
	if _struggle_t > 0.0:
		return
	_struggle_t = struggle_interval
	var swing := deg_to_rad(struggle_swing_degrees)
	_struggle_yaw = _struggle_rng.randf_range(-swing, swing)


## Resolve the lunge against the point doing the pulling: broadly away from it, swung by
## the current [member struggle_swing_degrees] roll, with a little lift.
func _aim_struggle(puller: Vector3) -> void:
	var away := global_position - puller
	away.y = 0.0
	if away.length_squared() < 0.0025:
		# Sitting on top of the hold point: no meaningful "away", so keep the last heading
		# rather than snapping to an arbitrary one.
		return
	_struggle_dir = (away.normalized().rotated(Vector3.UP, _struggle_yaw)
		+ Vector3.UP * struggle_rise).normalized()


## Hauled by the beam. `counter` is 0..1: how well the player is pulling AGAINST this
## ghost's current lunge.
##
## The tug of war, and it is one subtraction: the ghost adds its own motion along
## `_struggle_dir` scaled by the fight it has left, and countering cancels exactly that
## while also boosting the haul. So letting it lead means it drags you around, matching its
## pull means it comes in fast — with no separate "struggle state" to get stuck in.
func apply_pull(to: Vector3, delta: float, counter: float = 0.0) -> void:
	if phase != Phase.EXPOSED:
		return
	counter = clampf(counter, 0.0, 1.0)
	_aim_struggle(to)
	var fight := struggle_power() * (1.0 - counter)
	if fight > 0.0:
		global_position += _struggle_dir * struggle_speed * fight * delta
	_move_toward(to, pull_speed * grip_strength()
		* (1.0 + counter * counter_pull_bonus) * delta)


## Dragged by a containment field ([AnchorTrap]) rather than by the beam.
func apply_suction(to: Vector3, delta: float, speed: float) -> void:
	if not is_exposed():
		return
	_move_toward(to, speed * suction_authority() * delta)


## 0..1 grip a containment field has on this ghost. The single number that makes the
## trap a tug of war instead of a button:
##   POSSESSED      — ZERO. A ghost inside furniture is an object; the vortex is a
##                    spirit-only field, so it neither drags nor contains one. Break the
##                    prop first. Same rule the beam's lock-on follows.
##   EXPOSED common — clutter, taken outright.
##   EXPOSED special — the SAME `wrangle_strength()` the beam uses, so draining it is
##                    what lets the trap win. A fresh one hangs at the rim and mocks you.
func suction_authority() -> float:
	if not is_exposed():
		return 0.0
	# EVERY exposed ghost resists, scaled by what it has left — a common at full health used
	# to be hoovered up outright, which meant the trap could skip the whole drain loop for
	# most of the roster. Now draining is the price of admission for all of them; a special
	# is simply the expensive end of the same rule, resisting from a much lower floor and
	# needing to be worn down much further before the box will take it.
	return grip_strength()


func _move_toward(to: Vector3, step: float) -> void:
	if step <= 0.0:
		return
	var offset := to - global_position
	if offset.length() <= step:
		global_position = to
		return
	global_position += offset.normalized() * step


## Contained. This is NOT `_burst()` and NOT a pool death: nothing damages the ghost, it
## simply stops being in the world. A captured special keeps whatever health it had, so
## anything downstream (bounty, bestiary, a truck that has to hold it) can read it off
## the pool while the corkscrew plays.
func capture_into(point: Vector3, duration: float = 0.45) -> void:
	if phase == Phase.GONE:
		return
	phase = Phase.GONE
	_tethered = false
	# Stop being a target the moment it is caught — the beam skips GONE, but a bullet
	# fired at the swirl during the animation should pass straight through.
	if _shape != null:
		_shape.disabled = true
	captured.emit(global_position)

	var from := global_position
	var tw := create_tween()
	tw.tween_method(_capture_step.bind(from, point), 0.0, 1.0, duration)
	tw.tween_callback(queue_free)


## Corkscrew down the throat and shrink out. Driven by the tween rather than `_process`
## because the phase is already GONE and the normal animation has stopped.
func _capture_step(t: float, from: Vector3, point: Vector3) -> void:
	var rel := from - point
	var flat := Vector3(rel.x, 0.0, rel.z)
	var radius: float = flat.length() * (1.0 - t)
	var angle: float = atan2(flat.z, flat.x) + t * TAU * 2.0
	global_position = point + Vector3(cos(angle) * radius, rel.y * (1.0 - t) * (1.0 - t),
		sin(angle) * radius)
	var s: float = maxf(1.0 - t, 0.02)
	scale = Vector3(s, s, s)


# -------------------------------------------------------------------------- queries

func is_exposed() -> bool:
	return phase == Phase.EXPOSED


## No prop: a raw spirit that never possessed anything (GDD2 §4 Outbreak Waves). It has
## no object layer, so there is nothing for a kinetic weapon to break — which is the
## whole tactical point of an outbreak wave.
func is_naked() -> bool:
	return prop == null


## 0..1 of the shell remaining. 0 once broken, and always 0 for a naked ghost — it has
## no shell to lose.
func shell_fraction() -> float:
	if pool == null or _shell_index < 0:
		return 0.0
	return pool.get_layer_fraction(_shell_index)


## Shell fractions at which a BURNING nest lets one out. Energy cooks a brood open a bit at a
## time; kinetic holds it shut until it shatters and then everything left comes out at once. That
## is the whole difference between the two weapons against this enemy — a trickle you chose, or
## the lot in your face.
const SHELL_CRACKS := [0.75, 0.5, 0.25]


## A quarter of the shell has burned away. Kinetic never triggers this.
func _note_shell_damage(amount: float) -> void:
	if archetype != Archetype.BROOD or phase != Phase.POSSESSED or pool == null:
		return
	if not ECTO_BURNING.has(_last_shell_element):
		return
	# PROJECTED, not current. This runs from the damage filter, which fires BEFORE the pool
	# subtracts — reading the live value here reports the shell as it was and every crack opens
	# one hit late.
	var top: float = maxf(pool.layer_configs[_shell_index].max_value, 0.001)
	var left: float = (pool.get_layer_value(_shell_index) - amount) / top
	while _cracks < SHELL_CRACKS.size() and left <= SHELL_CRACKS[_cracks]:
		_cracks += 1
		shell_cracked.emit(_cracks)


## How many have already got out through the cracks.
func cracks_opened() -> int:
	return _cracks


## Does the object this ghost wears stand between every element and the spirit? True while
## it is possessed and the object still has health.
func possessed_shields() -> bool:
	return phase == Phase.POSSESSED and _shell_index >= 0 and pool != null \
			and pool.get_layer_value(_shell_index) > 0.0


## 0..1 of the ghost itself remaining — the number capture gates on
## ([AnchorTrap.capture_threshold]; GDD: traps only snap shut below 25%).
func ghost_fraction() -> float:
	return pool.get_layer_fraction(_ecto_index) if pool != null else 0.0


## BRICK CITY'S DamageSystem hook (`takes_packet`, set in [method _build_health]): one hit,
## routed by layer (Docs/HauntRun.md 8.1). The kinetic part lands on the topmost living layer.
## The element part lands on the OBJECT while the ghost is possessed -- plasma chips furniture
## far slower than kinetic (the matrix's energy-vs-object cell) -- and on the element's tuned
## layer once the object is broken. BoomerBorder's split routing (SPEC Amendment A.2) let an
## element tuned to ectoplasm core the ghost through intact furniture; that is gone.
func take_packet(packet: DamagePacket) -> DamageSystem.DamageResult:
	var result := DamageSystem.DamageResult.new()
	if packet == null or pool == null or pool.is_dead():
		return result
	var before: float = pool.total_current()
	var extra: float = maxf(1.0, packet.crit_multiplier) if packet.crit else 1.0
	if status != null:
		extra *= status.damage_taken_multiplier()
	var has_element: bool = packet.element != null and not packet.melee
	if has_element:
		result.element_color = packet.element.color
	var ratio: float = clampf(packet.element_ratio, 0.0, 1.0) if has_element else 0.0
	var kinetic_amount: float = packet.amount * (1.0 - ratio)
	var elemental_amount: float = packet.amount * ratio
	if kinetic_amount > 0.0:
		pool.apply_impact(kinetic_amount, KINETIC_ID, extra)
	if has_element and elemental_amount > 0.0 and not pool.is_dead():
		var layer: StringName = packet.element.tuned_layer_type
		if possessed_shields():
			layer = OBJECT_LAYER
		pool.apply_to_layer_type(elemental_amount * extra, layer, packet.element.id)
	result.was_crit = packet.crit
	result.dealt = before - pool.total_current()
	result.killed = pool.is_dead()
	return result
