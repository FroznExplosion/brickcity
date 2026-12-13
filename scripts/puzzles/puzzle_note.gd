class_name PuzzleNote
extends RefCounted
## THE NOTE BRICK (Docs/MinePuzzles.md 4.11, 19; the user, 2026-12-12: the
## basics, one procedural sound, "play note when powered and buzz when
## continually powered"). A brick that reads the power at its sides as a lamp
## does:
##
##   power comes on   it plays its NOTE once (a bell-like tone), its top
##                    lights and bounces, the subtitle "[note]" (2.7: never
##                    only a sound).
##   stays on         after BUZZ_AFTER ticks it BUZZES (a low rasp) every
##                    BUZZ_EVERY ticks until the power goes: "[buzz]".
##
## The sounds are made once, in code (AudioStreamWAV): no sound files. One
## pitch -- tunes (4.11) are for later.

const BUZZ_AFTER := 10
const BUZZ_EVERY := 10
const RATE := 22050

## Plays heard (probes, the gate).
static var notes := 0
static var buzzes := 0
static var _note_wav: AudioStreamWAV = null
static var _buzz_wav: AudioStreamWAV = null


static func is_note(item: StringName) -> bool:
	return item == &"note_brick"


## After the wiring's lamps step (d.lit is the power at its sides): the note on
## the rise, the buzz while it stays.
static func step(w, c: Vector3i, d: Dictionary) -> void:
	var on := bool(d.lit)
	var held := int(d.get("held", 0))
	if on and held == 0:
		_play(w, c, d, false)
	elif on and held >= BUZZ_AFTER and (held - BUZZ_AFTER) % BUZZ_EVERY == 0:
		_play(w, c, d, true)
	d["held"] = held + 1 if on else 0
	var b := int(d.get("bounce", 0))
	if b > 0:
		d.bounce = b - 1
		w._show_device(c)


static func live(d: Dictionary) -> bool:
	return bool(d.lit) or int(d.get("bounce", 0)) > 0


static func _play(w, c: Vector3i, d: Dictionary, buzz: bool) -> void:
	if buzz:
		buzzes += 1
	else:
		notes += 1
		d["bounce"] = 3
	PuzzleSites.say(w, "[buzz]" if buzz else "[note]")
	w._show_device(c)
	var node = d.get("node")
	if not is_instance_valid(node):
		return
	var voice := (node as Node).get_node_or_null("Voice") as AudioStreamPlayer3D
	if voice == null:
		return
	voice.stream = _buzz() if buzz else _note()
	voice.play()


static func _note() -> AudioStreamWAV:
	if _note_wav == null:
		_note_wav = _tone(0.45, func(t: float) -> float:
			# A bell: a fundamental and an octave, a quick strike, a long fade.
			var env := exp(-t * 7.0) * minf(1.0, t * 400.0)
			return env * (0.7 * sin(TAU * 660.0 * t) + 0.3 * sin(TAU * 1320.0 * t)))
	return _note_wav


static func _buzz() -> AudioStreamWAV:
	if _buzz_wav == null:
		_buzz_wav = _tone(0.22, func(t: float) -> float:
			# A rasp: a low square, a little noise, cut off at the end.
			var sq := 1.0 if fmod(t * 110.0, 1.0) < 0.5 else -1.0
			var env := minf(1.0, t * 200.0) * minf(1.0, (0.22 - t) * 40.0)
			return env * 0.35 * (sq + 0.15 * sin(TAU * 1733.0 * t)))
	return _buzz_wav


static func _tone(seconds: float, f: Callable) -> AudioStreamWAV:
	var n := int(seconds * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var v := clampf(float(f.call(float(i) / RATE)), -1.0, 1.0)
		data.encode_s16(i * 2, int(v * 32000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = data
	return wav


static func build(w, root: Node3D, box: AABB) -> void:
	var plate: float = w._plate
	w._add_box(root, Vector3(box.size.x * 0.94, box.size.y * 0.8, box.size.z * 0.94), Vector3(0, box.size.y * 0.4, 0),
			w._mat(Color(0.45, 0.3, 0.2), 0.6))
	var top: StandardMaterial3D = w._mat(Color(0.95, 0.85, 0.5), 0.3)
	top.emission_enabled = true
	top.emission = Color(1.0, 0.85, 0.4)
	top.emission_energy_multiplier = 0.0
	var t: MeshInstance3D = w._add_box(root, Vector3(box.size.x * 0.7, plate * 0.4, box.size.z * 0.7),
			Vector3(0, box.size.y * 0.8 + plate * 0.2, 0), top)
	t.name = "Top"
	var voice := AudioStreamPlayer3D.new()
	voice.name = "Voice"
	voice.unit_size = 6.0
	voice.position.y = box.size.y * 0.5
	root.add_child(voice)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var t := node.get_node_or_null("Top") as MeshInstance3D
	if t == null:
		return
	w.set_glow(t, 3.0 if bool(d.get("lit", false)) else 0.0)
	var b := int(d.get("bounce", 0))
	t.position.y = (node.get_child(0) as Node3D).position.y * 2.0 + float(w._plate) * (0.2 + 0.25 * b)


static func readout(d: Dictionary) -> Array[String]:
	var out: Array[String] = ["powered: plays its note; kept powered: buzzes"]
	out.append("powered" if bool(d.get("lit", false)) else "quiet")
	return out
