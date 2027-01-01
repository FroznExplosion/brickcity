extends Node3D

## The ITEMS HANDS in the mine world (Docs/Inventory.md 1-2, Docs/MineWorld.md
## 8): break and place blocks, pour and scoop, Minecraft's way, in brick --
## with whatever the inventory puts in the hand.
##
##   (the selected slot is in the hands: a gun fires, anything else builds)
##   Every control is an ACTION (Docs/Controller.md), bound to a key or mouse
##   button and an Xbox button and changeable in Options > Controls; the
##   defaults are named here (pad in brackets):
##   LMB [RT] break the block looked at (held: keeps breaking); a bucket
##            scoops, a test fluid takes the fluid looked at
##   RMB [LT] use the item in hand: place its block on the face looked at
##            (held: repeats), pour a fluid
##   MMB [D-pad right] pick the block looked at into the hand
##   farming (Docs/MineFarming.md, MineFarming): a hoe's RMB tills soil, a
##            seed's RMB plants on tilled soil, RMB on a ripe crop harvests,
##            LMB on a crop harvests or pulls it. Hold RMB with a hoe, seeds,
##            a scythe or a watering can and let go elsewhere: the whole
##            rectangle between (MineFarming.area). A scythe's click: 3 x 3.
##            LMB with a watering can on water fills it.
##   1-9, wheel [LB/RB tap]   a slot of the active hotbar
##   X [Y]    tap: the other hotbar; held: the other off-hand slot
##   C [LB held] the off-hand up or down: up, RMB uses the off-hand item (lays
##            its block, fires its pistol) instead of the main hand's
##   B [RB held] the quick slot out as the main hand; B, X, the wheel: away
##            (Docs/Inventory.md round four)
##   Z [D-pad up] block shape; R [X] turn it; V [D-pad left] its colour
##   G [D-pad down] throw a grenade
##   E, Tab [View] the inventory screen (host.toggle_inventory; InventoryScreen)
##
## The guns are the arsenal's and stay there: with the items in hand the gun
## neither fires nor aims (PlayerController.hold_fire) and is put away, and
## the slot keys, the wheel and X do not reach the arsenal or the fly speed.
## `inv` (Inventory) is the player's items; this node is their hands and HUD.
##
## A block is BrickTerrain's own edit: `fill_box` writes plate cells, the
## streamer rebakes the tiles behind the old ones (`host.terrain_edited`), so
## a placed block is ground like any other -- packed into pieces, studded,
## collided with, broken again by a shot. Blocks sit on a lattice of their
## size, so placed ones line up.
##
## Fluids (Docs/MineWater.md 10), each an item:
##   bucket: holds 9 tiles (3 bricks), kept in its stack (`data.tiles`). LMB
##      on still water scoops a brick (3 tiles); LMB on a source (all sea
##      water is) fills it to 9 and the source stays. RMB pours a brick of
##      still water.
##   source bucket: LMB scoops one source brick, water or lava
##      (`data.fluid`); RMB puts it down, a spring.
##   water source, water brick, lava source (creative): RMB pours one in
##      every stud of the block, LMB takes the fluid looked at.
## Blocks placed into water delete it (13.4): the builder's aim passes
## through water. Not where they would float: a block in water must stand
## on ground or hang under it (floats_on_water, R3).
##
## Creative (`inv.creative`, the default): nothing is used up and breaking
## gives nothing. Survival: a block of n x n studs uses n*n of the stack
## (one item is a 1x1 stud brick), and breaking gives the broken material,
## a brick for every 3 plates.
##
## Preloaded by path, not named (see terrain_scene.gd).

const REACH := 6.0
const REPEAT := 0.22
## The SHAPES a material is laid in (Docs/Inventory.md 11): name, studs
## across (x), studs deep (z), plates tall. Z cycles them, R turns a long one,
## V the material's colour. A shape sits on a lattice of its own size, so
## laid ones line up; it costs the plate cells it fills.
const SHAPES := [
	["2x2 brick", 2, 2, 3], ["1x1 brick", 1, 1, 3], ["4x4 brick", 4, 4, 3], ["1x2 brick", 1, 2, 3],
	["2x4 brick", 2, 4, 3], ["1x1 plate", 1, 1, 1], ["2x2 plate", 2, 2, 1], ["2x4 plate", 2, 4, 1]]
const BAR_KEYS := [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9]

var host: Node = null
var active := false
## The shape (SHAPES index; the name is older than the shapes).
var size_i := 0
## A long shape turned a quarter (R).
var turned := false
## Each material's chosen colour (material id -> index into its colours, V).
var _colour := {}
var inv := Inventory.new()
## A piece's brick looked at, nearer than the ground: [piece, point inside
## it], or empty.
var piece_target: Array = []
## The ray's answer this frame (BrickTerrain.ray_cell), or empty.
var target := {}
var placed := 0
var broken := 0
## The last blocks placed and broken (block coordinates), for the gate.
var log_blocks: Array[String] = []

var _outline: MeshInstance3D
var _hud: HotbarHud
var _hold_break := 0.0
## A pickaxe's breaks being found on a worker: [task, holder, material].
## Which whole bricks a break takes packs the tile (~10 ms); the main thread
## only clears them (BrickTerrain.find_brick / find_bricks, clear_runs).
var _pick_jobs: Array = []
const MAX_PICK_JOBS := 2
var _hold_place := 0.0
## RMB held down: place_target is repeating (a lever is turned once a press).
var rmb_repeat := false
## Whether the hints show the pad's buttons (InputDefaults.pad_last when drawn).
var _pad_shown := false
## The tap-or-hold actions held now: action -> [down ms, hold done].
var _hold_down := {}
## Each action's held state from its events (_edge), and whether the pad holds it.
var _down := {}
var _from_pad := {}
## RMB held with a block in the off-hand, up: repeating like the main hand's.
var _hold_off := 0.0
## A gate that tests the keys the player's way (--gate=inventory) turns this on.
var gate_keys := false
## A farm tool's RMB drag (Docs/MineFarming.md stage 3): the plate cell it
## began on, or empty when none is held.
var farm_from := {}
const FARM_DRAG := ["hoe", "seed", "scythe", "can", "fertiliser"]
## Trees are looked at (Docs/Inventory.md 13); a gate aiming at the ground
## beside one turns it off.
var aim_trees := true


func setup(p_host: Node, hud_layer: CanvasLayer) -> void:
	host = p_host
	inv.seed_default()
	_outline = MeshInstance3D.new()
	_outline.name = "Target"
	_outline.mesh = _box_lines()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.05, 0.05, 0.05)
	m.no_depth_test = false
	_outline.material_override = m
	_outline.visible = false
	_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_outline)
	_hud = HotbarHud.new()
	_hud.name = "Hotbars"
	hud_layer.add_child(_hud)
	_hud.visible = false
	set_inventory(inv)


## Hand the hands another inventory (a world loaded its own).
func set_inventory(p_inv: Inventory) -> void:
	if inv != null and inv.changed.is_connected(_refresh_bar):
		inv.changed.disconnect(_refresh_bar)
	inv = p_inv
	inv.changed.connect(_refresh_bar)
	_hud.bind(inv)
	_refresh_bar()


## The shape's size: studs across, plates tall, studs deep.
func dims() -> Vector3i:
	var s: Array = SHAPES[size_i]
	return Vector3i(int(s[2]) if turned else int(s[1]), int(s[3]), int(s[1]) if turned else int(s[2]))


func block_studs() -> int:
	return dims().x


## The terrain colour the material in hand lays (its chosen one).
func lay_material(d: Dictionary) -> int:
	var cols: PackedInt32Array = d.get("colours", PackedInt32Array())
	if cols.is_empty():
		return int(d.get("material", 0))
	return cols[posmod(int(_colour.get(d.id, 0)), cols.size())]


## What the hand holds, and its catalog entry ({} for an empty hand).
func hand() -> ItemStack:
	return inv.hand()


func hand_def() -> Dictionary:
	var h := inv.hand()
	return ItemCatalog.get_def(h.id) if h != null else {}


func hand_kind() -> String:
	return str(hand_def().get("kind", ""))


## Put the item `id` in the hand (a gate's way of pressing its slot key).
func select(id: StringName) -> bool:
	return inv.select_item(id)


## The bucket in hand's water, tiles (0 when the hand holds no bucket).
func bucket_tiles() -> int:
	var h := inv.hand()
	return int(h.data.get("tiles", 0)) if h != null and hand_kind() == "bucket" else 0


## The hand holds a block, tool or item (true) or a gun (false): MineHands
## says which (Docs/Inventory.md 10). The hotbars show either way.
func set_active(on: bool) -> void:
	active = on
	_hud.visible = true
	if not on:
		_outline.visible = false
		target = {}
	var player: PlayerController = host.player
	if player != null:
		player.hold_fire = on
	_refresh_bar()


## The arm swings (PlayerView.swing): a break, a block laid, a thing used.
func _swing() -> void:
	var view: PlayerView = host.view
	if view != null:
		view.swing()


# ---------------------------------------------------------------------------
# Both hands and the quick slot (Docs/Inventory.md round four)

