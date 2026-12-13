class_name DynamicResolution
extends Node
## DYNAMIC RESOLUTION (Docs/HandoffVoxelDigPerf.md item 3; menu "Dynamic
## Resolution", MenuSettings `dynamic_res`: a target frame rate, 0 off).
##
## The Legion Go clocks itself down when hot (90-99 C under load), and frames
## drop just then. This moves the 3D render scale down a step when the GPU
## keeps taking longer than the target's frame, and back up toward the
## player's own Render Scale when it has room: fewer pixels hold the frame
## time instead of the frame rate.
##
## BY THE GPU'S OWN TIME, read every SAMPLE_EVERY frames
## (viewport_get_measured_render_time_gpu). The first version went by the
## frame's length and the main thread's share, and could not tell a GPU
## running behind from the renderer's CPU side, uploads or a pipeline
## compile: on a walk with the GPU at 9-10 ms of a 16.6 ms budget it dropped
## to the floor in 19 steps, and the frames over 25 ms went 12 -> 35 (each
## step reallocates the render buffers). A lower scale only helps the GPU.
##
## That getter is a renderer read: CLAUDE.md's rule is none in a frame. Read
## a few times a second, as the street walk does (Docs/WhereWorkRuns.md 3.1
## c); listed there with it for when the renderer leaves the main thread.
##
## Down: 3 of the last 4 samples over DROP_AT of the budget, a step (0.05).
## Up: the last UP_SAMPLES samples all with room for the next step's pixels
## (gpu x (next / now)^2 under RAISE_AT of the budget), and `_up_wait`
## samples since the last change; a raise followed by a drop within 3 s
## doubles that wait (to 30 s at most), so a scale at the edge does not pump.
## After any change, HOLD samples are not looked at (new buffers, new timings).

const STEP := 0.05
## Never below this (the Render Scale slider's own floor is 0.5).
const FLOOR := 0.55
const SAMPLE_EVERY := 15
const DROP_AT := 0.95
const RAISE_AT := 0.8
const UP_SAMPLES := 8
const UP_WAIT_MIN := 8      ## samples (2 s at 60 fps)
const UP_WAIT_MAX := 120    ## samples (30 s)
const HOLD := 4

## The target (frames a second); 0 off.
var target_fps := 0
## The player's own scale (the Render Scale under the resolution cap): the most.
var base := 1.0
## What is drawn now: base minus some steps.
var scale := 1.0
## Counters, for the metrics panel and a gate.
var drops := 0
var raises := 0
## The lowest scale since the target was set.
var lowest := 1.0
## The last GPU sample (ms).
var gpu_ms := 0.0

var _samples: Array[float] = []
var _frame := 0
var _since_change := 0
var _since_raise := 1 << 30
var _up_wait := UP_WAIT_MIN


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(target_fps > 0)
	if target_fps > 0:
		RenderingServer.viewport_set_measure_render_time(get_tree().root.get_viewport_rid(), true)


## MenuSettings: the player's scale changed (or the window did).
func set_base(b: float) -> void:
	base = b
	scale = minf(scale, base) if target_fps > 0 else base
	scale = maxf(scale, minf(FLOOR, base))
	_apply()


func set_target(fps: int) -> void:
	target_fps = maxi(fps, 0)
	set_process(target_fps > 0)
	# Turned on once, not each sample (asking again each time was measured
	# with three times the slow frames; the F4 panel leaves it on while this
	# is on: MetricsPanel.set_shown).
	if is_inside_tree() and target_fps > 0:
		RenderingServer.viewport_set_measure_render_time(get_tree().root.get_viewport_rid(), true)
	_samples.clear()
	_frame = 0
	_since_change = 0
	_since_raise = 1 << 30
	_up_wait = UP_WAIT_MIN
	scale = base
	lowest = base
	drops = 0
	raises = 0
	_apply()


func _process(_delta: float) -> void:
	_frame += 1
	if _frame < SAMPLE_EVERY:
		return
	_frame = 0
	sample(RenderingServer.viewport_get_measured_render_time_gpu(get_tree().root.get_viewport_rid()))


## One GPU sample (ms). Public for the probe, which feeds made-up ones.
func sample(ms: float) -> void:
	if target_fps <= 0 or ms <= 0.0:
		return
	gpu_ms = ms
	_since_change += 1
	_since_raise += 1
	if _since_change <= HOLD:
		return
	_samples.append(ms)
	if _samples.size() > UP_SAMPLES:
		_samples.pop_front()
	var budget := 1000.0 / float(target_fps)
	var over := 0
	for i in range(maxi(_samples.size() - 4, 0), _samples.size()):
		over += 1 if _samples[i] > budget * DROP_AT else 0
	var floor_s := minf(FLOOR, base)
	if over >= 3 and scale > floor_s + 1e-4:
		scale = maxf(scale - STEP, floor_s)
		lowest = minf(lowest, scale)
		drops += 1
		if _since_raise < 12:
			# The raise failed: wait twice as long next time (once a raise).
			_up_wait = mini(_up_wait * 2, UP_WAIT_MAX)
			_since_raise = 1 << 30
		_changed()
		return
	if scale < base - 1e-4 and _samples.size() >= UP_SAMPLES and _since_change >= _up_wait + HOLD:
		var next := minf(scale + STEP, base)
		var grow := (next / scale) * (next / scale)
		var room := true
		for s in _samples:
			room = room and s * grow < budget * RAISE_AT
		if room:
			scale = next
			raises += 1
			_since_raise = 0
			_changed()
			return
	# A long quiet spell (60 s) at the same scale: the wait comes back down.
	if _since_change > 240 and _up_wait > UP_WAIT_MIN:
		@warning_ignore("integer_division")
		_up_wait = maxi(_up_wait / 2, UP_WAIT_MIN)
		_since_change = HOLD + 1


func _changed() -> void:
	_since_change = 0
	_samples.clear()
	_apply()


func _apply() -> void:
	if is_inside_tree():
		get_tree().root.scaling_3d_scale = clampf(scale, 0.25, 2.0)
