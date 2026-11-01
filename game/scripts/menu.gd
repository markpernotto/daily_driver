extends Control
## Flat-screen main menu. Keys: B drive city, D flat plane, V vehicle, M city, C calibrate,
## I input debug, Esc quit.

var _status: Label
@onready var _input: DriverInput = $DriverInput


func _ready() -> void:
	Session.ensure()
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(box)
	var title := Label.new()
	title.text = "BEND DRIVE\n\n  B  Drive the selected city\n  D  Drive (flat test plane)\n  V  Next vehicle\n  M  Next city\n  C  Calibrate wheel, pedals, shifter\n  I  Input debug\n  Esc  Quit\n"
	box.add_child(title)
	_status = Label.new()
	box.add_child(_status)


func _process(_delta: float) -> void:
	var p := _input.profile
	var v := Session.vehicle
	_status.text = "vehicle: %s   city: %s\n\nprofile: %s (%d axes, %d buttons bound, %s)\n%s" % [
		v.display_name if v != null else "(none)", Session.city_name(),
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
			get_tree().change_scene_to_file("res://scenes/drive_city.tscn")
		KEY_V:
			Session.cycle_vehicle()
		KEY_M:
			Session.cycle_city()
		KEY_C:
			get_tree().change_scene_to_file("res://scenes/calibration.tscn")
		KEY_I:
			get_tree().change_scene_to_file("res://scenes/input_debug.tscn")
		KEY_ESCAPE:
			get_tree().quit()
