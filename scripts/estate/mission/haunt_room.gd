class_name HauntRoom
extends Node3D
## One room of the haunted house that wakes (Docs/HauntRun.md 10.3), as in
## Luigi's Mansion: DORMANT until disturbed, then AWAKE -- the doors lock and every
## resident ghost fights at once -- then CLEARED when the last is put down: the
## doors open and the lights come on for good.
##
## Dormant, the residents sit still as furniture (BaseGhost.set_dormant) with
## their behaviour off. Every so often, while the player is near, one gives a
## TELL: a twitch, as if knocked. A watchful player can strike first.
##
## What wakes it: the player walking up to a TRIGGER (the piano, the wardrobe), or
## any resident being hit (striking first wakes the room too).
##
## Locked doors are brick builds laid across the doorways (DefenseBricks.lay), so
## they stop the player and the ghosts' pieces alike. While awake, residents are
## kept inside the room's bounds: ghosts move by setting their position and would
## otherwise drift through a wall.
##
## The room owns no ghost: the scene makes them and hands them in (`add_resident`).
##
## Co-op (Docs/EstateNet.md 6): the host decides. Waking, clearing and tells are
## commands (`room_set`, `room_tell`) that every machine applies the same way
## (`apply_state`, `apply_tell`); triggers, hits and the bounds clamp are read
## on the host only. The scene routes the commands here. Solo is a host.

signal woke(why: String)
signal cleared
## A dormant resident gave itself away.
signal tell(ghost: BaseGhost)

enum State { DORMANT, AWAKE, CLEARED }

## Seconds between tells, and how near the player must be for one.
const TELL_EVERY := Vector2(2.5, 5.0)
const TELL_RANGE := 14.0
## Light energy when cleared, and the flicker while awake.
const LIGHT_ON := 2.2
const LIGHT_AWAKE := 0.35

var state := State.DORMANT
## The room's floor box, world space: residents are kept inside it while awake.
var bounds := AABB()
## Doorways: {at: Vector3 (floor centre), along: Vector3 (the opening's width
## direction), width: float (metres)}.
var doors: Array = []
var lights: Array[OmniLight3D] = []
var bricks: DefenseBricks
## Every player's body (-> Array[Node3D]); tells and triggers read where they are.
var players := Callable()
## The co-op link: the host decides, everyone applies (EstateNet).
var net: EstateNet

var residents: Array[BaseGhost] = []
## {at: Vector3, radius: float, label: String}
var triggers: Array = []
var tells := 0
var why_woke := ""

var _behaviours := {}       # BaseGhost -> GhostBehavior
var _ids := {}              # BaseGhost -> the scene's ghost id (the same on every machine)
var _bars: Array = []       # laid door bars (DefenseBricks.lay dicts)
var _tell_in := 3.0
var _rng := RandomNumberGenerator.new()
var _t := 0.0


func _ready() -> void:
	_rng.seed = hash(name)
	_tell_in = _rng.randf_range(TELL_EVERY.x, TELL_EVERY.y)
	_set_lights(0.0)


## A ghost that lives here, and the behaviour that fights for it. Put dormant.
## `id` names it on every machine (the scene's ghost id).
func add_resident(g: BaseGhost, b: GhostBehavior, id: int = -1) -> void:
	residents.append(g)
	_behaviours[g] = b
	_ids[g] = id
	g.set_dormant(true)
	b.set_process(false)
	g.banished.connect(func(_at: Vector3) -> void: _gone(g))
	g.captured.connect(func(_at: Vector3) -> void: _gone(g))
	g.tree_exiting.connect(func() -> void: _gone(g))


## A light of the room's: dark while dormant, stuttering awake, on when cleared.
func add_light(l: OmniLight3D) -> void:
	lights.append(l)
	_set_lights([0.0, LIGHT_AWAKE, LIGHT_ON][state])


func add_trigger(at: Vector3, radius: float, label: String) -> void:
	triggers.append({"at": at, "radius": radius, "label": label})


