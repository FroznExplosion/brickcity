## td_blocker.gd — a barricade standing on the lanes. Agents stop and attack it.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## Blocking is LANE-RELATIVE, not a physics query. On registration the blocker walks every
## edge in the graph and records how far along each one it stands, for every edge that
## passes within [member radius]. An agent then asks one cheap question — "is anything on
## my edge between here and a few metres ahead" — instead of sweeping shapes every frame.
##
## That choice follows from the design rule the whole module rests on: ghosts never reroute
## around a barricade, they attack it. A lane whose traffic might silently divert is useless
## for deciding where to put a turret, which is the entire point of authoring lanes. So a
## blocker's job is to be a predictable wall on a known route, and lane coordinates say that
## exactly.
##
## One barricade across a corridor covers EVERY lane through it, which is why coverage is a
## list rather than a single nearest edge.
class_name TDBlocker
extends TDDamageable

## Set down somewhere new and not yet holding the lane. `seconds` is how long it has left.
signal deploy_started(seconds: float)
## Live again.
signal deployed
## Upgraded. `level` is the new one. What a level MEANS is the host's business — see
## [member TDBuilder.upgrade_sink] — so this carries the number and nothing else.
signal level_changed(level: int)

## How wide a swathe of lane this stands in. A lane passing further than this from the
## blocker's centre is not covered by it.
@export var radius: float = 1.8
## Agents halt this far short of it, so they crowd against the barricade instead of
## standing inside it.
@export var stop_gap: float = 0.9
## How far above or below itself this walls off, in metres. -1 removes the limit.
##
## Without it, coverage is an infinite vertical column: a barricade standing in the street also
## blocks the bridge crossing over it, because in plan view they are the same lane. That is not
## a near-miss — it is the tower under an overpass silently holding a route it cannot reach,
## which reads as the pathing being broken rather than as a placement mistake.
@export var height: float = 2.5

## WHAT this stops, as opaque host channel ids. Empty (the default) stops everything, which is
## what every barricade ever written against this module meant.
##
## A defense with two damage types has two kinds of wall, and a wall that stopped both would
## collapse the choice: this project's masonry barricade holds a possessed wardrobe and does
## nothing to the spirit that was riding it, while an energy screen is the other way round. The
## module cannot know what "spirit" means, so a channel is an opaque [StringName] the host puts
## on its agents ([member LaneAgent.channel]) and on its walls, and this file only compares them.
##
## An agent that names NO channel is stopped by everything — an unlabelled body is the ordinary
## case and must not walk through the level.
@export var stops: Array[StringName] = []

## Half-extents of the PHYSICAL footprint in local X/Z metres. Zero means "a circle of
## [member radius]", which is what every blocker written before this existed meant.
##
## Separate from [member radius] because they answer different questions and a long wall makes
## them disagree badly. `radius` is lane COVERAGE — how wide a swathe of route this stands in —
## and a circle is the right shape for it, since a lane either passes through the thing or it
## does not. This is the shape the thing physically OCCUPIES, and it is what [TDFunnel] rasterises
## into a flow field to work out where a wave can still walk and what a player's barricade run
## actually encloses. A 4 m barricade described as a circle either leaks at its ends or swallows
## the ground beside it, and in a defense the player builds by snapping walls together, both of
## those read as the pathing lying about what they just built.
##
## It is also what [TDSnap] measures sockets from: a wall's ends are at ±`footprint.x` along its
## own X.
@export var footprint: Vector2 = Vector2.ZERO

@export_group("Upgrades")
## What this is worth now, counting from 1. Set through [method set_level] — assigning it
## directly skips the badge and the signal.
@export var level: int = 1
## Ceiling. 1 means this thing does not upgrade at all, which is the right answer for scenery.
@export var max_level: int = 3
## Float the level over it as a big number.
##
## Kept in the module rather than left to the host because a level you cannot SEE is not a
## feature — the player has to be able to look across a defense line and read which towers they
## have already spent on. A [Label3D] is engine-native, so this drags no project types in and no
## art dependency; a host that wants a proper model per level turns it off and listens to
## [signal level_changed] instead.
@export var show_level_badge: bool = true
@export var badge_height: float = 2.6

var field: TDField
## Per covered edge: [edge index, distance along that edge] pairs.
var _coverage: Array = []
var _deploy_left: float = 0.0


func _ready() -> void:
	super._ready()
	if is_preview():
		return          # a preview is a picture, not a wall
	var f := _find_field()
	if f != null:
		f.register_blocker(self)


## Move it to `to`, clamped to the ceiling. Returns true if it actually changed.
##
## The number only. Applying what a level MEANS — rate of fire, damage, a new mesh — belongs to
## the host, because the module has no idea what this tower does; see
## [member TDBuilder.upgrade_sink].
func set_level(to: int) -> bool:
	var want := clampi(to, 1, maxi(max_level, 1))
	if want == level:
		return false
	level = want
	_refresh_badge()
	level_changed.emit(level)
	return true


func can_upgrade() -> bool:
	return level < max_level


