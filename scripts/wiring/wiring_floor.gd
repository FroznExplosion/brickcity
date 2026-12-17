class_name WiringFloor
extends RefCounted
## The floor traps of stage 5c step 3 (Docs/MineWiring.md 40.2, 41.3): tiles a
## plate thick, a stud square. Never names MineWiring: `w` is the wiring,
## untyped.
##
##   spike strip   powered, its spikes are up: whoever stands on it is hurt
##                 SPIKE_MELEES of a melee hit, again every SPIKE_EVERY ticks
##                 while they stay; unpowered, down (walk over it safely).
##   crumble tile  stepped on, it cracks and falls CRUMBLE_TICKS later (taken
##                 away, nothing dropped: it is gone, it does not grow back).
##                 It may hang over a gap from the ground or another crumble
##                 tile beside it; one whose holder fell crumbles too.
##   spring tile   stepped on (or its power turning on) it throws whoever is
##                 on it up -- or, set (RMB), up and forward along its facing.
##                 Again after SPRING_REST ticks.
##
## Damage numbers are placeholders (as the arrow's), not in the Armory Ledger.

const SPIKE_MELEES := 0.25
const CRUSH_MELEES := 0.5
const SPIKE_EVERY := 10
const CRUMBLE_TICKS := 10
const SPRING_REST := 10
const SPRING_UP := 9.0
const SPRING_FORWARD := 7.0
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const KIND_OF := {&"spike_strip": "spikes", &"crumble_tile": "crumble", &"spring_tile": "spring",
		&"glue_tile": "glue", &"ice_tile": "ice"}
## A glue tile's legs and an ice tile's grip (Pawn.floor_speed, floor_grip).
const GLUE_SPEED := 0.3
const ICE_GRIP := 0.08

## A probe's damage: (w, box AABB, melees) -> how many hurt.
static var hurt_fn := Callable()


static func kind(item: StringName) -> String:
	return str(KIND_OF.get(item, ""))


static func is_floor(item: StringName) -> bool:
	return KIND_OF.has(item)


## A crumble tile is held by ground under it, or ground or another crumble
## tile beside it at its plate (a walkway out over a gap).
static func held(w, c: Vector3i) -> bool:
	if w._solid(c + Vector3i.DOWN):
		return true
	for s in SIDES:
		if w._solid(c + s):
			return true
		var o = w._device_at(c + s)
		if o != null and w.devices.has(o) and w.devices[o].item == &"crumble_tile" \
				and not bool(w.devices[o].get("fell", false)):
			return true
	return false


# ---------------------------------------------------------------------------
# The tick (MineWiring._evaluate, after the traps kit)

static func evaluate(w, bodies: Array) -> void:
	var gone: Array[Vector3i] = []
	for c in w.devices.keys():
		if not w.devices.has(c):
			continue
		var d: Dictionary = w.devices[c]
		match kind(d.item):
			"spikes":
				var up: bool = w.power_in(c) > 0
				if up != bool(d.on):
					d.on = up
					d.timer = 0
					w._show_device(c)
				if up:
					if int(d.timer) <= 0:
						var n := hurt(w, spike_box(w, c), SPIKE_MELEES)
						d["hurt"] = int(d.get("hurt", 0)) + n
						d.timer = SPIKE_EVERY
					else:
						d.timer = int(d.timer) - 1
			"crumble":
				if int(d.timer) > 0:
					d.timer = int(d.timer) - 1
					if int(d.timer) == 0:
						gone.append(c)
				elif w._pressed(c, bodies) or _under_body(w, c, bodies) or not held(w, c):
					d.timer = CRUMBLE_TICKS
					d["cracked"] = true
					w._show_device(c)
			"spring":
				var p: bool = w.power_in(c) > 0
				var edge: bool = p and int(d.prev) == 0
				d.prev = 1 if p else 0
				if int(d.timer) > 0:
					d.timer = int(d.timer) - 1
				elif edge or w._pressed(c, bodies):
					var n := throw(w, c, d)
					if n > 0 or edge:
						d.timer = SPRING_REST
						d["thrown"] = int(d.get("thrown", 0)) + n
						d.on = true
						w._show_device(c)
				elif bool(d.on):
					d.on = false
					w._show_device(c)
	for c in gone:
		if w.devices.has(c):
			w.devices[c]["fell"] = true
			WiringDungeon.spend(w, c)   # a trap room's tile comes back (section 46)
			fall_look(w, c)
			w.remove_device(c, false)
	floors(w)


