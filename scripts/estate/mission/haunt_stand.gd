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
##
## Rounds come from the budget spawn director (HauntRun.md 13.3): `begin_plan`
## rolls a mission's round plans (SpawnPlanner) at the tier and party, and the
## wave director paces them by what is alive. The doors are the lanes plus
## `walls` (13.4): spirits from anywhere round the Seal, each held frozen and
## hidden inside the wall behind a tell for TELL_SECONDS first. `begin` with
## hand-written WaveSpecs still works (no pacing, no tells).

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
## A walls spawn waits this long, frozen and hidden, behind its tell (13.4).
const TELL_SECONDS := 4.0
## The tower-possessing special (13.6): how often a live special may try, how
## close a tower must be, how long it holds one at most.
const POSSESS_EVERY := 6.0
const POSSESS_REACH := 9.0
const POSSESS_HOLD := 20.0
## It lets go when the tower is down to this share of its health (a brick
## build can fall well before its health is gone: DefenseBuild.dead_share).
const POSSESS_LEAVE_AT := 0.5
## A possessed tower turns on the team: a plasma bolt this often (world
## time), at the nearest player in range, else the nearest other tower.
const POSSESS_SHOT_EVERY := 1.4
const POSSESS_SHOT_RANGE := 14.0
const POSSESS_SHOT_DAMAGE := 10.0
const POSSESS_SHOT_SPEED := 14.0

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

## The tier and the party this stand was rolled for (HauntRun.md 13.1).
var tier: int = EstateDifficulty.MEDIUM
var party := 1
## Per round: the planner's roll ({spec, orders, preview, mods, health ...});
## empty for hand-written rounds.
var rolls: Array = []
var _pending_rolls: Array = []
## Walls spawns behind their tells: [{g, left, tell}].
var _seeps: Array = []
## Counters the gate reads: walls spawns made, and how many waited out a tell.
var seeps_made := 0
var seeps_told := 0
## Kinds made this stand (the gate checks door sizes): [{door, kind}].
var made_log: Array = []
## The tower a special holds, if any (13.6): {g, tower, left, hurt}.
var possessed := {}
## Chance a live special tries for a tower, per try (the tier's).
var possess_chance := 0.0
var possessions := 0
var _possess_in := POSSESS_EVERY
## Bolts a possessed tower has fired (the gate reads it).
var possessed_shots := 0
## func() -> Array: the players' bodies a possessed tower may shoot.
var player_bodies := Callable()
## func(body: Node3D, amount: float) -> float: a bolt hit a player.
var hurt_body := Callable()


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
		agent.speed *= EstateDifficulty.value("ghost_speed", tier) if not rolls.is_empty() else 1.0
		made_log.append({"door": "walls" if g.is_perimeter() else String(g.door_id),
				"kind": String(body.get_meta(&"kind", ""))})
		if g.is_perimeter() and not rolls.is_empty():
			_seep(body as BaseGhost, agent)
		spawned += 1
		_watch(body as BaseGhost)
		if body == boss:
			_arm_boss(body as BaseGhost)
	waves.alive_count = alive
	waves.time_scale = func() -> float: return EntityTime.world_scale
	waves.body_cost = func(b: Node3D) -> float:
		return EstateDifficulty.cost(String(b.get_meta(&"kind", "light"))) if is_instance_valid(b) else 0.0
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
	rolls = _pending_rolls
	_pending_rolls = []
	if rolls.is_empty():
		waves.early_share = 0.0
		waves.live_cap = 0.0
		possess_chance = 0.0
	made_log.clear()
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


