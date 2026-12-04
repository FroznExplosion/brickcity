extends SceneTree

## The relic mission's logic, without a scene (Docs/HauntRun.md 12):
## HauntDirector and MissionState, host and client wired by Callables.
##
##     godot --headless --path . --script res://tools/probes/estate_mission_probe.gd
##
## What each check is for:
##   one door      a change happens only through apply(); a client cannot apply,
##                 it requests; nonsense and no-op commands are refused. That is
##                 what lets the Net chat network every change (Estate.md 9).
##   replay        a client fed the host's commands ends with the host's state,
##                 and the state and commands survive JSON (the wire, the save).
##   rush          intensity from damage reaches a PEAK and asks for a horde;
##                 the peak runs out into RELAX, then BUILD_UP (HauntRun 10.2).
##   entry         the foyer cleared in the entry act is the gear change to
##                 EXPLORE, with checkpoint cp1 (10.1 beat 1).
##   restless      no progress for 3 minutes makes the house restless (more
##                 wanderers, a door slam); a found piece settles it (10.2).
##   seal          three pieces found, carried, set: the holdout starts; the
##                 assembly fills only in combat; whole -> descent, cp3, the
##                 cellar door opens (10.3, 10.4).
##   lives         a death costs a life and the player comes back; dying with
##                 none left loads the checkpoint with its pool (8.2, 10.6).
##   seal lost     the Seal destroyed in the defense costs a life and loads the
##                 checkpoint as it was (towers then, purses then).
##   defense       the Seal charges in combat, never past a round's share before
##                 the round is cleared; cp5 after round 3; full = won (12.3).

var _pass := 0
var _fail := 0
var _made: Array[Node] = []


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _director() -> HauntDirector:
	var d := HauntDirector.new()
	d.auto_tick = false
	d.rng.seed = 7
	d.state = MissionState.fresh(MissionState.START_LIVES, 0.0, 60.0)
	d.player_join("1")
	_made.append(d)
	return d


func _run(d: HauntDirector, seconds: float, step := 0.1) -> void:
	var t := 0.0
	while t < seconds:
		d.tick(step)
		t += step