## The off-hand is up with a block, device or chest in it (not a gun or a
## shield: those are MineHands').
func offhand_builds() -> bool:
	var o := inv.offhand()
	return o != null and not ItemCatalog.kind(o.id) in ["gun", "shield"]


## Run `f` with the off-hand as the hand (`Inventory.using_off`): place_target
## and the rest take from, and use up, the off-hand's stack. What f returned.
func with_offhand(f: Callable) -> Variant:
	inv.using_off = true
	var r = f.call()
	inv.using_off = false
	_refresh_bar()
	return r


## The bar key's tap (X, pad Y): the quick slot away if it is out, else the
## other hotbar.
func bar_tap() -> void:
	if not inv.put_away_quick():
		inv.toggle_hotbar()


## The wheel or a bumper's tap: the quick slot away if it is out (the
## toolbar slot it left comes back), else the slot before/after.
func step_slot(step: int) -> void:
	if not inv.put_away_quick():
		inv.scroll(step)


## A tap-or-hold action held past Inventory.HOLD_MS: its hold action, once
## (InputDefaults.HOLD_ACTIONS): LB / the wheel's back -- the off-hand up or
## down; RB -- the quick slot; Y / X -- the other off-hand slot.
func _holds() -> void:
	var now := Time.get_ticks_msec()
	for a in _hold_down:
		var d: Array = _hold_down[a]
		if d[1] or now - int(d[0]) < Inventory.HOLD_MS:
			continue
		d[1] = true
		match InputDefaults.HOLD_ACTIONS[a]:
			&"offhand_up": inv.toggle_offhand_up()
			&"quick_slot": inv.toggle_quick()
			&"offhand_slot": inv.toggle_offhand()


# ---------------------------------------------------------------------------
# Input: first, before the arsenal, the camera and the walker see it.

func _input(event: InputEvent) -> void:
	if host == null or host.get("_menu") != null or host.inventory_open():
		return
	# A gate drives the hands itself; it may send the keys it tests (gate_keys).
	if host.get("_gate") and not gate_keys:
		return
	if event.is_echo():
		return
	# Actions, not keys (Docs/Controller.md): each bound to a key or mouse
	# button and an Xbox button, all of them changeable in Controls. A mouse
	# event before the mouse is taken is the camera's (the click that takes it).
	var is_mouse := event is InputEventMouseButton
	if is_mouse and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and not PlayerCamera.hands_off:
		return
	if is_mouse and (event as InputEventMouseButton).shift_pressed \
			and (event as InputEventMouseButton).button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		return            # Shift + wheel: the flight's speed
	# Tap or hold (round four): a tap on release, a hold its hold action.
	for a in InputDefaults.HOLD_ACTIONS:
		var e := _edge(event, a)
		if e == 0:
			continue
		if e > 0:
			_hold_down[a] = [Time.get_ticks_msec(), false]
		else:
			var d = _hold_down.get(a)
			_hold_down.erase(a)
			if d != null and not d[1]:
				_tap(a)
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed:
		var k := (event as InputEventKey).keycode
		if BAR_KEYS.has(k):
			inv.select_slot(BAR_KEYS.find(k))
			get_viewport().set_input_as_handled()
			return
		if k == KEY_TAB:
			host.toggle_inventory()      # Tab too, as before (items is E / View)
			get_viewport().set_input_as_handled()
			return
	if _edge(event, &"offhand_up") > 0:
		inv.toggle_offhand_up()
	elif _edge(event, &"quick_slot") > 0:
		inv.toggle_quick()
	elif _edge(event, &"grenade") > 0:
		host.throw_grenade()             # whatever is in the hand (Docs/Inventory.md 10)
	elif _edge(event, &"items") > 0:
		host.toggle_inventory()
	elif _edge(event, &"shape_next") > 0:
		size_i = (size_i + 1) % SHAPES.size()
		_refresh_bar()
	elif active and hand_kind() == "block" and _edge(event, &"shape_turn") > 0:
		turned = not turned              # with a gun it is the gun's reload
		_refresh_bar()
	elif active and hand_kind() == "block" and _edge(event, &"colour_next") > 0:
		var d := hand_def()
		_colour[d.id] = int(_colour.get(d.id, 0)) + 1
		_refresh_bar()
	elif active and _edge(event, &"pick_block") > 0:
		pick_target()
	elif _hands_event(event):
		pass
	else:
		return
	get_viewport().set_input_as_handled()


## `fire` (the main hand: break) and `aim` (place, the off-hand). True if
## the event was theirs and used.
func _hands_event(event: InputEvent) -> bool:
	var f := _edge(event, &"fire")
	var p := _edge(event, &"aim")
	if p < 0 and not farm_from.is_empty():
		farm_drag_end()
		return true
	if f <= 0 and p <= 0:
		return false
	# The off-hand up with something in it: the left trigger / RMB is its
	# (round four). A gun there fires from MineHands; anything else is laid
	# from the off-hand here.
	if p > 0 and inv.offhand() != null:
		if offhand_builds():
			with_offhand(func() -> void:
				update_target()
				if place_target() and host.hands != null:
					host.hands.off_swing())
			_hold_off = REPEAT * 1.5
			return true
		return false
	if not active:
		return false                     # a gun: the triggers are the gun's
	if f > 0 and hand_kind() == "grenade":
		host.throw_grenade()
		return true
	if f > 0:
		_swing()
		break_target()
		_hold_break = _break_repeat() * 1.5
		return true
	if FARM_DRAG.has(hand_kind()) and host.farming != null:
		_swing()
		farm_drag_begin()
	else:
		if place_target():
			_swing()
		_hold_place = REPEAT * 1.5
	return true


## An action's press (+1) or let-go (-1) in `event`, else 0 -- once each:
## a trigger sends a stream of motion while held, a key its echoes.
## `_down[action]` is whether it is held, `_from_pad` whether by the pad.
func _edge(event: InputEvent, action: StringName) -> int:
	if not InputMap.has_action(action) or not event.is_action(action):
		return 0
	var now := event.is_action_pressed(action)
	var was := bool(_down.get(action, false))
	if now == was:
		return 0
	_down[action] = now
	_from_pad[action] = InputDefaults.is_pad(event)
	return 1 if now else -1


## Held now, and by a hand that counts: the pad always; a mouse button only
## with the mouse taken (else it is the click that takes it).
func held(action: StringName) -> bool:
	# The engine's live state too: a let-go while the inventory had the keys
	# never reached _edge.
	if not bool(_down.get(action, false)) or not Input.is_action_pressed(action):
		return false
	return bool(_from_pad.get(action, false)) or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			or PlayerCamera.hands_off


## A tap of a tap-or-hold action.
func _tap(action: StringName) -> void:
	match action:
		&"hotbar_prev": step_slot(-1)
		&"hotbar_next": step_slot(1)
		&"bar_swap": bar_tap()


func _process(delta: float) -> void:
	_land_picks()
	if host == null:
		return
	# The device changed (a key after the pad, or the pad after the keys):
	# the hints say the other's buttons.
	if InputDefaults.pad_last != _pad_shown:
		_pad_shown = InputDefaults.pad_last
		_refresh_bar()
		if host.has_method(&"refresh_hints"):
			host.refresh_hints()
	_holds()
	if offhand_builds():
		if not active:
			_frame_target()
		if held(&"aim") and not host.inventory_open():
			_hold_off -= delta
			if _hold_off <= 0.0:
				if with_offhand(place_target) and host.hands != null:
					host.hands.off_swing()
				_hold_off = REPEAT
	elif not active:
		_outline.visible = false
	if not active:
		if host.wiring != null:
			host.wiring.show_wrench(false, {})
		return
	_frame_target()
	if held(&"fire"):
		_hold_break -= delta
		if _hold_break <= 0.0:
			_swing()
			break_target()
			_hold_break = _break_repeat()
	if held(&"aim") and farm_from.is_empty() and inv.offhand() == null:
		_hold_place -= delta
		if _hold_place <= 0.0:
			if place_target():
				_swing()
			rmb_repeat = true
			_hold_place = REPEAT
	else:
		rmb_repeat = false
	# The wrench (Docs/MineWiring.md 14): cables through walls, the readout; a
	# wire or a part in the hand: the name of the part looked at (47).
	if host.wiring != null:
		var hk := hand_kind()
		host.wiring.show_wrench(hk == "wrench", target, hk == "wire" or hk == "device")


# ---------------------------------------------------------------------------
# The block looked at

## The frame's look: update_target only when the eye moved or turned, the
## field was edited, or TARGET_REFRESH_FRAMES went by (a piece falling into
## view, a device switched). Its five rays every frame were ~0.6 ms standing
## still (--gate=cpu, 2026-11-27). Breaking and placing call update_target.
const TARGET_REFRESH_FRAMES := 6
var _look_key: Array = []
var _look_age := 0


func _frame_target() -> void:
	var c: Camera3D = host._eye_camera()
	var key := [c.global_transform, BrickTerrain.get_edit_count(), farm_from.is_empty()]
	_look_age += 1
	if key == _look_key and _look_age < TARGET_REFRESH_FRAMES:
		return
	_look_key = key
	_look_age = 0
	update_target()


