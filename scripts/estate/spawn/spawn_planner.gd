class_name SpawnPlanner
extends RefCounted
## The budget spawn director's planning half (Docs/HauntRun.md 13.3): a round
## plan, the doors of wherever the fight is, the tier, the party, a seed and
## the round's modifiers in; what comes through which door, and when, out.
## Pure: no nodes, no scene, the same inputs give the same roll.
##
## Doors are plain dictionaries, so any map can have them -- a dedicated stand
## room, a room of the house, a corridor the team chose to hold:
##
##     {id, size: "S"|"M"|"L"|"BOSS", weight: float, opens: int (round), walls: bool}
##
## A `walls` door is the whole area round the fight (13.4): it buys spirits
## only, whatever its size says.
##
## Two layers, so other rules can use the same spending later (the house's
## RUSH hordes and EXPLORE wanderers, 13.9):
##
##   spend()       a budget, the doors, the rules -> orders [{door, kind}]
##   roll_round()  a stand round's plan -> the WaveSpec TDWaveDirector runs,
##                 the orders, a preview line
##
## A round plan (content/estate/data/<mission>_rounds.json):
##
##     {label, build, budget, specials: chance the round buys one special,
##      waves: [{start, spawn_over, share, doors: [ids]}],
##      fixed: [{door, kind, delay}]}       # a boss: never bought, always there

const WALLS_RADIUS := Vector2(9.0, 13.0)


## Spend `budget` on ghosts at `doors` (each takes its weight's share).
## `rules`: {kinds: {kind: weight} (the template), heavy_share, heavies: bool,
## only: [kinds] (empty = any)}. Walls doors buy spirits only. Returns
## [{door, kind}] in buying order.
static func spend(budget: float, doors: Array, rules: Dictionary, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	if doors.is_empty() or budget <= 0.0:
		return out
	var total_w := 0.0
	for d in doors:
		total_w += maxf(float(d.get("weight", 1.0)), 0.0)
	# No door with any weight (a walls door alone): equal shares.
	var equal := total_w <= 0.0
	if equal:
		total_w = float(doors.size())
	var carry := 0.0
	for d in doors:
		var w := 1.0 if equal else maxf(float(d.get("weight", 1.0)), 0.0)
		var left := budget * w / total_w + carry
		var pool := _pool_for(d, rules)
		if pool.is_empty():
			carry = left
			continue
		var cheapest := INF
		for k in pool:
			cheapest = minf(cheapest, EstateDifficulty.cost(k))
		var guard := 0
		while left >= cheapest - 0.001 and guard < 400:
			guard += 1
			var kind := _pick(pool, rules, d, rng)
			if EstateDifficulty.cost(kind) > left + 0.001:
				kind = _cheapest_fitting(pool, left)
				if kind == "":
					break
			left -= EstateDifficulty.cost(kind)
			out.append({"door": String(d.id), "kind": kind})
		carry = left
	return out


## What a door may buy under `rules`: the template's kinds that fit it.
static func _pool_for(d: Dictionary, rules: Dictionary) -> Dictionary:
	var only: Array = rules.get("only", [])
	if bool(d.get("walls", false)):
		return {"spirit": 1.0} if only.is_empty() or "spirit" in only else {}
	var size := String(d.get("size", "M"))
	var pool := {}
	var kinds: Dictionary = rules.get("kinds", {"light": 1.0})
	for k in kinds:
		if not only.is_empty() and not k in only:
			continue
		if k == "heavy" and not bool(rules.get("heavies", true)):
			continue
		if EstateDifficulty.fits(k, size) and float(kinds[k]) > 0.0:
			pool[k] = float(kinds[k])
	if pool.is_empty():
		# The template had nothing this door fits: its smallest ghosts instead.
		for k in ["light", "spirit"]:
			if (only.is_empty() or k in only) and EstateDifficulty.fits(k, size):
				pool[k] = 1.0
	return pool


static func _pick(pool: Dictionary, rules: Dictionary, d: Dictionary, rng: RandomNumberGenerator) -> String:
	var hs := float(rules.get("heavy_share", 0.0))
	var only: Array = rules.get("only", [])
	if hs > 0.0 and bool(rules.get("heavies", true)) and (only.is_empty() or "heavy" in only) \
			and not bool(d.get("walls", false)) and EstateDifficulty.fits("heavy", String(d.get("size", "M"))) \
			and rng.randf() < hs:
		return "heavy"
	var sum := 0.0
	for k in pool:
		sum += float(pool[k])
	var r := rng.randf() * sum
	for k in pool:
		r -= float(pool[k])
		if r <= 0.0:
			return String(k)
	return String(pool.keys()[0])


static func _cheapest_fitting(pool: Dictionary, left: float) -> String:
	var best := ""
	var best_c := INF
	for k in pool:
		var c := EstateDifficulty.cost(k)
		if c <= left + 0.001 and c < best_c:
			best = String(k)
			best_c = c
	return best


## The modifiers of each round of a mission (13.5): the tier's count picked by
## the seed, each on one round (never the first); extreme has Over Budget on
## every round. `forced` (a gate, a weekly seed) adds to every round.
static func mods_for(rounds: int, tier: int, seed_value: int, forced: Array = []) -> Array:
	var out: Array = []
	for i in rounds:
		out.append(forced.duplicate())
	if tier >= EstateDifficulty.EXTREME:
		for m in out:
			if not "over_budget" in m:
				m.append("over_budget")
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed_value, "mods"])
	var pool: Array = EstateDifficulty.modifiers().keys().filter(func(k) -> bool:
		return k != "over_budget" or tier < EstateDifficulty.EXTREME)
	pool.sort()
	var n := EstateDifficulty.ivalue("modifiers", tier)
	for j in n:
		if pool.is_empty() or rounds <= 0:
			break
		var id: String = pool.pop_at(rng.randi_range(0, pool.size() - 1))
		var r := rng.randi_range(mini(1, rounds - 1), rounds - 1)
		if not id in out[r]:
			out[r].append(id)
	return out


