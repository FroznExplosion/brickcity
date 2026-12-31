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
## The player has boats of their own too, in any world: the boat item put down on
## the sea (`put_down`), taken up again with it in the hand (`take_up`). Wood in
## the hand mends a hull (`mend`).
##
## Where a boat was left, and the bricks shot out of it, are kept beside the
## world's saves (`<world>.boats`), by its berth. One that sank is gone: the
## design's lies whole at its berth again when the player has been away, the
## player's own is lost.
##
## Its bow is its node's -Z (SpaceStation's frame for a ship); a HEADING here is
## the design's yaw: 0 along +X, `facing` its basis.

const NEAR := 170.0         ## metres: made
const FAR := 320.0          ## ... and put away
const SPEED := 9.0          ## m/s ahead, flat out
const TURN := 0.55          ## radians a second, under way
const SUNK := 5.0
const SUNK_AFTER := 12.0    ## seconds under before it is given up
## Wood a brick mended takes, and how many go in a press.
const MEND_WOOD := 4
const MEND_AT_ONCE := 5
const REACH := 8.0

var host: Node
## [{"key", "at": Transform3D (the world's own frame), "home": the same, "gone":
## its bricks lost, "own": the player's, "seed", "wait": sunk, till they go away}]
var berths: Array = []
var live := {}              ## key -> Boat
var ghosts: GhostHulls = null
var steering: Boat = null
var hint := ""
var bumps := 0
var _in := 0.0
var _box: BoxShape3D
var _calm := {}             ## key -> 1 under a roof (a cave's water is still)
var _calm_in := 0.0
var _note_text := ""
var _note_left := 0.0


static func facing(heading: float) -> Basis:
	return Basis(Vector3.UP, heading - PI * 0.5)


static func bow(b: Basis) -> Vector3:
	return Vector3(-b.z.x, 0, -b.z.z).normalized()


func say(t: String) -> void:
	_note_text = t
	_note_left = 4.0
	hint = t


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
		var home := Transform3D(facing(float(b.get("yaw", 0.0))), Vector3(int(b.x) * 0.35, 0, int(b.z) * 0.35))
		berths.append({"key": key, "at": home, "home": home, "own": false, "seed": absi(key.hash()) % 97 + 1, "gone": PackedInt32Array()})
		_as_left(berths.back(), left.get(key))
	for key: String in left:
		if left[key] is Dictionary and bool(left[key].get("own", false)):
			berths.append({"key": key, "at": Transform3D.IDENTITY, "home": Transform3D.IDENTITY, "own": true,
					"seed": int(left[key].get("seed", 1)), "gone": PackedInt32Array()})
			_as_left(berths.back(), left[key])


## A berth's boat as the file has it: [x, z, turn] (before 2027), or {at, gone}.
func _as_left(b: Dictionary, was) -> void:
	var at = was.get("at") if was is Dictionary else was
	if at is Array and at.size() == 3:
		b.at = Transform3D(Basis(Vector3.UP, float(at[2])), Vector3(float(at[0]), 0, float(at[1])))
	if was is Dictionary and str(was.get("gone", "")) != "":
		b.gone = Marshalls.base64_to_raw(str(was.gone)).to_int32_array()


func close() -> void:
	let_go()
	for key in live.keys():
		_put_away(key)
	berths.clear()
	if ghosts != null:
		ghosts.free_space()
		ghosts = null


func save(path: String) -> void:
	if berths.is_empty() and not FileAccess.file_exists(path):
		return
	var out := {}
	for b: Dictionary in berths:
		_note(b)
		_note_gone(b)
		var at: Transform3D = b.at
		var e := {"at": [snappedf(at.origin.x, 0.01), snappedf(at.origin.z, 0.01), snappedf(_yaw(at.basis), 0.001)]}
		if not (b.gone as PackedInt32Array).is_empty():
			e["gone"] = Marshalls.raw_to_base64((b.gone as PackedInt32Array).to_byte_array())
		if b.own:
			e["own"] = true
			e["seed"] = b.seed
		out[b.key] = e
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(out))


