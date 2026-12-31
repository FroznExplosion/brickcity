class_name TerrainFarIslands
extends Node3D
## FLOATING ISLANDS PAST THE NEAR PIECES (Docs/TerrainGen2.md 23): the near
## pieces (TerrainIslands) reach `radius` tiles (~112 m); past that an island
## was not drawn at all and popped in. Here each tile holding an island,
## out to `far_radius` tiles, is a coarse box mesh of its own
## (BrickTerrain.build_far_island, a `step`-stud sample, far-ground shading),
## baked on a worker.
##
## SHADOWS: the near pieces cast none (the ground bakes no sun shadow and the
## pieces' meshes are dear in every cascade). These boxes cast the islands'
## shadow instead: drawn and casting past the near pieces, and SHADOW ONLY
## where a near piece is drawn (TerrainIslands.drawn_at), so an island
## always throws its shadow on the ground under it.

## Tiles round the eye's tile with far islands (a square).
@export var far_radius := 40
## Studs between samples: near the near pieces, and past `coarse_from` tiles.
@export var step := 4
@export var coarse_step := 8
@export var coarse_from := 24
@export var max_in_flight := 2
## Cast the sun's shadow (`-- --no-island-shadows`: none, A/B).
@export var shadows := true

var near: TerrainIslands = null
var built := 0
var bake_ms_sum := 0.0

var _material: Material = null
## Vector2i tile -> MeshInstance3D, or null (no island there).
var _tiles := {}
## Task id -> [its tiles, holder (tile -> bake, or null: no island)].
var _tasks := {}
## Tiles in a task (no main-thread island_window: 5,445 tiles known on the
## island walk cost the main thread ~0.7 ms a frame).
const BATCH := 48
var _queued := {}
var _want: Array[Vector2i] = []
var _centre := Vector2i(1 << 30, 0)
var _frame := 0


func setup(material: Material) -> void:
	_material = material


static func tile_of(p: Vector3) -> Vector2i:
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	return Vector2i(floori(p.x / tile_m), floori(p.z / tile_m))


## Each frame, with the eye in the terrain frame.
func follow(eye: Vector3) -> void:
	var c := tile_of(eye)
	if c != _centre:
		_centre = c
		_plan()
	_land()
	_start()
	_frame += 1
	if _frame % 10 == 0:
		_apply_near()


func _plan() -> void:
	_want.clear()
	var r2 := far_radius * far_radius
	for dz in range(-far_radius, far_radius + 1):
		for dx in range(-far_radius, far_radius + 1):
			if dx * dx + dz * dz > r2:
				continue
			var k := _centre + Vector2i(dx, dz)
			if not _tiles.has(k) and not _queued.has(k):
				_want.append(k)
	_want.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - _centre).length_squared() < (b - _centre).length_squared())
	# Past the square (and a margin): gone.
	var lim := (far_radius + 4) * (far_radius + 4)
	for k in _tiles.keys():
		if (k - _centre).length_squared() > lim:
			if _tiles[k] != null:
				(_tiles[k] as Node).queue_free()
			_tiles.erase(k)


func _step_for(k: Vector2i) -> int:
	return step if (k - _centre).length_squared() <= coarse_from * coarse_from else coarse_step


func _start() -> void:
	while _tasks.size() < max_in_flight and not _want.is_empty():
		var batch: Array[Vector2i] = []
		var steps: Array[int] = []
		while batch.size() < BATCH and not _want.is_empty():
			var k: Vector2i = _want.pop_front()
			if _tiles.has(k) or _queued.has(k):
				continue
			batch.append(k)
			steps.append(_step_for(k))
			_queued[k] = true
		if batch.is_empty():
			return
		var holder := {}
		var id := WorkerThreadPool.add_task(func() -> void:
			for n in batch.size():
				var k: Vector2i = batch[n]
				# Most tiles hold no island: answered at once (no noise there).
				var w := BrickTerrain.island_window(k.x, k.y)
				@warning_ignore("incompatible_ternary")
				holder[k] = null if w.y < w.x else BrickTerrain.build_far_island(k.x, k.y, steps[n]), false, "far islands")
		_tasks[id] = [batch, holder]


func _land() -> void:
	for id in _tasks.keys():
		if not WorkerThreadPool.is_task_completed(int(id)):
			continue
		WorkerThreadPool.wait_for_task_completion(int(id))
		var job: Array = _tasks[id]
		_tasks.erase(id)
		var holder: Dictionary = job[1]
		for k: Vector2i in job[0]:
			_queued.erase(k)
			var d = holder.get(k)
			if d == null:
				_tiles[k] = null
				continue
			var arrays: Array = (d as Dictionary).get("mesh", [])
			bake_ms_sum += float((d as Dictionary).get("build_ms", 0.0))
			if arrays.is_empty():
				_tiles[k] = null
				continue
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
					TerrainTile.CUSTOM0_FLAGS)
			var mi := MeshInstance3D.new()
			mi.name = "FarIsland_%d_%d" % [k.x, k.y]
			mi.mesh = mesh
			mi.material_override = _material
			var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
			mi.position = Vector3(k.x * tile_m, 0.0, k.y * tile_m)
			add_child(mi)
			_tiles[k] = mi
			built += 1
			_apply_one(k, mi)


func _apply_near() -> void:
	for k in _tiles:
		if _tiles[k] != null:
			_apply_one(k, _tiles[k])


## Drawn where no near piece is; shadow only where one is.
func _apply_one(k: Vector2i, mi: MeshInstance3D) -> void:
	var ts := BrickTerrain.get_tile_studs()
	var near_drawn := near != null and near.drawn_at(k.x * ts, k.y * ts)
	if near_drawn:
		mi.visible = shadows
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	else:
		mi.visible = true
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func finish() -> void:
	for id in _tasks:
		WorkerThreadPool.wait_for_task_completion(int(id))
	_tasks.clear()
	_queued.clear()


func _exit_tree() -> void:
	finish()


## Tiles drawn, tiles known, mean bake.
func report() -> String:
	var n := 0
	var sh := 0
	for k in _tiles:
		if _tiles[k] != null:
			n += 1
			if (_tiles[k] as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				sh += 1
		pass
	return "%d far island tiles (%d shadow only under near pieces, %d tiles known), %d baking, bake mean %.1f ms" % [
			n, sh, _tiles.size(), _tasks.size(), bake_ms_sum / maxf(1.0, float(built))]