func update_target() -> void:
	var c: Camera3D = host._eye_camera()
	# The field is in the mine world's terrain frame (its origin shift).
	var from: Vector3 = host.to_local(c.global_position)
	var dir := -c.global_transform.basis.z
	target = BrickTerrain.ray_cell(from, dir, REACH)
	# A piece of fallen ground in front of the ground: its brick is the one
	# looked at (Docs/TerrainCollapse.md).
	piece_target = []
	if host.collapse != null:
		var gfrom := c.global_position
		var q := PhysicsRayQueryParameters3D.create(gfrom, gfrom + dir * REACH,
				Layers.DEBRIS | Layers.FALLING)
		var hit: Dictionary = host.get_world_3d().direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			var p: PlanetPieces.Piece = host.collapse.piece_of_body(hit.collider)
			var ground := INF if target.is_empty() else from.distance_to(target.position)
			if p != null and gfrom.distance_to(hit.position) < ground:
				# A stud's height in, past the studs' shapes: inside the brick.
				var inside: Vector3 = hit.position - (hit.normal as Vector3) * 0.1
				var xf = host.collapse.piece_brick_xform(p, inside)
				if xf != null:
					piece_target = [p, inside]
					target = {}
					_outline.visible = true
					_outline.global_transform = xf
					return
	# A chest nearer than the ground is what is looked at (MineChests).
	var ch: Dictionary = host.chests.ray(from, dir, REACH)
	if not ch.is_empty() and (target.is_empty() or float(ch.dist) < from.distance_to(target.position)):
		target = {"chest": ch.key, "position": ch.point}
		var box: AABB = host.chests.box_of(host.chests.chests[ch.key].block)
		_outline.visible = true
		_outline.global_transform = Transform3D(Basis.from_scale(box.size * 1.01),
				host.to_global(box.position - box.size * 0.005))
		return
	# A device (lever, lamp) nearer than the ground (Docs/MineWiring.md).
	if host.wiring != null:
		var dv: Dictionary = host.wiring.ray_device(from, dir, REACH)
		if not dv.is_empty() and (target.is_empty() or float(dv.dist) < from.distance_to(target.position)):
			var ground := target
			target = {"device": dv.cell, "position": dv.point}
			# A release brick is ground: the face looked at stays, so a block or
			# a device is laid on it like on any brick (Docs/MineWiring.md 19).
			var dd: Dictionary = host.wiring.devices[dv.cell]
			if WiringTraps.is_terrain(dd.item) and not bool(dd.on) and ground.has("cell"):
				target["cell"] = ground.cell
				target["normal"] = ground.normal
			# A block in the hand on a piston's or a turntable's TOP: laid on it,
			# as on a brick (Docs/MineWiring.md 37). Any other hand uses it.
			var dk := str(MineWiring.DEVICES[dd.item].kind)
			var tbox: AABB = host.wiring.device_box(dv.cell)
			if (dk == "piston" or dk == "turntable") and hand_kind() == "block" and (dv.point as Vector3).y >= tbox.end.y - 0.02:
				var pt: Vector3 = dv.point
				var stud := BrickWorld.get_stud_metres()
				var plate := BrickWorld.get_plate_metres()
				target["cell"] = Vector3i(floori(pt.x / stud), roundi(tbox.end.y / plate) - 1, floori(pt.z / stud))
				target["normal"] = Vector3i.UP
			var dbox: AABB = host.wiring.device_box(dv.cell)
			_outline.visible = true
			_outline.global_transform = Transform3D(Basis.from_scale(dbox.size * 1.02),
					host.to_global(dbox.position - dbox.size * 0.01))
			return
	# A minecart nearer than the ground (Docs/MineWiring.md 45).
	if host.wiring != null and not host.wiring.carts.is_empty():
		var ct: Dictionary = host.wiring.ray_cart(from, dir, REACH)
		if not ct.is_empty() and (target.is_empty() or float(ct.dist) < from.distance_to(target.position)):
			target = {"cart": ct.cart, "position": ct.point}
			_outline.visible = false
			return
	# A boat nearer than the ground (Docs/WorldDesigner.md 10).
	if host.get("boats") != null:
		var bt: Dictionary = host.boats.look(c.global_position, dir)
		if not bt.is_empty() and (target.is_empty() or float(bt.dist) < from.distance_to(target.position)):
			target = {"boat": bt.boat, "position": host.to_local(bt.point)}
			_outline.visible = false
			return
	# A tree nearer than the ground (Docs/Inventory.md 13): its trunk or its
	# canopy, outlined; LMB fells it.
	var tree_hit: Dictionary = host.tree_ray(from, dir, REACH) if aim_trees else {}
	if not tree_hit.is_empty() and (target.is_empty() or float(tree_hit.dist) < from.distance_to(target.position)):
		target = {"tree": tree_hit.cell, "position": tree_hit.point}
		var tbox: AABB = tree_hit.box
		_outline.visible = true
		_outline.global_transform = Transform3D(Basis.from_scale(tbox.size * 1.01),
				host.to_global(tbox.position - tbox.size * 0.005))
		return
	if target.is_empty():
		_outline.visible = false
		return
	if not farm_from.is_empty():
		_outline_area(farm_from.cell, target.cell)
		return
	# A cable tile on the top looked at: it is what LMB breaks (the ground's
	# target stays, so a block is still laid there).
	if host.wiring != null and Vector3i(target.normal) == Vector3i.UP \
			and host.wiring.cables.has(Vector3i(target.cell) + Vector3i.UP):
		var cc: Vector3i = Vector3i(target.cell) + Vector3i.UP
		target["cable"] = cc
		var cbox: AABB = host.wiring.cable_box(cc)
		_outline.visible = true
		_outline.global_transform = Transform3D(Basis.from_scale(cbox.size * 1.02),
				host.to_global(cbox.position - cbox.size * 0.01))
		return
	var b := _block_of(target.cell)
	var lo := _cell_lo(b)
	var size := _block_size_m()
	_outline.visible = true
	_outline.global_transform = Transform3D(Basis.from_scale(size * 1.004),
			host.to_global(lo - size * 0.002))


## The outline round a farm drag's rectangle (2x2-stud plots, a brick tall).
func _outline_area(a: Vector3i, b: Vector3i) -> void:
	var cols: Array[Vector2i] = MineFarming.area_blocks(a, b)
	var lo := Vector2i(cols[0])
	var hi := Vector2i(cols[0])
	for c in cols:
		lo = Vector2i(mini(lo.x, c.x), mini(lo.y, c.y))
		hi = Vector2i(maxi(hi.x, c.x), maxi(hi.y, c.y))
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var at := Vector3(lo.x * 2 * stud, (a.y - 2) * plate, lo.y * 2 * stud)
	var size := Vector3((hi.x - lo.x + 1) * 2 * stud, 4 * plate, (hi.y - lo.y + 1) * 2 * stud)
	_outline.visible = true
	_outline.global_transform = Transform3D(Basis.from_scale(size * 1.004), host.to_global(at - size * 0.002))


## RMB down with a farm tool: the drag starts on the cell looked at.
func farm_drag_begin() -> void:
	if target.is_empty():
		update_target()
	farm_from = target.duplicate() if target.has("cell") else {}


## RMB up: on the cell it began on, the tool's click (place_target); else
## the rectangle between (MineFarming.area).
func farm_drag_end() -> bool:
	var from := farm_from
	farm_from = {}
	if from.is_empty():
		return false
	if target.is_empty() or not target.has("cell"):
		update_target()
	if target.is_empty() or not target.has("cell"):
		return false
	var a: Vector3i = from.cell
	var b: Vector3i = target.cell
	if floori(a.x / 2.0) == floori(b.x / 2.0) and floori(a.z / 2.0) == floori(b.z / 2.0):
		return place_target()
	var d := hand_def()
	var k := str(d.get("kind", ""))
	var h := inv.hand()
	var budget := 1 << 30
	if (k == "seed" or k == "fertiliser") and not inv.creative:
		budget = h.count if h != null else 0
	elif k == "can":
		budget = int(h.data.get("water", 0)) if h != null else 0
	var n: int = host.farming.area(k, a, b, d.id, budget, h.data if h != null else {})
	if n > 0:
		if k == "seed" or k == "fertiliser":
			inv.consume_hand(n)
		elif k == "can" and h != null:
			_set_data(h, "water", int(h.data.get("water", 0)) - n)
		placed += n
		log_blocks.append("%s area %d" % [k, n])
	target = {}
	return n > 0


## The block (on this size's lattice) holding plate cell `cell`.
func _block_of(cell: Vector3i) -> Vector3i:
	var d := dims()
	return Vector3i(floori(float(cell.x) / d.x), floori(float(cell.y) / d.y), floori(float(cell.z) / d.z))


func _cell_lo(block: Vector3i) -> Vector3:
	var d := dims()
	var stud := BrickWorld.get_stud_metres()
	return Vector3(block.x * d.x * stud, block.y * d.y * BrickWorld.get_plate_metres(), block.z * d.z * stud)


