class_name Kinetics
extends RefCounted
## KINETICS (Docs/MineKinetics.md): shafts, cogs and what turns them, worked
## out in code, never by physics. The parts are wiring devices (MineWiring's
## DEVICES, kind "kinetic"); this file joins them into networks, gives every
## part its speed when something changes, draws them turning (a shader) and
## carries what stands on them. Never names MineWiring: `w` is the wiring,
## untyped (the WiringLinks way).
##
##   axis      a part's line, from its facing: x (+x / -x), z, or y (up).
##             Its speed `rpm` is signed about the axis's + direction (the
##             right-hand rule: + is anticlockwise seen from the tip).
##   joins     along the axis, part to part (the same speed); a gearbox to
##             the part on each face (the face's sign: opposite faces turn
##             opposite ways); a cog to a cog beside it, the same axis (the
##             other way round); a large cog to a cog a diagonal away (the
##             cog twice as fast, the other way). A powered clutch joins
##             nothing; a powered gearshift turns what is in front of it the
##             other way.
##   sources   a hand crank (RMB: CRANK_RPM for CRANK_TICKS more), a motor
##             (powered: its speed, RMB 16 / 32 / 64 / 128, shift + RMB the
##             way round).
##   solve     only when the parts or a source's, clutch's or gearshift's
##             state change (a signature): each network flooded from one of
##             its sources; a part reached at two speeds, or a source that
##             disagrees, JAMS the network (every part 0, `jam`).
##   speedometer  passes the turn on and gives its speed to the wiring as a
##             level out of every side (RPM_FULL = 15).
##
## K2 (Docs/MineKinetics.md 8): STRESS -- each source can drive so much
## (CAPACITY, stress units), each machine takes IMPACT x its rpm; a network
## asking more than its sources give stops, OVERSTRESSED. The water wheel
## (a source turned by the water round it), and the machines (KineticMachines:
## fan, millstone, press, drill, saw), and the stress gauge (the share of
## the network's capacity in use, as a level).
##
## K3 (Docs/MineKinetics.md 9): the belt (a plate high, its axis across the
## way it runs: what stands on it is carried as on a shaft, belts in a line
## run together, drops ride it into a millstone or press), the windmill (a
## source while its sails' sweep is clear), the mechanical bearing (a 2 x 2
## turntable turned a quarter for each quarter turn of the shaft under it),
## the rope pulley (a winch: a course for each half turn, up or down by the
## way it turns) and the mechanical pump (WiringPipes' pump, turned).
##
## K6 (Docs/MineKinetics.md 12): the sloped belt (`belt_slope`: a plate up a
## stud, joined where belts' tops meet, `belt_ends`), the hinge bearing and
## windmill sails of bricks (KineticSwing: bricks turned off the grid).

const KINDS := {&"shaft": "shaft", &"cog": "cog", &"large_cog": "large", &"gearbox": "gearbox",
		&"hand_crank": "crank", &"motor": "motor", &"clutch": "clutch", &"gearshift": "shift",
		&"speedometer": "meter", &"water_wheel": "wheel", &"fan": "fan", &"millstone": "mill",
		&"mechanical_press": "press", &"mechanical_drill": "drill", &"mechanical_saw": "saw",
		&"stress_gauge": "gauge", &"belt": "belt", &"windmill": "windmill", &"mechanical_bearing": "bearing",
		&"rope_pulley": "pulley", &"mechanical_pump": "pump", &"belt_slope": "belt", &"hinge_bearing": "hinge"}
## Parts that join along their axis (all but the gearbox).
const AXIAL := ["shaft", "cog", "large", "crank", "motor", "clutch", "shift", "meter", "wheel", "fan",
		"mill", "press", "drill", "saw", "gauge", "belt", "windmill", "pulley", "pump", "hinge"]
## Stress (K2): what a source can drive, stress units (SU), at any speed...
const CAPACITY := {"crank": 256.0, "motor": 1024.0, "wheel": 512.0, "windmill": 512.0}
## ... and what a machine takes, SU a rpm (so faster costs more).
const IMPACT := {"fan": 2.0, "mill": 4.0, "press": 8.0, "drill": 4.0, "saw": 4.0, "belt": 0.5, "bearing": 2.0,
		"pulley": 4.0, "pump": 4.0, "hinge": 2.0}
const CRANK_RPM := 32.0
const CRANK_TICKS := 20
const MOTOR_RPM := [16, 32, 64, 128]
const RPM_FULL := 256.0
const EPS := 0.01
const FACE_UP := 4
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
## The three axes' steps on the grid (a stud across, a brick up).
const STEP := [Vector3i(1, 0, 0), Vector3i(0, 3, 0), Vector3i(0, 0, 1)]
## Radius of what turns, studs (what stands on it is carried at w * r).
const RADIUS := {"shaft": 0.3, "cog": 0.48, "large": 1.45, "crank": 0.3, "motor": 0.3, "clutch": 0.3,
		"shift": 0.3, "meter": 0.3, "wheel": 0.95, "fan": 0.3, "mill": 0.45, "press": 0.3, "drill": 0.3,
		"saw": 0.3, "gauge": 0.3, "belt": 0.3, "windmill": 0.3, "bearing": 0.95, "pulley": 0.3, "pump": 0.3, "hinge": 0.3}
