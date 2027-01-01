class_name PlayerController
extends Node
## A human's hands on a Pawn: keyboard and mouse into PawnIntents, and the camera
## onto the pawn's eye. The brain half of the contract (PawnIntents) -- an AI
## brain is the other kind, and the pawn cannot tell them apart.
##
## Look is the CAMERA's: whoever turns the camera (the debug camera's mouse-look
## today, a proper rig later) is turning the player, and this reads where it
## points. So nothing here fights anything else for the mouse.
##
## Input is gathered every frame and the pawn moves on the physics tick; the
## camera follows the body's INTERPOLATED position, so a 30 Hz body under a
## faster picture still reads as smooth.
##
## Keys are INPUT ACTIONS (project.godot), so the Options menu can rebind them:
## move_forward/back/left/right (WASD), sprint (SHIFT, forward only, and not while
## firing or aiming -- the gun comes up first), jump (SPACE; at a ledge it climbs),
## crouch (C or CTRL; at a run, a slide), grapple (Q, held), aim (RMB), fire (LMB),
## reload (R), melee (E). Sprint, aim and crouch can each be HOLD or TOGGLE (Options).

var pawn: Pawn
var camera: Camera3D
## The player's level, XP and skill tree: the player's, not the pawn's -- it outlives a
## pawn. The pawn possessed carries it (PlayerLevel.SOURCE_META), so its kills pay.
var progress := PlayerLevel.new()
## Act on the keyboard without the mouse captured. For scripted gates, which
## synthesise keys and must not steal the cursor.
var drive_uncaptured := false
## The mouse buttons belong to something else for now -- the mine world's build
## mode (Docs/MineWorld.md 8): no trigger, no sights, until it is let go.
var hold_fire := false
## Only the sights belong to something else (the mine world's off-hand up:
## RMB is that hand's, Docs/Inventory.md round four); the trigger stays.
var hold_aim := false
## Hold or toggle, from the Options menu (BrickcityMenuHost). Static: one player.
static var toggle_sprint := false
static var toggle_aim := false
static var toggle_crouch := false
var _sprint_on := false
var _aim_on := false
var _crouch_on := false
## The melee button means something else here first: `() -> bool`, true when it was
## used (the scene's rodeo climb onto a mech in reach). Else the press is a melee.
var melee_context := Callable()
## The hands and the camera's feel (PlayerView), when there is one. It says when
## the gun is up enough to fire.
var view: PlayerView
## The eye's height over the feet, eased: a crouch or a slide lowers the view
## over a tenth of a second instead of dropping it a brick in one frame.
var _eye_h := 0.0
const EYE_EASE := 14.0
## The eye over a step: late, not thrown up it in a tick.
var _steps := StepEase.new()
## The pawn's eye snaps taken so far (Pawn.eye_snapped_interpolated).
var _snapped := 0.0


func possess(p: Pawn, cam: Camera3D) -> void:
	pawn = p
	camera = cam
	pawn.is_player = true
	pawn.set_meta(PlayerLevel.SOURCE_META, progress)
	pawn.intents.clear()
	_eye_h = pawn.eye_height()
	_sync_look()
	_follow(0.0)


func release() -> void:
	if pawn != null:
		pawn.intents.clear()
		pawn.is_player = false
		if is_instance_valid(pawn) and pawn.has_meta(PlayerLevel.SOURCE_META):
			pawn.remove_meta(PlayerLevel.SOURCE_META)
	pawn = null
	camera = null


func is_possessing() -> bool:
	return pawn != null and is_instance_valid(pawn) and camera != null


func _active() -> bool:
	return drive_uncaptured or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if not is_possessing() or not _active():
		return
	if event.is_echo():
		return
	if _pressed(event, &"jump"):
		pawn.intents.jump = true
	if _pressed(event, &"reload"):
		pawn.intents.reload = true
	if _pressed(event, &"melee") and not InputDefaults.muted(event, &"melee"):
		if not (melee_context.is_valid() and bool(melee_context.call())):
			pawn.intents.melee = true
	# The toggles flip on the press, whatever was held.
	if _pressed(event, &"sprint"):
		_sprint_on = not _sprint_on
	if _pressed(event, &"aim"):
		_aim_on = not _aim_on
	if _pressed(event, &"crouch"):
		_crouch_on = not _crouch_on


static func _pressed(event: InputEvent, action: StringName) -> bool:
	return InputMap.has_action(action) and event.is_action_pressed(action)


static func _down(action: StringName) -> bool:
	return InputMap.has_action(action) and Input.is_action_pressed(action)