func _block_size_m() -> Vector3:
	var d := dims()
	var stud := BrickWorld.get_stud_metres()
	return Vector3(d.x * stud, d.y * BrickWorld.get_plate_metres(), d.z * stud)


## Plate-cell bounds (inclusive) of a block.
func _cells(block: Vector3i) -> Array[Vector3i]:
	var d := dims()
	var lo := Vector3i(block.x * d.x, block.y * d.y, block.z * d.z)
	return [lo, lo + d - Vector3i.ONE]


## NO BRICKS ON WATER (Docs/MineWaterNext.md R3; decision A, the user
## 2026-11-24): a block put where water (or lava) is must be built up from
## ground under it or down from ground over it -- terrain bricks join only
## top to bottom, so one laid sideways off a shore over water held nothing
## and fell. Where it does go, it takes the water's place and the water
## round it stays (R4: a beach there; broken, the body heals).
func floats_on_water(to: Vector3i) -> bool:
	var c := _cells(to)
	var wet := false
	for x in range(c[0].x, c[1].x + 1):
		for z in range(c[0].z, c[1].z + 1):
			if int(BrickFluid.cell_info(Vector3i(x, to.y, z)).fluid) != 0:
				wet = true
	if not wet:
		return false
	for x in range(c[0].x, c[1].x + 1):
		for z in range(c[0].z, c[1].z + 1):
			if int(BrickFluid.cell_info(Vector3i(x, to.y - 1, z)).solid) & 4:
				return false            # built up from the ground under it
			if int(BrickFluid.cell_info(Vector3i(x, to.y + 1, z)).solid) & 1:
				return false            # down from the ground over it
	return true


func _is_fluid_item(k: String) -> bool:
	return k == "bucket" or k == "source_bucket" or k == "fluid"


## Seconds between breaks while the button is held: the tool's own
## (`break_repeat` in its item, the Mega Pickaxe's 0.05) or REPEAT.
func _break_repeat() -> float:
	return float(hand_def().get("break_repeat", REPEAT))


## The plate cells a break clears: the block looked at, or for a tool with a
## `break_area` (the Mega Pickaxe: 5) that many blocks by that many across
## the face looked at, one block deep, centred on the block.
func _break_cells() -> Array[Vector3i]:
	var b := _block_of(target.cell)
	var c := _cells(b)
	var area := int(hand_def().get("break_area", 1))
	if area <= 1:
		return c
	var n: Vector3i = target.get("normal", Vector3i.UP)
	var half := area >> 1   # area is a positive brush size
	var lo := b
	var hi := b
	for axis in 3:
		if n[axis] == 0:
			lo[axis] -= half
			hi[axis] += area - 1 - half
	var a := _cells(lo)
	var z := _cells(hi)
	return [a[0], z[1]]


## No puzzle sites in the world (the common case: nothing to ask).
func sites_empty() -> bool:
	return host == null or host.wiring == null or (host.wiring.sites as Dictionary).is_empty()


func break_target() -> bool:
	if _is_fluid_item(hand_kind()):
		return take_fluid()
	if hand_kind() == "can":
		return fill_can()
	if target.is_empty() and piece_target.is_empty():
		update_target()
	# A detail piece in front of the ground (Docs/TerrainRegions.md 14.6):
	# the hand or the pickaxe takes it whole, as its item.
	if piece_target.is_empty() and host.has_method("detail_ray"):
		var ec: Camera3D = host._eye_camera()
		var efrom: Vector3 = host.to_local(ec.global_position)
		var h: Dictionary = host.detail_ray(efrom, -ec.global_transform.basis.z, REACH)
		var ground := INF if not target.has("position") else efrom.distance_to(target.position)
		if not h.is_empty() and float(h.d) < ground + 0.05 and host.take_detail(h):
			broken += 1
			log_blocks.append("break detail %s" % h.kind)
			target = {}
			return true
	if not piece_target.is_empty():
		var ok: bool = host.collapse.mine_piece(piece_target[0], piece_target[1])
		piece_target = []
		if ok:
			broken += 1
			log_blocks.append("break piece brick")
		return ok
	if target.is_empty():
		return false
	if target.has("chest"):
		# Its contents fall out; survival: the chest too (MineChests).
		host.chests.break_chest(target.chest, not inv.creative)
		broken += 1
		log_blocks.append("break chest %s" % target.chest)
		target = {}
		return true
	if target.has("boat"):
		return false
	if target.has("cart"):
		# Taken back (survival: its item drops), unless someone rides it.
		if is_instance_valid(target.cart) and not target.cart.rider:
			host.wiring.remove_cart(target.cart, not inv.creative)
			broken += 1
			log_blocks.append("take cart")
		target = {}
		return true
	if target.has("device"):
		host.wiring.remove_device(target.device)
		broken += 1
		log_blocks.append("break device %s" % target.device)
		target = {}
		return true
	if target.has("cable"):
		host.wiring.remove_cable(target.cable)
		broken += 1
		log_blocks.append("break cable %s" % target.cable)
		target = {}
		return true
	if target.has("tree"):
		return _fell(target.tree, target.position)
	# A crop on tilled soil: harvested if ripe, else pulled (MineFarming).
	if host.farming != null and host.farming.break_target(target):
		broken += 1
		log_blocks.append("crop %s" % target.cell)
		target = {}
		return true
	var material := int(target.get("material", 0))
	if hand_kind() == "tool":
		return _pick(material)
	var c := _break_cells()
	if PuzzleSites.box_sealed(c[0], c[1]):
		PuzzleSites.refuse()   # a sealed puzzle's brick (Docs/MinePuzzles.md 2.6)
		return false
	var res: Dictionary = BrickTerrain.fill_box(c[0], c[1], 0, false)
	if int(res.changed) == 0:
		return false
	broken += 1
	log_blocks.append("break %s" % _block_of(target.cell))
	var at := _cell_lo(_block_of(target.cell)) + _block_size_m() * 0.5
	host.terrain_edited(res)
	MineRain.melt(material, c[0], c[1])
	if host.farming != null:
		host.farming.cells_changed(c[0], c[1])
	target = {}
	# Survival: the broken bricks into the inventory; what does not fit drops
	# where the block was.
	var id := ItemCatalog.block_item(material)
	if not inv.creative and id != &"":
		var left := inv.add_item(ItemStack.make(id, int(res.changed)))
		if left != null:
			host.drops.spawn(left, at)
		_find_seeds(material, at)
	return true


## Survival: grass and the like broken by hand may give a crop's seed
## (FarmCrops.found_in, the crops' "found").
func _find_seeds(material: int, at: Vector3) -> void:
	var names: PackedStringArray = BrickTerrain.material_names()
	if material <= 0 or material >= names.size():
		return
	for f in FarmCrops.found_in(names[material]):
		if randf() < float(f[1]) and ItemCatalog.has(f[0]):
			var left := inv.add_item(ItemStack.make(f[0], 1))
			if left != null:
				host.drops.spawn(left, at)
			log_blocks.append("found %s" % f[0])


## LMB on a tree, by hand or with a tool (Docs/Inventory.md 13): the whole
## tree comes down. Survival: its trunk as wood, its canopy as leaves, in
## plate cells (Trees.yield_cells); what does not fit drops where it stood.
func _fell(cell: Vector2i, at: Vector3) -> bool:
	# A fruit tree with ripe fruit is shaken, not felled (HandoffFarming.md 7.1).
	if host.farming != null and host.farming.shake_tree(cell):
		target = {}
		log_blocks.append("shake tree %s" % cell)
		return true
	var got: Dictionary = host.fell_tree(cell)
	target = {}
	if got.is_empty():
		return false
	broken += 1
	log_blocks.append("fell tree %s" % cell)
	var fruit_sap: StringName = host.farming.tree_felled(cell) if host.farming != null else &""
	if not inv.creative and fruit_sap != &"":
		# A fruit tree: wood and leaves as any tree, and always its sapling.
		for k in ["wood", "leaves"]:
			var id := StringName(k)
			if int(got.get(k, 0)) > 0 and ItemCatalog.has(id):
				var left := inv.add_item(ItemStack.make(id, int(got[k])))
				if left != null:
					host.drops.spawn(left, at)
		var left3 := inv.add_item(ItemStack.make(fruit_sap, 1))
		if left3 != null:
			host.drops.spawn(left3, at)
		log_blocks.append("found %s" % fruit_sap)
		return true
	if not inv.creative:
		for k in ["wood", "leaves"]:
			var id := StringName(k)
			if int(got.get(k, 0)) > 0 and ItemCatalog.has(id):
				var left := inv.add_item(ItemStack.make(id, int(got[k])))
				if left != null:
					host.drops.spawn(left, at)
		# Its sapling, half the time (Docs/MineFarming.md 17).
		var sap := MineFarming.sapling_of(int(got.get("variant", -1)))
		if sap != &"" and randf() < MineFarming.SAPLING_CHANCE:
			var left2 := inv.add_item(ItemStack.make(sap, 1))
			if left2 != null:
				host.drops.spawn(left2, at)
			log_blocks.append("found %s" % sap)
		# Now and then a fruit sapling of its kind (HandoffFarming.md 7.1).
		var fruits := MineFarming.fruit_saplings_of(int(got.get("variant", -1)))
		if not fruits.is_empty() and randf() < MineFarming.FRUIT_SAPLING_CHANCE:
			var fs: StringName = fruits[randi() % fruits.size()]
			var left4 := inv.add_item(ItemStack.make(fs, 1))
			if left4 != null:
				host.drops.spawn(left4, at)
			log_blocks.append("found %s" % fs)
	return true


