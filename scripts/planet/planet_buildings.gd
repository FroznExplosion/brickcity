class_name PlanetBuildings
extends Node3D

## The planet's buildings (Docs/Planets.md 11.2-11.4). A child of PlanetBody,
## so planet-local: a floating-origin shift moves them with the planet.
##
## Each building stands in the TANGENT frame at its site, on a pad the ground is
## levelled to (PlanetData.pads, one a town). Two tiers:
##   near: the city's own shell (BuildingShell.build_mesh, the brick material)
##         and its collision boxes, inside NEAR_M; dither-faded out at the edge
##         (Godot's visibility range);
##   far:  one instance of a box in a MultiMesh (planet_far_building.gdshader),
##         faded in where the near one fades out, and drawn only
##           * on or near the ground, inside the distance its own top can
##             crest the horizon from: sqrt(h(2R+h)) + sqrt(H(2R+H)) + margin --
##             it appears below the horizon and rises into view (11.3);
##           * from the air, by its size on screen: from 1.5 px tall to 4 px (11.4).
## Landmarks (the tallest) never fade below their full alpha from space, and
## carry a beacon that stays a few pixels across at any distance.

const NEAR_M := 450.0
const NEAR_FADE := 40.0
const CREST_MARGIN := 60.0
const PX_FROM := 1.5
const PX_FULL := 4.0
const BEACON_PX := 2.5
## From space (Planets.md 11.12): over ORBIT_FROM..ORBIT_FULL of altitude every
## far box comes in, its footprint at least ORBIT_PX across on screen (a town a
## grey patch on the sphere); they go as the planet shrinks on screen, its
## radius from PLANET_PX_ALL to PLANET_PX_GONE pixels (~260 to ~590 km off a
## 10 km planet at 720p and 75 degrees).
const ORBIT_FROM := 1200.0
const ORBIT_FULL := 3000.0
const ORBIT_PX := 1.5
const PLANET_PX_ALL := 18.0
const PLANET_PX_GONE := 8.0

class Site:
	var dir: Vector3            # planet-local unit direction of its centre
	var frame: Transform3D      # planet-local: its corner on the ground, Y = local up
	var fx := 0
	var fz := 0
	var courses := 0
	var height := 0.0           # metres
	var top_alt := 0.0          # its top over the datum: ground + height
	var landmark := false
	var colour := Color.WHITE
	var shell: MeshInstance3D = null
	var body: StaticBody3D = null
	var fade := 0.0             # the far tier's, this frame
	var shown_at := -1.0        # first time the far tier showed it (s), for the gate
	# Its bricks (11.11): the chunk in `bricks`, -1 with none; the node its bands
	# and collision hang from; the next band to draw; all of them in.
	var chunk := -1
	var brick_node: Node3D = null
	var band_next := 0
	var bricked := false
	# Bands uploading on workers: [task id, [mesh]] (the city's way: making the
	# GPU mesh is ~9 ms on the main thread whatever its size).
	var band_jobs: Array = []
	# Past BRICK_DRAW_M a materialised building looks like its shell (this, the
	# shell's mesh dithered in), its bricks still solid and the AI's.
	var shell_look: MeshInstance3D = null
	# Its collision, banded as the city's (BuildingCollision): a hit switches its
	# bricks' shapes off and the band is merged again at the end of the tick.
	var collision: BuildingCollision = null
	# Band index -> its drawn mesh; the bands a hit has changed, to draw again.
	var band_nodes := {}
	var remesh := PackedInt32Array()
	# Hit since its structure was last asked what comes loose (_solve_site).
	var solve_due := false
	# Toppled whole (D2 step 4): its bricks are a piece now; it is no building
	# any more -- no shell, no far box, never bricked again.
	var toppled := false
	# Its occluder (Docs/PlanetCost.md 5.5), and whether a hit has opened it
	# (then it has none: what is behind a hole shows).
	var occluder: OccluderInstance3D = null
	var opened := false
	# Its far box widened from space (far_tier), 1 as built.
	var grow := 1.0
	# Its bricks gone, kept while it has none laid: it does not heal behind the
	# player, and it is what a save keeps of it.
	var dead := PackedInt32Array()
	# Hits on it before its bricks were in: [planet-local point, shot], landed
	# in order once they are (_finish_bricks).
	var pending: Array = []
	# Its bricks drawn: false for one bricked past BRICK_M (a fight's, a hit's) --
	# its bricks and collision only, no bake and no bands (nothing draws past
	# BRICK_DRAW_M), until the camera comes near and it is bricked again.
	var draw := true
	# Kept as bricks until then (ms) whatever else says: a hit landed on it.
	var keep_until := 0

var planet: PlanetBody
var sites: Array[Site] = []
var far: MultiMeshInstance3D
var beacons: MultiMeshInstance3D
var brick_material: ShaderMaterial
var _far_mat: ShaderMaterial
var _mesh_cache := {}
var _landmarks: Array[int] = []
var near_count := 0
## How many buildings each add_town laid, in the order of the towns (PlanetGarrison sizes a
## town's garrison by it).
var town_sites: Array[int] = []
var far_count := 0
## For the gate: fades that jumped in plain sight, and the biggest one-frame step.
var pops := 0
var max_step := 0.0
var _time := 0.0

# --- real bricks near (Docs/Planets.md 11.11) -------------------------------------

## A building this near the camera is its bricks; past BRICK_DROP the shell again.
const BRICK_M := 160.0
const BRICK_DROP := 220.0
## Drawn as bricks only this near (dithered over BRICK_DRAW_FADE): further, the
## shell's look -- a tower's every floor and wall at 150 m is GPU for nothing.
## 80 -> 60 m (Docs/PlanetCost.md 5.5): the drawn bricks go with the circle's area.
const BRICK_DRAW_M := 60.0
const BRICK_DRAW_FADE := 10.0
## Open studs (roofs, ledges) drawn only this near; past it a roof is flat
## (22 triangles a stud: a tower's roof was ~28k triangles).
const STUD_DRAW_M := 30.0
const STUD_DRAW_FADE := 6.0
## Drawing bands, as the city cuts its buildings (CityScene.SECTION_PLATES / _STUDS).
const SECTION_PLATES := 24
const SECTION_STUDS := 32
## The planet's bricks: every materialised building is a chunk here, its
## transform its site's frame in the world. The AI's nav regions read it too.
var bricks: BrickWorld
var _palette: Dictionary
## Vector3i(fx, fz, courses) -> template id: a shape is built once.
var _templates := {}
var _brick_queue: Array[int] = []
var _brick_site := -1
var bricked_count := 0
## Buildings that went over whole (D2 step 4).
var toppled_count := 0
## Off (-- --no-bricks): shells only, as before 11.11 -- for an A/B of the cost.
var bricks_on := not ("--no-bricks" in OS.get_cmdline_user_args())
var brick_worst_us := 0
## What that worst step was doing: "start", "band", "finish" or "template".
var brick_worst_what := ""
var _stud_arrays: Array = []
var _stair_parts := PackedInt32Array()
## A site's bricks came in (true) or went (false): the AI's world follows.
signal site_bricks(index: int, on: bool)
## A hit took bricks out of a site (world box round it): the AI's maps forget it.
signal site_damaged(index: int, box: AABB)
## Every hit on the planet's bricks, as the host's commands (DamageLog).
var damage_log := DamageLog.new()
var bricks_killed := 0
## What comes loose and falls (D2).
var pieces: PlanetPieces
var solves := 0
var solve_worst_ms := 0.0