## How far round the feet a body stands (about a pawn's radius,
## Pawn.BODY_RADIUS 0.26 m).
const BODY_REACH := 0.25


## Is someone standing on a crumble tile, even partly: their footprint
## (BODY_REACH round the feet) over it, the feet at its top? A body is wider
## than a stud: one standing still where a tile fell was held up by the edges
## of the tiles round the hole and never dropped (section 46.7).
static func _under_body(w, c: Vector3i, bodies: Array) -> bool:
	var box: AABB = w.device_box(c)
	var top := box.end.y
	for p in bodies:
		var q: Vector3 = p
		if q.x >= box.position.x - BODY_REACH and q.x <= box.end.x + BODY_REACH \
				and q.z >= box.position.z - BODY_REACH and q.z <= box.end.z + BODY_REACH \
				and q.y >= top - 0.25 and q.y <= top + 0.5:
			return true
	return false


## What the floor under feet at `feet` (terrain frame) is: "glue", "ice" or "".
static func ground_of(w, feet: Vector3) -> String:
	var k := Vector3i(floori(feet.x / w._stud), floori((feet.y - 0.05) / w._plate), floori(feet.z / w._stud))
	var o = w._device_at(k)
	if o == null or not w.devices.has(o):
		return ""
	var g := kind(w.devices[o].item)
	return g if g == "glue" or g == "ice" else ""


## The pawns and their feet (terrain frame): the player on foot, creatures.
static func pawns(w) -> Array:
	var out := []
	var host = w.host
	if host == null:
		return out
	if bool(host.get("on_foot")) and host.get("pawn") != null and host.has_method("player_feet_local"):
		var feet: Vector3 = host.player_feet_local()
		if feet != Vector3.INF:
			out.append([host.pawn, feet])
	var mm = host.get("mobs")
	if mm != null and is_instance_valid(mm):
		for m in mm.mobs:
			if m == null or not is_instance_valid(m) or m.is_dead() or bool(m.get("far")) or m.get("pawn") == null:
				continue
			var f: Vector3 = m.feet()
			if f != Vector3.INF:
				out.append([m.pawn, f])
	return out


## Glue and ice under the pawns' feet set their legs and grip; stepping off
## puts them back (only those the wiring set: `w.floored`).
static func floors(w) -> void:
	var was: Dictionary = w.floored
	var now := {}
	for e in pawns(w):
		var p = e[0]
		var g := ground_of(w, e[1])
		if g == "":
			continue
		now[p.get_instance_id()] = p
		p.floor_speed = GLUE_SPEED if g == "glue" else 1.0
		p.floor_grip = ICE_GRIP if g == "ice" else 1.0
	for id in was:
		if not now.has(id) and is_instance_valid(was[id]):
			was[id].floor_speed = 1.0
			was[id].floor_grip = 1.0
	w.floored = now


## Where spikes reach: the tile and a little over it.
static func spike_box(w, c: Vector3i) -> AABB:
	var box: AABB = w.device_box(c)
	return AABB(box.position, Vector3(box.size.x, box.size.y + w._plate * 2.0, box.size.z))


## Hurt every body whose feet are in `box` (terrain frame) by `melees` of a
## melee hit, through the damage system -- or, `whole`, every body whose
## body (0.6 x 1.8 x 0.6 m over its feet) meets the box, leaving out those
## whose feet are at `skip_above` or higher (standing on what moves).
## Returns how many.
static func hurt(w, box: AABB, melees: float, whole := false, skip_above := INF) -> int:
	if hurt_fn.is_valid():
		return int(hurt_fn.call(w, box, melees, whole, skip_above)) if whole else int(hurt_fn.call(w, box, melees))
	var host = w.host
	if host == null:
		return 0
	var n := 0
	var pawns: Array = []
	if bool(host.get("on_foot")) and host.get("pawn") != null and host.has_method("player_feet_local"):
		var feet: Vector3 = host.player_feet_local()
		if feet != Vector3.INF and _meets(box, feet, whole, skip_above):
			pawns.append(host.pawn)
	var mm = host.get("mobs")
	if mm != null and is_instance_valid(mm):
		for m in mm.mobs:
			if m == null or not is_instance_valid(m) or m.is_dead() or bool(m.get("far")):
				continue
			var f: Vector3 = m.feet()
			if f != Vector3.INF and _meets(box, f, whole, skip_above) and m.get("pawn") != null:
				pawns.append(m.pawn)
	for p in pawns:
		var target := GunController._living(p)
		if target == null:
			continue
		var pk := DamagePacket.new(CombatScale.melee(1) * melees, null, null)
		pk.hit_position = p.chest() if p.has_method("chest") else Vector3.ZERO   # a Pawn is no Node3D
		pk.hit_normal = Vector3.UP
		DamageSystem.resolve(pk, target)
		n += 1
	return n


