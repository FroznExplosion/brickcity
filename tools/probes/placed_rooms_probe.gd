extends SceneTree
## Rooms for placed builds (Docs/Workshop.md, "Rooms for placed builds"): a
## generated building inside a player build has the city's rooms, furnished as
## the workshop showed them and streamed, not furniture baked as bricks.
##   --headless --path . --script res://tools/probes/placed_rooms_probe.gd

var _pass := 0
var _fail := 0


func _ok(what: String, ok: bool, more: String = "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	print("  %s %s%s" % ["ok  " if ok else "FAIL", what, " -- " + more if more != "" else ""])


func _initialize() -> void:
	print("placed rooms probe")
	_records()
	_kept()
	_registry()
	_openings()
	_placer_and_save()
	_streaming()
	_windows()
	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)


const FIRST := {"x": 30, "z": 30, "courses": 12, "seed": 3, "program": {"office": 1}}
const SECOND := {"x": 20, "z": 30, "courses": 6, "seed": 8, "program": {"bedroom": 1}}


## Two generated buildings, the first not at the build's corner, with the
## author's own plate setting where the build starts.
func _recipe() -> BuildRecipe:
	var r := BuildRecipe.new()
	r.name = "placed rooms"
	r.add("plate_4x4", Vector3i(-3, 2, 5), 2)
	r.add_tower(Vector3i(6, 2, 7), FIRST)
	r.add_tower(Vector3i(50, 2, 9), SECOND)
	return r


func _city() -> BuildingRegistry:
	var w := BrickWorld.new()
	return BuildingRegistry.new(w, TowerRecipe.bake_palette(w))


## The furniture the workshop bakes for a generated building: {cell of the
## recipe -> true} for each part's corner.
func _baked(r: BuildRecipe) -> Dictionary:
	var flat := TowerBlockout.flatten(r)
	var out := {}
	for i in flat.size():
		if flat.role_of(i) != BuildRecipe.Role.STRUCTURE:
			out[[flat.cell_of(i), flat.part_of(i)]] = true
	return out


func _records() -> void:
	print("[probe] what the city is given")
	var r := _recipe()
	var full := TowerBlockout.flatten(r)
	var city := TowerBlockout.flatten(r, true)
	_ok("the workshop's flatten furnishes in bricks, as it did", full.laid_towers.is_empty()
			and full.interior_count() > 0, "%d interior" % full.interior_count())
	_ok("the city's leaves the furniture out", city.interior_count() == 0
			and city.size() == full.size() - full.interior_count(), "%d and %d" % [city.size(), full.size()])
	_ok("and keeps both generated buildings as records", city.laid_towers.size() == 2
			and city.towers.is_empty())
	_ok("flattened again it is itself (every copy placed is one template)",
			TowerBlockout.flatten(city, true) == city)
	var bare := BuildRecipe.new()
	bare.add_tower(Vector3i.ZERO, {"x": 30, "z": 30, "courses": 6, "furnish": false})
	var b2 := TowerBlockout.flatten(bare, true)
	_ok("Furnish off stays unfurnished: no rooms", b2.laid_towers.is_empty() and b2.size() > 0)
	var multi := _recipe()
	multi.add_frame(1, Vector3i.ZERO)
	multi.add("brick_2x2", Vector3i(0, 40, 0), 3, 1)
	var m := TowerBlockout.flatten(multi, true)
	_ok("a build of several frames keeps its furniture as bricks", m.laid_towers.is_empty()
			and m.interior_count() == full.interior_count())
	_ok("nothing about rooms is in a file the workshop saves", not r.to_dict().has("laid_towers"))


## What the author stood on a generated table needs the table.
func _kept() -> void:
	print("[probe] the author's bricks and the furniture")
	var r := _recipe()
	var p := TowerBlockout.normalised(FIRST)
	var item := {}
	var room_of: Room = null
	var index := -1
	for room in TowerBlockout.rooms_in(p):
		var items := RoomManifest.items_for(room)
		if not items.is_empty():
			room_of = room
			index = 0
			item = items[0]
			break
	var full := TowerBlockout.flatten(r)
	# The top of one of its bricks, in the recipe's cells.
	var at := (item.cell as Vector3i) + Vector3i(6, 2, 7)
	var part: Array = RoomManifest.parts_of(item.type)[0]
	var top := at + (part[1] as Vector3i) + Vector3i(0, BuildRecipe.part_size(part[0]).y, 0)
	r.add("plate_1x1", top, 5)
	var city := TowerBlockout.flatten(r, true)
	_ok("a brick stood on a piece keeps that piece as bricks",
			city.laid_towers[0].kept == [[room_of.id, index]] and city.interior_count() > 0
			and city.interior_count() < full.interior_count(), str(city.laid_towers[0].kept))
	var reg := _city()
	var id := reg.register_build(r, Transform3D())
	_ok("and it is not the room's to draw or lay as well", reg.get_room(id, room_of.id).gone.has(index)
			and reg.get_room(id, room_of.id).gone.size() == 1)
	var w := reg.world
	var chunk := reg.materialise(id)
	var lo: Vector3i = reg.get_building(id).build.origin()
	_ok("both are there in the city", w.is_solid(chunk, top - lo) and w.is_solid(chunk, top - lo + Vector3i.DOWN))


