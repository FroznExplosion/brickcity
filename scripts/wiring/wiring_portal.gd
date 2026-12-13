class_name WiringPortal
extends RefCounted
## Teleporters (Docs/MineWiring.md 43, 44): the portal (a standing doorway)
## and the teleport pad. Never names MineWiring: `w` is the wiring, untyped.
##
##   portal     a doorway 3 studs wide (its footprint across its facing), 5
##              courses tall, facing a way: whatever goes into its opening
##              comes out of the FRONT of the next portal or pad on its
##              channel.
##   pad        a 2 x 2 tile: whatever stands on it goes.
##
## Channel: two antenna colours, as the wireless (RMB the first, shift + RMB
## the second). On one channel the ends go round in a ring in the order they
## were laid (`order`). The player, creatures, dropped items (keeping their
## speed, turned as the doorways are turned) and rolling boulders cross. One
## that arrives must leave the end's volume before it can go again (no
## ping-pong). The wrench turns a doorway. Power: with nothing wired to it,
## always on; with a wire or a part touching it, only while that powers it
## (a lever, a keyhole, a timer opens the way). Arriving gives a pulse of
## PULSE ticks out of every side.
##
## The far end not loaded: the player's jump waits for it (the host's
## `portal_jump`, section 44.2); creatures and items wait in its inbox
## (section 44.4).

const PULSE := 5
const COURSE := 3
const N := 8
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]

## A probe's movers: () -> [{"id", "kind", "pos" (terrain frame), "vel"}].
static var movers_fn := Callable()
## A probe's send: (mover, feet, vel, dir) -> void, instead of moving it.
static var send_fn := Callable()
## A probe's "is the ground at `pos` loaded": (pos) -> bool.
static var loaded_fn := Callable()


static func is_portal(item: StringName) -> bool:
	return item == &"portal"


static func is_pad(item: StringName) -> bool:
	return item == &"teleport_pad"


static func is_tele(item: StringName) -> bool:
	return is_portal(item) or is_pad(item)


static func on_place(w, _c: Vector3i, d: Dictionary) -> void:
	if not is_tele(d.item):
		return
	w.portal_order += 1
	d["order"] = w.portal_order
	d["inside"] = {}
	d.timer = 1


## The other ends of its channel, in laying order, itself included.
static func ring(w, d: Dictionary) -> Array:
	var out := []
	for c in w.devices:
		var o: Dictionary = w.devices[c]
		if is_tele(o.item) and int(o.setting) == int(d.setting):
			out.append(c)
	out.sort_custom(func(a, b) -> bool: return int(w.devices[a].order) < int(w.devices[b].order))
	return out


## The end after `c` on its ring, or null (alone on its channel).
static func next_of(w, c: Vector3i):
	var r := ring(w, w.devices[c])
	if r.size() < 2:
		return null
	return r[(r.find(c) + 1) % r.size()]


## Is it working: always when nothing is wired to it, else while powered.
static func working(w, c: Vector3i, _d: Dictionary) -> bool:
	if w.power_in(c) > 0:
		return true
	for s in SIDES:
		if bool(w.side_input(c, s)[1]):
			return false
	return true


## The box a mover must be in to go (terrain frame).
static func volume(w, c: Vector3i, d: Dictionary) -> AABB:
	var box: AABB = w.device_box(c)
	if is_pad(d.item):
		return AABB(box.position, Vector3(box.size.x, box.size.y + 1.0, box.size.z))
	var f := Vector3(SIDES[clampi(int(d.facing), 0, 3)])
	var deep := Vector3(absf(f.x), 0, absf(f.z)) * 0.45
	return AABB(box.position - deep + Vector3(0, w._plate, 0), box.size + deep * 2.0 - Vector3(0, w._plate * 2.0, 0))


## Where something coming out of `c` lands: {"feet", "dir"} (terrain frame).
static func exit_of(w, c: Vector3i, d: Dictionary) -> Dictionary:
	var box: AABB = w.device_box(c)
	var mid := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	if is_pad(d.item):
		return {"feet": mid + Vector3(0, box.size.y + 0.02, 0), "dir": Vector3.ZERO}
	var f := Vector3(SIDES[clampi(int(d.facing), 0, 3)])
	return {"feet": mid + f * (w._stud * 0.5 + 0.55) + Vector3(0, w._plate * 0.0, 0), "dir": f}


## The yaw that turns a move INTO `src` (against its front) into one OUT of
## `dst` (along its front). Pads turn nothing.
static func turn_between(w, src: Dictionary, dst: Dictionary) -> float:
	if not is_portal(src.item) or not is_portal(dst.item):
		return 0.0
	var a := Vector3(-SIDES[clampi(int(src.facing), 0, 3)])
	var b := Vector3(SIDES[clampi(int(dst.facing), 0, 3)])
	return atan2(-b.z, b.x) - atan2(-a.z, a.x)


# ---------------------------------------------------------------------------
# The tick (MineWiring._evaluate)

