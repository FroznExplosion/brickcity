class_name HauntDirector
extends Node
## Runs one relic mission (Docs/HauntRun.md 3, 10 and 12): its six acts, the
## Seal, checkpoints and the shared lives pool, and the pacing of each act.
##
## **Every change of mission state goes through `apply(cmd)`** (Docs/Estate.md
## 9): a command is a plain dictionary `{"do": verb, ...}`; the host checks it,
## changes `state`, numbers it, logs it and emits `committed`. A client never
## decides: it `request`s (sent to the host through `send_request`) and
## `receive`s the host's commands in order, which change its state the same
## way. Solo is a host with no clients, so there is one code path. The named
## functions below (`seal_piece_found`, `checkpoint_reached`, `player_down` ...)
## only build a command and apply it.
##
## What follows from a command on the host (the third piece set starts the
## holdout, a wipe loads the checkpoint) is `_react`: more commands, applied
## after it, so a client replaying the log never re-derives anything.
##
## The pacing (RUSH intensity, EXPLORE's restless house) runs on the host in
## `tick`. What it wants spawned it says through `wants` (host only, not state:
## the ghosts reach clients as snapshots); a pace change that the lights and
## music follow is a command.
##
## Modes (HauntRun.md 3):
##   RUSH     approach, entry, descent: intensity from damage taken, ghosts
##            near and the gun firing; BUILD_UP (ambient haunts) -> PEAK (a
##            horde, 20-40 s) -> RELAX (30-60 s, nothing) -> BUILD_UP.
##   EXPLORE  rooms wake themselves (HauntRoom); two or three wanderers; no
##            progress for RESTLESS_AFTER s makes the house restless: more
##            wanderers and a door slams, until a room is cleared or a piece
##            found.
##   STAND    the stand (HauntStand) runs its rounds and reports them with
##            `stand_set`; the director fills the Seal from them.

## A command was applied (host: committed; client: received). The Net chat
## sends these on; everything a machine shows follows from them.
signal committed(cmd: Dictionary)
signal act_changed(old_act: int, act: int)
## A checkpoint was loaded (a wipe, a lost Seal): the scene puts the world back
## to `state` (towers, players at the checkpoint).
signal restored(checkpoint: String, why: String)
## Host only: the pacing wants something spawned. kind: &"ambient", &"horde",
## &"wanderer", &"door_slam".
signal wants(kind: StringName, count: int)

## RUSH tuning (HauntRun.md 10.2).
const PEAK_LINE := 1.0
const RELAX_LINE := 0.35
const INTENSITY_PER_DAMAGE := 0.01     # 100 damage taken = a full peak line
const INTENSITY_PER_NEAR := 0.05       # a second per ghost within 8 m
const INTENSITY_FIRING := 0.04         # a second of the gun firing
const INTENSITY_DECAY := 0.06          # a second, always
const BUILD_UP_MAX := 60.0             # a peak comes by then whatever happens
const PEAK_SECONDS := Vector2(20.0, 40.0)
const RELAX_SECONDS := Vector2(30.0, 60.0)
const AMBIENT_EVERY := Vector2(6.0, 10.0)
const HORDE := Vector2i(10, 20)
## EXPLORE tuning.
const RESTLESS_AFTER := 180.0
const WANDERERS := 2
const WANDERERS_RESTLESS := 4
const WANDER_EVERY := Vector2(12.0, 20.0)
const SLAM_EVERY := Vector2(45.0, 75.0)
## The Seal.
const ASSEMBLY_SECONDS := 60.0
## Seconds of combat a defense round fills of the Seal; the Seal never fills
## past a round's share before that round is cleared, so it is full exactly
## when the last round is (HauntRun.md 12.3).
const CHARGE_SECONDS_A_ROUND := 75.0
## Commands for the Seal's assembly and charge are sent in steps this big.
const FILL_STEP := 0.02
const RESPAWN_SECONDS := 5.0
## Co-op: a downed player waits this long for a teammate's revive (Estate.md
## 8.4: "rebuild" or "clean the slime off", to choose; the code calls it a
## revive), then comes back at the checkpoint. Solo, or everyone down:
## RESPAWN_SECONDS.
const BLEED_SECONDS := 30.0