## Parts whose axis lies across their facing (laid facing the way they run,
## or the way their rope goes).
const ACROSS := ["belt", "pulley"]
## Parts nothing standing on is carried by (a case round what turns).
const NO_FLOOR := ["gearbox", "fan", "windmill", "bearing", "pulley", "pump", "hinge"]
const COL_IRON := Color(0.55, 0.56, 0.6)
const COL_WOOD := Color(0.55, 0.38, 0.22)
const COL_BRASS := Color(0.8, 0.64, 0.3)
const COL_CASE := Color(0.4, 0.38, 0.36)

## Solves done (probes).
static var solves := 0
static var _spin_mats := {}
static var _t_base := -1.0
static var _hooked := false


static func is_kinetic(item: StringName) -> bool:
	return KINDS.has(item)


static func kind(item: StringName) -> String:
	return str(KINDS.get(item, ""))


## 0 x, 1 y, 2 z.
static func axis_of(d: Dictionary) -> int:
	return axis_for(d.item, int(d.facing))


static func axis_for(item: StringName, f: int) -> int:
	var k := kind(item)
	if f == FACE_UP or k == "bearing":
		return 1
	if ACROSS.has(k):
		return 2 if f <= 1 else 0
	return 0 if f <= 1 else 2


## The cell in front of a part (its facing's way).
static func front_of(c: Vector3i, d: Dictionary) -> Vector3i:
	var f := int(d.facing)
	return c + (Vector3i(0, 3, 0) if f == FACE_UP else SIDES[clampi(f, 0, 3)])


## A belt's rise a step along +x or +z, the way it runs (K6): 0 flat; a
## sloped one rises a plate a stud toward its facing.
static func belt_rise(item: StringName, facing: int) -> int:
	if item != &"belt_slope":
		return 0
	return 1 if facing == 0 or facing == 2 else -1


## A belt's top at its - end and its + end (along the way it runs), plate
## rows: (x: the - end, y: the + end).
static func belt_ends(c: Vector3i, item: StringName, facing: int) -> Vector2i:
	var r := belt_rise(item, facing)
	return Vector2i(c.y + 1 + (1 if r < 0 else 0), c.y + 1 + (1 if r > 0 else 0))


## A sloped belt's tilt: a plate up a stud.
static func slope_angle() -> float:
	return atan2(BrickWorld.get_plate_metres(), BrickWorld.get_stud_metres())


## The two steps across axis `ax` (its plane).
static func plane(ax: int) -> Array:
	return [[1, 2], [0, 2], [0, 1]][ax].map(func(i): return STEP[i])


static func rpm_of(d: Dictionary) -> float:
	return float(d.get("rpm", 0.0))


# --- the graph ---------------------------------------------------------------------

## Every join: c -> [[other, ratio]] (other's speed = ratio * c's).
static func joins(w) -> Dictionary:
	var adj := {}
	for c in w.devices:
		if is_kinetic(w.devices[c].item):
			adj[c] = []
	for c in adj:
		var d: Dictionary = w.devices[c]
		var k := kind(d.item)
		# Along the three axes' + steps (each pair once).
		for ax in 3:
			var n: Vector3i = c + STEP[ax]
			if not adj.has(n):
				continue
			var r = _axial(w, c, n, ax)
			if r != null:
				_link(adj, c, n, float(r))
		if k == "cog":
			var ax := axis_of(d)
			for s in plane(ax):
				var n: Vector3i = c + s
				if adj.has(n) and kind(w.devices[n].item) == "cog" and axis_of(w.devices[n]) == ax:
					_link(adj, c, n, -1.0)
		if k == "large":
			var ax := axis_of(d)
			var p: Array = plane(ax)
			for a in [-1, 1]:
				for b in [-1, 1]:
					var n: Vector3i = c + p[0] * a + p[1] * b
					if adj.has(n) and kind(w.devices[n].item) == "cog" and axis_of(w.devices[n]) == ax:
						_link(adj, c, n, -2.0)
		if k == "belt":
			# Belts end to end (along the way they run) run together; a
			# sloped one (K6) meets the next where their tops meet: a plate
			# up or down.
			var ax := axis_of(d)
			var ends := belt_ends(c, d.item, int(d.facing))
			for dy in [0, 1, -1]:
				var n: Vector3i = c + (STEP[2] if ax == 0 else STEP[0]) + Vector3i(0, dy, 0)
				if adj.has(n) and kind(w.devices[n].item) == "belt" and axis_of(w.devices[n]) == ax \
						and belt_ends(n, w.devices[n].item, int(w.devices[n].facing)).x == ends.y:
					_link(adj, c, n, 1.0)
					break
		if k == "bearing":
			# Turned by an upright part under any of its four studs.
			var got := {}
			for f in w.footprint(c, d.item, int(d.facing)):
				var o = w._device_at(f - STEP[1])
				if o == null or got.has(o) or not adj.has(o):
					continue
				var e: Dictionary = w.devices[o]
				var ko := kind(e.item)
				if (ko == "gearbox" or (AXIAL.has(ko) and axis_of(e) == 1)) and _open(w, o, e):
					got[o] = true
					_link(adj, c, o, 1.0)
	return adj


static func _link(adj: Dictionary, a: Vector3i, b: Vector3i, r: float) -> void:
	adj[a].append([b, r])
	adj[b].append([a, 1.0 / r])


