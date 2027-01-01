class_name PieceMeshes

## Small shared meshes, built once in code and reused by every MultiMesh.
##
## These are the GAME meshes, not the print meshes. Spec §3 gives the print
## dimensions (8 mm stud pitch, 4.8 mm stud contact diameter, 1.7 mm stud
## height) and spec §2 the house style (tapered, faceted, 8 or 16 sides, 2 mm
## centre hole). At 1:43.75 the hole is 0.0875 m and is never more than a pixel
## on screen, so the game stud drops it and the print part keeps it — which is
## exactly the "same authored part, differing only by decimation" split B3 asks
## for.

## Mirrors of the grid constants. `BrickWorld.get_stud_metres()` is the
## authority (D6) but a `const` cannot call it, so the probe asserts parity
## rather than trusting these.
const STUD := 0.35
const PLATE := 0.14

## 4.8 mm contact diameter on an 8 mm pitch, at 1:43.75.
const STUD_R := 0.105
const STUD_H := 0.074
## Spec §2: slightly tapered, so it reads as printed and grips.
const STUD_TAPER := 0.86
const STUD_BEVEL := 0.005

const SIDES := 8

static var _stud: ArrayMesh = null
static var _stud_plain: ArrayMesh = null
static var _stud_card: ArrayMesh = null
static var _stud_card_material: ShaderMaterial = null
static var _round_plate: ArrayMesh = null
static var _tuft: ArrayMesh = null
static var _pebble: ArrayMesh = null
static var _slopes := {}   ## depth (studs) -> ArrayMesh


## An 8-sided tapered stud with a 45-degree rim bevel and a fan cap.
## 38 triangles, no bottom face.
##
## No bottom because a stud is always sitting on something. That is a third of
## the triangles gone for nothing, and at 8.3k instances (Terrain section 7.2)
## a third is 60k triangles a frame.
##
## The RIM BEVEL is the second half of the same argument `chamfered_box` makes.
## A stud is the most numerous geometry on screen, but it is also entirely
## silhouette -- it sticks up off the surface, so every one of its edges is
## against something else -- and it is ONE shared mesh. 16 extra triangles are
## paid once, not 8,300 times. The sharp top rim was the last hard 90-degree
## corner left on anything the player gets close to.
##
## Spec section 2 asks for a small rounded fillet on top edges. A one-segment
## 45-degree cut is the cheap version of a fillet and is what a printer
## actually produces at this size.
static func stud() -> ArrayMesh:
	if _stud != null:
		return _stud
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top_r := STUD_R * STUD_TAPER
	# The bevel eats the last slice of height and the last sliver of radius.
	# A printed stud's top edge is the outer wall's bead turning over: about
	# half a layer of rounding, not a 13 mm cut (the sliced G-code, drawn by
	# tools/shots/toolpath_compare.gd) -- that was a wide shiny ring on every stud.
	var bev: float = minf(STUD_BEVEL, minf(top_r * 0.34, STUD_H * 0.34))
	var rim_y := STUD_H - bev
	var cap_r := top_r - bev

	for i in SIDES:
		var a0 := TAU * float(i) / float(SIDES)
		var a1 := TAU * float(i + 1) / float(SIDES)
		var c0 := Vector2(cos(a0), sin(a0))
		var c1 := Vector2(cos(a1), sin(a1))
		var n := (Vector3(c0.x + c1.x, 0.0, c0.y + c1.y)).normalized()
		var b0 := Vector3(c0.x * STUD_R, 0.0, c0.y * STUD_R)
		var b1 := Vector3(c1.x * STUD_R, 0.0, c1.y * STUD_R)
		var t0 := Vector3(c0.x * top_r, rim_y, c0.y * top_r)
		var t1 := Vector3(c1.x * top_r, rim_y, c1.y * top_r)
		_quad_n(st, n, b0, b1, t1, t0)
		# The 45-degree rim: halfway between the side normal and straight up.
		var r0 := Vector3(c0.x * cap_r, STUD_H, c0.y * cap_r)
		var r1 := Vector3(c1.x * cap_r, STUD_H, c1.y * cap_r)
		_quad_n(st, (n + Vector3.UP).normalized(), t0, t1, r1, r0)

	var up := Vector3.UP
	for i in range(1, SIDES - 1):
		var a0 := 0.0
		var a1 := TAU * float(i) / float(SIDES)
		var a2 := TAU * float(i + 1) / float(SIDES)
		_tri_n(st, up,
			Vector3(cos(a0) * cap_r, STUD_H, sin(a0) * cap_r),
			Vector3(cos(a1) * cap_r, STUD_H, sin(a1) * cap_r),
			Vector3(cos(a2) * cap_r, STUD_H, sin(a2) * cap_r))
	_stud = st.commit()
	return _stud


