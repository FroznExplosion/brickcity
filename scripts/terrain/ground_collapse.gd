extends Node3D

## The mine world's ground coming down (Docs/TerrainCollapse.md): what an edit
## lets go, asked of TerrainCollapse.survey on a worker, and what that answers
## made to happen -- sand and gravel falling straight down and landing as
## ground again, loose ground falling as pieces (PlanetPieces) that stay.
##
## Owned by the mine world (mine_world.gd): it hands every edit to `queue`,
## a shot that meets a piece to `shoot`, and saves and loads `to_save` /
## `restore` with its edits. Preloaded by path, not named, as the scene's
## other parts are (terrain_scene.gd).

## Edits gathered for this long before a survey. 0: surveyed the frame the
## edit lands, as the tiles' refresh is (Docs/MineWorld.md 21) -- what an
## edit cuts loose started falling 0.1 s late. One survey runs at a time and
## edits that land meanwhile merge into the queued boxes, so rapid fire and
## an explosion's many cells still make few surveys.
const SURVEY_EVERY := 0.0
## What a stud of ground holds: the buildings' (BrickStrength.tension(),
## the Options menu's Stud Strength) times this. Four: ground is rock and
## earth, not bricks on studs -- a cave roof stands by arching, which a stud
## model cannot hold, and at 1 one shot into a real cave ceiling brought down
## 4,030 cells; at 4 the 40 ceilings terrain_collapse_probe shoots keep
## standing, while what an edit cuts off still falls (Docs/TerrainCollapse.md
## 8.2).
const TERRAIN_TIMES := 4.0
## Falling sand: as a falling piece falls (PlanetPieces.GRAVITY_SCALE).
const SAND_GRAVITY_SCALE := 1.6
const SAND_MAX_SPEED := 40.0
## A column falls at most this far (m) before it is dropped, not landed: out
## of the world.
const SAND_MAX_DROP := 400.0
## Settled pieces are unloaded / laid again this often (s).
const TEND_EVERY := 0.5
## Waiting for a tile to be rebuilt at most this long (ms) before letting go
## anyway.
const WAIT_MAX_MS := 2000
## Pieces laid at once at most, the nearest the player (Docs/TerrainCollapse.md
## 5): past it the farthest settled ones are put away.
const MAX_LOADED := 100
## A piece of this many bricks or fewer is DELETED when put away (out of the
## detail tiles, or over the cap); a bigger one is unloaded to a record and
## laid again when near.
const SMALL_MAX := 3
## A settled piece of more bricks than this is never put away for the cap
## (_tend): only when its tile leaves the near tiles.
const KEEP_LAID_BRICKS := 200
## A put-away piece is laid again in place of a laid one only when it is this
## much nearer (m): no swapping back and forth at the edge of the cap.
const SWAP_MARGIN := 8.0
## Laid again at most this many a tend: a walk into a field of them is spread.
const RELOAD_PER_TEND := 12
## Pieces falling at once at most (the city's number): what else is loose
## hangs till there is room, the biggest let go first (Docs/TerrainCollapse.md
## 8.5). Only a break's pieces were capped before; the ground's were not.
const MAX_FALLING := PlanetPieces.MAX_MOVING
## Room is this many under MAX_FALLING: the loose ground is asked again then,
## not at each piece that settles.
const FALLING_ROOM := 12
## A piece still moving this long (ms) after it was made is not counted: one
## bobbing on water must not hold the ground up.
const FALLING_MS := 10000
## A survey whose ground was edited while it ran is asked again at most this
## often (about two seconds of edits without a pause: a dungeon being laid);
## then what is left of its loose ground falls as it is.
const STALE_RETRIES := 20
## An edit this near a running survey's box makes its answer old: what holds
## the box's ground may stand outside it.
const STALE_NEAR := Vector3i(16, 48, 16)
## A piece laid again that has to fall waits this long (ms) for its tile's
## collider, which goes in a few boxes a frame.
const REWAKE_MS := 500

## The mine world (untyped: the two scripts would type each other).
var world: Node3D = null
var bricks: BrickWorld = null
var pieces: PlanetPieces = null
## The mine world's sky light on things (Docs/MineWorld.md 19), or null: the
## pieces drawn with a sky-lit copy of the brick material, each painted with
## its cell's level.
var sky: MineSkyLit = null
var palette := {}

## Edit boxes waiting for a survey: [lo, hi] (plates), each at most MAX_BOX.
## Boxes near each other are one; far apart, or a shaft dug a long way down,
## are several surveys -- one box round all of them was a region hundreds of
## bricks tall (and the scene crashed under a 120 m shaft, Docs/MineWater.md 14).
var _boxes: Array = []
## Studs (x, z) and plates (y) a queued box may grow to by merging.
const MAX_BOX := Vector3i(32, 96, 32)
## Boxes this close (studs / plates) merge.
const MERGE_GAP := 6
var _survey_in := 0.0
var _job := -1
var _holder := [null]
## What a survey let go, held until the tiles over it are rebuilt without it
## (the old tile draws it till then): {rect, lo, hi, owner, born, kind, ...}.
## It holds those tiles (mine_world.hold_ground) so they wait for it too.
var _waiting: Array = []
## The survey running: its box, and how often it was asked again.
var _job_box: Array = []
## The ground at the running survey's box was edited since it began: its answer
## is of the ground as it was, or half of each (it reads as the edits go in).
## What it found loose may be held now: a hut half laid lost its roof.
var _job_old := false
## Boxes whose loose ground waits for room (MAX_FALLING).
var _later: Array = []
## Edits whose settled pieces are woken once the ground's collider is rebuilt:
## {lo, hi, rect, born}.
var _undercut: Array[Dictionary] = []
## Pieces laid again that fall: [piece, laid ms].
var _rewake: Array = []
var _owners := 0
## Falling columns: {x, z, y (metres, bottom), v, mats, drop}.
var _sand: Array = []
var _sand_mm: MultiMeshInstance3D = null
## Settled pieces whose tile is not near-detail: tile -> [records].
var _dormant := {}
var _tend_in := TEND_EVERY

## Counters, for the readout and the gate.
var surveys := 0
var solves := 0
var groups_let_go := 0
var bricks_let_go := 0
var columns_fell := 0
var columns_landed := 0
var unloaded := 0
var reloaded := 0
var deleted := 0
var columns_on_pieces := 0
## Groups shot at while their survey ran (asked again), surveys that left
## groups for later (MAX_FALLING), pieces that fell out of the world.
var stale_groups := 0
var deferred := 0
var lost := 0
## Pieces that fell onto ground with no collider, and were laid on it.
var caught := 0
## MAX_LOADED, settable (the gate shrinks it).
var max_loaded := MAX_LOADED
var worst_survey_ms := 0.0
## The worst survey's parts: tiles it sampled and packed itself (not kept by
## the drawing, brick::packed_tops) and the ms that took.
var worst_survey_parts := ""
## Each survey landed, in short, while a gate keeps it (null: not kept):
## {ms, grown, solved, bricks, groups, floated, unplaced}.
var survey_log: Variant = null
var last_survey_ms := 0.0
var worst_apply_ms := 0.0


