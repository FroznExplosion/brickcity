class_name PlanetPieces
extends Node3D

## What comes loose from a planet building (Docs/Planets.md 11.11, D2): each
## group the structure solve lets go (BrickWorld.solve_structure, the city's
## call) cut out of the building's chunk into a chunk of its own
## (split_island) and let fall as one rigid body -- toward the planet's centre,
## not world -Y: the planet's towns stand anywhere on the sphere and the
## floating origin only translates (PlanetFrame), so up is Gravity.up_at here,
## never +Y. That is why this is not IslandManager: it is written for the flat
## city's up throughout (landing normals, support rays, crumbs, the heap).
## A piece lands on the ground or the building and, still, is frozen there.
##
## Step 2: a hard landing breaks it (the city's rule: joints sheared at its
## contacts, what is no longer joined comes away); a group of DEBRIS_MAX_BLOCKS
## or fewer is crumbs (PlanetCrumbs), not a piece; and a cap -- MAX_MOVING
## moving, MAX_PIECES kept, the oldest settled one out of sight shrunk away.
##
## Step 3: hits on a piece (`damage`, the city's IslandManager.damage): a round
## chips, ordnance blasts, its killed bricks thrown as crumbs; what is no longer
## joined comes away; what rested on the bricks taken is woken.
##
## Step 4: a whole building handed over as one piece (`adopt`, the city's
## CityScene._topple): its chunk as it is, nothing copied.
##
## Step 5: the AI told where pieces lie (`ground_changed`: a piece settled,
## woken, hit or gone -- the nav regions sync and forget the box).
##
## Not yet (D2's next steps): the city's snap preferences.

## A falling piece's weight, as the city's debris (IslandManager.DEBRIS_GRAVITY):
## a brick model falls faster than a building would, at this scale.
const GRAVITY_SCALE := 1.6
## Still for this long, slower than these: frozen where it lies.
const SETTLE_SPEED := 0.15
const SETTLE_SPIN := 0.2
const SETTLE_MS := 700
## The city's landing rule (IslandManager): a drop of IMPACT_DELTA in a tick,
## after IMPACT_FALL_TICKS over IMPACT_MIN_SPEED, MAX_IMPACTS a piece at most.
const IMPACT_MIN_SPEED := IslandManager.IMPACT_MIN_SPEED
const IMPACT_DELTA := IslandManager.IMPACT_DELTA
const IMPACT_FALL_TICKS := IslandManager.IMPACT_FALL_TICKS
const MAX_IMPACTS := IslandManager.MAX_IMPACTS
const MIN_IMPACT_BLOCKS := IslandManager.MIN_IMPACT_BLOCKS
const SHEAR_CONTACTS_MAX := IslandManager.SHEAR_CONTACTS_MAX
const SHEAR_MAX_BLOCKS := IslandManager.SHEAR_MAX_BLOCKS
const IMPACT_RADIUS := IslandManager.IMPACT_RADIUS
const IMPACT_RADIUS_MAX := IslandManager.IMPACT_RADIUS_MAX
## A long piece SNAPS across where it lands (IslandManager._snap_across).
const BREAK_MIN_DROP := IslandManager.BREAK_MIN_DROP
const BREAK_MIN_LENGTH := IslandManager.BREAK_MIN_LENGTH
const BREAK_MIN_PIECE := IslandManager.BREAK_MIN_PIECE
const BREAK_SPACING := IslandManager.BREAK_SPACING
const BREAK_PLANES_MAX := IslandManager.BREAK_PLANES_MAX
const BREAK_THICKNESS := IslandManager.BREAK_THICKNESS
## This many bricks or fewer: crumbs, not a piece.
const DEBRIS_MAX_BLOCKS := IslandManager.DEBRIS_MAX_BLOCKS
## The cap: moving at once, and kept in all.
const MAX_MOVING := IslandManager.MAX_MOVING
const MAX_PIECES := 160
## Settable: the mine world keeps every piece (Docs/TerrainCollapse.md 5).
var max_pieces := MAX_PIECES
var debris_max := DEBRIS_MAX_BLOCKS
## Draw each piece's open studs with it (the mine world: a piece of ground
## shows its studs as the ground does; the city draws studs apart).
var studs := false
## Throw the bricks a hit kills as crumbs (the planet); false: they are
## simply gone, and only what is left of the piece moves (the mine world).
var throw_killed := true
## No piece moves faster than this (m/s): the mine world sets the city's
## (IslandManager.MAX_DEBRIS_SPEED). A planet's pieces: no cap.
var max_speed := INF
## Fast pieces look a tick ahead and stop AT what they are about to hit
## (_sweep). The mine world: its ground is boxes, many of them two studs
## across, and a piece that lands a third of a metre inside one is pushed out
## of its side, into the next, and on down through the ground (Docs/
## TerrainCollapse.md 8.5). Deeper boxes do not help, nor does the engine's own
## continuous collision for a piece of many bricks.
var sweep := false
## ...from this far into it a tick (m): under it the solver pushes a piece
## back out of the top by itself.
const SWEEP_MIN := 0.1
## A woken piece that has moved this far (m) wakes what lay on it.
const RIPPLE_MOVE := 0.1
## A piece over the cap shrinks away over this long (never a pop).
const FADE_MS := 600

