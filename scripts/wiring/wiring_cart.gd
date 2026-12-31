class_name WiringCart
extends Node3D
## A minecart (Docs/MineWiring.md 43.3, 45): stage M1. It runs on rails
## (WiringRails) from rail to rail -- not free physics: it is on a rail at a
## part of the way to the next one (`cell`, `dir`, `t`), at `speed` m/s that
## friction slows. Pushed by someone walking into it; ridden (RMB in, jump
## out) -- the rider is carried, looks round freely, and W / S push it on or
## brake it. At a rail's end it stops. A child of the wiring (terrain frame);
## `w` is the wiring, untyped (never names MineWiring).

const FRICTION := 0.35
const MAX_SPEED := 8.0
const RIDE_ACCEL := 1.6
const BRAKE := 3.0
const PUSH_REACH := 0.75
const SEAT := 0.25
## Gravity along a slope (m/s/s): up a course slows it, down speeds it.
const SLOPE_G := 4.0

var w = null
var cell := Vector3i.ZERO
var dir := Vector3i(1, 0, 0)
var t := 0.0
var speed := 0.0
var rider := false
## "cart" or "chest" (M4: a chest cart's slots, Inventory.CHEST_SIZE).
var kind := "cart"
var slots: Array = []
## Hurting at speed (M4): HURT_SPEED and over, every HURT_EVERY s at most.
const HURT_SPEED := 3.0
const HURT_EVERY := 0.5
var _hurt_in := 0.0
var hurts := 0
var bumps := 0
## Held by an unpowered stop rail (M3).
var held := false
## Rails passed and stops at an end, for probes and gates.
var passed := 0
var ended := 0
## A probe's "W / S held": () -> -1, 0 or 1, instead of the input.
static var ride_fn := Callable()


static func make(p_w, at: Vector3i, p_dir: Vector3i, p_kind := "cart") -> WiringCart:
	var c := WiringCart.new()
	c.name = "Cart"
	c.w = p_w
	c.cell = at
	c.dir = p_dir
	c.kind = p_kind
	if p_kind == "chest":
		c.slots = Inventory._empty(Inventory.CHEST_SIZE)
	c._build()
	(p_w as Node).add_child(c)
	c._place()
	return c


## Where it is on the rails (terrain frame): between its rail's middle and
## the next one's.
func where() -> Vector3:
	var a := WiringRails.middle(w, cell)
	if dir == Vector3i.ZERO:
		return a
	return a.lerp(WiringRails.middle(w, cell + dir), t)


func _place() -> void:
	position = where()
	if dir != Vector3i.ZERO:
		rotation.y = atan2(-float(dir.z), float(dir.x))
		rotation.z = atan2(float(signi(dir.y)) * w._plate * 3.0, w._stud) if dir.y != 0 else 0.0


