class_name EstatePlayers
extends Node
## The players (Docs/EstateNet.md 5). A machine (peer) holds one or more
## LOCAL players -- split screen later: each with its own input, camera and
## HUD -- so nothing here assumes one player per machine. A player is named by
## its player id, `pid_of(peer, slot)`, the same on every machine; EstateState
## keys players by it ("players": {pid: [peer, slot]}), never by peer.
##
## A local player is the scene's own (an FpsRig: it moves itself, co-op trusts
## it), registered with `add_local(slot, ...)`. Every other player is a Puppet
## drawn where its machine says it is, ~100 ms behind, interpolated.
##
## Joining: the host commits `player [pid, peer, slot, true]` for each of its
## own and for each a client asks for (`player_join [slot]`); a peer leaving
## takes all its players with it. Movement: one unreliable sample per machine
## at SEND_HZ holding all its local players, relayed by the host. Damage to a
## player is the host's (ghosts run there): `hurt(body, amount)` hurts a local
## player of the host's, or commits `player_hurt [pid, amount, element]` for
## the machine that holds it.

## Bits of a player's flags.
const BEAM := 1
const DOWN := 2
## Local players a machine may hold (split screen).
const MAX_LOCAL := 4

const SEND_HZ := 30.0
const STREAM := &"move"
const HURT := &"player_hurt"
const PLAYER := &"player"
const JOIN := &"player_join"

var net: EstateNet
## Where puppets go (the scene's root, in its world).
var puppet_parent: Node3D

## slot -> Local
var locals := {}
## pid -> Puppet
var puppets := {}
var moves_sent := 0
var moves_received := 0

var _send_every := 2
var _frame := 0
var _asked := {}    # slot -> true: a client asked the host for it


## A player's id: the same on every machine.
static func pid_of(peer: int, slot: int) -> int:
	return peer * 16 + slot


static func peer_of(pid: int) -> int:
	return pid >> 4      # pids are peer * 16 + slot


static func slot_of(pid: int) -> int:
	return pid % 16


func _ready() -> void:
	_send_every = maxi(roundi(Engine.physics_ticks_per_second / SEND_HZ), 1)
	net.on_stream(STREAM, _on_move, true)
	net.handle(HURT, _on_hurt)
	net.handle(PLAYER, _on_player)
	net.on_request(JOIN, func(args: Array, from: int) -> void:
		player_add(from, int(args[0])))
	net.state.changed.connect(func(key: String, _v: Variant) -> void:
		if key == "players":
			_sync_puppets())
	net.joined.connect(_on_joined)
	net.peer_left.connect(func(peer: int) -> void:
		if net.decides():
			for pid in all_pids():
				if peer_of(pid) == peer:
					net.act(PLAYER, [pid, peer, slot_of(pid), false]))
	_sync_puppets()


## One of this machine's players. `look` -> Vector2(yaw, pitch); `flags` ->
## int (BEAM | DOWN); `hurt(amount, element)` -> float taken; `sources`: the
## nodes whose hits are this player's (its gun, its beam: DamagePacket.source).
func add_local(slot: int, body: Node3D, look: Callable, flags: Callable,
		hurt_fn: Callable, sources: Array = []) -> int:
	var l := Local.new()
	l.slot = slot
	l.body = body
	l.look = look
	l.flags = flags
	l.hurt = hurt_fn
	l.sources = sources
	locals[slot] = l
	if net.decides():
		player_add(net.peer_id, slot)
	elif net.is_ready():
		_ask_join(slot)
	return pid_of(net.peer_id, slot)


## Host: a player joins (one of its own, or one a client asked for).
func player_add(peer: int, slot: int) -> void:
	if not net.decides() or slot < 0 or slot >= MAX_LOCAL:
		return
	var pid := pid_of(peer, slot)
	if not has_player(pid):
		net.act(PLAYER, [pid, peer, slot, true])


func has_player(pid: int) -> bool:
	return (net.state.get_value("players", {}) as Dictionary).has(pid)


## Every player's id, in order.
func all_pids() -> Array:
	var out: Array = (net.state.get_value("players", {}) as Dictionary).keys()
	out.sort()
	return out


## This machine's players' ids.
func local_pids() -> Array:
	var out: Array = []
	for slot in locals:
		out.append(pid_of(net.peer_id, int(slot)))
	out.sort()
	return out


func is_local(pid: int) -> bool:
	return peer_of(pid) == net.peer_id and locals.has(slot_of(pid))


## Every player's body, this machine's first: what ghosts chase and triggers
## look for.
func bodies() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for slot in locals:
		var l: Local = locals[slot]
		if l.body != null and is_instance_valid(l.body):
			out.append(l.body)
	for p in puppets.values():
		if is_instance_valid(p):
			out.append(p)
	return out


func flags_of(pid: int) -> int:
	if is_local(pid):
		var l: Local = locals[slot_of(pid)]
		return int(l.flags.call()) if l.flags.is_valid() else 0
	var p: Puppet = puppets.get(pid)
	return p.flags if p != null else 0


## Whose body is this (-1: nobody's).
func pid_of_body(body: Node) -> int:
	for slot in locals:
		if (locals[slot] as Local).body == body:
			return pid_of(net.peer_id, int(slot))
	for pid in puppets:
		if puppets[pid] == body:
			return int(pid)
	return -1


