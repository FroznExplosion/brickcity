extends RefCounted
## -- --gate=puzzles (Docs/MinePuzzles.md 9, 10, 12): the puzzle sites in the
## real mine world, the player's way where it matters (the builder's RMB and
## LMB, the wrench, a real shot, a pickaxe, a blast, standing on plates), and
## a picture of every kind so the LOOKS get checked -- the probe
## (puzzle_probe) checks the rules on a ground of its own and sees nothing.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=puzzles
##
## What each check is for:
##   place     RMB with a solve brick on flat ground lays a site in front of it
##             (lights out first: `place_kind`), its floor sealed.
##   bound     a receiver on the brick's channel, a door and a locked chest
##             touching it, and a player's lever beside the door: the door
##             stays shut, the chest locked (2.8).
##   seal      a real shot at the floor, a pickaxe on it, a blast over a plate,
##             a shot at the door: nothing breaks, the refusals are counted,
##             the subtitle says "sealed" (2.6).
##   plates    standing on a lights-out plate flips its cross; three steps
##             along the light-once walk light three plates; simon plays its
##             first note when stepped on, named in a subtitle (10).
##   wrench    RMB with the wrench on the solve brick steps lights out ->
##             light once -> order -> simon -> combination (9).
##   tablet    RMB on a clue tablet reads it out as a subtitle.
##   sliding   (step 3, 13) the wrench lays the parking board: the frame open at
##             the key's row, the pieces where the board says; its answer
##             played with the builder's RMB aimed at the end each piece
##             should go to (the back end turns the arrow round) up to the
##             last move -- every piece moved where the board said, not yet
##             solved, the last move brings the key out (on the board).
##   reset     RMB on the reset lever after playing the board: back as it
##             started (14).
##   blocks    hold them down: RMB on a block from behind it, the player
##             standing there, pushes it a step; the plan's pushes until a
##             block stands on a plate, that plate lit. Sum: the plates show
##             their numbers, the tablet the target.
##   solve     the dials turned with RMB to the answer: solved, the receiver
##             gives 15, the door opens, the locked chest unlocks, the seal is
##             gone (2.2).
##   aqueduct  (15) the wrench lays the aqueduct and the lava one (pictures);
##             a second solve brick behind the first lays an aqueduct that is
##             solved by RMB on its tiles' bricks: each turn's walls where
##             the model says, solved, and REAL water stands in every basin's
##             pit (BrickFluid), the channels full.
##   shape     (16) the wrench lays a shape puzzle (pictures: the frame, the
##             mural); a third solve brick lays one, its shape is built in
##             the frame through the terrain's own edit path, a stud short
##             (not solved), then whole (solved).
##   statues   (17) the wrench lays a knight's path, queens and point the
##             statues; the knight walked by RMB (statue, then square) to a
##             move short of the gold, a queen lifted and set down, an idol
##             turned a quarter (pictures).
##   mirrors   (18) the wrench lays the mirrors puzzle on the wiring's laser
##             parts; every mirror set right by RMB but the last: the beam is
##             drawn and does not end on its receiver (pictures).
##   weights   (19) the wrench lays a weights puzzle; a jug filled by RMB
##             from a real bucket (three tiles gone) reads 5 on its plate,
##             tipped out and sand put in, 8 (pictures).
##   note      a note brick and a lever: on, its note; kept on, a buzz.
##   circuits  (20) read: a lever thrown by RMB, the real lamp as the logic
##             says; fix: a socket's gate changed by RMB (pictures).
##   sokoban   (21) the wrench lays a crate level: the wall three bricks tall,
##             open at the entrance; every push of its answer but the last by
##             RMB with the player flown into the cell behind the crate; not
##             solved yet, the last push would solve it (pictures).
##   knight room (21.4; remember the way since 21.16) the wrench lays a
##             36-stud room (walls, entrance, 64 tiles shut, the way marked);
##             on foot (pawn driven by actions) walked in onto the start (the
##             marks show), onto the way's first tile (they fade), a step off
##             the way into the pit (all open), climbed out by the entrance
##             (all shut, marked again), the whole way walked: solved. Logs
##             every kind's laying cost (the RMB, the worst frame after).
##   crate jam (21.5) the wrench lays it in the same room size (walls, the
##             entrance and exit open, its crates, the way shut); the answer
##             pushed by RMB with the player flown into the square behind each
##             crate's end; not solved till walked: on foot (pawn driven) from
##             the step outside the entrance, square by square along the way
##             to the exit square (solved), out of its gap (pictures).
##   water levels (21.6) the wrench lays it; the real water (BrickFluid,
##             read back with cell_info: a gate may) as the model says once
##             laid; the answer by the builder's RMB on the wheels, each run
##             timed and read back (the model's depths, flat, none lost); the
##             water still a while later (none drifted, the active cells
##             logged); solved by the last run only; the pawn put in the low
##             tank swims; pictures.
##   pictures  user://dev/puzzles_*.png -- every kind (gold brick, dials and
##             their numbers, tablets and symbols, plate glow), the sealed and
##             tablet subtitles, simon playing, the solved door and chest, and
##             the puzzle items' icons in the hotbar (the padlock).
## Preloaded by mine_world.gd (`--gate=puzzles`).

var w: Node = null
var fails: Array[String] = []
var stud := 0.0
var plate := 0.0


