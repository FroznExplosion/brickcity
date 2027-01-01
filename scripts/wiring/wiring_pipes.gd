class_name WiringPipes
extends RefCounted
## HYDRAULICS, part a (Docs/MineWiring.md 11, 32): the pipe nets' pressure
## and the parts that make, join and read it. Static, called from small hooks
## in MineWiring (`w`, untyped, as the traps kit does).
##
##   pipe             a cable cell that is also in `w.pipes`: a hose tile that
##                    joins only pipes. Its net's level is PRESSURE, 0-15.
##   intake           a brick: the still water standing over it, in whole
##                    bricks (15 at most). Sources, running and falling water
##                    give 0 -- only finite water has pressure (11.2).
##   valve            a brick: open while powered (or by hand, RMB), it joins
##                    the pipe nets at its sides; shut, they are apart.
##   pressure sensor  a brick: the pressure at its sides as a wire level, out
##                    of every side (hydraulic to electric).
## Part b (Docs/MineWiring.md 33):
##   pump             a brick: powered by a wire, with STILL water touching
##                    it, it gives full pressure (15) to the pipes beside it,
##                    whatever the head (electric to hydraulic). Next to a
##                    source it does nothing.
##   hydraulic piston a piston (MineWiring's) driven by the pipe pressure at
##                    its sides but the front; it pushes a brick a level.
## Part c (Docs/MineWiring.md 34):
##   outlet           a brick facing a way (or up): while its pipes have
##                    pressure it moves real water out of its front, a tile a
##                    tick, taken from the still water of what feeds the net
##                    (an intake's column, a pump's puddle): still water is
##                    conserved, and no pipe ever carries a source's water.
##   water jet        an outlet with force: it pushes whoever is in front of
##                    it (or over it, facing up), harder with more pressure,
##                    and sprays a little water.
##   leak             a pipe of a pressured net broken by a shot, a blast or
##                    the ground going: the break pours out like an outlet
##                    until the net loses its pressure, the feed runs dry, or
##                    a pipe is laid there again.
##   lava             an intake or pump in still lava gives lava pressure: the
##                    same rules, at lava's pace (a tile every 5 ticks).
## The budget and the hose reel (Docs/MineWiring.md 36):
##   budget           a pipe net's pressure is its capacity; each hydraulic
##                    piston out holds its load (the bricks it pushed). A push
##                    goes only within what is left; when the pressure falls
##                    below the load held, every piston on the net comes in.
##   hose reel        a brick facing a way: its hose goes down the column in
##                    front to the bottom (16 courses at most), and its end is
##                    an intake there.

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const LEVEL := 15
const COURSE := 3
## BrickFluid's units are half tiles: a course of water is 6.
const COURSE_UNITS := 6
## How often an intake reads the water again (ticks).
const READ_EVERY := 5

const KINDS := {&"pipe_straight": "pipepiece", &"pipe_elbow": "pipepiece", &"pipe_tee": "pipepiece",
		&"intake": "intake", &"valve": "valve", &"pressure_sensor": "psensor", &"pump": "pump",
		&"outlet": "outlet", &"water_jet": "jet", &"hose_reel": "reel",
		&"mechanical_pump": "pump"}
## How far down a hose reel's hose goes (courses).
const REEL_COURSES := 16
## What gives pressure: an intake, a pump, a hose reel's end.
const FEEDERS := ["intake", "pump", "reel"]
## Ticks between tiles: an outlet or a leak of water moves one every tick, a
## jet every 3; lava five times slower (its 2 Hz).
const FLOW_EVERY := {"outlet": 1, "leak": 1, "jet": 3}
const LAVA_SLOW := 5
## A jet's reach (studs) and push (m/s) at pressure p: REACH0 + p / 3 studs,
## JET_SPEED0 + JET_SPEED * p along its line, with JET_LIFT up.
const REACH0 := 2
const JET_SPEED0 := 2.0
const JET_SPEED := 0.6
const JET_LIFT := 2.0

const COL_BODY := Color(0.36, 0.4, 0.46)
const COL_WATER := Color(0.25, 0.6, 1.0)

## A probe's water: (course cell) -> BrickFluid.cell_info's shape; (cell,
## fluid, tiles) and (cell, tiles) for place and remove.
static var fluid_fn := Callable()
static var place_fn := Callable()
static var remove_fn := Callable()
## A probe's late water: () -> commands given so far, and done so far. Without
## them a probe's water does each at once.
static var sent_fn := Callable()
static var landed_fn := Callable()
## (w, box AABB terrain frame, velocity m/s terrain frame) -> how many bodies
## it pushed. A probe's own; the real one shoves the player and creatures.
static var push_fn := Callable()


static func kind(item: StringName) -> String:
	return str(KINDS.get(item, ""))


static func is_part(item: StringName) -> bool:
	return KINDS.has(item)


# ---------------------------------------------------------------------------
# Reading the water

static func _info(w, cell: Vector3i) -> Dictionary:
	if fluid_fn.is_valid():
		return fluid_fn.call(cell)
	if w.host == null:
		return {}
	return BrickFluid.cell_info(cell)


## The pressure at an intake standing at plate cell `c`: the still water over
## it in whole bricks, from its own course up to the first course that is not
## full (that one's water counts too), at most LEVEL. 0 if the water in its
## course is a source, running or falling: only finite water has pressure.
## The fluid (water or lava, part c) is the one in its own course; `d`, when
## given, keeps it and the column's top course (what an outlet draws from).
static func head(w, c: Vector3i, d: Dictionary = {}) -> int:
	return head_from(w, Vector3i(c.x, floori(c.y / float(COURSE)), c.z), d)


