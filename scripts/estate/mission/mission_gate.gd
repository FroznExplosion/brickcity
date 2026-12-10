class_name MissionGate
extends RefCounted
## `mission_test.tscn -- --gate`: one relic mission played through by script,
## all six acts (Docs/HauntRun.md 12.7). Headless.
##
## What each check is for (the beats of HauntRun.md 10.1):
##   approach   RUSH haunts spawn ahead of the player; damage makes a peak and
##              a horde; a death costs a life and comes back at CP0.
##   entry      past the porch the front door slams and the foyer wakes; the
##              foyer cleared is the gear change to EXPLORE, CP1.
##   explore    a piece room wakes on its trigger; its guard (a special in
##              furniture) is broken, worn down by the beam and boxed; the
##              piece drops and is picked up. The clock is a noise trap.
##   holdout    CP2 at the conservatory with the three pieces; set in the
##              frame they start the holdout: three lanes, a tower built is
##              recorded, ghosts come, the Seal assembles; whole -> DESCENT,
##              CP3, the cellar door opens, the stand ends.
##   descent    hordes come out of rooms already explored; a wipe loads CP3
##              as it was (the tower, the Seal in hand, its lives).
##   defense    CP4 at the portal door; the Seal on the portal; a lane more
##              each round; the Seal destroyed costs a life and loads CP4;
##              CP5 after round 3; the boss wears the boiler; the last round
##              cleared fills the Seal: WON.
##   difficulty (HauntRun.md 13) the tier (medium unless --tier=) in the state;
##              the stands rolled from the plan file, the preview from the
##              roll; a special takes a tower and leaves it standing; call
##              early sends the next wave with a bonus; the emergency build
##              (slow motion, build mode, full refunds, one free then bought
##              for plasma); fast forward; the Seal's one pulse; walls spawns
##              each behind a tell; ghosts fit their doors; waves pulled
##              forward when the defense kills fast.
##   replay     the whole mission's commands, replayed on a client director
##              over JSON, give the host's state (what the Net chat sends).
##
## Any tier (`-- --gate --tier=<name>`, HauntRun.md 13.1): the checks read the
## tier's own lives and rules, so every tier passes the same gate.
##
## Shortened for the gate (and only here): the assembly 12 s, a defense
## round's charge 10 s. Everything else is the mission's own numbers.

var s: MissionScene
var tally := [0, 0]


func check(label: String, ok: bool) -> void:
	tally[0 if ok else 1] += 1
	print("[mission] %s  %s" % ["ok  " if ok else "FAIL", label])


func frames(n: int) -> void:
	for i in n:
		await s.get_tree().physics_frame


## Wait up to `seconds` (physics time) for `cond`; true if it came.
func until(cond: Callable, seconds: float, each := Callable()) -> bool:
	var t := 0
	while t < int(seconds * 60.0):
		if cond.call():
			return true
		if each.is_valid():
			each.call()
		await s.get_tree().physics_frame
		t += 1
	return bool(cond.call())


func hit(g: BaseGhost, amount: float, with_plasma: bool) -> void:
	if not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE:
		return
	var p := DamagePacket.new()
	p.amount = amount
	if with_plasma:
		p.element = s.plasma
		p.element_ratio = 1.0
	DamageSystem.resolve(p, g)


## Break it, burn it; a special is worn to its floor and boxed.
func put_down(g: BaseGhost) -> void:
	if not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE:
		return
	if not g.is_exposed():
		hit(g, 1.0e6, false)
	if not is_instance_valid(g):
		return
	if g is GuardianSpirit:
		# A guardian only goes by the host's function for it (a won tug).
		s.capture.guardian_set((g as GuardianSpirit).guardian_id, GuardianCapture.State.CAPTURED)
		return
	hit(g, 1.0e6, true)
	if is_instance_valid(g) and g.is_special() and g.phase != BaseGhost.Phase.GONE:
		if g is GuardianSpirit:
			# Through the host's one function, as a won tug does (EstateCapture.md 2.3).
			s.capture.guardian_set((g as GuardianSpirit).guardian_id, GuardianCapture.State.CAPTURED)
		else:
			g.capture_into(g.global_position, 0.1)


