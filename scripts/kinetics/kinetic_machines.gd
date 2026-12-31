class_name KineticMachines
extends RefCounted
## KINETICS K2 (Docs/MineKinetics.md 8): the water wheel and what a turn
## drives. Kinetics solves the speeds and the stress; this file is what each
## machine does with its speed, once a wiring tick (Kinetics.evaluate). Never
## names MineWiring: `w` is the wiring, untyped.
##
##   wheel   a source: the water on the four cells round it (above, below,
##           and the two across its axis; BrickFluid.flow_at) pushes its
##           paddles: torque = r x v about the axis, WHEEL_K rpm a m/s, up to
##           WHEEL_MAX. Water falling past one side: 16 rpm; a stream under
##           it: 10. Only on a level axis.
##   fan     blows along its axis, the way it turns (+rpm: toward +axis),
##           out to a column up to RANGE studs (stopped by ground or a part):
##           pawns pushed (Pawn.air_push; up it is a lift), drops thrown.
##   mill    a millstone: 9 slots (RMB). Grinds what its table says
##           (`data/processing/*.json`, "milling"), its time at 32 rpm, faster
##           as it turns faster; what it makes goes back into its slots.
##           Drops landing on its top go in, if it grinds them.
##   press   the same, "pressing".
##   drill   bites the brick in front as the breaker does (WiringBore.dig),
##           one every DRILL_S at 32 rpm.
##   saw     the same, only wood and leaves, every SAW_S.
##
## K3 (Docs/MineKinetics.md 9):
##   belt     drops on it ride along at its top's speed; one reaching a
##            millstone or press at its end goes into its slots.
##   windmill a source while nothing stands where its sails sweep: WIND_RPM,
##            more the higher it stands over the sea (`wind_rpm_at`: +8 rpm
##            every WIND_STEP_M, 32 at most; K5, MineKinetics.md 11)
##            (SAIL studs round its axle, level only).
##   bearing  each quarter turn of its shaft turns the bricks clutched on its
##            top a quarter (WiringTurns' group and the mover), one move at a
##            time.
##   pulley   each half turn winds the brick its rope hooks (WiringWinch's
##            hook and group) a course up (+rpm) or lets it a course down,
##            ROPE courses of rope.
##   pump     WiringPipes' pump, a level of pressure for every PUMP_RPM.

const MACHINES := ["fan", "mill", "press", "drill", "saw", "belt", "bearing", "pulley"]
const SLOTS := 9
const TICK := 0.1
## The speed a machine's times are given at.
const BASE_RPM := 32.0
const WHEEL_K := 8.0
const WHEEL_MAX := 32.0
## Fan: a stud of column for every RANGE_RPM rpm, at least 2, at most RANGE.
const RANGE := 16
const RANGE_RPM := 8.0
## Fan push, m/s at BASE_RPM (scaled by the speed, at most PUSH_MAX).
const PUSH := 2.0
const PUSH_MAX := 6.0
const DRILL_S := 1.0
const SAW_S := 0.5
const WIND_RPM := 16.0
const WIND_STEP_M := 16.0
const WIND_MAX := 32.0
## A windmill's sails, studs from its axle.
const SAIL := 2
## A rope pulley: courses a turn; its rope's length (courses).
const PULLEY_COURSES := 2.0
const ROPE := 16
const PUMP_RPM := 8.0
## MineWiring's PUSHES_PER_TICK (kept in step by hand).
const PUSHES_PER_TICK := 4
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]

## Probes: the water's push at a point (terrain frame) instead of BrickFluid.
static var flow_fn := Callable()
## Probes: the pawns a fan may push, [[pawn, feet]], instead of WiringFloor.pawns.
static var pawns_fn := Callable()

static var _tables := {}
static var _loaded := false


# --- the recipe tables ---------------------------------------------------------------

## {"milling": [...], "pressing": [...]}: each {name, input, take, output,
## count, time}, read from every pack's `data/processing/*.json` (a later
## pack's recipe for the same input replaces the earlier, Smelting's way).
static func load_all(force := false) -> void:
	if _loaded and not force:
		return
	_loaded = true
	_tables = {"milling": [], "pressing": []}
	ItemCatalog.load_all()
	for path in ContentPacks.files("data/processing"):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not (parsed is Dictionary):
			push_warning("[kinetics] %s: not a table" % path)
			continue
		for t in _tables:
			for raw in parsed.get(t, []):
				var r := Smelting.parse(raw)
				if r.is_empty():
					push_warning("[kinetics] %s: a recipe not understood: %s" % [path, raw])
					continue
				_tables[t] = (_tables[t] as Array).filter(func(o: Dictionary) -> bool: return o.input != r.input)
				_tables[t].append(r)


static func recipes(table: String) -> Array:
	load_all()
	return _tables.get(table, [])


static func table_of(k: String) -> String:
	return "milling" if k == "mill" else "pressing"


static func recipe_of(table: String, id: StringName) -> Dictionary:
	for r in recipes(table):
		if r.input == id:
			return r
	return {}


# --- placing, taking, RMB ----------------------------------------------------------------

static func has_slots(k: String) -> bool:
	return k == "mill" or k == "press"


static func on_place(_w, _c: Vector3i, d: Dictionary) -> void:
	if has_slots(Kinetics.kind(d.item)) and not d.has("slots"):
		d["slots"] = Inventory._empty(SLOTS)