## The head from course cell `cell` up (an intake's own course, a hose's end).
static func head_from(w, cell: Vector3i, d: Dictionary = {}) -> int:
	var units := 0
	var fl := 0
	var top := cell
	for i in LEVEL + 1:
		var info := _info(w, cell + Vector3i(0, i, 0))
		var f := int(info.get("fluid", 0))
		if f == 0 or (fl != 0 and f != fl) or int(info.get("kind", -1)) != BrickFluid.STILL:
			break
		fl = f
		var u := int(info.get("units", 0))
		units += u
		if u > 0:
			top = cell + Vector3i(0, i, 0)
		if u < int(info.get("capacity", COURSE)) * 2:
			break   # the surface
	d["fluid"] = fl
	d["top"] = top
	d["base"] = cell
	@warning_ignore("integer_division")
	return mini(units / COURSE_UNITS, LEVEL)


## A hose reel's end: down the stud column in front of it from its course,
## through air and water, to the last course before the ground (or the
## deepest it reaches). Its x is WHOLE_X when the stud in front is solid.
static func reel_end(w, c: Vector3i, f: int) -> Vector3i:
	var n: Vector3i = c + SIDES[clampi(f, 0, 3)]
	var course := floori(c.y / float(COURSE))
	if w._solid(Vector3i(n.x, course * COURSE, n.z)):
		return Vector3i(WHOLE_X, 0, 0)
	var end := course
	for i in range(1, REEL_COURSES + 1):
		if w._solid(Vector3i(n.x, (course - i) * COURSE + COURSE - 1, n.z)):
			break
		end = course - i
	return Vector3i(n.x, end, n.z)


# ---------------------------------------------------------------------------
# The tick (MineWiring._evaluate, after the sensors, before the wire nets)

## A pipe piece's open sides (section 42.9): a straight its front and back,
## an elbow its front and right, a tee its front, left and right.
static func openings(w, d: Dictionary) -> Array[Vector3i]:
	var f := clampi(int(d.facing), 0, 3)
	var front: Vector3i = SIDES[f]
	var right: Vector3i = SIDES[w.right_of(f)]
	match d.item:
		&"pipe_straight":
			return [front, -front]
		&"pipe_elbow":
			return [front, right]
		&"pipe_tee":
			return [front, right, -right]
	return []


## RMB on a pipe piece: a quarter turn (the wrench turns it too).
static func turn_piece(w, c: Vector3i, d: Dictionary) -> bool:
	d.facing = w.right_of(int(d.facing))
	w._show_device(c)
	w._logic_dirty = true
	return true


