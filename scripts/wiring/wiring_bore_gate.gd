extends RefCounted
## -- --gate=wiring, stage 5b the placer and the breaker (Docs/MineWiring.md
## 39), in the real mine world with real ground and placed bricks. Run after
## the turntable and winch, or alone with `-- --gate=wiring --bore`.
##
## What each check is for:
##   lay       RMB with a placer lays one facing away from the camera (+z).
##   seal      the placer loaded with stone, a lever at its side: on, a real
##             placed 1x1 brick of stone in front (BrickTerrain.placed_rect),
##             3 of the stack used -- the wall that seals a way.
##   reopen    a breaker across that stud facing back at it: on, the placed
##             brick gone (all of it); the placer off and on again lays it
##             once more.
##   ground    a breaker facing a wall of the world's own stone (not placed):
##             on, the brick the pickaxe would take is gone (find_brick_cell
##             + clear_runs); in survival it drops as one pickup.
##   ride      a breaker of reach 2 on a placed brick in front of a piston,
##             rock two courses tall ahead: the piston alone stalls; the
##             breaker on clears both courses; the piston out -- the brick
##             and the breaker step into the hole.
##   picture   user://dev/wiring_bore.png.

var g = null   # the wiring gate: check, _hold, _picture, _lay_brick, _is_brick, _settle, w
var w: Node = null


func run(gate) -> void:
	g = gate
	w = gate.w
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	w.set_on_foot(false)
	await w._frames(10)
	var eye: Vector3 = w._eye()
	# A dry stone plateau 8 courses up (the --turns patch's recipe), beyond the
	# turntable's patch.
	var x0 := floori(eye.x / stud) + 26
	var z0 := floori(eye.z / stud) + 30
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var ground := floori(float(s0 + 1) / 3.0) * 3 - 1
	var top := ground + 24
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 2, top + 1, z0 - 2), Vector3i(x0 + 13, top + 60, z0 + 13), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 2, ground - 15, z0 - 2), Vector3i(x0 + 13, top, z0 + 13), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	var c0 := floori((top + 1) / 3.0)
	for x in range(x0 - 2, x0 + 14):
		for z in range(z0 - 2, z0 + 14):
			for cy in range(c0, c0 + 8):
				BrickFluid.remove(Vector3i(x, cy, z), -1)
	await w._frames(30)
	wr.clear()   # nothing of the sections before stands on this patch
	await w._frames(2)
	var y := top + 1
	# --- a placer laid with the builder, facing away from the camera (+z)
	var pc := Vector3i(x0 + 3, y, z0 + 4)
	w._fly_to(Vector3((pc.x + 0.5) * stud, y * plate + 1.0, (pc.z - 4.0) * stud), Vector3(0, 0, 1))
	w.walker.pitch = -0.5
	await w._frames(6)
	g._hold(&"placer")
	w.builder.target = {"cell": Vector3i(pc.x, top, pc.z), "normal": Vector3i.UP}
	var laid: bool = w.builder.place_target()
	g.check("lay: RMB with a placer lays one facing away (+z) (%s)" % laid, laid and wr.devices.has(pc)
			and int(wr.devices[pc].facing) == 2)
	if not wr.devices.has(pc):
		return
	var pd: Dictionary = wr.devices[pc]
	pd.slots[0] = ItemStack.make(&"stone", 9)
	var plever := Vector3i(pc.x - 1, y, pc.z)
	var front := Vector3i(pc.x, y, pc.z + 1)
	# The breaker across the stud in front, facing back at it (-z).
	var bc := Vector3i(pc.x, y, pc.z + 2)
	var blever := Vector3i(bc.x + 1, y, bc.z)
	var ok_p: bool = wr.place_device(plever, &"lever") and wr.place_device(bc, &"breaker", false, false, 3) \
			and wr.place_device(blever, &"lever")
	await w._frames(20)
	g.check("seal: a placer and a breaker facing one stud, levers at their sides (%s)" % ok_p, ok_p)
	wr.use_device(plever)
	await g._settle()
	var mat := WiringBore.block_material(&"stone")
	g.check("seal: the placer on -- a real placed 1x1 brick of stone in front, 3 used (%s; %s)"
			% [pd.get("last", ""), wr.readout({"device": pc})], g._is_brick(front, 1, 1)
			and BrickTerrain.solid_at(front.x, front.y + 1, front.z) == mat and pd.slots[0] != null and pd.slots[0].count == 6)
	await g._picture(Vector3((front.x + 0.5) * stud, y * plate + 0.3, (front.z + 0.5) * stud), Vector3(-1.8, 1.4, -0.6), "wiring_bore.png")
	wr.use_device(blever)
	await g._settle()
	g.check("reopen: the breaker on -- the placed brick gone (%s)" % wr.devices[bc].get("last", ""),
			BrickTerrain.solid_at(front.x, front.y, front.z) == 0 and BrickTerrain.solid_at(front.x, front.y + 2, front.z) == 0)
	wr.use_device(plever)
	await g._settle()
	wr.use_device(plever)
	await g._settle()
	g.check("reopen: the placer off and on -- laid again (%s)" % pd.get("last", ""), g._is_brick(front, 1, 1)
			and pd.slots[0] != null and pd.slots[0].count == 3)
	# --- the world's own ground: a wall of generated stone (not placed).
	var gc := Vector3i(x0 + 8, y, z0 + 4)
	var glever := Vector3i(gc.x - 1, y, gc.z)
	var wall := Vector3i(gc.x, y, gc.z + 1)
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(wall.x - 1, y, wall.z), Vector3i(wall.x + 1, y + 5, wall.z), BrickTerrain.MAT_STONE, false))
	await w._frames(6)
	var ok_g: bool = wr.place_device(gc, &"breaker", false, false, 2) and wr.place_device(glever, &"lever")
	await w._frames(20)
	var was_surv: bool = w.survival
	w.survival = true
	var drops0: int = w.drops.count() if w.drops != null else 0
	wr.use_device(glever)
	await g._settle()
	var drops1: int = w.drops.count() if w.drops != null else 0
	w.survival = was_surv
	g.check("ground: the breaker on -- the pickaxe's brick of the world's stone gone (%s; %s)"
			% [ok_g, wr.devices[gc].get("last", "") if wr.devices.has(gc) else "gone"],
			ok_g and BrickTerrain.solid_at(wall.x, y + 1, wall.z) == 0)
	g.check("ground: in survival it drops as a pickup (%d -> %d)" % [drops0, drops1], drops1 == drops0 + 1)
	await _ride(x0, z0, y)