func setup(p: PlanetBody) -> void:
	planet = p
	name = "Buildings"
	brick_material = ShaderMaterial.new()
	brick_material.shader = load("res://shaders/brick.gdshader")
	BrickMaterials.add_glass(brick_material)
	bricks = BrickWorld.new()
	_palette = TowerRecipe.bake_palette(bricks)
	# The studs' mesh and material are made on first use: ~15 ms, in the load
	# rather than in the first band that has open studs.
	_stud_arrays = PieceMeshes.stud().surface_get_arrays(0)
	_stair_parts = StaircaseRecipe.flight_parts(_palette)
	pieces = PlanetPieces.new()
	pieces.name = "Pieces"
	add_child(pieces)
	pieces.setup(bricks, p, brick_material)


## A town of towers on a grid round `dir`, in the tangent frame there, on the
## pad already in PlanetData.pads for it. `rng` picks heights and colours.
func add_town(dir: Vector3, rows: int, spacing: float, rng: RandomNumberGenerator,
		tall := 1.0) -> void:
	var up := dir.normalized()
	var e1 := up.cross(Vector3.FORWARD if absf(up.z) < 0.9 else Vector3.RIGHT).normalized()
	var e2 := up.cross(e1)
	var before := sites.size()
	for i in rows:
		for j in rows:
			if rng.randf() < 0.15:
				continue   # a square
			var off := (Vector2(i, j) - Vector2(rows - 1, rows - 1) * 0.5) * spacing
			var d := (up * planet.data.radius + e1 * off.x + e2 * off.y).normalized()
			var fx := 24 + 2 * rng.randi_range(0, 6)
			var fz := 24 + 2 * rng.randi_range(0, 6)
			var courses := int(rng.randi_range(12, 60) * tall)
			_add(d, e1, fx, fz, courses, false, rng)
	town_sites.append(sites.size() - before)


## One very tall building: visible from space.
func add_landmark(dir: Vector3, fx: int, fz: int, courses: int, rng: RandomNumberGenerator) -> void:
	var up := dir.normalized()
	var e1 := up.cross(Vector3.FORWARD if absf(up.z) < 0.9 else Vector3.RIGHT).normalized()
	_add(up, e1, fx, fz, courses, true, rng)


func _add(d: Vector3, e1: Vector3, fx: int, fz: int, courses: int, landmark: bool,
		rng: RandomNumberGenerator) -> void:
	var s := Site.new()
	s.dir = d
	var up := d
	var ex := (e1 - up * e1.dot(up)).normalized()
	var ez := ex.cross(up)
	var stud := BrickWorld.get_stud_metres()
	var w := fx * stud
	var dd := fz * stud
	var base := planet.data.surface_point(d)
	# The building's own origin is its corner (BuildingShell's meshes and boxes
	# are laid from there), its centre on the site.
	s.frame = Transform3D(Basis(ex, up, ez), base) * Transform3D(Basis(), Vector3(-w * 0.5, 0.0, -dd * 0.5))
	s.fx = fx
	s.fz = fz
	s.courses = courses
	s.height = TowerRecipe.total_plates(courses) * BrickWorld.get_plate_metres()
	s.top_alt = planet.data.height(d) + s.height
	s.landmark = landmark
	var c: Color = TowerRecipe.COURSE_COLOURS[rng.randi() % TowerRecipe.COURSE_COLOURS.size()]
	s.colour = c.lerp(Color(0.7, 0.7, 0.72), 0.45)
	if landmark:
		_landmarks.append(sites.size())
	sites.append(s)


## Build the far tier once every site is in.
func finish() -> void:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	# Base at the origin: BoxMesh is centred, so lift it by half in the mesh.
	var arr := box.get_mesh_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for k in v.size():
		v[k] += Vector3(0.5, 0.5, 0.5)
	arr[Mesh.ARRAY_VERTEX] = v
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = sites.size()
	_far_mat = ShaderMaterial.new()
	_far_mat.shader = load("res://shaders/planet_far_building.gdshader")
	for i in sites.size():
		var s := sites[i]
		var w := s.fx * BrickWorld.get_stud_metres()
		var dd := s.fz * BrickWorld.get_stud_metres()
		mm.set_instance_transform(i, s.frame * Transform3D(Basis.from_scale(Vector3(w, s.height, dd)), Vector3.ZERO))
		mm.set_instance_color(i, Color(s.colour, 1.0 if s.landmark else 0.0))
		mm.set_instance_custom_data(i, Color(0.0, w, s.height, dd))
	far = MultiMeshInstance3D.new()
	far.name = "Far"
	# Their instances move in _process (far_tier).
	far.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	far.multimesh = mm
	far.material_override = _far_mat
	far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	far.extra_cull_margin = planet.data.radius
	# With the planet's far look (PlanetBody.look): drawn where scaled space
	# draws the planet.
	planet.look.add_child(far)
	# Beacons: a small lit quad over each landmark, sized every frame.
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	var bm := MultiMesh.new()
	bm.transform_format = MultiMesh.TRANSFORM_3D
	bm.mesh = q
	bm.instance_count = _landmarks.size()
	beacons = MultiMeshInstance3D.new()
	beacons.name = "Beacons"
	beacons.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	beacons.multimesh = bm
	var bmat := StandardMaterial3D.new()
	bmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bmat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	bmat.albedo_color = Color(1.0, 0.85, 0.55)
	bmat.billboard_keep_scale = true
	beacons.material_override = bmat
	beacons.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beacons.extra_cull_margin = planet.data.radius
	planet.look.add_child(beacons)


## The pads the ground needs for these sites: one a town, from its sites'
## spread. Call before PlanetBody.setup builds the generator.
static func town_pad(data: PlanetData, dir: Vector3, flat: float, blend: float) -> Dictionary:
	var h := maxf(data.relief(dir.normalized()), data.sea_level + 3.0 if not is_nan(data.sea_level) else -1e9)
	return {"dir": dir.normalized(), "height": h, "flat": flat, "blend": blend}


