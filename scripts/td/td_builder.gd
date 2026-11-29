## td_builder.gd — the build phase: a catalog, a currency, placement and refunds.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## Owns the ECONOMY and the PLACEMENT RULES. It does not own input — a bed or a HUD decides
## what a click means and calls [method place]. That split is what lets the same builder sit
## behind a first-person wrench, an RTS cursor, or an AI opponent.
##
## Like [TDSpawner], it never names a class: every catalog entry carries a factory Callable
## that builds the thing. The builder only knows what it costs and whether it fits.
class_name TDBuilder
extends Node

signal built(item: TDDamageable, entry_id: StringName)
signal refunded(entry_id: StringName, amount: float)
## Something the player built was destroyed by the wave and paid out [member salvage_fraction].
signal salvaged(entry_id: StringName, amount: float)
## A tower was blown up by its owner during a breach for [member scuttle_fraction].
signal scuttled(entry_id: StringName, amount: float)
## Emergency scrap granted because a lane opened.
signal bounty_granted(amount: float)
## An already-built item was picked up and set down somewhere else.
signal relocated(item: TDDamageable, from: Vector3, to: Vector3)
## Bought a level. `cost` is what it took.
signal upgraded(item: TDDamageable, level: int, cost: float)
## `reason` is one of &"cost", &"no_selection", &"off_lane", &"too_close", &"occupied",
## &"failed", &"no_breach", &"wreck", &"not_yours".
signal rejected(reason: StringName)
signal resources_changed(amount: float)
## Any purse changed. Fires alongside [signal resources_changed] for the default one, so a HUD
## showing two currencies listens here and one showing the old single number carries on.
signal balance_changed(currency: StringName, amount: float)
signal selection_changed(index: int)
## A rotatable item was dropped and is waiting for its facing to be confirmed.
signal aiming_started(at: Vector3)
signal aiming_changed(yaw: float)
signal aiming_cancelled

## Every purse, `currency id -> amount`. Ids are opaque host [StringName]s; the module never
## learns that one of them is scrap and the other is goo.
##
## ─── Why more than one ───────────────────────────────────────────────────────────────
##
## A second currency is what stops a defense being a single spending queue. With one purse the
## player's whole decision is "what next", and the answer is always whatever is strongest per
## point; with two, income and spending are two different shapes — this project pays SCRAP for
## breaking the furniture a ghost wears and GOO for destroying or trapping the spirit inside it,
## so a line that only shatters props is rich in one and starving in the other, and the defense
## it can afford is exactly the one that created the problem.
##
## Entries name their currency ([method add_entry]); an entry that names none uses
## [constant MAIN], and a host that never mentions currencies at all gets exactly the single
## purse this module always had.
## Seeded with the default purse rather than empty, so the starting balance is set the same way
## whether or not a setter runs at initialisation — which is exactly the kind of engine detail a
## starting value should not depend on.
var wallet: Dictionary = {MAIN: 300.0}

## The currency of an entry that does not name one, and the one [member resources] speaks for.
const MAIN := &""

## The default purse, as a plain number. Every existing caller and every existing test says
## `builder.resources`, and there is no reason for them to stop: it is a projection of
## `wallet[MAIN]`, so there is one copy of the value and the two cannot drift.
var resources: float:
	get:
		return balance(MAIN)
	set(value):
		set_balance(MAIN, value)
## Doc2 §1 puts post-wave scrapping at 50-75%. One dial, because the difference between
## mid-wave and post-wave rates is a decision for the game, not for this module.
@export_range(0.0, 1.0, 0.05) var refund_fraction: float = 0.65

## What a tower pays back when the WAVE destroys it, rather than the player scrapping it.
##
## This is the comeback economy, and it is the answer to the oldest problem in this genre:
## income that correlates with success. Kill-paid scrap gives the player the most money when
## they need it least, so a collapsing front line is also a broke one and there is no second
## act. Here the dead front line IS the fallback budget — it pays out at exactly the moment a
## fallback has to be built.
##
## Deliberately BELOW [member refund_fraction]: if letting a tower die paid as well as pulling
## it out, retreating would be the wrong move and the whole fallback layer would be dead
## content.
@export_range(0.0, 1.0, 0.05) var salvage_fraction: float = 0.40

