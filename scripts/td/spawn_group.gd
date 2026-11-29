## spawn_group.gd — ONE WAVE: a batch of enemies out of one (or several) doorways.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## A round is a list of these. Splitting a round into groups rather than giving it one count
## and one door is what makes a wave a SHAPE instead of a number: eight down the north lane
## immediately, then twelve out of the east door ten seconds later while the player is still
## committed to the north. One group per door per beat.
##
## The menu calls a group a WAVE, because that is what it is from the player's side: the second
## thing that comes out of the north gate this round. The class keeps its name — every file in
## the module and every saved config already says `groups`, and renaming a key in a shipped save
## format buys a migration and nothing else.
##
## ─── What comes out: entries ─────────────────────────────────────────────────────────
##
## [member entries] is the mix, one [SpawnEntry] per enemy kind, and each entry carries
## everything authored about that kind: how many, whether "how many" is approximate, its share
## if the group is a proportional mix, and whatever per-kind options the HOST declared (in this
## project, what fraction arrive possessing a prop).
##
## It replaced three parallel arrays — `kinds`, `kind_weights`, `kind_counts` — indexed against
## each other. Those still work, as projections onto the entries (see below), because a saved
## config and several tests speak them. Nothing new should.
##
## **Exact or proportional is not a flag.** An entry with `amount > 0` is exact; a group holding
## any exact entry IS a roster and releases precisely what it lists. All amounts zero and the
## group is a proportional mix of [member count] bodies, shared out by weight. One number
## decides, so there is no mode to fall out of sync with the values it guards.
##
## ─── Fixed or random, per field ──────────────────────────────────────────────────────
##
## Every other quantity here is a RANGE, and a range whose max is not above its min is a fixed
## number. Same mechanism, same reason: no "is random" flag, and no second code path where a
## fixed wave behaves differently from a random one. `count = (12, 12)` is exactly twelve;
## `count = (8, 14)` is somewhere in between, rolled once when the group starts. On an entry the
## equivalent is [member SpawnEntry.jitter] — "about four".
##
## Rolls take a caller-supplied [RandomNumberGenerator], never global `randf()`, so a seeded
## night reproduces to the enemy — the same rule [GhostPropPool] and [TDSpawner] follow.
##
## ─── When it comes out: the trigger ──────────────────────────────────────────────────
##
## [member trigger] is the other half of a wave being a beat rather than a number. A group can
## start a fixed number of seconds into the round, or when the wave before it at the SAME
## DOORWAY has finished releasing, or when that wave is dead. The last two are the ones a fixed
## delay cannot express, because how long a wave takes to die is not knowable when it is authored.
##
## ─── Why the enemy mix is StringNames ────────────────────────────────────────────────
##
## [member SpawnEntry.kind] is an opaque id and the module never looks inside it. The host
## project decides that `&"melee"` means a possessed crate that closes on you; this file only
## knows how to count them. Naming a real enemy type here would drag the whole ghost roster into
## a module whose only project dependency is [LaneGraph].
class_name SpawnGroup
extends Resource

## Where a group comes from.
##
## DOOR is the ordinary case: a route was authored, this is one end of it. PERIMETER is the
## other kind of wave entirely — bodies appear on a ring around what they are attacking, from
## any angle, and find their own way in. It exists because a defense built around known routes
## has to have an answer to "what if they do not use them", and because a spawn source that is
## not a lane node cannot be expressed as a door id however clever the id is.
enum Source { DOOR, PERIMETER }

## What starts this wave.
##
## ROUND_START is the original behaviour and stays value 0, so every group ever saved — and every
## line of code that only ever set `delay` — means exactly what it always did.
##
## The two AFTER_ triggers are relative to the previous wave AT THE SAME DOORWAY, which is the
## chain the designer is actually building: "then twelve more once that lot is inside" is a
## sentence about the north gate, not about the round. A group naming several doorways waits for
## the previous wave in every one of them, and launches once — see [TDWaveDirector].
enum Trigger {
	ROUND_START,             ## [member delay] seconds after the round begins. 0 = immediately.
	AFTER_PREVIOUS,          ## [member delay] seconds after the previous wave here stopped releasing.
	AFTER_PREVIOUS_CLEARED,  ## …after the previous wave here is also DEAD.
}

