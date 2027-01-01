## The eye's way over a step. The body goes up a course of brick in one physics
## tick (Pawn._step_over) and is down off it in another: 0.42 m in a thirtieth
## of a second, and over a lone brick both inside a stride. The feet stay where
## they are; only the eye is late, by the steps it has still to make up.
##
## Steps alone (Pawn.stepped): a slope, a lift, a jump and a landing are as they
## were. Docs/TerrainGen2.md 32.3.
class_name StepEase
extends RefCounted

## How fast the eye makes a step up: higher is stiffer. At 10 a step is mostly
## made in a quarter second, and a brick crossed in an eighth lifts the eye
## about a third of its height.
const RATE := 10.0
## The further behind, the faster: on a staircase the eye keeps within reach of
## the body instead of falling further back at every step.
const HURRY_M := 0.6
const MOST_M := 0.7

## How far the eye is under where the body would put it (over it, going down).
var lag := 0.0
var _speed := 0.0
var _at := 0.0


func reset(stepped: float) -> void:
	lag = 0.0
	_speed = 0.0
	_at = stepped


## A frame on. `stepped`: the height gained by steps so far (Pawn.
## stepped_interpolated). Returns `lag`.
func step(stepped: float, delta: float) -> float:
	lag = clampf(lag + stepped - _at, -MOST_M, MOST_M)
	_at = stepped
	# A critically damped spring to nothing, solved for the frame: the same at
	# any frame rate, and it starts from rest, so there is no kick either.
	var w := RATE * (1.0 + absf(lag) / HURRY_M)
	var k := (_speed + w * lag) * delta
	var e := exp(-w * delta)
	_speed = (_speed - w * k) * e
	lag = (lag + k) * e
	return lag