func _registry() -> void:
	print("[probe] its rooms in the city")
	var r := _recipe()
	var reg := _city()
	var w := reg.world
	# Another building first, so the build's id is not zero; and turned.
	reg.register(24, 24, 6, Transform3D())
	var id := reg.register_build(r, Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(60.0, 0.0, 40.0)))
	var b := reg.get_building(id)
	var parts := reg.room_parts(b)
	var rooms := reg.rooms_of(id)
	_ok("it has the rooms of both", b.has_rooms() and parts.size() == 2
			and rooms.size() == parts[0].count + parts[1].count and parts[1].first == parts[0].count,
			"%d + %d" % [parts[0].count, parts[1].count])
	var numbered := true
	for i in rooms.size():
		numbered = numbered and rooms[i].id == i
	_ok("numbered straight through", numbered)
	_ok("the offices in one and the bedrooms in the other", rooms[0].kind == "office"
			and rooms[rooms.size() - 1].kind == "bedroom")
	# Item for item and cell for cell, what the workshop baked.
	var want := _baked(r)
	var lo: Vector3i = b.build.origin()
	var got := {}
	for room in rooms:
		var items := RoomManifest.items_for(room)
		for i in items.size():
			var it: Dictionary = items[i]
			if room.gone.has(i):
				continue   # did not fit: a bed longer than its room, in the second
			for part: Array in RoomManifest.parts_of(it.type):
				got[[(it.cell as Vector3i) + (part[1] as Vector3i) + lo, part[0]]] = true
	var missing := 0
	for k in want:
		missing += 0 if got.has(k) else 1
	_ok("furnished as the workshop showed it", missing == 0 and got.size() == want.size(),
			"%d parts, %d missing, %d extra" % [want.size(), missing, got.size() - want.size() + missing])

	var found := 0
	for room in rooms:
		var mid: Vector3 = b.xform * (room.local_box().get_center())
		var near := reg.rooms_in_range(id, mid, 0.1)
		if near.size() == 1 and near[0] == room.id:
			found += 1
	_ok("asked by place, each room is found where it is", found == rooms.size(), "%d of %d" % [found, rooms.size()])
	var chunk := reg.materialise(id)
	var floating := 0
	var items := 0
	var boxes := 0
	for room in rooms:
		room.items = RoomManifest.items_for(room)
		for i in room.items.size():
			if room.gone.has(i):
				continue
			var it: Dictionary = room.items[i]
			items += 1
			if RoomManifest.item_floor_share(w, chunk, it.type, it.cell) <= 0.5:
				floating += 1
		boxes += RoomManifest.draw_items(w, chunk, reg.palette, room).boxes.size()
	_ok("every piece stands on the build's own floor and is drawn", items > 0 and floating == 0
			and boxes == items, "%d pieces, %d floating, %d drawn" % [items, floating, boxes])

	# A blast lays what it reaches, in the second one: nothing is numbered from
	# the first's rooms.
	var room: Room = null
	for i in range(parts[1].first, rooms.size()):
		if not rooms[i].items.is_empty() and not rooms[i].gone.has(0):
			room = rooms[i]
			break
	var before := w.get_alive_block_count(chunk)
	var hit: Dictionary = reg.compromise_items(id,
			b.xform * RoomManifest.item_box(room.items[0]).get_center(), 0.05)
	_ok("a hit on a piece lays that piece as bricks", hit.laid == [[room.id, 0]]
			and w.get_alive_block_count(chunk) > before, str(hit))
	var cell: Vector3i = room.items[0].cell
	_ok("where it was drawn", w.is_solid(chunk, cell), str(cell))
	reg.dematerialise(id)
	_ok("and it is a drawing again once the bricks are given back", room.laid.is_empty() and not room.gone.has(0))

	# In no room of a build that has none.
	var plain := BuildRecipe.new()
	plain.add("brick_2x4", Vector3i.ZERO, 1)
	var pid := reg.register_build(plain, Transform3D(Basis(), Vector3(200, 0, 0)))
	_ok("a build with no generated building has none, as before", reg.rooms_of(pid).is_empty()
			and not reg.get_building(pid).has_rooms() and reg.room_parts(reg.get_building(pid)).is_empty())