## Start a stand from a mission's round plans (SpawnPlanner, HauntRun.md
## 13.3): `ctx` {tier, party, seed, wave_size, forced_mods}. Every round is
## rolled now from the seed (the same seed, the same stand), each with the
## modifiers the tier gives it; the wave director paces them.
func begin_plan(p_kind: String, p_lanes: Array, plan: Array, ctx: Dictionary, at: Vector3,
		health: float, max_health: float, from := 0) -> void:
	tier = int(ctx.get("tier", EstateDifficulty.MEDIUM))
	party = maxi(int(ctx.get("party", 1)), 1)
	var doors := spawn_doors(p_lanes)
	var mods := SpawnPlanner.mods_for(plan.size(), tier, int(ctx.get("seed", 0)), ctx.get("forced_mods", []))
	var specs: Array[WaveSpec] = []
	_pending_rolls = []
	for i in plan.size():
		var c := ctx.duplicate()
		c["round"] = i
		c["mods"] = mods[i]
		var r := SpawnPlanner.roll_round(plan[i], doors, c)
		_pending_rolls.append(r)
		specs.append(r.spec)
	if _pending_rolls.is_empty():
		_pending_rolls = []
	begin(p_kind, p_lanes, specs, at, health, max_health, from)
	waves.early_share = EstateDifficulty.value("early_share", tier)
	waves.live_cap = EstateDifficulty.value("live_cap", tier) * EstateScaling.value("ghost_count", party)
	possess_chance = EstateDifficulty.value("tower_possess", tier)


## The doors a planner spends at, from a stand's lanes: each lane with its
## size and weight, and the walls (HauntRun.md 13.4). Any map's lanes will do.
static func spawn_doors(p_lanes: Array) -> Array:
	var out: Array = []
	for l in p_lanes:
		out.append({"id": String(l.id), "size": String(l.get("size", "M")),
				"weight": float(l.get("weight", 1.0)), "opens": int(l.get("opens", 0))})
	out.append({"id": "walls", "walls": true, "size": "S", "weight": 0.0, "opens": 0})
	return out


## The planner's roll of round `i`, or {} (hand-written rounds).
func roll_of(i: int) -> Dictionary:
	return rolls[i] if i >= 0 and i < rolls.size() else {}


## Send the next wave now (the player's call early, HauntRun.md 13.3).
func call_early() -> bool:
	return waves.launch_next()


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
	_release_tower()
	for s in _seeps:
		if is_instance_valid(s.tell):
			s.tell.queue_free()
	_seeps.clear()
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
	var r := roll_of(i)
	var f := {"round": i, "phase": "build", "lanes": open_lanes(i)}
	if not r.is_empty():
		f["preview"] = String(r.preview)
		f["mods"] = (r.mods as Array).duplicate()
	reported.emit(f)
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
	var g: BaseGhost
	match k:
		&"boss":
			boss = _worn(&"boiler", BaseGhost.Archetype.BROOD, true)
			g = boss
		&"barrel":
			g = _worn(&"barrel", BaseGhost.Archetype.EXPLODER, false)
		&"light":
			g = ghosts.make(group, SpawnEntry.make(&"melee"), PossessablePropData.Weight.LIGHT) as BaseGhost
		&"medium":
			g = ghosts.make(group, SpawnEntry.make(&"melee"), PossessablePropData.Weight.MEDIUM) as BaseGhost
		&"heavy":
			g = ghosts.make(group, SpawnEntry.make(&"melee"), PossessablePropData.Weight.HEAVY) as BaseGhost
		&"special":
			var arch := &"thrower" if _rng.randf() < 0.4 else &"melee"
			g = ghosts.make(group, SpawnEntry.make(arch), -1, true) as BaseGhost
		_:
			g = ghosts.make(group, entry) as BaseGhost
	if g == null:
		return null
	g.set_meta(&"kind", String(k) if k != &"" else "light")
	if not rolls.is_empty():
		_toughen(g)
	return g


## The tier's and the party's health (HauntRun.md 13.1; EstateScaling), and
## the round's modifiers on the object layer (Armored).
func _toughen(g: BaseGhost) -> void:
	var m := EstateDifficulty.value("ghost_health", tier) * EstateScaling.value("ghost_health", party)
	var obj := m * float(roll_of(waves.index).get("health", 1.0))
	if g.prop != null:
		var p := g.prop.duplicate() as PossessablePropData
		p.object_hp = g.prop.get_object_hp() * obj
		g.prop = p
		if g.has_meta(&"spec"):
			var spec: Dictionary = g.get_meta(&"spec")
			spec["hp"] = p.object_hp
	g.common_ghost_hp *= m
	g.special_ghost_hp *= m


# --------------------------------------------------------------------------- the walls (13.4)

