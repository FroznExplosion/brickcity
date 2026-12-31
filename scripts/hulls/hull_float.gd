class_name HullFloat
extends RefCounted
## What floats a hull of bricks (Docs/Hulls.md 7): the sums a Boat and a piece
## broken off one (HullPiece) share. A hull is its grid of cells (HullAir's
## states: SOLID a brick, INSIDE dry enclosed air); it weighs its bricks and is
## lifted, column by column under it, by the part of each column's envelope
## under the sea there.
##
## Nothing here reads the scene tree: `forces` runs on a worker from a snapshot.

const WATER := 1000.0
const G := 9.8
## A cubic metre of brick weighs this much: hollow ABS, about a third solid.
const HULL_DENSITY := 350.0
## Of a brick cell's volume, the part that keeps water out once the hull floods:
## its plastic (the rest of a brick is hollow under it and fills).
const SOLID_DISPLACE := 0.33
## Studs square a column.
const COLUMN := 2
## Water's drag on a wet column's motion, per second (a share of its own mass),
## and on the whole hull's turning.
const DRAG := 0.8
const ANG_DRAG := 1.5
## How heavy each liquid is, over water's, by BrickFluid's number (0 none, 1
## water, 2 lava): in lava a hull rides a third as deep.
const DENSITY := [1.0, 1.0, 3.0]
## A hull on the ground (`rest`): ground this far over its bottom is a step it is
## lifted onto (two plates), more is a wall (the caller's); its friction on a bed
## under liquid, and on dry land.
const STEP := 0.29
const RUB_WET := 0.05
const RUB_DRY := 0.3

var mass := 1.0
var com := Vector3.ZERO          ## the hull's own frame
var inertia := Vector3.ONE       ## its frame's axes, about com
## Each column under it: [bottom (its frame), envelope height (m), area (m^2),
## the share of it that keeps water out, the displacement under each level from
## its bottom (cumulative, m^3)].
var columns: Array = []
## Each column's cells that are not brick (grid indices): where water aboard
## stands, weighing there.
var column_cells: Array = []
var cell_v := 0.0
## The submerged volume its drag is measured against: its calm draft's.
var wet_ref := 1.0


