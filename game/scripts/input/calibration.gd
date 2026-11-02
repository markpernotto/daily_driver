extends Control
## Guided calibration. Shows every device live, walks through each axis and button, detects
## what moved, saves user://input_profile.json. Works with the relay or local joypads.
## Keys: Enter/Space = next step, S = skip, Esc = back to menu.

const AXIS_STEPS := [
	["steering", "Turn the wheel fully LEFT, then fully RIGHT, then back to center."],
	["throttle", "Press the THROTTLE all the way down, then release."],
	["brake", "Press the BRAKE all the way down, then release."],
	["clutch", "Press the CLUTCH all the way down, then release."],
]
const BUTTON_STEPS := [
	["gear_1", "Shift into 1st and hold it."], ["gear_2", "Shift into 2nd and hold it."],
	["gear_3", "Shift into 3rd and hold it."], ["gear_4", "Shift into 4th and hold it."],
	["gear_5", "Shift into 5th and hold it."], ["gear_6", "Shift into 6th and hold it."],
	["gear_7", "Shift into 7th and hold it (skip on a 6-speed shifter)."],
	["gear_r", "Shift into REVERSE and hold it."],
	["indicator_left", "Press the wheel button for LEFT indicator."],
	["indicator_right", "Press the wheel button for RIGHT indicator."],
	["recenter_view", "Press the wheel button for RECENTER VR VIEW."],
	["reset_car", "Press the wheel button for RESET CAR."],
	["camera_toggle", "Press the wheel button for CAMERA TOGGLE."],
	["horn", "Press the wheel button for HORN."],
	["menu", "Press the wheel button for MENU."],
]
const MIN_AXIS_TRAVEL := 0.3

@onready var _input: DriverInput = $DriverInput

var _profile: InputProfile
var _step: int = 0
var _rest: Dictionary = {}       # key → {axes: PackedFloat32Array, buttons: Array[bool], hats: PackedByteArray}
var _min: Dictionary = {}        # key → PackedFloat32Array
var _max: Dictionary = {}
var _instruction: Label
var _live: Label
var _result: Label


func _ready() -> void:
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(box)
	_instruction = Label.new()
	_instruction.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_instruction)
	_result = Label.new()
	box.add_child(_result)
	_live = Label.new()
	box.add_child(_live)
	_profile = InputProfile.new()
	_profile.steering_range_deg = _input.profile.steering_range_deg
	_begin_step()


func _total_steps() -> int:
	return AXIS_STEPS.size() + BUTTON_STEPS.size()


func _begin_step() -> void:
	_snapshot_rest()
	if _step >= _total_steps():
		_finish()
		return
	var is_axis := _step < AXIS_STEPS.size()
	var s: Array = AXIS_STEPS[_step] if is_axis else BUTTON_STEPS[_step - AXIS_STEPS.size()]
	_instruction.text = "Step %d/%d  [%s]\n%s\n%s" % [
		_step + 1, _total_steps(), s[0], s[1],
		"Then press Enter.  S skips.  Esc returns to the menu." if is_axis
		else "Detected automatically.  S skips.  Esc returns to the menu."]


func _snapshot_rest() -> void:
	_rest.clear()
	_min.clear()
	_max.clear()
	for src in _input.sources:
		for key in src.device_keys():
			var n := src.axis_count(key)
			var axes := PackedFloat32Array()
			axes.resize(n)
			for a in n:
				axes[a] = src.get_axis(key, a)
			var buttons: Array[bool] = []
			for b in src.button_count(key):
				buttons.append(src.is_button_pressed(key, b))
			var hats := PackedByteArray()
			for h in src.hat_count(key):
				hats.append(src.get_hat(key, h))
			_rest[key] = {"axes": axes, "buttons": buttons, "hats": hats, "src": src}
			_min[key] = axes.duplicate()
			_max[key] = axes.duplicate()
			if not _profile.devices.has(key):
				_profile.devices[key] = {"name": src.device_name(key), "axes": n,
					"buttons": src.button_count(key), "hats": src.hat_count(key)}