@export var source: Source = Source.DOOR

## Lane node id of the doorway this group comes out of. EMPTY = any doorway, picked per spawn.
## Ignored by PERIMETER, and ignored entirely when [member doors] is non-empty.
##
## Note what "any door" IS and is not: it is ONE stream that rolls a fresh doorway per body, so
## twelve bodies trickle out of random entrances. It is not twelve out of each. For that, name
## the doors — see [member doors].
@export var door_id: StringName = &""

## Several doorways at once. Non-empty overrides [member door_id] entirely.
##
## The group's whole shape — count, cadence, delay, scatter, mix — is released out of EVERY id
## listed, so [member count] is PER DOOR and a round's total is that times the number of doors.
## That is the reading a defender actually wants: a group is one stream, and naming three doors
## makes three of that stream. The alternative (a total, divided) means adding a door quietly
## thins every lane, which is the opposite of what "also send them down the east corridor"
## should do.
##
## Fanned out at launch by [TDWaveDirector], one [TDSpawner] per door, so nothing downstream
## needs to learn that a group can have more than one entrance.
@export var doors: PackedStringArray = PackedStringArray()

@export_group("Perimeter")
## Metres from the centre. A range like everything else, so a ring can be a hard line or a band.
@export var radius: Vector2 = Vector2(26.0, 30.0)
## Degrees of the ring to use, as [from, to]. The default is the whole circle — which is the
## 360° case the mode exists for. Narrow it for a wave that comes over one wall.
@export var arc: Vector2 = Vector2(0.0, 360.0)

@export_group("Amount")
## How many bodies, when this group is a PROPORTIONAL mix. Ignored by a roster — an entry that
## says "three melee" means three, and rolling 5-9 of an authored four would make the amounts
## meaningless. `y <= x` means exactly `x`.
@export var count: Vector2i = Vector2i(10, 10)
## Seconds between releases. Rolled PER SPAWN rather than once for the group, so a random
## interval reads as an uneven trickle instead of a fast group and a slow group.
@export var interval: Vector2 = Vector2(0.55, 0.55)
## What starts this wave — see [enum Trigger].
@export var trigger: Trigger = Trigger.ROUND_START
## Seconds, measured from whatever [member trigger] says to measure from. What lets one round be
## several beats instead of everything at once.
@export var delay: float = 0.0
## Metres of scatter around the doorway, so a burst does not stack on one point.
@export var spread: float = 1.0

@export_group("Mix")
## The mix, one entry per enemy kind. See the class notes: any entry with an amount makes the
## whole group an exact roster.
@export var entries: Array[SpawnEntry] = []
## Chance per body of being an "elite" — whatever the host makes of that. 0 = never.
@export_range(0.0, 1.0, 0.05) var elite_chance: float = 0.0


# ------------------------------------------------------------------------------- entries

func entry_count() -> int:
	return entries.size()


func entry_at(i: int) -> SpawnEntry:
	return entries[i] if i >= 0 and i < entries.size() else null


func find_entry(k: StringName) -> int:
	for i in entries.size():
		if entries[i] != null and entries[i].kind == k:
			return i
	return -1


func has_kind(k: StringName) -> bool:
	return find_entry(k) >= 0


## Add `k` to the mix, or hand back the entry that is already there.
##
## Adding twice is the same act as adding once — a menu that lists a kind in two dropdowns, or a
## designer who forgot, must not produce two rows for one enemy that then disagree about how many.
func add_kind(k: StringName, p_amount: int = 1) -> SpawnEntry:
	var at := find_entry(k)
	if at >= 0:
		return entries[at]
	var e := SpawnEntry.make(k, p_amount)
	entries.append(e)
	return e


func remove_kind(k: StringName) -> bool:
	var at := find_entry(k)
	if at < 0:
		return false
	entries.remove_at(at)
	return true


## Kinds actually released, i.e. entries a roll can produce. An exact roster's zero-amount
## entries are muted, as are zero-weight entries in a proportional mix.
func live_kinds() -> Array[StringName]:
	var out: Array[StringName] = []
	var exact := uses_exact_counts()
	for e in entries:
		if e == null or e.kind == &"":
			continue
		if (e.amount > 0) if exact else (e.weight_value() > 0.0):
			out.append(e.kind)
	return out


