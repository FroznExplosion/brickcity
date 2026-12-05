class_name EstateLoopLink
extends EstateLink
## EstateLink between EstateNets in one process (EstateNet.loopback): what a
## probe uses to be a co-op probe. Messages wait on a fake line (Wire) and are
## handed over by poll() once due, counted in physics frames.

var id: int
var wire: Wire
var peers := {}          # peer id -> EstateLoopLink
var events: Array = []
var _inbox: Array = []   # [due, order, from, bytes]
var _order := 0
var _last_reliable := {} # from -> due


func _init(p_id: int, p_wire: Wire) -> void:
	id = p_id
	wire = p_wire


func send(to: int, bytes: PackedByteArray, reliable: bool) -> void:
	var targets: Array = peers.values() if to == 0 else [peers.get(to)]
	for t in targets:
		if t != null:
			t.deliver(id, bytes, reliable)


## Called by the sending link.
func deliver(from: int, bytes: PackedByteArray, reliable: bool) -> void:
	var now := Engine.get_physics_frames()
	var due := now + wire.delay
	if reliable:
		due = maxi(due, int(_last_reliable.get(from, 0)))
		_last_reliable[from] = due
	else:
		if wire.drop > 0.0 and wire.rng.randf() < wire.drop:
			return
		if wire.jitter > 0:
			due += wire.rng.randi_range(0, wire.jitter)
	_inbox.append([due, _order, from, bytes])
	_order += 1


func poll() -> Array:
	var now := Engine.get_physics_frames()
	var ready: Array = []
	var keep: Array = []
	for m in _inbox:
		(ready if int(m[0]) <= now else keep).append(m)
	_inbox = keep
	ready.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var out := events
	events = []
	for m in ready:
		out.append([EV_DATA, m[2], m[3]])
	return out


func close() -> void:
	for pid in peers:
		var other: EstateLoopLink = peers[pid]
		other.peers.erase(id)
		other.events.append([EV_DOWN, id])
	peers.clear()


## The fake line: reliable messages keep their order and are `delay` frames
## late; unreliable ones are up to `jitter` frames later still (so they
## reorder) and lost at `drop`.
class Wire extends RefCounted:
	var delay := 0
	var jitter := 0
	var drop := 0.0
	var rng := RandomNumberGenerator.new()

	func _init(p_delay := 0, p_jitter := 0, p_drop := 0.0, p_seed := 1) -> void:
		delay = p_delay
		jitter = p_jitter
		drop = p_drop
		rng.seed = p_seed
