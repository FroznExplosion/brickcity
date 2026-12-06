class_name EstateNet
extends Node
## Co-op for the estate, 1 to 4 players (Docs/EstateNet.md). The host decides;
## everyone else asks. Solo is a host with no clients: one code path.
##
## Three things cross the wire:
##
##   commands  reliable, ordered. `act(name, args)`: on the host the command is
##             given the next seq, sent to every client and applied (its
##             handler runs); on a client it is sent to the host as a request,
##             and comes back as the host's command if the host takes it. Every
##             machine applies the same commands in the same order, so every
##             machine's `state` is the same. The game-state changes.
##   requests  reliable, to the host. `ask(name, args)`: the host runs the
##             handler (on the host: at once). For what a player DID that the
##             host must judge -- a hit on a ghost -- and whose result the host
##             then sends as commands or snapshots.
##   streams   unreliable, ~20-30 Hz. `stream(kind, data)`: a client's goes to
##             the host (and on to the others if the kind relays); the host's
##             to every client. Movement and ghost snapshots: lose one, the next
##             replaces it.
##
## Transports: `host(port)` / `join(address, port)` on ENetMultiplayerPeer,
## or `loopback(host_net, client_net)`: two EstateNets in one process joined by
## a fake wire that can delay, reorder and drop (the unreliable part), so every
## probe can be a co-op probe. A Steam lobby later is one more Link.
##
## A joiner is sent the host's `state` and the seq after it (the welcome), then
## every command from there: the same path as a late join into a running
## mission and a load from a save.

## A peer arrived or left (on every machine, in command order).
signal peer_joined(peer: int)
signal peer_left(peer: int)
## Client: the welcome arrived; `state` is now the host's.
signal joined
## Client: could not connect, or the host went away.
signal lost
## A command was applied on this machine.
signal applied(name: StringName, args: Array, from: int)

enum Mode { SOLO, HOST, CLIENT }

const HOST_ID := 1
const DEFAULT_PORT := 24680
## Four players: the host and three.
const MAX_CLIENTS := 3

enum { M_CMD, M_REQ, M_WELCOME, M_STREAM, M_REQS }

## Merged requests (`ask_merged`) leave a client at most this often: one packet
## holding every merged request since the last.
const MERGE_EVERY := 0.1

var mode := Mode.SOLO
var peer_id := HOST_ID
var state := EstateState.new()
## Host: the seq the next command gets. Client: the next seq expected.
var seq := 0

var commands_applied := 0
var requests_sent := 0
var requests_handled := 0
var requests_refused := 0
var gaps_seen := 0
## Bytes this machine put on the wire, by kind (command name or stream kind).
var bytes_out := {}

var _handlers := {}      # StringName -> {apply: Callable, from_clients: bool}
var _requests := {}      # StringName -> Callable(args, from)
var _streams := {}       # StringName -> Callable(from, data)
var _relay := {}         # StringName -> true
var _held := {}          # client: seq -> [name, args, from]
var _clients: Array[int] = []   # host: peers that were welcomed
var _link: EstateLink = null
var _applying := false
var _welcomed := false
var _next_loop_id := 2
var _merged := {}        # client: key -> [name, args, sum_at]
var _merge_t := 0.0
## Merged requests the host ran (each row counts once, however many asks it summed).
var merged_rows := 0


func _init() -> void:
	state.data["peers"] = {HOST_ID: true}
	process_physics_priority = -100


# --------------------------------------------------------------------------- roles

## Solo and host decide; a client only asks. Not "am I online": solo decides
## exactly as a host does.
func decides() -> bool:
	return mode != Mode.CLIENT


## A client before its welcome has no state yet.
func is_ready() -> bool:
	return mode != Mode.CLIENT or _welcomed


## Every player's peer id, the host first.
func peers() -> Array:
	var out: Array = (state.get_value("peers", {}) as Dictionary).keys()
	out.sort()
	return out


## Seconds on this machine's game clock (physics frames), what stream samples
## are stamped with. Two machines' clocks differ by a constant the receiver
## measures (EstateTrack).
static func clock() -> float:
	return float(Engine.get_physics_frames()) / float(Engine.physics_ticks_per_second)


# --------------------------------------------------------------------------- transports

## Host a game on `port` (ENet). Solo until someone joins.
func host(port: int = DEFAULT_PORT) -> Error:
	var p := ENetMultiplayerPeer.new()
	var err := p.create_server(port, MAX_CLIENTS, 2)
	if err != OK:
		return err
	_link = EstateENetLink.new(p)
	mode = Mode.HOST
	return OK


## Join the game at `address` (ENet). `joined` when the welcome arrives,
## `lost` if it never does.
func join(address: String, port: int = DEFAULT_PORT) -> Error:
	var p := ENetMultiplayerPeer.new()
	var err := p.create_client(address, port, 2)
	if err != OK:
		return err
	_link = EstateENetLink.new(p)
	mode = Mode.CLIENT
	peer_id = p.get_unique_id()
	_welcomed = false
	return OK