static func on_remove(w, c: Vector3i, d: Dictionary) -> void:
	if not d.has("slots"):
		return
	var at: Vector3 = w.device_box(c).get_center()
	for s in d.slots:
		if s != null and w.drops != null:
			w.drops.spawn(s, at, Vector3(randf_range(-1.0, 1.0), 2.5, randf_range(-1.0, 1.0)))
	if w.host != null and w.host.has_method("close_wire_slots"):
		w.host.close_wire_slots(WiringTraps.slot_key(c))


static func open_slots(w, c: Vector3i, d: Dictionary) -> bool:
	on_place(w, c, d)
	if w.host != null and w.host.has_method("open_wire_slots"):
		w.host.open_wire_slots(c, d.slots, str(ItemCatalog.get_def(d.item).get("name", "Machine")))
	d["opened"] = int(d.get("opened", 0)) + 1
	return true


# --- the water wheel -----------------------------------------------------------------

static func flow(w, p: Vector3) -> Vector3:
	if flow_fn.is_valid():
		return flow_fn.call(p)
	if w.host == null:
		return Vector3.ZERO
	return BrickFluid.flow_at(p)


## The speed the water round it gives a wheel (signed about its axis), in
## whole rpm (so a ripple in the flow is no new solve).
static func wheel_rpm(w, c: Vector3i, d: Dictionary) -> float:
	var ax := Kinetics.axis_of(d)
	if ax == 1:
		return 0.0
	var a := Vector3(1, 0, 0) if ax == 0 else Vector3(0, 0, 1)
	var across := Vector3i(0, 0, 1) if ax == 0 else Vector3i(1, 0, 0)
	var mid: Vector3 = w.device_box(c).get_center()
	var stud: float = w._stud
	var course: float = w._plate * 3.0
	var torque := 0.0
	for r in [Vector3(0, 1, 0), Vector3(0, -1, 0), Vector3(across), -Vector3(across)]:
		var p: Vector3 = mid + Vector3(r.x * stud, r.y * course, r.z * stud)
		torque += (r as Vector3).cross(flow(w, p)).dot(a)
	return clampf(roundf(torque * WHEEL_K), -WHEEL_MAX, WHEEL_MAX)


# --- the windmill, the pump ---------------------------------------------------------------

## The cells a windmill's sails sweep, in the stud in front of it (it stands
## on a tower; its shaft goes out of its back): that stud, SAIL studs across,
## and as many courses up and down as reach that far.
static func sweep(w, c: Vector3i, d: Dictionary) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var ax := Kinetics.axis_of(d)
	if ax == 1:
		return out
	var across := Vector3i(0, 0, 1) if ax == 0 else Vector3i(1, 0, 0)
	var nb := ceili(float(SAIL) * float(w._stud) / (float(w._plate) * 3.0))
	for a in range(-SAIL, SAIL + 1):
		for b in range(-nb, nb + 1):
			var base: Vector3i = Kinetics.front_of(c, d) + across * a + Vector3i(0, 3 * b, 0)
			for y in 3:
				out.append(base + Vector3i(0, y, 0))
	return out


## WIND_RPM while the sweep is clear (no ground, no other part), else 0.
## With bricks on its front (K6) those are its sails: their own sweep.
static func windmill_rpm(w, c: Vector3i, d: Dictionary) -> float:
	var bs: Dictionary = KineticSwing.sails(w, c, d)
	if bs.has("stall") or not (bs.get("cells", []) as Array).is_empty():
		var why: String = ("its sails of bricks: %s" % bs.stall) if bs.has("stall") \
				else KineticSwing.sweep_blocked(w, c, d, bs.cells)
		d["blocked"] = why
		return 0.0 if why != "" else wind_rpm_at(w, c)
	var cells := sweep(w, c, d)
	if cells.is_empty():
		d["blocked"] = "lay it on its side: sails turn on a level axle"
		return 0.0
	for k in cells:
		var o = w._device_at(k)
		if w._solid(k) or (o != null and o != c):
			d["blocked"] = "the sails are blocked at %s" % str(k)
			return 0.0
	d["blocked"] = ""
	return wind_rpm_at(w, c)


## The wind's speed for a windmill at cell `c`: WIND_RPM at the sea and up to
## WIND_STEP_M over it, 8 rpm more each WIND_STEP_M higher (its middle's
## height, metres), WIND_MAX at most.
static func wind_rpm_at(w, c: Vector3i) -> float:
	var above: float = (c.y + 1.5) * float(w._plate) - BrickFluid.get_sea_level()
	return clampf(WIND_RPM + 8.0 * floorf(maxf(above, 0.0) / WIND_STEP_M), WIND_RPM, WIND_MAX)


## A mechanical pump's pressure while turning: a level a PUMP_RPM, 15 at most.
static func pump_level(d: Dictionary) -> int:
	var r := absf(Kinetics.rpm_of(d))
	if r < Kinetics.EPS or Kinetics.stopped(d):
		return 0
	return clampi(ceili(r / PUMP_RPM), 1, 15)


static func is_bearing(item: StringName) -> bool:
	return item == &"mechanical_bearing"


# --- the tick --------------------------------------------------------------------------

