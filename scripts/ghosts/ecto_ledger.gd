## ecto_ledger.gd
## The two currencies the defense system spends (GDD2 §1 "Resource Loop").
##
##   SCRAP      — physical. Falls out of SMASHING a possessed prop, so it is the kinetic
##                half of combat paying for your turrets.
##   ECTO-JUICE — spectral. Comes from CAPTURING ghosts, so it is the vacuum half paying
##                for the other half of the turret roster.
##
## That split is the point: the two weapons feed two different build budgets, and a team
## that only ever shoots furniture cannot afford Trapper defenses. Nothing here knows what
## a turret is — this is the bank, not the shop.
##
## ─── Why capture pays and killing does not ────────────────────────────────────────
##
## A common drained to nothing bursts, and a burst ghost pays only `burst_yield_ratio`
## (35%) of what the same ghost pays when it goes into a trap. The GDD's currency is
## "harvested from capturing ghosts", and a trap costs you a throw, positioning, and the
## drain to get it there — it has to be worth more than hosing the thing until it pops, or
## nobody would ever bother trapping anything.
class_name EctoLedger
extends Node

## Either balance changed. Carries both, because a HUD always wants both.
signal changed(scrap: float, juice: float)
## A payout landed, with where in the world it came from — the hook a floating "+12" or a
## flying pickup should use. `kind` is &"scrap" or &"juice".
signal earned(kind: StringName, amount: float, at: Vector3)
## A spend was attempted and there was not enough. Lets the build tool say why.
signal denied(scrap_short: float, juice_short: float)

const SCRAP := &"scrap"
const JUICE := &"juice"

@export var scrap: float = 0.0
@export var juice: float = 0.0

## Fraction of a ghost's ecto value paid when it BURSTS instead of being trapped.
@export_range(0.0, 1.0, 0.05) var burst_yield_ratio: float = 0.35
## Global payout scaling — GDD2 §5's "Supply & Scrap Ratios" difficulty slider drops in
## here rather than being sprinkled through the drop sites.
@export var scrap_multiplier: float = 1.0
@export var juice_multiplier: float = 1.0


# ------------------------------------------------------------------------ collection

## Wire one ghost's whole economic life in a single call: smashing its prop pays scrap,
## capturing it pays juice, bursting it pays the reduced rate.
##
## Connected per ghost rather than polled, because payouts are events — and the ghost is
## usually freeing itself at the moment it pays, so anything that reads it afterwards is
## reading a dead object.
func track(ghost: BaseGhost) -> void:
	if ghost == null:
		return
	ghost.exposed.connect(_on_exposed.bind(ghost))
	ghost.captured.connect(_on_captured.bind(ghost))
	ghost.banished.connect(_on_banished.bind(ghost))


## Smashing the furniture pays scrap. Fires on EXPOSURE, not on death: the prop is what
## broke, and the ghost inside is still very much a live problem.
func _on_exposed(at: Vector3, ghost: BaseGhost) -> void:
	add_scrap(scrap_value_of(ghost), at)


## ONLY SPECIALS PAY JUICE (user call).
##
## Two currencies wants two clearly different sources, and "capturing anything" was not one:
## commons die to energy without a trap ever being involved, so juice-per-capture quietly made
## the income depend on whether you happened to hoover up trash rather than on doing the hard
## thing. Now scrap comes off breaking props — every prop, common or special — and juice comes
## off the one act nothing else in the game can substitute for: boxing a special.
##
## The knock-on is deliberate: the Ecto-Repeater and anything else priced in juice is gated
## behind actually containing specials.
func _on_captured(at: Vector3, ghost: BaseGhost) -> void:
	if not ghost.is_special():
		return
	add_juice(juice_value_of(ghost), at)


## Banished = the ectoplasm ran out and it burst. Pays, but badly — and again, only for a
## special, which in practice means something else finished one the beam was holding.
func _on_banished(at: Vector3, ghost: BaseGhost) -> void:
	if not ghost.is_special():
		return
	add_juice(juice_value_of(ghost) * burst_yield_ratio, at)


# ---------------------------------------------------------------------------- values

## Scrap a prop is worth. Weight is already the designer's one knob for everything else
## about a prop, so it sets the payout too — a vending machine is worth more scrap than a
## soda can without anyone authoring a number. Naked ghosts have no prop and pay nothing;
## an outbreak wave is deliberately a scrap DROUGHT (GDD2 §4: kinetic is useless there,
## so the wave that shuts off your kinetic weapons also shuts off their income).
func scrap_value_of(ghost: BaseGhost) -> float:
	if ghost == null or ghost.prop == null:
		return 0.0
	if ghost.prop.scrap_value > 0.0:
		return ghost.prop.scrap_value * scrap_multiplier
	match ghost.prop.weight:
		PossessablePropData.Weight.LIGHT: return 3.0 * scrap_multiplier
		PossessablePropData.Weight.HEAVY: return 18.0 * scrap_multiplier
		_: return 8.0 * scrap_multiplier


## Juice a ghost is worth. A special is the trophy the whole trap loop exists for, so it
## pays several times a common.
func juice_value_of(ghost: BaseGhost) -> float:
	if ghost == null:
		return 0.0
	if ghost.ecto_value > 0.0:
		return ghost.ecto_value * juice_multiplier
	return (25.0 if ghost.is_special() else 5.0) * juice_multiplier


# --------------------------------------------------------------------------- balance

func add_scrap(amount: float, at: Vector3 = Vector3.ZERO) -> void:
	if amount <= 0.0:
		return
	scrap += amount
	earned.emit(SCRAP, amount, at)
	changed.emit(scrap, juice)


func add_juice(amount: float, at: Vector3 = Vector3.ZERO) -> void:
	if amount <= 0.0:
		return
	juice += amount
	earned.emit(JUICE, amount, at)
	changed.emit(scrap, juice)


func can_afford(scrap_cost: float, juice_cost: float) -> bool:
	return scrap >= scrap_cost and juice >= juice_cost


## Spend both currencies atomically — a build that can only half-pay must not half-pay.
## Returns false and emits [signal denied] with the shortfalls instead.
func spend(scrap_cost: float, juice_cost: float) -> bool:
	if not can_afford(scrap_cost, juice_cost):
		denied.emit(maxf(0.0, scrap_cost - scrap), maxf(0.0, juice_cost - juice))
		return false
	scrap -= scrap_cost
	juice -= juice_cost
	changed.emit(scrap, juice)
	return true


## Hand back part of a build's cost — GDD2 §1's post-wave "Smash to Refund" scrapping,
## which refunds 50-75%. The ratio is the caller's call; the bank just takes the deposit.
func refund(scrap_cost: float, juice_cost: float, ratio: float) -> void:
	var r := clampf(ratio, 0.0, 1.0)
	scrap += scrap_cost * r
	juice += juice_cost * r
	changed.emit(scrap, juice)


func reset(start_scrap: float = 0.0, start_juice: float = 0.0) -> void:
	scrap = start_scrap
	juice = start_juice
	changed.emit(scrap, juice)