func setup(w: Node3D, brick_material: Material) -> void:
	world = w
	bricks = BrickWorld.new()
	palette = BrickPalette.bake(bricks)
	pieces = PlanetPieces.new()
	pieces.name = "Pieces"
	# Every piece stays (the user, 2026-11-17: to change later): no cap, no
	# group too small to be a piece.
	pieces.max_pieces = 1 << 30
	# What a landing knocks off a piece is a piece too, however small: real
	# bricks (texture, studs, the cave's light), not the city's crumbs, which
	# drew as flat boxes that shrank away (the user, 2026-11-23). Small ones
	# are still deleted when put away (_put_away); over MAX_MOVING they crumb.
	pieces.debris_max = 0
	pieces.studs = true
	pieces.max_speed = IslandManager.MAX_DEBRIS_SPEED
	pieces.sweep = true
	# A brick a shot or a pickaxe destroys is deleted, not thrown (the user,
	# 2026-11-20): only what is left falls, if anything.
	pieces.throw_killed = false
	add_child(pieces)
	sky = w.get("sky_lit")
	if sky != null and brick_material is ShaderMaterial:
		# A copy: the same material also draws the near trees, which stay
		# lit by the open air.
		brick_material = sky.brick_material(brick_material as ShaderMaterial)
		pieces.mesh_hung.connect(func(p: PlanetPieces.Piece) -> void: sky.track(p.body))
	pieces.setup(bricks, w, brick_material)
	if sky != null and pieces.crumbs != null:
		# The crumbs a landing throws: the light where they are thrown,
		# baked into their colour (one level a throw; they last a second).
		pieces.crumbs.shade = sky.tint_at
	_sand_mm = MultiMeshInstance3D.new()
	_sand_mm.name = "FallingSand"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var box := BoxMesh.new()
	box.size = Vector3(BrickWorld.get_stud_metres(), BrickTerrain.get_brick_metres(), BrickWorld.get_stud_metres())
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.9
	box.material = mat
	mm.mesh = box
	if sky != null:
		# Each column's sky and lava light, per instance (MineSkyLit.
		# sand_material): falling into a dark cave it is dark.
		mm.use_custom_data = true
		_sand_mm.material_override = MineSkyLit.sand_material()
	mm.instance_count = 64
	mm.visible_instance_count = 0
	_sand_mm.multimesh = mm
	# Moved in _process each frame: no physics interpolation on it.
	_sand_mm.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_sand_mm)


## The world is being made again (generate): everything of the old one goes.
func reset() -> void:
	if _job >= 0:
		WorkerThreadPool.wait_for_task_completion(_job)
		_job = -1
	_boxes.clear()
	_landing = {}
	_later.clear()
	_undercut.clear()
	_rewake.clear()
	_tipping.clear()
	for w in _waiting:
		if w.has("owner"):
			world.unhold_ground(w.rect, w.owner)
		if w.kind == "piece" and int(w.chunk) >= 0:
			bricks.release_chunk(int(w.chunk))
	_waiting.clear()
	_sand.clear()
	_sand_mm.multimesh.visible_instance_count = 0
	_dormant.clear()
	for p in pieces.pieces:
		if is_instance_valid(p.body):
			p.body.queue_free()
		if p.chunk >= 0:
			bricks.release_chunk(p.chunk)
	pieces.pieces.clear()
	pieces.settled_count = 0


## A plate box of the field changed (BrickTerrain.fill_box / clear_runs'
## box_lo, box_hi): surveyed with the others gathered.
func queue(res: Dictionary) -> void:
	if not res.has("box_lo"):
		return
	var lo: Vector3i = res.box_lo
	var hi: Vector3i = res.box_hi
	_note_undercut(res)
	if _job >= 0 and AABB(lo, hi - lo + Vector3i.ONE).intersects(AABB(_job_box[0] - STALE_NEAR,
			_job_box[1] - _job_box[0] + Vector3i.ONE + STALE_NEAR * 2)):
		_job_old = true
	if _boxes.is_empty():
		_survey_in = SURVEY_EVERY
	# Too big for one survey (a big piece's cells cleared): in parts.
	for z in range(lo.z, hi.z + 1, MAX_BOX.z):
		for y in range(lo.y, hi.y + 1, MAX_BOX.y):
			for x in range(lo.x, hi.x + 1, MAX_BOX.x):
				var a := Vector3i(x, y, z)
				_add_box(a, Vector3i(mini(hi.x, x + MAX_BOX.x - 1), mini(hi.y, y + MAX_BOX.y - 1),
						mini(hi.z, z + MAX_BOX.z - 1)))


## `tries`: how often this box was asked again (STALE_RETRIES).
func _add_box(lo: Vector3i, hi: Vector3i, tries := 0) -> void:
	var g := Vector3i(MERGE_GAP, MERGE_GAP, MERGE_GAP)
	for b in _boxes:
		var blo: Vector3i = b[0]
		var bhi: Vector3i = b[1]
		var near := lo.x <= bhi.x + g.x and hi.x >= blo.x - g.x and lo.y <= bhi.y + g.y \
				and hi.y >= blo.y - g.y and lo.z <= bhi.z + g.z and hi.z >= blo.z - g.z
		if not near:
			continue
		var mlo := Vector3i(mini(lo.x, blo.x), mini(lo.y, blo.y), mini(lo.z, blo.z))
		var mhi := Vector3i(maxi(hi.x, bhi.x), maxi(hi.y, bhi.y), maxi(hi.z, bhi.z))
		var size := mhi - mlo + Vector3i.ONE
		if size.x <= MAX_BOX.x and size.y <= MAX_BOX.y and size.z <= MAX_BOX.z:
			b[0] = mlo
			b[1] = mhi
			b[2] = maxi(b[2], tries)
			return
	_boxes.append([lo, hi, tries])


func busy() -> bool:
	return _job >= 0 or not _boxes.is_empty() or not _waiting.is_empty() or not _sand.is_empty() \
			or not _landing.is_empty() or not _later.is_empty() or not _undercut.is_empty() or not _rewake.is_empty() \
			or pieces.moving() > 0


## The last frame's _process, microseconds (the mine world's --gate=stop).
var last_us := 0


func _process(delta: float) -> void:
	var t_in := Time.get_ticks_usec()
	_process_body(delta)
	last_us = Time.get_ticks_usec() - t_in


func _process_body(delta: float) -> void:
	if world == null:
		return
	_warm_up()
	_land_groups()
	_land_survey()
	_wake_undercut()
	if not _later.is_empty() and _falling() <= MAX_FALLING - FALLING_ROOM:
		for b in _later:
			_add_box(b[0], b[1])
		_later.clear()
	if not _boxes.is_empty() and _job < 0 and _landing.is_empty():
		_survey_in -= delta
		if _survey_in <= 0.0:
			_start_survey()
	_release()
	_keep_tipping()
	_fall_sand(delta)
	_tend_in -= delta
	if _tend_in <= 0.0:
		_tend_in = TEND_EVERY
		_tend()


