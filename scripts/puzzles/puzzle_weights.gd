class_name PuzzleWeights
extends RefCounted
## JUGS ON WEIGHT PLATES (Docs/MinePuzzles.md 4.7, 4.8, 19; the user,
## 2026-12-12: weight plates and jugs as one idea -- the weight on a plate is
## how much power it gives, a jug half full gives a little, full all of it, a
## player half; weights as a code).
##
## The weight plate is the wiring's (WiringSense, MineWiring.md 42.2: a stud
## square, a level 0-15 of the weight on it). This adds what stands on it
## (`on_top`) and the jug:
##
##   jug           a clay jug a stud square and a brick tall, for water or
##                 sand, by halves: RMB with a bucket pours a brick of water
##                 in (three tiles), RMB with sand puts one in; shift + RMB
##                 tips it out. Not both. On the ground or on a weight plate.
##
##                 empty 1, half water 5, full water 9, half sand 8, full 15
##                 a player (or a creature) WEIGHT_BODY = 7, half of 15
##
##   site "weights" weight plates in a row (2 / 3 / 4), most with an empty
##                 jug on them, one perhaps bare for the player to stand on;
##                 a number display beside each showing its weight, a tablet
##                 behind it naming the weight it wants; a well (a water
##                 source in a pit) and a heap of sand to dig. Weigh every
##                 plate to its number at once and hold it a second. Generated
##                 from a chosen filling (solvable, 2.4).
##
## Reaches the world only through `w` (MinePuzzles.md 11); the hand's item
## comes from the builder (`PuzzleSites.use_hand`, `hand_result`).

## Kept equal to WiringSense.WEIGHT_BODY (not named here: one way only).
const WEIGHT_BODY := 7
const JUG_EMPTY := 1
## Per half: water, sand.
const PART := {"water": 4, "sand": 7}
## Tiles of water a half takes from a bucket (a brick of water).
const WATER_TILES := 3
## The fillings a jug can have: [stuff, halves].
const FILLINGS := [["", 0], ["water", 1], ["water", 2], ["sand", 1], ["sand", 2]]
const HOLD := 10
const COL_JUG := Color(0.66, 0.4, 0.26)


static func is_kind(kind: String) -> bool:
	return kind == "weights"


static func jug_weight(stuff: String, parts: int) -> int:
	return JUG_EMPTY + parts * int(PART.get(stuff, 0))


## What a part standing on a plate weighs (0: nothing that counts). A
## pushable block or a statue counts as a body (the wiring's rule).
static func device_weight(d: Dictionary) -> int:
	match d.item:
		&"jug":
			if d.has("w"):
				return int(d.w)   # a sealed jug of a weigh-and-compare's (PuzzleCompare)
			return jug_weight(str(d.get("stuff", "")), int(d.get("parts", 0)))
		&"push_block", &"statue":
			return WEIGHT_BODY
	return 0


## The weight of the parts standing on the top of plate `c` (each once).
static func on_top(w, c: Vector3i) -> int:
	var d: Dictionary = w.devices[c]
	var top: int = c.y + int(w.plates_of(d.item))
	var seen := {}
	var total := 0
	for k in w.footprint(c, d.item, int(d.facing)):
		var dv = w._device_at(Vector3i(k.x, top, k.z))
		if dv != null and w.devices.has(dv) and (dv as Vector3i).y == top and not seen.has(dv):
			seen[dv] = true
			total += device_weight(w.devices[dv])
	return total


# --- the jug --------------------------------------------------------------------

## RMB on a jug: fill it from the hand (a bucket of water, sand), or tip it
## out (shift). Sets PuzzleSites.hand_result for the builder.
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	if d.has("w"):
		PuzzleSites.say(w, "[the jug is sealed -- weigh it against yours]")
		return false
	var stuff := str(d.get("stuff", ""))
	var parts := int(d.get("parts", 0))
	if how == "use2":
		if parts == 0:
			return false
		d.stuff = ""
		d.parts = 0
		PuzzleSites.say(w, "[you tip the jug out]")
		_changed(w, c)
		return true
	var hand: Dictionary = PuzzleSites.use_hand
	var what := ""
	if str(hand.get("kind", "")) == "bucket":
		what = "water"
	elif StringName(hand.get("id", &"")) == &"sand":
		what = "sand"
	if what == "":
		PuzzleSites.say(w, "[the jug: %s]" % describe(stuff, parts))
		return true
	if stuff != "" and stuff != what:
		PuzzleSites.say(w, "[it holds %s -- tip it out first]" % stuff)
		return false
	if parts >= 2:
		PuzzleSites.say(w, "[the jug is full]")
		return false
	if what == "water":
		var tiles := int(hand.get("tiles", 0))
		if tiles < WATER_TILES:
			PuzzleSites.say(w, "[the bucket is empty -- fill it at the well]")
			return false
		PuzzleSites.hand_result = {"tiles": tiles - WATER_TILES}
	else:
		PuzzleSites.hand_result = {"consume": 1}
	d.stuff = what
	d.parts = parts + 1
	PuzzleSites.say(w, "[you pour %s in -- %s]" % [what, describe(what, parts + 1)])
	_changed(w, c)
	return true


