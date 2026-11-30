extends Control
## Phase 0 input debug: every local joypad's name, GUID, axes and pressed buttons, live,
## plus whatever the relay is sending. Godot caps local joypads at JOY_AXIS_MAX axes.

@onready var _relay: RelayClient = $RelayClient

var _local_label: Label
var _relay_label: Label


func _ready() -> void:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	var title := Label.new()
	title.text = "Daily Driver — input debug. Move every axis and press every button. Esc returns to the menu."
	box.add_child(title)
	_local_label = Label.new()
	box.add_child(_local_label)
	_relay_label = Label.new()
	box.add_child(_relay_label)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)


func _on_joy_connection_changed(device: int, is_connected: bool) -> void:
	print("joypad %d %s: %s" % [device, "connected" if is_connected else "disconnected",
		Input.get_joy_name(device)])


func _process(_delta: float) -> void:
	_local_label.text = _local_text()
	_relay_label.text = _relay_text()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_tree().change_scene_to_file("res://scenes/menu.tscn")


func _local_text() -> String:
	var lines: PackedStringArray = []
	lines.append("LOCAL JOYPADS (Godot, max %d axes)" % JOY_AXIS_MAX)
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		lines.append("  none")
	for dev in pads:
		lines.append("  [%d] %s  guid %s  known_mapping=%s" % [
			dev, Input.get_joy_name(dev), Input.get_joy_guid(dev), Input.is_joy_known(dev)])
		var axes: PackedStringArray = []
		for a in JOY_AXIS_MAX:
			axes.append("a%d %+.3f" % [a, Input.get_joy_axis(dev, a as JoyAxis)])
		lines.append("      " + "  ".join(axes))
		var pressed: PackedStringArray = []
		for b in JOY_BUTTON_MAX:
			if Input.is_joy_button_pressed(dev, b as JoyButton):
				pressed.append(str(b))
		lines.append("      pressed: " + (" ".join(pressed) if pressed.size() > 0 else "-"))
	return "\n".join(lines)


func _relay_text() -> String:
	var lines: PackedStringArray = []
	lines.append("")
	lines.append("RELAY  " + _relay.status_text())
	for info in _relay.devices_info:
		lines.append("  [%d] %s  %s  axes %d buttons %d hats %d" % [
			info.index, info.name, info.id_string(), info.n_axes, info.n_buttons, info.n_hats])
	for st in _relay.devices_state:
		var axes: PackedStringArray = []
		for a in st.axes.size():
			axes.append("a%d %+.3f" % [a, st.axes[a]])
		lines.append("  dev %d  " % st.index + "  ".join(axes))
		var pressed: PackedStringArray = []
		for b in st.buttons.size():
			if st.buttons[b]:
				pressed.append(str(b))
		var hats: PackedStringArray = []
		for h in st.hats:
			hats.append(str(h))
		lines.append("      pressed: %s   hats: %s" % [
			" ".join(pressed) if pressed.size() > 0 else "-",
			" ".join(hats) if hats.size() > 0 else "-"])
	return "\n".join(lines)