## One round of a stand. `ctx`: {tier, party, seed, round, mods: [ids],
## wave_size (× from EstateScaling; default 1)}. Returns {spec: WaveSpec,
## orders: [{door, kind, wave}], budget, spent, mods, preview, health
## (× the object layer), speed}.
static func roll_round(rnd: Dictionary, doors: Array, ctx: Dictionary) -> Dictionary:
	var tier := int(ctx.get("tier", EstateDifficulty.MEDIUM))
	var round_i := int(ctx.get("round", 0))
	var mods: Array = ctx.get("mods", [])
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(ctx.get("seed", 0)), round_i, String(rnd.get("label", ""))])

	var budget := float(rnd.get("budget", 10.0)) * EstateDifficulty.value("budget", tier) \
			* float(ctx.get("wave_size", 1.0))
	var heavy_share := EstateDifficulty.value("heavy_share", tier)
	var walls_share := EstateDifficulty.value("walls_share", tier) \
			if round_i >= EstateDifficulty.ivalue("walls_from_round", tier) else 0.0
	var only: Array = []
	var focus := 0
	var health := 1.0
	for id in mods:
		var m: Dictionary = EstateDifficulty.modifiers().get(id, {})
		budget *= float(m.get("budget", 1.0))
		if m.has("heavy_share"):
			heavy_share = float(m.heavy_share)
		if m.has("walls_share"):
			walls_share = maxf(walls_share, float(m.walls_share))
		if m.has("only"):
			only = m.only
		if m.has("focus_doors"):
			focus = int(m.focus_doors)
		health *= float(m.get("object_health", 1.0))
	var heavies := round_i >= EstateDifficulty.ivalue("heavy_from_round", tier)
	var overlap := EstateDifficulty.value("overlap", tier)
	var special_chance := clampf(float(rnd.get("specials", 0.0)) * EstateDifficulty.value("elite", tier), 0.0, 1.0)

	var open := doors.filter(func(d) -> bool: return int(d.get("opens", 0)) <= round_i)
	var walls_door: Dictionary = {}
	for d in open:
		if bool(d.get("walls", false)):
			walls_door = d
	if focus > 0:
		open = _focus(open, focus, rng)

	var spec := WaveSpec.new()
	spec.label = String(rnd.get("label", "Round %d" % (round_i + 1)))
	spec.build_seconds = float(rnd.get("build", 15.0))
	var orders: Array = []
	var spent := 0.0
	var waves: Array = rnd.get("waves", [])
	# The round's walls budget (the tier's share) goes to the waves that name
	# "walls", split by their shares; if none names it, to the last wave.
	var walls_waves: Array = []
	if not walls_door.is_empty() and walls_share > 0.0:
		for wi in waves.size():
			if "walls" in (waves[wi].get("doors", []) as Array):
				walls_waves.append(wi)
		if walls_waves.is_empty() and not waves.is_empty():
			walls_waves.append(waves.size() - 1)
	var walls_shares := 0.0
	for wi in walls_waves:
		walls_shares += float(waves[wi].get("share", 1.0))
	# One special a round at most (its chance × the tier's elite), in the wave
	# with the biggest share (the last of equals): a small wave is not all one
	# special.
	var special_wave := -1
	if special_chance > 0.0 and (only.is_empty() or "special" in only) and rng.randf() < special_chance:
		var best := -1.0
		for wi in waves.size():
			if float(waves[wi].get("share", 1.0)) >= best:
				best = float(waves[wi].get("share", 1.0))
				special_wave = wi
	for wi in waves.size():
		var w: Dictionary = waves[wi]
		var w_budget := budget * float(w.get("share", 1.0 / maxf(waves.size(), 1.0)))
		var ids: Array = w.get("doors", [])
		var wdoors := open.filter(func(d) -> bool:
			return not bool(d.get("walls", false)) and (ids.is_empty() or String(d.id) in ids))
		if wdoors.is_empty():
			# Every door this wave named is shut (or focused away): the open ones instead.
			wdoors = open.filter(func(d) -> bool: return not bool(d.get("walls", false)))
		var w_orders: Array = []
		var to_walls := 0.0
		if wi in walls_waves and walls_shares > 0.0:
			to_walls = budget * walls_share * float(w.get("share", 1.0)) / walls_shares
		var door_budget := w_budget * (1.0 - (walls_share if not walls_waves.is_empty() else 0.0))
		var template := _template(round_i, rng)
		var rules := {"kinds": template.get("kinds", {}), "heavy_share": heavy_share,
				"heavies": heavies, "only": only}
		# The round's special first, at a door it fits, if it can pay.
		if wi == special_wave:
			var at := wdoors.filter(func(d) -> bool: return EstateDifficulty.fits("special", String(d.get("size", "M"))))
			if not at.is_empty() and door_budget >= EstateDifficulty.cost("special"):
				door_budget -= EstateDifficulty.cost("special")
				w_orders.append({"door": String(at[rng.randi_range(0, at.size() - 1)].id), "kind": "special"})
		w_orders.append_array(spend(door_budget, wdoors, rules, rng))
		if to_walls > 0.0:
			w_orders.append_array(spend(to_walls, [walls_door], rules, rng))
		for o in w_orders:
			o["wave"] = wi
			spent += EstateDifficulty.cost(String(o.kind))
		orders.append_array(w_orders)
		var wc := w.duplicate()
		wc["index"] = wi
		_add_groups(spec, wc, w_orders, overlap)
	for f in rnd.get("fixed", []):
		var g := spec.add_group()
		g.door_id = StringName(String(f.get("door", "")))
		g.count = Vector2i(1, 1)
		g.delay = float(f.get("delay", 0.0))
		g.spread = 1.0
		g.add_kind(StringName(String(f.get("kind", "light"))), 1)
		orders.append({"door": String(f.get("door", "")), "kind": String(f.get("kind", "")), "wave": -1})
	return {"spec": spec, "orders": orders, "budget": budget, "spent": spent, "mods": mods.duplicate(),
			"health": health, "preview": preview_of(orders, mods)}


