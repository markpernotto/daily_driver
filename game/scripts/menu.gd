extends Control
## Flat-screen main menu. Keys: B drive city, D flat plane, V vehicle, M city, C calibrate,
## I input debug, Esc quit.

var _status: Label
var _entry: LineEdit
var _matches: Label
var _places: Places
var _lesson_list := false
@onready var _input: DriverInput = $DriverInput


func _ready() -> void:
	Session.ensure()
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(box)
	var title := Label.new()
	title.text = "DAILY DRIVER\n\n  B  Drive the selected city\n  S  Pick a starting point on the map, then drive\n  D  Drive (flat test plane)\n  1-5  Choose vehicle   (V next)\n  M  Next city\n  L  Lessons: coached drives and scored runs in this city\n  C  Calibrate wheel, pedals, shifter\n  I  Input debug\n  Esc  Quit\n"
	box.add_child(title)
	_status = Label.new()
	box.add_child(_status)
	_entry = LineEdit.new()
	_entry.placeholder_text = "Street or address (e.g. 680 SW Powerhouse Dr), then Enter"
	_entry.custom_minimum_size = Vector2(620, 0)
	_entry.visible = false
	_entry.text_changed.connect(func(t: String) -> void:
		_matches.text = "\n".join(_places.matches(t)) if _places else "")
	_entry.text_submitted.connect(func(t: String) -> void:
		Session.start_request = t.strip_edges()
		get_tree().change_scene_to_file("res://scenes/drive_city.tscn"))
	box.add_child(_entry)
	_matches = Label.new()
	_matches.modulate = Color(0.8, 0.9, 1.0)
	box.add_child(_matches)


func _process(_delta: float) -> void:
	var p := _input.profile
	var v := Session.vehicle
	_status.text = "VEHICLE: %s   (%s)\nCITY: %s\n\nprofile: %s (%d axes, %d buttons bound, %s)\n%s" % [
		v.display_name if v != null else "(none)", Session.vehicle_menu_line(), Session.city_name(),
		ProjectSettings.globalize_path(InputProfile.PATH), p.axes.size(), p.buttons.size(),
		"complete" if p.is_complete() else "incomplete, calibrate first",
		"wheel: connected" if _input.wheel_connected else "wheel: not found, keyboard fallback active"]
	_status.text += "\n\nMap data " + Session.city_attribution(Session.city)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.is_pressed()):
		return
	if _entry.visible:
		if (event as InputEventKey).keycode == KEY_ESCAPE:
			_entry.visible = false
			_matches.text = ""
		return
	var code := (event as InputEventKey).keycode
	if _lesson_list:
		if code >= KEY_1 and code <= KEY_9:
			var paths := Session.lesson_paths(Session.city)
			var i := code - KEY_1
			if i < paths.size():
				Session.lesson_path = paths[i]
				Session.start_request = ""
				get_tree().change_scene_to_file("res://scenes/drive_city.tscn")
			return
		_lesson_list = false
		_matches.text = ""
		if code == KEY_ESCAPE or code == KEY_L:
			return
	match code:
		KEY_L:
			_lesson_list = true
			_matches.text = "LESSONS in %s (press the number, Esc to close):\n%s" % [Session.city_name(), Session.lesson_menu_text(Session.city)]
		KEY_D:
			get_tree().change_scene_to_file("res://scenes/drive_flat.tscn")
		KEY_B:
			Session.start_request = ""
			Session.lesson_path = ""
			get_tree().change_scene_to_file("res://scenes/drive_city.tscn")
		KEY_S:
			var tw := TileWorld.new()
			tw.city = Session.city
			add_child(tw)  # loads tiles.json for the map; freed with the menu
			var picker := MapPicker.new()
			add_child(picker)
			picker.open(tw, "START WHERE?")
			picker.picked.connect(func(pos: Vector3, _name: String) -> void:
				Session.start_position = pos
				Session.start_request = ""
				get_tree().change_scene_to_file("res://scenes/drive_city.tscn"))
		KEY_V:
			Session.cycle_vehicle()
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
			Session.choose_vehicle((event as InputEventKey).keycode - KEY_0)
		KEY_M:
			Session.cycle_city()
		KEY_C:
			get_tree().change_scene_to_file("res://scenes/calibration.tscn")
		KEY_I:
			get_tree().change_scene_to_file("res://scenes/input_debug.tscn")
		KEY_ESCAPE:
			get_tree().quit()
