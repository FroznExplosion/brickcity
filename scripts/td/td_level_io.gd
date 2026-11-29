## td_level_io.gd — a level's lanes, gates, objectives and rounds, in the file a MAP is.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## ─── Why this file exists ────────────────────────────────────────────────────────────
##
## The lane graph saved as a `.tres` and the rounds saved as `user://wave_config.json`. Two
## files, neither of them attached to a level, neither of them shippable: a `.tres` is a
## Godot-version-locked binary that means nothing to another build, and a wave plan sitting in
## `user://` belongs to the PLAYER rather than to the map it was authored against.
##
## A map is one document. This writes ours into the same document the level editor writes its
## geometry into — `level.json`, the format Ceramic Edge's Forge already uses and already ships
## through the Steam Workshop (`ceramicedge/forge/`, `Docs/SAVE_FORMAT.md`). So a level built in
## Forge and a night built in [WaveConfigMenu] are the same file, and uploading a map means
## uploading a folder that already has both in it.
##
## ─── The shapes we write, and why those ──────────────────────────────────────────────
##
## Forge's save format RESERVED two arrays for exactly this ("the second game is a
## dungeon-defenders-like: enemy routes, objectives to defend, spawners feeding both",
## SAVE_FORMAT §5d). We are that second game, so we write the shapes it reserved rather than
## inventing new ones:
##
##   objects[]  one entry per lane NODE — `td_door`, `td_objective`, `td_junction`, `td_waypoint`.
##              A node is a PLACED THING, which is what `objects` already holds, so a gate is
##              editable in Forge with the tools that move a crate.
##   paths[]    one entry per lane EDGE: `{kind: "td_lane", points: [...], params: {from, to}}`.
##              An ordered route is the one shape `objects` cannot express, which is why the key
##              was reserved.
##   waves      OUR key, top level: `{version, rounds: [...], objective_health: {...}}`. Rounds
##              are not entities and have no place on the map; they are the level's schedule.
##
## **Endpoints are ids, never indices or positions.** Same rule as everywhere else in the module:
## node indices renumber on every graph edit, and position-matching silently rebinds a lane to
## the wrong gate when a marker is nudged. A node with no authored id gets one at save time,
## because a file that binds by name cannot carry a nameless node.
##
## **Only the markers are written.** The `Curve3D`s are derived on load exactly as they are today,
## so smoothing can be retuned without re-authoring anybody's map.
##
## ─── Overwrite what you own, preserve what you do not recognise ──────────────────────
##
## The level file belongs to whoever else is also writing it. This rebuilds the two arrays it
## owns by REMOVING only its own entries (our piece ids, our path kind) and appending the current
## graph; everything else in those arrays, and every key it has never heard of, is carried across
## untouched. That is the same rule Forge applies in the other direction — and it is why a map
## can be opened in Forge to move a wall and saved without losing a single wave.
##
## A file written by a NEWER build is refused rather than overwritten. Silently rewriting a
## format we would misread is how a player loses a map to an update.
class_name TDLevelIO
extends RefCounted

## Must match `ForgeLevelData.FORMAT_VERSION`. We do not author geometry, but we do write the
## envelope for a level that has none yet, and claiming a version we cannot read would be a lie
## to the editor that opens it next.
const FORGE_LEVEL_VERSION := 4

## Our own block's version, independent of the level's: a wave plan can change shape without the
## geometry format moving, and the other way round.
const WAVES_VERSION := 1
const WAVES_KEY := "waves"
const ROUNDS_KEY := "rounds"
const HEALTH_KEY := "objective_health"

## Forge object ids for the four kinds of lane node. `td_` prefixed so a host project's own
## palette can never collide with them, and so a Forge overlay catalogue can add them as real
## palette pieces (`forge/config/pieces.overlay.json`) without guessing at names.
const PIECE_DOOR := "td_door"
const PIECE_OBJECTIVE := "td_objective"
const PIECE_JUNCTION := "td_junction"
const PIECE_WAYPOINT := "td_waypoint"
const PIECES := [PIECE_DOOR, PIECE_OBJECTIVE, PIECE_JUNCTION, PIECE_WAYPOINT]

## `paths[].kind` for a lane edge. Foreign paths (another system's routes) are left alone.
const PATH_KIND := "td_lane"

## The workshop sidecar, beside the level rather than inside it — the same call ForgePackage
## makes, and for the same reason: every writer of `level.json` rebuilds it from its own field
## list, so a store-page key living in there is one save away from being dropped by a tool that
## has never heard of it.
const META := "workshop.json"


# ------------------------------------------------------------------------------- writing

