class_name MissionHitProxy
extends RefCounted
## What a mission ghost hands DamageSystem instead of itself (`takes_packet`):
## every hit goes through MissionScene.ask_hit (whose it was; on a client, a
## request to the host). The scene is untyped here: two class_name scripts
## typing each other leak and crash at exit.

var scene: Object
var g: BaseGhost


func take_packet(packet: DamagePacket) -> DamageSystem.DamageResult:
	return scene.call(&"ask_hit", g, packet)