## The heaviest-weighted `n` doors of `open` (ties by the seed) keep the whole
## budget; walls stay as they are.
static func _focus(open: Array, n: int, rng: RandomNumberGenerator) -> Array:
	var real := open.filter(func(d) -> bool: return not bool(d.get("walls", false)))
	var keep: Array = []
	while keep.size() < n and not real.is_empty():
		var sum := 0.0
		for d in real:
			sum += maxf(float(d.get("weight", 1.0)), 0.01)
		var r := rng.randf() * sum
		for i in real.size():
			r -= maxf(float(real[i].get("weight", 1.0)), 0.01)
			if r <= 0.0 or i == real.size() - 1:
				keep.append(real.pop_at(i))
				break
	keep.append_array(open.filter(func(d) -> bool: return bool(d.get("walls", false))))
	return keep


static func _template(round_i: int, rng: RandomNumberGenerator) -> Dictionary:
	var all := EstateDifficulty.templates()
	var ids: Array = all.keys().filter(func(k) -> bool: return int(all[k].get("from_round", 0)) <= round_i)
	ids.sort()
	if ids.is_empty():
		return {"kinds": {"light": 1.0}}
	var sum := 0.0
	for k in ids:
		sum += float(all[k].get("weight", 1.0))
	var r := rng.randf() * sum
	for k in ids:
		r -= float(all[k].get("weight", 1.0))
		if r <= 0.0:
			return all[k]
	return all[ids[0]]


