class_name ToolLock
extends Node3D
## A tool lock (Estate.md 3, Docs/EstateCapture.md 4): a spot in the house that only one beam
## mode opens -- a welded grate (torch), a turning gear or a steam vent (freeze), a heavy slab
## (tether), rot over a door (plasma burns it back). Work it with the right mode for
## [member work_seconds] and it opens; it stays open.
##
## The panel side is the House chat's (agreed, Docs/EstateHouse.md 9.4): a tool lock is a
## panel of kind `tool_lock` with one extra field, `tool`. House builds one ToolLock per lock
## panel (aim point: the panel's centre) and sets [member open_sink] to its
## `panel_set(panel_id, true)` -- a request: the host commits the panel's state "broken"
## (the state is a string, intact / broken / boarded, kept by the committer: HubState,
## EstatePanelState; EstateHouse.md 9.7), and every machine's EstatePanels.show_state
## then calls [method set_open]. Work progress stays on each machine. With no sink it opens
## itself (the placeholder box hides and stops colliding).

signal progressed(fraction: float)
signal opened(panel_id: StringName)
## Worked with the wrong mode (at most once a second): for a HUD hint.
signal wrong_tool(tool: StringName, needs: StringName)

## The mode that opens it: &"torch", &"freeze", &"tether", or &"plasma" (rot).
@export var tool: StringName = &"torch"
@export var panel_id: StringName = &""
@export var work_seconds := 2.0
## Progress lost a second while nobody works it (rot grows back, a vent heats up).
@export var decay_per_second := 0.15
## The size: the placeholder box's, and where [method aim_point] sits.
@export var size := Vector3(1.6, 2.2, 0.3)
## Build a placeholder box (look and collision) of its own. False when something else is
## its look and its collision -- a House panel's bricks: then the lock is only the work, the
## aim point and the open state. Set before it enters the tree.
@export var placeholder := true
## `func(panel_id: StringName)` -- the host's panel function. Unset: [method set_open].
var open_sink: Callable

var progress := 0.0
var _open := false
var _asked := false        # open_sink called; waiting for set_open to come back
var _worked := false
var _wrong_cool := 0.0
var _box: MeshInstance3D
var _body: StaticBody3D


func _ready() -> void:
	if panel_id == &"":
		panel_id = StringName(name)
	add_to_group(&"estate_tool_lock")
	if placeholder:
		_build()


func is_open() -> bool:
	return _open


## Where the stream lands on it.
func aim_point() -> Vector3:
	return global_position + Vector3(0.0, size.y * 0.5, 0.0)


## A beam in mode `with` works it for `delta` seconds. True if that was the right tool.
func apply_tool(with: StringName, delta: float) -> bool:
	if _open or _asked:
		return false
	if with != tool:
		if _wrong_cool <= 0.0:
			_wrong_cool = 1.0
			wrong_tool.emit(with, tool)
		return false
	_worked = true
	progress = minf(progress + delta / maxf(work_seconds, 0.01), 1.0)
	progressed.emit(progress)
	if progress >= 1.0:
		if open_sink.is_valid():
			_asked = true
			open_sink.call(panel_id)
		else:
			set_open(true)
	return true


## Open or shut: what the House's panel function calls on every machine when the
## panel's broken event arrives (`panel_set(id, broken)`, Docs/EstateHouse.md 9.4), or this
## lock itself when no [member open_sink] is set. Shut again (rot growing back) starts the
## work over.
func set_open(on: bool) -> void:
	if _open == on:
		return
	_open = on
	_asked = false
	if not on:
		progress = 0.0
	if _box != null:
		_box.visible = not on
	if _body != null:
		_body.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
		for c in _body.get_children():
			if c is CollisionShape3D:
				(c as CollisionShape3D).disabled = on
	if on:
		opened.emit(panel_id)


func _process(delta: float) -> void:
	_wrong_cool = maxf(_wrong_cool - delta, 0.0)
	if not _open and not _worked and progress > 0.0:
		progress = maxf(progress - decay_per_second * delta, 0.0)
	_worked = false
	if _box != null and _box.material_override is StandardMaterial3D:
		(_box.material_override as StandardMaterial3D).emission_energy_multiplier = 0.3 + progress * 2.5


func _build() -> void:
	_body = StaticBody3D.new()
	_body.name = "Body"
	add_child(_body)
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	shape.shape = bs
	shape.position.y = size.y * 0.5
	_body.add_child(shape)
	_box = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	_box.mesh = bm
	_box.position.y = size.y * 0.5
	var mat := StandardMaterial3D.new()
	var col: Color = BeamTool.MODE_COLORS[maxi(BeamTool.MODE_IDS.find(tool), 0)]
	mat.albedo_color = col.darkened(0.6)
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = 0.3
	_box.material_override = mat
	add_child(_box)