## A pickaxe breaks BRICKS, whole, the way a shot does (Docs/MineWorld.md
## 10): the surface piece looked at all of it, or one brick cell in a wall --
## never a block-lattice box cut through them, which made the packer lay the
## ground round the hole again. The Mega Pickaxe takes every brick its 5 x 5
## face touches, each whole (BrickTerrain.find_bricks).
func _pick(material: int) -> bool:
	if _pick_jobs.size() >= MAX_PICK_JOBS:
		return false
	var holder := [{}]
	var task := -1
	if int(hand_def().get("break_area", 1)) > 1:
		var c := _break_cells()
		var lo: Vector3i = c[0]
		var hi: Vector3i = c[1]
		task = WorkerThreadPool.add_task(func() -> void:
				holder[0] = BrickTerrain.find_bricks(lo, hi), true, "pickaxe area")
	else:
		var point: Vector3 = target.position
		var n := Vector3(target.get("normal", Vector3i.UP))
		if host != null and host.find_on_main and target.has("cell"):
			# Found now, from the live cells (Docs/HandoffEditCells.md step
			# 3): the cell the target's walk stopped in.
			holder[0] = BrickTerrain.find_brick_cell(target.cell)
			target = {}
			_land_pick_job([-1, holder, material])
			return true
		task = WorkerThreadPool.add_task(func() -> void:
				holder[0] = BrickTerrain.find_brick(point, n), true, "pickaxe")
	_pick_jobs.append([task, holder, material])
	target = {}
	return true


## Finished pickaxe breaks: clear the bricks each found. Never waits.
func _land_picks() -> void:
	var i := 0
	while i < _pick_jobs.size():
		var job: Array = _pick_jobs[i]
		if not WorkerThreadPool.is_task_completed(int(job[0])):
			i += 1
			continue
		WorkerThreadPool.wait_for_task_completion(int(job[0]))
		_pick_jobs.remove_at(i)
		_land_pick_job(job)


## One pickaxe break's find landed (a worker's, or found on the main thread:
## task -1): its cells cleared, the world told, the blocks given.
func _land_pick_job(job: Array) -> void:
	var runs: PackedInt32Array = PuzzleSites.filter_runs((job[1][0] as Dictionary).get("runs", PackedInt32Array()))
	if runs.is_empty() or host == null:
		return
	var res: Dictionary = BrickTerrain.clear_runs(runs)
	var removed := int(res.get("removed", 0))
	if removed == 0:
		return
	broken += 1
	log_blocks.append("pick %d plates" % removed)
	host.terrain_edited(res)
	if res.has("box_lo"):
		MineRain.melt(int(job[2]), res.box_lo, res.box_hi)
	var id := ItemCatalog.block_item(int(job[2]))
	if not inv.creative and id != &"":
		inv.add_item(ItemStack.make(id, removed))


func _exit_tree() -> void:
	for job in _pick_jobs:
		WorkerThreadPool.wait_for_task_completion(int(job[0]))
	_pick_jobs.clear()


func place_target() -> bool:
	if hand_kind() == "bow":
		return shoot_bow()      # aimed anywhere, the sky too (Docs/MineWiring.md 42.10)
	if target.is_empty():
		update_target()
	if target.has("boat"):
		return _use_boat(target.boat)
	if hand_kind() == "boat":
		# Put on the sea, which is no face to aim at (MineBoats.put_down).
		if rmb_repeat or host.get("boats") == null:
			return false
		var ec: Camera3D = host._eye_camera()
		var put: bool = host.boats.put_down(host.to_local(ec.global_position), -ec.global_transform.basis.z, str(hand_def().get("boat", "")))
		if put:
			inv.consume_hand(1)
			placed += 1
			log_blocks.append("place boat")
		target = {}
		return put
	if target.is_empty():
		return false
	if target.has("tree"):
		return false           # nothing is built onto a tree
	if target.has("cart"):
		# RMB on a cart: in (Docs/MineWiring.md 45); a chest cart: its slots.
		if rmb_repeat or not is_instance_valid(target.cart):
			return false
		if target.cart.kind == "chest":
			if host.has_method("open_wire_slots"):
				host.open_wire_slots(Vector3i(target.cart.get_instance_id() % 100000, -99999, 0), target.cart.slots, "Chest cart")
		elif host.has_method("enter_cart"):
			host.enter_cart(target.cart)
		target = {}
		return true
	if hand_kind() == "cart" and target.has("device") and WiringRails.rail_at(host.wiring, target.device):
		# A minecart in the hand on a rail: set on it.
		if rmb_repeat:
			return false
		var cart = host.wiring.place_cart(target.device, Vector3i.ZERO, "chest" if str(hand_def().get("cart", "")) == "chest" else "cart")
		if cart != null:
			inv.consume_hand(1)
			placed += 1
			log_blocks.append("place cart %s" % target.device)
		target = {}
		return cart != null
	if target.has("chest"):
		# Shift + RMB on a backpack put down: picked up and worn (swapped for
		# the one worn); else RMB opens it, whatever is in the hand.
		if InputDefaults.alt_use() and ItemCatalog.kind(host.chests.item_of(target.chest)) == "backpack":
			host.take_backpack(target.chest)
		else:
			host.open_chest(target.chest)
		target = {}
		return true
	# A release brick with its face (above) is built on like ground, but the
	# wrench still takes it back.
	if target.has("device") and not (target.has("cell") and hand_kind() != "wrench"):
		# RMB on a device, once a press (Docs/MineWiring.md): a lever turns, a
		# button presses, a delay steps; with the wrench a gate turns, and
		# shift takes the device back.
		if rmb_repeat:
			return false
		var dev: Vector3i = target.device
		var used := false
		if hand_kind() != "wrench" and host.wiring.devices[dev].item == &"sequencer" 				and host.has_method("open_sequencer"):
			# Its program editor (Docs/MineWiring.md 25); the wrench still turns it.
			host.open_sequencer(dev)
			target = {}
			return true
		if hand_kind() == "wrench" and InputDefaults.alt_use():
			var it: StringName = host.wiring.devices[dev].item
			if it == &"solve_brick" and inv.creative:
				# A builder taking back an unsolved puzzle's brick takes the
				# puzzle too (Docs/MinePuzzles.md 2.5); a solved one stays solved.
				var site := PuzzleSites.site_of(host.wiring, dev)
				if not site.is_empty() and not bool(site.solved):
					PuzzleSites.remove_site(host.wiring, int(site.id))
			used = host.wiring.remove_device(dev, false)
			if used and not inv.creative:
				inv.add_item(ItemStack.make(it, 1))
				inv.changed.emit()
		elif hand_kind() != "wrench" and not InputDefaults.alt_use() \
				and WiringKeys.takes_hand(host.wiring.devices[dev].item):
			# A keyhole takes the key in hand or gives its key back; an item
			# detector is set to the item in hand (Docs/MineWiring.md 41.2).
			used = _use_hand_part(dev)
		else:
			# Shift + RMB: a wire link's second antenna colour (stage 7). Where
			# it was hit: a sliding brick's end (Docs/MinePuzzles.md 13).
			PuzzleSites.use_at = target.get("position", Vector3.INF)
			# The hand's item, for a part that takes from it (a jug: water from
			# a bucket, sand; Docs/MinePuzzles.md 19).
			var hh := inv.hand()
			PuzzleSites.use_hand = {} if hh == null else {"id": hh.id, "kind": hand_kind(),
					"tiles": int(hh.data.get("tiles", 0))}
			PuzzleSites.hand_result = {}
			used = host.wiring.use_device(dev, "turn" if hand_kind() == "wrench"
					else ("use2" if InputDefaults.alt_use() else "use"))
			PuzzleSites.use_at = Vector3.INF
			if used and hh != null and PuzzleSites.hand_result.has("tiles"):
				_set_data(hh, "tiles", int(PuzzleSites.hand_result.tiles))
			if used and PuzzleSites.hand_result.has("consume") and not inv.creative:
				inv.consume_hand(int(PuzzleSites.hand_result.consume))
			PuzzleSites.use_hand = {}
			PuzzleSites.hand_result = {}
		if used:
			log_blocks.append("use device %s" % dev)
		target = {}
		return used
	# A puzzle's own ground (Docs/MinePuzzles.md 15): an aqueduct's tile turns.
	if target.has("cell") and not rmb_repeat and hand_kind() != "wrench" and not sites_empty() \
			and PuzzleSites.use_cell(host.wiring, target.cell, "use2" if InputDefaults.alt_use() else "use"):
		log_blocks.append("turn puzzle tile %s" % target.cell)
		target = {}
		return true
	# A fence gate opens or shuts (Docs/MineCreatures.md 11), whatever is in the hand.
	if host.mobs != null and not rmb_repeat and host.mobs.use_gate(target.get("cell", Vector3i(1 << 30, 0, 0))):
		log_blocks.append("gate %s" % target.get("cell"))
		target = {}
		return true
	var d := hand_def()
	var k := str(d.get("kind", ""))
	if k == "wire" or k == "device":
		return _place_wiring(k, d.id)
	# Farming (MineFarming): a ripe crop is picked whatever is in the hand;
	# a hoe tills, a seed plants.
	if host.farming != null:
		# (A scythe takes the ripe crops round it too: its own branch below. A
		# fertiliser, mulch or the can goes on the plot, ripe or not.)
		if not ["scythe", "fertiliser", "can"].has(k) and host.farming.harvest_target(target):
			log_blocks.append("harvest %s" % target.cell)
			target = {}
			return true
		if k == "hoe":
			var ok: bool = host.farming.till(target)
			if ok:
				placed += 1
				log_blocks.append("till %s" % target.cell)
			target = {}
			return ok
		if k == "scythe":
			var scythe_c: Vector3i = target.get("cell", Vector3i.ZERO)
			var n3: int = host.farming.area("scythe", scythe_c, scythe_c)
			target = {}
			return n3 > 0
		if k == "fertiliser":
			var c5: Vector3i = target.get("cell", Vector3i.ZERO)
			var n5: int = host.farming.area("fertiliser", c5, c5, d.id, 1)
			if n5 > 0:
				inv.consume_hand(1)
				placed += 1
				log_blocks.append("fertilise %s %s" % [d.id, c5])
			target = {}
			return n5 > 0
		if k == "can":
			var h := inv.hand()
			var left := int(h.data.get("water", 0)) if h != null else 0
			var c2: Vector3i = target.get("cell", Vector3i.ZERO)
			var n4: int = host.farming.area("can", c2, c2, &"", left)
			if n4 > 0:
				_set_data(h, "water", left - n4)
				log_blocks.append("water %s" % c2)
			target = {}
			return n4 > 0
		if k == "seed":
			var ok2: bool = host.farming.plant(target, d.id, inv.hand().data if inv.hand() != null else {})
			if ok2:
				inv.consume_hand(1)
				placed += 1
				log_blocks.append("plant %s %s" % [d.id, target.cell])
			target = {}
			return ok2
	if k == "spawner":
		# A creature on the face aimed at (Docs/MineCreatures.md 12).
		if host.mobs == null or rmb_repeat:
			return false
		var place_c: Vector3i = (target.cell as Vector3i) + (target.normal as Vector3i)
		var stud := BrickWorld.get_stud_metres()
		var plate := BrickWorld.get_plate_metres()
		var made: bool = host.mobs.spawn_one(StringName(str(d.get("creature", ""))),
				Vector3((place_c.x + 0.5) * stud, place_c.y * plate, (place_c.z + 0.5) * stud))
		if made:
			inv.consume_hand(1)
			placed += 1
			log_blocks.append("spawn %s %s" % [d.get("creature", ""), place_c])
		target = {}
		return made
	if k == "fence":
		return _place_fence(d)      # a panel of posts and rails (MineFences)
	if k == "piece":
		return _place_piece(d)      # a slope, corner, tile... (TerrainRegions.md 14.6)
	if k == "chest" or k == "station" or k == "backpack":
		return _place_chest()          # a workbench, furnace or backpack stands like a chest
	var b := _block_of(target.cell)
	var n: Vector3i = target.normal
	var to := b + n
	var c := _cells(to)
	if PuzzleSites.water_sealed(c[0], c[1]) and (_is_fluid_item(k) or k == "block"):
		PuzzleSites.refuse()   # a water-levels room's tank (Docs/MinePuzzles.md 21.6)
		return false
	if _is_fluid_item(k):
		return pour(to)
	if k != "block":
		return false            # tools, chests (stage 5), an empty hand
	var dd := dims()
	if not inv.creative and inv.hand().count < dd.x * dd.y * dd.z:
		return false
	if _blocks_player(to) or host.chests.overlaps(AABB(_cell_lo(to), _block_size_m())) \
			or (host.wiring != null and host.wiring.overlaps(AABB(_cell_lo(to), _block_size_m()))):
		return false
	if floats_on_water(to):
		log_blocks.append("refused on water %s" % to)
		return false
	var lay := lay_material(d)
	var res: Dictionary = BrickTerrain.fill_box(c[0], c[1], lay, true)
	if int(res.changed) == 0:
		return false
	# One brick, the block laid: the ground's bond keeps it whole -- drawn,
	# broken and falling as one (Docs/TerrainBond.md 1).
	BrickTerrain.mark_placed(c[0], c[1], lay)
	# The plate cells it filled (Docs/Inventory.md 11).
	inv.consume_hand(int(res.changed))
	placed += 1
	log_blocks.append("place %s" % to)
	host.terrain_edited(res)
	target = {}
	return true


