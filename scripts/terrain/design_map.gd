extends Control

## THE DESIGNER'S MAP (Docs/WorldDesigner.md): a WorldPreview seen from above,
## what the design holds drawn over it. Drawn in bands on the workers; the last
## picture is slid and scaled under the mouse until the next is ready.
##
## Right or middle drag moves, the wheel zooms round the mouse; the left button
## is the designer's (`pressed`, `dragged`, `released`, in studs).

signal pressed(stud: Vector2i, twice: bool)
signal dragged(stud: Vector2i)
signal released(stud: Vector2i)
signal moved_view
signal drawn(ms: float)

const JOBS := 12

var pv: WorldPreview = null
var centre := Vector2i.ZERO
## Studs a screen pixel.
var scale_studs := 6.0
var mode := 0        ## 0 ground, 1 biomes, 2 a cut at `cut_m`
var cut_m := 20.0
## Called with this map while it draws, for the overlays.
var overlay := Callable()

var _tex: ImageTexture
var _tex_centre := Vector2i.ZERO
var _tex_step := 12
var _task := -1
var _again := false
var _out: Array = []
var _job := {}
var _t0 := 0
var mouse := Vector2(-1, -1)


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_CROSS
	# It takes the keys when clicked: Enter ends a river, not the tool's button.
	focus_mode = Control.FOCUS_CLICK


## Asked first for a left press at a pixel: true, and the designer drags
## something of its own (the 3D view's box) until the button is up.
var grab := Callable()
var grabbed := Callable()        ## (pixel, done)
var _grabbing := false


func _ready() -> void:
	resized.connect(refresh)
	mouse_exited.connect(func() -> void:
		mouse = Vector2(-1, -1)
		queue_redraw())


func to_stud(px: Vector2) -> Vector2i:
	return centre + Vector2i(((px - size * 0.5) * scale_studs).round())


func to_px(stud: Vector2) -> Vector2:
	return (stud - Vector2(centre)) / scale_studs + size * 0.5


## The studs on screen.
func view_rect() -> Rect2i:
	var half := Vector2i((size * 0.5 * scale_studs).ceil())
	return Rect2i(centre - half, half * 2)


func busy() -> bool:
	return _task != -1


func refresh() -> void:
	queue_redraw()
	if pv == null or size.x < 16.0 or not is_visible_in_tree():
		return
	if _task != -1:
		_again = true
		return
	_again = false
	_t0 = Time.get_ticks_usec()
	# A picture pixel is two of the screen's, and whole studs.
	var step := maxi(1, roundi(scale_studs * 2.0))
	var w := mini(ceili(size.x * scale_studs / step) + 2, 900)
	var h := mini(ceili(size.y * scale_studs / step) + 2, 700)
	var out: Array = []
	out.resize(JOBS)
	_out = out
	_job = {"w": w, "h": h, "step": step, "centre": centre}
	var world := pv
	var c := centre
	var m := mode
	var cut := cut_m
	_task = WorkerThreadPool.add_group_task(func(i: int) -> void:
		# A band, and the row over it for its hill shade.
		@warning_ignore("integer_division")
		var r0 := h * i / JOBS
		@warning_ignore("integer_division")
		var r1 := h * (i + 1) / JOBS
		var n := r1 - r0 + 1
		@warning_ignore("integer_division")
		var cz := c.y + (r0 - 1 - h / 2 + n / 2) * step
		out[i] = world.map(c.x, cz, w, n, step, m, cut).slice(w * 3),
		JOBS, -1, true, "designer map")


func _process(_delta: float) -> void:
	if _task == -1 or not WorkerThreadPool.is_group_task_completed(_task):
		return
	WorkerThreadPool.wait_for_group_task_completion(_task)
	_task = -1
	var px := PackedByteArray()
	for b: PackedByteArray in _out:
		px.append_array(b)
	_out = []
	_tex = ImageTexture.create_from_image(Image.create_from_data(_job.w, _job.h, false, Image.FORMAT_RGB8, px))
	_tex_centre = _job.centre
	_tex_step = _job.step
	queue_redraw()
	drawn.emit((Time.get_ticks_usec() - _t0) / 1000.0)
	if _again:
		refresh()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.07, 0.08, 0.1))
	if _tex != null:
		@warning_ignore("integer_division")
		var corner := Vector2(_tex_centre - Vector2i(_tex.get_width() / 2, _tex.get_height() / 2) * _tex_step)
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		draw_texture_rect(_tex, Rect2(to_px(corner), _tex.get_size() * _tex_step / scale_studs), false)
	if overlay.is_valid():
		overlay.call(self)


func zoom_by(k: float, at := Vector2(-1, -1)) -> void:
	if at.x < 0.0:
		at = size * 0.5
	var s0 := Vector2(centre) + (at - size * 0.5) * scale_studs
	scale_studs = clampf(scale_studs * k, 0.5, 200.0)
	centre = Vector2i((s0 - (at - size * 0.5) * scale_studs).round())
	moved_view.emit()
	refresh()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var m := event as InputEventMouseMotion
		mouse = m.position
		if m.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
			centre -= Vector2i((m.relative * scale_studs).round())
			moved_view.emit()
			refresh()
		elif m.button_mask & MOUSE_BUTTON_MASK_LEFT:
			if _grabbing:
				grabbed.call(m.position, false)
			else:
				dragged.emit(to_stud(m.position))
		queue_redraw()
	elif event is InputEventMouseButton:
		var b := event as InputEventMouseButton
		if b.button_index == MOUSE_BUTTON_LEFT:
			if b.pressed:
				grab_focus()
				_grabbing = grab.is_valid() and bool(grab.call(b.position))
				if not _grabbing:
					pressed.emit(to_stud(b.position), b.double_click)
			elif _grabbing:
				_grabbing = false
				grabbed.call(b.position, true)
			else:
				released.emit(to_stud(b.position))
			accept_event()
		elif b.pressed and b.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			zoom_by(0.8 if b.button_index == MOUSE_BUTTON_WHEEL_UP else 1.25, b.position)
			accept_event()


func _exit_tree() -> void:
	if _task == -1:
		return
	var id := _task
	_task = -1
	var tree := get_tree()
	var h: Array = []
	h.append(func() -> void:
		if WorkerThreadPool.is_group_task_completed(id):
			WorkerThreadPool.wait_for_group_task_completion(id)
			tree.process_frame.disconnect(h[0]))
	tree.process_frame.connect(h[0])