## Mission ids the reactions use (the first house's; a grown house names its own).
var entry_room := "foyer"
var cellar_door := "cellar"
## Checkpoints the director itself passes (HauntRun.md 10.6). The others (cp0,
## cp2, cp4) are the scene's markers.
var cp_entry := "cp1"
var cp_after_holdout := "cp3"
var cp_before_boss := "cp5"
## The defense's rounds, and whether the Seal full wins the mission. The
## prologue (Docs/EstateStory.md 4) holds two rounds and is not won: the
## portal grabs everyone instead.
var defense_rounds := 4
var win_on_full_seal := true

var state := MissionState.fresh()
var is_host := true
## The co-op link (Docs/EstateNet.md 8). With it, a command is acted as
## `net.act(&"mission", [cmd])` and every machine commits it in the handler;
## without it (probes), the director commits itself and `send_request` /
## `receive` wire a client.
var net: EstateNet
## The players' wallets (EstateWallets): the lives pool is mirrored there,
## and `mission_payout` ends the flashback on them. Null in the probes.
var wallets: EstateWallets
## `func() -> Dictionary`: what a checkpoint keeps besides the mission state
## (the wallets). Stored as the snapshot's "extra"; a load hands it back in
## `state.extra` for the scene to put back.
var snapshot_extra := Callable()
## Client: how a request reaches the host. Called with the command.
var send_request := Callable()
## Host: checkpoint id -> the state as it was when it was reached.
var snapshots := {}
## Every command applied, in order (each with its "seq").
var history: Array[Dictionary] = []
var seq := 0

## Host pacing. Set `auto_tick` false to drive `tick` by hand (probes).
var auto_tick := true
## The Seal's timings (the constants; a gate may shorten them).
var assembly_seconds := ASSEMBLY_SECONDS
var charge_seconds_a_round := CHARGE_SECONDS_A_ROUND
## `func() -> Dictionary`: {near: int (ghosts within 8 m of any player),
## firing: bool, wanderers: int (alive)}. Missing keys read as 0.
var senses := Callable()
## Horde size multiplier (EstateScaling by player count, later).
var scale := 1.0
var intensity := 0.0
var mission_time := 0.0
var rng := RandomNumberGenerator.new()

var _pace_left := 0.0
var _pace_time := 0.0
var _ambient_in := 4.0
var _wander_in := 3.0
var _slam_in := 0.0
var _since_progress := 0.0
var _respawn := {}          # peer -> mission_time to come back


func _ready() -> void:
	rng.seed = 0x5EA1


func _process(delta: float) -> void:
	if auto_tick and is_host:
		tick(delta)


# --------------------------------------------------------------------------- commands

## Join the co-op link: the mission's commands become `mission` commands.
## A client asks with `mission_ask`; the host applies what it is asked (co-op,
## no anti-cheat: EstateNet.md 8). A joiner takes the state from net.state.
func attach_net(n: EstateNet) -> void:
	net = n
	is_host = n.decides()
	n.handle(&"mission", func(args: Array, _from: int) -> void: _commit(args[0]))
	n.on_request(&"mission_ask", func(args: Array, _from: int) -> void: receive_ask(args[0]))
	n.joined.connect(func() -> void:
		var s: Variant = n.state.get_value("mission")
		if s is Dictionary:
			load_state(s, int(n.state.get_value("mission_seq", 0))))


## Commands a client may ask for as they are. None today: what a player does
## reaches the host as the scene's own requests (E, a build, going down),
## which the host judges and turns into commands. Everything else (acts,
## checkpoints, rooms, the Seal, lives) is the host's to decide, as
## EstateNet.act refuses a client's host-only command.
const CLIENT_VERBS: Array[String] = []