func _process(delta: float) -> void:
	_time += delta
	var t0 := Time.get_ticks_usec()
	far_tier()
	var t1 := Time.get_ticks_usec()
	var cam := get_viewport().get_camera_3d()
	if cam == null or far == null:
		return
	_brick_step(cam.global_position)
	var t2 := Time.get_ticks_usec()
	_damage_step()
	var t3 := Time.get_ticks_usec()
	_occluders_for(cam.global_position)
	var t4 := Time.get_ticks_usec()
	if t4 - t0 > process_worst_us:
		process_worst_us = t4 - t0
		process_worst_what = "far tier %.1f, bricks %.1f, damage %.1f, occluders %.1f ms" % [
				(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0, (t4 - t3) / 1000.0]


## The worst _process this far, and where it went (a gate reads them).
var process_worst_us := 0
var process_worst_what := ""


# --- occluders (Docs/PlanetCost.md 5.5) --------------------------------------

## Every near building is a box that hides what is wholly behind it from the
## renderer (Godot's occlusion culling, a CPU raster of these boxes): the town
## behind the street, a building's far side. Inset from its walls so it never
## hides its own face. None once a hit has opened it (what is behind a hole
## shows), none toppled, and off while the camera is inside it or at its walls
## (from inside, the box would hide the world past the windows).
const OCCLUDER_INSET := 1.0
const OCCLUDER_NEAR := 2.0
var occluders_on := not ("--no-occluders" in OS.get_cmdline_user_args())
static var _box_occluders := {}

func _make_occluder(s: Site) -> void:
	if not occluders_on or s.occluder != null or s.opened or s.toppled or not s.dead.is_empty():
		return
	var stud := BrickWorld.get_stud_metres()
	var size := Vector3(s.fx * stud, s.height, s.fz * stud) - Vector3(2.0, 1.0, 2.0) * OCCLUDER_INSET
	if size.x <= 0.5 or size.y <= 0.5 or size.z <= 0.5:
		return
	var key := Vector3i(roundi(size.x * 10.0), roundi(size.y * 10.0), roundi(size.z * 10.0))
	var box: BoxOccluder3D = _box_occluders.get(key)
	if box == null:
		box = BoxOccluder3D.new()
		box.size = size
		_box_occluders[key] = box
	var o := OccluderInstance3D.new()
	o.name = "Occluder"
	o.occluder = box
	o.transform = s.frame * Transform3D(Basis(), Vector3(s.fx * stud * 0.5,
			OCCLUDER_INSET * 0.5 + size.y * 0.5, s.fz * stud * 0.5))
	add_child(o)
	s.occluder = o


func _drop_occluder(s: Site) -> void:
	if s.occluder != null:
		s.occluder.queue_free()
		s.occluder = null


func _occluders_for(eye: Vector3) -> void:
	if not occluders_on:
		return
	var stud := BrickWorld.get_stud_metres()
	var inv := global_transform.affine_inverse()
	var local_eye := inv * eye
	for s in sites:
		if s.occluder == null:
			continue
		var p := s.frame.affine_inverse() * local_eye
		var inside := p.x > -OCCLUDER_NEAR and p.z > -OCCLUDER_NEAR and p.y < s.height + OCCLUDER_NEAR \
				and p.x < s.fx * stud + OCCLUDER_NEAR and p.z < s.fz * stud + OCCLUDER_NEAR
		if s.occluder.visible == inside:
			s.occluder.visible = not inside


## The far tier and the beacons, for the camera now. Also called while the
## planet sleeps (PlanetSystem: its _process is off), so it is seen from space.
func far_tier() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or far == null:
		return
	var eye := cam.global_position
	var centre := planet.global_position
	# Asleep (11.12), a planet is turned; awake, this is the identity at its centre.
	var pg := planet.global_transform
	var r := planet.data.radius
	var h_eye := maxf(planet.altitude_of(eye), 1.0)
	var horizon := sqrt(h_eye * (2.0 * r + h_eye))
	var vp := cam.get_viewport().get_visible_rect().size
	var px_per_rad: float = (vp.y * 0.5) / tan(deg_to_rad(cam.fov) * 0.5)
	var mm := far.multimesh
	# From space: how much every box is in, and how wide at least (m at 1 m off).
	var seen := smoothstep(PLANET_PX_GONE, PLANET_PX_ALL, r * px_per_rad / maxf(eye.distance_to(centre), 1.0))
	var orbit := smoothstep(ORBIT_FROM, ORBIT_FULL, h_eye) * seen
	var min_rad := ORBIT_PX / px_per_rad
	near_count = 0
	far_count = 0
	for i in sites.size():
		var s := sites[i]
		if s.toppled:
			continue
		var base := pg * (s.frame * Vector3(s.fx * 0.175, 0.0, s.fz * 0.175))
		var dist := eye.distance_to(base + (centre - base).normalized() * -s.height * 0.5)
		# Near: the shell, built on the way in, freed well past the edge.
		if dist < NEAR_M + NEAR_FADE:
			if s.shell == null:
				_make_near(s)
			near_count += 1
		elif s.shell != null and dist > NEAR_M + NEAR_FADE * 3.0:
			_free_near(s)
		# Nearer still, its bricks (not a landmark: a thousand courses).
		# Or near a fight, or with a hit waiting for them (bricks where the fight is).
		if not s.landmark and bricks_on:
			# Bricked undrawn far away, and the camera near now: again, drawn
			# (its damage kept, Site.dead; its shell stands in for a moment).
			if s.chunk >= 0 and not s.draw and i != _brick_site and dist < BRICK_M - 10.0:
				_free_bricks(i)
			var want := dist < BRICK_M or _fight_want.has(i) or not s.pending.is_empty()
			if want and s.chunk < 0 and i != _brick_site and not _brick_queue.has(i):
				_brick_queue.append(i)
			elif dist > BRICK_DROP and not _fight_keep.has(i) and s.pending.is_empty() \
					and Time.get_ticks_msec() > s.keep_until and (s.chunk >= 0 or _brick_queue.has(i)):
				_brick_queue.erase(i)
				_free_bricks(i)
		# Far: only where its top can crest the horizon, by its size on screen,
		# and fading in where the shell fades out.
		# From its TOP's altitude over the datum (ground + height): a tower on a
		# hill crests sooner than its height alone says.
		var crest := horizon + sqrt(s.top_alt * (2.0 * r + s.top_alt)) + CREST_MARGIN
		var a := 0.0
		if dist < crest:
			var px := s.height * px_per_rad / maxf(dist, 1.0)
			a = smoothstep(PX_FROM, PX_FULL, px)
			if s.landmark:
				a = 1.0
			a *= smoothstep(NEAR_M - NEAR_FADE, NEAR_M + NEAR_FADE, dist)
		var w0 := s.fx * BrickWorld.get_stud_metres()
		var d0 := s.fz * BrickWorld.get_stud_metres()
		a *= seen
		if orbit > 0.0:
			a = maxf(a, orbit) if not s.landmark else a
			# Widened to its minimum on screen, as far as it is in.
			var grow := maxf(min_rad * dist / maxf(w0, d0), 1.0)
			grow = lerpf(1.0, grow, orbit)
			if absf(grow - s.grow) > 0.02 * s.grow:
				s.grow = grow
				var g := Vector3(w0 * grow, s.height, d0 * grow)
				mm.set_instance_transform(i, s.frame * Transform3D(Basis(), Vector3(w0, 0.0, d0) * 0.5)
						* Transform3D(Basis.from_scale(g), -Vector3(g.x, 0.0, g.z) * 0.5))
		elif s.grow != 1.0:
			s.grow = 1.0
			mm.set_instance_transform(i, s.frame * Transform3D(Basis.from_scale(Vector3(w0, s.height, d0)), Vector3.ZERO))
		if a > 0.0 and s.shown_at < 0.0:
			s.shown_at = _time
		# A pop: a jump in the far tier's fade while the top is in plain sight
		# over the horizon. Coming up from behind the curve is not one.
		if absf(a - s.fade) > 0.34 and _time > 2.0:
			var see := horizon + sqrt(maxf(s.top_alt, 0.0) * (2.0 * r + maxf(s.top_alt, 0.0)))
			if dist < see and dist > NEAR_M + NEAR_FADE:
				pops += 1
		max_step = maxf(max_step, absf(a - s.fade) if _time > 2.0 else 0.0)
		if a != s.fade:
			s.fade = a
			var w := s.fx * BrickWorld.get_stud_metres()
			var dd := s.fz * BrickWorld.get_stud_metres()
			mm.set_instance_custom_data(i, Color(a, w, s.height, dd))
		if a > 0.0:
			far_count += 1
	# Beacons a few pixels across, on each landmark's top.
	var bmm := beacons.multimesh
	for k in _landmarks.size():
		var s := sites[_landmarks[k]]
		var top := s.frame * Vector3(s.fx * 0.175, s.height + 2.0, s.fz * 0.175)
		var dist := eye.distance_to(pg * top)
		var size := maxf(BEACON_PX * dist / px_per_rad, 1.5) * seen
		# Only past the near tier, and only from the air or over the horizon line.
		var vis := dist > NEAR_M and dist < horizon + sqrt(s.top_alt * (2.0 * r + s.top_alt)) + CREST_MARGIN
		bmm.set_instance_transform(k, Transform3D(Basis.from_scale(Vector3.ONE * (size if vis else 0.0)), top))


func _make_near(s: Site) -> void:
	var key := Vector3i(s.fx, s.fz, s.courses)
	if not _mesh_cache.has(key):
		_mesh_cache[key] = BuildingShell.build_mesh(s.fx, s.fz, s.courses)
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh_cache[key]
	mi.material_override = brick_material
	mi.transform = s.frame
	# Dithered out at the edge of the near tier, where the far box fades in.
	mi.visibility_range_end = NEAR_M
	mi.visibility_range_end_margin = NEAR_FADE
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mi)
	s.shell = mi
	var body := StaticBody3D.new()
	body.collision_layer = Layers.STRUCTURE
	body.collision_mask = 0
	for bx in BuildingShell.collision_boxes(s.fx, s.fz, s.courses, true):
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = bx.size
		cs.shape = shape
		cs.position = bx.pos
		body.add_child(cs)
	add_child(body)
	body.transform = s.frame
	s.body = body
	_make_occluder(s)
	# Already bricks (a fight bricked it, away from the camera): as they leave one.
	if s.bricked:
		_shell_as_look(s)