func clear_free() -> void:
	for g in MissionScene._live(s.free_ghosts):
		put_down(g)


func room_residents(id: String) -> Array:
	return (s.rooms[id] as HauntRoom).alive_residents()


func aim_at(point: Vector3) -> void:
	var d := (point - s.cam.global_position).normalized()
	FpsRig.face(s.cam, s.pawn, d)
	s.cam.add_look(0.0, asin(clampf(d.y, -1.0, 1.0)) - s.cam.look_angles().x)


func go(at: Vector3) -> void:
	s.pawn.place(Vector3(at.x, s.house.floor_at(at) + 0.05, at.z))
	await frames(3)


## A special takes the wall (HauntRun.md 13.6): hidden, the wall glowing and
## shooting the player instead of defending; it comes out, the wall standing.
func _possess_check(wall: TDDamageable) -> void:
	if wall == null or not is_instance_valid(wall):
		check("a special takes a tower: no wall to take", false)
		return
	var g := s.stand.ghosts.make(null, SpawnEntry.make(&"melee"), -1, true) as BaseGhost
	s.stand.add_child(g)
	g.global_position = wall.global_position + Vector3(2.0, 0.0, 0.0)
	await frames(2)
	s.stand.possess_tower(g, wall)
	await frames(2)
	var inside := s.stand.tower_possessed() and not g.visible and wall.has_meta(&"possessed")
	var f0 := wall.health_fraction()
	var shots0 := s.stand.possessed_shots
	# The player stands in its range: it turns on them.
	await go(wall.global_position + Vector3(0, 0, 5.0))
	# The holdout's other ghosts are put down meanwhile: only the special works on the wall.
	await until(func() -> bool: return false, 2.5, func() -> void:
		for o in s.stand.live_ghosts():
			if o != g and (o as BaseGhost).visible:
				put_down(o))
	var shot := s.stand.possessed_shots > shots0
	var off := wall.process_mode == Node.PROCESS_MODE_DISABLED if is_instance_valid(wall) else false
	var f1 := wall.health_fraction() if is_instance_valid(wall) else -1.0
	# Its hold runs out (as it would at POSSESS_LEAVE_AT of the tower's health):
	# it comes out beside the tower, which still stands.
	if s.stand.tower_possessed():
		s.stand.possessed.left = 0.01
	await frames(2)
	check("a special takes a tower (hidden, glowing) and leaves it standing (%.2f -> %.2f -> %.2f)" % [
			f0, f1, wall.health_fraction() if is_instance_valid(wall) else -1.0],
			inside and f1 > 0.0 and not s.stand.tower_possessed() and is_instance_valid(wall)
			and wall.health_fraction() > 0.0 and g.visible and not wall.has_meta(&"possessed"))
	check("...while in it the tower stops defending and shoots the team (%d bolts); after, it works again" % (
			s.stand.possessed_shots - shots0),
			shot and off and is_instance_valid(wall) and wall.process_mode != Node.PROCESS_MODE_DISABLED)
	put_down(g)
	if is_instance_valid(wall):
		s.repair_for(s.my_pid, String(wall.get_meta(&"tower_id", "")))
	await go(MissionHouse.FRAME + Vector3(0, 0, 1.5))
	await frames(2)


