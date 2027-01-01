class_name HullPiece
extends Node3D
## A part broken off a boat (Docs/Hulls.md 7.4): its bricks drawn as one mesh, and
## floated by what it is itself (HullFloat) -- its bricks' plastic, and any air it
## still shuts in. A part with a whole stretch of hold in it floats; an open one,
## little lighter than the water, settles and goes down.
##
## It has no collision and takes no hits: nobody stands on it, and a shot goes
## through it. A piece afloat is kept for as long as anyone is near it: gone once
## it is SUNK under the sea, FAR from the player, or the oldest of more than CAP.

## This far under the calm sea: gone.
const SUNK := 8.0
## Metres from the player (the camera) past which a piece is gone.
const FAR := 800.0
## Pieces kept at most, all boats together: past it the farthest from the player
## goes (the oldest, with no player to measure from).
const CAP := 16
## Every piece there is, oldest first.
static var _all: Array[HullPiece] = []
## Seconds it shrinks away in, at the end.
const FADE := 1.5

var floats: HullFloat
var vel := Vector3.ZERO
var ang := Vector3.ZERO
var bricks := 0
var sea := 0.0
## What it is in (Boat.liquid): not valid, the sea everywhere.
var liquid := Callable()
var level := 0.0
var kind := 5
var _bottoms := PackedVector3Array()
## The sea's clock (its boat's, while that lasts).
var wave_t := 0.0
var age := 0.0
var last_submerged := 0.0
## Its boat, untyped: Boat names this class, and two scripts typing each other
## leak at exit.
var _boat
var _look: MeshInstance3D
var _task := -1
var _holder: Array = [null]
var _dying := -1.0


## The piece that is chunk `c` of `boat`'s bricks (the split's, alive while
## `drifted` is emitted), drawn from `arrays` with its centre of mass at its
## node. Its transform is the caller's to set: `at`.
static func make(boat, c: int, arrays: Array, at: Transform3D, local_com: Vector3, count: int,
		material: Material) -> HullPiece:
	var p := HullPiece.new()
	p.name = "HullPiece"
	p.bricks = count
	p._boat = boat
	p.sea = boat.sea
	p.wave_t = boat.wave_t
	p.liquid = boat.liquid
	p.level = boat.level
	p.kind = boat.kind
	# Its cells: bricks, and the air they still shut in (HullAir's fills, on its
	# own grid, no doors).
	var a := HullAir.new()
	a.dims = boat.bricks.get_chunk_dims(c)
	a.state = HullFlow.air_regrid(PackedByteArray(), boat.bricks.get_solid_cells(c), -1, -1)
	a._fill()
	p.floats = HullFloat.measure(a.dims, a.state, Transform3D(Basis(), -local_com))
	p._bottoms = p.floats.bottoms()
	# It leaves moving as that part of the boat moved.
	var b_vel: Vector3 = boat.vel
	var b_ang: Vector3 = boat.ang
	var b_com: Vector3 = boat.global_transform * boat.com
	p.vel = b_vel + b_ang.cross(at.origin - b_com)
	p.ang = b_ang
	p.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	p._look = MeshInstance3D.new()
	p._look.position = -local_com
	p._look.material_override = material
	p.add_child(p._look)
	# Its mesh on a worker, as a drifting piece's (10-25 ms on the main thread).
	var holder := p._holder
	p._task = WorkerThreadPool.add_task(func() -> void:
			if arrays.is_empty():
				return
			var m := ArrayMesh.new()
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, IslandManager.UPLOAD_COMPRESS)
			holder[0] = m, false, "hull piece")
	return p


## Whether it floats when at rest: it keeps more water out than it weighs.
func buoyant() -> bool:
	return floats.displaces() * HullFloat.WATER > floats.mass


func _physics_process(dt: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_look.mesh = _holder[0]
	age += dt
	wave_t = float(_boat.wave_t) if _boat != null and is_instance_valid(_boat) else wave_t + dt
	var sn := {"xf": global_transform, "vel": vel, "ang": ang, "t": wave_t, "sea": sea,
			"water": PackedFloat32Array()}
	if liquid.is_valid():
		sn["tops"] = liquid.call(global_transform, _bottoms)
		sn["level"] = level
		sn["kind"] = kind
	floats.forces(sn)
	last_submerged = float(sn.sub)
	var next := floats.integrate(dt, sn, global_transform, vel, ang)
	if liquid.is_valid():
		level = float(sn.level)
		kind = int(sn.kind)
		if (sn.tops as PackedFloat32Array)[-1] > -0.6:
			next = floats.rest(next[0], next[1], next[2], sn.tops, dt)
	global_transform = next[0]
	vel = next[1]
	ang = next[2]
	if _dying < 0.0 and ((sea if kind & 4 or not liquid.is_valid() else level) - global_position.y > SUNK or _far() > FAR):
		_dying = 0.0
	if _dying >= 0.0:
		_dying += dt
		_look.scale = Vector3.ONE * maxf(0.01, 1.0 - _dying / FADE)
		if _dying >= FADE:
			queue_free()


func _enter_tree() -> void:
	if not _all.has(self):
		_all.append(self)
	_cap()


## Its distance from the player: the camera's (0 with none, as headless).
func _far() -> float:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	return 0.0 if cam == null else cam.global_position.distance_to(global_position)


## More than CAP pieces: the farthest from the player fades (of equals, the oldest).
static func _cap() -> void:
	var live: Array[HullPiece] = []
	for q in _all:
		if is_instance_valid(q) and q._dying < 0.0:
			live.append(q)
	while live.size() > CAP:
		var worst := live[0]
		for q in live:
			if q._far() > worst._far():
				worst = q
		worst._dying = 0.0
		live.erase(worst)


func _exit_tree() -> void:
	_all.erase(self)
	# Its mesh job writes into its holder: let it finish (teardown, not play).
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
