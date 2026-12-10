class_name MissionMusic
extends Node
## The mission's music and stingers (Docs/HauntRun.md 1, 10.8: "the gear change
## must be loud: lights, music and doors"). No audio files: synthesized at
## load like CombatFeedback's tones (CPU work on arrays this game builds, at
## load; nothing read back during play).
##
## A looping bed per mode, crossfaded when the act changes:
##   explore  a slow minor pad that swells and falls: calm, a little wrong
##   rush     a low pulse with a ticking hat; louder and faster at a PEAK
##   stand    a march: kick and snare on the beat over a bass ostinato
## and a stinger per act change: the door slamming, the house settling, the
## Seal assembling, the house waking, the portal, the win.
##
## Every machine plays it from the commands it applied (act, pace).

const RATE := 11025
const BED_DB := -14.0
const SILENT_DB := -60.0
const FADE := 1.6

var beds := {}             # &"explore" / &"rush" / &"stand" -> AudioStreamWAV
var stingers := {}         # act name -> AudioStreamWAV
var current := &""
var stingers_played := 0
var _players: Array[AudioStreamPlayer] = []
var _active := 0
var _sting: AudioStreamPlayer


func _ready() -> void:
	beds[&"explore"] = _explore_bed()
	beds[&"rush"] = _rush_bed()
	beds[&"stand"] = _stand_bed()
	stingers = {
		"entry": _hit([55.0, 58.3], 1.4, 2.5, 0.9, 0.6),        # the door slams
		"explore": _bell([659.3, 523.3, 440.0], 2.4),             # the house settles
		"holdout": _bell([440.0, 523.3, 659.3, 880.0], 1.6),      # the Seal assembles
		"descent": _hit([46.2, 49.0, 69.3], 2.2, 1.2, 0.8, 0.8),  # the house wakes
		"defense": _brass([220.0, 277.2, 329.6], 1.4),            # the portal
		"won": _bell([523.3, 659.3, 784.0, 1046.5], 2.8),         # it folds shut
	}
	for i in 2:
		var p := AudioStreamPlayer.new()
		p.volume_db = SILENT_DB
		add_child(p)
		_players.append(p)
	_sting = AudioStreamPlayer.new()
	_sting.volume_db = -6.0
	add_child(_sting)


## The act changed: its stinger, and its mode's bed.
func cue_act(act: int) -> void:
	var act_label := MissionState.act_name(act)
	if stingers.has(act_label):
		_sting.stream = stingers[act_label]
		_sting.play()
		stingers_played += 1
	match MissionState.mode_of(act):
		MissionState.Mode.RUSH:
			play_bed(&"rush")
		MissionState.Mode.EXPLORE:
			play_bed(&"explore")
		MissionState.Mode.STAND:
			play_bed(&"stand")
		_:
			play_bed(&"")


## RUSH pacing: a peak drives the pulse harder, a relax takes it down.
func cue_pace(pace: int) -> void:
	var p := _players[_active]
	if current != &"rush":
		return
	match pace:
		MissionState.Pace.PEAK:
			p.pitch_scale = 1.25
			_fade(p, BED_DB + 6.0)
		MissionState.Pace.RELAX:
			p.pitch_scale = 0.9
			_fade(p, BED_DB - 8.0)
		_:
			p.pitch_scale = 1.0
			_fade(p, BED_DB)


## Crossfade to bed `id` (&"" for silence).
func play_bed(id: StringName) -> void:
	if id == current:
		return
	current = id
	var old := _players[_active]
	_fade(old, SILENT_DB)
	if id == &"":
		return
	_active = 1 - _active
	var p := _players[_active]
	p.stream = beds[id]
	p.pitch_scale = 1.0
	p.volume_db = SILENT_DB
	p.play()
	_fade(p, BED_DB)


func _fade(p: AudioStreamPlayer, db: float) -> void:
	var tw := p.create_tween()
	tw.tween_property(p, "volume_db", db, FADE)


# --------------------------------------------------------------------------- synthesis

