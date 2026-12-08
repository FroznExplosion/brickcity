class_name HubCaretaker
extends RefCounted
## What the caretaker says (Docs/EstateHub.md 9): a line for each op that
## matters, hints, and the briefing at a relic. Text first, voice later.
## The caretakers are the couple; the one who talks is the husband, through
## the pocket watch (Docs/EstateStory.md 5.2). Names undecided.
##
## The line for an op is picked from the op's own `seq`, and a hint (the `say`
## op) from the state's count of that key, so every machine shows the same
## line without the line itself being sent.
##
## Lines are in every pack's data/estate_caretaker.json, a later pack's key
## replacing the earlier one's.

const REL := "data/estate_caretaker.json"
const NAME := "The Husband"

var lines := {}


static func load_lines() -> HubCaretaker:
	var c := HubCaretaker.new()
	for path in ContentPacks.every(REL):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			for k in parsed.get("lines", {}):
				c.lines[k] = parsed.lines[k]
	return c


## The key an op speaks under, "" for none. Read from the state as it is
## after the op.
static func key_for(op: String, args: Array, state: HubState) -> String:
	match op:
		"panel_set":
			# The committed state word (EstatePanelState): broken, or mended
			# (a window boarded; a rot panel intact is rot grown back over its door).
			if state.kinds.get(args[0], "") == "bars":
				return ""      # they come off with the wing: "wing_lit" speaks
			var rot: bool = state.kinds.get(args[0], "") == "rot"
			if state.panel_word(str(args[0]), args[1]) == "broken":
				return "rot_burnt" if rot else "window_broke"
			return "door_sealed" if rot else "window_boarded"
		"fuse_set":
			return "fuse_blew" if args[1] == "blown" else "fuse_fixed"
		"rot_set":
			return "rot_grew" if float(args[1]) > 0.0 else ""
		"decay_set":
			return "decay_grew"
		"rattle":
			return "relic_rattled"
		"wing_set":
			return "wing_lit" if args[1] == "lit" else ""
		"mission_end":
			return "mission_won" if args[1] else "mission_lost"
		"visit":
			return "arrive_first" if state.visits() == 1 else "arrive"
		"say":
			return args[0]
		"beat":
			return "beat_" + String(args[0])     # a story beat may have its own line
	return ""


## What is said for this committed op, "" for nothing.
func line_for(seq: int, op: String, args: Array, state: HubState) -> String:
	var key := key_for(op, args, state)
	if key == "" or not lines.has(key):
		return ""
	var options: Array = lines[key]
	if options.is_empty():
		return ""
	# A hint cycles through its lines by how often it was said; an event's line
	# by its place in the order.
	var i := maxi(state.said(key), 1) - 1 if op == "say" else seq
	return String(options[posmod(i, options.size())])


## The briefing at a relic: every line, in order.
func briefing(relic: String) -> PackedStringArray:
	return PackedStringArray(lines.get("brief_" + relic, []))