func _process(_delta: float) -> void:
	if _step >= _total_steps():
		return
	var lines: PackedStringArray = []
	for key: String in _rest:
		var src: InputSource = _rest[key]["src"]
		var n: int = _rest[key]["axes"].size()
		var vals: PackedStringArray = []
		for a in n:
			var v := src.get_axis(key, a)
			_min[key][a] = minf(_min[key][a], v)
			_max[key][a] = maxf(_max[key][a], v)
			vals.append("a%d %+.2f" % [a, v])
		var pressed: PackedStringArray = []
		for b in src.button_count(key):
			if src.is_button_pressed(key, b):
				pressed.append(str(b))
		lines.append("%s %s\n   %s\n   pressed: %s" % [key, src.device_name(key), "  ".join(vals),
			" ".join(pressed) if pressed.size() > 0 else "-"])
	_live.text = "\n".join(lines) if lines.size() > 0 else "No devices. Start the relay or plug in the wheel."
	if _step >= AXIS_STEPS.size():
		_detect_button()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.is_pressed() and not event.is_echo()):
		return
	var k := (event as InputEventKey).keycode
	if k == KEY_ESCAPE:
		get_tree().change_scene_to_file("res://scenes/menu.tscn")
	elif k == KEY_S:
		_result.text += "\n%s skipped" % _current_name()
		_step += 1
		_begin_step()
	elif (k == KEY_ENTER or k == KEY_SPACE) and _step < AXIS_STEPS.size():
		_detect_axis()


func _current_name() -> String:
	return AXIS_STEPS[_step][0] if _step < AXIS_STEPS.size() else BUTTON_STEPS[_step - AXIS_STEPS.size()][0]


func _detect_axis() -> void:
	var name: String = AXIS_STEPS[_step][0]
	var best_travel := 0.0
	var best_key := ""
	var best_axis := -1
	for key: String in _rest:
		for a in _rest[key]["axes"].size():
			var travel: float = _max[key][a] - _min[key][a]
			if travel >= MIN_AXIS_TRAVEL and travel > best_travel:
				best_travel = travel
				best_key = key
				best_axis = a
	if best_axis < 0:
		_result.text += "\n%s: nothing moved far enough, try again" % name
		_snapshot_rest()
		return
	_profile.axes[name] = {
		"device": best_key, "index": best_axis,
		"rest": snappedf(_rest[best_key]["axes"][best_axis], 0.0001),
		"min": snappedf(_min[best_key][best_axis], 0.0001),
		"max": snappedf(_max[best_key][best_axis], 0.0001),
		"deadzone": 0.01 if name == "steering" else 0.03,
	}
	_result.text += "\n%s → %s axis %d" % [name, best_key, best_axis]
	_step += 1
	_begin_step()


func _detect_button() -> void:
	var name: String = BUTTON_STEPS[_step - AXIS_STEPS.size()][0]
	for key: String in _rest:
		var src: InputSource = _rest[key]["src"]
		for b in src.button_count(key):
			if src.is_button_pressed(key, b) and not _rest[key]["buttons"][b]:
				_profile.buttons[name] = {"device": key, "index": b}
				_result.text += "\n%s → %s button %d" % [name, key, b]
				_step += 1
				_begin_step()
				return
		for h in src.hat_count(key):
			var v := src.get_hat(key, h)
			if v != 0 and v != _rest[key]["hats"][h]:
				_profile.buttons[name] = {"device": key, "hat": h, "value": v}
				_result.text += "\n%s → %s hat %d=%d" % [name, key, h, v]
				_step += 1
				_begin_step()
				return


func _finish() -> void:
	var err := _profile.save()
	_instruction.text = "Saved %s (%s). Esc returns to the menu." % [
		ProjectSettings.globalize_path(InputProfile.PATH), error_string(err)]
	_input.reload_profile()