func check(what: String, ok: bool) -> void:
	print("[puzzles-gate] %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails.append(what)


func run(host: Node) -> void:
	w = host
	var wr: MineWiring = w.wiring
	stud = BrickWorld.get_stud_metres()
	plate = BrickWorld.get_plate_metres()
	w._time = 0.5
	w.set_on_foot(false)
	await w._frames(30)
	w.builder.aim_trees = false

	# A flat patch by the spawn, 64 x 52 studs of stone (8 courses deep: no
	# cave under it to take a floor whose seal lifts), nothing over it: the
	# site, and room behind the solve brick for the overview camera (no tree
	# in front of it).
	var eye: Vector3 = w._eye()
	var x0 := floori(eye.x / stud) + 4
	var z0 := floori(eye.z / stud)
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var top := floori(float(s0 + 1) / 3.0) * 3 - 1
	# Not under a generated lake's top: its water is not stored until a cell
	# is disturbed, and the aqueducts' water wakes it -- the lake then fills
	# the patch (2026-12-12, the new generator's spawn). Moved along +x until
	# no lake stands over any of the patch's corners or middle.
	for step in 12:
		var dry := true
		for p in [Vector2i(0, 0), Vector2i(-34, -26), Vector2i(40, -26), Vector2i(-34, 26), Vector2i(40, 26)]:
			if BrickFluid.lake_top(x0 + p.x, z0 + p.y) >= floori((top + 1) / 3.0) - 2:
				dry = false
		if dry:
			break
		print("[puzzles-gate] a lake over the patch at x %d: moved on" % x0)
		x0 += 72
		s0 = BrickTerrain.surface_plate(x0, z0)
		top = floori(float(s0 + 1) / 3.0) * 3 - 1
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 34, top + 1, z0 - 26), Vector3i(x0 + 40, top + 180, z0 + 26), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 34, top - 24, z0 - 26), Vector3i(x0 + 40, top, z0 + 26), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	# Trees are not cells: fell the ones standing on the patch.
	var fell: Array[Vector2i] = []
	if w._trees != null:
		var lists: Array = w._trees._cells.values() if w._trees.streaming else [w._trees._placed]
		for rows in lists:
			for row in rows:
				if int(row.x) >= x0 - 38 and int(row.x) <= x0 + 40 and int(row.z) >= z0 - 30 and int(row.z) <= z0 + 26:
					fell.append(Vector2i(int(row.x), int(row.z)))
	for c in fell:
		w.fell_tree(c)
	await w._frames(20)
	wr.clear()
	var y := top + 1

	# --- place: RMB with a solve brick, the camera looking +x
	w._fly_to(Vector3((x0 - 4) * stud, y * plate + 2.0, (z0 + 0.5) * stud), Vector3(1, 0, 0))
	await w._frames(10)
	PuzzleSites.place_kind = "lights_out"
	_hold(&"solve_brick")
	w.builder.target = {"cell": Vector3i(x0, top, z0), "normal": Vector3i.UP,
			"position": Vector3((x0 + 0.5) * stud, y * plate, (z0 + 0.5) * stud)}
	check("RMB with a solve brick puts one down", w.builder.place_target())
	PuzzleSites.place_kind = ""
	await w._frames(14)
	var sb := _first(wr, &"solve_brick")
	check("the solve brick is there", sb.x != 1 << 30)
	check("it made a site (%d)" % wr.sites.size(), wr.sites.size() == 1)
	if wr.sites.size() != 1:
		_finish()
		return
	var s: Dictionary = wr.sites.values()[0]
	check("the site is lights out (place_kind)", str(s.kind) == "lights_out")
	var f := int(s.facing)
	var fwd: Vector3i = PuzzleSites.SIDES[f]
	var right: Vector3i = PuzzleSites.SIDES[MineWiring.right_of(f)]
	# `-- --gate=puzzles --walks=N`: the rooms walked on foot alone, N times
	# over (each time another board): what fails now and then shows.
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--walks="):
			while str(s.kind) != "sokoban":
				PuzzleSites.reroll(wr, int(s.id), -1, true)
				await w._frames(2)
			for room: Callable in [_knight_room, _crate_jam, _water_levels]:
				for i in int(arg.get_slice("=", 1)):
					print("[puzzles-gate] --- %s, round %d" % [room.get_method(), i + 1])
					await room.call(wr, sb, s, fwd, right)
			_finish()
			return
	# By the solve brick, away from the plates: the pictures from here keep
	# the player off them (a step there would say something over the seal).
	var floor_cell := PuzzleSites.at(wr, s, PuzzleSites.SIZE - 2, 1, -1)
	check("its floor is sealed", PuzzleSites.cell_sealed(floor_cell) and BrickTerrain.solid_at(floor_cell.x, floor_cell.y, floor_cell.z) != 0)

	# --- bound: a locked chest behind the brick, a receiver on its channel
	# touching it, a door beside the receiver, a player's lever by the door.
	var p := sb - fwd * 6 - right * 3
	# Loose ground (gravel, sand) from higher up may have come down on the
	# patch since it was cleared (the generator's cliffs, 2026-12-11): the
	# spot behind the brick cleared again.
	var ca := sb - fwd * 12 - right * 8
	var cb := sb - fwd + right * 8 + Vector3i(0, 20, 0)
	w.terrain_edited(BrickTerrain.fill_box(PuzzleSites._min(ca, cb), PuzzleSites._max(ca, cb), 0, false))
	await w._frames(4)
	var block := Vector3i(floori(p.x / float(MineChests.STUDS)), y, floori(p.z / float(MineChests.STUDS)))
	var clo: Vector3i = w.chests.lo_cell(block)
	if not w.chests.can_place(block):
		print("[puzzles-gate] chest at %s: overlaps %s, solid %s, held %s, there %s" % [block,
				w.chests.overlaps(w.chests.box_of(block)), w.chests._any_solid(block), w.chests._supported(block),
				w.chests.chests.has(MineChests.key_of(block))])
		var lo0: Vector3i = w.chests.lo_cell(block)
		for dx in MineChests.STUDS:
			for dz in MineChests.STUDS:
				for dy in MineChests.PLATES:
					var k := lo0 + Vector3i(dx, dy, dz)
					if BrickTerrain.solid_at(k.x, k.y, k.z) != 0:
						print("[puzzles-gate]   solid %s mat %d (floor top %d, patch top %d, sb %s, surface %d)" % [k,
								BrickTerrain.solid_at(k.x, k.y, k.z), y, top, sb, BrickTerrain.surface_plate(k.x, k.z)])
	check("a locked chest put down behind the brick", w.chests.place(block, [], false, &"locked_chest"))
	var ckey := MineChests.key_of(block)
	var rx := 2 if right.x > 0 else (-1 if right.x < 0 else 0)
	var rz := 2 if right.z > 0 else (-1 if right.z < 0 else 0)
	var recv := clo + Vector3i(rx, 0, rz)
	var door := recv + right
	check("a receiver on the brick's channel, touching the chest",
			wr.place_device(recv, &"wire_receiver", false, false, 0, int(s.channel)))
	check("a door beside it", wr.place_device(door, &"door", false, false, f))
	var lever := door - fwd
	check("a lever of the player's beside the door, on", wr.place_device(lever, &"lever", true, false))
	await w._frames(16)
	check("the receiver and the door are bound to the puzzle", PuzzleSites.is_bound(wr, recv) and PuzzleSites.is_bound(wr, door))
	check("the door stays shut with the lever on", not wr.is_open(door))
	check("the chest is locked", w.chests.locked(ckey))

	# --- lights out: its picture, then a step on a plate
	var mid := _site_mid(s)
	await _overview(s, "puzzles_lights_out.png")
	var ps: Array = PuzzlePlates.plates(wr, s)
	var lit0: Array = ps.map(func(c): return bool(wr.devices[c].lit))
	var middle: Vector3i = _plate_at(wr, s, [1, 1])
	await _step(wr, middle if middle.x != 1 << 30 else ps[0], fwd)
	var flipped := 0
	for i in ps.size():
		if bool(wr.devices[ps[i]].lit) != bool(lit0[i]):
			flipped += 1
	check("lights out: standing on the middle plate flips its cross (%d)" % flipped, flipped == 5)
	await _overview(s, "puzzles_lights_out_step.png")

	# --- seal: a real shot, a pickaxe, a blast, a shot at the door
	var r0 := PuzzleSites.refused
	var fp := Vector3((floor_cell.x + 0.5) * stud, (floor_cell.y + 1) * plate, (floor_cell.z + 0.5) * stud)
	w._mine(w.to_global(fp), Vector3.DOWN, null)
	await w._frames(20)
	check("a real shot at the floor: it stays", BrickTerrain.solid_at(floor_cell.x, floor_cell.y, floor_cell.z) != 0)
	check("the shot is refused (%d)" % (PuzzleSites.refused - r0), PuzzleSites.refused > r0)
	var said: String = wr._say.text if wr._say != null else ""
	check("the subtitle says it is sealed (%s)" % said, said.contains("sealed") and wr._say.visible)
	await _picture(fp, Vector3(-fwd) * 3.0 + Vector3(0, 3.0, 0) - Vector3(right) * 1.0, "puzzles_sealed.png", true)
	_hold(&"pickaxe")
	# Over the floor cell looking down: the eye's ray meets the floor first
	# (from the picture spot it met a detail piece by the patch, taken whole).
	w._fly_to(fp + Vector3(0, 0.2, 0) - Vector3(fwd) * 0.6, Vector3(fwd))
	w.walker.pitch = -1.3
	await w._frames(6)
	var r1 := PuzzleSites.refused
	w.builder.target = {"cell": floor_cell, "normal": Vector3i.UP, "position": fp - Vector3(0, 0.01, 0),
			"material": PuzzleSites.temple_material()}
	w.builder.break_target()
	await w._frames(20)
	check("a pickaxe on the floor: it stays", BrickTerrain.solid_at(floor_cell.x, floor_cell.y, floor_cell.z) != 0)
	check("the pickaxe is refused", PuzzleSites.refused > r1)
	var pc: Vector3 = wr.device_box(ps[0]).get_center()
	w.blast(w.to_global(pc), 2.0)
	await w._frames(30)
	check("a blast over a plate: the plate and the floor stay", wr.devices.has(ps[0])
			and BrickTerrain.solid_at(floor_cell.x, floor_cell.y, floor_cell.z) != 0)
	var db: AABB = wr.device_box(door)
	w._mine(w.to_global(db.get_center() - Vector3(fwd) * (db.size.x * 0.5 if fwd.x != 0 else db.size.z * 0.5)), Vector3(fwd), null)
	await w._frames(20)
	check("a real shot at the door: it stays, shut", wr.devices.has(door) and not wr.is_open(door))
	check("the solve brick is still there", wr.devices.has(sb))

	# --- wrench: the next kind, light once
	check("wrench -> light once", await _wrench(wr, sb, s, "light_once"))
	await _overview(s, "puzzles_light_once.png")
	var walk: Array = PuzzleSites.solution(wr, s)
	for i in mini(3, walk.size()):
		await _step(wr, _plate_at(wr, s, walk[i]), fwd)
	var lit := PuzzlePlates.plates(wr, s).filter(func(c): return bool(wr.devices[c].lit)).size()
	check("light once: three steps along the walk, three lit (%d)" % lit, lit == 3)
	await _overview(s, "puzzles_light_once_lit.png")

	# --- order: the plates and the tablet that lists the order
	check("wrench -> order", await _wrench(wr, sb, s, "order"))
	await _overview(s, "puzzles_order.png")
	var tab := _first_of(wr, s, &"clue_tile")
	if tab.x != 1 << 30:
		await _closeup(wr, tab, "puzzles_order_tablet.png")

	# --- simon: step on a plate, it plays; the note named in a subtitle
	check("wrench -> simon", await _wrench(wr, sb, s, "simon"))
	await _overview(s, "puzzles_simon.png")
	var sp: Array = PuzzlePlates.plates(wr, s)
	await _step(wr, sp[0], fwd)
	var playing := false
	for i in 400:
		await w._frames(1)
		if PuzzlePlates.plates(wr, s).any(func(c): return bool(wr.devices[c].lit)) \
				and PuzzleSites.last_said.begins_with("[tone"):
			playing = true
			break
	check("simon: stepped on, it plays a note (%s)" % PuzzleSites.last_said, playing)
	if playing:
		await _picture(mid, _over(s), "puzzles_simon_playing.png", true)

	# --- sliding: the parking board, played by RMB short of its last move
	check("wrench -> sliding", await _wrench(wr, sb, s, "sliding"))
	await _overview(s, "puzzles_sliding.png")
	var key: Array = s.data.pieces[0]
	var gap_u := PuzzleSites.SIZE - 1 if int(s.data.exit) > 0 else 0
	var gap := PuzzleSites.at(wr, s, gap_u, 2 + int(key[1]) * PuzzleSlide.SQ)
	var wall := PuzzleSites.at(wr, s, PuzzleSites.SIZE - 1 - gap_u, 2 + int(key[1]) * PuzzleSlide.SQ)
	check("sliding: the frame is open at the key's row, shut across from it",
			BrickTerrain.solid_at(gap.x, gap.y, gap.z) == 0 and BrickTerrain.solid_at(wall.x, wall.y, wall.z) != 0)
	var answer: Array = PuzzleSites.solution(wr, s)
	var board_start := str(s.data.pieces)
	_hold(&"stone")
	var went := true
	for i in answer.size() - 1:
		var m: Array = answer[i]
		var want := PuzzleSlide.play(s.data.pieces, [m])
		var c := PuzzleSlide.device_of(wr, s, int(m[0]))
		# Aim at the end of the piece it should go to.
		var b := wr.device_box(c)
		var axis := int(s.data.pieces[int(m[0])][3])
		var dir := Vector3(PuzzleSites.SIDES[MineWiring.right_of(f)] if axis == 0 else fwd) * float(m[1])
		var end_at := b.get_center() + dir * (b.size.x if dir.x != 0.0 else b.size.z) * 0.4 + Vector3(0, b.size.y * 0.5, 0)
		w.builder.target = {"device": c, "position": end_at}
		w.builder.place_target()
		await w._frames(8)
		if str(s.data.pieces) != str(want):
			went = false
			check("sliding: move %d %s went where the board says (%s)" % [i, str(m), PuzzleSites.last_said], false)
			break
	check("sliding: %d moves by RMB, each where the board said" % (answer.size() - 1), went)
	check("sliding: not solved before its last move", not bool(s.solved))
	check("sliding: the last move brings the key out",
			PuzzleSlide.at_exit(PuzzleSlide.play(s.data.pieces, [answer[answer.size() - 1]]), int(s.data.exit)))
	await _overview(s, "puzzles_sliding_near.png")
	# The reset lever (14): RMB, the board as it started.
	var rl := _first_of(wr, s, &"reset_lever")
	check("sliding: a reset lever by the solve brick", rl.x != 1 << 30)
	if rl.x != 1 << 30:
		w.builder.target = {"device": rl, "position": wr.device_box(rl).get_center()}
		w.builder.place_target()
		await w._frames(12)
		check("reset lever: the board is back as it started (%s)" % PuzzleSites.last_said,
				str(s.data.pieces) == board_start and not bool(s.solved))
		await _picture(wr.device_box(rl).get_center(), Vector3(-fwd) * 1.6 + Vector3(0, 1.2, 0) + Vector3(right) * 1.2,
				"puzzles_reset_lever.png", true)
	var kc := PuzzleSlide.device_of(wr, s, 0)
	if wr.devices.has(kc):
		await _picture(wr.device_box(kc).get_center(), Vector3(-fwd) * 2.2 + Vector3(0, 2.4, 0) - Vector3(right) * 1.2,
				"puzzles_sliding_key.png")

	# --- hold them down: push blocks from behind, the player standing there
	check("wrench -> hold down", await _wrench(wr, sb, s, "hold_down"))
	await _overview(s, "puzzles_hold_down.png")
	var plan: Array = (PuzzleSites.solution(wr, s) as Array).filter(func(m): return str(m[0]) != "stand")
	var on_plate := false
	var pushed := 0
	_hold(&"stone")
	for i in plan.size() - 1:
		var m: Array = plan[i]
		var bc := PuzzlePlates.block_of(wr, s, int(m[0]))
		var step: Vector3i = PuzzleSites.SIDES[MineWiring.right_of(f)] * int(m[1]) + fwd * int(m[2])
		var bb := wr.device_box(bc)
		var feet := Vector3(bb.get_center().x, y * plate, bb.get_center().z) - Vector3(step) * stud * 2.2
		w._fly_to(feet, Vector3(step))
		await w._frames(6)
		w.builder.target = {"device": bc, "position": bb.get_center()}
		w.builder.place_target()
		await w._frames(8)
		var nb := PuzzlePlates.block_of(wr, s, int(m[0]))
		if nb == bc or nb.x == 1 << 30:
			print("[puzzles-gate] push: block %s mid %s, player %s, feet asked %s, rmb_repeat %s, hand %s" % [bc,
					bb.get_center(), PuzzleBlocks._player(wr), feet, w.builder.rmb_repeat, w.builder.hand_kind()])
			check("hold down: push %d %s went (%s)" % [i, str(m), PuzzleSites.last_said], false)
			break
		pushed += 1
		for pc2 in PuzzlePlates.plates(wr, s):
			if PuzzleBlocks.weighs_on(wr, pc2):
				on_plate = true
		if on_plate:
			break
	w._fly_to(Vector3(mid.x, y * plate + 4.0, mid.z) - Vector3(fwd) * 6.0, Vector3(fwd))
	await w._frames(12)
	check("hold down: %d pushes by RMB from behind, each a step" % pushed, pushed > 0)
	var lit_plate := PuzzlePlates.plates(wr, s).any(func(c): return PuzzleBlocks.weighs_on(wr, c) and bool(wr.devices[c].lit))
	check("hold down: a block on a plate, that plate lit", lit_plate or plan.size() < 2)
	check("hold down: not solved yet", not bool(s.solved))
	await _overview(s, "puzzles_hold_down_pushed.png")

	# --- sum: numbers on the plates, the target on the tablet
	check("wrench -> sum", await _wrench(wr, sb, s, "sum"))
	await _overview(s, "puzzles_sum.png")
	var numbered := true
	for pc3 in PuzzlePlates.plates(wr, s):
		var e: Dictionary = wr.devices[pc3]
		numbered = numbered and e.has("num") and is_instance_valid(e.node) \
				and (e.node as Node).get_node_or_null("Number") != null
	check("sum: every plate shows its number", numbered)
	var stab := _first_of(wr, s, &"clue_tile")
	check("sum: the tablet names the target", stab.x != 1 << 30
			and str(wr.devices[stab].text).contains(str(int(s.data.target))))
	var p0: Vector3i = PuzzlePlates.plates(wr, s)[0]
	await _picture(wr.device_box(p0).get_center(), Vector3(-fwd) * 2.0 + Vector3(0, 2.6, 0), "puzzles_sum_numbers.png")

	# --- aqueducts: the water one, then the lava one (pictures; the full solve
	# is the second site's, below)
	check("wrench -> aqueduct", await _wrench(wr, sb, s, "aqueduct"))
	await w._frames(60)
	await _overview(s, "puzzles_aqueduct.png")
	check("wrench -> lava aqueduct", await _wrench(wr, sb, s, "lava_aqueduct"))
	await w._frames(60)
	await _overview(s, "puzzles_lava_aqueduct.png")
	check("wrench -> shape", await _wrench(wr, sb, s, "shape"))
	await _overview(s, "puzzles_shape.png")
	var mur := _first_of(wr, s, &"clue_tile")
	if mur.x != 1 << 30:
		check("shape: the mural carries the shape, its text read out by RMB",
				wr.devices[mur].has("shape") and wr.devices[mur].text.contains("SHAPE"))
		await _closeup(wr, mur, "puzzles_shape_mural.png")

	# --- statues (17): the knight walked short of the gold, a queen lifted and
	# set down, an idol turned -- the builder's clicks
	check("wrench -> knight", await _wrench(wr, sb, s, "knight"))
	await _overview(s, "puzzles_knight.png")
	_hold(&"stone")
	var path: Array = PuzzleSites.solution(wr, s)
	var walked := 0
	for i in range(1, path.size() - 1):
		await _rmb_device(wr, PuzzleStatues.statue_of(wr, s, 0))
		await _rmb_cell(PuzzleStatues.square_box(wr, s, Vector2i(int(path[i][0]), int(path[i][1])), -1, -1)[0])
		var at: Array = wr.devices[PuzzleStatues.statue_of(wr, s, 0)].at
		if int(at[0]) == int(path[i][0]) and int(at[1]) == int(path[i][1]):
			walked += 1
	check("knight: %d of %d moves by RMB, each landing where it should" % [walked, path.size() - 2], walked == path.size() - 2)
	check("knight: one move short of the gold, not solved", not bool(s.solved))
	await _rmb_device(wr, PuzzleStatues.statue_of(wr, s, 0))
	await _overview(s, "puzzles_knight_lifted.png")
	check("wrench -> queens", await _wrench(wr, sb, s, "queens"))
	await _overview(s, "puzzles_queens.png")
	_hold(&"stone")
	var qsol: Array = PuzzleSites.solution(wr, s)
	if not qsol.is_empty():
		var m: Array = qsol[0]
		await _rmb_device(wr, PuzzleStatues.statue_of(wr, s, int(m[0])))
		check("queens: RMB lifts a queen", int(s.data.held) == int(m[0]))
		await _overview(s, "puzzles_queens_lifted.png")
		await _rmb_cell(PuzzleStatues.square_box(wr, s, Vector2i(int(m[1]), int(m[2])), -1, -1)[0])
		var qa: Array = wr.devices[PuzzleStatues.statue_of(wr, s, int(m[0]))].at
		check("queens: RMB on a square sets it there", qa.size() == 2 and int(qa[0]) == int(m[1]) and int(qa[1]) == int(m[2]))
	check("wrench -> point the statues", await _wrench(wr, sb, s, "point"))
	await _overview(s, "puzzles_point.png")
	_hold(&"stone")
	var idol := PuzzleStatues.statue_of(wr, s, 0)
	var f_before := int(wr.devices[idol].facing)
	await _rmb_device(wr, idol)
	check("point: RMB turns an idol a quarter right", int(wr.devices[PuzzleStatues.statue_of(wr, s, 0)].facing) == MineWiring.right_of(f_before))
	await _picture(wr.device_box(PuzzleStatues.statue_of(wr, s, 0)).get_center(), Vector3(-fwd) * 2.2 + Vector3(0, 1.6, 0),
			"puzzles_point_idol.png")

	# --- mirrors (18), on the wiring's lasers: every mirror set right by RMB but
	# the last, which is left wrong -- the beam drawn, stopped short
	check("wrench -> mirrors", await _wrench(wr, sb, s, "mirrors"))
	await w._frames(10)
	await _overview(s, "puzzles_mirrors.png")
	_hold(&"stone")
	var mwant: Array = PuzzleSites.solution(wr, s)
	# The last one made wrong FIRST: righting the others first could pass a
	# moment with every mirror right, and the site would solve (latched).
	var order: Array = [mwant.size() - 1] + range(mwant.size() - 1)
	for k in order:
		var mc := PuzzleMirrors.mirror_of(wr, s, k)
		var set_right := int(wr.devices[mc].setting) == int(mwant[k])
		if set_right == (k == mwant.size() - 1):
			await _rmb_device(wr, mc)
	await w._frames(10)
	var flips_ok := true
	for k in mwant.size():
		var good := int(wr.devices[PuzzleMirrors.mirror_of(wr, s, k)].setting) == int(mwant[k])
		flips_ok = flips_ok and good == (k != mwant.size() - 1)
	check("mirrors: RMB flips them, all right but the last", flips_ok)
	var las := _first_of(wr, s, &"laser")
	print("[puzzles-gate] mirrors: want %s, have %s, beam %s, stop %s, solved %s, seed %d" % [mwant,
			range(mwant.size()).map(func(k): return int(wr.devices[PuzzleMirrors.mirror_of(wr, s, k)].setting)),
			wr.devices[las].has("beam") if las.x != 1 << 30 else "-", wr.devices[las].get("stop", "-") if las.x != 1 << 30 else "-",
			s.solved, int(s.seed)])
	check("mirrors: the beam drawn, not on its receiver, not solved", las.x != 1 << 30
			and wr.devices[las].has("beam") and str(wr.devices[las].get("stop", "")) != "a receiver" and not bool(s.solved))
	await _overview(s, "puzzles_mirrors_beam.png")

	# --- weights (19): a jug filled from a real bucket and with sand by RMB,
	# the plate under it reads its weight
	check("wrench -> weights", await _wrench(wr, sb, s, "weights"))
	await w._frames(10)
	await _overview(s, "puzzles_weights.png")
	var jug := PuzzleWeights.jug_of(wr, s, 0)
	var jk := 0
	if jug.x == 1 << 30:
		jug = PuzzleWeights.jug_of(wr, s, 1)
		jk = 1
	var inv2: Inventory = w.builder.inv
	_hold(&"bucket")
	inv2.hand().data["tiles"] = 9
	await _rmb_device(wr, jug)
	check("weights: RMB with a bucket pours a half of water in, the bucket 3 tiles lighter",
			str(wr.devices[jug].stuff) == "water" and int(wr.devices[jug].parts) == 1 and int(inv2.hand().data.get("tiles", 0)) == 6)
	await w._frames(6)
	var plate0 := PuzzleWeights.plate_of(wr, s, jk)
	check("weights: the plate under it reads 5 (%d)" % int(wr.devices[plate0].out), int(wr.devices[plate0].out) == 5)
	w.builder.target = {"device": jug, "position": wr.device_box(jug).get_center()}
	wr.use_device(jug, "use2")
	_hold(&"sand")
	await _rmb_device(wr, jug)
	await w._frames(6)
	check("weights: tipped out, then sand: half sand, the plate reads 8 (%d)" % int(wr.devices[plate0].out),
			str(wr.devices[jug].stuff) == "sand" and int(wr.devices[plate0].out) == 8)
	await _picture(wr.device_box(jug).get_center(), Vector3(-fwd) * 1.6 + Vector3(0, 1.4, 0), "puzzles_weights_jug.png", true)
	check("weights: not solved by one jug", not bool(s.solved) or (s.data.targets as Array).size() == 1)

	# --- circuits (20): read -- a lever thrown by RMB to a setting that keeps
	# the lamp dark, the real lamp as the logic says; fix -- a socket clicked
	check("wrench -> read the circuit", await _wrench(wr, sb, s, "circuit_read"))
	await w._frames(20)
	await _overview(s, "puzzles_circuit_read.png")
	_hold(&"stone")
	var ck := int(s.data.k)
	var dark_lever := -1
	for i in ck:
		var on: Array = []
		for j in ck:
			on.append(j == i)
		if not PuzzleCircuits.eval_node(s.data.tree, on):
			dark_lever = i
			break
	if dark_lever >= 0:
		await _rmb_device(wr, PuzzleCircuits.lever_of(wr, s, dark_lever))
		await w._frames(40)
		check("circuit: lever %s on by RMB, the lamp dark as the logic says, not solved" % PuzzleCircuits.LETTERS[dark_lever],
				bool(wr.devices[PuzzleCircuits.lever_of(wr, s, dark_lever)].on)
				and not bool(wr.devices[PuzzleCircuits.lamp_of(wr, s)].lit) and not bool(s.solved))
		await _overview(s, "puzzles_circuit_lever.png")
	check("wrench -> fix the circuit", await _wrench(wr, sb, s, "circuit_fix"))
	await w._frames(20)
	await _overview(s, "puzzles_circuit_fix.png")
	# One click from a wrong gate lands on the answer half the time, and a
	# solved site is solved for good: the wrench could then lay no next kind.
	# So the same kind is laid again (a new seed) until the click is not the
	# answer.
	for tries in 12:
		var ops := PuzzleCircuits.socket_ops(wr, s)
		var so0 := int(s.data.sockets[0])
		ops[so0] = PuzzleCircuits.OPS[(PuzzleCircuits.OPS.find(str(ops[so0])) + 1) % PuzzleCircuits.OPS.size()]
		if not PuzzleCircuits._same(s.data.tree, int(s.data.k), ops):
			break
		PuzzleSites.reroll(wr, int(s.id), randi() % 100000, false)
		await w._frames(8)
	_hold(&"stone")
	var sock := PuzzleCircuits.gate_of(wr, s, int(s.data.sockets[0]))
	var sop := PuzzleCircuits.op_of(wr.devices[sock].item)
	await _rmb_device(wr, sock)
	check("circuit: RMB on the socket changes its gate (%s -> %s)" % [sop, PuzzleCircuits.op_of(wr.devices[sock].item)],
			PuzzleCircuits.op_of(wr.devices[sock].item) != sop)
	await _picture(wr.device_box(sock).get_center(), Vector3(-fwd) * 1.8 + Vector3(0, 1.6, 0), "puzzles_circuit_socket.png", true)

	# --- meet the pulse (21.9): the buttons pressed by RMB in the real tick,
	# one late by more than a pulse: the pulse seen running up its chain's
	# lamps, the gate dark, not solved (a solved site would stop the wrench).
	check("wrench -> meet the pulse", await _wrench(wr, sb, s, "timing_pulse"))
	await w._frames(20)
	await _overview(s, "puzzles_timing_pulse.png")
	_hold(&"stone")
	var q_tplan: Array = PuzzleTiming.pulse_plan(s)
	q_tplan[0] = int(q_tplan[0]) + int(s.data.pulse) + 20
	var q_tp0: int = wr.ticks
	var q_hi_t := 0
	for v in q_tplan:
		q_hi_t = maxi(q_hi_t, int(v))
	var q_chain_lit := false
	var q_gate_lit := false
	var q_pressed := {}
	var q_shot := false
	while wr.ticks <= q_tp0 + q_hi_t + 60:
		for i in q_tplan.size():
			if not q_pressed.has(i) and wr.ticks >= q_tp0 + int(q_tplan[i]):
				q_pressed[i] = true
				w.builder.target = {"device": PuzzleTiming.part_of(wr, s, &"button", i),
						"position": wr.device_box(PuzzleTiming.part_of(wr, s, &"button", i)).get_center()}
				w.builder.place_target()
		for c in s.devs:
			if wr.devices.has(c) and wr.devices[c].item == &"lamp" and int(wr.devices[c].get("k", 0)) >= 300 \
					and int(wr.devices[c].k) < 400 and bool(wr.devices[c].get("lit", false)):
				q_chain_lit = true
				if not q_shot and q_pressed.size() == q_tplan.size():
					q_shot = true
					await _picture(_site_mid(s), _over(s) * 0.7, "puzzles_timing_pulse_run.png")
		q_gate_lit = q_gate_lit or bool(wr.devices[PuzzleTiming.part_of(wr, s, &"lamp", 401)].get("lit", false))
		await w.get_tree().process_frame
	check("meet the pulse: the buttons by RMB, a pulse seen running up its chain's lamps", q_chain_lit)
	check("meet the pulse: one pressed late by more than a pulse, the gate stays dark, not solved",
			not q_gate_lit and not bool(s.solved))

	# --- weigh and compare (21.10): the chain (an even seed) with a jug filled
	# by RMB and its plate's wire reaching the comparators; the balance (an
	# odd seed): the sealed jug refuses a bucket, yours filled, the scale's
	# lamps as the weights say.
	check("wrench -> weigh and compare", await _wrench(wr, sb, s, "weigh_compare"))
	# A chain the stop's one jug (half water, 5) does not solve: a solved site
	# is solved for good and the wrench could lay nothing after it.
	for tries in 40:
		PuzzleSites.reroll(wr, int(s.id), 2 * (randi() % 50000), false)
		var one: Array = []
		for i in int(s.data.get("n", 0)):
			one.append(5 if i == 0 else 1)
		if not s.data.has("rels") or not PuzzleCompare.all_on(s.data.rels, one):
			break
	await w._frames(20)
	check("weigh and compare: the chain laid (%s)" % str(s.data.get("layout", "")), str(s.data.get("layout", "")) == "chain")
	await _overview(s, "puzzles_compare_chain.png")
	var q_cj := PuzzleCompare.jug_of(wr, s, 0)
	var q_inv3: Inventory = w.builder.inv
	_hold(&"bucket")
	q_inv3.hand().data["tiles"] = 9
	await _rmb_device(wr, q_cj)
	await w._frames(40)
	var q_cw := PuzzleCompare.weights_now(wr, s)
	var q_lamps_ok := true
	var q_ri := 0
	for r in s.data.rels:
		var q_lit := bool(wr.devices[PuzzleCompare.lamp_of(wr, s, 300 + q_ri)].get("lit", false))
		q_lamps_ok = q_lamps_ok and q_lit == PuzzleCompare.rel_on(r, q_cw)
		q_ri += 1
	check("weigh and compare: a jug by RMB weighs 5, every lamp as its comparator says (%s)" % str(q_cw),
			int(q_cw[0]) == 5 and q_lamps_ok)
	await _picture(_site_mid(s), _over(s) * 0.75, "puzzles_compare_chain_lit.png")
	PuzzleSites.reroll(wr, int(s.id), 2 * (randi() % 50000) + 1, false)
	await w._frames(20)
	check("weigh and compare: the balance laid", str(s.data.get("layout", "")) == "balance")
	await _overview(s, "puzzles_compare_balance.png")
	var q_pairs: Array = s.data.get("pairs", [])
	var q_pj := 0
	for j in q_pairs.size():
		if not bool(q_pairs[j].bare):
			q_pj = j
			break
	var q_sealed_jug := PuzzleCompare.jug_of(wr, s, q_pj * 2)
	_hold(&"bucket")
	q_inv3.hand().data["tiles"] = 9
	await _rmb_device(wr, q_sealed_jug)
	check("weigh and compare: the sealed jug refuses a bucket", not wr.devices[q_sealed_jug].has("stuff")
			or str(wr.devices[q_sealed_jug].get("stuff", "")) == "")
	var q_mine := PuzzleCompare.jug_of(wr, s, q_pj * 2 + 1)
	q_inv3.hand().data["tiles"] = 9
	await _rmb_device(wr, q_mine)
	await w._frames(40)
	var q_hid := int(q_pairs[q_pj].hidden)
	var q_bl := bool(wr.devices[PuzzleCompare.lamp_of(wr, s, 300 + q_pj * 2)].get("lit", false))
	var q_fl := bool(wr.devices[PuzzleCompare.lamp_of(wr, s, 301 + q_pj * 2)].get("lit", false))
	check("weigh and compare: yours half water (5) against a sealed %d: lamps behind %s, in front %s" % [q_hid, q_bl, q_fl],
			q_bl == (q_hid >= 5) and q_fl == (5 >= q_hid) and not bool(s.solved))
	await _picture(wr.device_box(q_sealed_jug).get_center(), Vector3(-fwd) * 1.8 + Vector3(0, 1.4, 0), "puzzles_compare_scale.png", true)

	# --- the gear lock (MineKinetics.md 10): the pegs set by the builder's RMB,
	# the REAL kinetics turn the meter at the tablet's speed, held it solves.
	# Then unsolved by hand (a solved site is solved for good, and the wrench
	# lays the next kind only on an unsolved one).
	check("wrench -> gear lock", await _wrench(wr, sb, s, "gear_lock"))
	await w._frames(20)
	await _overview(s, "puzzles_gear_lock.png")
	var g_sol: Array = PuzzleSites.solution(wr, s)
	_hold(&"stone")
	var g_rmbs := 0
	# K6 (MineKinetics.md 12): the motor put the WRONG way round first
	# (shift + RMB, as the player's), so the pegs alone do not solve it.
	var g_mo := PuzzleGears.motor_of(wr, s)
	if PuzzleGears.motor_dir(wr, s) == int(s.data.need):
		wr.use_device(g_mo, "use2")
	for g_p in g_sol:
		if int(g_p[0]) < 0:
			continue
		var gc := PuzzleSites._vi(s.data.cells[int(g_p[0])])
		for i in 3:
			if wr.devices[gc].item == g_p[1]:
				break
			await _rmb_device(wr, gc)
			g_rmbs += 1
	var g_set: bool = PuzzleGears.states_now(wr, s) == s.data.answer
	check("gear lock: %d pegs set by %d RMBs, as the answer" % [g_sol.size() - 1, g_rmbs], g_set)
	await w._frames(30)
	var g_meter := PuzzleGears.meter_of(wr, s)
	var g_wrong := float(wr.devices[g_meter].get("rpm", 0.0))
	check("gear lock: the pegs right, the motor the wrong way round: the meter at %.0f, not solved" % g_wrong,
			absf(g_wrong + float(s.data.t) * float(s.data.way)) < 0.01 and not bool(s.solved))
	check("gear lock: the held motor turns round by shift + RMB", wr.use_device(g_mo, "use2")
			and PuzzleGears.motor_dir(wr, s) == int(s.data.need))
	await w._frames(30)
	var g_rpm := float(wr.devices[g_meter].get("rpm", 0.0))
	check("gear lock: the real meter at %.0f rpm, the tablet asks %d %s (the motor %d)" % [g_rpm, int(s.data.t),
			PuzzleGears.way_name(int(s.data.way)), int(s.data.m)], absf(g_rpm - float(s.data.t) * float(s.data.way)) < 0.01)
	await _picture(_site_mid(s), _over(s) * 0.45, "puzzles_gear_lock_set.png")
	check("gear lock: held, solved", bool(s.solved))
	s.solved = false
	PuzzleSites.reseal(wr)

	# --- the wheel aqueduct (MineKinetics.md 10): dry, the wheel in its basin
	# stands still; solved by the builder's RMB on the tiles, the REAL water
	# pours in past it and it turns, and the meter on its axle in the rim.
	# Unsolved by hand after, as the gear lock.
	check("wrench -> wheel aqueduct", await _wrench(wr, sb, s, "wheel_aqueduct"))
	await w._frames(90)
	var wa := PuzzleAqueduct.wheel_cells(wr, s)
	var wa_wheel: Vector3i = wa[0]
	var wa_meter: Vector3i = wa[1]
	check("wheel aqueduct: the wheel and its meter laid, dry and still",
			wr.devices.has(wa_wheel) and wr.devices.has(wa_meter) and Kinetics.rpm_of(wr.devices[wa_wheel]) == 0.0)
	await _overview(s, "puzzles_wheel_aqueduct.png")
	_hold(&"stone")
	var wa_before := 0.0   # the most it turned before it was solved
	for m in PuzzleSites.solution(wr, s):
		for k in int(m[2]):
			var o := PuzzleAqueduct._tile_uv(int(m[0]), int(m[1]))
			var c := PuzzleAqueduct._at(wr, s, o.x, o.y, 1)
			w.builder.target = {"cell": c, "normal": Vector3i.UP,
					"position": Vector3((c.x + 0.5) * stud, (c.y + 1) * plate, (c.z + 0.5) * stud)}
			w.builder.place_target()
			for q in 4:
				await w._frames(10)   # the stand-in swings, the walls land, the water runs
				if not bool(s.solved):
					wa_before = maxf(wa_before, absf(Kinetics.rpm_of(wr.devices[wa_wheel])))
	await w._frames(20)
	check("wheel aqueduct: solved by its turns, the wheel still until then (%.0f rpm), its sluice cut away" % wa_before,
			bool(s.solved) and wa_before == 0.0 and BrickTerrain.solid_at(PuzzleAqueduct.sluice_box(wr, s)[0].x,
			PuzzleAqueduct.sluice_box(wr, s)[0].y, PuzzleAqueduct.sluice_box(wr, s)[0].z) == 0)
	var wa_t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - wa_t0 < 20000 and absf(Kinetics.rpm_of(wr.devices[wa_wheel])) < 1.0:
		await w._frames(10)
	var wa_rpm := Kinetics.rpm_of(wr.devices[wa_wheel])
	print("[puzzles-gate] the wheel aqueduct's wheel: %.0f rpm after %.1f s" % [wa_rpm, (Time.get_ticks_msec() - wa_t0) / 1000.0])
	check("wheel aqueduct: the real water turns the wheel (%.0f rpm) and the meter on its axle (%d)" % [wa_rpm, int(wr.devices[wa_meter].out)],
			absf(wa_rpm) >= 1.0 and is_equal_approx(Kinetics.rpm_of(wr.devices[wa_meter]), wa_rpm) and int(wr.devices[wa_meter].out) > 0)
	# Still turning a while later (the pit full: the water must keep falling).
	await w._frames(300)
	var wa_rpm2 := Kinetics.rpm_of(wr.devices[wa_wheel])
	print("[puzzles-gate] and 5 s on: %.0f rpm" % wa_rpm2)
	check("wheel aqueduct: still turning once the pit is full (%.0f rpm)" % wa_rpm2, absf(wa_rpm2) >= 1.0)
	var wa_mid: Vector3 = wr.device_box(wa_wheel).get_center()
	await _picture(wa_mid, Vector3(0, 2.6, 0) - Vector3(PuzzleSites.SIDES[int(wr.devices[wa_wheel].facing)]) * 2.0, "puzzles_wheel_aqueduct_turning.png")
	s.solved = false
	PuzzleSites.reseal(wr)

	# --- stacking stones (21.19): the answer by the builder's RMB on the
	# plinths; first the hint stone read three times (21.18), its step marked
	await _stones(wr, sb, s, fwd, right)

	# --- rolling ball (21.19): the answer rolled by RMB from the side the
	# player stands on, flown to the square behind the ball each time
	await _rolling_ball(wr, sb, s, fwd, right)

	# --- Sokoban (21): walls three bricks tall, the entrance open; the answer
	# but its last push played the player's way -- flown into the cell behind
	# each crate, RMB on it
	check("wrench -> sokoban", await _wrench(wr, sb, s, "sokoban"))
	await _overview(s, "puzzles_sokoban.png")
	# From straight above: the gold targets, the crates, the walls.
	await _picture(_site_mid(s), Vector3(0, PuzzleSites.SIZE * stud * 1.15, 0) - Vector3(fwd) * 0.6, "puzzles_sokoban_top.png")
	var ent := int(s.data.entrance)
	var gap_c := PuzzleSites.at(wr, s, 1 + ent * PuzzleSokoban.SQ + 1, 0, PuzzleSokoban.TALL - 1)
	var ring_c := PuzzleSites.at(wr, s, 0, 0, PuzzleSokoban.TALL - 1)
	check("sokoban: the wall three bricks tall, open at the entrance",
			BrickTerrain.solid_at(gap_c.x, gap_c.y, gap_c.z) == 0 and BrickTerrain.solid_at(ring_c.x, ring_c.y, ring_c.z) != 0)
	var sk_answer: Array = PuzzleSites.solution(wr, s)
	var sk_start := str(s.data.crates)
	_hold(&"stone")
	var sk_went := 0
	for i in sk_answer.size() - 1:
		var m: Array = sk_answer[i]
		var k := int(m[0])
		var want := PuzzleSokoban.step(int(s.data.crates[k]), int(m[1]))
		var behind := PuzzleSokoban.step(int(s.data.crates[k]), int(m[1]) ^ 1)
		@warning_ignore("integer_division")
		var bk := PuzzleSites.at(wr, s, 1 + (behind % 6) * 3 + 1, 1 + (behind / 6) * 3 + 1)
		var way := Vector3(PuzzleSites.SIDES[MineWiring.right_of(f)]) * float(PuzzleSokoban.DIRS[int(m[1])].x) \
				+ Vector3(fwd) * float(PuzzleSokoban.DIRS[int(m[1])].y)
		w._fly_to(Vector3((bk.x + 0.5) * stud, bk.y * plate, (bk.z + 0.5) * stud), way)
		await w._frames(6)
		var sk_kc := PuzzleSokoban.device_of(wr, s, k)
		w.builder.target = {"device": sk_kc, "position": wr.device_box(sk_kc).get_center()}
		w.builder.place_target()
		await w._frames(8)
		if int(s.data.crates[k]) != want:
			print("[puzzles-gate] sokoban push: player %s, cell %d" % [PuzzleBlocks._player(wr),
					PuzzleSokoban.cell_at(wr, s, PuzzleBlocks._player(wr))])
			check("sokoban: push %d %s went (%s)" % [i, str(m), PuzzleSites.last_said], false)
			break
		sk_went += 1
	w._fly_to(Vector3(mid.x, y * plate + 4.0, mid.z) - Vector3(fwd) * 6.0, Vector3(fwd))
	await w._frames(12)
	check("sokoban: %d of %d pushes by RMB from right behind" % [sk_went, sk_answer.size() - 1],
			sk_went == sk_answer.size() - 1)
	check("sokoban: not solved before its last push", not bool(s.solved))
	var last: Array = sk_answer[sk_answer.size() - 1]
	check("sokoban: the last push would solve it", PuzzleSokoban.solved(
			PuzzleSokoban.pushed(s.data.crates, int(last[0]), int(last[1])), s.data.targets))
	await _overview(s, "puzzles_sokoban_played.png")
	var sc := PuzzleSokoban.device_of(wr, s, int(last[0]))
	if wr.devices.has(sc):
		await _picture(wr.device_box(sc).get_center(), Vector3(-fwd) * 2.4 + Vector3(0, 1.4, 0) + Vector3(right) * 1.4,
				"puzzles_sokoban_crate.png")
	check("sokoban: played (%s)" % sk_start, str(s.data.crates) != sk_start)

	# --- be the knight (21.4): a room, 36 studs. Walked in onto the start on
	# foot; a real run-jump to the answer's next tile; a fall into the pit
	# and the climb out by the entrance.
	await _knight_room(wr, sb, s, fwd, right)

	# --- crate jam (21.5): the same room size. The answer pushed by the
	# builder's RMB from behind each crate's end, then walked on foot from the
	# entrance along the opened way and out of the exit.
	await _crate_jam(wr, sb, s, fwd, right)

	# --- water levels (21.6): real water. The answer worked by the builder's
	# RMB on the wheels; after every run the fluid read back against the
	# model; the pawn swimming in the low tank.
	await _water_levels(wr, sb, s, fwd, right)

	# --- beat the timer (21.9): a room. The button by RMB starts the timer
	# (its seconds over it, counting); a lever by RMB; at 0 the levers fall
	# back, not solved.
	await _timing_run(wr, sb, s, fwd)

	# --- combination: the dials, a tablet read out, then solved
	check("wrench -> combination", await _wrench(wr, sb, s, "combination"))
	await _overview(s, "puzzles_combination.png")
	var dials := (s.devs as Array).filter(func(c): return wr.devices.has(c) and wr.devices[c].item == &"dial")
	check("combination: dials laid (%d)" % dials.size(), dials.size() >= 3)
	if not dials.is_empty():
		var dmid: Vector3 = wr.device_box(dials[dials.size() >> 1]).get_center()
		await _picture(dmid, Vector3(-fwd) * 3.2 + Vector3(0, 1.8, 0), "puzzles_dials.png")
	var tab2 := _first_of(wr, s, &"clue_tile")
	if tab2.x != 1 << 30:
		_hold(&"stone")
		w.builder.target = {"device": tab2, "position": wr.device_box(tab2).get_center()}
		check("RMB on a clue tablet reads it out", w.builder.place_target()
				and PuzzleSites.last_said.begins_with("[tablet]"))
		await _closeup(wr, tab2, "puzzles_tablet.png", true)
	var code: Array = PuzzleSites.solution(wr, s)
	_hold(&"stone")
	for i in dials.size():
		var guard := 0
		while int(wr.devices[dials[i]].setting) != int(code[i]) and guard < 12:
			w.builder.target = {"device": dials[i], "position": wr.device_box(dials[i]).get_center()}
			w.builder.place_target()
			guard += 1
	await w._frames(20)
	check("combination: the dials turned to the answer, solved", bool(s.solved))
	check("the receiver gives 15", wr.output_of(recv) == 15)
	check("the door opens", wr.is_open(door))
	check("the locked chest opens now", not w.chests.locked(ckey))
	check("the seal is gone", PuzzleSites.boxes.is_empty() and not PuzzleSites.cell_sealed(floor_cell))
	await _picture(mid, _over(s), "puzzles_solved.png")
	var cbox: AABB = w.chests.box_of(block)
	var dmid2 := (wr.device_box(door).get_center() + cbox.get_center()) * 0.5
	await _picture(dmid2, Vector3(-fwd) * 3.5 + Vector3(0, 2.0, 0) + Vector3(-right) * 1.5, "puzzles_door_chest.png")

	# --- a second site behind: an aqueduct solved with real water
	await _aqueduct_solved(wr, x0, z0, y)

	# --- a third site beside it: a shape built in the frame, solved
	await _shape_solved(wr, x0, z0, y, top, s, sb)

	# --- the note brick (19): a lever beside it, on: a note; kept on: a buzz
	await _note_brick(wr, x0, z0, y)

	# --- a temple (21.11): laid a piece a call from the queue beside the
	# patch; its shrine, stair, halls and chamber; the first hall solved by RMB
	# on its dials opens its door and lifts the next hall's seal; a wrong move
	# lights the trap lamp; the chest locked with loot.
	await _temple(wr, x0, z0)

	# --- the items' icons in the hotbar (the padlock on the locked chest)
	var inv: Inventory = w.builder.inv
	var ids := [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate", &"locked_chest", &"slide_piece",
			&"slide_piece_long", &"slide_key", &"push_block"]
	for i in ids.size():
		inv.active_slot = i
		inv.pick(ids[i])
	inv.changed.emit()
	await w._frames(20)
	check("the puzzle items in the hotbar", ids.all(func(id): return inv.select_item(id)))
	inv.active_slot = 4
	inv.changed.emit()
	await w._frames(10)
	await w._shot(UserPaths.DEV + "puzzles_icons.png")
	_finish()