## The same stud with no rim bevel: 22 triangles to `stud`'s 38. Past a few
## metres the 13 mm rim is under a pixel or two (Terrain.md 17.12's
## `17.8 / distance`), so the terrain draws this one there and the bevelled
## one only on tiles round the camera (TerrainTile.set_near) -- and bricks do
## the same, a band of mesh at a time (BrickNear).
static func stud_plain() -> ArrayMesh:
	if _stud_plain != null:
		return _stud_plain
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top_r := STUD_R * STUD_TAPER
	for i in SIDES:
		var a0 := TAU * float(i) / float(SIDES)
		var a1 := TAU * float(i + 1) / float(SIDES)
		var c0 := Vector2(cos(a0), sin(a0))
		var c1 := Vector2(cos(a1), sin(a1))
		var n := (Vector3(c0.x + c1.x, 0.0, c0.y + c1.y)).normalized()
		_quad_n(st, n, Vector3(c0.x * STUD_R, 0.0, c0.y * STUD_R),
			Vector3(c1.x * STUD_R, 0.0, c1.y * STUD_R),
			Vector3(c1.x * top_r, STUD_H, c1.y * top_r),
			Vector3(c0.x * top_r, STUD_H, c0.y * top_r))
	for i in range(1, SIDES - 1):
		var a1 := TAU * float(i) / float(SIDES)
		var a2 := TAU * float(i + 1) / float(SIDES)
		_tri_n(st, Vector3.UP,
			Vector3(top_r, STUD_H, 0.0),
			Vector3(cos(a1) * top_r, STUD_H, sin(a1) * top_r),
			Vector3(cos(a2) * top_r, STUD_H, sin(a2) * top_r))
	_stud_plain = st.commit()
	return _stud_plain


## The FAR stud: one quad, two triangles, for bricks past BrickNear.stud_radius.
## Its corners are only where it starts: shaders/stud_card.gdshader turns it to
## face the camera and sizes it to the stud's outline every frame, so its UV is
## the card's own coordinates (x across, -1..1; y up, 0..1) and its box is set
## to hold the card whichever way it turns.
static func stud_card() -> ArrayMesh:
	if _stud_card != null:
		return _stud_card
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var tall := STUD_H + STUD_R * 2.0
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-STUD_R, 0, 0), Vector3(STUD_R, 0, 0),
			Vector3(STUD_R, tall, 0), Vector3(-STUD_R, tall, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK,
			Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(-1, 0), Vector2(1, 0), Vector2(1, 1),
			Vector2(-1, 1)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
	_stud_card = ArrayMesh.new()
	_stud_card.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	# Drawn up to three times its outline long from steep above (max_tilt).
	_stud_card.custom_aabb = AABB(Vector3(-STUD_R * 4.0, -STUD_R, -STUD_R * 4.0),
			Vector3(STUD_R * 8.0, tall * 3.0 + STUD_R * 2.0, STUD_R * 8.0))
	return _stud_card


static func stud_card_material() -> ShaderMaterial:
	if _stud_card_material == null:
		_stud_card_material = ShaderMaterial.new()
		_stud_card_material.shader = load("res://shaders/stud_card.gdshader")
		_stud_card_material.set_shader_parameter("stud_radius", STUD_R)
		_stud_card_material.set_shader_parameter("stud_height", STUD_H)
	return _stud_card_material


## A 1x1 round plate: the water surface piece (spec §4). Octagonal skirt plus a
## cap, no bottom above water. The instance's Y scale is driven per-frame by the
## vertex shader to make the column down to the trough, so the skirt is built
## one unit tall and stretched.
static func round_plate() -> ArrayMesh:
	if _round_plate != null:
		return _round_plate
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := STUD * 0.5
	# Skirt hangs DOWN from y=0 by one unit, so a vertex-shader scale of `d`
	# gives a column `d` metres deep with the top face staying put.
	for i in SIDES:
		var a0 := TAU * float(i) / float(SIDES)
		var a1 := TAU * float(i + 1) / float(SIDES)
		var c0 := Vector2(cos(a0), sin(a0))
		var c1 := Vector2(cos(a1), sin(a1))
		var n := Vector3(c0.x + c1.x, 0.0, c0.y + c1.y).normalized()
		var t0 := Vector3(c0.x * r, 0.0, c0.y * r)
		var t1 := Vector3(c1.x * r, 0.0, c1.y * r)
		var b0 := Vector3(c0.x * r, -1.0, c0.y * r)
		var b1 := Vector3(c1.x * r, -1.0, c1.y * r)
		_tri(st, n, b0, t0, t1)
		_tri(st, n, b0, t1, b1)
	var up := Vector3.UP
	for i in range(1, SIDES - 1):
		var a0 := 0.0
		var a1 := TAU * float(i) / float(SIDES)
		var a2 := TAU * float(i + 1) / float(SIDES)
		_tri(st, up,
			Vector3(cos(a0) * r, 0.0, sin(a0) * r),
			Vector3(cos(a1) * r, 0.0, sin(a1) * r),
			Vector3(cos(a2) * r, 0.0, sin(a2) * r))
	_round_plate = st.commit()
	return _round_plate


## A unit water piece: a rectangular plate whose footprint is [0,1] x [0,1] in
## XZ with its origin at the MIN corner, and whose skirt hangs one unit below.
##
## Origin at the corner and a unit footprint is the whole trick: the water
## vertex shader scales X by the piece's run, Z by its depth and Y by its
## column, so one mesh covers every 1x1 through 2x4 the GPU packer produces
## ([Docs/Water.md](../../Docs/Water.md) §3.5) without a mesh per size.
##
## 10 triangles — five quads, no bottom. Less than half the 8-sided round
## plate it replaces, which is how the piece count survives getting bigger.
static var _unit_plate: ArrayMesh = null

static func unit_plate() -> ArrayMesh:
	if _unit_plate != null:
		return _unit_plate
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(0, 0, 0)
	var b := Vector3(1, 0, 0)
	var c := Vector3(1, 0, 1)
	var d := Vector3(0, 0, 1)
	_quad(st, Vector3.UP, a, b, c, d)
	var lo := Vector3(0, -1, 0)
	_quad(st, Vector3(0, 0, -1), a + lo, b + lo, b, a)
	_quad(st, Vector3(1, 0, 0), b + lo, c + lo, c, b)
	_quad(st, Vector3(0, 0, 1), c + lo, d + lo, d, c)
	_quad(st, Vector3(-1, 0, 0), d + lo, a + lo, a, d)
	_unit_plate = st.commit()
	return _unit_plate


static func _quad(st: SurfaceTool, n: Vector3, a: Vector3, b: Vector3,
		c: Vector3, d: Vector3) -> void:
	_tri(st, n, a, b, c)
	_tri(st, n, a, c, d)


## Scatter: a grass tuft as three crossed blades. Presentation only — no
## collision, no connectivity, destroyed without being simulated, the same call
## BuildMode §9.2 made for decorative fixtures.
static func tuft() -> ArrayMesh:
	if _tuft != null:
		return _tuft
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := 0.22
	var w := 0.07
	for i in 3:
		var a := TAU * float(i) / 3.0
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-dir.z, 0.0, dir.x) * w
		var tip := dir * 0.06 + Vector3(0.0, h, 0.0)
		var n := Vector3(0.0, 0.6, 0.0) + dir * 0.4
		_tri(st, n.normalized(), -side, side, tip)
		_tri(st, -n.normalized(), side, -side, tip)
	_tuft = st.commit()
	return _tuft


