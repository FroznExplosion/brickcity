class_name EstateDifficulty
extends RefCounted
## The difficulty tiers (Docs/HauntRun.md 13.1) and what the spawn director
## buys with (13.3, 13.5): one column per tier, ghost costs and door sizes,
## wave templates, modifiers. Read like EstateScaling: every pack's
## data/estate_difficulty.json in order (ContentPacks.every), a later pack's
## key replacing the earlier one's, so a mod names only what it changes; a
## key no file names reads DEFAULTS.
##
##     EstateDifficulty.value("budget", EstateDifficulty.HARD)
##
## Tier and player count multiply: a hard mission for three reads this table
## at HARD and EstateScaling at 3.

enum { EASY, MEDIUM, HARD, EXTREME }
const NAMES := ["easy", "medium", "hard", "extreme"]
const REL := "data/estate_difficulty.json"

## Door sizes, smallest first: a door spawns what is its size or smaller.
const SIZES := ["S", "M", "L", "BOSS"]

const DEFAULTS := {
	"budget": [0.7, 1.0, 1.4, 1.8],
	"heavy_share": [0.1, 0.2, 0.35, 0.45],
	"heavy_from_round": [2, 1, 0, 0],
	"elite": [0.5, 1.0, 1.5, 2.0],
	"ghost_health": [0.85, 1.0, 1.15, 1.3],
	"ghost_speed": [0.85, 1.0, 1.15, 1.3],
	"lives_add": [1, 0, 0, -1],
	"walls_share": [0.0, 0.1, 0.15, 0.2],
	"walls_from_round": [99, 2, 1, 0],
	"overlap": [0.0, 0.4, 0.7, 1.0],
	"modifiers": [0, 0, 1, 2],
	"tower_possess": [0.0, 0.0, 0.15, 0.25],
	"emergency_free": [1, 1, 1, 1],
	"emergency_buy": [1, 1, 1, 0],
	"early_share": [0.25, 0.25, 0.25, 0.25],
	"live_cap": [40, 55, 70, 90],
}
const DEFAULT_COSTS := {"light": 1, "spirit": 1, "medium": 2, "thrower": 3, "exploder": 3,
		"barrel": 3, "heavy": 5, "special": 8, "boss": 0}
const DEFAULT_SIZES := {"light": "S", "spirit": "S", "medium": "M", "thrower": "M",
		"exploder": "M", "barrel": "M", "special": "M", "heavy": "L", "boss": "BOSS"}

static var _tiers := {}
static var _costs := {}
static var _sizes := {}
static var _templates := {}
static var _modifiers := {}
static var _loaded := false
## Keys a file named that DEFAULTS does not know: the probe reports them.
static var unknown_keys: PackedStringArray = []


static func value(key: String, tier: int) -> float:
	_load()
	var col: Array = _tiers.get(key, DEFAULTS.get(key, []))
	if col.is_empty():
		push_warning("EstateDifficulty: no key '%s'" % key)
		return 0.0
	return float(col[clampi(tier, 0, col.size() - 1)])


static func ivalue(key: String, tier: int) -> int:
	return roundi(value(key, tier))


static func tier_name(tier: int) -> String:
	return NAMES[clampi(tier, 0, NAMES.size() - 1)]


## A tier from a name or a number ("hard", "2"); MEDIUM if it reads as neither.
static func parse(text: String) -> int:
	var t := text.strip_edges().to_lower()
	if t in NAMES:
		return NAMES.find(t)
	if t.is_valid_int():
		return clampi(int(t), EASY, EXTREME)
	return MEDIUM


## What one ghost of `kind` costs the budget (13.3). An unknown kind costs 1.
static func cost(kind: String) -> float:
	_load()
	return float(_costs.get(kind, 1))


## The smallest door `kind` fits through: "S", "M", "L" or "BOSS".
static func size_of(kind: String) -> String:
	_load()
	return String(_sizes.get(kind, "S"))


## True if `kind` comes through a door of `door_size`.
static func fits(kind: String, door_size: String) -> bool:
	return SIZES.find(size_of(kind)) <= maxi(SIZES.find(door_size), 0)


## One line on what a tier changes, from the table (the hub's tier list):
## "ghosts x1.4, heavies from round 1, specials x1.5, 1 modifier, walls from round 2".
static func summary(tier: int) -> String:
	var parts: Array = ["ghosts x%.1f" % value("budget", tier)]
	var la := ivalue("lives_add", tier)
	if la != 0:
		parts.append("%+d life" % la)
	parts.append("heavies from round %d" % (ivalue("heavy_from_round", tier) + 1))
	parts.append("tougher x%.2f" % value("ghost_health", tier))
	var wr := ivalue("walls_from_round", tier)
	parts.append("no spirits through walls" if wr > 8 else "walls from round %d" % (wr + 1))
	var m := ivalue("modifiers", tier)
	if m > 0:
		parts.append("%d modifier%s" % [m, "" if m == 1 else "s"])
	if tier >= EXTREME:
		parts.append("always Over Budget")
	if value("tower_possess", tier) > 0.0:
		parts.append("specials take towers")
	if ivalue("emergency_buy", tier) <= 0:
		parts.append("no emergency builds to buy")
	return ", ".join(parts)


## The four tiers as a list, `current` marked (the hub at a relic).
static func list_text(current: int) -> String:
	var lines: Array = []
	for t in NAMES.size():
		lines.append("%s %-8s %s" % [">" if t == current else " ", NAMES[t].to_upper(), summary(t)])
	return "\n".join(lines)


static func kinds() -> Array:
	_load()
	return _costs.keys()


## {id: {weight, from_round, kinds: {kind: weight}}}
static func templates() -> Dictionary:
	_load()
	return _templates


## {id: {name, budget, heavy_share, walls_share, focus_doors, only, object_health}}
static func modifiers() -> Dictionary:
	_load()
	return _modifiers


static func modifier_name(id: String) -> String:
	return String(modifiers().get(id, {}).get("name", id))


static func reload() -> void:
	_loaded = false
	_load()


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	_tiers = DEFAULTS.duplicate(true)
	_costs = DEFAULT_COSTS.duplicate()
	_sizes = DEFAULT_SIZES.duplicate()
	_templates = {}
	_modifiers = {}
	unknown_keys = []
	for path in ContentPacks.every(REL):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not parsed is Dictionary:
			push_warning("EstateDifficulty: %s does not read" % path)
			continue
		var cols: Dictionary = parsed.get("tiers", {})
		for key in cols:
			if cols[key] is Array and not (cols[key] as Array).is_empty():
				_tiers[key] = cols[key]
				if not DEFAULTS.has(key) and not unknown_keys.has(key):
					unknown_keys.append(key)
		for k in parsed.get("costs", {}):
			_costs[k] = float(parsed.costs[k])
		for k in parsed.get("sizes", {}):
			_sizes[k] = String(parsed.sizes[k])
		for k in parsed.get("templates", {}):
			_templates[k] = parsed.templates[k]
		for k in parsed.get("modifiers", {}):
			_modifiers[k] = parsed.modifiers[k]
	if _templates.is_empty():
		_templates = {"mixed": {"weight": 1, "kinds": {"light": 3, "medium": 2, "thrower": 1}}}
