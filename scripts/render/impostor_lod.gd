class_name ImpostorLod
extends Node3D

## Many copies of one small thing -- a tree, an item, a gun on the ground --
## drawn in two draw calls an AREA however many there are
## (Docs/Impostors.md 3.3, 8).
##
##   near  the real mesh, instanced;
##   far   an octahedral impostor card (ImpostorBaker), instanced;
##   past `cull_range`, nothing.
##
## Each instance has a transform and a "wanted" flag its owner sets -- a tree
## that has been shot is drawn by its own bricks, not by this. `update` sorts
## the wanted ones into near and far by distance and repacks only the areas
## where something changed tier; a hidden instance is in no buffer, so it
## costs nothing on the GPU.
##
## AREAS. Copies are kept in CHUNK-metre squares, each with its own pair of
## MultiMeshes and true bounds, so a square behind the camera or out of every
## shadow cascade is culled whole -- one MultiMesh for a world of trees could
## never be. And a square wholly inside or outside a range is decided at once,
## so only the squares a range edge crosses pay a distance check per copy.
##
## Two sources. A MESH (a brick tree, RecipeMesh) is drawn near by this node.
## A NODE (an assembled gun with its own materials) is baked the same way but
## drawn near by its OWNER: `tier_of` says 1 while the owner should show it,
## 2 while the card stands in, 0 when neither.
##
## The bake is asynchronous and needs a renderer. Until it lands (or with no
## renderer at all) the far tier draws the real mesh, so nothing is missing;
## a node source draws nothing far until then.

const CHUNK := 128.0
## This set's square size, metres; CHUNK unless `set_chunk` says otherwise
## before the first `add`. Each square is two MultiMeshes and their shadow
## passes, so a set of thousands of cards spread over a kilometre wants big
## squares (fewer draw calls), and a set of a hundred items small ones (tight
## culling).
var chunk_m := CHUNK

var near_range := 40.0
var cull_range := 3000.0
var hysteresis := 5.0
## Metres before `cull_range` over which a card dithers away, so a copy that
## reaches the range has nothing left to vanish (Docs/Interiors.md 8.2, "no
## pop"). 0 for none -- trees, whose range is past the fog. `set_cull_fade`.
var cull_fade := 0.0

var mesh: Mesh
var source: Node3D
var material: Material
var bake := {}

## The copies themselves -- transform, wanted, tier, square -- and the
## sorting and packing, in C++ (src/impostor_set.cpp). This loop was
## GDScript: 3.8 ms a pass for the heightfield scene's 6,000 trees. What
## stays here is everything that is a node, a mesh or a material.
var _set := ImpostorSet.new()
var _tile := 128
var _far_shadows := true
var _card_mat: ShaderMaterial = null
## The near mesh's material, with the band's fade in it (_fading).
var _near_mat: Material = null
## Shader -> its fading copy, so every set sharing a material shares one.
static var _fading_shaders := {}
var _quad: QuadMesh = null
## Vector2i -> {near: MMI, far: MMI}: each square's two MultiMeshes. Which
## copies a square holds is the C++ set's business.
var _chunks := {}
## A SHADOW STAND-IN for the far tier (set before the first `add`): a plain
## mesh drawn into the sun's shadow only, with the same transforms as the far
## copies. For a far tier whose own shadows are off (`far_shadows` false):
## a card is cut out by alpha in every cascade, a box is not. null: none.
var shadow_proxy: Mesh = null
## Free a square's nodes when it is left with nothing to draw (made again if
## copies come back). For an endless world: every square ever passed kept
## its MultiMeshes and their buffers -- the mine world's trees, +24 nodes
## every 480 m flown (terrain_mem_probe --mem-legs, 2026-11-29). Off: kept
## (a fixed world's squares come back often; making one is not free).
var free_empty := false
## Wind sway for the up-close copies (WeatherFx.sway_tree): (height, lean,
## Hz), 0 height for none. Set before the first add().
var sway := Vector3.ZERO
## How much the up-close copies' tops take a cap of snow (trees 1).
var snowcap := 0.0
## Shader parameters for this set's own near material and its cards' (set
## before setup): a planet's trees carry their own breeze and snow there
## (PlanetTrees). Empty: the materials as they come.
var near_params := {}
var card_params := {}
var near_count := 0
var far_count := 0