## THE GROUND UNDER A SETTLED PIECE. A settled piece is frozen, so the ground
## dug from under it left it hanging in the air. Each edit's box wakes the
## pieces it touches, but not before the tiles over it are rebuilt: woken on
## the old collider a piece lies still and settles again. A put-away piece is
## marked, to fall when it is laid again.
func _note_undercut(res: Dictionary) -> void:
	var lo: Vector3i = res.box_lo
	var hi: Vector3i = res.box_hi
	if pieces.settled_count > 0:
		_undercut.append({"lo": lo, "hi": hi, "rect": _tiles_rect(res), "born": Time.get_ticks_msec()})
	if _dormant.is_empty():
		return
	var box := _edit_box(lo, hi).grow(0.3)
	var ts := BrickTerrain.get_tile_studs()
	for tz in range(floori(float(lo.z) / ts) - 1, floori(float(hi.z) / ts) + 2):
		for tx in range(floori(float(lo.x) / ts) - 1, floori(float(hi.x) / ts) + 2):
			for d: Dictionary in _dormant.get(Vector2i(tx, tz), []):
				var dims = (d.record as Dictionary).get("dims")
				if dims is Vector3i and ((d.at as Transform3D) \
						* AABB(Vector3.ZERO, Vector3(dims) * BrickWorld.get_cell_size())).intersects(box):
					d["awake"] = true


## A plate box as metres, in the terrain's frame.
static func _edit_box(lo: Vector3i, hi: Vector3i) -> AABB:
	var a := BrickWorld.grid_to_world(lo)
	return AABB(a, BrickWorld.grid_to_world(hi + Vector3i.ONE) - a)


func _wake_undercut() -> void:
	var now := Time.get_ticks_msec()
	var i := _undercut.size() - 1
	while i >= 0:
		var u := _undercut[i]
		if now - int(u.born) >= WAIT_MAX_MS or world.ground_ready(u.rect, u.lo, u.hi, null):
			_undercut.remove_at(i)
			pieces.support_gone(world.global_transform * _edit_box(u.lo, u.hi))
		i -= 1
	i = _rewake.size() - 1
	while i >= 0:
		var p: PlanetPieces.Piece = _rewake[i][0]
		if p.fading_since != 0 or not is_instance_valid(p.body) or not pieces.pieces.has(p):
			_rewake.remove_at(i)
		elif now - int(_rewake[i][1]) >= REWAKE_MS:
			_rewake.remove_at(i)
			if p.settled:
				pieces._wake(p)
		i -= 1


## Pieces falling now, and those let go and waiting for their tiles.
func _falling() -> int:
	var now := Time.get_ticks_msec()
	var n := 0
	for p in pieces.pieces:
		if not p.settled and p.fading_since == 0 and now - p.born_ms < FALLING_MS:
			n += 1
	for w in _waiting:
		if w.kind == "piece":
			n += 1
	return n


## GROUND WITH NO COLLIDER. The deep tier's sections are built round the eye
## (Docs/MineWorld.md 16), so a piece that falls into a cave far under the
## player finds nothing to land on, and fell through the cave's floor to the
## bedrock and under it. The cells know the floor: a piece falling with its
## middle a brick deep in rock is laid on top of it, settled.
const CATCH_SPEED := 5.0


func _physics_process(_delta: float) -> void:
	if world == null:
		return
	var plate := BrickWorld.get_plate_metres()
	var stud := BrickWorld.get_stud_metres()
	for p in pieces.pieces:
		if p.settled or p.fading_since != 0 or not is_instance_valid(p.body) \
				or p.body.linear_velocity.y > -CATCH_SPEED:
			continue
		var at: Vector3 = world.to_local(IslandManager.centre_of_mass(p.body))
		var c := Vector3i(floori(at.x / stud), floori(at.y / plate), floori(at.z / stud))
		if BrickTerrain.solid_at(c.x, c.y, c.z) == 0 or BrickTerrain.solid_at(c.x, c.y + 3, c.z) == 0:
			continue
		var y := c.y + 3
		while y < c.y + 60 and BrickTerrain.solid_at(c.x, y, c.z) != 0:
			y += 1
		if y == c.y + 60:
			continue   # deep in rock: no floor it can have come through
		p.body.global_position += world.global_transform.basis.y * ((y + 1.5) * plate - at.y)
		pieces._settle(p)
		caught += 1


## Toppled buildings let go in the last TIP_AWAKE_MS: [piece, born ms].
var _tipping: Array = []
## A toppled building may not settle this soon: let go before the tiles
## under it are rebuilt without the ground dug from under it, it lies on the
## old ground's collision, still, and settling froze it there for good.
const TIP_AWAKE_MS := 5000


func _keep_tipping() -> void:
	var now := Time.get_ticks_msec()
	var i := _tipping.size() - 1
	while i >= 0:
		var p: PlanetPieces.Piece = _tipping[i][0]
		if now - int(_tipping[i][1]) > TIP_AWAKE_MS or p.fading_since != 0 or not is_instance_valid(p.body):
			_tipping.remove_at(i)
		else:
			if p.settled:
				pieces._wake(p)
			# Nor anything settled in its way: a frozen brick is immovable,
			# and one lying on it or let go inside it held it up.
			pieces.support_gone(pieces.world_box(p), p)
		i -= 1


## One stud drawn for a few frames, tiny, in front of the camera, when the
## world starts: the first piece's studs cost a ~260 ms frame (the brick
## shader's pipeline for an instanced, coloured mesh, made on first draw).
var _warm: MultiMeshInstance3D = null
var _warm_frames := -1


func _warm_up() -> void:
	if _warm_frames == 0:
		return
	if _warm == null:
		var cam: Camera3D = get_viewport().get_camera_3d()
		if cam == null:
			return
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = PieceMeshes.stud()
		mm.instance_count = 1
		mm.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ONE * 0.001), Vector3.ZERO))
		mm.set_instance_color(0, Color.WHITE)
		_warm = MultiMeshInstance3D.new()
		_warm.multimesh = mm
		_warm.material_override = pieces.brick_material
		_warm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cam.add_child(_warm)
		_warm.position = Vector3(0, 0, -0.5)
		_warm_frames = 4
		return
	_warm_frames -= 1
	if _warm_frames == 0:
		_warm.queue_free()
		_warm = null