## What blowing up your own tower during a breach pays back.
##
## Full price by default, because scuttling is not an economic move — it is the panic verb.
## Its cost is that it is only available once a lane is already open ([member
## scuttle_requires_breach]) and that the tower is gone when you might have carried it back
## instead. Carry two, scuttle the rest, run.
@export_range(0.0, 1.0, 0.05) var scuttle_fraction: float = 1.0

## Refuse [method scuttle] unless something is actually through. Off, it is simply a better
## refund and nobody would ever use the worse one.
@export var scuttle_requires_breach: bool = true

## Flat emergency grant when a lane opens, paid once per breach.
##
## Needed because salvage alone arrives too late: when the barricade falls the towers behind
## it are still standing, so nothing has paid out yet — and that is the exact second the
## player has to start building at the objective. Set 0 to turn it off.
@export var breach_bounty: float = 150.0
## Which purse the bounty lands in. The emergency is "a lane is open", and what the player needs
## to buy to answer that is a level design question, not a module one.
@export var breach_bounty_currency: StringName = MAIN
## Minimum gap between placed items, so towers cannot be stacked into one cell.
@export var min_spacing: float = 1.6

## Refuse a spot with a body already standing in it.
##
## Matters because of the stasis bubble: everything in it is frozen, so without this the
## player would happily build a turret in the middle of a stopped crowd — and it would come
## back to a ring of enemies already inside its footprint and die on the first frame time
## resumed. Set 0 to allow it.
@export var min_agent_gap: float = 1.2

## Vertical half-band for [member min_spacing] and [member min_agent_gap]. -1 removes the limit.
##
## Both of those are otherwise infinite columns, so a tower on a bridge refuses to be built
## because of one standing in the street directly below — two placements that share nothing but
## a map coordinate. On a single-floor level the two answers are identical.
@export var height_tolerance: float = 2.5

## Seconds an item is inert after being relocated. See [method TDBlocker.begin_deploy]: this
## is the entire price of moving towers for free, and it runs on real time so a stasis bubble
## cannot skip it.
##
## Deliberately NOT applied to new placements. The bubble exists so a player can build a
## fallback line inside it, and a spin-up on fresh builds would eat the window it was bought
## for; the spin-up is there to price MOVING, which is otherwise free.
@export var move_deploy_time: float = 2.5
## Default lane requirement. Per-entry `requires_lane` overrides it, which is the useful
## case: a barricade is pointless off the route, while a tower may sit anywhere it can see.
@export var require_lane: bool = false

## Take the placement's HEIGHT from the cursor as well as its ground position.
##
## Off by default, and that default is not laziness: an item is built by a factory that has
## already modelled its own vertical offset, so taking only X and Z means a level's barricades
## sit at the height they were designed at whatever the floor raycast returned. On a level with
## one floor those are the same answer.
##
## They stop being the same answer the moment a defense has an upstairs. A build zone on a raised
## platform gets every wall placed at ground level under it — visible instantly, but the quiet
## half is worse: [TDFunnel] rasterises by position, so the elevated zone reports no walls at all
## and the routes the player is watching never change no matter what they build.
@export var place_at_cursor_height: bool = false

## Optional. `func(item: TDBlocker, level: int) -> void` — make the new level MEAN something.
##
## The module moves the number and takes the money; what a level 3 rivet gun actually does is
## content, and naming it here would put this project's turret stats inside a portable module.
## Unset, an upgrade is a number and a badge, which is still a working (if dull) feature.
var upgrade_sink: Callable

var field: TDField
## Where built items are parented. Defaults to the field, which is also what registers them.
var container: Node

## [{id: StringName, name: String, cost: float, factory: Callable,
##   preview: Callable (optional)}]
var _catalog: Array = []
var _selected: int = -1
var _preview: Node3D
## Two-step placement of a rotatable item: dropped, awaiting a facing.
var _aiming: bool = false
var _pending_pos: Vector3 = Vector3.ZERO
var _pending_yaw: float = 0.0


## Meta flag on an item whose cost has already been paid back, by any route. One guard for
## all three of them, because a wreck left standing in the level is still a node with a
## `td_cost` on it — and without this, salvage paying out and then the player walking over to
## scrap the rubble would pay for the same tower twice.
const PAID_META := &"td_paid"


func _ready() -> void:
	if field == null:
		field = _find_field()
	if container == null:
		container = field
	if field != null:
		field.blocker_destroyed.connect(_on_blocker_destroyed)
		field.lane_breached.connect(_on_lane_breached)


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