## The bricks its boat has lost, into the berth.
func _note_gone(b: Dictionary) -> void:
	var boat: Boat = live.get(b.key)
	if boat != null and is_instance_valid(boat) and not bool(b.get("wait", false)):
		b.gone = boat.gone()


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
	for b: Dictionary in berths:
		if b.key == key:
			_note_gone(b)
	live.erase(key)
	_calm.erase(key)
	_steep.erase(boat)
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
	var boat := Boat.launch(host, int(b.seed), host.global_transform * at, ghosts, b.gone)
	boat.name = "Boat"
	# On the waves that are drawn: a clock of its own had it down in a trough
	# where the sea showed a crest, the water over its deck (2026-12-31).
	boat.wave_clock = _sea_time.bind(boat)
	live[b.key] = boat
	ShipRays.ships.append(boat)
	print("[boats] one at %s, %d bricks lost" % [b.key, (b.gone as PackedInt32Array).size()])


## The drawn sea's time (its near waves'), the boat's own running on without one.
func _sea_time(boat: Boat) -> float:
	var w = host.get("water")
	var s = w.get("sea") if w != null and is_instance_valid(w) else null
	if s != null and is_instance_valid(s) and s.get("near") != null:
		return float(s.near._time)
	return boat.wave_t + 1.0 / Engine.physics_ticks_per_second


# --- the player's own -----------------------------------------------------------

func _berth_of(boat: Boat) -> Dictionary:
	for b: Dictionary in berths:
		if live.get(b.key) == boat:
			return b
	return {}


## The boat item used: a boat of the player's own on the sea where `dir` from
## `from` (the world's frame) meets it, or as near to there as it has room. Lying
## across the way they look, to be stepped onto. False, and why (`hint`), if none.
func put_down(from: Vector3, dir: Vector3) -> bool:
	var sea := BrickWave.get_sea_level()
	var flat := Vector3(dir.x, 0, dir.z).normalized()
	var far := 6.0
	if dir.y < -0.02:
		far = clampf((from.y - sea) / -dir.y * Vector2(dir.x, dir.z).length(), 5.0, 14.0)
	var ahead := atan2(-flat.z, flat.x)
	for d in [far, far + 2.0, far - 2.0, far + 4.0, far + 7.0]:
		if d < 4.0:
			continue
		for turn in [PI * 0.5, PI * 0.25, -PI * 0.25, 0.0]:
			if turn == 0.0 and d < 10.0:
				continue   # (its stern would be on them)
			var at := Transform3D(facing(ahead + turn), Vector3(from.x + flat.x * d, 0, from.z + flat.z * d))
			if has_room(at):
				var b := {"key": "own%d" % (randi() & 0x3FFFFFFF), "at": at, "home": at, "own": true, "seed": randi() % 97 + 1, "gone": PackedInt32Array()}
				berths.append(b)
				_make(b)
				say("Your boat. Step onto it; %s takes the helm." % InputDefaults.prompt(&"helm"))
				return true
	say("No room for a boat here: it needs the sea, 2 m deep and 15 m long.")
	return false


## Water to float it all along its length, air over it, no other boat in it.
func has_room(at: Transform3D) -> bool:
	var sea := BrickWave.get_sea_level()
	for along in [-7.2, -3.6, 0.0, 3.6, 7.2]:
		for across in [-2.7, 0.0, 2.7]:
			var p: Vector3 = at * Vector3(across, 0, along)
			var x := floori(p.x / 0.35)
			var z := floori(p.z / 0.35)
			for y in [-1.8, -1.2, -0.5, 0.5, 1.5, 3.0]:
				if BrickTerrain.solid_at(x, floori((sea + y) / 0.14), z) != 0:
					return false
			if int(BrickFluid.fluid_at(Vector3(p.x, sea - 0.6, p.z))) != 1:
				return false
	for key in live:
		if host.to_local((live[key] as Boat).global_position).distance_to(Vector3(at.origin.x, sea, at.origin.z)) < 13.0:
			return false
	return true


## The boat along a ray (global), within REACH: {"boat", "point", "dist"} or {}.
func look(from: Vector3, dir: Vector3) -> Dictionary:
	if live.is_empty():
		return {}
	var hit := ShipRays.cast(host.get_world_3d().direct_space_state, PhysicsRayQueryParameters3D.create(from, from + dir * REACH, 1 | Layers.STRUCTURE))
	if hit.is_empty() or not (hit.get("ship") is Boat):
		return {}
	return {"boat": hit.ship, "point": hit.position, "dist": from.distance_to(hit.position)}


