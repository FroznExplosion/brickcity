class_name WorldView
extends RefCounted

## HOW THE MINE WORLD IS DRAWN, not what it is (Docs/MineWorld.md 22): how
## far the detail, caves and far rings reach, the real brick edges, the far
## ground's detail, how dark caves get and whether they fade to black at the
## view's end. Changed in the World view menu (world_view_menu.gd) and put
## in with its Apply, in play -- never part of a world's generator settings
## (those only take effect on Generate, and key its saved changes).
##
## Kept for the player in user://profile/world_view.cfg, across worlds. A
## scripted pass (a gate) uses the defaults and never writes the file, as
## the Options menu's settings (CLAUDE.md, test windows).

const PATH := UserPaths.PROFILE + "world_view.cfg"

const DEFAULTS := {
	"detail_tiles": 8,      ## tiles round the eye drawn in full detail (4 until 2026-12-22)
	"cave_tiles": 4,        ## how far caves (the deep tier) are drawn
	"far_tiles": 192,       ## how far the far rings reach (tiles; 64 until 2026-12-22)
	"tree_tiles": 64,       ## how far trees are drawn (tiles, ~717 m; ~180 m until 2026-12-22)
	"chamfer": true,        ## real bevelled bricks near the eye (the overlay)
	"far_detail": 0,        ## Distant Ground Detail: 0 High, 1 Medium (the default until 2026-12-22), 2 Low, 3 Off
	"cave_light": 0.015,    ## the least light a closed cave gets (0 = black)
	"cave_fade": true,      ## caves fade to black where their drawing ends
	"sun_shadows": 0,       ## 0 Near (LOD 0, 2 cascades), 1 Near cheaper (1), 2 Far (120 m)
	"ground_detail": 1,     ## slopes, corners, tiles, spikes (TerrainRegions.md 14): 0 High, 1 Medium, 2 Low, 3 Off
	"portal_prewarm": true, ## near a portal, load its far side's ground ahead (Docs/MineWiring.md 44.3)
}

## The menu's View distance choices: the distance settings, set together.
## Far is the defaults (Docs/RenderPlan.md 2.2 has its cost); Low is what the
## defaults were before 2026-12-22, for weaker PCs.
const DISTANCES := {
	"Far": {"detail_tiles": 8, "far_tiles": 192, "far_detail": 0, "tree_tiles": 64},
	"Low": {"detail_tiles": 4, "far_tiles": 64, "far_detail": 1, "tree_tiles": 16},
}

## The limits the menu and the world both clamp to.
const RANGES := {
	"detail_tiles": [2, 8],
	"cave_tiles": [2, 8],
	"far_tiles": [16, 192],
	"tree_tiles": [8, 192],
	"far_detail": [0, 3],
	"sun_shadows": [0, 2],   # 3: Off (MineWorld.ground_off)
	"ground_detail": [0, 3],
	"cave_light": [0.0, 0.15],
}

static var values := DEFAULTS.duplicate()
static var _loaded := false


## The player's values (once), or the defaults for a scripted pass. Values a
## world's generator settings still carry from before this menu existed are
## taken in the first time (`legacy`).
static func load_for(scripted: bool, legacy: Dictionary = {}) -> void:
	values = DEFAULTS.duplicate()
	if scripted:
		# A gate on a player's view: -- --view-cave_tiles=8 (in memory only).
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--view-") and arg.contains("="):
				var k := arg.substr(7, arg.find("=") - 7)
				if DEFAULTS.has(k):
					var v := arg.substr(arg.find("=") + 1)
					if DEFAULTS[k] is bool:
						values[k] = v == "true"
					elif DEFAULTS[k] is int:
						values[k] = int(v)
					else:
						values[k] = float(v)
		_clamp()
		_loaded = true
		return
	var cf := ConfigFile.new()
	if cf.load(PATH) == OK:
		for k in DEFAULTS:
			values[k] = cf.get_value("view", k, DEFAULTS[k])
	else:
		for k in ["detail_tiles", "cave_tiles", "far_tiles", "chamfer"]:
			if legacy.has(k):
				values[k] = legacy[k]
	_clamp()
	_loaded = true


static func save() -> void:
	DirAccess.make_dir_recursive_absolute(UserPaths.PROFILE)
	var cf := ConfigFile.new()
	for k in values:
		cf.set_value("view", k, values[k])
	cf.save(PATH)


## The name in DISTANCES these values are, or "" (the player's own mix).
static func distance_of(v: Dictionary) -> String:
	for n in DISTANCES:
		var same := true
		for k in DISTANCES[n]:
			same = same and int(v.get(k, -1)) == int(DISTANCES[n][k])
		if same:
			return n
	return ""


static func get_value(key: String) -> Variant:
	return values.get(key, DEFAULTS.get(key))


static func _clamp() -> void:
	for k in RANGES:
		var r: Array = RANGES[k]
		if DEFAULTS[k] is int:
			values[k] = clampi(int(values[k]), int(r[0]), int(r[1]))
		else:
			values[k] = clampf(float(values[k]), float(r[0]), float(r[1]))
	values["chamfer"] = bool(values["chamfer"])
	values["cave_fade"] = bool(values["cave_fade"])
	values["portal_prewarm"] = bool(values["portal_prewarm"])