## Intakes read, valves turn from their power, the pipe nets' pressures over
## the open valves, then the pressure sensors.
static func evaluate(w) -> void:
	var intakes: Array[Vector3i] = []
	var valves: Array[Vector3i] = []
	var sensors: Array[Vector3i] = []
	var spouts: Array[Vector3i] = []
	var pieces: Array[Vector3i] = []
	for c in w.awake:
		match kind(w.devices[c].item):
			"intake", "pump", "reel": intakes.append(c)   # all make pressure
			"valve": valves.append(c)
			"psensor": sensors.append(c)
			"outlet", "jet": spouts.append(c)
			"pipepiece": pieces.append(c)
	var lv := {}
	var feed := {}   # pipe net -> the intakes and pumps on it
	for id in w.nets:
		if bool(w.nets[id].get("pipe", false)):
			lv[id] = 0
	w.pipe_feed = {}
	if intakes.is_empty() and valves.is_empty() and sensors.is_empty() and spouts.is_empty() and lv.is_empty():
		return
	# 1. Intakes: the water read again every READ_EVERY ticks (their timer
	# never reaches 0 between, so the wiring keeps ticking while one is there).
	for c in intakes:
		var d: Dictionary = w.devices[c]
		var pump := kind(d.item) == "pump"
		d.timer = int(d.timer) - 1
		if int(d.timer) <= 0:
			d.timer = READ_EVERY
			if pump:
				d["wet"] = touches_still(w, c, d)
			else:
				var p := 0
				if kind(d.item) == "reel":
					var e := reel_end(w, c, int(d.facing))
					if e.x != WHOLE_X:
						p = head_from(w, e, d)
					if e != d.get("end", Vector3i.ZERO):
						d["end"] = e
						w._show_device(c)   # the hose's length
				else:
					p = head(w, c, d)
				if p != int(d.out):
					d.out = p
					w._show_device(c)
		if pump:
			# Powered (the tick before's wires, as a valve) and wet: 15. A
			# mechanical pump (MineKinetics.md 9): turning, a level for every
			# KineticMachines.PUMP_RPM rpm.
			var on: bool = w.power_in(c) > 0
			var full := LEVEL
			if Kinetics.is_kinetic(d.item):
				full = KineticMachines.pump_level(d)
				on = full > 0
			var p := full if on and bool(d.get("wet", false)) else 0
			if on != bool(d.on) or p != int(d.out):
				d.on = on
				d.out = p
				w._show_device(c)
		for s in SIDES:
			for id in w.side_nets(c, s, true):
				lv[id] = maxi(int(lv.get(id, 0)), int(d.out))
				if int(d.out) > 0:
					if not feed.has(id):
						feed[id] = []
					if not (feed[id] as Array).has(c):
						feed[id].append(c)
	# 2. Valves: power turning on opens, turning off shuts; RMB in between.
	for c in valves:
		var d: Dictionary = w.devices[c]
		var p: bool = w.power_in(c) > 0
		if p != (int(d.prev) > 0):
			d.prev = 1 if p else 0
			if bool(d.on) != p:
				d.on = p
				w._show_device(c)
	# 3. Open valves join the nets at their sides (and intakes beside them):
	# each joined set takes its highest pressure.
	var parent := {}
	var extra := {}
	var extra_feed := {}
	for c in valves:
		var d: Dictionary = w.devices[c]
		if not bool(d.on):
			continue
		var ids := []
		for s in SIDES:
			for id in w.side_nets(c, s, true):
				if not ids.has(id):
					ids.append(id)
		if ids.is_empty():
			continue
		var r0: int = _find(parent, ids[0])
		for k in range(1, ids.size()):
			var rk: int = _find(parent, ids[k])
			if rk != r0:
				parent[rk] = r0
				extra[r0] = maxi(int(extra.get(r0, 0)), int(extra.get(rk, 0)))
				var ef: Array = extra_feed.get(r0, [])
				ef.append_array(extra_feed.get(rk, []))
				extra_feed[r0] = ef
		extra[r0] = maxi(int(extra.get(r0, 0)), intake_beside(w, c))
		var ef0: Array = extra_feed.get(r0, [])
		ef0.append_array(feeders_beside(w, c))
		extra_feed[r0] = ef0
	# 3b. Pipe pieces (section 42.9): each a node of its own (-1 - its index)
	# joined to the pipe nets on its open sides and to the pieces whose open
	# sides meet its own.
	var piece_id := {}
	for i in pieces.size():
		piece_id[pieces[i]] = -1 - i
	for c in pieces:
		var me: int = _find(parent, piece_id[c])
		for s in openings(w, w.devices[c]):
			for id in w.side_nets(c, s, true):
				var r: int = _find(parent, id)
				if r != me:
					parent[r] = me
			var o = w._device_at(c + s)
			if o != null and piece_id.has(o) and openings(w, w.devices[o]).has(-s):
				var ro: int = _find(parent, piece_id[o])
				if ro != me:
					parent[ro] = me
			me = _find(parent, piece_id[c])
	if not parent.is_empty() or not extra.is_empty():
		var top := {}
		for id in lv:
			var r: int = _find(parent, id)
			top[r] = maxi(int(top.get(r, 0)), int(lv[id]))
		for r in extra:
			var rr: int = _find(parent, r)
			top[rr] = maxi(int(top.get(rr, 0)), int(extra[r]))
		for id in lv:
			lv[id] = int(top.get(_find(parent, id), 0))
		# The feeds of a joined set: all of its nets' and its valves' beside.
		var group := {}
		for id in lv:
			var r: int = _find(parent, id)
			var gl: Array = group.get(r, [])
			for f in feed.get(id, []):
				if not gl.has(f):
					gl.append(f)
			group[r] = gl
		for r in extra_feed:
			var rr: int = _find(parent, r)
			var gl: Array = group.get(rr, [])
			for f in extra_feed[r]:
				if not gl.has(f):
					gl.append(f)
			group[rr] = gl
		for id in lv:
			feed[id] = group.get(_find(parent, id), [])
	# The pieces' pressure (their look and readout): their joined set's.
	if not pieces.is_empty():
		var best := {}
		for id in lv:
			var r: int = _find(parent, id)
			best[r] = maxi(int(best.get(r, 0)), int(lv[id]))
		for c in pieces:
			var pr := int(best.get(_find(parent, piece_id[c]), 0))
			if pr != int(w.devices[c].out):
				w.devices[c].out = pr
				w._show_device(c)
	w.pipe_feed = feed
	var groups := {}
	for id in lv:
		groups[id] = "n%d" % _find(parent, id)
	w.pipe_group = groups
	var moved := false
	for id in lv:
		if int(w.nets[id].level) != int(lv[id]):
			w.nets[id].level = lv[id]
			w._draw_dirty = true
			moved = true
	if moved:
		for c in valves:
			w._show_device(c)   # its window glows with the pressure through it
	# 4. Pressure sensors: the highest pressure at their sides.
	for c in sensors:
		var d: Dictionary = w.devices[c]
		var p := intake_beside(w, c)
		for s in SIDES:
			for id in w.side_nets(c, s, true):
				p = maxi(p, int(lv.get(id, 0)))
		if p != int(d.out):
			d.out = p
			w._show_device(c)
	# 5. Outlets, jets and leaks move real water (part c).
	flow(w, spouts)
	# 6. The budget (section 36): each net's load against its pressure.
	budget(w)


static func _find(parent: Dictionary, id: int) -> int:
	var r := id
	while parent.has(r):
		r = parent[r]
	return r


## The highest pressure of an intake or a pump standing right beside device
## `c` (not at its side `skip`).
static func intake_beside(w, c: Vector3i, skip := Vector3i.ZERO) -> int:
	var p := 0
	for s in SIDES:
		if s == skip:
			continue
		for n in w.side_devices(c, s):
			var k := kind(w.devices[n].item)
			if FEEDERS.has(k):
				p = maxi(p, int(w.devices[n].out))
	return p


## Is STILL water touching a pump at plate cell `c`: in its own course, the
## courses beside it or the one over it? Source, running or falling water
## does not count (only finite water has pressure).
## With `d`, keeps the touching cell holding the most (what an outlet draws
## from) and its fluid: water, or lava (part c).
static func touches_still(w, c: Vector3i, d: Dictionary = {}) -> bool:
	var cell := Vector3i(c.x, floori(c.y / float(COURSE)), c.z)
	var best := -1
	for o in [Vector3i.ZERO, Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1), Vector3i(0, 1, 0)]:
		var info := _info(w, cell + o)
		var u := int(info.get("units", 0))
		if int(info.get("fluid", 0)) != 0 and int(info.get("kind", -1)) == BrickFluid.STILL and u > best and u > 0:
			best = u
			d["draw"] = cell + o
			d["fluid"] = int(info.fluid)
	return best > 0


## The intakes and pumps giving pressure right beside device `c`.
static func feeders_beside(w, c: Vector3i) -> Array:
	var out := []
	for s in SIDES:
		for n in w.side_devices(c, s):
			var k := kind(w.devices[n].item)
			if FEEDERS.has(k) and int(w.devices[n].out) > 0:
				out.append(n)
	return out