class Piece:
	var chunk := -1
	var body: RigidBody3D = null
	var local_com := Vector3.ZERO
	var bricks := 0
	## Where it is on the planet: put back after a floating-origin shift.
	var planet_local := Transform3D.IDENTITY
	var slow_since := 0
	var settled := false
	var born_ms := 0
	## Its mesh, made on a worker: [task id, [mesh]], empty once hung;
	## [-1] while its bake is on a worker (_start_mesh).
	var job: Array = []
	## What draws it: its own mesh, or a toppled building's bands (a Node3D).
	var mesh_node: Node3D = null
	## The landing rule's state.
	var prev_speed := 0.0
	var fall_ticks := 0
	var impacts := 0
	## Over the cap: shrinking since (ms), 0 while kept.
	var fading_since := 0
	## Woken where it lay (_wake): its box and its body's place then, in the
	## planet's frame. Once it has moved off, what lay on it is woken too.
	var ripple := false
	var ripple_box := AABB()
	var ripple_at := Vector3.ZERO
	## Its building's storey lines, in plates of the building's grid (which
	## split_island keeps): where a landing prefers to snap it (_snap_across).
	var lines := PackedInt32Array()
	## Cracks a landing put across its X or Z (cell planes, chunk-local): it is
	## parted along them (crack_components), then they are forgotten.
	var cracks_x := PackedInt32Array()
	var cracks_z := PackedInt32Array()

## The ground changed where `box` (world) is: a piece settled there, woke, was
## hit or went. The scene's AI syncs its regions and forgets the box (setup_ai).
signal ground_changed(box: AABB)
## A piece's mesh was hung on its body (made, or made again after a hit): the
## mine world paints its sky light on it (MineSkyLit).
signal mesh_hung(p: Piece)

var bricks: BrickWorld
var planet: Node3D
var brick_material: Material
var pieces: Array[Piece] = []
var made := 0
var spin_inherited := 0   ## groups shed with a turning parent's v + w x r (shed)
var settled_count := 0
var crumbs: PlanetCrumbs
## Counters, for the gates: hard landings, the pieces they broke off, the
## groups that went to crumbs (small / over the cap), pieces faded off the cap.
var landings := 0
## Bricks hard landings sheared loose where they touched (PIECE_SHEAR, peeled).
var sheared := 0
var snaps := 0
var broke_off := 0
var crumbed_small := 0
var crumbed_cap := 0
var faded := 0
## Hits that killed bricks, the bricks they killed, settled pieces woken.
var hits := 0
var hit_killed := 0
var woken := 0
var toppled := 0
## Laid again from a save (restore).
var restored := 0


func setup(world: BrickWorld, p: Node3D, material: Material) -> void:
	bricks = world
	planet = p
	brick_material = material
	crumbs = PlanetCrumbs.new()
	add_child(crumbs)
	crumbs.setup(p)


## Cut each group of `groups` (block ids of `source`) out into a falling piece,
## moving at `linear` (world) -- or into crumbs, when it is small or the cap is
## full. Returns how many pieces were made.
##
## `angular` and `pivot`: the turning body the groups leave, and its world
## centre of mass (IslandManager.centre_of_mass). Each group then moves at
## v + w x r from its own box centre and keeps the turn, as
## IslandManager.spawn's spin_pivot: the end of a swinging piece that snaps
## off flies out on the swing instead of at the speed of the piece's middle.
func shed(source: int, groups: Array, linear := Vector3.ZERO,
		lines := PackedInt32Array(), angular := Vector3.ZERO,
		pivot := Vector3.INF) -> int:
	var n := 0
	var spin := pivot.is_finite() and angular != Vector3.ZERO
	var base := linear
	for g in groups:
		var ids: PackedInt32Array = g
		if ids.is_empty():
			continue
		linear = base
		if spin:
			var at := (bricks.get_chunk_transform(source)
					* bricks.get_blocks_box(source, ids)).get_center()
			linear = base + angular.cross(at - pivot)
			spin_inherited += 1
		if ids.size() <= debris_max or moving() >= MAX_MOVING:
			if ids.size() <= debris_max:
				crumbed_small += 1
			else:
				crumbed_cap += 1
			_crumble(source, ids, linear)
			continue
		var split: Dictionary = bricks.split_island(source, ids)
		if split.is_empty():
			continue
		var p := Piece.new()
		p.chunk = int(split.chunk)
		p.local_com = split.local_com
		p.bricks = ids.size()
		p.born_ms = Time.get_ticks_msec()
		p.lines = lines
		bricks.set_chunk_anchored(p.chunk, false)
		var body := RigidBody3D.new()
		body.mass = maxf(float(split.mass) * IslandManager.MASS_SCALE, 0.5)
		body.gravity_scale = 0.0
		body.collision_layer = Layers.FALLING
		body.collision_mask = Layers.FALLING_MASK
		body.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		# Where it touched, for a landing (IslandManager.MAX_CONTACTS).
		body.contact_monitor = true
		body.max_contacts_reported = IslandManager.MAX_CONTACTS
		# Shapes before the body joins a space (IslandManager.spawn's note).
		bricks.add_chunk_shapes(body.get_rid(), p.chunk, p.local_com, true,
				ids.size() >= IslandManager.MERGE_FALLING_BLOCKS)
		add_child(body)
		body.global_transform = bricks.get_chunk_transform(p.chunk) \
				* Transform3D(Basis(), p.local_com)
		body.linear_velocity = linear
		if spin:
			body.angular_velocity = angular
		p.body = body
		p.prev_speed = linear.length()
		p.planet_local = planet.global_transform.affine_inverse() * body.global_transform
		_start_mesh(p)
		pieces.append(p)
		made += 1
		n += 1
	_cap()
	return n


