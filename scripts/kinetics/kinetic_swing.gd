class_name KineticSwing
extends RefCounted
## KINETICS K6 (Docs/MineKinetics.md 12): placed bricks turned off the stud
## grid, about a part's axle -- the hinge bearing's drawbridge and the
## windmill's sails of placed bricks. Never names MineWiring: `w` is the
## wiring, untyped.
##
##   group    the bricks on the part's front (the stud in front of it, a
##            brick tall) and every brick clutched to them, up or down (a
##            deck is two lapped courses, as anything lifted), SWING_LIMIT at
##            most; only bricks (a wire, a device or a chest on them stalls
##            it), never the world's own ground or a sealed puzzle's.
##   lifted   while turned the bricks are in no cell: they are taken out of
##            the ground (the wiring's `_lift`, as a piston's move) and drawn
##            and collided as one stand-in (`_standin`), turned about the
##            axle each frame. Put back (`lay_fn` / `mark_fn`, one brick each
##            again) only where the grid holds them: at the angle they were
##            taken (0), or -- a level axle through a course's middle -- half
##            a turn round (the windmill's sails, mirrored).
##   hinge    turns its bricks the way its shaft turns, as fast, a quarter
##            turn at most either way; at 0 they are laid again. A turn that
##            would put a brick into the ground or a part stops there
##            ("stalled"). A drawbridge: a deck on a hinge, a motor and a
##            gearshift on a lever (up / down).
##   windmill with bricks on its front, those are its sails: lifted and
##            turned as long as it turns (their sweep, a disc as far as they
##            reach, kept clear), stronger the more there are
##            (SAIL_SU a stud of sail); stopped, they turn on to the next
##            half turn and are laid there.
##   saved    the bricks lifted (as the wiring's brick dictionaries) and the
##            angle, in the part's save; built again on the first tick.

## Bricks a swing takes at most.
const SWING_LIMIT := 32
## A hinge turns its bricks a quarter turn at most either way.
const HINGE_MAX := PI * 0.5
## A windmill stopping turns its sails on to a half turn at this speed.
const COAST_RPM := 16.0
## Windmill sails of bricks: stress units a stud of sail, and the range.
const SAIL_SU := 32.0
const SAIL_SU_MIN := 128.0
const SAIL_SU_MAX := 2048.0
const COURSE := 3
const TICK := 0.1

## Frames a player was carried by turned bricks (probes, gates).
static var carried := 0



static func is_swinger(k: String) -> bool:
	return k == "hinge" or k == "windmill"


# --- the group --------------------------------------------------------------------------

## The placed bricks holding the stud in front of the part (its brick tall).
static func seeds(w, c: Vector3i, d: Dictionary) -> Array:
	var f: Vector3i = Kinetics.front_of(c, d)
	var out: Array = []
	var seen := {}
	for y in COURSE:
		var k := f + Vector3i(0, y, 0)
		if not w._solid(k):
			continue
		var b: Dictionary = w.brick_at(k)
		if b.is_empty() or bool(b.get("loose", false)) or seen.has(b.key):
			continue
		seen[b.key] = true
		out.append(b)
	return out


## What a swing of the part at `c` takes: {"bricks": [...]} (empty: nothing
## on its front) or {"stall": why}. Clutched both ways: a brick on a brick's
## top studs, and the brick its bottom stands on.
static func group(w, c: Vector3i, d: Dictionary) -> Dictionary:
	var queue: Array = seeds(w, c, d)
	if queue.is_empty():
		return {"bricks": []}
	var got := {}
	var order: Array = []
	while not queue.is_empty():
		var b: Dictionary = queue.pop_back()
		if got.has(b.key):
			continue
		got[b.key] = true
		order.append(b)
		if order.size() > SWING_LIMIT:
			return {"stall": "more than %d bricks" % SWING_LIMIT}
		for k in w.brick_cells(b):
			if not PuzzleSites.boxes.is_empty() and PuzzleSites.cell_sealed(k):
				return {"stall": "sealed by a puzzle"}
		for col: Vector2i in b.cols:
			for nk in [Vector3i(col.x, (int(b.course) + 1) * COURSE, col.y), Vector3i(col.x, int(b.course) * COURSE - 1, col.y)]:
				if not w._solid(nk):
					continue
				var nb: Dictionary = w.brick_at(nk)
				if not nb.is_empty() and not bool(nb.get("loose", false)) and not got.has(nb.key):
					queue.append(nb)
	# Only bricks: what stands on them, or a wire on them, stalls it.
	var src := {}
	for b in order:
		for k in w.brick_cells(b):
			src[k] = true
	for b in order:
		for col: Vector2i in b.cols:
			var t := Vector3i(col.x, (int(b.course) + 1) * COURSE, col.y)
			if src.has(t):
				continue
			var o = w._device_at(t)
			if w.cables.has(t) or (o != null and o != c):
				return {"stall": "only bricks swing: something stands on them at %s" % w.key_of(t)}
	if not w._chests_on(src).is_empty():
		return {"stall": "only bricks swing: a chest stands on them"}
	return {"bricks": order}


