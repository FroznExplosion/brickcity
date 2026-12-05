class_name MissionMap
extends Control
## The house map (Docs/HauntRun.md 10.1, 12.5): every room dark (not yet
## cleared), red (fighting) or lit (cleared), the pieces found, the frame
## and the portal, every player. M shows it. It reads only what every
## machine has: the house's rooms, the mission state, the players' bodies.

var house: MissionHouse
var director: HauntDirector
## func() -> Array[Node3D]: every player's body.
var bodies := Callable()

const DARK := Color(0.12, 0.12, 0.16, 0.92)
const AWAKE := Color(0.7, 0.15, 0.12, 0.92)
const LIT := Color(0.85, 0.75, 0.4, 0.92)
const EDGE := Color(0.9, 0.9, 0.9, 0.6)
## The world area drawn (x, z).
const AREA := Rect2(-56.0, -60.0, 80.0, 124.0)


## A room's colour on the map, from the state.
func colour_of(id: String) -> Color:
	match int(director.state.rooms.get(id, HauntRoom.State.DORMANT)):
		HauntRoom.State.AWAKE:
			return AWAKE
		HauntRoom.State.CLEARED:
			return LIT
	return DARK


## Rooms the map shows lit (a gate reads it).
func lit_rooms() -> Array:
	var out: Array = []
	for id in house.rooms:
		if colour_of(id) == LIT:
			out.append(id)
	return out


func _process(_d: float) -> void:
	if visible:
		queue_redraw()


func _to_map(p: Vector3) -> Vector2:
	var k := minf(size.x / AREA.size.x, size.y / AREA.size.y)
	return Vector2((p.x - AREA.position.x) * k, (p.z - AREA.position.y) * k)


func _draw() -> void:
	if house == null or director == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.55))
	for id in house.rooms:
		var b: AABB = house.rooms[id].box
		var r := Rect2(_to_map(b.position), _to_map(b.end) - _to_map(b.position))
		draw_rect(r, colour_of(id))
		draw_rect(r, EDGE, false, 1.0)
		draw_string(ThemeDB.fallback_font, r.position + Vector2(3, 13), id, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
	draw_circle(_to_map(MissionHouse.FRAME), 4.0, Color(0.6, 0.5, 0.9))
	draw_circle(_to_map(MissionHouse.PORTAL), 5.0, Color(0.6, 0.2, 0.9))
	for id in director.state.pieces:
		var pc: Dictionary = director.state.pieces[id]
		if pc.where == MissionState.DROPPED:
			draw_circle(_to_map(MissionState.vec(pc.at)), 4.0, Color(1.0, 0.85, 0.2))
	if bodies.is_valid():
		for b in bodies.call():
			if is_instance_valid(b):
				draw_circle(_to_map((b as Node3D).global_position), 3.5, Color(0.3, 1.0, 0.5))
