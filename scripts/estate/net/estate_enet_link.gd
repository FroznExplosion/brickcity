class_name EstateENetLink
extends EstateLink
## EstateLink on Godot's ENetMultiplayerPeer, used raw (put_packet /
## get_packet; no SceneMultiplayer, no RPCs): channel 0 reliable and ordered
## (commands, requests, the welcome), channel 1 unreliable (streams).

var peer: ENetMultiplayerPeer
var _events: Array = []
var _connected := false


func _init(p: ENetMultiplayerPeer) -> void:
	peer = p
	p.peer_connected.connect(func(id: int) -> void: _events.append([EV_UP, id]))
	p.peer_disconnected.connect(func(id: int) -> void: _events.append([EV_DOWN, id]))


func send(to: int, bytes: PackedByteArray, reliable: bool) -> void:
	if peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	peer.set_target_peer(to)
	peer.transfer_channel = 0 if reliable else 1
	peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE if reliable \
			else MultiplayerPeer.TRANSFER_MODE_UNRELIABLE
	peer.put_packet(bytes)


func poll() -> Array:
	peer.poll()
	var status := peer.get_connection_status()
	if status == MultiplayerPeer.CONNECTION_CONNECTED:
		_connected = true
	elif status == MultiplayerPeer.CONNECTION_DISCONNECTED and not _connected:
		_events.append([EV_FAILED])
		_connected = true    # say it once
	while peer.get_available_packet_count() > 0:
		var from := peer.get_packet_peer()
		var b := peer.get_packet()
		_events.append([EV_DATA, from, b])
	var out := _events
	_events = []
	return out


func close() -> void:
	peer.close()
