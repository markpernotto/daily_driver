class_name PauseMenu
extends CanvasLayer
## In-drive menu on Esc: the world freezes behind a dark panel listing what you can do
## without leaving the drive. Built in code so it needs no scene.

signal destination_typed(text: String)
signal start_typed(text: String)
## A key pressed while the menu is up and no text field has focus.
signal key_pressed(keycode: int)

var _panel: PanelContainer
var _text: Label
var _entry: LineEdit
var _matches: Label
var _box: VBoxContainer
var _asking := false
var _asking_start := false
## A MapPicker is up over the menu; keys go to it.
var _picker_open := false
## Set by the drive scene so the picker can show matching street names.
var street_matcher: Callable


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_panel = PanelContainer.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.12, 0.95)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(28)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	_box = VBoxContainer.new()
	_panel.add_child(_box)
	_text = Label.new()
	_text.add_theme_font_size_override("font_size", 24)
	_box.add_child(_text)
	_entry = LineEdit.new()
	_entry.placeholder_text = "Street name, then Enter (empty = surprise me)"
	_entry.add_theme_font_size_override("font_size", 22)
	_entry.custom_minimum_size = Vector2(520, 0)
	_entry.visible = false
	_entry.text_changed.connect(_on_typed)
	_entry.text_submitted.connect(func(t: String) -> void:
		_asking = false
		if _asking_start:
			start_typed.emit(t.strip_edges())
		else:
			destination_typed.emit(t.strip_edges()))
	_box.add_child(_entry)
	_matches = Label.new()
	_matches.add_theme_font_size_override("font_size", 18)
	_matches.modulate = Color(0.8, 0.9, 1.0)
	_box.add_child(_matches)


var traffic_name: String = ""


func _traffic_line() -> String:
	return traffic_name if traffic_name != "" else "cycle"


func is_asking() -> bool:
	return _asking


## Switch the panel to the destination prompt.
## Switch the panel to the "move me to" prompt.
func ask_start() -> void:
	ask_destination()
	_asking_start = true
	_text.text = "GO TO (street or address, e.g. 680 SW Powerhouse Dr)"


func ask_destination() -> void:
	_asking = true
	_asking_start = false
	_text.text = "WHERE TO? (street or address)"
	_entry.visible = true
	_entry.text = ""
	_matches.text = ""
	_entry.grab_focus()


func _on_typed(text: String) -> void:
	if street_matcher.is_valid():
		var names: PackedStringArray = street_matcher.call(text)
		_matches.text = "\n".join(names)


func _input(event: InputEvent) -> void:
	if not visible or _picker_open or not (event is InputEventKey and event.is_pressed() and not event.is_echo()):
		return
	var key := (event as InputEventKey).keycode
	if _asking:
		if key == KEY_ESCAPE:
			key_pressed.emit(KEY_BACKSPACE)  # "back to the pause list"
		return  # the text field owns the rest
	key_pressed.emit(key)
	get_viewport().set_input_as_handled()


func show_menu(summary: String) -> void:
	_asking = false
	_entry.visible = false
	_matches.text = ""
	_text.text = "PAUSED   driving the %s\n\n" % (Session.vehicle.display_name if Session.vehicle else "?") \
		+ "  Esc  Keep driving\n" \
		+ "  N    Destination: pick it on the map\n" \
		+ "  X    Random destination\n" \
		+ "  F    Free drive: no destination, no directions\n" \
		+ "  T/Y/H  Traffic density / driver skill / solid or ghost: " + _traffic_line() + "\n" \
		+ "  G    Start somewhere else: pick a spot on the map and the car moves there\n" \
		+ "  L    Lessons: coached drives and scored runs in this city\n" \
		+ "  1-5  Change vehicle, stay here: " + Session.vehicle_menu_line() + "\n" \
		+ "  C    Switch camera\n" \
		+ "  R    Put me back on the road\n" \
		+ "  M    Main menu\n" \
		+ "  Q    Quit\n" \
		+ ("\n" + summary if summary != "" else "")
	visible = true
	get_tree().paused = true
	if DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
		DisplayServer.tts_pause()


func hide_menu() -> void:
	visible = false
	_picker_open = false
	get_tree().paused = false
	if DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
		DisplayServer.tts_resume()


func set_picker_open(open: bool) -> void:
	_picker_open = open
