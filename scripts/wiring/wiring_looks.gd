class_name WiringLooks
extends RefCounted
## Telling the wiring's parts apart (Docs/MineWiring.md 47).
##
##   part_model   a part as its item shows it (slots, hands, dropped): the very
##                model it is placed as (MineWiring._device_node), so what is in
##                the slot is what stands on the ground.
##   TAGS         a word for each part that shares its body with others: over
##                its icon (InvSlot), and as a sign on the part where it stands
##                (`sign_part`; SIGNS says on which sides).
##   part_name    the name of the part looked at, while a wire or a part is in
##                the hand (MineBuilder); the wrench's readout says the rest.

const TAGS := {
	&"and_gate": "AND", &"or_gate": "OR", &"xor_gate": "XOR", &"not_gate": "NOT", &"latch": "LATCH",
	&"delay": "DELAY", &"pulse": "PULSE", &"sequencer": "SEQ", &"counter": "COUNT", &"comparator": "COMP",
	&"toggle": "FLIP", &"dice_brick": "DICE", &"timer_brick": "TIMER",
	&"dispenser": "SHOOT", &"dropper": "DROP", &"turret": "AIM",
	&"wire_transmitter": "SEND", &"wire_receiver": "GET",
	&"motor": "MOTOR", &"speedometer": "RPM", &"stress_gauge": "LOAD", &"clutch": "CLUTCH", &"gearshift": "REV",
	&"booster_rail": "BOOST", &"switch_rail": "SWITCH", &"detector_rail": "SENSE", &"stop_rail": "STOP",
	&"sticky_piston": "STICKY", &"hydraulic_piston": "WATER", &"mechanical_bearing": "SHAFT",
	&"mechanical_pump": "SHAFT", &"rope_pulley": "SHAFT", &"false_wall": "WALL", &"hidden_button": "BUTTON",
}
## Where a sign goes on a part of each kind: the sides (front +x), then the
## body's half width (studs), its middle and its height (plates), and the
## part of a top there is room on ([back, front] in studs) or [].
const SIGNS := {
	"gate": [[Vector3.LEFT], 0.4, 1.8, 1.6, [-0.4, 0.14]],
	"dispenser": [[Vector3.LEFT, Vector3.BACK, Vector3.FORWARD], 0.485, 1.45, 1.8, []],
	"link": [[Vector3.LEFT, Vector3.RIGHT, Vector3.BACK, Vector3.FORWARD], 0.48, 1.45, 1.8, []],
	"box": [[Vector3.BACK, Vector3.FORWARD], 0.45, 0.93, 1.4, []],
	"collar": [[Vector3.BACK, Vector3.FORWARD], 0.4, 1.5, 1.3, []],
}
const DARK := Color(0.08, 0.08, 0.1)
const PALE := Color(0.97, 0.97, 0.94)

static var _words := {}     ## text -> [its TextMesh, its size at scale 1]


## The word on `item`'s icon and sign, or "".
static func tag(item: StringName) -> String:
	return TAGS.get(item, "")


static func is_gate(item: StringName) -> bool:
	return MineWiring.is_device(item) and str(MineWiring.DEVICES[item].kind) == "gate"


static func _sign_kind(item: StringName) -> String:
	match str(MineWiring.DEVICES[item].kind):
		"gate":
			return "gate"
		"dispenser", "dropper", "turret":
			return "dispenser"
		"transmitter", "receiver":
			return "link"
		"kinetic":
			if item in [&"motor", &"speedometer", &"stress_gauge"]:
				return "box"
			if item in [&"clutch", &"gearshift"]:
				return "collar"
	return ""


## Its word on the part just built (MineWiring._device_node), on the piece that
## turns with its facing if it has one. `facing`: a shaft part's sides are the
## two its axle does not come out of.
static func sign_part(w, root: Node3D, item: StringName, facing: int) -> void:
	var kind := _sign_kind(item)
	if kind == "":
		return
	var on: Node3D = root.get_node_or_null("Turn")
	if on == null:
		on = root
	var turn := Basis()
	if (kind == "box" or kind == "collar") and facing < 4:
		turn = Basis(Vector3.UP, MineWiring._yaw(facing))
	var at: Array = SIGNS[kind]
	var stud: float = w._stud
	var plate: float = w._plate
	var body: Color = Color(0.4, 0.4, 0.42)
	if kind == "gate":
		body = MineWiring.DEVICES[item].get("colour", Color.GRAY)
	elif item == &"clutch":
		body = Color(0.75, 0.55, 0.2)
	var ink := DARK if body.get_luminance() > 0.5 else PALE
	for n: Vector3 in at[0]:
		_word(on, tag(item), turn * (n * (float(at[1]) * stud + 0.001)) + Vector3(0, float(at[2]) * plate, 0),
				turn * n, Vector3.UP, Vector2(float(at[1]) * 1.75 * stud, float(at[3]) * plate * 0.8), ink)
	if not (at[4] as Array).is_empty():
		# On its top, read from behind it: where whoever placed it stands.
		var a: float = at[4][0]
		var b: float = at[4][1]
		var y := (float(at[2]) + float(at[3]) * 0.5) * plate + 0.001
		_word(on, tag(item), Vector3((a + b) * 0.5 * stud, y, 0), Vector3.UP, Vector3.RIGHT,
				Vector2(float(at[1]) * 1.75 * stud, (b - a) * 0.8 * stud), ink)