## A solve brick 30 studs behind the first lays an aqueduct; RMB on its tiles
## by the answer; solved, and real water in each basin's pit.
func _aqueduct_solved(wr: MineWiring, x0: int, z0: int, y: int) -> void:
	w._fly_to(Vector3((x0 - 34) * stud, y * plate + 2.0, (z0 + 0.5) * stud), Vector3(1, 0, 0))
	await w._frames(10)
	PuzzleSites.place_kind = "aqueduct"
	_hold(&"solve_brick")
	var at := Vector3i(x0 - 30, y - 1, z0)
	w.builder.target = {"cell": at, "normal": Vector3i.UP,
			"position": Vector3((at.x + 0.5) * stud, y * plate, (at.z + 0.5) * stud)}
	var n0: int = wr.sites.size()
	check("a second solve brick put down", w.builder.place_target())
	PuzzleSites.place_kind = ""
	await w._frames(14)
	check("it made an aqueduct", wr.sites.size() == n0 + 1)
	if wr.sites.size() != n0 + 1:
		return
	var s2: Dictionary = {}
	for id in wr.sites:
		if str(wr.sites[id].kind) == "aqueduct":
			s2 = wr.sites[id]
	check("the second site is an aqueduct", not s2.is_empty())
	if s2.is_empty():
		return
	await w._frames(90)   # the water runs into the joined channels
	await _overview(s2, "puzzles_aqueduct_start.png")
	_hold(&"stone")
	var sol: Array = PuzzleSites.solution(wr, s2)
	var turned := 0
	for m in sol:
		for k in int(m[2]):
			var o := PuzzleAqueduct._tile_uv(int(m[0]), int(m[1]))
			var c := PuzzleAqueduct._at(wr, s2, o.x, o.y, 1)
			var t_before := str(s2.data.tiles)
			w.builder.target = {"cell": c, "normal": Vector3i.UP,
					"position": Vector3((c.x + 0.5) * stud, (c.y + 1) * plate, (c.z + 0.5) * stud)}
			w.builder.place_target()
			await w._frames(14)   # the stand-in swings, the walls land
			if str(s2.data.tiles) != t_before:
				turned += 1
	var want: int = sol.reduce(func(a, m): return a + int(m[2]), 0)
	check("aqueduct: %d of %d turns by RMB on the tiles' bricks" % [turned, want], turned == want)
	await w._frames(20)
	check("aqueduct: solved", bool(s2.solved))
	# Real water: give it a few seconds to run down into the pits.
	var wet_pits := 0
	var basins: Array = s2.data.basins
	for t in 40:
		wet_pits = 0
		for b in basins:
			var r := PuzzleAqueduct._basin_rect(b)
			var pc := PuzzleAqueduct._at(wr, s2, int(r[0]), int(r[1]), -3)
			var info: Dictionary = BrickFluid.cell_info(Vector3i(pc.x, floori(pc.y / 3.0), pc.z))
			if int(info.get("fluid", 0)) == BrickFluid.WATER:
				wet_pits += 1
		if wet_pits == basins.size():
			break
		await w._frames(10)
	check("aqueduct: real water in every basin's pit (%d of %d)" % [wet_pits, basins.size()], wet_pits == basins.size())
	await _overview(s2, "puzzles_aqueduct_solved.png")
	var b0: Array = basins[0]
	var r0 := PuzzleAqueduct._basin_rect(b0)
	var bc := PuzzleAqueduct._at(wr, s2, int(r0[0]), int(r0[1]))
	await _picture(Vector3((bc.x + 0.5) * stud, bc.y * plate, (bc.z + 0.5) * stud),
			Vector3(0, 2.4, 0) - Vector3(PuzzleSites.SIDES[int(s2.facing)]) * 1.8, "puzzles_aqueduct_basin.png")