func _start_survey() -> void:
	var box: Array = _boxes.pop_front()
	_job_box = box
	_job_old = false
	var lo: Vector3i = box[0]
	var hi: Vector3i = box[1]
	var t := BrickStrength.tension() * TERRAIN_TIMES
	var m := BrickPalette.MASS_PER_CELL
	var holder := [null]
	_holder = holder
	_job = WorkerThreadPool.add_task(func() -> void:
			var t0 := Time.get_ticks_usec()
			# A building's bricks (Docs/TerrainBuildings.md 2) hold as the city's:
			# x TERRAIN_TIMES their mass at the ground's x TERRAIN_TIMES tension.
			var r: Dictionary = TerrainCollapse.survey(lo, hi, t, m, TERRAIN_TIMES)
			r["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
			holder[0] = r, true, "ground survey")


## A finished survey: never waits for one.
func _land_survey() -> void:
	if _job < 0 or not WorkerThreadPool.is_task_completed(_job):
		return
	WorkerThreadPool.wait_for_task_completion(_job)
	_job = -1
	var r: Dictionary = _holder[0]
	if r == null:
		return
	surveys += 1
	last_survey_ms = float(r.get("ms", 0.0))
	if last_survey_ms > worst_survey_ms:
		worst_survey_parts = "%d tiles packed, tops %.1f ms" % [int(r.get("tiles_packed", 0)), float(r.get("tops_ms", 0.0))]
	worst_survey_ms = maxf(worst_survey_ms, last_survey_ms)
	if survey_log != null:
		survey_log.append({ms = last_survey_ms, grown = r.get("grown", 0), solved = r.get("solved", false),
				bricks = r.get("bricks", 0), groups = (r.groups as Array).size(), floated = r.get("floated", 0),
				unplaced = r.get("unplaced", 0)})
	if bool(r.get("solved", false)):
		solves += 1
	var t0 := Time.get_ticks_usec()
	var groups: Array = r.groups
	if _job_old and not (groups.is_empty() and (r.sand as PackedInt32Array).is_empty()) and int(_job_box[2]) < STALE_RETRIES:
		stale_groups += groups.size()
		_add_box(_job_box[0], _job_box[1], int(_job_box[2]) + 1)
		return
	_let_sand_go(r.sand, r.sand_mats)
	if groups.size() > 1:
		groups.sort_custom(func(a: PackedInt32Array, b: PackedInt32Array) -> bool: return a.size() > b.size())
	if not groups.is_empty():
		_landing = {"groups": groups, "next": 0, "box": _job_box}
		_land_groups()
	worst_apply_ms = maxf(worst_apply_ms, (Time.get_ticks_usec() - t0) / 1000.0)


## The survey's groups let go, LAND_MS of them a frame (one is the smallest
## piece): all in the frame it landed was 20-45 ms where a temple's laying had
## loosened the ground (Docs/FrameHunt.md). The next survey waits for the last.
const LAND_MS := 4.0
var _landing := {}


func _land_groups() -> void:
	if _landing.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var groups: Array = _landing.groups
	var box: Array = _landing.box
	var tries: int = box[2]
	var room := MAX_FALLING - _falling()
	while int(_landing.next) < groups.size():
		var g: PackedInt32Array = groups[_landing.next]
		_landing.next += 1
		# Resting on a piston's body or its head: held up (Docs/MineWiring.md 18).
		if world.wiring != null and world.wiring.holds(g):
			continue
		if room <= 0:
			_later.append(box)
			deferred += 1
			break
		if _let_group_go(g, TERRAIN_TIMES, Vector3.ZERO, false, true, tries >= STALE_RETRIES):
			room -= 1
		else:
			# Shot at since the survey began: this answer has bricks that are
			# gone, and what is left may not hang together. Asked again.
			stale_groups += 1
			_add_box(box[0], box[1], tries + 1)
		if (Time.get_ticks_usec() - t0) / 1000.0 >= LAND_MS and int(_landing.next) < groups.size():
			return   # the rest next frame
	_landing = {}


func _tiles_rect(res: Dictionary) -> Rect2i:
	var tiles: PackedInt32Array = res.get("tiles", PackedInt32Array())
	if tiles.is_empty():
		return Rect2i()
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := -lo
	for i in range(0, tiles.size(), 2):
		lo = Vector2i(mini(lo.x, tiles[i]), mini(lo.y, tiles[i + 1]))
		hi = Vector2i(maxi(hi.x, tiles[i]), maxi(hi.y, tiles[i + 1]))
	return Rect2i(lo, hi - lo + Vector2i.ONE)


# --- sand ----------------------------------------------------------------------

func _let_sand_go(cols: PackedInt32Array, mats: PackedByteArray) -> void:
	if cols.is_empty():
		return
	var runs := PackedInt32Array()
	var out: Array = []
	var k := 0
	var plate := BrickWorld.get_plate_metres()
	var stud := BrickWorld.get_stud_metres()
	for i in range(0, cols.size(), 4):
		var n := cols[i + 3]
		runs.append_array([cols[i], cols[i + 1], cols[i + 2], cols[i + 2] + n * 3 - 1])
		out.append({"x": cols[i], "z": cols[i + 1], "y": cols[i + 2] * plate, "v": 0.0,
				"mats": mats.slice(k, k + n), "drop": 0.0,
				"at": Vector2((cols[i] + 0.5) * stud, (cols[i + 1] + 0.5) * stud)})
		k += n
	# A column shot at while the survey ran: the shot's own survey asks of it.
	var gone := BrickTerrain.runs_gone(runs)
	for q in range(gone.size() - 1, -1, -1):
		out.remove_at(gone[q])
		for e in 4:
			runs.remove_at(gone[q] * 4)
	if out.is_empty():
		return
	if PuzzleSites.runs_sealed(runs):
		return   # sand on a sealed puzzle stays (Docs/MinePuzzles.md 2.6)
	var epoch := BrickTerrain.next_clear_epoch()   # just before the clear (_wait)
	var res: Dictionary = BrickTerrain.clear_runs(runs)
	if int(res.get("removed", 0)) == 0:
		return
	columns_fell += out.size()
	world.terrain_edited(res)
	_wait({"kind": "sand", "cols": out}, res, epoch)


func _fall_sand(delta: float) -> void:
	if _sand.is_empty():
		if _sand_mm.multimesh.visible_instance_count != 0:
			_sand_mm.multimesh.visible_instance_count = 0
		return
	var g := Gravity.strength() * SAND_GRAVITY_SCALE
	var plate := BrickWorld.get_plate_metres()
	var brick := BrickTerrain.get_brick_metres()
	var space := get_world_3d().direct_space_state
	var i := _sand.size() - 1
	while i >= 0:
		var c: Dictionary = _sand[i]
		c.v = minf(float(c.v) + g * delta, SAND_MAX_SPEED)
		var step := float(c.v) * delta
		# A piece under it this frame: it lands on the piece, as a piece.
		var at2: Vector2 = c.at
		var from := Vector3(at2.x, float(c.y) + 0.02, at2.y)
		var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * (step + 0.04),
				Layers.DEBRIS | Layers.FALLING)
		var hit := space.intersect_ray(q)
		if not hit.is_empty() and _is_piece_body(hit.collider):
			_land_on_piece(c, float(hit.position.y))
			_sand.remove_at(i)
			i -= 1
			continue
		# Down a plate at a time: never through a floor in one frame.
		var y := float(c.y)
		var done := false
		while step > 0.0:
			var d := minf(step, plate)
			var below := floori((y - d) / plate)
			if BrickTerrain.solid_at(int(c.x), below, int(c.z)) != 0:
				# Rests on that plate's top.
				y = (below + 1) * plate
				done = true
				break
			y -= d
			step -= d
		c.drop = float(c.drop) + (float(c.y) - y)
		c.y = y
		if done:
			_land_column(c)
			_sand.remove_at(i)
		elif float(c.drop) > SAND_MAX_DROP:
			_sand.remove_at(i)
		i -= 1
	var n := 0
	for c in _sand:
		n += (c.mats as PackedByteArray).size()
	var mm := _sand_mm.multimesh
	if mm.instance_count < n:
		# Grown, never shrunk every frame: a buffer swapped while drawn.
		mm.instance_count = maxi(n, maxi(mm.instance_count * 2, 64))
	mm.visible_instance_count = n
	# Its box said here: the renderer's own is the last frame's, so sand let go
	# where none was falling was culled for its first frame (a blink).
	var stud := BrickWorld.get_stud_metres()
	var box := AABB()
	var k := 0
	for c in _sand:
		var at: Vector2 = c.at
		var mats: PackedByteArray = c.mats
		var lv := _sand_light(c, brick)
		var col := AABB(Vector3(at.x - stud, float(c.y), at.y - stud),
				Vector3(stud * 2.0, mats.size() * brick, stud * 2.0))
		box = col if k == 0 else box.merge(col)
		for j in mats.size():
			var p := Vector3(at.x, float(c.y) + (j + 0.5) * brick, at.y)
			mm.set_instance_transform(k, Transform3D(Basis(), p))
			mm.set_instance_color(k, _colour(mats[j]))
			if sky != null:
				mm.set_instance_custom_data(k, lv)
			k += 1
	if k > 0:
		_sand_mm.custom_aabb = box


