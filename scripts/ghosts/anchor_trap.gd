## anchor_trap.gd
## The thrown containment trap: chuck it at the floor, it sticks, and it opens a vortex
## that hoovers up everything above it. GDD §2 "Surface Anchor Traps".
##
## This is the missing third leg of the combat loop. The other two already existed:
##   KINETIC ([TestGun])    — breaks the prop and exposes the ghost.
##   ENERGY  ([VacuumBeam]) — drains the ghost and gives you a handle on it.
##   TRAP    (this)         — where a drained ghost actually goes.
##
## ─── Why this is a field and not a "capture button" ────────────────────────────────
##
## The Ghostbusters moment is the tug of war, so the trap never grabs anything on its
## own: it applies a pull, the ghost resists with the SAME authority number the beam
## uses ([BaseGhost.suction_authority]), and the player closes the gap with the beam.
## A fresh special out-pulls the trap and hangs at the rim; a drained one gets swallowed.
## Draining is therefore the only way to capture, without a single "if drained then
## capture" branch anywhere.
##
## ─── What it eats ────────────────────────────────────────────────────────────────
##
## FREE SPIRITS ONLY. A ghost still inside its furniture is an object and the field
## ignores it completely — same rule the beam's lock-on follows. Kinetic breaks the prop,
## then the vacuum tools take over; neither half does the other's job.
##
## COMMON  — clutter, taken outright once exposed.
## SPECIAL — only contains below `capture_threshold` (GDD §2: "once their health drops
##           below 25%"). Shove a healthy one onto the mouth with the beam and the trap
##           spits it back out — that rejection is the tutorial for "drain it first".
##
## Multi-surface is free: the trap orients to whatever surface normal it lands on and
## the field is built along its local +Y, so a disc on a wall makes a sideways vortex
## and you drag ghosts into it horizontally. Only the throw arc assumes gravity.
class_name AnchorTrap
extends Node3D

## Stuck to a surface and open for business.
signal armed(at: Vector3, normal: Vector3)
## A ghost went in. Fires before the ghost frees itself.
signal captured(ghost: BaseGhost)
## A special touched the mouth while still too healthy and was thrown clear.
signal rejected(ghost: BaseGhost)
## Trap is done — full, or timed out. `total` is what it took home.
signal closed(total: int)

enum State {
	FLYING,    ## mid-throw, ballistic
	ARMED,     ## stuck to a surface, field is up
	CHARGING,  ## emplaced and dark, winding up for another window
	SPENT,     ## imploding / cleaning up
}

@export_group("Throw")
@export var throw_speed: float = 15.0
@export var gravity: float = 24.0
## Layers the disc can stick to. Ghosts are excluded explicitly, so a trap thrown at a
## possessed fridge sails past it instead of sticking to the enemy.
@export_flags_3d_physics var surface_mask: int = 0xFFFFFFFF
## Backstop for a throw that hits nothing: the floor plane's height. Without it a trap
## lobbed over a ledge falls forever, and headless tests have no floor collider at all.
@export var ground_plane_y: float = 0.0

@export_group("Field")
## Radius of the containment dome. GDD asks for 8–10 ft.
@export var field_radius: float = 2.8
## How far the vortex reaches along the trap's up axis. Ghosts hover, so the useful
## volume is the column ABOVE the disc, not a sphere around it.
@export var field_height: float = 4.5
## Slack below the disc, so a spirit skimming the floor is still inside the field.
@export var field_underhang: float = 0.8
## Where the throat of the vortex sits above the disc.
@export var mouth_height: float = 0.45

@export_group("Suction")
## Metres/second at the throat, before the ghost's own resistance is applied.
@export var suction_speed: float = 10.0
## Fraction of that left at the rim of the field. Low on purpose: the edge is a nudge,
## the throat is a drain. The player's beam has to do the middle part.
@export_range(0.0, 1.0, 0.01) var rim_strength: float = 0.22