## Each turning machine does its work (Kinetics.evaluate, after the solve).
static func tick(w, cells: Array) -> void:
	var pushed := {}
	for c in cells:
		if not w.devices.has(c):
			continue
		var d: Dictionary = w.devices[c]
		var rpm := Kinetics.rpm_of(d)
		var k := Kinetics.kind(d.item)
		if absf(rpm) < Kinetics.EPS or Kinetics.stopped(d):
			if k != "fan":
				_absorb(w, c, d, k)
			d["acc"] = 0.0
			continue
		match k:
			"fan":
				_blow(w, c, d, rpm, pushed)
			"mill", "press":
				_absorb(w, c, d, k)
				_work(w, c, d, k, rpm)
			"drill", "saw":
				_bite(w, c, d, k, rpm)
			"belt":
				_belt(w, c, d)
			"bearing":
				# Quarters of the shaft's turn (+rpm: anticlockwise from above).
				d["acc"] = clampf(float(d.get("acc", 0.0)) + rpm * TICK / 60.0 * 4.0, -1.99, 1.99)
			"pulley":
				d["acc"] = clampf(float(d.get("acc", 0.0)) + rpm * TICK / 60.0 * PULLEY_COURSES, -1.99, 1.99)
	_push_pawns(w, pushed)


## How far a turn of `rpm` gets a machine this tick, in seconds of work at BASE_RPM.
static func _gain(rpm: float) -> float:
	return TICK * absf(rpm) / BASE_RPM


# The fan

## The fan's column: {box (terrain frame), push (m/s), n (studs or courses)}.
static func column(w, c: Vector3i, d: Dictionary, rpm: float) -> Dictionary:
	var ax := Kinetics.axis_of(d)
	var sgn := 1 if rpm > 0.0 else -1
	var step: Vector3i = Kinetics.STEP[ax] * sgn
	var reach := clampi(int(absf(rpm) / RANGE_RPM), 2, RANGE)
	var n := 0
	var box := AABB()
	for i in range(1, reach + 1):
		var k: Vector3i = c + step * i
		var blocked := false
		for y in 3:
			var q := Vector3i(k.x, k.y + y, k.z)
			if w._solid(q) or w._device_at(q) != null:
				blocked = true
				break
		if blocked:
			break
		var cb := AABB(Vector3(k.x * w._stud, k.y * w._plate, k.z * w._stud), Vector3(w._stud, w._plate * 3.0, w._stud))
		box = cb if n == 0 else box.merge(cb)
		n += 1
	var dir := Vector3(Kinetics.STEP[ax]).normalized() * float(sgn)
	var speed := minf(PUSH * absf(rpm) / BASE_RPM, PUSH_MAX)
	return {"box": box, "push": dir * speed, "n": n}


static func _blow(w, c: Vector3i, d: Dictionary, rpm: float, pushed: Dictionary) -> void:
	var col := column(w, c, d, rpm)
	d["reach"] = int(col.n)
	if int(col.n) == 0:
		return
	var box: AABB = col.box
	var push: Vector3 = col.push
	for e in _pawns(w):
		var feet: Vector3 = e[1]
		var body := AABB(feet - Vector3(0.25, 0.0, 0.25), Vector3(0.5, 1.7, 0.5))
		if body.intersects(box):
			var id: int = e[0].get_instance_id()
			pushed[id] = [e[0], (pushed[id][1] if pushed.has(id) else Vector3.ZERO) + push]
	if w.drops != null:
		for dr in w.drops.drops:
			if not box.grow(0.05).has_point(dr.pos):
				continue
			var v: Vector3 = dr.vel
			var ahead: Vector3 = dr.pos + Vector3(push.x, 0.0, push.z) * TICK
			if not w._solid(Vector3i(floori(ahead.x / w._stud), floori(ahead.y / w._plate), floori(ahead.z / w._stud))):
				v.x = push.x
				v.z = push.z
			if push.y > 0.0:
				v.y = maxf(v.y, push.y)
			dr.vel = v
			dr.rest = false


static func _pawns(w) -> Array:
	if pawns_fn.is_valid():
		return pawns_fn.call()
	if w.host == null:
		return []
	return WiringFloor.pawns(w)


## Every pawn in a fan's column pushed (Pawn.air_push, the world frame);
## those that left it set still (only those this set: `kin_blown`).
static func _push_pawns(w, pushed: Dictionary) -> void:
	var was: Dictionary = w.get_meta("kin_blown", {})
	var now := {}
	var basis: Basis = w.global_transform.basis if w.is_inside_tree() else Basis.IDENTITY
	for id in pushed:
		var p = pushed[id][0]
		if is_instance_valid(p) and "air_push" in p:
			p.air_push = basis * Vector3(pushed[id][1])
			now[id] = p
	for id in was:
		if not now.has(id) and is_instance_valid(was[id]):
			was[id].air_push = Vector3.ZERO
	w.set_meta("kin_blown", now)


# The millstone and the press

## Drops lying on its top go into its slots, if it works them.
static func _absorb(w, c: Vector3i, d: Dictionary, k: String) -> void:
	if not has_slots(k) or w.drops == null or not d.has("slots"):
		return
	var box: AABB = w.device_box(c)
	var top := AABB(Vector3(box.position.x - 0.05, box.end.y - 0.1, box.position.z - 0.05),
			Vector3(box.size.x + 0.1, 0.8, box.size.z + 0.1))
	var took := false
	var i := 0
	while i < w.drops.drops.size():
		var dr: Dictionary = w.drops.drops[i]
		var s: ItemStack = dr.stack
		if top.has_point(dr.pos) and not recipe_of(table_of(k), s.id).is_empty():
			var left := put(d.slots, s.id, s.count)
			if left < s.count:
				took = true
				if left <= 0:
					w.drops._remove(i)
					continue
				s.count = left
		i += 1
	if took and w.host != null and w.host.has_method("world_items_changed"):
		w.host.world_items_changed()