## A falling column's light (INSTANCE_CUSTOM: r sky, g block, as 0..1), its
## foot's cell asked when it falls into a new one and the frame's asking budget
## has room; till first asked, the eye's level.
func _sand_light(c: Dictionary, brick: float) -> Color:
	if sky == null:
		return Color()
	var at: Vector2 = c.at
	var cell := Vector3i(int(c.x), floori((float(c.y) + brick * 0.5) / brick), int(c.z))
	if c.get("lcell", Vector3i(1 << 30, 0, 0)) != cell and sky.has_room():
		c.lcell = cell
		var lv := sky.levels_at(Vector3(at.x, float(c.y) + brick * 0.5, at.y))
		c.light = Color(lv.x / 15.0, lv.y / 15.0, 0.0, 0.0)
	if not c.has("light"):
		var eye: float = float(world.get("_eye_sky")) if world != null else 15.0
		return Color(eye / 15.0, 0.0, 0.0, 0.0)
	return c.light


func _is_piece_body(o: Object) -> bool:
	for p in pieces.pieces:
		if p.body == o:
			return true
	return false


## A column that met a piece: a piece of its own (1x1 bricks, as it fell),
## dropped onto the piece it met. Drawn by the boxes it fell as.
func _land_on_piece(c: Dictionary, top_y: float) -> void:
	var mats: PackedByteArray = c.mats
	var n := mats.size()
	if n == 0:
		return
	var stud := BrickWorld.get_stud_metres()
	var brick := BrickTerrain.get_brick_metres()
	var chunk := bricks.create_chunk(Vector3i.ZERO, Vector3i(1, n * 3, 1))
	var cells := PackedInt32Array()
	var archs := PackedInt32Array()
	var cols := PackedByteArray()
	var one := int(palette.get("brick_1x1", 0))
	var holder := Node3D.new()
	add_child(holder)
	for j in n:
		cells.append_array([0, j * 3, 0])
		archs.append(one)
		cols.append(BrickTerrain.material_filament_index(mats[j]))
		var mi := MeshInstance3D.new()
		mi.mesh = _sand_mm.multimesh.mesh
		mi.material_override = (_box_material(mats[j]) as Material) if sky == null \
				else sky.item_material(_box_material(mats[j]))
		mi.position = Vector3(stud * 0.5, (j + 0.5) * brick, stud * 0.5)
		holder.add_child(mi)
	bricks.place_blocks(chunk, Vector3i.ZERO, cells, archs, cols)
	bricks.set_tension_per_stud(chunk, BrickStrength.tension() * TERRAIN_TIMES)
	# Chunk transforms are global; the column is in the terrain frame (the
	# mine world's origin shift, Docs/MineWorld.md 15).
	bricks.set_chunk_transform(chunk, world.global_transform * Transform3D(Basis(),
			Vector3(int(c.x) * stud, top_y + 0.02, int(c.z) * stud)))
	if _falling() >= MAX_FALLING:
		# A big sandfall onto pieces was a body a column: over the cap it is
		# crumbs, as a break's pieces are (PlanetPieces.shed).
		holder.free()
		var all := PackedInt32Array(range(n))
		if pieces.crumbs != null:
			pieces.crumbs.throw(bricks, chunk, all, Vector3.DOWN * minf(float(c.v), 6.0))
		pieces.crumbed_cap += 1
		bricks.release_chunk(chunk)
		return
	var p := pieces.adopt(chunk, holder)
	pieces.toppled -= 1
	p.body.linear_velocity = Vector3.DOWN * minf(float(c.v), 6.0)
	if sky != null:
		sky.track(p.body)
	columns_on_pieces += 1


static var _box_mats := {}

static func _box_material(m: int) -> StandardMaterial3D:
	if not _box_mats.has(m):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = _colour(m)
		mat.roughness = 0.9
		_box_mats[m] = mat
	return _box_mats[m]


## Its cells written back where it came to rest: plate `bottom` up, a brick a
## cell, only into air (a landing on what came since stacks on it).
func _land_column(c: Dictionary) -> void:
	var plate := BrickWorld.get_plate_metres()
	var bottom := roundi(float(c.y) / plate)
	var mats: PackedByteArray = c.mats
	var lo := Vector3i(1 << 30, 1 << 30, 1 << 30)
	var hi := -lo
	var tiles := {}
	var cut := PackedInt32Array()
	for j in mats.size():
		var y0 := bottom + j * 3
		var r: Dictionary = BrickTerrain.fill_box(Vector3i(int(c.x), y0, int(c.z)),
				Vector3i(int(c.x), y0 + 2, int(c.z)), mats[j], true)
		if int(r.get("changed", 0)) == 0:
			continue
		lo = Vector3i(mini(lo.x, r.box_lo.x), mini(lo.y, r.box_lo.y), mini(lo.z, r.box_lo.z))
		hi = Vector3i(maxi(hi.x, r.box_hi.x), maxi(hi.y, r.box_hi.y), maxi(hi.z, r.box_hi.z))
		cut.append_array(r.get("cut_boxes", PackedInt32Array()))
		var t: PackedInt32Array = r.tiles
		for q in range(0, t.size(), 2):
			tiles[Vector2i(t[q], t[q + 1])] = true
	if tiles.is_empty():
		return
	columns_landed += 1
	var flat := PackedInt32Array()
	for t in tiles:
		flat.append_array([t.x, t.y])
	world.terrain_edited({"tiles": flat, "box_lo": lo, "box_hi": hi, "changed": 1, "cut_boxes": cut})


