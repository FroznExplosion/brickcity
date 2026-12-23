class_name TowerBlockout
extends RefCounted

## A generated building inside a player build: TowerRecipe's parameters, held
## as parameters. Docs/Workshop.md, Stage C.
##
## The workshop drops one on the baseplate and the author drags it wider,
## deeper and taller. It stays a handful of numbers in the recipe
## (`BuildRecipe.towers`) until somebody asks for bricks -- the workshop's
## preview, a Bake, or the city placing the build -- and then it is built by
## the SAME generator the city's own buildings come from, so its floors, walls,
## columns and stairwell are the ones already measured to stand.
##
##   {"cell": [x, y, z], "params": {"x": 30, "z": 30, "courses": 12,
##    "rooms": true, "stairs": true, "windows": true,
##    "furnish": true, "program": {kind: weight}, "seed": 1}}
##
## FURNISHED means its rooms are cut and filled by the city's own manifest
## (RoomManifest.rooms_for / items_for), authored room templates and items
## included, with the room mix its `program` asks for (Stage F). The
## furniture comes out INTERIOR or DETAIL, as the manifest lays it.
##
## Footprints are whole panels and heights whole storeys. TowerRecipe only
## stands when its footprint divides into panels (see its lattice notes), and
## a storey that stops mid-way has a floor with nothing over it.

const PANEL := TowerRecipe.PANEL
const STOREY := TowerRecipe.COURSES_PER_FLOOR
## Two panels: one panel is all wall, and the lattice has no line inside it
## for a column, a room wall or a stairwell.
const MIN_PANELS := 2
const MIN_STOREYS := 1


static func defaults() -> Dictionary:
	return {"x": 3 * PANEL, "z": 3 * PANEL, "courses": 2 * STOREY,
			"rooms": true, "stairs": true, "windows": true,
			"furnish": true, "program": {}, "seed": 1}


## The same parameters, snapped to what the generator can build and clamped to
## `limit` (cells; zero means no limit).
static func normalised(p: Dictionary, limit: Vector3i = Vector3i.ZERO) -> Dictionary:
	var out := defaults()
	for k in p:
		out[k] = p[k]
	var px := maxi(MIN_PANELS, int(round(float(out.x) / PANEL)))
	var pz := maxi(MIN_PANELS, int(round(float(out.z) / PANEL)))
	var st := maxi(MIN_STOREYS, int(round(float(out.courses) / STOREY)))
	if limit != Vector3i.ZERO:
		@warning_ignore("integer_division")
		px = mini(px, maxi(MIN_PANELS, limit.x / PANEL))
		@warning_ignore("integer_division")
		pz = mini(pz, maxi(MIN_PANELS, limit.z / PANEL))
		while st > MIN_STOREYS and dims({"x": px * PANEL, "z": pz * PANEL,
				"courses": st * STOREY}).y > limit.y:
			st -= 1
	out.x = px * PANEL
	out.z = pz * PANEL
	out.courses = st * STOREY
	out.rooms = bool(out.rooms)
	out.stairs = bool(out.stairs)
	out.windows = bool(out.windows)
	out.furnish = bool(out.furnish)
	out.seed = int(out.seed)
	var prog := {}
	if typeof(out.program) == TYPE_DICTIONARY:
		for k in (out.program as Dictionary):
			if Room.KINDS.has(str(k)) and int(out.program[k]) > 0:
				prog[str(k)] = int(out.program[k])
	out.program = prog
	return out


## Cells it occupies, min corner at its own origin.
static func dims(p: Dictionary) -> Vector3i:
	var d := TowerRecipe.chunk_dims(int(p.x), int(p.z), int(p.courses))
	return Vector3i(d.x, d.y - 1, d.z)


## Where the stairwell goes, as a TowerRecipe keep-out, or Rect2i() for none.
static func stair_rect(p: Dictionary) -> Rect2i:
	if not bool(p.get("stairs", true)):
		return Rect2i()
	var sx := TowerRecipe.stair_line(int(p.x))
	var sz := TowerRecipe.stair_line(int(p.z))
	if sx < 0 or sz < 0:
		return Rect2i()
	return Rect2i(sx, sz, StaircaseRecipe.DIAMETER, StaircaseRecipe.DIAMETER)