## `n` of item `id` into `slots`: onto stacks of it first, then empty slots.
## What did not fit.
static func put(slots: Array, id: StringName, n: int) -> int:
	var cap := ItemCatalog.max_stack(id)
	for i in slots.size():
		var s: ItemStack = slots[i]
		if n > 0 and s != null and s.id == id and s.count < cap:
			var m := mini(n, cap - s.count)
			s.count += m
			n -= m
	for i in slots.size():
		if n > 0 and slots[i] == null:
			var m := mini(n, cap)
			slots[i] = ItemStack.make(id, m)
			n -= m
	return n


## Room for `n` of `id` in `slots`.
static func room(slots: Array, id: StringName) -> int:
	var cap := ItemCatalog.max_stack(id)
	var r := 0
	for s in slots:
		if s == null:
			r += cap
		elif (s as ItemStack).id == id:
			r += maxi(cap - (s as ItemStack).count, 0)
	return r


## The first slot it can work ([slot, recipe]), or [].
static func next_job(d: Dictionary, k: String) -> Array:
	for i in (d.slots as Array).size():
		var s: ItemStack = d.slots[i]
		if s == null or s.is_empty():
			continue
		var r := recipe_of(table_of(k), s.id)
		if not r.is_empty() and s.count >= int(r.take):
			return [i, r]
	return []


static func _work(w, _c: Vector3i, d: Dictionary, k: String, rpm: float) -> void:
	if not d.has("slots"):
		return
	var job := next_job(d, k)
	if job.is_empty():
		d["work"] = 0.0
		d["last"] = "nothing to %s" % ("grind" if k == "mill" else "press")
		return
	var r: Dictionary = job[1]
	d["job"] = String(r.output)
	d["work"] = float(d.get("work", 0.0)) + _gain(rpm)
	if float(d.work) < float(r.time):
		return
	if room(d.slots, r.output) < int(r.count):
		d["work"] = float(r.time)
		d["last"] = "full: take what it made (RMB)"
		return
	var s: ItemStack = d.slots[job[0]]
	s.count -= int(r.take)
	if s.count <= 0:
		d.slots[job[0]] = null
	put(d.slots, r.output, int(r.count))
	d["work"] = 0.0
	d["made"] = int(d.get("made", 0)) + 1
	d["last"] = "made %s x%d" % [String(r.output), int(r.count)]
	if w.host != null and w.host.has_method("world_items_changed"):
		w.host.world_items_changed()


# The drill and the saw

static func _bite(w, c: Vector3i, d: Dictionary, k: String, rpm: float) -> void:
	d["work"] = float(d.get("work", 0.0)) + _gain(rpm)
	if float(d.work) < (DRILL_S if k == "drill" else SAW_S):
		return
	d["work"] = 0.0
	var at = WiringBore.bite(w, c, d, 0)
	if at == null:
		d["last"] = "nothing in front"
		return
	if k == "saw" and not cuts(w, at):
		d["last"] = "a saw cuts only wood and leaves"
		return
	if not w._moves.is_empty():
		return
	w.trap_edits.append(["bore", c])


## Wood or leaves at plate cell `k` (what a saw cuts).
static func cuts(w, k: Vector3i) -> bool:
	var id := ItemCatalog.block_item(int(w.solid_fn.call(k.x, k.y, k.z)))
	if id == &"":
		return false
	var tags: Array = ItemCatalog.get_def(id).get("tags", [])
	return tags.has("wood") or tags.has("leaves")


## The queued bite (WiringTraps.flush through WiringBore.act).
static func act(w, c: Vector3i, d: Dictionary) -> void:
	var k := Kinetics.kind(d.item)
	if k == "drill":
		WiringBore.dig(w, c, d)
	elif k == "saw":
		var at = WiringBore.bite(w, c, d, 0)
		if at != null and cuts(w, at):
			d["last"] = WiringBore._break(w, at, d)


# The belt