## Join `client_net` to `host_net` in this process. `wire` shapes the fake
## line (null: no delay). Returns the client's peer id.
static func loopback(host_net: EstateNet, client_net: EstateNet, wire: EstateLoopLink.Wire = null) -> int:
	if wire == null:
		wire = EstateLoopLink.Wire.new()
	if not (host_net._link is EstateLoopLink):
		host_net._link = EstateLoopLink.new(HOST_ID, wire)
		host_net.mode = Mode.HOST
	var hl := host_net._link as EstateLoopLink
	var id := host_net._next_loop_id
	host_net._next_loop_id += 1
	var cl := EstateLoopLink.new(id, wire)
	cl.peers[HOST_ID] = hl
	hl.peers[id] = cl
	client_net._link = cl
	client_net.mode = Mode.CLIENT
	client_net.peer_id = id
	client_net._welcomed = false
	hl.events.append([EstateLink.EV_UP, id])
	return id


## Leave the game (a client), or end it (the host: everyone is dropped).
func leave() -> void:
	if mode == Mode.HOST:
		for id in _clients.duplicate():
			_peer_down(id)
	if mode == Mode.CLIENT:
		flush_merged()
	_merged.clear()
	if _link != null:
		_link.close()
	_link = null
	if mode == Mode.HOST:
		mode = Mode.SOLO
	elif mode == Mode.CLIENT:
		_welcomed = false


# --------------------------------------------------------------------------- the API

## A command: what it does on every machine. `apply(args: Array, from: int)`
## changes `state` (and the scene); it never acts itself on a client (a
## client's act inside a handler is dropped: the host sends its own). With
## `from_clients`, a client may act it (the host commits it as asked).
func handle(name: StringName, apply: Callable, from_clients := false) -> void:
	_handlers[name] = {"apply": apply, "from_clients": from_clients}


## A request: what the host does when a player asks. `fn(args, from)`.
func on_request(name: StringName, fn: Callable) -> void:
	_requests[name] = fn


## A stream: `fn(from: int, data)` on receipt. `relay`: the host passes a
## client's on to the other clients (movement).
func on_stream(kind: StringName, fn: Callable, relay := false) -> void:
	_streams[kind] = fn
	if relay:
		_relay[kind] = true


## Change the game: the one path for every state change (Docs/Estate.md 9).
func act(name: StringName, args: Array = []) -> void:
	if mode != Mode.CLIENT:
		_commit(name, args, peer_id)
		return
	if _applying:
		return    # the host does its own cascade and sends it
	var h: Dictionary = _handlers.get(name, {})
	if h.is_empty() or not bool(h.from_clients):
		push_warning("EstateNet: a client may not act '%s' (only the host decides it)" % name)
		return
	_send(HOST_ID, [M_REQ, name, args], true, name)
	requests_sent += 1


## Ask the host to judge something this player did.
func ask(name: StringName, args: Array = []) -> void:
	if mode != Mode.CLIENT:
		_run_request(name, args, peer_id)
		return
	if not _welcomed:
		return
	_send(HOST_ID, [M_REQ, name, args], true, name)
	requests_sent += 1


## Ask, merged: for a request made every tick (a beam's hits). On the host it
## runs at once, like `ask`. On a client, asks with the same `key` until the
## next send (MERGE_EVERY) become one: `args[sum_at]` summed (an index, or an
## Array of them), every other arg the newest. All of a client's merged asks then go as ONE packet, and the host
## runs each row's request as if it had been asked once.
func ask_merged(name: StringName, args: Array, key: Variant, sum_at: Variant = 1) -> void:
	if mode != Mode.CLIENT:
		_run_request(name, args, peer_id)
		return
	if not _welcomed:
		return
	var k := "%s|%s" % [name, str(key)]
	var had: Variant = _merged.get(k)
	if had == null:
		_merged[k] = [name, args.duplicate(), sum_at]
		return
	var row := args.duplicate()
	for i in (sum_at if sum_at is Array else [sum_at]):
		row[i] = float((had[1] as Array)[i]) + float(args[i])
	had[1] = row


## Send every merged ask now (also done by itself every MERGE_EVERY).
func flush_merged() -> void:
	_merge_t = 0.0
	if _merged.is_empty():
		return
	var rows: Array = []
	for k in _merged:
		var e: Array = _merged[k]
		rows.append([e[0], e[1]])
	_merged.clear()
	if mode == Mode.CLIENT and _welcomed:
		_send(HOST_ID, [M_REQS, rows], true, &"merged")
		requests_sent += 1


## Unreliable: host -> every client; client -> host.
func stream(kind: StringName, data: Variant) -> void:
	if mode == Mode.HOST:
		var msg := [M_STREAM, kind, peer_id, data]
		for id in _clients:
			_send(id, msg, false, kind)
	elif mode == Mode.CLIENT and _welcomed:
		_send(HOST_ID, [M_STREAM, kind, peer_id, data], false, kind)


# --------------------------------------------------------------------------- inside