## The first site (solved) taken away, as a builder does, and a shape puzzle
## laid in its place; its studs built a course high in the frame through the
## terrain's edit path (the wiring hears of it as of any edit).
func _shape_solved(wr: MineWiring, x0: int, z0: int, y: int, top: int, s1: Dictionary, sb: Vector3i) -> void:
	var lo1: Vector3i = s1.lo
	var hi1: Vector3i = s1.hi
	PuzzleSites.remove_site(wr, int(s1.id))
	wr.remove_device(sb, false)
	await w._frames(30)
	# The blast above dug under the sealed floor; with the seal gone that
	# floor came down (2.6): the ground laid again for the next puzzle.
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(lo1.x - 2, top - 24, lo1.z - 2), Vector3i(hi1.x + 2, top, hi1.z + 2),
			BrickTerrain.MAT_STONE, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(lo1.x - 2, top + 1, lo1.z - 2), Vector3i(hi1.x + 2, top + 30, hi1.z + 2),
			0, false))
	await w._frames(20)
	w._fly_to(Vector3((x0 - 4) * stud, y * plate + 2.0, (z0 + 0.5) * stud), Vector3(1, 0, 0))
	await w._frames(10)
	PuzzleSites.place_kind = "shape"
	_hold(&"solve_brick")
	var at := Vector3i(x0, top, z0)
	w.builder.target = {"cell": at, "normal": Vector3i.UP,
			"position": Vector3((at.x + 0.5) * stud, y * plate, (at.z + 0.5) * stud)}
	var n0: int = wr.sites.size()
	var placed: bool = w.builder.place_target()
	if not placed:
		print("[puzzles-gate] shape brick: old brick still %s, can place at %s: %s, hand %s, target %s, sites %d" % [
				wr.devices.has(sb), sb, wr.can_place_device(sb, &"solve_brick", 0), w.builder.hand_kind(),
				w.builder.target, wr.sites.size()])
		for k in MineWiring.cells_of(sb, &"solve_brick", 0):
			if wr._solid(k) or wr._device_at(k) != null or wr.cables.has(k):
				print("[puzzles-gate]   %s solid %d device %s cable %s" % [k, BrickTerrain.solid_at(k.x, k.y, k.z),
						wr._device_at(k), wr.cables.has(k)])
		print("[puzzles-gate]   supported %s" % wr._supported(sb, &"solve_brick", 0))
	check("the first puzzle taken away, a shape puzzle laid in its place", placed)
	PuzzleSites.place_kind = ""
	await w._frames(14)
	var s3: Dictionary = {}
	for id in wr.sites:
		if str(wr.sites[id].kind) == "shape" and not bool(wr.sites[id].solved):
			s3 = wr.sites[id]
	check("it made a shape puzzle", wr.sites.size() == n0 + 1 and not s3.is_empty())
	if s3.is_empty():
		return
	var fr := PuzzleShape.frame(s3)
	await w._frames(30)
	var wet := 0
	for u in PuzzleSites.SIZE:
		for v in PuzzleSites.SIZE:
			var fc := PuzzleSites.at(wr, s3, u, v)
			var inf: Dictionary = BrickFluid.cell_info(Vector3i(fc.x, floori(fc.y / 3.0), fc.z))
			# What the aqueducts could leave: their sources, or water left
			# still. Running water from a spring beyond the site is the world's.
			var kd := int(inf.get("kind", -1))
			if int(inf.get("fluid", 0)) != 0 and (kd == BrickFluid.SOURCE or kd == BrickFluid.STILL):
				wet += 1
				if wet <= 3 or (u == 0 and v == 0):
					print("[puzzles-gate]   wet %d,%d: %s, sea course %d, cell course %d" % [u, v, inf,
							BrickFluid.get_sea_course(), floori(fc.y / 3.0)])
	check("shape: laid where the aqueducts were, none of their water left (%d cells)" % wet, wet == 0)
	var cells: Array = s3.data.cells
	for i in cells.size():
		if i == cells.size() - 1:
			await w._frames(12)
			check("shape: a stud short, not solved", not bool(s3.solved))
			await _overview(s3, "puzzles_shape_building.png")
		var k := PuzzleSites.at(wr, s3, int(fr[0]) + int(cells[i][0]), int(fr[1]) + int(cells[i][1]))
		w.terrain_edited(BrickTerrain.fill_box(k, k + Vector3i(0, 2, 0), BrickTerrain.MAT_STONE, false))
	await w._frames(20)
	check("shape: built whole in the frame, solved", bool(s3.solved))
	await _overview(s3, "puzzles_shape_solved.png")


