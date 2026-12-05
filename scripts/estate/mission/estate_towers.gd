class_name EstateTowers
extends RefCounted
## The towers a player has unlocked and the ones they bring (Docs/Estate.md
## 8.1, HauntRun.md 8.3, 9.3): unlocked through the story, kept for good, in
## the player's profile; before a mission the player picks a loadout from all
## of them, 3 slots at first, one more per relic stabilised, 6 at most.
##
## One file per machine: `user://profile/estate_towers.json`
## {format, unlocked: [ids], loadout: [ids], won: [relic ids]}. A probe or gate
## points `path` somewhere under user://dev/ so it never touches the player's.

const FORMAT := 1
## The first unlocks (the towers built for the defense scene).
const FIRST := [&"wall", &"blaster", &"ward", &"trapper"]
## What each relic's mission unlocks when it is won (the story's rewards).
const REWARDS := {"brickwell": &"cannon"}
const SLOTS_START := 3
const SLOTS_MAX := 6

var path := UserPaths.PROFILE + "estate_towers.json"
var unlocked: Array[StringName] = []
var loadout: Array[StringName] = []
var won: Array[String] = []


static func load_from(p := "") -> EstateTowers:
	var t := EstateTowers.new()
	if p != "":
		t.path = p
	t.unlocked.assign(FIRST)
	if FileAccess.file_exists(t.path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(t.path))
		if d is Dictionary and int(d.get("format", 0)) <= FORMAT:
			for id in d.get("unlocked", []):
				if not StringName(id) in t.unlocked:
					t.unlocked.append(StringName(id))
			for r in d.get("won", []):
				t.won.append(String(r))
			for id in d.get("loadout", []):
				t.loadout.append(StringName(id))
	t._fit_loadout()
	return t


func save() -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"format": FORMAT,
			"unlocked": unlocked.map(func(x: StringName) -> String: return String(x)),
			"loadout": loadout.map(func(x: StringName) -> String: return String(x)),
			"won": won}, "\t"))


func slots() -> int:
	return clampi(SLOTS_START + won.size(), SLOTS_START, SLOTS_MAX)


## Pick or drop a tower in the loadout. False if it is not unlocked or the
## slots are full.
func toggle(id: StringName) -> bool:
	if id in loadout:
		loadout.erase(id)
		return true
	if not id in unlocked or loadout.size() >= slots():
		return false
	loadout.append(id)
	return true


## A relic's mission won: its reward unlocked (once), a slot more.
func mission_won(relic: String) -> StringName:
	if relic in won:
		return &""
	won.append(relic)
	var reward: StringName = REWARDS.get(relic, &"")
	if reward != &"" and not reward in unlocked:
		unlocked.append(reward)
		return reward
	return &""


## Only unlocked towers, no more than the slots; empty fills from the first.
func _fit_loadout() -> void:
	var kept: Array[StringName] = []
	for id in loadout:
		if id in unlocked and not id in kept:
			kept.append(id)
	loadout = kept
	while loadout.size() > slots():
		loadout.pop_back()
	if loadout.is_empty():
		for id in unlocked:
			if loadout.size() < slots():
				loadout.append(id)