## The player's own taken up again. False if it is not theirs.
func take_up(boat: Boat) -> bool:
	var b := _berth_of(boat)
	if b.is_empty() or not b.own:
		say("This boat belongs here: only one you put down can be taken up.")
		return false
	if not boat.gone().is_empty():
		say("Mend it first: wood in the hand, right-click where it is broken.")
		return false
	_put_away(b.key)
	berths.erase(b)
	return true


## Bricks laid back into `boat` round `point`, for at most `wood` wood: what it
## took. Holes close from their rim (SpaceStation.restorable).
func mend(boat: Boat, point: Vector3, wood: int) -> int:
	if boat.gone().is_empty():
		return 0
	@warning_ignore("integer_division")
	var ids := boat.restorable(point, 3.0).slice(0, mini(MEND_AT_ONCE, wood / MEND_WOOD))
	if ids.is_empty():
		say("Nothing is broken just there." if wood >= MEND_WOOD else "It takes %d wood a brick." % MEND_WOOD)
		return 0
	var n := boat.restore(ids, point, 3.0).size()
	var left := boat.gone().size()
	say("Mended." if left == 0 else "%d bricks still missing." % left)
	return n * MEND_WOOD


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


## The sea cut out of the hulls where they are drawn this frame (Boat._process).
func _process(_dt: float) -> void:
	if _masked and host != null and not live.is_empty():
		HullMasks.update(live.values(), host._eye_render())


func _physics_process(dt: float) -> void:
	if host == null:
		return
	if _note_left > 0.0:
		_note_left -= dt
		if _note_left <= 0.0:
			_note_text = ""
			hint = ""
	if berths.is_empty() or host.pawn == null:
		if _masked:
			_masked = false
			HullMasks.update([], Vector3.ZERO)
		return
	var eye: Vector3 = host._eye()
	_in -= dt
	if _in <= 0.0:
		_in = 0.5
		for b: Dictionary in berths:
			_note(b)
			var far := Vector2(b.at.origin.x - eye.x, b.at.origin.z - eye.z).length()
			if bool(b.get("wait", false)):
				if far > NEAR + 20.0:
					b.erase("wait")
			elif not live.has(b.key) and far < NEAR:
				_make(b)
			elif live.has(b.key) and far > FAR and aboard() != live[b.key]:
				_put_away(b.key)
		_give_up_sunk()
	if live.is_empty():
		if _masked:
			_masked = false
			HullMasks.update([], Vector3.ZERO)
		hint = _note_text
		return
	_masked = true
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
		_ride(boat, dt)
		_shore(boat)
	if host.on_foot and is_instance_valid(host.pawn):
		GhostHulls.tick(host.pawn, boats, space)
	elif host.pawn.ghost != null:
		GhostHulls.get_off(host.pawn.body, host.pawn.ghost, space)
		host.pawn.ghost = null
	ShipCargo.tick(get_tree(), boats, space)
	var on := aboard()
	if steering != null and (on != steering or not host.on_foot):
		let_go()
	if steering != null and Input.is_action_just_pressed(&"jump"):
		let_go()
	var key_name := InputDefaults.prompt(&"helm")
	hint = _note_text if _note_text != "" or on == null else ("%s: let go of the helm    W S: engine    A D: rudder    %.0f km/h" % [key_name,
			absf(on.vel.dot(bow(on.global_basis))) * 3.6] if steering != null else "%s: take the helm" % key_name
			+ ("" if on.gone().is_empty() else "    Damaged: right-click it with wood to mend it"))


var _masked := false


## Under for good, nobody aboard: the design's is whole at its berth when the
## player comes again, their own is lost.
func _give_up_sunk() -> void:
	for b: Dictionary in berths.duplicate():
		var boat: Boat = live.get(b.key)
		if boat == null:
			continue
		var under: float = BrickWave.get_sea_level() - host.to_local(boat.global_position).y
		b["under"] = float(b.get("under", 0.0)) + 0.5 if under > SUNK and aboard() != boat else 0.0
		if float(b.under) < SUNK_AFTER:
			continue
		print("[boats] %s sunk" % b.key)
		_put_away(b.key)
		b.at = b.home
		b.gone = PackedInt32Array()
		b.under = 0.0
		b["wait"] = true
		if b.own:
			berths.erase(b)
			say("Your boat went down.")



