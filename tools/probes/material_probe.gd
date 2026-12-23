extends SceneTree

## What materials do beyond their look: how hard they are to break, what they
## sound like and what a hit leaves.
##
##     godot --headless --path . --script tools/probes/material_probe.gd

var _pass := 0
var _fail := 0


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _mat(name: String) -> int:
	for m in BrickWorld.get_material_count():
		if BrickWorld.get_material_name(m) == name:
			return m
	return -1


var _fx: MaterialFx
var _wall := Vector3.ZERO


func _initialize() -> void:
	print("material probe")
	_toughness()
	_damage()
	_see_through()
	_sounds_and_marks()
	_where()
	await process_frame
	_debris_cap()
	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _toughness() -> void:
	print("\ntoughness")
	var pla := BrickWorld.get_material_toughness(0)
	var metal := BrickWorld.get_material_toughness(_mat("Metal"))
	_ok("PLA is the unit", is_equal_approx(pla, 1.0))
	var strongest := true
	for m in BrickWorld.get_material_count():
		if m != _mat("Metal") and BrickWorld.get_material_toughness(m) >= metal:
			strongest = false
	_ok("metal is the toughest there is", strongest, "metal %.2f" % metal)
	_ok("stone and wood are tougher than PLA", BrickWorld.get_material_toughness(_mat("Stone")) > 1.0
			and BrickWorld.get_material_toughness(_mat("Wood")) > 1.0)


## A 1x1 brick of `material` alone in a chunk, and a blast at its centre or
## at the rim of the blast's reach.
func _hits_to_kill(material: int, at_rim: bool) -> int:
	var w := BrickWorld.new()
	var pal := BrickPalette.bake(w)
	var c := w.create_chunk(Vector3i.ZERO, Vector3i(8, 8, 8))
	var bid := w.place_block(c, Vector3i(3, 3, 3), pal["brick_1x1"], 0)
	w.set_block_material(c, bid, material)
	var centre := Vector3(3.5 * 0.35, 4.5 * 0.14, 3.5 * 0.35)
	var radius := 0.3
	# At the rim: the blast centred off to the side, the nearest cell just inside.
	var at := centre + Vector3(radius * 0.97, 0, 0) if at_rim else centre
	for n in range(1, 20):
		var killed: PackedInt32Array = w.apply_hit(c, at, radius)
		if killed.has(bid):
			return n
	return -1


