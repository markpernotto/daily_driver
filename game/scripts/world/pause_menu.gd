class_name PauseMenu
extends CanvasLayer
## In-drive menu: the world freezes behind a dark panel listing what you can do without
## leaving the drive. A list with a cursor, so it works in the headset from the wheel's
## buttons (indicators move, horn chooses, the menu or view button closes) as well as from
## a keyboard (arrows, Enter, and the letter shortcuts in the footer). The drive scene
## supplies the entries through `menu_builder`. Built in code so it needs no scene.

signal destination_typed(text: String)
signal start_typed(text: String)
## A key pressed while the menu is up and no text field has focus.
signal key_pressed(keycode: int)
## The menu (or view) button has been held for `restart_hold_s`: restart the drive. Works
## whether or not anything can be seen (a blank headset view).
signal restart_held

## Returns the main list: Array of [label: String, action: Callable]. Set by the drive scene.
var menu_builder: Callable
## The car's input, polled while the tree is paused (its process mode must be ALWAYS).
var input: DriverInput
## Show the keyboard shortcuts under the list (off in a headset: there is no keyboard).
var show_keys: bool = true
## Rows of the list shown at once; the window scrolls with the cursor.
@export var rows: int = 12
## Holding a wheel button: seconds before it repeats, then seconds between repeats.
@export var repeat_after_s: float = 0.45
@export var repeat_every_s: float = 0.09
## Seconds the menu or view button is held, menu open or not, before `restart_held`.
@export var restart_hold_s: float = 3.0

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
var _title := ""
var _entries: Array = []
var _cursor := 0
var _footer := ""
var _hold_s := 0.0
var _restart_hold := 0.0
## Set when the menu closes; cleared once the menu and view buttons are up again. The key
## event that closes the menu arrives before the input poll, which would see the same
## press as new and open the menu again at once.
var _reopen_blocked := false
var _tts_paused := false
var traffic_name: String = ""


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


func _traffic_line() -> String:
	return traffic_name if traffic_name != "" else "cycle"


func is_asking() -> bool:
	return _asking


## Switch the panel to the "move me to" prompt.
func ask_start() -> void:
	ask_destination()
	_asking_start = true
	_text.text = "GO TO (street or address, e.g. 680 SW Powerhouse Dr)"


## Switch the panel to the destination prompt.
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
	if not _entries.is_empty():
		if key == KEY_UP:
			list_move(-1)
			get_viewport().set_input_as_handled()
			return
		if key == KEY_DOWN:
			list_move(1)
			get_viewport().set_input_as_handled()
			return
		if key == KEY_ENTER or key == KEY_KP_ENTER or key == KEY_SPACE:
			list_select()
			get_viewport().set_input_as_handled()
			return
	key_pressed.emit(key)
	get_viewport().set_input_as_handled()


## Wheel buttons while paused: indicators move the cursor (and repeat when held), the horn
## chooses, the menu or view button closes.
func _physics_process(delta: float) -> void:
	_watch_restart_hold(delta)
	if not visible or _asking or _picker_open or _entries.is_empty():
		_hold_s = 0.0
		return
	# On the dash (a SubViewport) no key events reach _input, so poll the arrow and Enter
	# actions here instead; adb's key taps are shorter than a tick, and just_pressed
	# still sees them.
	if get_viewport() != get_tree().root:
		if Input.is_action_just_pressed("ui_up"):
			list_move(-1)
		if Input.is_action_just_pressed("ui_down"):
			list_move(1)
		if Input.is_action_just_pressed("ui_accept"):
			list_select()
	if input == null:
		return
	var dir := 0
	if input.pressed("indicator_right"):
		dir = 1
	elif input.pressed("indicator_left"):
		dir = -1
	if dir == 0:
		_hold_s = 0.0
	elif input.just_pressed("indicator_left") or input.just_pressed("indicator_right"):
		_hold_s = 0.0
		list_move(dir)
	else:
		_hold_s += delta
		if _hold_s >= repeat_after_s:
			_hold_s = repeat_after_s - repeat_every_s
			list_move(dir)
	if input.just_pressed("horn"):
		list_select()
	elif input.just_pressed("menu") or input.just_pressed("camera_toggle"):
		key_pressed.emit(KEY_ESCAPE)