# ---------------------------------------------------------------------------
# The budget (Docs/MineWiring.md 36)

## Which budget a hydraulic piston at `c` (facing `f`) draws on, and that
## budget's pressure: the joined pipe nets at its sides but the front with
## the most pressure, or an intake, pump or reel right beside it. ["", 0]
## when nothing feeds it.
static func ram_budget(w, c: Vector3i, f: int) -> Array:
	var front: Vector3i = SIDES[f] if f < 4 else Vector3i(0, 1, 0)
	var best_id := -1
	var best := -1
	for s in SIDES:
		if s == front:
			continue
		for id in w.side_nets(c, s, true):
			if int(w.nets[id].level) > best:
				best = int(w.nets[id].level)
				best_id = id
	var fb := Vector3i(WHOLE_X, 0, 0)
	var fp := -1
	for s in SIDES:
		if s == front:
			continue
		for n in w.side_devices(c, s):
			if FEEDERS.has(kind(w.devices[n].item)) and int(w.devices[n].out) > fp:
				fp = int(w.devices[n].out)
				fb = n
	if best_id >= 0 and best >= fp:
		return [str(w.pipe_group.get(best_id, "n%d" % best_id)), best]
	if fb.x != WHOLE_X:
		return ["f%d,%d,%d" % [fb.x, fb.y, fb.z], fp]
	return ["", 0]


static func _is_ram(w, c: Vector3i) -> bool:
	return w.devices.has(c) and w.devices[c].item == &"hydraulic_piston"


## The load the OTHER pistons out on `c`'s budget hold.
static func load_of_others(w, c: Vector3i) -> int:
	var key: String = ram_budget(w, c, int(w.devices[c].facing))[0]
	if key == "":
		return 0
	var n := 0
	for k in w.devices:
		if k != c and _is_ram(w, k) and bool(w.devices[k].on) \
				and ram_budget(w, k, int(w.devices[k].facing))[0] == key:
			n += int(w.devices[k].get("load", 1))
	return n


## Each budget's load (the pistons out on it) against its pressure: over,
## every piston on it is marked `over` (its power reads 0, so it comes in).
## `w.pipe_load`: budget -> [load, pressure], for the readouts.
static func budget(w) -> void:
	var loads := {}
	var cap := {}
	var rams: Array = []
	for k in w.devices:
		if not _is_ram(w, k):
			continue
		var b: Array = ram_budget(w, k, int(w.devices[k].facing))
		rams.append([k, b[0]])
		if b[0] == "":
			continue
		cap[b[0]] = int(b[1])
		if bool(w.devices[k].on):
			loads[b[0]] = int(loads.get(b[0], 0)) + int(w.devices[k].get("load", 1))
	var out := {}
	for key in cap:
		out[key] = [int(loads.get(key, 0)), int(cap[key])]
	w.pipe_load = out
	for r in rams:
		var d: Dictionary = w.devices[r[0]]
		var over: bool = r[1] != "" and int(loads.get(r[1], 0)) > int(cap.get(r[1], 0))
		if over != bool(d.get("over", false)):
			d["over"] = over
			w._logic_dirty = true


# ---------------------------------------------------------------------------
# Part c: real water out of the pipes (Docs/MineWiring.md 34)

## Outlets and jets with pressure, and leaks on pressured nets, move a tile
## each at their pace from the net's feed to the cell they pour into. Jets
## push what is in front of them.
static func flow(w, spouts: Array[Vector3i]) -> void:
	for c in spouts:
		var d: Dictionary = w.devices[c]
		var k := kind(d.item)
		var f := int(d.facing)
		var front: Vector3i = SIDES[f] if f < 4 else Vector3i(0, 1, 0)
		var p := intake_beside(w, c, front)
		var feeds: Array = feeders_beside(w, c)
		for s in SIDES:
			if s == front:
				continue
			for id in w.side_nets(c, s, true):
				p = maxi(p, int(w.nets[id].level))
				if int(w.nets[id].level) > 0:
					for fc in w.pipe_feed.get(id, []):
						if not feeds.has(fc):
							feeds.append(fc)
		if p != int(d.out):
			d.out = p
			w._show_device(c)
		if p <= 0:
			d["flow_t"] = 0
			continue
		var into := spout_cell(c, f)
		if _due(d, k, _feed_fluid(w, feeds)):
			if move_tile(w, feeds, into):
				d["moved"] = int(d.get("moved", 0)) + 1
		if k == "jet":
			var box := jet_box(w, c, f, p)
			if box.size != Vector3.ZERO:
				var v := Vector3(0, JET_SPEED0 + 0.7 * p + JET_LIFT, 0) if f >= 4 \
						else Vector3(front.x, 0, front.z) * (JET_SPEED0 + JET_SPEED * p) + Vector3(0, JET_LIFT, 0)
				d["pushed"] = int(d.get("pushed", 0)) + push(w, box, v)
	# Leaks: a broken pipe pours while a pipe beside it has pressure.
	for lc in w.leaks.keys():
		if w.cables.has(lc) or w._solid(lc):
			w.leaks.erase(lc)   # laid again, or filled
			continue
		var best := -1
		var near := false
		var around: Array[Vector3i] = [lc + Vector3i(0, COURSE, 0), lc - Vector3i(0, COURSE, 0)]   # pipe bricks over and under
		for s in SIDES:
			for dy in range(-COURSE, COURSE + 1):
				around.append(lc + s + Vector3i(0, dy, 0))
		for n in around:
			if w.pipes.has(n) and w.net_of.has(n):
				near = true
				var id: int = w.net_of[n]
				if best < 0 or int(w.nets[id].level) > int(w.nets[best].level):
					best = id
		if not near:
			w.leaks.erase(lc)   # nothing left to leak from
			continue
		if int(w.nets[best].level) <= 0:
			continue
		var feeds: Array = w.pipe_feed.get(best, [])
		var ld: Dictionary = w.leaks[lc]
		if _due(ld, "leak", _feed_fluid(w, feeds)):
			if move_tile(w, feeds, Vector3i(lc.x, floori(lc.y / float(COURSE)), lc.z)):
				ld["moved"] = int(ld.get("moved", 0)) + 1


