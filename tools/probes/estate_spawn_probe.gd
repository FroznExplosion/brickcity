extends SceneTree
## Headless: the difficulty table and the budget spawn director's planning
## half (Docs/HauntRun.md 13.1, 13.3, 13.5; EstateDifficulty, SpawnPlanner).
##
##   godot --headless --path . --script res://tools/probes/estate_spawn_probe.gd
##
## What each check is for:
##   table      tiers read from the data file, mods may name only what they
##              change (unknown keys reported), names parse both ways.
##   sizes      a door never spawns a ghost bigger than it; walls buy spirits.
##   budget     a roll never spends more than it was given, and a harder tier
##              or a bigger party gets more.
##   seed       the same seed rolls the same round; another seed another.
##   waves      a round's timed waves become groups at their start times; with
##              overlap 0 a wave's doors go one after another.
##   modifiers  extreme has Over Budget every round; the tier's count; Hollow
##              is spirits only, Focused one door, Swarm no heavies, Armored
##              doubles the object layer.
##   plan       the Brickwell House's plan file reads and rolls: the boss is
##              always in the last round, a shut door gets nothing.

var tally := [0, 0]


func _ok(label: String, ok: bool) -> void:
	tally[0 if ok else 1] += 1
	print("[spawn] %s  %s" % ["ok  " if ok else "FAIL", label])


func _init() -> void:
	EstateDifficulty.reload()
	_table()
	_sizes()
	_budget()
	_seed()
	_waves()
	_modifiers()
	_plan()
	print("[spawn] %d ok, %d FAIL" % tally)
	quit(1 if tally[1] > 0 else 0)


func _table() -> void:
	_ok("table: budget easy < medium < hard < extreme",
			EstateDifficulty.value("budget", 0) < EstateDifficulty.value("budget", 1)
			and EstateDifficulty.value("budget", 1) < EstateDifficulty.value("budget", 2)
			and EstateDifficulty.value("budget", 2) < EstateDifficulty.value("budget", 3))
	_ok("table: no key the file names is unknown (%s)" % ", ".join(EstateDifficulty.unknown_keys),
			EstateDifficulty.unknown_keys.is_empty())
	_ok("table: names parse ('hard' 2, '0' easy, junk medium)",
			EstateDifficulty.parse("hard") == 2 and EstateDifficulty.parse("0") == 0
			and EstateDifficulty.parse("??") == EstateDifficulty.MEDIUM)
	_ok("table: a heavy costs more than a light", EstateDifficulty.cost("heavy") > EstateDifficulty.cost("light"))
	_ok("table: tower possession never on easy or medium",
			EstateDifficulty.value("tower_possess", 0) == 0.0 and EstateDifficulty.value("tower_possess", 1) == 0.0
			and EstateDifficulty.value("tower_possess", 2) > 0.0)
	_ok("table: the hub's tier list says what each tier changes",
			EstateDifficulty.summary(0).contains("no spirits through walls")
			and EstateDifficulty.summary(3).contains("Over Budget")
			and EstateDifficulty.list_text(2).split("\n").size() == 4
			and EstateDifficulty.list_text(2).split("\n")[2].begins_with(">"))
	_ok("table: no emergency build to buy on extreme",
			EstateDifficulty.ivalue("emergency_buy", 3) == 0 and EstateDifficulty.ivalue("emergency_buy", 1) > 0)


func _doors() -> Array:
	return [{"id": "big", "size": "L", "weight": 1.0}, {"id": "small", "size": "S", "weight": 1.0},
			{"id": "boss", "size": "BOSS", "weight": 1.0}, {"id": "walls", "walls": true}]


