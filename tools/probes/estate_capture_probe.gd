extends SceneTree

## The estate's capture: the guardian tug-of-war and the beam tools
## (Docs/EstateCapture.md; scripts/estate/capture/).
##
##     godot --headless --path . --script res://tools/probes/estate_capture_probe.gd
##
## Every frame is stepped by hand at 1/60 s (the beams, ghosts, pools and the host's
## GuardianCapture have their own processing turned off), so the numbers are the same on
## every run. A "player" is a Node3D aim source with a VacuumBeam, as on a camera. Perfect
## countering is the beam's `base_counter` = 1 (a player sweeping exactly against the lunge).
##
## What each check is for (the doc section it guards):
##   plasma unchanged   a BeamTool in PLASMA mode leaves the beam as the defense scene has it
##                      (same frames to burst a common as a bare beam)                    3.1
##   tug                one beam on a guardian starts a TUG at the start mark; plasma wears it
##                      to its floor, never kills it                                       2.1
##   adds up            two beams win sooner than one; countering wins sooner than not     2.2
##   win                bar to 1 = CAPTURED: won(carries), on_won, the guardian gone       2.3
##   loss               bar to 0 = ESCAPED: every beam on it overloaded, cannot come back
##                      on until the lockout ends; FREE after                              2.3
##   let go             nobody holding it for LET_GO_SECONDS = FREE, bar back to start     2.3
##   no box             a field's suction does not move a guardian                         2.3
##   remote beam        a beam known only by eye and aim (a client's player on the host)
##                      pulls a guardian in its cone and adds to a local beam; one aimed
##                      away pulls nothing                                                 2.2
##   scaling            rate_out_for grows with players, less than the beams do            2.2
##   freeze             a frozen guardian barely fights; freeze + plasma beats plasma + plasma
##                      on a fresh guardian                                                3.3
##   torch              cuts furniture fast; never grabs a free spirit                     3.2
##   tether             drags furniture; pulls a guardian's bar harder than plasma         3.4
##   locks              the right mode opens a lock in its work time; a wrong one never;
##                      open_sink gets the panel id; held on, it does not jump to the next lock;
##                      modes are gated by unlock; with
##                      placeholder off it builds no box or body, and shut again shows none 4

const DT := 1.0 / 60.0