## Scatter: a boulder, as a stack of chamfered slabs — a rock built out of
## bricks rather than a rock-shaped blob, which is the only kind of rock this
## world can contain.
##
## Sized to ONE stud and scaled by the instance, so the same mesh serves the
## 1x1, 2x2 and 3x3 the packer picks between. Spec §2's 45-degree chamfer on
## the bottom edges is what stops it reading as a voxel.
static func pebble() -> ArrayMesh:
	if _pebble != null:
		return _pebble
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Course HEIGHTS are in plates, not in fractions of a stud. Measuring them
	# against the stud made each one 0.06 m and the boulder read as a stack of
	# sheets of paper rather than as brick. Three plates is one brick tall,
	# which is what a rock this wide should be.
	var courses := [
		{"w": 0.94, "d": 0.82, "h": PLATE, "y": 0.0, "off": Vector2(0.0, 0.0)},
		{"w": 0.72, "d": 0.64, "h": PLATE, "y": PLATE, "off": Vector2(0.05, -0.04)},
		{"w": 0.44, "d": 0.40, "h": PLATE, "y": PLATE * 2.0, "off": Vector2(-0.03, 0.05)},
	]
	for c in courses:
		_slab(st, c["off"].x * STUD, c["y"], c["off"].y * STUD,
			c["w"] * STUD, c["h"], c["d"] * STUD)
	_pebble = st.commit()
	return _pebble


