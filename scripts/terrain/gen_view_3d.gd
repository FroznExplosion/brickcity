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
## Drag turns, the wheel zooms, a middle drag moves. A click without a drag asks
## what is there (`picked`). With `editing` the left button is the designer's
## (`pressed`, `dragged`, `released`, `hovered`) and the right one turns.
##
## A SLICE only hides: what is edited is the world, the hidden part too. The
## sides sliced are the two turned to the eye when the slider moves; they stay
## those when the view is turned.
##
## A "hit" is {"stud" (Vector2i), "at" (Vector3: studs across, metres up), "kind"}.

signal picked(stud: Vector2i, y_m: float, kind: int)
signal drawn(ms: float)
signal pressed(hit: Dictionary, twice: bool)
signal dragged(hit: Dictionary)
signal released(hit: Dictionary)
signal hovered(hit: Dictionary)
signal sized(way: int)          ## Ctrl + wheel: a bigger (1) or smaller (-1) brush
signal sliced(top_m: float)     ## Shift + wheel moved the top slice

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
var _zoom := 1.2
var _shift := Vector2.ZERO
var _dragged := 0.0
var editing := false
## Called with this view while it draws, for lines and names over it.
var overlay := Callable()
## The look as it was set (a shader parameter never set reads back null).
var _xray := false
var _shown := 0xFFFF
var _cut_m := 0.0                 ## the top slice in metres: its cells change with the block
var _lo := Vector3.ZERO           ## cells sliced off each side (y: the top)
var _hi := Vector3.ZERO
var _images: Array[Image] = []
var _tex: ImageTexture3D
## Parts to sample again: AABB in cells; the one being sampled.
var _patches: Array = []
var _patch := AABB()
var _held := false                ## the left button went down on the view, editing
## A drag stays on the face it began on (digging, moving): the first ball gone,
## the pointer would else follow the back of its hole inwards.
var on_face := false
var _face := {}                   ## the hit it began at
var _over: Control


func _init() -> void:
	color = Color(0.07, 0.08, 0.1)
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://shaders/gen_view.gdshader")


func _ready() -> void:
	resized.connect(_place)
	_over = Control.new()
	_over.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_over.draw.connect(func() -> void:
		if overlay.is_valid() and not _made.is_empty():
			overlay.call(_over))
	add_child(_over)
	mouse_exited.connect(func() -> void: set_brush({}, 0.0, 0))


func set_look(xray: bool) -> void:
	_xray = xray
	_mat.set_shader_parameter(&"xray", xray)


## Metres taken off the top.
func set_top(top_m: float) -> void:
	_cut_m = maxf(top_m, 0.0)
	_lo.y = clampf(floorf(_cut_m / (0.42 * _step_b)), 0.0, NY - 2)
	_clip()


## The share taken off the side on the screen's left (`which` 0) or right (1).
func set_side(which: int, share: float) -> void:
	var cells := roundf(clampf(share, 0.0, 0.97) * N)
	# The faces turned to the eye, and which of them is on the left.
	var x_hi := sin(_turn.x) > 0.0
	var z_hi := cos(_turn.x) > 0.0
	var x_left := (cos(_turn.x) if x_hi else -cos(_turn.x)) < 0.0
	if x_left == (which == 0):
		_lo.x = 0.0 if x_hi else cells
		_hi.x = cells if x_hi else 0.0
	else:
		_lo.z = 0.0 if z_hi else cells
		_hi.z = cells if z_hi else 0.0
	_clip()


## How it is turned, zoomed and sliced, to be put back by `look_as`.
func looks() -> Dictionary:
	return {"turn": _turn, "zoom": _zoom, "shift": _shift, "lo": _lo, "hi": _hi, "cut": _cut_m}


func look_as(l: Dictionary) -> void:
	_turn = l.turn
	_zoom = l.zoom
	_shift = l.shift
	_lo = l.lo
	_hi = l.hi
	_cut_m = l.cut
	_clip()
	_place()