## Write `graph` + `rounds` into the level at `path`, keeping everything already in it.
static func save_level(path: String, graph: LaneGraph, rounds: Array[WaveSpec],
		objective_health: Dictionary = {}, level_name: String = "") -> Error:
	var prior := read_json(path)
	if is_future(prior):
		push_error(("TDLevelIO: '%s' was written by a newer build (level format v%d; this build "
			+ "reads v%d). Not overwriting it.") % [path, int(prior.get("version", 0)),
			FORGE_LEVEL_VERSION])
		return ERR_FILE_UNRECOGNIZED
	var data := level_dict(graph, rounds, objective_health, prior, level_name)
	var dir := path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	return OK


## The level document, as it should be on disk. Pure: nothing here touches the filesystem, which
## is what lets the whole merge be tested without one.
static func level_dict(graph: LaneGraph, rounds: Array[WaveSpec],
		objective_health: Dictionary = {}, prior: Dictionary = {},
		level_name: String = "") -> Dictionary:
	var data := prior.duplicate(true)

	# A level file this module created on its own is still a legal, if empty, Forge level: the
	# editor has to be able to open a map whose author only ever authored lanes in it.
	data["version"] = FORGE_LEVEL_VERSION
	if String(data.get("uid", "")) == "":
		data["uid"] = new_uid()
	data["content_version"] = int(prior.get("content_version", 0)) + 1
	if not level_name.is_empty() or not data.has("name"):
		data["name"] = level_name if not level_name.is_empty() else String(
			data.get("name", "Untitled"))
	for key in ["blocks", "objects", "walls", "bounds", "paths"]:
		if not (data.get(key) is Array):
			data[key] = []

	data["objects"] = _merge_objects(data["objects"], graph)
	data["paths"] = _merge_paths(data["paths"], graph)
	data[WAVES_KEY] = waves_dict(rounds, objective_health)
	return data


## Our block: the night, and the level configuration that is not part of any one round.
##
## `objective_health` rides beside the rounds rather than inside one, for the reason [WaveSpec]
## already gives: a wave plan carrying the rig's hit points inside round 2 loses them the moment
## somebody deletes round 2.
static func waves_dict(rounds: Array[WaveSpec], objective_health: Dictionary = {}) -> Dictionary:
	var out: Array = []
	for r in rounds:
		if r != null:
			out.append(r.to_dict())
	var health := {}
	for id in objective_health:
		health[String(id)] = float(objective_health[id])
	return {"version": WAVES_VERSION, ROUNDS_KEY: out, HEALTH_KEY: health}


## Replace our nodes in `objects`, keep everybody else's.
##
## Identity is preserved by ENTITY ID: an object that was already in the file under the same lane
## id keeps its `eid`, so anything keyed on it — an edit history, another game's link, a journal
## entry — still points at the same gate after a save. A re-minted id would look like the old gate
## was deleted and a new one placed on top of it.
static func _merge_objects(existing: Array, graph: LaneGraph) -> Array:
	var eid_of := {}          # lane id -> eid it had last time
	var out: Array = []
	for o in existing:
		if not (o is Dictionary):
			continue
		var id := String((o as Dictionary).get("id", ""))
		if PIECES.has(id):
			var params: Dictionary = (o as Dictionary).get("params", {})
			var lane_id := String(params.get("lane_id", ""))
			if lane_id != "":
				eid_of[lane_id] = String((o as Dictionary).get("eid", ""))
			continue          # ours: rebuilt from the graph below
		out.append(o)
	if graph == null:
		return out
	_ensure_node_ids(graph)
	for n in graph.node_count():
		var lane_id := String(graph.node_id(n))
		var p := graph.node_position(n)
		var d := {
			"eid": String(eid_of.get(lane_id, new_eid())),
			"id": piece_for_kind(graph.node_kind(n)),
			"pos": [p.x, p.y, p.z],
			"yaw": 0.0,
			# The authored id lives in `params`, not in `eid`: an eid names THIS PLACEMENT and is
			# minted by whatever tool made it, while the lane id is the name the waves bind to.
			# Two different questions, and folding them together would make renaming a gate an
			# identity change.
			"params": {"lane_id": lane_id},
		}
		if String(d["eid"]) == "":
			d["eid"] = new_eid()
		out.append(d)
	return out


