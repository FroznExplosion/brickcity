extends SceneTree

## Estate's boundary: the scene is kept apart so it can move to its own project
## (Docs/Estate.md section 2).
##
##     godot --headless --path . --script tools/probes/estate_boundary_probe.gd
##
## What each check is for:
##   allowed   every project class an estate script names is on ALLOWED, the
##             list in Docs/Estate.md 2.1. A new dependency is a decision: add
##             it there and here, never by accident. The list is what a move
##             to another project has to take along.
##   one way   nothing outside estate names an estate class or loads an estate
##             path, so taking estate out breaks nothing else.
##   pack      content/estate/ is a pack ContentPacks finds.
##
## Estate's own files: scripts/estate/, scenes/estate/, content/estate/ and
## tools/probes/estate_* and tools/make/estate_* (its content generators).
## Words are matched whole, in code with comments stripped, against every
## class_name in the project.

const ESTATE_SCRIPTS := "res://scripts/estate/"
const ESTATE_PROBE_PREFIX := "estate_"

## Docs/Estate.md 2.1. Keep the two in step.
const ALLOWED := [
	# ghosts, lanes, towers
	"BaseGhost", "GhostBehavior", "SpecialBehavior", "VacuumBeam", "AnchorTrap",
	"PossessablePropData", "GhostPropPool", "LaneAgent", "LaneAuthor",
	"LaneView", "SpawnEntry", "SpawnGroup", "WaveSpec", "GhostProjectile",
	"TDBlocker", "TDBuilder", "TDDamageable", "TDField", "TDObjective", "TDTurret",
	"TDWaveDirector", "TDStasis", "TDFlowAgent",
	# defense glue
	"DefenseBricks", "DefenseBuild", "DefenseGhosts", "DefenseLooks", "TowerRecipe",
	# combat
	"DamagePacket", "DamageSystem", "Element", "Elements", "HealthPool",
	"EffectivenessMatrix", "StatusManager", "EffectDispatch", "EntityTime",
	# player
	"FpsRig", "PlayerKit", "Pawn", "PlayerController", "PlayerCamera", "PlayerView",
	"GunController",
	# bricks
	"BuildRecipe", "BrickIsland", "BodySeparator", "BuildDoors", "BrickWorld",
	# house shell (Docs/EstateHouse.md): the city's stud meshes and materials
	"BrickNear", "PieceMeshes", "MeshMerge", "BrickMaterials",
	# house builder (Docs/EstateHouse.md 6.1): the workshop's bench, by its hooks
	"BrickBench", "StructureSpaces",
	# the level's grounds (Docs/EstateHouse.md 9.9): the heightfield scene, by path
	"BrickTerrain",
	# net
	"WorldAuthority", "DamageLog",
	# core
	"Layers", "ContentPacks", "UserPaths", "AIServices",
	# the menu kit (menu/, made to be ported; and its MenuManager autoload):
	# the main menu's look, its question box (Docs/EstateHub.md 12)
	"MenuTheme", "MenuModal",
]