## A whole chunk made a falling piece as it is -- a building toppling (the
## city's CityScene._topple: nothing copied, no split_island). `carried` is
## what draws it now (its bands, placed as the chunk is); it rides the body
## until the piece is first drawn again, and casts its own shadow meanwhile.
## The caller has freed the building's collision FIRST: a body that starts
## inside it is thrown by the solver.
func adopt(chunk: int, carried: Node3D, lines := PackedInt32Array()) -> Piece:
	var p := Piece.new()
	p.chunk = chunk
	p.lines = lines
	p.local_com = bricks.get_chunk_com(chunk)
	p.bricks = bricks.get_alive_block_count(chunk)
	p.born_ms = Time.get_ticks_msec()
	bricks.set_chunk_anchored(chunk, false)
	var xf := bricks.get_chunk_transform(chunk)
	var body := RigidBody3D.new()
	body.mass = maxf(bricks.get_chunk_mass(chunk) * IslandManager.MASS_SCALE, 0.5)
	body.gravity_scale = 0.0
	body.collision_layer = Layers.FALLING
	body.collision_mask = Layers.FALLING_MASK
	body.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	body.contact_monitor = true
	body.max_contacts_reported = IslandManager.MAX_CONTACTS
	bricks.add_chunk_shapes(body.get_rid(), chunk, p.local_com, true,
			p.bricks >= IslandManager.MERGE_FALLING_BLOCKS)
	add_child(body)
	body.global_transform = xf * Transform3D(Basis(), p.local_com)
	p.body = body
	p.planet_local = planet.global_transform.affine_inverse() * body.global_transform
	if carried != null:
		carried.reparent(body, false)
		carried.transform = Transform3D(Basis(), -p.local_com)
		for n in carried.find_children("*", "GeometryInstance3D", true, false):
			(n as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		# Drawn by the bands until it is first drawn again: then they go.
		p.mesh_node = carried
	pieces.append(p)
	made += 1
	toppled += 1
	return p


## `ids` of `source` thrown as crumbs, then cut out and freed.
func _crumble(source: int, ids: PackedInt32Array, linear: Vector3) -> void:
	crumbs.throw(bricks, source, ids, linear)
	var cut: Dictionary = bricks.split_island(source, ids)
	if not cut.is_empty():
		bricks.release_chunk(int(cut.chunk))


## Over MAX_PIECES: the oldest settled piece the camera cannot see shrinks away.
func _cap() -> void:
	var kept := 0
	for p in pieces:
		if p.fading_since == 0:
			kept += 1
	if kept <= max_pieces:
		return
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	for p in pieces:
		if kept <= max_pieces:
			break
		if not p.settled or p.fading_since != 0 or not is_instance_valid(p.body):
			continue
		if cam != null and not cam.is_position_behind(p.body.global_position) \
				and cam.global_position.distance_to(p.body.global_position) < 60.0:
			continue
		p.fading_since = Time.get_ticks_msec()
		kept -= 1


## Its arrays here, its GPU mesh on a worker -- the planet's bands' way
## (PlanetBuildings._draw_band): a mesh made on the main thread is ~9 ms. A
## chunk not baked yet (a fresh split) is baked on a worker first, as the
## city's islands are (IslandManager: never bake on the main thread) -- here
## that was the big half's 14 ms on a landing's break -- and `_hang_mesh`
## comes back for the arrays when it is ready.
func _start_mesh(p: Piece) -> void:
	if not bricks.bake_ready(p.chunk):
		bricks.bake_chunk_async(p.chunk)
		p.job = [-1]
		return
	var arrays: Array = bricks.build_chunk_mesh(p.chunk)
	if arrays.is_empty():
		return
	var holder := [null]
	var task := WorkerThreadPool.add_task(func() -> void:
			var m := ArrayMesh.new()
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, IslandManager.UPLOAD_COMPRESS)
			holder[0] = m, false, "planet piece")
	p.job = [task, holder]


func _hang_mesh(p: Piece) -> void:
	if not p.job.is_empty() and int(p.job[0]) < 0:
		if bricks.bake_ready(p.chunk):
			p.job = []
			_start_mesh(p)
		return
	if p.job.is_empty() or not WorkerThreadPool.is_task_completed(int(p.job[0])):
		return
	WorkerThreadPool.wait_for_task_completion(int(p.job[0]))
	var mesh: ArrayMesh = (p.job[1] as Array)[0]
	p.job = []
	if mesh == null or not is_instance_valid(p.body):
		return
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = brick_material
	mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mi.position = -p.local_com
	if p.mesh_node != null and is_instance_valid(p.mesh_node):
		p.mesh_node.queue_free()
	if studs:
		add_studs(mi, p.chunk)
	p.mesh_node = mi
	p.body.add_child(mi)
	mesh_hung.emit(p)


## The chunk's open studs as a child of `mi`, in the chunk's frame as its mesh
## is (BrickWorld.get_chunk_studs: the blocks on the CPU, no read-back).
func add_studs(mi: MeshInstance3D, chunk: int) -> void:
	var buf: PackedFloat32Array = bricks.get_chunk_studs(chunk)
	@warning_ignore("integer_division")
	var n := buf.size() / 16
	if n == 0:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = PieceMeshes.stud()
	mm.instance_count = n
	mm.set_buffer(buf)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = brick_material
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mi.add_child(mmi)


