class_name PadNames
extends RefCounted
## Xbox names for gamepad events, for the Controls tab (KeybindRow) and the game's own text
## (InputDefaults). Standalone -- no autoload, no game class -- so a probe or any script can
## ask it.

## An Xbox name for a gamepad event: "A", "LB", "RT", "Left Stick Up", "D-pad Left" (the
## standard layout Godot maps every pad to, so a PlayStation pad reads as its Xbox twin).
static func of(e: InputEvent) -> String:
	if e is InputEventJoypadButton:
		var names := {JOY_BUTTON_A: "A", JOY_BUTTON_B: "B", JOY_BUTTON_X: "X", JOY_BUTTON_Y: "Y",
				JOY_BUTTON_BACK: "View", JOY_BUTTON_GUIDE: "Xbox", JOY_BUTTON_START: "Menu",
				JOY_BUTTON_LEFT_STICK: "Left Stick Click", JOY_BUTTON_RIGHT_STICK: "Right Stick Click",
				JOY_BUTTON_LEFT_SHOULDER: "LB", JOY_BUTTON_RIGHT_SHOULDER: "RB",
				JOY_BUTTON_DPAD_UP: "D-pad Up", JOY_BUTTON_DPAD_DOWN: "D-pad Down",
				JOY_BUTTON_DPAD_LEFT: "D-pad Left", JOY_BUTTON_DPAD_RIGHT: "D-pad Right",
				JOY_BUTTON_MISC1: "Share"}
		var b := (e as InputEventJoypadButton).button_index
		return names.get(b, "Pad %d" % b)
	if e is InputEventJoypadMotion:
		var m := e as InputEventJoypadMotion
		var neg := m.axis_value < 0.0
		match m.axis:
			JOY_AXIS_LEFT_X: return "Left Stick " + ("Left" if neg else "Right")
			JOY_AXIS_LEFT_Y: return "Left Stick " + ("Up" if neg else "Down")
			JOY_AXIS_RIGHT_X: return "Right Stick " + ("Left" if neg else "Right")
			JOY_AXIS_RIGHT_Y: return "Right Stick " + ("Up" if neg else "Down")
			JOY_AXIS_TRIGGER_LEFT: return "LT"
			JOY_AXIS_TRIGGER_RIGHT: return "RT"
		return "Axis %d%s" % [m.axis, "-" if neg else "+"]
	return ""