## Drops on a belt ride at its top's speed; one that would ride into a
## millstone or press it works goes into its slots.
static func _belt(w, c: Vector3i, d: Dictionary) -> void:
	if w.drops == null:
		return
	var box: AABB = w.device_box(c)
	var v: Vector3 = Kinetics.motion_at(w, c, box.get_center())[0]
	if v.length() < 1e-4:
		return
	var on := AABB(box.position - Vector3(0.02, 0.02, 0.02), box.size + Vector3(0.04, 0.6, 0.04))
	var rise := Kinetics.belt_rise(d.item, int(d.facing))
	var ends := Kinetics.belt_ends(c, d.item, int(d.facing))
	var run_x := Kinetics.axis_of(d) == 2   # its axis across the way it runs
	var step := Vector3i(signi(roundi(signf(v.x))), 0, signi(roundi(signf(v.z))))
	var into = w._device_at(c + step + Vector3i(0, maxi(signi(roundi(signf(v.y))), 0), 0))
	var feed: Dictionary = {}
	if into != null and w.devices.has(into) and has_slots(Kinetics.kind(w.devices[into].item)):
		feed = w.devices[into]
		on_place(w, into, feed)
	# A chest (or a backpack put down) at its end takes anything (K5): not a
	# locked one, not a furnace (its slots mean fuel and ore).
	var ch = w._chests() if feed.is_empty() else null
	var took := false
	var i := 0
	while i < w.drops.drops.size():
		var dr: Dictionary = w.drops.drops[i]
		var p: Vector3 = dr.pos
		if not on.has_point(p):
			i += 1
			continue
		var ahead: Vector3 = p + v * TICK
		if not feed.is_empty() and (w.device_box(into) as AABB).grow(0.05).has_point(Vector3(ahead.x, (w.device_box(into) as AABB).get_center().y, ahead.z)):
			var s: ItemStack = dr.stack
			if not recipe_of(table_of(Kinetics.kind(feed.item)), s.id).is_empty():
				var left := put(feed.slots, s.id, s.count)
				if left < s.count:
					took = true
					d["fed"] = int(d.get("fed", 0)) + s.count - left
					if left <= 0:
						w.drops._remove(i)
						continue
					s.count = left
			i += 1
			continue
		if ch != null:
			var key: String = ch.at_point(ahead)
			if key != "" and MineChests.is_container(ch.item_of(key)) and not ch.locked(key):
				var cs: ItemStack = dr.stack
				var cleft := put(ch.slots_of(key), cs.id, cs.count)
				if cleft < cs.count:
					took = true
					d["fed"] = int(d.get("fed", 0)) + cs.count - cleft
					ch._changed()
					if cleft <= 0:
						w.drops._remove(i)
						continue
					cs.count = cleft
				i += 1
				continue
		if rise != 0:
			# Up (or down) a sloped belt (K6): on its top, held there while on
			# it; off its end it falls (onto the next belt, or the ground).
			var u: float = ((ahead.x - box.position.x) if run_x else (ahead.z - box.position.z)) / float(w._stud)
			if u >= 0.0 and u <= 1.0:
				ahead.y = (float(ends.x) + float(ends.y - ends.x) * u) * float(w._plate)
		if not w._solid(Vector3i(floori(ahead.x / w._stud), floori((ahead.y + 0.02) / w._plate), floori(ahead.z / w._stud))):
			var u2: float = ((ahead.x - box.position.x) if run_x else (ahead.z - box.position.z)) / float(w._stud)
			dr.pos = ahead
			dr.rest = rise != 0 and u2 >= 0.0 and u2 <= 1.0
		i += 1
	if took and w.host != null and w.host.has_method("world_items_changed"):
		w.host.world_items_changed()


# The bearing and the rope pulley (MineWiring._evaluate, after the winches)

## Each bearing turns its bricks a quarter, and each pulley winds a course,
## for every whole quarter (course) its shaft has turned; one move at a time,
## a stall kept and tried again.
static func movers(w) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c):
			continue
		var d: Dictionary = w.devices[c]
		var k := Kinetics.kind(d.item)
		if k != "bearing" and k != "pulley":
			continue
		var acc := float(d.get("acc", 0.0))
		if absf(acc) < 1.0 or not w._moves.is_empty() or w._pushes >= PUSHES_PER_TICK:
			continue
		var sgn := 1 if acc > 0.0 else -1
		if k == "bearing":
			var t := -sgn   # + anticlockwise from above is a turn left
			var g: Dictionary = WiringTurns.group(w, c, t)
			if g.has("stall"):
				d["stall"] = str(g.stall)
				continue
			d["stall"] = ""
			if not (g.bricks as Array).is_empty():
				w._move(g, Vector3i.ZERO, t, WiringTurns.pivot(w, c))
				d["turns"] = posmod(int(d.get("turns", 0)) + t, 4)
		else:
			var g := pulley_group(w, c, sgn)
			if g.has("stall"):
				d["stall"] = str(g.stall)
				continue
			d["stall"] = ""
			w._move(g, Vector3i(0, 3 * sgn, 0))
			d["moved"] = int(d.get("moved", 0)) + sgn
		if w.devices.has(c):
			d["acc"] = acc - float(sgn)


## What a course of `dir` (+1 up) moves for the pulley at `c`: WiringWinch's
## group, or {"stall": why}.
static func pulley_group(w, c: Vector3i, dir: int) -> Dictionary:
	var h: Dictionary = WiringWinch.hook(w, c)
	if h.is_empty() or (h.brick as Dictionary).is_empty():
		return {"stall": "nothing hooked"}
	if dir < 0 and int(h.brick.course) - 1 < floori(c.y / 3.0) - ROPE:
		return {"stall": "the rope's end"}
	var g: Dictionary = WiringWinch.group(w, c, dir)
	if g.is_empty():
		return {"stall": "nothing hooked"}
	return g


## What hangs on a rope pulley is held up (the collapse leaves it).
static func held_cells(w, out: Dictionary) -> void:
	for c in w.devices:
		if Kinetics.kind(w.devices[c].item) != "pulley":
			continue
		var h: Dictionary = WiringWinch.hook(w, c)
		if h.is_empty() or (h.brick as Dictionary).is_empty():
			continue
		for b in WiringWinch.clutched(w, h.brick):
			for col: Vector2i in b.cols:
				out[Vector3i(col.x, int(b.course) * 3, col.y)] = true


# --- the readout -----------------------------------------------------------------------