@export_group("Capture")
@export var capture_radius: float = 0.7
## Ghost health a SPECIAL must be under to be contained (GDD §2: below 25%).
@export_range(0.0, 1.0, 0.01) var capture_threshold: float = 0.25
## Ghost health a COMMON must be under. Higher than a special's — a common still has to be
## worn down before the box will hold it, but nowhere near as far. Nothing gets hoovered up
## at full health: draining is the price of admission for the whole roster, and a special is
## simply the expensive end of it.
@export_range(0.0, 1.0, 0.01) var common_capture_threshold: float = 0.6
## A trap holds AS MANY AS IT CAN REACH (user call). What limits it is TIME, not room.
##
## Capacity was the wrong dial. It made throwing a trap into a crowd of commons — which is the
## grenade-shaped thing a player naturally wants to do with it — a waste of the capacity you were
## saving for a special, so the correct play was to never use it that way. A window instead means
## a trap thrown into a crowd is exactly as good as the crowd is big, and the cost is that the
## window is short and the next one has to be charged.
##
## Kept as a number rather than deleted so a level CAN cap one if it ever needs to; 0 or less is
## the default and means no limit.
@export var capacity: int = 0
## Seconds the field stays up once armed. The real limiter — see [member capacity].
@export var arm_duration: float = 16.0
## Seconds an EMPLACED trap spends dark before it arms again. 0 = it never recharges, which is
## the thrown case: a throw is one window and the next one comes out of the player's charges.
##
## The tower version is the same machine on a duty cycle. That is what keeps a built box from
## being a permanent "specials do not exist here" zone without pretending it fills up.
@export var recharge_time: float = 0.0
## How hard a too-healthy special is flung off the mouth.
@export var reject_impulse: float = 2.2

@export_group("Look")
@export var field_color: Color = Color(0.45, 0.9, 1.0)
@export var disc_radius: float = 0.34

var state: State = State.FLYING

var _vel := Vector3.ZERO
var _spin := Vector3.ZERO
var _time_left: float = 0.0
var _taken: int = 0
var _t: float = 0.0
var _flash: float = 0.0
var _reject_cooldown: float = 0.0
var _ghost_source: Callable       # () -> Array[BaseGhost]

var _disc: Node3D
var _dome: MeshInstance3D
var _vortex: MeshInstance3D
var _dome_mat: StandardMaterial3D
var _vortex_mat: StandardMaterial3D


func _ready() -> void:
	_build_visuals()
	_time_left = arm_duration
	_set_field_visible(false)


## Same contract as [VacuumBeam.set_ghost_source]: the scene decides what is targetable,
## because a wave director wants its live list, not every ghost that ever existed.
func set_ghost_source(source: Callable) -> void:
	_ghost_source = source


## Lob it. `direction` is normalised for you; the arc comes from `throw_speed` and
## `gravity`, so the throw is aimed exactly like a grenade and lands where it looks.
func throw_from(origin: Vector3, direction: Vector3, speed: float = -1.0) -> void:
	state = State.FLYING
	global_position = origin
	_vel = direction.normalized() * (speed if speed > 0.0 else throw_speed)
	_spin = Vector3(randf_range(-9.0, 9.0), randf_range(-9.0, 9.0), randf_range(-4.0, 4.0))
	_set_field_visible(false)