## One step of `dt` s: friction, the rider's push, the push of whoever walks
## into it, then along the rails.
func step(dt: float, push := Vector3.ZERO) -> void:
	if not WiringRails.rail_at(w, cell):
		return   # its rail was taken (the wiring takes the cart off then)
	var d := Vector3(WiringRails.flat(dir))
	# Someone walking into it: as fast as they push, either way along it.
	if push != Vector3.ZERO and dir != Vector3i.ZERO:
		var along := push.dot(d)
		if along > speed + 0.1:
			speed = minf(along, MAX_SPEED)
		elif along < -0.3 and speed < 0.3:
			_reverse()
			speed = minf(-along, MAX_SPEED)
	if rider:
		var k := int(ride_fn.call()) if ride_fn.is_valid() else \
				(1 if Input.is_action_pressed(&"move_forward") else (-1 if Input.is_action_pressed(&"move_back") else 0))
		if k > 0:
			speed = minf(speed + RIDE_ACCEL * dt, MAX_SPEED)
		elif k < 0:
			speed = maxf(speed - BRAKE * dt, 0.0)
	speed = maxf(speed - FRICTION * dt, 0.0)
	# The rail under it (M3): a booster pushes on or brakes; a stop holds it
	# until powered, then lets it go.
	match WiringRails.kind_at(w, cell):
		&"booster_rail":
			if WiringRails.powered(w, cell):
				if speed < WiringRails.BOOST_SPEED:
					speed = minf(speed + WiringRails.BOOST_ACCEL * dt, WiringRails.BOOST_SPEED)
			else:
				speed = maxf(speed - WiringRails.BOOST_BRAKE * dt, 0.0)
		&"stop_rail":
			# Standing still on it unpowered: held, however it came to be
			# there (set on it, or stopped on it).
			if not held and speed <= 0.0 and t <= 0.0 and not WiringRails.powered(w, cell):
				held = true
			if held:
				if WiringRails.powered(w, cell):
					held = false
					speed = maxf(speed, WiringRails.STOP_RELEASE)
				else:
					speed = 0.0
	# On a slope: gravity along it (M2). Rolling back down when it stops on one.
	if dir.y != 0:
		speed -= SLOPE_G * signf(float(dir.y)) * dt
		if speed < 0.0:
			_reverse()
			speed = -speed
	if speed <= 0.0 or dir == Vector3i.ZERO:
		return
	# Fast, it hurts whoever it runs into (not its rider, above it).
	_hurt_in -= dt
	if speed >= HURT_SPEED and _hurt_in <= 0.0:
		var box := AABB(position - Vector3(w._stud * 0.5, 0.0, w._stud * 0.5), Vector3(w._stud, w._plate * 2.4, w._stud))
		var n := WiringFloor.hurt(w, box, clampf(speed * 0.1, 0.3, 1.0), true, position.y + w._plate * 2.0)
		if n > 0:
			hurts += n
			_hurt_in = HURT_EVERY
	var stud: float = w._stud
	var plate: float = w._plate
	var length := stud if dir.y == 0 else sqrt(stud * stud + pow(plate * 3.0, 2))
	t += speed * dt / length
	while t >= 1.0:
		t -= 1.0
		cell += dir
		passed += 1
		var nd := WiringRails.next_dir(w, cell, dir)
		if nd == Vector3i.ZERO:
			# The end of the line: it stops on its last rail.
			t = 0.0
			speed = 0.0
			ended += 1
			break
		dir = nd
		if WiringRails.kind_at(w, cell) == &"stop_rail" and not WiringRails.powered(w, cell):
			# Held at the stop's middle until it is powered.
			t = 0.0
			speed = 0.0
			held = true
			break
	_place()


## Turned round: from the far rail back toward this one.
func _reverse() -> void:
	if dir == Vector3i.ZERO:
		return
	if WiringRails.rail_at(w, cell + dir) and t > 0.0:
		cell += dir
		t = 1.0 - t
	else:
		t = 0.0
	dir = -dir


## Velocity (terrain frame), for the rider's landing and pushes.
func velocity() -> Vector3:
	var v := Vector3(dir.x * w._stud, dir.y * w._plate, dir.z * w._stud)
	return v.normalized() * speed if v != Vector3.ZERO else Vector3.ZERO


func _build() -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var body := AnimatableBody3D.new()
	body.name = "Body"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	body.sync_to_physics = false
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(stud * 0.95, plate * 2.2, stud * 0.8)
	shape.shape = bs
	shape.position = Vector3(0, plate * 1.6, 0)
	body.add_child(shape)
	add_child(body)
	var iron: StandardMaterial3D = w._mat(Color(0.35, 0.36, 0.4), 0.4)
	var dark: StandardMaterial3D = w._mat(Color(0.12, 0.12, 0.13), 0.7)
	w._add_box(self, Vector3(stud * 0.95, plate * 0.4, stud * 0.8), Vector3(0, plate * 0.75, 0), iron)
	for sz in [-1, 1]:
		w._add_box(self, Vector3(stud * 0.95, plate * 1.6, stud * 0.06), Vector3(0, plate * 1.7, sz * stud * 0.37), iron)
	for sx in [-1, 1]:
		w._add_box(self, Vector3(stud * 0.06, plate * 1.6, stud * 0.8), Vector3(sx * stud * 0.45, plate * 1.7, 0), iron)
		for sz in [-1, 1]:
			w._add_box(self, Vector3(stud * 0.2, plate * 0.5, stud * 0.06), Vector3(sx * stud * 0.28, plate * 0.35, sz * stud * 0.33), dark)
	if kind == "chest":
		w._add_box(self, Vector3(stud * 0.8, plate * 1.4, stud * 0.66), Vector3(0, plate * 1.65, 0), w._mat(Color(0.55, 0.38, 0.2), 0.8))
		w._add_box(self, Vector3(stud * 0.82, plate * 0.15, stud * 0.68), Vector3(0, plate * 2.2, 0), w._mat(Color(0.35, 0.36, 0.4), 0.4))
