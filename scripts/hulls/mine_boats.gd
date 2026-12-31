class_name MineBoats
extends Node
## The mine world's boats (Docs/WorldDesigner.md 10): the city's boat (Boat,
## Docs/Hulls.md 7) on the endless sea, one at every berth the world's design has
## (`design.boats`), made when the player comes near and put away when they are
## far. It is boarded as the city's is (GhostHulls: swim, jump or step onto it),
## and here it can be SAILED: H on its deck takes the helm, the walking keys are
## then its engine and rudder, H or jump lets go.
##
## What the city's boat never needed: the world is solid to it. Its hull, three
## boxes along its length, is asked of the world's physics each tick; where it
## meets rock it is pushed back out and loses its way.
##
## Where a boat was left is kept beside the world's saves (`<world>.boats`), by
## its berth; not what was shot out of it.

const NEAR := 170.0         ## metres: made
const FAR := 320.0          ## ... and put away
const SPEED := 9.0          ## m/s ahead, flat out
const TURN := 0.55          ## radians a second, under way
const SUNK := 5.0

var host: Node
var berths: Array = []      ## [{"key", "at": Transform3D (the world's own frame)}]
var live := {}              ## key -> Boat
var ghosts: GhostHulls = null
var steering: Boat = null
var hint := ""
var bumps := 0
var _in := 0.0
var _box: BoxShape3D
var _calm := {}             ## key -> 1 under a roof (a cave's water is still)
var _calm_in := 0.0


## The berths of a world's design; the places boats were left at from `path`.
func open(p_host: Node, design: Dictionary, path: String) -> void:
	host = p_host
	close()
	var left := {}
	if FileAccess.file_exists(path):
		var j = JSON.parse_string(FileAccess.get_file_as_string(path))
		if j is Dictionary:
			left = j
	for b: Dictionary in design.get("boats", []):
		var key := "%d,%d" % [int(b.x), int(b.z)]
		var at := Transform3D(Basis(Vector3.UP, float(b.get("yaw", 0.0))), Vector3(int(b.x) * 0.35, 0, int(b.z) * 0.35))
		var was = left.get(key)
		if was is Array and was.size() == 3:
			at = Transform3D(Basis(Vector3.UP, float(was[2])), Vector3(float(was[0]), 0, float(was[1])))
		berths.append({"key": key, "at": at})


func close() -> void:
	let_go()
	for key in live.keys():
		_put_away(key)
	berths.clear()
	if ghosts != null:
		ghosts.free_space()
		ghosts = null


func save(path: String) -> void:
	if berths.is_empty():
		return
	var out := {}
	for b: Dictionary in berths:
		_note(b)
		var at: Transform3D = b.at
		out[b.key] = [snappedf(at.origin.x, 0.01), snappedf(at.origin.z, 0.01), snappedf(_yaw(at.basis), 0.001)]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(out))


func _yaw(b: Basis) -> float:
	return atan2(-b.x.z, b.x.x)


## Where its boat is now, into the berth.
func _note(b: Dictionary) -> void:
	var boat: Boat = live.get(b.key)
	if boat != null and is_instance_valid(boat) and boat.is_inside_tree():
		var xf: Transform3D = host.global_transform.affine_inverse() * boat.global_transform
		if xf.origin.y > BrickWave.get_sea_level() - SUNK:
			b.at = xf


func _put_away(key: String) -> void:
	var boat: Boat = live.get(key)
	live.erase(key)
	_calm.erase(key)
	if boat == null or not is_instance_valid(boat):
		return
	if steering == boat:
		let_go()
	if host.pawn != null and is_instance_valid(host.pawn) and host.pawn.ghost == boat:
		GhostHulls.get_off(host.pawn.body, boat, host.get_world_3d().space)
		host.pawn.ghost = null
	ShipRays.ships.erase(boat)
	boat._free_ghost()   # now: its bodies must not outlive their space
	boat.queue_free()


func _make(b: Dictionary) -> void:
	if ghosts == null:
		ghosts = GhostHulls.new()
	var at: Transform3D = b.at
	# Its keel on the water, level.
	at = Transform3D(Basis(Vector3.UP, _yaw(at.basis)), Vector3(at.origin.x, BrickWave.get_sea_level() - 0.2, at.origin.z))
	b.at = at
	var boat := Boat.launch(host, absi((b.key as String).hash()) % 97 + 1, host.global_transform * at, ghosts)
	boat.name = "Boat"
	live[b.key] = boat
	ShipRays.ships.append(boat)
	print("[boats] one at %s" % b.key)


## The boat the player stands on, null for none.
func aboard() -> Boat:
	var p: Pawn = host.pawn
	if p == null or not is_instance_valid(p) or not host.on_foot or p.ghost == null:
		return null
	return p.ghost as Boat if is_instance_valid(p.ghost) else null


func take_helm() -> bool:
	var b := aboard()
	if b == null or steering != null:
		return false
	steering = b
	host.pawn.floor_speed = 0.0
	return true


func let_go() -> void:
	if steering == null:
		return
	steering = null
	if host.pawn != null and is_instance_valid(host.pawn):
		host.pawn.floor_speed = 1.0