## Every brick the generator lays, in the order it lays them:
## [[archetype name, cell, colour, role, material], ...], cells from the
## building's own origin.
##
## Built for real into a scratch chunk and read back, rather than re-deriving
## the generator's rules here: there is exactly one description of how a
## building is laid, and a second one could only disagree with it. The
## stairwell carve removes floor bricks it built a moment earlier; a removed
## brick reads back as nothing and is left out.
##
## `items_of`, when given, gets which rows are furniture and whose: row index ->
## Vector2i(room, item), as rooms_in and RoomManifest.items_for number them.
static func bricks(world: BrickWorld, palette: Dictionary, p: Dictionary,
		items_of: Dictionary = {}) -> Array:
	var d := TowerRecipe.chunk_dims(int(p.x), int(p.z), int(p.courses))
	var c := world.create_chunk(Vector3i.ZERO, d)
	var keep: Array = []
	var stair := stair_rect(p)
	if stair.size != Vector2i.ZERO:
		keep.append(stair)
	TowerRecipe.build(world, c, palette, int(p.x), int(p.z), int(p.courses), keep,
			{"rooms": p.rooms, "windows": p.windows})
	if stair.size != Vector2i.ZERO:
		var f := Fixture.new()
		f.kind = "staircase"
		f.cell = Vector3i(stair.position.x, TowerRecipe.SLAB_PLATES, stair.position.y)
		f.params = {"steps": StaircaseRecipe.steps_for_courses(int(p.courses)), "colour": 11}
		f.build_into(world, c, StaircaseRecipe.flight_parts(palette))
	var roles := {}
	var owners := {}
	if bool(p.get("furnish", false)):
		roles = _furnish(world, c, palette, p, owners)
	var names := names_of(palette)
	var out := []
	var ts := BrickWorld.ticks_per_stud()
	var tp := BrickWorld.ticks_per_plate()
	for id in world.get_block_count(c):
		var box: Array = world.get_block_ticks(c, id)
		if box.is_empty():
			continue   # carved out for the stairwell
		var lo: Vector3i = box[0]
		@warning_ignore("integer_division")
		var cell := Vector3i(lo.x / ts, lo.y / tp, lo.z / ts)
		if owners.has(id):
			items_of[out.size()] = owners[id]
		out.append([names.get(world.get_block_archetype(c, id), ""), cell,
				world.get_block_colour(c, id), int(roles.get(id, BuildRecipe.Role.STRUCTURE)),
				world.get_block_material(c, id)])
	world.release_chunk(c)
	return out


## The rooms the city's manifest cuts it into, in its own cells. The stairwell
## is a keep-out exactly as BuildingRegistry.rooms_of makes it one, so nothing
## is put down the shaft. What the workshop furnishes and what the city streams
## in a placed build (BuildingRegistry._rooms_of_build) both come from here, so
## the rooms an author sees are the ones the city has.
static func rooms_in(p: Dictionary) -> Array[Room]:
	var fx := int(p.x)
	var fz := int(p.z)
	var stair := stair_rect(p)
	var keep := TowerRecipe.snap_keepouts([stair] if stair.size != Vector2i.ZERO else [], fx, fz)
	var rooms := RoomManifest.rooms_for(fx, fz, int(p.courses), int(p.seed),
			p.get("program", {}))
	for room in rooms:
		# Copied: a room's posts are the lattice's own array, shared.
		var mine: Array[Rect2i] = room.posts.duplicate()
		var plan := Rect2i(room.lo.x, room.lo.z, room.size.x, room.size.z)
		for k in keep:
			if (k as Rect2i).intersects(plan):
				mine.append(k)
		room.posts = mine
	return rooms


## Lay what the manifest puts in its rooms. Returns block id -> role for
## everything laid; `owners` gets block id -> Vector2i(room, item).
static func _furnish(world: BrickWorld, c: int, palette: Dictionary, p: Dictionary,
		owners: Dictionary = {}) -> Dictionary:
	var out := {}
	for room in rooms_in(p):
		var items := RoomManifest.items_for(room)
		for i in items.size():
			var roles := []
			var ids := RoomManifest.build_item(world, c, palette, items[i], 4 + int(i % 8),
					Vector3i.ZERO, roles)
			for k in ids.size():
				out[ids[k]] = roles[k]
				owners[ids[k]] = Vector2i(room.id, i)
	return out


## Archetype id -> the palette NAME a recipe stores it under. The extension's
## own name for a baked variant ("plate_10x10#base") is not a palette key; the
## first key the palette gives for an id is, and it is the same key on every
## run because the palette is baked in one fixed order.
static func names_of(palette: Dictionary) -> Dictionary:
	var out := {}
	for n in palette:
		var id = palette[n]
		if typeof(id) == TYPE_INT and not out.has(id):
			out[id] = n
	return out