## Engine and rudder, and a keel: it goes the way it points.
func _sail(boat: Boat, dt: float) -> void:
	var fwd := bow(boat.global_basis)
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
	boat.vel += fwd * go * SPEED * (1.0 - clampf(float(_steep.get(boat, 0.0)) * 2.6, 0.0, 0.65)) * HullFloat.DRAG * dt
	boat.vel -= side * boat.vel.dot(side) * minf(1.0, 1.6 * dt)
	if go == 0.0 and boat != steering:
		# Moored where it was left: the swell rocks it and does not carry it off.
		boat.vel.x *= exp(-1.5 * dt)
		boat.vel.z *= exp(-1.5 * dt)
	var want := turn * TURN * clampf(absf(ahead) / 3.0, 0.25, 1.0) * (-1.0 if ahead < -0.5 else 1.0)
	boat.ang.y = lerpf(boat.ang.y, want, minf(1.0, 2.5 * dt))


## The ocean's swell is higher than the city's sea, which the hull's own floating
## was made for: met at speed it threw the boat into the air and dropped it at 8 m/s.
## So whole and dry it rides the water's height under its length, and rolls less;
## holed and filling it is left to its weight.
const FOLLOW := 10.0        ## a second: how fast its height closes on the water's
const STEADY := 4.0         ## a second: taken off its rolling and pitching


func _ride(boat: Boat, dt: float) -> void:
	if boat.floats == null or boat.water_mass > boat.mass * 0.12 or boat.last_submerged <= 0.0 \
			and boat.global_position.y < BrickWave.get_sea_level() - SUNK:
		return
	var fwd := bow(boat.global_basis)
	var side := Vector3(-fwd.z, 0, fwd.x)
	var at := PackedVector2Array()
	for e: Vector2 in [Vector2(-5.5, 0), Vector2(-2.7, 0), Vector2.ZERO, Vector2(2.7, 0), Vector2(5.5, 0), Vector2(0, 2), Vector2(0, -2)]:
		var p := boat.global_position + fwd * e.x + side * e.y - boat.wave_from
		at.append(Vector2(p.x, p.z))
	var sea := BrickWave.get_sea_level()
	var now := BrickWave.sample_heights(at, boat.wave_t)
	var next := BrickWave.sample_heights(at, boat.wave_t + 0.1)
	var h := 0.0
	var rise := 0.0
	var ys := PackedFloat32Array()
	for i in at.size():
		var y := sea if is_nan(now[i]) else lerpf(now[i], sea, boat.calm)
		ys.append(y)
		h += y / at.size()
		rise += (0.0 if is_nan(next[i]) or is_nan(now[i]) else (next[i] - now[i]) * 10.0 * (1.0 - boat.calm)) / at.size()
	# (`rise` where it stands; and what it climbs by going on.)
	var slope := (ys[4] - ys[0]) / 11.0
	var across := (ys[5] - ys[6]) / 4.0
	rise += slope * boat.vel.dot(fwd)
	_steep[boat] = lerpf(float(_steep.get(boat, 0.0)), absf(slope), minf(1.0, dt * 1.5))
	var want := clampf(rise + (h - boat.calm_draft() - boat.global_position.y) * 4.0, -9.0, 9.0)
	boat.vel.y = lerpf(boat.vel.y, want, 1.0 - exp(-FOLLOW * dt))
	# It lies along the water: its deck stays over it, and does not whip about.
	var lie := (Vector3.UP - fwd * slope - side * across * 0.5).normalized()
	var turn := boat.global_basis.y.normalized().cross(lie) * 3.0
	var k := 1.0 - exp(-STEADY * dt)
	boat.ang.x = lerpf(boat.ang.x, turn.x, k)
	boat.ang.z = lerpf(boat.ang.z, turn.z, k)


var _steep := {}   ## boat -> how steep the sea it meets is, smoothed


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
	var g := boat.global_basis.orthonormalized()
	var b := Basis(-g.z, g.y, g.x)   # its length, up, its beam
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