var _pass := 0
var _fail := 0
var _world: Node3D
var _plasma: Element
var _matrix: EffectivenessMatrix


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what, ("   " + detail) if detail != "" else "")
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	_matrix = EffectivenessMatrix.new()
	_matrix.table = {&"energy": {&"ectoplasm": 1.6, &"object": BaseGhost.PLASMA_ON_OBJECT}}
	_plasma = Element.new()
	_plasma.id = &"energy"
	_plasma.tuned_layer_type = BaseGhost.ECTOPLASM_LAYER

	_check_plasma_unchanged()
	_check_tug()
	_check_adds_up()
	_check_win()
	_check_loss()
	_check_let_go()
	_check_no_box()
	_check_remote()
	_check_scaling()
	_check_freeze()
	_check_torch()
	_check_tether()
	_check_locks()

	print("[estate-capture] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------------------- set-up

func _clear() -> void:
	for c in _world.get_children():
		_world.remove_child(c)
		c.free()


## A player: an aim source at `at` looking at `look`, with a beam on it.
func _player(at: Vector3, look: Vector3, counter: float = 0.0) -> VacuumBeam:
	var eye := Node3D.new()
	_world.add_child(eye)
	eye.global_position = at
	eye.look_at(look, Vector3.UP)
	var b := VacuumBeam.new()
	b.aim_source = eye
	b.element = _plasma
	b.base_counter = counter
	eye.add_child(b)
	b.set_process(false)
	return b


func _guardian(at: Vector3, id: StringName = &"g1") -> GuardianSpirit:
	var g := GuardianSpirit.new()
	g.name = String(id)
	g.matrix = _matrix
	g.carries = &"seal_a"
	g.configure_naked(&"guardian")
	_world.add_child(g)
	g.global_position = at
	_freeze_node(g)
	return g


func _common(at: Vector3, possessed: bool) -> BaseGhost:
	var g := BaseGhost.new()
	g.matrix = _matrix
	if possessed:
		g.configure(PossessablePropData.new())
	else:
		g.configure_naked()
	_world.add_child(g)
	g.global_position = at
	_freeze_node(g)
	return g


func _freeze_node(g: BaseGhost) -> void:
	g.set_process(false)
	if g.pool != null:
		g.pool.set_physics_process(false)


func _capture(gs: Array) -> GuardianCapture:
	var c := GuardianCapture.new()
	c.auto_step = false
	_world.add_child(c)
	for g in gs:
		c.add_guardian(g)
	return c


## One frame: beams, then the host, then the ghosts' own clocks.
func _frame(beams: Array, ghosts: Array, cap: GuardianCapture = null, tools: Array = []) -> void:
	for t in tools:
		if is_instance_valid(t):
			t._process(DT)
	for b in beams:
		if is_instance_valid(b):
			b._process(DT)
	if cap != null:
		cap.step(DT)
	for g in ghosts:
		if is_instance_valid(g) and not g.is_queued_for_deletion():
			g._process(DT)
			if g.pool != null:
				g.pool._physics_process(DT)
			var ch = g.get_node_or_null(^"EstateChill")
			if ch != null:
				ch._process(DT)


func _on(beams: Array) -> void:
	for b in beams:
		b.set_active(true)


## Seconds until the guardian `id` reaches `state`, or -1 within `limit`.
func _time_to(state: int, cap: GuardianCapture, beams: Array, g: GuardianSpirit,
		limit: float = 60.0, tools: Array = []) -> float:
	var t := 0.0
	while t < limit:
		_frame(beams, [g], cap, tools)
		t += DT
		if cap.state_of(&"g1") == state:
			return t
	return -1.0


# ------------------------------------------------------------------------- checks

func _check_plasma_unchanged() -> void:
	_clear()
	var frames := []
	for with_tool in [false, true]:
		var g := _common(Vector3(0, 0, -4), false)
		var b := _player(Vector3(0, 1, 0), Vector3(0, 1, -4))
		if with_tool:
			var t := BeamTool.attach(b)
			t.press(true)
		else:
			b.set_active(true)
		var n := 0
		while is_instance_valid(g) and g.phase != BaseGhost.Phase.GONE and n < 600:
			_frame([b], [g])
			n += 1
		frames.append(n)
		_clear()
	_ok("plasma unchanged: a common bursts in the same frames with a BeamTool on the beam",
		frames[0] == frames[1] and frames[0] < 600, "bare %d, tool %d" % frames)


func _check_tug() -> void:
	_clear()
	var g := _guardian(Vector3(0, 0, -5))
	var b := _player(Vector3(0, 1, 0), Vector3(0, 1, -5))
	var cap := _capture([g])
	b.set_active(true)
	_frame([b], [g], cap)
	_frame([b], [g], cap)
	_ok("tug: one beam on a guardian starts a TUG", cap.state_of(&"g1") == GuardianCapture.State.TUG)
	_ok("tug: the bar starts at the start mark", absf(cap.bar_of(&"g1") - CaptureTug.START) < 0.02,
		"%.3f" % cap.bar_of(&"g1"))
	var lowest := 1.0
	for i in 600:
		_frame([b], [g], cap)
		if is_instance_valid(g) and g.phase != BaseGhost.Phase.GONE:
			lowest = minf(lowest, g.ghost_fraction())
	_ok("tug: plasma wears it to its floor and never kills it",
		lowest <= g.subdue_floor + 0.01 and lowest > 0.0, "lowest %.3f" % lowest)


func _check_adds_up() -> void:
	var times := {}
	for case in ["one", "two", "counter"]:
		_clear()
		var g := _guardian(Vector3(0, 0, -5))
		g.surge_every = 1e9                # no surges: compare the steady pull
		var beams: Array = [_player(Vector3(0, 1, 0), Vector3(0, 1, -5),
			1.0 if case == "counter" else 0.0)]
		if case == "two":
			beams.append(_player(Vector3(1.5, 1, 0), Vector3(0, 1, -5)))
		var cap := _capture([g])
		_on(beams)
		times[case] = _time_to(GuardianCapture.State.CAPTURED, cap, beams, g)
	print("    one beam %.2f s, two beams %.2f s, one countering %.2f s"
		% [times["one"], times["two"], times["counter"]])
	_ok("adds up: one beam wins in the end (no surges)", times["one"] > 0.0)
	_ok("adds up: two beams win sooner than one", times["two"] > 0.0 and times["two"] < times["one"])
	_ok("adds up: countering wins sooner than not",
		times["counter"] > 0.0 and times["counter"] < times["one"])


func _check_win() -> void:
	_clear()
	var g := _guardian(Vector3(0, 0, -5))
	g.surge_every = 1e9
	var b1 := _player(Vector3(0, 1, 0), Vector3(0, 1, -5), 1.0)
	var b2 := _player(Vector3(1.5, 1, 0), Vector3(0, 1, -5), 1.0)
	var cap := _capture([g])
	var got := {}
	cap.won.connect(func(id: StringName, carries: StringName, _at: Vector3) -> void:
		got["won"] = [id, carries])
	cap.on_won = func(carries: StringName, _at: Vector3) -> void: got["on_won"] = carries
	_on([b1, b2])
	var t := _time_to(GuardianCapture.State.CAPTURED, cap, [b1, b2], g)
	_ok("win: two countering beams capture it", t > 0.0, "%.2f s" % t)
	_ok("win: won(id, carries) and on_won(carries)",
		got.get("won", []) == [&"g1", &"seal_a"] and got.get("on_won") == &"seal_a", str(got))
	_ok("win: the guardian is GONE (into the vessel)",
		not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE)


func _check_loss() -> void:
	_clear()
	var g := _guardian(Vector3(0, 0, -5))
	g.surge_every = 0.5                     # surging all the time
	g.surge_seconds = 1e9
	# Aimed well off the guardian: only the outer zone, the weak grip.
	var b := _player(Vector3(0, 1, 0), Vector3(2.4, 1, -5))
	var tool := BeamTool.attach(b)
	var cap := _capture([g])
	tool.press(true)
	var t := _time_to(GuardianCapture.State.ESCAPED, cap, [b], g, 30.0, [tool])
	_ok("loss: a fresh surging guardian breaks a weak hold", t > 0.0, "%.2f s" % t)
	_ok("loss: the beam on it is overloaded and off", tool.is_overloaded() and not b.active,
		"left %.2f" % tool.overload_left())
	_frame([b], [g], cap, [tool])
	_ok("loss: holding the trigger does not bring it back during the lockout", not b.active)
	var back := _time_to(GuardianCapture.State.FREE, cap, [b], g, 10.0, [tool])
	_ok("loss: FREE again after the lockout", back > 0.0 and absf(back - cap.lockout_seconds) < 0.2,
		"%.2f s" % back)
	for i in 3:
		_frame([b], [g], cap, [tool])
	_ok("loss: the beam comes back on once the lockout is over", b.active)


func _check_let_go() -> void:
	_clear()
	var g := _guardian(Vector3(0, 0, -5))
	g.surge_every = 1e9
	var b := _player(Vector3(0, 1, 0), Vector3(0, 1, -5), 1.0)
	var cap := _capture([g])
	b.set_active(true)
	for i in 60:
		_frame([b], [g], cap)
	var mid := cap.bar_of(&"g1")
	b.set_active(false)
	var t := _time_to(GuardianCapture.State.FREE, cap, [b], g, 5.0)
	_ok("let go: nobody holding it = FREE after LET_GO_SECONDS",
		t > 0.0 and absf(t - GuardianCapture.LET_GO_SECONDS) < 0.05, "%.2f s" % t)
	_ok("let go: the bar is back at the start", mid > CaptureTug.START + 0.01
		and absf(cap.bar_of(&"g1") - CaptureTug.START) < 0.001,
		"was %.2f, now %.2f" % [mid, cap.bar_of(&"g1")])


func _check_no_box() -> void:
	_clear()
	var g := _guardian(Vector3(0, 0, -5))
	var before := g.global_position
	for i in 60:
		g.apply_suction(Vector3.ZERO, DT, 10.0)
	_ok("no box: a field's suction does not move a guardian", g.global_position == before)


func _check_remote() -> void:
	_clear()
	var g := _guardian(Vector3(0, 0, -5))
	var cap := _capture([g])
	var eye := Vector3(1.5, 1.6, 0)
	cap.pull_from_aim(eye, (Vector3(5, 0, -5) - eye).normalized(), DT)
	_ok("remote beam: aimed away, it pulls nothing", not g.is_pulled())
	cap.pull_from_aim(eye, (g.aim_center() - eye).normalized(), DT)
	var one := g.tug.pending_pull()
	_ok("remote beam: aimed at a guardian, it pulls like a beam in the inner zone",
		absf(one - DT) < 1e-6, "%.4f" % one)
	var b := _player(Vector3(0, 1, 0), Vector3(0, 1, -5))
	b.set_active(true)
	b._process(DT)
	_ok("remote beam: adds to a local beam on the same guardian", g.tug.pending_pull() > one * 1.9,
		"%.4f" % g.tug.pending_pull())


func _check_scaling() -> void:
	var r := []
	for n in [1, 2, 4]:
		r.append(GuardianCapture.rate_out_for(n, 1.0))
	_ok("scaling: the guardian pulls harder with more players, less than the beams add",
		r[0] == 1.0 and r[1] > r[0] and r[2] > r[1] and r[1] < 2.0 and r[2] < 4.0, str(r))


func _check_freeze() -> void:
	_clear()
	var g := _guardian(Vector3(0, 0, -5))
	var b := _player(Vector3(0, 1, 0), Vector3(0, 1, -5))
	var tool := BeamTool.attach(b)
	tool.unlock(BeamTool.Mode.FREEZE)
	tool.set_mode(BeamTool.Mode.FREEZE)
	var fresh := g.fight()
	tool.press(true)
	for i in 120:
		_frame([b], [g], null, [tool])
	_ok("freeze: a frozen guardian barely fights", g.fight() < fresh * 0.2,
		"%.2f -> %.2f" % [fresh, g.fight()])
	_ok("freeze: the nozzle burns nothing", g.ghost_fraction() > 0.99, "%.3f" % g.ghost_fraction())

	# With surges on: one plasma beam alone against a fresh guardian, then a second player
	# freezing it while the first pulls.
	var times := {}
	for case in ["plasma", "freeze+plasma"]:
		_clear()
		g = _guardian(Vector3(0, 0, -5))
		var b1 := _player(Vector3(0, 1, 0), Vector3(0, 1, -5))
		var t1 := BeamTool.attach(b1)
		var beams: Array = [b1]
		var tools: Array = [t1]
		if case == "freeze+plasma":
			var b2 := _player(Vector3(1.5, 1, 0), Vector3(0, 1, -5))
			var t2 := BeamTool.attach(b2)
			t2.unlock(BeamTool.Mode.FREEZE)
			t2.set_mode(BeamTool.Mode.FREEZE)
			beams.append(b2)
			tools.append(t2)
		var cap := _capture([g])
		for t in tools:
			t.press(true)
		times[case] = _time_to(GuardianCapture.State.CAPTURED, cap, beams, g, 60.0, tools)
	print("    plasma alone %.2f s, freeze+plasma %.2f s (-1 = not captured)"
		% [times["plasma"], times["freeze+plasma"]])
	_ok("freeze: a second player freezing it gets a lone plasma beam the capture sooner",
		times["freeze+plasma"] > 0.0 and (times["plasma"] < 0.0
			or times["freeze+plasma"] < times["plasma"]))


func _check_torch() -> void:
	_clear()
	var obj := _common(Vector3(0, 0, -4), true)
	var b := _player(Vector3(0, 1, 0), Vector3(0, 0.5, -4))
	var tool := BeamTool.attach(b)
	tool.unlock(BeamTool.Mode.TORCH)
	tool.set_mode(BeamTool.Mode.TORCH)
	var shell := obj.get_shell_hp()
	tool.press(true)
	var n := 0
	while is_instance_valid(obj) and obj.phase == BaseGhost.Phase.POSSESSED and n < 600:
		_frame([b], [obj], null, [tool])
		n += 1
	var secs := float(n) * DT
	var expect := shell / tool.torch_dps
	_ok("torch: cuts the furniture at its own rate", absf(secs - expect) < 0.3,
		"%.2f s for %.0f hp (expected %.2f)" % [secs, shell, expect])
	_clear()
	var spirit := _common(Vector3(0, 0, -4), false)
	b = _player(Vector3(0, 1, 0), Vector3(0, 1, -4))
	tool = BeamTool.attach(b)
	tool.unlock(BeamTool.Mode.TORCH)
	tool.set_mode(BeamTool.Mode.TORCH)
	tool.press(true)
	for i in 30:
		_frame([b], [spirit], null, [tool])
	_ok("torch: never grabs a free spirit", b.target_count() == 0 and spirit.ghost_fraction() == 1.0)


func _check_tether() -> void:
	_clear()
	var obj := _common(Vector3(0, 0, -8), true)
	var b := _player(Vector3(0, 1, 0), Vector3(0, 0.5, -8))
	var tool := BeamTool.attach(b)
	tool.unlock(BeamTool.Mode.TETHER)
	tool.set_mode(BeamTool.Mode.TETHER)
	var hp := obj.get_shell_hp()
	tool.press(true)
	for i in 60:
		_frame([b], [obj], null, [tool])
	var moved := 8.0 + obj.global_position.z
	_ok("tether: drags furniture toward the player", moved > 0.5, "%.2f m in 1 s" % moved)
	_ok("tether: burns nothing", obj.pool.get_layer_value(0) == hp)

	var pulls := {}
	for m in [BeamTool.Mode.PLASMA, BeamTool.Mode.TETHER]:
		_clear()
		var g := _guardian(Vector3(0, 0, -5))
		b = _player(Vector3(0, 1, 0), Vector3(0, 1, -5))
		tool = BeamTool.attach(b)
		tool.unlock(m)
		tool.set_mode(m)
		tool.press(true)
		_frame([b], [g], null, [tool])
		_frame([b], [g], null, [tool])
		pulls[m] = g.tug.pending_pull()
	_ok("tether: pulls a guardian's bar harder than plasma",
		pulls[BeamTool.Mode.TETHER] > pulls[BeamTool.Mode.PLASMA] * 1.4, str(pulls))


func _check_locks() -> void:
	_clear()
	var b := _player(Vector3(0, 1, 0), Vector3(0, 1.1, -6))
	var tool := BeamTool.attach(b)
	_ok("locks: a mode not unlocked cannot be picked", not tool.set_mode(BeamTool.Mode.TORCH))
	var lock := ToolLock.new()
	lock.tool = &"torch"
	lock.panel_id = &"grate_1"
	_world.add_child(lock)
	lock.global_position = Vector3(0, 0, -6)
	lock.set_process(false)
	tool.lock_source = func() -> Array: return [lock]
	tool.press(true)
	for i in 180:
		_frame([b], [], null, [tool])
	_ok("locks: plasma does not open a torch lock", not lock.is_open() and lock.progress == 0.0)
	tool.unlock(BeamTool.Mode.TORCH)
	tool.set_mode(BeamTool.Mode.TORCH)
	tool.press(true)
	var sunk := {}
	lock.open_sink = func(id: StringName) -> void:
		sunk["id"] = id
		lock.set_open(true)
	var n := 0
	while not lock.is_open() and n < 600:
		_frame([b], [], null, [tool])
		n += 1
		if n == 30:
			sunk["drawn"] = (b.get_node(^"BeamMesh") as Node3D).visible
	var secs := float(n) * DT
	_ok("locks: the torch opens it in its work time", lock.is_open()
		and absf(secs - lock.work_seconds) < 0.1, "%.2f s" % secs)
	_ok("locks: open_sink gets the panel id", sunk.get("id") == &"grate_1")
	_ok("locks: the stream is drawn onto the lock while working", sunk.get("drawn", false))

	# Docs/EstateCapture.md 4: once a lock opens, the held stream does not jump to the next.
	var next := ToolLock.new()
	next.tool = &"freeze"
	_world.add_child(next)
	next.global_position = Vector3(1.5, 0, -6)
	next.set_process(false)
	var wrongs := [0]
	next.wrong_tool.connect(func(_w: StringName, _n: StringName) -> void: wrongs[0] += 1)
	tool.lock_source = func() -> Array: return [lock, next]
	for i in 60:
		_frame([b], [], null, [tool])
	_ok("locks: held on after it opens, the stream does not jump to the next lock",
		wrongs[0] == 0 and not (b.get_node(^"BeamMesh") as Node3D).visible)
	tool.press(false)
	_frame([b], [], null, [tool])
	tool.press(true)
	for i in 5:
		_frame([b], [], null, [tool])
	_ok("locks: let go and pressed again, it takes the next lock", wrongs[0] == 1)

	var bare := ToolLock.new()
	bare.placeholder = false
	_world.add_child(bare)
	bare.set_open(true)
	bare.set_open(false)
	_ok("locks: placeholder off builds no box or body, opened and shut again",
		bare.get_child_count() == 0 and not bare.is_open() and bare.progress == 0.0)