func _damage() -> void:
	print("\na blast's damage, by material")
	var pla := _hits_to_kill(0, false)
	var pla_rim := _hits_to_kill(0, true)
	_ok("PLA dies to one hit, centre or rim -- as every block always did",
			pla == 1 and pla_rim == 1, "%d, %d" % [pla, pla_rim])
	var metal := _hits_to_kill(_mat("Metal"), false)
	var metal_rim := _hits_to_kill(_mat("Metal"), true)
	_ok("metal takes two at the centre", metal == 2, "%d" % metal)
	_ok("and four at the rim", metal_rim == 4, "%d" % metal_rim)
	var stone := _hits_to_kill(_mat("Stone"), false)
	_ok("stone is between: two at the centre", stone == 2, "%d" % stone)
	# A surviving block is hurt, not reset.
	var w := BrickWorld.new()
	var pal := BrickPalette.bake(w)
	var c := w.create_chunk(Vector3i.ZERO, Vector3i(8, 8, 8))
	var bid := w.place_block(c, Vector3i(3, 3, 3), pal["brick_1x1"], 0)
	w.set_block_material(c, bid, _mat("Metal"))
	w.apply_hit(c, Vector3(3.5 * 0.35, 4.5 * 0.14, 3.5 * 0.35), 0.3)
	var hp := w.get_block_hp(c, bid)
	_ok("a metal brick that survives is left with less", hp > 0 and hp < 255, "hp %d" % hp)
	# What a loose piece's blast asks before it says nothing happened
	# (IslandManager.damage): a hurt nobody logged is a brick a replay keeps.
	_ok("and the hit says it hurt one", w.get_last_hit_hurt() == 1, "%d" % w.get_last_hit_hurt())
	# Bullets wear (chip_hit) rather than blast: metal wears four times slower.
	var pistol := StructuralDamage.chip_hp(WeaponClass.builtin(&"pistol"))
	var chips := {}
	for m in [0, _mat("Metal")]:
		var cw := BrickWorld.new()
		var cp := BrickPalette.bake(cw)
		var cc := cw.create_chunk(Vector3i.ZERO, Vector3i(8, 8, 8))
		var cb := cw.place_block(cc, Vector3i(3, 3, 3), cp["brick_1x1"], 0)
		cw.set_block_material(cc, cb, m)
		for n in range(1, 40):
			if cw.chip_hit(cc, Vector3(3.5 * 0.35, 4.5 * 0.14, 3.5 * 0.35), 0.0, pistol).has(cb):
				chips[m] = n
				break
	_ok("a pistol breaks PLA in three, as StructuralDamage says", int(chips.get(0, -1)) == 3,
			"%d" % int(chips.get(0, -1)))
	# Four times as tough, four times the hits, from what the pistol wears now
	# (91 hp a hit since the time-to-kill rebalance of 2026-10-12: twelve; it was
	# 85, and thirteen). One over at most: the wear is a whole number of hp.
	var metal_hits := int(chips.get(_mat("Metal"), -1))
	var metal_due := ceili(StructuralDamage.BRICK_HP
			* BrickWorld.get_material_toughness(_mat("Metal")) / pistol)
	_ok("and metal in four times the wear", metal_hits == metal_due or metal_hits == metal_due + 1,
			"%d hits, %d due at %d hp a hit" % [metal_hits, metal_due, pistol])
	# The same hits, replayed, land the same.
	_ok("and the same hits decide the same thing again",
			_hits_to_kill(_mat("Metal"), true) == metal_rim)


## Faces drawn for two 1x1 bricks stacked, of these materials, bottom first.
func _stack_faces(lower: int, upper: int) -> int:
	var w := BrickWorld.new()
	var pal := BrickPalette.bake(w)
	var c := w.create_chunk(Vector3i.ZERO, Vector3i(4, 8, 4))
	var a := w.place_block(c, Vector3i(1, 0, 1), pal["brick_1x1"], 0)
	var b := w.place_block(c, Vector3i(1, 3, 1), pal["brick_1x1"], 0)
	w.set_block_material(c, a, lower)
	w.set_block_material(c, b, upper)
	w.build_chunk_mesh(c)
	return int(w.get_mesh_stats(c).faces_emitted)


func _see_through() -> void:
	print("\nsee-through PETG")
	var petg := _mat("PETG")
	var only := true
	for m in BrickWorld.get_material_count():
		if BrickWorld.is_material_translucent(m) != (m == petg):
			only = false
	_ok("PETG is see-through, and nothing else is", only)
	var solid := _stack_faces(0, 0)
	_ok("an opaque top under PETG is kept -- it is what shows through",
			_stack_faces(0, petg) == solid + 1, "%d vs %d" % [_stack_faces(0, petg), solid])
	_ok("PETG on PETG still hides the face between, one pane",
			_stack_faces(petg, petg) == solid)
	_ok("and so is an opaque brick's underside, seen up through PETG",
			_stack_faces(petg, 0) == solid + 1, "%d" % _stack_faces(petg, 0))
	var mat := BrickMaterials.add_glass(ShaderMaterial.new())
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/brick.gdshader")
	BrickMaterials.add_glass(sm)
	_ok("the brick material gets its glass pass", sm.next_pass != null
			and (sm.next_pass as ShaderMaterial).shader.resource_path.ends_with("brick_glass.gdshader")
			and bool(sm.get_shader_parameter("glass_pass")))
	_ok("and a material with no shader is left alone", mat.next_pass == null)