# --------------------------------------------------------------------------- catalog

## `factory` is `func() -> TDDamageable`. `preview` is optional, `func() -> Node3D`, and
## builds the translucent stand-in shown before the click lands.
## `requires_lane`: -1 inherits [member require_lane], 0 = anywhere, 1 = must cover a lane.
## `rotatable`: placement becomes two steps — drop it, aim, confirm — so a wall can be
## turned to face the way the player wants.
## `upgrades` is the price of each step ABOVE level 1 — `[180, 400]` is a three-level tower.
## Empty means this entry does not upgrade, which is the right answer for a barricade.
## `currency` is which purse it spends from — see [member wallet]. Omitted means the default one,
## which is every entry in a project that only has one.
func add_entry(id: StringName, display_name: String, cost: float, factory: Callable,
		preview: Callable = Callable(), requires_lane: int = -1,
		rotatable: bool = false,
		upgrades: PackedFloat32Array = PackedFloat32Array(),
		currency: StringName = MAIN) -> int:
	_catalog.append({
		"id": id, "name": display_name, "cost": cost,
		"factory": factory, "preview": preview,
		"requires_lane": requires_lane, "rotatable": rotatable,
		"upgrades": upgrades, "currency": currency,
	})
	if _selected < 0:
		select(0)
	return _catalog.size() - 1


func catalog() -> Array:
	return _catalog


func entry(i: int) -> Dictionary:
	return _catalog[i] if i >= 0 and i < _catalog.size() else {}


## The entry an already-built item came from, found through the `td_entry` meta stamped at
## build time. What [method relocate] validates a move against — a wall must still cover a
## lane after it is moved, and a tower still need not.
func entry_by_id(id: StringName) -> Dictionary:
	for e in _catalog:
		if e["id"] == id:
			return e
	return {}


func select(i: int) -> void:
	if i < 0 or i >= _catalog.size() or i == _selected:
		return
	cancel()          # switching item abandons a half-placed one rather than mixing them
	_selected = i
	_clear_preview()
	selection_changed.emit(i)


func selected_index() -> int:
	return _selected


func selected() -> Dictionary:
	return entry(_selected)


func cycle(step: int = 1) -> void:
	if _catalog.is_empty():
		return
	select(posmod(_selected + step, _catalog.size()))


# -------------------------------------------------------------------------- economy

func balance(currency: StringName = MAIN) -> float:
	return float(wallet.get(currency, 0.0))


func set_balance(currency: StringName, amount: float) -> void:
	wallet[currency] = maxf(amount, 0.0)
	if currency == MAIN:
		resources_changed.emit(wallet[currency])
	balance_changed.emit(currency, wallet[currency])


## Pay in, or (with a negative amount) pay out. A purse never goes below zero.
func add_resources(amount: float, currency: StringName = MAIN) -> void:
	set_balance(currency, balance(currency) + amount)


func can_afford(i: int = -1) -> bool:
	var e := entry(i if i >= 0 else _selected)
	return not e.is_empty() and (has_free(e["id"]) or balance(currency_of(e)) >= float(e["cost"]))


# ---------------------------------------------------------------------------- free builds

## Entry id -> how many of it may be built without paying. Read by [method can_afford] and
## [method rejection_at], spent by [method place].
##
## ─── WHY THIS IS NOT JUST HANDING THE PLAYER THE MONEY ───────────────────────────────────
##
## Granting the cost as currency looks equivalent and is not: currency is fungible, so "here is
## a free Deck Cannon" silently becomes "here is 420 scrap, buy whatever you like" — and a
## reward that can be banked, spent on something cheaper, or saved for next round is a different
## reward from the one the player was offered. A between-round draft ("pick two of these four")
## is only a choice if the thing you picked is the thing you get.
##
## It also keeps refunds honest for free: [method _build_at] stamps `td_cost` at ZERO for a free
## build, so scrap/salvage/scuttle pay back a share of what was actually SPENT — nothing — while
## upgrades bought afterwards still add to it and still come back.
var free_builds: Dictionary = {}


## Grant `n` free builds of `id`. Additive, so two draft picks of the same tower stack.
func grant_free(id: StringName, n: int = 1) -> void:
	if n <= 0:
		return
	free_builds[id] = free_count(id) + n


func free_count(id: StringName) -> int:
	return int(free_builds.get(id, 0))


func has_free(id: StringName) -> bool:
	return free_count(id) > 0


