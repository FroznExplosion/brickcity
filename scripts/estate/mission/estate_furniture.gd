class_name EstateFurniture
extends RefCounted
## The relic mission's possessable furniture (Docs/HauntRun.md 10.7, 12.6):
## the garden's, the foyer's, the guards' and the boss's, as brick builds.
## HauntFurniture has the first room's five (chair, table, lamp, bookcase,
## piano) and reads these through `HauntFurniture.recipe` like its own.
##
## Shipped as JSON in content/estate/builds/furniture/<id>.json, written from
## this code by `estate_mission_furniture_probe -- --write`; the JSON is what
## the workshop opens and what a player's or a mod's copy overrides. The code
## here is the source the JSON was made from, and the fallback.
##
## Grid as HauntFurniture's: studs across (x, z), plates up (y; a brick is 3).

const IDS := [&"gnome", &"fence_post", &"tombstone", &"wheelbarrow",
		&"coat_rack", &"umbrella_stand", &"portrait", &"chandelier",
		&"armchair", &"plates", &"grandfather_clock", &"wardrobe", &"barrel", &"boiler"]

const WEIGHT := {
	&"gnome": PossessablePropData.Weight.LIGHT,
	&"fence_post": PossessablePropData.Weight.LIGHT,
	&"tombstone": PossessablePropData.Weight.MEDIUM,
	&"wheelbarrow": PossessablePropData.Weight.MEDIUM,
	&"coat_rack": PossessablePropData.Weight.LIGHT,
	&"umbrella_stand": PossessablePropData.Weight.LIGHT,
	&"portrait": PossessablePropData.Weight.LIGHT,
	&"chandelier": PossessablePropData.Weight.MEDIUM,
	&"armchair": PossessablePropData.Weight.MEDIUM,
	&"plates": PossessablePropData.Weight.LIGHT,
	&"grandfather_clock": PossessablePropData.Weight.HEAVY,
	&"wardrobe": PossessablePropData.Weight.HEAVY,
	&"barrel": PossessablePropData.Weight.MEDIUM,
	&"boiler": PossessablePropData.Weight.HEAVY,
}

## Where each one is met and what it is for (HauntRun.md 10.1, 10.3, 10.5).
## role: melee / thrower / exploder (an archetype), or special / boss / trap.
const USE := {
	&"gnome": {"where": "garden", "role": "melee"},
	&"fence_post": {"where": "garden", "role": "melee"},
	&"tombstone": {"where": "garden", "role": "melee"},
	&"wheelbarrow": {"where": "garden", "role": "melee"},
	&"coat_rack": {"where": "foyer", "role": "melee"},
	&"umbrella_stand": {"where": "foyer", "role": "melee"},
	&"portrait": {"where": "foyer", "role": "thrower"},
	&"chandelier": {"where": "foyer", "role": "exploder"},
	&"armchair": {"where": "library", "role": "special"},       # the Mimic
	&"plates": {"where": "dining", "role": "thrower"},
	&"grandfather_clock": {"where": "parlour", "role": "trap"}, # the noise trap
	&"wardrobe": {"where": "nursery", "role": "special"},       # the Hangman's
	&"barrel": {"where": "cellar", "role": "exploder"},
	&"boiler": {"where": "portal", "role": "boss"},
}


static func make(id: StringName) -> BuildRecipe:
	if not id in IDS:
		return null
	var r := BuildRecipe.new()
	r.name = "Estate %s" % String(id).capitalize()
	r.kind = "furniture"
	r.meta = {"haunt": String(id), "pack": "estate", "where": USE[id].where, "role": USE[id].role}
	match id:
		&"gnome": _gnome(r)
		&"fence_post": _fence_post(r)
		&"tombstone": _tombstone(r)
		&"wheelbarrow": _wheelbarrow(r)
		&"coat_rack": _coat_rack(r)
		&"umbrella_stand": _umbrella_stand(r)
		&"portrait": _portrait(r)
		&"chandelier": _chandelier(r)
		&"armchair": _armchair(r)
		&"plates": _plates(r)
		&"grandfather_clock": _clock(r)
		&"wardrobe": _wardrobe(r)
		&"barrel": _barrel(r)
		&"boiler": _boiler(r)
	return r