## Stick it to a surface right now, skipping the flight. `normal` becomes the trap's up
## axis — that is the whole of the multi-surface support (GDD §2 floors/walls/ceilings).
func land_at(point: Vector3, normal: Vector3 = Vector3.UP) -> void:
	if state != State.FLYING:
		return
	state = State.ARMED
	_time_left = arm_duration
	var up := normal.normalized()
	if up.length_squared() < 0.5:
		up = Vector3.UP
	# Any two axes perpendicular to `up` will do — nothing about the field is chiral.
	var hint := Vector3.UP if absf(up.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
	var x := hint.cross(up).normalized()
	var z := x.cross(up).normalized()
	global_transform = Transform3D(Basis(x, up, z), point)
	if _disc != null:
		_disc.rotation = Vector3.ZERO
	_set_field_visible(true)
	armed.emit(point, up)


func is_armed() -> bool:
	return state == State.ARMED


## Closed for good. Anything composing a trap with something that FEEDS it has to ask this, or it
## goes on delivering to a box that cannot take delivery.
func is_spent() -> bool:
	return state == State.SPENT


## Dark but coming back. NOT spent — a feeder should hold off rather than give up.
func is_charging() -> bool:
	return state == State.CHARGING


## Can it take a catch right now? The one question a feeder actually wants answered.
func is_open() -> bool:
	return state == State.ARMED


## Room left, or -1 for "as many as it can reach" — the default.
func space_left() -> int:
	return maxi(capacity - _taken, 0) if capacity > 0 else -1


func _begin_recharge() -> void:
	state = State.CHARGING
	_time_left = recharge_time
	# Everything it was hauling goes back — the field is DOWN, and a ghost left frozen in a dead
	# vortex would stand there until the trap came back on.
	_release_all()
	closed.emit(_taken)


func _rearm() -> void:
	state = State.ARMED
	_time_left = arm_duration
	armed.emit(global_position)


func capture_count() -> int:
	return _taken


func time_left() -> float:
	return _time_left


## Throat of the vortex — where ghosts are dragged, and what they must reach to be
## contained.
func mouth_point() -> Vector3:
	return global_position + up_axis() * mouth_height


func up_axis() -> Vector3:
	return global_transform.basis.y.normalized()


func _process(delta: float) -> void:
	_t += delta
	_flash = maxf(0.0, _flash - delta * 3.0)
	_reject_cooldown = maxf(0.0, _reject_cooldown - delta)

	match state:
		State.FLYING:
			_fly(delta)
		State.ARMED:
			_suck(delta)
			_time_left -= delta
			if _time_left <= 0.0:
				# A recharging trap goes dark and comes back; a thrown one is done. Same
				# machine, and which it is depends only on whether anything charges it.
				if recharge_time > 0.0:
					_begin_recharge()
				else:
					shut_down()
		State.CHARGING:
			_time_left -= delta
			if _time_left <= 0.0:
				_rearm()
		_:
			pass
	_animate(delta)


# ---------------------------------------------------------------------------- flight

func _fly(delta: float) -> void:
	_vel += Vector3.DOWN * gravity * delta
	var from := global_position
	var to := from + _vel * delta
	if _disc != null:
		_disc.rotation += _spin * delta

	var hit := _sweep(from, to)
	if not hit.is_empty():
		land_at(hit["position"], hit["normal"])
		return
	# Nothing solid in the way: catch it on the floor plane so a throw over a gap in the
	# collision mesh still produces a trap instead of a falling disc.
	if to.y <= ground_plane_y and _vel.y < 0.0:
		var t: float = 1.0
		if absf(to.y - from.y) > 0.0001:
			t = clampf((ground_plane_y - from.y) / (to.y - from.y), 0.0, 1.0)
		land_at(from.lerp(to, t) + Vector3(0.0, 0.001, 0.0), Vector3.UP)
		return
	global_position = to


## Ray the segment we are about to travel, skipping ghosts. Sticking to a possessed
## fridge would look like a bug and would put the trap's mouth inside an enemy.
func _sweep(from: Vector3, to: Vector3) -> Dictionary:
	var world := get_world_3d()
	if world == null or (to - from).length_squared() < 1e-8:
		return {}
	var space := world.direct_space_state
	if space == null:
		return {}
	var skip: Array[RID] = []
	for attempt in 4:
		var query := PhysicsRayQueryParameters3D.create(from, to, surface_mask)
		query.exclude = skip
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			return {}
		var collider = hit.get("collider")
		if collider is BaseGhost:
			skip.append(hit["rid"])
			continue
		return hit
	return {}


# ---------------------------------------------------------------------------- field

## Pull everything in the column, then contain whatever reaches the throat.
##
## Runs on each ghost's own [EntityTime], not the frame delta: a ghost frozen in a
## stasis bubble should hang in the vortex, not get hoovered at full speed while
## everything else about it is stopped.
## Everything the field currently has hold of, so it can be released when it drifts out.
var _gripped: Array[BaseGhost] = []


func _suck(delta: float) -> void:
	var mouth := mouth_point()
	var up := up_axis()
	var still_gripped: Array[BaseGhost] = []
	for entry in _candidates():
		# Validity BEFORE the cast: `as` errors on a freed instance, and a ghost that
		# burst or was captured this frame is still sitting in the caller's array.
		if typeof(entry) != TYPE_OBJECT or not is_instance_valid(entry):
			continue
		var g := entry as BaseGhost
		if g == null or g.phase == BaseGhost.Phase.GONE:
			continue
		# Free spirits only. Must be an early skip and not merely zero authority: the
		# capture test below runs on proximity alone, so a possessed prop standing on the
		# disc would be swallowed, furniture and all, without ever being shot.
		if not g.is_exposed():
			continue

		var rel := g.global_position - mouth
		var axial: float = rel.dot(up)
		var lateral: float = (rel - up * axial).length()
		if lateral > field_radius or axial > field_height or axial < -field_underhang:
			continue

		var dist_now := rel.length()
		# ONE field per spirit. Two overlapping traps each hauling toward their own mouth
		# cancel out and leave the catch hanging in the air between them forever, with both
		# looking broken. Nearest wins; see BaseGhost.claim_pull.
		if not g.claim_pull(self, dist_now):
			continue

		# The field OWNS a ghost while it is pulling on it. Without this a ghost being
		# driven by something else — a LaneAgent walking it to the objective — keeps
		# steering itself every frame and simply out-walks the vortex: the trap can then
		# only ever catch something that was already standing on its throat.
		still_gripped.append(g)
		# Identified by WHO is holding, not a shared bool: several fields and the beam can
		# all have a grip on one special at once, and with a flag whichever let go first
		# would free a ghost the others were still hauling.
		g.set_hold(self, true)

		var dist: float = rel.length()
		if dist <= capture_radius:
			_reach_mouth(g, rel)
			continue
		g.apply_suction(mouth, EntityTime.delta_for(g, delta), suction_speed * _ramp(dist))

	_release_ungripped(still_gripped)


## Hand back anything that has left the field, so it resumes whatever it was doing.
func _release_ungripped(still_gripped: Array[BaseGhost]) -> void:
	for g in _gripped:
		if is_instance_valid(g) and not still_gripped.has(g):
			g.set_hold(self, false)
			# Hand the exclusive haul back too, or a trap that has drifted out of range keeps
			# the claim and the field that CAN reach it is refused forever.
			g.release_pull(self)
	_gripped = still_gripped


## Release everything — the trap closed, imploded, or was scrapped mid-pull.
func _release_all() -> void:
	for g in _gripped:
		if is_instance_valid(g):
			g.set_hold(self, false)
			g.release_pull(self)
	_gripped.clear()


## Strength by distance from the throat: a nudge at the rim, a drain at the middle. The
## squared falloff is what makes the last metre feel like the trap taking over from the
## beam — which is exactly where the Ghostbusters shot lives.
func _ramp(dist: float) -> float:
	var reach: float = maxf(field_radius, field_height)
	var t: float = clampf(dist / reach, 0.0, 1.0)
	var near: float = (1.0 - t) * (1.0 - t)
	return lerpf(rim_strength, 1.0, near)


## Health fraction this ghost has to be under before the box will hold it.
func threshold_for(g: BaseGhost) -> float:
	return capture_threshold if g.is_special() else common_capture_threshold


## Something touched the throat. NOTHING goes in at full health — a ghost has to be worn
## down first, a special much further than a common. Too healthy and the trap cannot hold
## it and throws it clear, which is the game teaching you to use the beam first.
func _reach_mouth(g: BaseGhost, rel: Vector3) -> void:
	if not g.is_subdued() and g.ghost_fraction() > threshold_for(g):
		if _reject_cooldown <= 0.0:
			_reject_cooldown = 0.6
			rejected.emit(g)
		# Spit it up and out, never straight "away from the mouth": a ghost sitting on a
		# floor trap is BELOW the throat, so the naive outward vector would fire it
		# through the floor. Bias along the surface normal and it always ends up in
		# playable space, on a wall trap too.
		var up := up_axis()
		var lateral := rel - up * rel.dot(up)
		var out := up
		if lateral.length() > 0.05:
			out = (lateral.normalized() * 0.6 + up).normalized()
		g.global_position += out * reject_impulse
		g.react_to_hit(out, 1.5)
		return

	_taken += 1
	_flash = 1.0
	captured.emit(g)
	g.capture_into(mouth_point())
	# A cap only exists if a level asked for one. By default the window is the limit, so a trap
	# thrown into a crowd takes the crowd.
	if capacity > 0 and _taken >= capacity:
		shut_down()


func _candidates() -> Array:
	if _ghost_source.is_valid():
		return _ghost_source.call()
	return get_tree().get_nodes_in_group(&"enemy")


## Close it: full, timed out, or retired early by whoever deployed it.
func shut_down() -> void:
	if state == State.SPENT:
		return
	state = State.SPENT
	# Anything the field was hauling on goes back to whatever was driving it, or it would
	# stand frozen forever waiting for a trap that no longer exists.
	_release_all()
	closed.emit(_taken)
	# Implode: the field collapses into the disc, then the disc goes with it.
	var tw := create_tween()
	tw.tween_method(_implode_step, 1.0, 0.0, 0.35)
	tw.tween_callback(queue_free)


func _implode_step(k: float) -> void:
	if _dome != null:
		_dome.scale = Vector3.ONE * maxf(k, 0.001)
	if _vortex != null:
		_vortex.scale = Vector3.ONE * maxf(k, 0.001)
	if _disc != null:
		_disc.scale = Vector3.ONE * maxf(k, 0.001)


# --------------------------------------------------------------------------- visuals

func _build_visuals() -> void:
	_disc = Node3D.new()
	_disc.name = "Disc"
	add_child(_disc)

	var body := MeshInstance3D.new()
	var puck := CylinderMesh.new()
	puck.top_radius = disc_radius
	puck.bottom_radius = disc_radius * 0.85
	puck.height = 0.09
	body.mesh = puck
	var bm := StandardMaterial3D.new()
	bm.albedo_color = Color(0.13, 0.14, 0.17)
	bm.metallic = 0.6
	bm.roughness = 0.4
	body.material_override = bm
	body.position.y = 0.045
	_disc.add_child(body)

	# Emissive ring so the armed disc is findable on a dark floor across the room.
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = disc_radius * 0.72
	torus.outer_radius = disc_radius * 0.95
	ring.mesh = torus
	ring.material_override = _glow_material(0.9, false)
	ring.position.y = 0.095
	_disc.add_child(ring)

	# Containment dome — the readable "this volume is the trap" shape.
	_dome = MeshInstance3D.new()
	_dome.name = "Dome"
	var sphere := SphereMesh.new()
	sphere.radius = field_radius
	# `height` must EQUAL the radius for a hemisphere, not double it — `is_hemisphere`
	# keeps the top half of a sphere `height` tall, so the usual radius*2 gives a dome
	# twice as tall as it is wide. It read as an egg standing on the floor.
	sphere.height = field_radius
	sphere.is_hemisphere = true
	sphere.radial_segments = 32
	sphere.rings = 12
	_dome.mesh = sphere
	# Front faces only: an alpha shell you see both walls of doubles up into something
	# solid, and the whole job of the dome is to show you the ghosts inside it.
	_dome_mat = _glow_material(0.16, false)
	_dome.material_override = _dome_mat
	add_child(_dome)

	# The vortex itself: a cone from the throat up to the rim. This is the part that
	# says "everything above me is being pulled down", which the dome alone does not.
	_vortex = MeshInstance3D.new()
	_vortex.name = "Vortex"
	var cone := CylinderMesh.new()
	cone.top_radius = field_radius * 0.85
	cone.bottom_radius = 0.06
	cone.height = field_height * 0.55
	cone.radial_segments = 24
	_vortex.mesh = cone
	_vortex_mat = _glow_material(0.2, true)
	_vortex.material_override = _vortex_mat
	_vortex.position.y = mouth_height + cone.height * 0.5
	add_child(_vortex)


## Additive, not alpha-blended. An alpha field paints OVER whatever is behind it, so a
## ghost being hauled through the dome disappears behind the effect that is eating it;
## additive can only ever brighten, so the contents stay readable no matter how many
## layers of field are stacked in front of them. Same reason the beam is unshaded.
func _glow_material(alpha: float, double_sided: bool) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(field_color.r, field_color.g, field_color.b, alpha)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.emission_enabled = true
	mat.emission = field_color
	mat.emission_energy_multiplier = 1.6
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if double_sided:
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


func _set_field_visible(on: bool) -> void:
	if _dome != null:
		_dome.visible = on
	if _vortex != null:
		_vortex.visible = on


## Procedural only, same rule as [BaseGhost]: no animation tracks anywhere in this
## system. The dome breathes, the vortex spins, and both brighten on a capture.
func _animate(_delta: float) -> void:
	if state != State.ARMED:
		return
	var pulse: float = 1.0 + sin(_t * 3.4) * 0.03
	# Last two seconds it flickers and shrinks, so a trap about to expire reads as one.
	var fade: float = clampf(_time_left / 2.0, 0.0, 1.0)
	var blink: float = 1.0 if fade >= 1.0 else lerpf(0.35, 1.0, absf(sin(_t * 9.0)))

	if _dome != null:
		_dome.scale = Vector3.ONE * pulse * lerpf(0.85, 1.0, fade)
		_dome_mat.albedo_color.a = (0.16 + _flash * 0.3) * blink
		_dome_mat.emission_energy_multiplier = 1.6 + _flash * 4.0
	if _vortex != null:
		_vortex.rotation.y = _t * 5.0
		_vortex.scale = Vector3(pulse, 1.0, pulse) * lerpf(0.85, 1.0, fade)
		_vortex_mat.albedo_color.a = (0.2 + _flash * 0.3) * blink
		_vortex_mat.emission_energy_multiplier = 1.6 + _flash * 5.0