static var _colours := {}

static func _colour(m: int) -> Color:
	if not _colours.has(m):
		_colours[m] = BrickWorld.get_filament_colour(BrickTerrain.material_filament_index(m))
	return _colours[m]


# --- pieces --------------------------------------------------------------------

## One loose group: its cells cleared, its bricks laid in a chunk of ours,
## its mesh begun; it falls once the tiles over it are rebuilt without it.
## `times`: its joints' strength, x the city's (the ground's TERRAIN_TIMES; a
## toppled building's 1.0, so it breaks where it lands as a city one does).
## `spin`: its angular velocity once it falls (a toppled building's lean).
## `awake`: kept from settling, and what is settled in its way woken, for
## TIP_AWAKE_MS (a toppled building: _keep_tipping).
## `surveyed`: `g` is a survey's answer, which the ground may have moved on
## from. False when it has, and nothing is done -- unless `force`: then the
## bricks that are gone are left out and the rest falls.
func _let_group_go(g: PackedInt32Array, times := TERRAIN_TIMES, spin := Vector3.ZERO, awake := false,
		surveyed := false, force := false) -> bool:
	var lo := Vector3i(1 << 30, 1 << 30, 1 << 30)
	var hi := -lo
	var runs := PackedInt32Array()
	for i in range(0, g.size(), 6):
		var x := g[i]
		var y := g[i + 1]
		var z := g[i + 2]
		lo = Vector3i(mini(lo.x, x), mini(lo.y, y), mini(lo.z, z))
		hi = Vector3i(maxi(hi.x, x + g[i + 3] - 1), maxi(hi.y, y + 2), maxi(hi.z, z + g[i + 4] - 1))
		for dz in g[i + 4]:
			for dx in g[i + 3]:
				runs.append_array([x + dx, z + dz, y, y + 2])
	if surveyed:
		var gone := BrickTerrain.runs_gone(runs)
		if not gone.is_empty():
			if not force:
				return false
			var left := _without(g, gone)
			return left.is_empty() or _let_group_go(left, times, spin, awake)
	if PuzzleSites.runs_sealed(runs):
		return true   # a sealed puzzle holds what it is joined to (Docs/MinePuzzles.md 2.6)
	var epoch := BrickTerrain.next_clear_epoch()   # just before the clear (_wait)
	var res: Dictionary = BrickTerrain.clear_runs(runs)
	if int(res.get("removed", 0)) == 0:
		return true
	world.terrain_edited(res)
	# Grid from zero, placed by its transform, as every piece's is (split_island):
	# piece_at and the landing rule read the grid in the chunk's own frame.
	var chunk := bricks.create_chunk(Vector3i.ZERO, hi - lo + Vector3i.ONE)
	bricks.set_chunk_transform(chunk, world.global_transform * Transform3D(Basis(), BrickWorld.grid_to_world(lo)))
	var cells := PackedInt32Array()
	var archs := PackedInt32Array()
	var cols := PackedByteArray()
	@warning_ignore("integer_division")
	var n := g.size() / 6
	cells.resize(n * 3)
	archs.resize(n)
	cols.resize(n)
	for b in n:
		var i := b * 6
		cells[b * 3] = g[i] - lo.x
		cells[b * 3 + 1] = g[i + 1] - lo.y
		cells[b * 3 + 2] = g[i + 2] - lo.z
		archs[b] = int(palette.get(_part(g[i + 3], g[i + 4]), palette.get("brick_1x1", 0)))
		cols[b] = BrickTerrain.material_filament_index(g[i + 5])
	bricks.place_blocks(chunk, Vector3i.ZERO, cells, archs, cols)
	bricks.set_tension_per_stud(chunk, BrickStrength.tension() * times)
	bricks.bake_chunk_async(chunk)
	groups_let_go += 1
	bricks_let_go += n
	_wait({"kind": "piece", "chunk": chunk, "job": [], "spin": spin, "awake": awake}, res, epoch)
	return true