func _physics_process(delta: float) -> void:
	var now := Time.get_ticks_msec()
	var landed: Array = []
	var i := pieces.size() - 1
	while i >= 0:
		var p := pieces[i]
		if p.fading_since != 0 and _fade(p, now):
			pieces.remove_at(i)
		i -= 1
	var falling: Array[RID] = []
	if sweep:
		for p in pieces:
			if not p.settled and is_instance_valid(p.body):
				falling.append(p.body.get_rid())
	for p in pieces:
		if not p.job.is_empty():
			_hang_mesh(p)
		if p.settled or not is_instance_valid(p.body):
			continue
		var b := p.body
		b.constant_force = Gravity.down_at(b.global_position) * Gravity.strength() \
				* GRAVITY_SCALE * b.mass
		bricks.set_chunk_transform(p.chunk, b.global_transform * Transform3D(Basis(), -p.local_com))
		p.planet_local = planet.global_transform.affine_inverse() * b.global_transform
		if p.ripple and p.planet_local.origin.distance_to(p.ripple_at) > RIPPLE_MOVE:
			p.ripple = false
			support_gone(planet.global_transform * p.ripple_box, p)
		# A hard landing: the city's rule.
		var speed := b.linear_velocity.length()
		if speed > max_speed:
			b.linear_velocity *= max_speed / speed
			speed = max_speed
		var lost := p.prev_speed - speed
		var fell := p.fall_ticks
		p.fall_ticks = p.fall_ticks + 1 if speed > IMPACT_MIN_SPEED else 0
		if lost > IMPACT_DELTA and p.prev_speed > IMPACT_MIN_SPEED and fell >= IMPACT_FALL_TICKS \
				and p.impacts < MAX_IMPACTS and p.bricks >= MIN_IMPACT_BLOCKS:
			p.impacts += 1
			p.fall_ticks = 0
			landed.append([p, lost])
		p.prev_speed = speed
		if sweep and speed * delta > SWEEP_MIN:
			_sweep(b, delta, falling)
		if b.linear_velocity.length() < SETTLE_SPEED and b.angular_velocity.length() < SETTLE_SPIN:
			if p.slow_since == 0:
				p.slow_since = now
			elif now - p.slow_since >= SETTLE_MS:
				_settle(p)
		else:
			p.slow_since = 0
	for l in landed:
		_break_on_landing(l[0], l[1])


## `b`'s next tick tried first: about to go into something, it keeps only the
## speed that brings it there, along what it hits as before -- so a piece
## sliding down a slope is not held. `falling`: the other pieces in the air,
## which move too and are the solver's. The landing rule sees the whole speed
## lost on the next tick (prev_speed), with the contacts made by then.
func _sweep(b: RigidBody3D, delta: float, falling: Array[RID]) -> void:
	var v := b.linear_velocity + b.constant_force / b.mass * delta
	var q := PhysicsTestMotionParameters3D.new()
	q.from = b.global_transform
	q.motion = v * delta
	q.exclude_bodies = falling
	# A block comes down on several boxes at once, and the first contact named
	# may be the side of one of them: all of them are asked.
	q.max_collisions = 8
	var r := PhysicsTestMotionResult3D.new()
	if not PhysicsServer3D.body_test_motion(b.get_rid(), q, r):
		return
	var rest := 1.0 - r.get_collision_safe_fraction()
	for i in r.get_collision_count():
		var n := r.get_collision_normal(i)
		# v is what is left of the speed into the ones before it.
		var left := -v.dot(n) * rest
		if left * delta > SWEEP_MIN:
			v += n * left
			b.linear_velocity += n * left


## A hard landing SHEARS the joints where it touched (IslandManager.
## fracture_on_impact's sweeps, its radius by the speed lost) -- it destroys
## nothing -- and what is no longer joined to the rest comes away.
func _break_on_landing(p: Piece, lost: float) -> void:
	if not is_instance_valid(p.body):
		return
	landings += 1
	var b := p.body
	var radius := clampf(IMPACT_RADIUS * lost * 0.08, IMPACT_RADIUS, IMPACT_RADIUS_MAX)
	var xf := b.global_transform * Transform3D(Basis(), -p.local_com)
	bricks.set_chunk_transform(p.chunk, xf)
	var st := PhysicsServer3D.body_get_direct_state(b.get_rid())
	var contacts := PackedVector3Array()
	if st != null:
		for k in mini(st.get_contact_count(), SHEAR_CONTACTS_MAX):
			contacts.append(st.get_contact_local_position(k))
	if contacts.is_empty():
		# No manifold left: under its middle, along the planet's down, a third
		# of its grid's size away.
		var size := Vector3(bricks.get_chunk_dims(p.chunk)) * BrickWorld.get_cell_size()
		contacts.append(b.global_position + Gravity.down_at(b.global_position) * size.length() * 0.3)
	var inv := DamageLog.grid_frame(bricks, p.chunk) * xf.affine_inverse()
	var loosened := 0
	for c in contacts:
		var e := DamageLog.Entry.new()
		e.kind = DamageLog.Kind.PIECE_SHEAR
		e.point = inv * c
		e.radius = radius
		e.limit = SHEAR_MAX_BLOCKS
		e.flags = DamageLog.FLAG_PEEL
		loosened += DamageLog.apply_entry(bricks, p.chunk, e).size()
	sheared += loosened
	loosened += _snap_across(p, contacts, lost, xf)
	bricks.set_chunk_transform(p.chunk, xf)
	# A crack loosens nothing: the piece is parted along it.
	var cracked := not p.cracks_x.is_empty() or not p.cracks_z.is_empty()
	if loosened == 0 and not cracked:
		return
	var comps: Array = bricks.crack_components(p.chunk, p.cracks_x, p.cracks_z) if cracked \
			else bricks.get_components_near(p.chunk)
	p.cracks_x = PackedInt32Array()
	p.cracks_z = PackedInt32Array()
	if comps.size() <= 1:
		return
	var off := comps.slice(1)
	var gone := 0
	for g in off:
		gone += (g as PackedInt32Array).size()
	broke_off += shed(p.chunk, off, b.linear_velocity, p.lines,
			b.angular_velocity, IslandManager.centre_of_mass(b))
	bricks.mark_chunk_whole(p.chunk)
	p.bricks = maxi(p.bricks - gone, 1)
	_reshape(p)
	_start_mesh(p)