## The join between c and n = c + STEP[ax] (n on c's + side), or null.
static func _axial(w, c: Vector3i, n: Vector3i, ax: int):
	var a: Dictionary = w.devices[c]
	var b: Dictionary = w.devices[n]
	var ka := kind(a.item)
	var kb := kind(b.item)
	if (ka == "gearbox" and kb == "gearbox") or ka == "bearing" or kb == "bearing":
		return null
	if ka == "gearbox":
		@warning_ignore("incompatible_ternary")
		return 1.0 if axis_of(b) == ax and AXIAL.has(kb) and _open(w, n, b) else null   # n on its + face
	if kb == "gearbox":
		@warning_ignore("incompatible_ternary")
		return -1.0 if axis_of(a) == ax and AXIAL.has(ka) and _open(w, c, a) else null   # c on its - face
	if axis_of(a) != ax or axis_of(b) != ax or not _open(w, c, a) or not _open(w, n, b):
		return null
	if ka == "belt" and kb == "belt" and belt_ends(c, a.item, int(a.facing)) - Vector2i(c.y, c.y) \
			!= belt_ends(n, b.item, int(b.facing)) - Vector2i(n.y, n.y):
		return null   # side by side, a wide belt: the same slope (K6)
	var r := 1.0
	if ka == "shift" and _powered(w, c) and front_of(c, a) == n:
		r = -r
	if kb == "shift" and _powered(w, n) and front_of(n, b) == c:
		r = -r
	return r


## A clutch joins nothing while powered.
static func _open(w, c: Vector3i, d: Dictionary) -> bool:
	return kind(d.item) != "clutch" or not _powered(w, c)


static func _powered(w, c: Vector3i) -> bool:
	return int(w.power_in(c)) > 0


## A source's speed now, or null (not turning it).
static func source_rpm(w, c: Vector3i, d: Dictionary):
	match kind(d.item):
		"crank":
			if int(d.timer) > 0:
				return CRANK_RPM * float(d.get("dir", 1))
		"motor":
			if _powered(w, c):
				return float(MOTOR_RPM[clampi(int(d.setting), 0, MOTOR_RPM.size() - 1)]) * float(d.get("dir", 1))
		"wheel":
			var r := float(d.get("flow_rpm", 0.0))
			if absf(r) > EPS:
				return r
		"windmill":
			var r := float(d.get("wind_rpm", 0.0)) * float(d.get("dir", 1))
			if absf(r) > EPS:
				return r
	return null


## What a solve depends on: the parts, the sources' and the switched parts' state.
static func signature(w) -> int:
	var a: Array = []
	for c in w.devices:
		var d: Dictionary = w.devices[c]
		if not is_kinetic(d.item):
			continue
		var k := kind(d.item)
		var st = null
		if CAPACITY.has(k):
			st = source_rpm(w, c, d)
		elif k == "clutch" or k == "shift":
			st = _powered(w, c)
		a.append([c, d.item, int(d.facing), st])
	return hash(a)


## Each network's speeds, flooded from a source; a disagreement jams it.
static func solve(w) -> void:
	solves += 1
	var adj := joins(w)
	var seen := {}
	for c0 in adj:
		if seen.has(c0):
			continue
		var comp: Array = [c0]
		seen[c0] = true
		var i := 0
		while i < comp.size():
			for e in adj[comp[i]]:
				if not seen.has(e[0]):
					seen[e[0]] = true
					comp.append(e[0])
			i += 1
		var srcs := {}
		for c in comp:
			var s = source_rpm(w, c, w.devices[c])
			if s != null:
				srcs[c] = float(s)
		var speed := {}
		var jam := false
		if not srcs.is_empty():
			var first: Vector3i = srcs.keys()[0]
			speed[first] = float(srcs[first])
			var q: Array = [first]
			var j := 0
			while j < q.size() and not jam:
				var a: Vector3i = q[j]
				for e in adj[a]:
					var want := float(speed[a]) * float(e[1])
					if speed.has(e[0]):
						if absf(float(speed[e[0]]) - want) > EPS:
							jam = true
							break
					else:
						speed[e[0]] = want
						q.append(e[0])
				j += 1
			for c in srcs:
				if absf(float(speed.get(c, 0.0)) - float(srcs[c])) > EPS:
					jam = true
		# Stress: what the machines take at these speeds, against what the
		# sources give (one sum a network, MineKinetics.md 8).
		var cap := 0.0
		var used := 0.0
		if not jam:
			for c in srcs:
				cap += capacity_of(w.devices[c])
			for c in comp:
				used += float(IMPACT.get(kind(w.devices[c].item), 0.0)) * absf(float(speed.get(c, 0.0)))
		var over := not jam and used > cap + EPS
		for c in comp:
			_give(w, c, 0.0 if jam or over else float(speed.get(c, 0.0)), jam and not srcs.is_empty(), over)
			if kind(w.devices[c].item) == "gauge":
				_gauge(w, c, used, cap)


static func _give(w, c: Vector3i, rpm: float, jam: bool, over := false) -> void:
	var d: Dictionary = w.devices[c]
	var was := rpm_of(d)
	if absf(was - rpm) < 1e-4 and bool(d.get("jam", false)) == jam and bool(d.get("over", false)) == over:
		return
	# The angle carried over: never a jump in what is drawn.
	var t := now()
	var a := float(d.get("a0", 0.0)) + was * (t - float(d.get("t0", 0.0))) * TAU / 60.0
	d["a0"] = fposmod(a, TAU)
	d["t0"] = t
	d["rpm"] = rpm
	d["jam"] = jam
	d["over"] = over
	if kind(d.item) == "meter":
		d.out = 0 if absf(rpm) < EPS else clampi(ceili(absf(rpm) / RPM_FULL * 15.0), 1, 15)
	w._show_device(c)