## Host: a client's ask. Applied only if its verb is one a client may ask.
func receive_ask(cmd: Dictionary) -> bool:
	if not String(cmd.get("do", "")) in CLIENT_VERBS:
		push_warning("HauntDirector: a client may not ask '%s' (the host decides it)" % cmd.get("do", ""))
		return false
	return apply(cmd)


## Ask for a change. The host applies it; a client sends it to the host.
func request(cmd: Dictionary) -> bool:
	if is_host:
		return apply(cmd)
	if net != null:
		net.ask(&"mission_ask", [cmd.duplicate(true)])
		return false
	if send_request.is_valid():
		send_request.call(cmd.duplicate(true))
	return false


## The host's one door for a change of mission state. False (nothing changed)
## for an unknown, malformed or empty command, or on a client.
func apply(cmd: Dictionary) -> bool:
	if not is_host:
		push_error("HauntDirector.apply on a client: request() instead")
		return false
	if not _valid(cmd):
		return false
	var c := cmd.duplicate(true)
	if net != null:
		net.act(&"mission", [c])
	else:
		_commit(c)
	return true


## Every machine: number, change, log, tell; then, on the host, what follows.
func _commit(cmd: Dictionary) -> void:
	var c := cmd.duplicate(true)
	seq += 1
	c["seq"] = seq
	_mutate(c)
	history.append(c)
	if net != null:
		net.state.set_value("mission", state)
		net.state.set_value("mission_seq", seq)
	committed.emit(c)
	_emit_after()
	if is_host:
		# The one lives pool is shown from the wallets (Estate.md 8.4): the
		# mission decides it, the wallets carry it to every HUD.
		if wallets != null and wallets.lives() != int(state.lives):
			wallets.set_lives(int(state.lives))
		_react(c)


## Client: a command the host committed. Applied in the host's order.
func receive(cmd: Dictionary) -> void:
	var c := cmd.duplicate(true)
	seq = int(c.get("seq", seq + 1))
	_mutate(c)
	history.append(c)
	committed.emit(c)
	_emit_after()


## Client joining late: the host's state, then its commands from here on.
func load_state(s: Dictionary, at_seq: int) -> void:
	var old := int(state.act)
	state = MissionState.copy(s)
	seq = at_seq
	if old != int(state.act):
		act_changed.emit(old, int(state.act))


const VERBS := ["act", "pace", "restless", "room", "door", "piece", "seal", "seal_hit",
		"checkpoint", "down", "up", "restore", "stand", "tower", "join", "rebuild", "payout"]
const SEAL_KEYS := ["assembly", "whole", "carrier", "at", "on_portal", "charge"]
## The stand's own keys, and the difficulty's (Docs/HauntRun.md 13): the wave
## preview and the round's modifiers, the emergency builds left and bought,
## whether one is on, the world speed (fast forward), the Seal's one pulse.
const STAND_KEYS := ["kind", "round", "rounds", "phase", "lanes", "preview", "mods",
		"emergency", "bought", "emergency_on", "speed", "pulsed"]


