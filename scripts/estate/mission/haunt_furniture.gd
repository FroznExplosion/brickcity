class_name HauntFurniture
extends RefCounted
## The haunted house's furniture as brick builds (Docs/HauntRun.md 2, 10.3): what
## a ghost possesses in the house, and the plain furniture around it. Ordinary
## BuildRecipe builds, so the building workshop opens and edits them.
##
## Read in this order (as DefenseBricks.recipe does): the player's own
## (`user://library/builds/haunt/<id>.json`), a content pack's
## (`builds/haunt/<id>.json`, a mod over the game), else the recipe in code here.
##
## Grid: studs across (x, z), plates up (y; a brick is 3 plates). A build's
## origin is the low corner of its footprint; whoever lays it centres it.

const IDS := [&"chair", &"table", &"lamp", &"bookcase", &"piano"]

## How heavy each one is (PossessablePropData.Weight): what it takes to break it,
## how high it hovers, how slowly it wobbles.
const WEIGHT := {
	&"chair": PossessablePropData.Weight.LIGHT,
	&"lamp": PossessablePropData.Weight.LIGHT,
	&"table": PossessablePropData.Weight.MEDIUM,
	&"bookcase": PossessablePropData.Weight.HEAVY,
	&"piano": PossessablePropData.Weight.HEAVY,
}

## Object health per brick: a chair of ~14 bricks takes about the defense's
## light brick (100); the gun's ~400 a second breaks it in a third of a second.
const HP_PER_BRICK := 7.0
## The least a piece takes, however few bricks it has.
const MIN_HP := 60.0


static func recipe(id: StringName) -> BuildRecipe:
	var rel := "builds/haunt/%s.json" % id
	var path := UserPaths.LIBRARY + rel
	if not FileAccess.file_exists(path):
		path = ContentPacks.resolve(rel)
	# The mission's furniture (EstateFurniture) ships in a pack's
	# builds/furniture/; a player's own copy goes in builds/haunt/ as above.
	if path.is_empty() and id in EstateFurniture.IDS:
		path = ContentPacks.resolve("builds/furniture/%s.json" % id)
	if not path.is_empty():
		var r := BuildRecipe.load_from(path)
		if r != null and not r.is_empty():
			return r
	var made := make(id)
	return made if made != null else EstateFurniture.make(id)


## How heavy a piece is (PossessablePropData.Weight), this room's or the mission's.
static func weight_of(id: StringName) -> int:
	if WEIGHT.has(id):
		return WEIGHT[id]
	return EstateFurniture.WEIGHT.get(id, PossessablePropData.Weight.MEDIUM)


static func make(id: StringName) -> BuildRecipe:
	var r := BuildRecipe.new()
	r.name = "Haunt %s" % String(id).capitalize()
	r.kind = "furniture"
	r.meta = {"haunt": String(id)}
	match id:
		&"chair":
			_chair(r)
		&"table":
			_table(r)
		&"lamp":
			_lamp(r)
		&"bookcase":
			_bookcase(r)
		&"piano":
			_piano(r)
		_:
			return null
	return r


## The palette's first colour whose name holds `word` (BuildDoors' way of
## finding a brown), else `fallback`.
static func colour(word: String, fallback: int) -> int:
	if _colours.has(word):
		return _colours[word]
	var out := fallback
	for i in 256:
		var n := BrickWorld.get_material_colour_name(0, i).to_lower()
		if n.is_empty():
			continue
		if n.contains(word):
			out = i
			break
	_colours[word] = out
	return out


static var _colours := {}


static func _wood() -> int:
	return colour("brown", 16)


static func _dark() -> int:
	return colour("black", 3)


## Four 1x1 legs two bricks high, a 4x4 seat, a back three courses high.
static func _chair(r: BuildRecipe) -> void:
	var w := _wood()
	for leg in [Vector2i(0, 0), Vector2i(3, 0), Vector2i(0, 3), Vector2i(3, 3)]:
		r.add("brick_1x1", Vector3i(leg.x, 0, leg.y), w)
		r.add("brick_1x1", Vector3i(leg.x, 3, leg.y), w)
	r.add("plate_4x4", Vector3i(0, 6, 0), colour("red", 4))
	for c in 3:
		r.add("brick_1x4_x", Vector3i(0, 7 + c * 3, 0), w)


## A 6x6 top on a 2x2 column, on a 4x4 foot.
static func _table(r: BuildRecipe) -> void:
	var w := _wood()
	r.add("plate_4x4", Vector3i(1, 0, 1), w)
	for c in 3:
		r.add("brick_2x2", Vector3i(2, 1 + c * 3, 2), w)
	r.add("plate_6x6", Vector3i(0, 10, 0), w)
	r.add("tile_2x2", Vector3i(1, 11, 1), colour("white", 0))


## A standing lamp: a round-ish foot, a thin pole, a shade.
static func _lamp(r: BuildRecipe) -> void:
	r.add("plate_2x2", Vector3i(1, 0, 1), _dark())
	for c in 5:
		r.add("brick_1x1", Vector3i(1, 1 + c * 3, 1), _dark())
	r.add("plate_4x4", Vector3i(0, 16, 0), colour("yellow", 6))
	r.add("brick_2x2", Vector3i(1, 17, 1), colour("yellow", 6))


## Four levels: two sides, a full-width shelf on them, books between the
## sides on each shelf but the bottom.
static func _bookcase(r: BuildRecipe) -> void:
	var w := _wood()
	var books := [colour("red", 4), colour("blue", 8), colour("green", 2), colour("yellow", 6)]
	for level in 4:
		var y: int = level * 4
		r.add("brick_1x2_z", Vector3i(0, y, 0), w)
		r.add("brick_1x2_z", Vector3i(5, y, 0), w)
		if level > 0:
			for i in 4:
				r.add("brick_1x1", Vector3i(1 + i, y, 1), books[(i + level) % books.size()])
		r.add("plate_1x6_x", Vector3i(0, y + 3, 0), w)
		r.add("plate_1x6_x", Vector3i(0, y + 3, 1), w)


## An upright piano: a black body on legs, a keyboard ledge in white.
static func _piano(r: BuildRecipe) -> void:
	var k := _dark()
	for c in 2:
		r.add("brick_1x2_z", Vector3i(0, c * 3, 1), k)
		r.add("brick_1x2_z", Vector3i(7, c * 3, 1), k)
	r.add("plate_2x8_x", Vector3i(0, 6, 1), k)
	r.add("tile_1x8_x", Vector3i(0, 7, 1), colour("white", 0))
	for c in 3:
		r.add("brick_1x4_x", Vector3i(0, 7 + c * 3, 2), k)
		r.add("brick_1x4_x", Vector3i(4, 7 + c * 3, 2), k)
	r.add("plate_2x8_x", Vector3i(0, 16, 1), k)
