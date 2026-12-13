class_name WiringSense
extends RefCounted
## The sensors of stage 5d step 2 (Docs/MineWiring.md 40.3, 42.2). Never
## names MineWiring: `w` is the wiring, untyped.
##
##   who            a setting of the motion sensor (shift + RMB) and the
##                  pressure tile (RMB): anyone / players only / creatures
##                  only. A pushable block presses a tile set to anyone only.
##   weight plate   a tile a stud square giving a level by what is on it --
##                  a body WEIGHT_BODY each (half of 15: the user, 2026-12-12),
##                  a part standing on it its own weight (PuzzleWeights.on_top:
##                  a jug by its filling, a pushable block as a body), a
##                  dropped stack WEIGHT_DROP -- 15 at most. Two plates and a
##                  comparator: a balance; jugs on plates: a lock of weights
##                  (Docs/MinePuzzles.md 19).
##   sound sensor   hears, within its reach (RMB: 8 / 16 / 32 m), what is loud:
##                  a shot (the noises the herds hear, MineMobs.noise), a blast,
##                  an alarm (MineWiring.hear) -- and a player running within
##                  half its reach. 15 for SOUND_HOLD ticks after the last.

const WHO_NAMES := ["anyone", "players only", "creatures only"]
const WEIGHT_BODY := 7
const WEIGHT_DROP := 1
const LEVEL := 15
const SOUND_REACH := [8.0, 16.0, 32.0]
const SOUND_HOLD := 10
## Faster than a walk (Pawn.WALK_SPEED, m/s) by this much is running.
const RUN_SPEED := 4.6

## A probe's clock: () -> seconds, instead of the real time.
static var clock_fn := Callable()


static func is_sense(item: StringName) -> bool:
	return item == &"weight_plate" or item == &"sound_sensor"


## `bodies` (feet, terrain frame) kept to those `who` names: 0 all, 1 the
## players (w.players_fn), 2 everyone else.
static func bodies_for(w, who: int, bodies: Array) -> Array:
	if who == 0:
		return bodies
	var players: Array = w.players_fn.call() if w.players_fn.is_valid() else []
	var out := []
	for b in bodies:
		var q: Vector3 = b
		var is_player := false
		for p in players:
			if (p as Vector3).distance_to(q) < 0.05:
				is_player = true
		if is_player == (who == 1):
			out.append(q)
	return out


## RMB (a pressure tile) or shift + RMB (a motion sensor): the next `who`.
static func use_who(w, c: Vector3i, d: Dictionary) -> bool:
	d["who"] = (int(d.get("who", 0)) + 1) % WHO_NAMES.size()
	d.timer = 0
	w._show_device(c)
	return true


## RMB on a sound sensor: its reach.
static func use(w, c: Vector3i, d: Dictionary) -> bool:
	if d.item != &"sound_sensor":
		return false
	d.setting = (int(d.setting) + 1) % SOUND_REACH.size()
	w._show_device(c)
	return true


static func on_place(_w, _c: Vector3i, d: Dictionary) -> void:
	if is_sense(d.item):
		d.timer = 1


# ---------------------------------------------------------------------------
# The tick (MineWiring._evaluate)

static func evaluate(w, bodies: Array) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c):
			continue
		var d: Dictionary = w.devices[c]
		var o := int(d.out)
		match d.item:
			&"weight_plate":
				o = weight(w, c, bodies)
			&"sound_sensor":
				if heard(w, c, d):
					d["hold"] = SOUND_HOLD
					d["heard"] = int(d.get("heard", 0)) + 1
				o = LEVEL if int(d.get("hold", 0)) > 0 else 0
				d["hold"] = maxi(int(d.get("hold", 0)) - 1, 0)
			_:
				continue
		if o != int(d.out):
			d.out = o
			w._show_device(c)
	w.heard.clear()


