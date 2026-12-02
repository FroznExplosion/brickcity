class_name GunController
extends Node3D
## Fires a generated gun: the trigger, the rate, the magazine and the reload, and
## where each bullet goes. Owner-agnostic on purpose -- the player's hands, a mech's
## arm and an AI soldier all hold one of these (Docs/AI.md: friendly AI = enemy AI).
##
## What a bullet hits decides which rules judge it:
##   * something with a HealthPool -> DamageSystem, the elemental pipeline;
##   * anything else is structure -> `on_structure_hit`, which the scene routes to
##     the WorldAuthority as a CHIP or a BLAST (StructuralDamage says which). The
##     controller never touches the grid itself, so a client's gun asks and the
##     host's gun commits, with no difference here.
##
## Every roll -- spread -- comes from `rng`, which the owner sets from the host's
## combat state. Never the global RNG (Multiplayer.md, D9). A crit is not a roll: it is
## where the round landed (CritSpots, Docs/Weapons/COMBAT_DESIGN.md 4.3).
##
## The gun's modifiers (GunModifiers, COMBAT_DESIGN 6) are numbers in its stats, read
## here as it fires: power shot and double fire count rounds; Shield Buster rides on
## the packet; Overkill Ricochet and the explosive attachment hit what is near, as
## `side_hit`s. And the first legendary red text: Boilerplate's wind-up, Sermon's
## round back on a kill.
##
## The alt-fire (GunAltFire, COMBAT_DESIGN 7.2): with the gun in its alt-fire mode
## (`toggle_alt`, the player's held reload) the trigger fires that once -- a tracking
## dart or a plasma charge on release after a charge, a shock arc on the press -- and the
## gun is back on its primary. The trigger must come up before the primary fires again.
## The dart's mark is the controller's, not the gun's: one mark per player, kept through
## a swap.

## Per bullet: {"point", "normal", "collider", "structure": bool, "result"} -- or
## {} on a miss. "result" is the DamageSystem.DamageResult for a living target.
signal fired(info: Dictionary)
## A hit the round caused besides its own -- an explosive round's splash, an overkill
## ricochet. The same shape as `fired`'s info, with "side": &"explosive" or &"ricochet".
signal side_hit(info: Dictionary)
signal reload_started(seconds: float)
## An alt-fire that could not go: "Not enough ammo to charge".
signal alt_refused(reason: String)
signal reloaded
## A charged shot went (GunFireMode): &"overcharge", &"hyper" or &"long".
signal charged_fired(kind: StringName)

## Widest cone, in degrees, at accuracy 0. A 0.9-accuracy pistol spreads a tenth.
const MAX_SPREAD_DEG := 8.0
## How far into what it struck a structural hit is placed: inside the struck
## cell, never on the boundary between two.
const INTO_SURFACE := 0.02
## Bloom: how wide sustained fire may push the cone past the gun's own, and how
## fast it closes again once the trigger rests.
const BLOOM_MAX_DEG := 4.0
const BLOOM_RECOVER := 7.0
## The explosive attachment's burst (COMBAT_DESIGN 6.1): radius, and what is left of
## it at the edge.
const SPLASH_RADIUS := 3.0
const SPLASH_EDGE := 0.5
## How far an overkill ricochet looks for its next enemy.
const RICOCHET_RANGE := 12.0
## Boilerplate's wind-up (heat_ramp): fire rate climbs to this over that long held.
const HEAT_RAMP_MAX := 1.6
const HEAT_RAMP_SECONDS := 2.0
## The tracking dart: charge, damage (a heavy shot's, the power shot's 2x), the least time
## between two, how long its mark holds and how near the mark a round must be fired to
## bend onto it.
const DART_CHARGE := 0.5
const DART_MULT := 2.0
const DART_COOLDOWN := 1.0
const MARK_SECONDS := 2.5
const MARK_CONE_DEG := 15.0
## The plasma charge: its charge, and its bite out of the magazine (this share of it, at
## least CHARGE_AMMO_MIN) -- what keeps it from being spammed.
const CHARGE_TIME := 0.8
const CHARGE_AMMO_SHARE := 0.25
const CHARGE_AMMO_MIN := 2
## The shock arc: the first enemy takes ARC_MULT rounds' worth, each jump ARC_FALLOFF of
## the last, up to ARC_JUMPS more enemies each within ARC_RANGE of the one before; each
## is slowed ARC_SLOW_SECONDS. A cooldown, not ammo.
const ARC_MULT := 1.5
const ARC_FALLOFF := 0.8
const ARC_JUMPS := 3
const ARC_RANGE := 6.0
const ARC_REACH := 40.0
const ARC_COOLDOWN := 5.0
const ARC_SLOW_SECONDS := 1.5
## A shock arc into a wall still finds an enemy this near where it struck.
const ARC_CATCH := 2.5
## The grenade tube: its burst is TUBE_MULT rounds' worth at the middle, TUBE_RADIUS
## round, SPLASH_EDGE of it at the edge; a cooldown, no ammo.
const TUBE_MULT := 6.0
const TUBE_RADIUS := 3.5
const TUBE_COOLDOWN := 6.0
## The thermal torch: a cone TORCH_RANGE long and TORCH_CONE_DEG either side of the aim,
## TORCH_ROUNDS rounds' worth of corrosive a second to everything in it, for at most
## TORCH_FUEL seconds held; then TORCH_COOLDOWN.
const TORCH_RANGE := 6.0
const TORCH_CONE_DEG := 25.0
const TORCH_ROUNDS := 6.0
const TORCH_TICK := 0.1
const TORCH_FUEL := 2.0
const TORCH_COOLDOWN := 6.0
## The arc caster, the shock special weapon (ordnance, COMBAT_DESIGN 7.3): each charge is
## a shock arc of its own damage, through up to ARC_CASTER_JUMPS more enemies.
const ARC_CASTER := &"arc_caster"
const ARC_CASTER_JUMPS := 5
const ARC_CASTER_RANGE := 8.0
const ARC_CASTER_FALLOFF := 0.85
const ARC_CASTER_SLOW := 2.5
## A soldier's alt-fire (`ai_alt`): at most one this often.
const AI_ALT_GAP := 6.0