func _physics_process(dt: float) -> void:
	if host == null or berths.is_empty() or host.pawn == null:
		return
	var eye: Vector3 = host._eye()
	_in -= dt
	if _in <= 0.0:
		_in = 0.5
		for b: Dictionary in berths:
			_note(b)
			var far := Vector2(b.at.origin.x - eye.x, b.at.origin.z - eye.z).length()
			if not live.has(b.key) and far < NEAR:
				_make(b)
			elif live.has(b.key) and far > FAR and aboard() != live[b.key]:
				_put_away(b.key)
	if live.is_empty():
		hint = ""
		return
	_calm_in -= dt
	if _calm_in <= 0.0:
		_calm_in = 0.4
		for key in live:
			var p: Vector3 = host.to_local((live[key] as Boat).global_position)
			_calm[key] = 1.0 if (BrickTerrain.surface_plate(floori(p.x / 0.35), floori(p.z / 0.35)) + 1) * 0.14 \
					> BrickWave.get_sea_level() + 1.0 else 0.0
	var boats := live.values()
	var space: RID = host.get_world_3d().space
	for key in live:
		var boat: Boat = live[key]
		# The waves are the sea's where the WORLD is, wherever the origin went.
		boat.wave_from = host.global_position
		boat.calm = move_toward(boat.calm, float(_calm.get(key, 0.0)), dt * 0.7)
		_sail(boat, dt)
		_shore(boat)
	if host.on_foot and is_instance_valid(host.pawn):
		GhostHulls.tick(host.pawn, boats, space)
	elif host.pawn.ghost != null:
		GhostHulls.get_off(host.pawn.body, host.pawn.ghost, space)
		host.pawn.ghost = null
	ShipCargo.tick(get_tree(), boats, space)
	HullMasks.update(boats, host._eye_render())
	var on := aboard()
	if steering != null and (on != steering or not host.on_foot):
		let_go()
	if steering != null and Input.is_action_just_pressed(&"jump"):
		let_go()
	var key_name := InputDefaults.prompt(&"helm")
	hint = "" if on == null else ("%s: let go of the helm    W S: engine    A D: rudder    %.0f km/h" % [key_name,
			absf(on.vel.dot(on.global_basis.x)) * 3.6] if steering != null else "%s: take the helm" % key_name)


## Engine and rudder, and a keel: it goes the way it points.
func _sail(boat: Boat, dt: float) -> void:
	var fwd := boat.global_basis.x
	fwd = Vector3(fwd.x, 0, fwd.z).normalized()
	var side := Vector3(-fwd.z, 0, fwd.x)
	var ahead := boat.vel.dot(fwd)
	var go := 0.0
	var turn := 0.0
	if boat == steering and boat.last_submerged > 0.0:
		var mv := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
		if thrust_for_test != Vector2.ZERO:
			mv = thrust_for_test
		go = -mv.y * (1.0 if mv.y < 0.0 else 0.45)
		turn = -mv.x
	# (Its water drag takes HullFloat.DRAG of its way a second.)
	boat.vel += fwd * go * SPEED * HullFloat.DRAG * dt
	boat.vel -= side * boat.vel.dot(side) * minf(1.0, 1.6 * dt)
	if go == 0.0 and boat != steering:
		# Moored where it was left: the swell rocks it and does not carry it off.
		boat.vel.x *= exp(-1.5 * dt)
		boat.vel.z *= exp(-1.5 * dt)
	var want := turn * TURN * clampf(absf(ahead) / 3.0, 0.25, 1.0) * (-1.0 if ahead < -0.5 else 1.0)
	boat.ang.y = lerpf(boat.ang.y, want, minf(1.0, 2.5 * dt))


## Set by a gate or probe in place of the keys.
var thrust_for_test := Vector2.ZERO


## The rock round it: pushed out of what its hull stands in.
func _shore(boat: Boat) -> void:
	if boat.recipe == null:
		return
	var m: Dictionary = boat.recipe.meta.boat
	var long := float(m.length) * 0.35
	var wide := float(m.beam) * 0.35
	if _box == null:
		_box = BoxShape3D.new()
	var state: PhysicsDirectSpaceState3D = host.get_world_3d().direct_space_state
	var mid := boat.global_transform * boat.cell_point(Vector3i(floori(int(m.length) * 0.5), 6, floori(int(m.beam) * 0.5)))
	var b := boat.global_basis.orthonormalized()
	var push := Vector3.ZERO
	var skip: Array[RID] = []
	if boat.shell_body != null:
		skip.append(boat.shell_body.get_rid())
	if host.pawn != null and is_instance_valid(host.pawn):
		skip.append(host.pawn.body.get_rid())
	for part: Array in [[-0.32, 1.0], [0.05, 1.0], [0.36, 0.55]]:   # stern, middle, bow
		_box.size = Vector3(long * 0.34, 1.3, wide * float(part[1]))
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = _box
		q.collision_mask = 1
		q.exclude = skip
		var c := mid + b.x * long * float(part[0])
		q.transform = Transform3D(b, c)
		var hits := state.collide_shape(q, 6)
		if hits.is_empty():
			continue
		# Each pair: a point of the hull inside the rock, and the rock's face
		# nearest it: out is from the first to the second.
		var out := Vector3.ZERO
		for i in range(0, hits.size() - 1, 2):
			var d := hits[i + 1] - hits[i]
			d.y = 0.0
			if d.length() > out.length():
				out = d
		if out.length() < 0.02:
			# Deep in: away from the middle of what it touches.
			for p in hits:
				out += Vector3(c.x - p.x, 0, c.z - p.z)
			out = out.normalized() * 0.1
		push += out.limit_length(0.35)
		boat.ang.y += clampf((c - mid).cross(out).y * 0.12, -0.15, 0.15)
	if push == Vector3.ZERO:
		return
	bumps += 1
	boat.global_position += push.limit_length(0.35)
	var n := push.normalized()
	var into := boat.vel.dot(n)
	if into < 0.0:
		boat.vel -= n * into * 1.2


func _exit_tree() -> void:
	for key in live.keys():
		var boat: Boat = live[key]
		if is_instance_valid(boat):
			ShipRays.ships.erase(boat)
			boat._free_ghost()
	if ghosts != null:
		ghosts.free_space()
		ghosts = null
