## wave_spec.gd — one round: a build phase, then some [SpawnGroup]s.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## A round is deliberately thin. It owns the pause in front of it and the list of groups that
## make it up, and nothing else — no difficulty curve, no scaling multiplier, no "wave 7 is
## wave 3 but harder". Rounds are DATA the player edits in the config menu, so a curve baked
## into code here would be a rule the menu could not show and the designer could not change.
## Scaling, if it is wanted, is a generator that writes these.
class_name WaveSpec
extends Resource

@export var label: String = "Round"
## Seconds of build phase in front of this round. 0 means the round waits for an explicit
## start instead of a timer — which is the right default for the first round of a level, where
## the player is still deciding where the walls go.
@export var build_seconds: float = 0.0
@export var groups: Array[SpawnGroup] = []


## Total bodies this round can release, as [min, max]. Purely a readout — the HUD and the
## config menu show it so a designer can see what they just built without running it.
## Bodies this round releases in total.
##
## A group's count is PER DOOR, so a multi-door group contributes its count once per doorway it
## names — the number a designer is budgeting against is how many actually turn up, not how many
## the group row says.
func count_range() -> Vector2i:
	var lo := 0
	var hi := 0
	for g in groups:
		if g == null:
			continue
		var streams := g.stream_count()
		# `count_range`, not the raw `count` field: a group holding an exact roster releases what
		# the roster says, and the roster is what a designer typed.
		var r := g.count_range()
		lo += r.x * streams
		hi += r.y * streams
	return Vector2i(lo, hi)


func count_text() -> String:
	var r := count_range()
	return str(r.x) if r.y <= r.x else "%d-%d" % [r.x, r.y]


## Seconds from the round starting to its last group beginning. Not a duration — a group's own
## length depends on rolled intervals — but it is what tells a designer whether their third
## group lands during the fight or long after it.
func last_delay() -> float:
	var t := 0.0
	for g in groups:
		if g != null:
			t = maxf(t, g.delay)
	return t


func add_group(g: SpawnGroup = null) -> SpawnGroup:
	var made: SpawnGroup = g if g != null else SpawnGroup.new()
	groups.append(made)
	return made


# ------------------------------------------------------------------------- per-door chains
#
# A round is stored as one flat list, and the ORDER of that list is the order of the beats. A
# door's waves are the groups in it that feed that door, in that same order — derived, never a
# `wave_index` field, because an index stored beside the list is one delete away from disagreeing
# with it, and the thing it would be numbering is the list.
#
# This is what "wave 2 at the north gate" means everywhere: the menu numbers rows with it, and
# `TDWaveDirector` sequences AFTER_PREVIOUS triggers with it.

## The groups feeding `id`, in beat order. A multi-door group appears in every chain it names.
func waves_at(id: StringName) -> Array[SpawnGroup]:
	var out: Array[SpawnGroup] = []
	for g in groups:
		if g != null and g.uses_door(id):
			out.append(g)
	return out


## Which beat `groups[i]` is at `id`, counting from 1. 0 when that group does not feed it.
func wave_number_at(i: int, id: StringName) -> int:
	if i < 0 or i >= groups.size() or groups[i] == null or not groups[i].uses_door(id):
		return 0
	var n := 0
	for k in i + 1:
		if groups[k] != null and groups[k].uses_door(id):
			n += 1
	return n


## Indices of the groups `groups[i]` waits on: THE WAVE BEFORE IT at each gate it feeds.
##
## Plural because a group can name several gates, and a wave that says "after the previous one"
## while feeding three entrances means after the previous one at each of them. It launches once,
## when the last of them is ready — the alternative (a launch per door, at its own time) makes one
## authored wave into several with no row on screen to say so.
##
## The IMMEDIATE previous wave, not every earlier one, and the difference is real for "…is
## cleared": a straggler from wave 1 still alive during wave 2 must not hold wave 3 up. The label
## says the previous wave, so that is what it waits for.
func immediate_predecessors_of(i: int) -> Array[int]:
	var out: Array[int] = []
	if i <= 0 or i >= groups.size() or groups[i] == null:
		return out
	var streams := groups[i].door_list()
	if groups[i].is_perimeter():
		streams = PackedStringArray([PERIMETER_STREAM])
	for s in streams:
		var k := i - 1
		while k >= 0:
			var g: SpawnGroup = groups[k]
			var feeds := (g != null and (g.is_perimeter() if s == PERIMETER_STREAM
				else g.uses_door(StringName(s))))
			if feeds:
				if not out.has(k):
					out.append(k)
				break
			k -= 1
	return out


## The stream key a PERIMETER group belongs to. The ring is one source, so "after the previous
## wave" on an outbreak group means the outbreak before it — a door id can never collide with it
## because a lane node id that is also this string would have to be authored deliberately.
const PERIMETER_STREAM := "*perimeter"


func to_dict() -> Dictionary:
	var out: Array = []
	for g in groups:
		if g != null:
			out.append(g.to_dict())
	return {"label": label, "build": build_seconds, "groups": out}


static func from_dict(d: Dictionary) -> WaveSpec:
	var w := WaveSpec.new()
	w.label = String(d.get("label", "Round"))
	w.build_seconds = float(d.get("build", 0.0))
	var list: Array[SpawnGroup] = []
	for gd in d.get("groups", []):
		if gd is Dictionary:
			list.append(SpawnGroup.from_dict(gd))
	w.groups = list
	return w


func duplicate_spec() -> WaveSpec:
	return WaveSpec.from_dict(to_dict())


# ------------------------------------------------------------------- whole-list helpers
#
# Save/load lives here rather than in the director because the CONFIG MENU owns the file: it
# has to read and write a round list that is not currently running, and pointing it at the
# director to do that would make editing depend on playing.

const CONFIG_VERSION := 1


## `extra` rides along in the same file — objective health, and whatever a host adds later. Kept
## OUT of the round list rather than folded into it because it is level configuration, not part
## of any round: a wave plan that carried the rig's hit points inside round 2 would lose them
## the moment somebody deleted round 2.
static func list_to_json(rounds: Array[WaveSpec], extra: Dictionary = {}) -> String:
	var out: Array = []
	for r in rounds:
		if r != null:
			out.append(r.to_dict())
	var doc := {"version": CONFIG_VERSION, "rounds": out}
	for k in extra:
		doc[k] = extra[k]
	return JSON.stringify(doc, "\t")


static func list_from_json(text: String) -> Array[WaveSpec]:
	var out: Array[WaveSpec] = []
	if text.is_empty():
		return out          # a missing file, not malformed JSON — parsing "" logs a real error
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return out
	for rd in (parsed as Dictionary).get("rounds", []):
		if rd is Dictionary:
			out.append(WaveSpec.from_dict(rd))
	return out


## Whatever else was stored beside the rounds. Empty for a file that has none.
static func extra_from_json(text: String, key: String) -> Dictionary:
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	var v: Variant = (parsed as Dictionary).get(key, {})
	return v if v is Dictionary else {}


## Returns true on success. A missing file is not an error — it is a level nobody has
## configured yet, and the caller falls back to its own defaults.
static func save_list(rounds: Array[WaveSpec], path: String,
		extra: Dictionary = {}) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(list_to_json(rounds, extra))
	return true


static func load_list(path: String) -> Array[WaveSpec]:
	return list_from_json(read_text(path))


static func load_extra(path: String, key: String) -> Dictionary:
	return extra_from_json(read_text(path), key)


static func read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""