static func cells_of(w, bricks: Array) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for b in bricks:
		out.append_array(w.brick_cells(b))
	return out


# --- the geometry ------------------------------------------------------------------------

## The axle: [a point on it (metres, the wiring's frame), its + direction].
static func axle(w, c: Vector3i, d: Dictionary) -> Array:
	var box: AABB = w.device_box(c)
	var ax := Kinetics.axis_of(d)
	return [box.get_center(), Vector3([Vector3.RIGHT, Vector3.UP, Vector3.BACK][ax])]


static func _centre(w, k: Vector3i) -> Vector3:
	return Vector3((k.x + 0.5) * w._stud, (k.y + 0.5) * w._plate, (k.z + 0.5) * w._stud)


static func _cell_at(w, p: Vector3) -> Vector3i:
	return Vector3i(floori(p.x / w._stud), floori(p.y / w._plate), floori(p.z / w._stud))


## Where the bricks' cells stand turned `ang` about the axle: the first that
## would be in the ground or a part (not `own`), or null.
static func blocked_at(w, c: Vector3i, d: Dictionary, cells: Array, ang: float, own := {}):
	var ax: Array = axle(w, c, d)
	var rot := Basis(ax[1], ang)
	var p: Vector3 = ax[0]
	for k in cells:
		var q := _cell_at(w, p + rot * (_centre(w, k) - p))
		if own.has(q):
			continue
		var o = w._device_at(q)
		if w._solid(q) or (o != null and o != c) or w._reserved(q):
			return q
	return null


## Can the bricks be laid half a turn round (a level axle through the middle
## of a course: every cell onto a cell)?
static func half_ok(c: Vector3i, d: Dictionary) -> bool:
	return Kinetics.axis_of(d) != 1 and posmod(c.y, COURSE) == 0


## A brick half a turn round the level axle of the part at `c`.
static func _half(c: Vector3i, d: Dictionary, b: Dictionary) -> Dictionary:
	var r: Vector4i = b.rect
	var ax := Kinetics.axis_of(d)
	@warning_ignore("integer_division")
	var course := (2 * c.y) / COURSE - int(b.course)
	var cols: Array[Vector2i] = []
	if ax == 0:
		r = Vector4i(r.x, 2 * c.z - r.y - r.w + 1, r.z, r.w)
		for col: Vector2i in b.cols:
			cols.append(Vector2i(col.x, 2 * c.z - col.y))
	else:
		r = Vector4i(2 * c.x - r.x - r.z + 1, r.y, r.z, r.w)
		for col: Vector2i in b.cols:
			cols.append(Vector2i(2 * c.x - col.x, col.y))
	return {"key": Vector3i(r.x, course, r.y), "rect": r, "course": course, "cols": cols, "mat": int(b.mat)}


# --- lifting and laying ---------------------------------------------------------------------

## Take the group out of the ground and draw it as one stand-in.
static func lift(w, c: Vector3i, d: Dictionary, bricks: Array) -> void:
	var res: Dictionary = w._lift(bricks)
	# It turns once the ground's tiles no longer have the bricks (a piston's
	# move waits so too): till then whoever stands on them stands on the old
	# tiles, and the turning stand-in would push them, not carry them.
	d["swing"] = {"bricks": bricks, "a0": 0.0, "a1": 0.0, "t": 0.0, "wait": 0.0, "rect": w._tile_rect(res)}
	d["ang"] = 0.0
	_draw(w, c, d)
	w._edited(res)


