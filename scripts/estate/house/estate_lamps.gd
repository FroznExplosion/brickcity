class_name EstateLamps
extends Node3D
## A wing's lamps by circuit (Docs/EstateHub.md 8 item 2; EstateHouse.md 9.11).
##
## A lamp is a mark in the build, recipe.meta["estate"]["lamps"]:
##     {"id", "circuit", "at": [cell x, y, z], "colour": [r, g, b] (0..1),
##      "range": metres (6), "energy": (1.2)}
## drawn as a small glowing shade at that cell (its bulb) and an OmniLight3D
## under it. The hub's fuses switch a circuit (`set_circuit`): like the
## panels, the state is the committer's (HubState's `hub/fuse/<id>`), this
## is the look on every machine.
##
## Cost: one light a lamp, no shadows, faded out past FADE_M (Forward+ lights
## are clustered: tens are cheap; Docs/Lighting.md 6.3). The nearest few may
## cast shadows later through the lighting rig's near-lamp budget.
##
## A child of the wing's shell (its space is the shell's).

const FADE_M := 28.0
const SHADE_SIZE := Vector3(0.5, 0.18, 0.5)
## Full decay: the lamps' colour moves this way, and lose this share of light.
const DECAY_COLOUR := Color(0.6, 0.66, 0.6)
const DECAY_DIM := 0.5

var shell: EstateShell
## id -> {mark, circuit, light, shade, on (its circuit), up (its room streamed in)}
var lamps := {}


func _init() -> void:
	name = "Lamps"


## The lamp marks of a build.
static func lamp_marks(r: BuildRecipe) -> Array:
	var out := []
	var est: Dictionary = r.meta.get("estate", {})
	for m in est.get("lamps", []):
		if m is Dictionary and str(m.get("id", "")) != "":
			out.append(m)
	return out


## Add or replace (same id) a lamp mark on `r`.
static func set_lamp_mark(r: BuildRecipe, m: Dictionary) -> void:
	if not r.meta.has("estate"):
		r.meta["estate"] = {}
	var est: Dictionary = r.meta["estate"]
	var list: Array = est.get("lamps", [])
	list = list.filter(func(x) -> bool: return str(x.get("id", "")) != str(m.get("id", "")))
	list.append(m)
	est["lamps"] = list


## Lay every lamp of `r` (the build `shell` was made from), all on.
func setup(p_shell: EstateShell, r: BuildRecipe) -> void:
	shell = p_shell
	var cell := BrickWorld.get_cell_size()
	for m: Dictionary in lamp_marks(r):
		var at := shell.cell_position(BuildRecipe.cell_from(m.get("at"))) + Vector3(cell.x, 0.0, cell.z) * 0.5
		var c: Array = m.get("colour", [1.0, 0.82, 0.55])
		var col := Color(float(c[0]), float(c[1]), float(c[2]))
		var light := OmniLight3D.new()
		light.name = "Light_" + str(m.id)
		light.light_color = col
		light.light_energy = float(m.get("energy", 1.2))
		light.omni_range = float(m.get("range", 6.0))
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		light.distance_fade_begin = FADE_M
		light.distance_fade_length = 6.0
		light.position = at - Vector3(0.0, SHADE_SIZE.y, 0.0)
		add_child(light)
		var shade := MeshInstance3D.new()
		shade.name = "Shade_" + str(m.id)
		var bm := BoxMesh.new()
		bm.size = SHADE_SIZE
		shade.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col.darkened(0.3)
		mat.emission_enabled = true
		mat.emission = col
		mat.emission_energy_multiplier = 2.0
		shade.material_override = mat
		shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shade.position = at
		add_child(shade)
		lamps[str(m.id)] = {"mark": m, "circuit": str(m.get("circuit", "")), "light": light,
				"shade": shade, "on": true, "up": true, "colour": col,
				"energy": light.light_energy, "decay": 0.0}


## Every circuit with at least one lamp.
func circuits() -> PackedStringArray:
	var out := PackedStringArray()
	for l: Dictionary in lamps.values():
		if not out.has(l.circuit):
			out.append(l.circuit)
	return out


## The ids of a circuit's lamps.
func lamps_of(circuit: String) -> PackedStringArray:
	var out := PackedStringArray()
	for id: String in lamps:
		if lamps[id].circuit == circuit:
			out.append(id)
	return out


## Every machine: a circuit's lamps lit or dark (a fuse ok / blown, a wing lit).
func set_circuit(circuit: String, on: bool) -> int:
	var n := 0
	for id in lamps_of(circuit):
		lamps[id].on = on
		_show(lamps[id])
		n += 1
	return n


## Every machine: the ghost's decay over a circuit's lamps (0..1; HubState's
## `hub/decay/<wing>`, Docs/EstateHub.md 4): dimmer and colder as it grows,
## from the colour and energy the mark gave. Returns how many lamps.
func set_decay(circuit: String, amount: float) -> int:
	var n := 0
	for id in lamps_of(circuit):
		lamps[id].decay = clampf(amount, 0.0, 1.0)
		_show(lamps[id])
		n += 1
	return n


## EstateRooms: a lamp's room streamed in or out. Its light shows only when
## its circuit is on AND its room is up; the shade stays (it is furniture-sized
## and cheap), dark when off.
func set_up(id: String, up: bool) -> void:
	if lamps.has(id):
		lamps[id].up = up
		_show(lamps[id])


func _show(l: Dictionary) -> void:
	var light := l.light as OmniLight3D
	light.visible = bool(l.on) and bool(l.up)
	var mat := (l.shade as MeshInstance3D).material_override as StandardMaterial3D
	mat.emission_enabled = bool(l.on)
	# Decay: the colour drains toward a cold grey-green, the light weakens.
	var a: float = l.decay
	var col: Color = (l.colour as Color).lerp(DECAY_COLOUR, a * 0.7)
	light.light_color = col
	light.light_energy = float(l.energy) * (1.0 - DECAY_DIM * a)
	mat.emission = col
	mat.emission_energy_multiplier = 2.0 * (1.0 - DECAY_DIM * a)


func is_on(id: String) -> bool:
	return bool(lamps.get(id, {}).get("on", false))