## `far_shadows` off for small things: a card a few pixels across throws a
## shadow nobody can see, and the cascades draw it again for each (7.2).
func setup(p_mesh: Mesh, p_material: Material, p_near_range: float = 40.0,
		p_cull_range: float = 3000.0, far_shadows: bool = true, tile: int = 128) -> void:
	mesh = p_mesh
	_near_mesh = _with_lods(p_mesh)
	material = p_material
	near_range = p_near_range
	cull_range = p_cull_range
	_far_shadows = far_shadows
	_tile = tile
	_near_mat = _fading(material, near_range, hysteresis)
	WeatherFx.adopt(_near_mat, material)
	for k in near_params:
		(_near_mat as ShaderMaterial).set_shader_parameter(k, near_params[k])
	_bake_later()


## A mesh's bake, done once whoever asks: every set drawing the same mesh (the
## planet's trees: a set per variant per cube face) shares its cards, and a
## second set asking while the first bakes waits for it. A node source is baked
## for each asker, as before. Headless the bake is {} (the real mesh stands in).
static var _bakes := {}
static var _baking := {}


class BakeWait:
	signal done


static func baked(host: Node, what: Variant, tile: int = 128) -> Dictionary:
	if not (what is Mesh):
		return await ImpostorBaker.bake(host, what, ImpostorBaker.GRID, tile)
	var key := "%d:%d" % [(what as Mesh).get_instance_id(), tile]
	if _bakes.has(key):
		return _bakes[key][1]
	if _baking.has(key):
		await (_baking[key] as BakeWait).done
		return _bakes[key][1] if _bakes.has(key) else {}
	# From disk, if this mesh was baked before (Docs/PlanetCost.md 9): no
	# SubViewport, no render, no read-back -- the cards' bakes were 200-400 ms
	# frames of every load.
	var disk_key := _disk_key(what as Mesh, tile)
	var kept := _disk_load(disk_key)
	if not kept.is_empty():
		_bakes[key] = [what, kept]
		disk_hits += 1
		return kept
	var w := BakeWait.new()
	_baking[key] = w
	var got: Dictionary = await ImpostorBaker.bake(host, what, ImpostorBaker.GRID, tile)
	_disk_save(disk_key, got)
	_drop_images(got)
	# The mesh is held with its bake, so its id is never another mesh's.
	_bakes[key] = [what, got]
	_baking.erase(key)
	w.done.emit()
	return got


## Cards kept on disk (UserPaths.CACHE): the key is the mesh's own arrays, the
## tile and grid, and the md5 of the bake's shader and script -- any change to
## the mesh or to how cards are baked bakes again.
const BAKE_SOURCES := ["res://shaders/impostor_bake.gdshader", "res://scripts/render/impostor_baker.gd"]
static var disk_hits := 0


static func _disk_key(m: Mesh, tile: int) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(("%d:%d" % [tile, ImpostorBaker.GRID]).to_utf8_buffer())
	for i in m.get_surface_count():
		ctx.update(var_to_bytes(m.surface_get_arrays(i)))
	for path in BAKE_SOURCES:
		ctx.update(FileAccess.get_md5(path).to_utf8_buffer())
	return ctx.finish().hex_encode()


static func _disk_path(k: String) -> String:
	return UserPaths.CACHE + "cards_" + k + ".bin"