func is_dormant() -> bool:
	return state == State.DORMANT


func is_awake() -> bool:
	return state == State.AWAKE


func is_cleared() -> bool:
	return state == State.CLEARED


func is_locked() -> bool:
	return not _bars.is_empty()


func alive_residents() -> Array[BaseGhost]:
	var out: Array[BaseGhost] = []
	for g in residents:
		if is_instance_valid(g) and g.phase != BaseGhost.Phase.GONE:
			out.append(g)
	return out


func _decides() -> bool:
	return net == null or net.decides()


## The one host-run function for the room's state (Docs/Estate.md 9).
func room_set(s: State, why: String = "") -> void:
	if not _decides() or s == state:
		return
	if net != null:
		net.act(&"room_set", [String(name), int(s), why])
	else:
		apply_state(s, why)


## Wake the room: lock the doors, every resident fights. Host only.
func wake(why: String) -> void:
	if state != State.DORMANT or not _decides():
		return
	room_set(State.AWAKE, why)
	if state == State.AWAKE and alive_residents().is_empty():
		_clear()


## The command, on every machine: lock or open, the lights, the residents.
## `quiet`: a joiner catching up (no signals, no tells).
func apply_state(s: State, why: String = "", quiet := false) -> void:
	if s == state:
		return
	state = s
	if net != null:
		net.state.set_value("room/" + String(name), [int(s), why])
	match s:
		State.AWAKE:
			why_woke = why
			_lock()
			_set_lights(LIGHT_AWAKE)
			for g in alive_residents():
				g.set_dormant(false)
				var b: GhostBehavior = _behaviours.get(g)
				if b != null and is_instance_valid(b):
					# The ghosts' minds run on the host; a client draws them from snapshots.
					b.set_process(_decides())
			if not quiet:
				woke.emit(why)
		State.CLEARED:
			if why_woke == "":
				why_woke = why
			_unlock()
			_set_lights(LIGHT_ON)
			if not quiet:
				cleared.emit()
		State.DORMANT:
			# Back to before it woke (a mission checkpoint loaded,
			# Docs/HauntRun.md 12.3): doors open, dark, residents still.
			why_woke = ""
			_unlock()
			_set_lights(0.0)
			for g in alive_residents():
				g.set_dormant(true)
				var b: GhostBehavior = _behaviours.get(g)
				if b != null and is_instance_valid(b):
					b.set_process(false)


func _gone(g: BaseGhost) -> void:
	residents.erase(g)
	_behaviours.erase(g)
	_ids.erase(g)
	if state == State.AWAKE and alive_residents().is_empty() and is_inside_tree():
		_clear.call_deferred()


func _clear() -> void:
	# A room whose scene is leaving (its ghosts went with it) is not cleared:
	# the act change it would start would play in a scene out of the tree.
	if not is_inside_tree():
		return
	room_set(State.CLEARED)


func _process(delta: float) -> void:
	_t += delta
	match state:
		State.DORMANT:
			if not _decides():
				return
			_check_hits()
			if state == State.DORMANT:
				_check_triggers()
			if state == State.DORMANT:
				_tick_tells(delta)
		State.AWAKE:
			# The lights stutter while the room fights.
			var e := LIGHT_AWAKE * (0.6 + 0.4 * absf(sin(_t * 7.3) * sin(_t * 2.1)))
			_set_lights(e)


func _physics_process(_delta: float) -> void:
	if state != State.AWAKE or not bounds.has_volume() or not _decides():
		return
	var lo := bounds.position + Vector3(0.5, 0.0, 0.5)
	var hi := bounds.end - Vector3(0.5, 0.0, 0.5)
	for g in alive_residents():
		var p := g.global_position
		var c := Vector3(clampf(p.x, lo.x, hi.x), p.y, clampf(p.z, lo.z, hi.z))
		if c != p:
			g.global_position = c


