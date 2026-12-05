class_name StandTowers
extends RefCounted
## The towers a stand builds (Docs/HauntRun.md 5, 12.4): the defense scene's
## brick wall, Stud Blaster, Plasma Ward and Plasma Trapper, made the way
## DefenseScene makes them (DefenseBuild bricks, DefenseLooks heads, the
## trapper's VacuumBeam), for a TDBuilder of the mission's.
##
## A copy of DefenseScene's factories, not a use of them: those are methods
## of the defense scene. The player's loadout (HauntRun 8.3) will pick which of
## these a stand offers; today every stand offers all four.

const PLASMA := &"plasma"
## The kit: id -> [name, cost, currency, one entry per level's upgrade cost].
const KIT := {
	&"wall": ["Brick Wall", 40.0, &"", [30.0, 70.0]],
	&"blaster": ["Stud Blaster", 100.0, &"", [90.0, 200.0]],
	&"cannon": ["Brick Cannon", 180.0, &"", [160.0, 340.0]],
	&"ward": ["Plasma Ward", 40.0, PLASMA, [35.0, 80.0]],
	&"trapper": ["Plasma Trapper", 110.0, PLASMA, [100.0, 220.0]],
}

var bricks: DefenseBricks
var ghosts: DefenseGhosts
## A shot fired: func(from: Vector3, to: Vector3). Cosmetic (a tracer).
var on_shot := Callable()


## Every tower of the kit into `builder`.
func stock(builder: TDBuilder) -> void:
	for id in KIT:
		var k: Array = KIT[id]
		var cur: StringName = k[2] if k[2] != &"" else TDBuilder.MAIN
		builder.add_entry(id, k[0], k[1],
				func() -> TDDamageable: return make(id, false) as TDDamageable,
				func() -> Node3D: return make(id, true),
				1 if id in [&"wall", &"ward"] else 0, id in [&"wall", &"ward"],
				PackedFloat32Array(k[3]), cur)
	builder.upgrade_sink = _apply_level


func make(id: StringName, preview: bool) -> Node3D:
	match id:
		&"wall":
			return _wall(preview)
		&"blaster":
			return _blaster(preview)
		&"cannon":
			return _cannon(preview)
		&"ward":
			return _ward(preview)
		&"trapper":
			return _trapper(preview)
	return null


func _wall(preview: bool) -> Node3D:
	var b := TDBlocker.new()
	b.name = "Wall"
	b.max_health = 600.0
	b.radius = 1.6
	b.stop_gap = 0.9
	b.footprint = Vector2(1.4, 0.35)
	b.stops = [DefenseGhosts.CH_OBJECT]
	if preview:
		b.add_child(DefenseLooks.barricade(true))
	else:
		b.add_child(DefenseBuild.make(bricks, &"wall", b.max_health))
		_wire(b)
	return b


func _blaster(preview: bool) -> Node3D:
	var t := TDTurret.new()
	t.name = "StudBlaster"
	t.max_health = 400.0
	t.radius = 1.3
	t.stop_gap = 0.9
	t.fire_range = 11.0
	t.fire_damage = 9.0
	t.fire_interval = 0.22
	t.element_id = &"object"
	t.targets = [DefenseGhosts.CH_OBJECT]
	t.stops = [DefenseGhosts.CH_OBJECT]
	var parts := DefenseLooks.blaster(preview)
	if preview:
		t.add_child(parts[0])
		return t
	var look: Node3D = parts[0]
	var head: Node3D = parts[1]
	look.remove_child(head)
	look.free()
	var r := DefenseBricks.recipe(&"blaster")
	head.position = Vector3.UP * (r.chunk_dims().y * BrickWorld.get_plate_metres() if r != null else 2.0)
	t.add_child(head)
	t.head = head
	t.add_child(DefenseBuild.make(bricks, &"blaster", t.max_health))
	_wire(t)
	t.damage_sink = func(body: Node3D, amount: float, _e: StringName) -> float:
		return ghosts.kinetic(body, amount)
	t.fired.connect(func(target: Node3D, _amount: float) -> void:
		if on_shot.is_valid() and t.head != null and is_instance_valid(target):
			on_shot.call(t.head.global_position + Vector3.UP * 0.35, target.global_position))
	return t


