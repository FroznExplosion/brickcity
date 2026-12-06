class_name HauntStand
extends Node3D
## A stand in the house (Docs/HauntRun.md 5, 10.4, 10.5, 12.4): the defense
## module (scripts/td/) moved indoors, round the Seal instead of a core.
##
## The holdout: the Seal's frame in the conservatory, three lanes at once, a
## short build phase that starts by itself, ghosts until the Seal is whole
## (the director ends it). The defense: the Seal on the portal, four rounds,
## LANES THAT OPEN A ROUND AT A TIME (each lane says the round it opens), the
## boss in the last.
##
## The stand decides nothing about the mission: it REPORTS (`reported`, the
## fields of HauntDirector.stand_set) and the scene hands that to the
## director, and it forwards hits on the Seal (`seal_hit`). The Seal's health
## is the director's; the objective here only takes the hits.
##
## Ghosts are DefenseGhosts' (possessed bricks on lanes), plus kinds of the
## house's own: &"barrel" (an exploder wearing the cellar's barrel) and
## &"boss" (the boiler, a special BROOD wearing EstateFurniture's boiler:
## its shell takes a long time, breaking it lets a brood out, its spirit has
## to be boxed).

signal reported(fields: Dictionary)
signal seal_hit(amount: float)
## A ghost of this stand's was put down: for the purses.
## A ghost of this stand's broke or was put down: what it pays, and which
## ghost (the scene credits the player who hit it).
signal paid(bricks: float, plasma: float, g: BaseGhost)
## Host: a ghost of this stand's came into the world, and what another machine
## needs to make the same one (`spec`: {worn, seed, hp} or {prop}, with arch
## and special).
signal ghost_made(g: BaseGhost, spec: Dictionary)

const BRICKS_PER_SHELL := [6.0, 10.0, 18.0]
const PLASMA_PER_BURN := 12.0
const PLASMA_PER_BOX := 30.0
const LANE_WIDTH := 2.0
const BOSS_HP_SCALE := 6.0

var bricks: DefenseBricks
var player_body: Node3D
## func(amount: float) -> float: a ghost hit the player.
var hurt_player := Callable()

var field: TDField
var ghosts: DefenseGhosts
var waves: TDWaveDirector
var builder: TDBuilder
var towers: StandTowers
var lane_view: LaneView
var objective: TDObjective

var kind := ""
## [{id, door: Vector3, markers: Array[Vector3], opens: int}]
var lanes: Array = []
var seal_at := Vector3.ZERO
var boss: BaseGhost
var spawned := 0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 0x57A2D
	field = TDField.new()
	field.name = "TDField"
	field.time_source = func(b: Node3D, d: float) -> float: return EntityTime.delta_for(b, d)
	add_child(field)
	ghosts = DefenseGhosts.new()
	ghosts.name = "StandGhosts"
	ghosts.field = field
	ghosts.player = player_body
	ghosts.hurt_player = hurt_player
	add_child(ghosts)
	lane_view = LaneView.new()
	lane_view.name = "Lanes"
	add_child(lane_view)
	lane_view.visible = false
	builder = TDBuilder.new()
	builder.name = "TDBuilder"
	builder.refund_fraction = 0.65
	builder.salvage_fraction = 0.4
	builder.min_spacing = 2.4
	builder.min_agent_gap = 1.2
	field.add_child(builder)
	towers = StandTowers.new()
	towers.bricks = bricks
	towers.ghosts = ghosts
	towers.stock(builder)
	waves = TDWaveDirector.new()
	waves.name = "Waves"
	waves.field = field
	waves.container = self
	waves.auto_advance = true
	waves.set_seed(20261204)
	waves.factory = _make
	waves.configure = func(body: Node3D, agent: LaneAgent, g: SpawnGroup) -> void:
		ghosts.configure(body, agent, g)
		spawned += 1
		_watch(body as BaseGhost)
		if body == boss:
			_arm_boss(body as BaseGhost)
	waves.alive_count = alive
	add_child(waves)
	waves.build_started.connect(_on_build)
	waves.round_started.connect(func(i: int, _s: WaveSpec) -> void:
		reported.emit({"round": i, "phase": "combat"}))
	waves.round_cleared.connect(func(i: int) -> void:
		if kind == "defense" and i + 1 < waves.round_count():
			reported.emit({"round": i, "phase": "cleared"}))
	waves.all_rounds_cleared.connect(func() -> void:
		if kind == "defense":
			reported.emit({"phase": "done"}))