## The builder's RMB on a device (what the player's click does).
func _rmb_device(wr: MineWiring, c: Vector3i) -> void:
	w.builder.target = {"device": c, "position": wr.device_box(c).get_center()}
	w.builder.place_target()
	await w._frames(10)


## The builder's RMB on a ground cell (its top face).
func _rmb_cell(c: Vector3i) -> void:
	w.builder.target = {"cell": c, "normal": Vector3i.UP,
			"position": Vector3((c.x + 0.5) * stud, (c.y + 1) * plate, (c.z + 0.5) * stud)}
	w.builder.place_target()
	await w._frames(14)


## A note brick and a lever beside it, behind the first site: the lever on
## plays the note, kept on it buzzes.
func _note_brick(wr: MineWiring, x0: int, z0: int, y: int) -> void:
	var nb := Vector3i(x0 - 3, y, z0 + 8)
	var lv := nb + Vector3i(1, 0, 0)
	check("a note brick and a lever beside it", wr.place_device(nb, &"note_brick", false, false)
			and wr.place_device(lv, &"lever", false, false))
	var n0 := PuzzleNote.notes
	var b0 := PuzzleNote.buzzes
	_hold(&"stone")
	await _rmb_device(wr, lv)
	await w._frames(12)
	check("note: the lever on plays its note ('[note]')", PuzzleNote.notes == n0 + 1)
	await _picture(wr.device_box(nb).get_center(), Vector3(-1.4, 1.2, -1.4), "puzzles_note.png", true)
	await w._frames(150)
	check("note: kept on, it buzzes (%d)" % (PuzzleNote.buzzes - b0), PuzzleNote.buzzes > b0 and PuzzleNote.notes == n0 + 1)
	await _rmb_device(wr, lv)


func _finish() -> void:
	PuzzleSites.place_kind = ""
	print("[puzzles-gate] %s" % ("PUZZLES-GATE PASS" if fails.is_empty() else "PUZZLES-GATE FAIL: " + "; ".join(fails)))
	w.get_tree().quit(0 if fails.is_empty() else 1)


## RMB with the wrench on the solve brick: the next kind laid, new.
func _wrench(wr: MineWiring, sb: Vector3i, s: Dictionary, kind: String) -> bool:
	_hold(&"wrench")
	w.builder.target = {"device": sb, "position": wr.device_box(sb).get_center()}
	# What laying it costs (MinePuzzles.md 21.4): the RMB's own time, and the
	# worst frame of the 16 after it (the ground meshed again). A number to
	# read, not a check: trustworthy only with the editor closed and no other
	# runs going (CLAUDE.md).
	var t0 := Time.get_ticks_usec()
	# Already that kind (`--walks`): the same kind again, another board.
	var ok: bool = PuzzleSites.reroll(wr, int(s.id)) if str(s.kind) == kind else w.builder.place_target()
	var lay_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var worst := 0.0
	for i in 16:
		var f0 := Time.get_ticks_usec()
		await w.get_tree().process_frame
		worst = maxf(worst, (Time.get_ticks_usec() - f0) / 1000.0)
	print("[puzzles-gate] laid %s: %.1f ms in the RMB, the worst frame after %.1f ms" % [kind, lay_ms, worst])
	return ok and str(s.kind) == kind and not bool(s.solved)


## Stand on a plate (the player's feet on its top), then step off it.
func _step(wr: MineWiring, c: Vector3i, fwd: Vector3i) -> void:
	var b := wr.device_box(c)
	w._fly_to(Vector3(b.get_center().x, b.end.y, b.get_center().z), Vector3(fwd))
	await w._frames(16)
	w._fly_to(Vector3(b.get_center().x, b.end.y + 3.0, b.get_center().z), Vector3(fwd))
	await w._frames(16)


func _site_mid(s: Dictionary) -> Vector3:
	var lo: Vector3i = s.lo
	var hi: Vector3i = s.hi
	return Vector3((lo.x + hi.x + 1) * 0.5 * stud, lo.y * plate, (lo.z + hi.z + 1) * 0.5 * stud)


## The camera's offset for a whole site: behind the solve brick, high.
func _over(s: Dictionary) -> Vector3:
	var fwd := Vector3(PuzzleSites.SIDES[int(s.facing)])
	var size := PuzzleSites.SIZE * stud
	return -fwd * size * 0.95 + Vector3(0, size * 0.85, 0)


func _overview(s: Dictionary, file: String) -> void:
	await _picture(_site_mid(s), _over(s), file)


## A part seen from its front (where it faces), close.
func _closeup(wr: MineWiring, c: Vector3i, file: String, hud := false) -> void:
	var b := wr.device_box(c)
	var face := Vector3(PuzzleSites.SIDES[int(wr.devices[c].get("facing", 0))])
	await _picture(b.get_center(), face * 2.4 + Vector3(0, 1.0, 0), file, hud)


## A picture of the world only: every HUD layer hidden, and the pawn's gun and
## arms hidden just before each frame is drawn (the player's view shows them
## again every frame). `_clean(false)` puts it all back.
var _hidden: Array = []
var _hide_gun := Callable()


func _clean(on: bool, hud := false) -> void:
	if on:
		_clean(false)
		if not hud:
			for n in w.get_tree().root.find_children("*", "CanvasLayer", true, false):
				if (n as CanvasLayer).visible:
					_hidden.append(n)
					(n as CanvasLayer).visible = false
		_hide_gun = func() -> void:
			if w.view != null:
				for r in [w.view.rig, w.view.arms]:
					if r != null and is_instance_valid(r):
						(r as Node3D).visible = false
		RenderingServer.frame_pre_draw.connect(_hide_gun)
		return
	for n in _hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	_hidden = []
	if _hide_gun.is_valid() and RenderingServer.frame_pre_draw.is_connected(_hide_gun):
		RenderingServer.frame_pre_draw.disconnect(_hide_gun)
	_hide_gun = Callable()


func _picture(mid: Vector3, off: Vector3, file: String, hud := false) -> void:
	var cam_at := mid + off
	var d := (mid - cam_at).normalized()
	w._fly_to(cam_at - Vector3(0, 1.6, 0), Vector3(d.x, 0, d.z))
	w.walker.pitch = asin(clampf(d.y, -1.0, 1.0))
	_clean(true, hud)
	await w._frames(40)
	await w._shot(UserPaths.DEV + file)
	_clean(false)


func _first(wr: MineWiring, item: StringName) -> Vector3i:
	for c in wr.devices:
		if wr.devices[c].item == item:
			return c
	return Vector3i(1 << 30, 0, 0)


func _first_of(wr: MineWiring, s: Dictionary, item: StringName) -> Vector3i:
	for c in s.devs:
		if wr.devices.has(c) and wr.devices[c].item == item:
			return c
	return Vector3i(1 << 30, 0, 0)


func _plate_at(wr: MineWiring, s: Dictionary, g) -> Vector3i:
	for c in PuzzlePlates.plates(wr, s):
		if int(wr.devices[c].gx) == int(g[0]) and int(wr.devices[c].gy) == int(g[1]):
			return c
	return Vector3i(1 << 30, 0, 0)


func _hold(id: StringName) -> void:
	var inv: Inventory = w.builder.inv
	if not inv.select_item(id):
		inv.pick(id)
	check("%s in the hand" % id, inv.hand() != null and inv.hand().id == id)


# --- be the knight (Docs/MinePuzzles.md 21.4) ---------------------------------

## Tile q's middle on its top (terrain frame, m).
func _kr_mid(wr: MineWiring, s: Dictionary, q: Vector2i) -> Vector3:
	var bx := PuzzleKnightRoom.tile_box(wr, s, q)
	var m := (Vector3(bx[0]) + Vector3(bx[1]) + Vector3.ONE) * 0.5
	return Vector3(m.x * stud, float(Vector3i(s.solve).y) * plate, m.z * stud)


func _kr_open(wr: MineWiring, s: Dictionary) -> int:
	var n := 0
	for c in s.devs:
		if wr.devices.has(c) and wr.devices[c].item == &"knight_tile" and bool(wr.devices[c].on):
			n += 1
	return n


func _keys(down: bool, names: Array) -> void:
	for a in names:
		if down:
			Input.action_press(a)
		else:
			Input.action_release(a)