## A stress gauge: the share of its network's capacity in use, 0..15 (a
## network with no source reads 0; an overstressed one 15).
static func _gauge(w, c: Vector3i, used: float, cap: float) -> void:
	var d: Dictionary = w.devices[c]
	var lvl := 0
	if cap > EPS and used > EPS:
		lvl = clampi(ceili(used / cap * 15.0), 1, 15)
	d["stress"] = [used, cap]
	if int(d.out) != lvl:
		d.out = lvl
		w._show_device(c)


## The wiring's tick (MineWiring._evaluate, before the nets' levels): the
## cranks wind down, the networks solved again when anything they depend on
## changed, what stands on a turning part carried.
static func evaluate(w) -> void:
	var any := false
	var machines: Array = []
	var swings: Array = []
	for c in w.devices:
		var d: Dictionary = w.devices[c]
		if not is_kinetic(d.item):
			continue
		any = true
		var k := kind(d.item)
		if k == "crank" and int(d.timer) > 0:
			d.timer = int(d.timer) - 1
		elif k == "wheel":
			d["flow_rpm"] = KineticMachines.wheel_rpm(w, c, d)
		elif k == "windmill":
			d["wind_rpm"] = KineticMachines.windmill_rpm(w, c, d)
			swings.append(c)
		elif k == "hinge":
			swings.append(c)
		elif KineticMachines.MACHINES.has(k):
			machines.append(c)
	if not any:
		if w.has_meta("kin_sig"):
			w.remove_meta("kin_sig")
		carry(w)
		return
	var sig := signature(w)
	if int(w.get_meta("kin_sig", 0)) != sig or not w.has_meta("kin_sig"):
		w.set_meta("kin_sig", sig)
		solve(w)
	KineticMachines.tick(w, machines)
	KineticSwing.tick(w, swings)
	carry(w)


## What a source drives, SU: its kind's, or a windmill's sails of bricks
## (K6: more sail, more strength).
static func capacity_of(d: Dictionary) -> float:
	var k := kind(d.item)
	if k == "windmill" and float(d.get("sail_su", 0.0)) > 0.0:
		return float(d.sail_su)
	return float(CAPACITY.get(k, 0.0))


## Is any part turning (the wiring keeps ticking: what stands on it).
static func live(d: Dictionary) -> bool:
	# A water wheel looks at the water every tick (a sensor's way).
	# A windmill watches its sails' sweep.
	return absf(rpm_of(d)) > EPS or kind(d.item) == "wheel" or kind(d.item) == "windmill"


## Stopped: jammed or overstressed.
static func stopped(d: Dictionary) -> bool:
	return bool(d.get("jam", false)) or bool(d.get("over", false))


# --- RMB, readout, saving ----------------------------------------------------------

static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	match kind(d.item):
		"crank":
			d["dir"] = -1 if how == "use2" else 1
			d.timer = CRANK_TICKS
			w._logic_dirty = true
			return true
		"windmill":
			d["dir"] = -int(d.get("dir", 1))
			w._show_device(c)
			w._logic_dirty = true
			return true
		"motor":
			if how == "use2":
				d["dir"] = -int(d.get("dir", 1))
			else:
				d.setting = (int(d.setting) + 1) % MOTOR_RPM.size()
			w._show_device(c)
			w._logic_dirty = true
			return true
		"mill", "press":
			return KineticMachines.open_slots(w, c, d)
	return false


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var axis: String = ["x", "up", "z"][axis_of(d)]
	if bool(d.get("jam", false)):
		out.append("JAMMED: two ways round at once (a source disagrees, or a loop of cogs)")
	elif bool(d.get("over", false)):
		out.append("OVERSTRESSED: the machines ask more than the sources give (a stress gauge tells)")
	else:
		out.append("%.0f rpm about %s%s" % [absf(rpm_of(d)), axis, "" if absf(rpm_of(d)) < EPS else (
				" (+)" if rpm_of(d) > 0.0 else " (-)")])
	match kind(d.item):
		"crank":
			out.append("RMB: turn it (%d rpm); shift + RMB: the other way" % int(CRANK_RPM))
		"motor":
			out.append("%d rpm %s while powered (RMB: speed; shift + RMB: the way round)%s" % [
					int(MOTOR_RPM[clampi(int(d.setting), 0, MOTOR_RPM.size() - 1)]),
					"forward" if int(d.get("dir", 1)) > 0 else "back", "" if _powered(w, c) else " -- unpowered"])
		"clutch":
			out.append("apart (powered)" if _powered(w, c) else "joined (power parts it)")
		"shift":
			out.append("turns what is in front the other way (powered)" if _powered(w, c)
					else "straight through (power reverses what is in front)")
		"meter":
			out.append("gives the wiring %d (%d rpm = 15)" % [int(d.out), int(RPM_FULL)])
		"large":
			out.append("meshes with cogs a diagonal away: they turn twice as fast")
		"cog":
			out.append("meshes with cogs beside it on the same axis")
		"gearbox":
			out.append("joins the shafts on its faces; opposite faces turn opposite ways")
		"gauge":
			var st: Array = d.get("stress", [0.0, 0.0])
			out.append("stress %d of %d SU: gives the wiring %d" % [roundi(float(st[0])), roundi(float(st[1])), int(d.out)])
	if CAPACITY.has(kind(d.item)):
		out.append("drives up to %d SU" % int(capacity_of(d)))
	if IMPACT.has(kind(d.item)):
		out.append("takes %d SU a rpm (%d now)" % [int(IMPACT[kind(d.item)]), roundi(float(IMPACT[kind(d.item)]) * absf(rpm_of(d)))])
	out.append_array(KineticMachines.readout(w, c, d))
	return out