var gun: GunInstance
## What scale of weapon this is to a target that cares (DamagePacket.scale); &""
## lets the gun's class say (ordnance is explosive, the rest a person's). A mech's
## arm gun is &"mech", and its rounds are multiplied by `damage_mult` -- a stand-in
## until mech weapons are rolled as classes of their own.
var damage_scale: StringName = &""
var damage_mult := 1.0
## The holder's skills (PlayerArsenal.apply_skills), 1 for anyone else: the reload's
## speed, the magazine's size, the alt-fire's charge and recharge speed. Never damage.
var reload_mult := 1.0
var mag_mult := 1.0
var alt_mult := 1.0
## An AI holder's: the alt-fire goes on its own while the trigger is held, at most once
## every AI_ALT_GAP -- the arc and the tube whenever, the dart to open a burst, the plasma
## charge only at a shield (`_ai_alt`). Never the torch. Off for a player, who switches.
var ai_alt := false
var rng: RandomNumberGenerator
var range_m := 400.0
var collision_mask := Layers.GUN_MASK
## (point: Vector3, direction: Vector3, shot: Dictionary) -> void. `shot` is
## StructuralDamage.for_shot of the equipped gun.
var on_structure_hit := Callable()
## () -> bool, an AI holder's: true holds the next round back -- its line to what it
## is shooting at closed between the brain pulling the trigger and the round leaving
## (the target stepped behind a wall). Not spent; a burst under way stops.
var hold_round := Callable()
## Bodies the ray ignores -- the shooter's own.
var exclude: Array[RID] = []
## The holder's team: a splash or a ricochet never lands on its own side (a body whose
## Pawn has this team). -1: no side, it lands on anyone.
var team := -1
## Where bullets come from and which way: the camera for a player, the arm for a mech.
var aim: Node3D
## The player's aim assist (AimAssist): a round that would just miss is bent onto the
## target's aim line, before the spread. Null for everyone else's guns.
var assist: AimAssist
## The holder's say on the cone, multiplied in: narrower aimed down the sights,
## wider on the move or in the air (PlayerView sets it). 1 for a soldier.
var spread_mult := 1.0
## Degrees each round adds to the cone while firing (0: no bloom, a soldier's).
var bloom_per_shot := 0.0
var bloom := 0.0

var ammo := 0
var _cooldown := 0.0
var _reload_left := 0.0
var _reload_total := 1.0
var _trigger := false
var _shot := {}
## Rounds fired since the gun was drawn: power shot and double fire count them.
var _round := 0
## How long the trigger has been held, for the wind-up.
var _held := 0.0
## The alt-fire's charge so far; whether the trigger has been up since the mode came on
## (a trigger held through the switch fires nothing); whether the primary waits for the
## trigger to come up (after an alt-fire); the alt-fire's cooldown.
var _charge := 0.0
var _alt_armed := false
var _need_release := false
var _alt_cool := 0.0
## The torch's fuel left while it burns, and its next tick.
var _torch_left := 0.0
var _torch_clock := 0.0
## The torch's fire (TorchFlame), made the first time it burns.
var _flame: TorchFlame
## The tracking dart's mark: {"dart", "target", "spot", "left"}. A dart in flight has no
## target yet. Empty: no dart.
var _mark := {}
## How the gun in hand fires (GunFireMode): its trigger, pellets and charge. Empty: as
## guns always have (an enemy's) -- rounds while the trigger is held.
var _fm := {}
var _was_trigger := false
## A semi press kept until the gun can fire; the burst under way (rounds left, its
## rate, whether it is a charged one); the charge held so far; the charged shot's
## effect on what the rounds now going out hit.
var _press_buffer := 0.0
var _burst_left := 0
var _burst_rate := 1.0
var _charged_burst := false
var _hold_charge := 0.0
var _shot_effect := &""


func equip(g: GunInstance) -> void:
	gun = g
	ammo = mag_size()
	_cooldown = 0.0
	_reload_left = 0.0
	_round = 0
	_held = 0.0
	_charge = 0.0
	_alt_armed = false
	_need_release = false
	_torch_left = 0.0
	_flame_on(false)
	_shot = StructuralDamage.for_shot(g.weapon_class, g.active_effects) if g != null else {}
	_fm = g.fire if g != null else {}
	_was_trigger = false
	_press_buffer = 0.0
	_burst_left = 0
	_charged_burst = false
	_hold_charge = 0.0
	_shot_effect = &""


## The magazine in SHOTS -- what the trigger spends and the HUD shows. The stat is in
## rounds: a heavy spends two a shot (COMBAT_DESIGN 7.8), so twelve rounds are six shots.
func mag_size() -> int:
	@warning_ignore("integer_division")
	return maxi(1, int(_stat(&"mag_size", 1.0) * mag_mult) / rounds_per_shot())


## Rounds one shot spends: 2 on a heavy. For the ammo reserve, when there is one.
func rounds_per_shot() -> int:
	if gun == null or gun.weapon_class == null:
		return 1
	return maxi(1, gun.weapon_class.rounds_per_shot)


func is_reloading() -> bool:
	return _reload_left > 0.0


func set_trigger(down: bool) -> void:
	_trigger = down


func trigger_held() -> bool:
	return _trigger


func reload() -> void:
	if gun == null or is_reloading() or ammo >= mag_size():
		return
	_reload_left = maxf(_stat(&"reload_time", 1.0) / maxf(reload_mult, 0.1), 0.05)
	_reload_total = _reload_left
	reload_started.emit(_reload_left)


## Call off a reload under way: the magazine stays as it was. The player's held reload
## (an alt-fire switch, a pickup) calls off the reload its press started.
func cancel_reload() -> void:
	_reload_left = 0.0


## Seconds since the reload under way started; 0 when not reloading.
func reload_elapsed() -> float:
	return _reload_total - _reload_left if is_reloading() else 0.0


## 0 as a reload starts, 1 as it ends; 1 when not reloading.
func reload_progress() -> float:
	return 1.0 - _reload_left / _reload_total if is_reloading() else 1.0


## The cone a round leaves in right now: its half-angle in degrees, from the gun's
## own accuracy, bloom, and the holder's multiplier.
func current_spread_deg() -> float:
	var acc := clampf(_stat(&"accuracy", 1.0), 0.0, 1.0)
	return (MAX_SPREAD_DEG * (1.0 - acc) + bloom) * spread_mult