func _cannon(preview: bool) -> Node3D:
	var t := TDTurret.new()
	t.name = "BrickCannon"
	t.max_health = 700.0
	t.radius = 1.6
	t.stop_gap = 1.0
	t.fire_range = 15.0
	t.fire_damage = 70.0
	t.fire_interval = 1.6
	t.set_meta(&"splash", 2.2)
	t.element_id = &"object"
	t.targets = [DefenseGhosts.CH_OBJECT]
	t.stops = [DefenseGhosts.CH_OBJECT]
	var parts := DefenseLooks.cannon(preview)
	if preview:
		t.add_child(parts[0])
		return t
	var look: Node3D = parts[0]
	var head: Node3D = parts[1]
	look.remove_child(head)
	look.free()
	var r := DefenseBricks.recipe(&"cannon")
	head.position = Vector3.UP * (r.chunk_dims().y * BrickWorld.get_plate_metres() if r != null else 2.0)
	t.add_child(head)
	t.head = head
	t.add_child(DefenseBuild.make(bricks, &"cannon", t.max_health))
	_wire(t)
	t.damage_sink = func(body: Node3D, amount: float, _e: StringName) -> float:
		var dealt := ghosts.kinetic(body, amount)
		# The cannon's shot lands on everyone near the one it hit.
		for g in ghosts.ghosts:
			if is_instance_valid(g) and g != body and g.global_position.distance_to(body.global_position) <= 2.2:
				ghosts.kinetic(g, amount * 0.5)
		return dealt
	return t


## What a repair costs (bricks): half the tower's price for the share of
## its health gone (HauntRun.md 10.5's repair, Dungeon Defenders' way).
static func repair_cost(item: TDDamageable, kind: StringName) -> float:
	var k: Array = KIT.get(kind, ["", 0.0])
	return float(k[1]) * 0.5 * (1.0 - item.health_fraction())


## Build a damaged tower back to whole: its bricks laid again (a fresh
## DefenseBuild) at its full health. The knocked-out bricks are rubble; these
## are new ones.
func repair(item: TDDamageable, kind: StringName) -> void:
	var old := item.get_node_or_null(^"Bricks") as DefenseBuild
	var top := item.max_health
	if old != null:
		top = old.max_hp
		item.remove_child(old)
		old.queue_free()
	var fresh := DefenseBuild.make(bricks, kind, top)
	fresh.name = "Bricks"
	item.add_child(fresh)
	item.set_health_delegate(fresh)


func _ward(preview: bool) -> Node3D:
	var b := TDBlocker.new()
	b.name = "PlasmaWard"
	b.max_health = 450.0
	b.radius = 1.6
	b.stop_gap = 0.9
	b.footprint = Vector2(1.4, 0.35)
	b.stops = [DefenseGhosts.CH_SPIRIT]
	if preview:
		b.add_child(DefenseLooks.ward(true))
	else:
		b.add_child(DefenseBuild.make(bricks, &"ward", b.max_health))
		b.add_child(DefenseLooks.plasma_sheet(DefenseLooks.STUD * 4.0, DefenseLooks.BRICK * 4.0))
		_wire(b)
	return b


func _trapper(preview: bool) -> Node3D:
	var b := TDBlocker.new()
	b.name = "PlasmaTrapper"
	b.max_health = 400.0
	b.radius = 1.3
	b.stop_gap = 0.9
	b.stops = [DefenseGhosts.CH_SPIRIT]
	var parts := DefenseLooks.trapper(preview)
	if preview:
		b.add_child(parts[0])
		return b
	var head: Node3D = parts[1]
	(parts[0] as Node3D).remove_child(head)
	(parts[0] as Node3D).free()
	var r := DefenseBricks.recipe(&"trapper")
	head.position = Vector3.UP * (r.chunk_dims().y * BrickWorld.get_plate_metres() if r != null else 2.2)
	b.add_child(head)
	b.add_child(DefenseBuild.make(bricks, &"trapper", b.max_health))
	_wire(b)
	ghosts.arm_trapper(b, head)
	return b


func _wire(b: TDBlocker) -> void:
	b.destroyed.connect(func() -> void: b.queue_free())


## A level makes a tower better at its own job (DefenseScene._apply_level).
func _apply_level(item: TDBlocker, level: int) -> void:
	var k := pow(1.35, level - 1)
	var beam := item.get_meta(&"beam", null) as VacuumBeam
	if beam != null:
		beam.max_targets = [3, 5, 8][level - 1]
		beam.max_specials = [1, 2, 4][level - 1]
		beam.damage_per_second = DefenseGhosts.TRAPPER_DPS * [1.0, 1.25, 1.6][level - 1]
	if item is TDTurret:
		var t := item as TDTurret
		if not t.has_meta(&"base_damage"):
			t.set_meta(&"base_damage", t.fire_damage)
			t.set_meta(&"base_range", t.fire_range)
		t.fire_damage = float(t.get_meta(&"base_damage")) * k
		t.fire_range = float(t.get_meta(&"base_range")) + (level - 1) * 1.5
	var b := item.get_node_or_null(^"Bricks") as DefenseBuild
	if b != null:
		b.scale_health(1.25)
		item.refresh_delegate_max()