func _valid(c: Dictionary) -> bool:
	var verb := String(c.get("do", ""))
	if not verb in VERBS:
		push_warning("HauntDirector: unknown command %s" % c)
		return false
	match verb:
		"act":
			return int(c.get("act", -1)) in range(MissionState.Act.size()) \
					and int(c.act) != int(state.act)
		"pace":
			return int(c.get("pace", -1)) in range(MissionState.Pace.size()) \
					and int(c.pace) != int(state.pace)
		"restless":
			return bool(c.get("on", false)) != bool(state.restless)
		"room":
			return c.has("id") and c.has("state") \
					and int(state.rooms.get(String(c.id), -1)) != int(c.state)
		"door":
			return c.has("id") and bool(state.doors.get(String(c.id), false)) != bool(c.get("open", false))
		"piece":
			if not state.pieces.has(String(c.get("id", ""))):
				return false
			var p: Dictionary = state.pieces[String(c.id)]
			var where := String(c.get("where", ""))
			if not where in [MissionState.HIDDEN, MissionState.DROPPED, MissionState.CARRIED, MissionState.IN_FRAME]:
				return false
			# A piece in the frame stays there (until a checkpoint is loaded).
			if p.where == MissionState.IN_FRAME:
				return false
			return p.where != where or String(p.by) != String(c.get("by", ""))
		"seal":
			var any := false
			for k in c:
				if k in ["do", "seq"]:
					continue
				if not k in SEAL_KEYS:
					return false
				if state.seal.get(k) != c[k]:
					any = true
			return any
		"seal_hit":
			return float(c.get("amount", 0.0)) > 0.0 and float(state.seal.health) > 0.0
		"checkpoint":
			return String(c.get("id", "")) != "" and String(c.id) != String(state.checkpoint)
		"down":
			var pl: Dictionary = state.players.get(String(c.get("peer", "")), {})
			return c.has("peer") and not bool(pl.get("down", false))
		"up":
			var pu: Dictionary = state.players.get(String(c.get("peer", "")), {})
			return bool(pu.get("down", false))
		"restore":
			return c.get("state") is Dictionary
		"stand":
			var changed := false
			for k in c:
				if k in ["do", "seq"]:
					continue
				if not k in STAND_KEYS:
					return false
				if state.stand.get(k) != c[k]:
					changed = true
			return changed
		"tower":
			return String(c.get("op", "")) in ["add", "remove", "level"] and c.has("id")
		"join":
			return String(c.get("peer", "")) != "" and not state.players.has(String(c.peer))
		"payout":
			return int(state.act) == MissionState.Act.WON and not bool(state.paid)
		"rebuild":
			return c.has("id") and int(state.rebuild.get(String(c.id), -1)) != int(c.get("placed", 0))
	return false


## Signals a command raises, emitted once it is committed (so a listener that
## asks for another change gets the next number, after this one).
var _after: Array = []


func _emit_after() -> void:
	var due := _after
	_after = []
	for a in due:
		if a[0] == "act":
			act_changed.emit(int(a[1]), int(a[2]))
		else:
			restored.emit(String(a[1]), String(a[2]))


## The state change itself, the same on every machine. No decisions here.
func _mutate(c: Dictionary) -> void:
	match String(c.do):
		"act":
			var old := int(state.act)
			state.act = int(c.act)
			_after.append(["act", old, int(state.act)])
		"pace":
			state.pace = int(c.pace)
		"restless":
			state.restless = bool(c.on)
		"room":
			state.rooms[String(c.id)] = int(c.state)
		"door":
			state.doors[String(c.id)] = bool(c.open)
		"piece":
			var p: Dictionary = state.pieces[String(c.id)]
			p.where = String(c.where)
			p.by = String(c.get("by", ""))
			if c.has("at"):
				p.at = MissionState.arr(MissionState.vec(c.at))
		"seal":
			for k in c:
				if k in SEAL_KEYS:
					state.seal[k] = c[k]
		"seal_hit":
			state.seal.health = maxf(float(state.seal.health) - float(c.amount), 0.0)
		"checkpoint":
			state.checkpoint = String(c.id)
		"down":
			var peer := String(c.peer)
			if not state.players.has(peer):
				state.players[peer] = {}
			state.players[peer].down = true
			state.stats.deaths = int(state.stats.deaths) + 1
			if not bool(c.get("wipe", false)):
				state.lives = maxi(int(state.lives) - 1, 0)
		"up":
			state.players[String(c.peer)].down = false
		"restore":
			var old_act := int(state.act)
			state = MissionState.copy(c.state)
			if old_act != int(state.act):
				_after.append(["act", old_act, int(state.act)])
			_after.append(["restored", String(state.checkpoint), String(c.get("why", ""))])
		"stand":
			for k in c:
				if k in STAND_KEYS:
					state.stand[k] = c[k]
		"tower":
			match String(c.op):
				"add":
					state.towers.append({"id": String(c.id), "kind": String(c.get("kind", "")),
							"at": MissionState.arr(MissionState.vec(c.get("at", [0, 0, 0]))),
							"yaw": float(c.get("yaw", 0.0)), "level": int(c.get("level", 0))})
				"remove":
					state.towers = state.towers.filter(func(t: Dictionary) -> bool:
						return t.id != String(c.id))
				"level":
					for t in state.towers:
						if t.id == String(c.id):
							t.level = int(c.get("level", 0))
		"join":
			state.players[String(c.peer)] = {"down": false}
		"rebuild":
			state.rebuild[String(c.id)] = int(c.get("placed", 0))
		"payout":
			state.paid = true