func _physics_process(delta: float) -> void:
	step(delta)


## Advance the gun by `delta`. Fires as many rounds as the rate allows while the
## trigger is held -- more than one in a long frame, so a slow frame does not
## slow the gun.
func step(delta: float) -> void:
	if gun == null:
		return
	bloom = maxf(bloom - BLOOM_RECOVER * delta, 0.0)
	_held = _held + delta if _trigger else 0.0
	_alt_cool = maxf(_alt_cool - delta, 0.0)
	_tick_mark(delta)
	if not _trigger:
		_alt_armed = true
		_need_release = false
	if _reload_left > 0.0:
		_reload_left -= delta
		if _reload_left <= 0.0:
			_reload_left = 0.0
			ammo = mag_size()
			reloaded.emit()
		return
	_cooldown = maxf(_cooldown - delta, -delta)
	if alt_on():
		_step_alt(delta)
		return
	if ai_alt and _trigger and _alt_cool <= 0.0 and alt_fire() != &"" and _ai_alt():
		return
	if _need_release:
		_was_trigger = _trigger
		return
	if not _fm.is_empty():
		_step_mode(delta)
		return
	var interval := 1.0 / maxf(_stat(&"fire_rate", 1.0) * _wind_up(), 0.1)
	while _trigger and _cooldown <= 0.0:
		if ammo <= 0:
			reload()
			return
		if hold_round.is_valid() and hold_round.call():
			return
		ammo -= 1
		_cooldown += interval
		_round += 1
		_fire_one(GunModifiers.POWER_SHOT_MULT if is_power_round(_round) else 1.0)
		# Double fire: a free extra round, no ammo (COMBAT_DESIGN 6).
		if is_double_round(_round):
			_fire_one()
		bloom = minf(bloom + bloom_per_shot, BLOOM_MAX_DEG)


# --- the trigger (GunFireMode) ---------------------------------------------------------

## A gun with a fire mode: semi, auto or burst, and the charge if it has one.
##
## Held down, a light semi gun keeps firing at HELD_SEMI_PACE of its rate and a light
## burst gun bursts again; a heavy one fires once a pull, the trigger let go between.
## A semi or burst gun that charges fires nothing on the press: a tap fires on the
## release, a hold past CHARGE_START charges (the Armory Ledger's trigger rules).
func _step_mode(delta: float) -> void:
	var pressed := _trigger and not _was_trigger
	var released := not _trigger and _was_trigger
	_was_trigger = _trigger
	var fr := maxf(_stat(&"fire_rate", 1.0) * _wind_up(), 0.1)
	var charges := _fm.has("charge")
	var heavy := gun.weapon_class != null and gun.weapon_class.archetype == &"heavy"
	# A burst under way runs out first: a burst gun's, or a charged one.
	if _burst_left > 0:
		_run_burst(fr)
		return
	# Held past CHARGE_START: no more rounds, the charge builds. Let go full, and the
	# charged shot goes; let go early, and nothing.
	if _fm.has("charge"):
		if _trigger and _held >= GunFireMode.CHARGE_START:
			_hold_charge += delta
			_press_buffer = 0.0
			return
		if released and _hold_charge > 0.0:
			var full := _hold_charge >= hold_charge_time()
			_hold_charge = 0.0
			if full:
				_fire_charged(fr)
			return
	# A charging gun's shot is the tap's release; any other gun's, the press.
	if (released if charges else pressed):
		_press_buffer = GunFireMode.SEMI_BUFFER + delta
	_press_buffer = maxf(_press_buffer - delta, 0.0)
	match StringName(_fm.mode):
		GunFireMode.AUTO:
			while _trigger and _cooldown <= 0.0:
				if not _round_out():
					return
				_cooldown += 1.0 / fr
		GunFireMode.SEMI:
			if _press_buffer > 0.0 and _cooldown <= 0.0:
				_press_buffer = 0.0
				if _round_out():
					_cooldown += 1.0 / fr
			elif _trigger and not pressed and not heavy and not charges and _cooldown <= 0.0:
				# Held, a light semi gun keeps firing, slower than it can be tapped.
				if _round_out():
					_cooldown += 1.0 / (fr * GunFireMode.HELD_SEMI_PACE)
		GunFireMode.BURST:
			# A press starts a burst; held, a light gun with no charge bursts again.
			if _cooldown <= 0.0 and (_press_buffer > 0.0 or (_trigger and not charges and not heavy)):
				_press_buffer = 0.0
				_burst_left = int(_fm.get("burst", 3))
				_burst_rate = fr * float(_fm.get("burst_speed", 2.5))
				_charged_burst = false
				_run_burst(fr)


func _run_burst(fr: float) -> void:
	while _burst_left > 0 and _cooldown <= 0.0:
		if not _round_out():
			_burst_left = 0
			break
		_burst_left -= 1
		if _burst_left > 0:
			_cooldown += 1.0 / _burst_rate
		else:
			_cooldown += 1.0 / fr if _charged_burst else GunFireMode.burst_gap(_fm, fr)
	if _burst_left <= 0:
		_charged_burst = false
		_shot_effect = &""


## One round out of the magazine (`mult` its damage): power shots and double fire as
## ever. False when the magazine is empty (a reload starts), or the holder holds it
## (hold_round).
func _round_out(mult := 1.0) -> bool:
	if ammo <= 0:
		reload()
		return false
	if hold_round.is_valid() and hold_round.call():
		return false
	ammo -= 1
	_round += 1
	_fire_one(mult * (GunModifiers.POWER_SHOT_MULT if is_power_round(_round) else 1.0))
	if is_double_round(_round):
		_fire_one()
	bloom = minf(bloom + bloom_per_shot, BLOOM_MAX_DEG)
	return true