## The piece whose live brick is at world `point` (a round's point, just inside
## what it struck), or null.
func piece_at(point: Vector3) -> Piece:
	var cs := BrickWorld.get_cell_size()
	for p in pieces:
		if p.fading_since != 0 or not is_instance_valid(p.body):
			continue
		var l := bricks.get_chunk_transform(p.chunk).affine_inverse() * point
		var dims := bricks.get_chunk_dims(p.chunk)
		var c := Vector3i(floori(l.x / cs.x), floori(l.y / cs.y), floori(l.z / cs.z))
		if c.x < 0 or c.y < 0 or c.z < 0 or c.x >= dims.x or c.y >= dims.y or c.z >= dims.z:
			continue
		# block_at takes the ABSOLUTE cell: a piece split off (split_island) has
		# its grid's origin at its own corner, not at zero.
		var bid := bricks.block_at(p.chunk, c + bricks.get_chunk_origin(p.chunk))
		# Alive, not only present: a group cut out of this chunk (shed) leaves
		# its cells claimed here, dead -- a round there wore nothing, forever.
		if bid >= 0 and bricks.is_block_alive(p.chunk, bid) and not bricks.is_block_absent(p.chunk, bid):
			return p
	return null


## The pieces any part of whose grid is within `radius` of world `point`.
func pieces_near(point: Vector3, radius: float) -> Array[Piece]:
	var out: Array[Piece] = []
	for p in pieces:
		if p.fading_since != 0 or not is_instance_valid(p.body):
			continue
		var l := bricks.get_chunk_transform(p.chunk).affine_inverse() * point
		var box := AABB(Vector3.ZERO, Vector3(bricks.get_chunk_dims(p.chunk)) * BrickWorld.get_cell_size())
		var near := l.clamp(box.position, box.end)
		if near.distance_to(l) <= radius:
			out.append(p)
	return out


## A hit on piece `p` at world `point` (StructuralDamage's record, `shot`): a
## round chips (`PIECE_CHIP`, its hp), ordnance blasts (`PIECE_BLAST`). What it
## killed is thrown as crumbs; the piece's shapes are rebuilt; what is no longer
## joined comes away; its mesh is made again; what rested on the bricks taken
## is woken. Returns the bricks killed.
func damage(p: Piece, point: Vector3, shot: Dictionary) -> int:
	if p == null or not is_instance_valid(p.body):
		return 0
	var blast := bool(shot.get("blast", false))
	var radius := float(shot.get("radius", 0.0))
	var xf := bricks.get_chunk_transform(p.chunk)
	var e := DamageLog.Entry.new()
	e.kind = DamageLog.Kind.PIECE_BLAST if blast else DamageLog.Kind.PIECE_CHIP
	e.point = DamageLog.grid_frame(bricks, p.chunk) * xf.affine_inverse() * point
	e.radius = radius
	e.limit = 0 if blast else int(shot.get("hp", 0))
	var killed := DamageLog.apply_entry(bricks, p.chunk, e)
	bricks.set_chunk_transform(p.chunk, xf)
	if killed.is_empty():
		return 0
	hits += 1
	hit_killed += killed.size()
	var linear := Vector3.ZERO if p.settled else p.body.linear_velocity
	var angular := Vector3.ZERO if p.settled else p.body.angular_velocity
	var pivot := IslandManager.centre_of_mass(p.body)
	if throw_killed:
		crumbs.throw(bricks, p.chunk, killed, linear, point, radius * IslandManager.BLAST_CORE if blast else 0.0)
	var gone_box := xf * bricks.get_blocks_box(p.chunk, killed)
	p.bricks = maxi(p.bricks - killed.size(), 0)
	if bricks.get_alive_block_count(p.chunk) == 0:
		p.fading_since = Time.get_ticks_msec() - FADE_MS
	else:
		var comps: Array = bricks.get_components_near(p.chunk)
		if comps.size() > 1:
			var off := comps.slice(1)
			for g in off:
				p.bricks = maxi(p.bricks - (g as PackedInt32Array).size(), 0)
			broke_off += shed(p.chunk, off, linear, p.lines, angular, pivot)
			bricks.mark_chunk_whole(p.chunk)
		_reshape(p)
		_start_mesh(p)
	support_gone(gone_box, p)
	if p.settled:
		ground_changed.emit(gone_box.grow(1.0))
	return killed.size()