## Host: what a command leads to. Each consequence is another command.
func _react(c: Dictionary) -> void:
	match String(c.do):
		"act":
			_on_act(int(c.act))
		"room":
			if int(c.state) == HauntRoom.State.CLEARED:
				_progress()
				if String(c.id) == entry_room and int(state.act) == MissionState.Act.ENTRY:
					enter_act(MissionState.Act.EXPLORE)
					checkpoint_reached(cp_entry)
		"piece":
			if String(c.where) != MissionState.HIDDEN:
				_progress()
			if MissionState.pieces_in(state, MissionState.IN_FRAME) == MissionState.PIECES.size() \
					and int(state.act) == MissionState.Act.EXPLORE:
				enter_act(MissionState.Act.HOLDOUT)
		"seal":
			if bool(c.get("whole", false)) and int(state.act) == MissionState.Act.HOLDOUT:
				stand_set({"kind": "", "round": -1, "phase": "", "lanes": []})
				enter_act(MissionState.Act.DESCENT)
				checkpoint_reached(cp_after_holdout)
				door_set(cellar_door, true)
			if float(c.get("charge", 0.0)) >= 1.0 and int(state.act) == MissionState.Act.DEFENSE \
					and win_on_full_seal:
				enter_act(MissionState.Act.WON)
		"seal_hit":
			if float(state.seal.health) <= 0.0:
				_seal_lost()
		"checkpoint":
			var snap := MissionState.copy(state)
			if snapshot_extra.is_valid():
				snap.extra = snapshot_extra.call()
			snapshots[String(c.id)] = snap
		"payout":
			# Each player's score into the relic's chained chest, the flashback
			# pools gone (Estate.md 8.2); the house pays it out (the Hub chat).
			if wallets != null:
				wallets.flashback_end()
		"restore":
			_fill_acc.clear()
			intensity = 0.0
		"down":
			if bool(c.get("wipe", false)):
				_wipe()
			else:
				_schedule_respawns(String(c.peer))
		"stand":
			# The defense's round 3 cleared: the checkpoint before the boss.
			if String(state.stand.kind) == "defense" and String(state.stand.phase) == "cleared" \
					and int(state.stand.round) == int(state.stand.get("rounds", 4)) - 2:
				checkpoint_reached(cp_before_boss)
			_fill_on_clear()


## Solo: back in RESPAWN_SECONDS. Co-op: wait for a revive, BLEED_SECONDS at
## most; everyone down: all back in RESPAWN_SECONDS.
func _schedule_respawns(peer: String) -> void:
	var down := 0
	for p in state.players:
		if bool(state.players[p].get("down", false)):
			down += 1
	var solo: bool = state.players.size() <= 1
	_respawn[peer] = mission_time + (RESPAWN_SECONDS if solo else BLEED_SECONDS)
	if down == state.players.size():
		for p in _respawn:
			_respawn[p] = minf(float(_respawn[p]), mission_time + RESPAWN_SECONDS)


func _on_act(to_act: int) -> void:
	if to_act == MissionState.Act.WON:
		mission_payout()
	intensity = 0.0
	_pace_time = 0.0
	_since_progress = 0.0
	match to_act:
		MissionState.Act.ENTRY:
			# The door slams: one big peak at once (HauntRun.md 10.1 beat 1).
			_set_pace(MissionState.Pace.PEAK)
		MissionState.Act.APPROACH, MissionState.Act.DESCENT:
			_set_pace(MissionState.Pace.BUILD_UP)
		MissionState.Act.EXPLORE:
			if state.restless:
				apply({"do": "restless", "on": false})
			_wander_in = 3.0
		MissionState.Act.HOLDOUT:
			stand_set({"kind": "holdout", "round": 0, "rounds": 1, "phase": "build"})
		MissionState.Act.DEFENSE:
			stand_set({"kind": "defense", "round": 0, "rounds": defense_rounds, "phase": "build"})