## Striking first wakes the room: any resident that has lost health.
func _check_hits() -> void:
	for g in alive_residents():
		if g.shell_fraction() < 1.0 or g.ghost_fraction() < 1.0:
			wake("a resident was hit")
			return


func _bodies() -> Array:
	return players.call() if players.is_valid() else []


func _check_triggers() -> void:
	for body in _bodies():
		var at: Vector3 = (body as Node3D).global_position
		for t in triggers:
			var d := Vector2(at.x - t.at.x, at.z - t.at.z).length()
			if d <= float(t.radius):
				wake(String(t.label))
				return


func _tick_tells(delta: float) -> void:
	var live := alive_residents()
	if live.is_empty():
		return
	var near := false
	for body in _bodies():
		if (body as Node3D).global_position.distance_to(bounds.get_center()) <= TELL_RANGE:
			near = true
	if not near:
		return
	_tell_in -= delta
	if _tell_in > 0.0:
		return
	_tell_in = _rng.randf_range(TELL_EVERY.x, TELL_EVERY.y)
	var g: BaseGhost = live[_rng.randi() % live.size()]
	var turn := deg_to_rad(_rng.randf_range(6.0, 12.0)) * (1.0 if _rng.randf() < 0.5 else -1.0)
	if net != null:
		net.act(&"room_tell", [String(name), int(_ids.get(g, -1)), turn])
	else:
		apply_tell(g, turn)


## The command, on every machine: one resident's jolt.
func apply_tell(g: BaseGhost, turn: float) -> void:
	if g == null or not is_instance_valid(g) or state != State.DORMANT:
		return
	# A jolt of the drawn furniture only: a quick turn and back. The body (its
	# collider, its place) does not move, and it stays dormant.
	var vis := g.get_node_or_null(^"PropVisual") as Node3D
	if vis != null:
		var tw := vis.create_tween()
		tw.tween_property(vis, "rotation:y", turn, 0.06)
		tw.tween_property(vis, "rotation:y", -turn * 0.5, 0.08)
		tw.tween_property(vis, "rotation:y", 0.0, 0.12)
	tells += 1
	tell.emit(g)


# --------------------------------------------------------------------------- doors

## A bar of bricks across each doorway, as tall as a door.
func _lock() -> void:
	if bricks == null:
		return
	for d in doors:
		var r := _bar_recipe(float(d.width))
		var along: Vector3 = (d.along as Vector3).normalized()
		var bar_basis := Basis(along, Vector3.UP, along.cross(Vector3.UP))
		_bars.append(bricks.lay(r, Transform3D(bar_basis, d.at)))


func _unlock() -> void:
	for laid in _bars:
		PhysicsServer3D.free_rid(laid.body)
		if is_instance_valid(laid.mesh):
			laid.mesh.queue_free()
		if bricks.world.is_chunk_alive(int(laid.chunk)):
			bricks.world.release_chunk(int(laid.chunk))
	_bars.clear()


## Bricks one stud deep, `width` metres long, eight courses high, running bond.
static func _bar_recipe(width: float) -> BuildRecipe:
	var r := BuildRecipe.new()
	r.name = "Haunt door bar"
	r.kind = "building"
	var studs := maxi(ceili(width / BrickWorld.get_stud_metres()), 2)
	var dark := HauntFurniture.colour("black", 3)
	var red := HauntFurniture.colour("red", 4)
	for course in 8:
		var x := 0 if course % 2 == 0 else 1
		var c := dark if course % 2 == 0 else red
		if course % 2 == 1:
			r.add("brick_1x1", Vector3i(0, course * 3, 0), c)
		while x + 4 <= studs:
			r.add("brick_1x4_x", Vector3i(x, course * 3, 0), c)
			x += 4
		while x < studs:
			r.add("brick_1x1", Vector3i(x, course * 3, 0), c)
			x += 1
	return r


func _set_lights(energy: float) -> void:
	for l in lights:
		if is_instance_valid(l):
			l.light_energy = energy
			l.visible = energy > 0.0