## RMB on a boat: wood mends it where it is broken (held: on and on), the boat
## item takes the player's own up again.
func _use_boat(boat) -> bool:
	var at: Vector3 = host.to_global(target.position)
	target = {}
	if not is_instance_valid(boat):
		return false
	if hand_kind() == "boat":
		# (Either boat's item takes either: what comes back is the one it was.)
		var item: StringName = &"small_boat" if boat.data.model == "small" else &"boat"
		if rmb_repeat or not host.boats.take_up(boat):
			return false
		if not inv.creative:
			inv.add_item(ItemStack.make(item, 1))
		broken += 1
		log_blocks.append("take boat")
		return true
	if hand_kind() == "block" and (hand_def().tags as PackedStringArray).has("wood"):
		var used: int = host.boats.mend(boat, at, inv.hand().count)
		if used > 0:
			inv.consume_hand(used)
			placed += 1
			log_blocks.append("mend boat")
		return used > 0
	return false


## THE BOW (Docs/MineWiring.md 42.10): RMB shoots one arrow from what is
## carried (creative: free) along the eye, BOW_EVERY s apart -- the shooter's
## arrow (WiringArrow), hurting what it hits, lying where it lands.
const BOW_EVERY := 0.7
var _bow_next := 0.0
var bow_shots := 0


func shoot_bow() -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	if now < _bow_next or host == null or host.wiring == null:
		return false
	if inv.take_item(&"arrow", 1) < 1:
		log_blocks.append("bow: no arrows")
		return false
	_bow_next = now + BOW_EVERY
	var ec: Camera3D = host._eye_camera()
	var dir := -ec.global_transform.basis.z
	var ex: Array[RID] = []
	if host.get("pawn") != null and host.pawn.body != null:
		ex.append(host.pawn.body.get_rid())
	WiringArrow.shoot(host, ec.global_position + dir * 0.5, dir, host.drops, host.wiring, ex)
	inv.changed.emit()
	bow_shots += 1
	log_blocks.append("bow shot")
	return true


## RMB with the hand's item on a keyhole or an item detector: a key goes in
## (used from the hand) or comes back out (into the inventory, or dropped).
func _use_hand_part(dev: Vector3i) -> bool:
	var r: Dictionary = WiringKeys.use_hand(host.wiring, dev, inv.hand())
	if r.has("say"):
		PuzzleSites.say(host.wiring, str(r.say))
	if int(r.get("take", 0)) > 0:
		inv.consume_hand(int(r.take))
	if r.has("give"):
		var left := inv.add_item(r.give)
		if left != null and host.drops != null:
			host.drops.spawn(left, host.wiring.device_box(dev).get_center())
	if bool(r.get("used", false)):
		inv.changed.emit()
	return bool(r.get("used", false))


## A PIECE item's RMB (Docs/TerrainRegions.md 14.6): in front of the step
## face looked at (its back against it, falling away from it, on the floor
## there), or on the top looked at (falling toward the eye); corners open
## toward the eye. A spike and the inverted corners hang from a roof; a side
## stud and a bracket stand out of a face; a shore plate lies on a top, away
## from the eye. In the colour of the ground it is put against. Refused where a
## piece is already, or where a cell it fills is not air.
const PIECE_PLATES := {"Slopes": 3, "SlopesLong": 3, "SlopesCurved": 3, "SlopeCornersIn": 3, "SlopeCornersOut": 3,
		"DetailTiles": 1, "ShoreTiles": 1, "SlopesTall2": 6, "SlopesTall3": 9, "ShorePlates": 1, "RoundPlates": 1}
const PIECE_DEPTH := {"SlopesLong": 2, "SlopesCurved": 2, "SlopesTall2": 2}