func _progress() -> void:
	_since_progress = 0.0
	if state.restless:
		apply({"do": "restless", "on": false})


## Losing the Seal costs a life and loads the last checkpoint as it was
## (HauntRun.md 10.6); with no life left it is a wipe.
func _seal_lost() -> void:
	var s := _checkpoint_state()
	if s.is_empty():
		return
	var lives := int(state.lives) - 1
	if lives < 0:
		lives = maxi(int(s.lives), 1)
	s.lives = lives
	s.stats = state.stats.duplicate(true)
	s.stats.seals_lost = int(s.stats.seals_lost) + 1
	apply({"do": "restore", "state": s, "why": "the Seal was destroyed"})


## Dying with no life left: the last checkpoint as it was, its pool refilled to
## what it held then, at least one (HauntRun.md 8.2).
func _wipe() -> void:
	var s := _checkpoint_state()
	if s.is_empty():
		return
	s.lives = maxi(int(s.lives), 1)
	s.stats = state.stats.duplicate(true)
	s.stats.wipes = int(s.stats.wipes) + 1
	_respawn.clear()
	apply({"do": "restore", "state": s, "why": "everyone is down"})


func _checkpoint_state() -> Dictionary:
	var id := String(state.checkpoint)
	if not snapshots.has(id):
		push_warning("HauntDirector: no checkpoint to load")
		return {}
	var s := MissionState.copy(snapshots[id])
	# Nobody stays down across a load; a player who joined after the
	# checkpoint keeps what they have.
	for peer in state.players:
		if not s.players.has(peer):
			s.players[peer] = {}
	for peer in s.players:
		s.players[peer].down = false
	return s


# --------------------------------------------------------------------------- named changes (host)

func enter_act(to_act: int) -> bool:
	return apply({"do": "act", "act": to_act})


func room_set(id: String, room_state: int) -> bool:
	return apply({"do": "room", "id": id, "state": room_state})


func door_set(id: String, open: bool) -> bool:
	return apply({"do": "door", "id": id, "open": open})


## A guard was boxed (or a piece found lying): it drops where it can be picked up.
func seal_piece_found(id: String, at: Vector3) -> bool:
	return apply({"do": "piece", "id": id, "where": MissionState.DROPPED, "by": "", "at": MissionState.arr(at)})


func seal_piece_taken(id: String, peer: String) -> bool:
	return apply({"do": "piece", "id": id, "where": MissionState.CARRIED, "by": peer})


## The carrier went down (or was knocked): the piece lies where it fell.
func seal_piece_lost(id: String, at: Vector3) -> bool:
	return apply({"do": "piece", "id": id, "where": MissionState.DROPPED, "by": "", "at": MissionState.arr(at)})


func seal_piece_set(id: String) -> bool:
	return apply({"do": "piece", "id": id, "where": MissionState.IN_FRAME, "by": ""})


## The whole Seal picked up (peer) or put down (peer "" and `at`).
func seal_carry(peer: String, at := Vector3.ZERO) -> bool:
	if peer == "":
		return apply({"do": "seal", "carrier": "", "at": MissionState.arr(at)})
	return apply({"do": "seal", "carrier": peer})


func seal_set_on_portal(at: Vector3) -> bool:
	return apply({"do": "seal", "carrier": "", "on_portal": true, "at": MissionState.arr(at)})


func seal_hit(amount: float) -> bool:
	return apply({"do": "seal_hit", "amount": amount})


func checkpoint_reached(id: String) -> bool:
	return apply({"do": "checkpoint", "id": id})


## A player is down: a life, unless none is left, which is a wipe.
func player_down(peer: String) -> bool:
	return apply({"do": "down", "peer": peer, "wipe": int(state.lives) <= 0})


