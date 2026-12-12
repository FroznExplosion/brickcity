extends SceneTree

## The relic mission's house layout read from a house build's marks
## (MissionHouse.read_layout, Docs/HauntRun.md 12.10), headless, no scene.
##
##     godot --headless --path . --script tools/probes/estate_layout_probe.gd
##
## What each check is for:
##   box        with no build, the house gives what the box house always gave
##              (its constants): the mission runs unchanged on it.
##   rooms      a build's room marks become floor boxes in the world, placed
##              by the build's transform; doorways belong to the rooms they
##              stand in; the entry act is walking into the entry room.
##   points     checkpoints, the start, the triggers, the Seal's frame, the
##              portal and the barred doors come from point marks, moved by
##              the transform.
##   lanes      lane doors and their markers (in `order`) make each stand's
##              lanes, with the round each opens.
##   pieces     room marks' `piece` and the furniture's `guard` / `archetype`
##              make the pieces' rooms, their guards and the residents.
##   gap        the rebuild gap's bricks, bottom up, are what the players lay
##              back; its centre, reach and the floor above follow the panel.
##   missing    a mark the build lacks keeps the box house's value and is
##              named, so an author sees what is left to place.

var _pass := 0
var _fail := 0


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _init() -> void:
	_box()
	_build()
	_missing()
	print("[estate-layout] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _box() -> void:
	var h := MissionHouse.new()
	_ok("box: fields are the box house's constants",
			h.frame == MissionHouse.FRAME and h.portal == MissionHouse.PORTAL
			and h.stair_id == MissionHouse.STAIR_ID and h.player_start == MissionHouse.PLAYER_START
			and h.piece_rooms == MissionHouse.PIECE_ROOMS and not h.from_build)
	_ok("box: entry is the porch line",
			h.entered(Vector3(0, 0, MissionHouse.PORCH_Z - 1)) and not h.entered(Vector3(0, 0, MissionHouse.PORCH_Z + 1)))
	_ok("box: residents of the five waking rooms", h.residents.size() == 5 and (h.residents.foyer as Array).size() == 4)
	_ok("box: lanes are the box house's", h.holdout_lanes().size() == 3 and h.defense_lanes().size() == 3)
	_ok("box: the gap is the attic stair", h.gap_recipe().size() == MissionHouse.stair_recipe().size())
	h.free()


## A small build: two rooms side by side (x 0..19 and 20..39 cells, z 0..19),
## every mark once, placed 10 m east.
func _recipe() -> BuildRecipe:
	var r := BuildRecipe.new()
	r.name = "layout test"
	r.kind = "building"
	var col := HauntFurniture.colour("brown", 16)
	# A wall brick, out of any panel.
	r.add("brick_1x4_x", Vector3i(0, 0, 0), col)
	# The rebuild gap: two courses, the upper added first (order must be by height).
	r.add("brick_1x4_x", Vector3i(30, 3, 10), col)
	r.add("brick_1x4_x", Vector3i(30, 0, 10), col)
	r.add("brick_1x4_x", Vector3i(30, 0, 11), col)
	# A window's glass.
	r.add("brick_1x4_x", Vector3i(4, 7, 0), col)
	r.meta["estate"] = {
		"rooms": [
			{"id": "hall", "lo": [0, 0, 0], "hi": [19, 22, 19]},
			{"id": "study", "lo": [20, 0, 0], "hi": [39, 22, 19], "piece": "p1"},
		],
		"points": [
			{"id": "s", "kind": "start", "at": [10, 0, 30]},
			{"id": "cp0", "kind": "checkpoint", "at": [10, 0, 28]},
			{"id": "cp1", "kind": "checkpoint", "at": [10, 0, 10]},
			{"id": "e", "kind": "entry", "room": "hall", "at": [10, 0, 18]},
			{"id": "h", "kind": "holdout_door", "at": [20, 0, 5]},
			{"id": "pd", "kind": "portal_door", "at": [39, 0, 5]},
			{"id": "f", "kind": "seal_frame", "at": [5, 0, 5]},
			{"id": "p", "kind": "portal", "at": [35, 0, 15]},
			{"id": "front", "kind": "door", "at": [10, 0, 19], "along": "x", "width": 6},
			{"id": "mid", "kind": "door", "at": [20, 0, 10], "along": "z", "width": 6},
			{"id": "t1", "kind": "trigger", "room": "study", "at": [25, 0, 3], "text": "a page turned"},
			{"id": "a", "kind": "lane_door", "stand": "holdout", "lane": "west", "opens": 1, "size": "L", "at": [0, 0, 10]},
			{"id": "a2", "kind": "lane_marker", "stand": "holdout", "lane": "west", "order": 2, "at": [6, 0, 10]},
			{"id": "a1", "kind": "lane_marker", "stand": "holdout", "lane": "west", "order": 1, "at": [3, 0, 10]},
			{"id": "b", "kind": "lane_door", "stand": "defense", "lane": "pit", "at": [38, 0, 18]},
		],
		"furniture": [
			{"id": "g", "kind": "armchair", "guard": "warden", "at": [30, 0, 4]},
			{"id": "r1", "kind": "lamp", "archetype": "exploder", "at": [5, 0, 15]},
			{"id": "r2", "kind": "plates", "at": [6, 0, 15]},
		],
		"panels": [
			{"id": "gap", "panel": "rebuild_gap", "starts": "broken", "lo": [30, 0, 10], "hi": [33, 5, 11]},
			{"id": "win", "panel": "window", "lo": [4, 7, 0], "hi": [7, 9, 0]},
		],
	}
	return r


func _build() -> void:
	var c := MissionHouse.CELL
	var xf := Transform3D(Basis(), Vector3(10, 0, 0))
	var h := MissionHouse.new()
	h.read_layout(_recipe(), xf)
	var at := func(x: int, z: int) -> Vector3: return xf * Vector3((x + 0.5) * c.x, 0.0, (z + 0.5) * c.z)
	_ok("rooms: both, boxes placed by the transform", h.rooms.size() == 2
			and (h.rooms.hall.box as AABB).position.is_equal_approx(Vector3(10, 0, 0))
			and (h.rooms.study.box as AABB).size.is_equal_approx(Vector3(20 * c.x, 23 * c.y, 20 * c.z)),
			str(h.rooms.get("hall", {})))
	_ok("rooms: a doorway joins the rooms it stands in",
			(h.rooms.hall.doors as Array).size() == 2 and (h.rooms.study.doors as Array).size() == 1,
			"%d %d" % [(h.rooms.hall.doors as Array).size(), (h.rooms.study.doors as Array).size()])
	_ok("rooms: entry = walking into the hall",
			h.entered(at.call(10, 10)) and not h.entered(at.call(10, 30)))
	_ok("points: start, checkpoints",
			h.player_start.is_equal_approx(at.call(10, 30) + Vector3(0, 0.05, 0))
			and h.checkpoints.size() == 2 and (h.checkpoints.cp1 as Vector3).is_equal_approx(at.call(10, 10) + Vector3(0, 0.05, 0)))
	_ok("points: frame, portal, doors",
			h.frame.is_equal_approx(at.call(5, 5)) and h.portal.is_equal_approx(at.call(35, 15))
			and h.conservatory_door.is_equal_approx(at.call(20, 5)) and h.portal_door.is_equal_approx(at.call(39, 5)))
	_ok("points: the front door bar's place, width in studs",
			(h.front_door.at as Vector3).is_equal_approx(at.call(10, 19)) and is_equal_approx(float(h.front_door.width), 6 * c.x)
			and (h.front_door.along as Vector3).is_equal_approx(Vector3.RIGHT))
	_ok("points: a room trigger", (h.room_triggers.study as Array).size() == 1
			and str(h.room_triggers.study[0][2]) == "a page turned")
	var hl := h.holdout_lanes()
	_ok("lanes: holdout lane with its markers in order",
			hl.size() == 1 and str(hl[0].id) == "west" and int(hl[0].opens) == 1 and str(hl[0].size) == "L"
			and (hl[0].markers as Array).size() == 2 and (hl[0].markers[0] as Vector3).is_equal_approx(at.call(3, 10)),
			str(hl))
	_ok("lanes: defense lane", h.defense_lanes().size() == 1 and str(h.defense_lanes()[0].id) == "pit")
	_ok("pieces: room and guard", h.piece_rooms == {"p1": "study"}
			and h.guards.has("study") and h.guards.study[1] == SpecialBehavior.Kind.WARDEN,
			"%s %s" % [h.piece_rooms, h.guards])
	_ok("pieces: residents only from furniture with an archetype",
			(h.residents.hall as Array).size() == 1 and h.residents.hall[0][1] == BaseGhost.Archetype.EXPLODER)
	var g := h.gap_recipe()
	_ok("gap: its three bricks, bottom up", g.size() == 3 and g.cell_of(0).y == 0 and g.cell_of(2).y == 3,
			"size %d" % g.size())
	_ok("gap: id, centre, the floor above", h.stair_id == "gap"
			and is_equal_approx(h.stair_centre.x, 10 + 32 * c.x) and is_equal_approx(h.attic_floor, 6 * c.y),
			"%s %s" % [h.stair_centre, h.attic_floor])
	var pb := h.panels_build()
	_ok("panels: the gap's and the window's bricks, not the wall's", pb.size() == 4
			and h.windows.has("win") and EstateShell.panel_marks(pb).size() == 2, "size %d" % pb.size())
	_ok("floor: a room's floor height", is_equal_approx(h.floor_at(at.call(25, 5)), 0.0))
	_ok("complete build: nothing missing", h.missing.is_empty(), str(h.missing))
	h.free()


func _missing() -> void:
	var r := BuildRecipe.new()
	r.name = "bare"
	r.kind = "building"
	r.meta["estate"] = {"rooms": [{"id": "hall", "lo": [0, 0, 0], "hi": [9, 22, 9]}]}
	var h := MissionHouse.new()
	h.read_layout(r)
	_ok("missing: named", "portal" in h.missing and "rebuild_gap" in h.missing and "lane_door" in h.missing,
			str(h.missing))
	_ok("missing: box values kept", h.portal == MissionHouse.PORTAL and h.holdout_lanes().size() == 3
			and h.gap_recipe().size() == MissionHouse.stair_recipe().size())
	h.free()