## Still waiting for the tiles to let the lifted bricks go? (A tick's worth
## each call, MineWiring.MOVE_WAIT at most.)
static func _waiting(w, sw: Dictionary) -> bool:
	if not sw.has("rect"):
		return false
	sw.wait = float(sw.wait) + TICK
	if w._fresh(sw.rect) or float(sw.wait) > w.MOVE_WAIT:
		sw.erase("rect")
		return false
	return true


static func _draw(w, c: Vector3i, d: Dictionary) -> void:
	var sw: Dictionary = d.swing
	if sw.has("node") and is_instance_valid(sw.node):
		(sw.node as Node).queue_free()
	var node: Node3D = w._standin(sw.bricks)
	node.name = "Swing"
	# Posed before the pawns' step (MineWiring._physics_process): a pawn on
	# it then meets it where it is this step, not the step before.
	w.process_physics_priority = mini(w.process_physics_priority, -100)
	w.add_child(node)
	sw["node"] = node
	var on: Dictionary = w.get_meta("kin_swings", {})
	on[c] = true
	w.set_meta("kin_swings", on)
	_pose(w, c, d, float(d.get("ang", 0.0)))


## Lay the bricks again, at their own place (`half`: half a turn round).
## False (nothing laid) if any cell there is taken.
static func land(w, c: Vector3i, d: Dictionary, half := false, force := false) -> bool:
	var sw: Dictionary = d.swing
	var bricks: Array = sw.bricks
	if half:
		bricks = bricks.map(func(b): return _half(c, d, b))
	var src := {}
	for b in bricks:
		for k in w.brick_cells(b):
			src[k] = true
	for k in src:
		var o = w._device_at(k)
		if (w._solid(k) or (o != null and o != c) or w._reserved(k)) and not force:
			return false
	var out := {}
	for b in bricks:
		var free := true
		for k in w.brick_cells(b):
			free = free and not w._solid(k)
		if not free:
			# Forced (the part taken away): what has no room there drops as
			# its blocks where it was (survival), as a breaker's bite does.
			_drop_brick(w, b)
			continue
		for bx in w._boxes_of(b, Vector3i.ZERO):
			out = w._merge(out, w.lay_fn.call(bx[0], bx[1], int(b.mat)))
		var r: Vector4i = b.rect
		var lo := Vector3i(r.x, int(b.course) * COURSE, r.y)
		if (b.cols as Array).size() == r.z * r.w:
			w.mark_fn.call(lo, lo + Vector3i(r.z - 1, COURSE - 1, r.w - 1), int(b.mat))
		else:
			for col: Vector2i in b.cols:
				var k := Vector3i(col.x, int(b.course) * COURSE, col.y)
				w.mark_fn.call(k, k + Vector3i(0, COURSE - 1, 0), int(b.mat))
	_drop(w, c, d)
	if not out.is_empty():
		w._edited(out)
	return true


static func _drop_brick(w, b: Dictionary) -> void:
	dropped += 1
	if w.drops == null or not WiringBore._survival(w):
		return
	var id := ItemCatalog.block_item(int(b.mat))
	if id == &"":
		return
	var col: Vector2i = b.cols[0]
	var where := Vector3((col.x + 0.5) * w._stud, (int(b.course) * COURSE + 4) * w._plate, (col.y + 0.5) * w._stud)
	w.drops.spawn(ItemStack.make(id, (b.cols as Array).size() * COURSE), where, Vector3(0, 1.0, 0))


## Bricks with no room to be laid back (probes).
static var dropped := 0


## The stand-in gone and the swing's state with it.
static func _drop(w, c: Vector3i, d: Dictionary) -> void:
	var sw: Dictionary = d.get("swing", {})
	if sw.has("node") and is_instance_valid(sw.node):
		(sw.node as Node).queue_free()
	d.erase("swing")
	d["ang"] = 0.0
	var on: Dictionary = w.get_meta("kin_swings", {})
	on.erase(c)
	w.set_meta("kin_swings", on)


# --- the tick (Kinetics.evaluate, after the solve) --------------------------------------------

static func tick(w, cells: Array) -> void:
	for c in cells:
		if not w.devices.has(c):
			continue
		var d: Dictionary = w.devices[c]
		if d.has("swing_saved"):
			_restore(w, c, d)
		var rpm := 0.0 if Kinetics.stopped(d) else Kinetics.rpm_of(d)
		if Kinetics.kind(d.item) == "hinge":
			_hinge(w, c, d, rpm)
		else:
			_windmill(w, c, d, rpm)