## The charged shot (GunFireMode): an overcharge, a hyper burst or a long burst, its
## rounds carrying the gun's charge effect.
func _fire_charged(fr: float) -> void:
	_shot_effect = StringName(_fm.get("effect", &""))
	match StringName(_fm.charge):
		GunFireMode.OVERCHARGE:
			if ammo <= 0:
				_shot_effect = &""
				reload()
				return
			var spend := mini(GunFireMode.OVERCHARGE_COST, ammo)
			ammo -= spend - 1
			_round_out(GunFireMode.OVERCHARGE_MULT * float(spend) / GunFireMode.OVERCHARGE_COST)
			_shot_effect = &""
			_cooldown = maxf(_cooldown, 0.0) + 1.0 / fr
		GunFireMode.HYPER:
			_burst_left = int(_fm.get("burst", 3)) * 2
			_burst_rate = fr * float(_fm.get("burst_speed", 2.5)) * GunFireMode.HYPER_RATE
			_charged_burst = true
			_run_burst(fr)
		GunFireMode.LONG:
			_burst_left = GunFireMode.LONG_BURST
			_burst_rate = fr * 2.5
			_charged_burst = true
			_run_burst(fr)
	charged_fired.emit(StringName(_fm.charge))


## Seconds a full charge takes; 0 for a gun that does not charge.
func hold_charge_time() -> float:
	return float(_fm.get("charge_time", 0.0))


## 0..1: the primary's charge held so far.
func hold_charge_progress() -> float:
	var t := hold_charge_time()
	return clampf(_hold_charge / t, 0.0, 1.0) if t > 0.0 else 0.0


## How the gun in hand fires (GunFireMode), empty for the old way.
## Where it aims from, in the world: its aim node's place -- but for a gun held on a
## ship's ghost hull (Docs/Hulls.md 7b: its holder's body is there, not in the
## world), through that ship's ghost_to_real, so the round leaves from the real ship.
func _aim_xf() -> Transform3D:
	var n: Node = aim
	while n != null:
		if n.has_meta(&"ghosted"):
			var st = n.get_meta(&"ghosted")
			if st != null and is_instance_valid(st):
				return st.ghost_to_real() * aim.global_transform
			break
		n = n.get_parent()
	return aim.global_transform


func fire_mode() -> Dictionary:
	return _fm


## A shotgun's pellets (GunFireMode): each its own ray in the pattern, each its share of
## the damage times the falloff for its range. What one blast does to each thing it hit
## goes out on `fired` once, its damage summed, with how many pellets struck. Brick is
## chipped once a blast, where the first pellet to strike brick struck.
func _fire_pellets(from: Vector3, dir: Vector3, aim_basis: Basis, mult: float) -> void:
	var n := maxi(int(_fm.pellets), 1)
	var cone := tan(deg_to_rad(float(_fm.pellet_spread)))
	var r := _roll()
	var space := get_world_3d().direct_space_state
	var by_target := {}
	var order: Array = []
	var brick := {}
	var centre := from + dir * range_m
	var struck := false
	for i in n:
		var rad := sqrt(r.randf()) * cone
		var th := r.randf() * TAU
		var pd := (dir + aim_basis.x * cos(th) * rad + aim_basis.y * sin(th) * rad).normalized()
		var hit := ShipRays.cast(space, PhysicsRayQueryParameters3D.create(from, from + pd * range_m,
				collision_mask, exclude))
		if hit.is_empty():
			continue
		var point: Vector3 = hit.position
		if not struck:
			centre = point
			struck = true
		var target := _living(hit.collider)
		if target == null:
			if brick.is_empty():
				brick = {"point": point, "normal": hit.normal, "collider": hit.collider, "dir": pd}
			continue
		var k := GunFireMode.falloff(_fm, from.distance_to(point)) / float(n)
		var res := _hit_living(target, point, hit.normal, mult * k)
		if not by_target.has(target):
			by_target[target] = {"point": point, "normal": hit.normal, "collider": hit.collider,
					"dealt": 0.0, "killed": false, "crit": false, "n": 0, "colour": res.element_color,
					"each": []}
			order.append(target)
		var e: Dictionary = by_target[target]
		e.dealt += res.dealt
		# Each pellet's own, for the damage numbers (CombatFeedback.PELLET_NUMBERS).
		(e.each as Array).append([res.dealt, res.was_crit, point])
		e.killed = e.killed or res.killed
		e.crit = e.crit or res.was_crit
		e.n += 1
	if not brick.is_empty() and on_structure_hit.is_valid():
		on_structure_hit.call(brick.point + brick.dir * INTO_SURFACE, brick.dir, _shot)
	if gun.is_inside_tree():
		gun.play_shot_effects(centre)
	if order.is_empty():
		fired.emit({} if brick.is_empty() else {"point": brick.point, "normal": brick.normal,
				"collider": brick.collider, "structure": true, "result": null})
		return
	for t in order:
		var e: Dictionary = by_target[t]
		var sum := DamageSystem.DamageResult.new()
		sum.dealt = e.dealt
		sum.killed = e.killed
		sum.was_crit = e.crit
		sum.element_color = e.colour
		var info := {"point": e.point, "normal": e.normal, "collider": e.collider,
				"structure": false, "result": sum, "pellets_hit": e.n, "pellets": n,
				"each": e.each}
		if _shot_effect == GunFireMode.KNOCKBACK:
			info["impact_mult"] = GunFireMode.KNOCK_MULT
		fired.emit(info)


## Round `n` (1 = the first since the gun was drawn) is a power shot.
func is_power_round(n: int) -> bool:
	var every := roundi(_stat(&"power_shot_every", 0.0))
	return every > 0 and n % every == 0


## Round `n` fires a free extra round: every Nth, or -- the rarer roll -- by chance, from
## the owner's seeded stream so every peer agrees (COMBAT_DESIGN 6).
func is_double_round(n: int) -> bool:
	var every := roundi(_stat(&"double_fire_every", 0.0))
	if every > 0 and n % every == 0:
		return true
	var chance := _stat(&"double_fire_chance", 0.0)
	return chance > 0.0 and _roll().randf() < chance


## Boilerplate's red text: the fire rate winds up while the trigger is held.
func _wind_up() -> float:
	if gun == null or not gun.active_effects.has("heat_ramp"):
		return 1.0
	return lerpf(1.0, HEAT_RAMP_MAX, clampf(_held / HEAT_RAMP_SECONDS, 0.0, 1.0))


