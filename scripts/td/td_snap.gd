## td_snap.gd — barricades that click together, without a grid.
##
## Part of the portable tower-defense module (res://scripts/td/README.md). Pure math over the
## pieces already standing: no scene, no node, no tick.
##
## ─── Why not a grid ──────────────────────────────────────────────────────────────────────
##
## A grid answers the wrong question. What a player building a maze needs is for the wall they
## are placing to MEET the wall already there — no seam a body can squeeze through, no half-cell
## stub, and a corner that is actually a corner. A grid gives that only when every piece is
## exactly one cell long, and then the grid is the piece size and the level is a chessboard.
##
## So placement stays free, and pieces carry SOCKETS: the two ends of a wall, and the middle of
## each side for a T. Point near one and the new piece latches onto it, aligned; point at open
## ground and it goes exactly where the cursor is, at a rounded-off angle. One rule, and the
## difference between the two cases is a distance.
##
## A socket is derived from [member TDBlocker.footprint] — the piece's own physical size — so a
## host adds a new barricade shape by giving it a footprint and nothing here changes. That is
## also the number [TDFunnel] rasterises, so what snaps flush is what the pathing sees as flush.
class_name TDSnap
extends RefCounted

## Cell size of the build GRID, or 0 for free placement with sockets.
##
## ─── Why walls get a grid and towers do not ──────────────────────────────────────────────
##
## Sockets (below) place a wall exactly against the wall you point at, which is right for a
## freeform barricade and wrong for a maze. A maze is judged on the GAPS: the player is deciding
## how wide a corridor is and whether it is sealed, and two runs built minutes apart have to line
## up or the gap between them is whatever the cursor happened to round to. A grid makes every
## wall interchangeable and every gap a whole number of cells, which is the thing being reasoned
## about.
##
## A TOWER is the opposite. It is placed for what it can SEE, so quantising it to the same
## lattice moves it off the corner the player picked for no benefit — which is why in this
## project's other defense bed towers place freely and only walls click to anything.
##
## Set [member grid_origin] to the zone's own centre so cells line up per build zone rather than
## to a world lattice that runs at an angle to every one of them.
var grid_size: float = 0.0
var grid_origin: Vector3 = Vector3.ZERO
## Yaw quantum in grid mode. Ninety degrees: a wall on a lattice has four meaningful facings and
## anything between them leaves a wedge the pathing can squeeze through.
var grid_angle_step: float = PI * 0.5

## How near a socket the cursor has to be before the piece latches onto it.
var snap_radius: float = 2.6
## Gap left between two snapped pieces. Zero makes their footprints share a boundary exactly,
## which is what closes the seam; a hair of positive keeps meshes from z-fighting where they meet.
var seam: float = 0.02
## Free placement rounds the facing to this. Fifteen degrees is loose enough to aim by hand and
## tight enough that two walls built separately still line up.
var free_angle_step: float = deg_to_rad(15.0)
## Vertical half-band: an elevated defense must not snap onto the wall in the street below.
var height_band: float = 2.5

var field: TDField
## Optional `func() -> Array` of pieces, when they do not all live in the field's registry.
var piece_source: Callable
## Optional `func(piece: TDBlocker) -> bool` — which pieces offer sockets at all. A host uses it
## to let walls chain while towers stay standalone.
var accepts: Callable


