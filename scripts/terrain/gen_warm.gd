class_name GenWarm
extends RefCounted

## THE GENERATOR'S FIRST ASKS, ON A WORKER (Docs/TerrainGen2.md 19).
##
## A column's ground needs its continent's river network (~40-80 ms to build)
## and its rill patch (~14-21 ms, 256 studs square). The first thread to ask
## builds them. The tiles bake on workers, but the trees (out to 420 m) and
## the sea currents (out to ~640 m) ask from the main thread, beyond the
## tiles, so they used to build patches inside a frame: a hitch.
##
## `ready(rect)` answers whether the networks and patches over a rect (studs)
## are built; if not, it starts a worker that builds them (a few at a time)
## and answers false, so the caller does that rect later.

## Workers building at once: the tile bakes share the pool.
const MAX_TASKS := 2
## Rects known built, kept up to this many (then forgotten: asking again
## starts a worker that finds them kept, a frame's delay).
const KEEP := 4096

static var _done := {}
static var _tasks := {}
static var _seed := 0


## True when every river network and rill patch over `rect` (studs) is built.
static func ready(rect: Rect2i) -> bool:
	var s := int(BrickTerrain.get_seed())
	if s != _seed:
		_seed = s
		_done.clear()
	var key := Vector4i(rect.position.x, rect.position.y, rect.size.x, rect.size.y)
	if _done.has(key):
		return true
	if _tasks.has(key):
		var id: int = _tasks[key]
		if not WorkerThreadPool.is_task_completed(id):
			return false
		WorkerThreadPool.wait_for_task_completion(id)
		_tasks.erase(key)
		if _done.size() >= KEEP:
			_done.clear()
		_done[key] = true
		return true
	if _tasks.size() >= MAX_TASKS:
		# Finished ones still count until asked again: look at them now.
		for k in _tasks.keys():
			if WorkerThreadPool.is_task_completed(_tasks[k]):
				WorkerThreadPool.wait_for_task_completion(_tasks[k])
				_tasks.erase(k)
				_done[k] = true
		if _tasks.size() >= MAX_TASKS:
			return false
	var mid := rect.get_center()
	# A tree's trunk takes x + 1, z + 1: a stud of margin.
	@warning_ignore("integer_division")
	var r := maxi(rect.size.x, rect.size.y) / 2 + 2
	var mx := mid.x
	var mz := mid.y
	_tasks[key] = WorkerThreadPool.add_task(func() -> void: BrickTerrain.warm_gen(mx, mz, r), false, "gen warm")
	return false


## Waits for every worker started (a world being torn down, a gate's end).
static func finish() -> void:
	for k in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[k])
	_tasks.clear()