func _physics_process(delta: float) -> void:
	poll()
	if not _merged.is_empty():
		_merge_t += delta
		if _merge_t >= MERGE_EVERY:
			flush_merged()


## Deliver what arrived. Called every physics frame; a probe may call it too.
func poll() -> void:
	if _link == null:
		return
	for ev in _link.poll():
		match int(ev[0]):
			EstateLink.EV_DATA:
				_receive(int(ev[1]), ev[2])
			EstateLink.EV_UP:
				if mode == Mode.HOST:
					_peer_up(int(ev[1]))
			EstateLink.EV_DOWN:
				if mode == Mode.HOST:
					_peer_down(int(ev[1]))
				elif int(ev[1]) == HOST_ID:
					_welcomed = false
					lost.emit()
			EstateLink.EV_FAILED:
				lost.emit()


func _peer_up(id: int) -> void:
	if id in _clients:
		return
	# The others learn of it first; then the joiner is sent the state with the
	# peer already in it, and every command after.
	_commit(&"peer", [id, true], HOST_ID)
	_send(id, [M_WELCOME, id, seq, state.to_data()], true, &"welcome")
	_clients.append(id)


func _peer_down(id: int) -> void:
	if not id in _clients:
		return
	_clients.erase(id)
	_commit(&"peer", [id, false], HOST_ID)


func _commit(name: StringName, args: Array, from: int) -> void:
	var msg := [M_CMD, seq, name, args, from]
	seq += 1
	if not _clients.is_empty():
		var b := var_to_bytes(msg)
		for id in _clients:
			_link.send(id, b, true)
			_count(name, b.size())
	_apply(name, args, from)


func _apply(name: StringName, args: Array, from: int) -> void:
	var was := _applying
	_applying = true
	if name == &"peer":
		_apply_peer(args)
	else:
		var h: Dictionary = _handlers.get(name, {})
		if not h.is_empty():
			(h.apply as Callable).call(args, from)
	_applying = was
	commands_applied += 1
	applied.emit(name, args, from)


func _apply_peer(args: Array) -> void:
	var id := int(args[0])
	var all: Dictionary = (state.get_value("peers", {}) as Dictionary).duplicate()
	if bool(args[1]):
		all[id] = true
		state.set_value("peers", all)
		peer_joined.emit(id)
	else:
		all.erase(id)
		state.set_value("peers", all)
		peer_left.emit(id)


func _run_request(name: StringName, args: Array, from: int) -> void:
	var fn: Callable = _requests.get(name, Callable())
	if fn.is_valid():
		requests_handled += 1
		fn.call(args, from)
		return
	var h: Dictionary = _handlers.get(name, {})
	if not h.is_empty() and bool(h.from_clients):
		requests_handled += 1
		_commit(name, args, from)
		return
	requests_refused += 1


func _receive(from: int, bytes: PackedByteArray) -> void:
	var msg: Variant = bytes_to_var(bytes)
	if not (msg is Array) or (msg as Array).is_empty():
		return
	var m: Array = msg
	match int(m[0]):
		M_CMD:
			if mode == Mode.CLIENT and from == HOST_ID and _welcomed:
				_receive_command(int(m[1]), m[2], m[3], int(m[4]))
		M_REQ:
			if mode == Mode.HOST and from in _clients:
				_run_request(m[1], m[2], from)
		M_REQS:
			if mode == Mode.HOST and from in _clients:
				for row in m[1]:
					merged_rows += 1
					_run_request(row[0], row[1], from)
		M_WELCOME:
			if mode == Mode.CLIENT and from == HOST_ID:
				peer_id = int(m[1])
				seq = int(m[2])
				state.from_data(m[3])
				_held.clear()
				_welcomed = true
				joined.emit()
		M_STREAM:
			var kind: StringName = m[1]
			if mode == Mode.HOST:
				if not from in _clients:
					return
				var fn: Callable = _streams.get(kind, Callable())
				if fn.is_valid():
					fn.call(from, m[3])
				if _relay.has(kind):
					var fwd := [M_STREAM, kind, from, m[3]]
					for id in _clients:
						if id != from:
							_send(id, fwd, false, kind)
			elif _welcomed:
				var fn: Callable = _streams.get(kind, Callable())
				if fn.is_valid():
					fn.call(int(m[2]), m[3])


## Client: strictly in the host's order; an early one waits for the gap.
func _receive_command(s: int, name: StringName, args: Array, from: int) -> void:
	if s < seq:
		return
	if s > seq:
		gaps_seen += 1
		_held[s] = [name, args, from]
		return
	seq += 1
	_apply(name, args, from)
	while _held.has(seq):
		var e: Array = _held[seq]
		_held.erase(seq)
		seq += 1
		_apply(e[0], e[1], e[2])


func _send(to: int, msg: Array, reliable: bool, kind: StringName) -> void:
	var b := var_to_bytes(msg)
	_link.send(to, b, reliable)
	_count(kind, b.size())


func _count(kind: StringName, n: int) -> void:
	bytes_out[kind] = int(bytes_out.get(kind, 0)) + n