## Where the piece should actually go. `half` is the new piece's own [method
## TDBlocker.obstruct_half]; `aim_yaw` is the facing the player is holding, used only when
## nothing is near enough to snap to.
##
## Returns `{position: Vector3, yaw: float, snapped: bool, to: TDBlocker}`.
func resolve(cursor: Vector3, half: Vector2, aim_yaw: float = 0.0) -> Dictionary:
	if grid_size > 0.0:
		return _on_grid(cursor, aim_yaw)
	var best_pos := Vector3.ZERO
	var best_yaw := 0.0
	var best_to: TDBlocker = null
	var best_score := INF

	for piece in _pieces():
		if not is_instance_valid(piece) or piece.is_destroyed():
			continue
		if accepts.is_valid() and not bool(accepts.call(piece)):
			continue
		var ph := piece.obstruct_half()
		if ph == Vector2.ZERO:
			continue
		var at := piece.global_position
		if height_band >= 0.0 and absf(at.y - cursor.y) > height_band:
			continue

		var basis := piece.global_transform.basis
		var ax := _flat(basis.x)
		var az := _flat(basis.z)
		if ax == Vector3.ZERO or az == Vector3.ZERO:
			continue

		# Ends first, then the two flanks. Ends are what chains a run; flanks are what lets a
		# player branch a spur off the middle of one, which is how a funnel gets its second
		# corridor without demolishing the first.
		for socket_spec in [[ax, ph.x], [-ax, ph.x], [az, ph.y], [-az, ph.y]]:
			var outward: Vector3 = socket_spec[0]
			var reach: float = socket_spec[1]
			if reach <= 0.0:
				continue
			var socket := at + outward * reach
			if _flat_distance(socket, cursor) > snap_radius:
				continue
			# Straight on, or a right angle either way. Three candidates, and the cursor picks.
			for d: Vector3 in [outward, _rot90(outward), -_rot90(outward)]:
				var pos := socket + d * (half.x + seam)
				var score := _flat_distance(pos, cursor)
				if score < best_score:
					best_score = score
					best_pos = Vector3(pos.x, at.y, pos.z)
					best_yaw = yaw_for_long_axis(d)
					best_to = piece

	if best_to != null:
		return {"position": best_pos, "yaw": best_yaw, "snapped": true, "to": best_to}
	return {
		"position": cursor,
		"yaw": snappedf(aim_yaw, free_angle_step),
		"snapped": false,
		"to": null,
	}


## Nearest cell CENTRE, and the nearest right angle.
##
## Centres rather than corners so a piece one cell across fills the cell it is standing in, which
## is what makes a run of them seamless. Y is taken from the cursor, so a grid on a raised
## platform stays on the platform.
func _on_grid(cursor: Vector3, aim_yaw: float) -> Dictionary:
	var rel := cursor - grid_origin
	var cx := floorf(rel.x / grid_size) + 0.5
	var cz := floorf(rel.z / grid_size) + 0.5
	return {
		"position": Vector3(grid_origin.x + cx * grid_size, cursor.y,
			grid_origin.z + cz * grid_size),
		"yaw": snappedf(aim_yaw, grid_angle_step),
		"snapped": true,
		"to": null,
	}


## The world position of the cell a point falls in — what a HUD draws to show the player which
## square they are about to fill.
func cell_center(p: Vector3) -> Vector3:
	if grid_size <= 0.0:
		return p
	return _on_grid(p, 0.0)["position"]


func _pieces() -> Array[TDBlocker]:
	if piece_source.is_valid():
		var got: Array[TDBlocker] = []
		for x in piece_source.call():
			var b := x as TDBlocker
			if b != null:
				got.append(b)
		return got
	if field != null:
		return field.blockers()
	var none: Array[TDBlocker] = []
	return none


# ------------------------------------------------------------------------------ geometry

## The rotation that puts a piece's LONG axis — its local X, the axis [member
## TDBlocker.footprint]'s first component measures — along `dir`.
##
## Not the same as "face this way": rotating a node to look down a direction puts its local +Z
## there, and a wall turned that way lies across the run instead of along it. Getting this
## backwards produces a defense of walls all rotated ninety degrees from where they snapped,
## which looks like the snapping is broken rather than the convention.
static func yaw_for_long_axis(dir: Vector3) -> float:
	return atan2(-dir.z, dir.x)


## The direction to hand [method TDBuilder.aim_pending] to end up at `yaw`. The builder derives
## its own yaw from a facing vector, so a caller that has already decided on an angle has to
## convert it back rather than keeping a second copy of the convention.
static func facing_from_yaw(yaw: float) -> Vector3:
	return Vector3(sin(yaw), 0.0, cos(yaw))


static func _flat(v: Vector3) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	return Vector3.ZERO if f.length_squared() < 1e-6 else f.normalized()


## Ninety degrees about +Y.
static func _rot90(v: Vector3) -> Vector3:
	return Vector3(-v.z, 0.0, v.x)


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
