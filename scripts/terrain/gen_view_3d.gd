extends ColorRect

## THE 3D VIEW of a world not built (Docs/WorldDesigner.md): a block of what the
## generator would make -- ground, rivers, caves by underground biome, ores,
## towns -- from a WorldPreview, turned with the mouse.
##
## The cells are sampled on the workers a few rows a job (`refresh`), put in a
## 3D texture, and marched by shaders/gen_view.gdshader. An ESTIMATE: one cell
## of the world stands for `step` x `step` studs, so a thin tunnel shows
## broken, or not at all, until zoomed in.
##
## Drag turns, the wheel zooms, a right drag moves. A click without a drag asks
## what is there (`picked`).

signal picked(stud: Vector2i, y_m: float, kind: int)
signal drawn(ms: float)

const N := 128       ## cells across
const NY := 96       ## cells down
const JOBS := 16     ## jobs a block (8 rows each)
const BUILDING := 8

var pv: WorldPreview = null
var centre := Vector2i.ZERO   ## studs
var step := 8                 ## studs a cell
var depth_m := 130.0          ## how far under the lowest ground the block reaches
## Boxes drawn as buildings: AABB in studs, courses, studs.
var boxes: Array = []

var _mat: ShaderMaterial
var _phase := 0   ## 0 idle, 1 the tops, 2 the block
var _task := -1
var _out: Array = []
var _again := false
var _t0 := 0
var _top_b := 0
var _step_b := 4
var _x0 := 0
var _z0 := 0
var _cells := PackedByteArray()
var _made := {}   ## what the texture shown was made of: x0, z0, step, top_b, step_b
var _turn := Vector2(0.785, 0.6)
var _zoom := 1.35
var _shift := Vector2.ZERO
var _dragged := 0.0
## The look as it was set, for `_pick`: a shader parameter never set reads
## back null (a click before the X-ray box was touched failed on it).
var _xray := false
var _cut_top := 0.0
var _cut_m := 0.0   ## the top slice in metres: its cells change with the block
var _cut_side := 0.0
var _shown := 0xFFFF


func _init() -> void:
	color = Color(0.07, 0.08, 0.1)
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://shaders/gen_view.gdshader")


func _ready() -> void:
	resized.connect(_place)


func set_look(xray: bool) -> void:
	_xray = xray
	_mat.set_shader_parameter(&"xray", xray)


## Metres taken off the top, and off the two faces turned to the eye.
func set_cuts(top_m: float, side: float) -> void:
	_cut_m = top_m
	_cut_top = floorf(top_m / (0.42 * _step_b))
	_cut_side = roundf(clampf(side, 0.0, 0.95) * N)
	_mat.set_shader_parameter(&"cut_top", _cut_top)
	_mat.set_shader_parameter(&"cut_side", _cut_side)


## Bit i: the caves of underground biome i - 1 (bit 0: plain caves).
func set_shown(mask: int) -> void:
	_shown = mask
	_mat.set_shader_parameter(&"shown", mask)


func set_ores(on: bool) -> void:
	_mat.set_shader_parameter(&"show_ores", on)


func busy() -> bool:
	return _phase != 0


func refresh() -> void:
	if pv == null:
		return
	if _phase != 0:
		_again = true
		return
	_again = false
	_t0 = Time.get_ticks_usec()
	@warning_ignore("integer_division")
	_x0 = centre.x - N * step / 2
	@warning_ignore("integer_division")
	_z0 = centre.y - N * step / 2
	var w := pv
	var out: Array = [PackedInt32Array()]
	_out = out
	var x0 := _x0
	var z0 := _z0
	var st := step
	_phase = 1
	_task = WorkerThreadPool.add_task(func() -> void: out[0] = w.tops(x0, z0, st * 4, 32, 32), true, "3D view tops")