## The course cell an outlet pours into: the stud in front at its course, or
## the course over it facing up.
static func spout_cell(c: Vector3i, f: int) -> Vector3i:
	var course := floori(c.y / float(COURSE))
	if f >= 4:
		return Vector3i(c.x, course + 1, c.z)
	var n: Vector3i = c + SIDES[f]
	return Vector3i(n.x, course, n.z)


## Is it this one's tick to move a tile (its pace, lava slower)?
static func _due(d: Dictionary, k: String, fluid: int) -> bool:
	var every := int(FLOW_EVERY.get(k, 1)) * (LAVA_SLOW if fluid == BrickFluid.LAVA else 1)
	var t := int(d.get("flow_t", 0)) + 1
	if t >= every:
		d["flow_t"] = 0
		return true
	d["flow_t"] = t
	return false


static func _feed_fluid(w, feeds: Array) -> int:
	for fc in feeds:
		if w.devices.has(fc):
			return int(w.devices[fc].get("fluid", BrickFluid.WATER))
	return BrickFluid.WATER


## One tile of a feed's still fluid to course cell `into`: the feed with the
## most pressure that still has a tile to give (an intake's column from its
## top down, a pump's puddle), and only if `into` has room for it and holds
## no other fluid and no running water. Both ends count the moves the water
## has not done yet (`w.fluid_seen`): its commands land on its next tick, so
## two moves before it are never taken from one tile.
static func move_tile(w, feeds: Array, into: Vector3i) -> bool:
	var landed := _landed()   # before the cells are read: it may tick in between
	var order := feeds.duplicate()
	order.sort_custom(func(a, b): return int(w.devices[a].out) > int(w.devices[b].out) if w.devices.has(a) and w.devices.has(b) else false)
	for fc in order:
		if not w.devices.has(fc):
			continue
		var d: Dictionary = w.devices[fc]
		if int(d.out) <= 0:
			continue
		var fl := int(d.get("fluid", BrickFluid.WATER))
		var from := _draw_cell(w, fc, d, fl, landed)
		if from == Vector3i(WHOLE_X, 0, 0):
			continue
		var to := _target(w, into, fl, landed)
		if to == Vector3i(WHOLE_X, 0, 0):
			return false
		if place_fn.is_valid():
			place_fn.call(to, fl, 1)
			remove_fn.call(from, 1)
		else:
			BrickFluid.place(to, fl, BrickFluid.STILL, 1)
			BrickFluid.remove(from, 1)
		_take(w, from, "draw")
		_take(w, to, "give")
		return true
	return false


## Where a tile poured at course cell `into` goes: there, or -- that cell
## full and the water slow to spread from it -- piled into the course over it
## (as BrickFluid.place piles a pour). Not into a solid stud, the other fluid
## or running water.
static func _target(w, into: Vector3i, fl: int, landed: int) -> Vector3i:
	for up in STACK:
		var cell := into + Vector3i(0, up, 0)
		if w._solid(Vector3i(cell.x, cell.y * COURSE, cell.z)):
			break
		var info := _info(w, cell)
		var ifl := int(info.get("fluid", 0))
		if ifl != 0 and (ifl != fl or int(info.get("kind", -1)) != BrickFluid.STILL):
			break   # the other fluid, or running water: nothing goes
		var room := int(info.get("capacity", COURSE)) * 2 - int(info.get("units", 0))
		if _count(w, cell, landed, "give") * 2 + 2 <= room:
			return cell
	return Vector3i(WHOLE_X, 0, 0)


const WHOLE_X := -(1 << 30)
## How many courses a pour piles up at an outlet's mouth.
const STACK := 2


## Where a feed gives a tile from: an intake's column from its top down to
## its own course, a pump's puddle; the first with a tile not yet taken.
static func _draw_cell(w, fc: Vector3i, d: Dictionary, fl: int, landed: int) -> Vector3i:
	var cells: Array[Vector3i] = []
	if kind(d.item) == "pump":
		if d.has("draw"):
			cells.append(d.draw)
	else:
		# An intake's own course, a reel's hose end.
		var base: Vector3i = d.get("base", Vector3i(fc.x, floori(fc.y / float(COURSE)), fc.z))
		var top: Vector3i = d.get("top", base)
		# The top kept at the last read may be stale (filled since): climb to
		# the real one, so the column is drawn from its top, not its middle.
		for i in LEVEL:
			var up := _info(w, top + Vector3i(0, 1, 0))
			if int(up.get("fluid", 0)) != fl or int(up.get("kind", -1)) != BrickFluid.STILL or int(up.get("units", 0)) <= 0:
				break
			top += Vector3i(0, 1, 0)
		for y in range(top.y, base.y - 1, -1):
			cells.append(Vector3i(base.x, y, base.z))
	for cell in cells:
		var info := _info(w, cell)
		if int(info.get("fluid", 0)) != fl or int(info.get("kind", -1)) != BrickFluid.STILL:
			continue
		if int(info.get("units", 0)) - _count(w, cell, landed, "draw") * 2 >= 2:
			return cell
	return Vector3i(WHOLE_X, 0, 0)