## One piece of brick work a frame: start the nearest building waiting (its
## chunk from its shape's template), or fill the next band
## of the one in hand; with its last band, its collision, and the shell goes.
func _brick_step(eye: Vector3) -> void:
	var t0 := Time.get_ticks_usec()
	var what := ""
	if _brick_site < 0:
		if _brick_queue.is_empty():
			_idle_template(eye)
			_note_step(t0, "template")
			return
		var best := 0
		var best_d := INF
		for qi in _brick_queue.size():
			var qs := sites[_brick_queue[qi]]
			var d := -1.0 if not qs.pending.is_empty() else minf(
					eye.distance_to(planet.global_position + qs.frame.origin),
					float(_fight_d.get(_brick_queue[qi], INF)))
			if d < best_d:
				best_d = d
				best = qi
		_brick_site = _brick_queue[best]
		_brick_queue.remove_at(best)
		var bs := sites[_brick_site]
		bs.draw = eye.distance_to(planet.global_position + bs.frame.origin) <= BRICK_M
		_start_bricks(bs)
		what = "start"
	elif not sites[_brick_site].draw:
		# Undrawn: its bricks are in already; its collision now.
		_finish_bricks(_brick_site)
		_brick_site = -1
		what = "finish"
	else:
		var s := sites[_brick_site]
		_harvest_bands(s)
		if s.band_next < bricks.get_chunk_sections(s.chunk):
			_draw_band(s, s.band_next)
			s.band_next += 1
			what = "band"
		elif not s.band_jobs.is_empty():
			what = "upload"
		else:
			_finish_bricks(_brick_site)
			_brick_site = -1
			what = "finish"
	_note_step(t0, what)


func _note_step(t0: int, what: String) -> void:
	var us := Time.get_ticks_usec() - t0
	if us > brick_worst_us:
		brick_worst_us = us
		brick_worst_what = what


## A shape's template, built if there is none: the tower, its front door,
## saved. 5-20 ms; done ahead (prepare_templates, idle frames), not when a
## building is wanted.
func _template(fx: int, fz: int, courses: int) -> int:
	var key := Vector3i(fx, fz, courses)
	if _templates.has(key):
		return _templates[key]
	var c := bricks.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(fx, fz, courses))
	# The city's staircase up the middle (CityScene._add_staircase): its shaft
	# kept clear while the tower is laid, its flight laid after, in the same chunk.
	var stair := _staircase(fx, fz, courses)
	TowerRecipe.build(bricks, c, _palette, fx, fz, courses, [stair.footprint()] if stair != null else [])
	if stair != null:
		stair.build_into(bricks, c, _stair_parts)
	_cut_door(c, fx)
	# Lights under its ceilings (Docs/Lighting.md 6.3).
	CeilingLights.hang(bricks, c, _palette)
	# Its rooms furnished, as plain bricks (11.11, furniture).
	_furniture[key] = _furnish(c, fx, fz, courses, stair)
	# Its storey lines now too, not at its first piece (TowerRecipe.frame's
	# first call was 16 ms).
	_shape_lines(fx, fz, courses)
	_templates[key] = bricks.save_template(c)
	bricks.release_chunk(c)
	return _templates[key]


## Every shape within `radius` of world `p` built now (a scene loading).
## Returns milliseconds.
## What the last prepare_templates took (ms), for the gates.
var templates_ms := 0.0

func prepare_templates(p: Vector3, radius: float) -> float:
	var t0 := Time.get_ticks_usec()
	for s in sites:
		if not s.landmark and p.distance_to(planet.global_position + s.frame.origin) < radius:
			_template(s.fx, s.fz, s.courses)
	templates_ms = (Time.get_ticks_usec() - t0) / 1000.0
	return templates_ms


## In a frame with no brick work: the nearest shape within this of the camera
## that has no template yet.
const TEMPLATE_AHEAD := 600.0


func _idle_template(eye: Vector3) -> void:
	var best: Site = null
	var best_d := TEMPLATE_AHEAD
	for s in sites:
		if s.landmark or _templates.has(Vector3i(s.fx, s.fz, s.courses)):
			continue
		var d := eye.distance_to(planet.global_position + s.frame.origin)
		if d < best_d:
			best_d = d
			best = s
	if best != null:
		_template(best.fx, best.fz, best.courses)


func _start_bricks(s: Site) -> void:
	s.chunk = bricks.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(s.fx, s.fz, s.courses))
	bricks.load_template(_template(s.fx, s.fz, s.courses), s.chunk)
	if not s.dead.is_empty():
		bricks.kill_blocks(s.chunk, s.dead)
	bricks.set_chunk_anchored(s.chunk, true)
	# What a stud holds, as the city's (CityScene._promote): the engine's default
	# is ten times it, and the storey check weighs tipping against it (D2 step 6).
	bricks.set_tension_per_stud(s.chunk, BrickStrength.tension())
	bricks.set_chunk_section_plates(s.chunk, SECTION_PLATES)
	bricks.set_chunk_section_studs(s.chunk, SECTION_STUDS)
	bricks.set_chunk_transform(s.chunk, planet.global_transform * s.frame)
	s.brick_node = Node3D.new()
	s.brick_node.name = "Bricks"
	s.brick_node.transform = s.frame
	add_child(s.brick_node)
	s.band_next = 0