## An edge slope (Docs/TerrainRegions.md 14): one stud wide, `depth` studs
## deep, `courses` bricks tall at its back (z = 0, against the step) falling to a lip
## at the front (z = depth studs), as a LEGO slope's foot. A hair narrower
## than a stud so slopes side by side read as pieces. 10 triangles, no
## bottom (it stands on the ground).
static func slope(depth: int, courses := 1) -> ArrayMesh:
	var id := "%d_%d" % [depth, courses]
	if _slopes.has(id):
		return _slopes[id]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := STUD * 0.49
	var h := PLATE * 3.0 * courses
	var lip := PLATE * 0.35
	var d := STUD * float(depth)
	var bl := Vector3(-w, 0.0, 0.0)
	var br := Vector3(w, 0.0, 0.0)
	var tl := Vector3(-w, h, 0.0)
	var top_r := Vector3(w, h, 0.0)
	var fbl := Vector3(-w, 0.0, d)
	var fbr := Vector3(w, 0.0, d)
	var ftl := Vector3(-w, lip, d)
	var ftr := Vector3(w, lip, d)
	var up := Vector3(0.0, d, h - lip).normalized()
	_tri_n(st, up, tl, top_r, ftr)
	_tri_n(st, up, tl, ftr, ftl)
	_tri_n(st, Vector3.BACK, fbl, fbr, ftr)
	_tri_n(st, Vector3.BACK, fbl, ftr, ftl)
	_tri_n(st, Vector3.FORWARD, bl, top_r, br)
	_tri_n(st, Vector3.FORWARD, bl, tl, top_r)
	for side in [[Vector3.RIGHT, br, fbr, ftr, top_r], [Vector3.LEFT, bl, fbl, ftl, tl]]:
		_tri_n(st, side[0], side[1], side[2], side[3])
		_tri_n(st, side[0], side[1], side[3], side[4])
	_slopes[id] = st.commit()
	return _slopes[id]