## A kind's item (the look needs the item to know a part's axis).
static func item_of(k: String) -> StringName:
	for it in Kinetics.KINDS:
		if Kinetics.KINDS[it] == k:
			return it
	return &""


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var k := Kinetics.kind(d.item)
	match k:
		"wheel":
			if Kinetics.axis_of(d) == 1:
				out.append("lay it on its side: water turns a wheel on a level axis")
			else:
				out.append("the water round it gives %d rpm" % roundi(absf(float(d.get("flow_rpm", 0.0)))))
		"fan":
			out.append("blows %d studs the way it turns (a gearshift turns it round)" % int(d.get("reach", 0)))
		"mill", "press":
			var n := 0
			for s in d.get("slots", []):
				if s != null:
					n += (s as ItemStack).count
			out.append("%d items (RMB; or drop them on its top)" % n)
			var job := next_job(d, k) if d.has("slots") else []
			if not job.is_empty():
				out.append("%s: %d%%" % [String(job[1].output), roundi(100.0 * float(d.get("work", 0.0)) / float(job[1].time))])
		"drill":
			out.append("breaks the brick in front, one a second at 32 rpm")
		"saw":
			out.append("cuts wood and leaves in front, two a second at 32 rpm")
		"belt":
			out.append("carries what stands or lies on it; feeds a millstone or press at its end")
			if int(d.get("fed", 0)) > 0:
				out.append("fed %d" % int(d.fed))
		"windmill":
			if str(d.get("blocked", "")) != "":
				out.append(str(d.blocked))
			else:
				out.append("the wind turns it at %d rpm here; higher over the sea, faster (shift + RMB: the other way)" % int(wind_rpm_at(w, c)))
			if float(d.get("sail_su", 0.0)) > 0.0:
				out.append("sails of bricks: %d studs of sail" % roundi(float(d.sail_su) / KineticSwing.SAIL_SU))
		"hinge":
			out.append("turns the bricks on its front with its shaft, a quarter turn at most either way; laid again at 0")
			out.append("at %d degrees%s" % [roundi(rad_to_deg(float(d.get("ang", 0.0)))), " (off the grid)" if d.has("swing") else ""])
			if str(d.get("stall", "")) != "":
				out.append("stalled: %s" % d.stall)
		"bearing":
			out.append("turns the bricks on its top a quarter for each quarter turn")
			if Kinetics.axis_of(d) == 1 and str(d.get("stall", "")) != "":
				out.append("stalled: %s" % d.stall)
		"pulley":
			var h: Dictionary = WiringWinch.hook(w, c)
			if h.is_empty():
				out.append("no room for its rope in front")
			elif (h.brick as Dictionary).is_empty():
				out.append("its rope rests on the ground: nothing to lift")
			else:
				out.append("hooked %d bricks: + winds up, - lets down" % mini(WiringWinch.clutched(w, h.brick).size(), WiringWinch.WINCH_LIMIT + 1))
			if str(d.get("stall", "")) != "" and str(d.stall) != "nothing hooked":
				out.append("stalled: %s" % d.stall)
		"pump":
			out.append("a level of pressure a %d rpm turned, 15 at most" % int(PUMP_RPM))
	if d.has("last") and MACHINES.has(k):
		out.append(str(d.last))
	return out


# --- the look ----------------------------------------------------------------------------