func _place_piece(d: Dictionary) -> bool:
	if rmb_repeat or not target.has("cell") or not target.has("normal"):
		return false
	var kind := str(d.get("detail", ""))
	if not TerrainTile.DETAIL_KINDS.has(kind):
		return false
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var cell: Vector3i = target.cell
	var n: Vector3i = target.normal
	var mat := int(target.get("material", 0))
	var col := BrickWorld.get_filament_colour(BrickTerrain.material_filament_index(mat)) if mat > 0 \
			else Color(0.62, 0.6, 0.56)
	var look: Vector3 = -host._eye_camera().global_transform.basis.z
	var f := _piece_frame(kind, cell, n, look, stud, plate)
	if f.is_empty():
		return false
	var res: Dictionary = host.place_detail(kind, f[0], f[1], f[2], f[3], col)
	if res.is_empty():
		log_blocks.append("refused piece %s %s" % [kind, cell])
		return false
	inv.consume_hand(1)
	placed += 1
	log_blocks.append("place piece %s %s" % [kind, cell])
	target = {}
	return true


## A piece's frame [X, Y, Z, origin] (local) for the cell and face looked at,
## or [] where it does not go (_place_piece's rules).
func _piece_frame(kind: String, cell: Vector3i, n: Vector3i, look: Vector3, stud: float, plate: float) -> Array:
	if kind == "SideStuds":
		if n.y != 0:
			return []
		var ys := Vector3(n)
		return [ys.cross(Vector3.UP), ys, Vector3.UP, Vector3((cell.x + 0.5 + 0.5 * n.x) * stud,
				(cell.y + 0.5) * plate, (cell.z + 0.5 + 0.5 * n.z) * stud)]
	if kind == "Brackets":
		# A course tall, its middle plate on the plate looked at (what it
		# hangs on); two face cells wide (the second to the face's right).
		if n.y != 0:
			return []
		var yb := Vector3(n)
		var xb := yb.cross(Vector3.UP)
		var front := cell + n
		var second := front + Vector3i(roundi(xb.x), 0, roundi(xb.z))
		if not _air_at(front + Vector3i.DOWN, 3) or not _air_at(second + Vector3i.DOWN, 3):
			return []
		return [xb, yb, Vector3.UP, Vector3((cell.x + 0.5 + 0.5 * n.x - 0.5 * xb.x) * stud,
				(cell.y - 1) * plate, (cell.z + 0.5 + 0.5 * n.z - 0.5 * xb.z) * stud)]
	if kind == "SlopeCornersInvIn" or kind == "SlopeCornersInvOut":
		# Hung from the roof looked at, X and Z away from its walls (toward
		# the eye), swapped where Y down would mirror it.
		if n != Vector3i.DOWN or not _air_at(cell + Vector3i.DOWN * 3, 3):
			return []
		var sx := -1 if look.x > 0.0 else 1
		var sz := -1 if look.z > 0.0 else 1
		var x := Vector3(sx, 0, 0)
		var z := Vector3(0, 0, sz)
		if sx * sz > 0:
			var t := x
			x = z
			z = t
		return [x, Vector3.DOWN, z, Vector3((cell.x + (0.0 if sx > 0 else 1.0)) * stud, cell.y * plate,
				(cell.z + (0.0 if sz > 0 else 1.0)) * stud)]
	if kind == "Spikes":
		if n == Vector3i.UP and _air_at(cell + Vector3i.UP, 3):
			return [Vector3.RIGHT, Vector3.UP, Vector3.BACK,
					Vector3((cell.x + 0.5) * stud, (cell.y + 1) * plate, (cell.z + 0.5) * stud)]
		if n == Vector3i.DOWN and _air_at(cell + Vector3i.DOWN * 3, 3):
			return [Vector3.LEFT, Vector3.DOWN, Vector3.BACK,
					Vector3((cell.x + 0.5) * stud, cell.y * plate, (cell.z + 0.5) * stud)]
		return []
	# The column it stands in, the plate it stands on, and the wall behind it
	# (the side its high back is against).
	var cx: int
	var cz: int
	var base: int
	var wall := Vector2i.ZERO
	if n == Vector3i.UP:
		cx = cell.x
		cz = cell.z
		base = cell.y + 1
		# The high side away from the eye: the way it looks, to the axis.
		wall = Vector2i(int(signf(look.x)), 0) if absf(look.x) >= absf(look.z) else Vector2i(0, int(signf(look.z)))
	elif n.y == 0:
		cx = cell.x + n.x
		cz = cell.z + n.z
		wall = Vector2i(-n.x, -n.z)
		base = cell.y
		while base > cell.y - 12 and BrickTerrain.solid_at(cx, base - 1, cz) == 0:
			base -= 1
		if BrickTerrain.solid_at(cx, base - 1, cz) == 0:
			return []
	else:
		return []
	var h: int = PIECE_PLATES.get(kind, 3)
	if not _air_at(Vector3i(cx, base, cz), h):
		return []
	if int(PIECE_DEPTH.get(kind, 1)) == 2 and not _air_at(Vector3i(cx - wall.x, base, cz - wall.y), h):
		return []
	var y0 := base * plate
	if kind == "ShorePlates":
		# Running away from the eye from the near edge; its far stud may
		# stand out over an edge (a shore's lip), so only air is asked there.
		if n != Vector3i.UP or not _air_at(Vector3i(cx + wall.x, base, cz + wall.y), 1):
			return []
		var zs := Vector3(wall.x, 0, wall.y)
		return [Vector3.UP.cross(zs), Vector3.UP, zs,
				Vector3((cx + 0.5 - 0.5 * wall.x) * stud, y0, (cz + 0.5 - 0.5 * wall.y) * stud)]
	if kind == "DetailTiles" or kind == "ShoreTiles" or kind == "RoundPlates":
		return [Vector3.RIGHT, Vector3.UP, Vector3.BACK, Vector3(cx * stud, y0, cz * stud)]
	if kind == "SlopeCornersIn" or kind == "SlopeCornersOut":
		# X and Z away from its walls: toward the eye.
		var sx := -1 if look.x > 0.0 else 1
		var sz := -1 if look.z > 0.0 else 1
		var x := Vector3(sx, 0, 0)
		var z := Vector3(0, 0, sz)
		if sx * sz < 0:
			var t := x
			x = z
			z = t
		return [x, Vector3.UP, z, Vector3((cx + (0.0 if sx > 0 else 1.0)) * stud, y0, (cz + (0.0 if sz > 0 else 1.0)) * stud)]
	var zz := Vector3(-wall.x, 0, -wall.y)
	return [Vector3.UP.cross(zz), Vector3.UP, zz,
			Vector3((cx + 0.5 + 0.5 * wall.x) * stud, y0, (cz + 0.5 + 0.5 * wall.y) * stud)]


## Are `plates` plate cells from `c` up all air?
func _air_at(c: Vector3i, plates: int) -> bool:
	for p in plates:
		if BrickTerrain.solid_at(c.x, c.y + p, c.z) != 0:
			return false
	return true


## A fence item's RMB (Docs/MineCreatures.md 5.3): one panel over the face
## aimed at, across the view, `plates` high, in the item's material.
func _place_fence(d: Dictionary) -> bool:
	var n: Vector3i = target.normal
	var at: Vector3i = (target.cell as Vector3i) + n
	var right := Vector3.RIGHT
	if host.cam != null:
		right = (host.cam as Node3D).global_transform.basis.x
	var along_x := absf(right.x) >= absf(right.z)
	var plates := int(d.get("plates", 6))
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	for bx in MineFences.panel_boxes(at, along_x, plates):
		var lo: Vector3i = bx[0]
		var hi: Vector3i = bx[1]
		var box := AABB(Vector3(lo.x * stud, lo.y * plate, lo.z * stud),
				Vector3((hi.x - lo.x + 1) * stud, (hi.y - lo.y + 1) * plate, (hi.z - lo.z + 1) * stud))
		if _box_hits_player(box):
			return false
	if bool(d.get("gate", false)) and host.mobs != null:
		if not host.mobs.place_gate(at, along_x, plates, lay_material(d)):
			return false
	else:
		var res := MineFences.place(at, along_x, plates, lay_material(d))
		if res.is_empty():
			return false
		for r in res:
			host.terrain_edited(r)
	inv.consume_hand(1)
	placed += 1
	log_blocks.append("fence %s %s" % [at, "x" if along_x else "z"])
	target = {}
	return true


## A fluid item's RMB: the fluid in every stud of block `to`, its course.
func pour(to: Vector3i) -> bool:
	var c := _cells(to)
	var h := inv.hand()
	var d := hand_def()
	var cell := Vector3i(c[0].x, to.y, c[0].z)
	match str(d.get("kind", "")):
		"bucket":
			var tiles := int(h.data.get("tiles", 0))
			if tiles <= 0:
				return false
			var n := mini(3, tiles)
			BrickFluid.place(cell, 1, BrickFluid.STILL, n)
			_set_data(h, "tiles", tiles - n)
			log_blocks.append("bucket pour %d %s" % [n, cell])
			target = {}
			return true
		"source_bucket":
			var fl := int(h.data.get("fluid", 0))
			if fl == 0:
				return false
			BrickFluid.place(cell, fl, BrickFluid.SOURCE, 3)
			log_blocks.append("source bucket pour %s" % cell)
			_set_data(h, "fluid", 0)
			target = {}
			return true
	var fluid := int(d.get("fluid", 1))
	var kind := BrickFluid.STILL if d.get("fluid_kind", "") == "still" else BrickFluid.SOURCE
	for x in range(c[0].x, c[1].x + 1):
		for z in range(c[0].z, c[1].z + 1):
			BrickFluid.place(Vector3i(x, to.y, z), fluid, kind, 3)
	placed += 1
	log_blocks.append("pour %s %s" % [d.get("name", "?"), to])
	target = {}
	return true