static func save_extra(d: Dictionary, e: Dictionary) -> void:
	if is_kinetic(d.item) and d.has("dir"):
		e["dir"] = int(d.dir)
	if is_kinetic(d.item) and d.has("slots"):
		e["slots"] = Inventory._save_array(d.slots)
	if is_kinetic(d.item):
		KineticSwing.save_extra(d, e)


static func restore_extra(d: Dictionary, e: Dictionary) -> void:
	if is_kinetic(d.item) and e.has("dir"):
		d["dir"] = int(e.dir)
	if is_kinetic(d.item) and e.has("slots"):
		var slots := Inventory._empty(KineticMachines.SLOTS)
		Inventory._load_array(slots, e.slots)
		d["slots"] = slots
	if is_kinetic(d.item):
		KineticSwing.restore_extra(d, e)


## Is a part held where it stands (MineWiring._supported)? Ground or another
## kinetic part under any stud of it, or a kinetic part on its axle either
## side (a shaft across a gap hangs on what it joins; a bearing stands on
## the shaft that turns it).
static func held(w, c: Vector3i, item: StringName, facing: int) -> bool:
	for b in w.footprint(c, item, facing):
		if w._solid(b + Vector3i.DOWN) or _kinetic_at(w, b + Vector3i(0, -1, 0), c):
			return true
	var ax := axis_for(item, facing)
	if kind(item) == "bearing":
		return false
	for sg in [-1, 1]:
		if _kinetic_at(w, c + STEP[ax] * sg, c):
			return true
	return false


static func _kinetic_at(w, k: Vector3i, other_than: Vector3i) -> bool:
	var o = w._device_at(k)
	return o != null and o != other_than and w.devices.has(o) and is_kinetic(w.devices[o].item)


## A large cog placed or taken: its large neighbours drawn again (after it).
static func _restagger(w, c: Vector3i, d: Dictionary) -> void:
	if kind(d.item) != "large":
		return
	for n in large_neighbours(w, c, axis_of(d)):
		w.call_deferred("_show_device", n)


## Placed: a millstone's or press's slots.
static func on_place(w, c: Vector3i, d: Dictionary) -> void:
	if is_kinetic(d.item):
		KineticMachines.on_place(w, c, d)
		_restagger(w, c, d)


## Taken: what a millstone or press held falls out; its screen shuts.
static func on_remove(w, c: Vector3i, d: Dictionary) -> void:
	if is_kinetic(d.item):
		KineticMachines.on_remove(w, c, d)
		KineticSwing.on_remove(w, c, d)
		_restagger(w, c, d)


# --- drawing ----------------------------------------------------------------------

## Seconds on the shader's clock (the global `kinetic_time`, set once a frame).
static func now() -> float:
	if _t_base < 0.0:
		_t_base = Time.get_ticks_usec() / 1e6
	return float(Time.get_ticks_usec() / 1e6 - _t_base)


static func _on_frame() -> void:
	RenderingServer.global_shader_parameter_set(&"kinetic_time", now())


static func _hook() -> void:
	if _hooked:
		return
	_hooked = true
	RenderingServer.frame_pre_draw.connect(_on_frame)


static func spin_mat(col: Color) -> ShaderMaterial:
	var key := col.to_html()
	if _spin_mats.has(key):
		return _spin_mats[key]
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/kinetic_spin.gdshader")
	m.set_shader_parameter("albedo", col)
	_spin_mats[key] = m
	return m


