class_name DefenseBuilds
extends RefCounted
## The defense scene's brick builds, as recipes (Docs/Defense.md 6, 7): the wall,
## the kinetic towers' brick columns, the plasma ward's posts, the trapper's
## column and the core. The shipped files
## (content/base/builds/defense/<id>.json) are written from these by
## tools/make/make_defense_builds.gd; the scene loads the file (so the workshop
## or a mod can change it) and falls back to these.
##
## Cells are studs across, plates up: a brick is 3 plates. Every build starts at
## cell zero; DefenseBuild centres its footprint on the item.

const IDS := [&"wall", &"blaster", &"cannon", &"core", &"ward", &"trapper"]

## Filament colours (brick_grid.h FILAMENT_PALETTE).
const WHITE := 0
const GREY := 2
const DARK_GREY := 3
const RED := 4
const ORANGE := 5
const YELLOW := 6
const BLUE := 8
const DARK_RED := 16
const CYAN := 46
const PURPLE := 50


static func make(id: StringName) -> BuildRecipe:
	var r := BuildRecipe.new()
	r.name = "Defense %s" % String(id).capitalize()
	r.kind = "building"
	r.meta = {"defense": String(id)}
	match id:
		&"wall":
			_wall(r)
		&"blaster":
			_blaster(r)
		&"cannon":
			_cannon(r)
		&"core":
			_core(r)
		&"ward":
			_ward(r)
		&"trapper":
			_trapper(r)
		_:
			return null
	return r


## Does a build have a key course -- its top course, which a turret's gun
## stands on? A turret whose top course is gone is dead (DefenseBuild).
static func has_key(id: StringName) -> bool:
	return id == &"blaster" or id == &"cannon" or id == &"trapper"


## 8 studs long, 2 deep, 4 courses in running bond.
static func _wall(r: BuildRecipe) -> void:
	for course in 4:
		var y := course * 3
		var c := RED if course % 2 == 0 else DARK_RED
		if course % 2 == 0:
			r.add("brick_2x4_x", Vector3i(0, y, 0), c)
			r.add("brick_2x4_x", Vector3i(4, y, 0), c)
		else:
			r.add("brick_2x2", Vector3i(0, y, 0), c)
			r.add("brick_2x4_x", Vector3i(2, y, 0), c)
			r.add("brick_2x2", Vector3i(6, y, 0), c)


## A 4x4 foot, two crossed courses, a 2x2 column, a blue top course.
static func _blaster(r: BuildRecipe) -> void:
	r.add("plate_4x4", Vector3i(0, 0, 0), DARK_GREY)
	r.add("brick_2x4_x", Vector3i(0, 1, 0), GREY)
	r.add("brick_2x4_x", Vector3i(0, 1, 2), GREY)
	r.add("brick_2x4_z", Vector3i(0, 4, 0), GREY)
	r.add("brick_2x4_z", Vector3i(2, 4, 0), GREY)
	r.add("brick_2x2", Vector3i(1, 7, 1), GREY)
	r.add("brick_2x2", Vector3i(1, 10, 1), GREY)
	r.add("brick_2x2", Vector3i(1, 13, 1), BLUE)


## A 6x6 foot, two crossed courses, a 4x4 orange block on top.
static func _cannon(r: BuildRecipe) -> void:
	r.add("plate_6x6", Vector3i(0, 0, 0), DARK_GREY)
	for z in [0, 2, 4]:
		r.add("brick_2x4_x", Vector3i(0, 1, z), GREY)
		r.add("brick_2x2", Vector3i(4, 1, z), GREY)
	for x in [0, 2, 4]:
		r.add("brick_2x4_z", Vector3i(x, 4, 0), GREY)
		r.add("brick_2x2", Vector3i(x, 4, 4), GREY)
	r.add("brick_2x4_x", Vector3i(1, 7, 1), ORANGE)
	r.add("brick_2x4_x", Vector3i(1, 7, 3), ORANGE)
	r.add("brick_2x4_z", Vector3i(1, 10, 1), ORANGE)
	r.add("brick_2x4_z", Vector3i(3, 10, 1), ORANGE)


## A stepped tower on a 10x10 plate: 8x8 white, 6x6 white, 4x4 yellow.
static func _core(r: BuildRecipe) -> void:
	r.add("plate_10x10", Vector3i(0, 0, 0), DARK_GREY)
	var y := 1
	for course in 4:
		if course % 2 == 0:
			for z in [1, 3, 5, 7]:
				r.add("brick_2x4_x", Vector3i(1, y, z), WHITE)
				r.add("brick_2x4_x", Vector3i(5, y, z), WHITE)
		else:
			for x in [1, 3, 5, 7]:
				r.add("brick_2x4_z", Vector3i(x, y, 1), WHITE)
				r.add("brick_2x4_z", Vector3i(x, y, 5), WHITE)
		y += 3
	for course in 3:
		for z in [2, 4, 6]:
			if course % 2 == 0:
				r.add("brick_2x4_x", Vector3i(2, y, z), WHITE)
				r.add("brick_2x2", Vector3i(6, y, z), WHITE)
			else:
				r.add("brick_2x2", Vector3i(2, y, z), WHITE)
				r.add("brick_2x4_x", Vector3i(4, y, z), WHITE)
		y += 3
	r.add("brick_2x4_x", Vector3i(3, y, 3), YELLOW)
	r.add("brick_2x4_x", Vector3i(3, y, 5), YELLOW)
	y += 3
	r.add("brick_2x4_z", Vector3i(3, y, 3), YELLOW)
	r.add("brick_2x4_z", Vector3i(5, y, 3), YELLOW)


## The Plasma Ward's frame: 8 studs long like the wall, two 2x2 posts four
## bricks high at its ends and a cyan lintel over them. The screen between the
## posts is plasma, not bricks (DefenseLooks.plasma_sheet).
static func _ward(r: BuildRecipe) -> void:
	for course in 4:
		r.add("brick_2x2", Vector3i(0, course * 3, 0), DARK_GREY)
		r.add("brick_2x2", Vector3i(6, course * 3, 0), DARK_GREY)
	r.add("brick_2x4_x", Vector3i(0, 12, 0), CYAN)
	r.add("brick_2x4_x", Vector3i(4, 12, 0), CYAN)


## The Plasma Trapper's column: a 4x4 foot, two crossed purple courses, a black
## 2x2 column and a cyan top course the vacuum head stands on.
static func _trapper(r: BuildRecipe) -> void:
	r.add("plate_4x4", Vector3i(0, 0, 0), DARK_GREY)
	r.add("brick_2x4_x", Vector3i(0, 1, 0), PURPLE)
	r.add("brick_2x4_x", Vector3i(0, 1, 2), PURPLE)
	r.add("brick_2x4_z", Vector3i(0, 4, 0), PURPLE)
	r.add("brick_2x4_z", Vector3i(2, 4, 0), PURPLE)
	r.add("brick_2x2", Vector3i(1, 7, 1), 1)
	r.add("brick_2x2", Vector3i(1, 10, 1), 1)
	r.add("brick_2x2", Vector3i(1, 13, 1), CYAN)