static func evaluate(w) -> void:
	var movers: Array = movers_fn.call() if movers_fn.is_valid() else gather(w)
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_tele(w.devices[c].item):
			continue
		var d: Dictionary = w.devices[c]
		if int(d.get("pulse", 0)) > 0:
			d.pulse = int(d.pulse) - 1
			if int(d.pulse) == 0:
				d.out = 0
				w._show_device(c)
		var on := working(w, c, d)
		if on != bool(d.on):
			d.on = on
			w._show_device(c)
		var vol := volume(w, c, d)
		var inside: Dictionary = d.get("inside", {})
		# What arrived since its last look counts as inside already (it may
		# have been sent here earlier in this very tick).
		var now: Dictionary = (d.get("incoming", {}) as Dictionary).duplicate()
		for id in now:
			inside[id] = true
		d["incoming"] = {}
		for m in movers:
			if not vol.has_point(m.pos):
				continue
			now[m.id] = true
			if inside.has(m.id) or not on:
				continue
			var dst = next_of(w, c)
			if dst == null:
				continue
			send(w, c, dst, m)
		d["inside"] = now


## `m` goes from `src` to `dst`.
static func send(w, src: Vector3i, dst: Vector3i, m: Dictionary) -> void:
	var sd: Dictionary = w.devices[src]
	var dd: Dictionary = w.devices[dst]
	var ex := exit_of(w, dst, dd)
	var yaw := turn_between(w, sd, dd)
	var vel: Vector3 = (m.vel as Vector3).rotated(Vector3.UP, yaw)
	var dir: Vector3 = ex.dir
	if dir == Vector3.ZERO:
		dir = Vector3(vel.x, 0, vel.z).normalized() if Vector2(vel.x, vel.z).length() > 0.1 else Vector3.ZERO
	# It arrives inside the far end: it must leave before it goes again.
	var din: Dictionary = dd.get("incoming", {})
	din[m.id] = true
	dd["incoming"] = din
	dd.out = 15
	dd["pulse"] = PULSE
	dd["arrived"] = int(dd.get("arrived", 0)) + 1
	sd["sent"] = int(sd.get("sent", 0)) + 1
	w._show_device(dst)
	w._logic_dirty = true
	if send_fn.is_valid():
		send_fn.call(m, ex.feet, vel, dir)
		return
	_move(w, m, ex.feet, vel, dir, yaw)


## Everything that can go through, from the host (terrain frame).
static func gather(w) -> Array:
	var out := []
	var host = w.host
	if host == null:
		return out
	if host.has_method("player_feet_local"):
		var f: Vector3 = host.player_feet_local()
		if f != Vector3.INF and not bool(host.get("portal_busy")):
			var v := Vector3.ZERO
			if bool(host.get("on_foot")) and host.get("pawn") != null and host.pawn.body != null:
				v = (host as Node3D).global_transform.basis.inverse() * host.pawn.body.velocity
			out.append({"id": "player", "kind": "player", "pos": f + Vector3(0, 0.3, 0), "vel": v, "ref": null})
	var mm = host.get("mobs")
	if mm != null and is_instance_valid(mm):
		for mob in mm.mobs:
			if mob == null or not is_instance_valid(mob) or mob.is_dead() or bool(mob.get("far")) or mob.get("pawn") == null:
				continue
			var f2: Vector3 = mob.feet()
			if f2 == Vector3.INF:
				continue
			var v2: Vector3 = (host as Node3D).global_transform.basis.inverse() * mob.pawn.body.velocity
			out.append({"id": mob.get_instance_id(), "kind": "mob", "pos": f2 + Vector3(0, 0.3, 0), "vel": v2, "ref": mob})
	if w.drops != null:
		for e in w.drops.drops:
			out.append({"id": e.node.get_instance_id() if is_instance_valid(e.node) else hash(e), "kind": "drop",
					"pos": e.pos, "vel": e.vel, "ref": e})
	for ch in (w as Node).get_children():
		if ch is WiringBoulder:
			out.append({"id": ch.get_instance_id(), "kind": "ball", "pos": (ch as Node3D).position,
					"vel": (w as Node3D).global_transform.basis.inverse() * (ch as RigidBody3D).linear_velocity, "ref": ch})
	return out


## Move it for real (terrain frame in, the host's frames out).
static func _move(w, m: Dictionary, feet: Vector3, vel: Vector3, dir: Vector3, yaw: float) -> void:
	var host = w.host
	var to_g: Transform3D = (w as Node3D).global_transform
	match str(m.kind):
		"player":
			if host != null and host.has_method("portal_jump"):
				host.portal_jump(feet, dir, vel, yaw)
		"mob":
			var mob = m.ref
			if is_instance_valid(mob) and mob.pawn != null:
				mob.pawn.place(to_g * feet + to_g.basis.y * 0.05)   # by the feet
				mob.pawn.body.velocity = to_g.basis * vel
				mob.last_feet = feet
				if mob.has_method("stop"):
					mob.stop()
		"drop":
			var e: Dictionary = m.ref
			e.pos = feet + Vector3(0, 0.3, 0)
			e.vel = vel
			e.rest = false
			if is_instance_valid(e.node):
				(e.node as Node3D).position = e.pos
		"ball":
			var b := m.ref as RigidBody3D
			if is_instance_valid(b):
				b.position = feet + Vector3(0, WiringBoulder.RADIUS + 0.05, 0)
				b.linear_velocity = to_g.basis * vel