## A long press of the menu or view button restarts the drive. Counted here because the
## menu runs while the tree is paused (the first press opens the menu and pauses).
## Whether a menu or view press may open the menu (not the press that just closed it).
func can_open() -> bool:
	return not _reopen_blocked


func _watch_restart_hold(delta: float) -> void:
	if _reopen_blocked and (input == null or not (input.pressed("menu") or input.pressed("camera_toggle"))):
		_reopen_blocked = false
	if input == null or not (input.pressed("menu") or input.pressed("camera_toggle")):
		_restart_hold = 0.0
		return
	var before := _restart_hold
	_restart_hold += delta
	if before < restart_hold_s and _restart_hold >= restart_hold_s:
		restart_held.emit()


## The main list: entries from `menu_builder`, the keyboard shortcuts and `summary` under
## it. The cursor stays where it was when the list is re-shown (after cycling traffic, say).
func show_menu(summary: String) -> void:
	var entries: Array = menu_builder.call() if menu_builder.is_valid() else []
	var footer := ""
	if show_keys:
		footer = "Keys:  arrows + Enter choose   Esc keep driving   N destination on the map   X random destination\n" \
			+ "  F free drive   G start somewhere on the map   T/Y/H traffic: " + _traffic_line() + "\n" \
			+ "  L lessons   1-5 vehicle: " + Session.vehicle_menu_line() + "   C camera   R back on the road   M main menu   Q quit"
	if summary != "":
		footer += ("\n\n" if footer != "" else "") + summary
	show_list("PAUSED   driving the %s" % (Session.vehicle.display_name if Session.vehicle else "?"), entries, footer, -1)


## Show a list. `cursor` -1 keeps the cursor when the title is the one already shown.
func show_list(title: String, entries: Array, footer: String = "", cursor: int = 0) -> void:
	_asking = false
	_entry.visible = false
	_matches.text = ""
	if cursor >= 0 or title != _title:
		_cursor = maxi(cursor, 0)
	_title = title
	_entries = entries
	_footer = footer
	_cursor = clampi(_cursor, 0, maxi(entries.size() - 1, 0))
	_render()
	visible = true
	if not get_tree().paused:
		get_tree().paused = true
		# Only when something is being said: on the headset a pause call to the speech
		# service blocks the frame for 200 ms every time.
		if VoiceGuide.has_spoken and DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH) and DisplayServer.tts_is_speaking():
			_tts_paused = true
			DisplayServer.tts_pause()


func _render() -> void:
	var lines := _title + "\n\n"
	var first := clampi(_cursor - rows / 2, 0, maxi(_entries.size() - rows, 0))
	if first > 0:
		lines += "       ...\n"
	for i in range(first, mini(first + rows, _entries.size())):
		lines += ("   >  " if i == _cursor else "       ") + str(_entries[i][0]) + "\n"
	if first + rows < _entries.size():
		lines += "       ...\n"
	if _entries.is_empty():
		lines += "       (nothing here)\n"
	if _footer != "":
		lines += "\n" + _footer
	_text.text = lines


func list_move(step: int) -> void:
	if _entries.is_empty():
		return
	_cursor = clampi(_cursor + step, 0, _entries.size() - 1)
	_render()


func list_select() -> void:
	if _cursor < _entries.size():
		(_entries[_cursor][1] as Callable).call()


func hide_menu() -> void:
	visible = false
	_picker_open = false
	_entries = []
	_title = ""
	if input != null:
		input.clear_edges()  # the press that closed the menu must not re-open it on resume
	_reopen_blocked = true
	get_tree().paused = false
	if _tts_paused:
		_tts_paused = false
		DisplayServer.tts_resume()


func set_picker_open(open: bool) -> void:
	_picker_open = open