static func _merge_paths(existing: Array, graph: LaneGraph) -> Array:
	var eid_of := {}          # "from>to" -> eid
	var out: Array = []
	for p in existing:
		if not (p is Dictionary):
			continue
		if String((p as Dictionary).get("kind", "")) == PATH_KIND:
			var params: Dictionary = (p as Dictionary).get("params", {})
			eid_of["%s>%s" % [params.get("from", ""), params.get("to", "")]] = String(
				(p as Dictionary).get("eid", ""))
			continue
		out.append(p)
	if graph == null:
		return out
	for e in graph.edge_count():
		var from_id := String(graph.node_id(graph.edge_from(e)))
		var to_id := String(graph.node_id(graph.edge_to(e)))
		var pts: Array = []
		# INTERIOR markers only. The endpoints are the nodes, which are objects in their own
		# right — writing them here as well would mean a moved gate and its lanes could disagree
		# about where the gate is.
		for m in graph.edge_markers(e):
			pts.append([m.x, m.y, m.z])
		var key := "%s>%s" % [from_id, to_id]
		var eid := String(eid_of.get(key, ""))
		out.append({
			"eid": eid if eid != "" else new_eid(),
			"name": "%s to %s" % [from_id, to_id],
			"kind": PATH_KIND,
			"points": pts,
			"closed": false,
			"params": {
				"from": from_id,
				"to": to_id,
				"width": graph.edge_width(e),
				"weight": graph.edge_weight(e),
			},
		})
	return out


## Give every node a name, because the file binds by name.
##
## Doors and objectives are almost always named by the author already — they are what a wave and
## an objective point at. Waypoints and junctions usually are not, and an unnamed node cannot be
## the endpoint of a saved lane. Minted here rather than at authoring time so the tool stays free
## to leave a marker anonymous while it is being drawn.
static func _ensure_node_ids(graph: LaneGraph) -> void:
	var seen := {}
	for n in graph.node_count():
		var id := String(graph.node_id(n))
		if id == "" or seen.has(id):
			id = "%s_%d" % [_kind_prefix(graph.node_kind(n)), n]
			var bump := 0
			while seen.has(id) or (graph.find_node_by_id(id) >= 0
					and graph.find_node_by_id(id) != n):
				bump += 1
				id = "%s_%d_%d" % [_kind_prefix(graph.node_kind(n)), n, bump]
			graph.set_node_id(n, id)
		seen[id] = true


static func _kind_prefix(kind: int) -> String:
	match kind:
		LaneGraph.NODE_DOOR: return "door"
		LaneGraph.NODE_OBJECTIVE: return "objective"
		LaneGraph.NODE_JUNCTION: return "junction"
		_: return "node"


static func piece_for_kind(kind: int) -> String:
	match kind:
		LaneGraph.NODE_DOOR: return PIECE_DOOR
		LaneGraph.NODE_OBJECTIVE: return PIECE_OBJECTIVE
		LaneGraph.NODE_JUNCTION: return PIECE_JUNCTION
		_: return PIECE_WAYPOINT


static func kind_for_piece(id: String) -> int:
	match id:
		PIECE_DOOR: return LaneGraph.NODE_DOOR
		PIECE_OBJECTIVE: return LaneGraph.NODE_OBJECTIVE
		PIECE_JUNCTION: return LaneGraph.NODE_JUNCTION
		_: return LaneGraph.NODE_WAY


# ------------------------------------------------------------------------------- reading

static func load_level(path: String) -> Dictionary:
	return read_json(path)


## Rebuild `graph` from a level document, IN PLACE.
##
## In place, rather than returning a new [LaneGraph], because everything already holding this one
## — the view, the field, a running director, the C++ horde — keeps its reference. Handing back a
## new object would mean every one of them needed re-pointing, and the one that got missed would
## be walking a graph nobody else could see.
##
## Returns how many edges were rebuilt. A level with no lanes in it leaves the graph EMPTY rather
## than untouched: "this map has no routes" is a fact about the map, and quietly keeping the last
## level's lanes is how you end up testing a map that does not exist.
static func graph_from_level(level: Dictionary, graph: LaneGraph) -> int:
	if graph == null:
		return 0
	graph.clear()
	var index_of := {}
	for o in level.get("objects", []):
		if not (o is Dictionary):
			continue
		var piece := String((o as Dictionary).get("id", ""))
		if not PIECES.has(piece):
			continue
		var params: Dictionary = (o as Dictionary).get("params", {})
		var lane_id := String(params.get("lane_id", ""))
		var n := graph.add_node(_vec((o as Dictionary).get("pos", [])),
			kind_for_piece(piece), lane_id)
		if lane_id != "":
			index_of[lane_id] = n
	var edges := 0
	for p in level.get("paths", []):
		if not (p is Dictionary) or String((p as Dictionary).get("kind", "")) != PATH_KIND:
			continue
		var params: Dictionary = (p as Dictionary).get("params", {})
		var from_id := String(params.get("from", ""))
		var to_id := String(params.get("to", ""))
		# A lane naming a node that is not in the file is DROPPED, not guessed at. Attaching it to
		# the nearest node instead would silently reroute somebody's level.
		if not index_of.has(from_id) or not index_of.has(to_id):
			push_warning("TDLevelIO: lane '%s to %s' names a node this level does not have"
				% [from_id, to_id])
			continue
		var e := graph.add_edge(index_of[from_id], index_of[to_id])
		var markers := PackedVector3Array()
		for pt in (p as Dictionary).get("points", []):
			markers.push_back(_vec(pt))
		graph.set_edge_marker_list(e, markers)
		if params.has("width"):
			graph.set_edge_width(e, float(params["width"]))
		if params.has("weight"):
			graph.set_edge_weight(e, float(params["weight"]))
		edges += 1
	return edges


