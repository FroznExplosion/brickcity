extends SceneTree

## Acceptance probe for Pawn: the motor answers to intents, whoever fills them.
##
##     godot --headless --path . --script tools/probes/pawn_probe.gd
##
## No keyboard here: the intents are scripted, which is exactly what an AI brain
## will do. Two pawns run the same script side by side and must end where each
## other ended, to the millimetre -- the motor is a function of its intents and
## its world, on the physics tick, and that is what lets a co-op host and a
## client, or a replay, agree about where a soldier walked.

const SCRIPT_TICKS := 150
const APART := 20.0

var _pass := 0
var _fail := 0
var _pawns: Array[Pawn] = []
var _tick := 0
var _path: Array = [[], []]


func _init() -> void:
	print("pawn probe")
	var ground := StaticBody3D.new()
	ground.collision_layer = Layers.WORLD
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	ground.add_child(shape)
	root.add_child(ground)
	for i in 2:
		# The same kerb in front of each.
		var kerb := StaticBody3D.new()
		kerb.collision_layer = Layers.WORLD
		var ks := CollisionShape3D.new()
		var kb := BoxShape3D.new()
		kb.size = Vector3(4.0, 0.3, 0.6)
		ks.shape = kb
		kerb.add_child(ks)
		root.add_child(kerb)
		kerb.position = Vector3(i * APART, 0.15, 4.0)
		_pawns.append(Pawn.spawn(root, Vector3(i * APART, 1.0, 0.0), 1))
	_build_steps()
	physics_frame.connect(_tick_script)


## One brick course to go over (Pawn.STEP_HEIGHT), two that nobody does: a lane
## each, walked, run, and run by a player's moves (PawnMoves), from STARTS
## places so that the body meets it at every part of a stride. The kerb above is
## 0.3 m, and a run was stopped dead by a brick, 0.42, for three months.
const STARTS := 8
const STEP_X := -85.0
var _steppers: Array = []   # [pawn, how, courses, z past the wall]
## For each of them, each tick: [feet's height, Pawn.stepped].
var _heights: Array = []


func _build_steps() -> void:
	for courses: int in [1, 2]:
		var lane := 0
		var z := -40.0 * (courses - 1)
		for how in ["walk", "run", "player"]:
			for k in STARTS:
				var x := STEP_X + lane * 3.0
				lane += 1
				var wall := StaticBody3D.new()
				wall.collision_layer = Layers.WORLD
				var ws := CollisionShape3D.new()
				var wb := BoxShape3D.new()
				wb.size = Vector3(2.4, Pawn.BRICK_M * courses, 0.35)
				ws.shape = wb
				wall.add_child(ws)
				root.add_child(wall)
				wall.position = Vector3(x, wb.size.y * 0.5, z + 4.0)
				var p := Pawn.spawn(root, Vector3(x, 0.02, z - 0.024 * k), 1)
				if how == "player":
					p.moves = PawnMoves.new(p)
				_steppers.append([p, how, courses, z + 5.0])
				_heights.append([])


func _drive_steps(t: int) -> void:
	for e in _steppers:
		var it: PawnIntents = (e[0] as Pawn).intents
		it.move = Vector3(0.0, 0.0, 1.0) if t > 10 and t < 120 else Vector3.ZERO
		it.run = e[1] != "walk"


func _check_steps() -> void:
	for how in ["walk", "run", "player"]:
		var over := 0
		var high := 0
		for e in _steppers:
			if e[1] == how and (e[0] as Pawn).feet().z > float(e[3]):
				if e[2] == 1:
					over += 1
				else:
					high += 1
		_ok("a course of brick is gone over: %s" % how, over == STARTS, "%d of %d" % [over, STARTS])
		_ok("and two are not", high == 0, "%d went over" % high)


## The eye over that course of brick (StepEase), drawn at 120 frames a second
## between the recorded ticks as the player's camera is: no faster up or down
## than EYE_MOST, where the feet go at 12.6 m/s, and back at its height after.
const EYE_MOST := 3.0


func _check_eye() -> void:
	for how in ["walk", "run", "player"]:
		var feet_most := 0.0
		var eye_most := 0.0
		var left := 0.0
		for i in _steppers.size():
			if _steppers[i][1] != how or _steppers[i][2] != 1:
				continue
			var ease := StepEase.new()
			ease.reset(_heights[i][11][1])
			var was := NAN
			for t in range(12, _heights[i].size()):
				var a: Array = _heights[i][t - 1]
				var b: Array = _heights[i][t]
				feet_most = maxf(feet_most, absf(b[0] - a[0]) * 30.0)
				for k in 4:
					var f := (k + 1) / 4.0
					var y := lerpf(a[0], b[0], f) - ease.step(lerpf(a[1], b[1], f), 1.0 / 120.0)
					if not is_nan(was):
						eye_most = maxf(eye_most, absf(y - was) * 120.0)
					was = y
			left = maxf(left, absf(ease.lag))
		_ok("the eye is eased over a step: %s" % how, eye_most < EYE_MOST and left < 0.01,
				"eye %.1f m/s at most, feet %.1f; %.3f m behind at the end" % [eye_most, feet_most, left])


## The "brain": walk forward over the kerb, run, crouch, strafe, jump.
func _drive(p: Pawn, t: int) -> void:
	var it := p.intents
	it.move = Vector3.ZERO
	it.run = false
	it.crouch = false
	if t > 10 and t < 60:
		it.move = Vector3(0.0, 0.0, 1.0)
	elif t < 80:
		it.move = Vector3(0.0, 0.0, 1.0)
		it.run = true
	elif t < 100:
		it.move = Vector3(1.0, 0.0, 0.0)
		it.crouch = true
	elif t == 110:
		it.jump = true


func _tick_script() -> void:
	_tick += 1
	for i in 2:
		_drive(_pawns[i], _tick)
		_path[i].append(_pawns[i].feet() - Vector3(i * APART, 0.0, 0.0))
	_drive_steps(_tick)
	for i in _steppers.size():
		var p: Pawn = _steppers[i][0]
		_heights[i].append([p.feet().y, p.stepped])
	if _tick == 95:
		_ok("a crouch request crouches", _pawns[0].is_crouched())
	if _tick == SCRIPT_TICKS:
		_finish()


func _finish() -> void:
	var a: Pawn = _pawns[0]
	_ok("it walked forward and over the kerb", a.feet().z > 5.0, "z %.2f" % a.feet().z)
	# Crouched: 20 ticks at CROUCH_SPEED is 0.81 m.
	_ok("and strafed, at crouching speed", absf(a.feet().x - Pawn.CROUCH_SPEED * 20.0 / 30.0) < 0.05,
			"x %.2f" % a.feet().x)
	_ok("and came down from its jump onto the ground", a.is_on_floor() and a.feet().y < 0.05,
			"feet %.3f" % a.feet().y)
	var high := 0.0
	for p in _path[0]:
		high = maxf(high, (p as Vector3).y)
	_ok("the jump left the ground", high > 0.3, "%.2f m" % high)
	var worst := 0.0
	for k in _path[0].size():
		worst = maxf(worst, (_path[0][k] as Vector3).distance_to(_path[1][k]))
	_ok("two pawns given the same intents walk the same path", worst < 0.001,
			"worst %.5f m over %d ticks" % [worst, _path[0].size()])
	_ok("with health, found where a bullet looks for it",
			a.health != null and a.body.get_node_or_null(^"HealthPool") == a.health)
	_check_steps()
	_check_eye()
	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s%s" % [what, ("  " + detail) if detail else ""])
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])
