class_name GunInstance
extends Node3D
## The gun as it exists in the world / in hands. Owns the assembled part tree,
## the rolled stats, and the presentation hooks the weapon controller calls:
##   play_reload()                     -> receiver's reload clip
##   play_shot_effects(hit_point)      -> barrel's sound + flash + trail
## Stats/rarity are carried opaquely; their model lives in the stats spec.

var gun_seed: int = 0
var rarity: int = 1
var gun_name: String = ""
## The element its rounds carry (Elements), or &"" for a kinetic gun.
var element_id: StringName = &""
var stats: Dictionary[StringName, float] = {}
var recipe: Dictionary = {}
var weapon_class: WeaponClass
## Its kind (COMBAT_DESIGN 7.8): &"light", &"heavy", or empty (a gun no one chose a
## kind for, which is a light one). HitReaction reads it.
var archetype: StringName:
	get:
		return weapon_class.archetype if weapon_class != null else &""
var tier: int = 1
var active_effects: PackedStringArray = PackedStringArray()
## Its alt-fire (GunAltFire), &"" for none, and whether the player has it in that mode
## (held reload flips it; GunController reads it). Kept on the gun, so a swap keeps it.
var alt_fire: StringName = &""
## Its trigger, pellets and charge (GunFireMode); empty fires as guns always have.
var fire: Dictionary = {}
var alt_mode := false
var merges: Array[MergeRule] = []
## What it was made from: dropped on the floor, it becomes a WorldGunPickup of this.
var result: GunGenerator.Result

var _model_root: Node3D
var _muzzle_point: Node3D
var _receiver_anim: AnimationPlayer
var _shot_audio: AudioStreamPlayer3D
## Muzzle flashes and bullet trails alive at once, over every gun. Each shot
## instantiates its barrel's scene; a fight of fast guns had no ceiling. Past
## it the oldest is freed early. No barrel sets either scene yet (2026-10-25):
## this is in place before one does.
const MAX_FLASHES := 12
const MAX_TRAILS := 32
static var _live_flashes: Array[Node] = []
static var _live_trails: Array[Node] = []

var _receiver_def: GunReceiverDef
var _barrel_def: GunBarrelDef

var current_skin: GunSkinDef


static func create(library: GunPartLibrary, gen_seed: int = -1,
		skin_library: GunSkinLibrary = null) -> GunInstance:
	return from_result(GunGenerator.generate(library, gen_seed), skin_library)


static func from_result(p_result: GunGenerator.Result,
		skin_library: GunSkinLibrary = null) -> GunInstance:
	var gun := GunInstance.new()
	gun.result = p_result
	gun.gun_seed = p_result.seed
	gun.rarity = p_result.rarity
	gun.gun_name = p_result.gun_name
	gun.element_id = p_result.element_id
	gun.stats = p_result.stats
	gun.recipe = p_result.recipe
	gun.weapon_class = p_result.weapon_class
	gun.tier = p_result.tier
	gun.active_effects = p_result.active_effects
	gun.alt_fire = p_result.alt_fire
	gun.fire = p_result.fire
	gun.merges = p_result.merges
	gun.name = "Gun_%d" % p_result.seed

	gun._receiver_def = p_result.recipe.get(GunPartDef.Slot.BODY) as GunReceiverDef
	gun._barrel_def = p_result.recipe.get(GunPartDef.Slot.BARREL) as GunBarrelDef

	gun._model_root = GunAssembler.assemble(p_result.recipe)
	if gun._model_root != null:
		gun.add_child(gun._model_root)
		gun._cache_muzzle()
		gun._cache_receiver_anim()
		gun._setup_shot_audio()
		# Manufacturer tint pass: the body's brand picks the default skin.
		if skin_library != null:
			var brand: StringName = (p_result.recipe[GunPartDef.Slot.BODY]
				as GunPartDef).manufacturer
			gun.apply_skin(skin_library.default_for(brand))
	return gun


## Applies (or swaps) a cosmetic skin across all parts. Idempotent; safe to
## call any time, including on already-skinned guns.
func apply_skin(skin: GunSkinDef) -> void:
	if skin == null or _model_root == null:
		return
	current_skin = skin
	GunSkinApplier.apply(_model_root, skin)


# ------------------------------------------------------------------ reload --

## Plays the receiver's reload clip. Returns its length in seconds so the
## weapon controller can time the ammo refill (0.0 if unavailable).
func play_reload() -> float:
	return play_receiver_animation(&"reload")


## Plays a logical receiver clip (&"reload", &"equip", &"inspect"...), resolved
## through the receiver def so clip names never leak into game code.
func play_receiver_animation(logical_name: StringName) -> float:
	if _receiver_anim == null:
		return 0.0
	var clip := StringName()
	if _receiver_def != null:
		if logical_name == &"reload":
			clip = _receiver_def.reload_animation
		else:
			clip = _receiver_def.extra_animations.get(logical_name, StringName())
	if clip == StringName():
		clip = logical_name # Fallback: logical name == clip name.
	if not _receiver_anim.has_animation(clip):
		push_warning("GunInstance: receiver has no animation '%s'." % clip)
		return 0.0
	_receiver_anim.play(clip)
	return _receiver_anim.get_animation(clip).length