## The recipe with every generated building turned into bricks, and nothing
## else changed -- what the city places. The generated bricks go FIRST, as the
## workshop lays them first, so a brick the author put on a roof lands on the
## roof rather than where the roof would have been. A recipe with no generated
## building comes back as itself.
##
## `stream` is for the city, which draws a furnished building's rooms near the
## player and lays a piece as bricks only when something hits it: the furniture
## is left out and the building kept as a record (BuildRecipe.laid_towers). What
## the author's own bricks (or another generated building's) stand on or in
## stays bricks: a mug on a generated table needs the table. A build of several
## frames keeps all its furniture as bricks -- its cells are not its chunk's.
static func flatten(r: BuildRecipe, stream := false) -> BuildRecipe:
	if r.towers.is_empty():
		return r
	var w := BrickWorld.new()
	w.set_seed(1)
	var pal := TowerRecipe.bake_palette(w)
	var out := BuildRecipe.new()
	out.name = r.name
	out.kind = r.kind
	out.meta = r.meta.duplicate(true)
	stream = stream and r.is_single_frame()
	var laid := []   # a generated building: [cell, params, rows, row -> (room, item)]
	for t in r.towers:
		var p := normalised(t.params)
		var items_of := {}
		var rows := bricks(w, pal, p, items_of)
		laid.append([BuildRecipe.cell_from(t.cell), p, rows, items_of])
	for k in laid.size():
		var at: Vector3i = laid[k][0]
		var rows: Array = laid[k][2]
		var items_of: Dictionary = laid[k][3]
		var streamed: bool = stream and bool(laid[k][1].furnish)
		var kept := _held_items(r, laid, k) if streamed else {}
		for i in rows.size():
			if streamed and items_of.has(i) and not kept.has(items_of[i]):
				continue
			var b: Array = rows[i]
			out.add(b[0], (b[1] as Vector3i) + at, int(b[2]), 0, int(b[3]), int(b[4]))
		if streamed:
			# And what would not go in at all (a bed longer than its room): the
			# workshop shows none, so the city draws none.
			var laid_items := {}
			for i in items_of:
				laid_items[items_of[i]] = true
			for room in rooms_in(laid[k][1]):
				for i in RoomManifest.items_for(room).size():
					if not laid_items.has(Vector2i(room.id, i)):
						kept[Vector2i(room.id, i)] = true
			var list := []
			for key: Vector2i in kept:
				list.append([key.x, key.y])
			out.laid_towers.append({"cell": [at.x, at.y, at.z],
					"params": (laid[k][1] as Dictionary).duplicate(true), "kept": list})
	out.append(r, Vector3i.ZERO)
	out.towers.clear()   # built above; append copied the records as well
	return out


## The furniture of generated building `k` (of flatten's `laid`) that something
## else in the build stands on, hangs from or goes through: Vector2i(room, item)
## -> true. Something else is a brick or a fixture of the author's, or a brick of
## another generated building.
static func _held_items(r: BuildRecipe, laid: Array, k: int) -> Dictionary:
	var out := {}
	var at: Vector3i = laid[k][0]
	var rows: Array = laid[k][2]
	var items_of: Dictionary = laid[k][3]
	if items_of.is_empty():
		return out
	# Every cell of its furniture and the plate over and under it -> whose.
	var cells := {}
	for i in items_of:
		var lo: Vector3i = (rows[i][1] as Vector3i) + at
		var s := BuildRecipe.part_size(str(rows[i][0]))
		for x in s.x:
			for z in s.z:
				for y in range(-1, s.y + 1):
					var c := lo + Vector3i(x, y, z)
					if not cells.has(c):
						cells[c] = [items_of[i]]
					elif not (cells[c] as Array).has(items_of[i]):
						(cells[c] as Array).append(items_of[i])
	var box := AABB(Vector3(at), Vector3(dims(laid[k][1])))
	var others := []   # [cell, size]
	for i in r.size():
		others.append([r.cell_of(i), BuildRecipe.part_size(r.part_of(i))])
	for i in r.fixture_count():
		others.append(r._fixture_bounds(r.fixture_at(i)))
	for j in laid.size():
		if j != k and box.intersects(AABB(Vector3(laid[j][0]), Vector3(dims(laid[j][1])))):
			for i in (laid[j][2] as Array).size():
				var row: Array = laid[j][2][i]
				others.append([(row[1] as Vector3i) + (laid[j][0] as Vector3i),
						BuildRecipe.part_size(str(row[0]))])
	for o in others:
		var lo: Vector3i = o[0]
		var s: Vector3i = o[1]
		if not box.intersects(AABB(Vector3(lo), Vector3(s))):
			continue
		for x in s.x:
			for y in s.y:
				for z in s.z:
					for key in cells.get(lo + Vector3i(x, y, z), []):
						out[key] = true
	return out