# ------------------------------------------------------- legacy parallel-array projections
#
# `kinds` / `kind_weights` / `kind_counts` were the mix before entries existed. They are kept as
# VIEWS onto the entries so saved configs, the host bed and the existing suite keep working —
# there is one copy of the data, so the views cannot drift from it.
#
# ⚠ Reading one hands back a FRESH array. `group.kinds.append(x)` therefore appends to a
# temporary and does nothing; use `add_kind()`. Assigning works and is what everything did.

var kinds: Array[StringName]:
	get:
		var out: Array[StringName] = []
		for e in entries:
			if e != null:
				out.append(e.kind)
		return out
	set(value):
		# Entries for kinds that survive are KEPT, so re-stating the mix does not wipe the amounts
		# and options already authored against it — which is exactly what a menu rebuild does.
		var kept: Array[SpawnEntry] = []
		for k in value:
			var at := find_entry(k)
			# Amount 0: naming kinds and nothing else is a proportional mix, which is what this
			# assignment has always meant.
			kept.append(entries[at] if at >= 0 else SpawnEntry.make(k, 0))
		entries = kept

var kind_weights: PackedFloat32Array:
	get:
		var out := PackedFloat32Array()
		for e in entries:
			out.push_back(e.weight_value() if e != null else 0.0)
		return out
	set(value):
		for i in entries.size():
			if entries[i] != null:
				# Past the end of the array is weight 1, not weight 0 — a designer can list three
				# kinds and never touch the weights.
				entries[i].weight = maxf(value[i], 0.0) if i < value.size() else 1.0

var kind_counts: PackedInt32Array:
	get:
		var out := PackedInt32Array()
		for e in entries:
			out.push_back(maxi(e.amount, 0) if e != null else 0)
		return out
	set(value):
		for i in entries.size():
			if entries[i] != null:
				entries[i].amount = maxi(value[i], 0) if i < value.size() else 0


# --------------------------------------------------------------------------------- rolls

## How many bodies this group will release, out of ONE doorway. Rolled once, when the group
## starts.
##
## An exact roster answers with its own total: asking for three melee and a Hangman and then
## releasing a rolled 8-14 of them would make the amounts meaningless.
func roll_count(rng: RandomNumberGenerator) -> int:
	if uses_exact_counts():
		var n := 0
		for e in entries:
			if e != null and e.amount > 0:
				n += e.roll_amount(rng)
		return n
	return _roll_int(count, rng)


## Is this group an exact roster rather than a proportional mix?
func uses_exact_counts() -> bool:
	for e in entries:
		if e != null and e.amount > 0:
			return true
	return false


## The roster's nominal total — what the designer typed, ignoring any "about that many".
func exact_total() -> int:
	var n := 0
	for e in entries:
		if e != null:
			n += maxi(e.amount, 0)
	return n


## [min, max] a roster can roll to, once every entry's wobble is taken into account.
func exact_range() -> Vector2i:
	var lo := 0
	var hi := 0
	for e in entries:
		if e == null or e.amount <= 0:
			continue
		var r := e.amount_range()
		lo += r.x
		hi += r.y
	return Vector2i(lo, hi)


func count_of(i: int) -> int:
	var e := entry_at(i)
	return maxi(e.amount, 0) if e != null else 0


func set_count(i: int, n: int) -> void:
	var e := entry_at(i)
	if e != null:
		e.amount = maxi(n, 0)


