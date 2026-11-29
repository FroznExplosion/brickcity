## td_repair.gd — between-round repair, rationed by tokens.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## ─── Why tokens rather than a free repair-all ───────────────────────────────────────────
##
## Free instant repair between rounds deletes the whole repair economy: nothing carries over,
## so nothing that happened to the line last round matters this round. Making the player walk
## to each tower and hold a button is worse — it is the highest-value action in the game and
## also the least interesting one, which is the mistake this genre keeps making.
##
## A token is neither. It is a unit of repair CAPACITY, spent automatically at the end of a
## round and then still there next round. Buying one is a permanent upgrade to how much of a
## bad round you can absorb, and running out is the thing that makes a bad round hurt into
## the next one.
##
## ─── The two guardrails ─────────────────────────────────────────────────────────────────
##
## [member max_tokens] must stay BELOW the number of towers a player owns, or enough tokens
## solve repair forever and the decision evaporates. Partial coverage is what keeps triage a
## real choice. And [member restore_fraction] is deliberately not 1.0: tokens handle the
## catastrophes, scrap handles the chip damage, and heavy damage still costs something.
##
## Order is lowest health first, PREDICTABLY. Weighting by which lane is hot would be
## cleverer and would read as a bug — a player who watched a token skip the tower they were
## looking at has been lied to by their own upgrade. [method pin] is the override, because the
## player is allowed to know something the triage does not.
class_name TDRepair
extends Node

signal repaired(item: TDDamageable, amount: float)
## A round-end pass finished. `skipped` is what needed repair and did not get it — the number
## the player is meant to feel.
signal pass_complete(repaired_count: int, skipped: int)
signal tokens_changed(tokens: int)
## `reason` is one of &"max", &"cost", &"undamaged", &"delegate", &"failed".
signal refused(reason: StringName)

## Repairs granted per round-end pass. Persistent: a pass does not consume them.
@export var tokens: int = 2
## Hard ceiling. Keep it below the tower count the level expects — see the class comment.
@export var max_tokens: int = 4
## How much of maximum health a token restores.
@export_range(0.0, 1.0, 0.05) var restore_fraction: float = 0.6
## Scrap for one more token, through [method buy_token].
@export var token_price: float = 200.0
## Which purse a token and a paid repair come out of. Default is [TDBuilder]'s main one, which is
## the only one a project with a single currency has.
@export var currency: StringName = TDBuilder.MAIN
## Scrap per point of health for a manual mid-round repair.
@export var scrap_per_health: float = 0.5
## Ignore anything already above this — a scratch is not worth a token.
@export_range(0.0, 1.0, 0.05) var damaged_below: float = 0.95

var field: TDField
## Optional. Set it and the round-end pass runs itself on [signal TDWaveDirector.round_cleared].
var director: TDWaveDirector

var _pinned: Array[TDDamageable] = []


func _ready() -> void:
	if field == null:
		field = _find_field()
	if director != null and not director.round_cleared.is_connected(_on_round_cleared):
		director.round_cleared.connect(_on_round_cleared)


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func _on_round_cleared(_index: int) -> void:
	run_pass()


# ---------------------------------------------------------------------------------- pins

## Repair this one before the triage gets a say. The player's override on a rule that is
## deliberately too simple to be right every time.
func pin(item: TDDamageable) -> void:
	if item != null and is_instance_valid(item) and not _pinned.has(item):
		_pinned.append(item)


func unpin(item: TDDamageable) -> void:
	_pinned.erase(item)


func toggle_pin(item: TDDamageable) -> bool:
	if is_pinned(item):
		unpin(item)
		return false
	pin(item)
	return true


func is_pinned(item: TDDamageable) -> bool:
	return _pinned.has(item)


func pinned() -> Array[TDDamageable]:
	_pinned = _pinned.filter(func(i: TDDamageable) -> bool:
		return is_instance_valid(i) and not i.is_destroyed())
	return _pinned


# --------------------------------------------------------------------------------- queue

## Everything that would be repaired, worst first, pinned items ahead of the rest.
##
## The full list, not just what the tokens cover — a HUD needs to draw the ones that will be
## left out, which is the whole point of rationing.
func queue() -> Array[TDDamageable]:
	var out: Array[TDDamageable] = []
	if field == null:
		return out
	var pins := pinned()
	for b in field.blockers():
		if not _needs_repair(b):
			continue
		out.append(b)
	out.sort_custom(func(a: TDDamageable, b: TDDamageable) -> bool:
		var pa := pins.has(a)
		var pb := pins.has(b)
		if pa != pb:
			return pa
		return a.health_fraction() < b.health_fraction())
	return out


func _needs_repair(item: TDDamageable) -> bool:
	if item == null or not is_instance_valid(item) or item.is_destroyed() or item.is_preview():
		return false
	# A delegated pool owns its own healing rules ([method TDDamageable.repair] returns 0), so
	# offering it a token would burn one on nothing. Objectives are the usual delegate case;
	# towers run the module's float and repair normally.
	if item.has_delegate():
		return false
	return item.health_fraction() < damaged_below


## What the pass will actually reach, given the tokens in hand.
func covered() -> Array[TDDamageable]:
	return queue().slice(0, maxi(tokens, 0))


## What it will not.
func skipped() -> Array[TDDamageable]:
	return queue().slice(maxi(tokens, 0))


# ---------------------------------------------------------------------------------- work

## Run the round-end pass. Tokens are capacity, not currency: this spends none of them.
func run_pass() -> int:
	var q := queue()
	var budget := maxi(tokens, 0)
	var done := 0
	for i in mini(budget, q.size()):
		if _restore(q[i], q[i].total_max() * restore_fraction) > 0.0:
			done += 1
	var left := maxi(q.size() - budget, 0)
	pass_complete.emit(done, left)
	return done


## Buy one more permanent token out of a builder's purse.
func buy_token(builder: TDBuilder) -> bool:
	if builder == null or tokens >= max_tokens:
		refused.emit(&"max" if tokens >= max_tokens else &"failed")
		return false
	if builder.balance(currency) < token_price:
		refused.emit(&"cost")
		return false
	builder.add_resources(-token_price, currency)
	tokens += 1
	tokens_changed.emit(tokens)
	return true


## Full price for topping one item up right now, mid-round, out of scrap. The overflow valve:
## tokens are the free budget, money buys whatever they did not cover.
func repair_cost(item: TDDamageable) -> float:
	if not _needs_repair(item):
		return 0.0
	return (item.total_max() - item.health()) * scrap_per_health


## Pay to repair `item` to full. Returns health restored, 0 refused.
func repair_paid(item: TDDamageable, builder: TDBuilder) -> float:
	if builder == null:
		refused.emit(&"failed")
		return 0.0
	if item != null and is_instance_valid(item) and item.has_delegate():
		refused.emit(&"delegate")
		return 0.0
	if not _needs_repair(item):
		refused.emit(&"undamaged")
		return 0.0
	var cost := repair_cost(item)
	if builder.balance(currency) < cost:
		refused.emit(&"cost")
		return 0.0
	var got := _restore(item, item.total_max())
	# Charged on what was actually restored, so a rounding difference between the quote and
	# the repair can never bill the player for health they did not get.
	if got <= 0.0:
		return 0.0
	builder.add_resources(-minf(cost, got * scrap_per_health), currency)
	return got


func _restore(item: TDDamageable, amount: float) -> float:
	if item == null or not is_instance_valid(item):
		return 0.0
	var got := item.repair(amount)
	if got > 0.0:
		repaired.emit(item, got)
	return got