## Total free builds outstanding, for a HUD that has to say "2 to place" without knowing of what.
func free_total() -> int:
	var n := 0
	for k: Variant in free_builds:
		n += int(free_builds[k])
	return n


func clear_free() -> void:
	free_builds.clear()


## Spend one. Returns true if a grant covered this build, so the caller skips the charge.
func _take_free(e: Dictionary) -> bool:
	var id := StringName(e.get("id", &""))
	if free_count(id) <= 0:
		return false
	var left := free_count(id) - 1
	if left <= 0:
		free_builds.erase(id)
	else:
		free_builds[id] = left
	return true


## Which purse an entry spends from. Its own, or the default when it named none.
static func currency_of(e: Dictionary) -> StringName:
	return StringName(e.get("currency", MAIN))


## Which purse an already-built item was PAID FOR IN, stamped at build time.
##
## Read off the item rather than off the catalogue, so retuning an entry's currency later cannot
## make an existing tower refund into a purse it never came out of.
static func currency_paid(item: TDDamageable) -> StringName:
	return StringName(item.get_meta(&"td_currency", MAIN)) if item != null else MAIN


## Pay back a fraction of what `item` cost, at most once in its life. Returns what was paid,
## or 0 if this item was never bought here or has already paid out.
# -------------------------------------------------------------------------------- upgrades

## What the next level of `item` costs, or -1 when there is not one.
##
## Priced from the CATALOG entry it was built from, not stored on the tower, so retuning a cost
## changes it for towers already standing rather than only for ones built after the edit.
func upgrade_cost(item: TDDamageable) -> float:
	var b := item as TDBlocker
	if b == null or not is_instance_valid(b) or b.is_destroyed() or not b.can_upgrade():
		return -1.0
	if not b.has_meta(&"td_entry"):
		return -1.0          # not something the player bought; a level's own scenery
	var e := entry_by_id(b.get_meta(&"td_entry"))
	if e.is_empty():
		return -1.0
	var steps: PackedFloat32Array = e.get("upgrades", PackedFloat32Array())
	var step := b.level - 1          # level 1 pays steps[0] to reach 2
	if step < 0 or step >= steps.size():
		return -1.0
	return steps[step]


## Why an upgrade would be refused, or empty when it would work.
func upgrade_rejection(item: TDDamageable) -> StringName:
	var b := item as TDBlocker
	if b == null or not is_instance_valid(b) or b.is_destroyed():
		return &"not_yours"
	if not b.has_meta(&"td_entry"):
		return &"not_yours"
	if not b.can_upgrade():
		return &"max_level"
	var cost := upgrade_cost(b)
	if cost < 0.0:
		return &"max_level"
	if balance(currency_paid(b)) < cost:
		return &"cost"
	return &""


## Buy the next level. Returns what it cost, or -1 refused.
##
## The price is ADDED to the item's `td_cost`, which is the one number every refund path already
## reads — so scrapping, salvaging or scuttling a level-3 tower pays back a share of everything
## that went into it rather than of its base price. Getting that wrong is invisible until a
## player scraps a fully upgraded tower and quietly loses most of what they spent.
func upgrade(item: TDDamageable) -> float:
	var why := upgrade_rejection(item)
	if not why.is_empty():
		rejected.emit(why)
		return -1.0
	var b := item as TDBlocker
	var cost := upgrade_cost(b)
	add_resources(-cost, currency_paid(b))
	b.set_meta(&"td_cost", float(b.get_meta(&"td_cost", 0.0)) + cost)
	b.set_level(b.level + 1)
	# The host decides what the new level DOES. The module moved a number and took the money.
	if upgrade_sink.is_valid():
		upgrade_sink.call(b, b.level)
	upgraded.emit(b, b.level, cost)
	return cost


func _credit_once(item: TDDamageable, fraction: float) -> float:
	if item == null or not is_instance_valid(item):
		return 0.0
	if not item.has_meta(&"td_cost") or item.has_meta(PAID_META):
		return 0.0
	item.set_meta(PAID_META, true)
	var back: float = float(item.get_meta(&"td_cost")) * fraction
	# Back into the purse it came out of. Refunding an energy wall in scrap would be a currency
	# exchange nobody authored, and the cheapest possible exploit: buy in the plentiful one, scrap
	# for the scarce one.
	add_resources(back, currency_paid(item))
	return back