static func _step(rpm: float) -> float:
	return rpm * TAU / 60.0 * TICK


static func _hinge(w, c: Vector3i, d: Dictionary, rpm: float) -> void:
	var ang := float(d.get("ang", 0.0))
	if absf(rpm) < Kinetics.EPS:
		_set_ang(d, ang)
		return
	var to := clampf(ang + _step(rpm), -HINGE_MAX, HINGE_MAX)
	if not d.has("swing"):
		var g := group(w, c, d)
		if g.has("stall"):
			d["stall"] = str(g.stall)
			return
		if (g.bricks as Array).is_empty():
			d["stall"] = ""
			return
		var own := {}
		for k in cells_of(w, g.bricks):
			own[k] = true
		var hit = blocked_at(w, c, d, own.keys(), to, own)
		if hit != null:
			d["stall"] = "in the way at %s" % w.key_of(hit)
			return
		d["stall"] = ""
		lift(w, c, d, g.bricks)
	var sw: Dictionary = d.swing
	if _waiting(w, sw):
		return
	if ang != 0.0 and signf(to) != signf(ang):
		to = 0.0   # back down: it stops where it was taken, and is laid
	var hit2 = blocked_at(w, c, d, cells_of(w, sw.bricks), to)
	if hit2 != null:
		d["stall"] = "in the way at %s" % w.key_of(hit2)
		_set_ang(d, ang)
		return
	d["stall"] = ""
	_set_ang(d, to)
	if to == 0.0:
		if not land(w, c, d):
			d["stall"] = "its place is taken"
			_set_ang(d, ang)


static func _windmill(w, c: Vector3i, d: Dictionary, rpm: float) -> void:
	if not d.has("swing"):
		if absf(rpm) < Kinetics.EPS or not bool(d.get("brick_sails", false)):
			return
		var g := group(w, c, d)
		if g.has("stall") or (g.bricks as Array).is_empty():
			return
		lift(w, c, d, g.bricks)
	if _waiting(w, d.swing):
		return
	var ang := float(d.get("ang", 0.0))
	if absf(rpm) >= Kinetics.EPS:
		d["coast"] = signf(rpm)
		_set_ang(d, ang + _step(rpm))
		return
	# Stopped: on to the next half turn (a whole one if the axle is not
	# through a course's middle), and laid there; no room, on to the next.
	var dir := float(d.get("coast", 1.0))
	var step := PI if half_ok(c, d) else TAU
	var to := ang + _step(COAST_RPM * dir)
	var near := roundf(ang / step) * step
	if absf(ang - near) < 1e-4:
		if land(w, c, d, posmod(roundi(near / PI), 2) == 1):
			return
	else:
		var home := (floorf(ang / step) + 1.0) * step if dir > 0.0 else (ceilf(ang / step) - 1.0) * step
		if (to - home) * dir >= 0.0:
			to = home   # stops on it: laid the next tick
	_set_ang(d, to)


## The angle now: what the frames turn to over the next tick.
static func _set_ang(d: Dictionary, ang: float) -> void:
	var sw: Dictionary = d.get("swing", {})
	if not sw.is_empty():
		sw.a0 = _shown(sw)
		sw.a1 = ang
		sw.t = 0.0
	d["ang"] = ang


static func _shown(sw: Dictionary) -> float:
	return lerpf(float(sw.get("a0", 0.0)), float(sw.get("a1", 0.0)), clampf(float(sw.get("t", 0.0)) / TICK, 0.0, 1.0))


# --- each frame (MineWiring._process) -------------------------------------------------------

static func frame(w, delta: float) -> void:
	var on: Dictionary = w.get_meta("kin_swings", {})
	for c in on.keys():
		if not w.devices.has(c) or not (w.devices[c] as Dictionary).has("swing"):
			on.erase(c)
			continue
		var d: Dictionary = w.devices[c]
		var sw: Dictionary = d.swing
		var was := _shown(sw)
		sw.t = float(sw.t) + delta
		var now := _shown(sw)
		if now != was:
			_carry(w, c, d, was, now, delta)
		else:
			_ride_end(sw, was, now)
		_pose(w, c, d, now)