## In the defense's first fight: call early, the emergency build (free, then
## bought), fast forward (HauntRun.md 13.3, 13.7).
func _tools_check() -> void:
	await until(func() -> bool: return d_state().stand.phase == "combat", 3.0)
	var w := s.wallets
	var b0 := w.get_value(s.my_pid, w.bricks_field())
	var called := s.call_early_for(s.my_pid)
	check("call early sends the next wave now, with a bonus (+%d bricks)" % roundi(w.get_value(s.my_pid, w.bricks_field()) - b0),
			called and s.calls_early == 1 and w.get_value(s.my_pid, w.bricks_field()) > b0)
	var ok := s.emergency_for(s.my_pid)
	await frames(2)
	check("the emergency build: slow motion x%.2f, build mode, weapons held, full refunds, none left" % EntityTime.world_scale,
			ok and is_equal_approx(EntityTime.world_scale, MissionScene.EMERGENCY_SCALE) and s.in_emergency()
			and s._section >= 0 and s.player.hold_fire and is_equal_approx(s.stand.builder.refund_fraction, 1.0)
			and int(d_state().stand.emergency) == 0)
	s.emergency_left = 0.01
	await frames(3)
	check("...ends on its timer: real time again, refunds as before",
			not s.in_emergency() and is_equal_approx(EntityTime.world_scale, 1.0)
			and s.stand.builder.refund_fraction < 1.0)
	w.add(s.my_pid, w.plasma_field(), 200.0)
	var p0 := w.get_value(s.my_pid, w.plasma_field())
	var again := s.emergency_for(s.my_pid)
	await frames(2)
	if EstateDifficulty.ivalue("emergency_buy", s.tier) <= 0:
		check("none left, and none to buy on %s" % EstateDifficulty.tier_name(s.tier),
				not again and not s.in_emergency() and is_equal_approx(p0, w.get_value(s.my_pid, w.plasma_field())))
	else:
		check("none left: one more is bought for %d plasma (and the next costs %d)" % [
			roundi(p0 - w.get_value(s.my_pid, w.plasma_field())), roundi(s.emergency_price(1))],
				again and s.in_emergency() and is_equal_approx(p0 - w.get_value(s.my_pid, w.plasma_field()), MissionScene.EMERGENCY_PRICE)
				and int(d_state().stand.bought) == 1 and s.emergency_price(1) == MissionScene.EMERGENCY_PRICE * 2.0)
	s.emergency_left = 0.01
	await frames(3)
	s.fast_for(s.my_pid, true)
	await frames(2)
	var fast := EntityTime.world_scale
	s.fast_for(s.my_pid, false)
	await frames(2)
	check("fast forward: the world at x%.2f while every player asks, then x%.2f" % [fast, EntityTime.world_scale],
			is_equal_approx(fast, MissionScene.FAST_SCALE) and is_equal_approx(EntityTime.world_scale, 1.0))


## Round 3: the Seal falls under a quarter; it pulses once, never twice.
func _pulse_check() -> void:
	await until(func() -> bool: return s.stand.alive() > 0, 6.0)
	var d := s.director
	d.seal_hit(float(d.state.seal.health) - MissionState.SEAL_HEALTH * 0.2)
	await frames(2)
	var once := s.pulses
	d.seal_hit(10.0)
	await frames(2)
	check("the Seal under a quarter pulses once (%d), not twice (%d)" % [once, s.pulses],
			once == 1 and s.pulses == 1 and bool(d.state.stand.get("pulsed", false)))


func d_state() -> Dictionary:
	return s.director.state


## A checkpoint load puts a woken room back: the library woke after CP1, so
## loading CP1 makes it dormant again, doors open, its residents (guard too)
## made again.
func _room_reset() -> void:
	var d := s.director
	var lib: HauntRoom = s.rooms.library
	for g in lib.alive_residents():
		if not g is GuardianSpirit:
			put_down(g)
	await frames(3)
	var fewer := lib.alive_residents().size()
	d.apply({"do": "restore", "state": d._checkpoint_state(), "why": "the gate loads CP1"})
	await frames(4)
	check("a checkpoint load puts the woken library back: dormant, open, %d residents (was %d)" % [
			lib.alive_residents().size(), fewer],
			lib.is_dormant() and not lib.is_locked() and lib.alive_residents().size() == 2 and fewer == 1
			and d.state.checkpoint == "cp1")


## The attic stair (the rebuild spot): built a brick at a time with E from
## the player's own bricks; then the attic floor is reachable by steps.
func _rebuild() -> void:
	var w := s.wallets
	var before := w.get_value(s.my_pid, w.bricks_field())
	await go(MissionHouse.STAIR_CENTRE + Vector3(1.2, 0, 0))
	var n := 0
	while not s.stair_done() and n < 200:
		s.interact(s.my_pid)
		n += 1
	await frames(3)
	var spent := before - w.get_value(s.my_pid, w.bricks_field())
	var top := MissionHouse.STAIR_CORNER + Vector3(0.2, 3.0, 0.9)
	var q := PhysicsRayQueryParameters3D.create(top, top + Vector3.DOWN * 3.0, Layers.STRUCTURE)
	var ray_hit := s.get_world_3d().direct_space_state.intersect_ray(q)
	var step_y: float = (ray_hit.position as Vector3).y if not ray_hit.is_empty() else -1.0
	check("the attic stair built from %d of the player's bricks, its top step at %.2f m" % [roundi(spent), step_y],
			s.stair_done() and int(spent) == s.stair_total() and absf(step_y - MissionHouse.ATTIC_FLOOR) < 0.05)
	check("...and its rebuild-gap panel is intact (EstatePanelState: %s)" % s.panel_state.state_of(MissionHouse.STAIR_ID),
			s.panel_state.state_of(MissionHouse.STAIR_ID) == "intact"
			and s.panels.look(MissionHouse.STAIR_ID) == "intact")