func _sizes() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var rules := {"kinds": {"light": 1, "medium": 1, "heavy": 1, "thrower": 1}, "heavy_share": 0.5}
	var orders := SpawnPlanner.spend(200.0, _doors(), rules, rng)
	var bad := orders.filter(func(o) -> bool:
		var d: Dictionary = _doors().filter(func(x) -> bool: return x.id == o.door)[0]
		if bool(d.get("walls", false)):
			return o.kind != "spirit"
		return not EstateDifficulty.fits(o.kind, String(d.size)))
	_ok("sizes: every ghost fits its door, walls only spirits (%d bought, %d wrong)" % [orders.size(), bad.size()],
			not orders.is_empty() and bad.is_empty())
	_ok("sizes: the small door got no heavy", orders.filter(func(o) -> bool:
			return o.door == "small" and o.kind == "heavy").is_empty())
	_ok("sizes: the large door got heavies at heavy_share 0.5", not orders.filter(func(o) -> bool:
			return o.door == "big" and o.kind == "heavy").is_empty())


func _round() -> Dictionary:
	return {"label": "probe", "build": 10, "budget": 30, "specials": 0.0,
		"waves": [{"start": 0, "spawn_over": 10, "share": 0.5, "doors": ["big", "small"]},
			{"start": 20, "spawn_over": 10, "share": 0.5, "doors": ["big", "small", "walls"]}]}


func _budget() -> void:
	var easy := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 0, "seed": 1, "round": 2})
	var hard := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 2, "seed": 1, "round": 2})
	var four := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 2, "seed": 1, "round": 2, "wave_size": 2.6})
	_ok("budget: never overspent (easy %.1f/%.1f, hard %.1f/%.1f)" % [easy.spent, easy.budget, hard.spent, hard.budget],
			easy.spent <= easy.budget + 0.01 and hard.spent <= hard.budget + 0.01 and four.spent <= four.budget + 0.01)
	_ok("budget: hard buys more than easy, four players more than one (%.0f %.0f %.0f)" % [easy.spent, hard.spent, four.spent],
			hard.spent > easy.spent and four.spent > hard.spent)
	_ok("budget: most of it is spent (%.1f of %.1f)" % [hard.spent, hard.budget], hard.spent >= hard.budget - 2.0)


func _seed() -> void:
	var a := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 1, "seed": 42, "round": 1})
	var b := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 1, "seed": 42, "round": 1})
	var c := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 1, "seed": 43, "round": 1})
	_ok("seed: the same seed rolls the same round", JSON.stringify(a.orders) == JSON.stringify(b.orders))
	_ok("seed: another seed rolls another", JSON.stringify(a.orders) != JSON.stringify(c.orders))


func _waves() -> void:
	var r := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 0, "seed": 3, "round": 0})
	var spec: WaveSpec = r.spec
	var late := spec.groups.filter(func(g: SpawnGroup) -> bool: return g.delay >= 20.0)
	_ok("waves: the second wave's groups start at 20 s or later (%d)" % late.size(), not late.is_empty())
	var first := spec.groups.filter(func(g: SpawnGroup) -> bool: return g.delay < 20.0)
	var delays: Array = first.map(func(g: SpawnGroup) -> float: return g.delay)
	delays.sort()
	_ok("waves: on easy (overlap 0) a wave's doors go one after another (%s)" % str(delays),
			delays.size() < 2 or delays[1] > delays[0])
	var x := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 3, "seed": 3, "round": 0})
	var xd: Array = (x.spec as WaveSpec).groups.filter(func(g: SpawnGroup) -> bool:
		return g.delay < 20.0).map(func(g: SpawnGroup) -> float: return g.delay)
	_ok("waves: on extreme (overlap 1) they go at once (%s)" % str(xd),
			xd.all(func(d) -> bool: return is_equal_approx(float(d), float(xd[0]))))
	var walls := (r.spec as WaveSpec).groups.filter(func(g: SpawnGroup) -> bool: return g.is_perimeter())
	_ok("waves: no walls on easy (walls_from_round 99)", walls.is_empty())
	var h := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 2, "seed": 3, "round": 2})
	var hw := (h.spec as WaveSpec).groups.filter(func(g: SpawnGroup) -> bool: return g.is_perimeter())
	_ok("waves: walls on hard by round 3, a perimeter group (%d)" % hw.size(), hw.size() == 1)