## Holes in its walls: windows, asked in the generated building's own place.
func _openings() -> void:
	print("[probe] openings")
	var alone := _city()
	var tid := alone.register(30, 30, 12, Transform3D())
	alone.materialise(tid)
	var reg := _city()
	var id := reg.register_build(_recipe(), Transform3D())
	reg.materialise(id)
	var b := reg.get_building(id)
	var part: BuildingRegistry.RoomPart = reg.room_parts(b)[0]
	var same := 0
	var holes := 0
	for i in part.count:
		var mine := reg.openings_of(id, i)
		var theirs := alone.openings_of(tid, i)
		holes += mine.size()
		var ok := mine.size() == theirs.size()
		for k in mini(mine.size(), theirs.size()):
			ok = ok and mine[k].position.is_equal_approx(theirs[k].position + part.corner())
		same += 1 if ok else 0
	_ok("the same windows as the same building standing alone, moved", holes > 0 and same == part.count,
			"%d rooms of %d, %d openings" % [same, part.count, holes])


## Through P, and through a checkpoint: a save, a load, the build put back.
func _placer_and_save() -> void:
	print("[probe] placed with P, and saved")
	var reg := _city()
	var p := CityPlacer.new()
	root.add_child(p)
	p.setup(reg, null)
	var r := _recipe()
	p.hold(r, "rooms")
	_ok("in hand it is as big as its generated buildings", p._dims == TowerBlockout.flatten(r).chunk_dims(),
			str(p._dims))
	p.aim_ray(Vector3(20.0, 30.0, 20.0), Vector3.DOWN)
	var id := p.place()
	p.aim_ray(Vector3(80.0, 30.0, 20.0), Vector3.DOWN)
	var id2 := p.place()
	_ok("two placed", id >= 0 and id2 > id)
	_ok("both with rooms", reg.rooms_of(id).size() > 0 and reg.rooms_of(id).size() == reg.rooms_of(id2).size())
	_ok("from one recipe, so one template", reg.get_building(id).build == reg.get_building(id2).build)
	p.stop()
	p.queue_free()

	# As CityScene._note_placed writes it and _replace_build reads it.
	var saved: Dictionary = bytes_to_var(var_to_bytes(reg.get_building(id).build.to_dict()))
	var reg2 := _city()
	var back := reg2.register_build(BuildRecipe.from_dict(saved), reg.get_building(id).xform)
	var a := reg.get_building(id).build
	var c := reg2.get_building(back).build
	var same := a.size() == c.size()
	for i in mini(a.size(), c.size()):
		same = same and a.cell_of(i) == c.cell_of(i) and a.part_of(i) == c.part_of(i)
	_ok("loaded, every brick has the id it had", same, "%d bricks" % a.size())
	var rooms_a := reg.rooms_of(id)
	var rooms_c := reg2.rooms_of(back)
	var alike := rooms_a.size() == rooms_c.size() and not rooms_a.is_empty()
	for i in mini(rooms_a.size(), rooms_c.size()):
		alike = alike and str(RoomManifest.items_for(rooms_a[i])) == str(RoomManifest.items_for(rooms_c[i]))
	_ok("and the same rooms, furnished the same", alike, "%d rooms" % rooms_c.size())
	# A save from before this: furniture in its bricks, no record.
	var old := reg2.register_build(BuildRecipe.from_dict(TowerBlockout.flatten(r).to_dict()),
			Transform3D(Basis(), Vector3(300, 0, 0)))
	_ok("an older save keeps the furniture it has, and gets no second lot",
			not reg2.get_building(old).has_rooms() and reg2.get_building(old).build.interior_count() > 0)