func _process(delta: float) -> void:
	if not is_possessing():
		return
	var it := pawn.intents
	# On a planet the look is measured in the pawn's carried frame: the camera
	# turns with the ground (Docs/Planets.md 11.7). Never set in the flat game.
	if Gravity.planet != null and camera is PlayerCamera:
		(camera as PlayerCamera).set_frame(_to_view().basis * pawn.body.global_transform.basis.orthonormalized())
	if pawn.floor_turn != 0.0 and camera is PlayerCamera and pawn.body.is_on_floor():
		# Standing on a turning cog: the view turns with it (Docs/MineKinetics.md 4).
		(camera as PlayerCamera).add_look(pawn.floor_turn * delta, 0.0)
	# Standing on a deck that turns, the view turns with it; and forward is where
	# they look, whichever way the ship lies.
	var deck := _deck_turn()
	var yaw := NAN if deck == Basis.IDENTITY else atan2(deck.z.x, deck.z.z)
	if not is_nan(yaw) and not is_nan(_deck_yaw) and camera is PlayerCamera:
		(camera as PlayerCamera).add_look(wrapf(yaw - _deck_yaw, -PI, PI), 0.0)
	_deck_yaw = yaw
	_sync_look()
	if _active():
		var basis := Basis(Vector3.UP, it.look_yaw)
		if Gravity.planet != null:
			basis = pawn.body.global_transform.basis.orthonormalized() * basis
		# The left stick walks as far as it is pushed (a little: slowly), the
		# keys at full (Docs/Controller.md 3); get_vector applies the deadzone.
		var mv := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
		var forward := mv.y < -0.5
		var wish := basis.x * mv.x + basis.z * mv.y
		it.move = deck.inverse() * wish.limit_length(1.0)
		var trigger := _down(&"fire") and not hold_fire
		it.aim = (_aim_on if toggle_aim else _down(&"aim")) and not hold_fire and not hold_aim
		# A sprint is forwards, and the trigger or the sights end it -- a toggled one
		# too, which then has to be switched on again.
		if not forward or trigger or it.aim:
			_sprint_on = false
		it.run = (_sprint_on if toggle_sprint else _down(&"sprint")) and forward \
				and not trigger and not it.aim
		it.crouch = _crouch_on if toggle_crouch else _down(&"crouch")
		# Q is the ability slot: the grapple's hold, unless the slot holds another
		# ability (PlayerArsenal fires that one on the press).
		it.grapple = InputDefaults.down(&"grapple") and progress.ability() == &"grapple"
		it.jump_held = _down(&"jump")
		# Held through a sprint, the round waits for the gun to come up.
		it.fire = trigger and (view == null or view.can_fire())
	else:
		it.move = Vector3.ZERO
		it.run = false
		it.crouch = false
		it.fire = false
		it.aim = false
		it.grapple = false
		it.jump_held = false
	_follow(delta)


func _sync_look() -> void:
	var r := camera.global_rotation
	if camera is PlayerCamera and (camera as PlayerCamera).frame != Basis.IDENTITY:
		r = (camera as PlayerCamera).look_angles()
	pawn.intents.look_yaw = r.y
	pawn.intents.look_pitch = r.x


func _follow(delta: float) -> void:
	var h := pawn.eye_height()
	var snapped_now := pawn.eye_snapped_interpolated()
	_eye_h += snapped_now - _snapped
	_snapped = snapped_now
	_eye_h = h if delta <= 0.0 else lerpf(_eye_h, h, 1.0 - exp(-EYE_EASE * delta))
	var up := pawn.up
	if pawn.ghost != null and is_instance_valid(pawn.ghost):
		# Up on a deck that rolls, for THIS frame: the pawn's is the last tick's, and
		# stepped the eye a centimetre 30 times a second.
		var now: Vector3 = pawn.ghost.ghost_up()
		if now.dot(up) > 0.97:
			up = now
	if delta <= 0.0:
		_steps.reset(pawn.stepped_interpolated())
	else:
		_steps.step(pawn.stepped_interpolated(), delta)
	var half := pawn.height_interpolated() * 0.5
	var middle := pawn.feet_interpolated() + pawn.up * half
	camera.global_position = _to_view() * (middle + up * (_eye_h - half - _steps.lag))


## Aboard, on the flat world: how the real ship is turned over its slot, round the
## world's up. The body walks the still ghost, the look is the world's.
func _deck_turn() -> Basis:
	if Gravity.planet != null or pawn.ghost == null or not is_instance_valid(pawn.ghost):
		return Basis.IDENTITY
	var z: Vector3 = pawn.ghost.ghost_to_real().basis.z
	return Basis(Vector3.UP, atan2(z.x, z.z))


var _deck_yaw := NAN


## From where the pawn's body is to where it is seen: nothing, but aboard a ship's
## ghost hull (Docs/Hulls.md 7b) the real ship's transform over its slot -- the
## body walks the still ghost, the camera rides the ship.
func _to_view() -> Transform3D:
	if pawn.ghost != null and is_instance_valid(pawn.ghost):
		return pawn.ghost.ghost_to_real()
	return Transform3D.IDENTITY
