## td_stasis.gd — a time bubble. Buys the player a moment they did not have.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## ─── What this is for ───────────────────────────────────────────────────────────────────
##
## Blocking in this module is binary: a barricade holds completely until it holds not at all
## (spec, locked decisions). That keeps a lane predictable enough to be worth placing a turret
## on, and it means a breakthrough arrives as an event rather than a slope. The genre's usual
## answer — pre-place towers at the objective as insurance — is dead capital: scrap parked at
## the rig is scrap not at the front, which makes the breakthrough likelier, so the hedge that
## would have saved you is also the play that dooms you.
##
## So nothing is pre-placed. Instead the player BUYS A BUILD PHASE at the moment they need
## one, and pays for it in the only currency they still have while losing.
##
## ─── Three decisions worth not re-litigating ────────────────────────────────────────────
##
## **It freezes towers too.** A bubble that stopped only the wave would be a stretch of free
## tower DPS, and players would fire it while WINNING. Freezing both makes it strictly a
## building tool. [TDTurret.use_time_source] is the other half of that.
##
## **It costs objective health, not money.** Money fails exactly when it is needed: you are
## poorest while losing, which is the anti-comeback economy this whole layer exists to undo.
## Health is the one resource a losing player still has, and spending it converts a certain
## total loss into a graded partial one. It is self-limiting too, being the same pool the wave
## is already draining — and a cost that would kill the objective is refused outright, so the
## panic button can never be the thing that loses the level.
##
## **It triggers from anywhere.** A bubble you had to run to would spend its own window on the
## running, and the player would arrive with nothing built. Triggering early is safe but burns
## the window; triggering late keeps it but risks the wall. That is the decision.
##
## ─── The same node is the player's panic ability ────────────────────────────────────────
##
## A cooldown-gated partial slow the player carries is the same mechanism with different
## numbers: [member time_scale] 0.15 instead of 0, a [member cooldown] instead of a health
## price, and [member follow] pointing at the player so the bubble lands where they are. It
## is deliberately CONTROL rather than damage — a damage ability has to be retuned against
## every round's enemy health and ends up either useless or dominant, while bought time buys
## exactly what a player in trouble lacks and never power-creeps. See the README preset.
class_name TDStasis
extends Node3D

## Fired on a successful trigger. `cost` is the health actually taken off the objective.
signal activated(cost: float)
signal expired
## `reason` is one of &"active", &"cooldown", &"round_used", &"health", &"no_objective".
signal refused(reason: StringName)

## Metres of effect. 0 or less means the whole field, which is what a level with one
## objective usually wants.
@export var radius: float = 14.0
@export var duration: float = 20.0
## Delta multiplier inside the bubble. 0 is a full freeze; 0.15 is the player-ability slow.
@export_range(0.0, 1.0, 0.01) var time_scale: float = 0.0
## False leaves towers running at full speed — see the class comment for why that is a trap
## for the pylon, and fine for a player slow that is meant to help the towers.
@export var affects_towers: bool = true

## Which objective pays and, unless [member follow] is set, where the bubble is centred.
## Empty picks the nearest live critical objective.
@export var objective_id: StringName = &""

## Fraction of the paying objective's maximum taken per use, escalating across the NIGHT.
## The last entry repeats forever.
##
## Escalation is what stops the bubble becoming the whole game: turtling at the rig and
## buying a build phase every round bleeds the player out without needing a rule that says
## "you may not turtle".
@export var cost_fractions: PackedFloat32Array = PackedFloat32Array([0.04, 0.08, 0.16, 0.32])
## 0 or less means no per-round limit.
@export var max_uses_per_round: int = 1
## Seconds before it can be used again. The player-ability dial; a pylon prices itself in
## health instead and leaves this at 0.
@export var cooldown: float = 0.0

var field: TDField
## Optional. When set the bubble is centred on this node instead of the objective — a player
## carrying the ability rather than a pylon bolted to the rig.
var follow: Node3D

var _left: float = 0.0
var _cool: float = 0.0
var _uses_tonight: int = 0
var _uses_this_round: int = 0


func _ready() -> void:
	if field == null:
		field = _find_field()
	if field != null:
		field.register_stasis(self)


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func _exit_tree() -> void:
	if field != null:
		field.unregister_stasis(self)


# ---------------------------------------------------------------------------------- state

func is_active() -> bool:
	return _left > 0.0