## Group `g` without the bricks any of whose columns are in `gone` (runs of
## _let_group_go, a column each, in the bricks' order).
static func _without(g: PackedInt32Array, gone: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	var k := 0
	var run := 0
	for i in range(0, g.size(), 6):
		var n := g[i + 3] * g[i + 4]
		if k < gone.size() and gone[k] < run + n:
			while k < gone.size() and gone[k] < run + n:
				k += 1
		else:
			out.append_array(g.slice(i, i + 6))
		run += n
	return out


## Wait for the ground: `w` holds the tiles and sections its cells were
## cleared from (`res`, clear_runs') until it can be drawn in the same frame
## they stop drawing it (_release; Docs/MineWorld.md 20). `epoch`: the clear's
## number: a bake that sampled before it still draws the piece, and is not held.
func _wait(w: Dictionary, res: Dictionary, epoch: int) -> void:
	_owners += 1
	w["owner"] = "fall%d" % _owners
	w["rect"] = _tiles_rect(res)
	w["lo"] = res.get("box_lo")
	w["hi"] = res.get("box_hi")
	w["born"] = Time.get_ticks_msec()
	w["epoch"] = epoch
	world.hold_ground(w.rect, w.lo, w.hi, w.owner, epoch)
	_waiting.append(w)


static func _part(sx: int, sz: int) -> String:
	match Vector2i(sx, sz):
		Vector2i(4, 2): return "brick_2x4_x"
		Vector2i(2, 4): return "brick_2x4_z"
		Vector2i(2, 2): return "brick_2x2"
		Vector2i(2, 1): return "brick_1x2_x"
		Vector2i(1, 2): return "brick_1x2_z"
	return "brick_1x1"


## What waits for its tiles: let go in the frame they are swapped in without
## it, once its own mesh is made -- it holds them till then, they hold it till
## they are built (Docs/MineWorld.md 20) -- so the old tile and the falling
## thing never draw together, and never neither.
##
## TOGETHER: what is ready (its mesh made) is let go with the others ready in
## the same frame, their holds on each other's tiles aside -- several groups
## loosed by one break (a Mega Pickaxe face, a grenade) hold the same tiles,
## and checked one by one each waited for the others' holds: all of them,
## and the break's own hole, waited out WAIT_MAX_MS (2 s, --gate=multibreak).
func _release() -> void:
	var now := Time.get_ticks_msec()
	# The ready set: mesh made; then, to a fixed point, those whose ground is
	# ready with the set's holds aside (one that is not keeps its hold, which
	# may stop another).
	var ready_set := {}
	for w: Dictionary in _waiting:
		if w.kind != "piece" or _mesh_ready(w):
			ready_set[w.owner] = w
	var changed := true
	while changed and not ready_set.is_empty():
		changed = false
		for o in ready_set.keys():
			var w: Dictionary = ready_set[o]
			if not world.ground_ready(w.rect, w.lo, w.hi, ready_set) and now - int(w.born) < WAIT_MAX_MS:
				ready_set.erase(o)
				changed = true
	if ready_set.is_empty():
		return
	for o in ready_set:
		var w: Dictionary = ready_set[o]
		world.unhold_ground(w.rect, w.owner)
	for o in ready_set:
		var w: Dictionary = ready_set[o]
		world.swap_ground(w.rect, w.lo, w.hi)
	var i := 0
	while i < _waiting.size():
		var w: Dictionary = _waiting[i]
		if not ready_set.has(w.owner):
			i += 1
			continue
		_waiting.remove_at(i)
		if w.kind == "sand":
			_sand.append_array(w.cols)
		else:
			var p := pieces.adopt(int(w.chunk), null)
			pieces.toppled -= 1
			var spin: Vector3 = w.get("spin", Vector3.ZERO)
			if bool(w.get("awake", false)) and is_instance_valid(p.body):
				# A toppled building starts at rest on the edge of what held
				# it: asleep there, the physics never turns it (its weight is
				# a constant force, which does not wake a body).
				p.body.can_sleep = false
				p.body.angular_velocity = spin
				_tipping.append([p, Time.get_ticks_msec()])
			var mi: MeshInstance3D = w.get("mesh")
			if mi == null:
				pieces._start_mesh(p)
			else:
				# The mesh made while it waited, on the body as _hang_mesh puts one.
				mi.position = -p.local_com
				p.mesh_node = mi
				p.body.add_child(mi)
				if sky != null:
					sky.track(p.body)


## A waiting piece's mesh: its bake on a worker, then the ArrayMesh on one.
func _mesh_ready(w: Dictionary) -> bool:
	if w.has("mesh"):
		return true
	var chunk := int(w.chunk)
	var job: Array = w.job
	if job.is_empty():
		if not bricks.bake_ready(chunk):
			return false
		var arrays: Array = bricks.build_chunk_mesh(chunk)
		if arrays.is_empty():
			w["mesh"] = null
			return true
		var holder := [null]
		var task := WorkerThreadPool.add_task(func() -> void:
				var m := ArrayMesh.new()
				m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, IslandManager.UPLOAD_COMPRESS)
				holder[0] = m, true, "ground piece")
		w["job"] = [task, holder]
		return false
	if not WorkerThreadPool.is_task_completed(int(job[0])):
		return false
	WorkerThreadPool.wait_for_task_completion(int(job[0]))
	# Waited: forget it, or _exit_tree waits on it again ("Invalid Task ID").
	w["job"] = []
	var mesh: ArrayMesh = (job[1] as Array)[0]
	if mesh == null:
		w["mesh"] = null
		return true
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = pieces.brick_material
	mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	pieces.add_studs(mi, int(w.chunk))
	w["mesh"] = mi
	return true


## The piece whose body is `o`, or null.
func piece_of_body(o: Object) -> PlanetPieces.Piece:
	for p in pieces.pieces:
		if p.body == o and p.fading_since == 0:
			return p
	return null


## The brick of piece `p` at world `point`, as an outline's transform (a unit
## box scaled to it, a hair larger), or null when no live brick is there.
func piece_brick_xform(p: PlanetPieces.Piece, point: Vector3) -> Variant:
	var xf := bricks.get_chunk_transform(p.chunk)
	var l := xf.affine_inverse() * point
	var cs := BrickWorld.get_cell_size()
	var dims := bricks.get_chunk_dims(p.chunk)
	var c := Vector3i(floori(l.x / cs.x), floori(l.y / cs.y), floori(l.z / cs.z))
	if c.x < 0 or c.y < 0 or c.z < 0 or c.x >= dims.x or c.y >= dims.y or c.z >= dims.z:
		return null
	var bid := bricks.block_at(p.chunk, c + bricks.get_chunk_origin(p.chunk))
	if bid < 0 or not bricks.is_block_alive(p.chunk, bid) or bricks.is_block_absent(p.chunk, bid):
		return null
	var box := bricks.get_blocks_box(p.chunk, PackedInt32Array([bid]))
	return xf * Transform3D(Basis.from_scale(box.size * 1.004), box.position - box.size * 0.002)


## Mined (build mode): the brick of `p` at world `point` goes, whole. True if
## one did.
func mine_piece(p: PlanetPieces.Piece, point: Vector3) -> bool:
	return pieces.damage(p, point, {"blast": false, "radius": 0.0, "hp": 1 << 20}) > 0


## A shot at world `point` meeting a piece: it is that piece's. False when
## there is no piece there.
func shoot(point: Vector3, dir: Vector3, shot) -> bool:
	# Past the studs' shapes into the brick, and THERE for the damage too: a
	# round that met a top face 5 cm in wore the empty stud layer, forever.
	var inside := point + dir.normalized() * 0.1
	var p := pieces.piece_at(inside)
	if p == null:
		return false
	pieces.damage(p, inside, shot if shot is Dictionary else {})
	return true


# --- kept, unloaded, saved -----------------------------------------------------

func _tile_of(p: PlanetPieces.Piece) -> Vector2i:
	# Piece boxes are global; tiles are in the mine world's terrain frame
	# (its origin shift, Docs/MineWorld.md 15).
	var c: Vector3 = world.to_local(pieces.world_box(p).get_center())
	var tm := BrickTerrain.get_tile_studs() * BrickWorld.get_stud_metres()
	return Vector2i(floori(c.x / tm), floori(c.z / tm))


func _record(p: PlanetPieces.Piece) -> Dictionary:
	var r := ChunkRecord.capture(bricks, p.chunk)
	if r.block_count() == 0:
		return {}
	return {"record": r.to_data(bricks),
			"at": world.global_transform.affine_inverse() * bricks.get_chunk_transform(p.chunk),
			"mid": world.global_transform.affine_inverse() * pieces.world_box(p).get_center(),
			# Not settled: it goes on falling when it is laid again.
			"awake": not p.settled}


