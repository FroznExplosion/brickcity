class_name EstateTrack
extends RefCounted
## Smooth motion from an unreliable stream (Docs/EstateNet.md 4): samples
## stamped on the sender's clock, drawn `DELAY` seconds in the past so there
## is nearly always a sample on each side to blend between. Late or repeated
## samples are dropped; a lost one is bridged by the next.
##
## The sender's clock and ours differ by a constant (plus the trip): `offset`
## is the smallest (our time - their stamp) seen, eased up slowly so a clock
## that drifts is followed.

## How far in the past remote things are drawn. Two to three samples at 20-30 Hz.
const DELAY := 0.1
## Past the newest sample, extrapolate at most this long, then hold.
const MAX_AHEAD := 0.25

var _samples: Array = []    # [stamp, pos: Vector3, yaw: float], oldest first
var _offset := INF
var _newest := -INF


func push(stamp: float, pos: Vector3, yaw: float, now: float) -> void:
	if stamp <= _newest:
		return
	_newest = stamp
	_offset = minf(_offset, now - stamp)
	_samples.append([stamp, pos, yaw])
	while _samples.size() > 12:
		_samples.pop_front()


func has_samples() -> bool:
	return not _samples.is_empty()


## [pos, yaw] to draw at local time `now`.
func at(now: float, delta: float = 0.0) -> Array:
	if _samples.is_empty():
		return [Vector3.ZERO, 0.0]
	_offset += delta * 0.01
	var t := now - _offset - DELAY
	var first: Array = _samples[0]
	if t <= float(first[0]):
		return [first[1], first[2]]
	for i in range(1, _samples.size()):
		var b: Array = _samples[i]
		if t <= float(b[0]):
			var a: Array = _samples[i - 1]
			var f := (t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 1e-4)
			return [(a[1] as Vector3).lerp(b[1], f), lerp_angle(float(a[2]), float(b[2]), f)]
	var last: Array = _samples[_samples.size() - 1]
	if _samples.size() >= 2:
		var prev: Array = _samples[_samples.size() - 2]
		var span := maxf(float(last[0]) - float(prev[0]), 1e-4)
		var ahead := minf(t - float(last[0]), MAX_AHEAD)
		var v := ((last[1] as Vector3) - (prev[1] as Vector3)) / span
		return [(last[1] as Vector3) + v * ahead, float(last[2])]
	return [last[1], last[2]]


## The newest sample, undelayed (where the sender last said it was).
func newest() -> Array:
	if _samples.is_empty():
		return [Vector3.ZERO, 0.0]
	var last: Array = _samples[_samples.size() - 1]
	return [last[1], last[2]]