var _pass := 0
var _fail := 0


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _init() -> void:
	var classes := {}  # class_name -> path
	var all_scripts: Array[String] = []
	_walk("res://scripts/", all_scripts)
	_walk("res://tools/", all_scripts)
	_walk("res://addons/workshop_kit/", all_scripts)
	_walk("res://menu/", all_scripts)
	for p in all_scripts:
		var cn := _class_name_of(p)
		if cn != "":
			classes[cn] = p

	var estate_files: Array[String] = []
	var outside_files: Array[String] = []
	for p in all_scripts:
		(estate_files if _is_estate(p) else outside_files).append(p)
	var estate_classes := {}
	for cn in classes:
		if _is_estate(classes[cn]):
			estate_classes[cn] = true

	print("[estate-boundary] ", estate_files.size(), " estate scripts, ",
			estate_classes.size(), " estate classes")

	# allowed
	var used := {}
	for p in estate_files:
		for w in _words(p):
			if classes.has(w) and not estate_classes.has(w):
				if not used.has(w):
					used[w] = []
				(used[w] as Array).append(p.get_file())
	var off_list: Array[String] = []
	for w in used:
		if not ALLOWED.has(w):
			off_list.append("%s (%s)" % [w, ", ".join(PackedStringArray(used[w]))])
	print("  uses: ", ", ".join(PackedStringArray(used.keys())))
	_ok("allowed: estate names only listed project classes", off_list.is_empty(),
			"; ".join(PackedStringArray(off_list)))
	var gone: Array[String] = []
	for w in ALLOWED:
		if not classes.has(w) and not ClassDB.class_exists(w):
			gone.append(w)
	_ok("allowed: every listed class still exists", gone.is_empty(),
			", ".join(PackedStringArray(gone)))

	# one way
	var leaks: Array[String] = []
	for p in outside_files:
		var text := _code(p)
		if text.contains("res://scripts/estate/") or text.contains("res://scenes/estate/") \
				or text.contains("res://content/estate/"):
			leaks.append(p + " (a path)")
			continue
		for w in _words_of(text):
			if estate_classes.has(w):
				leaks.append("%s names %s" % [p, w])
				break
	_ok("one way: nothing outside estate uses it", leaks.is_empty(),
			"; ".join(PackedStringArray(leaks)))
	for scene_dir in ["res://scenes/"]:
		var bad: Array[String] = []
		for f in DirAccess.get_files_at(scene_dir):
			if f.ends_with(".tscn"):
				var t := FileAccess.get_file_as_string(scene_dir + f)
				if t.contains("res://scripts/estate/"):
					bad.append(f)
		_ok("one way: no scene outside scenes/estate/ loads estate code", bad.is_empty(),
				", ".join(PackedStringArray(bad)))

	# pack
	var found := false
	for d in ContentPacks.dirs("builds"):
		if d.begins_with("res://content/estate/"):
			found = true
	_ok("pack: content/estate is a pack ContentPacks reads",
			FileAccess.file_exists("res://content/estate/pack.json") and found)

	print("[estate-boundary] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _is_estate(p: String) -> bool:
	return p.begins_with(ESTATE_SCRIPTS) \
			or (p.begins_with("res://tools/probes/") and p.get_file().begins_with(ESTATE_PROBE_PREFIX)) \
			or (p.begins_with("res://tools/make/") and p.get_file().begins_with(ESTATE_PROBE_PREFIX))


func _walk(dir: String, out: Array[String]) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir + f)
	for d in DirAccess.get_directories_at(dir):
		if not d.begins_with("."):
			_walk(dir + d + "/", out)


func _class_name_of(p: String) -> String:
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return ""
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.begins_with("class_name "):
			return line.substr(11).split(" ")[0].strip_edges()
	return ""


## The file's code with comments and strings' insides left in (a load path is
## a string), comment lines and trailing comments dropped.
func _code(p: String) -> String:
	var out := PackedStringArray()
	for line in FileAccess.get_file_as_string(p).split("\n"):
		var s := line.strip_edges()
		if s.begins_with("#"):
			continue
		var hash := line.find("#")
		if hash >= 0 and not line.substr(0, hash).contains("\""):
			line = line.substr(0, hash)
		out.append(line)
	return "\n".join(out)


## Code words only: string literals are taken out, so a name in a message
## (or this probe's own list) is not a use.
func _words(p: String) -> PackedStringArray:
	var re := RegEx.create_from_string("\"(?:[^\"\\\\]|\\\\.)*\"")
	return _words_of(re.sub(_code(p), "\"\"", true))


func _words_of(text: String) -> PackedStringArray:
	var re := RegEx.create_from_string("\\b[A-Z][A-Za-z0-9_]*\\b")
	var out := PackedStringArray()
	var seen := {}
	for m in re.search_all(text):
		var w := m.get_string()
		if not seen.has(w):
			seen[w] = true
			out.append(w)
	return out