func _knight_room(wr: MineWiring, sb: Vector3i, s: Dictionary, fwd: Vector3i, _right: Vector3i) -> void:
	# REMEMBER THE WAY (MinePuzzles.md 21.16; the knight room's new rules):
	# the way marked from the entrance, walked onto on foot; off the start the
	# marks fade; a tile off the way drops you in the pit, out by the
	# entrance the board starts again, marked; the whole way walked: solved.
	check("wrench -> the knight room (remember the way)", await _wrench(wr, sb, s, "knight_room"))
	if str(s.kind) != "knight_room":
		return
	# The start in column 1 (the left; a walk in from the right failed there
	# once, 2026-12-16): the same kind laid again until it is.
	# And a tile off the way beside its third that no wall is beside: by a
	# wall the hands catch its top, and a push on climbs it (puzzle_probe has
	# the hang).
	for tries in 200:
		var inner := false
		for d in PuzzleKnightRoom.STEPS:
			var r3: Vector2i = PuzzleKnightRoom._q(s.data.path[2]) + d
			inner = inner or (r3.x > 0 and r3.x < PuzzleKnightRoom.N - 1 and r3.y > 0 and r3.y < PuzzleKnightRoom.N - 1
					and PuzzleKnightRoom.index_of(s, r3) < 0)
		if int(s.data.start[0]) == 1 and inner:
			break
		PuzzleSites.reroll(wr, int(s.id), randi() % 100000, false)
		await w._frames(8)
	var rmid := _site_mid(s)
	var rsize := PuzzleSites.ROOM_SIZE * stud
	await _picture(rmid, -Vector3(fwd) * rsize * 0.95 + Vector3(0, rsize * 0.85, 0), "puzzles_knight_room.png")
	var g := PuzzleKnightRoom.gap(s)
	var kgap := PuzzleSites.at(wr, s, g.x + 1, 1, 6)
	var kwall := PuzzleSites.at(wr, s, 0, 0, 6)
	var tiles := (s.devs as Array).filter(func(c): return wr.devices.has(c) and wr.devices[c].item == &"knight_tile")
	check("knight room: walls 4 bricks tall, open at the entrance; 64 tiles, shut",
			BrickTerrain.solid_at(kgap.x, kgap.y, kgap.z) == 0 and BrickTerrain.solid_at(kwall.x, kwall.y, kwall.z) != 0
			and tiles.size() == 64 and _kr_open(wr, s) == 0)
	var path: Array = PuzzleSites.solution(wr, s)
	check("knight room: the way marked, %d numbered tiles and the gold" % _kr_marked(wr, s), _kr_marked(wr, s) == path.size() - 2)
	var top_m := float(Vector3i(s.solve).y) * plate
	var e := PuzzleSites.at(wr, s, g.x + 1, -2, 0)
	var entrance := Vector3((e.x + 1.0) * stud, top_m + 0.05, (e.z + 0.5) * stud)
	w.set_on_foot(true, entrance)
	w.player.drive_uncaptured = true
	FpsRig.face(w.cam, w.pawn, w.to_global(Vector3(fwd)) - w.to_global(Vector3.ZERO))
	await _wait(0.7)
	var q0 := Vector2i(int(path[0][0]), int(path[0][1]))
	var q1 := Vector2i(int(path[1][0]), int(path[1][1]))
	var q2 := Vector2i(int(path[2][0]), int(path[2][1]))
	var on0 := await _cj_walk(_kr_mid(wr, s, q0), 4000)
	await _wait(0.35)
	_kr_where(wr, s, "walked in")
	check("knight room: walked in onto the start, the marks still show", on0 and PuzzleKnightRoom._q(s.data.at) == q0
			and _kr_marked(wr, s) == path.size() - 2)
	var on1 := await _cj_walk(_kr_mid(wr, s, q1), 4000)
	await _wait(0.35)
	check("knight room: a step onto the way's first tile: every mark fades", on1 and PuzzleKnightRoom._q(s.data.at) == q1
			and _kr_marked(wr, s) == 0)
	var on2 := await _cj_walk(_kr_mid(wr, s, q2), 4000)
	await _wait(0.35)
	check("knight room: and on along it", on2 and PuzzleKnightRoom._q(s.data.at) == q2 and _kr_open(wr, s) == 0)
	# A step off the way: it gives way, into the pit.
	var off := PuzzleKnightRoom.NONE
	for d in PuzzleKnightRoom.STEPS:
		var r: Vector2i = q2 + d
		# Any tile of the board off the way: an inner one first. Only inner
		# ones were tried before, and a way that filled every inner square
		# beside q2 left none (2026-12-22).
		if r.x >= 0 and r.y >= 0 and r.x < PuzzleKnightRoom.N and r.y < PuzzleKnightRoom.N \
				and PuzzleKnightRoom.index_of(s, r) < 0 and r != PuzzleKnightRoom._q(s.data.goal):
			if off == PuzzleKnightRoom.NONE or (r.x > 0 and r.x < PuzzleKnightRoom.N - 1 and r.y > 0 and r.y < PuzzleKnightRoom.N - 1):
				off = r
	if off == PuzzleKnightRoom.NONE:
		print("[puzzles-gate] knight room: no tile off the way beside %s" % q2)
	var dir := Vector3.ZERO
	if off != PuzzleKnightRoom.NONE:
		var to_off: Vector3 = _kr_mid(wr, s, off) - w.player_feet_local()
		dir = Vector3(to_off.x, 0, to_off.z).normalized()
		FpsRig.face(w.cam, w.pawn, w.to_global(dir) - w.to_global(Vector3.ZERO))
		await w._frames(4)
		_keys(true, [&"move_forward"])
		var t0 := Time.get_ticks_msec()
		while not bool(s.data.fallen) and Time.get_ticks_msec() - t0 < 3000:
			await w.get_tree().physics_frame
		_keys(false, [&"move_forward"])
		print("[puzzles-gate] knight room: off the way %s -> %s: fallen %s after %d ms, feet %s" % [q2, off,
				str(s.data.fallen), Time.get_ticks_msec() - t0, w.player_feet_local()])
		if not bool(s.data.fallen):
			_kr_where(wr, s, "no fall")
			_stuck(_kr_mid(wr, s, off))
	# Down into the pit. The hands may catch the wall beside it, on the way or
	# carried on to it after: it counts as the fall; let go.
	var said := false
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 3000 and not (Time.get_ticks_msec() - t2 > 700 and w.pawn.is_on_floor()):
		if w.pawn.moves != null and w.pawn.moves.is_hanging():
			if not said:
				print("[puzzles-gate] knight room: hanging on the wall over the tile, fallen %s: let go" % str(s.data.fallen))
			said = true
			# The controller writes the crouch each frame, from the keys.
			w.pawn.intents.crouch = not w.pawn.moves._crouch_was
		await w.get_tree().physics_frame
	check("knight room: a step off the way: the tile gives way, into the pit, every tile opens (%d)" % _kr_open(wr, s),
			bool(s.data.fallen) and _kr_open(wr, s) == 64)
	var pit_feet: Vector3 = w.player_feet_local()
	check("knight room: down in the pit (%.2f m under the tiles)" % (top_m - pit_feet.y), top_m - pit_feet.y > 0.6)
	await _picture(pit_feet + Vector3(0, 0.3, 0), -dir * 2.5 + Vector3(0, 2.2, 0), "puzzles_knight_room_pit.png")
	# The climb out: at the entrance's ledge, run at it and jump.
	var ge := PuzzleSites.at(wr, s, g.x + 1, 1, 0)
	var gm := Vector3((ge.x + 0.5) * stud, top_m, (ge.z + 0.5) * stud)
	var gin := PuzzleSites.at(wr, s, g.x + 1, 3, 0)
	w.pawn.place(w.to_global(Vector3((gin.x + 0.5) * stud, pit_feet.y + 0.05, (gin.z + 0.5) * stud)))
	await _wait(0.4)
	var to_gap := Vector3(gm.x, 0, gm.z) - Vector3(w.player_feet_local().x, 0, w.player_feet_local().z)
	FpsRig.face(w.cam, w.pawn, w.to_global(to_gap.normalized()) - w.to_global(Vector3.ZERO))
	# Held jump is the action; a jump starts on its press (an input event,
	# which action_press does not send): pressed again every half second.
	_keys(true, [&"move_forward", &"jump"])
	var t1 := Time.get_ticks_msec()
	var pressed_at := -1000
	while bool(s.data.fallen) and Time.get_ticks_msec() - t1 < 5000:
		if Time.get_ticks_msec() - pressed_at > 500 and w.pawn.is_on_floor():
			w.pawn.intents.jump = true
			pressed_at = Time.get_ticks_msec()
		await w.get_tree().physics_frame
	_keys(false, [&"move_forward", &"jump"])
	await _wait(0.7)
	_kr_where(wr, s, "climbed out")
	check("knight room: climbed out by the entrance: the tiles shut, the marks back, start again",
			not bool(s.data.fallen) and _kr_open(wr, s) == 0 and PuzzleKnightRoom._q(s.data.at) == PuzzleKnightRoom.NONE
			and _kr_marked(wr, s) == path.size() - 2)
	# The whole way, from the entrance.
	w.set_on_foot(false)
	await w._frames(5)
	w.set_on_foot(true, entrance)
	w.player.drive_uncaptured = true
	await _wait(0.7)
	var walked := true
	for k in path.size():
		var q := Vector2i(int(path[k][0]), int(path[k][1]))
		if not await _cj_walk(_kr_mid(wr, s, q), 4000):
			_kr_where(wr, s, "stuck before step %d (to %s, velocity %s)" % [k, q, w.pawn.body.velocity])
			# Once more from the middle of the tile it stands on (a player
			# who snags steps back and goes again); said, so a snag shows.
			var here := PuzzleKnightRoom._q(s.data.at)
			if here != PuzzleKnightRoom.NONE and await _cj_walk(_kr_mid(wr, s, here), 2000) \
					and await _cj_walk(_kr_mid(wr, s, q), 4000):
				print("[puzzles-gate] knight room: step %d went on the second try" % k)
				continue
			walked = false
			break
		if k == 1:
			await _wait(0.25)
			w.set_on_foot(false)
			await _picture(rmid, Vector3(0, rsize * 1.1, 0) - Vector3(fwd) * 0.6, "puzzles_knight_room_faded.png")
			w.set_on_foot(true, _kr_mid(wr, s, q) + Vector3(0, 0.05, 0))
			w.player.drive_uncaptured = true
			await _wait(0.4)
	await _wait(0.4)
	check("knight room: the whole way walked on foot (%d steps): solved" % (path.size() - 1), walked and bool(s.solved))
	# Unsolved by hand after (the wrench lays the next kind only on an
	# unsolved site), as the gear lock.
	s.solved = false
	PuzzleSites.reseal(wr)
	w.player.drive_uncaptured = false
	w.set_on_foot(false)
	await _wait(0.4)


## The way's tiles whose marks show now.
func _kr_marked(wr: MineWiring, s: Dictionary) -> int:
	var n := 0
	for c in s.devs:
		if wr.devices.has(c) and wr.devices[c].item == &"knight_tile" and str(wr.devices[c].get("piece", "")) == "path" \
				and bool(wr.devices[c].get("lit", false)):
			n += 1
	return n


func _sq_m() -> float:
	return PuzzleKnightRoom.SQ * stud


## Where the feet are, for the log: the site's (u, v), the tile, over the tiles' top.
func _kr_where(wr: MineWiring, s: Dictionary, what: String) -> void:
	var p: Vector3 = w.player_feet_local()
	var cell := Vector3i(floori(p.x / stud), 0, floori(p.z / stud))
	var uv := PuzzleKnightRoom.uv_of(wr, s, cell)
	print("[puzzles-gate] knight room, %s: feet %s, (u, v) %s, tile %s, %.2f m over the tiles; at %s, fallen %s, open %d, start %s, gap %s, on floor %s"
			% [what, p, uv, PuzzleKnightRoom.tile_at_uv(uv), p.y - float(Vector3i(s.solve).y) * plate, str(s.data.at),
			str(s.data.fallen), _kr_open(wr, s), str(s.data.start), PuzzleKnightRoom.gap(s), w.pawn.is_on_floor()])


# --- crate jam (Docs/MinePuzzles.md 21.5) ---------------------------------------

## Square `sq`'s middle on the floor (terrain frame, m).
func _cj_mid(wr: MineWiring, s: Dictionary, sq: int) -> Vector3:
	var i := sq % PuzzleCrateJam.N
	@warning_ignore("integer_division")
	var j := sq / PuzzleCrateJam.N
	var a := PuzzleSites.at(wr, s, PuzzleCrateJam.OFF + i * PuzzleCrateJam.SQ + 2, PuzzleCrateJam.OFF + j * PuzzleCrateJam.SQ + 2)
	return Vector3((a.x + 0.5) * stud, float(Vector3i(s.solve).y) * plate, (a.z + 0.5) * stud)


## The squares walked from the entrance's to the exit's (a breadth-first
## search over the entrance's region), or [].
func _cj_route(s: Dictionary) -> Array:
	var n := PuzzleCrateJam.N
	var reach := PuzzleCrateJam.region(s.data.pieces, int(s.data.entrance))
	var from := PuzzleCrateJam.cell(int(s.data.entrance), 0)
	var to := PuzzleCrateJam.cell(int(s.data.exit), n - 1)
	var prev := {from: -1}
	var q := [from]
	while not q.is_empty():
		var c: int = q.pop_front()
		if c == to:
			var out := []
			while c >= 0:
				out.push_front(c)
				c = int(prev[c])
			return out
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var i: int = c % n + d.x
			@warning_ignore("integer_division")
			var j: int = c / n + d.y
			if i < 0 or j < 0 or i >= n or j >= n:
				continue
			var k := j * n + i
			if (reach >> k) & 1 and not prev.has(k):
				prev[k] = c
				q.append(k)
	return []


## On foot: walk to `to` (terrain frame), turning to it each frame. True if
## within 0.3 m before `ms`.
func _cj_walk(to: Vector3, ms: int) -> bool:
	_keys(true, [&"move_forward"])
	var t0 := Time.get_ticks_msec()
	var ok := false
	while Time.get_ticks_msec() - t0 < ms:
		var feet: Vector3 = w.player_feet_local()
		var d := Vector3(to.x - feet.x, 0, to.z - feet.z)
		if d.length() < 0.3:
			ok = true
			break
		FpsRig.face(w.cam, w.pawn, w.to_global(d.normalized()) - w.to_global(Vector3.ZERO))
		await w.get_tree().physics_frame
	_keys(false, [&"move_forward"])
	if not ok:
		_stuck(to)
	return ok


## What the pawn stands against when a walk did not get there, for the log.
func _stuck(to: Vector3) -> void:
	var b: CharacterBody3D = w.pawn.body
	print("[puzzles-gate] STUCK on the way to %s: feet %s, velocity %s, on floor %s, on wall %s" % [
			to, w.player_feet_local(), b.velocity, b.is_on_floor(), b.is_on_wall()])
	var m = w.pawn.moves
	if m != null:
		print("[puzzles-gate]   state %s; ledge face %s, top %.2f, normal %s, climbable %s" % [PawnMoves.State.keys()[m.state],
				m.ledge_face, m.ledge_top, m.ledge_normal, m.ledge_climbable])
	for k in b.get_slide_collision_count():
		var kc := b.get_slide_collision(k)
		var o := kc.get_collider()
		@warning_ignore("incompatible_ternary")
		print("[puzzles-gate]   against %s at %s, normal %s" % [(o as Node).get_path() if o is Node else str(o),
				w.to_local(kc.get_position()), kc.get_normal()])


## Seconds of the game, not frames: a fall and the wiring's tick (10 a second)
## go by time, and 30 frames are 0.5 s at 60 fps but 0.1 s at 300.
func _wait(sec: float) -> void:
	await w.get_tree().create_timer(sec, true, true).timeout


func _crate_jam(wr: MineWiring, sb: Vector3i, s: Dictionary, fwd: Vector3i, right: Vector3i) -> void:
	check("wrench -> crate jam", await _wrench(wr, sb, s, "crate_jam"))
	if str(s.kind) != "crate_jam":
		return
	var rmid := _site_mid(s)
	var rsize := PuzzleSites.ROOM_SIZE * stud
	await _picture(rmid, -Vector3(fwd) * rsize * 0.95 + Vector3(0, rsize * 0.85, 0), "puzzles_crate_jam.png")
	var en := PuzzleCrateJam.span(int(s.data.entrance))
	var ex := PuzzleCrateJam.span(int(s.data.exit))
	var gin := PuzzleSites.at(wr, s, en.x + 2, 1, 6)
	var gout := PuzzleSites.at(wr, s, ex.x + 2, 34, 6)
	var cwall := PuzzleSites.at(wr, s, 0, 20, 6)
	var crates := (s.devs as Array).filter(func(c): return wr.devices.has(c) and PuzzleCrateJam.is_crate(wr.devices[c].item))
	check("crate jam: walls 4 bricks tall, open at the entrance and the exit; %d crates" % crates.size(),
			BrickTerrain.solid_at(gin.x, gin.y, gin.z) == 0 and BrickTerrain.solid_at(gout.x, gout.y, gout.z) == 0
			and BrickTerrain.solid_at(cwall.x, cwall.y, cwall.z) != 0 and crates.size() == (s.data.pieces as Array).size())
	check("crate jam: the way to the exit shut at the start",
			not PuzzleCrateJam.is_open(s.data.pieces, int(s.data.entrance), int(s.data.exit)))
	var answer: Array = PuzzleSites.solution(wr, s)
	var start := str(s.data.pieces)
	_hold(&"stone")
	var went := 0
	for i in answer.size():
		var m: Array = answer[i]
		var n := int(m[0])
		var p: Array = s.data.pieces[n]
		var want: Array = PuzzleCrateJam.pushed(s.data.pieces, n, int(m[1]))[n]
		var bh := _cj_mid(wr, s, PuzzleCrateJam.behind(p, int(m[1])))
		var way := (Vector3(right) if int(p[3]) == 0 else Vector3(fwd)) * float(int(m[1]))
		w._fly_to(bh, way)
		await w._frames(6)
		var kc := PuzzleCrateJam.device_of(wr, s, n)
		w.builder.target = {"device": kc, "position": wr.device_box(kc).get_center()}
		w.builder.place_target()
		await w._frames(8)
		if str(s.data.pieces[n]) != str(want):
			print("[puzzles-gate] crate jam push: player %s, square %d, said %s" % [PuzzleBlocks._player(wr),
					PuzzleCrateJam.square_at(PuzzleCrateJam.uv_at(wr, s, PuzzleBlocks._player(wr))), PuzzleSites.last_said])
			check("crate jam: push %d %s went" % [i, str(m)], false)
			break
		if i == 0:
			var kc2 := PuzzleCrateJam.device_of(wr, s, n)
			await _picture(wr.device_box(kc2).get_center(), -way * 4.5 + Vector3(0, 2.4, 0) + Vector3(right if int(p[3]) == 1 else fwd) * 2.5,
					"puzzles_crate_jam_crate.png")
		went += 1
	check("crate jam: %d of %d pushes by RMB from behind an end" % [went, answer.size()], went == answer.size())
	check("crate jam: the way open, not solved before you walk it",
			PuzzleCrateJam.is_open(s.data.pieces, int(s.data.entrance), int(s.data.exit)) and not bool(s.solved))
	await _picture(rmid, Vector3(0, rsize * 1.1, 0) - Vector3(fwd) * 0.6, "puzzles_crate_jam_open.png")
	# On foot from the step outside the entrance, square by square to the exit
	# and out of its gap.
	var route := _cj_route(s)
	var top_m := float(Vector3i(s.solve).y) * plate
	var e := PuzzleSites.at(wr, s, en.x + 2, -2, 0)
	w.set_on_foot(true, Vector3((e.x + 0.5) * stud, top_m + 0.05, (e.z + 0.5) * stud))
	w.player.drive_uncaptured = true
	await w._frames(30)
	var walked := not route.is_empty()
	for sq in route:
		if not await _cj_walk(_cj_mid(wr, s, int(sq)), 6000):
			print("[puzzles-gate] crate jam walk: stuck before square %d at %s" % [int(sq), w.player_feet_local()])
			walked = false
			break
	check("crate jam: walked on foot from the entrance along the opened way (%d squares) to the exit" % route.size(), walked)
	await w._frames(20)
	check("crate jam: on the exit square: solved", bool(s.solved))
	var o := PuzzleSites.at(wr, s, ex.x + 2, PuzzleSites.ROOM_SIZE, 0)
	var out := Vector3((o.x + 0.5) * stud, top_m, (o.z + 0.5) * stud)
	var cj_from: Vector3 = w.player_feet_local()
	var cj_out := await _cj_walk(out, 4000)
	if not cj_out:
		print("[puzzles-gate] crate jam walk-out MISSED: from %s toward %s, feet now %s (%.2f m short), on floor %s, velocity %s"
				% [cj_from, out, w.player_feet_local(), Vector2(out.x - w.player_feet_local().x, out.z - w.player_feet_local().z).length(),
				w.pawn.is_on_floor(), w.pawn.body.velocity])
	check("crate jam: and out of the exit's gap onto the step", cj_out)
	print("[puzzles-gate] crate jam: board of %d pushes (%s), the way %s" % [answer.size(), start, str(route)])
	w.player.drive_uncaptured = false
	w.set_on_foot(false)
	await w._frames(20)
	# Flown (on foot a picture is the pawn's eyes): from over the board,
	# looking out through the exit's gap to the step.
	await _picture(out + Vector3(0, 0.8, 0), -Vector3(fwd) * 6.0 + Vector3(0, 3.2, 0), "puzzles_crate_jam_out.png")
	# Solved for good: the wrench lays no other kind on a solved site. The
	# gate goes on with the same solve brick (the combination's door and chest
	# come next), so it sets the site back unsolved and sealed: a gate's step,
	# not a thing a player can do.
	s.solved = false
	s.data.reached = false
	PuzzleSites.reseal(wr)
	await w._frames(10)