## Bricks in world box `box` are gone: every settled piece but `except` whose
## grid meets it is woken and falls if nothing else holds it
## (IslandManager.support_gone). Not the piece the bricks came out of: it is
## still lying where it lay.
func support_gone(box: AABB, except: Piece = null) -> void:
	var grown := box.grow(0.3)
	for p in pieces:
		if p == except or not p.settled or p.fading_since != 0 or not is_instance_valid(p.body):
			continue
		var pb := bricks.get_chunk_transform(p.chunk) \
				* AABB(Vector3.ZERO, Vector3(bricks.get_chunk_dims(p.chunk)) * BrickWorld.get_cell_size())
		if pb.intersects(grown):
			_wake(p)


func _wake(p: Piece) -> void:
	var b := p.body
	b.freeze = false
	b.collision_layer = Layers.FALLING
	b.collision_mask = Layers.FALLING_MASK
	p.settled = false
	p.slow_since = 0
	p.prev_speed = 0.0
	p.fall_ticks = 0
	settled_count -= 1
	p.ripple = true
	p.ripple_box = planet.global_transform.affine_inverse() * world_box(p)
	p.ripple_at = p.planet_local.origin
	woken += 1
	ground_changed.emit(world_box(p))


## A long piece landing hard snaps across at its contacts: the city's rule
## (IslandManager._snap_across) -- along its grid's Y whenever it is
## BREAK_MIN_LENGTH long that way (only Y has seams), else its longer X or Z;
## the drop it needs less the longer it is; never within BREAK_MIN_PIECE of an
## end nor BREAK_SPACING of another break, BREAK_PLANES_MAX at most. Where:
## along Y, the weakest seam near the contact or its storey line (_weak_seam,
## _floor_line), one PIECE_SNAP; across X or Z, a crack along the bond
## (_weak_crack), which loosens nothing -- the landing parts the piece along it.
## Returns the bricks torn.
const SEAM_PREFERS_FLOOR := IslandManager.SEAM_PREFERS_FLOOR
const SEAM_REACH := IslandManager.SEAM_REACH
const CRACK_REACH := IslandManager.CRACK_REACH
## The city's census of it: breaks at the weakest seam in reach, on a storey
## line, cracked across, torn as a band; and along Y at neither (no seam in
## reach and no storey line: where it was struck).
var seam_breaks := 0
var plain_breaks := 0
var floor_breaks := 0
var crack_breaks := 0
var band_breaks := 0

func _snap_across(p: Piece, contacts: PackedVector3Array, severity: float, xf: Transform3D) -> int:
	var cs := BrickWorld.get_cell_size()
	var size := Vector3(bricks.get_chunk_dims(p.chunk)) * cs
	var axis := Vector3(0, 1, 0)
	var length := size.y
	if length < BREAK_MIN_LENGTH and (size.x > length or size.z > length):
		if size.x >= size.z:
			axis = Vector3(1, 0, 0)
			length = size.x
		else:
			axis = Vector3(0, 0, 1)
			length = size.z
	if length < BREAK_MIN_LENGTH:
		return 0
	if severity < BREAK_MIN_DROP * clampf(BREAK_MIN_LENGTH / length, 0.2, 1.0):
		return 0
	var along_y := axis.y > 0.5
	var cell := cs.y if along_y else (cs.x if axis.x > 0.5 else cs.z)
	var inv := xf.affine_inverse()
	var used: Array[float] = []
	var points := PackedVector3Array()
	var cracks := PackedInt32Array()
	var counted := {}   # the piece's seams or planes, counted once a landing
	var weak_n := 0
	var floor_n := 0
	var plain_n := 0
	for c in contacts:
		if used.size() >= BREAK_PLANES_MAX:
			break
		var local := inv * c
		var at := local.dot(axis)
		var seam_at := INF
		var weak := false
		if along_y:
			seam_at = _weak_seam(p, at, 0.0, length, counted)
			weak = seam_at != INF
			if not weak:
				seam_at = _floor_line(p, at, 0.0, length)
		else:
			seam_at = _weak_crack(p, 0 if axis.x > 0.5 else 2, at, 0.0, length, counted)
			if seam_at == INF:
				continue   # nothing joined across there: nothing to snap
		if seam_at != INF:
			at = seam_at
			if along_y:
				local.y = seam_at
		if at < BREAK_MIN_PIECE or length - at < BREAK_MIN_PIECE:
			continue
		var crowded := false
		for u in used:
			crowded = crowded or absf(u - at) < BREAK_SPACING
		if crowded:
			continue
		used.append(at)
		if not along_y:
			cracks.append(roundi(at / cell))
			continue
		points.append(DamageLog.grid_frame(bricks, p.chunk) * local)
		if seam_at != INF and _is_floor_line(p, seam_at):
			floor_n += 1
		if weak:
			weak_n += 1
		elif seam_at == INF:
			plain_n += 1
	if not along_y:
		if cracks.is_empty():
			return 0
		if axis.x > 0.5:
			p.cracks_x.append_array(cracks)
		else:
			p.cracks_z.append_array(cracks)
		crack_breaks += cracks.size()
		snaps += cracks.size()
		return 0
	if points.is_empty():
		return 0
	var e := DamageLog.Entry.new()
	e.kind = DamageLog.Kind.PIECE_SNAP
	e.points = points
	e.normal = axis
	e.radius = BREAK_THICKNESS
	e.flags = DamageLog.FLAG_STEP
	var torn := DamageLog.apply_entry(bricks, p.chunk, e)
	if not torn.is_empty():
		snaps += points.size()
		seam_breaks += weak_n
		floor_breaks += floor_n
		plain_breaks += plain_n
		if e.flags & DamageLog.FLAG_BANDED:
			band_breaks += points.size()
	return torn.size()


