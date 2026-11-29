extends SceneTree

## Writes the defense scene's brick builds (Docs/Defense.md 6) to
## res://content/base/builds/defense/<id>.json, from DefenseBuilds.
##
##     godot --headless --path . --script res://tools/make/make_defense_builds.gd
##
## Each is checked before it is written: every brick has to go in (none
## overlapping), and the whole build has to stand in one piece, grounded.

const OUT := "res://content/base/builds/defense/"


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	var world := BrickWorld.new()
	var palette := TowerRecipe.bake_palette(world)
	var fail := 0
	for id in DefenseBuilds.IDS:
		var r := DefenseBuilds.make(id)
		var chunk := world.create_chunk(Vector3i.ZERO, r.chunk_dims())
		var placed := r.build(world, chunk, palette)
		var loose: Array = world.find_detached_groups(chunk)
		var ok := placed == r.size() and loose.is_empty()
		print("%s %s: %d of %d bricks, %d loose group(s), %s" % ["ok  " if ok else "FAIL",
				id, placed, r.size(), loose.size(), r.chunk_dims()])
		if not ok:
			fail += 1
			continue
		var err := r.save_to(OUT + "%s.json" % id)
		if err != OK:
			print("FAIL could not write %s: %s" % [id, error_string(err)])
			fail += 1
	quit(1 if fail > 0 else 0)