static func _c(word: String, fallback: int) -> int:
	return HauntFurniture.colour(word, fallback)


## `courses` bricks of `part` stacked from plate `y`.
static func _stack(r: BuildRecipe, part: String, x: int, z: int, y: int, courses: int, col: int) -> void:
	for i in courses:
		r.add(part, Vector3i(x, y + i * 3, z), col)


## A red-hatted garden gnome on a green base.
static func _gnome(r: BuildRecipe) -> void:
	r.add("plate_2x2", Vector3i(0, 0, 0), _c("green", 2))
	_stack(r, "brick_2x2", 0, 0, 1, 2, _c("blue", 8))
	r.add("brick_2x2", Vector3i(0, 7, 0), _c("white", 0))       # the beard and face
	r.add("plate_2x2", Vector3i(0, 10, 0), _c("red", 4))
	_stack(r, "round_1x1", 0, 0, 11, 2, _c("red", 4))           # the hat


## A white picket post with a rail stub and a cap.
static func _fence_post(r: BuildRecipe) -> void:
	var w := _c("white", 0)
	r.add("plate_2x2", Vector3i(0, 0, 0), _c("gray", 7))
	_stack(r, "brick_1x1", 0, 0, 1, 5, w)
	r.add("plate_1x2_x", Vector3i(0, 16, 0), w)
	r.add("round_1x1", Vector3i(0, 17, 0), w)
	r.add("round_1x1", Vector3i(1, 17, 0), w)


## A grey slab on a dark plinth, rounded at the top corners.
static func _tombstone(r: BuildRecipe) -> void:
	var g := _c("gray", 7)
	r.add("plate_2x4_x", Vector3i(0, 0, 0), _c("black", 3))
	_stack(r, "brick_1x4_x", 0, 1, 1, 4, g)
	r.add("brick_1x2_x", Vector3i(1, 13, 1), g)
	r.add("round_1x1", Vector3i(0, 13, 1), g)
	r.add("round_1x1", Vector3i(3, 13, 1), g)


## A brown tray on a wheel and two legs, handles out the back.
static func _wheelbarrow(r: BuildRecipe) -> void:
	var b := _c("brown", 16)
	r.add("round_2x2", Vector3i(1, 0, 0), _c("black", 3))       # the wheel
	r.add("brick_1x1", Vector3i(0, 0, 4), b)
	r.add("brick_1x1", Vector3i(3, 0, 4), b)
	r.add("plate_4x6_z", Vector3i(0, 3, 0), b)
	r.add("brick_1x6_z", Vector3i(0, 4, 0), b)
	r.add("brick_1x6_z", Vector3i(3, 4, 0), b)
	r.add("brick_1x2_x", Vector3i(1, 4, 0), b)
	r.add("plate_1x4_z", Vector3i(0, 7, 3), b)
	r.add("plate_1x4_z", Vector3i(3, 7, 3), b)
	r.add("brick_1x2_z", Vector3i(0, 8, 6), _c("black", 3))     # the handles
	r.add("brick_1x2_z", Vector3i(3, 8, 6), _c("black", 3))


## A tall pole on a heavy foot, hooks crossing at the top.
static func _coat_rack(r: BuildRecipe) -> void:
	var b := _c("brown", 16)
	r.add("plate_4x4", Vector3i(0, 0, 0), _c("black", 3))
	_stack(r, "brick_1x1", 1, 1, 1, 7, b)
	r.add("plate_1x4_x", Vector3i(0, 22, 1), b)
	r.add("plate_1x4_z", Vector3i(1, 23, 0), b)
	r.add("round_1x1", Vector3i(0, 23, 1), _c("red", 4))       # a hat on a hook