static func _meets(box: AABB, feet: Vector3, whole: bool, skip_above: float) -> bool:
	if not whole:
		return box.grow(0.1).has_point(feet + Vector3(0, 0.05, 0))
	if feet.y >= skip_above - 0.05:
		return false
	return AABB(feet - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 1.8, 0.6)).intersects(box)


## THE CRUSHER (section 42.1): a move's bricks going into a body hurt it
## CRUSH_MELEES -- a piston, a winch or a turntable driving a brick into
## someone. Those standing on the group's top ride it and are not hurt.
## `new_cells`: the cells the bricks go to; `top`: the group's top (m).
static func crush(w, new_cells: Array, top: float) -> int:
	if new_cells.is_empty():
		return 0
	var lo: Vector3i = new_cells[0]
	var hi: Vector3i = new_cells[0]
	for k: Vector3i in new_cells:
		lo = Vector3i(mini(lo.x, k.x), mini(lo.y, k.y), mini(lo.z, k.z))
		hi = Vector3i(maxi(hi.x, k.x), maxi(hi.y, k.y), maxi(hi.z, k.z))
	var stud: float = w._stud
	var plate: float = w._plate
	var box := AABB(Vector3(lo.x * stud, lo.y * plate, lo.z * stud),
			Vector3((hi.x - lo.x + 1) * stud, (hi.y - lo.y + 1) * plate, (hi.z - lo.z + 1) * stud)).grow(-0.02)
	var n := hurt(w, box, CRUSH_MELEES, true, top)
	w.crushed += n
	return n


## A spring tile throws what stands on it: up, or up and forward.
static func throw(w, c: Vector3i, d: Dictionary) -> int:
	var v := Vector3(0, SPRING_UP, 0)
	if int(d.setting) == 1:
		v += Vector3(SIDES[clampi(int(d.facing), 0, 3)]) * SPRING_FORWARD
	return WiringPipes.push(w, spike_box(w, c), v)


## RMB on a spring tile: up / up and forward.
static func use(w, c: Vector3i, d: Dictionary) -> bool:
	if d.item != &"spring_tile":
		return false
	d.setting = 1 - clampi(int(d.setting), 0, 1)
	w._show_device(c)
	return true


# ---------------------------------------------------------------------------
# Looks