## A hull's sums from its grid: `state` a HullAir state a cell (x + dims.x *
## (y + dims.y * z)), `frame` taking grid metres (a cell's bottom middle at
## ((x + 0.5) stud, y plate, (z + 0.5) stud)) to the hull's own space.
static func measure(dims: Vector3i, state: PackedByteArray, frame: Transform3D) -> HullFloat:
	var f := HullFloat.new()
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var cv := stud * stud * plate
	var n := 0
	var sum := Vector3.ZERO
	var pts: Array[Vector3] = []
	var groups := {}
	var cells_of := {}
	var half := frame.basis * Vector3(0, plate * 0.5, 0)
	for x in dims.x:
		for z in dims.z:
			var lo := -1
			var hi := -1
			var cells := 0
			var disp := 0.0
			for y in dims.y:
				var st := state[x + dims.x * (y + dims.y * z)]
				if st == HullAir.SOLID:
					var p := frame * Vector3((x + 0.5) * stud, y * plate, (z + 0.5) * stud) + half
					sum += p
					pts.append(p)
					n += 1
				if st == HullAir.SOLID or st == HullAir.INSIDE:
					cells += 1
					disp += SOLID_DISPLACE if st == HullAir.SOLID else 1.0
					hi = y
					if lo < 0:
						lo = y
			if cells == 0:
				continue
			# Its envelope from its lowest cell to its highest, gaps and all: a part
			# broken open has columns of keel and deck with the sea between, and by
			# their cells alone such a column was sunk to its keel's top and no
			# further -- its deck kept nothing out, and the piece fell like a stone.
			cells = hi - lo + 1
			@warning_ignore("integer_division")
			var key := Vector2i(x / COLUMN, z / COLUMN)
			var g: Array = groups.get(key, [0.0, 0, Vector3.ZERO, 0, 0.0, PackedFloat32Array(), 1 << 30])
			g[0] = float(g[0]) + cells * cv
			g[4] = float(g[4]) + disp * cv
			# Its displacement plate by plate: what each level of the column keeps out.
			var lv: PackedFloat32Array = g[5]
			if lv.is_empty():
				lv.resize(dims.y)
			var wet: PackedInt32Array = cells_of.get(key, PackedInt32Array())
			for y in dims.y:
				var i := x + dims.x * (y + dims.y * z)
				var st2 := state[i]
				if st2 == HullAir.SOLID:
					lv[y] += SOLID_DISPLACE * cv
				else:
					wet.append(i)
					if st2 == HullAir.INSIDE:
						lv[y] += cv
			cells_of[key] = wet
			g[5] = lv
			g[6] = mini(int(g[6]), lo)
			g[1] = int(g[1]) + 1
			g[2] = (g[2] as Vector3) + frame * Vector3((x + 0.5) * stud, lo * plate, (z + 0.5) * stud)
			g[3] = maxi(int(g[3]), cells)
			groups[key] = g
	f.mass = maxf(1.0, n * cv * HULL_DENSITY)
	f.com = sum / maxf(1.0, float(n))
	var ixx := 0.0
	var iyy := 0.0
	var izz := 0.0
	var m1 := cv * HULL_DENSITY
	var inv := frame.basis.inverse()
	for p in pts:
		var r := inv * (p - f.com)
		ixx += m1 * (r.y * r.y + r.z * r.z)
		iyy += m1 * (r.x * r.x + r.z * r.z)
		izz += m1 * (r.x * r.x + r.y * r.y)
	f.inertia = Vector3(maxf(ixx, 1.0), maxf(iyy, 1.0), maxf(izz, 1.0))
	for key in groups:
		var g: Array = groups[key]
		var area := float(g[1]) * stud * stud
		var lv: PackedFloat32Array = g[5]
		var lo_y: int = g[6]
		var cum := PackedFloat32Array([0.0])
		for y in range(lo_y, dims.y):
			cum.append(cum[-1] + lv[y])
		f.columns.append([(g[2] as Vector3) / float(g[1]), float(g[0]) / area, area,
				float(g[4]) / maxf(float(g[0]), 1e-6), cum])
		f.column_cells.append(cells_of.get(key, PackedInt32Array()))
	f.cell_v = cv
	var area_all := 0.0
	for c in f.columns:
		area_all += float(c[2])
	f.wet_ref = maxf(1.0, area_all * f.calm_draft())
	return f


## Where its keel would ride on a calm sea, metres under the surface: its mass's
## worth of water over the area its columns float on. `density`: another liquid's.
func calm_draft(density := 1.0) -> float:
	var want := mass / (WATER * density)
	var lo := 0.0
	var hi := 0.0
	for c in columns:
		hi = maxf(hi, float(c[1]))
	for k in 40:
		var mid := (lo + hi) * 0.5
		var v := 0.0
		for c in columns:
			v += kept_out(c, mid)
		if v < want:
			lo = mid
		else:
			hi = mid
	return (lo + hi) * 0.5


## Everything it keeps out of the water, sunk right under: m^3.
func displaces() -> float:
	var v := 0.0
	for c in columns:
		v += float((c[4] as PackedFloat32Array)[-1])
	return v


## What column `c` keeps out of the water `sub` metres up from its bottom, m^3.
static func kept_out(c: Array, sub: float) -> float:
	var cum: PackedFloat32Array = c[4]
	var k := sub / BrickWorld.get_plate_metres()
	var i := clampi(int(floor(k)), 0, cum.size() - 1)
	if i >= cum.size() - 1:
		return cum[-1]
	return lerpf(cum[i], cum[i + 1], k - float(i))