## The staircase a shape gets, as the city's buildings get theirs: on the
## lattice point inside the walls, every storey's steps; null with no room.
func _staircase(fx: int, fz: int, courses: int) -> Fixture:
	var sx := TowerRecipe.stair_line(fx)
	var sz := TowerRecipe.stair_line(fz)
	if sx < 0 or sz < 0:
		return null
	var f := Fixture.new()
	f.kind = "staircase"
	f.params = {"steps": StaircaseRecipe.steps_for_courses(courses), "colour": 11}
	f.cell = Vector3i(sx, TowerRecipe.SLAB_PLATES, sz)
	return f


## A front door in the middle of the ground storey's -Z wall: the bricks in a
## DOOR_WIDE x five-course box taken out (remove_block: as never placed), the
## lintel course over it left. A city tower has none -- its squads breach --
## but a town on a planet is walked into.
## Furniture (Docs/Planets.md 11.11): every room of a shape furnished once, in
## its template, the city's way (RoomManifest.rooms_for, items_for) -- but laid
## as PLAIN bricks, as KitFurnish lays a station's: in the bake, so the bands draw
## it; solid; bricks to the AI; broken and carried off with its floor. The
## staircase's footprint is a post in every room it crosses (BuildingRegistry.
## rooms_of: furniture stood on nothing in the stairwell), and so is a lane from
## the front door, DOOR_LANE studs in. Shape -> the furniture's block ids.
var _furniture := {}
const DOOR_LANE := 8

func _furnish(c: int, fx: int, fz: int, courses: int, stair: Fixture) -> PackedInt32Array:
	var keep: Array = []
	if stair != null:
		keep = TowerRecipe.snap_keepouts([stair.footprint()], fx, fz)
	@warning_ignore("integer_division")
	var lane := Rect2i(fx / 2 - TowerRecipe.DOOR_WIDE / 2 - 1, 0, TowerRecipe.DOOR_WIDE + 2, DOOR_LANE)
	var out := PackedInt32Array()
	var i := 0
	for room in RoomManifest.rooms_for(fx, fz, courses, hash(Vector3i(fx, fz, courses))):
		var plan := Rect2i(room.lo.x, room.lo.z, room.size.x, room.size.z)
		# Copied first: a room's posts are the lattice's own array, shared.
		var mine: Array[Rect2i] = room.posts.duplicate()
		for k in keep:
			if (k as Rect2i).intersects(plan):
				mine.append(k)
		if room.lo.y < TowerRecipe.STOREY_PLATES and lane.intersects(plan):
			mine.append(lane)
		room.posts = mine
		for item in RoomManifest.items_for(room):
			out.append_array(RoomManifest.build_item(bricks, c, _palette, item, 4 + i % 8,
					Vector3i.ZERO, [], false))
			i += 1
	return out


## The furniture of site `i`'s shape: block ids in its chunk.
func furniture_of(i: int) -> PackedInt32Array:
	var s := sites[i]
	return _furniture.get(Vector3i(s.fx, s.fz, s.courses), PackedInt32Array())


func _cut_door(chunk: int, fx: int) -> void:
	@warning_ignore("integer_division")
	var x0 := fx / 2 - TowerRecipe.DOOR_WIDE / 2
	var y0 := TowerRecipe.SLAB_PLATES
	var y1 := y0 + 5 * TowerRecipe.PLATES_PER_COURSE
	var gone := {}
	for x in range(x0, x0 + TowerRecipe.DOOR_WIDE):
		for z in TowerRecipe.WALL_THICK:
			for y in range(y0, y1):
				var b := bricks.block_at(chunk, Vector3i(x, y, z))
				if b >= 0 and not gone.has(b):
					gone[b] = true
					bricks.remove_block(chunk, b)


## A band drawn as a box a brick, the city's way (BrickBoxes; HandoffPerf.md
## 8.2, Docs/PlanetCost.md 5.4): one MultiMesh of unit boxes scaled to the
## bricks, filled from the chunk's blocks in the frame -- no bake, no mesh job,
## no upload -- and a hit fills again only the band it touched. Parts that are
## not boxes (the stairs) are their own faces on the band node's mesh. Its open
## studs (a roof, a ledge) are a MultiMesh of their own, drawn only near.
func _draw_band(s: Site, band: int) -> void:
	if s.brick_node == null or s.chunk < 0:
		return
	var node: MeshInstance3D = s.band_nodes.get(band)
	var held := 0
	if node != null and node.has_meta(BrickBoxes.SPECIAL):
		held = int(node.get_meta(BrickBoxes.SPECIAL))
	var got: Array = bricks.get_instance_buffers(s.chunk, PackedInt32Array([band]), PackedInt64Array([held]))
	if got.is_empty():
		return
	var entry: Dictionary = got[0]
	if node == null:
		if int(entry.alive) == 0:
			return   # nothing in it: no node
		node = MeshInstance3D.new()
		node.name = "Band%d" % band
		node.material_override = brick_material
		# The shell casts the building's shadow (_finish_bricks): every floor and
		# wall of a tower in the sun's cascades tripled the GPU's frame.
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_draw_range(node, BRICK_DRAW_M, BRICK_DRAW_FADE)
		s.brick_node.add_child(node)
		s.band_nodes[band] = node
	# The faces of its parts that are not boxes (the stairs): their mesh is made
	# on a worker and given to the band when done (_harvest_bands) -- made here
	# it went to the renderer on the main thread, a 48 ms frame on a walk.
	var special: Array = entry.get("special", [])
	if not bool(entry.get("special_same", false)) and not special.is_empty():
		entry["special"] = []
		var holder := [null]
		var task := WorkerThreadPool.add_task(func() -> void:
				var m := ArrayMesh.new()
				m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, special)
				holder[0] = m, false, "planet band parts")
		s.band_jobs.append([task, holder, band, int(entry.get("special_stamp", 0))])
	var boxes := BrickBoxes.fill(node, entry, brick_material, Callable())
	_draw_range(boxes, BRICK_DRAW_M, BRICK_DRAW_FADE)
	band_fills += 1
	# Its open studs: a floor's under a ceiling show only through a window.
	var sg: Array = bricks.get_chunk_studs_and_open(s.chunk, band)
	var open: PackedFloat32Array = BrickWorld.split_studs(sg[0], Vector3.ZERO,
			PackedFloat32Array([INF]), sg[1], 0)[0]
	@warning_ignore("integer_division")
	var n := open.size() / 16
	var studs := node.get_node_or_null(^"Studs") as MultiMeshInstance3D
	if studs == null and n > 0:
		studs = MultiMeshInstance3D.new()
		studs.name = "Studs"
		studs.material_override = brick_material
		studs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		studs.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = PieceMeshes.stud()
		studs.multimesh = mm
		_draw_range(studs, STUD_DRAW_M, STUD_DRAW_FADE)
		node.add_child(studs)
	if studs != null:
		studs.multimesh.instance_count = n
		if n > 0:
			studs.multimesh.buffer = open
		studs.visible = n > 0


## Bands filled (a gate counts a hit's refill by it).
var band_fills := 0


## Drawn within `metres` of the camera, dithered out over `fade`.
static func _draw_range(g: GeometryInstance3D, metres: float, fade: float) -> void:
	g.visibility_range_end = metres
	g.visibility_range_end_margin = fade
	g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