## One round. `mult` scales its damage (a power shot's 2x).
func _fire_one(mult := 1.0) -> void:
	if aim == null or not aim.is_inside_tree():
		return
	# The arc caster's charge is a shock arc, not a round.
	if gun.weapon_class != null and gun.weapon_class.id == ARC_CASTER:
		_arc_down_aim(_stat(&"damage", 1.0) * damage_mult * mult, ARC_CASTER_JUMPS, ARC_CASTER_RANGE,
				ARC_CASTER_FALLOFF, ARC_CASTER_SLOW)
		return
	var aim_basis := _aim_xf().basis
	var from := _aim_xf().origin
	var forward := -aim_basis.z
	if assist != null and is_instance_valid(assist):
		forward = assist.bend(from, forward)
	var dir := _spread(forward, aim_basis)
	# A tracking dart's mark: a round fired near it goes to it, spread and all
	# (COMBAT_DESIGN 7.2). A cone, not an aimbot -- the player still points.
	var bent := false
	if has_mark():
		var to := mark_point() - from
		if to.length() > 0.01 and rad_to_deg((-aim_basis.z).angle_to(to)) <= MARK_CONE_DEG:
			dir = to.normalized()
			bent = true
	if _fm.has("pellets"):
		_fire_pellets(from, dir, aim_basis, mult)
		return
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * range_m, collision_mask, exclude)
	var hit := ShipRays.cast(get_world_3d().direct_space_state, q)
	if hit.is_empty():
		fired.emit({})
		if gun.is_inside_tree():
			gun.play_shot_effects(from + dir * range_m)
		return
	var collider: Object = hit.collider
	var point: Vector3 = hit.position
	var info := {"point": point, "normal": hit.normal, "collider": collider,
			"structure": false, "result": null}
	if _shot_effect == GunFireMode.KNOCKBACK:
		info["impact_mult"] = GunFireMode.KNOCK_MULT
	var target := _living(collider)
	if target != null:
		# Bent onto the mark and into what it marks: the round lands where the dart is,
		# a crit if the dart is in a crit spot.
		var spot: Variant = _mark.spot if bent and target == _mark.target else null
		info.result = _hit_living(target, point, hit.normal, mult, spot)
	else:
		info.structure = true
		if on_structure_hit.is_valid():
			on_structure_hit.call(point + dir * INTO_SURFACE, dir, _shot)
	var splash := _stat(&"explosive", 0.0)
	if splash > 0.0:
		_explode(point + hit.normal * 0.05, target, _stat(&"damage", 1.0) * damage_mult * mult * splash)
	if gun.is_inside_tree():
		gun.play_shot_effects(point)
	fired.emit(info)


## The living thing the ray struck -- or null for structure. The collider itself
## or, a hurtbox under an entity, its parent: whichever holds a HealthPool as a
## direct child or is one. Never a recursive search up the tree: from a wall, that
## would walk to the scene root and find some enemy's HealthPool under it.
static func _living(collider: Object) -> Node:
	var n := collider as Node
	for _i in 2:
		if n == null:
			return null
		if n is HealthPool or n.get_node_or_null(^"HealthPool") is HealthPool:
			return n
		n = n.get_parent()
	return null


## `spot`: the crit spot it lands in, when that is known better than from `point` (a
## round bent onto a dart's mark lands where the dart is).
func _hit_living(target: Node, point: Vector3, normal: Vector3,
		mult := 1.0, spot: Variant = null) -> DamageSystem.DamageResult:
	# A crit is a hit on a crit spot -- the head, a weak point -- never a dice roll.
	var crit := (StringName(spot) if spot != null else _crit_spot(target, point)) != &""
	var p := DamagePacket.new(_stat(&"damage", 1.0) * damage_mult * mult, null, self)
	p.scale = damage_scale
	p.hit_position = point
	p.hit_normal = normal
	p.crit = crit
	p.crit_multiplier = _stat(&"crit_mult", 2.0)
	p.element_ratio = _stat(&"element_ratio", 0.0)
	p.element = Elements.get_def(gun.element_id)
	p.rng = rng
	p.shield_mult = 1.0 + _stat(&"shield_buster", 0.0)
	# A charged shot's break (GunFireMode): the top layer of its kind, whole.
	p.strip_shield = _shot_effect == GunFireMode.SHIELD_BREAK
	p.strip_armor = _shot_effect == GunFireMode.ARMOR_BREAK
	var r := DamageSystem.resolve(p, target)
	if r.killed:
		_on_kill(target, point, p.amount * (p.crit_multiplier if r.was_crit else 1.0) - r.dealt)
	return r


## A kill: Sermon's round back, and an overkill ricochet carrying the excess on.
func _on_kill(target: Node, point: Vector3, excess: float) -> void:
	if gun.active_effects.has("kill_refund"):
		ammo = mini(ammo + 1, mag_size())
	var carry := _stat(&"overkill_ricochet", 0.0)
	if carry <= 0.0 or excess <= 0.0:
		return
	var next := _nearest_near(point, RICOCHET_RANGE, target)
	if next == null:
		return
	_side(next, (next as Node3D).global_position, excess * carry, &"ricochet")


## The explosive attachment: everything near `at` takes up to `amount`, less toward the
## edge, none behind a wall -- never `struck` (the round already hit it) or the
## holder's own side. It wears bricks through StructuralDamage, not here.
func _explode(at: Vector3, struck: Node, amount: float, radius := SPLASH_RADIUS,
		kind := &"explosive") -> void:
	if gun.is_inside_tree():
		SplashFlash.spawn(gun.get_tree().current_scene, at, radius)
	WorldGunPickup.blast(at, radius, 3.0)
	for n in _living_near(at, radius):
		if n == struck:
			continue
		var pos := (n as Node3D).global_position
		var d := at.distance_to(pos)
		_side(n, pos, amount * lerpf(1.0, SPLASH_EDGE, clampf(d / radius, 0.0, 1.0)), kind)