## The wave broke something the player paid for. Fires for every blocker on the field, so the
## `td_cost` check is what separates "a tower I bought" from a barricade the level shipped
## with — a level's own scenery must not pay the player for losing it.
func _on_blocker_destroyed(b: TDBlocker) -> void:
	var back := _credit_once(b, salvage_fraction)
	if back > 0.0:
		salvaged.emit(b.get_meta(&"td_entry", &""), back)


## Paid once per breach, not once per opened edge: one barricade falling can open a whole
## chain of lanes behind it, and the player is not four times better funded because the level
## happened to be authored with four waypoints.
func _on_lane_breached(_blocker: TDBlocker) -> void:
	if breach_bounty <= 0.0:
		return
	add_resources(breach_bounty, breach_bounty_currency)
	bounty_granted.emit(breach_bounty)


## Can the player blow their own towers for full value right now?
func can_scuttle() -> bool:
	if not scuttle_requires_breach:
		return true
	return field != null and field.threat != null and field.threat.is_breached()


## Destroy your own tower for [member scuttle_fraction] of its cost. The retreat verb: what
## you cannot carry back, you cash in.
##
## Returns what it paid, or 0 with [signal rejected] — &"no_breach" when nothing is through
## yet, &"wreck" when the thing is already dead and has therefore already paid its salvage.
func scuttle(item: TDDamageable) -> float:
	if item == null or not is_instance_valid(item):
		return 0.0
	if not can_scuttle():
		rejected.emit(&"no_breach")
		return 0.0
	if item.is_destroyed():
		rejected.emit(&"wreck")
		return 0.0
	var back := _credit_once(item, scuttle_fraction)
	var id: StringName = item.get_meta(&"td_entry", &"")
	item.queue_free()
	scuttled.emit(id, back)
	return back


# ------------------------------------------------------------------------ placement

## Why a placement would be refused, or empty when it would succeed. Lets a HUD colour the
## preview red before the player commits, using exactly the rules [method place] enforces —
## two copies of this logic would drift and lie to the player.
func rejection_at(pos: Vector3) -> StringName:
	var e := selected()
	if e.is_empty():
		return &"no_selection"
	if not has_free(e["id"]) and balance(currency_of(e)) < float(e["cost"]):
		return &"cost"
	return _spot_rejection(e, pos, null)


## The part of the verdict that is about the SPOT rather than the purchase, so a relocation —
## which costs nothing — can run exactly the same rules without a second copy of them.
## `ignore` is the item being moved, which must not count as blocking its own new position.
func _spot_rejection(e: Dictionary, pos: Vector3, ignore: TDDamageable) -> StringName:
	if _too_close(pos, ignore):
		return &"too_close"
	if _crowded(pos):
		return &"occupied"
	if _entry_requires_lane(e) and field != null and field.graph != null:
		var n := field.graph.nearest(pos)
		if int(n["edge"]) < 0 or float(n["distance"]) > _lane_reach(e):
			return &"off_lane"
	return &""


func _entry_requires_lane(e: Dictionary) -> bool:
	var v := int(e.get("requires_lane", -1))
	return require_lane if v < 0 else v > 0


func can_place_at(pos: Vector3) -> bool:
	return rejection_at(pos).is_empty()


## True while a rotatable item has been dropped and is waiting for its facing to be
## confirmed. Input layers use this to know a click means "confirm", not "place another".
func is_aiming() -> bool:
	return _aiming


## Where the pending item was dropped. Only meaningful while [method is_aiming].
func pending_position() -> Vector3:
	return _pending_pos


func pending_yaw() -> float:
	return _pending_yaw


## Turn the pending item to face `dir` (a world direction, usually where the player looks).
func aim_pending(dir: Vector3) -> void:
	if not _aiming:
		return
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length_squared() < 1e-5:
		return
	_pending_yaw = atan2(flat.x, flat.z)
	if _preview != null and is_instance_valid(_preview):
		_preview.rotation.y = _pending_yaw
	aiming_changed.emit(_pending_yaw)


## Commit the pending item at its current facing.
func confirm() -> TDDamageable:
	if not _aiming:
		return null
	_aiming = false
	return _build_at(_pending_pos, _pending_yaw)


## Abandon a pending placement without spending anything.
func cancel() -> void:
	if not _aiming:
		return
	_aiming = false
	_clear_preview()
	aiming_cancelled.emit()