func is_running() -> bool:
	return kind != ""


## Start a stand. `p_lanes` as `lanes`; `rounds` the WaveSpecs; the Seal at
## `at` with `health` of `max_health` left; from round `from`.
func begin(p_kind: String, p_lanes: Array, rounds: Array[WaveSpec], at: Vector3,
		health: float, max_health: float, from := 0) -> void:
	finish(false)
	kind = p_kind
	lanes = p_lanes
	seal_at = at
	_set_graph(from)
	objective = TDObjective.new()
	objective.name = "Seal"
	objective.lane_node_id = &"seal"
	objective.max_health = max_health
	objective.attack_radius = 2.6
	objective.critical = true
	field.add_child(objective)
	objective.global_position = at
	if health < max_health:
		objective.take_damage(max_health - health)
	objective.damaged.connect(func(amount: float, _left: float) -> void: seal_hit.emit(amount))
	field.rebind()
	waves.rounds = rounds
	waves.start(from)
	lane_view.visible = true


## End the stand: the waves stop, every ghost of it left bursts (the Seal
## whole, the portal shut, or a checkpoint loaded), the lanes go.
func finish(burst := true) -> void:
	if waves != null:
		waves.stop()
	if burst and ghosts != null:
		for g in ghosts.ghosts.duplicate():
			if is_instance_valid(g) and g.phase != BaseGhost.Phase.GONE:
				g.queue_free()
		ghosts.ghosts.clear()
	if objective != null and is_instance_valid(objective):
		objective.queue_free()
	objective = null
	boss = null
	kind = ""
	if lane_view != null:
		lane_view.visible = false


## Ghosts of this stand still up (the waves' "is the round clear").
func alive() -> int:
	var n := 0
	for g in ghosts.ghosts:
		if is_instance_valid(g) and g.phase != BaseGhost.Phase.GONE:
			n += 1
	return n


func live_ghosts() -> Array:
	return ghosts.ghosts.filter(func(g) -> bool:
		return is_instance_valid(g) and (g as BaseGhost).phase != BaseGhost.Phase.GONE)


func open_lanes(round_index: int) -> Array:
	var out: Array = []
	for l in lanes:
		if int(l.get("opens", 0)) <= round_index:
			out.append(String(l.id))
	return out


func _on_build(i: int, seconds: float) -> void:
	_set_graph(i)
	reported.emit({"round": i, "phase": "build", "lanes": open_lanes(i)})
	var _s := seconds


## The lane graph with only the lanes open by round `i`: ghosts only come out
## of an open door, and only open lanes are drawn on the floor.
func _set_graph(i: int) -> void:
	var g := LaneGraph.new()
	var seal := g.add_node(seal_at, LaneGraph.NODE_OBJECTIVE, "seal")
	for l in lanes:
		if int(l.get("opens", 0)) > i:
			continue
		var d := g.add_node(l.door, LaneGraph.NODE_DOOR, String(l.id))
		var e := g.add_edge(d, seal)
		g.set_edge_marker_list(e, PackedVector3Array(l.get("markers", [])))
		g.set_edge_width(e, LANE_WIDTH)
	field.set_graph(g)
	lane_view.set_graph(g)


# --------------------------------------------------------------------------- ghosts

