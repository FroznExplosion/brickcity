extends SceneTree

## Rooms from the workshop's rooms tool (Docs/EstateHouse.md 9.16), headless:
##
##     godot --headless --path . --script res://tools/probes/estate_house_spaces_probe.gd
##
## The test wing with its hand room box taken away, the room found instead as
## the rooms tool (O) finds it (StructureSpaces.find_space from a cell on the
## floor, recorded with record_space into meta.structure.spaces). Then:
##   - EstateRooms makes a room of the space ("parlour_0"), its exact floor;
##   - the wing's furniture and its lamp are in it;
##   - a piece standing outside the walls is in no room;
##   - the room streams in round an eye inside it.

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
	print("estate_house_spaces_probe")
	var r := BuildRecipe.load_from("res://content/estate/builds/house/test_wing.json")
	(r.meta.estate as Dictionary).erase("rooms")
	# A piece outside the walls.
	(r.meta.estate.furniture as Array).append({"id": "outside_chair", "kind": "chair", "at": [30, 1, 8], "turn": 0})
	# Find the room as the rooms tool does.
	var w := BrickWorld.new()
	var pal := TowerRecipe.bake_palette(w)
	var dims := r.chunk_dims() + Vector3i(2, 4, 2)
	var c := w.create_chunk(Vector3i.ZERO, dims)
	r.build(w, c, pal, false)
	var at_of := StructureSpaces.frames_reader(w, [c])
	# As the workshop's rooms tool reads a cell (WorkshopSpaces._cell_kind).
	var reader := func(cell: Vector3i) -> int:
		var at: Vector2i = at_of.call(cell)
		if at.y < 0:
			return StructureSpaces.Cell.AIR
		if BrickWorld.is_material_translucent(w.get_block_material(c, at.y)):
			return StructureSpaces.Cell.GLASS
		return StructureSpaces.Cell.SOLID
	var seed := Vector3i(12, 6, 6)
	var found := StructureSpaces.find_space(seed, reader, Vector3i.ZERO, dims)
	check(bool(found.ok), "the rooms tool's finder finds the room (%s)" % str(found.get("why", "")))
	var pair: Array = StructureSpaces.record_space(0, "parlour", 0, seed, found)
	r.meta["structure"] = {"spaces": [pair[0]], "openings": pair[1]}
	w.release_chunk(c)
	print("  space: floor_y %d, ceil_y %d, %d columns, %d openings" % [
			found.floor_y, found.ceil_y, (found.columns as Array).size(), (pair[1] as Array).size()])

	var shell := EstateShell.new()
	root.add_child(shell)
	shell.build_from(r)
	var rooms := EstateRooms.new()
	shell.add_child(rooms)
	var lamps := EstateLamps.new()
	shell.add_child(lamps)
	lamps.setup(shell, r)
	rooms.setup(shell, r, null, lamps)
	check(rooms.rooms.has("parlour_0"), "a room of the space: %s" % str(rooms.rooms.keys()))
	if rooms.rooms.has("parlour_0"):
		var room: Dictionary = rooms.rooms.parlour_0
		check((room.furniture as Array).size() == 4,
				"the wing's 4 pieces are in it, one standing in a missing tile's hole (%d)" % (room.furniture as Array).size())
		check((room.lamps as Array).size() == 1, "and its lamp")
		check(rooms.room_of(Vector3i(30, 2, 8)) == "", "a piece outside the walls is in no room")
		var eye := shell.global_transform * shell.cell_position(Vector3i(12, 8, 8))
		rooms.apply(rooms.choose(eye, [], 1000), 1000)
		check(rooms.is_up("parlour_0"), "it streams in round an eye inside it")
	shell.queue_free()
	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
