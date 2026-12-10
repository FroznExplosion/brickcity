class_name MissionState
extends RefCounted
## One relic mission's state as plain dictionaries (Docs/HauntRun.md 12,
## Docs/Estate.md 4): the one format for a checkpoint, a late join and a save.
## The host owns it; it changes ONLY through HauntDirector.apply, one command
## at a time, so the same commands replayed on a client give the same state.
##
## Keys are strings everywhere (a peer id too): JSON and the wire keep them.
## Positions are [x, y, z] arrays, not Vector3, for the same reason.

## The six acts (HauntRun.md 1 and 10.1), then the end.
enum Act { APPROACH, ENTRY, EXPLORE, HOLDOUT, DESCENT, DEFENSE, WON }
## The director's three modes (HauntRun.md 3).
enum Mode { RUSH, EXPLORE, STAND, NONE }
## RUSH pacing (Left 4 Dead): BUILD_UP -> PEAK -> RELAX -> BUILD_UP.
enum Pace { BUILD_UP, PEAK, RELAX }

const ACT_NAMES := ["approach", "entry", "explore", "holdout", "descent", "defense", "won"]
const PACE_NAMES := ["build-up", "peak", "relax"]
## Seal pieces (HauntRun.md 10.3): library, nursery, attic in the first house.
const PIECES := ["p1", "p2", "p3"]
## Where a piece is: not found yet; lying in the world (a guard dropped it);
## carried by a player; set in the Seal's frame.
const HIDDEN := "hidden"
const DROPPED := "dropped"
const CARRIED := "carried"
const IN_FRAME := "frame"

const START_LIVES := 3
const SEAL_HEALTH := 2500.0


static func fresh(lives := START_LIVES) -> Dictionary:
	var pieces := {}
	for id in PIECES:
		pieces[id] = {"where": HIDDEN, "by": "", "at": [0.0, 0.0, 0.0]}
	return {
		"act": Act.APPROACH,
		"pace": Pace.BUILD_UP,
		"restless": false,
		"lives": lives,
		"checkpoint": "",
		"pieces": pieces,
		"seal": {
			"assembly": 0.0,      # 0..1 in the holdout
			"whole": false,
			"carrier": "",        # peer carrying the whole Seal ("" = none)
			"at": [0.0, 0.0, 0.0],  # where it stands when nobody carries it
			"on_portal": false,
			"charge": 0.0,        # 0..1 in the defense
			"health": SEAL_HEALTH,
			"max": SEAL_HEALTH,
		},
		"rooms": {},            # id -> HauntRoom.State as int
		"doors": {},            # id -> true when open
		"stand": {"kind": "", "round": -1, "phase": "", "lanes": []},
		# The difficulty tier (EstateDifficulty: 0 easy .. 3 extreme), HauntRun.md 13.1.
		"tier": 1,
		"towers": [],           # {id, kind, at, yaw, level}
		# Bricks, plasma and gold are each player's, in EstateWallets (the
		# flashback pools; Estate.md 8.2-8.3), not here. A checkpoint keeps a
		# copy of them in "extra" (HauntDirector.snapshot_extra).
		"players": {},          # player id -> {down: bool}
		"rebuild": {},          # rebuild spot id -> bricks placed
		"paid": false,          # mission_payout done
		"extra": {},
		"stats": {"deaths": 0, "wipes": 0, "seals_lost": 0},
	}


## A deep copy (a checkpoint, a late join's first state).
static func copy(s: Dictionary) -> Dictionary:
	return s.duplicate(true)


static func mode_of(act: int) -> Mode:
	match act:
		Act.APPROACH, Act.ENTRY, Act.DESCENT:
			return Mode.RUSH
		Act.EXPLORE:
			return Mode.EXPLORE
		Act.HOLDOUT, Act.DEFENSE:
			return Mode.STAND
	return Mode.NONE


static func act_name(act: int) -> String:
	return ACT_NAMES[clampi(act, 0, ACT_NAMES.size() - 1)]


static func vec(a: Variant) -> Vector3:
	if a is Vector3:
		return a
	var items: Array = a
	return Vector3(float(items[0]), float(items[1]), float(items[2]))


static func arr(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


## How many pieces are in `where`.
static func pieces_in(s: Dictionary, where: String) -> int:
	var n := 0
	for id in s.pieces:
		if s.pieces[id].where == where:
			n += 1
	return n


static func pieces_found(s: Dictionary) -> int:
	return PIECES.size() - pieces_in(s, HIDDEN)