## The nursery's Hangman: its sinks reach the player (pull, slow, a scream).
func _special_sinks(pid: String) -> void:
	var sb: SpecialBehavior = null
	for g in s.guards:
		if s.guards[g] == pid and is_instance_valid(g):
			sb = (g as Node).get_node_or_null(^"GhostBehavior") as SpecialBehavior
	if sb == null:
		check("the guard has its SpecialBehavior", false)
		return
	s.pawn.shove = Vector3.ZERO
	sb.pull_sink.call(s.pawn.body, s.pawn.body.global_position + Vector3(4, 0, 0), 0.1)
	var pulled := s.pawn.shove.x > 0.0
	sb.slow_sink.call(s.pawn.body, 0.5, 1.0)
	await frames(2)
	var slowed := s.pawn.speed_mult < 1.0
	sb.screamed.emit(s.pawn.body.global_position, 10.0)
	check("a special's sinks reach the player: reeled, slowed, a scream heard (%d)" % s.screams,
			pulled and slowed and s.screams == 1)
	await frames(70)


func run(scene: MissionScene) -> void:
	s = scene
	# A fresh profile of the gate's own (never the player's).
	DirAccess.remove_absolute(s.towers.path)
	s.towers = EstateTowers.load_from(s.towers.path)
	var d := s.director
	d.assembly_seconds = 12.0
	d.charge_seconds_a_round = 10.0
	for c in s.pawn.health.layer_configs:
		c.max_value = 5000.0
	s.pawn.health.reset()
	await frames(10)

	# ---------------------------------------------------------------- approach
	var start_lives := maxi(EstateScaling.ivalue("lives", 1) + EstateDifficulty.ivalue("lives_add", s.tier), 1)
	check("a mission starts: APPROACH, CP0, %d lives (%s), front door open, cellar shut" % [
			start_lives, EstateDifficulty.tier_name(s.tier)],
			d.act() == MissionState.Act.APPROACH and d.state.checkpoint == "cp0"
			and int(d.state.lives) == start_lives and not s.door_shut("front") and s.door_shut("cellar")
			and d.mode() == MissionState.Mode.RUSH)
	var ahead := await until(func() -> bool: return int(s.spawned_by_want.get(&"ambient", 0)) > 0, 15.0)
	var free := MissionScene._live(s.free_ghosts)
	check("RUSH: ambient haunts ahead of the player (%d)" % free.size(),
			ahead and not free.is_empty() and free.all(func(g: BaseGhost) -> bool:
				return g.global_position.z < s.pawn.body.global_position.z))
	d.add_damage(150.0)
	var peak := await until(func() -> bool: return int(s.spawned_by_want.get(&"horde", 0)) > 0, 2.0)
	check("damage makes a PEAK and a horde (%d asked)" % int(s.spawned_by_want.get(&"horde", 0)),
			peak and int(d.state.pace) == MissionState.Pace.PEAK)
	clear_free()
	await go(Vector3(0, 0, 40))
	s.pawn.health.apply_impact(1.0e7, &"")
	await frames(2)
	check("a death costs a life (%d left)" % int(d.state.lives),
			int(d.state.lives) == start_lives - 1 and bool(d.state.players[s.me].down))
	var up := await until(func() -> bool: return not s.pawn.health.is_dead(), HauntDirector.RESPAWN_SECONDS + 2.0)
	check("...and the player is back at CP0",
			up and MissionScene._flat(s.pawn.body.global_position, s.house.checkpoints.cp0) < 1.0)
	clear_free()

	# ---------------------------------------------------------------- entry
	await go(Vector3(0, 0, MissionHouse.PORCH_Z - 1.0))
	await frames(5)
	check("past the porch: ENTRY, the front door slams, the foyer wakes",
			d.act() == MissionState.Act.ENTRY and s.door_shut("front")
			and (s.rooms.foyer as HauntRoom).is_awake() and int(d.state.pace) == MissionState.Pace.PEAK)
	await go(Vector3(0, 0, 4))
	for g in room_residents("foyer"):
		put_down(g)
	clear_free()
	var settled := await until(func() -> bool: return d.act() == MissionState.Act.EXPLORE, 3.0)
	check("the music follows the acts: the rush bed in the entry, the explore pad now, %d stingers" % s.music.stingers_played,
			s.music.current == &"explore" and s.music.stingers_played >= 2)
	check("the foyer cleared: the gear change to EXPLORE, CP1", settled and d.state.checkpoint == "cp1"
			and d.state.rooms.get("foyer") == HauntRoom.State.CLEARED)
	check("the map shows the foyer lit, the rest dark (%s)" % str(s.map.lit_rooms()),
			s.map.lit_rooms() == ["foyer"])

	# ---------------------------------------------------------------- explore
	clear_free()
	await go(Vector3(-12, 0, -13.8))
	var lib: HauntRoom = s.rooms.library
	check("the library wakes on its trigger (%s)" % lib.why_woke, lib.is_awake())
	await _room_reset()
	await go(Vector3(-12, 0, -13.8))
	await frames(3)
	var guard: BaseGhost = null
	for g in s.guards:
		if s.guards[g] == "p1":
			guard = g
	var broke := false
	if guard != null:
		hit(guard, 1.0e6, false)
		broke = guard.is_exposed()
	await go(Vector3(-8, 0, -9))
	# The tug-of-war: one beam, no counter, ~11.5 s plus surges (EstateCapture.md 2.2).
	var boxed := await until(func() -> bool: return not is_instance_valid(guard) or guard.phase == BaseGhost.Phase.GONE,
			45.0, func() -> void:
				if is_instance_valid(guard):
					s.beam_forced = true
					s.pawn.place(guard.global_position + Vector3(0, -guard.global_position.y + 0.05, 3.0))
					aim_at(guard.aim_center()))
	s.beam_forced = false
	check("the guard (an armchair Mimic) broken, and won by the beam's tug-of-war",
			broke and boxed and d.state.pieces.p1.where == MissionState.DROPPED)
	var p1_at := MissionState.vec(d.state.pieces.p1.at)
	await go(p1_at)
	s.interact(s.my_pid)
	await frames(2)
	check("its piece picked up", d.state.pieces.p1.where == MissionState.CARRIED)
	for g in room_residents("library"):
		put_down(g)
	await frames(5)
	await _rebuild()
	for pid in ["p2", "p3"]:
		var rid: String = MissionHouse.PIECE_ROOMS[pid]
		var room: HauntRoom = s.rooms[rid]
		var b: AABB = s.house.rooms[rid].box
		await go(b.get_center())
		room.wake("the gate walked in")
		if pid == "p2":
			await _special_sinks(pid)
		for g in room_residents(rid):
			put_down(g)
		await frames(6)
		await go(MissionState.vec(d.state.pieces[pid].at))
		s.interact(s.my_pid)
		await frames(2)
	check("all three pieces carried (%d), their rooms cleared" % MissionState.pieces_in(d.state, MissionState.CARRIED),
			MissionState.pieces_in(d.state, MissionState.CARRIED) == 3
			and (s.rooms.nursery as HauntRoom).is_cleared() and (s.rooms.attic as HauntRoom).is_cleared())
	var clock: BaseGhost = null
	for g in room_residents("parlour"):
		if String(g.name).contains("Clock"):
			clock = g
	hit(clock, 1.0e6, false)
	await frames(3)
	check("the grandfather clock broken strikes: the parlour wakes", s.noise_trips == 1
			and not (s.rooms.parlour as HauntRoom).is_dormant())
	for g in room_residents("parlour"):
		put_down(g)
	clear_free()
	await frames(5)

	# ---------------------------------------------------------------- holdout
	await go(MissionHouse.CONSERVATORY_DOOR + Vector3(0, 0, 0.5))
	check("CP2 at the conservatory door with every piece", d.state.checkpoint == "cp2")
	await go(MissionHouse.FRAME + Vector3(0, 0, 1.5))
	s.interact(s.my_pid)
	await frames(3)
	check("the holdout bursts the conservatory's windows (panels %s, %s)" % [
			s.panel_state.state_of("window_w"), s.panel_state.state_of("window_e")],
			s.panel_state.state_of("window_w") == "broken" and s.panel_state.state_of("window_e") == "broken")
	await go(s.panels.centre("window_w") + Vector3(0, 0, 1.2))
	var wb := s.wallets.get_value(s.my_pid, s.wallets.bricks_field())
	s.interact(s.my_pid)
	await frames(2)
	check("E boards a broken window from the player's bricks (%d)" % roundi(wb - s.wallets.get_value(s.my_pid, s.wallets.bricks_field())),
			s.panel_state.state_of("window_w") == "boarded" and s.panels.look("window_w") == "boarded")
	check("the pieces set in the frame: HOLDOUT, three lanes, its build phase",
			d.act() == MissionState.Act.HOLDOUT and s.stand.is_running()
			and (d.state.stand.lanes as Array).size() == 3 and d.state.stand.phase == "build")
	var w := s.wallets
	check("the loadout: %s from %s, %d slots; the build phase shows what comes: %s" % [
			str(s.towers.loadout), str(s.towers.unlocked), s.towers.slots(), s.wave_preview()],
			s.towers.loadout.size() == 3 and not &"cannon" in s.towers.unlocked
			and ["hall", "garden_w", "garden_e"].any(func(l: String) -> bool: return s.wave_preview().contains(l)))
	check("the tier in the state (%s), the holdout rolled from the plan: %s" % [
			EstateDifficulty.tier_name(int(d.state.tier)), String(d.state.stand.get("preview", ""))],
			int(d.state.tier) == s.tier and s.stand.rolls.size() == 1
			and String(d.state.stand.get("preview", "")) != ""
			and int(d.state.stand.get("emergency", -1)) == EstateDifficulty.ivalue("emergency_free", s.tier))
	check("a tower not in the loadout is refused",
			s.build_for(s.my_pid, &"trapper", Vector3(3, 0, -45.5), 0.0) == null)
	var bricks_before := w.get_value(s.my_pid, w.bricks_field())
	s.build_for(s.my_pid, &"wall", Vector3(0, 0, -45.5), PI * 0.5)
	await frames(3)
	var spent := bricks_before - w.get_value(s.my_pid, w.bricks_field())
	check("a wall built on the hall lane is recorded, paid from the player's own bricks (%d towers, %d spent)" % [
			d.state.towers.size(), roundi(spent)], d.state.towers.size() == 1 and spent > 0.0)
	var wall: TDDamageable = s.stand.field.blockers()[0] if not s.stand.field.blockers().is_empty() else null
	var repaired := false
	if wall != null:
		wall.take_damage(wall.max_health * 0.5)
		var hurt := wall.health_fraction()
		var b0 := w.get_value(s.my_pid, w.bricks_field())
		repaired = s.repair_for(s.my_pid, String(wall.get_meta(&"tower_id", "")))
		await frames(3)
		check("a damaged wall (%.2f) repaired whole from the player's bricks (%d)" % [
				hurt, roundi(b0 - w.get_value(s.my_pid, w.bricks_field()))],
				repaired and hurt < 0.6 and wall.health_fraction() > 0.99
				and w.get_value(s.my_pid, w.bricks_field()) < b0)
	s.stand.waves.begin()
	var came := await until(func() -> bool: return s.stand.alive() > 0, 8.0)
	check("ghosts come down the lanes for the Seal (%d)" % s.stand.alive(), came)
	await _possess_check(wall)
	var whole := await until(func() -> bool: return bool(d.state.seal.whole), 30.0, func() -> void:
		for g in s.stand.live_ghosts():
			if (g as BaseGhost).global_position.distance_to(MissionHouse.FRAME) < 9.0:
				put_down(g))
	await frames(3)
	check("the Seal whole: DESCENT, CP3, the cellar door open, the stand over",
			whole and d.act() == MissionState.Act.DESCENT and d.state.checkpoint == "cp3"
			and not s.door_shut("cellar") and not s.stand.is_running())
	check("...and the player carries it", String(d.state.seal.carrier) == s.me)
	await frames(2)
	check("carrying the Seal slows them (legs x%.2f)" % s.pawn.speed_mult,
			is_equal_approx(s.pawn.speed_mult, MissionScene.CARRY_SPEED))
	s._ghost_damage(s.pawn.body, MissionScene.KNOCK_DAMAGE + 1.0, &"")
	await frames(2)
	var loose := String(d.state.seal.carrier) == "" and s.knocks == 1
	await go(MissionState.vec(d.state.seal.at))
	s.interact(s.my_pid)
	await frames(2)
	check("a hard blow knocks it loose; E picks it up again",
			loose and String(d.state.seal.carrier) == s.me)

	# ---------------------------------------------------------------- descent
	var hordes := int(s.spawned_by_want.get(&"horde", 0))
	d.add_damage(150.0)
	await until(func() -> bool: return int(s.spawned_by_want.get(&"horde", 0)) > hordes, 2.0)
	var in_rooms := MissionScene._live(s.free_ghosts).filter(func(g: BaseGhost) -> bool:
		for rid in ["library", "nursery", "attic", "parlour", "foyer"]:
			if s.house.in_room(rid, g.global_position):
				return true
		return false)
	check("the descent's horde comes out of the explored rooms (%d)" % in_rooms.size(), in_rooms.size() >= 5)
	clear_free()
	# A wipe: every life gone, then one more death.
	while int(d.state.lives) > 0:
		s.pawn.health.apply_impact(1.0e7, &"")
		await until(func() -> bool: return not s.pawn.health.is_dead(), HauntDirector.RESPAWN_SECONDS + 2.0)
		clear_free()
	s.pawn.health.apply_impact(1.0e7, &"")
	await frames(4)
	check("a wipe loads CP3 as it was: lives %d, the tower standing (%d), the Seal in hand" % [
			int(d.state.lives), s.stand.field.blockers().size()],
			int(d.state.stats.wipes) == 1 and d.state.checkpoint == "cp3" and int(d.state.lives) >= 1
			and d.state.towers.size() == 1 and s.stand.field.blockers().size() == 1
			and String(d.state.seal.carrier) == s.me and not s.pawn.health.is_dead())
	clear_free()

	# ---------------------------------------------------------------- defense
	await go(MissionHouse.PORTAL_DOOR)
	await frames(3)
	check("the portal door: CP4, DEFENSE, the Seal on the portal, one lane open",
			d.state.checkpoint == "cp4" and d.act() == MissionState.Act.DEFENSE
			and bool(d.state.seal.on_portal) and s.stand.is_running()
			and d.state.stand.lanes == ["portal"])
	var lives := int(d.state.lives)
	var lost_once := false
	# Spirits still behind their tell in a wall are left to come out (13.4).
	var killer := func() -> void:
		for g in s.stand.live_ghosts():
			if (g as BaseGhost).visible:
				put_down(g)
	var round_i := 0
	while round_i < 4 and d.act() != MissionState.Act.WON:
		var ready := await until(func() -> bool:
			return d.state.stand.phase == "build" and int(d.state.stand.round) == round_i, 30.0, killer)
		if not ready:
			check("round %d's build phase came (round %d %s)" % [round_i + 1, int(d.state.stand.round),
					d.state.stand.phase], false)
			break
		var open := (d.state.stand.lanes as Array).size()
		if round_i <= 2:
			check("round %d: %d lane(s) open" % [round_i + 1, open], open == round_i + 1)
		s.stand.waves.begin()
		await frames(2)
		if round_i == 0 and not lost_once:
			await _tools_check()
		if round_i == 2:
			await _pulse_check()
		if round_i == 1 and not lost_once:
			lost_once = true
			await until(func() -> bool: return s.stand.alive() > 0, 6.0)
			d.seal_hit(MissionState.SEAL_HEALTH * 2.0)
			await frames(5)
			check("the Seal destroyed: a life (%d -> %d) and CP4 as it was" % [lives, int(d.state.lives)],
					int(d.state.lives) == lives - 1 and int(d.state.stats.seals_lost) == 1
					and float(d.state.seal.health) == MissionState.SEAL_HEALTH
					and float(d.state.seal.charge) == 0.0)
			var back := await until(func() -> bool:
				return d.act() == MissionState.Act.DEFENSE and s.stand.is_running(), 3.0)
			check("...back in the defense from round 1", back and int(d.state.stand.round) == 0)
			round_i = 0
			continue
		if round_i == 3:
			await until(func() -> bool: return s.stand.boss != null, 4.0)
			var boss := s.stand.boss
			check("the boss round: the boiler, a special wearing %d bricks" % (
					(boss.get_node(^"WornBuild") as WornBuild).count if boss != null else -1),
					boss != null and boss.is_special() and boss.get_node_or_null(^"WornBuild") != null)
		var over := await until(func() -> bool:
			return int(d.state.stand.round) > round_i or d.state.stand.phase == "done" \
					or d.act() == MissionState.Act.WON, 60.0, killer)
		if round_i == 2:
			check("round 3 cleared: CP5 before the boss", over and d.state.checkpoint == "cp5")
		if not over:
			check("round %d cleared" % (round_i + 1), false)
			break
		round_i += 1
	await frames(5)
	# Walls from the tier's round (13.1): never on easy, by round 3 on the rest.
	var walls_due := EstateDifficulty.ivalue("walls_from_round", s.tier) <= 2
	check("walls spawns (%s): every one waited out its tell (%d made, %d told)" % [
			"due by round 3" if walls_due else "none on this tier", s.stand.seeps_made, s.stand.seeps_told],
			(s.stand.seeps_made > 0) == walls_due and s.stand.seeps_told == s.stand.seeps_made)
	var lanes_by := {}
	for l in s.house.defense_lanes():
		lanes_by[String(l.id)] = String(l.size)
	var misfit := s.stand.made_log.filter(func(m) -> bool:
		return lanes_by.has(m.door) and m.kind != "" and not EstateDifficulty.fits(m.kind, lanes_by[m.door]))
	check("every ghost of the defense fit its door (%d made, %d too big)" % [s.stand.made_log.size(), misfit.size()],
			not s.stand.made_log.is_empty() and misfit.is_empty())
	check("waves pulled forward when the defense killed fast (%d times)" % s.stand.waves.early_launches,
			s.stand.waves.early_launches > 0)
	check("the beds fall silent at the win, its stinger plays (%s)" % s.music.current, s.music.current == &"")
	check("the last round cleared: the Seal full, the mission WON",
			d.act() == MissionState.Act.WON and float(d.state.seal.charge) >= 1.0)
	check("the story's reward: the cannon unlocked for good, a fourth loadout slot",
			s.unlocked_now == &"cannon" and &"cannon" in EstateTowers.load_from(s.towers.path).unlocked
			and EstateTowers.load_from(s.towers.path).slots() == 4)
	check("mission_payout: the score into the relic's chest (%d), the flashback over" % roundi(
			s.wallets.chest(MissionScene.RELIC, s.my_pid)),
			bool(d.state.paid) and s.wallets.chest(MissionScene.RELIC, s.my_pid) > 0.0
			and not s.wallets.in_flashback())

	# ---------------------------------------------------------------- replay
	var client := HauntDirector.new()
	client.is_host = false
	client.auto_tick = false
	# What the host set before its first command: the tier and the lives it gives.
	client.state = MissionState.fresh(maxi(EstateScaling.ivalue("lives", 1)
			+ EstateDifficulty.ivalue("lives_add", s.tier), 1))
	client.state.tier = s.tier
	for c in d.history:
		client.receive(JSON.parse_string(JSON.stringify(c)))
	var hs := JSON.stringify(JSON.parse_string(JSON.stringify(d.state)), "", true)
	var cs := JSON.stringify(JSON.parse_string(JSON.stringify(client.state)), "", true)
	check("the mission's %d commands replayed on a client give the host's state" % d.history.size(), hs == cs)
	client.free()
	print("[mission] %d ok, %d FAIL" % [tally[0], tally[1]])
	s.get_tree().quit(1 if tally[1] > 0 else 0)
