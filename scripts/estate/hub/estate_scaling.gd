class_name EstateScaling
extends RefCounted
## The one table of numbers by player count (Docs/EstateHub.md 6, Estate.md 4):
## ghost counts, wave size, tower caps, purse income, lives, the hub's events.
## Missions and the hub read it; nobody keeps their own copy.
##
##     EstateScaling.value("wave_size", players)
##
## Read from every pack's data/estate_scaling.json in order (ContentPacks.every),
## a later pack's key replacing the earlier one's, so a mod names only what it
## changes. A key no file names reads DEFAULTS. Players past 4 read 4, under 1
## read 1.

const REL := "data/estate_scaling.json"
const MAX_PLAYERS := 4

## The first guess (EstateHub.md 6), used for any key the files leave out.
const DEFAULTS := {
	"ghost_count": [1.0, 1.5, 2.0, 2.4],
	"ghost_health": [1.0, 1.15, 1.3, 1.45],
	"wave_size": [1.0, 1.6, 2.1, 2.6],
	"tower_cap_per_player": [8, 6, 5, 4],
	"purse_income": [1.0, 0.8, 0.7, 0.6],
	"lives": [3, 4, 5, 6],
	"revive_seconds": [0, 4, 4, 4],
	"hub_event_every": [90, 75, 60, 50],
	"events_on_return": [2, 2, 3, 3],
	"planks_in_pile": [4, 5, 6, 7],
}

static var _table := {}
static var _loaded := false
## Keys a file named that DEFAULTS does not know (a typo, or a number nobody
## reads yet): the probe reports them.
static var unknown_keys: PackedStringArray = []


static func value(key: String, players: int) -> float:
	_load()
	var col: Array = _table.get(key, DEFAULTS.get(key, []))
	if col.is_empty():
		push_warning("EstateScaling: no key '%s'" % key)
		return 0.0
	var i := clampi(players, 1, MAX_PLAYERS) - 1
	return float(col[mini(i, col.size() - 1)])


static func ivalue(key: String, players: int) -> int:
	return roundi(value(key, players))


## Read the files again (a mod switched on, a probe).
static func reload() -> void:
	_loaded = false
	_load()


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	_table = DEFAULTS.duplicate(true)
	unknown_keys = []
	for path in ContentPacks.every(REL):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not parsed is Dictionary:
			push_warning("EstateScaling: %s does not read" % path)
			continue
		var cols: Dictionary = parsed.get("players", {})
		for key in cols:
			if cols[key] is Array and not (cols[key] as Array).is_empty():
				_table[key] = cols[key]
				if not DEFAULTS.has(key) and not unknown_keys.has(key):
					unknown_keys.append(key)
