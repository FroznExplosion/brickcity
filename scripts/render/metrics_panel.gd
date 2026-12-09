class_name MetricsPanel
extends CanvasLayer

## THE IN-GAME METRICS PANEL (Docs/TerrainRegions.md 2.2): frame time split
## into CPU and GPU, memory (the process's private bytes, Godot's static, video,
## the driver's gap), what was drawn, and the owner's own counts (the mine
## world: tiles, deep sections, water sections, trees). Toggled by its owner
## (the mine world: F4); hidden, it costs three signal marks a frame.
##
## What it reads, and how often (CLAUDE.md "Where new code runs"):
##   * every frame: Time.get_ticks_usec at four marks -- the frame's length and
##     its main-thread parts (physics tick, idle process). CPU side only.
##   * twice a second, only while shown: Performance monitors (static, video,
##     draw calls, triangles) and the viewport's measured render time (CPU and
##     GPU). These are RenderingServer values the renderer keeps (no GPU
##     read-back), but they are getters: once the renderer is threaded
##     (WhereWorkRuns.md 3.1) each is a sync, so they stay at 2 Hz, open only.
##   * at each refresh, while shown: one line appended to
##     user://dev/metrics_log.txt (LOG_FILE) -- the wall clock (to match the
##     heat log), the frame, CPU and GPU, and the owner's `log_counts` (what
##     its parts were doing). Open the panel, play, close it: the stretch is
##     on file, half a second a line.
##   * every two seconds, on a worker: ProcessMemory.sample() (the process's
##     private bytes, committed memory, every process's private bytes summed;
##     ~1 ms of Windows calls) and the owner's `slow_counts` (the mine world's
##     water store, under the water thread's lock). The panel never waits for
##     it: it checks is_task_completed next refresh.

const REFRESH_S := 0.5
const SAMPLE_S := 2.0

## Called on the main thread at each refresh: {label: value} shown in order.
var counts := Callable()
## Called on the worker every SAMPLE_S: {label: value}, for counts that take a
## lock or a walk (must be thread-safe).
var slow_counts := Callable()
## Called on the main thread at each refresh, for the log only: {label: value}.
var log_counts := Callable()
const LOG_FILE := "metrics_log.txt"
var _log: FileAccess = null

var _label: Label
var _mark_at := 0
var _in := ""
var _part := {}           # this frame's ms by part
var _frame_start := 0
# The refresh window's frames: count, sum, worst, and parts summed.
var _n := 0
var _sum_ms := 0.0
var _worst_ms := 0.0
var _parts_sum := {}
var _since := 0.0
var _vp := RID()
var _measuring := false
# The worker's sample: its task, the last result, when it was asked.
var _task := -1
var _task_out := {}
var _mem := {}
var _slow := {}
var _sample_age := SAMPLE_S


func _ready() -> void:
	layer = 105
	name = "MetricsPanel"
	process_mode = Node.PROCESS_MODE_ALWAYS
	var pad := MarginContainer.new()
	pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_theme_constant_override("margin_top", 40)
	pad.add_theme_constant_override("margin_right", 12)
	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_override("font", _mono())
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", Color(0.85, 1.0, 0.85))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_label.add_theme_constant_override("outline_size", 4)
	pad.add_child(_label)
	add_child(pad)
	_vp = get_viewport().get_viewport_rid()
	get_tree().physics_frame.connect(_mark.bind("physics"))
	get_tree().process_frame.connect(_on_process_frame)
	RenderingServer.frame_pre_draw.connect(_mark.bind("draw"))
	RenderingServer.frame_post_draw.connect(_mark.bind("wait"))
	visible = false
	set_process(false)


static func _mono() -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Consolas", "Cascadia Mono", "Courier New", "monospace"])
	return f


func toggle() -> void:
	set_shown(not visible)


func set_shown(on: bool) -> void:
	visible = on
	set_process(on)
	if on != _measuring:
		# The viewport's render time is measured only while it is asked for
		# (Dynamic Resolution asks for it too: left on while that is on).
		var dyn: DynamicResolution = MenuSettings.dynamic_resolution()
		if on or dyn == null or dyn.target_fps <= 0:
			RenderingServer.viewport_set_measure_render_time(_vp, on)
		_measuring = on
	_open_log(on)
	if on:
		_reset_window()
		_frame_start = 0
		_in = ""
		_part = {}
		_sample_age = SAMPLE_S
		_label.text = "metrics ..."


func _open_log(on: bool) -> void:
	if on and _log == null:
		DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
		var path := UserPaths.DEV.path_join(LOG_FILE)
		_log = FileAccess.open(path, FileAccess.READ_WRITE if FileAccess.file_exists(path) else FileAccess.WRITE)
		if _log != null:
			_log.seek_end()
			_log.store_line("--- metrics on %s" % Time.get_datetime_string_from_system(false, true))
	elif not on and _log != null:
		_log.store_line("--- metrics off %s" % Time.get_time_string_from_system())
		_log.close()
		_log = null