## A big number floating over it. Built on demand so a level-1 tower carries nothing at all, and
## refreshed rather than rebuilt so upgrading does not churn nodes mid-wave.
func _refresh_badge() -> void:
	if not show_level_badge or is_preview():
		return
	var badge := get_node_or_null(^"LevelBadge") as Label3D
	if badge == null:
		badge = Label3D.new()
		badge.name = "LevelBadge"
		badge.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		# Drawn THROUGH the tower it labels. A badge that a wall can hide is a badge you have to
		# walk around the defense line to read, which defeats the point of it.
		badge.no_depth_test = true
		# NOT `fixed_size`. That pins the glyph to a constant SCREEN size, so a number meant to
		# label one tower grows to fill the view and hides the thing it is labelling — and every
		# badge on the map ends up the same size regardless of distance, which destroys the one
		# reading that matters ("that far tower is a 3"). Sized in WORLD units instead, so it
		# shrinks with distance like everything else.
		badge.font_size = 96
		badge.pixel_size = 0.01          # 96 * 0.01 ≈ a metre tall: big, not overwhelming
		badge.outline_size = 20
		badge.modulate = Color(1.0, 0.92, 0.45)
		badge.outline_modulate = Color(0.05, 0.04, 0.02, 0.9)
		badge.position.y = badge_height
		add_child(badge)
	badge.text = str(level)
	# Level 1 is the default state of everything on the field; numbering it just adds a "1" over
	# every barricade the player never touched. The badge appears the moment it means something.
	badge.visible = level > 1


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func _exit_tree() -> void:
	if field != null:
		field.unregister_blocker(self)


## Which lanes this stands on, and where along each. Recomputed on registration, on a move,
## and whenever the graph is edited — never per frame.
func recompute_coverage(graph: LaneGraph) -> void:
	_coverage.clear()
	# A zero radius means "blocks nothing", and it must short-circuit: a lane passing
	# exactly through the centre is at distance 0, which is not GREATER than a radius of 0,
	# so the comparison alone would still cover it.
	if graph == null or radius <= 0.0:
		return
	var here := global_position
	for e in graph.edge_count():
		if graph.edge_length(e) <= 0.0:
			continue
		var closest := graph.edge_closest_point(e, here)
		var d := Vector3(closest.x - here.x, 0.0, closest.z - here.z).length()
		if d > radius:
			continue
		# The height test is separate from the radius one because a wall's two extents are
		# genuinely different numbers: wide and low. Folding them into a sphere would make a
		# barricade that reaches as far up as it does across.
		if height >= 0.0 and absf(closest.y - here.y) > height:
			continue
		_coverage.append([e, graph.edge_offset_of(e, here)])


## Move it and re-derive which lanes it now sits on.
func place_at(pos: Vector3, graph: LaneGraph) -> void:
	global_position = pos
	recompute_coverage(graph)


# ------------------------------------------------------------------------------- deploy

## Go inert for `seconds` — no blocking, and for a turret no firing.
##
## This is the whole price of being able to move towers for nothing. Carrying one back costs
## no scrap, so if it also cost no TIME the right play would be to drag one super-tower
## around the level all night, and every decision about where the line stands would collapse
## into that. Instead you save two or three of six under fire, which is the intended feel.
func begin_deploy(seconds: float) -> void:
	if seconds <= 0.0:
		return
	_deploy_left = seconds
	deploy_started.emit(seconds)


func is_deploying() -> bool:
	return _deploy_left > 0.0


func deploy_left() -> float:
	return maxf(_deploy_left, 0.0)


## Standing, holding its lane, and shooting. What [method TDField.blocker_ahead] and
## [TDThreat] both test — a wreck and a tower still bolting itself down are equally not a wall.
func is_active() -> bool:
	return not is_destroyed() and not is_deploying()


## REAL time, deliberately: the spin-up must not be skipped by a stasis bubble. Otherwise
## buying a build phase would also buy a free instant evacuation of the whole front line, and
## the choice the bubble is supposed to pose — relocate two, or build three fresh — would have
## only one answer.
func _process(delta: float) -> void:
	_tick_deploy(delta)


func _tick_deploy(delta: float) -> void:
	if _deploy_left <= 0.0:
		return
	_deploy_left -= delta
	if _deploy_left <= 0.0:
		_deploy_left = 0.0
		deployed.emit()


## Distance along `edge` at which an agent should stop, or -1 if this blocker is not on
## that edge at all.
## Does this wall stop something travelling on `channel`? See [member stops].
func stops_channel(channel: StringName) -> bool:
	return stops.is_empty() or channel == &"" or stops.has(channel)


func stop_distance_on(edge: int) -> float:
	for c in _coverage:
		if int(c[0]) == edge:
			return maxf(float(c[1]) - stop_gap, 0.0)
	return -1.0


func covers_edge(edge: int) -> bool:
	for c in _coverage:
		if int(c[0]) == edge:
			return true
	return false


func covered_edges() -> PackedInt32Array:
	var out := PackedInt32Array()
	for c in _coverage:
		out.push_back(int(c[0]))
	return out


# ------------------------------------------------------------------------------ footprint

## The half-extents this thing physically occupies, resolving the [member footprint] default
## back onto [member radius]. One accessor so a caller never has to know about the fallback.
func obstruct_half() -> Vector2:
	if footprint != Vector2.ZERO:
		return footprint
	return Vector2(radius, radius)


## Does this stand in the way at all?
##
## Fire support ([member TDTurret.blocks] false) zeroes its own radius, so a tower that lets
## traffic past also stops shaping where that traffic walks — which is the same answer in both
## systems rather than two rules that can drift apart.
func obstructs() -> bool:
	return radius > 0.0 or footprint != Vector2.ZERO


func hit(amount: float, _by: Node = null, element_id: StringName = &"") -> float:
	return take_damage(amount, element_id)