## A hit besides the round's own, through the same pipeline: the gun's element (none
## when `kinetic`: a shock arc is no element), never a crit, Shield Buster still on.
func _side(target: Node, at: Vector3, amount: float, kind: StringName,
		kinetic := false) -> DamageSystem.DamageResult:
	var p := DamagePacket.new(amount, null if kinetic else Elements.get_def(gun.element_id), self)
	p.scale = damage_scale
	p.hit_position = at
	p.element_ratio = _stat(&"element_ratio", 0.0)
	p.rng = rng
	p.shield_mult = 1.0 + _stat(&"shield_buster", 0.0)
	var r := DamageSystem.resolve(p, target)
	side_hit.emit({"point": at, "normal": Vector3.UP, "collider": target, "structure": false,
			"result": r, "side": kind})
	return r


## The living things within `radius` of `at` that a burst or a bounce may land on: in
## clear line from `at`, alive, not the holder's side.
func _living_near(at: Vector3, radius: float) -> Array[Node]:
	var out: Array[Node] = []
	if not is_inside_tree():
		return out
	var space := get_world_3d().direct_space_state
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = sphere
	q.transform = Transform3D(Basis.IDENTITY, at)
	q.collision_mask = Layers.PAWN
	q.exclude = exclude
	for hit in space.intersect_shape(q, 32):
		var n := _living(hit.collider)
		if n == null or out.has(n) or not (n is Node3D):
			continue
		var pool: HealthPool = n as HealthPool if n is HealthPool else n.get_node_or_null(^"HealthPool") as HealthPool
		if pool != null and pool.is_dead():
			continue
		if team >= 0 and _team_of(n) == team:
			continue
		var los := PhysicsRayQueryParameters3D.create(at, (n as Node3D).global_position,
				Layers.HITSCAN_MASK)
		if not ShipRays.cast(space, los).is_empty():
			continue
		out.append(n)
	return out


func _nearest_near(at: Vector3, radius: float, skip: Node) -> Node:
	return _nearest_not(at, radius, [skip])


func _nearest_not(at: Vector3, radius: float, skip: Array) -> Node:
	var best: Node = null
	var best_d := INF
	for n in _living_near(at, radius):
		var d := at.distance_to((n as Node3D).global_position)
		if not skip.has(n) and d < best_d:
			best = n
			best_d = d
	return best


## The team of a living thing: its Pawn's, or -1 for one with none.
static func _team_of(n: Node) -> int:
	var pawn := n.get_node_or_null(^"Pawn") as Pawn
	return pawn.team if pawn != null else -1


## The crit spot `point` is in on `target` (its CritSpots), or &"" for none.
static func _crit_spot(target: Node, point: Vector3) -> StringName:
	var spots := target.get_node_or_null(^"CritSpots") as CritSpots
	return spots.spot_at(point) if spots != null else &""


func _spread(forward: Vector3, aim_basis: Basis) -> Vector3:
	var cone := deg_to_rad(current_spread_deg())
	if cone <= 0.0:
		return forward
	var r := _roll()
	# Uniform over the cone's disc, not its angle, so shots do not bunch in the middle.
	var radius := sqrt(r.randf()) * tan(cone)
	var theta := r.randf() * TAU
	return (forward + aim_basis.x * cos(theta) * radius + aim_basis.y * sin(theta) * radius).normalized()


# --- the alt-fire ------------------------------------------------------------------

## The alt-fire of the gun in hand (GunAltFire), &"" for none.
func alt_fire() -> StringName:
	return gun.alt_fire if gun != null else &""


## The gun in hand is in its alt-fire mode.
func alt_on() -> bool:
	return gun != null and gun.alt_fire != &"" and gun.alt_mode


## Flip the gun in hand between its primary and its alt-fire (the player's held reload).
## False for a gun with no alt-fire: it ignores the hold.
func toggle_alt() -> bool:
	if gun == null or gun.alt_fire == &"":
		return false
	gun.alt_mode = not gun.alt_mode
	# Switched off mid-burn: out, and cooling all the same (no refuelling by switching).
	if _torch_left > 0.0:
		_torch_left = 0.0
		_flame_on(false)
		_alt_cool = TORCH_COOLDOWN / maxf(alt_mult, 0.1)
	_charge = 0.0
	# A trigger held through the switch fires nothing until it comes up.
	_alt_armed = not _trigger
	return true


## How long the alt-fire charges before it can go; 0 for one that fires on the press.
func alt_charge_time() -> float:
	match alt_fire():
		GunAltFire.DART:
			return DART_CHARGE / maxf(alt_mult, 0.1)
		GunAltFire.CHARGE:
			return CHARGE_TIME / maxf(alt_mult, 0.1)
	return 0.0


## 0..1 of the charge, while one is building.
func alt_charge_progress() -> float:
	var need := alt_charge_time()
	return clampf(_charge / need, 0.0, 1.0) if need > 0.0 and _charge > 0.0 else 0.0


func alt_cooldown_left() -> float:
	return _alt_cool


## What a plasma charge takes out of the magazine.
func charge_cost() -> int:
	return maxi(CHARGE_AMMO_MIN, ceili(mag_size() * CHARGE_AMMO_SHARE))


## A dart is stuck in something living, and its mark holds.
func has_mark() -> bool:
	return not _mark.is_empty() and _mark.target != null and float(_mark.left) > 0.0 \
			and is_instance_valid(_mark.dart)


func mark_point() -> Vector3:
	return (_mark.dart as Node3D).global_position if has_mark() else Vector3.ZERO


func mark_left() -> float:
	return float(_mark.left) if has_mark() else 0.0


func mark_target() -> Node:
	return _mark.target if has_mark() else null


## The dart that holds (or, in flight, will hold) the mark; null for none.
func mark_dart() -> TrackingDart:
	if _mark.is_empty() or not is_instance_valid(_mark.dart):
		return null
	return _mark.dart


func _step_alt(delta: float) -> void:
	if not _alt_armed:
		return
	if alt_fire() == GunAltFire.ARC or alt_fire() == GunAltFire.TUBE:
		if _trigger and _alt_cool <= 0.0:
			if alt_fire() == GunAltFire.ARC:
				_fire_arc()
			else:
				_fire_tube()
			_alt_done()
		return
	if alt_fire() == GunAltFire.TORCH:
		_step_torch(delta)
		return
	# Dart and charge: hold to charge, release to fire. Let go early and nothing goes.
	if _trigger:
		_charge += delta
		return
	if _charge <= 0.0:
		return
	var full := _charge >= alt_charge_time()
	_charge = 0.0
	if not full:
		return
	var went := _fire_dart() if alt_fire() == GunAltFire.DART else _fire_charge()
	if went:
		_alt_done()