func _process(_delta: float) -> void:
	if _phase == 1 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		if _again:
			_phase = 0
			refresh()
			return
		# From over the highest ground to `depth_m` under the lowest.
		_top_b = -1000000
		var low := 1000000
		for t: int in _out[0]:
			_top_b = maxi(_top_b, t)
			low = mini(low, t)
		_step_b = maxi(1, ceili((depth_m / 0.42 + _top_b - low + 4) / NY))
		_top_b += maxi(4, _step_b * 2)
		_start_block()
	elif _phase == 2 and WorkerThreadPool.is_group_task_completed(_task):
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_phase = 0
		if _again:
			refresh()
			return
		_finish()


func _start_block() -> void:
	var w := pv
	var out: Array = []
	out.resize(JOBS)
	_out = out
	var x0 := _x0
	var z0 := _z0
	var st := step
	var tb := _top_b
	var sb := _step_b
	@warning_ignore("integer_division")
	var rows := N / JOBS
	_phase = 2
	_task = WorkerThreadPool.add_group_task(func(i: int) -> void:
		out[i] = w.block(x0, z0, st, N, tb, sb, NY, i * rows, (i + 1) * rows),
		JOBS, -1, true, "3D view cells")


func _finish() -> void:
	_cells = PackedByteArray()
	for part: PackedByteArray in _out:
		_cells.append_array(part)
	_out = []
	_made = {"x0": _x0, "z0": _z0, "step": step, "top_b": _top_b, "step_b": _step_b}
	for b: AABB in boxes:
		_put_box(b)
	var images: Array[Image] = []
	var slice := N * NY * 4
	for z in N:
		images.append(Image.create_from_data(N, NY, false, Image.FORMAT_RGBA8, _cells.slice(z * slice, (z + 1) * slice)))
	var tex := ImageTexture3D.new()
	tex.create(Image.FORMAT_RGBA8, N, NY, N, false, images)
	_mat.set_shader_parameter(&"cells", tex)
	_mat.set_shader_parameter(&"dims", Vector3(N, NY, N))
	_mat.set_shader_parameter(&"cell_m", Vector3(step * 0.35, _step_b * 0.42, step * 0.35))
	var rgb := PackedVector3Array()
	for c: Color in pv.cave_colours():
		rgb.append(Vector3(c.r, c.g, c.b))
	while rgb.size() < 12:
		rgb.append(Vector3(0.6, 0.6, 0.6))
	_mat.set_shader_parameter(&"cave_rgb", rgb)
	material = _mat
	set_cuts(_cut_m, _cut_side / N)
	_place()
	drawn.emit((Time.get_ticks_usec() - _t0) / 1000.0)


func _put_box(b: AABB) -> void:
	var x0 := maxi(0, floori((b.position.x - _x0) / step))
	var x1 := mini(N - 1, ceili((b.end.x - _x0) / step) - 1)
	var z0 := maxi(0, floori((b.position.z - _z0) / step))
	var z1 := mini(N - 1, ceili((b.end.z - _z0) / step) - 1)
	var y0 := maxi(0, floori((_top_b - b.end.y) / _step_b))
	var y1 := mini(NY - 1, floori((_top_b - b.position.y) / _step_b))
	for z in range(z0, z1 + 1):
		for y in range(y0, y1 + 1):
			for x in range(x0, x1 + 1):
				var i := ((z * NY + y) * N + x) * 4
				_cells[i] = 226
				_cells[i + 1] = 214
				_cells[i + 2] = 190
				_cells[i + 3] = BUILDING


## Share of the block's cave cells in each kind: {kind: share} (the legend).
func shares() -> Dictionary:
	var n := {}
	var all := 0
	for i in range(3, _cells.size(), 4 * 7):   # one in seven: enough for a share
		if _cells[i] >= 16:
			n[_cells[i] - 16] = int(n.get(_cells[i] - 16, 0)) + 1
			all += 1
	for k in n:
		n[k] = float(n[k]) / all
	return n


func _place() -> void:
	if _made.is_empty():
		return
	_mat.set_shader_parameter(&"aspect", size.x / maxf(size.y, 1.0))
	_mat.set_shader_parameter(&"turn", _turn)
	_mat.set_shader_parameter(&"zoom_m", _zoom_m())
	_mat.set_shader_parameter(&"shift_m", _shift)