## A square pot two bricks high, two handles sticking out of it.
static func _umbrella_stand(r: BuildRecipe) -> void:
	var p := _c("blue", 8)
	r.add("plate_4x4", Vector3i(0, 0, 0), p)
	for c in 2:
		var y := 1 + c * 3
		r.add("brick_1x4_x", Vector3i(0, y, 0), p)
		r.add("brick_1x4_x", Vector3i(0, y, 3), p)
		r.add("brick_1x2_z", Vector3i(0, y, 1), p)
		r.add("brick_1x2_z", Vector3i(3, y, 1), p)
	_stack(r, "brick_1x1", 1, 1, 1, 3, _c("black", 3))
	r.add("round_1x1", Vector3i(1, 10, 1), _c("red", 4))
	_stack(r, "brick_1x1", 2, 2, 1, 2, _c("black", 3))
	r.add("round_1x1", Vector3i(2, 7, 2), _c("yellow", 6))


## A gilt frame one stud deep round a dark canvas.
static func _portrait(r: BuildRecipe) -> void:
	var gold := _c("yellow", 6)
	var dark := _c("black", 3)
	r.add("brick_1x6_x", Vector3i(0, 0, 0), gold)
	for c in 2:
		var y := 3 + c * 3
		r.add("brick_1x1", Vector3i(0, y, 0), gold)
		r.add("brick_1x4_x", Vector3i(1, y, 0), dark if c == 0 else _c("red", 4))
		r.add("brick_1x1", Vector3i(5, y, 0), gold)
	r.add("brick_1x6_x", Vector3i(0, 9, 0), gold)


## A dark ring of candles on a chain: it hangs, and goes off when broken.
static func _chandelier(r: BuildRecipe) -> void:
	var dark := _c("black", 3)
	r.add("plate_4x4", Vector3i(1, 0, 1), dark)
	r.add("plate_6x6", Vector3i(0, 1, 0), dark)
	for at in [Vector2i(0, 0), Vector2i(5, 0), Vector2i(0, 5), Vector2i(5, 5), Vector2i(0, 2), Vector2i(5, 3)]:
		r.add("round_1x1", Vector3i(at.x, 2, at.y), _c("yellow", 6))
	_stack(r, "brick_1x1", 2, 2, 2, 3, dark)
	_stack(r, "brick_1x1", 3, 3, 2, 3, dark)


## A deep red armchair: the Mimic plays dead in it (HauntRun.md 10.3).
static func _armchair(r: BuildRecipe) -> void:
	var red := _c("red", 4)
	var b := _c("brown", 16)
	for leg in [Vector2i(0, 0), Vector2i(5, 0), Vector2i(0, 5), Vector2i(5, 5)]:
		r.add("brick_1x1", Vector3i(leg.x, 0, leg.y), b)
	r.add("plate_6x6", Vector3i(0, 3, 0), red)
	r.add("brick_2x4_x", Vector3i(1, 4, 0), red)                # the cushion
	r.add("brick_2x4_x", Vector3i(1, 4, 2), red)
	for c in 2:
		r.add("brick_1x6_z", Vector3i(0, 4 + c * 3, 0), red)    # the arms
		r.add("brick_1x6_z", Vector3i(5, 4 + c * 3, 0), red)
	_stack(r, "brick_1x4_x", 1, 5, 4, 4, red)                   # the back
	_stack(r, "brick_1x4_x", 1, 4, 4, 4, red)
	r.add("plate_1x6_x", Vector3i(0, 16, 5), b)
	r.add("plate_1x6_x", Vector3i(0, 16, 4), b)


## A short stack of dining plates and a cup: a thrower's cluster.
static func _plates(r: BuildRecipe) -> void:
	var w := _c("white", 0)
	for i in 4:
		r.add("plate_2x2", Vector3i(0, i, 0), w)
	r.add("plate_2x2", Vector3i(0, 4, 0), _c("blue", 8))
	r.add("round_1x1", Vector3i(0, 5, 0), w)