## Whose hit is this: the local player owning `source` (its gun or beam),
## else this machine's first player.
func pid_of_source(source: Node) -> int:
	var first := -1
	for slot in locals:
		var l: Local = locals[slot]
		if source != null and source in l.sources:
			return pid_of(net.peer_id, int(slot))
		if first < 0 or int(slot) < slot_of(first):
			first = pid_of(net.peer_id, int(slot))
	return first


## Host: a ghost hit a player's body. Returns what it took (a local player's
## real number; a remote player's is its machine's business).
func hurt(body: Node, amount: float, element: StringName = &"") -> float:
	var pid := pid_of_body(body)
	if pid < 0:
		return 0.0
	if is_local(pid):
		var l: Local = locals[slot_of(pid)]
		return float(l.hurt.call(amount, element)) if l.hurt.is_valid() else 0.0
	if flags_of(pid) & DOWN:
		return 0.0
	net.act(HURT, [pid, amount, element])
	return amount


func _physics_process(_delta: float) -> void:
	_frame += 1
	if _frame % _send_every != 0 or locals.is_empty():
		return
	if not net.is_ready() or net.peers().size() < 2:
		return
	var rows: Array = []
	for slot in locals:
		var l: Local = locals[slot]
		if l.body == null or not is_instance_valid(l.body):
			continue
		var look: Vector2 = l.look.call() if l.look.is_valid() else Vector2.ZERO
		var flags := int(l.flags.call()) if l.flags.is_valid() else 0
		rows.append([int(slot), l.body.global_position, look.x, look.y, flags])
	net.stream(STREAM, [EstateNet.clock(), rows])
	moves_sent += 1


func _on_move(from: int, data: Variant) -> void:
	if not (data is Array) or (data as Array).size() < 2:
		return
	moves_received += 1
	var stamp := float(data[0])
	for row in data[1]:
		var p: Puppet = puppets.get(pid_of(from, int(row[0])))
		if p == null:
			continue
		p.track.push(stamp, row[1], float(row[2]), EstateNet.clock())
		p.pitch = float(row[3])
		p.flags = int(row[4])


func _on_hurt(args: Array, _from: int) -> void:
	var pid := int(args[0])
	if is_local(pid):
		var l: Local = locals[slot_of(pid)]
		if l.hurt.is_valid():
			l.hurt.call(float(args[1]), StringName(args[2]))


func _on_player(args: Array, _from: int) -> void:
	var all: Dictionary = (net.state.get_value("players", {}) as Dictionary).duplicate()
	if bool(args[3]):
		all[int(args[0])] = [int(args[1]), int(args[2])]
	else:
		all.erase(int(args[0]))
	net.state.set_value("players", all)


func _on_joined() -> void:
	_sync_puppets()
	for slot in locals:
		_ask_join(int(slot))


func _ask_join(slot: int) -> void:
	if _asked.has(slot):
		return
	_asked[slot] = true
	net.ask(JOIN, [slot])


func _sync_puppets() -> void:
	if not net.is_ready():
		return
	var want := {}
	for pid in all_pids():
		if peer_of(pid) != net.peer_id:
			want[pid] = true
	for pid in puppets.keys():
		if not want.has(pid):
			var p: Puppet = puppets[pid]
			puppets.erase(pid)
			if is_instance_valid(p):
				p.queue_free()
	for pid in want:
		if not puppets.has(pid):
			var p := Puppet.new()
			p.name = "Player%d" % pid
			p.pid = pid
			var parent: Node = self
			if puppet_parent != null:
				parent = puppet_parent
			parent.add_child(p)
			puppets[pid] = p


## One of this machine's players, as registered.
class Local extends RefCounted:
	var slot := 0
	var body: Node3D
	var look := Callable()
	var flags := Callable()
	var hurt := Callable()
	var sources: Array = []


## Another player, as this machine sees them: a capsule with a visor, where
## the stream says. Uses no name of the outer script (that would be a script
## cycle: a leak and a crash at quit), hence its own copy of DOWN.
class Puppet extends Node3D:
	const DOWN_BIT := 2
	var pid := 0
	var flags := 0
	var pitch := 0.0
	var track := EstateTrack.new()

	func _ready() -> void:
		var body := MeshInstance3D.new()
		var cap := CapsuleMesh.new()
		cap.radius = 0.32
		cap.height = 1.75
		body.mesh = cap
		body.position.y = 0.875
		var m := StandardMaterial3D.new()
		m.albedo_color = Color.from_hsv(fmod(pid * 0.27, 1.0), 0.55, 0.85)
		body.material_override = m
		add_child(body)
		var eye := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.36, 0.1, 0.12)
		eye.mesh = box
		eye.position = Vector3(0.0, 1.55, -0.28)
		add_child(eye)

	func _process(delta: float) -> void:
		if not track.has_samples():
			return
		var s := track.at(EstateNet.clock(), delta)
		global_position = s[0]
		rotation.y = float(s[1])

	## What a ghost aims at (GhostBehavior._point_of).
	func aim_center() -> Vector3:
		return global_position + Vector3(0.0, 0.9, 0.0)

	## A downed player is no target (GhostBehavior._alive).
	func is_dead() -> bool:
		return flags & DOWN_BIT != 0