## One wave's orders as groups, one per door: all its doors at once when
## `overlap` is 1, one after another when 0 (13.1), each door's share of the
## wave's `spawn_over` spread evenly.
static func _add_groups(spec: WaveSpec, w: Dictionary, orders: Array, overlap: float) -> void:
	var by_door := {}
	var order_ids: Array = []
	for o in orders:
		if not by_door.has(o.door):
			by_door[o.door] = {}
			order_ids.append(o.door)
		by_door[o.door][o.kind] = int(by_door[o.door].get(o.kind, 0)) + 1
	var gated: Array = order_ids.filter(func(id) -> bool: return id != "walls")
	var n := maxi(gated.size(), 1)
	var over := maxf(float(w.get("spawn_over", 15.0)), 0.5)
	var each := over * (overlap + (1.0 - overlap) / float(n))
	var step := (over - each) / float(maxi(n - 1, 1))
	var start := float(w.get("start", 0.0))
	for id in order_ids:
		var kinds: Dictionary = by_door[id]
		var count := 0
		for k in kinds:
			count += int(kinds[k])
		var g := spec.add_group()
		var i := gated.find(id)
		if id == "walls":
			g.source = SpawnGroup.Source.PERIMETER
			g.radius = WALLS_RADIUS
			g.delay = start
			g.interval = Vector2.ONE * (over / float(maxi(count, 1)))
		else:
			g.door_id = StringName(id)
			g.delay = start + step * float(i)
			g.interval = Vector2.ONE * (each / float(maxi(count, 1)))
		g.count = Vector2i(count, count)
		g.spread = 1.0
		for k in kinds:
			g.add_kind(StringName(k), int(kinds[k]))
		g.set_meta(&"wave", int(w.get("index", -1)))


## "portal 12 (light, medium)  walls 3 (spirit)  | Over Budget": by door, in order.
static func preview_of(orders: Array, mods: Array) -> String:
	var by_door := {}
	var ids: Array = []
	for o in orders:
		if not by_door.has(o.door):
			by_door[o.door] = [0, {}]
			ids.append(o.door)
		by_door[o.door][0] += 1
		by_door[o.door][1][o.kind] = true
	var parts: Array = []
	for id in ids:
		parts.append("%s %d (%s)" % [id, int(by_door[id][0]), ", ".join((by_door[id][1] as Dictionary).keys())])
	var line := "  ".join(parts)
	if not mods.is_empty():
		line += "  | " + ", ".join(mods.map(func(m) -> String: return EstateDifficulty.modifier_name(String(m))))
	return line


## A mission's rounds file (content/<pack>/data/<file>): {holdout: [...], defense: [...]}.
static func load_plan(rel: String) -> Dictionary:
	var path := ContentPacks.resolve(rel)
	if path == "":
		push_warning("SpawnPlanner: no %s in any pack" % rel)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