## The look: a still part (a case, a base) and an "Axis" node (local +Y the
## part's axis, at the cell's middle) holding the turning meshes.
static func build(w, root: Node3D, item: StringName, box: AABB, facing: int) -> void:
	_hook()
	var stud: float = w._stud
	var plate: float = w._plate
	var k := kind(item)
	var mid_y := box.size.y * 0.5
	var axis := Node3D.new()
	axis.name = "Axis"
	axis.position = Vector3(0, mid_y, 0)
	axis.basis = axis_basis(item, facing)
	root.add_child(axis)
	var length := stud if axis_for(item, facing) != 1 else box.size.y
	var body := StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	root.add_child(body)
	# The turning pieces, by colour: [mesh, transform in the axis's frame].
	# Merged into one mesh a colour, centred on the axis: the shader turns a
	# mesh about its own origin.
	var parts := {}
	match k:
		"gearbox":
			w._add_box(root, Vector3(stud * 0.94, box.size.y * 0.94, stud * 0.94), Vector3(0, mid_y, 0), w._mat(COL_CASE, 0.6))
			# A shaft's end on each face: what it joins, and what tells it from a
			# plain brick.
			for n: Vector3 in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
				var rod := MeshInstance3D.new()
				rod.mesh = _cyl_mesh(minf(stud, box.size.y) * 0.3, (box.size.y if n == Vector3.UP else stud) * 0.99, 16)
				rod.material_override = w._mat(COL_IRON, 0.45)
				rod.position = Vector3(0, mid_y, 0)
				if n != Vector3.UP:
					rod.basis = Basis(n.cross(Vector3.UP), PI * 0.5)
				root.add_child(rod)
			_box_shape(body, box.size, Vector3(0, mid_y, 0))
			root.set_meta("turning", [])
			return
		"wheel", "fan", "mill", "press", "drill", "saw", "belt", "windmill", "bearing", "pulley", "pump", "hinge":
			KineticMachines.build(w, root, k, box, facing, axis, body, parts, length)
		"motor", "crank", "meter", "gauge":
			var c := COL_CASE if k != "crank" else COL_WOOD.darkened(0.2)
			if k == "gauge":
				c = Color(0.5, 0.3, 0.28)
			w._add_box(root, Vector3(stud * 0.9, box.size.y * 0.62, stud * 0.9), Vector3(0, box.size.y * 0.31, 0), w._mat(c, 0.6))
			_box_shape(body, box.size, Vector3(0, mid_y, 0))
			_add(parts, COL_IRON, _cyl_mesh(stud * 0.18, length), Transform3D.IDENTITY)
			if k == "crank":
				_add(parts, COL_WOOD, _box_mesh(Vector3(stud * 0.42, stud * 0.1, stud * 0.1)),
						Transform3D(Basis.IDENTITY, Vector3(stud * 0.2, length * 0.35, 0)))
				_add(parts, COL_WOOD.lightened(0.2), _box_mesh(Vector3(stud * 0.1, stud * 0.3, stud * 0.1)),
						Transform3D(Basis.IDENTITY, Vector3(stud * 0.38, length * 0.45, 0)))
			if k == "motor":
				_add(parts, COL_BRASS, _box_mesh(Vector3(stud * 0.5, stud * 0.08, stud * 0.08)),
						Transform3D(Basis.IDENTITY, Vector3(0, length * 0.42, 0)))
			if k == "meter" or k == "gauge":
				var lab := Label3D.new()
				lab.name = "Rpm"
				lab.font_size = 36
				lab.pixel_size = 0.003
				lab.outline_size = 6
				lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
				lab.position = Vector3(0, box.size.y + plate * 0.8, 0)
				root.add_child(lab)
		"cog", "large":
			var r := stud * float(RADIUS[k])
			_add(parts, COL_IRON, _cyl_mesh(stud * 0.15, length), Transform3D.IDENTITY)
			_add(parts, COL_WOOD, _cyl_mesh(r * 0.82, length * 0.35, 24 if k == "large" else 12), Transform3D.IDENTITY)
			var teeth := 8 if k == "cog" else 20
			var tm := _box_mesh(Vector3(r * 0.22, length * 0.32, stud * 0.16))
			for i in teeth:
				var a := TAU * i / teeth
				_add(parts, COL_WOOD.darkened(0.15), tm,
						Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * r * 0.9, 0, sin(a) * r * 0.9)))
			_cyl_shape(body, r, length * 0.4, axis.position, axis.basis)
		_:
			# Shaft, clutch, gearshift: a rod, the switched ones with a collar.
			_add(parts, COL_IRON, _cyl_mesh(stud * float(RADIUS.get(k, 0.3)), length), Transform3D.IDENTITY)
			if k == "clutch" or k == "shift":
				w._add_box(root, Vector3(stud * 0.8, plate * 1.6, stud * 0.8), Vector3(0, mid_y, 0),
						w._mat(Color(0.75, 0.55, 0.2) if k == "clutch" else Color(0.3, 0.45, 0.7), 0.5))
			_cyl_shape(body, stud * float(RADIUS.get(k, 0.3)), length, axis.position, axis.basis)
	var turning := commit(parts, axis)
	turning.append_array(root.get_meta("turning_extra", []))
	root.set_meta("turning", turning)


static var _shapes := {}


## A box's or a cylinder's arrays at size 1 and the scale to its own size:
## [arrays, scale]. That scale leaves their normals as they are; a tapered
## cylinder's it would not, so each of those is kept at its own size.
static func _shape(m: Mesh) -> Array:
	var key := ""
	var size := Vector3.ONE
	var unit: PrimitiveMesh = null
	if m is BoxMesh:
		key = "box"
		size = (m as BoxMesh).size
		if not _shapes.has(key):
			unit = _box_mesh(Vector3.ONE)
	else:
		var cy := m as CylinderMesh
		if is_equal_approx(cy.top_radius, cy.bottom_radius):
			key = "cyl%d" % cy.radial_segments
			size = Vector3(cy.top_radius, cy.height, cy.top_radius)
			if not _shapes.has(key):
				unit = _cyl_mesh(1.0, 1.0, cy.radial_segments)
		else:
			key = "cone%d %.5f %.5f %.5f" % [cy.radial_segments, cy.top_radius, cy.bottom_radius, cy.height]
			unit = cy
	if not _shapes.has(key):
		_shapes[key] = unit.get_mesh_arrays()
	return [_shapes[key], size]