## A walls spawn: frozen, hidden and out of reach inside the wall behind a
## tell (frost and a cold light where it will come through) for TELL_SECONDS.
func _seep(g: BaseGhost, agent: LaneAgent) -> void:
	if g == null:
		return
	seeps_made += 1
	var tell := _tell_at(g.global_position)
	g.visible = false
	g.set_meta(&"seep_layer", g.collision_layer)
	g.collision_layer = 0
	agent.set_meta(&"seep_channel", agent.channel)
	agent.channel = &"seeping"
	if g.entity_time != null:
		g.entity_time.set_source(&"seep", 0.0)
	_seeps.append({"g": g, "agent": agent, "left": TELL_SECONDS, "tell": tell})


func _tell_at(at: Vector3) -> Node3D:
	var n := Node3D.new()
	n.name = "SeepTell"
	add_child(n)
	n.global_position = at
	var disc := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = 0.9
	m.bottom_radius = 0.9
	m.height = 0.05
	disc.mesh = m
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.7, 0.9, 1.0, 0.6)
	mat.emission_enabled = true
	mat.emission = Color(0.5, 0.8, 1.0)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	disc.material_override = mat
	disc.position = Vector3(0.0, 0.05, 0.0)
	n.add_child(disc)
	var light := OmniLight3D.new()
	light.light_color = Color(0.6, 0.85, 1.0)
	light.light_energy = 1.5
	light.omni_range = 3.5
	light.position = Vector3(0.0, 1.2, 0.0)
	n.add_child(light)
	return n


func _process(delta: float) -> void:
	var d := delta * EntityTime.world_scale
	var i := _seeps.size() - 1
	while i >= 0:
		var s: Dictionary = _seeps[i]
		s.left = float(s.left) - d
		var g: BaseGhost = s.g if is_instance_valid(s.g) else null
		if g == null or float(s.left) <= 0.0:
			if g != null:
				g.visible = true
				g.collision_layer = int(g.get_meta(&"seep_layer", Layers.PAWN))
				if g.entity_time != null:
					g.entity_time.clear_source(&"seep")
				if is_instance_valid(s.agent):
					(s.agent as LaneAgent).channel = (s.agent as LaneAgent).get_meta(&"seep_channel", DefenseGhosts.CH_SPIRIT)
				seeps_told += 1
			if is_instance_valid(s.tell):
				(s.tell as Node).queue_free()
			_seeps.remove_at(i)
		i -= 1
	if kind != "" and (waves.phase == TDWaveDirector.Phase.SPAWNING or waves.phase == TDWaveDirector.Phase.CLEARING):
		_tick_possess(d)


func seeping() -> int:
	return _seeps.size()


# --------------------------------------------------------------------------- specials in towers (13.6)

## Host: a live special now and then takes a tower near it (the tier's
## chance; never on easy or medium). One at a time. It hides inside, the tower
## glows, stops defending and shoots plasma at the team (players first, then
## other towers). It does not wear the tower down itself (a brick tower whose
## bricks are knocked out can fall long before its health is gone); when the
## team's hits bring it down to
## POSSESS_LEAVE_AT of its health (or after POSSESS_HOLD) the special comes out
## beside it, and the tower stands, damaged, to be repaired.
func _tick_possess(d: float) -> void:
	if not possessed.is_empty():
		var t: TDDamageable = possessed.get("tower") if is_instance_valid(possessed.get("tower")) else null
		possessed.left = float(possessed.get("left", 0.0)) - d
		if t == null or not is_instance_valid(possessed.get("g")) \
				or t.health_fraction() <= POSSESS_LEAVE_AT or float(possessed.left) <= 0.0:
			_release_tower()
			return
		possessed.shot_in = float(possessed.shot_in) - d
		if float(possessed.shot_in) <= 0.0:
			possessed.shot_in = POSSESS_SHOT_EVERY
			_possessed_shot(t)
		return
	if possess_chance <= 0.0:
		return
	_possess_in -= d
	if _possess_in > 0.0:
		return
	_possess_in = POSSESS_EVERY
	if _rng.randf() >= possess_chance:
		return
	for g in live_ghosts():
		var bg := g as BaseGhost
		if not bg.is_special() or bg == boss or bg.is_held() or bg.is_exposed():
			continue
		var t := _tower_near(bg.global_position)
		if t != null:
			possess_tower(bg, t)
			return