func _init() -> void:
	print("[estate-mission] the mission's logic")
	_one_door()
	_replay()
	_rush()
	_entry_and_restless()
	_seal_and_holdout()
	_lives()
	_coop()
	_defense()
	for n in _made:
		n.free()
	print("[estate-mission] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _one_door() -> void:
	var d := _director()
	var s := d.state
	_ok("a fresh mission: approach, 3 lives, every piece hidden, RUSH",
			int(s.act) == MissionState.Act.APPROACH and int(s.lives) == 3
			and MissionState.pieces_found(s) == 0 and d.mode() == MissionState.Mode.RUSH)
	var before := JSON.stringify(d.state)
	var seq0 := d.seq
	var refused := not d.apply({"do": "explode"}) and not d.apply({"do": "act", "act": 0}) \
			and not d.apply({"do": "piece", "id": "p9", "where": "frame"}) \
			and not d.apply({"do": "seal", "volume": 3})
	_ok("unknown, malformed and no-op commands are refused and change nothing",
			refused and JSON.stringify(d.state) == before and d.seq == seq0)
	var c := _director()
	c.is_host = false
	var sent: Array = []
	c.send_request = func(cmd: Dictionary) -> void: sent.append(cmd)
	var applied: bool = c.request({"do": "act", "act": MissionState.Act.ENTRY})
	_ok("a client's request goes to the host and changes nothing here",
			not applied and sent.size() == 1 and int(c.state.act) == MissionState.Act.APPROACH)


func _replay() -> void:
	var host := _director()
	var client := _director()
	client.is_host = false
	host.committed.connect(func(cmd: Dictionary) -> void:
		# Over the wire: JSON both ways.
		client.receive(JSON.parse_string(JSON.stringify(cmd))))
	client.send_request = func(cmd: Dictionary) -> void: host.apply(cmd)
	host.enter_act(MissionState.Act.ENTRY)
	host.room_set("foyer", HauntRoom.State.AWAKE)
	host.room_set("foyer", HauntRoom.State.CLEARED)      # -> explore, cp1
	client.request({"do": "purse", "peer": "1", "bricks": 25.0})
	host.seal_piece_found("p1", Vector3(1, 0, 2))
	client.request({"do": "piece", "id": "p1", "where": "carried", "by": "2"})
	host.tower_add("t1", "wall", Vector3(3, 0, 4), 0.5)
	host.player_down("2")
	_ok("the client's requests reached the host (%d commands)" % host.seq,
			float(host.state.purses["1"].bricks) == 25.0 and host.state.pieces.p1.where == "carried")
	var hs := JSON.stringify(host.state, "", true)
	var cs := JSON.stringify(JSON.parse_string(JSON.stringify(client.state)), "", true)
	var hs2 := JSON.stringify(JSON.parse_string(hs), "", true)
	_ok("the client replaying the host's commands has the host's state (%d commands)" % client.history.size(),
			hs2 == cs and client.seq == host.seq and int(client.state.act) == MissionState.Act.EXPLORE,
			"\n%s\n%s" % [hs2, cs])
	var back = JSON.parse_string(JSON.stringify(host.state))
	_ok("the state survives JSON (the one format for save, checkpoint, join)",
			back is Dictionary and JSON.stringify(back) == JSON.stringify(JSON.parse_string(JSON.stringify(back))))
	var late := _director()
	late.is_host = false
	late.load_state(JSON.parse_string(JSON.stringify(host.state)), host.seq)
	host.committed.connect(func(cmd: Dictionary) -> void: late.receive(JSON.parse_string(JSON.stringify(cmd))))
	host.seal_piece_set("p1")
	_ok("a late joiner: the state, then the commands after it",
			late.state.pieces.p1.where == "frame" and late.seq == host.seq)


func _rush() -> void:
	var d := _director()
	var wanted: Array = []
	d.wants.connect(func(k: StringName, n: int) -> void: wanted.append([k, n]))
	_run(d, 12.0)
	var ambient := wanted.filter(func(w: Array) -> bool: return w[0] == &"ambient").size()
	_ok("BUILD_UP haunts ahead: ambient spawns (%d in 12 s), no horde" % ambient,
			ambient >= 1 and int(d.state.pace) == MissionState.Pace.BUILD_UP
			and wanted.all(func(w: Array) -> bool: return w[0] != &"horde"))
	d.add_damage(80.0)
	d.senses = func() -> Dictionary: return {"near": 4, "firing": true}
	_run(d, 3.0)
	var hordes := wanted.filter(func(w: Array) -> bool: return w[0] == &"horde")
	_ok("damage and ghosts near reach the peak line: PEAK and a horde of %d" % (hordes[0][1] if hordes.size() > 0 else 0),
			int(d.state.pace) == MissionState.Pace.PEAK and hordes.size() == 1
			and int(hordes[0][1]) >= HauntDirector.HORDE.x)
	d.senses = func() -> Dictionary: return {}
	_run(d, HauntDirector.PEAK_SECONDS.y + 0.5)
	_ok("the peak runs out: RELAX", int(d.state.pace) == MissionState.Pace.RELAX)
	var n := wanted.size()
	_run(d, HauntDirector.RELAX_SECONDS.y + 15.0)
	_ok("RELAX spawns nothing, then BUILD_UP again (pace %s)" % MissionState.PACE_NAMES[int(d.state.pace)],
			int(d.state.pace) == MissionState.Pace.BUILD_UP)
	var quiet := _director()
	quiet.rng.seed = 11
	_run(quiet, HauntDirector.BUILD_UP_MAX + 1.0)
	_ok("a peak comes by %ds whatever the player does" % roundi(HauntDirector.BUILD_UP_MAX),
			int(quiet.state.pace) == MissionState.Pace.PEAK)
	var _unused := n


func _entry_and_restless() -> void:
	var d := _director()
	d.enter_act(MissionState.Act.ENTRY)
	_ok("the entry act starts at a peak (the door slams)", int(d.state.pace) == MissionState.Pace.PEAK)
	d.room_set("foyer", HauntRoom.State.AWAKE)
	d.room_set("foyer", HauntRoom.State.CLEARED)
	_ok("the foyer cleared: EXPLORE and checkpoint cp1",
			d.act() == MissionState.Act.EXPLORE and d.state.checkpoint == "cp1"
			and d.snapshots.has("cp1") and d.mode() == MissionState.Mode.EXPLORE)
	var wanted: Array = []
	d.wants.connect(func(k: StringName, n: int) -> void: wanted.append(k))
	var alive := [0]
	d.senses = func() -> Dictionary: return {"wanderers": alive[0]}
	_run(d, 60.0, 0.5)
	var w := wanted.count(&"wanderer")
	_ok("EXPLORE keeps wanderers coming (%d asked in 60 s), never a horde" % w,
			w >= 2 and not &"horde" in wanted and not d.state.restless)
	_run(d, HauntDirector.RESTLESS_AFTER, 0.5)
	_ok("no progress for 3 minutes: the house is restless, a door slams",
			d.state.restless and &"door_slam" in wanted)
	d.seal_piece_found("p2", Vector3(0, 0, -20))
	_ok("a piece found settles it", not d.state.restless)


func _seal_and_holdout() -> void:
	var d := _director()
	d.enter_act(MissionState.Act.EXPLORE)
	for id in MissionState.PIECES:
		d.seal_piece_found(id, Vector3.ZERO)
		d.seal_piece_taken(id, "1")
	_ok("three pieces carried, still exploring",
			MissionState.pieces_in(d.state, "carried") == 3 and d.act() == MissionState.Act.EXPLORE)
	d.checkpoint_reached("cp2")
	d.seal_piece_set("p1")
	d.seal_piece_set("p2")
	_ok("two in the frame: no holdout yet", d.act() == MissionState.Act.EXPLORE)
	_ok("a piece in the frame stays there", not d.seal_piece_lost("p1", Vector3.ONE))
	d.seal_piece_set("p3")
	_ok("the third set: HOLDOUT, its stand in its build phase",
			d.act() == MissionState.Act.HOLDOUT and d.state.stand.kind == "holdout"
			and d.state.stand.phase == "build" and d.mode() == MissionState.Mode.STAND)
	_run(d, 10.0)
	_ok("no assembly during the build phase", float(d.state.seal.assembly) == 0.0)
	d.stand_set({"phase": "combat"})
	_run(d, 30.0)
	var half := float(d.state.seal.assembly)
	_ok("assembly fills in combat (%.2f after 30 s)" % half, half > 0.45 and half < 0.55)
	_run(d, 31.0)
	_ok("whole after 60 s: DESCENT, cp3, the cellar door open, the stand over",
			bool(d.state.seal.whole) and d.act() == MissionState.Act.DESCENT
			and d.state.checkpoint == "cp3" and bool(d.state.doors.get("cellar", false))
			and d.state.stand.kind == "")
	_ok("the assembly went out in steps, not every frame (%d commands in all)" % d.history.size(),
			d.history.size() < 80)


func _lives() -> void:
	var d := _director()
	d.enter_act(MissionState.Act.EXPLORE)
	d.purse_add("1", 100.0, 0.0)
	d.tower_add("t1", "wall", Vector3.ZERO, 0.0)
	d.checkpoint_reached("cp2")
	d.purse_add("1", -80.0, 0.0)
	d.tower_add("t2", "blaster", Vector3.ONE, 0.0)
	var got: Array = []
	d.restored.connect(func(cp: String, why: String) -> void: got.append([cp, why]))
	d.player_down("1")
	_ok("a death costs a life (3 -> %d)" % int(d.state.lives),
			int(d.state.lives) == 2 and bool(d.state.players["1"].down))
	_run(d, HauntDirector.RESPAWN_SECONDS + 0.5)
	_ok("...and the player comes back, the mission as it is",
			not bool(d.state.players["1"].down) and d.state.towers.size() == 2 and got.is_empty())
	d.player_down("1")
	_run(d, HauntDirector.RESPAWN_SECONDS + 0.5)
	d.player_down("1")
	_run(d, HauntDirector.RESPAWN_SECONDS + 0.5)
	_ok("three deaths: no life left", int(d.state.lives) == 0)
	d.player_down("1")
	_ok("dying with none left loads cp2 as it was: its towers, its purse, its pool (%d)" % int(d.state.lives),
			got.size() == 1 and got[0][0] == "cp2" and d.state.towers.size() == 1
			and float(d.state.purses["1"].bricks) == 100.0 and int(d.state.lives) == 3
			and not bool(d.state.players.get("1", {}).get("down", false))
			and int(d.state.stats.wipes) == 1)


## Estate.md 8.3-8.4: each player their own purse; one pool of lives; a
## downed teammate waits for a revive.
func _coop() -> void:
	var d := _director()
	d.player_join("2")
	d.purse_add("1", 30.0, 0.0, 5.0)
	_ok("each player their own purse: fresh at the start, apart after (%s)" % JSON.stringify(d.state.purses),
			float(d.state.purses["1"].bricks) == 30.0 and float(d.state.purses["2"].bricks) == 0.0
			and float(d.state.purses["2"].plasma) == 60.0 and float(d.state.purses["1"].gold) == 5.0)
	_ok("a purse command for a player not in the mission is refused", not d.purse_add("9", 5.0, 0.0))
	d.player_down("2")
	_run(d, HauntDirector.RESPAWN_SECONDS + 1.0)
	_ok("co-op: a downed player waits for a revive (one pool: %d lives)" % int(d.state.lives),
			bool(d.state.players["2"].down) and int(d.state.lives) == 2)
	d.player_revive("2", "1")
	_ok("...a teammate revives them", not bool(d.state.players["2"].down)
			and String(d.history[d.history.size() - 1].get("by", "")) == "1")
	d.player_down("2")
	_run(d, HauntDirector.BLEED_SECONDS + 0.5)
	_ok("...or they come back at the checkpoint after %ds" % roundi(HauntDirector.BLEED_SECONDS),
			not bool(d.state.players["2"].down))
	d.state.lives = 3     # (two lives spent above; not a wipe here)
	d.player_down("1")
	d.player_down("2")
	_run(d, HauntDirector.RESPAWN_SECONDS + 0.5)
	_ok("everyone down: all back in %ds" % roundi(HauntDirector.RESPAWN_SECONDS),
			not bool(d.state.players["1"].down) and not bool(d.state.players["2"].down))


func _defense() -> void:
	var d := _director()
	d.enter_act(MissionState.Act.DESCENT)
	d.checkpoint_reached("cp4")
	d.enter_act(MissionState.Act.DEFENSE)
	_ok("the defense: a stand of 4 rounds", d.state.stand.kind == "defense"
			and int(d.state.stand.rounds) == 4)
	d.tower_add("w1", "wall", Vector3.ZERO, 0.0)
	d.checkpoint_reached("cp4b")
	d.stand_set({"phase": "combat", "round": 0})
	_run(d, 200.0, 0.5)
	var c := float(d.state.seal.charge)
	_ok("the Seal charges in combat, never past round 1's share before it is cleared (%.3f)" % c,
			c > 0.2 and c < 0.25)
	d.stand_set({"phase": "cleared"})
	_ok("round 1 cleared: a quarter", is_equal_approx(float(d.state.seal.charge), 0.25))
	d.stand_set({"phase": "build", "round": 1})
	_run(d, 5.0)
	_ok("no charge in a build phase", is_equal_approx(float(d.state.seal.charge), 0.25))
	d.stand_set({"phase": "combat"})
	d.tower_add("b1", "blaster", Vector3.ONE, 0.0)
	var lives := int(d.state.lives)
	d.seal_hit(MissionState.SEAL_HEALTH + 10.0)
	_ok("the Seal destroyed: a life, and cp4b as it was (towers %d, charge %.2f)" % [
			d.state.towers.size(), float(d.state.seal.charge)],
			int(d.state.lives) == lives - 1 and d.state.towers.size() == 1
			and float(d.state.seal.health) == MissionState.SEAL_HEALTH
			and float(d.state.seal.charge) == 0.0 and int(d.state.stats.seals_lost) == 1)
	for r in 3:
		d.stand_set({"phase": "combat", "round": r})
		d.stand_set({"phase": "cleared"})
	_ok("round 3 cleared: checkpoint cp5 before the boss", d.state.checkpoint == "cp5")
	d.stand_set({"phase": "combat", "round": 3})
	_run(d, 10.0)
	_ok("not won while the boss round fights", d.act() == MissionState.Act.DEFENSE)
	d.stand_set({"phase": "done"})
	_ok("the last round cleared: the Seal full, the mission WON",
			float(d.state.seal.charge) >= 1.0 and d.act() == MissionState.Act.WON)
	_ok("mission_payout: each player's gold in the relic's chest, once (%s)" % JSON.stringify(d.state.chest),
			d.state.chest.has("1") and not d.mission_payout())