## A curved slope (TerrainRegions.md 14), 2 studs deep: as slope(2) but its
## top rounds over from flat at the step to steep at the lip. Smooth normals.
static func slope_curved() -> ArrayMesh:
	if _slopes.has("curved"):
		return _slopes["curved"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := STUD * 0.49
	var h := PLATE * 3.0
	var lip := PLATE * 0.35
	var d := STUD * 2.0
	const N := 6
	var ys: Array[float] = []
	var ns: Array[Vector3] = []
	for k in N + 1:
		var t := float(k) / N
		ys.append(lip + (h - lip) * cos(t * PI * 0.5))
		var slope_dz := (h - lip) * (PI * 0.5) / d * sin(t * PI * 0.5)
		ns.append(Vector3(0.0, 1.0, slope_dz).normalized())
	for k in N:
		var z0 := d * float(k) / N
		var z1 := d * float(k + 1) / N
		var a := Vector3(-w, ys[k], z0)
		var b := Vector3(w, ys[k], z0)
		var c := Vector3(w, ys[k + 1], z1)
		var e := Vector3(-w, ys[k + 1], z1)
		var flat := (ns[k] + ns[k + 1]).normalized()
		var sw := (b - a).cross(c - a).dot(flat) > 0.0
		var order := [a, c, b, a, e, c] if sw else [a, b, c, a, c, e]
		var nrm := [ns[k], ns[k + 1], ns[k], ns[k], ns[k + 1], ns[k + 1]] if sw \
				else [ns[k], ns[k], ns[k + 1], ns[k], ns[k + 1], ns[k + 1]]
		for q in 6:
			st.set_normal(nrm[q])
			st.add_vertex(order[q])
		for sx in [-w, w]:
			var n := Vector3.RIGHT if sx > 0.0 else Vector3.LEFT
			_tri_n(st, n, Vector3(sx, 0.0, z0), Vector3(sx, 0.0, z1), Vector3(sx, ys[k + 1], z1))
			_tri_n(st, n, Vector3(sx, 0.0, z0), Vector3(sx, ys[k + 1], z1), Vector3(sx, ys[k], z0))
	_quad_n(st, Vector3.BACK, Vector3(-w, 0.0, d), Vector3(w, 0.0, d), Vector3(w, lip, d), Vector3(-w, lip, d))
	_quad_n(st, Vector3.FORWARD, Vector3(-w, 0.0, 0.0), Vector3(w, 0.0, 0.0), Vector3(w, h, 0.0), Vector3(-w, h, 0.0))
	_slopes["curved"] = st.commit()
	return _slopes["curved"]


## A corner slope, one stud square, in a frame whose x and z run away from
## the step(s) from the origin corner (TerrainRegions.md 14). Inside: the
## steps along both near sides, its top falling to the far corner. Outside:
## the step's corner at the origin only, its top falling to the three
## others. A brick tall at the step, a lip at the low edge, as slope(1).
## `depth` studs square and `courses` tall (the ramp test's outside corners,
## TerrainRegions.md 14.13).
static func slope_corner(inside: bool, depth := 1, courses := 1) -> ArrayMesh:
	var id := "in" if inside else "out"
	if depth != 1 or courses != 1:
		id += "_%d_%d" % [depth, courses]
	if _slopes.has(id):
		return _slopes[id]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var e := STUD * 0.01
	var s := STUD * depth - e
	var h := PLATE * 3.0 * courses
	var lip := PLATE * 0.35
	var k := (h - lip) / (s - e)
	var nx := Vector3(k, 1.0, 0.0).normalized()   # falls along +x
	var nz := Vector3(0.0, 1.0, k).normalized()   # falls along +z
	if inside:
		var p00 := Vector3(e, h, e)
		var p10 := Vector3(s, h, e)
		var p11 := Vector3(s, lip, s)
		var p01 := Vector3(e, h, s)
		_tri_n(st, nz, p00, p10, p11)
		_tri_n(st, nx, p00, p11, p01)
		_quad_n(st, Vector3.RIGHT, Vector3(s, 0.0, e), Vector3(s, 0.0, s), p11, p10)
		_quad_n(st, Vector3.BACK, Vector3(e, 0.0, s), Vector3(s, 0.0, s), p11, p01)
	else:
		var q00 := Vector3(e, h, e)
		var q10 := Vector3(s, lip, e)
		var q11 := Vector3(s, lip, s)
		var q01 := Vector3(e, lip, s)
		_tri_n(st, nx, q00, q10, q11)
		_tri_n(st, nz, q00, q11, q01)
		_quad_n(st, Vector3.RIGHT, Vector3(s, 0.0, e), Vector3(s, 0.0, s), q11, q10)
		_quad_n(st, Vector3.BACK, Vector3(e, 0.0, s), Vector3(s, 0.0, s), q11, q01)
		_quad_n(st, Vector3.LEFT, Vector3(e, 0.0, e), Vector3(e, 0.0, s), q01, q00)
		_quad_n(st, Vector3.FORWARD, Vector3(e, 0.0, e), Vector3(s, 0.0, e), q10, q00)
	_slopes[id] = st.commit()
	return _slopes[id]


## A smooth tile (TerrainRegions.md 14): one stud square, one plate tall, its
## origin at a corner (the layer scales x and z to 1x2, 2x2 ...), the top
## edges drawn in a touch so it reads as a laid piece. No bottom.
static func detail_tile() -> ArrayMesh:
	if _slopes.has("tile"):
		return _slopes["tile"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_slab(st, STUD * 0.5, 0.0, STUD * 0.5, STUD * 0.98, PLATE, STUD * 0.98)
	_slopes["tile"] = st.commit()
	return _slopes["tile"]


## A shore plate (TerrainRegions.md 14.8): a 1x2 plate with its two studs,
## the slope's frame -- x across (a hair under a stud), z from the origin
## (its land edge) two studs out (its far stud over the water), one plate
## tall. Its bottom is drawn (seen over the water). 2 x 22 + 12 triangles.
static func shore_plate() -> ArrayMesh:
	if _slopes.has("shore_plate"):
		return _slopes["shore_plate"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := STUD * 0.49
	var e := STUD * 0.01
	var d := STUD * 2.0 - e
	_box_into(st, Vector3(-w, 0.0, e), Vector3(w, PLATE, d), true)
	_stud_into(st, Vector3(0.0, PLATE, STUD * 0.5), Vector3.UP)
	_stud_into(st, Vector3(0.0, PLATE, STUD * 1.5), Vector3.UP)
	_slopes["shore_plate"] = st.commit()
	return _slopes["shore_plate"]


## A 1x1 round plate with its stud (TerrainRegions.md 14.8): a pebble at the
## water's edge, its origin at a corner of its cell as a tile's. Eight
## sides, no bottom. 16 + 6 + 22 triangles.
static func detail_round_plate() -> ArrayMesh:
	if _slopes.has("round_plate"):
		return _slopes["round_plate"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := Vector3(STUD * 0.5, 0.0, STUD * 0.5)
	var r := STUD * 0.46
	for i in SIDES:
		var a0 := TAU * float(i) / SIDES
		var a1 := TAU * float(i + 1) / SIDES
		var c0 := Vector3(cos(a0), 0.0, sin(a0))
		var c1 := Vector3(cos(a1), 0.0, sin(a1))
		_quad_n(st, (c0 + c1).normalized(), c + c0 * r, c + c1 * r,
				c + c1 * r + Vector3(0.0, PLATE, 0.0), c + c0 * r + Vector3(0.0, PLATE, 0.0))
	for i in range(1, SIDES - 1):
		var top := c + Vector3(0.0, PLATE, 0.0)
		_tri_n(st, Vector3.UP, top + Vector3(r, 0.0, 0.0),
				top + Vector3(cos(TAU * i / SIDES), 0.0, sin(TAU * i / SIDES)) * r,
				top + Vector3(cos(TAU * (i + 1) / SIDES), 0.0, sin(TAU * (i + 1) / SIDES)) * r)
	_stud_into(st, c + Vector3(0.0, PLATE, 0.0), Vector3.UP)
	_slopes["round_plate"] = st.commit()
	return _slopes["round_plate"]


## A 1x2 bracket on a face (TerrainRegions.md 14.8), the side stud's frame:
## y out of the face, z up, x along it from the origin (two studs, a hair
## in). A plate against the face a course tall, and the shelf at its top a
## stud out with its two studs up -- LEGO's 1x2 - 1x2 bracket hung by its
## plate. No face against the wall. 22 + 2 x 22 triangles.
static func bracket() -> ArrayMesh:
	if _slopes.has("bracket"):
		return _slopes["bracket"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var e := STUD * 0.01
	var x0 := e
	var x1 := STUD * 2.0 - e
	var t := PLATE          # the hung plate's thickness
	var out := STUD - e     # the shelf's reach
	var h := PLATE * 3.0
	var s0 := PLATE * 2.0   # the shelf's underside
	# The hung plate under the shelf: its front and its foot.
	_quad_n(st, Vector3(0, 1, 0), Vector3(x0, t, 0.0), Vector3(x1, t, 0.0), Vector3(x1, t, s0), Vector3(x0, t, s0))
	_quad_n(st, Vector3(0, 0, -1), Vector3(x0, 0.0, 0.0), Vector3(x1, 0.0, 0.0), Vector3(x1, t, 0.0), Vector3(x0, t, 0.0))
	# The shelf: under, front, top.
	_quad_n(st, Vector3(0, 0, -1), Vector3(x0, t, s0), Vector3(x1, t, s0), Vector3(x1, out, s0), Vector3(x0, out, s0))
	_quad_n(st, Vector3(0, 1, 0), Vector3(x0, out, s0), Vector3(x1, out, s0), Vector3(x1, out, h), Vector3(x0, out, h))
	_quad_n(st, Vector3(0, 0, 1), Vector3(x0, 0.0, h), Vector3(x1, 0.0, h), Vector3(x1, out, h), Vector3(x0, out, h))
	# Its ends: an L each (the plate's full height, the shelf's reach).
	for x in [x0, x1]:
		var n := Vector3(-1, 0, 0) if x == x0 else Vector3(1, 0, 0)
		_quad_n(st, n, Vector3(x, 0.0, 0.0), Vector3(x, t, 0.0), Vector3(x, t, h), Vector3(x, 0.0, h))
		_quad_n(st, n, Vector3(x, t, s0), Vector3(x, out, s0), Vector3(x, out, h), Vector3(x, t, h))
	_stud_into(st, Vector3(STUD * 0.5, STUD * 0.5, h), Vector3(0, 0, 1))
	_stud_into(st, Vector3(STUD * 1.5, STUD * 0.5, h), Vector3(0, 0, 1))
	_slopes["bracket"] = st.commit()
	return _slopes["bracket"]


## A plain stud (no rim bevel, as stud_plain) into `st`: its foot's middle
## at `at`, growing along the unit axis `up`. 22 triangles.
static func _stud_into(st: SurfaceTool, at: Vector3, up: Vector3) -> void:
	var side := Vector3.RIGHT if absf(up.x) < 0.5 else Vector3.BACK
	var b := Basis(side, up, side.cross(up))
	var top_r := STUD_R * STUD_TAPER
	for i in SIDES:
		var a0 := TAU * float(i) / SIDES
		var a1 := TAU * float(i + 1) / SIDES
		var c0 := Vector3(cos(a0), 0.0, sin(a0))
		var c1 := Vector3(cos(a1), 0.0, sin(a1))
		_quad_n(st, b * (c0 + c1).normalized(), at + b * (c0 * STUD_R), at + b * (c1 * STUD_R),
				at + b * (c1 * top_r + Vector3(0.0, STUD_H, 0.0)), at + b * (c0 * top_r + Vector3(0.0, STUD_H, 0.0)))
	var tip := Vector3(0.0, STUD_H, 0.0)
	for i in range(1, SIDES - 1):
		_tri_n(st, up, at + b * (tip + Vector3(top_r, 0.0, 0.0)),
				at + b * (tip + Vector3(cos(TAU * i / SIDES), 0.0, sin(TAU * i / SIDES)) * top_r),
				at + b * (tip + Vector3(cos(TAU * (i + 1) / SIDES), 0.0, sin(TAU * (i + 1) / SIDES)) * top_r))


## An axis box's faces into `st`, from `lo` to `hi`; its bottom only if asked.
static func _box_into(st: SurfaceTool, lo: Vector3, hi: Vector3, bottom: bool) -> void:
	_quad_n(st, Vector3.UP, Vector3(lo.x, hi.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z),
			Vector3(lo.x, hi.y, hi.z))
	if bottom:
		_quad_n(st, Vector3.DOWN, Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z),
				Vector3(lo.x, lo.y, hi.z))
	_quad_n(st, Vector3.RIGHT, Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z),
			Vector3(hi.x, lo.y, hi.z))
	_quad_n(st, Vector3.LEFT, Vector3(lo.x, lo.y, lo.z), Vector3(lo.x, hi.y, lo.z), Vector3(lo.x, hi.y, hi.z),
			Vector3(lo.x, lo.y, hi.z))
	_quad_n(st, Vector3.BACK, Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z),
			Vector3(lo.x, hi.y, hi.z))
	_quad_n(st, Vector3.FORWARD, Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z),
			Vector3(lo.x, hi.y, lo.z))


## A stalactite or stalagmite (TerrainRegions.md 14.2): round bricks a plate
## each, narrowing, then a cone; its foot at the origin, growing up +y (the
## layer turns it over to hang from a roof). Eight sides, flat-shaded.
static func spike() -> ArrayMesh:
	if _slopes.has("spike"):
		return _slopes["spike"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := [[0.40, 0.36], [0.30, 0.26], [0.20, 0.16]]
	var y := 0.0
	var last := 0.0
	for r in rings:
		var r0: float = r[0] * STUD
		var r1: float = r[1] * STUD
		if last > 0.0:
			_ring_cap(st, last, r0, y)
		_frustum(st, r0, r1, y, y + PLATE)
		y += PLATE
		last = r1
	var tip := 0.12 * STUD
	_ring_cap(st, last, tip, y)
	_frustum(st, tip, 0.0, y, y + PLATE * 2.0)
	_slopes["spike"] = st.commit()
	return _slopes["spike"]


## Eight-sided frustum sides, radius r0 at y0 to r1 at y1.
static func _frustum(st: SurfaceTool, r0: float, r1: float, y0: float, y1: float) -> void:
	for i in SIDES:
		var a0 := TAU * float(i) / SIDES
		var a1 := TAU * float(i + 1) / SIDES
		var c0 := Vector3(cos(a0), 0.0, sin(a0))
		var c1 := Vector3(cos(a1), 0.0, sin(a1))
		var mid := (c0 + c1).normalized()
		var n := (mid * (y1 - y0) + Vector3(0.0, r0 - r1, 0.0)).normalized()
		var b0 := c0 * r0 + Vector3(0.0, y0, 0.0)
		var b1 := c1 * r0 + Vector3(0.0, y0, 0.0)
		var t0 := c0 * r1 + Vector3(0.0, y1, 0.0)
		var t1 := c1 * r1 + Vector3(0.0, y1, 0.0)
		_tri_n(st, n, b0, b1, t1)
		if r1 > 0.0:
			_tri_n(st, n, b0, t1, t0)


## The flat ring between radius r_out and r_in at height y, facing up.
static func _ring_cap(st: SurfaceTool, r_out: float, r_in: float, y: float) -> void:
	for i in SIDES:
		var a0 := TAU * float(i) / SIDES
		var a1 := TAU * float(i + 1) / SIDES
		var c0 := Vector3(cos(a0), 0.0, sin(a0))
		var c1 := Vector3(cos(a1), 0.0, sin(a1))
		var up := Vector3(0.0, y, 0.0)
		_tri_n(st, Vector3.UP, c0 * r_out + up, c1 * r_out + up, c1 * r_in + up)
		_tri_n(st, Vector3.UP, c0 * r_out + up, c1 * r_in + up, c0 * r_in + up)



## One chamfered course: a box whose bottom is drawn in a touch, so the
## silhouette has the printed bevel rather than a hard voxel corner.
static func _slab(st: SurfaceTool, cx: float, y: float, cz: float,
		w: float, h: float, d: float) -> void:
	var hw := w * 0.5
	var hd := d * 0.5
	# Spec §2: 45-degree chamfer on the BOTTOM edges, small fillet on top. So
	# the course is widest at its base and draws IN going up. Inverting that
	# flared each slab outward and read as a stack of plates.
	var ch := 0.16   # taper, as a fraction of the half-width
	var tw := hw * (1.0 - ch)
	var td := hd * (1.0 - ch)
	var y1 := y + h
	var top := [
		Vector3(cx - tw, y1, cz - td), Vector3(cx + tw, y1, cz - td),
		Vector3(cx + tw, y1, cz + td), Vector3(cx - tw, y1, cz + td)]
	var bot := [
		Vector3(cx - hw, y, cz - hd), Vector3(cx + hw, y, cz - hd),
		Vector3(cx + hw, y, cz + hd), Vector3(cx - hw, y, cz + hd)]
	_tri(st, Vector3.UP, top[0], top[1], top[2])
	_tri(st, Vector3.UP, top[0], top[2], top[3])
	for i in 4:
		var j: int = (i + 1) % 4
		var n: Vector3 = (bot[i] - Vector3(cx, y, cz))
		n.y = 0.0
		n = (n.normalized() + Vector3(0, 0.3, 0)).normalized()
		_tri(st, n, bot[i], bot[j], top[j])
		_tri(st, n, bot[i], top[j], top[i])


## A brick with its edges cut off: 6 inset faces, 12 bevel strips, 8 corner
## triangles. 44 triangles, watertight, flat-shaded.
##
## Real chamfer geometry at ANY distance, which a chunk's mesh has only near
## the camera (BrickNear; Docs/BrickBevel.md).
##
## A 13 mm bevel subtends 17.8/distance pixels — 8.9 px at 2 m, 2.2 px at 8 m.
## On a baked chunk past fourteen metres that is triangles to move a pixel on
## edges that are almost all interior, where the shaded bevel is the answer. A
## loose brick tumbling past the camera is the opposite case on every count:
## it is entirely silhouette, it is routinely the nearest geometry in the
## frame, and it is a SHARED instanced mesh — so the 44 triangles are paid once
## for the whole debris field, not once per brick.
##
## Cached per size, because `IslandManager` already keeps one MultiMesh per
## distinct brick size and there are a handful of those.
static var _chamfered: Dictionary = {}

const DEBRIS_CHAMFER := 0.013   # metres, the same figure brick.gdshader shades

static func chamfered_box(size: Vector3, chamfer: float = DEBRIS_CHAMFER) -> ArrayMesh:
	var key := "%.4f,%.4f,%.4f,%.4f" % [size.x, size.y, size.z, chamfer]
	if _chamfered.has(key):
		return _chamfered[key]

	var e := size * 0.5
	# Never eat more than a third of the smallest side, or a 1x1 plate turns
	# into an octahedron.
	var c: float = minf(chamfer, minf(e.x, minf(e.y, e.z)) * 0.34)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]

	# --- 6 faces, each inset by the chamfer on its two free axes -----------
	for ai in 3:
		for sgn in [-1.0, 1.0]:
			var n: Vector3 = axes[ai] * sgn
			var u: Vector3 = axes[(ai + 1) % 3]
			var v: Vector3 = axes[(ai + 2) % 3]
			var centre := n * e[ai]
			var du: Vector3 = u * (e[(ai + 1) % 3] - c)
			var dv: Vector3 = v * (e[(ai + 2) % 3] - c)
			_quad_n(st, n, centre - du - dv, centre + du - dv,
				centre + du + dv, centre - du + dv)

	# --- 12 bevel strips, one per edge -------------------------------------
	for ai in 3:
		var bi: int = (ai + 1) % 3
		var li: int = (ai + 2) % 3        # the axis the strip runs along
		for sa in [-1.0, 1.0]:
			for sb in [-1.0, 1.0]:
				var na: Vector3 = axes[ai] * sa
				var nb: Vector3 = axes[bi] * sb
				var along: Vector3 = axes[li] * (e[li] - c)
				# One long edge sits on face A, the other on face B.
				var pa: Vector3 = na * e[ai] + nb * (e[bi] - c)
				var pb: Vector3 = na * (e[ai] - c) + nb * e[bi]
				_quad_n(st, (na + nb).normalized(),
					pa - along, pa + along, pb + along, pb - along)

	# --- 8 corner triangles -------------------------------------------------
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var sgn := Vector3(sx, sy, sz)
				var p1 := Vector3(sx * e.x, sy * (e.y - c), sz * (e.z - c))
				var p2 := Vector3(sx * (e.x - c), sy * e.y, sz * (e.z - c))
				var p3 := Vector3(sx * (e.x - c), sy * (e.y - c), sz * e.z)
				_tri_n(st, sgn.normalized(), p1, p2, p3)

	var mesh := st.commit()
	_chamfered[key] = mesh
	return mesh


## Emit a triangle facing `n`, fixing the winding if it came in backwards.
##
## The convention, read off the one face always known to render: for outward
## normal N, (b - a) x (c - a) must point along -N. Checking it here instead of
## getting the sign parity right by hand at 26 call sites is what stops this
## turning into the mask mesher's inverted-winding bug, which was invisible and
## silent for four rounds.
static func _tri_n(st: SurfaceTool, n: Vector3, a: Vector3, b: Vector3,
		c: Vector3) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		_tri(st, n, a, c, b)
	else:
		_tri(st, n, a, b, c)


static func _quad_n(st: SurfaceTool, n: Vector3, a: Vector3, b: Vector3,
		c: Vector3, d: Vector3) -> void:
	_tri_n(st, n, a, b, c)
	_tri_n(st, n, a, c, d)


static func _tri(st: SurfaceTool, n: Vector3, a: Vector3, b: Vector3, c: Vector3) -> void:
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(b)
	st.set_normal(n)
	st.add_vertex(c)