static func _disk_load(k: String) -> Dictionary:
	var path := _disk_path(k)
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var got: Variant = bytes_to_var_with_objects(f.get_buffer(f.get_length()))
	if not (got is Dictionary) or not ((got as Dictionary).get("albedo_image") is Image) \
			or not ((got as Dictionary).get("normal_image") is Image):
		return {}
	var d: Dictionary = got
	d["albedo"] = ImageTexture.create_from_image(d.albedo_image)
	d["normal"] = ImageTexture.create_from_image(d.normal_image)
	_drop_images(d)
	return d


## A kept bake's CPU pictures let go once its textures are made and the disk
## copy written: nothing reads them after, and `_bakes` keeps every bake for the
## whole run -- 45 MB of Images in the mine world (Docs/TerrainRegions.md 2.3).
static func _drop_images(d: Dictionary) -> void:
	d.erase("albedo_image")
	d.erase("normal_image")


static func _disk_save(k: String, got: Dictionary) -> void:
	if not (got.get("albedo_image") is Image) or not (got.get("normal_image") is Image):
		return
	DirAccess.make_dir_recursive_absolute(UserPaths.CACHE)
	var path := _disk_path(k)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_buffer(var_to_bytes_with_objects({"centre": got.centre, "radius": got.radius,
			"grid": got.grid, "albedo_image": got.albedo_image, "normal_image": got.normal_image}))
	f.close()
	DirAccess.rename_absolute(tmp, path)
	UserPaths.prune_cache()


## Bake a mesh's cards now, before any set draws it (a scene loading).
static func prebake(host: Node, p_mesh: Mesh, tile: int = 128) -> void:
	await baked(host, p_mesh, tile)


## The same, for a node its owner draws up close (see the class notes).
func setup_node(p_source: Node3D, p_near_range: float = 12.0,
		p_cull_range: float = 150.0, far_shadows: bool = false, tile: int = 64) -> void:
	source = p_source
	near_range = p_near_range
	cull_range = p_cull_range
	_far_shadows = far_shadows
	_tile = tile
	_bake_later()


func _bake_later() -> void:
	# A frame first, so the host is in the tree.
	await get_tree().process_frame
	var what: Variant = source
	if mesh != null:
		what = mesh
	var got: Dictionary = await baked(self, what, _tile)
	if got.is_empty() or not is_instance_valid(self):
		return
	bake = got
	_quad = QuadMesh.new()
	_quad.size = Vector2.ONE
	_card_mat = ShaderMaterial.new()
	_card_mat.shader = load("res://shaders/impostor.gdshader")
	WeatherFx.adopt(_card_mat, material)
	_card_mat.set_shader_parameter("albedo_atlas", got.albedo)
	_card_mat.set_shader_parameter("normal_atlas", got.normal)
	_card_mat.set_shader_parameter("grid", float(got.grid))
	_card_mat.set_shader_parameter("radius", float(got.radius))
	_card_mat.set_shader_parameter("centre", got.centre)
	# The band a mesh copy fades into its card over (shaders/impostor.gdshader);
	# a node source's owner has no fade, so it has none.
	_card_mat.set_shader_parameter("lod_near", near_range if mesh != null else -1.0)
	_card_mat.set_shader_parameter("lod_band", hysteresis)
	for k in card_params:
		_card_mat.set_shader_parameter(k, card_params[k])
	_dress_cull()
	for key in _chunks:
		_dress_far(_chunks[key])
	_set.mark_all_dirty()
	# A node source's copies can take their far tier now: re-sort them all.
	if mesh == null:
		_set.retier(1, 0)


