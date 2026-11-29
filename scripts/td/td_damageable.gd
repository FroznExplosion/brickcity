## td_damageable.gd — shared health behaviour for the things a defense wave attacks.
##
## Base class for [TDObjective] and [TDBlocker]. Part of the portable tower-defense module
## (res://scripts/td/README.md).
##
## Health is deliberately built in AND delegable. The module has to work in a project with
## no combat system at all, so it carries a plain float pool; but this project already has a
## layered [code]HealthPool[/code] driving elements, status effects and the shatter pipeline,
## and a second competing health number on the Ecto-Rig would be a bug farm.
##
## So: if a child node quacks like a health pool — [code]apply_impact[/code],
## [code]is_dead[/code], and a [code]died[/code] signal — this delegates to it and its own
## float is never touched. Duck-typed rather than statically referenced, because naming
## [code]HealthPool[/code] here would drag this project's whole combat tree into every reuse.
class_name TDDamageable
extends Node3D

## `amount` is what was actually applied, after any delegate's own resistances.
signal damaged(amount: float, fraction_left: float)
signal destroyed
signal repaired(amount: float, fraction_left: float)

## Marks a node as a build-preview stand-in rather than a real placement.
##
## Set BEFORE the node enters the tree, because registration happens in `_ready`. A preview
## is built by the same factory as the real thing, so without this it registers as a genuine
## blocker under the crosshair — and then the spacing rule rejects every placement as "too
## close", to a tower the player has not built yet.
const PREVIEW_META := &"td_preview"

@export var max_health: float = 500.0
## Ignored while a health delegate is present.
@export var invulnerable: bool = false

var _health: float = -1.0
var _delegate: Node = null
var _dead: bool = false
var _delegate_max_cache: float = 0.0


func _ready() -> void:
	_find_delegate()
	# A health pool is very often parented AFTER the objective is placed — that is the
	# natural order when a level builds the objective first and then equips it. Scanning
	# only at _ready silently missed those and left the objective on a fallback float it was
	# never given a value for, which reads as a rig sitting at 0% before anything hit it.
	child_entered_tree.connect(_on_child_entered)
	if _health < 0.0:
		_health = max_health


func _on_child_entered(c: Node) -> void:
	if not has_delegate() and _quacks_like_health(c):
		set_health_delegate(c)


## First child that quacks like a health pool.
func _find_delegate() -> void:
	for c in get_children():
		if _quacks_like_health(c):
			set_health_delegate(c)
			return


## A preview never registers with the field, never blocks, never shoots and never takes
## damage — it is a picture of a decision, not the decision.
func is_preview() -> bool:
	return has_meta(PREVIEW_META)


## Mark as a preview. Must be called before the node is added to the tree.
func mark_preview() -> void:
	set_meta(PREVIEW_META, true)


func _quacks_like_health(c: Node) -> bool:
	return c.has_method("apply_impact") and c.has_method("is_dead") \
		and c.has_method("total_current") and c.has_signal("died")


func set_health_delegate(n: Node) -> void:
	if _delegate == n:
		return
	if _delegate != null and _delegate.died.is_connected(_on_delegate_died):
		_delegate.died.disconnect(_on_delegate_died)
	_delegate = n
	if _delegate != null and not _delegate.died.is_connected(_on_delegate_died):
		_delegate.died.connect(_on_delegate_died)
	_delegate_max_cache = _delegate_total()
	# A pool attached while entering the tree has not run its own _ready yet, so its layers
	# are still empty and that read comes back 0. Re-take it once the frame settles.
	if _delegate_max_cache <= 0.0:
		_snapshot_delegate_max.call_deferred()


func _snapshot_delegate_max() -> void:
	if has_delegate() and _delegate_max_cache <= 0.0:
		_delegate_max_cache = _delegate_total()


## Re-take the delegate's maximum after something changed it from outside — a difficulty
## setting, an upgrade, a level being retuned mid-session.
##
## Needed because the snapshot is deliberately taken ONCE when the delegate attaches: a layered
## pool reports only its current total, so a fraction computed against a live read would always
## be 1.0. The cost of that is a maximum changed behind its back leaves every fraction wrong
## until this is called, and [method set_health_delegate] cannot be reused for it — it returns
## early when handed the delegate it already has.
func refresh_delegate_max() -> void:
	if has_delegate():
		_delegate_max_cache = _delegate_total()
		_dead = _delegate.is_dead()


func has_delegate() -> bool:
	return _delegate != null and is_instance_valid(_delegate)


## Returns how much was actually taken off — 0 when already dead or invulnerable, so a
## caller can tell "I hit it" from "I wasted a swing".
func take_damage(amount: float, element_id: StringName = &"") -> float:
	if _dead or amount <= 0.0:
		return 0.0
	if has_delegate():
		var before := _delegate_total()
		_delegate.apply_impact(amount, element_id)
		var taken: float = maxf(before - _delegate_total(), 0.0)
		if taken > 0.0:
			damaged.emit(taken, health_fraction())
		return taken
	if invulnerable:
		return 0.0
	var applied: float = minf(amount, _health)
	_health -= applied
	damaged.emit(applied, health_fraction())
	if _health <= 0.0:
		_die()
	return applied


func repair(amount: float) -> float:
	if _dead or amount <= 0.0 or has_delegate():
		return 0.0     # a delegate owns its own healing rules; do not fight them
	var applied: float = minf(amount, max_health - _health)
	_health += applied
	if applied > 0.0:
		repaired.emit(applied, health_fraction())
	return applied


func health_fraction() -> float:
	if has_delegate():
		var m := _delegate_max()
		return clampf(_delegate_total() / m, 0.0, 1.0) if m > 0.0 else 0.0
	return clampf(_health / max_health, 0.0, 1.0) if max_health > 0.0 else 0.0


func health() -> float:
	return _delegate_total() if has_delegate() else _health


## The most this can hold, whether that is the built-in float or a delegate's snapshot. What
## a cost expressed as "a percentage of the rig" has to be computed against — the raw
## [member max_health] is meaningless the moment a delegate is present.
func total_max() -> float:
	return _delegate_max() if has_delegate() else max_health


func is_destroyed() -> bool:
	if has_delegate():
		return _delegate.is_dead()
	return _dead


func _delegate_total() -> float:
	if not has_delegate() or not _delegate.has_method("total_current"):
		return 0.0
	return _delegate.total_current()


## Snapshotted when the delegate is attached, not read live: a layered pool reports only its
## CURRENT total, so a fraction computed against a live read would always be 1.0.
func _delegate_max() -> float:
	return _delegate_max_cache


func _die() -> void:
	if _dead:
		return
	_dead = true
	_health = 0.0
	destroyed.emit()


func _on_delegate_died() -> void:
	if _dead:
		return
	_dead = true
	destroyed.emit()