## The meshes of bands' parts that are not boxes, made on workers: each given
## to its band once done, if the band still stands for the same parts (its
## SPECIAL stamp); never waited for.
func _harvest_bands(s: Site) -> void:
	var k := 0
	while k < s.band_jobs.size():
		var job: Array = s.band_jobs[k]
		if not WorkerThreadPool.is_task_completed(int(job[0])):
			k += 1
			continue
		WorkerThreadPool.wait_for_task_completion(int(job[0]))
		s.band_jobs.remove_at(k)
		var node: MeshInstance3D = s.band_nodes.get(int(job[2]))
		if node == null or not is_instance_valid(node):
			continue
		if int(node.get_meta(BrickBoxes.SPECIAL, 0)) == int(job[3]):
			node.mesh = (job[1] as Array)[0]


func _finish_bricks(i: int) -> void:
	var s := sites[i]
	# The city's banded collision, merged: shaped before it is in the space
	# (shapes added to a body in it update the broadphase one by one -- 300-1000
	# ms for a tower, against 1.5 ms outside it).
	s.collision = BuildingCollision.new(bricks, s.chunk, get_world_3d().space,
			planet.global_transform * s.frame, true)
	s.bricked = true
	bricked_count += 1
	# The shell and its walls go: the bricks are the building now.
	_shell_as_look(s)
	site_bricks.emit(i, true)
	# Hits that came while it was a shell land now, in order.
	if not s.pending.is_empty():
		var hits := s.pending
		s.pending = []
		for h in hits:
			damage(planet.global_transform * (h[0] as Vector3), h[1])
		pending_landed += hits.size()
		# Kept a while: the next round at it lands on bricks, rather than each
		# one bricking it and freeing it again the frame after.
		s.keep_until = Time.get_ticks_msec() + HIT_KEEP_MS


## A materialised building's shell: not drawn, its outline still casting the
## building's shadow; its look past BRICK_DRAW_M; its walls no longer solid.
func _shell_as_look(s: Site) -> void:
	if s.shell != null and s.shell_look == null:
		s.shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		var look := MeshInstance3D.new()
		look.mesh = s.shell.mesh
		look.material_override = brick_material
		look.transform = s.frame
		look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		look.visibility_range_begin = BRICK_DRAW_M
		look.visibility_range_begin_margin = BRICK_DRAW_FADE
		look.visibility_range_end = NEAR_M
		look.visibility_range_end_margin = NEAR_FADE
		look.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(look)
		s.shell_look = look
	if s.body != null:
		s.body.collision_layer = 0


func _free_bricks(i: int) -> void:
	var s := sites[i]
	if i == _brick_site:
		_brick_site = -1
	if s.chunk < 0:
		return
	s.dead = site_gone(i)
	if s.bricked:
		bricked_count -= 1
	s.bricked = false
	# Their meshes are not wanted: left to finish rather than waited for.
	for job in s.band_jobs:
		TaskReaper.drop(int(job[0]))
	s.band_jobs.clear()
	if s.collision != null:
		s.collision.free_bodies()
		s.collision = null
	s.band_nodes.clear()
	s.remesh = PackedInt32Array()
	if s.brick_node != null:
		s.brick_node.queue_free()
		s.brick_node = null
	bricks.release_chunk(s.chunk)
	s.chunk = -1
	if s.shell != null:
		s.shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	if s.shell_look != null:
		s.shell_look.queue_free()
		s.shell_look = null
	if s.body != null:
		s.body.collision_layer = Layers.STRUCTURE
	site_bricks.emit(i, false)


func _exit_tree() -> void:
	# Bands still uploading: waited for, or the pool tears down under them.
	for s in sites:
		for job in s.band_jobs:
			WorkerThreadPool.wait_for_task_completion(int(job[0]))
		s.band_jobs.clear()
		# Its collision is RIDs, not nodes: nothing frees them but this.
		if s.collision != null:
			s.collision.free_bodies()
			s.collision = null


## The floating origin moved the scene: every chunk's transform is the world's.
func on_origin_shift() -> void:
	for s in sites:
		if s.chunk >= 0:
			bricks.set_chunk_transform(s.chunk, planet.global_transform * s.frame)
		# Its collision is RIDs in the world: built again where it is now (from
		# the live bricks, so what was shot out stays out).
		if s.collision != null:
			s.collision.free_bodies()
			s.collision = BuildingCollision.new(bricks, s.chunk, get_world_3d().space,
					planet.global_transform * s.frame, true)
	if pieces != null:
		pieces.on_origin_shift()


# --- damage (Docs/Planets.md 11.11, D1) --------------------------------------------

## The materialised site a world point is in (its box, half a metre round), or -1.
func site_at(p: Vector3) -> int:
	var stud := BrickWorld.get_stud_metres()
	for i in sites.size():
		var s := sites[i]
		if not s.bricked:
			continue
		var l := (planet.global_transform * s.frame).affine_inverse() * p
		if l.x > -0.5 and l.z > -0.5 and l.y > -0.5 and l.x < s.fx * stud + 0.5 \
				and l.z < s.fz * stud + 0.5 and l.y < s.height + 0.5:
			return i
	return -1


## The building, bricks or not (not a landmark, not toppled), whose box world
## `point` is in, half a metre round; -1 when none.
func _site_box_at(p: Vector3) -> int:
	var stud := BrickWorld.get_stud_metres()
	var lp := planet.global_transform.affine_inverse() * p
	for i in sites.size():
		var s := sites[i]
		if s.landmark or s.toppled or s.frame.origin.distance_to(lp) > 80.0:
			continue
		var l := s.frame.affine_inverse() * lp
		if l.x > -0.5 and l.z > -0.5 and l.y > -0.5 and l.x < s.fx * stud + 0.5 \
				and l.z < s.fz * stud + 0.5 and l.y < s.height + 0.5:
			return i
	return -1


# --- bricks where the fight is (Docs/Planets.md 11.11) ---------------------------

## A building this near a fighter is bricks; freed only past FIGHT_DROP from
## every fighter (and BRICK_DROP from the camera). At most FIGHT_MAX at once.
const FIGHT_M := 60.0
const FIGHT_DROP := 100.0
const FIGHT_MAX := 12
## Hits kept for a building until its bricks are in.
const PENDING_MAX := 32
## A building a waiting hit bricked stays bricks this long after (ms).
const HIT_KEEP_MS := 10000
## Site -> metres to the nearest fighter (within FIGHT_DROP); the sites a fight
## wants bricks for; those it keeps.
var _fight_d := {}
var _fight_want := {}
var _fight_keep := {}
var fighters := 0
var pending_kept := 0
var pending_landed := 0


## Where the AI's fighters on this world are now (world points): the scene's,
## twice a second.
func set_fights(points: PackedVector3Array) -> void:
	fighters = points.size()
	_fight_d.clear()
	_fight_want.clear()
	_fight_keep.clear()
	if points.is_empty():
		return
	var stud := BrickWorld.get_stud_metres()
	var pg := planet.global_transform
	var near: Array = []
	for i in sites.size():
		var s := sites[i]
		if s.landmark or s.toppled:
			continue
		var mid := pg * (s.frame * Vector3(s.fx * stud * 0.5, 0.0, s.fz * stud * 0.5))
		var reach := Vector2(s.fx, s.fz).length() * stud * 0.5
		var d := INF
		for p in points:
			d = minf(d, maxf(p.distance_to(mid) - reach, 0.0))
		if d < FIGHT_DROP:
			_fight_d[i] = d
			_fight_keep[i] = true
			if d < FIGHT_M:
				near.append([d, i])
	near.sort_custom(func(a, b): return a[0] < b[0])
	for k in mini(near.size(), FIGHT_MAX):
		_fight_want[near[k][1]] = true