## The player standing on the turned bricks is carried with them
## (MineKinetics.md 13). Found on a brick's top (their feet taken back to
## where the bricks were taken, the angle `was` undone), they RIDE: held
## fast at that point of the bricks while the bricks turn, put exactly where
## it has moved each physics step (MineWiring._physics_process, before the
## pawns), their fall stopped. Left to their own legs again once the bricks
## stop, or when they are half a metre off it (they jumped or were knocked
## off). Pushed by the pawn's own moving floor instead, a pawn on a tilting
## deck slid down it as fast as it rose (the gate, 2026-12-21).
static func _carry(w, c: Vector3i, d: Dictionary, was: float, now: float, _delta: float) -> void:
	var host = w.host
	if host == null or not host.has_method("player_feet_local") or not host.has_method("shove_player_local") \
			or not bool(host.get("on_foot")):
		return
	var pw = host.get("pawn")
	if pw == null or not is_instance_valid(pw):
		return
	var feet: Vector3 = host.player_feet_local()
	if feet == Vector3.INF:
		return
	var sw: Dictionary = d.swing
	var ax: Array = axle(w, c, d)
	var p: Vector3 = ax[0]
	if not sw.has("ride"):
		if not sw.has("cellset"):
			var cs := {}
			for k in cells_of(w, sw.bricks):
				cs[k] = true
			sw["cellset"] = cs
		var q: Vector3 = p + Basis(ax[1], -was) * (feet - p)
		var on := false
		for dy in [0.02, 0.07, 0.13]:
			if (sw.cellset as Dictionary).has(_cell_at(w, q - Vector3(0, dy, 0))):
				on = true
				break
		if not on or (sw.cellset as Dictionary).has(_cell_at(w, q + Vector3(0, 0.3, 0))):
			return
		sw["ride"] = q
	var at: Vector3 = p + Basis(ax[1], was) * (Vector3(sw.ride) - p)
	if feet.distance_to(at) > 0.5:
		sw.erase("ride")   # off it: jumped, or knocked off
		return
	var to: Vector3 = p + Basis(ax[1], now) * (Vector3(sw.ride) - p)
	host.shove_player_local(to - feet)
	pw.body.velocity = Vector3.ZERO
	carried += 1


## A rider let go once the bricks stop turning.
static func _ride_end(sw: Dictionary, was: float, now: float) -> void:
	if sw.has("ride") and is_equal_approx(was, now):
		sw.erase("ride")


static func _pose(w, c: Vector3i, d: Dictionary, ang: float) -> void:
	var sw: Dictionary = d.swing
	if not sw.has("node") or not is_instance_valid(sw.node):
		return
	var ax: Array = axle(w, c, d)
	var rot := Basis(ax[1], ang)
	var p: Vector3 = ax[0]
	(sw.node as Node3D).transform = Transform3D(rot, p - rot * p)


# --- the windmill's sails -------------------------------------------------------------------

## The windmill at `c`'s sails of bricks (on its front, or lifted):
## {"cells": [...]} (none: drawn sails), or {"stall": why} (bricks there that
## cannot turn). Kept in d.brick_sails, and their strength in d.sail_su.
static func sails(w, c: Vector3i, d: Dictionary) -> Dictionary:
	var out := {}
	if d.has("swing"):
		out = {"cells": cells_of(w, d.swing.bricks)}
	elif d.has("swing_saved"):
		out = {"stall": "loading"}
	else:
		var g := group(w, c, d)
		out = {"stall": str(g.stall)} if g.has("stall") else {"cells": cells_of(w, g.bricks)}
	var cells: Array = out.get("cells", [])
	var had := bool(d.get("brick_sails", false))
	d["brick_sails"] = out.has("stall") or not cells.is_empty()
	d["sail_su"] = clampf(SAIL_SU * float(cells.size()) / float(COURSE), SAIL_SU_MIN, SAIL_SU_MAX) if not cells.is_empty() else 0.0
	if had != bool(d.brick_sails):
		w._show_device(c)
	return out


