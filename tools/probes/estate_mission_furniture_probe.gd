extends SceneTree

## The relic mission's possessable furniture (EstateFurniture, Docs/HauntRun.md
## 12.6): each build is real, whole, one piece, and shipped.
##
##     godot --headless --path . --script res://tools/probes/estate_mission_furniture_probe.gd
##     ... -- --write     (re)writes content/estate/builds/furniture/<id>.json from the code
##
## What each check is for:
##   lays whole    every brick of the build goes into a chunk (an overlap or an
##                 unknown part would be refused and the piece would be short).
##   one piece     the build is one connected island: a ghost wears it as one
##                 object, and rubble falls from it brick by brick, not in a
##                 lump that was never attached.
##   wearable      WornBuild.prop_for makes a prop of it: object health from its
##                 bricks, the weight the mission gives it.
##   shipped       the pack's JSON is the code's build, and HauntFurniture.recipe
##                 reads it (the workshop edits the JSON; a mod overrides it).

const OUT := "res://content/estate/builds/furniture/"

var _pass := 0
var _fail := 0


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _init() -> void:
	var write := "--write" in OS.get_cmdline_user_args()
	print("[estate-furniture] %d builds%s" % [EstateFurniture.IDS.size(), "  (writing)" if write else ""])
	if write:
		DirAccess.make_dir_recursive_absolute(OUT)
	var bricks := DefenseBricks.new()
	var world := bricks.world
	for id in EstateFurniture.IDS:
		var r := EstateFurniture.make(id)
		if write:
			r.save_to(OUT + "%s.json" % id)
		var chunk := world.create_chunk(Vector3i(0, 0, 0), r.chunk_dims())
		r.build(world, chunk, bricks.palette)
		var laid := world.get_alive_block_count(chunk)
		var parts: Array = world.get_components(chunk)
		_ok("%s: %d bricks laid of %d, %d piece(s)" % [id, laid, r.size(), parts.size()],
				r.size() >= 6 and laid == r.size() and parts.size() == 1)
		world.release_chunk(chunk)
		var made := WornBuild.prop_for(bricks, id, 1)
		var w: WornBuild = made.get("worn")
		var p: PossessablePropData = made.get("prop")
		var ok_prop := w != null and p != null and p.object_hp >= HauntFurniture.MIN_HP \
				and int(p.weight) == int(EstateFurniture.WEIGHT[id])
		_ok("%s: wearable (object %d hp, weight %d, %.2f m tall)" % [id,
				roundi(p.object_hp) if p else -1, int(p.weight) if p else -1,
				w.half_height * 2.0 if w else -1.0], ok_prop)
		if w != null:
			if world.is_chunk_alive(w.chunk):
				world.release_chunk(w.chunk)
			w.free()
		var path := OUT + "%s.json" % id
		var shipped := FileAccess.file_exists(path)
		var same := shipped and JSON.stringify(BuildRecipe.load_from(path).to_dict()) == JSON.stringify(
				BuildRecipe.from_dict(JSON.parse_string(JSON.stringify(r.to_dict()))).to_dict())
		var read := HauntFurniture.recipe(id)
		_ok("%s: shipped as JSON, the code's build, read by HauntFurniture" % id,
				same and read != null and read.size() == r.size(),
				"missing: run with -- --write" if not shipped else "differs from the code: -- --write")
	bricks.free()
	print("[estate-furniture] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