## `text` flat on a face: its middle at `at`, facing `n`, its top toward `up`,
## as big as fits `room`.
static func _word(on: Node3D, text: String, at: Vector3, n: Vector3, up: Vector3, room: Vector2, ink: Color) -> void:
	if not _words.has(text):
		var tm := TextMesh.new()
		tm.text = text
		tm.font_size = 32
		tm.pixel_size = 0.01
		tm.depth = 0.0
		tm.curve_step = 2.0
		@warning_ignore("confusable_local_declaration")
		var box := tm.get_aabb()
		_words[text] = [tm, box]
	var mesh: TextMesh = _words[text][0]
	var box: AABB = _words[text][1]
	if box.size.x <= 0.0 or box.size.y <= 0.0:
		return
	var k := minf(room.x / box.size.x, room.y / box.size.y)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = MineWiring._mat(ink, 0.7)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var b := Basis(up.cross(n), up, n)
	mi.transform = Transform3D(b.scaled(Vector3.ONE * k), at - b * (box.get_center() * k))
	on.add_child(mi)


## The name to show for the part looked at, or "": nothing for what is meant to
## be found out (a hidden button, a puzzle's stones, a generated trap room).
static func part_name(w, target: Dictionary) -> String:
	if not target.has("device") or not w.devices.has(target.device):
		return ""
	var c: Vector3i = target.device
	var item: StringName = w.devices[c].item
	if WiringSecret.is_secret(item) or PuzzleSites.is_part(item) or PuzzleSites.device_sealed(w, c) \
			or w.devices[c].has("site") or WiringDungeon.room_at(w, c) != 0:
		return ""
	return str(ItemCatalog.get_def(item).get("name", ""))


## Is `item` drawn as its placed self? Not what only looks like itself once it
## is laid: ItemIcons has its own models for those (a disguised brick is plain, a
## rail takes its shape and colour from its neighbours, spikes lie in the
## ground, a crumble tile hides its cracks, a release brick's body is the ground's, the display and some of a
## puzzle's stones are blank until set).
static func has_part_model(item: StringName) -> bool:
	return MineWiring.is_device(item) and not WiringSecret.is_secret(item) \
			and not item in [&"dial", &"clue_tile", &"water_gauge", &"statue", &"knight_tile"] \
			and not str(MineWiring.DEVICES[item].kind) in ["rail", "spikes", "release", "display", "crumble"]


## The part's shown meshes, each a plain MeshInstance3D straight under `into`,
## its front toward +x (a gate its back, where its sign is read, to the eye).
static func part_model(into: Node3D, item: StringName) -> void:
	var w := MineWiring.new()
	w._stud = BrickWorld.get_stud_metres()
	w._plate = BrickWorld.get_plate_metres()
	var node := w._device_node(Vector3i.ZERO, item, 0)
	var arm := node.get_node_or_null("Arm") as Node3D
	if arm != null:
		arm.rotation.x = deg_to_rad(-40.0)   # a lever off (MineWiring._show_device)
	_flatten(into, node, Transform3D(Basis(Vector3.UP, PI * 0.5) if is_gate(item) else Basis(), Vector3.ZERO))
	node.free()
	w.free()


static func _flatten(into: Node3D, n: Node, xf: Transform3D) -> void:
	for c in n.get_children():
		if not (c is Node3D) or not (c as Node3D).visible:
			continue
		var t := xf * (c as Node3D).transform
		var mi := c as MeshInstance3D
		if mi != null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var one := MeshInstance3D.new()
			one.mesh = mi.mesh
			one.material_override = mi.material_override
			if mi.has_meta("col"):
				# A turning piece: its shader turns it about its own node, which
				# a MultiMesh of icons has not. Plain, standing still.
				one.material_override = MineWiring._mat(mi.get_meta("col"), 0.6)
			one.transform = t
			into.add_child(one)
		_flatten(into, c, t)