func snap_census_line() -> String:
	return "landings snapped %d time(s): %d at the weakest seam in reach, %d on a storey line, %d cracked across, %d torn as a band" % [
			snaps, seam_breaks, floor_breaks, crack_breaks, band_breaks]


## Where a piece struck at `at` (metres up its grid's Y, chunk-local) snaps:
## the course boundary in reach that lets go of the fewest studs
## (BrickWorld.seam_studs) -- those meeting there and those at the feet of the
## blocks running through it, which a stepped seam pulls off -- half a storey
## either way (SEAM_REACH with no storeys); the nearer of two as weak; a storey
## line before anything not clearly weaker (SEAM_PREFERS_FLOOR);
## BREAK_MIN_PIECE left either side. INF when nothing in reach is a seam.
## IslandManager._weak_seam's, on the piece's own storey lines.
func _weak_seam(p: Piece, at: float, lo: float, hi: float, counted: Dictionary) -> float:
	var cy: float = BrickWorld.get_cell_size().y
	var origin_y: int = bricks.get_chunk_origin(p.chunk).y
	var reach := SEAM_REACH
	var per := IslandManager._storey_at(p.lines, roundi(at / cy) + origin_y)
	if per > 0:
		reach = float(per) * cy * 0.5
	var first := ceili((lo + BREAK_MIN_PIECE) / cy)
	var last := floori((hi - BREAK_MIN_PIECE) / cy)
	var k_at := roundi(at / cy)
	var k0 := maxi(k_at - ceili(reach / cy), first)
	var k1 := mini(k_at + ceili(reach / cy), last)
	if k1 < k0:
		return INF
	if not counted.has("studs"):
		counted["from"] = first
		counted["studs"] = bricks.seam_studs(p.chunk, first, last)
	var stud_counts: PackedInt32Array = counted["studs"]
	var skip: int = k0 - int(counted["from"])
	var best := -1
	var best_cost := 0
	var line := -1
	var line_cost := 0
	for i in k1 - k0 + 1:
		var j := (skip + i) * 3
		# Where no two blocks meet there is no seam to open, whatever runs through.
		if stud_counts[j] <= 0:
			continue
		var cost := stud_counts[j] + stud_counts[j + 2]
		var nearer := best < 0 or absi(k0 + i - k_at) < absi(k0 + best - k_at)
		if best < 0 or cost < best_cost or (cost == best_cost and nearer):
			best = i
			best_cost = cost
		if IslandManager._on_line(p.lines, k0 + i + origin_y) \
				and (line < 0 or absi(k0 + i - k_at) < absi(k0 + line - k_at)):
			line = i
			line_cost = cost
	if best < 0:
		return INF
	if line >= 0 and float(best_cost) >= float(line_cost) * SEAM_PREFERS_FLOOR:
		best = line
	return float(k0 + best) * cy


## The storey line nearest `at` (up the piece's grid Y, chunk-local metres)
## that leaves BREAK_MIN_PIECE either side, or INF (IslandManager._floor_line).
func _floor_line(p: Piece, at: float, lo: float, hi: float) -> float:
	if p.lines.is_empty():
		return INF
	var cy: float = BrickWorld.get_cell_size().y
	var origin_y: int = bricks.get_chunk_origin(p.chunk).y
	var plates := at / cy + float(origin_y)
	var i := p.lines.bsearch(roundi(plates))
	var near := i
	if i >= p.lines.size() or (i > 0 and absf(plates - p.lines[i - 1]) < absf(p.lines[i] - plates)):
		near = i - 1
	for k in [near, near - 1, near + 1]:
		if k < 0 or k >= p.lines.size():
			continue
		var y := float(p.lines[k] - origin_y) * cy
		if y - lo >= BREAK_MIN_PIECE and hi - y >= BREAK_MIN_PIECE:
			return y
	return INF


func _is_floor_line(p: Piece, y: float) -> bool:
	return IslandManager._on_line(p.lines, roundi(y / BrickWorld.get_cell_size().y)
			+ bricks.get_chunk_origin(p.chunk).y)


## Where a piece struck at `at` (metres along its grid's X, `axis` 0, or Z, 2)
## cracks: the plane within CRACK_REACH that lets go of the fewest studs, each
## brick going with the side its middle is on (BrickWorld.crack_studs) -- along
## the bond, as a snapped slab of bricks does. INF when nothing is joined across
## any plane in reach. IslandManager._weak_crack's.
func _weak_crack(p: Piece, axis: int, at: float, lo: float, hi: float, counted: Dictionary) -> float:
	var cs := BrickWorld.get_cell_size()
	var cell := cs.x if axis == 0 else cs.z
	var first := ceili((lo + BREAK_MIN_PIECE) / cell)
	var last := floori((hi - BREAK_MIN_PIECE) / cell)
	var k_at := roundi(at / cell)
	var k0 := maxi(k_at - ceili(CRACK_REACH / cell), first)
	var k1 := mini(k_at + ceili(CRACK_REACH / cell), last)
	if k1 < k0:
		return INF
	var key := "crack%d" % axis
	if not counted.has(key):
		counted[key] = [first, bricks.crack_studs(p.chunk, axis, first, last)]
	var from: int = counted[key][0]
	var stud_counts: PackedInt32Array = counted[key][1]
	var best := -1
	for k in range(k0, k1 + 1):
		var n := stud_counts[k - from]
		if n <= 0:
			continue
		if best < 0 or n < stud_counts[best - from] or (n == stud_counts[best - from]
				and absi(k - k_at) < absi(best - k_at)):
			best = k
	return float(best) * cell if best >= 0 else INF