func _modifiers() -> void:
	var x := SpawnPlanner.mods_for(4, EstateDifficulty.EXTREME, 9)
	_ok("modifiers: extreme has Over Budget every round",
			x.all(func(m) -> bool: return "over_budget" in m))
	var e := SpawnPlanner.mods_for(4, EstateDifficulty.EASY, 9)
	_ok("modifiers: none on easy", e.all(func(m) -> bool: return (m as Array).is_empty()))
	var h := SpawnPlanner.mods_for(4, EstateDifficulty.HARD, 9)
	var n := 0
	for m in h:
		n += (m as Array).size()
	_ok("modifiers: one on hard, never on the first round (%s)" % str(h), n == 1 and (h[0] as Array).is_empty())
	var hollow := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 2, "seed": 5, "round": 2, "mods": ["hollow"]})
	_ok("modifiers: Hollow is spirits only", not hollow.orders.is_empty()
			and hollow.orders.all(func(o) -> bool: return o.kind == "spirit"))
	var focus := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 2, "seed": 5, "round": 2, "mods": ["focused"]})
	var doors := {}
	for o in focus.orders:
		if o.door != "walls":
			doors[o.door] = true
	_ok("modifiers: Focused sends through one door (%s)" % str(doors.keys()), doors.size() == 1)
	var swarm := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 3, "seed": 5, "round": 2, "mods": ["swarm"]})
	_ok("modifiers: Swarm buys no heavies", swarm.orders.all(func(o) -> bool: return o.kind != "heavy"))
	var plain := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 2, "seed": 5, "round": 2})
	var over := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 2, "seed": 5, "round": 2, "mods": ["over_budget"]})
	_ok("modifiers: Over Budget spends half again (%.0f -> %.0f)" % [plain.budget, over.budget],
			is_equal_approx(over.budget, plain.budget * 1.5))
	var arm := SpawnPlanner.roll_round(_round(), _doors(), {"tier": 2, "seed": 5, "round": 2, "mods": ["armored"]})
	_ok("modifiers: Armored doubles the object layer", is_equal_approx(float(arm.health), 2.0))
	_ok("modifiers: the preview names them", String(over.preview).contains("Over Budget"))


func _plan() -> void:
	var plan := SpawnPlanner.load_plan("data/brickwell_rounds.json")
	_ok("plan: the Brickwell House's plan reads (holdout %d, defense %d)" % [
			(plan.get("holdout", []) as Array).size(), (plan.get("defense", []) as Array).size()],
			(plan.get("holdout", []) as Array).size() == 1 and (plan.get("defense", []) as Array).size() == 4)
	var lanes := [{"id": "portal", "size": "BOSS", "weight": 2.0, "opens": 0},
			{"id": "chute", "size": "S", "weight": 1.0, "opens": 1},
			{"id": "stair", "size": "M", "weight": 1.0, "opens": 2}]
	var doors := HauntStand.spawn_doors(lanes)
	for t in 4:
		var last := SpawnPlanner.roll_round(plan.defense[3], doors, {"tier": t, "seed": 11, "round": 3})
		var bosses := (last.orders as Array).filter(func(o) -> bool: return o.kind == "boss")
		if bosses.size() != 1:
			_ok("plan: the boss in the last round on %s" % EstateDifficulty.tier_name(t), false)
			return
	_ok("plan: the boss is in the last round on every tier", true)
	var r0 := SpawnPlanner.roll_round(plan.defense[0], doors, {"tier": 3, "seed": 11, "round": 0})
	_ok("plan: round 1 sends nothing down the shut chute and stair",
			(r0.orders as Array).all(func(o) -> bool: return o.door in ["portal", "walls"]))
	var r1 := SpawnPlanner.roll_round(plan.defense[1], doors, {"tier": 1, "seed": 11, "round": 1})
	_ok("plan: the chute (a small door) sends only small ghosts",
			(r1.orders as Array).filter(func(o) -> bool: return o.door == "chute").all(func(o) -> bool:
				return EstateDifficulty.size_of(o.kind) == "S"))
