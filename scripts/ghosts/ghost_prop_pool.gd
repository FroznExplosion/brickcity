## ghost_prop_pool.gd
## Which props a district's ghosts are allowed to hide inside, and the mutators that
## deliberately break that rule.
##
## GDD §6. The whole free-play mode list ("Oops! All Lawn Mowers", Multiverse Leak,
## Micro/Mega Horde) is a filter over one prop list — which is only true because
## [PossessablePropData] made props data instead of prefabs. Adding a mutator here is a
## few lines; it would have been a content pass otherwise.
##
## Deterministic: every pick goes through a caller-supplied [RandomNumberGenerator], so a
## seeded contract (`SEED: ARCADE-8942`) reproduces the same room. Never uses global
## randf().
class_name GhostPropPool
extends Resource

enum Mutator {
	NONE,
	OOPS_ALL,          ## every ghost spawns in one specific prop
	MULTIVERSE_LEAK,   ## ignore level tags entirely — tombstones in the arcade
	MICRO_HORDE,       ## light clutter only
	MEGA_HORDE,        ## heavy props only
}

@export var props: Array[PossessablePropData] = []
## District this pool represents — supermarket, neon_arcade, graveyard, suburb.
@export var level_tag: StringName = &""

@export_group("Mutators")
@export var mutator: Mutator = Mutator.NONE
## Which prop OOPS_ALL forces. Empty = the first prop in the list.
@export var oops_all_prop_id: StringName = &""


## Props legal for `ghost_type` under the current mutator. Empty if nothing qualifies.
func candidates(ghost_type: StringName = &"common") -> Array[PossessablePropData]:
	var out: Array[PossessablePropData] = []
	if mutator == Mutator.OOPS_ALL:
		var forced := _forced_prop()
		# Deliberately skips the ghost-type check: "Oops! All Lawn Mowers" means ALL,
		# and a mutator that quietly declined half the roster would read as a bug.
		if forced != null:
			out.append(forced)
		return out

	for p in props:
		if p == null:
			continue
		if not p.accepts_ghost(ghost_type):
			continue
		# Multiverse Leak is exactly the removal of this one check.
		if mutator != Mutator.MULTIVERSE_LEAK and not p.fits_level(level_tag):
			continue
		match mutator:
			Mutator.MICRO_HORDE:
				if p.weight != PossessablePropData.Weight.LIGHT:
					continue
			Mutator.MEGA_HORDE:
				if p.weight != PossessablePropData.Weight.HEAVY:
					continue
			_:
				pass
		out.append(p)
	return out


## Pick one prop. `rng` is required so seeded runs reproduce exactly.
func pick(rng: RandomNumberGenerator, ghost_type: StringName = &"common") -> PossessablePropData:
	var list := candidates(ghost_type)
	if list.is_empty():
		return null
	return list[rng.randi_range(0, list.size() - 1)]


## Props of `ghost_type` at a particular weight. -1 means any weight, i.e. plain
## [method candidates].
func candidates_of_weight(ghost_type: StringName,
		weight: int = -1) -> Array[PossessablePropData]:
	var list := candidates(ghost_type)
	if weight < 0:
		return list
	var out: Array[PossessablePropData] = []
	for p in list:
		if p.weight == weight:
			out.append(p)
	return out


## Pick a prop of the weight this archetype wants, falling back to any legal prop.
##
## A PREFERENCE, not a filter, and the fallback is the whole reason this exists as its own
## call. The three commons are supposed to be different silhouettes — a medium crate walking at
## you, a ball of light clutter, a medium cylinder — but a district is content, and a supermarket
## that happens to ship no light props must still be able to spawn a thrower rather than
## silently spawning nothing. Weight decides what it LOOKS like; failing to honour it costs a
## read, not a wave.
##
## The `ghost_type` filter above it is the hard rule: a prop tagged
## [member PossessablePropData.allowed_ghost_types] = ["exploder"] belongs to exploders only,
## which is how the beds keep the cylinder off every other archetype without any code knowing
## what a cylinder is.
func pick_for(rng: RandomNumberGenerator, archetype: BaseGhost.Archetype
		= BaseGhost.Archetype.MELEE) -> PossessablePropData:
	var ghost_type := BaseGhost.archetype_name(archetype)
	var wanted := BaseGhost.preferred_weight(archetype)
	var list := candidates_of_weight(ghost_type, wanted)
	if list.is_empty():
		list = candidates(ghost_type)
	if list.is_empty():
		# Last resort: ignore the type tags too. A mutator narrows what ghosts WEAR, and it
		# must never quietly delete an archetype from the roster — MICRO_HORDE ("light clutter
		# only") against a medium-cylinder exploder prop would otherwise mean the wave silently
		# contains no exploders, which reads as a spawning bug rather than as a mutator.
		list = candidates_any()
	if list.is_empty():
		return null
	return list[rng.randi_range(0, list.size() - 1)]


## Every prop the mutator and the level tag allow, whatever ghost type it was tagged for.
func candidates_any() -> Array[PossessablePropData]:
	# OOPS_ALL already ignores the ghost-type check by design, so its own answer IS this one —
	# and rebuilding the list here would quietly re-open the roster it exists to close.
	if mutator == Mutator.OOPS_ALL:
		return candidates(&"common")
	var out: Array[PossessablePropData] = []
	for p in props:
		if p != null and _passes_filters(p):
			out.append(p)
	return out


## The mutator + level-tag half of [method candidates], without the ghost-type check.
func _passes_filters(p: PossessablePropData) -> bool:
	if mutator != Mutator.MULTIVERSE_LEAK and not p.fits_level(level_tag):
		return false
	match mutator:
		Mutator.MICRO_HORDE:
			return p.weight == PossessablePropData.Weight.LIGHT
		Mutator.MEGA_HORDE:
			return p.weight == PossessablePropData.Weight.HEAVY
		_:
			return true


func _forced_prop() -> PossessablePropData:
	if props.is_empty():
		return null
	if oops_all_prop_id == &"":
		return props[0]
	for p in props:
		if p != null and p.prop_id == oops_all_prop_id:
			return p
	return props[0]