## A breaker of reach 2 riding a piston's brick into the hole it cut.
func _ride(x0: int, z0: int, y: int) -> void:
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var pis := Vector3i(x0 + 3, y, z0 + 9)
	var plever := Vector3i(pis.x - 1, y, pis.z)
	var bx := Vector3i(pis.x, y, pis.z + 1)
	var dark := BrickTerrain.MAT_DARK_STONE
	g._lay_brick(bx, 1, 1, dark)
	var rock := Vector3i(pis.x, y, pis.z + 2)
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(rock.x - 1, y, rock.z), Vector3i(rock.x + 1, y + 5, rock.z + 1), BrickTerrain.MAT_STONE, false))
	# A stone post beside the brick for the breaker's lever.
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(bx.x + 1, y, bx.z), Vector3i(bx.x + 1, y + 2, bx.z), BrickTerrain.MAT_STONE, false))
	await w._frames(10)
	var br := Vector3i(bx.x, y + 3, bx.z)
	var blever := Vector3i(bx.x + 1, y + 3, bx.z)
	var ok_r: bool = wr.place_device(pis, &"piston", false, false, 2) and wr.place_device(plever, &"lever") \
			and wr.place_device(br, &"breaker", false, false, 2, 1) and wr.place_device(blever, &"lever")
	await w._frames(20)
	g.check("ride: a piston, a brick in front, a breaker of reach 2 on it, rock ahead (%s)" % ok_r, ok_r)
	wr.use_device(plever)
	await g._settle()
	g.check("ride: the piston alone stalls on the rock", g._is_brick(bx, 1, 1) and wr.devices.has(br))
	wr.use_device(plever)
	await g._settle()
	wr.use_device(blever)
	await g._settle()
	g.check("ride: the breaker on -- both courses ahead cleared (%s)" % wr.devices[br].get("last", ""),
			BrickTerrain.solid_at(rock.x, y + 1, rock.z) == 0 and BrickTerrain.solid_at(rock.x, y + 4, rock.z) == 0)
	wr.use_device(plever)
	await g._settle()
	var to := br + Vector3i(0, 0, 1)
	g.check("ride: the piston out -- the brick and the breaker stepped into the hole",
			g._is_brick(rock, 1, 1) and wr.devices.has(to) and wr.devices[to].item == &"breaker")
	await g._picture(Vector3((rock.x + 0.5) * stud, y * plate + 0.5, (rock.z + 0.5) * stud), Vector3(-2.2, 1.6, -1.2), "wiring_bore_ride.png")