func player_up(peer: String) -> bool:
	_respawn.erase(peer)
	return apply({"do": "up", "peer": peer})


## A teammate brings a downed player back where they lie (Estate.md 8.4).
func player_revive(peer: String, by: String) -> bool:
	_respawn.erase(peer)
	return apply({"do": "up", "peer": peer, "by": by})


## A player (EstatePlayers' player id) is in the mission.
func player_join(peer: String) -> bool:
	return apply({"do": "join", "peer": peer})


## The mission is won: each player's score (the gold earned here) into the
## relic's chest and the flashback pools gone (EstateWallets.flashback_end),
## once. The Hub chat's house pays it out.
func mission_payout() -> bool:
	return apply({"do": "payout"})


## A rebuild spot has `placed` of its bricks in (HauntRun.md 10.3).
func rebuild_set(id: String, placed: int) -> bool:
	return apply({"do": "rebuild", "id": id, "placed": placed})


## The stand reports: {kind, round, rounds, phase ("build", "combat",
## "cleared", "done"), lanes (open lane ids)}.
func stand_set(fields: Dictionary) -> bool:
	var c := fields.duplicate()
	c["do"] = "stand"
	return apply(c)


func tower_add(id: String, kind: String, at: Vector3, yaw: float) -> bool:
	return apply({"do": "tower", "op": "add", "id": id, "kind": kind, "at": MissionState.arr(at), "yaw": yaw})


func tower_remove(id: String) -> bool:
	return apply({"do": "tower", "op": "remove", "id": id})





## A noise trap went off (the grandfather clock): a peak now in RUSH; in
## EXPLORE the scene wakes the floor's rooms.
func noise() -> void:
	if MissionState.mode_of(int(state.act)) == MissionState.Mode.RUSH:
		_peak()


## Damage a player took (host): it raises RUSH intensity.
func add_damage(amount: float) -> void:
	intensity = minf(intensity + amount * INTENSITY_PER_DAMAGE, 2.0)


func mode() -> MissionState.Mode:
	return MissionState.mode_of(int(state.act))


func act() -> int:
	return int(state.act)


# --------------------------------------------------------------------------- pacing (host)

func tick(delta: float) -> void:
	if not is_host:
		return
	mission_time += delta
	for peer in _respawn.keys():
		if mission_time >= float(_respawn[peer]):
			player_up(String(peer))
	var s: Dictionary = senses.call() if senses.is_valid() else {}
	match mode():
		MissionState.Mode.RUSH:
			_tick_rush(delta, s)
		MissionState.Mode.EXPLORE:
			_tick_explore(delta, s)
		MissionState.Mode.STAND:
			_tick_stand(delta)


func _tick_rush(delta: float, s: Dictionary) -> void:
	intensity += float(s.get("near", 0)) * INTENSITY_PER_NEAR * delta
	if bool(s.get("firing", false)):
		intensity += INTENSITY_FIRING * delta
	intensity = clampf(intensity - INTENSITY_DECAY * delta, 0.0, 2.0)
	_pace_time += delta
	match int(state.pace):
		MissionState.Pace.BUILD_UP:
			_ambient_in -= delta
			if _ambient_in <= 0.0:
				_ambient_in = rng.randf_range(AMBIENT_EVERY.x, AMBIENT_EVERY.y)
				wants.emit(&"ambient", rng.randi_range(1, 2))
			if intensity >= PEAK_LINE or _pace_time >= BUILD_UP_MAX:
				_peak()
		MissionState.Pace.PEAK:
			_pace_left -= delta
			if _pace_left <= 0.0:
				_set_pace(MissionState.Pace.RELAX)
		MissionState.Pace.RELAX:
			_pace_left -= delta
			if _pace_left <= 0.0 and intensity < RELAX_LINE:
				_set_pace(MissionState.Pace.BUILD_UP)


func _peak() -> void:
	if int(state.pace) != MissionState.Pace.PEAK:
		_set_pace(MissionState.Pace.PEAK)


