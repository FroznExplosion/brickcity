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


static func fresh(lives := START_LIVES, bricks := 0.0, plasma := 60.0) -> Dictionary:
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
		"towers": [],           # {id, kind, at, yaw, level}
		# Each player their own (Estate.md 8.3): this flashback's bricks and
		# plasma, gone at its end; gold is a score here, put in the chest at the
		# end (8.2). A player gets theirs when they join (HauntDirector.player_join).
		"start": {"bricks": bricks, "plasma": plasma},
		"purses": {},           # peer -> {bricks, plasma, gold}
		"chest": {},            # peer -> gold, filled when the mission is won
		"players": {},          # peer -> {down: bool}
		"rebuild": {},          # rebuild spot id -> bricks placed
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
	var arr: Array = a
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))


static func arr(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


## How many pieces are in `where`.
static func pieces_in(s: Dictionary, where: String) -> int:
	var n := 0
	for id in s.pieces:
		if s.pieces[id].where == where:
			n += 1
	return n


## A player's purse ({bricks, plasma, gold}); empty if they have not joined.
static func purse(s: Dictionary, peer: String) -> Dictionary:
	return s.purses.get(peer, {})


static func pieces_found(s: Dictionary) -> int:
	return PIECES.size() - pieces_in(s, HIDDEN)