# ---------------------------------------------------------------------------
# RMB, looks, readout, saving

## RMB: the first colour; shift + RMB ("use2"): the second. (The wrench's
## turn is MineWiring's own: a doorway's facing.)
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	@warning_ignore("integer_division")
	var a := int(d.setting) / N
	var b := posmod(int(d.setting), N)
	if how == "use2":
		b = (b + 1) % N
	else:
		a = (a + 1) % N
	d.setting = a * N + b
	w._show_device(c)
	return true


static func build(w, root: Node3D, item: StringName, box: AABB, facing: int) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var stone: StandardMaterial3D = w._mat(Color(0.28, 0.26, 0.32), 0.6)
	var swirl := StandardMaterial3D.new()
	swirl.albedo_color = Color(0.55, 0.3, 0.95, 0.55)
	swirl.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	swirl.cull_mode = BaseMaterial3D.CULL_DISABLED
	swirl.emission_enabled = true
	swirl.emission = Color(0.55, 0.3, 0.95)
	swirl.emission_energy_multiplier = 1.5
	swirl.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if is_pad(item):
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
		w._add_box(root, Vector3(box.size.x * 0.98, plate * 0.7, box.size.z * 0.98), Vector3(0, plate * 0.35, 0), stone)
		var g: MeshInstance3D = w._add_box(root, Vector3(box.size.x * 0.7, plate * 0.1, box.size.z * 0.7), Vector3(0, plate * 0.75, 0), swirl)
		g.name = "Swirl"
	else:
		# Two posts and a lintel (with colliders: the opening has none).
		var turn := Node3D.new()
		turn.name = "Turn"
		turn.rotation.y = WiringTraps._yaw(facing)
		root.add_child(turn)
		var h: float = box.size.y
		var wide := stud * 3.0
		for sz in [-1, 1]:
			var post := StaticBody3D.new()
			post.collision_layer = Layers.WORLD
			post.collision_mask = 0
			var ps := CollisionShape3D.new()
			var pb := BoxShape3D.new()
			pb.size = Vector3(stud * 0.9, h, stud * 0.5)
			ps.shape = pb
			ps.position = Vector3(0, h * 0.5, sz * (wide * 0.5 - stud * 0.25))
			post.add_child(ps)
			turn.add_child(post)
			w._add_box(turn, pb.size, ps.position, stone)
		w._add_box(turn, Vector3(stud * 0.9, plate * 1.5, wide), Vector3(0, h - plate * 0.75, 0), stone)
		var g2: MeshInstance3D = w._add_box(turn, Vector3(stud * 0.08, h - plate * 1.6, wide - stud * 1.0),
				Vector3(0, (h - plate * 1.6) * 0.5 + plate * 0.1, 0), swirl)
		g2.name = "Swirl"
	var ant := Node3D.new()
	ant.name = "Ants"
	ant.position = Vector3(0, box.size.y + plate * 0.4, 0)
	root.add_child(ant)
	for i in 2:
		var a: MeshInstance3D = w._add_box(ant, Vector3(stud * 0.25, plate * 0.6, stud * 0.25), Vector3((i - 0.5) * stud * 0.4, 0, 0),
				w._mat(WiringLinks.COLOURS[0], 0.4))
		a.name = "A%d" % i


static func show(w, d: Dictionary, node: Node3D) -> void:
	var turn := node.get_node_or_null("Turn") as Node3D
	if turn != null:
		turn.rotation.y = WiringTraps._yaw(int(d.facing))
	var sw := (node.get_node_or_null("Swirl") if is_pad(d.item) else node.get_node_or_null("Turn/Swirl")) as MeshInstance3D
	if sw != null:
		sw.visible = bool(d.on)
		if int(d.out) > 0:
			w.set_glow(sw, 4.0)
		else:
			w.set_glow(sw, 1.5)
	@warning_ignore("integer_division")
	var a := int(d.setting) / N
	var b := posmod(int(d.setting), N)
	for i in 2:
		var m := node.get_node_or_null("Ants/A%d" % i) as MeshInstance3D
		if m != null:
			w.set_colour(m, WiringLinks.COLOURS[a if i == 0 else b])


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_tele(d.item):
		return out
	out.append("channel %s (RMB, shift + RMB)" % WiringLinks.channel_name(int(d.setting)))
	var n := ring(w, d).size()
	out.append("alone on its channel" if n < 2 else "%d on its channel" % n)
	out.append("open" if bool(d.on) else "shut: wired and unpowered")
	return out


static func save_extra(d: Dictionary, e: Dictionary) -> void:
	if is_tele(d.item):
		e["order"] = int(d.get("order", 0))


static func restore_extra(w, d: Dictionary, e: Dictionary) -> void:
	if is_tele(d.item):
		d["order"] = int(e.get("order", d.get("order", 0)))
		w.portal_order = maxi(int(w.portal_order), int(d.order))