static func build(w, root: Node3D, k: String, box: AABB, facing: int) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var body := StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = box.size
	shape.shape = bs
	shape.position = Vector3(0, box.size.y * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	match k:
		"spikes":
			w._add_box(root, Vector3(stud * 0.98, plate * 0.7, stud * 0.98), Vector3(0, plate * 0.35, 0),
					w._mat(Color(0.3, 0.3, 0.32), 0.6))
			var spikes := Node3D.new()
			spikes.name = "Spikes"
			root.add_child(spikes)
			var steel: StandardMaterial3D = w._mat(Color(0.75, 0.76, 0.8), 0.25)
			for ix in 3:
				for iz in 3:
					var cone := CylinderMesh.new()
					cone.top_radius = 0.0
					cone.bottom_radius = stud * 0.09
					cone.height = plate * 2.0
					cone.radial_segments = 4
					cone.rings = 1
					var mi := MeshInstance3D.new()
					mi.mesh = cone
					mi.material_override = steel
					mi.position = Vector3((ix - 1) * stud * 0.3, plate * 0.7, (iz - 1) * stud * 0.3)
					spikes.add_child(mi)
			spikes.position.y = -plate * 1.6
		"crumble":
			var tile: MeshInstance3D = w._add_box(root, Vector3(stud * 0.98, plate * 0.98, stud * 0.98), Vector3(0, plate * 0.49, 0),
					w._mat(Color(0.62, 0.55, 0.45), 0.85))
			tile.name = "Tile"
			var crack: MeshInstance3D = w._add_box(root, Vector3(stud * 0.9, plate * 0.05, stud * 0.06), Vector3(0, plate * 1.0, 0),
					w._mat(Color(0.12, 0.1, 0.08), 0.9))
			crack.name = "Crack"
			crack.rotation.y = 0.6
			crack.visible = false
		"glue", "ice":
			w._add_box(root, Vector3(stud * 0.98, plate * 0.98, stud * 0.98), Vector3(0, plate * 0.49, 0),
					w._mat(Color(0.78, 0.62, 0.15) if k == "glue" else Color(0.75, 0.88, 0.97), 0.85 if k == "glue" else 0.05))
		"spring":
			var turn := Node3D.new()
			turn.name = "Turn"
			turn.rotation.y = WiringTraps._yaw(facing)
			root.add_child(turn)
			w._add_box(turn, Vector3(stud * 0.98, plate * 0.4, stud * 0.98), Vector3(0, plate * 0.2, 0),
					w._mat(Color(0.3, 0.3, 0.32), 0.6))
			var pad: MeshInstance3D = w._add_box(turn, Vector3(stud * 0.8, plate * 0.35, stud * 0.8), Vector3(0, plate * 0.75, 0),
					w._mat(Color(0.25, 0.65, 0.3), 0.5))
			pad.name = "Glow"
			var arrow: MeshInstance3D = w._add_box(turn, Vector3(stud * 0.3, plate * 0.06, stud * 0.12), Vector3(stud * 0.2, plate * 0.96, 0),
					w._mat(Color(0.95, 0.95, 0.9), 0.4))
			arrow.name = "Arrow"


static func show(w, d: Dictionary, node: Node3D) -> void:
	match kind(d.item):
		"spikes":
			var sp := node.get_node_or_null("Spikes") as Node3D
			if sp != null:
				var to: float = 0.0 if bool(d.on) else -w._plate * 1.6
				if sp.is_inside_tree():
					sp.create_tween().tween_property(sp, "position:y", to, 0.08)
				else:
					sp.position.y = to
		"crumble":
			var cr := node.get_node_or_null("Crack") as Node3D
			if cr != null:
				cr.visible = bool(d.get("cracked", false))
		"spring":
			var turn := node.get_node_or_null("Turn") as Node3D
			if turn != null:
				turn.rotation.y = WiringTraps._yaw(int(d.facing))
			var a := node.get_node_or_null("Turn/Arrow") as Node3D
			if a != null:
				a.visible = int(d.setting) == 1
			var g := node.get_node_or_null("Turn/Glow") as MeshInstance3D
			if g != null:
				w.set_glow(g, 2.5 if bool(d.on) else 0.0)


## A crumbled tile's look falls away and fades (a node of its own, freed).
static func fall_look(w, c: Vector3i) -> void:
	var d: Dictionary = w.devices[c]
	var node = d.get("node")
	if node == null or not is_instance_valid(node) or not (node as Node3D).is_inside_tree():
		return
	var ghost := (node as Node3D).duplicate() as Node3D
	var body := ghost.get_node_or_null("Body")
	if body != null:
		body.queue_free()
	(node as Node3D).get_parent().add_child(ghost)
	var tw := ghost.create_tween()
	tw.tween_property(ghost, "position:y", ghost.position.y - 2.5, 0.6).set_ease(Tween.EASE_IN)
	tw.tween_callback(ghost.queue_free)


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match kind(d.item):
		"spikes":
			out.append("spikes up" if bool(d.on) else "spikes down")
			out.append("power %d" % w.power_in(c))
		"crumble":
			out.append("cracking" if bool(d.get("cracked", false)) else "whole -- for now")
		"spring":
			out.append("throws up and forward (RMB)" if int(d.setting) == 1 else "throws up (RMB)")
		"glue":
			out.append("glue: slows whoever walks on it")
		"ice":
			out.append("ice: whoever walks on it slides")
	return out