func unslice() -> void:
	_lo = Vector3.ZERO
	_hi = Vector3.ZERO
	_cut_m = 0.0
	_clip()


func _clip() -> void:
	_mat.set_shader_parameter(&"clip_lo", _lo)
	_mat.set_shader_parameter(&"clip_hi", _hi)
	if _over != null:
		_over.queue_redraw()


## The brush shown at a hit: its radius in metres; kind 0 none, 1 a ball, 2
## straight down.
func set_brush(hit: Dictionary, r_m: float, kind: int, rgb := Color(0.3, 0.9, 1.0)) -> void:
	_mat.set_shader_parameter(&"brush_kind", 0 if hit.is_empty() else kind)
	if not hit.is_empty():
		var p := to_block(hit.at)
		_mat.set_shader_parameter(&"brush", Vector4(p.x, p.y, p.z, r_m))
		_mat.set_shader_parameter(&"brush_rgb", Vector3(rgb.r, rgb.g, rgb.b))


## World (studs across, metres up) <-> metres in the block, y down.
func to_block(at: Vector3) -> Vector3:
	return Vector3((at.x - int(_made.get("x0", 0))) * 0.35, (int(_made.get("top_b", 0)) + 1) * 0.42 - at.y,
			(at.z - int(_made.get("z0", 0))) * 0.35)


func to_world(p: Vector3) -> Vector3:
	return Vector3(p.x / 0.35 + int(_made.x0), (int(_made.top_b) + 1) * 0.42 - p.y, p.z / 0.35 + int(_made.z0))


func _box_m() -> Vector3:
	return Vector3(N * int(_made.step) * 0.35, NY * int(_made.step_b) * 0.42, N * int(_made.step) * 0.35)


## Where a place in the world is on this control.
func to_screen(at: Vector3) -> Vector2:
	var p := to_block(at) - _box_m() * 0.5
	var r := Vector3(cos(_turn.x), 0, -sin(_turn.x))
	var u := Vector3(sin(_turn.x) * sin(_turn.y), cos(_turn.y), cos(_turn.x) * sin(_turn.y))
	var q := Vector2(p.dot(r), p.dot(u)) - _shift
	return (q / (_zoom_m() * Vector2(size.x / maxf(size.y, 1.0), 1.0)) + Vector2(0.5, 0.5)) * size


## Pixels a metre.
func px_m() -> float:
	return size.y / _zoom_m()


func has_block() -> bool:
	return not _made.is_empty()


## The studs the view covers (the map's box).
func area() -> Rect2i:
	@warning_ignore("integer_division")
	return Rect2i(centre - Vector2i.ONE * (N * step / 2), Vector2i.ONE * N * step)


## What the view is of changed inside `studs` (and between `lo_m` and `hi_m`
## metres up, all of it when they are equal): only those cells are made again.
func patch(studs: Rect2i, lo_m := 0.0, hi_m := 0.0) -> void:
	if _phase in [1, 2]:
		_again = true   # a whole block is on its way: made again after
		return
	if _made.is_empty():
		return
	var st := float(_made.step)
	var a := Vector3(floorf((studs.position.x - int(_made.x0)) / st) - 1, 0, floorf((studs.position.y - int(_made.z0)) / st) - 1)
	var z := Vector3(ceilf((studs.end.x - int(_made.x0)) / st) + 1, NY, ceilf((studs.end.y - int(_made.z0)) / st) + 1)
	if hi_m > lo_m:
		a.y = floorf(to_block(Vector3(0, hi_m, 0)).y / (0.42 * int(_made.step_b))) - 1
		z.y = ceilf(to_block(Vector3(0, lo_m, 0)).y / (0.42 * int(_made.step_b))) + 2
	a = a.clamp(Vector3.ZERO, Vector3(N, NY, N))
	z = z.clamp(Vector3.ZERO, Vector3(N, NY, N))
	if z.x <= a.x or z.y <= a.y or z.z <= a.z:
		return
	var box := AABB(a, z - a)
	if _patches.is_empty():
		_patches.append(box)
	else:
		_patches[0] = (_patches[0] as AABB).merge(box)
	_next_patch()