# --- water levels (Docs/MinePuzzles.md 21.6) -----------------------------------

## Each vessel's real water, in courses: [depth or -1 (not flat / not whole), units in all].
func _timing_run(wr: MineWiring, sb: Vector3i, s: Dictionary, fwd: Vector3i) -> void:
	check("wrench -> beat the timer", await _wrench(wr, sb, s, "timing_run"))
	if str(s.kind) != "timing_run":
		return
	var rmid := _site_mid(s)
	var rsize := PuzzleSites.ROOM_SIZE * stud
	await w._frames(30)
	await _picture(rmid, -Vector3(fwd) * rsize * 0.95 + Vector3(0, rsize * 0.85, 0), "puzzles_timing_run.png")
	_hold(&"stone")
	var t := PuzzleTiming.part_of(wr, s, &"timer_brick", -99)
	await _rmb_device(wr, PuzzleTiming.part_of(wr, s, &"button", -1))
	await w._frames(30)
	check("beat the timer: the button by RMB starts the timer (%d s, %d ticks left)" % [int(s.data.secs), int(wr.devices[t].get("left", 0))],
			int(wr.devices[t].get("left", 0)) > 0 and bool(s.data.run))
	var lv := PuzzleTiming.part_of(wr, s, &"lever", 0)
	await _rmb_device(wr, lv)
	check("beat the timer: a lever thrown by RMB", bool(wr.devices[lv].on))
	await _picture(wr.device_box(t).get_center(), Vector3(-fwd) * 2.0 + Vector3(0, 1.4, 0), "puzzles_timing_timer.png", true)
	var until: int = wr.ticks + int(s.data.secs) * 10 + 20
	while wr.ticks < until and bool(s.data.run):
		await w.get_tree().process_frame
	await w._frames(10)
	check("beat the timer: at 0 the levers fall back, not solved", not bool(wr.devices[lv].on) and not bool(s.solved)
			and not bool(s.data.run))


## A plate cell's middle, metres.
func _m(c: Vector3i) -> Vector3:
	return Vector3((c.x + 0.5) * stud, c.y * plate, (c.z + 0.5) * stud)


func _temple(wr: MineWiring, x0: int, z0: int) -> void:
	var tx := x0
	var tz := z0 + 60
	var g := PuzzleTemple.ground_of(tx, tz, 2)
	PuzzleTemple.kinds_override = ["combination", "timing_pulse"]
	var p := PuzzleTemple.plan(7, tx, tz, PuzzleTemple.floor_top(g), 2)
	PuzzleTemple.kinds_override = []
	var n := (p.halls as Array).size()
	var sites0 := wr.sites.size()
	# 21.13: its ground untouched before it is laid (the guard reads the
	# world's edits: placed and dug).
	var free_before := not PuzzleTemple.built_on(tx, tz, 2, g)
	PuzzleTemple.queue.clear()
	PuzzleTemple.start(p)
	var pieces := 0
	var worst_ms := 0.0
	var each: Array = []
	PuzzleTemple.prof_on = true
	while not PuzzleTemple.queue.is_empty():
		PuzzleTemple.prof = {}
		var t0 := Time.get_ticks_usec()
		PuzzleTemple.tend(wr)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		worst_ms = maxf(worst_ms, ms)
		each.append(snappedf(ms, 0.1))
		print("[puzzles-gate] temple piece %d: %.1f ms %s" % [pieces, ms, str(PuzzleTemple.prof)])
		pieces += 1
		await w._frames(20)
	PuzzleTemple.prof_on = false
	print("[puzzles-gate] temple: %d halls %s, ground %s, %d pieces, the slowest %.1f ms (%s; this desktop, 2026-12-18)" % [n,
			str((p.halls as Array).map(func(h): return str(h.kind))), str(g), pieces, worst_ms, str(each)])
	check("temple: laid a piece (or a shell's slab) a call (%d calls, %d pieces), a site in each of its %d halls, the slowest %.1f ms" % [pieces, PuzzleTemple.pieces(p), n, worst_ms],
			pieces >= PuzzleTemple.pieces(p) and wr.sites.size() == sites0 + n)
	await w._frames(120)
	# Dry: no water on the stair's steps nor on any hall's floor.
	var wet := []
	for st in PuzzleTemple.DEPTH:
		var c := PuzzleTemple.cell(p, 0, -PuzzleTemple.STAIR - 2 + st * 2, (PuzzleTemple.DEPTH - st - 1) * PuzzleTemple.COURSE)
		var b := BrickFluid.cell_of(_m(c) + Vector3(0, 0.05, 0))
		if BrickFluid.any_fluid(b - Vector3i(1, 0, 1), b + Vector3i(2, 0, 2), 1):
			wet.append("step %d" % st)
	for j in n:
		var hj: Dictionary = p.halls[j]
		var hb := PuzzleTemple.box(p, PuzzleTemple.hall_c(hj).x, PuzzleTemple.hall_c(hj).y, PuzzleTemple.hall_k(p, j),
				PuzzleTemple.hall_k(p, j) + PuzzleTemple.hall_len(hj) - 1, 0, 0)
		var b0 := Vector3i(hb[0].x, floori(hb[0].y / 3.0), hb[0].z)
		var b1 := Vector3i(hb[1].x, floori(hb[1].y / 3.0), hb[1].z)
		if BrickFluid.any_fluid(b0, b1, 1):
			wet.append("hall %d" % j)
	if not wet.is_empty():
		for st in [4, 8, 11]:
			var c := PuzzleTemple.cell(p, 0, -PuzzleTemple.STAIR - 2 + st * 2, (PuzzleTemple.DEPTH - st - 1) * PuzzleTemple.COURSE)
			print("[puzzles-gate] temple step %d %s: %s" % [st, str(c), str(BrickFluid.cell_info(BrickFluid.cell_of(_m(c) + Vector3(0, 0.05, 0))))])
		# Where it comes from: every wet cell round the shrine and the stair,
		# in the temple's own (c, k, course over y0).
		var found := []
		for k in range(-PuzzleTemple.STAIR - 2 - PuzzleTemple.SHRINE_D - 8, 2):
			for c in range(-8, 10):
				for yb in range(-1, PuzzleTemple.DEPTH + 7):
					var q := PuzzleTemple.cell(p, c, k, yb * PuzzleTemple.COURSE)
					var info: Dictionary = BrickFluid.cell_info(Vector3i(q.x, floori(q.y / 3.0), q.z))
					if int(info.fluid) != 0 and found.size() < 40:
						found.append("(c%d k%d b%d kind%d amt%d)" % [c, k, yb, int(info.kind), int(info.amount)])
		print("[puzzles-gate] temple water near the stair: %s" % " ".join(found))
		for kk in [-18, -17, -16, -15]:
			var col := ""
			for y in range(18, 48):
				col += "#" if wr._solid(PuzzleTemple.cell(p, 1, kk, y)) else "."
			print("[puzzles-gate] temple c1 k%d plates 18..47 over y0: %s" % [kk, col])
		var hc := PuzzleTemple.cell(p, 0, 5, 0)
		print("[puzzles-gate] temple hall 0 %s: %s, sea course %d, lake top %d" % [str(hc), str(BrickFluid.cell_info(BrickFluid.cell_of(_m(hc) + Vector3(0, 0.05, 0)))),
				BrickFluid.get_sea_course(), BrickFluid.lake_top(hc.x, hc.z)])
	check("temple: dry, the stair and every hall's floor (%s)" % str(wet), wet.is_empty())
	var top := PuzzleTemple.DEPTH * PuzzleTemple.COURSE
	var front := _m(PuzzleTemple.cell(p, 0, -PuzzleTemple.STAIR - 2 - PuzzleTemple.SHRINE_D - PuzzleTemple.WALL, top + 6))
	var fwd := Vector3(PuzzleTemple.SIDES[int(p.f)])
	await _picture(front, -fwd * 9.0 + Vector3(2.0, 4.0, 0), "puzzles_temple_shrine.png")
	var head := _m(PuzzleTemple.cell(p, 0, -PuzzleTemple.STAIR - 4, top))
	await _picture(head + fwd * 7.0 + Vector3(0, -2.5, 0), -fwd * 6.0 + Vector3(0, 4.1, 0), "puzzles_temple_stair.png")
	var s0: Dictionary = {}
	var s1: Dictionary = {}
	for id in wr.sites:
		if int(wr.sites[id].get("temple", -1)) == int(p.id):
			if int(wr.sites[id].hall) == 0:
				s0 = wr.sites[id]
			elif int(wr.sites[id].hall) == 1:
				s1 = wr.sites[id]
	check("temple: the halls' sites found", not s0.is_empty() and not s1.is_empty())
	if s0.is_empty() or s1.is_empty():
		return
	var h1: Dictionary = p.halls[1]
	var in1 := PuzzleTemple.cell(p, 0, PuzzleTemple.hall_k(p, 1) + PuzzleTemple.hall_len(h1) - 2, 2)
	check("temple: the second hall sealed while the first is unsolved", PuzzleSites.cell_sealed(in1))
	var hall0 := _m(PuzzleTemple.cell(p, 0, 0, 0))
	await _picture(hall0 + fwd * 8.0, -fwd * 8.0 + Vector3(0, 2.2, 0), "puzzles_temple_hall.png")
	# A wrong move: the trap lamp in the hall's far corner.
	var lamp := Vector3i(1 << 30, 0, 0)
	var cc := PuzzleTemple.hall_c(p.halls[0])
	var lc := PuzzleTemple.cell(p, cc.x + 1, PuzzleTemple.hall_len(p.halls[0]) - 1, 0)
	if wr.devices.has(lc) and wr.devices[lc].item == &"lamp":
		lamp = lc
	PuzzleSites.wrong(wr, s0)
	var lit := false
	for i in 30:
		await w.get_tree().process_frame
		lit = lit or (wr.devices.has(lamp) and bool(wr.devices[lamp].get("lit", false)))
	check("temple: a wrong move lights the hall's trap lamp", lit)
	# 21.12: the first hall (difficulty 0) puffs smoke from its vents; its
	# wall lamps are lit.
	var smoky := false
	for sm in wr.smokes:
		var sb: AABB = sm.box
		smoky = smoky or sb.get_center().distance_to(hall0) < 12.0
	check("temple: a wrong move in the first hall fills it with smoke (%d clouds)" % wr.smokes.size(), smoky)
	var hall_lit := 0
	for c in wr.devices:
		if wr.devices[c].item == &"lamp" and bool(wr.devices[c].get("lit", false)) and _m(c).distance_to(hall0) < 9.0:
			hall_lit += 1
	check("temple: the first hall's wall lamps lit (%d)" % hall_lit, hall_lit >= 4)
	await _picture(hall0 + fwd * 8.0, -fwd * 8.0 + Vector3(0, 2.2, 0), "puzzles_temple_smoke.png")
	# 21.12-13: never laid over a player's work (temples are on by default):
	# laid, its own ground counts as built on; a spot further on, free until
	# a hole a stud wide is dug two courses down under where its halls go.
	var t2x := tx + 160
	var g2 := PuzzleTemple.ground_of(t2x, tz, 2)
	var p2 := {"at": [t2x, PuzzleTemple.floor_top(g2), tz], "f": 2}
	var free2 := not PuzzleTemple.built_on(t2x, tz, 2, g2)
	var dig := PuzzleTemple.cell(p2, 0, 10, 0)
	var top2 := BrickTerrain.surface_plate(dig.x, dig.z)
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(dig.x, top2 - 6, dig.z), Vector3i(dig.x, top2, dig.z), 0, false))
	var dug2 := PuzzleTemple.built_on(t2x, tz, 2, g2)
	check("temple: its ground free before it was laid, built on after (%s, %s); a fresh spot free (%s), a hole dug there: built on (%s)" % [
			free_before, PuzzleTemple.built_on(tx, tz, 2, g), free2, dug2],
			free_before and PuzzleTemple.built_on(tx, tz, 2, g) and free2 and dug2)
	# The first hall solved by RMB on its dials.
	var dials := (s0.devs as Array).filter(func(c): return wr.devices.has(c) and wr.devices[c].item == &"dial")
	var code: Array = PuzzleSites.solution(wr, s0)
	_hold(&"stone")
	for i in dials.size():
		var guard := 0
		while int(wr.devices[dials[i]].setting) != int(code[i]) and guard < 12:
			w.builder.target = {"device": dials[i], "position": wr.device_box(dials[i]).get_center()}
			w.builder.place_target()
			guard += 1
	await w._frames(30)
	var door0 := Vector3i(1 << 30, 0, 0)
	for c in wr.devices:
		if wr.devices[c].item == &"door" and int(wr.devices[c].get("bound", -1)) == int(s0.id):
			door0 = c
	check("temple: the first hall solved by its dials, its door opens", bool(s0.solved) and wr.devices.has(door0)
			and wr.is_open(door0))
	check("temple: the second hall's seal lifts", not PuzzleSites.cell_sealed(in1))
	# 21.17: the roofs stay up once the seals are off (they fell in before:
	# the collapse let go what no seal held). Three seconds for a survey.
	await w.get_tree().create_timer(3.0).timeout
	var roofs_up := true
	for j in n:
		var hj: Dictionary = p.halls[j]
		var rc := PuzzleTemple.cell(p, 0, PuzzleTemple.hall_k(p, j) + 6, PuzzleTemple.hall_tall(hj))
		if BrickTerrain.solid_at(rc.x, rc.y, rc.z) == 0:
			roofs_up = false
	check("temple: every hall's roof still up, unsealed, 3 s after (%s)" % roofs_up, roofs_up)
	await _picture(_m(door0) + Vector3(0, 1.0, 0), -fwd * 4.0 + Vector3(0, 1.6, 0), "puzzles_temple_door.png")
	var key := str(p.get("chest", ""))
	check("temple: the chamber's chest locked, with loot", key != "" and w.chests.locked(key)
			and w.chests.chests.has(key))
	# 21.15: N marks the structures near with waypoints (the world's own
	# temples by the seed; this gate's world has temples on).
	var wp_line: String = w.toggle_waypoints()
	await w._frames(10)
	var wp: WorldWaypoints = w.waypoints
	var wp_labels: Array = []
	for k in wp._marks:
		wp_labels.append((wp._marks[k].get_node("Label") as Label3D).text.replace("\n", " "))
	print("[puzzles-gate] waypoints: %s -- %s" % [wp_line, str(wp_labels)])
	check("waypoints: N marks the temples near, each with how far (%d)" % wp_labels.size(), wp.on
			and not wp_labels.is_empty() and wp_labels.all(func(t): return str(t).begins_with("Temple") and str(t).contains(" m")))
	# The picture: from over the player, toward the nearest marker.
	var eye0: Vector3 = w._eye()
	var near_m := Vector3.INF
	for k in wp._marks:
		var mp: Vector3 = (wp._marks[k] as Node3D).position
		if near_m == Vector3.INF or mp.distance_to(eye0) < near_m.distance_to(eye0):
			near_m = mp
	if near_m != Vector3.INF:
		var toward := Vector3(near_m.x - eye0.x, 0, near_m.z - eye0.z).normalized()
		await _picture(near_m + Vector3(0, 20.0, 0), -toward * 70.0 + Vector3(0, 25.0, 0), "puzzles_waypoints.png")
	w.toggle_waypoints()
	await w._frames(5)
	check("waypoints: N again takes them away", not wp.on and wp._marks.is_empty())


