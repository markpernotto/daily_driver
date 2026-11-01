extends Control
## Flat-screen main menu (Phase 1). Keys: D drive, C calibrate, I input debug, Esc quit.

var _status: Label
@onready var _input: DriverInput = $DriverInput


func _ready() -> void:
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(box)
	var title := Label.new()
	title.text = "BEND DRIVE\n\n  D  Drive (flat test plane)\n  B  Drive Bend (needs generated tiles)\n  C  Calibrate wheel, pedals, shifter\n  I  Input debug\n  Esc  Quit\n"
	box.add_child(title)
	_status = Label.new()
	box.add_child(_status)


func _process(_delta: float) -> void:
	var p := _input.profile
	_status.text = "profile: %s (%d axes, %d buttons bound, %s)\n%s" % [
		ProjectSettings.globalize_path(InputProfile.PATH), p.axes.size(), p.buttons.size(),
		"complete" if p.is_complete() else "incomplete, calibrate first",
		"wheel: connected" if _input.wheel_connected else "wheel: not found, keyboard fallback active"]


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.is_pressed()):
		return
	match (event as InputEventKey).keycode:
		KEY_D:
			get_tree().change_scene_to_file("res://scenes/drive_flat.tscn")
		KEY_B:
			get_tree().change_scene_to_file("res://scenes/drive_bend.tscn")
		KEY_C:
			get_tree().change_scene_to_file("res://scenes/calibration.tscn")
		KEY_I:
			get_tree().change_scene_to_file("res://scenes/input_debug.tscn")
		KEY_ESCAPE:
			get_tree().quit()