## The piece's shapes from its bricks as they are now -- out of the space
## first: a shape call on a body in a space costs by its shape count.
func _reshape(p: Piece) -> void:
	var rid := p.body.get_rid()
	var space := PhysicsServer3D.body_get_space(rid)
	if space.is_valid():
		PhysicsServer3D.body_set_space(rid, RID())
	PhysicsServer3D.body_clear_shapes(rid)
	bricks.add_chunk_shapes(rid, p.chunk, p.local_com, true,
			p.bricks >= IslandManager.MERGE_FALLING_BLOCKS)
	# Lighter now, by what broke off or was shot away (as IslandManager's
	# shed): kept, the first weight made what is left hit like the whole.
	# Its weight with it: this tick's was set for the first mass, and on a
	# crumb of a big piece it was one kick downward of up to 40 m/s.
	var was := p.body.mass
	p.body.mass = maxf(bricks.get_chunk_mass(p.chunk) * IslandManager.MASS_SCALE, 0.5)
	p.body.constant_force *= p.body.mass / was
	if space.is_valid():
		PhysicsServer3D.body_set_space(rid, space)


## Shrinking away over FADE_MS; true once gone (its body and chunk freed).
func _fade(p: Piece, now: int) -> bool:
	var k := 1.0 - clampf(float(now - p.fading_since) / FADE_MS, 0.0, 1.0)
	if k > 0.0 and is_instance_valid(p.body):
		if p.mesh_node != null and is_instance_valid(p.mesh_node):
			p.mesh_node.scale = Vector3.ONE * maxf(k, 0.001)
		return false
	var gone_box := world_box(p)
	if is_instance_valid(p.body):
		p.body.queue_free()
	bricks.release_chunk(p.chunk)
	if p.settled:
		settled_count -= 1
		ground_changed.emit(gone_box)
	faded += 1
	return true


func _settle(p: Piece) -> void:
	var b := p.body
	b.constant_force = Vector3.ZERO
	b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	b.freeze = true
	b.collision_layer = Layers.DEBRIS
	b.collision_mask = Layers.SETTLED_MASK
	bricks.set_chunk_transform(p.chunk, b.global_transform * Transform3D(Basis(), -p.local_com))
	p.planet_local = planet.global_transform.affine_inverse() * b.global_transform
	p.settled = true
	p.ripple = false
	settled_count += 1
	ground_changed.emit(world_box(p))


## What a save keeps of them: each piece's standing bricks (ChunkRecord, parts
## by name) and where its chunk lies on the planet. One still moving is kept as
## it is now, and comes back settled there.
func to_save() -> Array:
	var out := []
	var inv := planet.global_transform.affine_inverse()
	for p in pieces:
		if p.chunk < 0 or not is_instance_valid(p.body) or p.fading_since != 0:
			continue
		var r := ChunkRecord.capture(bricks, p.chunk)
		if r.block_count() == 0:
			continue
		out.append({"record": r.to_data(bricks), "at": inv * bricks.get_chunk_transform(p.chunk)})
	return out


## Back from to_save: each laid again from its bricks where it lay, settled and
## breakable as before. After the buildings, whose parts the records name.
func restore(saved: Array) -> void:
	for d in saved:
		var r := ChunkRecord.from_data(bricks, (d as Dictionary).record)
		if r == null:
			continue
		r.xform = planet.global_transform * (d.at as Transform3D)
		var c := r.restore(bricks)
		if c < 0:
			continue
		var p := adopt(c, null)
		toppled -= 1
		_start_mesh(p)
		_settle(p)
		restored += 1


## The floating origin moved the scene: a moving body is where the physics
## left it, not where its parent took it -- put back on the planet.
func on_origin_shift() -> void:
	for p in pieces:
		if not is_instance_valid(p.body):
			continue
		p.body.global_transform = planet.global_transform * p.planet_local
		p.body.reset_physics_interpolation()
		bricks.set_chunk_transform(p.chunk, p.body.global_transform * Transform3D(Basis(), -p.local_com))


func moving() -> int:
	var n := 0
	for p in pieces:
		if not p.settled:
			n += 1
	return n


func _exit_tree() -> void:
	# Meshes still being made: waited for, or the pool tears down under them.
	for p in pieces:
		if not p.job.is_empty() and int(p.job[0]) >= 0:
			WorkerThreadPool.wait_for_task_completion(int(p.job[0]))
		p.job = []


## Where piece `p`'s grid is, in the world.
func world_box(p: Piece) -> AABB:
	return bricks.get_chunk_transform(p.chunk) \
			* AABB(Vector3.ZERO, Vector3(bricks.get_chunk_dims(p.chunk)) * BrickWorld.get_cell_size())