## Safely interrupts a reload/inspect: snaps sockets back to rest pose via the
## RESET animation if the receiver GLB exports one, else just stops playback.
func cancel_animation() -> void:
	if _receiver_anim == null:
		return
	if _receiver_anim.has_animation(&"RESET"):
		_receiver_anim.play(&"RESET")
	else:
		_receiver_anim.stop()


# -------------------------------------------------------------------- shot --

## Barrel-defined presentation for one shot: sound at the muzzle, muzzle flash,
## and a trail toward hit_point (skipped if hit_point is not provided).
## Ballistics/damage stay in the weapon controller; this is presentation only.
func play_shot_effects(hit_point: Variant = null) -> void:
	if _barrel_def == null:
		return
	if _shot_audio != null and _barrel_def.shoot_sound != null:
		_shot_audio.pitch_scale = randf_range(
			_barrel_def.pitch_range.x, _barrel_def.pitch_range.y)
		_shot_audio.play()
	_spawn_muzzle_flash()
	if hit_point is Vector3:
		_spawn_trail(hit_point)


func get_muzzle_point() -> Node3D:
	return _muzzle_point if _muzzle_point != null else _model_root


func get_muzzle_position() -> Vector3:
	return get_muzzle_point().global_position


func describe() -> String:
	var lines: Array[String] = [
		"%s  [%s]" % [gun_name, GunGenerator.RARITY_NAMES[rarity - 1]],
		"seed: %d" % gun_seed,
	]
	for slot: int in recipe:
		var def := recipe[slot] as GunPartDef
		lines.append("  %s: %s" % [
			GunPartDef.Slot.keys()[slot].to_lower(), def.id])
	for key: StringName in stats:
		lines.append("  %s = %.2f" % [key, stats[key]])
	if not active_effects.is_empty():
		lines.append("  effects: %s" % ", ".join(active_effects))
	for m: MergeRule in merges:
		lines.append("  merge: %s  (%s + %s)" % [m.bonus_effect, m.effect_a, m.effect_b])
	return "\n".join(lines)


# --------------------------------------------------------------- internals --

func _spawn_muzzle_flash() -> void:
	if _barrel_def.muzzle_flash_scene == null:
		return
	_make_room(_live_flashes, MAX_FLASHES)
	var flash := _barrel_def.muzzle_flash_scene.instantiate()
	_live_flashes.append(flash)
	get_muzzle_point().add_child(flash)
	if flash.has_method(&"flash"):
		flash.call(&"flash")
	elif flash is GPUParticles3D:
		var p := flash as GPUParticles3D
		p.one_shot = true
		p.emitting = true
		get_tree().create_timer(p.lifetime + 0.1).timeout.connect(p.queue_free)
	# Otherwise the scene is trusted to clean itself up.


func _spawn_trail(hit_point: Vector3) -> void:
	if _barrel_def.bullet_trail_scene == null:
		return
	_make_room(_live_trails, MAX_TRAILS)
	var trail := _barrel_def.bullet_trail_scene.instantiate()
	_live_trails.append(trail)
	# Trails live in world space, not under the (moving) gun.
	get_tree().current_scene.add_child(trail)
	if trail.has_method(&"setup"):
		trail.call(&"setup", get_muzzle_position(), hit_point)
	elif trail is Node3D:
		(trail as Node3D).global_position = get_muzzle_position()


## Drop the freed from `live`, then free the oldest until one more fits `cap`.
static func _make_room(live: Array[Node], cap: int) -> void:
	for i in range(live.size() - 1, -1, -1):
		if not is_instance_valid(live[i]) or live[i].is_queued_for_deletion():
			live.remove_at(i)
	while live.size() >= cap:
		var old: Node = live.pop_front()
		old.queue_free()


func _cache_muzzle() -> void:
	# Deepest socket_muzzle in the tree = end of the barrel chain (a muzzle
	# attachment's own socket beats the barrel's).
	var best: Node3D = null
	var best_depth := -1
	for node in _model_root.find_children("socket_muzzle*", "Node3D", true, false):
		var depth := 0
		var cur: Node = node
		while cur != _model_root and cur != null:
			depth += 1
			cur = cur.get_parent()
		if depth > best_depth:
			best_depth = depth
			best = node
	_muzzle_point = best


func _cache_receiver_anim() -> void:
	# The receiver instance is the assembly root; its GLB-imported
	# AnimationPlayer carries the reload/equip clips.
	_receiver_anim = _model_root.find_child("AnimationPlayer", true, false) \
		as AnimationPlayer


func _setup_shot_audio() -> void:
	if _barrel_def == null or _barrel_def.shoot_sound == null:
		return
	_shot_audio = AudioStreamPlayer3D.new()
	_shot_audio.name = "ShotAudio"
	_shot_audio.stream = _barrel_def.shoot_sound
	get_muzzle_point().add_child(_shot_audio)