## The forces on it at snapshot `sn` {xf, vel, ang, t, sea, water (cells of water
## a column, or empty)}, written back into it: force, torque (world), sub (m^3
## under), aboard (kg of water), us. Reads only the snapshot and what `measure`
## set, so it runs on a worker (BrickWave.sample_heights is pure).
##
## With `tops` (BrickFluid.under: what stands at each column) it floats on what is
## there -- the sea's waves only where it is the open sea, nothing where it is dry
## -- and a column not read yet stands in what the hull last did (level, kind).
## Written back too then: level (the liquid's top, mean), kind (what most is).
func forces(sn: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var xf: Transform3D = sn.xf
	var vel0: Vector3 = sn.vel
	var ang0: Vector3 = sn.ang
	var sea0: float = sn.sea
	var water: PackedFloat32Array = sn.water
	var up := xf.basis.y.normalized()
	var at := PackedVector2Array()
	var bottoms: Array[Vector3] = []
	var from: Vector2 = sn.get("from", Vector2.ZERO)   # the world's origin
	var calm: float = sn.get("calm", 0.0)
	for c in columns:
		var p: Vector3 = xf * (c[0] as Vector3)
		bottoms.append(p)
		at.append(Vector2(p.x, p.z) - from)
	var waves := BrickWave.sample_heights(at, float(sn.t))
	var c_w := xf * com
	var force := Vector3(0.0, -mass * G, 0.0)
	var torque := Vector3.ZERO
	var sub_total := 0.0
	var aboard := 0.0
	var tops: PackedFloat32Array = sn.get("tops", PackedFloat32Array())
	var known := tops.size() >= columns.size() * 3
	var kind0: int = sn.get("kind", 1)
	var heavy: float = DENSITY[kind0 & 3]
	var level := 0.0
	var wet_in := [0, 0, 0, 0, 0, 0, 0]
	for k in columns.size():
		var c: Array = columns[k]
		var p := bottoms[k]
		# The water in this column weighs on it, where it is (Docs/Hulls.md 7: a
		# flooded side lists it, enough sinks it).
		if water.size() > k and water[k] > 0.0:
			var wm := water[k] * cell_v * WATER * heavy
			aboard += wm
			var down := Vector3(0.0, -wm * G, 0.0)
			var rw := p + up * 0.5 - c_w
			force += down
			torque += rw.cross(down)
		# The surface's height there (absolute: the sea level and the wave). NaN at a
		# wave gain of exactly 0 (BrickWave's): the calm sea.
		var h := lerpf(waves[k], sea0, calm) if waves.size() > k and not is_nan(waves[k]) else sea0
		var density := 1.0
		if known:
			var kind := int(tops[k * 3 + 1])
			if kind == 0:
				continue
			if kind < 0:
				kind = kind0
				if kind & 4 == 0:
					h = float(sn.level)
			elif kind & 4 == 0:
				h = tops[k * 3]
			density = DENSITY[kind & 3]
			level += h
			wet_in[kind] += 1
		var depth := (h - p.y) / maxf(up.y, 0.3)
		var sub := clampf(depth, 0.0, float(c[1]))
		if sub <= 0.0:
			continue
		sub_total += sub * float(c[2])
		var at_p := p + up * sub * 0.5
		var lift := Vector3(0.0, WATER * density * G * kept_out(c, sub), 0.0)
		var r := at_p - c_w
		var v_p := vel0 + ang0.cross(r)
		# A wet column's drag: its share of the hull's mass, damped at DRAG.
		var share := mass * float(c[2]) * sub * density / wet_ref
		var drag := -v_p * share * DRAG
		force += lift + drag
		torque += r.cross(lift + drag)
	sn.force = force
	sn.torque = torque
	sn.sub = sub_total
	sn.aboard = aboard
	if known:
		var n := 0
		var most := 0
		for kind in wet_in.size():
			n += int(wet_in[kind])
			if wet_in[kind] > wet_in[most]:
				most = kind
		sn.wet = float(n) / maxf(1.0, columns.size())
		if n > 0:
			sn.level = level / n
			sn.kind = most
	sn.us = float(Time.get_ticks_usec() - t0)


## Its motion one tick on under forces `f` (a `forces` snapshot's), from `xf`,
## `vel` and `ang` as they are now (a late force pushes the hull as it moves, not
## as it was): [xf, vel, ang].
func integrate(dt: float, f: Dictionary, xf: Transform3D, vel: Vector3, ang: Vector3) -> Array:
	var force: Vector3 = f.force
	var torque: Vector3 = f.torque
	var aboard: float = f.aboard
	var c_w := xf * com
	vel += force / (mass + aboard) * dt
	# Angular: in its own axes, its inertia's diagonal.
	var b := xf.basis.orthonormalized()
	var t_l := b.inverse() * torque
	var a_l := Vector3(t_l.x / inertia.x, t_l.y / inertia.y, t_l.z / inertia.z)
	if float(f.sub) > 0.0:
		ang *= exp(-ANG_DRAG * dt)
	ang += b * a_l * dt
	var origin := c_w + vel * dt
	var nb := b
	if ang.length_squared() > 1e-12:
		nb = (Basis(ang.normalized(), ang.length() * dt) * b).orthonormalized()
	# Turned about its centre, not its node's origin.
	return [Transform3D(nb, origin - nb * com), vel, ang]


## Each column's bottom, its frame: what BrickFluid.under is asked about.
func bottoms() -> PackedVector3Array:
	var out := PackedVector3Array()
	for c in columns:
		out.append(c[0])
	return out


## It meets the ground it is over (`tops`, BrickFluid.under's at `bottoms`): it is
## not let through a bed or a bank, comes to lie on it as its weight asks, and
## drags on it. After `integrate`: [xf, vel, ang, whether it touched].
func rest(xf: Transform3D, vel: Vector3, ang: Vector3, tops: PackedFloat32Array, dt: float) -> Array:
	# Falling, it may be well in before it is seen; else more than a step is a wall.
	var most := STEP + maxf(0.0, -vel.y) * dt * 2.0
	var c_w := xf * com
	var b := xf.basis.orthonormalized()
	var at: Array[Vector3] = []
	var ground: Array[float] = []
	var rub: Array[float] = []
	var deepest := 0.0
	for k in columns.size():
		var g := tops[k * 3 + 2]
		if g < -1.0e8:
			continue
		var p: Vector3 = xf * (columns[k][0] as Vector3)
		var deep := g - p.y
		if deep < -0.03 or deep > most:
			continue
		at.append(p - c_w)
		ground.append(deep)
		rub.append(RUB_DRY if is_nan(tops[k * 3]) or tops[k * 3] - g < 0.03 else RUB_WET)
		deepest = maxf(deepest, deep)
	if at.is_empty():
		return [xf, vel, ang, false]
	# A few hold it as well as all of them: the outermost each way, and the deepest.
	var pick := {}
	for a in 8:
		var way := Vector3(cos(a * PI / 4.0), 0.0, sin(a * PI / 4.0))
		var best := 0
		for i in at.size():
			if at[i].dot(way) > at[best].dot(way):
				best = i
		pick[best] = true
	pick[ground.find(ground.max())] = true
	var held := {}
	for turn in 8:
		for i: int in pick:
			var r := at[i]
			var v := vel + ang.cross(r)
			# (Not touching yet: it may still come down to it.)
			var j := maxf(-float(held.get(i, 0.0)), (minf(ground[i], 0.0) / dt - v.y) / _give(b, r, Vector3.UP))
			held[i] = float(held.get(i, 0.0)) + j
			vel.y += j / mass
			ang += _spin(b, r.cross(Vector3(0.0, j, 0.0)))
			v = vel + ang.cross(r)
			v.y = 0.0
			var slide := v.length()
			if slide > 0.001 and j > 0.0:
				var along := v / slide
				var f := -along * minf(rub[i] * j, slide / _give(b, r, along))
				vel += f / mass
				ang += _spin(b, r.cross(f))
	xf.origin.y += maxf(0.0, deepest - 0.01) * 0.35
	return [xf, vel, ang, true]


## What an impulse's turn `t` (world) makes of its spin.
func _spin(b: Basis, t: Vector3) -> Vector3:
	return b * ((b.inverse() * t) / inertia)


## How readily the point `r` from its centre gives along `n`.
func _give(b: Basis, r: Vector3, n: Vector3) -> float:
	return 1.0 / mass + _spin(b, r.cross(n)).cross(r).dot(n)