## Tiles moved at `cell` (`what`: draw or give) that the water has not done
## yet. By the command, not by the cell's level: a pond filled up again in the
## tick that took from it never looked changed, and gave no more.
static func _count(w, cell: Vector3i, landed: int, what: String) -> int:
	var key := "%d,%d,%d|%s" % [cell.x, cell.y, cell.z, what]
	if not w.fluid_seen.has(key):
		return 0
	var on_way: Array = w.fluid_seen[key]
	while not on_way.is_empty() and int(on_way[0]) <= landed:
		on_way.pop_front()
	if on_way.is_empty():
		w.fluid_seen.erase(key)
	return on_way.size()


## A tile moved there: call it once its commands are given.
static func _take(w, cell: Vector3i, what: String) -> void:
	if place_fn.is_valid() and not sent_fn.is_valid():
		return
	var key := "%d,%d,%d|%s" % [cell.x, cell.y, cell.z, what]
	if not w.fluid_seen.has(key):
		w.fluid_seen[key] = []
	w.fluid_seen[key].append(int(sent_fn.call()) if sent_fn.is_valid() else BrickFluid.commands_sent())


static func _landed() -> int:
	if landed_fn.is_valid():
		return int(landed_fn.call())
	return 0 if place_fn.is_valid() else BrickFluid.commands_landed()


## A jet's box (terrain frame, metres): 1..reach studs out of its front (a
## stud wide), or over it facing up; the first solid stud ends it. Empty when
## the stud in front is solid.
static func jet_box(w, c: Vector3i, f: int, p: int) -> AABB:
	@warning_ignore("integer_division")
	var reach := REACH0 + p / 3
	var stud: float = w._stud
	var plate: float = w._plate
	if f >= 4:
		var h := 0
		for i in range(COURSE, COURSE + reach * COURSE):
			if w._solid(c + Vector3i(0, i, 0)):
				break
			h += 1
		if h == 0:
			return AABB()
		return AABB(Vector3(c.x * stud, (c.y + COURSE) * plate, c.z * stud), Vector3(stud, h * plate, stud))
	var s: Vector3i = SIDES[f]
	var n := 0
	for i in range(1, reach + 1):
		var k: Vector3i = c + s * i
		if w._solid(k) or w._solid(k + Vector3i(0, 1, 0)):
			break
		n = i
	if n == 0:
		return AABB()
	var a: Vector3i = c + s
	var b: Vector3i = c + s * n
	var lo := Vector3(mini(a.x, b.x) * stud, (c.y - 1) * plate, mini(a.z, b.z) * stud)
	var hi := Vector3((maxi(a.x, b.x) + 1) * stud, c.y * plate + 2.0, (maxi(a.z, b.z) + 1) * stud)
	return AABB(lo, hi - lo)


## Push what stands in `box` with velocity `v` (terrain frame): the player on
## foot and creatures, through their pawns' shove (it fades by itself, and
## they still collide). Returns how many.
static func push(w, box: AABB, v: Vector3) -> int:
	if push_fn.is_valid():
		return int(push_fn.call(w, box, v))
	var host = w.host
	if host == null:
		return 0
	var n := 0
	var g: Vector3 = (host as Node3D).global_transform.basis * v
	if bool(host.get("on_foot")) and host.get("pawn") != null and host.has_method("player_feet_local"):
		var feet: Vector3 = host.player_feet_local()
		if feet != Vector3.INF and box.grow(0.1).has_point(feet + Vector3(0, 0.1, 0)):
			_shove(host.pawn, g)
			n += 1
	var mm = host.get("mobs")
	if mm != null and is_instance_valid(mm):
		for m in mm.mobs:
			if m == null or not is_instance_valid(m) or m.is_dead() or bool(m.get("held")) or bool(m.get("far")):
				continue
			var f: Vector3 = m.feet()
			if f != Vector3.INF and box.grow(0.1).has_point(f + Vector3(0, 0.1, 0)) and m.get("pawn") != null:
				_shove(m.pawn, g)
				n += 1
	return n


static func _shove(pawn, g: Vector3) -> void:
	if pawn == null or not ("shove" in pawn):
		return
	var cur: Vector3 = pawn.shove
	pawn.shove = Vector3(g.x if absf(g.x) > absf(cur.x) else cur.x, maxf(g.y, cur.y), g.z if absf(g.z) > absf(cur.z) else cur.z)


## A hydraulic piston's pressure: the pipe nets at its sides but its front
## (its head's), and an intake or a pump right beside it there.
static func piston_pressure(w, c: Vector3i, f: int) -> int:
	if bool(w.devices[c].get("over", false)):
		return 0   # its budget is overloaded: it comes in (section 36)
	var front: Vector3i = SIDES[f] if f < 4 else Vector3i(0, 1, 0)
	var p := intake_beside(w, c, front)
	for s in SIDES:
		if s == front:
			continue
		for id in w.side_nets(c, s, true):
			p = maxi(p, int(w.nets[id].level))
	return p


## The pressure a part sits in: the highest of the pipe nets at its sides.
static func pressure_at(w, c: Vector3i) -> int:
	var p := 0
	for s in SIDES:
		for id in w.side_nets(c, s, true):
			p = maxi(p, int(w.nets[id].level))
	return p


# ---------------------------------------------------------------------------
# Looks

