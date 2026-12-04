class_name EstatePlayers
extends Node
## One player per peer (Docs/EstateNet.md 5). This machine's own player is the
## scene's (an FpsRig: it moves itself, co-op trusts it); every other peer is a
## Puppet drawn where its owner says it is, ~100 ms behind, interpolated.
##
## Movement is each player's own: sent unreliable at SEND_HZ, relayed by the
## host to the others. Damage to a player is the host's (ghosts run there):
## `hurt(body, amount)` on the host either hurts its own pawn or sends the
## command `player_hurt` to the player whose body it was.
##
## Puppets come and go with the peers in EstateState ("peers"), so a late
## joiner sees everyone at once and a leaver's puppet goes.

## Bits of a player's flags.
const BEAM := 1
const DOWN := 2

const SEND_HZ := 30.0
const STREAM := &"move"
const HURT := &"player_hurt"

var net: EstateNet
## This machine's player: its body, and Callables the scene fills in.
var local_body: Node3D
## -> Vector2(yaw, pitch) of the local camera.
var local_look := Callable()
## -> int, BEAM | DOWN.
var local_flags := Callable()
## (amount: float, element: StringName) -> float: hurt the local pawn.
var hurt_local := Callable()
## Where puppets go (the scene's root, in its world).
var puppet_parent: Node3D

var puppets := {}   # peer -> Puppet
var moves_sent := 0
var moves_received := 0

var _send_every := 2
var _frame := 0


func _ready() -> void:
	_send_every = maxi(roundi(Engine.physics_ticks_per_second / SEND_HZ), 1)
	net.on_stream(STREAM, _on_move, true)
	net.handle(HURT, _on_hurt)
	net.state.changed.connect(func(key: String, _v: Variant) -> void:
		if key == "peers":
			_sync_peers())
	net.joined.connect(_sync_peers)
	_sync_peers()


## Every player's body, this machine's first: what ghosts chase and triggers
## look for.
func bodies() -> Array[Node3D]:
	var out: Array[Node3D] = []
	if local_body != null and is_instance_valid(local_body):
		out.append(local_body)
	for p in puppets.values():
		if is_instance_valid(p):
			out.append(p)
	return out


## The flags of a peer's player (this machine's from local_flags).
func flags_of(peer: int) -> int:
	if peer == net.peer_id:
		return int(local_flags.call()) if local_flags.is_valid() else 0
	var p: Puppet = puppets.get(peer)
	return p.flags if p != null else 0


## Host: a ghost hit a player's body. Returns what it took (the local pawn's
## real number; a remote player's is its own business).
func hurt(body: Node, amount: float, element: StringName = &"") -> float:
	if body == local_body:
		return float(hurt_local.call(amount, element)) if hurt_local.is_valid() else 0.0
	for peer in puppets:
		if puppets[peer] == body:
			if (puppets[peer] as Puppet).flags & DOWN:
				return 0.0
			net.act(HURT, [int(peer), amount, element])
			return amount
	return 0.0


func _physics_process(_delta: float) -> void:
	_frame += 1
	if _frame % _send_every != 0 or local_body == null or not is_instance_valid(local_body):
		return
	if not net.is_ready() or net.peers().size() < 2:
		return
	var look: Vector2 = local_look.call() if local_look.is_valid() else Vector2.ZERO
	var flags := int(local_flags.call()) if local_flags.is_valid() else 0
	net.stream(STREAM, [EstateNet.clock(), local_body.global_position, look.x, look.y, flags])
	moves_sent += 1


func _on_move(from: int, data: Variant) -> void:
	var p: Puppet = puppets.get(from)
	if p == null or not (data is Array) or (data as Array).size() < 5:
		return
	moves_received += 1
	p.track.push(float(data[0]), data[1], float(data[2]), EstateNet.clock())
	p.pitch = float(data[3])
	p.flags = int(data[4])


func _on_hurt(args: Array, _from: int) -> void:
	if int(args[0]) == net.peer_id and hurt_local.is_valid():
		hurt_local.call(float(args[1]), StringName(args[2]))


func _sync_peers() -> void:
	if not net.is_ready():
		return
	var want := {}
	for peer in net.peers():
		if peer != net.peer_id:
			want[peer] = true
	for peer in puppets.keys():
		if not want.has(peer):
			var p: Puppet = puppets[peer]
			puppets.erase(peer)
			if is_instance_valid(p):
				p.queue_free()
	for peer in want:
		if not puppets.has(peer):
			var p := Puppet.new()
			p.name = "Player%d" % peer
			p.peer = peer
			(puppet_parent if puppet_parent != null else self).add_child(p)
			puppets[peer] = p


## Another player, as this machine sees them: a capsule with a head, where the
## stream says. Uses no name of the outer script (that would be a script cycle:
## a leak and a crash at quit), hence its own copy of DOWN.
class Puppet extends Node3D:
	const DOWN_BIT := 2
	var peer := 0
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
		m.albedo_color = Color.from_hsv(fmod(peer * 0.27, 1.0), 0.55, 0.85)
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
