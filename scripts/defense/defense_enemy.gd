class_name DefenseEnemy
extends Node
## One enemy of the defense scene (Docs/Defense.md 2): the game's Pawn as the
## body -- so the player's gun hits it like any soldier, through its HealthPool --
## and the tower-defense module's LaneAgent as the route. The agent runs advisory
## (drive_body false): it says where to go and stops at walls to hit them; this
## turns that into the pawn's walk intent, so the move is the Pawn's own
## (floor, steps, collisions), the same for every brain.
##
## Lives under the pawn's body, beside the LaneAgent the module's spawner puts
## there. Dead, it drops the agent at once (a corpse is not a wave member: the
## round must not wait for it and towers must not shoot it), tips over, and goes.

signal died(enemy: DefenseEnemy)

## The kinds a wave may hold. speed is x Pawn.WALK_SPEED; damage is per swing
## at a wall or the core.
const KINDS := {
	&"walker": {"hp": 60.0, "speed": 0.75, "damage": 14.0, "every": 0.9, "scale": 1.0,
			"bounty": 8.0, "shirt": Color(0.13, 0.35, 0.68)},
	&"runner": {"hp": 32.0, "speed": 1.35, "damage": 8.0, "every": 0.6, "scale": 0.85,
			"bounty": 10.0, "shirt": Color(0.93, 0.75, 0.10)},
	&"brute": {"hp": 320.0, "speed": 0.5, "damage": 45.0, "every": 1.4, "scale": 1.45,
			"bounty": 35.0, "shirt": Color(0.45, 0.07, 0.08)},
}
const TEAM := 2
const GONE_AFTER := 1.6

var kind := &"walker"
var pawn: Pawn
var agent: LaneAgent
var look: Node3D
var bounty := 0.0
var dead := false
var _t := 0.0
var _die_t := 0.0
var _walk_speed := 1.0


## A body the module's spawner can take: built in `holder` (Pawn.spawn adds it
## there) and taken out again, because the spawner adds it where it wants it.
static func make_body(holder: Node, p_kind: StringName) -> CharacterBody3D:
	var def: Dictionary = KINDS.get(p_kind, KINDS[&"walker"])
	var p := Pawn.spawn(holder, Vector3(0.0, -100.0, 0.0), TEAM, true, float(def.hp))
	var e := DefenseEnemy.new()
	e.name = "DefenseEnemy"
	e.kind = p_kind
	e.pawn = p
	e.bounty = float(def.bounty)
	p.no_crouch = true
	p.move_mult = float(def.speed)
	e._walk_speed = Pawn.WALK_SPEED * float(def.speed)
	var look := MobLooks.zombie()
	var shirt := look.get_node_or_null(^"torso") as MeshInstance3D
	if shirt != null:
		var m := (shirt.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
		m.albedo_color = def.shirt
		shirt.material_override = m
	# Drawn like the bricks round it (DefenseLooks.as_brick): MobLooks' colours
	# taken as filament colours, on copies of its materials.
	DefenseLooks.match_bricks(look)
	look.scale = Vector3.ONE * float(def.scale)
	e.look = look
	p.body.add_child(e)
	p.body.add_child(look)
	look.position = Vector3.DOWN * p.stand_height * 0.5
	if float(def.scale) != 1.0:
		p.resize(Pawn.BODY_HEIGHT * float(def.scale), Pawn.BODY_RADIUS * float(def.scale))
		look.position = Vector3.DOWN * p.stand_height * 0.5
	p.health.died.connect(e._on_died)
	holder.remove_child(p.body)
	return p.body


## After the spawner has put the body at its door and launched the agent.
func take_agent(a: LaneAgent, feet: Vector3) -> void:
	var def: Dictionary = KINDS.get(kind, KINDS[&"walker"])
	agent = a
	agent.drive_body = false
	agent.speed = _walk_speed
	agent.attack_damage = float(def.damage)
	agent.attack_interval = float(def.every)
	agent.separation_radius = Pawn.BODY_RADIUS * 3.0 * float(def.scale)
	pawn.place(feet)


func _physics_process(delta: float) -> void:
	if dead:
		_die_t += delta
		if look != null:
			look.rotation.z = minf(_die_t / 0.45, 1.0) * PI * 0.5
		if _die_t > GONE_AFTER and is_instance_valid(pawn.body):
			pawn.body.queue_free()
		return
	if agent == null or not is_instance_valid(agent):
		pawn.intents.move = Vector3.ZERO
		return
	var v := agent.desired_velocity
	v.y = 0.0
	pawn.intents.move = (v / maxf(_walk_speed, 0.01)).limit_length(1.0)
	_t += delta
	var bv := pawn.body.velocity
	var speed := Vector2(bv.x, bv.z).length()
	if look != null:
		MobLooks.swing(look, _t, speed)
		var face := v
		var target := agent.target_blocker as Node3D
		if target == null:
			target = agent.target_objective
		if target != null and is_instance_valid(target) and speed < 0.3:
			face = target.global_position - pawn.feet()
		if Vector2(face.x, face.z).length() > 0.05:
			look.rotation.y = lerp_angle(look.rotation.y, atan2(-face.x, -face.z),
					minf(1.0, delta * 8.0))


func _on_died() -> void:
	if dead:
		return
	dead = true
	pawn.intents.move = Vector3.ZERO
	if agent != null and is_instance_valid(agent):
		agent.queue_free()
	agent = null
	for c in pawn.body.get_children():
		if c is CollisionShape3D:
			(c as CollisionShape3D).set_deferred(&"disabled", true)
	pawn.body.collision_layer = 0
	died.emit(self)