func _next_patch() -> void:
	if _phase != 0 or _patches.is_empty():
		return
	_patch = _patches.pop_front()
	var w := pv
	var m := _made.duplicate()
	var p := Vector3i(_patch.position)
	var s := Vector3i(_patch.size)
	var jobs := mini(8, s.z)
	var out: Array = []
	out.resize(jobs)
	_out = out
	_phase = 3
	_task = WorkerThreadPool.add_group_task(func(i: int) -> void:
		@warning_ignore("integer_division")
		var r0 := s.z * i / jobs
		@warning_ignore("integer_division")
		var r1 := s.z * (i + 1) / jobs
		out[i] = w.block(int(m.x0) + p.x * int(m.step), int(m.z0), int(m.step), s.x,
				int(m.top_b) - p.y * int(m.step_b), int(m.step_b), s.y, p.z + r0, p.z + r1),
		jobs, -1, true, "3D view patch")


func _patched() -> void:
	var part := PackedByteArray()
	for q: PackedByteArray in _out:
		part.append_array(q)
	_out = []
	_cells = WorldPreview.paste(_cells, Vector3i(N, NY, N), part, Vector3i(_patch.position), Vector3i(_patch.size))
	for b: AABB in boxes:
		_put_box(b)
	_upload(int(_patch.position.z), int(_patch.end.z))
	_next_patch()


## The 3D texture's slices [z0, z1) from the cells.
func _upload(z0: int, z1: int) -> void:
	var slice := N * NY * 4
	var fresh := _images.size() != N
	if fresh:
		_images.resize(N)
	for z in range(0 if fresh else z0, N if fresh else z1):
		_images[z] = Image.create_from_data(N, NY, false, Image.FORMAT_RGBA8, _cells.slice(z * slice, (z + 1) * slice))
	if _tex == null:
		_tex = ImageTexture3D.new()
		_tex.create(Image.FORMAT_RGBA8, N, NY, N, false, _images)
	else:
		_tex.update(_images)
	_mat.set_shader_parameter(&"cells", _tex)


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
	_patches.clear()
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
	elif _phase == 3 and WorkerThreadPool.is_group_task_completed(_task):
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_phase = 0
		if _again:
			_patches.clear()
			refresh()
			return
		_patched()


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
	_patches.clear()
	_images.clear()
	_upload(0, N)
	_mat.set_shader_parameter(&"dims", Vector3(N, NY, N))
	_mat.set_shader_parameter(&"cell_m", Vector3(step * 0.35, _step_b * 0.42, step * 0.35))
	var rgb := PackedVector3Array()
	for c: Color in pv.cave_colours():
		rgb.append(Vector3(c.r, c.g, c.b))
	while rgb.size() < 12:
		rgb.append(Vector3(0.6, 0.6, 0.6))
	_mat.set_shader_parameter(&"cave_rgb", rgb)
	material = _mat
	set_top(_cut_m)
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
	if _over != null:
		_over.queue_redraw()


func _zoom_m() -> float:
	return N * float(_made.get("step", step)) * 0.35 * _zoom / minf(1.0, size.x / maxf(size.y, 1.0))


func turn_to(yaw: float, pitch: float) -> void:
	_turn = Vector2(yaw, clampf(pitch, 0.08, 1.5))
	_place()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var m := event as InputEventMouseMotion
		if m.button_mask & MOUSE_BUTTON_MASK_MIDDLE or (m.button_mask & MOUSE_BUTTON_MASK_RIGHT and m.shift_pressed):
			_shift -= m.relative * _zoom_m() / maxf(size.y, 1.0)
			_place()
		elif m.button_mask & MOUSE_BUTTON_MASK_RIGHT or (m.button_mask & MOUSE_BUTTON_MASK_LEFT and not editing):
			_dragged += m.relative.length()
			turn_to(_turn.x - m.relative.x * 0.008, _turn.y + m.relative.y * 0.008)
		elif editing:
			var hit := _face_at(m.position) if _held and on_face else hit_at(m.position)
			hovered.emit(hit)
			if _held and not hit.is_empty():
				dragged.emit(hit)
	elif event is InputEventMouseButton:
		_button(event as InputEventMouseButton)


