## spawn_entry.gd — ONE enemy kind inside a wave, and everything authored about it.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## A [SpawnGroup] used to hold its mix as three parallel arrays (`kinds`, `kind_weights`,
## `kind_counts`) indexed against each other. That works while there are three things to say
## about a kind and stops working at four: every new per-kind option is a fourth array to keep
## the same length as the other three, and every one of them can fall out of step on its own.
##
## An entry is that row, made a thing. "Four melee, about that many, most of them possessing
## something" is one object, and the next option anybody wants is a key in [member params]
## rather than another array.
##
## ─── Amount, and "about that many" ───────────────────────────────────────────────────
##
## [member amount] is what the designer typed and [member jitter] is how much the night is
## allowed to disagree with it. Two numbers, no flag: `jitter = 0` IS exact, so there is no
## "is approximate" bool to fall out of sync with the values it guards — the same reason
## everything on a [SpawnGroup] is a range whose max may not exceed its min.
##
## An authored entry never rolls to nothing. "About one Hangman" means one or two, not a coin
## flip on whether the threat you placed turns up at all.
##
## ─── What params is for ──────────────────────────────────────────────────────────────
##
## Anything the HOST wants to say about this kind that this module must not understand — in this
## project, what fraction of them arrive possessing a prop. The menu renders whatever options the
## host declares ([member WaveConfigMenu.entry_options]) and writes them in here; the module
## carries them to the factory and never looks inside.
##
## Values must be JSON-safe (bool / int / float / String), because this rides in a level file
## that has to be readable by a different build — see [TDLevelIO].
class_name SpawnEntry
extends Resource

## The host's opaque enemy id, e.g. &"melee" or &"hangman".
@export var kind: StringName = &""

## Exactly how many of this kind. 0 means "no amount authored" — the group falls back to being a
## weighted mix and [member weight] decides the share instead.
@export var amount: int = 1

## How much the amount may wobble, as a fraction of it. 0 is exact; 0.25 on 8 is 6-10.
##
## This is the "about that many" toggle, stored as the thing it actually does rather than as a
## bool beside a second pair of numbers.
@export_range(0.0, 1.0, 0.05) var jitter: float = 0.0

## Share of the group's count when the group is a weighted mix rather than a roster. 0 mutes the
## kind without deleting it, so a designer can bring it back without retyping the mix.
@export var weight: float = 1.0

## Host options for this kind — see the note above. Opaque to the module.
@export var params: Dictionary = {}

## The default wobble a menu's "about" toggle turns on. A quarter is wide enough to read as
## imprecise and narrow enough that "about four" is never one.
const ABOUT_JITTER := 0.25


func is_exact() -> bool:
	return amount > 0


## Is this entry allowed to wobble? Purely a readout and a menu checkbox — nothing branches on it.
func is_about() -> bool:
	return jitter > 0.0 and amount > 0


## [min, max] bodies this entry can produce. Never below one for an entry that authored an
## amount: "about one Hangman" must not silently mean "sometimes no Hangman".
func amount_range() -> Vector2i:
	if amount <= 0:
		return Vector2i.ZERO
	if jitter <= 0.0:
		return Vector2i(amount, amount)
	var lo := maxi(int(floor(float(amount) * (1.0 - jitter))), 1)
	var hi := maxi(int(ceil(float(amount) * (1.0 + jitter))), lo)
	return Vector2i(lo, hi)


func roll_amount(rng: RandomNumberGenerator) -> int:
	var r := amount_range()
	if r.y <= r.x:
		return r.x
	return rng.randi_range(r.x, r.y)


func weight_value() -> float:
	return maxf(weight, 0.0)


## What the host said about this kind, or `fallback` when it never said anything.
func param(key: StringName, fallback: Variant = null) -> Variant:
	return params.get(String(key), fallback)


func param_float(key: StringName, fallback: float = 0.0) -> float:
	var v: Variant = param(key, fallback)
	return float(v) if (v is float or v is int or v is bool) else fallback


func param_bool(key: StringName, fallback: bool = false) -> bool:
	var v: Variant = param(key, fallback)
	return bool(v) if (v is bool or v is float or v is int) else fallback


## Setting a param to its declared default REMOVES it rather than storing it.
##
## A level file should record what the author changed, not the state of every option the build
## happened to offer — otherwise every default that is ever retuned is frozen into every map
## saved before the retune, and nobody can tell an authored 50% from a 50% nobody touched.
func set_param(key: StringName, value: Variant, default_value: Variant = null) -> void:
	if default_value != null and typeof(value) == typeof(default_value) and value == default_value:
		params.erase(String(key))
		return
	params[String(key)] = value


func amount_text() -> String:
	if amount <= 0:
		return "mix"
	if not is_about():
		return str(amount)
	var r := amount_range()
	return "~%d (%d-%d)" % [amount, r.x, r.y]


func text() -> String:
	return "%s x%s" % [kind, amount_text()]


# ------------------------------------------------------------------------- persistence

## Built-in types only — no StringName, no Vector2i. This has to survive being read back by a
## different build of the game, and by the level editor of a different game entirely.
func to_dict() -> Dictionary:
	var d := {"kind": String(kind), "amount": amount}
	# Written only when set, so an entry a designer never fiddled with stays a two-key dict and a
	# diff of two level files shows what actually changed.
	if jitter > 0.0:
		d["jitter"] = jitter
	if not is_equal_approx(weight, 1.0):
		d["weight"] = weight
	if not params.is_empty():
		d["params"] = params.duplicate(true)
	return d


static func from_dict(d: Dictionary) -> SpawnEntry:
	var e := SpawnEntry.new()
	e.kind = StringName(String(d.get("kind", "")))
	e.amount = int(d.get("amount", 0))
	e.jitter = clampf(float(d.get("jitter", 0.0)), 0.0, 1.0)
	e.weight = maxf(float(d.get("weight", 1.0)), 0.0)
	var p: Variant = d.get("params", {})
	e.params = (p as Dictionary).duplicate(true) if p is Dictionary else {}
	return e


static func make(p_kind: StringName, p_amount: int = 1, p_jitter: float = 0.0) -> SpawnEntry:
	var e := SpawnEntry.new()
	e.kind = p_kind
	e.amount = p_amount
	e.jitter = p_jitter
	return e


func duplicate_entry() -> SpawnEntry:
	return SpawnEntry.from_dict(to_dict())