func _set_pace(p: int) -> void:
	_pace_time = 0.0
	match p:
		MissionState.Pace.PEAK:
			_pace_left = rng.randf_range(PEAK_SECONDS.x, PEAK_SECONDS.y)
		MissionState.Pace.RELAX:
			_pace_left = rng.randf_range(RELAX_SECONDS.x, RELAX_SECONDS.y)
		MissionState.Pace.BUILD_UP:
			_ambient_in = rng.randf_range(AMBIENT_EVERY.x, AMBIENT_EVERY.y) * 0.5
	if int(state.pace) != p:
		apply({"do": "pace", "pace": p})
	if p == MissionState.Pace.PEAK:
		wants.emit(&"horde", roundi(rng.randi_range(HORDE.x, HORDE.y) * scale))


func _tick_explore(delta: float, s: Dictionary) -> void:
	_since_progress += delta
	if not state.restless and _since_progress >= RESTLESS_AFTER:
		apply({"do": "restless", "on": true})
		_slam_in = 0.0
	var target := WANDERERS_RESTLESS if state.restless else WANDERERS
	_wander_in -= delta
	if _wander_in <= 0.0:
		_wander_in = rng.randf_range(WANDER_EVERY.x, WANDER_EVERY.y) * (0.5 if state.restless else 1.0)
		var short := target - int(s.get("wanderers", 0))
		if short > 0:
			wants.emit(&"wanderer", 1)
	if state.restless:
		_slam_in -= delta
		if _slam_in <= 0.0:
			_slam_in = rng.randf_range(SLAM_EVERY.x, SLAM_EVERY.y)
			wants.emit(&"door_slam", 1)


## The Seal fills while the stand fights: assembly in the holdout (from its
## first combat on), charge in the defense (in combat only), in FILL_STEP
## commands.
func _tick_stand(delta: float) -> void:
	# The Seal fills on the world's clock: slow in an emergency build, fast in
	# fast forward (HauntRun.md 13.3, 13.7).
	delta *= EntityTime.world_scale
	var phase := String(state.stand.phase)
	match int(state.act):
		MissionState.Act.HOLDOUT:
			# The holdout assembles from its first combat until whole, whether or
			# not the ghosts of the moment are all down.
			if bool(state.seal.whole) or phase in ["", "build"]:
				return
			var to := minf(fill_now("assembly") + delta / assembly_seconds, 1.0)
			_fill("assembly", to)
		MissionState.Act.DEFENSE:
			if phase != "combat":
				return
			var rounds := maxi(int(state.stand.get("rounds", 4)), 1)
			var cap := (int(state.stand.round) + 1) / float(rounds) - 0.001
			var to_c := minf(fill_now("charge") + delta / (charge_seconds_a_round * rounds), cap)
			_fill("charge", to_c)


var _fill_acc := {}

func _fill(key: String, to: float) -> void:
	_fill_acc[key] = to
	if to - float(state.seal[key]) >= FILL_STEP or (to >= 1.0 and float(state.seal[key]) < 1.0):
		if key == "assembly" and to >= 1.0:
			apply({"do": "seal", "assembly": 1.0, "whole": true})
		else:
			apply({"do": "seal", key: snappedf(to, 0.0001)})


## A defense round cleared: the Seal holds that round's share; the last round
## fills it, which wins.
func _fill_on_clear() -> void:
	if String(state.stand.kind) != "defense" or int(state.act) != MissionState.Act.DEFENSE:
		return
	if not String(state.stand.phase) in ["cleared", "done"]:
		return
	var rounds := maxi(int(state.stand.get("rounds", 4)), 1)
	var share := (int(state.stand.round) + 1) / float(rounds)
	if String(state.stand.phase) == "done":
		share = 1.0
	if share > float(state.seal.charge):
		apply({"do": "seal", "charge": minf(share, 1.0)})


## Assembly / charge as it really stands on the host (between the stepped
## commands): for a HUD on the host.
func fill_now(key: String) -> float:
	return maxf(float(_fill_acc.get(key, 0.0)), float(state.seal[key]))