## A stack's per-stack state changed: 0 clears the key, so an empty bucket is
## the same kind as a new one.
func _set_data(s: ItemStack, key: String, v: int) -> void:
	if v == 0:
		s.data.erase(key)
	else:
		s.data[key] = v
	inv.changed.emit()


## A fluid item's LMB: the fluid cell looked at goes (a source too).
func take_fluid() -> bool:
	var cam: Camera3D = host._eye_camera()
	var hit: Dictionary = BrickFluid.ray_cell(host.to_local(cam.global_position),
			-cam.global_transform.basis.z, REACH)
	if hit.is_empty() or int(hit.fluid) == 0:
		return false
	var hc: Vector3i = hit.cell
	if PuzzleSites.water_sealed(Vector3i(hc.x, hc.y * 3, hc.z), Vector3i(hc.x, hc.y * 3 + 2, hc.z)):
		PuzzleSites.refuse()   # a water-levels room's tank (Docs/MinePuzzles.md 21.6)
		return false
	var h := inv.hand()
	match hand_kind():
		"bucket":
			var tiles := int(h.data.get("tiles", 0))
			var full := ItemCatalog.BUCKET_TILES
			if int(hit.fluid) != 1 or tiles >= full:
				return false
			if int(hit.kind) == BrickFluid.SOURCE:
				tiles = full                    # the source stays: it is infinite
			elif int(hit.kind) == BrickFluid.STILL:
				var n := mini(mini(3, int(hit.amount)), full - tiles)
				BrickFluid.remove(hit.cell, n)
				tiles += n
			else:
				return false                    # running water slips out
			_set_data(h, "tiles", tiles)
			log_blocks.append("bucket fill %d %s" % [tiles, hit.cell])
			return true
		"source_bucket":
			if int(h.data.get("fluid", 0)) != 0 or int(hit.kind) != BrickFluid.SOURCE:
				return false
			_set_data(h, "fluid", int(hit.fluid))
			# The ocean is infinite: a bucket of it takes nothing away
			# (Docs/MineWater.md 11.9). Only placing a brick moves sea water.
			if not bool(hit.get("ocean", false)):
				BrickFluid.remove(hit.cell, -1)
			log_blocks.append("source bucket take %s" % hit.cell)
			return true
	BrickFluid.remove(hit.cell, -1)
	broken += 1
	log_blocks.append("take %s" % hit.cell)
	return true


## LMB with a watering can: filled from the water looked at (any water; a
## can's sip takes none away).
func fill_can() -> bool:
	var cam: Camera3D = host._eye_camera()
	var hit: Dictionary = BrickFluid.ray_cell(host.to_local(cam.global_position),
			-cam.global_transform.basis.z, REACH)
	var h := inv.hand()
	if hit.is_empty() or int(hit.fluid) != 1 or h == null:
		return false
	_set_data(h, "water", MineFarming.CAN_WATER)
	log_blocks.append("can filled %s" % hit.cell)
	return true


func pick_target() -> void:
	if target.is_empty():
		return
	if target.has("chest"):
		inv.pick(host.chests.item_of(target.chest))
		return
	if target.has("tree"):
		inv.pick(&"wood")
		return
	if target.has("device"):
		inv.pick(host.wiring.devices[target.device].item)
		return
	if target.has("cable"):
		inv.pick(&"pipe" if host.wiring.pipes.has(target.cable) else &"cable")
		return
	# The material that lays it, set to that colour.
	var m := int(target.material)
	var fam := ItemCatalog.block_item(m)
	if inv.pick(fam):
		var cols: PackedInt32Array = ItemCatalog.get_def(fam).get("colours", PackedInt32Array())
		if cols.has(m):
			_colour[fam] = cols.find(m)
		_refresh_bar()


## The chest item's RMB: a chest standing on the face looked at -- its x and z
## on the 2-stud lattice, its bottom the plate past the face (MineChests).
func _place_chest() -> bool:
	var cell: Vector3i = target.cell + Vector3i(target.normal)
	var blk := MineChests.block_of(cell)
	var h := inv.hand()
	var bag := ItemCatalog.kind(h.id) == "backpack"
	if _box_hits_player(host.chests.box_of(blk)) \
			or not host.chests.place(blk, h.contents if bag else [], false, h.id):
		return false
	if bag:
		# The backpack itself goes down, with its contents: out of the hand
		# even in creative (or the same things would be in two places).
		inv.set_slot(inv.hand_addr(), null)
		inv.changed.emit()
	else:
		inv.consume_hand(1)
	placed += 1
	log_blocks.append("place chest %s" % MineChests.key_of(blk))
	target = {}
	return true


## A cable tile or a device on the face looked at: the plate cell past it
## (Docs/MineWiring.md). A cable needs ground under it; a device too.
func _place_wiring(k: String, id: StringName) -> bool:
	if target.has("cable") or not target.has("cell"):
		return false
	var cell: Vector3i = Vector3i(target.cell) + Vector3i(target.normal)
	var ok := false
	if k == "wire":
		ok = host.wiring.place_cable(cell, false, id == &"pipe")
	else:
		# A device faces away from the player placing it.
		var cam: Camera3D = host._eye_camera()
		var f := MineWiring.facing_for(id, host.global_transform.basis.inverse() * -cam.global_transform.basis.z) if cam != null else 0
		var dbox: AABB = host.wiring.device_box(cell, id, f)
		if not _box_hits_player(dbox) and not host.chests.overlaps(dbox):
			ok = host.wiring.place_device(cell, id, false, false, f)
	if not ok:
		return false
	inv.consume_hand(1)
	placed += 1
	log_blocks.append("place %s %s" % [id, cell])
	target = {}
	return true


## Would a block there stand inside the player?
func _blocks_player(block: Vector3i) -> bool:
	return _box_hits_player(AABB(_cell_lo(block), _block_size_m()))


func _box_hits_player(box: AABB) -> bool:
	var feet: Vector3
	if host.on_foot:
		feet = host.to_local((host.pawn as Pawn).feet())
	else:
		feet = host.to_local((host.walker as Node3D).global_position)
	var me := AABB(feet - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 1.75, 0.6))
	return box.intersects(me)


# ---------------------------------------------------------------------------
# The HUD

func _refresh_bar() -> void:
	if _hud == null or inv.using_off:
		return
	var what := ItemCatalog.label(inv.hand())
	if inv.quick_out:
		what = "[quick] " + what
	# The off-hand last, after the main hand's details (a block's colour).
	var off_txt := ""
	var off := inv.offhands[inv.active_offhand] as ItemStack
	if off != null:
		off_txt = "   |   off: %s%s" % [ItemCatalog.label(off),
				" (lowered)" if inv.offhand_lowered() else ("" if inv.offhand_up else " (down)")]
	var P := func(a: StringName) -> String: return InputDefaults.prompt(a)
	var keys := "%s/%s hand  %s bar  %s off-hand  %s quick  %s items" % [P.call(&"hotbar_prev"),
			P.call(&"hotbar_next"), P.call(&"bar_swap"), InputDefaults.prompt_hold(&"offhand_up"),
			InputDefaults.prompt_hold(&"quick_slot"), P.call(&"items")]
	if not InputDefaults.pad_last:
		keys = "1-9 / " + keys
	if hand_kind() == "block":
		var d := hand_def()
		var dd := dims()
		var cols: PackedInt32Array = d.get("colours", PackedInt32Array())
		if cols.size() > 1:
			var lm := lay_material(d)
			var mn := BrickTerrain.material_names()
			# A building colour (MAT_FIL_BASE + filament) is named by its filament.
			what += " (%s)" % (mn[lm] if lm < mn.size() else BrickWorld.get_material_colour_name(0, BrickTerrain.material_filament_index(lm)))
		what += "  -  %s%s, %d cells" % [SHAPES[size_i][0], " turned" if turned and dd.x != dd.z else "",
				dd.x * dd.y * dd.z]
		keys = "%s shape  %s turn  %s colour  " % [P.call(&"shape_next"), P.call(&"shape_turn"),
				P.call(&"colour_next")] + keys
	_hud.caption = "%s%s%s   (%s)" % [what, off_txt, "" if inv.creative else "  [survival]", keys]
	_hud.redraw()


static func _box_lines() -> ArrayMesh:
	var v := PackedVector3Array()
	var c := [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1),
			Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(0, 1, 1)]
	for e in [[0, 1], [1, 2], [2, 3], [3, 0], [4, 5], [5, 6], [6, 7], [7, 4],
			[0, 4], [1, 5], [2, 6], [3, 7]]:
		v.append(c[e[0]])
		v.append(c[e[1]])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return m