static func describe(stuff: String, parts: int) -> String:
	if parts <= 0:
		return "empty (weighs %d)" % JUG_EMPTY
	return "%s %s (weighs %d)" % ["half" if parts == 1 else "full of", stuff, jug_weight(stuff, parts)]


static func _changed(w, c: Vector3i) -> void:
	w._show_device(c)
	w._logic_dirty = true
	PuzzleSites.touched(w, c)


# --- the look ---------------------------------------------------------------------

static func build(w, root: Node3D, _item: StringName, box: AABB) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var cyl := CylinderMesh.new()
	cyl.top_radius = stud * 0.3
	cyl.bottom_radius = stud * 0.42
	cyl.height = box.size.y * 0.8
	var mi := MeshInstance3D.new()
	mi.mesh = cyl
	mi.material_override = w._mat(COL_JUG, 0.7)
	mi.position.y = cyl.height * 0.5
	root.add_child(mi)
	var neck := CylinderMesh.new()
	neck.top_radius = stud * 0.24
	neck.bottom_radius = stud * 0.2
	neck.height = plate * 0.5
	var ni := MeshInstance3D.new()
	ni.mesh = neck
	ni.material_override = w._mat(COL_JUG.darkened(0.2), 0.7)
	ni.position.y = cyl.height + neck.height * 0.5
	root.add_child(ni)
	var fill := MeshInstance3D.new()
	fill.name = "Fill"
	var disc := CylinderMesh.new()
	disc.top_radius = stud * 0.22
	disc.bottom_radius = stud * 0.22
	disc.height = plate * 0.12
	fill.mesh = disc
	fill.visible = false
	root.add_child(fill)
	var lab := Label3D.new()
	lab.name = "Weight"
	lab.font_size = 40
	lab.pixel_size = 0.004
	lab.outline_size = 8
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.position = Vector3(0, box.size.y + plate * 1.0, 0)
	root.add_child(lab)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var stuff := str(d.get("stuff", ""))
	var parts := int(d.get("parts", 0))
	var fill := node.get_node_or_null("Fill") as MeshInstance3D
	if fill != null:
		fill.visible = parts > 0
		var h: float = float(w.plates_of(&"jug")) * float(w._plate) * 0.8
		fill.position.y = h * (0.5 if parts == 1 else 0.98)
		fill.material_override = w._mat(Color(0.25, 0.55, 0.95) if stuff == "water" else Color(0.9, 0.8, 0.5), 0.3)
	var lab := node.get_node_or_null("Weight") as Label3D
	if lab != null:
		# The weight in figures and the stuff in a letter (not only a colour).
		lab.text = "%d%s" % [jug_weight(stuff, parts), "" if parts == 0 else (" W" if stuff == "water" else " S")]
		if d.has("w"):
			lab.text = "?"   # sealed: its weight is the puzzle


