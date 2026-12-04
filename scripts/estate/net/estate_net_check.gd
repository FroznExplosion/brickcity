class_name EstateNetCheck
extends Node
## Two real processes over ENet (Docs/EstateNet.md 7): the haunt room hosted
## by one and joined by the other, each checking what it sees.
##
##     godot --headless --path . res://scenes/estate/haunt_room.tscn -- --host --net-check
##     godot --headless --path . res://scenes/estate/haunt_room.tscn -- --join=127.0.0.1 --net-check
##
## (Or in two windows, without --headless.) The client walks to the piano
## (the host's room wakes from a remote player), sees the doors lock, breaks
## the table with requests, then leaves. The host waits for it to come and go
## and checks the same from its side. Each prints `[net-check] N ok, M FAIL`
## and quits with 0 or 1.

const WAIT := 30.0

var scene: Node   # the HauntRoomScene (untyped: it makes this node)
var _ok_n := 0
var _fail_n := 0


func _ready() -> void:
	_run.call_deferred()


func _ok(label: String, cond: bool, detail := "") -> void:
	if cond:
		_ok_n += 1
	else:
		_fail_n += 1
	print("[net-check] %s  %s%s" % ["ok  " if cond else "FAIL", label, ("  " + detail) if detail != "" else ""])


## Wait until `cond` holds, at most `secs` of real time.
func _until(cond: Callable, secs: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not cond.call():
		if Time.get_ticks_msec() - t0 > secs * 1000.0:
			return false
		await get_tree().physics_frame
	return true


func _run() -> void:
	var net: EstateNet = scene.net
	var room: HauntRoom = scene.room
	for c in scene.pawn.health.layer_configs:
		c.max_value = 5000.0
	scene.pawn.health.reset()
	if net.mode == EstateNet.Mode.CLIENT:
		_ok("joined the host", await _until(net.is_ready, WAIT))
		_ok("sees two players", await _until(func() -> bool: return scene.players.bodies().size() == 2, 5.0))
		await get_tree().create_timer(0.5).timeout
		scene.pawn.place(Vector3(1.5, 0.05, -7.4))
		_ok("walking to the piano wakes the host's room", await _until(room.is_awake, 5.0), room.why_woke)
		_ok("the doors lock here", await _until(func() -> bool: return room.is_locked() and scene._door_shut(), 3.0))
		scene.pawn.place(Vector3(-1.5, 0.05, -1.0))
		var table: BaseGhost = null
		for id in scene.ghost_by_id.size():
			var g: BaseGhost = scene.ghost(id)
			if g != null and String(g.name).to_lower().contains("table"):
				table = g
		var broke := await _until(func() -> bool:
			if table == null or not is_instance_valid(table):
				return true
			if not table.is_exposed():
				var p := DamagePacket.new()
				p.amount = 8.0
				DamageSystem.resolve(p, table)
			return table.is_exposed(), 10.0)
		_ok("hits sent to the host break the table here", broke and is_instance_valid(table) and table.is_exposed())
		print("[net-check] sent %s" % net.bytes_out)
		await get_tree().create_timer(0.5).timeout
		net.leave()
		await get_tree().create_timer(0.5).timeout
	else:
		print("[net-check] hosting, waiting for a player")
		_ok("a player joins", await _until(func() -> bool: return net.peers().size() == 2, WAIT * 2.0))
		_ok("their player wakes the room", await _until(room.is_awake, WAIT), room.why_woke)
		_ok("...and their hits break the table", await _until(func() -> bool:
			for id in scene.ghost_by_id.size():
				var g: BaseGhost = scene.ghost(id)
				if g != null and String(g.name).to_lower().contains("table"):
					return g.is_exposed()
			return false, WAIT))
		_ok("they leave", await _until(func() -> bool: return net.peers().size() == 1, WAIT))
		print("[net-check] sent %s" % net.bytes_out)
	print("[net-check] %d ok, %d FAIL" % [_ok_n, _fail_n])
	get_tree().quit(1 if _fail_n > 0 else 0)