## The ordered list of entries this group will release, one per body.
##
## Exact mode SHUFFLES rather than releasing all the melee and then the Hangman: a roster that
## always arrives in declaration order turns "one Hangman in this group" into "the Hangman is
## always last", which is a pattern the player learns instead of a threat they have to watch for.
##
## Proportional mode rolls per body, which is the same thing with the composition left to chance
## instead of stated.
##
## ⚠ In exact mode the returned size is the roster's OWN rolled total and `total` is ignored —
## the caller must take its count from the list it gets back, or a wave with "about four" in it
## releases a different number of bodies than it built kinds for.
func build_entry_roster(rng: RandomNumberGenerator, total: int) -> Array[SpawnEntry]:
	var out: Array[SpawnEntry] = []
	if uses_exact_counts():
		for e in entries:
			if e == null or e.amount <= 0:
				continue
			for _n in e.roll_amount(rng):
				out.append(e)
		# Fisher-Yates through the caller's generator, so a seeded night still reproduces.
		for i in range(out.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var tmp := out[i]
			out[i] = out[j]
			out[j] = tmp
		return out
	for _i in maxi(total, 0):
		var e := roll_entry(rng)
		if e != null:
			out.append(e)
		else:
			out.append(SpawnEntry.make(&"", 0))     # a group with no mix at all
	return out


## The same list as kinds only. What a host that does not care about per-kind options asks for.
func build_roster(rng: RandomNumberGenerator, total: int) -> Array[StringName]:
	var out: Array[StringName] = []
	for e in build_entry_roster(rng, total):
		out.append(e.kind if e != null else &"")
	return out


## Gap before the next release. Rolled per spawn — see [member interval].
func roll_interval(rng: RandomNumberGenerator) -> float:
	return maxf(_roll_float(interval, rng), 0.02)


## One entry out of the proportional mix, or null when this group has nothing to pick from.
##
## ⚠ In a ROSTER, only entries with an amount can come out. A kind sitting at amount 0 was
## deliberately turned off, and a stray roll producing one — from a fallback path, or from a host
## asking this directly — is exactly the bug an exact roster exists to prevent: the designer said
## eight exploders and something else turned up.
func roll_entry(rng: RandomNumberGenerator) -> SpawnEntry:
	var pool := _rollable()
	if pool.is_empty():
		return null
	var total := 0.0
	for e in pool:
		total += e.weight_value()
	if total <= 0.0:
		return pool[rng.randi_range(0, pool.size() - 1)]
	var pick := rng.randf() * total
	for e in pool:
		pick -= e.weight_value()
		if pick <= 0.0:
			return e
	return pool[pool.size() - 1]


## The entries a roll may produce: everything in a proportional mix, only the amounts in a roster.
func _rollable() -> Array[SpawnEntry]:
	var exact := uses_exact_counts()
	var out: Array[SpawnEntry] = []
	for e in entries:
		if e != null and (e.amount > 0 or not exact):
			out.append(e)
	return out


## One enemy id out of the proportional mix, or &"" when this group does not care.
func roll_kind(rng: RandomNumberGenerator) -> StringName:
	var e := roll_entry(rng)
	return e.kind if e != null else &""


## Weight of entry `i`, defaulting to 1 for entries that do not exist. Lets a designer add a kind
## without having to remember to extend a parallel array.
func weight_of(i: int) -> float:
	if i < 0 or i >= entries.size():
		return 0.0
	var e := entries[i]
	return e.weight_value() if e != null else 0.0


func set_weight(i: int, w: float) -> void:
	var e := entry_at(i)
	if e != null:
		e.weight = maxf(w, 0.0)


func roll_elite(rng: RandomNumberGenerator) -> bool:
	return elite_chance > 0.0 and rng.randf() < elite_chance


func is_perimeter() -> bool:
	return source == Source.PERIMETER


# --------------------------------------------------------------------------------- doors

## Every doorway this group releases from, as ids. The ONE call the rest of the module asks —
## a single door, a named set and "any door" all come back through it, so nothing downstream
## has to branch on which of the three a designer picked.
##
## Perimeter groups have no doors at all and return empty.
func door_list() -> PackedStringArray:
	if is_perimeter():
		return PackedStringArray()
	if not doors.is_empty():
		return doors
	return PackedStringArray([String(door_id)])


func is_multi_door() -> bool:
	return not is_perimeter() and doors.size() > 1


## Does this group release from `id`? What the Door tab asks to build its transpose.
func uses_door(id: StringName) -> bool:
	if is_perimeter():
		return false
	if doors.is_empty():
		return door_id == id
	return doors.has(String(id))


## Do these two groups feed any of the same doorways? What makes one the PREVIOUS WAVE of the
## other — a chain is per gate, so two groups that never share an entrance never wait for each
## other however they are ordered in the round.
##
## Two perimeter groups share a "doorway" in the sense that matters: the ring is one source, so
## "after the previous wave" on an outbreak group means the outbreak before it.
func shares_stream_with(other: SpawnGroup) -> bool:
	if other == null:
		return false
	if is_perimeter() or other.is_perimeter():
		return is_perimeter() and other.is_perimeter()
	for id in door_list():
		if other.uses_door(StringName(id)):
			return true
	return false


## Replace the door set. An empty or single-entry list collapses back onto [member door_id],
## so a group that was multi-door and is not any more leaves no stale array behind to
## contradict the field the rest of the module reads.
func set_door_list(ids: PackedStringArray) -> void:
	if ids.size() > 1:
		doors = ids
		door_id = StringName(ids[0])
		return
	doors = PackedStringArray()
	door_id = StringName(ids[0]) if ids.size() == 1 else &""


func toggle_door(id: StringName, on: bool) -> void:
	var cur := PackedStringArray()
	if not doors.is_empty():
		cur = doors.duplicate()
	elif door_id != &"":
		cur.push_back(String(door_id))
	var s := String(id)
	var at := cur.find(s)
	if on and at < 0:
		cur.push_back(s)
	elif not on and at >= 0:
		cur.remove_at(at)
	set_door_list(cur)


## A point on the ring around `center`, in world space.
##
## Y is taken from the centre rather than rolled: the ring is a place on the FLOOR to walk in
## from, and a body spawned at an angle's worth of height would drop through the level or hang
## over it. Anything that genuinely arrives through a ceiling is placing itself.
func roll_perimeter_point(rng: RandomNumberGenerator, center: Vector3) -> Vector3:
	var a: float = deg_to_rad(_roll_float(arc, rng))
	var r: float = maxf(_roll_float(radius, rng), 0.1)
	return center + Vector3(cos(a) * r, 0.0, sin(a) * r)


# ------------------------------------------------------------------------------- readouts

func source_text() -> String:
	if is_perimeter():
		var sweep: float = absf(arc.y - arc.x)
		return "perimeter %.0fm%s" % [radius.x, "" if sweep >= 359.0 else " (%.0f°)" % sweep]
	if doors.size() > 1:
		return "%d doors" % doors.size()
	return "any door" if door_id == &"" else String(door_id)


## How many streams this group runs. Multiplies its count into the round's total, which is the
## number a designer is actually budgeting against.
func stream_count() -> int:
	return maxi(doors.size(), 1)


## Is this group a fixed number, or a range? Only used for readouts — nothing branches on it.
func is_fixed_count() -> bool:
	if uses_exact_counts():
		var r := exact_range()
		return r.y <= r.x
	return count.y <= count.x


## [min, max] bodies out of ONE doorway.
func count_range() -> Vector2i:
	if uses_exact_counts():
		return exact_range()
	return Vector2i(maxi(count.x, 0), maxi(count.y, count.x))


func count_text() -> String:
	var r := count_range()
	return str(r.x) if r.y <= r.x else "%d-%d" % [r.x, r.y]


## "3 melee, ~1 hangman" — what an exact roster actually contains, for a readout.
func roster_text() -> String:
	if not uses_exact_counts():
		return ""
	var parts: PackedStringArray = PackedStringArray()
	for e in entries:
		if e != null and e.amount > 0:
			parts.push_back("%s%d %s" % ["~" if e.is_about() else "", e.amount, e.kind])
	return ", ".join(parts)


## When this wave starts, in words. The menu shows it and so does a host HUD, so the two cannot
## describe the same trigger differently.
func trigger_text() -> String:
	match trigger:
		Trigger.AFTER_PREVIOUS:
			return ("straight after the previous wave" if delay <= 0.0
				else "%.1fs after the previous wave" % delay)
		Trigger.AFTER_PREVIOUS_CLEARED:
			return ("when the previous wave is cleared" if delay <= 0.0
				else "%.1fs after the previous wave is cleared" % delay)
		_:
			return "at round start" if delay <= 0.0 else "%.1fs into the round" % delay


## Does this wave wait on the one before it at the same gate, rather than on the clock?
func waits_for_previous() -> bool:
	return trigger != Trigger.ROUND_START


static func _roll_int(r: Vector2i, rng: RandomNumberGenerator) -> int:
	if r.y <= r.x:
		return maxi(r.x, 0)
	return rng.randi_range(maxi(r.x, 0), r.y)


static func _roll_float(r: Vector2, rng: RandomNumberGenerator) -> float:
	if r.y <= r.x:
		return r.x
	return rng.randf_range(r.x, r.y)


# ------------------------------------------------------------------------- persistence

## Plain dictionary of built-in types only — no Vector2, no StringName, no resource paths.
##
## This is what the config menu writes into a level file, and it has to survive being read back
## by a different build of the game (and carried untouched through a level editor that has never
## heard of waves), so it stays engine-portable JSON rather than a `.tres` full of serialised
## Godot types. Same choice `SwarmAuthor` made for its authoring file. See [TDLevelIO].
##
## Written as `entries`. Files from before entries existed carry `kinds`/`weights`/`counts` and
## are read back through the same projections the class exposes — see [method from_dict].
func to_dict() -> Dictionary:
	var es: Array = []
	for e in entries:
		if e != null:
			es.append(e.to_dict())
	var ds: Array = []
	for id in doors:
		ds.append(String(id))
	return {
		"source": int(source),
		"door": String(door_id),
		"doors": ds,
		"radius": [radius.x, radius.y],
		"arc": [arc.x, arc.y],
		"count": [count.x, count.y],
		"interval": [interval.x, interval.y],
		"trigger": int(trigger),
		"delay": delay,
		"spread": spread,
		"entries": es,
		"elite": elite_chance,
	}


static func from_dict(d: Dictionary) -> SpawnGroup:
	var g := SpawnGroup.new()
	g.source = int(d.get("source", Source.DOOR)) as Source
	g.door_id = StringName(String(d.get("door", "")))
	# Absent in files written before multi-door existed, which is exactly what should happen:
	# an empty list falls back on `door_id` and an old config keeps releasing what it always did.
	var ds: Array = d.get("doors", [])
	var dp := PackedStringArray()
	for id in ds:
		dp.push_back(String(id))
	g.doors = dp
	var rad: Array = d.get("radius", [26.0, 30.0])
	if rad.size() >= 2:
		g.radius = Vector2(float(rad[0]), float(rad[1]))
	var ar: Array = d.get("arc", [0.0, 360.0])
	if ar.size() >= 2:
		g.arc = Vector2(float(ar[0]), float(ar[1]))
	var c: Array = d.get("count", [10, 10])
	if c.size() >= 2:
		g.count = Vector2i(int(c[0]), int(c[1]))
	var iv: Array = d.get("interval", [0.55, 0.55])
	if iv.size() >= 2:
		g.interval = Vector2(float(iv[0]), float(iv[1]))
	# Absent = ROUND_START, which is what every file written before triggers existed meant: a
	# delay measured from the top of the round.
	g.trigger = int(d.get("trigger", Trigger.ROUND_START)) as Trigger
	g.delay = float(d.get("delay", 0.0))
	g.spread = float(d.get("spread", 1.0))
	g.entries = _entries_from(d)
	g.elite_chance = float(d.get("elite", 0.0))
	return g


## The mix, from either shape of file.
##
## A pre-entries config holds three parallel arrays; reading them through the same rules the
## projections use means an old save and a new one produce the same group, with no second code
## path that could disagree about what "weight past the end of the array" means.
static func _entries_from(d: Dictionary) -> Array[SpawnEntry]:
	var out: Array[SpawnEntry] = []
	var raw: Array = d.get("entries", [])
	if not raw.is_empty():
		for ed in raw:
			if ed is Dictionary:
				out.append(SpawnEntry.from_dict(ed))
		return out
	var kinds_in: Array = d.get("kinds", [])
	var w: Array = d.get("weights", [])
	# `cs`, not `c`: the count RANGE already took that name above, and the two are different
	# things — one is how many bodies, the other is how many of each kind.
	var cs: Array = d.get("counts", [])
	for i in kinds_in.size():
		var e := SpawnEntry.make(StringName(String(kinds_in[i])), 0)
		e.weight = maxf(float(w[i]), 0.0) if i < w.size() else 1.0
		e.amount = maxi(int(cs[i]), 0) if i < cs.size() else 0
		out.append(e)
	return out


func duplicate_group() -> SpawnGroup:
	return SpawnGroup.from_dict(to_dict())