static func build(w, root: Node3D, k: String, _box: AABB) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var body := StaticBody3D.new()
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(stud, plate * COURSE, stud)
	shape.shape = bs
	shape.position = Vector3(0, plate * COURSE * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	var metal: StandardMaterial3D = w._mat(COL_BODY, 0.45)
	var water: StandardMaterial3D = w._mat(COL_WATER, 0.2)
	water.emission_enabled = true
	water.emission = COL_WATER
	water.emission_energy_multiplier = 0.0
	match k:
		"intake":
			# A grate box: a dark body, a grille on top that lets the water in.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.6, stud * 0.96), Vector3(0, plate * 1.3, 0), metal)
			for i in 3:
				w._add_box(root, Vector3(stud * 0.9, plate * 0.3, stud * 0.12),
						Vector3(0, plate * 2.75, (i - 1) * stud * 0.3), w._mat(Color(0.2, 0.22, 0.25), 0.5))
			var g: MeshInstance3D = w._add_box(root, Vector3(stud * 0.7, plate * 0.12, stud * 0.7), Vector3(0, plate * 2.62, 0), water)
			g.name = "Glow"
		"valve":
			# A pipe body with a wheel on top that turns a quarter open.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.2, stud * 0.96), Vector3(0, plate * 1.1, 0), metal)
			var g: MeshInstance3D = w._add_box(root, Vector3(stud * 1.0, plate * 0.5, stud * 0.3), Vector3(0, plate * 1.1, 0), water)
			g.name = "Glow"
			var pivot := Node3D.new()
			pivot.name = "Wheel"
			pivot.position = Vector3(0, plate * 2.2, 0)
			root.add_child(pivot)
			var red: StandardMaterial3D = w._mat(Color(0.75, 0.12, 0.1), 0.4)
			w._add_box(pivot, Vector3(stud * 0.12, plate * 0.6, stud * 0.12), Vector3(0, plate * 0.3, 0), red)
			w._add_box(pivot, Vector3(stud * 0.8, plate * 0.18, stud * 0.14), Vector3(0, plate * 0.65, 0), red)
		"pump":
			# A body, a motor drum on top that turns while it pumps, a window.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.0, stud * 0.96), Vector3(0, plate * 1.0, 0), metal)
			var g: MeshInstance3D = w._add_box(root, Vector3(stud * 1.0, plate * 0.4, stud * 0.5), Vector3(0, plate * 1.0, 0), water)
			g.name = "Glow"
			var drum := Node3D.new()
			drum.name = "Drum"
			drum.position = Vector3(0, plate * 2.0, 0)
			root.add_child(drum)
			w._add_box(drum, Vector3(stud * 0.7, plate * 0.9, stud * 0.7), Vector3(0, plate * 0.45, 0), w._mat(Color(0.55, 0.42, 0.22), 0.5))
			w._add_box(drum, Vector3(stud * 0.78, plate * 0.25, stud * 0.12), Vector3(0, plate * 0.95, 0), w._mat(Color(0.2, 0.2, 0.22), 0.5))
		"reel":
			# A drum on a stand; the hose (a thin dark box) hangs from the
			# front edge down to its end (show sets its length).
			w._add_box(root, Vector3(stud * 0.96, plate * 1.0, stud * 0.96), Vector3(0, plate * 0.5, 0), metal)
			var drum := Node3D.new()
			drum.name = "Turn"
			drum.position = Vector3(0, plate * 1.9, 0)
			root.add_child(drum)
			w._add_box(drum, Vector3(stud * 0.5, plate * 1.6, stud * 0.9), Vector3.ZERO, w._mat(Color(0.2, 0.22, 0.27), 0.5))
			var g: MeshInstance3D = w._add_box(drum, Vector3(stud * 0.52, plate * 0.4, stud * 0.92), Vector3.ZERO, water)
			g.name = "Glow"
			var hose: MeshInstance3D = w._add_box(root, Vector3(stud * 0.12, 1.0, stud * 0.12), Vector3.ZERO,
					w._mat(Color(0.12, 0.13, 0.15), 0.6))
			hose.name = "Hose"
			hose.visible = false
		"outlet", "jet":
			# A spout: a body facing its way (or up), a mouth in front that
			# glows blue while water goes out.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.4, stud * 0.96), Vector3(0, plate * 1.2, 0), metal)
			var turn := Node3D.new()
			turn.name = "Turn"
			turn.position = Vector3(0, plate * 1.5, 0)
			root.add_child(turn)
			var mouth := Vector3(stud * 0.2, plate * (1.2 if k == "jet" else 1.6), stud * (0.36 if k == "jet" else 0.6))
			var g: MeshInstance3D = w._add_box(turn, mouth, Vector3(stud * 0.5, 0, 0), water)
			g.name = "Glow"
			if k == "jet":
				w._add_box(turn, Vector3(stud * 0.3, plate * 0.5, stud * 0.5), Vector3(stud * 0.42, 0, 0),
						w._mat(Color(0.75, 0.6, 0.2), 0.35))   # a brass nozzle
		"psensor":
			# A gauge: a body with a dial face and a needle.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.9, stud * 0.96), Vector3(0, plate * 1.45, 0), metal)
			var g: MeshInstance3D = w._add_box(root, Vector3(stud * 0.62, plate * 0.1, stud * 0.62), Vector3(0, plate * 2.92, 0), water)
			g.name = "Glow"
			var pivot := Node3D.new()
			pivot.name = "Needle"
			pivot.position = Vector3(0, plate * 3.0, 0)
			root.add_child(pivot)
			w._add_box(pivot, Vector3(stud * 0.05, plate * 0.08, stud * 0.26), Vector3(0, 0, stud * 0.12),
					w._mat(Color(0.9, 0.9, 0.9), 0.4))


static func show(w, c: Vector3i, d: Dictionary, node: Node3D) -> void:
	var k := kind(d.item)
	var p := int(d.out)
	if k == "valve":
		p = pressure_at(w, c) if bool(d.on) else 0
		var wheel := node.get_node_or_null("Wheel") as Node3D
		if wheel != null:
			wheel.rotation = Vector3(0, PI * 0.5 if bool(d.on) else 0.0, 0)
	if k == "pump":
		var drum := node.get_node_or_null("Drum") as Node3D
		if drum != null:
			drum.rotation = Vector3(0, PI * 0.25 if p > 0 else 0.0, 0)
	if k == "reel":
		var drum := node.get_node_or_null("Turn") as Node3D
		if drum != null:
			drum.rotation = Vector3(0, [0.0, PI, -PI * 0.5, PI * 0.5][clampi(int(d.facing), 0, 3)], 0)
		var hose := node.get_node_or_null("Hose") as MeshInstance3D
		var e: Vector3i = d.get("end", Vector3i(WHOLE_X, 0, 0))
		if hose != null:
			hose.visible = e.x != WHOLE_X
			if hose.visible:
				# From the top of its drum, over the front edge, down to the
				# end course's bottom (node frame: the device's foot centre).
				var plate: float = w._plate
				var s: Vector3i = SIDES[clampi(int(d.facing), 0, 3)]
				var top := plate * 1.9
				var bottom := float(e.y * COURSE - c.y) * plate + plate * 0.3
				var x: float = float(s.x) * w._stud * 0.62
				var z: float = float(s.z) * w._stud * 0.62
				hose.scale = Vector3(1, maxf(top - bottom, 0.05), 1)
				hose.position = Vector3(x, (top + bottom) * 0.5, z)
	if k == "outlet" or k == "jet":
		var turn := node.get_node_or_null("Turn") as Node3D
		if turn != null:
			var f := int(d.facing)
			if f >= 4:
				turn.rotation = Vector3(0, 0, PI * 0.5)
				turn.position.y = w._plate * 2.4
			else:
				turn.rotation = Vector3(0, [0.0, PI, -PI * 0.5, PI * 0.5][f], 0)
	if k == "psensor":
		var needle := node.get_node_or_null("Needle") as Node3D
		if needle != null:
			needle.rotation = Vector3(0, -PI * 0.75 + PI * 1.5 * float(p) / LEVEL, 0)
	var g := node.get_node_or_null("Glow") as MeshInstance3D
	if g != null:
		w.set_glow(g, 3.0 * float(p) / LEVEL)


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match kind(d.item):
		"pipepiece":
			var names: Array[String] = []
			for o in openings(w, d):
				names.append(w.facing_name(SIDES.find(o)))
			out.append("open to %s (RMB turns it)" % ", ".join(names))
			out.append("pressure %d" % int(d.out))
		"intake":
			out.append("pressure %d (still %s over it, in bricks)" % [int(d.out),
					"lava" if int(d.get("fluid", 0)) == BrickFluid.LAVA else "water"])
		"valve":
			out.append("open" if bool(d.on) else "shut")
			out.append("power %d" % w.power_in(c))
			out.append("pressure %d" % pressure_at(w, c))
		"psensor":
			out.append("reads pressure %d" % int(d.out))
		"outlet", "jet":
			out.append("pressure %d" % int(d.out))
			out.append("%d tiles out" % int(d.get("moved", 0)))
			if kind(d.item) == "jet":
				out.append("pushed %d" % int(d.get("pushed", 0)))
		"reel":
			var e: Vector3i = d.get("end", Vector3i(WHOLE_X, 0, 0))
			if e.x == WHOLE_X:
				out.append("no room for its hose in front")
			else:
				out.append("hose %d courses down" % (floori(c.y / float(COURSE)) - e.y))
			out.append("pressure %d" % int(d.out))
		"pump":
			if not Kinetics.is_kinetic(d.item):
				out.append("powered" if bool(d.on) else "no power")
			out.append("still water touching it" if bool(d.get("wet", false)) else "no still water touching it")
			out.append("gives %d" % int(d.out))
	return out


# ---------------------------------------------------------------------------
# Pipe pieces (section 42.9)

## A plate, and a blue pipe from the middle out of each opening (seen facing
## +x: a straight +x and -x, an elbow +x and +z, a tee +x, +z and -z).
static func build_piece(w, root: Node3D, item: StringName, box: AABB, facing: int) -> void:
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
	var turn := Node3D.new()
	turn.name = "Turn"
	turn.rotation.y = WiringTraps._yaw(facing)
	root.add_child(turn)
	w._add_box(turn, Vector3(stud * 0.97, plate * 0.6, stud * 0.97), Vector3(0, plate * 0.3, 0), w._mat(Color(0.35, 0.36, 0.38), 0.6))
	var blue: StandardMaterial3D = w._mat(Color(0.2, 0.42, 0.75), 0.35)
	var outs: Array = [Vector3(1, 0, 0)]
	match item:
		&"pipe_straight":
			outs.append(Vector3(-1, 0, 0))
		&"pipe_elbow":
			outs.append(Vector3(0, 0, 1))
		&"pipe_tee":
			outs.append_array([Vector3(0, 0, 1), Vector3(0, 0, -1)])
	for o: Vector3 in outs:
		var size := Vector3(stud * 0.5 if o.x != 0 else stud * 0.3, plate * 1.0, stud * 0.5 if o.z != 0 else stud * 0.3)
		w._add_box(turn, size, Vector3(o.x * stud * 0.25, plate * 1.1, o.z * stud * 0.25), blue)
	var joint: MeshInstance3D = w._add_box(turn, Vector3(stud * 0.36, plate * 1.2, stud * 0.36), Vector3(0, plate * 1.1, 0),
			w._mat(Color(0.3, 0.55, 0.9), 0.3))
	joint.name = "Glow"


static func show_piece(w, d: Dictionary, node: Node3D) -> void:
	var turn := node.get_node_or_null("Turn") as Node3D
	if turn != null:
		turn.rotation.y = WiringTraps._yaw(int(d.facing))
	var g := node.get_node_or_null("Turn/Glow") as MeshInstance3D
	if g != null:
		w.set_glow(g, 2.0 * int(d.out) / float(LEVEL))