## [primitive mesh, transform] pieces as one mesh: positions and normals, all
## the spin shader reads. SurfaceTool.append_from read every piece back from
## the renderer, a stall each (a cog ~20 ms); here a shape is read once
## (`_shape`) and the pieces are copies of it.
static func merged(pieces: Array) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var index := PackedInt32Array()
	for e in pieces:
		var shape := _shape(e[0])
		var arrays: Array = shape[0]
		var xf: Transform3D = e[1]
		var base := verts.size()
		verts.append_array((xf * Transform3D(Basis.from_scale(shape[1]), Vector3.ZERO))
				* (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array))
		normals.append_array(Transform3D(xf.basis.inverse().transposed(), Vector3.ZERO)
				* (arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array))
		for i: int in arrays[Mesh.ARRAY_INDEX]:
			index.append(base + i)
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = verts
	out[Mesh.ARRAY_NORMAL] = normals
	out[Mesh.ARRAY_INDEX] = index
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	return m


## The turning pieces merged into one mesh a colour under `parent` (the
## shader turns each about its own origin, on the axis).
static func commit(parts: Dictionary, parent: Node3D) -> Array:
	var turning: Array = []
	for key in parts:
		var mi := MeshInstance3D.new()
		mi.mesh = merged(parts[key][1])
		mi.material_override = spin_mat(parts[key][0])
		mi.set_meta("col", parts[key][0])
		parent.add_child(mi)
		turning.append(mi)
	return turning


static func add_part(parts: Dictionary, col: Color, m: Mesh, xf: Transform3D) -> void:
	_add(parts, col, m, xf)


static func _add(parts: Dictionary, col: Color, m: Mesh, xf: Transform3D) -> void:
	var key := col.to_html()
	if not parts.has(key):
		parts[key] = [col, []]
	parts[key][1].append([m, xf])


static func _cyl_mesh(r: float, h: float, seg := 12) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = r
	m.bottom_radius = r
	m.height = h
	m.radial_segments = seg
	return m


static func _box_mesh(size: Vector3) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = size
	return m


## The axis node's basis for a part (local +Y its axis).
static func axis_basis(item: StringName, facing: int) -> Basis:
	if item == &"belt_slope" and facing >= 0 and facing < 4:
		# Tilted about its axis (across the way it runs) to rise toward its facing.
		var up := Vector3(SIDES[facing])
		return Basis(up.cross(Vector3.UP).normalized(), slope_angle()) * _axis_basis(2 if facing <= 1 else 0)
	match axis_for(item, facing):
		1:
			return Basis.IDENTITY
		0:
			return _axis_basis(0)
	return _axis_basis(2)


static func _axis_basis(facing: int) -> Basis:
	if facing == FACE_UP:
		return Basis.IDENTITY
	if facing <= 1:
		return Basis(Vector3(0, 0, 1), -PI * 0.5)   # local +Y onto +x
	return Basis(Vector3(1, 0, 0), PI * 0.5)        # local +Y onto +z


static func _box_shape(body: StaticBody3D, size: Vector3, at: Vector3) -> void:
	var s := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	s.shape = b
	s.position = at
	body.add_child(s)


static func _cyl_shape(body: StaticBody3D, r: float, h: float, at: Vector3, basis: Basis) -> void:
	var s := CollisionShape3D.new()
	var c := CylinderShape3D.new()
	c.radius = r
	c.height = h
	s.shape = c
	s.position = at
	s.basis = basis
	body.add_child(s)


## Large cogs a stud or a diagonal apart (the same axis) do not mesh, and
## drawn whole they run into each other. Each such one is drawn thinner, at
## one of four heights along its axle by its place (a colour of the 2 x 2
## pattern: no two neighbours share one), so they pass one over the other
## (MineKinetics.md 13). Its axle is drawn whole.
const STAGGER := 0.12
const STAGGER_THIN := 0.3


static func large_neighbours(w, c: Vector3i, ax: int) -> Array:
	var out: Array = []
	var p: Array = plane(ax)
	for a in [-1, 0, 1]:
		for b in [-1, 0, 1]:
			if a == 0 and b == 0:
				continue
			var n: Vector3i = c + p[0] * a + p[1] * b
			if w.devices.has(n) and kind(w.devices[n].item) == "large" and axis_of(w.devices[n]) == ax:
				out.append(n)
	return out


static func _stagger(w, c: Vector3i, d: Dictionary, node: Node3D) -> void:
	var ax := axis_of(d)
	var length: float = float(w._stud) if ax != 1 else float(w.device_box(c).size.y)
	var off := 0.0
	var thin := 1.0
	if not large_neighbours(w, c, ax).is_empty():
		var i0: int = [floori(c.y / 3.0), c.x, c.x][ax]
		var i1: int = [c.z, c.z, floori(c.y / 3.0)][ax]
		off = (float(posmod(i0, 2) + 2 * posmod(i1, 2)) - 1.5) * STAGGER * length
		thin = STAGGER_THIN
	for t in node.get_meta("turning", []):
		if is_instance_valid(t) and (t as Node3D).get_meta("col", COL_IRON) != COL_IRON:
			(t as Node3D).position = Vector3(0, off, 0)
			(t as Node3D).scale = Vector3(1, thin, 1)