## The grandfather clock: break it and it strikes, waking the floor (10.3).
static func _clock(r: BuildRecipe) -> void:
	var b := _c("brown", 16)
	_stack(r, "brick_2x4_x", 0, 0, 0, 2, b)
	for c in 4:
		var y := 6 + c * 3
		r.add("brick_1x4_x", Vector3i(0, y, 1), b)
		if c == 3:
			r.add("brick_1x1", Vector3i(0, y, 0), b)
			r.add("brick_1x2_x", Vector3i(1, y, 0), _c("white", 0))   # the face
			r.add("brick_1x1", Vector3i(3, y, 0), b)
		else:
			r.add("brick_1x1", Vector3i(0, y, 0), b)
			r.add("brick_1x1", Vector3i(3, y, 0), b)
	r.add("brick_1x2_x", Vector3i(1, 6, 0), _c("yellow", 6))      # the pendulum
	r.add("plate_2x4_x", Vector3i(0, 18, 0), b)
	r.add("brick_1x2_x", Vector3i(1, 19, 0), b)
	r.add("brick_1x2_x", Vector3i(1, 19, 1), b)


## A tall wardrobe, hollow: the Hangman waits in it (10.3).
static func _wardrobe(r: BuildRecipe) -> void:
	var b := _c("brown", 16)
	var dark := _c("black", 3)
	_wardrobe_floor(r, 0, dark)
	for c in 6:
		var y := 1 + c * 3
		r.add("brick_1x6_x", Vector3i(0, y, 2), b)
		r.add("brick_1x2_z", Vector3i(0, y, 0), b)
		r.add("brick_1x2_z", Vector3i(5, y, 0), b)
		r.add("brick_1x4_x", Vector3i(1, y, 0), dark if c % 2 == 0 else b)
	_wardrobe_floor(r, 19, b)
	r.add("round_1x1", Vector3i(2, 20, 0), _c("yellow", 6))       # a finial


## Three studs deep, six wide, bonded front to back: a front row and a 2-deep band.
static func _wardrobe_floor(r: BuildRecipe, y: int, col: int) -> void:
	r.add("plate_1x6_x", Vector3i(0, y, 0), col)
	r.add("plate_2x4_x", Vector3i(0, y, 1), col)
	r.add("plate_2x2", Vector3i(4, y, 1), col)


## A round-ish barrel with dark hoops: a cellar exploder (10.1 beat 4).
static func _barrel(r: BuildRecipe) -> void:
	var b := _c("brown", 16)
	var hoop := _c("black", 3)
	r.add("plate_4x4", Vector3i(0, 0, 0), hoop)
	for c in 3:
		var y := 1 + c * 3
		var col := hoop if c == 1 else b
		r.add("brick_1x2_x", Vector3i(1, y, 0), col)
		r.add("brick_1x2_x", Vector3i(1, y, 3), col)
		r.add("brick_1x2_z", Vector3i(0, y, 1), col)
		r.add("brick_1x2_z", Vector3i(3, y, 1), col)
	r.add("plate_4x4", Vector3i(0, 10, 0), hoop)


## The boiler: the boss round's shell, an iron drum with a chimney (10.5).
static func _boiler(r: BuildRecipe) -> void:
	var iron := _c("black", 3)
	var rust := _c("red", 4)
	r.add("plate_8x8", Vector3i(0, 0, 0), iron)
	for c in 6:
		var y := 1 + c * 3
		var col := rust if c % 2 == 1 else iron
		r.add("brick_1x6_x", Vector3i(1, y, 0), col)
		r.add("brick_1x6_x", Vector3i(1, y, 7), col)
		r.add("brick_1x6_z", Vector3i(0, y, 1), col)
		r.add("brick_1x6_z", Vector3i(7, y, 1), col)
	r.add("plate_8x8", Vector3i(0, 19, 0), iron)
	_stack(r, "brick_2x2", 3, 3, 20, 4, iron)
	r.add("round_2x2", Vector3i(3, 32, 3), rust)