func _tower_near(at: Vector3) -> TDDamageable:
	var best: TDDamageable = null
	var best_d := POSSESS_REACH
	for b in field.blockers():
		var t := b as TDDamageable
		if t == null or not is_instance_valid(t) or t.health_fraction() <= POSSESS_LEAVE_AT + 0.1:
			continue
		var dd := t.global_position.distance_to(at)
		if dd < best_d:
			best = t
			best_d = dd
	return best


## `g` takes `t` (13.6). The gate calls it straight.
func possess_tower(g: BaseGhost, t: TDDamageable) -> void:
	_release_tower()
	possessions += 1
	g.visible = false
	g.set_meta(&"seep_layer", g.collision_layer)
	g.collision_layer = 0
	if g.entity_time != null:
		g.entity_time.set_source(&"possess", 0.0)
	var glow := OmniLight3D.new()
	glow.name = "PossessGlow"
	glow.light_color = Color(0.6, 1.0, 0.5)
	glow.light_energy = 3.0
	glow.omni_range = 4.0
	glow.position = Vector3(0.0, 1.5, 0.0)
	t.add_child(glow)
	# It stops defending while the special is in it (its own process off).
	var mode_was := t.process_mode
	t.process_mode = Node.PROCESS_MODE_DISABLED
	possessed = {"g": g, "tower": t, "left": POSSESS_HOLD, "glow": glow,
			"shot_in": POSSESS_SHOT_EVERY * 0.5, "mode_was": mode_was}
	t.set_meta(&"possessed", true)


## One bolt from the possessed tower `t`: at the nearest player in range, else
## the nearest other tower. Aimed where the target is; it can be dodged.
func _possessed_shot(t: TDDamageable) -> void:
	var from := t.global_position + Vector3(0.0, 2.2, 0.0)
	var target: Node3D = null
	var best := POSSESS_SHOT_RANGE
	var bodies: Array = player_bodies.call() if player_bodies.is_valid() else []
	for b in bodies:
		if is_instance_valid(b) and (b as Node3D).global_position.distance_to(from) < best:
			best = (b as Node3D).global_position.distance_to(from)
			target = b
	if target == null:
		for o in field.blockers():
			if o != t and is_instance_valid(o) and (o as Node3D).global_position.distance_to(from) < best:
				best = (o as Node3D).global_position.distance_to(from)
				target = o
	if target == null:
		return
	var aim := target.global_position + Vector3(0.0, 0.9, 0.0)
	var p := GhostProjectile.launch(self, from, (aim - from).normalized() * POSSESS_SHOT_SPEED)
	if p == null:
		return
	p.gravity = 0.0
	p.damage = POSSESS_SHOT_DAMAGE
	p.element_id = &"energy"
	p.victims.append(target)
	p.damage_sink = func(v: Node3D, amount: float, _e: StringName) -> float:
		if v is TDDamageable:
			return (v as TDDamageable).take_damage(amount)
		return float(hurt_body.call(v, amount)) if hurt_body.is_valid() else 0.0
	possessed_shots += 1


## The special comes out of its tower, beside it; the tower stays standing.
func _release_tower() -> void:
	if possessed.is_empty():
		return
	var g: BaseGhost = possessed.g if is_instance_valid(possessed.g) else null
	var t: Node3D = possessed.tower if is_instance_valid(possessed.tower) else null
	if is_instance_valid(possessed.glow):
		(possessed.glow as Node).queue_free()
	if t != null:
		t.remove_meta(&"possessed")
		t.process_mode = int(possessed.get("mode_was", Node.PROCESS_MODE_INHERIT)) as Node.ProcessMode
	if g != null:
		g.visible = true
		g.collision_layer = int(g.get_meta(&"seep_layer", Layers.PAWN))
		if g.entity_time != null:
			g.entity_time.clear_source(&"possess")
		if t != null:
			g.global_position = t.global_position + Vector3(1.5, 0.0, 0.0)
	possessed = {}


## A tower's whole health (a DefenseBuild's comes from its delegate, not
## `max_health`).
static func full_health(t: TDDamageable) -> float:
	return t.health() / maxf(t.health_fraction(), 0.001)


func tower_possessed() -> bool:
	return not possessed.is_empty()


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
