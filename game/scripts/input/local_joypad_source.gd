class_name LocalJoypadSource
extends InputSource
## Godot's own joypad API (macOS build, or a wheel plugged straight into the Quest).
## Device key is parsed from the SDL-format GUID Godot reports; falls back to a name hash.
## Godot caps axes at JOY_AXIS_MAX and does not expose hats, so D-pads arrive as buttons.

var _by_key: Dictionary = {}  # key → device id


func _ready() -> void:
	Input.joy_connection_changed.connect(func(_d: int, _c: bool) -> void: _rescan())
	_rescan()


func _rescan() -> void:
	_by_key.clear()
	for dev in Input.get_connected_joypads():
		_by_key[key_for_device(dev)] = dev


static func key_for_device(dev: int) -> String:
	var guid := Input.get_joy_guid(dev)
	# SDL GUID hex: bytes 4-5 vendor LE, 8-9 product LE.
	if guid.length() >= 20 and guid.is_valid_hex_number():
		var vendor := guid.substr(10, 2).hex_to_int() << 8 | guid.substr(8, 2).hex_to_int()
		var product := guid.substr(18, 2).hex_to_int() << 8 | guid.substr(16, 2).hex_to_int()
		if vendor != 0 or product != 0:
			return InputProfile.device_key(vendor, product)
	return "name:%s" % Input.get_joy_name(dev).to_lower().replace(" ", "_")


func has_device(key: String) -> bool:
	return _by_key.has(key)


func device_keys() -> Array[String]:
	var out: Array[String] = []
	for k: String in _by_key.keys():
		out.append(k)
	return out


func device_name(key: String) -> String:
	return Input.get_joy_name(_by_key.get(key, -1)) if has_device(key) else ""


func axis_count(_key: String) -> int:
	return JOY_AXIS_MAX


func button_count(_key: String) -> int:
	return JOY_BUTTON_MAX


func get_axis(key: String, index: int) -> float:
	if not has_device(key) or index < 0 or index >= JOY_AXIS_MAX:
		return 0.0
	return Input.get_joy_axis(_by_key[key], index as JoyAxis)


func is_button_pressed(key: String, index: int) -> bool:
	if not has_device(key) or index < 0 or index >= JOY_BUTTON_MAX:
		return false
	return Input.is_joy_button_pressed(_by_key[key], index as JoyButton)