static func readout(d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if d.has("w"):
		out.append("a sealed jug: its weight is hidden")
		return out
	out.append("the jug: %s" % describe(str(d.get("stuff", "")), int(d.get("parts", 0))))
	out.append("RMB with a bucket: water in; with sand: sand in; shift+RMB: tip it out")
	return out


# --- the site ---------------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := int(s.difficulty)
	var n: int = [2, 3, 4][clampi(dif, 0, 2)]
	var plan: Array = []
	for attempt in 40:
		plan = []
		for i in n:
			var f: Array = FILLINGS[rng.randi_range(0, FILLINGS.size() - 1)]
			plan.append({"stuff": f[0], "parts": int(f[1]), "player": false})
		# Perhaps one plate is the player's: bare, they stand on it.
		if rng.randf() < 0.6:
			plan[rng.randi_range(0, n - 1)] = {"stuff": "", "parts": 0, "player": true}
		# Not every plate an empty jug.
		if plan.any(func(p): return int(p.parts) > 0 or bool(p.player)):
			break
	var targets: Array = []
	for p in plan:
		targets.append(WEIGHT_BODY if bool(p.player) else jug_weight(p.stuff, p.parts))
	s.data = {"targets": targets, "plan": plan, "held": 0, "wet": []}
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	@warning_ignore("integer_division")
	var u0: int = (PuzzleSites.SIZE - (n * 4 - 3)) / 2
	for i in n:
		var u := u0 + i * 4
		var pc: Vector3i = PuzzleSites.at(w, s, u, 7)
		PuzzleSites._put(w, s, pc, &"weight_plate", 0, 0, {"k": i})
		if not bool(plan[i].player):
			PuzzleSites._put(w, s, pc + Vector3i(0, 1, 0), &"jug", 0, 0, {"k": i, "stuff": "", "parts": 0})
		# Its weight shown beside it (the wiring's number display, facing the
		# solve brick, the stud behind the plate).
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 8), &"number_display", back, 0, {"k": i})
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 11), &"clue_tile", back, 0,
				{"text": "WEIGH\n%d%s" % [int(targets[i]), "\n(STAND HERE)" if bool(plan[i].player) else ""]})
	supplies(w, s, Vector2i(2, 15), Vector2i(15, 15))
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 7, 1), &"clue_tile", back, 0,
			{"text": "WEIGH EVERY PLATE TO ITS NUMBER.\nA JUG HOLDS WATER OR SAND BY HALVES.\nYOU WEIGH %d. BRING A BUCKET." % WEIGHT_BODY})


## The well (a pit a course deep, 2 x 2 studs, water sources in it; its
## cells kept in s.data.wet for the reset to take) with its corner at site
## stud `well`, and a heap of sand to dig (3 x 2 studs, two bricks high) at
## `sand`. A weights site's and a weigh-and-compare site's.
static func supplies(w, s: Dictionary, well: Vector2i, sand_at: Vector2i) -> void:
	var wl := PuzzleSites.at(w, s, well.x, well.y, -3)
	var wh := PuzzleSites.at(w, s, well.x + 1, well.y + 1, -1)
	var wlo := PuzzleSites._min(wl, wh)
	var whi := PuzzleSites._max(wl, wh)
	w._edited(w.clear_fn.call(wlo, whi))
	w._edited(w.lay_fn.call(wlo - Vector3i(0, 3, 0), Vector3i(whi.x, wlo.y - 1, whi.z), PuzzleSites.temple_material()))
	var wet: Array = []
	for x in range(wlo.x, whi.x + 1):
		for z in range(wlo.z, whi.z + 1):
			var cell := Vector3i(x, floori(wlo.y / 3.0), z)
			PuzzleAqueduct._pour(w, cell, BrickFluid.WATER)
			wet.append(PuzzleSites._v(cell))
	s.data.wet = wet
	var sand := Array(BrickTerrain.material_names()).find("sand")
	var sl := PuzzleSites.at(w, s, sand_at.x, sand_at.y)
	var sh := PuzzleSites.at(w, s, sand_at.x + 2, sand_at.y + 1, 5)
	w._edited(w.lay_fn.call(PuzzleSites._min(sl, sh), PuzzleSites._max(sl, sh), sand if sand > 0 else PuzzleSites.temple_material()))


static func plate_of(w, s: Dictionary, i: int) -> Vector3i:
	return _part(w, s, &"weight_plate", i)


static func jug_of(w, s: Dictionary, i: int) -> Vector3i:
	return _part(w, s, &"jug", i)


static func _part(w, s: Dictionary, item: StringName, i: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == item and int(w.devices[c].get("k", -1)) == i:
			return c
	return Vector3i(1 << 30, 0, 0)


## Each tick (the plates are the wiring's sensors): every plate at its number
## counts up; HOLD ticks of it solves the site.
static func tend(w, s: Dictionary) -> void:
	var targets: Array = s.data.get("targets", [])
	var all := not targets.is_empty()
	for i in targets.size():
		var c := plate_of(w, s, i)
		all = all and w.devices.has(c) and int(w.devices[c].out) == int(targets[i])
	s.data.held = int(s.data.get("held", 0)) + 1 if all else 0
	if int(s.data.held) >= HOLD:
		s.dirty = true


static func check(_w, s: Dictionary) -> bool:
	return int(s.data.get("held", 0)) >= HOLD


## Per plate: what its jug holds, and whether the player stands there.
static func solution(s: Dictionary) -> Array:
	return (s.data.get("plan", []) as Array).map(func(p): return [str(p.stuff), int(p.parts), bool(p.player)])