func _wl_read(wr: MineWiring, s: Dictionary) -> Array:
	var depths := []
	var units := 0
	var b := PuzzleWaterLevels.base(s)
	for v in 4:
		var per := -2
		for x0 in PuzzleWaterLevels.INNER:
			for z0 in PuzzleWaterLevels.INNER:
				var c := PuzzleSites.at(wr, s, int(PuzzleWaterLevels.U0[v]) + x0, PuzzleWaterLevels.V0 + z0)
				var t := 0
				for k in int(PuzzleWaterLevels.CAP[v]) + 1:
					var info: Dictionary = BrickFluid.cell_info(Vector3i(c.x, b + int(PuzzleWaterLevels.FLOOR[v]) + k, c.z))
					if int(info.get("fluid", 0)) == BrickFluid.WATER:
						t += int(info.get("units", 0))
				units += t
				if per == -2:
					per = t
				elif per != t:
					per = -1
		@warning_ignore("integer_division")
		depths.append(per / 6 if per >= 0 and per % 6 == 0 else -1)
	return [depths, units]


func _water_levels(wr: MineWiring, sb: Vector3i, s: Dictionary, fwd: Vector3i, right: Vector3i) -> void:
	check("wrench -> water levels", await _wrench(wr, sb, s, "water_levels"))
	if str(s.kind) != "water_levels":
		return
	# A goal deep enough to swim in (the low tank at 3 courses or more): the
	# same kind laid again until it is.
	for tries in 40:
		if int(PuzzleWaterLevels.goal_of(s).get(PuzzleWaterLevels.LOW, 0)) >= 3:
			break
		PuzzleSites.reroll(wr, int(s.id), randi() % 100000, false)
		await w._frames(4)
	var rmid := _site_mid(s)
	var rsize := PuzzleSites.ROOM_SIZE * stud
	await w._frames(30)
	var r0 := _wl_read(wr, s)
	print("[puzzles-gate] water levels: laid %s, model %s, %d units; goal %s; sluices %s; answer %s" % [str(r0[0]), str(s.data.depth),
			int(r0[1]), str(s.data.goal), str(s.data.sluices), str(s.data.solution)])
	check("water levels: the real water laid as the model says (%s)" % str(r0[0]), r0[0] == s.data.depth)
	var units0 := int(r0[1])
	var wheels := (s.devs as Array).filter(func(c): return wr.devices.has(c) and wr.devices[c].item == &"sluice_wheel")
	check("water levels: 5 wheels, the tanks sealed to blocks and buckets", wheels.size() == 5
			and not PuzzleSites.water_boxes.is_empty())
	await _picture(rmid + Vector3(fwd) * rsize * 0.2, -Vector3(fwd) * rsize * 0.55 + Vector3(0, rsize * 0.35, 0), "puzzles_water_levels.png")
	var gauge := _first_of(wr, s, &"water_gauge")
	var g_at := wr.device_box(gauge).get_center()
	await _picture(g_at, -Vector3(fwd) * 2.6 + Vector3(0, 0.6, 0) + Vector3(right) * 0.6, "puzzles_water_levels_gauge.png")
	# The answer by the builder's RMB, each run timed and read back.
	var answer: Array = PuzzleSites.solution(wr, s)
	_hold(&"stone")
	var went := 0
	for i in answer.size():
		var k := int(answer[i])
		var wc := Vector3i(1 << 30, 0, 0)
		for c in wheels:
			if wr.devices.has(c) and int(wr.devices[c].n) == k:
				wc = c
		var at := wr.device_box(wc).get_center() - Vector3(PuzzleSites.SIDES[int(wr.devices[wc].facing)]) * -1.2
		w._fly_to(Vector3(at.x, float(Vector3i(s.solve).y) * plate, at.z), -Vector3(PuzzleSites.SIDES[int(wr.devices[wc].facing)]))
		await w._frames(4)
		w.builder.target = {"device": wc, "position": wr.device_box(wc).get_center()}
		var t0 := Time.get_ticks_msec()
		w.builder.place_target()
		var tiles := int((s.data.run as Dictionary).get("tiles", 0))
		while not (s.data.run as Dictionary).is_empty() and Time.get_ticks_msec() - t0 < 20000:
			await w.get_tree().process_frame
		var run_s := (Time.get_ticks_msec() - t0) / 1000.0
		# Read once it lies level: it sloshes a while after a run (-1: a tank
		# not level), longer in real time than 20 frames at a high rate.
		var r := _wl_read(wr, s)
		var t1 := Time.get_ticks_msec()
		while (r[0] != s.data.depth or int(r[1]) != units0) and Time.get_ticks_msec() - t1 < 5000:
			await _wait(0.1)
			r = _wl_read(wr, s)
		if Time.get_ticks_msec() - t1 > 1500:
			print("[puzzles-gate] water levels: level only %.1f s after the run" % ((Time.get_ticks_msec() - t1) / 1000.0))
		print("[puzzles-gate] water levels: move %d (wheel %d): %d tiles in %.1f s; real %s, model %s, units %d" % [i, k, tiles, run_s,
				str(r[0]), str(s.data.depth), int(r[1])])
		if tiles == 0 or r[0] != s.data.depth or int(r[1]) != units0:
			check("water levels: move %d (wheel %d) ran, the real water as the model says, none lost (%s)" % [i, k, PuzzleSites.last_said], false)
			break
		if i == 0:
			await _picture(rmid + Vector3(fwd) * rsize * 0.2, -Vector3(fwd) * rsize * 0.55 + Vector3(0, rsize * 0.35, 0), "puzzles_water_levels_run.png")
		went += 1
		if i < answer.size() - 1 and bool(s.solved):
			check("water levels: not solved before the last run", false)
	check("water levels: %d of %d runs by RMB, each read back as the model says, none lost" % [went, answer.size()], went == answer.size())
	await _wait(0.4)
	check("water levels: at the gold, solved", bool(s.solved))
	# Left alone a while: nothing drifts, nothing stays awake.
	await w._frames(120)
	var r2 := _wl_read(wr, s)
	print("[puzzles-gate] water levels: 2 s later %s, %d units, %d fluid cells awake" % [str(r2[0]), int(r2[1]), BrickFluid.active_count()])
	check("water levels: still, a while later (%s)" % str(r2[0]), r2[0] == s.data.depth and int(r2[1]) == units0)
	await _picture(rmid + Vector3(fwd) * rsize * 0.2, -Vector3(fwd) * rsize * 0.55 + Vector3(0, rsize * 0.35, 0), "puzzles_water_levels_solved.png")
	# The pawn in the low tank: deep enough (past 1.05 m), it swims.
	var low_m := float(s.data.depth[PuzzleWaterLevels.LOW]) * 3.0 * plate
	var li := PuzzleWaterLevels.inner(wr, s, PuzzleWaterLevels.LOW)
	var lmid := (Vector3(li[0]) + Vector3(li[1]) + Vector3.ONE) * 0.5
	if low_m > 1.1:
		w.set_on_foot(true, Vector3(lmid.x * stud, float(li[0].y) * plate + low_m * 0.5, lmid.z * stud))
		w.player.drive_uncaptured = true
		await w._frames(60)
		check("water levels: the pawn in the low tank (%.2f m deep) swims" % low_m, w.pawn.moves != null and w.pawn.moves.swimming)
		w.player.drive_uncaptured = false
		w.set_on_foot(false)
		await w._frames(10)
	else:
		print("[puzzles-gate] water levels: the low tank %.2f m deep at the goal: too shallow to swim in this room" % low_m)
	# Solved for good; the gate goes on with the same solve brick (as after the
	# crate jam): back unsolved, sealed.
	s.solved = false
	PuzzleSites.reseal(wr)
	await w._frames(10)


func _stones(wr: MineWiring, sb: Vector3i, s: Dictionary, fwd: Vector3i, _right: Vector3i) -> void:
	check("wrench -> stacking stones", await _wrench(wr, sb, s, "stones"))
	await _overview(s, "puzzles_stones.png")
	var p1 := PuzzleStones.plinth_of(wr, s, 1)
	if wr.devices.has(p1):
		await _picture(wr.device_box(p1).get_center(), Vector3(-fwd) * 3.4 + Vector3(0, 1.8, 0), "puzzles_stones_close.png")
	# The hint stone: rule, tip, then the next step marked (the waits skipped).
	var hc := PuzzleHints.stone_of(wr, s)
	check("stacking stones: a hint stone beside the solve brick", wr.devices.has(hc))
	if wr.devices.has(hc):
		_hold(&"stone")
		await _rmb_device(wr, hc)
		var h1 := PuzzleSites.last_said
		await _closeup(wr, hc, "puzzles_hint_stone.png", true)
		s.hint.t = PuzzleHints.WAIT
		await _rmb_device(wr, hc)
		var h2 := PuzzleSites.last_said
		s.hint.t = PuzzleHints.WAIT_MORE
		await _rmb_device(wr, hc)
		var h3 := PuzzleSites.last_said
		print("[puzzles-gate] hints: %s | %s | %s" % [h1, h2, h3])
		check("hints by RMB: the rule, a tip, the next step with %d marks" % PuzzleHints.marks.size(),
				h1.contains("HOW IT WORKS") and h2.contains("A TIP") and h3.contains("THE NEXT STEP")
				and PuzzleHints.marks.size() >= 1)
		await _picture(_site_mid(s), Vector3(-fwd) * 4.5 + Vector3(0, 3.2, 0), "puzzles_hint_marks.png", true)
		PuzzleHints.clear_marks()
	var sol: Array = PuzzleSites.solution(wr, s)
	var best := sol.size()
	_hold(&"stone")
	var played := 0
	for m in sol:
		await _rmb_device(wr, PuzzleStones.plinth_of(wr, s, int(m[0])))
		if played == 0:
			await _picture(wr.device_box(PuzzleStones.plinth_of(wr, s, int(m[0]))).get_center(),
					Vector3(-fwd) * 3.0 + Vector3(0, 1.6, 0), "puzzles_stones_lifted.png")
		await _rmb_device(wr, PuzzleStones.plinth_of(wr, s, int(m[1])))
		played += 1
	await w._frames(20)
	check("stacking stones: %d moves by RMB on the plinths, solved" % best, bool(s.solved))
	await _overview(s, "puzzles_stones_solved.png")
	s.solved = false
	PuzzleSites.reseal(wr)


func _rolling_ball(wr: MineWiring, sb: Vector3i, s: Dictionary, fwd: Vector3i, _right: Vector3i) -> void:
	check("wrench -> rolling ball", await _wrench(wr, sb, s, "rolling_ball"))
	await _overview(s, "puzzles_rolling_ball.png")
	await _picture(_site_mid(s), Vector3(0, PuzzleSites.SIZE * stud * 1.15, 0) - Vector3(fwd) * 0.6, "puzzles_rolling_ball_top.png")
	var sol: Array = PuzzleSites.solution(wr, s)
	var n := int(s.data.n)
	var went := 0
	for d in sol:
		var at := PuzzleRoll._q(s.data.ball)
		var want := PuzzleRoll.roll(n, PuzzleRoll._walls(s), PuzzleRoll._q(s.data.hole), at, int(d))
		var bx := PuzzleRoll.square_box(wr, s, n, at - PuzzleRoll.DIRS[int(d)] * 2, 0, 0)
		var lo: Vector3i = bx[0]
		var hi: Vector3i = bx[1]
		var way := Vector3(PuzzleSites.SIDES[MineWiring.right_of(int(s.facing))]) * float(PuzzleRoll.DIRS[int(d)].x) \
				+ Vector3(fwd) * float(PuzzleRoll.DIRS[int(d)].y)
		w._fly_to(Vector3((lo.x + hi.x + 1) * 0.5 * stud, (hi.y + 4) * plate, (lo.z + hi.z + 1) * 0.5 * stud), way)
		await w._frames(6)
		_hold(&"stone")
		await _rmb_device(wr, PuzzleRoll.ball_of(wr, s))
		await w._frames(10)
		if PuzzleRoll._q(s.data.ball) != want:
			print("[puzzles-gate] rolling ball: from %s way %d wanted %s, at %s, said %s, player %s" % [at, int(d), want,
					s.data.ball, PuzzleSites.last_said, PuzzleBlocks._player(wr)])
			break
		went += 1
		if went == 1:
			await _picture(wr.device_box(PuzzleRoll.ball_of(wr, s)).get_center(), Vector3(-fwd) * 3.0 + Vector3(0, 2.0, 0),
					"puzzles_rolling_ball_rolled.png")
	await w._frames(20)
	check("rolling ball: %d of %d rolls by RMB from behind, solved" % [went, sol.size()], went == sol.size() and bool(s.solved))
	await _overview(s, "puzzles_rolling_ball_solved.png")
	s.solved = false
	PuzzleSites.reseal(wr)
