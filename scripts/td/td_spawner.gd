## td_spawner.gd — feeds a doorway. Builds bodies, attaches a [LaneAgent], releases them.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## Knows nothing about what it spawns. [member factory] is a Callable returning a Node3D,
## so this project hands it possessed props and the next hands it whatever it likes. Every
## spawner-specific decision — which prop, how tough, which element — belongs in that
## callable, not in here.
##
## Bound to the lane graph by doorway ID for the same reason objectives are: node indices
## move when a graph is edited, authored ids do not.
class_name TDSpawner
extends Node3D

signal spawned(body: Node3D, agent: LaneAgent)
## Something was released that is not a scene node — see [member release]. `at` is where.
signal released_raw(at: Vector3)
## The configured count has all been released. Not the same as "the wave is dead".
signal wave_finished
signal wave_started(count: int)

## Lane node id of the doorway this feeds, e.g. &"door_north_1". Empty = a random doorway
## is chosen per spawn, which is the quick way to drive a whole level from one spawner.
@export var door_id: StringName = &""
@export var count: int = 12
@export var interval: float = 0.8
## Held before the first body appears, so a wave siren has room to play.
@export var warmup: float = 0.0
## Metres of scatter around the doorway, so a burst does not stack on one point.
@export var spread: float = 0.6

## Required. `func() -> Node3D` — builds one body, unparented.
var factory: Callable
## Optional. `func(body: Node3D, agent: LaneAgent) -> void` — runs after the agent is
## attached and launched, for per-body wiring the factory cannot do yet (health hookups,
## the suspend seam, signal connections).
var configure: Callable
## Where spawned bodies are parented. Defaults to this spawner's parent, so bodies live
## beside it in the level rather than inside it.
var container: Node
## Optional. `func() -> Vector3` — put the body HERE instead of at a doorway.
##
## The outbreak case: bodies that come over the wall have no door to come out of, and there is
## no id clever enough to name a point that is not a lane node. With this set the spawner skips
## door resolution entirely and the body joins the nearest lane from wherever it landed, which
## is what [method LaneAgent.launch_nearest] already exists for.
var origin: Callable

## Optional. `func(at: Vector3) -> bool` — release something that is NOT a scene node.
##
## Checked before [member factory]. Returning true means "handled": no body is built, no
## [LaneAgent] is attached, and [signal released_raw] fires instead of [signal spawned].
## Returning false falls through to the ordinary node path, so one spawner can do both.
##
## Exists because a horde is not a scene. Thousands of agents belong in a C++ core as rows in
## a struct-of-arrays — no node, no `_process`, nothing for a [LaneAgent] to steer — and
## without this seam the only way to feed one from a wave is to bypass [TDSpawner] entirely
## and reimplement count, cadence, warmup, scatter and the perimeter roll a second time.
##
## The module still names nothing: it hands over a POSITION and is told whether that was
## enough.
##
##     spawner.release = func(at: Vector3) -> bool:
##         core.spawn_ghost_batch(PackedVector3Array([at]), 100.0)
##         return true
##
## A host using this must also widen [member TDWaveDirector.alive_count] — the field's live
## agent count cannot see bodies that were never nodes, so a round would otherwise clear
## while the horde is still walking.
var release: Callable

var field: TDField
## Optional. `func() -> bool` — true holds the release (its timer waits): a live cap.
var hold: Callable
## Optional. `func() -> float` — scales the release timer (slow motion, fast forward).
var time_scale: Callable

var _left: int = 0
var _timer: float = 0.0
var _running: bool = false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	if field == null:
		field = _find_field()
	if container == null:
		container = get_parent()


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func set_seed(s: int) -> void:
	_rng.seed = s


## Start releasing. `override_count` runs a differently sized wave without editing the
## exported default.
func start(override_count: int = -1) -> void:
	_left = override_count if override_count >= 0 else count
	_timer = warmup
	_running = _left > 0
	if _running:
		wave_started.emit(_left)


func stop() -> void:
	_running = false
	_left = 0


func is_running() -> bool:
	return _running


func remaining() -> int:
	return _left


func _process(delta: float) -> void:
	if not _running:
		return
	if hold.is_valid() and bool(hold.call()):
		return
	if time_scale.is_valid():
		delta *= float(time_scale.call())
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = interval
	# A failed spawn still consumes its slot: an unroutable doorway would otherwise retry
	# every interval forever.
	spawn_one()
	_left -= 1
	if _left <= 0:
		_running = false
		wave_finished.emit()


## Release one body immediately. Returns it, or null when the doorway cannot be routed
## from — which [method LaneGraph.validate] is what should have caught at author time.
func spawn_one() -> Node3D:
	if field == null:
		return null
	var from_perimeter := origin.is_valid()
	# ⚠ THE GRAPH IS ONLY NEEDED BY THE DOORWAY PATH. A perimeter release resolves its spot from
	# [member origin] and, when [member release] handles it, never builds a node or joins a lane
	# at all — so a level with no authored lanes (open ground, a moving objective) is a perfectly
	# valid thing to spawn a ring around. Requiring a graph here made every such release a silent
	# no-op: the spawner still counted the body down, so a round reported itself sending forty
	# enemies and put none in the world, then cleared because nothing was ever alive.
	if not from_perimeter and field.graph == null:
		return null
	var door := -1
	if not from_perimeter:
		door = _resolve_door()
		if door < 0:
			return null

	# WHERE first, WHAT second. The release seam needs the position and builds no node, and
	# resolving the spot before calling the factory also means a spawn that turns out to have
	# nowhere to go never constructs a body it would immediately have to free.
	var at: Vector3 = origin.call() if from_perimeter else field.graph.node_position(door)
	if spread > 0.0:
		at += Vector3(_rng.randf_range(-spread, spread), 0.0,
			_rng.randf_range(-spread, spread))

	if release.is_valid() and bool(release.call(at)):
		released_raw.emit(at)
		return null

	# Past this point a NODE is built and handed to a [LaneAgent], which needs a route. With no
	# graph there is nothing for it to join, so refuse here rather than construct a body and let
	# `launch_nearest` dereference a null graph one call later.
	if field.graph == null:
		return null
	if not factory.is_valid():
		return null
	var b: Node3D = factory.call()
	if b == null:
		return null

	var agent := LaneAgent.new()
	agent.name = "LaneAgent"
	# Before add_child: LaneAgent._ready() resolves `body` from its parent, and launching a
	# detached agent would register it against a field it has not been given yet.
	b.add_child(agent)
	agent.body = b

	var parent: Node = container if container != null else get_parent()
	parent.add_child(b)
	b.global_position = at

	# A body that came over the wall has no route to start on, so it takes the nearest one from
	# where it landed — the same call a ghost dropped somewhere odd by the vacuum beam uses.
	var launched := (agent.launch_nearest(field, _rng) if from_perimeter
		else agent.launch(field, door, _rng))
	if not launched:
		b.queue_free()
		return null
	if configure.is_valid():
		configure.call(b, agent)
	spawned.emit(b, agent)
	return b


## Empty id means "any doorway", which is how one spawner drives a whole level.
func _resolve_door() -> int:
	var g := field.graph
	if not door_id.is_empty():
		var n := g.find_node_by_id(door_id)
		if n >= 0 and g.node_kind(n) == LaneGraph.NODE_DOOR:
			return n
		return -1
	var ds := g.doors()
	if ds.is_empty():
		return -1
	return ds[_rng.randi_range(0, ds.size() - 1)]