func _write_log(mean: float, main_ms: float, cpu_r: float, gpu: float, wait: float) -> void:
	if _log == null:
		return
	var line := "%s  fps %3.0f  mean %5.1f  worst %5.1f  main %5.2f  render %5.2f  gpu %5.2f  wait %5.2f" % [
			Time.get_time_string_from_system(), 1000.0 / maxf(mean, 0.001), mean, _worst_ms, main_ms, cpu_r, gpu, wait]
	# The 3D scale drawn (Dynamic Resolution may hold it under Render Scale).
	line += "  scale %.2f" % get_tree().root.scaling_3d_scale
	var c: Dictionary = log_counts.call() if log_counts.is_valid() else {}
	for k in c:
		line += "  %s %s" % [k, str(c[k])]
	_log.store_line(line)
	_log.flush()


func _exit_tree() -> void:
	_open_log(false)
	if _task >= 0:
		# Quitting: the one place a wait is allowed (the task is ~1 ms).
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _mark(next: String) -> void:
	if not visible:
		return
	var now := Time.get_ticks_usec()
	if _in != "":
		_part[_in] = float(_part.get(_in, 0.0)) + float(now - _mark_at) / 1000.0
	_mark_at = now
	_in = next


func _on_process_frame() -> void:
	if not visible:
		return
	_mark("process")
	var now := _mark_at
	if _frame_start > 0:
		var ms := float(now - _frame_start) / 1000.0
		_n += 1
		_sum_ms += ms
		_worst_ms = maxf(_worst_ms, ms)
		for k in _part:
			_parts_sum[k] = float(_parts_sum.get(k, 0.0)) + float(_part[k])
	_frame_start = now
	_part = {}


func _reset_window() -> void:
	_n = 0
	_sum_ms = 0.0
	_worst_ms = 0.0
	_parts_sum = {}
	_since = 0.0


func _process(delta: float) -> void:
	_since += delta
	_sample_age += delta
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)   # done: returns at once
		_task = -1
		_mem = _task_out.get("mem", {})
		_slow = _task_out.get("slow", {})
	if _task < 0 and _sample_age >= SAMPLE_S:
		_sample_age = 0.0
		_task_out = {}
		_task = WorkerThreadPool.add_task(_sample.bind(_task_out, slow_counts), false, "metrics sample")
	if _since < REFRESH_S:
		return
	_label.text = _text()
	_reset_window()


## On the worker. Writes into `out` (a Dictionary the main thread reads only
## once the task is completed).
## ProcessMemory is called by name: a library built before it (a folder whose
## DLL is older) then shows "--" instead of failing to parse the panel.
static func _sample(out: Dictionary, slow: Callable) -> void:
	out["mem"] = ClassDB.class_call_static(&"ProcessMemory", &"sample") \
			if ClassDB.class_exists(&"ProcessMemory") else {}
	out["slow"] = slow.call() if slow.is_valid() else {}


func _text() -> String:
	var n := maxi(_n, 1)
	var mean := _sum_ms / float(n)
	var avg := func(k: String) -> float: return float(_parts_sum.get(k, 0.0)) / float(n)
	var cpu_r := RenderingServer.viewport_get_measured_render_time_cpu(_vp)
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(_vp)
	var main_ms: float = avg.call("physics") + avg.call("process")
	_write_log(mean, main_ms, cpu_r, gpu, avg.call("wait"))
	var lines: Array[String] = []
	lines.append("frame %6.2f ms  worst %6.2f  (%3.0f fps)" % [mean, _worst_ms, 1000.0 / maxf(mean, 0.001)])
	lines.append("CPU   %6.2f ms  scripts+physics %.2f  idle %.2f  render %.2f" % [
			main_ms + cpu_r, avg.call("physics"), avg.call("process"), cpu_r])
	lines.append("GPU   %6.2f ms  draw+swap wait %.2f  after %.2f  scale %.2f" % [gpu, avg.call("draw"),
			avg.call("wait"), get_tree().root.scaling_3d_scale])
	var stat := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var vid := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	var tex := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	var buf := Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0
	var priv := float(_mem.get("private_mb", -1.0))
	lines.append("RAM   private %s  static %.0f  video %.0f (tex %.0f, buf %.0f)" % [
			_mb(priv), stat, vid, tex, buf])
	lines.append("sys   free %s / %s  committed %s  driver gap %s" % [
			_mb(float(_mem.get("free_mb", -1.0))), _mb(float(_mem.get("total_mb", -1.0))),
			_mb(float(_mem.get("commit_mb", -1.0))), _mb(float(_mem.get("driver_mb", -1.0)))])
	lines.append("drawn %5.0fk tris  %5d draws  %d objects  %d nodes" % [
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0,
			int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
			int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))])
	var c: Dictionary = counts.call() if counts.is_valid() else {}
	c.merge(_slow)
	if not c.is_empty():
		var parts: Array[String] = []
		for k in c:
			parts.append("%s %s" % [k, str(c[k])])
		lines.append("   ".join(parts))
	return "\n".join(lines)


static func _mb(v: float) -> String:
	if v < 0.0:
		return "--"
	return "%.0f MB" % v if v < 10240.0 else "%.1f GB" % (v / 1024.0)
