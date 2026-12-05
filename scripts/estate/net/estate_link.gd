class_name EstateLink
extends RefCounted
## A transport under EstateNet: sends bytes to a peer and hands back what
## arrived. EstateENetLink (ENet), EstateLoopLink (in one process, for probes);
## a Steam lobby would be one more.
##
## poll() returns events: [EV_DATA, from, bytes], [EV_UP, peer] (a peer
## connected: on a client, the host), [EV_DOWN, peer], [EV_FAILED] (could not
## connect).
##
## Own files, not inner classes of EstateNet: inner classes that use their
## outer script's names make a script cycle, which leaks every script it
## reaches and crashes the quit (exit 139).

enum { EV_DATA, EV_UP, EV_DOWN, EV_FAILED }


## `to` 0: every connected peer. Reliable: ordered and resent until it lands.
func send(_to: int, _bytes: PackedByteArray, _reliable: bool) -> void:
	pass


func poll() -> Array:
	return []


func close() -> void:
	pass