## A round or a blast at world `point` (StructuralDamage.for_shot's record:
## {blast, radius, hp}), as the city's bricks take one: a gun wears them
## (chip_hit), ordnance blasts them (apply_hit). The killed bricks' shapes go,
## their bands are drawn again, the AI's maps forget the spot. False when no
## building's bricks are there.
func damage(point: Vector3, shot: Dictionary) -> bool:
	var blast := bool(shot.get("blast", false))
	var radius := float(shot.get("radius", 0.0))
	# A piece first (D2 step 3): a round in one is that piece's; a blast is every
	# piece in its reach and the building under it as well.
	var on_piece := false
	if blast:
		for p in pieces.pieces_near(point, radius):
			on_piece = pieces.damage(p, point, shot) > 0 or on_piece
	else:
		var hit := pieces.piece_at(point)
		if hit != null:
			pieces.damage(hit, point, shot)
			return true
	var i := site_at(point)
	if i < 0:
		# A building that is not bricks yet: the hit waits for them.
		var j := _site_box_at(point)
		if j < 0 or not bricks_on:
			return on_piece
		var w := sites[j]
		if w.pending.size() < PENDING_MAX:
			w.pending.append([planet.global_transform.affine_inverse() * point, shot])
			pending_kept += 1
		return true
	var s := sites[i]
	var e := damage_log.record(0, DamageLog.Kind.BLAST if blast else DamageLog.Kind.CHIP, s.chunk,
			point, radius, Vector3.ZERO, int(shot.get("hp", 0)))
	var killed := DamageLog.apply_entry(bricks, s.chunk, e)
	if killed.is_empty():
		return true
	# Thrown as crumbs, as a piece's are -- a blast's ring, not its core.
	pieces.crumbs.throw(bricks, s.chunk, killed, Vector3.ZERO, point,
			radius * IslandManager.BLAST_CORE if blast else 0.0)
	var r := Vector3.ONE * (radius + 1.0)
	after_kill(i, killed, AABB(point - r, r * 2.0))
	return true


## Bricks of site `i` just killed (a hit's -- or a pass's, by id): their shapes
## off, their bands drawn again, the AI's maps told (`box`, world), and the
## structure asked what falls now.
func after_kill(i: int, killed: PackedInt32Array, box: AABB) -> void:
	var s := sites[i]
	s.opened = true
	_drop_occluder(s)
	bricks_killed += killed.size()
	s.collision.disable(killed)
	for b in s.collision.bands_of(killed):
		if not s.remesh.has(b):
			s.remesh.append(b)
	site_damaged.emit(i, box)
	s.solve_due = true


## What a hit left hanging comes loose and falls (D2), the city's way: one
## solve_structure -- stress, then balance, then what is joined to nothing,
## the cascade of joints failing under the load the last ones carried, inside
## CASCADE_BUDGET_MS (CityScene's numbers) -- and each loose group cut out as a
## falling piece (PlanetPieces). Asked again the frame after anything left:
## what is left may be hanging now. The ONE place the planet asks its bricks
## what falls -- so whatever answers it later (Docs/HandoffDestructionNext.md,
## "a chassis") answers it here.
const CASCADE_ROUNDS := 48
const CASCADE_BUDGET_MS := 3.0

func _solve_site(i: int) -> void:
	var s := sites[i]
	s.solve_due = false
	var t0 := Time.get_ticks_usec()
	var solve: Dictionary = bricks.solve_structure(s.chunk, CASCADE_ROUNDS, CASCADE_BUDGET_MS)
	solves += 1
	solve_worst_ms = maxf(solve_worst_ms, float(Time.get_ticks_usec() - t0) / 1000.0)
	var res: Dictionary = solve.stress
	# Off balance as a whole (the centre of mass outside what holds it up): it
	# goes over in one piece (D2 step 4; CityScene's check, in the site's own
	# grid, which is the tangent frame).
	var stability: Dictionary = solve.stability
	if not bool(stability.get("stable", true)) and not s.toppled:
		print("[planet] building %d is toppling: centre of mass %.1f m outside its support, %d bricks" % [
				i, float(stability.get("overhang", 0.0)), (stability.get("blocks", PackedInt32Array()) as PackedInt32Array).size()])
		_topple(i)
		return
	if int(res.get("failures", 0)) > 0 or int(res.get("reattached", 0)) > 0:
		# When it ran, relative to the hits round it, decides what it failed.
		damage_log.record(0, DamageLog.Kind.SOLVE, s.chunk, Vector3.ZERO, 0.0,
				Vector3(1.0, 0.0, 0.0), int(res.get("rounds", 0)))
	var groups: Array = solve.groups
	if groups.is_empty():
		# Nothing is loose -- but can each storey still carry what is above it?
		# (D2 step 6.) If not, it is cut, and the next solve sheds what it let go.
		if _storey_fail(i):
			s.solve_due = true
			return
		# Joints failed but nothing is loose yet: the next round may let it go.
		s.solve_due = int(res.get("failures", 0)) > 0
		return
	var all := PackedInt32Array()
	for g in groups:
		all.append_array(g as PackedInt32Array)
	# Its shapes and its drawing let go first: the piece is the bricks now.
	var box := bricks.get_blocks_box(s.chunk, all)
	s.collision.disable(all)
	for b in s.collision.bands_of(all):
		if not s.remesh.has(b):
			s.remesh.append(b)
	pieces.shed(s.chunk, groups, Vector3.ZERO, floor_lines(s))
	site_damaged.emit(i, (planet.global_transform * s.frame) * box.grow(1.0))
	s.solve_due = true


## Storey by storey, can what is left carry what is above it? (D2 step 6; the
## city's CityScene._gravity_fail and _region_fail, BrickWorld.gravity_check.)
## The stress solve fails only joints in tension, and the stability test only
## asks whether the whole building stands on its foundation: a storey shot away
## but for one corner holds the storeys above it up for good.
##   TIP    what is above, off the edge of what is left: cut clean at that
##          boundary (a seam), and it goes over the edge as a piece.
##   CRUSH  too much on too little: everything in the storey under that
##          boundary is torn loose, and what is above comes down a floor.
## The cut is a SEVER across the site's own up (its frame's Y -- Gravity.up_at
## there), never +Y. True when something was cut.
## The city's CityScene.CRUSH_PER_STUD: what a stud bears, in units of what it
## held in tension at BrickStrength.SCALED. Settable: the gate weakens a tower.
const CRUSH_PER_STUD := 20.0
var crush_per_stud := CRUSH_PER_STUD
var storey_fails := {"tip": 0, "crush": 0, "region": 0}
var storey_worst_ms := 0.0