func _make(group: SpawnGroup, entry: SpawnEntry) -> Node3D:
	var k: StringName = entry.kind if entry != null else &""
	match k:
		&"boss":
			boss = _worn(&"boiler", BaseGhost.Archetype.BROOD, true)
			return boss
		&"barrel":
			return _worn(&"barrel", BaseGhost.Archetype.EXPLODER, false)
	return ghosts.make(group, entry)


## A ghost wearing one of the house's furniture builds.
func _worn(id: StringName, archetype: BaseGhost.Archetype, special: bool) -> BaseGhost:
	var seed_value := _rng.randi()
	var made := WornBuild.prop_for(bricks, id, seed_value)
	if made.is_empty():
		return null
	var g := BaseGhost.new()
	g.name = "Worn%s" % String(id).capitalize()
	g.matrix = ghosts.matrix
	g.collision_layer = Layers.PAWN
	g.collision_mask = 0
	g.archetype = archetype
	if special:
		g.ghost_class = BaseGhost.GhostClass.SPECIAL
	var prop: PossessablePropData = made.prop
	if id == &"boiler":
		prop.object_hp *= BOSS_HP_SCALE
	g.configure(prop)
	g.add_child(made.worn)
	g.set_meta(&"spec", {"worn": String(id), "seed": seed_value, "hp": prop.object_hp,
			"arch": int(archetype), "special": special})
	return g


## What it pays when it breaks and when it is put down; and, made, it is
## announced (the scene gives it an id every machine knows).
func _watch(g: BaseGhost) -> void:
	if g == null:
		return
	g.exposed.connect(func(_a: Vector3) -> void:
		var w := int(g.prop.weight) if g.prop != null else 0
		paid.emit(BRICKS_PER_SHELL[clampi(w, 0, 2)], 0.0, g))
	g.banished.connect(func(_a: Vector3) -> void: paid.emit(0.0, PLASMA_PER_BURN, g))
	g.captured.connect(func(_a: Vector3) -> void: paid.emit(0.0, PLASMA_PER_BOX, g))
	var spec: Dictionary = g.get_meta(&"spec", {})
	if spec.is_empty():
		spec = {"prop": String(g.prop.prop_id) if g.prop != null else "",
				"arch": int(g.archetype), "special": g.is_special()}
	ghost_made.emit(g, spec)


## A client's copy of a stand ghost from its spec (no mind, no lane: drawn
## from the host's snapshots). Null if the spec names nothing this has.
func make_copy(spec: Dictionary) -> BaseGhost:
	var g: BaseGhost
	if spec.has("worn"):
		var made := WornBuild.prop_for(bricks, StringName(spec.worn), int(spec.get("seed", 0)))
		if made.is_empty():
			return null
		g = BaseGhost.new()
		var prop: PossessablePropData = made.prop
		prop.object_hp = float(spec.get("hp", prop.object_hp))
		g.archetype = int(spec.get("arch", 0)) as BaseGhost.Archetype
		if bool(spec.get("special", false)):
			g.ghost_class = BaseGhost.GhostClass.SPECIAL
		g.configure(prop)
		g.add_child(made.worn)
	else:
		g = BaseGhost.new()
		g.archetype = int(spec.get("arch", 0)) as BaseGhost.Archetype
		if bool(spec.get("special", false)):
			g.ghost_class = BaseGhost.GhostClass.SPECIAL
		var pid := StringName(spec.get("prop", ""))
		var prop: PossessablePropData = null
		for p in ghosts.props.props:
			if p.prop_id == pid:
				prop = p
		if prop == null:
			g.configure_naked()
		else:
			g.configure(prop)
	g.matrix = ghosts.matrix
	g.collision_layer = Layers.PAWN
	g.collision_mask = 0
	return g