## Settled pieces out of the near-detail tier are put away; past max_loaded
## the farthest from the player are too. Put away: a piece of more than
## SMALL_MAX bricks to a record where it lies (laid again when its tile is
## near-detail and there is room, nearest first), a smaller one deleted.
func _tend() -> void:
	# Global, as the pieces' boxes are (world._eye() is the terrain frame).
	var eye: Vector3 = world._eye_render()
	var bottom := (BrickTerrain.get_bedrock_plate() - 30) * BrickWorld.get_plate_metres()
	var i := pieces.pieces.size() - 1
	while i >= 0:
		var p: PlanetPieces.Piece = pieces.pieces[i]
		i -= 1
		if p.fading_since != 0 or not is_instance_valid(p.body):
			continue
		if not p.settled and world.to_local(p.body.global_position).y < bottom:
			# Out of the world: it would fall, and count as moving, forever.
			if p.job.is_empty():
				lost += 1
				_drop_piece(p)
			continue
		# A moving one too: its ground's collider goes with the tile.
		if not world.near_tile(_tile_of(p)):
			_put_away(p, false)
	# Over the cap: the farthest settled ones go.
	var laid := _laid()
	if laid.size() > max_loaded:
		var far := _settled_by_distance(eye)
		var k := far.size() - 1
		while laid.size() > max_loaded and k >= 0:
			# Not a big one (a toppled building lying in sight): the cap is
			# for rubble, and a building vanishing in view was worse than a
			# few pieces over it.
			if (far[k][1] as PlanetPieces.Piece).bricks > KEEP_LAID_BRICKS:
				k -= 1
				continue
			_put_away(far[k][1], true)
			laid.erase(far[k][1])
			k -= 1
	# Laid again: the nearest put-away pieces whose tile is near-detail, while
	# there is room -- or in place of a laid one well farther off.
	var want: Array = []
	var xf := world.global_transform
	for t in _dormant:
		if not world.near_tile(t):
			continue
		for d in _dormant[t]:
			var local: Vector3 = d.get("mid", (d.at as Transform3D).origin)
			want.append([eye.distance_to(xf * local), t, d])
	if want.is_empty():
		return
	want.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var far2 := _settled_by_distance(eye)
	var n := 0
	for w in want:
		if n >= RELOAD_PER_TEND:
			break
		if laid.size() >= max_loaded:
			if far2.is_empty() or float(far2[-1][0]) < float(w[0]) + SWAP_MARGIN:
				break
			var gone: PlanetPieces.Piece = far2.pop_back()[1]
			_put_away(gone, true)
			laid.erase(gone)
		var recs: Array = _dormant[w[1]]
		recs.erase(w[2])
		if recs.is_empty():
			_dormant.erase(w[1])
		var before := pieces.pieces.size()
		pieces.restore([w[2]])
		if pieces.pieces.size() > before:
			laid.append(pieces.pieces[-1])
			reloaded += 1
			if bool(w[2].get("awake", false)):
				_rewake.append([pieces.pieces[-1], Time.get_ticks_msec()])
		n += 1


## The pieces laid now, not on their way out.
func _laid() -> Array:
	var out := []
	for p in pieces.pieces:
		if p.fading_since == 0 and is_instance_valid(p.body):
			out.append(p)
	return out


## [distance, piece] of the settled pieces laid, nearest first.
func _settled_by_distance(eye: Vector3) -> Array:
	var out: Array = []
	for p in pieces.pieces:
		if p.settled and p.fading_since == 0 and is_instance_valid(p.body):
			out.append([eye.distance_to(pieces.world_box(p).get_center()), p])
	out.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	return out


## Out of the world: a record if it is big enough to keep, else deleted --
## shrunk away (PlanetPieces' fade) when it may be in view (`seen`), at once
## when its tile is not even drawn.
func _put_away(p: PlanetPieces.Piece, seen: bool) -> void:
	# Its mesh still being made on a worker: next tend (freeing the chunk under
	# a bake is a crash).
	if not p.job.is_empty():
		return
	if bricks.get_alive_block_count(p.chunk) <= SMALL_MAX:
		deleted += 1
		if seen:
			p.fading_since = Time.get_ticks_msec()
		else:
			_drop_piece(p)
		return
	var d := _record(p)
	if not d.is_empty():
		var t := _tile_of(p)
		if not _dormant.has(t):
			_dormant[t] = []
		(_dormant[t] as Array).append(d)
	_drop_piece(p)
	unloaded += 1


func _drop_piece(p: PlanetPieces.Piece) -> void:
	if is_instance_valid(p.body):
		p.body.queue_free()
	bricks.release_chunk(p.chunk)
	pieces.pieces.erase(p)
	if p.settled:
		pieces.settled_count -= 1


func dormant_count() -> int:
	var n := 0
	for t in _dormant:
		n += (_dormant[t] as Array).size()
	return n


## Every piece, laid or not: records where each lies. One still falling is
## kept where it is now, and falls on from there when it is laid again.
func to_save() -> Array:
	var out := []
	for p in pieces.pieces:
		if p.chunk < 0 or not is_instance_valid(p.body) or p.fading_since != 0:
			continue
		var d := _record(p)
		if not d.is_empty():
			out.append(d)
	for t in _dormant:
		out.append_array(_dormant[t])
	return out


## Back from to_save: each kept as a record under its tile, laid when its
## tile is near-detail (the next tend).
func restore(saved: Array) -> void:
	var tm := BrickTerrain.get_tile_studs() * BrickWorld.get_stud_metres()
	var cs := BrickWorld.get_cell_size()
	for d in saved:
		if not (d is Dictionary) or not d.has("record") or not d.has("at"):
			continue
		var at: Transform3D = d.at
		var dims = (d.record as Dictionary).get("dims", Vector3i.ONE)
		var mid := at * (Vector3(dims) * cs * 0.5) if dims is Vector3i else at.origin
		var t := Vector2i(floori(mid.x / tm), floori(mid.z / tm))
		if not d.has("mid"):
			d["mid"] = mid
		if not _dormant.has(t):
			_dormant[t] = []
		(_dormant[t] as Array).append(d)
	_tend_in = 0.0


func readout() -> String:
	var store: Dictionary = BrickTerrain.get_tile_pack_stats()
	return "ground: %d surveys (%d solved, last %.1f ms, worst %.1f: %s), %d pieces (%d bricks) let go, %d laid (cap %d), %d put away, %d deleted, %d caught, %d lost, %d deferred, %d asked again; sand %d fell, %d landed, %d on pieces, %d falling; tile store %d kept, %d read, %d packed" % [
			surveys, solves, last_survey_ms, worst_survey_ms, worst_survey_parts, groups_let_go, bricks_let_go,
			pieces.pieces.size(), max_loaded, dormant_count(), deleted, caught, lost, deferred, stale_groups, columns_fell, columns_landed,
			columns_on_pieces, _sand.size(), int(store.kept), int(store.hits), int(store.packs)]


func _exit_tree() -> void:
	if _job >= 0:
		WorkerThreadPool.wait_for_task_completion(_job)
		_job = -1
	for w in _waiting:
		var job: Array = w.get("job", [])
		if not job.is_empty():
			WorkerThreadPool.wait_for_task_completion(int(job[0]))
		if w.has("mesh") and w.mesh != null and is_instance_valid(w.mesh):
			(w.mesh as Node).free()