## An alt-fire went: back to the primary, which waits for the trigger to come up.
func _alt_done() -> void:
	gun.alt_mode = false
	_charge = 0.0
	_need_release = _trigger


func _effects_parent() -> Node:
	if not is_inside_tree():
		return null
	var s := get_tree().current_scene
	return s if s != null else get_tree().root


## A tracking dart off down the aim. A new dart ends the old mark at once, hit or miss.
func _fire_dart() -> bool:
	if aim == null or not aim.is_inside_tree():
		return false
	if _alt_cool > 0.0:
		return false
	if ammo <= 0:
		alt_refused.emit("No ammo for a dart")
		return false
	ammo -= 1
	_alt_cool = DART_COOLDOWN / maxf(alt_mult, 0.1)
	_mark = {}
	var b := _aim_xf().basis
	var dart := TrackingDart.launch(self, _effects_parent(), _aim_xf().origin, -b.z)
	_mark = {"dart": dart, "target": null, "spot": &"", "left": 0.0}
	if gun.is_inside_tree():
		gun.play_shot_effects(_aim_xf().origin - b.z * 2.0)
	return true


## A dart struck (TrackingDart): its damage, a heavy shot's, and -- if it is the latest
## dart and what it struck lives on -- the mark.
func dart_struck(dart: TrackingDart, hit: Dictionary) -> void:
	var current: bool = not _mark.is_empty() and _mark.dart == dart
	var target := _living(hit.collider)
	if target == null or gun == null:
		if current:
			_mark = {}
		return
	var point: Vector3 = hit.position
	var r := _hit_living(target, point, hit.normal, DART_MULT)
	side_hit.emit({"point": point, "normal": hit.normal, "collider": target, "structure": false,
			"result": r, "side": &"dart"})
	if not current:
		return
	if r.killed:
		_mark = {}
	else:
		_mark = {"dart": dart, "target": target, "spot": _crit_spot(target, point),
				"left": MARK_SECONDS}


## A dart flew its time out without striking anything.
func dart_missed(dart: TrackingDart) -> void:
	if not _mark.is_empty() and _mark.dart == dart:
		_mark = {}


func _tick_mark(delta: float) -> void:
	if _mark.is_empty():
		return
	if not is_instance_valid(_mark.dart):
		_mark = {}
		return
	if _mark.target == null:
		return   # in flight
	_mark.left = float(_mark.left) - delta
	var t: Node = _mark.target
	if float(_mark.left) <= 0.0 or not is_instance_valid(t) or _is_dead(t):
		_mark = {}


static func _is_dead(n: Node) -> bool:
	var pool: HealthPool = n as HealthPool if n is HealthPool else n.get_node_or_null(^"HealthPool") as HealthPool
	return pool != null and pool.is_dead()


## The plasma charge: straight down the aim, it takes whatever shield the struck enemy
## has left, all of it (DamagePacket.strip_shield). With no shield up it is one plain
## plasma round. Costs a bite of the magazine.
func _fire_charge() -> bool:
	if aim == null or not aim.is_inside_tree():
		return false
	var cost := charge_cost()
	if ammo < cost:
		alt_refused.emit("Not enough ammo to charge")
		return false
	ammo -= cost
	var b := _aim_xf().basis
	var dir := -b.z
	var from := _aim_xf().origin
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * range_m, collision_mask, exclude)
	var hit := ShipRays.cast(get_world_3d().direct_space_state, q)
	if hit.is_empty():
		if gun.is_inside_tree():
			gun.play_shot_effects(from + dir * range_m)
		return true
	var point: Vector3 = hit.position
	SplashFlash.spawn(_effects_parent(), point, 0.8, Elements.INFO[Elements.PLASMA][1])
	var target := _living(hit.collider)
	if target != null:
		var p := DamagePacket.new(_stat(&"damage", 1.0) * damage_mult,
				Elements.get_def(Elements.PLASMA), self)
		p.scale = damage_scale
		p.hit_position = point
		p.hit_normal = hit.normal
		p.element_ratio = 1.0
		p.rng = rng
		p.strip_shield = true
		var r := DamageSystem.resolve(p, target)
		side_hit.emit({"point": point, "normal": hit.normal, "collider": target,
				"structure": false, "result": r, "side": &"charge"})
	elif on_structure_hit.is_valid():
		on_structure_hit.call(point + dir * INTO_SURFACE, dir, _shot)
	if gun.is_inside_tree():
		gun.play_shot_effects(point)
	return true


## The shock arc: straight down the aim to the first enemy (or, into a wall, the enemy
## nearest where it struck), then on to the nearest not yet touched, up to ARC_JUMPS
## more. Each takes its share -- kinetic, shock is no element -- and is slowed.
func _fire_arc() -> void:
	if aim == null or not aim.is_inside_tree():
		return
	_alt_cool = ARC_COOLDOWN / maxf(alt_mult, 0.1)
	_arc_down_aim(_stat(&"damage", 1.0) * damage_mult * ARC_MULT, ARC_JUMPS, ARC_RANGE, ARC_FALLOFF,
			ARC_SLOW_SECONDS)


## A shock arc down the aim: `amount` to the first, each jump `falloff` of the last, up
## to `jumps` more enemies each within `jump_range` of the one before, each slowed
## `slow` seconds. Returns how many it touched.
func _arc_down_aim(amount: float, jumps: int, jump_range: float, falloff: float, slow: float) -> int:
	if aim == null or not aim.is_inside_tree():
		return 0
	var b := _aim_xf().basis
	var dir := -b.z
	var from := _aim_xf().origin
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * ARC_REACH, collision_mask, exclude)
	var hit := ShipRays.cast(get_world_3d().direct_space_state, q)
	var end: Vector3 = from + dir * ARC_REACH if hit.is_empty() else hit.position
	var points := PackedVector3Array([from + dir * 0.6 - b.y * 0.15, end])
	var cur: Node = null
	if not hit.is_empty():
		cur = _living(hit.collider)
		if cur == null:
			cur = _nearest_not(end, ARC_CATCH, [])
			if cur != null:
				points.append((cur as Node3D).global_position)
	var touched: Array[Node] = []
	while cur != null and touched.size() <= jumps:
		touched.append(cur)
		var at := (cur as Node3D).global_position
		if touched.size() > 1:
			points.append(at)
		_side(cur, at, amount, &"shock", true)
		ElementStatus.shock(cur, slow)
		amount *= falloff
		cur = _nearest_not(at, jump_range, touched)
	ArcFlash.spawn(_effects_parent(), points)
	if gun.is_inside_tree():
		gun.play_shot_effects(end)
	return touched.size()