func _storey_fail(i: int) -> bool:
	var s := sites[i]
	if s.toppled or s.chunk < 0:
		return false
	var t0 := Time.get_ticks_usec()
	var r: Dictionary = bricks.gravity_check(s.chunk,
			crush_per_stud * BrickStrength.SCALED / bricks.get_tension_per_stud(s.chunk))
	storey_worst_ms = maxf(storey_worst_ms, float(Time.get_ticks_usec() - t0) / 1000.0)
	var up := bricks.get_chunk_transform(s.chunk).basis.y.normalized()
	var storey := float(TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M
	var e: DamageLog.Entry
	var kind := ""
	if float(r.get("ratio", 0.0)) >= 1.0 and r.has("level"):
		var level: Vector3 = r.level
		kind = str(r.kind)
		e = DamageLog.Entry.new()
		e.kind = DamageLog.Kind.SEVER
		e.normal = up
		if kind == "tip":
			e.point = level
			e.flags = DamageLog.FLAG_SEAM
		else:
			# The storey under the boundary: its middle, and a storey thick.
			e.point = level - up * storey * 0.5
			e.radius = storey
	elif float(r.get("region_ratio", 0.0)) >= 1.0 and r.has("region"):
		# The whole boundary holds; one region of it does not: that region's
		# storey only (DamageLog.region_crush, about the site's up).
		kind = "region"
		e = DamageLog.region_crush(bricks, s.chunk, r, storey)
		e.normal = up
	else:
		return false
	e.target = s.chunk
	var cut := DamageLog.apply_entry(bricks, s.chunk, e)
	if cut.is_empty():
		return false
	damage_log.add(e)
	if kind != "tip":
		# Torn loose, and on the planet a brick joined to nothing is a crumb (D2
		# step 2). Left in the chunk, the torn storey went with what it carried:
		# the solve's loose group does not part at a torn joint, so the top fell
		# as one piece with its storey under it, and stood where it stood.
		bricks.kill_blocks(s.chunk, cut)
		# As the city records a group nobody keeps a body of (IslandManager's
		# cap): a DETACH of those blocks, gone (FLAG_GONE).
		var gone := DamageLog.Entry.new()
		gone.kind = DamageLog.Kind.DETACH
		gone.target = s.chunk
		gone.blocks = cut
		gone.flags = DamageLog.FLAG_GONE
		damage_log.add(gone)
		pieces.crumbs.throw(bricks, s.chunk, cut)
		var box := (planet.global_transform * s.frame) * bricks.get_blocks_box(s.chunk, cut)
		after_kill(i, cut, box.grow(1.0))
	storey_fails[kind] = int(storey_fails.get(kind, 0)) + 1
	var what := {"tip": "tips over", "crush": "is crushed", "region": "is crushed under %s studs of it" % str(r.get("region"))}
	var reg := kind == "region"
	print("[planet] building %d: the storey under plate %d %s (%.1fx what it can, %.0f above), %d bricks cut" % [
			i, int(r.get("region_level_cell" if reg else "level_cell", -1)), what[kind],
			float(r.get("region_ratio" if reg else "ratio", 0.0)),
			float(r.get("region_mass_above" if reg else "mass_above", 0.0)), cut.size()])
	return true


## Site `i` handed over whole as one falling piece (PlanetPieces.adopt): its
## collision freed first, its drawing carried by the piece, its shell and far
## box gone for good, the AI's maps told to forget the box.
func _topple(i: int) -> void:
	var s := sites[i]
	if s.toppled or s.chunk < 0:
		return
	s.toppled = true
	s.solve_due = false
	_drop_occluder(s)
	if i == _brick_site:
		_brick_site = -1
	_brick_queue.erase(i)
	# Their meshes are not wanted: left to finish rather than waited for.
	for job in s.band_jobs:
		TaskReaper.drop(int(job[0]))
	s.band_jobs.clear()
	if s.collision != null:
		s.collision.free_bodies()
		s.collision = null
	if s.shell_look != null:
		s.shell_look.queue_free()
		s.shell_look = null
	if s.shell != null:
		_free_near(s)
	if s.bricked:
		bricked_count -= 1
	s.bricked = false
	s.fade = 0.0
	far.multimesh.set_instance_custom_data(i, Color(0.0, 0.0, 0.0, 0.0))
	var box := site_box(i)
	var carried := s.brick_node
	s.brick_node = null
	s.band_nodes.clear()
	s.remesh = PackedInt32Array()
	var chunk := s.chunk
	s.chunk = -1
	pieces.adopt(chunk, carried, floor_lines(s))
	toppled_count += 1
	site_damaged.emit(i, box.grow(2.0))


## A site's storey lines, in plates of its grid: where a landing prefers to
## snap a piece of it (D2 step 7; the city's BuildingRegistry.floor_lines,
## TowerRecipe.frame's floors). A shape's once, with its template.
var _floor_lines := {}
var floor_lines_worst_ms := 0.0

func floor_lines(s: Site) -> PackedInt32Array:
	return _shape_lines(s.fx, s.fz, s.courses)


func _shape_lines(fx: int, fz: int, courses: int) -> PackedInt32Array:
	var key := Vector3i(fx, fz, courses)
	if not _floor_lines.has(key):
		var t0 := Time.get_ticks_usec()
		var lines := PackedInt32Array()
		for f in TowerRecipe.frame(fx, fz, courses).floors:
			lines.append(int(f[0]))
		lines.sort()
		_floor_lines[key] = lines
		floor_lines_worst_ms = maxf(floor_lines_worst_ms, float(Time.get_ticks_usec() - t0) / 1000.0)
	return _floor_lines[key]


## Once a frame: merge again the bands hits changed (a few), and draw again the
## bands they took bricks out of (boxes: filled again in the frame).
const FLUSH_BUDGET := 2


func _damage_step() -> void:
	# One site's structure a frame: a solve is up to CASCADE_BUDGET_MS.
	for i in sites.size():
		if sites[i].solve_due and sites[i].bricked and sites[i].collision != null:
			_solve_site(i)
			break
	for i in sites.size():
		var s := sites[i]
		if s.collision == null:
			continue
		if s.collision.any_stale():
			s.collision.flush(FLUSH_BUDGET)
		if not s.draw:
			s.remesh = PackedInt32Array()
			continue
		if not s.remesh.is_empty() and i != _brick_site:
			for b in s.remesh:
				_draw_band(s, b)
			s.remesh = PackedInt32Array()
		elif not s.band_jobs.is_empty() and i != _brick_site:
			_harvest_bands(s)


## The world box a site stands in (for the AI: what to forget when its bricks change).
func site_box(i: int) -> AABB:
	var s := sites[i]
	var stud := BrickWorld.get_stud_metres()
	return (planet.global_transform * s.frame) * AABB(Vector3.ZERO, Vector3(s.fx * stud, s.height, s.fz * stud))


## The bricks site `i` has lost.
func site_gone(i: int) -> PackedInt32Array:
	var s := sites[i]
	if s.chunk < 0:
		return s.dead
	var gone := bricks.get_dead_blocks(s.chunk)
	gone.append_array(bricks.get_detached_blocks(s.chunk))
	return gone


## As a save left it: its bricks gone, or toppled and no building any more. Before
## its bricks are laid.
func restore_site(i: int, gone: PackedInt32Array, p_toppled: bool) -> void:
	var s := sites[i]
	s.dead = gone
	if not gone.is_empty():
		s.opened = true
		_drop_occluder(s)
	if p_toppled and not s.toppled:
		s.toppled = true
		if s.shell != null:
			_free_near(s)
		far.multimesh.set_instance_custom_data(i, Color(0.0, 0.0, 0.0, 0.0))


func _free_near(s: Site) -> void:
	s.shell.queue_free()
	s.shell = null
	_drop_occluder(s)
	if s.body != null:
		s.body.queue_free()
		s.body = null