## Build the selected entry at `pos`.
##
## A ROTATABLE entry does not build here: it drops into an aiming state instead, and the
## caller then steers it with [method aim_pending] and commits with [method confirm]. A wall
## whose facing you cannot choose is half a wall — you need to decide which way it presents
## to the lane before it exists.
##
## Returns the item, null while aiming, or null with [signal rejected].
func place(pos: Vector3) -> TDDamageable:
	if _aiming:
		return confirm()
	var e := selected()
	if not e.is_empty() and bool(e.get("rotatable", false)):
		var why := rejection_at(pos)
		if not why.is_empty():
			rejected.emit(why)
			return null
		_aiming = true
		_pending_pos = pos
		update_preview(pos)
		aiming_started.emit(pos)
		return null
	return _build_at(pos, _pending_yaw if _aiming else 0.0)


func _build_at(pos: Vector3, yaw: float) -> TDDamageable:
	var why := rejection_at(pos)
	if not why.is_empty():
		rejected.emit(why)
		return null

	var e := selected()
	var item: TDDamageable = (e["factory"] as Callable).call()
	if item == null:
		rejected.emit(&"failed")
		return null

	# Spend a grant before the purse. Taken HERE, after the factory has actually produced
	# something — a grant consumed by a build that then failed would be gone with nothing
	# standing to show for it, and a draft pick is not something a player can re-earn.
	var was_free := _take_free(e)

	# Remembered on the node so a refund does not need a parallel bookkeeping table that
	# could go stale when something is destroyed by a wave instead of scrapped.
	item.set_meta(&"td_entry", e["id"])
	# ZERO for a free build: every payout path reads this, and refunding the sticker price of
	# something that was given away turns a reward into a scrap printer.
	item.set_meta(&"td_cost", 0.0 if was_free else float(e["cost"]))
	# The purse it was bought with, so every payout later goes back into that one — see
	# `currency_paid`.
	item.set_meta(&"td_currency", currency_of(e))

	var parent: Node = container if container != null else field
	parent.add_child(item)
	# Rotate BEFORE placing: TDBlocker.place_at recomputes lane coverage, and for a long
	# wall the facing is what decides which lanes it actually stands across.
	item.rotation.y = yaw
	var at := Vector3(pos.x, pos.y if place_at_cursor_height else item.global_position.y, pos.z)
	if item is TDBlocker:
		(item as TDBlocker).place_at(at, field.graph if field != null else null)
	else:
		item.global_position = at

	if not was_free:
		add_resources(-float(e["cost"]), currency_of(e))
	_pending_yaw = 0.0
	_clear_preview()
	built.emit(item, e["id"])
	return item


## Why moving `item` to `pos` would be refused, or empty when it would work.
##
## Runs the placement rules and NOT the purchase ones: a relocation costs no scrap, so a
## player who is broke — which, during a breakthrough, is most of them — can still pull the
## line back. That is the point of the verb.
func relocation_rejection(item: TDDamageable, pos: Vector3) -> StringName:
	if item == null or not is_instance_valid(item):
		return &"failed"
	if item.is_destroyed():
		return &"wreck"
	if not item.has_meta(&"td_entry"):
		return &"not_yours"
	var e := entry_by_id(item.get_meta(&"td_entry"))
	if e.is_empty():
		return &"not_yours"
	return _spot_rejection(e, pos, item)


func can_relocate_to(item: TDDamageable, pos: Vector3) -> bool:
	return relocation_rejection(item, pos).is_empty()


## Pick something up and set it down somewhere else, free, at the cost of
## [member move_deploy_time] seconds of being inert.
##
## The marquee verb of a breakthrough. What you cannot carry back you cash in with
## [method scuttle] — carry two, scuttle the rest, run.
func relocate(item: TDDamageable, pos: Vector3) -> bool:
	var why := relocation_rejection(item, pos)
	if not why.is_empty():
		rejected.emit(why)
		return false
	var from := item.global_position
	var to := Vector3(pos.x, from.y, pos.z)
	if item is TDBlocker:
		var b := item as TDBlocker
		# place_at re-derives lane coverage, so a wall moved across the corridor immediately
		# knows which lanes it now stands on — and the spin-up starts after, because a wall
		# that blocked on the frame it landed would make the move free.
		b.place_at(to, field.graph if field != null else null)
		b.begin_deploy(move_deploy_time)
	else:
		item.global_position = to
	relocated.emit(item, from, to)
	return true