static func rounds_from_level(level: Dictionary) -> Array[WaveSpec]:
	var out: Array[WaveSpec] = []
	var block: Variant = level.get(WAVES_KEY, {})
	if not (block is Dictionary):
		return out
	for rd in (block as Dictionary).get(ROUNDS_KEY, []):
		if rd is Dictionary:
			out.append(WaveSpec.from_dict(rd))
	return out


static func objective_health_from_level(level: Dictionary) -> Dictionary:
	var block: Variant = level.get(WAVES_KEY, {})
	if not (block is Dictionary):
		return {}
	var h: Variant = (block as Dictionary).get(HEALTH_KEY, {})
	return h if h is Dictionary else {}


## Does this level carry a night at all? What a host asks before falling back on its own defaults.
static func has_waves(level: Dictionary) -> bool:
	return not rounds_from_level(level).is_empty()


static func is_future(level: Dictionary) -> bool:
	return int(level.get("version", 1)) > FORGE_LEVEL_VERSION


# ----------------------------------------------------------------------------- the sidecar

## Store-page metadata for a workshop item: title, blurb, tags, and which item this was forked
## from. Written beside the level, never inside it — see [constant META].
##
## Uploading is deliberately NOT here. Handing a folder to Steam is the host game's business
## (`SetItemContent` → `SetItemPreview` → `SubmitItemUpdate`); this module does not know Steam
## exists, exactly as Forge does not.
static func write_workshop_meta(level_path: String, patch: Dictionary) -> Error:
	var path := meta_path(level_path)
	var meta := read_json(path)
	var level := read_json(level_path)
	var out := {
		"version": 1,
		"kind": "level",
		# The stable content id is the LEVEL's, so retitling the item updates it in place instead
		# of forking a second copy in the player's library.
		"uid": String(level.get("uid", meta.get("uid", ""))),
		"title": String(patch.get("title", meta.get("title", level.get("name", "Untitled")))),
		"description": String(patch.get("description", meta.get("description", ""))),
		"tags": patch.get("tags", meta.get("tags", [])),
		"parent_uid": String(patch.get("parent_uid", meta.get("parent_uid", ""))),
		"preview": String(patch.get("preview", meta.get("preview", "preview.png"))),
	}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(out, "\t"))
	f.close()
	return OK


static func read_workshop_meta(level_path: String) -> Dictionary:
	return read_json(meta_path(level_path))


static func meta_path(level_path: String) -> String:
	return level_path.get_base_dir().path_join(META)


## Where a level lives by default, matching Forge's layout (`ForgeConfig.levels_dir()`), so a map
## authored here is already in the folder the editor and the packager look in.
static func level_path_for(slug: String, root: String = "user://library/") -> String:
	return root.path_join("defense").path_join(slug).path_join("level.json")


# -------------------------------------------------------------------------------- plumbing

static func read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}          # a level nobody has saved yet is not an error
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


static var _rng: RandomNumberGenerator = null


## 64 bits, like Forge's: an id repeated once per entity in every level file, naming one thing
## inside one document.
static func new_eid() -> String:
	_seed()
	return "%08x%08x" % [_rng.randi(), _rng.randi()]


## 128 bits: written once per FILE and compared across a whole workshop.
static func new_uid() -> String:
	_seed()
	return "%08x%08x%08x%08x" % [_rng.randi(), _rng.randi(), _rng.randi(), _rng.randi()]


static func _seed() -> void:
	if _rng == null:
		_rng = RandomNumberGenerator.new()
		_rng.randomize()


static func _vec(a: Variant) -> Vector3:
	if not (a is Array) or (a as Array).size() < 3:
		return Vector3.ZERO
	return Vector3(float(a[0]), float(a[1]), float(a[2]))
