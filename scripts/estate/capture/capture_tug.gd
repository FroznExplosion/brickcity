class_name CaptureTug
extends RefCounted
## The bar a guardian spirit and the players' beams fight over (Docs/EstateCapture.md 2).
##
## Plain numbers, no nodes: the host steps it, and the same object is what a probe drives.
##
##   0 ............ START ..................... 1
##   broke free     grabbed here                captured
##
## Every beam that holds the guardian adds its pull (time-weighted, so a frame's worth of one
## beam in the inner zone with no counter is `dt`); the guardian pulls back with the fight it
## has left. So several players' beams add up, draining the guardian (the plasma, as always)
## takes its fight away, and pulling against its lunge (the beam's counter) doubles a beam.

enum Outcome { NONE, WON, LOST }

## Where the bar sits when a beam first takes hold.
const START := 0.3

## Bar per second for one beam unit (inner zone, no counter).
var rate_in := 0.12
## Bar per second the guardian takes back at full fight.
var rate_out := 0.16
## How much harder it pulls while surging.
var surge_mult := 2.5
## Countering the lunge: a beam that counters perfectly pulls (1 + this) times as hard.
var counter_bonus := 1.0

var bar := START
var _pull := 0.0


func reset() -> void:
	bar = START
	_pull = 0.0


## One beam's pull this frame: `step` is the frame's delta already scaled by the grip's zone
## (what [method VacuumBeam] hands [method BaseGhost.apply_pull]), `counter` 0..1.
func add_pull(step: float, counter: float) -> void:
	_pull += weight(step, counter)


## What one beam's `step` with `counter` adds to the pull (a sum of these is
## the same pull: a client sends its beam's pull summed, EstateNet.md 8.3).
func weight(step: float, counter: float) -> float:
	return maxf(step, 0.0) * (1.0 + clampf(counter, 0.0, 1.0) * counter_bonus)


## Forget the pull gathered since the last step.
func reset_pull() -> void:
	_pull = 0.0


## The pull gathered since the last step, without spending it.
func pending_pull() -> float:
	return _pull


## Spend the gathered pull against the guardian's `fight` (0..1) over `dt` seconds.
func step(dt: float, fight: float, surging: bool) -> Outcome:
	var out := rate_out * clampf(fight, 0.0, 1.0) * (surge_mult if surging else 1.0) * dt
	bar = clampf(bar + rate_in * _pull - out, 0.0, 1.0)
	_pull = 0.0
	if bar >= 1.0:
		return Outcome.WON
	if bar <= 0.0:
		return Outcome.LOST
	return Outcome.NONE