## The grenade tube: a grenade lobbed down the aim (TubeGrenade), on a cooldown.
func _fire_tube() -> bool:
	if aim == null or not aim.is_inside_tree() or _alt_cool > 0.0:
		return false
	_alt_cool = TUBE_COOLDOWN / maxf(alt_mult, 0.1)
	var b := _aim_xf().basis
	TubeGrenade.launch(self, _effects_parent(), _aim_xf().origin - b.z * 0.5 - b.y * 0.1,
			(-b.z + b.y * 0.08).normalized())
	if gun.is_inside_tree():
		gun.play_shot_effects(_aim_xf().origin - b.z * 2.0)
	return true


## A tube grenade went off at `at`: what it struck takes the whole burst, everything
## near less toward the edge, and the bricks take a grenade's blast.
func tube_burst(at: Vector3, normal: Vector3, collider: Object) -> void:
	if gun == null:
		return
	var amount := _stat(&"damage", 1.0) * damage_mult * TUBE_MULT
	var struck: Node = _living(collider) if collider != null else null
	if struck != null:
		_side(struck, at, amount, &"tube")
	_explode(at + normal * 0.05, struck, amount, TUBE_RADIUS, &"tube")
	if struck == null and collider != null and on_structure_hit.is_valid():
		on_structure_hit.call(at - normal * INTO_SURFACE, -normal,
				StructuralDamage.for_shot(WeaponClass.builtin(&"grenade")))


## The thermal torch, held: it burns while the trigger is down and there is fuel, then
## the gun is back on its primary and the torch cools down.
func _step_torch(delta: float) -> void:
	if _alt_cool > 0.0:
		if _trigger:
			alt_refused.emit("Torch cooling: %d s" % ceili(_alt_cool))
			_alt_done()
		return
	if _trigger:
		if _torch_left <= 0.0:
			_torch_left = TORCH_FUEL
			_torch_clock = 0.0
		_torch_left -= delta
		_torch_clock -= delta
		_flame_on(true)
		while _torch_clock <= 0.0:
			_torch_clock += TORCH_TICK
			_burn_cone(TORCH_TICK)
		if _torch_left > 0.0:
			return
	elif _torch_left <= 0.0:
		return   # not lit yet: waiting for the trigger
	# Let go, or out of fuel.
	_flame_on(false)
	_torch_left = 0.0
	_alt_cool = TORCH_COOLDOWN / maxf(alt_mult, 0.1)
	_alt_done()


## The torch's fire at the muzzle, down the aim; or out.
func _flame_on(on: bool) -> void:
	if not on:
		if _flame != null:
			_flame.burn(false)
		return
	if aim == null or not aim.is_inside_tree():
		return
	if _flame == null:
		_flame = TorchFlame.make()
		add_child(_flame)
	var from := _aim_xf().origin - _aim_xf().basis.z * 0.6
	if gun != null and gun.is_inside_tree() and gun.get_muzzle_point() != null:
		from = gun.get_muzzle_point().global_position
	_flame.burn(true, from, _aim_xf().basis)


## One tick of the torch: everything alive in its cone, in clear line, not the holder's
## side, takes `seconds` of it -- all fire, so it burns (corrosive is for mechs and vehicles).
func _burn_cone(seconds: float) -> int:
	if aim == null or not aim.is_inside_tree():
		return 0
	var from := _aim_xf().origin
	var fwd := -_aim_xf().basis.z
	var n := 0
	for target in _living_near(from, TORCH_RANGE):
		var at := (target as Node3D).global_position
		var to := at - from
		if to.length() > TORCH_RANGE or rad_to_deg(fwd.angle_to(to)) > TORCH_CONE_DEG:
			continue
		var p := DamagePacket.new(_stat(&"damage", 1.0) * damage_mult * TORCH_ROUNDS * seconds,
				Elements.get_def(Elements.FIRE), self)
		p.scale = damage_scale
		p.hit_position = at
		p.element_ratio = 1.0
		p.rng = rng
		var r := DamageSystem.resolve(p, target)
		side_hit.emit({"point": at, "normal": -fwd, "collider": target, "structure": false,
				"result": r, "side": &"torch"})
		n += 1
	return n


## A soldier's alt-fire (`ai_alt`), with its trigger down: whichever its gun has, if it
## suits what is under the aim. True if one went (the primary waits this tick).
func _ai_alt() -> bool:
	var went := false
	match alt_fire():
		GunAltFire.ARC:
			_fire_arc()
			went = true
		GunAltFire.TUBE:
			went = _fire_tube()
		GunAltFire.DART:
			_alt_cool = 0.0
			went = _fire_dart()
		GunAltFire.CHARGE:
			if _aimed_at_shield():
				went = _fire_charge()
	_alt_cool = maxf(_alt_cool, AI_ALT_GAP)
	return went


## What is down the aim has a shield up.
func _aimed_at_shield() -> bool:
	if aim == null or not aim.is_inside_tree():
		return false
	var from := _aim_xf().origin
	var q := PhysicsRayQueryParameters3D.create(from, from - _aim_xf().basis.z * range_m,
			collision_mask, exclude)
	var hit := ShipRays.cast(get_world_3d().direct_space_state, q)
	if hit.is_empty():
		return false
	var target := _living(hit.collider)
	var pool := DamageSystem._find_health_pool(target) if target != null else null
	return pool != null and pool.top_layer_type() == &"shield"


func _roll() -> RandomNumberGenerator:
	return rng if rng != null else DamageSystem.rng


func _stat(key: StringName, fallback: float) -> float:
	if gun == null:
		return fallback
	return float(gun.stats.get(key, fallback))