## Scrap something already built and hand back [member refund_fraction] of its cost.
##
## A wreck is refused rather than paying nothing silently: it has already paid out its
## salvage, and a player who walks up to rubble and presses scrap needs to be told that
## rather than left wondering where the scrap went.
func refund(item: TDDamageable) -> float:
	if item == null or not is_instance_valid(item) or not item.has_meta(&"td_cost"):
		return 0.0
	if item.is_destroyed():
		rejected.emit(&"wreck")
		return 0.0
	var back := _credit_once(item, refund_fraction)
	var id: StringName = item.get_meta(&"td_entry", &"")
	item.queue_free()
	refunded.emit(id, back)
	return back


## Nearest built item to a point, for "look at it and scrap it". Wrecks are skipped so the
## crosshair does not prefer a corpse standing between the player and a live tower.
func item_at(pos: Vector3, radius: float = 2.0) -> TDDamageable:
	if field == null:
		return null
	var best: TDDamageable = null
	var best_d := radius * radius
	for b in field.blockers():
		if not is_instance_valid(b) or not b.has_meta(&"td_cost") or b.is_destroyed():
			continue
		var d := b.global_position.distance_squared_to(pos)
		if d <= best_d:
			best_d = d
			best = b
	return best


func _too_close(pos: Vector3, ignore: TDDamageable = null) -> bool:
	if field == null or min_spacing <= 0.0:
		return false
	for b in field.blockers():
		if not is_instance_valid(b) or b.is_destroyed() or b == ignore:
			continue
		if height_tolerance >= 0.0 \
				and absf(pos.y - b.global_position.y) > height_tolerance:
			continue      # a different floor is a different spot
		var d := Vector3(pos.x - b.global_position.x, 0.0,
			pos.z - b.global_position.z).length()
		if d < min_spacing:
			return true
	return false


## Is a body standing here? Checked against agents rather than physics because everything
## else about placement is lane-relative, and because during a stasis bubble a physics query
## would be answering about a world that is not currently moving.
func _crowded(pos: Vector3) -> bool:
	if field == null or min_agent_gap <= 0.0:
		return false
	for a in field.agents():
		if not is_instance_valid(a):
			continue
		var p := a.body_position()
		if height_tolerance >= 0.0 and absf(pos.y - p.y) > height_tolerance:
			continue      # something walking the road below is not standing in this spot
		if Vector3(pos.x - p.x, 0.0, pos.z - p.z).length() < min_agent_gap:
			return true
	return false


## How far off a lane an entry may sit and still count as on it. Read from the entry when it
## declares a radius, so a wide barricade is allowed further from the centreline than a
## narrow post.
func _lane_reach(e: Dictionary) -> float:
	return float(e.get("lane_reach", 2.5))


# -------------------------------------------------------------------------- preview

## Translucent stand-in at `pos`. Rebuilt only when the selection changes; moved otherwise.
## Returns false when the spot would be refused, so a caller can tint it.
func update_preview(pos: Vector3) -> bool:
	var e := selected()
	if e.is_empty():
		return false
	# Once dropped, the preview stays put and only turns — the cursor is choosing a FACING
	# now, not a spot, and letting it slide with the crosshair makes the two steps
	# indistinguishable.
	if _aiming:
		pos = _pending_pos
	if _preview == null or not is_instance_valid(_preview):
		var maker: Callable = e.get("preview", Callable())
		if not maker.is_valid():
			return can_place_at(pos)
		_preview = maker.call()
		if _preview == null:
			return can_place_at(pos)
		# BEFORE add_child: registration happens in _ready. A preview is built by the same
		# factory as the real thing, so unflagged it registers as a genuine blocker sitting
		# under the crosshair — and then the spacing rule refuses every placement as "too
		# close" to a tower the player never built. The builder does this rather than asking
		# every host project to remember it.
		if _preview is TDDamageable:
			(_preview as TDDamageable).mark_preview()
		var parent: Node = container if container != null else field
		parent.add_child(_preview)
	_preview.global_position = Vector3(pos.x, _preview.global_position.y, pos.z)
	return can_place_at(pos)


func preview_node() -> Node3D:
	return _preview


func clear_preview() -> void:
	_clear_preview()


func _clear_preview() -> void:
	if _preview != null and is_instance_valid(_preview):
		_preview.queue_free()
	_preview = null