static func _wav(samples: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = samples.size()
	return w


## A minor pad (A, C, E, a fifth below), swelling twice in 8 s, a slow detune.
static func _explore_bed() -> AudioStreamWAV:
	var n := RATE * 8
	var out := PackedFloat32Array()
	out.resize(n)
	var notes := [110.0, 130.8, 164.8, 73.4]
	for i in n:
		var t := float(i) / RATE
		var swell := 0.55 + 0.45 * sin(TAU * t / 4.0 - PI * 0.5)
		var v := 0.0
		for k in notes.size():
			var f: float = notes[k] * (1.0 + 0.003 * sin(TAU * t * 0.25 + k))
			v += sin(TAU * f * t) + 0.3 * sin(TAU * f * 2.0 * t)
		out[i] = v / (notes.size() * 1.3) * swell * 0.5
	return _wav(out, true)


## A low pulse: a bass thump twice a second, a tritone under it, a hat ticking.
static func _rush_bed() -> AudioStreamWAV:
	var n := RATE * 4
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xB0
	for i in n:
		var t := float(i) / RATE
		var beat := fmod(t, 0.5)
		var thump := sin(TAU * (55.0 + 40.0 * exp(-beat * 30.0)) * beat) * exp(-beat * 7.0)
		var drone := 0.25 * sin(TAU * 77.8 * t) * (0.6 + 0.4 * sin(TAU * t * 0.5))
		var tick := fmod(t + 0.25, 0.25)
		var hat := rng.randf_range(-1.0, 1.0) * exp(-tick * 60.0) * 0.25
		out[i] = (thump * 0.8 + drone + hat) * 0.6
	return _wav(out, true)


## A march at 120: kick on 1 and 3, snare on 2 and 4, a bass ostinato.
static func _stand_bed() -> AudioStreamWAV:
	var n := RATE * 4
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5D
	var line := [82.4, 82.4, 98.0, 110.0, 82.4, 123.5, 110.0, 98.0]
	for i in n:
		var t := float(i) / RATE
		var b := int(t / 0.5)
		var in_beat := fmod(t, 0.5)
		var drum := 0.0
		if b % 2 == 0:
			drum = sin(TAU * (60.0 + 60.0 * exp(-in_beat * 40.0)) * in_beat) * exp(-in_beat * 10.0)
		else:
			drum = rng.randf_range(-1.0, 1.0) * exp(-in_beat * 18.0) * 0.6
		var f: float = line[b % line.size()]
		var bass := (1.0 if fmod(t * f, 1.0) < 0.5 else -1.0) * 0.15 * exp(-in_beat * 3.0)
		out[i] = (drum * 0.7 + bass) * 0.6
	return _wav(out, true)


## A struck chord falling away (bells: a partial at 2.76x).
static func _bell(freqs: Array, seconds: float) -> AudioStreamWAV:
	var n := int(RATE * seconds)
	var out := PackedFloat32Array()
	out.resize(n)
	var step := seconds / (freqs.size() + 1.0)
	for i in n:
		var t := float(i) / RATE
		var v := 0.0
		for k in freqs.size():
			var tk := t - k * step
			if tk < 0.0:
				continue
			var f: float = freqs[k]
			v += (sin(TAU * f * tk) + 0.4 * sin(TAU * f * 2.76 * tk)) * exp(-tk * 2.2)
		out[i] = v * 0.3
	return _wav(out, false)


## A low hit: a falling thud with noise (a door, the house).
static func _hit(freqs: Array, seconds: float, decay: float, gain: float, noise: float) -> AudioStreamWAV:
	var n := int(RATE * seconds)
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x41
	for i in n:
		var t := float(i) / RATE
		var v := 0.0
		for f in freqs:
			v += sin(TAU * float(f) * (1.0 + exp(-t * 8.0)) * t)
		v = v / freqs.size() * exp(-t * decay)
		v += rng.randf_range(-1.0, 1.0) * exp(-t * 14.0) * noise
		out[i] = v * gain
	return _wav(out, false)


## A square-ish triad, brassy, swelling in and out.
static func _brass(freqs: Array, seconds: float) -> AudioStreamWAV:
	var n := int(RATE * seconds)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		var env := minf(t * 6.0, 1.0) * exp(-maxf(t - 0.5, 0.0) * 2.5)
		var v := 0.0
		for f in freqs:
			for h in [1, 3, 5]:
				v += sin(TAU * float(f) * h * t) / h
		out[i] = v / freqs.size() * env * 0.35
	return _wav(out, false)