static func weight(w, c: Vector3i, bodies: Array) -> int:
	var box: AABB = w.device_box(c)
	var top := box.end.y
	var n := 0
	for p in bodies:
		var q: Vector3 = p
		if q.x >= box.position.x - 0.1 and q.x <= box.end.x + 0.1 and q.z >= box.position.z - 0.1 \
				and q.z <= box.end.z + 0.1 and q.y >= top - 0.25 and q.y <= top + 0.5:
			n += WEIGHT_BODY
	n += PuzzleWeights.on_top(w, c)
	if w.drops != null:
		var over := AABB(box.position, Vector3(box.size.x, box.size.y + 0.6, box.size.z)).grow(0.05)
		for e in w.drops.drops:
			if over.has_point(e.pos):
				n += WEIGHT_DROP
	return mini(n, LEVEL)


## Did a sound sensor hear something this tick?
static func heard(w, c: Vector3i, d: Dictionary) -> bool:
	var at: Vector3 = w.device_box(c).get_center()
	var reach: float = SOUND_REACH[clampi(int(d.setting), 0, SOUND_REACH.size() - 1)]
	for e in w.heard:
		var dist: float = (e[0] as Vector3).distance_to(at)
		if dist <= reach and dist <= float(e[1]):
			d["last"] = str(e[2])
			return true
	# A player running near: footsteps, within half its reach.
	var players: Array = w.players_fn.call() if w.players_fn.is_valid() else []
	var was: Array = d.get("players", [])
	var now_t: float = float(clock_fn.call()) if clock_fn.is_valid() else Time.get_ticks_msec() / 1000.0
	var dt: float = maxf(now_t - float(d.get("t", now_t)), 0.0)
	d["t"] = now_t
	d["players"] = players.duplicate()
	if dt <= 0.0 or dt > 1.0:
		return false
	for i in mini(players.size(), was.size()):
		var p: Vector3 = players[i]
		var q: Vector3 = was[i]
		var speed := Vector2(p.x - q.x, p.z - q.z).length() / dt
		if speed > RUN_SPEED and p.distance_to(at) <= reach * 0.5:
			d["last"] = "someone running"
			return true
	return false


# ---------------------------------------------------------------------------
# Looks, readout, saving

static func build(w, root: Node3D, k: String, box: AABB) -> void:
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
	if k == "weight":
		w._add_box(root, Vector3(stud * 0.98, plate * 0.5, stud * 0.98), Vector3(0, plate * 0.25, 0),
				w._mat(Color(0.35, 0.36, 0.38), 0.6))
		var top: MeshInstance3D = w._add_box(root, Vector3(stud * 0.86, plate * 0.4, stud * 0.86), Vector3(0, plate * 0.7, 0),
				w._mat(Color(0.75, 0.6, 0.3), 0.35))
		top.name = "Glow"
	else:
		w._add_box(root, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
				w._mat(Color(0.38, 0.36, 0.42), 0.6))
		var cone := CylinderMesh.new()
		cone.top_radius = stud * 0.36
		cone.bottom_radius = stud * 0.1
		cone.height = plate * 1.2
		var mi := MeshInstance3D.new()
		mi.name = "Glow"
		mi.mesh = cone
		mi.material_override = w._mat(Color(0.8, 0.55, 0.85), 0.4)
		mi.position = Vector3(0, plate * 3.5, 0)
		root.add_child(mi)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var g := node.get_node_or_null("Glow") as MeshInstance3D
	if g != null:
		w.set_glow(g, 3.0 * int(d.out) / float(LEVEL))


static func readout(_w, _c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match d.item:
		&"weight_plate":
			out.append("weighs %d (a body 5, a dropped stack 1)" % int(d.out))
		&"sound_sensor":
			out.append("hears within %d m (RMB)" % int(SOUND_REACH[clampi(int(d.setting), 0, 2)]))
			if d.has("last"):
				out.append("last heard: %s" % d.last)
		&"pressure_tile":
			out.append("pressed by %s (RMB)" % WHO_NAMES[clampi(int(d.get("who", 0)), 0, 2)])
		&"motion_sensor":
			out.append("sees %s (shift + RMB)" % WHO_NAMES[clampi(int(d.get("who", 0)), 0, 2)])
	return out


static func save_extra(d: Dictionary, e: Dictionary) -> void:
	if d.has("who"):
		e["who"] = int(d.who)


static func restore_extra(d: Dictionary, e: Dictionary) -> void:
	if e.has("who"):
		d["who"] = int(e.who)
