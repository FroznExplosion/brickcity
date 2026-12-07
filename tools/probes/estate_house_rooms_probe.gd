extends SceneTree

## EstateRooms: the house's contents streamed by room (Docs/EstateHouse.md
## 9.13), headless:
##
##     godot --headless --path . --script res://tools/probes/estate_house_rooms_probe.gd
##
## The hub layout (a foyer and the east wing). Checks:
##   - far away nothing is up: no furniture laid, no lamp light on;
##   - standing in the foyer: the foyer is up, its furniture laid where the
##     build says, its lamps lit;
##   - a room the eye left lingers LINGER_MS, then goes: its furniture released;
##   - a room's lamps light only when its circuit is on AND it is up.

var _pass := 0
var _fail := 0


func check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("estate_house_rooms_probe")
	var level := (load("res://scenes/estate/estate_level.tscn") as PackedScene).instantiate() as EstateLevel
	level.layout_name = "hub"
	level.play = true
	root.add_child(level)
	await process_frame
	var rooms: EstateRooms = level.wings[0].rooms
	var lamps: EstateLamps = level.wings[0].lamps
	check(rooms.rooms.has("foyer") and rooms.rooms.has("east"), "rooms foyer and east")
	check((rooms.rooms.foyer.furniture as Array).size() == 4 and (rooms.rooms.east.lamps as Array).size() == 2,
			"furniture and lamps sorted into their rooms")
	var t := 100000
	var far := level.point("spawn") + Vector3(0, 0, 200)
	rooms.apply(rooms.choose(far, [], t), t)
	check(not rooms.is_up("foyer") and not rooms.is_up("east") and rooms.laid_count == 0, "far away: nothing up")
	check(not (lamps.lamps.foyer_l1.light as OmniLight3D).visible, "far away: no lamp lit")
	var bricks_before := level.bricks.world.get_memory_report().get("chunks", 0) as int
	var inside := level.point("relic_brickwell") + Vector3(0, 0.5, 2.0)
	t += 250
	rooms.apply(rooms.choose(inside, [], t), t)
	check(rooms.is_up("foyer"), "in the foyer: it is up")
	check(rooms.laid_count >= 4, "its furniture laid (%d pieces)" % rooms.laid_count)
	var bricks_after := level.bricks.world.get_memory_report().get("chunks", 0) as int
	check(bricks_after > bricks_before, "furniture chunks in the bricks (%d -> %d)" % [bricks_before, bricks_after])
	check((lamps.lamps.foyer_l1.light as OmniLight3D).visible, "its lamps lit")
	var chair: Dictionary = (rooms.rooms.foyer.furniture as Array).filter(func(f) -> bool: return f.id == "foyer_chair_1")[0]
	# DefenseBricks.lay centres the footprint on the spot: compare the footprint's middle.
	var xf := level.bricks.world.get_chunk_transform(int(chair.laid.chunk))
	var dims: Vector3i = chair.laid.dims
	var stud := BrickWorld.get_stud_metres()
	var chair_at := xf * Vector3(dims.x * stud * 0.5, 0.0, dims.z * stud * 0.5)
	var shell0: EstateShell = level.wings[0].shell
	var cell := BrickWorld.get_cell_size()
	var want: Vector3 = shell0.global_transform * (shell0.cell_position(Vector3i(22, 4, 30))
			+ Vector3(cell.x, 0.0, cell.z) * 0.5)
	check(chair_at.distance_to(want) < 0.8, "a chair stands where the build says (%.2f m off)" % chair_at.distance_to(want))
	level.set_circuit("foyer", false)
	check(not (lamps.lamps.foyer_l1.light as OmniLight3D).visible, "fuse out: the up room's lamps go dark")
	level.set_circuit("foyer", true)
	# Leave: lingers, then goes.
	t += 250
	rooms.apply(rooms.choose(far, [], t), t)
	check(rooms.is_up("foyer"), "just left: it lingers")
	t += EstateRooms.LINGER_MS + 100
	rooms.apply(rooms.choose(far, [], t), t)
	check(not rooms.is_up("foyer") and rooms.laid_count == 0, "after the linger: down, furniture released")
	check(not (lamps.lamps.foyer_l1.light as OmniLight3D).visible, "and its lamps out")
	# Furniture state: a hit piece asks to be broken; broken is never laid again.
	t += 250
	rooms.apply(rooms.choose(inside, [], t), t)
	var table := rooms.find_furniture("foyer_table")
	var w := level.bricks.world
	var before := w.get_alive_block_count(int(table.laid.chunk))
	var tx := w.get_chunk_transform(int(table.laid.chunk))
	w.apply_hit(int(table.laid.chunk), tx * Vector3(0.5, 0.3, 0.5), 0.4)
	rooms.check_hits()
	check(w.get_alive_block_count(int(table.laid.chunk)) < before and rooms.furniture_look("foyer_table") == "broken",
			"a hit table asks to be broken (no committer: broken at once)")
	t += EstateRooms.LINGER_MS + 500
	rooms.apply(rooms.choose(far, [], t), t)
	t += 250
	rooms.apply(rooms.choose(inside, [], t), t)
	check((rooms.find_furniture("foyer_table").laid as Dictionary).is_empty() and rooms.laid_count == 7,
			"back in the room: the broken table is not laid again (%d pieces)" % rooms.laid_count)
	rooms.show_furniture("foyer_table", "intact")
	check(not (rooms.find_furniture("foyer_table").laid as Dictionary).is_empty(), "mended: laid again")
	var asked := []
	level.set_commit(func(op: String, args: Array) -> void: asked.append([op, args]))
	var chair2 := rooms.find_furniture("foyer_chair_2")
	var cx := w.get_chunk_transform(int(chair2.laid.chunk))
	w.apply_hit(int(chair2.laid.chunk), cx * Vector3(0.3, 0.3, 0.3), 0.4)
	rooms.check_hits()
	check(asked.size() == 1 and asked[0][0] == "furniture_set" and rooms.furniture_look("foyer_chair_2") == "intact",
			"with a committer the hit only asks (%s)" % str(asked))
	check(level.furniture_with("east_piano") == rooms, "furniture_with finds a piece")
	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
