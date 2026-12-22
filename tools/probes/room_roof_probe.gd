extends SceneTree
## Trap rooms stand up on their own (Docs/MineWiring.md 46.12): every kind laid
## in the real terrain with OPEN AIR over its roof (the worst case: a trap
## stone set in the open, a cave crossing over), then the ground's own survey
## (GroundCollapse's: TerrainCollapse.survey) asked what of it hangs loose.
## Nothing may, but what a part of the room holds (MineWiring.holds: a winch's
## slab). Each kind three times, at other places on the bond, facing other ways.
##   godot --headless --path . --script res://tools/probes/room_roof_probe.gd

const MASS := 0.1   # BrickPalette.MASS_PER_CELL
const MOUTHS := 24
const PLACES := [[0, 0, 2], [37, 1, 0], [74, 3, 1]]   # x, z, facing

var _fail := 0


func _ok(what: String, ok: bool) -> void:
	print("  %s   %s" % ["ok" if ok else "FAIL", what])
	_fail += 0 if ok else 1


func _initialize() -> void:
	preload("res://scripts/terrain/worldgen_presets.gd").apply_fitted_flag()
	ItemCatalog.load_all(true)
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_bond_top(true)
	var times: float = load("res://scripts/terrain/ground_collapse.gd").TERRAIN_TIMES
	var tension := BrickStrength.tension() * times
	var top := 0
	for x in range(-60, 61, 20):
		for z in range(-60, 61, 20):
			top = maxi(top, BrickTerrain.surface_plate(x, z))
	@warning_ignore("integer_division")
	var y := (top / 3 + 12) * 3   # a course line, over all the ground there
	# A release brick lays its own brick through the world it is in: here, so.
	WiringTraps.edit_fn = func(lo: Vector3i, hi: Vector3i, mat: int) -> void:
		var r: Dictionary = BrickTerrain.fill_box(lo, hi, mat, mat != 0)
		if mat != 0 and int(r.get("changed", 0)) > 0:
			BrickTerrain.mark_placed(lo, hi, mat)
	for kind: String in WiringDungeon.KINDS + ["entry", "vault"]:
		var said := ""
		var loose := 0
		for p: Array in PLACES:
			BrickTerrain.clear_terrain_edits()
			var w := MineWiring.new()
			w.animate = false
			w.bodies_fn = func() -> Array: return []
			w.players_fn = func() -> Array: return []
			root.add_child(w)
			# Solid ground under the room and out past its walls; air over it.
			var o := Vector3i(p[0], y, p[1])
			# (In parts: fill_box does nothing at all with a box over its limit.)
			for bx in range(-48, 48, 24):
				for bz in range(-48, 48, 24):
					var part := o + Vector3i(bx, 0, bz)
					BrickTerrain.fill_box(part - Vector3i(0, 60, 0), part + Vector3i(23, -1, 23), BrickTerrain.MAT_STONE, false)
			if BrickTerrain.solid_at(o.x - 40, y - 1, o.z + 40) == 0 or BrickTerrain.solid_at(o.x, y - 60, o.z) == 0:
				_ok("the ground under the room is laid", false)
			WiringDungeon.misses.clear()
			var id := WiringDungeon.make_room(w, o, p[2], kind, 7)
			WiringTraps.flush(w)
			var n := 0
			if id > 0:
				var r: Dictionary = w.rooms[id]
				var lo: Vector3i = r.lo - Vector3i(1, 0, 1)
				var hi: Vector3i = r.hi + Vector3i(1, 12, 1)
				var res: Dictionary = TerrainCollapse.survey(lo, hi, tension, MASS, times)
				for g: PackedInt32Array in res.groups:
					if w.holds(g):
						continue
					@warning_ignore("integer_division")
					n += g.size() / 6
					var c: Vector3i = Vector3i(g[0], g[1], g[2]) - (r.origin as Vector3i)
					said += " %s x%d" % [c, g.size() / 6]
			else:
				said += " not laid"
				n += 1
			loose += n
			root.remove_child(w)
			w.free()
		_ok("%s: nothing of it hangs loose (%d bricks%s)" % [kind, loose, said.left(160)], loose == 0)
	_mouths(tension, times)
	WiringTraps.edit_fn = Callable()
	BrickTerrain.clear_terrain_edits()
	print("room_roof_probe: %s (%d failed)" % ["passed" if _fail == 0 else "FAILED", _fail])
	quit(1 if _fail > 0 else 0)


## The dungeons' stairs and huts (DungeonWorld.lay_mouth), as the world places
## them in the generated ground: nothing of a hut or a stair hangs loose.
func _mouths(tension: float, times: float) -> void:
	var done := 0
	var bad := ""
	var n := 0
	for t in 400:
		if done >= MOUTHS:
			break
		var p := DungeonWorld.place({"x": (t % 20) * 167 - 1600, "z": floori(t / 20.0) * 211 - 1600, "f": t % 4, "seed": 7 + t}, 100)
		if p.is_empty():
			continue
		done += 1
		BrickTerrain.clear_terrain_edits()
		var w := MineWiring.new()
		w.animate = false
		root.add_child(w)
		DungeonWorld.lay_mouth(w, p)
		var r := {"origin": DungeonWorld.origin_of(p), "facing": int(p.f)}
		var top := int(p.depth) * DungeonWorld.COURSE
		var bx: Array = WiringDungeon.box(r, -3, 8, -3, top + 24, -2 - 2 * int(p.depth) - DungeonWorld.LANDING - 8, -1)
		var res: Dictionary = TerrainCollapse.survey(bx[0], bx[1], tension, MASS, times)
		for g: PackedInt32Array in res.groups:
			@warning_ignore("integer_division")
			var many := g.size() / 6
			var own := 0
			for i in range(0, g.size(), 6):
				# Its own: the walls' stone, within its walls (rock may be dark too).
				var ax: Array = WiringDungeon.box(r, -DungeonWorld.WALL, 5 + DungeonWorld.WALL, -3, top + 24,
						-2 - 2 * int(p.depth) - DungeonWorld.LANDING - DungeonWorld.WALL, -3)
				own += int(BrickTerrain.solid_at(g[i], g[i + 1], g[i + 2]) == WiringDungeon.wall_material()
						and WiringDungeon._inside(Vector3i(g[i], g[i + 1], g[i + 2]), ax[0], ax[1]))
			print("    mouth #%d: loose x%d, %d of them its own stone" % [t, many, own])
			if own == 0:
				continue   # a cave's rock the stair cut through: that may fall
			n += many
			bad += " #%d depth %d: %s x%d" % [t, int(p.depth), Vector3i(g[0], g[1], g[2]) - (r.origin as Vector3i) - Vector3i(0, top, 0), many]
		root.remove_child(w)
		w.free()
	_ok("%d stairs and huts in the generated ground: nothing hangs loose (%d bricks%s)" % [done, n, bad.left(700)],
			done == MOUTHS and n == 0)