## The sails' sweep: every cell of the disc they turn through (in the
## courses along the axle they fill), clear of ground and parts but their
## own. "" clear, or why not.
static func sweep_blocked(w, c: Vector3i, d: Dictionary, cells: Array) -> String:
	var ax := Kinetics.axis_of(d)
	if ax == 1:
		return "lay it on its side: sails turn on a level axle"
	var axl: Array = axle(w, c, d)
	var p: Vector3 = axl[0]
	var lifted := d.has("swing")
	var own := {}
	var r := 0.0
	var a_lo := 1 << 30
	var a_hi := -(1 << 30)
	for k in cells:
		own[k] = true
		var q: Vector3 = _centre(w, k) - p
		var half := Vector3(w._stud, w._plate, w._stud) * 0.5
		var off := Vector3(absf(q.x) + half.x, absf(q.y) + half.y, absf(q.z) + half.z)
		r = maxf(r, Vector2(off.y, off.z if ax == 0 else off.x).length())
		var a: int = k.x if ax == 0 else k.z
		a_lo = mini(a_lo, a)
		a_hi = maxi(a_hi, a)
	var ns := ceili(r / w._stud)
	var npl := ceili(r / w._plate)
	for a in range(a_lo, a_hi + 1):
		for s in range(-ns, ns + 1):
			for y in range(-npl, npl + 1):
				var k := Vector3i(a, 0, 0) if ax == 0 else Vector3i(0, 0, a)
				if ax == 0:
					k.z = c.z + s
				else:
					k.x = c.x + s
				k.y = c.y + 1 + y
				var q2: Vector3 = _centre(w, k) - p
				if Vector2(q2.y, q2.z if ax == 0 else q2.x).length() > r:
					continue
				if not lifted and own.has(k):
					continue
				var o = w._device_at(k)
				if w._solid(k) or (o != null and o != c):
					return "the sails are blocked at %s" % w.key_of(k)
	return ""


# --- the collapse, the part taken, saving -----------------------------------------------------

## The bricks on a hinge (down) or a windmill's sails (still) are held by
## it: the collapse leaves them (MineWiring._held_cells).
static func held_cells(w, out: Dictionary) -> void:
	for c in w.devices:
		var d: Dictionary = w.devices[c]
		if not Kinetics.is_kinetic(d.item) or not is_swinger(Kinetics.kind(d.item)) or d.has("swing"):
			continue
		if seeds(w, c, d).is_empty():
			continue
		var g := group(w, c, d)
		for b in g.get("bricks", []):
			for col: Vector2i in b.cols:
				out[Vector3i(col.x, int(b.course) * COURSE, col.y)] = true


## Taken away while turned: its bricks are laid back where they were taken
## (what has no room there is lost).
static func on_remove(w, c: Vector3i, d: Dictionary) -> void:
	if d.has("swing"):
		land(w, c, d, false, true)


static func save_extra(d: Dictionary, e: Dictionary) -> void:
	if not d.has("swing"):
		return
	var flat: Array = []
	for b in d.swing.bricks:
		var r: Vector4i = b.rect
		var cols: Array = []
		for col: Vector2i in b.cols:
			cols.append_array([col.x, col.y])
		flat.append([r.x, r.y, r.z, r.w, int(b.course), int(b.mat), cols])
	e["swing"] = flat
	e["ang"] = float(d.get("ang", 0.0))


static func restore_extra(d: Dictionary, e: Dictionary) -> void:
	if e.get("swing") is Array:
		d["swing_saved"] = e.swing
		d["ang"] = float(e.get("ang", 0.0))


## Built again from the save (the bricks are in no cell: they were saved lifted).
static func _restore(w, c: Vector3i, d: Dictionary) -> void:
	var bricks: Array = []
	for a in d.swing_saved:
		var cols: Array[Vector2i] = []
		var flat: Array = a[6]
		for i in range(0, flat.size() - 1, 2):
			cols.append(Vector2i(int(flat[i]), int(flat[i + 1])))
		var r := Vector4i(int(a[0]), int(a[1]), int(a[2]), int(a[3]))
		bricks.append({"key": Vector3i(r.x, int(a[4]), r.y), "rect": r, "course": int(a[4]), "cols": cols, "mat": int(a[5])})
	d.erase("swing_saved")
	var ang := float(d.get("ang", 0.0))
	d["swing"] = {"bricks": bricks, "a0": ang, "a1": ang, "t": 0.0}
	if Kinetics.kind(d.item) == "windmill":
		d["brick_sails"] = true
	_draw(w, c, d)