func _button(b: InputEventMouseButton) -> void:
	if b.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		if b.pressed:
			var way := 1 if b.button_index == MOUSE_BUTTON_WHEEL_UP else -1
			if b.shift_pressed:
				set_top(_cut_m - way * 0.42 * _step_b)
				sliced.emit(_cut_m)
			elif b.ctrl_pressed:
				sized.emit(way)
			else:
				_zoom = clampf(_zoom * (0.87 if way > 0 else 1.15), 0.05, 3.0)
				_place()
		accept_event()
		return
	if b.button_index != MOUSE_BUTTON_LEFT:
		return
	accept_event()
	if editing:
		var hit := hit_at(b.position)
		if b.pressed:
			grab_focus()
			_held = not hit.is_empty()
			on_face = false   # the designer says, when pressed
			_face = hit
			if _held:
				pressed.emit(hit, b.double_click)
		elif _held:
			_held = false
			released.emit(_face_at(b.position) if on_face else hit)
	elif b.pressed:
		_dragged = 0.0
	elif _dragged < 5.0:
		var hit := hit_at(b.position)
		if not hit.is_empty():
			picked.emit(hit.stud, float(hit.at.y), int(hit.kind))


## Where the pixel's line meets the face the drag began on ({}: beside it, or
## the face is seen edge on).
func _face_at(at: Vector2) -> Dictionary:
	if _face.is_empty():
		return {}
	var l := _line_at(at)
	var a := int(_face.axis)
	if absf(l[1][a]) < 0.08:
		return {}
	var p: Vector3 = l[0] + l[1] * ((to_block(_face.at)[a] - l[0][a]) / l[1][a])
	if not AABB(Vector3.ZERO, _box_m()).grow(1.0).has_point(p):
		return {}
	var w := to_world(p)
	return {"at": w, "stud": Vector2i(floori(w.x), floori(w.z)), "kind": int(_face.kind), "axis": a}


## The line of sight through a pixel, in the block's metres: [from, way].
func _line_at(at: Vector2) -> Array:
	var cy := cos(_turn.x)
	var sy := sin(_turn.x)
	var cp := cos(_turn.y)
	var sp := sin(_turn.y)
	var d := Vector3(-sy * cp, sp, -cy * cp)
	var box := _box_m()
	var q := (at / size - Vector2(0.5, 0.5)) * _zoom_m() * Vector2(size.x / size.y, 1.0) + _shift
	var o := box * 0.5 + Vector3(cy, 0, -sy) * q.x + Vector3(sy * sp, cp, cy * sp) * q.y - d * box.length() * 1.5
	return [o, d]


## What the pixel shows, as the shader walks it; {} for nothing.
func hit_at(at: Vector2) -> Dictionary:
	if _cells.is_empty() or size.y < 1.0:
		return {}
	var l := _line_at(at)
	var cm := Vector3(int(_made.step) * 0.35, int(_made.step_b) * 0.42, int(_made.step) * 0.35)
	var dims := Vector3i(N, NY, N)
	var r: Dictionary = WorldPreview.pick(_cells, dims, cm, l[0], l[1], Vector3i(_lo), dims - Vector3i(_hi), _xray, _shown)
	if r.is_empty():
		return {}
	var w := to_world(r.pos)
	return {"at": w, "stud": Vector2i(floori(w.x), floori(w.z)), "kind": int(r.kind), "axis": int(r.axis)}


func _exit_tree() -> void:
	# Closed while it samples: the jobs hold their own arrays; released when
	# they are done, from the tree's frame (never a wait; CLAUDE.md).
	if _phase == 0:
		return
	var id := _task
	var group := _phase >= 2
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