## The rooms chosen round a camera, and their groups drawn.
func _streaming() -> void:
	print("[probe] streamed")
	var reg := _city()
	var id := reg.register_build(_recipe(), Transform3D(Basis(), Vector3(10, 0, 10)))
	reg.materialise(id)
	var b := reg.get_building(id)
	var groups := InteriorGroups.new()
	groups.world = reg.world
	groups.registry = reg
	var rs := RoomStreaming.new()
	rs.groups = groups
	rs.registry = reg
	var parts := reg.room_parts(b)
	var layout := groups.layout(b)
	var covered := {}
	var fit := true
	for g: InteriorGroups.Group in layout:
		for i in range(g.first_room, g.last_room):
			covered[i] = true
			fit = fit and g.box.grow(0.01).encloses(reg.get_room(id, i).local_box())
	_ok("each room is in one storey group, inside its box", covered.size() == reg.rooms_of(id).size() and fit,
			"%d groups" % layout.size())
	var parent := Node3D.new()
	root.add_child(parent)
	var no_doubt := func(_id: int) -> bool: return false
	for pi in parts.size():
		# Standing in a room of each, on its ground storey.
		var room := reg.get_room(id, parts[pi].first)
		var here: Vector3 = b.xform * room.local_box().get_center()
		rs._scan_ms = -1000000
		rs.choose(here, Vector3.FORWARD, 0.8, [b], no_doubt)
		_ok("standing in generated building %d: that room is up, and near" % (pi + 1), rs.is_held(id, room.id)
				and rs.picked_near > 0, str(rs.held_rooms()))
	# Out in the street, in front of one: rooms of it with a window this way.
	rs.forget_building(id)
	var ext := rs.extent_of(b, parts[1].first)
	var out := b.xform * Vector3(ext.end.x + 6.0, ext.position.y + 1.6, ext.get_center().z)
	rs.choose(out, Vector3.LEFT, 0.8, [b], no_doubt)
	var facing := 0
	var held := rs.held_rooms()
	for h in held:
		var lb := rs.room_box(b, h[1])
		if RoomStreaming.faces(reg.get_room(id, h[1]), lb, b.xform.affine_inverse() * out,
				rs.extent_of(b, h[1])):
			facing += 1
	_ok("from the street: rooms facing it, no others", held.size() > 0 and facing == held.size(),
			"%d of %d" % [facing, held.size()])
	var drawn := 0
	for g: InteriorGroups.Group in layout:
		if g.any_held():
			groups.work(b, g, Time.get_ticks_usec() + 1000000)
			groups.attach(b, g, parent)
			drawn += g.piece_count
	_ok("and their furniture is drawn", drawn > 0, "%d boxes" % drawn)
	groups.drop(id)
	# Laid a storey at a time: a room whose floor is not laid waits for it.
	# One small generated building: storeys are cut at the floors found in the
	# build's bricks (StructureSpaces.floors_of_build), and it finds these.
	var tall := BuildRecipe.new()
	tall.add_tower(Vector3i.ZERO, {"x": 20, "z": 20, "courses": 18})
	var reg2 := _city()
	var bid := reg2.register_build(tall, Transform3D())
	var half := reg2.get_building(bid)
	reg2.materialise(bid, PackedInt32Array([0]))
	var top := reg2.room_parts(half)[0].first + reg2.room_parts(half)[0].count - 1
	rs.registry = reg2
	_ok("the ground storey laid, the top one not", reg2.is_partial(half) and rs._floor_laid(half, 0)
			and not rs._floor_laid(half, top), "%s of %d" % [half.storeys_laid, reg2.storey_count(bid)])
	parent.queue_free()


## Its painted windows, over the bricks: each where a window is, for its room.
func _windows() -> void:
	print("[probe] painted windows")
	var reg := _city()
	var id := reg.register_build(_recipe(), Transform3D())
	var chunk := reg.materialise(id)
	var b := reg.get_building(id)
	var want := 0
	var arrays := _panes(reg, b)
	for part in reg.room_parts(b):
		want += (BuildingShell.window_arrays(part.footprint_x, part.footprint_z, part.courses, part.room_seed,
				TowerRecipe.layout(part.courses), RoomManifest.lattice_for(part.footprint_x, part.footprint_z,
				part.courses))[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var room_ids: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	_ok("a pane on every window of both", verts.size() == want and want > 0, "%d of %d" % [verts.size(), want])
	var right := 0
	for i in verts.size():
		var room := reg.get_room(id, int(room_ids[i]))
		# A pane is on the wall outside its room, at its storey.
		if room != null and room.local_box().grow(1.8).has_point(verts[i]):
			right += 1
	_ok("each on the wall of the room it is painted for", right == verts.size(), "%d of %d" % [right, verts.size()])
	_ok("a mesh the renderer takes", BuildingShell.window_mesh_of(arrays).get_surface_count() == 1)
	# Brick one up.
	var c := ((verts[0] + verts[1]) * 0.5) / BrickWorld.get_cell_size()
	var base := Vector3i(int(floor(c.x)), 0, reg.room_parts(b)[0].at.z)
	var sill := int(round(minf(verts[0].y, verts[2].y) / BrickWorld.get_plate_metres()))
	var laid := reg.world.place_block(chunk, Vector3i(base.x, sill, base.z), reg.palette["plate_1x1"], 3)
	var fewer: PackedVector3Array = _panes(reg, b)[Mesh.ARRAY_VERTEX]
	_ok("one the author bricked up has none", laid >= 0 and fewer.size() == verts.size() - 4,
			"%d, was %d" % [fewer.size(), verts.size()])


## As CityDrawing.tend_brick_panes makes them.
func _panes(reg: BuildingRegistry, b: BuildingRegistry.Building) -> Array:
	return BuildingShell.brick_window_arrays(BuildingShell.brick_window_jobs(reg, b), b.is_build())