## The boss's brood: commons that come out when its boiler breaks, hunting
## the player (they have no lane).
func _arm_boss(g: BaseGhost) -> void:
	var b := g.get_node_or_null(^"GhostBehavior") as GhostBehavior
	if b == null:
		return
	b.brood_count = 4
	b.spawn_sink = func(_kind: StringName, at: Vector3) -> Node3D:
		var c := ghosts.make(null, null)
		if c == null:
			return null
		add_child(c)
		c.global_position = at + Vector3.UP * 0.8
		var cb := GhostBehavior.new()
		cb.name = "GhostBehavior"
		cb.ghost = c
		cb.mode = GhostBehavior.Mode.FREE_ROAM
		cb.player = player_body
		cb.damage_sink = func(t: Node, amount: float, _e: StringName) -> float:
			return float(hurt_player.call(amount)) if t == player_body and hurt_player.is_valid() else 0.0
		cb.rng = _rng
		cb.attack_damage = 8.0
		c.add_child(cb)
		ghosts.ghosts.append(c)
		_watch(c)
		return c


# --------------------------------------------------------------------------- rounds

## A round: `waves` as [lane, count, {kind: share}, delay, specials' chance].
static func round_spec(label: String, build: float, groups: Array) -> WaveSpec:
	var spec := WaveSpec.new()
	spec.label = label
	spec.build_seconds = build
	for w in groups:
		var g := spec.add_group()
		g.door_id = w[0]
		g.count = w[1]
		g.interval = Vector2(0.9, 1.6) if (w as Array).size() < 6 else w[5]
		g.delay = float(w[3])
		g.spread = 1.0
		g.elite_chance = float(w[4]) if (w as Array).size() > 4 else 0.0
		for k in (w[2] as Dictionary):
			g.add_kind(k, int(w[2][k]))
	return spec


## The holdout (HauntRun.md 10.4): a 15 s build, then the three ways in at
## once, for longer than the assembly takes, a Screamer late.
static func holdout_rounds() -> Array[WaveSpec]:
	var out: Array[WaveSpec] = []
	out.append(round_spec("They come for the Seal", 15.0, [
		[&"hall", Vector2i(10, 10), {&"melee": 0}, 0.0, 0.0, Vector2(3.0, 5.0)],
		[&"garden_w", Vector2i(8, 8), {&"melee": 2, &"thrower": 1}, 8.0, 0.0, Vector2(3.5, 5.5)],
		[&"garden_e", Vector2i(8, 8), {&"melee": 2, &"spirit": 1}, 16.0, 0.0, Vector2(3.5, 5.5)],
		[&"hall", Vector2i(1, 1), {&"melee": 0}, 40.0, 1.0],
	]))
	return out


## The defense (HauntRun.md 10.5): the portal from round 1, the coal chute
## from round 2, the cellar stair behind you from round 3, the boiler in 4.
static func defense_rounds() -> Array[WaveSpec]:
	var out: Array[WaveSpec] = []
	out.append(round_spec("Possessed bricks and cellar junk", 45.0, [
		[&"portal", Vector2i(10, 10), {&"melee": 3, &"barrel": 1}, 0.0]]))
	out.append(round_spec("Throwers and free spirits; the coal chute opens", 15.0, [
		[&"portal", Vector2i(8, 8), {&"melee": 2, &"thrower": 1}, 0.0],
		[&"chute", Vector2i(8, 8), {&"spirit": 2, &"thrower": 1}, 4.0]]))
	out.append(round_spec("Exploders and a Warden; the cellar stair opens", 15.0, [
		[&"portal", Vector2i(8, 8), {&"melee": 2, &"exploder": 1}, 0.0],
		[&"chute", Vector2i(6, 6), {&"melee": 2, &"barrel": 1}, 3.0],
		[&"stair", Vector2i(6, 6), {&"melee": 2, &"thrower": 1}, 6.0, 0.25]]))
	out.append(round_spec("THE BOILER", 15.0, [
		[&"portal", Vector2i(1, 1), {&"boss": 0}, 0.0],
		[&"portal", Vector2i(6, 6), {&"melee": 0}, 6.0],
		[&"chute", Vector2i(6, 6), {&"melee": 2, &"spirit": 1}, 8.0],
		[&"stair", Vector2i(6, 6), {&"melee": 2, &"exploder": 1}, 10.0]]))
	return out