func _sounds_and_marks() -> void:
	print("\nsounds and marks, by family")
	var lengths := {}
	for fam in ["plastic", "soft", "wood", "metal", "stone"]:
		var step := BrickMaterials.step_sound(fam)
		var hit := BrickMaterials.hit_sound(fam)
		lengths[fam] = hit.data.size()
		_ok("%s: a step and a hit" % fam, step.data.size() > 0 and hit.data.size() > step.data.size())
		var tex := BrickMaterials.hole_texture(fam)
		_ok("%s: a mark" % fam, tex != null and tex.get_width() == 64)
	_ok("metal rings longest", lengths.metal > lengths.plastic and lengths.metal > lengths.stone)
	_ok("the families are filed: metal, wood, stone, TPU soft, PLA plastic",
			BrickMaterials.family(_mat("Metal")) == "metal" and BrickMaterials.family(_mat("Wood")) == "wood"
			and BrickMaterials.family(_mat("Stone")) == "stone" and BrickMaterials.family(_mat("TPU")) == "soft"
			and BrickMaterials.family(0) == "plastic")
	var plastic := BrickMaterials.hole_texture("plastic").get_image()
	var metal := BrickMaterials.hole_texture("metal").get_image()
	_ok("a plastic hole and a metal dent are different marks",
			plastic.get_pixel(32, 20) != metal.get_pixel(32, 20))


func _where() -> void:
	print("\nwhat is under a point, in a city")
	var w := BrickWorld.new()
	var reg := BuildingRegistry.new(w, TowerRecipe.bake_palette(w))
	var r := BuildRecipe.load_from("res://content/base/builds/kiosk.json")   # cedar walls, steel roof
	var id := reg.register_build(r, Transform3D())
	var fx := MaterialFx.new()
	root.add_child(fx)
	fx.setup(w, reg)
	var box := CityPlacer.box_of(reg.get_building(id))
	var roof := Vector3(box.get_center().x, box.end.y - 0.07, box.get_center().z)
	_ok("on its cheap tier, the roof is metal (read from the recipe)",
			fx.material_at(roof) == _mat("Metal"), "%d" % fx.material_at(roof))
	_ok("and a step on it sounds like metal", fx.step_at(roof + Vector3(0, 0.07, 0)) == "metal")
	reg.materialise(id)
	var wall := Vector3(box.position.x + 0.1, 0.8, box.get_center().z)
	_ok("with real bricks, the wall is wood", fx.material_at(wall) == _mat("Wood"),
			"%d" % fx.material_at(wall))
	_ok("nowhere near a building is nothing", fx.material_at(Vector3(500, 1, 500)) == -1)
	_ok("a hit on the wall leaves a mark", fx.impact_at(wall + Vector3(-0.1, 0, 0), Vector3.LEFT)
			and fx._marks.size() == 1)
	_fx = fx
	_wall = wall


## What flies off is capped (PerfCaps.md 2.6): a long burst of fire into the
## wall keeps at most MAX_DEBRIS bursts, and they share their mesh. Once the fx
## is in the tree (a burst is made only there).
func _debris_cap() -> void:
	print("\nwhat flies off a hit")
	var fx := _fx
	var wall := _wall
	for i in MaterialFx.MAX_DEBRIS + 20:
		fx.impact_at(wall + Vector3(-0.1, 0, 0), Vector3.LEFT)
	var live := 0
	for p in fx._bursts:
		if is_instance_valid(p) and not p.is_queued_for_deletion():
			live += 1
	_ok("a long burst of hits keeps at most MAX_DEBRIS debris bursts",
			live > 0 and live <= MaterialFx.MAX_DEBRIS, "%d live" % live)
	_ok("and they share one mesh", fx._debris_meshes.size() == 1,
			"%d meshes" % fx._debris_meshes.size())
