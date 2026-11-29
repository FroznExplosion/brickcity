class_name DefenseBuild
extends Node
## One brick build standing on the field (Docs/Defense.md 6), and the health
## delegate of the TD item it sits under: TDDamageable finds a child with
## `apply_impact`, `is_dead`, `total_current` and `died`, and hands it every swing.
##
## Health stays a number -- the module's threat forecast and the HUD read it --
## and the bricks follow it: as it falls, bricks are knocked out at the
## attacker's chest height on its side until the standing share matches. It
## dies when health is gone, when fewer than `dead_share` of its bricks stand,
## or when its key course (a turret's top, which the gun stands on) is gone.
## Dead, its bottom course is cut and the rest comes down (DefenseBricks.fell).

signal died

## Health, in the module's numbers.
var max_hp := 500.0
## Below this share of its bricks standing it is dead.
var dead_share := 0.25
## Bricks out at this share of health gone: the last ones go with the fall.
var knock_share := 0.5
## How wide a knock is, in metres.
var knock_radius := 0.3
## The id it was laid from (DefenseBuilds.IDS).
var id := &""
## Filled when laid (DefenseBricks.lay).
var laid := {}
var bricks: DefenseBricks

var _hp := 500.0
var _dead := false
var _count := 0
## Block ids of the key course; empty = no key.
var _key := PackedInt32Array()
var _rng := RandomNumberGenerator.new()
var _clearing := false
## Bricks knocked out by blows (not those that fell after).
var _knocked := 0


static func make(p_bricks: DefenseBricks, p_id: StringName, hp: float) -> DefenseBuild:
	var b := DefenseBuild.new()
	b.name = "Bricks"
	b.bricks = p_bricks
	b.id = p_id
	b.max_hp = hp
	b._hp = hp
	return b


func _ready() -> void:
	_rng.seed = hash(get_path())
	_lay.call_deferred()


## Laid once the builder has put the item where it goes and turned it.
func _lay() -> void:
	var item := get_parent() as Node3D
	if item == null or not laid.is_empty() or _dead:
		return
	var r := DefenseBricks.recipe(id)
	if r == null:
		push_error("DefenseBuild: no build '%s'" % id)
		return
	laid = bricks.lay(r, item.global_transform)
	_count = bricks.world.get_alive_block_count(int(laid.chunk))
	bricks.adopt(self)
	# The key course: every block starting on the build's highest course. Block
	# ids are recipe order (BuildRecipe: placement order IS block id order).
	if DefenseBuilds.has_key(id) and int(laid.placed) == r.size():
		var top := -1
		for i in r.size():
			top = maxi(top, r.cell_of(i).y)
		for i in r.size():
			if r.cell_of(i).y == top:
				_key.append(i)


func _exit_tree() -> void:
	# Scrapped or sold: it goes whole. Dying, it has moved under the bricks
	# node (_die) and stays to fall; it goes after RUBBLE_SECONDS.
	if not _dead and bricks != null and is_instance_valid(bricks):
		bricks.forget(self)


# ------------------------------------------------------- the health delegate

func apply_impact(amount: float, _element_id: StringName = &"", _extra := 1.0) -> void:
	if _dead or amount <= 0.0:
		return
	_hp = maxf(_hp - amount, 0.0)
	_knock()
	if _hp <= 0.0:
		_die()


func is_dead() -> bool:
	return _dead


func total_current() -> float:
	return 0.0 if _dead else _hp


## An upgrade: more health, the same bricks.
func scale_health(k: float) -> void:
	var was := max_hp
	max_hp *= k
	_hp += max_hp - was


# ------------------------------------------------------------------ bricks

func standing_share() -> float:
	if laid.is_empty() or _count <= 0:
		return 1.0
	return float(bricks.world.get_alive_block_count(int(laid.chunk))) / float(_count)


func key_standing() -> bool:
	if _key.is_empty() or laid.is_empty():
		return true
	for bid in _key:
		if bricks.world.is_block_alive(int(laid.chunk), bid):
			return true
	return false


## Knock bricks out until the share standing is what the health says.
func _knock() -> void:
	if laid.is_empty():
		return
	# Bricks KNOCKED OUT follow health, in whole bricks (a wall of ten loses its
	# first a tenth of the way down, not on the first swing). What falls because
	# of a knock is not counted: a hole at chest height drops the courses over it,
	# and counting those emptied a wall at half health (measured 2026-11-29).
	var due := floori((1.0 - _hp / maxf(max_hp, 1.0)) * knock_share * _count + 0.001)
	var tries := 0
	while _knocked < due and tries < 6:
		tries += 1
		var p := _knock_point()
		var n := bricks.hit(self, p, knock_radius)
		if n == 0:
			# Nothing there any more: try the middle of the build, a little higher.
			n = bricks.hit(self, p.lerp(_centre(), 0.5) + Vector3.UP * 0.2, knock_radius * 1.5)
		_knocked += maxi(n, 1)


## Where the nearest attacker would strike it: its side of the build, at chest
## height (or up the column, for a narrow tower), a little in from the surface.
func _knock_point() -> Vector3:
	var item := get_parent() as Node3D
	var c := _centre()
	var from := c + Vector3(_rng.randf_range(-1, 1), 0.0, _rng.randf_range(-1, 1)) * 2.0
	var f = item.get(&"field")
	if f is TDField:
		var best := INF
		for a in (f as TDField).agents():
			if a.target_blocker == item or a.target_objective == item:
				var d: float = a.body_position().distance_to(c)
				if d < best:
					best = d
					from = a.body_position()
	var flat := Vector3(from.x - c.x, 0.0, from.z - c.z)
	var reach := _half_extent()
	var dir := flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD
	var y := clampf(_rng.randf_range(0.5, 1.3), 0.2, _height() - 0.15)
	return Vector3(c.x, item.global_position.y + y, c.z) + dir * maxf(reach - 0.15, 0.1)


func _centre() -> Vector3:
	return (get_parent() as Node3D).global_position


func _half_extent() -> float:
	var stud := BrickWorld.get_stud_metres()
	var d: Vector3i = laid.dims
	return minf(d.x, d.z) * stud * 0.5


func _height() -> float:
	return (laid.dims as Vector3i).y * BrickWorld.get_plate_metres()


## DefenseBricks: a collapse step took pieces off.
func lost_bricks() -> void:
	if not _dead and (standing_share() < dead_share or not key_standing()):
		_die()


## DefenseBricks: it has stopped falling.
func settled() -> void:
	if _dead:
		if not _clearing:
			_clearing = true
			get_tree().create_timer(DefenseBricks.RUBBLE_SECONDS).timeout.connect(func() -> void:
				bricks.forget(self)
				queue_free())
		return
	lost_bricks()


func _die() -> void:
	if _dead:
		return
	_dead = true
	_hp = 0.0
	# Out from under the item before the item goes (the scene frees a fallen
	# tower): the bricks keep coming down without it.
	if get_parent() != bricks:
		reparent(bricks)
	bricks.fell(self)
	died.emit()