func _chunk(key: Vector2i) -> Dictionary:
	if _chunks.has(key):
		return _chunks[key]
	var c := {"near": null, "far": null}
	if mesh != null:
		c.near = _make_mmi(_near_mesh, _near_mat)
		if sway.x > 0.0:
			(c.near as MultiMeshInstance3D).set_instance_shader_parameter("weather_sway", sway)
		if snowcap > 0.0:
			(c.near as MultiMeshInstance3D).set_instance_shader_parameter("weather_snowcap", snowcap)
		# A mesh built with real bevels (RecipeMesh) says so to its shader.
		var bevel := RecipeMesh.geo_bevel(mesh)
		if bevel > 0.0:
			(c.near as MultiMeshInstance3D).set_instance_shader_parameter("geo_bevel", bevel)
		add_child(c.near)
	var far_mesh: Mesh = _near_mesh
	c.far = _make_mmi(far_mesh, material)
	# The real mesh stands in far until the card is baked: bevelled too, then.
	if mesh != null and RecipeMesh.geo_bevel(mesh) > 0.0:
		(c.far as MultiMeshInstance3D).set_instance_shader_parameter("geo_bevel", 1.0)
	if not _far_shadows:
		(c.far as MultiMeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(c.far)
	if shadow_proxy != null:
		c.shade = _make_mmi(shadow_proxy, null)
		(c.shade as MultiMeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		(c.shade as MultiMeshInstance3D).name = "ShadowProxy"
		add_child(c.shade)
	_chunks[key] = c
	if _card_mat != null:
		_dress_far(c)
	return c


## Fade the cards out over the last `metres` before `cull_range`. Before or
## after the bake. Only the card fades: until the bake lands a mesh set's far
## tier is the mesh itself, and that goes at the range in one frame.
func set_cull_fade(metres: float) -> void:
	cull_fade = maxf(metres, 0.0)
	_dress_cull()


## Another range for a set already drawing (the next update sorts by it).
func set_cull_range(metres: float) -> void:
	cull_range = metres
	_dress_cull()


func _dress_cull() -> void:
	if _card_mat == null:
		return
	_card_mat.set_shader_parameter("lod_cull", cull_range if cull_fade > 0.0 else -1.0)
	_card_mat.set_shader_parameter("lod_cull_band", cull_fade)


## Cards for a square's far tier, with bounds that cover them: a card is built
## in the shader round each object's centre, so the quad's own say nothing.
func _dress_far(c: Dictionary) -> void:
	var far: MultiMeshInstance3D = c.far
	far.multimesh.mesh = _quad
	far.material_override = _card_mat


## The mesh the near copies draw: `mesh` with automatic LODs, so a tree forty
## metres off is not drawn with every stud a tree at your feet has. Godot picks
## the level per copy by screen-space error (under a pixel by default). On the
## heightfield scene on foot this took 530k of 1.58M triangles off the frame
## for ~20 ms, once per mesh. The bake keeps the full `mesh`.
var _near_mesh: Mesh = null
static var _lodded := {}


static func _with_lods(m: Mesh) -> Mesh:
	if not (m is ArrayMesh) or m.get_surface_count() != 1:
		return m
	if _lodded.has(m):
		return _lodded[m]
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, (m as ArrayMesh).surface_get_arrays(0), [], {},
			m.surface_get_material(0))
	im.generate_lods(25.0, 60.0, [])
	var out: Mesh = im.get_mesh()
	_lodded[m] = out
	return out


static func _make_mmi(m: Mesh, mat: Material) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = m
	var mmi := MultiMeshInstance3D.new()
	# NOT interpolated. The project has physics interpolation on, and an
	# interpolated MultiMesh blends each SLOT from its last transform to its
	# new one. A repack puts different copies in the same slots, so for a
	# frame every slot slid from one tree towards another: trees flickering
	# and moving whenever the player moved, right beside them too. These
	# copies never move by themselves; nothing here wants interpolating.
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mmi.multimesh = mm
	if mat != null:
		mmi.material_override = mat
	return mmi


func _init() -> void:
	_set.set_chunk(CHUNK)


## The square size, before any copy is added.
func set_chunk(metres: float) -> void:
	if _set.count() > 0:
		push_error("ImpostorLod.set_chunk after copies were added")
		return
	chunk_m = metres
	_set.set_chunk(metres)


## A new copy. Returns its handle, which stays its own until `remove`.
func add(xf: Transform3D, wanted: bool = true) -> int:
	var h := _set.add(xf, wanted)
	_chunk(_set.key_of(h))
	return h


## Moved (an item kicked across the floor), into another square if need be.
func move(handle: int, xf: Transform3D) -> void:
	if _set.move(handle, xf):
		_chunk(_set.key_of(handle))


## Gone for good (picked up, destroyed). Its handle is reused.
func remove(handle: int) -> void:
	_set.remove(handle)


func count() -> int:
	return _set.count()


func chunk_count() -> int:
	return _set.chunk_count()


func set_wanted(handle: int, on: bool) -> void:
	_set.set_wanted(handle, on)


func is_drawn(handle: int) -> bool:
	return _set.tier_of(handle) != 0


func tier_of(handle: int) -> int:
	return _set.tier_of(handle)


## Sort into tiers from `here`, and repack the squares where anything changed.
##
## The sorting and the packing are ImpostorSet's (C++); each square it hands
## back gets its buffers, and its cards their bounds.
##
## `budget_us` > 0: the squares are refilled only until that much time has
## gone; the rest wait in `_pending` (their newest packing) for `drain` --
## flying low over a forest, one set's refill was a 44 ms frame
## (Docs/PlanetCost.md 7). A square waiting shows its old tier a frame longer.
func update(here: Vector3, budget_us := -1) -> void:
	# A node source has nothing to draw far until its bake lands: until then
	# its owner keeps drawing it at any range.
	var no_card := mesh == null and bake.is_empty()
	# A mesh copy crossing the band is drawn as BOTH, dithered into each
	# other (tier 3) -- once there is a card to cross into.
	var blend := mesh != null and _card_mat != null
	var t0 := Time.get_ticks_usec()
	var got: Array = _set.update(here, near_range, cull_range, hysteresis, blend, no_card)
	last_sort_us = Time.get_ticks_usec() - t0
	for r in got:
		_pending[r.key] = r
	drain(budget_us)
	near_count = _set.get_near_count()
	far_count = _set.get_far_count()


## Squares packed but not yet refilled (update's budget): key -> packing.
var _pending := {}


func has_pending() -> bool:
	return not _pending.is_empty()


## Refill waiting squares, until `budget_us` has gone (<= 0: all of them).
func drain(budget_us := -1) -> void:
	var t0 := Time.get_ticks_usec()
	for key in _pending.keys():
		if budget_us > 0 and Time.get_ticks_usec() - t0 > budget_us:
			return
		var r: Dictionary = _pending[key]
		_pending.erase(key)
		_apply(r)


## The last update's sort (C++), and the dearest square refilled since this
## was zeroed, its making apart (for a pass's report).
var last_sort_us := 0
static var worst_apply_us := 0
static var worst_chunk_us := 0

func _apply(r: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	if free_empty and int(r.n_near) == 0 and int(r.n_far) == 0:
		var gone: Dictionary = _chunks.get(r.key, {})
		for k in ["near", "far", "shade"]:
			var nd = gone.get(k)
			if nd != null and is_instance_valid(nd):
				(nd as Node).queue_free()
		_chunks.erase(r.key)
		return
	var c := _chunk(r.key)
	worst_chunk_us = maxi(worst_chunk_us, Time.get_ticks_usec() - t0)
	# A square left with nothing in a tier is hidden, not drawn empty: with
	# none visible a MultiMesh is still an object and a draw a pass (the
	# planet's trees left 1,400 of them behind a flight; Docs/PlanetCost.md 2.4).
	if c.near != null:
		_fill((c.near as MultiMeshInstance3D).multimesh, r.near, r.n_near)
		(c.near as MultiMeshInstance3D).visible = int(r.n_near) > 0
	var far_mmi: MultiMeshInstance3D = c.far
	_fill(far_mmi.multimesh, r.far, r.n_far)
	far_mmi.visible = int(r.n_far) > 0
	if c.get("shade") != null:
		var sh: MultiMeshInstance3D = c.shade
		_fill(sh.multimesh, r.far, r.n_far)
		sh.visible = int(r.n_far) > 0
	if _card_mat != null and r.has_far:
		# The cards' own bounds: every far copy's origin, grown by what a
		# card can reach round it (the bake's centre is inside that,
		# radius beyond).
		var box: AABB = r.far_box
		var rad: float = float(bake.radius) * 2.0 + (bake.centre as Vector3).length()
		far_mmi.custom_aabb = AABB(box.position - Vector3.ONE * rad, box.size + Vector3.ONE * rad * 2.0)
	worst_apply_us = maxi(worst_apply_us, Time.get_ticks_usec() - t0)


## A copy of `mat` whose shader fades the copy out over the band on the pixels
## the card fades in on (shaders/impostor.gdshader: the same interleaved-gradient
## noise, the same distance to the instance's origin). Injected at run time into
## a copy, so the shader it came from -- brick.gdshader, the build area's --
## is not touched. Only a ShaderMaterial can be given it; anything else is
## returned as it is and pops at the switch, as before.
static func _fading(mat: Material, near: float, band: float) -> Material:
	if not (mat is ShaderMaterial) or (mat as ShaderMaterial).shader == null:
		return mat
	var src: Shader = (mat as ShaderMaterial).shader
	var sh: Shader = _fading_shaders.get(src)
	if sh == null:
		var code := src.code
		var v := code.find("void vertex() {")
		var f := code.find("void fragment() {")
		if v < 0 or f < 0:
			return mat
		var head := ("\nuniform float lod_near = -1.0;\nuniform float lod_band = 5.0;\n"
				+ "varying float v_lod_d;\n"
				+ "float lod_ign(vec2 px) {\n"
				+ "    return fract(52.9829189 * fract(dot(px, vec2(0.06711056, 0.00583715))));\n}\n\n")
		var in_vertex := "\n    v_lod_d = distance(MODEL_MATRIX[3].xyz, CAMERA_POSITION_WORLD);"
		var in_fragment := ("\n    {\n"
				+ "        float lod_t = lod_near > 0.0 ? clamp((v_lod_d - (lod_near - lod_band)) / (2.0 * lod_band), 0.0, 1.0) : 0.0;\n"
				+ "        bool lod_gone = PROJECTION_MATRIX[3][3] < 0.5 && lod_ign(FRAGCOORD.xy) < lod_t;\n"
				+ "        ALPHA = lod_gone ? 0.0 : 1.0;\n"
				+ "        ALPHA_SCISSOR_THRESHOLD = 0.5;\n    }")
		# Fragment first: inserting at the vertex moves everything after it.
		code = code.insert(f + "void fragment() {".length(), in_fragment)
		code = code.insert(v + "void vertex() {".length(), in_vertex)
		code = code.insert(v, head)
		sh = Shader.new()
		sh.code = code
		_fading_shaders[src] = sh
	var out := (mat as ShaderMaterial).duplicate() as ShaderMaterial
	out.shader = sh
	out.set_shader_parameter("lod_near", near)
	out.set_shader_parameter("lod_band", band)
	return out


static func _fill(mm: MultiMesh, buf: PackedFloat32Array, n: int) -> void:
	# Emptied: drawn as none, its buffer kept. Shrinking it then (a new, smaller
	# allocation) waited on the renderer -- 98-140 ms frames flying low over a
	# forest (Docs/PlanetCost.md 7); the node is hidden anyway (_apply).
	if n == 0:
		if mm.visible_instance_count != 0:
			mm.visible_instance_count = 0
		return
	if mm.instance_count < n or mm.instance_count > n * 4 + 64:
		mm.instance_count = maxi(n * 2, 16)
	var full := buf
	full.resize(mm.instance_count * 12)
	mm.buffer = full
	mm.visible_instance_count = n