func _zoom_m() -> float:
	return N * float(_made.get("step", step)) * 0.35 * _zoom / minf(1.0, size.x / maxf(size.y, 1.0))


func turn_to(yaw: float, pitch: float) -> void:
	_turn = Vector2(yaw, clampf(pitch, 0.08, 1.5))
	_place()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var m := event as InputEventMouseMotion
		if m.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_dragged += m.relative.length()
			turn_to(_turn.x - m.relative.x * 0.008, _turn.y + m.relative.y * 0.008)
		elif m.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
			_shift -= m.relative * _zoom_m() / maxf(size.y, 1.0)
			_place()
	elif event is InputEventMouseButton:
		var b := event as InputEventMouseButton
		if b.pressed and b.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom = maxf(_zoom * 0.87, 0.08)
			_place()
			accept_event()
		elif b.pressed and b.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = minf(_zoom * 1.15, 3.0)
			_place()
			accept_event()
		elif b.button_index == MOUSE_BUTTON_LEFT:
			if b.pressed:
				_dragged = 0.0
			elif _dragged < 5.0:
				_pick(b.position)


## The shader's walk for one pixel: the first cell shown, or nothing.
func _pick(at: Vector2) -> void:
	if _cells.is_empty():
		return
	var cy := cos(_turn.x)
	var sy := sin(_turn.x)
	var cp := cos(_turn.y)
	var sp := sin(_turn.y)
	var d := Vector3(-sy * cp, sp, -cy * cp)
	var cm := Vector3(int(_made.step) * 0.35, int(_made.step_b) * 0.42, int(_made.step) * 0.35)
	var box := Vector3(N, NY, N) * cm
	var q := (at / size - Vector2(0.5, 0.5)) * _zoom_m() * Vector2(size.x / size.y, 1.0) + _shift
	var o := box * 0.5 + Vector3(cy, 0, -sy) * q.x + Vector3(sy * sp, cp, cy * sp) * q.y - d * box.length() * 1.5
	var lo := Vector3(_cut_side if d.x > 0.0 else 0.0, _cut_top, _cut_side if d.z > 0.0 else 0.0) * cm
	var hi := box - Vector3(_cut_side if d.x < 0.0 else 0.0, 0.0, _cut_side if d.z < 0.0 else 0.0) * cm
	var hit = AABB(lo, hi - lo).intersects_ray(o, d)
	if hit == null:
		return
	var p: Vector3 = hit
	var walk := cm.x * 0.25
	for i in 6000:
		p += d * walk
		if not AABB(lo, hi - lo).has_point(p):
			return
		var c := Vector3i((p / cm).floor()).clamp(Vector3i.ZERO, Vector3i(N - 1, NY - 1, N - 1))
		var kind: int = _cells[((c.z * NY + c.y) * N + c.x) * 4 + 3]
		if (_xray and kind >= 16 and (_shown >> (kind - 16)) & 1 == 1) or (not _xray and kind != 0 and kind < 16):
			picked.emit(Vector2i(int(_made.x0) + int((c.x + 0.5) * int(_made.step)), int(_made.z0) + int((c.z + 0.5) * int(_made.step))),
					(int(_made.top_b) - c.y * int(_made.step_b)) * 0.42, kind)
			return


func _exit_tree() -> void:
	# Closed while it samples: the jobs hold their own arrays; released when
	# they are done, from the tree's frame (never a wait; CLAUDE.md).
	if _phase == 0:
		return
	var id := _task
	var group := _phase == 2
	_phase = 0
	var tree := get_tree()
	var h: Array = []
	h.append(func() -> void:
		if group and WorkerThreadPool.is_group_task_completed(id):
			WorkerThreadPool.wait_for_group_task_completion(id)
			tree.process_frame.disconnect(h[0])
		elif not group and WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			tree.process_frame.disconnect(h[0]))
	tree.process_frame.connect(h[0])