## The still case on the cell and the turning pieces (into `parts`, the axis's
## frame: +Y along the axis), and the colliders.
static func build(w, root: Node3D, k: String, box: AABB, facing: int, axis: Node3D, body: StaticBody3D,
		parts: Dictionary, length: float) -> void:
	var stud: float = w._stud
	var still := Node3D.new()
	still.name = "Still"
	still.transform = axis.transform
	root.add_child(still)
	var case_mat = w._mat(Kinetics.COL_CASE, 0.6)
	var iron := Kinetics.COL_IRON
	# The machine's front along its axis: + for +x, +z and up, - for -x, -z.
	var fs := 1.0 if facing % 2 == 0 or facing == Kinetics.FACE_UP else -1.0
	match k:
		"wheel":
			Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(stud * 0.12, length), Transform3D.IDENTITY)
			Kinetics.add_part(parts, Kinetics.COL_WOOD, Kinetics._cyl_mesh(stud * 0.75, length * 0.5, 16), Transform3D.IDENTITY)
			var pm := Kinetics._box_mesh(Vector3(stud * 0.6, length * 0.62, stud * 0.08))
			for i in 8:
				var a := TAU * i / 8.0
				Kinetics.add_part(parts, Kinetics.COL_WOOD.darkened(0.2), pm,
						Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * stud * 0.95, 0, sin(a) * stud * 0.95)))
			Kinetics._cyl_shape(body, stud * 0.5, length, axis.position, axis.basis)
		"fan":
			for sx in [-1.0, 1.0]:
				w._add_box(still, Vector3(stud * 0.08, length * 0.96, stud * 0.94), Vector3(sx * stud * 0.44, 0, 0), case_mat)
				w._add_box(still, Vector3(stud * 0.94, length * 0.96, stud * 0.08), Vector3(0, 0, sx * stud * 0.44), case_mat)
			Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(stud * 0.1, length * 0.4), Transform3D.IDENTITY)
			var bm := Kinetics._box_mesh(Vector3(stud * 0.36, length * 0.06, stud * 0.16))
			for i in 4:
				var a := TAU * i / 4.0
				Kinetics.add_part(parts, Color(0.75, 0.75, 0.78), bm,
						Transform3D(Basis(Vector3.UP, -a) * Basis(Vector3.RIGHT, 0.4), Vector3(cos(a) * stud * 0.22, 0, sin(a) * stud * 0.22)))
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"mill":
			w._add_box(still, Vector3(stud * 0.94, length * 0.45, stud * 0.94), Vector3(0, -length * 0.26, 0),
					w._mat(Color(0.5, 0.49, 0.47), 0.8))
			Kinetics.add_part(parts, Color(0.62, 0.6, 0.57), Kinetics._cyl_mesh(stud * 0.45, length * 0.45, 16),
					Transform3D(Basis.IDENTITY, Vector3(0, length * 0.24, 0)))
			Kinetics.add_part(parts, iron, Kinetics._box_mesh(Vector3(stud * 0.5, length * 0.08, stud * 0.08)),
					Transform3D(Basis.IDENTITY, Vector3(0, length * 0.48, 0)))
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"press":
			w._add_box(still, Vector3(stud * 0.94, length * 0.3, stud * 0.94), Vector3(0, -fs * length * 0.34, 0), case_mat)
			for sx in [-1.0, 1.0]:
				w._add_box(still, Vector3(stud * 0.1, length * 0.9, stud * 0.1), Vector3(sx * stud * 0.4, 0, sx * stud * 0.4), case_mat)
			Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(stud * 0.12, length * 0.6), Transform3D.IDENTITY)
			Kinetics.add_part(parts, Kinetics.COL_BRASS, Kinetics._cyl_mesh(stud * 0.36, length * 0.18, 8),
					Transform3D(Basis.IDENTITY, Vector3(0, fs * length * 0.3, 0)))
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"belt":
			# A dark band (still) and a roller at each end (turning).
			var run := Vector3(0, 0, 1) if Kinetics.axis_for(item_of(k), facing) == 0 else Vector3(1, 0, 0)
			var vert := Vector3(1, 0, 0) if run.z != 0.0 else Vector3(0, 0, 1)
			var plate: float = w._plate
			# A sloped belt (K6, two plates tall) is the same band tilted
			# about its axis (Kinetics.axis_basis), a little longer.
			var slope := box.size.y > plate * 1.5
			var cosa := cos(Kinetics.slope_angle()) if slope else 1.0
			w._add_box(still, run * stud * 0.98 / cosa + Vector3(0, stud * 0.9, 0) + vert * plate * 0.7, Vector3.ZERO,
					w._mat(Color(0.2, 0.19, 0.19), 0.9))
			for e in [-1.0, 1.0]:
				Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(plate * 0.42, stud * 0.94, 10),
						Transform3D(Basis.IDENTITY, run * e * stud * 0.38 / cosa))
				Kinetics.add_part(parts, Color(0.3, 0.3, 0.32), Kinetics._box_mesh(Vector3(plate * 0.86, stud * 0.1, plate * 0.12) if run.z == 0.0 else Vector3(plate * 0.12, stud * 0.1, plate * 0.86)),
						Transform3D(Basis.IDENTITY, run * e * stud * 0.38 / cosa))
			if slope:
				# A ramp to walk up: a tilted slab whose top runs from a plate up
				# at its low end to two at its high end.
				var up := Vector3(Kinetics.SIDES[clampi(facing, 0, 3)])
				var tilt := Basis(up.cross(Vector3.UP).normalized(), Kinetics.slope_angle())
				var size := Vector3(stud, plate * 0.6, stud / cosa) if up.x == 0.0 else Vector3(stud / cosa, plate * 0.6, stud)
				var cs := CollisionShape3D.new()
				var bs := BoxShape3D.new()
				bs.size = size
				cs.shape = bs
				cs.basis = tilt
				cs.position = Vector3(0, plate * 1.5 - plate * 0.3 / cosa, 0)
				body.add_child(cs)
				# The middle of the band at the middle of the slope.
				axis.position.y = plate * 1.5 - plate * 0.35 / cosa
				still.position.y = axis.position.y
			else:
				Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"windmill":
			w._add_box(root, Vector3(stud * 0.7, box.size.y, stud * 0.7), Vector3(0, box.size.y * 0.5, 0),
					w._mat(Kinetics.COL_WOOD.darkened(0.25), 0.8))
			Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(stud * 0.12, length * 2.0),
					Transform3D(Basis.IDENTITY, Vector3(0, fs * length * 0.5, 0)))
			Kinetics.add_part(parts, Kinetics.COL_WOOD, Kinetics._cyl_mesh(stud * 0.22, length * 0.3, 10),
					Transform3D(Basis.IDENTITY, Vector3(0, fs * length, 0)))
			# The drawn sails on a node of their own: hidden when bricks on
			# its front are its sails (K6, KineticSwing).
			var reach := stud * float(SAIL) * 0.98
			var sp := {}
			for i in 4:
				var a := TAU * i / 4.0
				var dir := Vector3(cos(a), 0, sin(a))
				var rot := Basis(Vector3.UP, -a)
				Kinetics.add_part(sp, Kinetics.COL_WOOD, Kinetics._box_mesh(Vector3(reach, stud * 0.06, stud * 0.08)),
						Transform3D(rot, dir * reach * 0.5 + Vector3(0, fs * length, 0)))
				Kinetics.add_part(sp, Color(0.9, 0.87, 0.78), Kinetics._box_mesh(Vector3(reach * 0.7, stud * 0.03, stud * 0.5)),
						Transform3D(rot, dir * reach * 0.6 + Vector3(0, fs * length, 0) + rot * Vector3(0, 0, stud * 0.25)))
			var sails := Node3D.new()
			sails.name = "Sails"
			axis.add_child(sails)
			root.set_meta("turning_extra", Kinetics.commit(sp, sails))
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"hinge":
			# A squat iron case, its axle out of the front into a plate the
			# bricks are fixed to (turning).
			w._add_box(still, Vector3(stud * 0.9, length * 0.6, stud * 0.9), Vector3(0, -fs * length * 0.18, 0),
					w._mat(Color(0.33, 0.34, 0.38), 0.55))
			Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(stud * 0.14, length), Transform3D.IDENTITY)
			Kinetics.add_part(parts, Color(0.62, 0.64, 0.68), Kinetics._cyl_mesh(stud * 0.42, length * 0.14, 16),
					Transform3D(Basis.IDENTITY, Vector3(0, fs * length * 0.42, 0)))
			Kinetics.add_part(parts, Color(0.85, 0.2, 0.15), Kinetics._box_mesh(Vector3(stud * 0.5, length * 0.16, stud * 0.08)),
					Transform3D(Basis.IDENTITY, Vector3(stud * 0.12, fs * length * 0.43, 0)))
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"bearing":
			var plate: float = w._plate
			w._add_box(root, Vector3(box.size.x * 0.98, plate * 2.2, box.size.z * 0.98), Vector3(0, plate * 1.1, 0),
					w._mat(Color(0.36, 0.37, 0.4), 0.55))
			var y_top := plate * 2.6 - box.size.y * 0.5
			Kinetics.add_part(parts, Color(0.62, 0.64, 0.68), Kinetics._cyl_mesh(stud * 0.95, plate * 0.78, 24),
					Transform3D(Basis.IDENTITY, Vector3(0, y_top, 0)))
			Kinetics.add_part(parts, Color(0.85, 0.2, 0.15), Kinetics._box_mesh(Vector3(stud * 0.9, plate * 0.12, stud * 0.14)),
					Transform3D(Basis.IDENTITY, Vector3(stud * 0.3, y_top + plate * 0.42, 0)))
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"pulley":
			var plate: float = w._plate
			var frame = w._mat(Color(0.42, 0.3, 0.18), 0.7)
			w._add_box(root, Vector3(stud * 0.96, plate * 0.8, stud * 0.96), Vector3(0, plate * 0.4, 0), frame)
			Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(stud * 0.1, length), Transform3D.IDENTITY)
			Kinetics.add_part(parts, Color(0.3, 0.31, 0.34), Kinetics._cyl_mesh(plate * 0.8, length * 0.66, 12), Transform3D.IDENTITY)
			Kinetics.add_part(parts, Color(0.72, 0.62, 0.42), Kinetics._box_mesh(Vector3(plate * 1.7, length * 0.5, stud * 0.06)), Transform3D.IDENTITY)
			var rope: MeshInstance3D = w._add_box(root, Vector3(stud * 0.06, 1.0, stud * 0.06), Vector3.ZERO,
					w._mat(Color(0.72, 0.62, 0.42), 0.8))
			rope.name = "Rope"
			rope.visible = false
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"pump":
			w._add_box(still, Vector3(stud * 0.86, length * 0.7, stud * 0.86), Vector3.ZERO, w._mat(Color(0.23, 0.36, 0.5), 0.5))
			w._add_box(still, Vector3(stud * 0.9, length * 0.1, stud * 0.3), Vector3(0, 0, stud * 0.3), w._mat(Color(0.5, 0.75, 0.95, 1.0), 0.2))
			Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(stud * 0.12, length), Transform3D.IDENTITY)
			Kinetics.add_part(parts, Kinetics.COL_BRASS, Kinetics._box_mesh(Vector3(stud * 0.5, length * 0.06, stud * 0.08)),
					Transform3D(Basis.IDENTITY, Vector3(0, length * 0.44, 0)))
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
		"drill", "saw":
			w._add_box(still, Vector3(stud * 0.94, length * 0.5, stud * 0.94), Vector3(0, -fs * length * 0.24, 0),
					w._mat(Color(0.32, 0.31, 0.32) if k == "drill" else Color(0.45, 0.33, 0.22), 0.6))
			Kinetics.add_part(parts, iron, Kinetics._cyl_mesh(stud * 0.12, length * 0.6), Transform3D.IDENTITY)
			if k == "drill":
				var cone := CylinderMesh.new()
				cone.top_radius = 0.0
				cone.bottom_radius = stud * 0.3
				cone.height = length * 0.5
				cone.radial_segments = 6
				cone.rings = 1
				var flip := Basis.IDENTITY if fs > 0.0 else Basis(Vector3.RIGHT, PI)
				Kinetics.add_part(parts, Color(0.72, 0.74, 0.78), cone, Transform3D(flip, Vector3(0, fs * length * 0.25, 0)))
			else:
				Kinetics.add_part(parts, Color(0.78, 0.8, 0.84), Kinetics._cyl_mesh(stud * 0.44, length * 0.05, 20),
						Transform3D(Basis.IDENTITY, Vector3(0, fs * length * 0.4, 0)))
				var tm := Kinetics._box_mesh(Vector3(stud * 0.08, length * 0.05, stud * 0.06))
				for i in 12:
					var a := TAU * i / 12.0
					Kinetics.add_part(parts, Color(0.6, 0.62, 0.66), tm,
							Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * stud * 0.47, fs * length * 0.4, sin(a) * stud * 0.47)))
			Kinetics._box_shape(body, box.size, Vector3(0, box.size.y * 0.5, 0))