func time_left() -> float:
	return maxf(_left, 0.0)


func cooldown_left() -> float:
	return maxf(_cool, 0.0)


func uses_tonight() -> int:
	return _uses_tonight


func uses_this_round() -> int:
	return _uses_this_round


## Call at the top of every round. The per-round allowance resets; the escalating price does
## NOT — that is the difference between "one per round" and "cheap forever".
func reset_round() -> void:
	_uses_this_round = 0


## Where the bubble sits. The objective by default, because that is where a fallback line has
## to be built; [member follow] overrides it for a carried ability.
func center() -> Vector3:
	if follow != null and is_instance_valid(follow):
		return follow.global_position
	var o := paying_objective()
	return o.global_position if o != null else global_position


## Which objective is charged. Named by id when the level says so, otherwise the nearest live
## CRITICAL one — Sub-Anchors are the things a player is allowed to lose, so they are not
## allowed to fund a comeback either.
func paying_objective() -> TDObjective:
	if field == null:
		return null
	if not objective_id.is_empty():
		var named := field.objective_by_id(objective_id)
		return named if named != null and not named.is_destroyed() else null
	var best: TDObjective = null
	var best_d := INF
	for o in field.objectives():
		if not is_instance_valid(o) or o.is_destroyed() or not o.critical:
			continue
		var d := o.global_position.distance_squared_to(global_position)
		if d < best_d:
			best_d = d
			best = o
	return best


## What the NEXT use costs in health. Rises with uses across the night, then holds at the last
## entry rather than running off the end of the table.
func next_cost() -> float:
	var o := paying_objective()
	if o == null or cost_fractions.is_empty():
		return 0.0
	var i := mini(_uses_tonight, cost_fractions.size() - 1)
	return cost_fractions[i] * o.total_max()


## Why a trigger would be refused, or empty when it would work.
func refusal() -> StringName:
	if is_active():
		return &"active"
	if _cool > 0.0:
		return &"cooldown"
	if max_uses_per_round > 0 and _uses_this_round >= max_uses_per_round:
		return &"round_used"
	var o := paying_objective()
	if o == null:
		return &"no_objective"
	# Strictly less, so the button can never be what loses the level. A cost that would take
	# the rig to exactly zero is the same defeat as letting the wave do it, arrived at faster.
	if next_cost() >= o.health():
		return &"health"
	return &""


func can_trigger() -> bool:
	return refusal().is_empty()


## Spend the price and start the bubble. Returns the health actually paid, or -1 refused.
func trigger() -> float:
	var why := refusal()
	if not why.is_empty():
		refused.emit(why)
		return -1.0

	var o := paying_objective()
	var want := next_cost()
	# Charged through the ordinary damage path so an objective running a layered health pool
	# takes it by that pool's own rules, and so a HUD's existing damage hooks light up. The
	# rig visibly lurching is the feedback that this was not free.
	var paid := o.take_damage(want) if want > 0.0 else 0.0

	_left = duration
	_cool = cooldown
	_uses_tonight += 1
	_uses_this_round += 1
	activated.emit(paid)
	return paid


## End it early. Costs nothing back — the price bought the option, not the seconds.
func cancel() -> void:
	if not is_active():
		return
	_left = 0.0
	expired.emit()


# ----------------------------------------------------------------------------------- tick

## REAL time. A bubble that ticked on its own dilated delta would never end, and one that
## ticked on the host's would stall whenever the host stalled the level for something else.
func _process(delta: float) -> void:
	if _cool > 0.0:
		_cool = maxf(_cool - delta, 0.0)
	if _left <= 0.0:
		return
	_left -= delta
	if _left <= 0.0:
		_left = 0.0
		expired.emit()


## The multiplier this bubble applies to `node`. 1.0 means untouched — inactive, out of
## range, or a tower this bubble is set to leave alone.
##
## Combined by [method TDField.stasis_scale_at], which takes the strongest slow rather than
## the product: bubbles are places, not stacking effects.
func scale_for(node: Node3D) -> float:
	if _left <= 0.0 or not is_instance_valid(node):
		return 1.0
	if node is TDBlocker and not affects_towers:
		return 1.0
	if radius > 0.0:
		var c := center()
		var d := Vector3(node.global_position.x - c.x, 0.0,
			node.global_position.z - c.z).length()
		if d > radius:
			return 1.0
	return time_scale