## The look follows the state: each turning mesh's speed, angle and start;
## the axis turned to the facing (the wrench turns a part).
static func show(w, d: Dictionary, node: Node3D, c = null) -> void:
	var axis := node.get_node_or_null("Axis") as Node3D
	if axis != null:
		axis.basis = axis_basis(d.item, int(d.facing))
	var still := node.get_node_or_null("Still") as Node3D
	if still != null and axis != null:
		still.transform = axis.transform
	if c != null and kind(d.item) == "pulley":
		WiringWinch.show(w, c, d, node)   # its rope
	var sails := node.get_node_or_null("Axis/Sails") as Node3D
	if sails != null:
		sails.visible = not bool(d.get("brick_sails", false))   # sails of bricks instead (K6)
	if c != null and kind(d.item) == "large":
		_stagger(w, c, d, node)
	var rpm := 0.0 if stopped(d) else rpm_of(d)
	for t in node.get_meta("turning", []):
		if not is_instance_valid(t):
			continue
		var g := t as GeometryInstance3D
		g.set_instance_shader_parameter(&"spin_rpm", rpm)
		g.set_instance_shader_parameter(&"spin_a0", float(d.get("a0", 0.0)))
		g.set_instance_shader_parameter(&"spin_t0", float(d.get("t0", 0.0)))
	var lab := node.get_node_or_null("Rpm") as Label3D
	if lab != null:
		if kind(d.item) == "gauge":
			var st: Array = d.get("stress", [0.0, 0.0])
			lab.text = "%d / %d SU" % [roundi(float(st[0])), roundi(float(st[1]))]
		else:
			lab.text = "%d rpm" % roundi(absf(rpm))
	var mark := node.get_node_or_null("Jam") as Label3D
	var why := "JAMMED" if bool(d.get("jam", false)) else ("OVERSTRESSED" if bool(d.get("over", false)) else "")
	if mark != null and mark.text != why:
		mark.queue_free()
		mark.name = "JamGone"
		mark = null
	if why != "" and mark == null:
		var m := Label3D.new()
		m.name = "Jam"
		m.text = why
		m.font_size = 32
		m.pixel_size = 0.003
		m.outline_size = 6
		m.modulate = Color(1.0, 0.25, 0.2)
		m.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		m.position = Vector3(0, 0.75, 0)
		node.add_child(m)
	elif why == "" and mark != null:
		mark.queue_free()


# --- standing on what turns ---------------------------------------------------------

## The turning part under feet `feet` (terrain frame), or null: the cell
## under the feet, or an upright large cog whose disc reaches there.
static func under(w, feet: Vector3):
	var k := Vector3i(floori(feet.x / w._stud), floori((feet.y - 0.05) / w._plate), floori(feet.z / w._stud))
	var o = w._device_at(k)
	if o != null and w.devices.has(o) and is_kinetic(w.devices[o].item) and not NO_FLOOR.has(kind(w.devices[o].item)):
		return o
	for dx in [-1, 0, 1]:
		for dz in [-1, 0, 1]:
			var n = w._device_at(k + Vector3i(dx, 0, dz))
			if n == null or not w.devices.has(n):
				continue
			var e: Dictionary = w.devices[n]
			if kind(e.item) == "large" and axis_of(e) == 1:
				var mid: Vector3 = w.device_box(n).get_center()
				if Vector2(feet.x - mid.x, feet.z - mid.z).length() <= float(RADIUS.large) * w._stud:
					return n
	return null


## The floor's motion at `feet` on part `c` (terrain frame): [m/s, rad/s up].
static func motion_at(w, c: Vector3i, feet: Vector3) -> Array:
	var d: Dictionary = w.devices[c]
	var om := rpm_of(d) * TAU / 60.0
	if absf(om) < 1e-4 or stopped(d):
		return [Vector3.ZERO, 0.0]
	var mid: Vector3 = w.device_box(c).get_center()
	match axis_of(d):
		1:
			var r := Vector3(feet.x - mid.x, 0.0, feet.z - mid.z)
			return [Vector3(om * r.z, 0.0, -om * r.x), om]
		0:
			return [_up_slope(d, Vector3(0.0, 0.0, om * float(RADIUS.get(kind(d.item), 0.3)) * w._stud), w), 0.0]
	return [_up_slope(d, Vector3(-om * float(RADIUS.get(kind(d.item), 0.3)) * w._stud, 0.0, 0.0), w), 0.0]


## A sloped belt's top moves up (or down) its slope as well (K6).
static func _up_slope(d: Dictionary, v: Vector3, w) -> Vector3:
	var r := belt_rise(d.item, int(d.facing))
	if r == 0:
		return v
	v.y = (v.x + v.z) * float(r) * float(w._plate) / float(w._stud)
	return v


## Every pawn on a turning part carried (Pawn.floor_move, floor_turn); those
## that stepped off set still again (only those this set: `kin_carried`).
static func carry(w) -> void:
	var was: Dictionary = w.get_meta("kin_carried", {})
	var now_on := {}
	if w.host != null:
		var basis: Basis = w.global_transform.basis
		for e in WiringFloor.pawns(w):
			var p = e[0]
			var c = under(w, e[1])
			if c == null:
				continue
			var m := motion_at(w, c, e[1])
			if Vector3(m[0]) == Vector3.ZERO and float(m[1]) == 0.0:
				continue
			now_on[p.get_instance_id()] = p
			p.floor_move = basis * Vector3(m[0])
			p.floor_turn = float(m[1])
	for id in was:
		if not now_on.has(id) and is_instance_valid(was[id]):
			was[id].floor_move = Vector3.ZERO
			was[id].floor_turn = 0.0
	w.set_meta("kin_carried", now_on)
