extends SceneTree
## Unit checks for InputProfile normalization and DriverInput + RelaySource against the fake
## relay. Run: uv run relay --fake (in relay/), then
##   godot --headless --path game -s tests/input_profile_test.gd

var _fails := 0


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		printerr("FAIL: " + msg)


func _initialize() -> void:
	# Steering: rest 0, ±1.
	var s := {"rest": 0.0, "min": -1.0, "max": 1.0, "deadzone": 0.01}
	_check(is_equal_approx(InputProfile.normalize_steering(0.5, s), 0.5), "steering half right")
	_check(is_equal_approx(InputProfile.normalize_steering(-1.0, s), -1.0), "steering full left")
	_check(InputProfile.normalize_steering(0.005, s) == 0.0, "steering deadzone")
	# Off-center rest and asymmetric range.
	var s2 := {"rest": 0.1, "min": -0.8, "max": 1.0, "deadzone": 0.0}
	_check(is_equal_approx(InputProfile.normalize_steering(1.0, s2), 1.0), "asymmetric max")
	_check(is_equal_approx(InputProfile.normalize_steering(-0.8, s2), -1.0), "asymmetric min clamps")
	# Inverted pedal: rest +1, pressed toward -1.
	var p := {"rest": 1.0, "min": -1.0, "max": 1.0, "deadzone": 0.03}
	_check(is_equal_approx(InputProfile.normalize_pedal(1.0, p), 0.0), "pedal rest")
	_check(is_equal_approx(InputProfile.normalize_pedal(0.0, p), 0.5), "pedal half")
	_check(is_equal_approx(InputProfile.normalize_pedal(-1.0, p), 1.0), "pedal full")
	_check(InputProfile.normalize_pedal(0.98, p) == 0.0, "pedal deadzone")
	# Normal pedal: rest -1, pressed toward +1.
	var p2 := {"rest": -1.0, "min": -1.0, "max": 1.0, "deadzone": 0.0}
	_check(is_equal_approx(InputProfile.normalize_pedal(0.0, p2), 0.5), "normal pedal half")
	# Round trip through JSON.
	var prof := InputProfile.new()
	prof.axes["throttle"] = {"device": "044f:b660", "index": 2, "rest": 1.0, "min": -1.0, "max": 1.0}
	prof.buttons["gear_1"] = {"device": "044f:b660", "index": 0}
	var back := InputProfile.new()
	back.from_dict(JSON.parse_string(JSON.stringify(prof.to_dict())))
	_check(back.axes.has("throttle") and back.buttons["gear_1"]["index"] == 0, "json round trip")
	var keys := back.bound_device_keys()
	_check(keys.size() == 1 and keys[0] == "044f:b660", "bound device keys")
	_check(InputProfile.device_key(0x44F, 0xB696) == "044f:b696", "device key format")
	# Local joypad GUID parse: SDL GUID for 044f:b696.
	# (no joypads headless; just check the static parser via a synthetic GUID string)
	_check(_parse_guid("030000004f04000096b6000000000000") == "044f:b696", "guid parse")
	print("unit checks done, fails=%d" % _fails)
	# Live: DriverInput over the fake relay with a profile bound to the fake devices.
	_run_live()


func _parse_guid(guid: String) -> String:
	var vendor := guid.substr(10, 2).hex_to_int() << 8 | guid.substr(8, 2).hex_to_int()
	var product := guid.substr(18, 2).hex_to_int() << 8 | guid.substr(16, 2).hex_to_int()
	return InputProfile.device_key(vendor, product)


func _run_live() -> void:
	var scene: PackedScene = load("res://scenes/driver_input.tscn")
	var di: DriverInput = scene.instantiate()
	root.add_child(di)
	await process_frame  # _ready (and the profile load) runs on the first frame
	di.profile.axes["steering"] = {"device": "044f:b696", "index": 0, "rest": 0.0, "min": -1.0, "max": 1.0, "deadzone": 0.0}
	di.profile.axes["throttle"] = {"device": "044f:b696", "index": 1, "rest": -1.0, "min": -1.0, "max": 1.0, "deadzone": 0.0}
	di.profile.axes["brake"] = {"device": "044f:b696", "index": 2, "rest": -1.0, "min": -1.0, "max": 1.0, "deadzone": 0.0}
	di.profile.axes["clutch"] = {"device": "044f:b696", "index": 3, "rest": -1.0, "min": -1.0, "max": 1.0, "deadzone": 0.0}
	for g in range(1, 7):
		di.profile.buttons["gear_%d" % g] = {"device": "044f:b660", "index": g - 1}
	di.profile.buttons["gear_r"] = {"device": "044f:b660", "index": 7}
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline and not di.wheel_connected:
		await physics_frame
	_check(di.wheel_connected, "wheel_connected via fake relay")
	if not di.wheel_connected:
		var rs: RelaySource = di.get_node("RelaySource")
		print("diag: sources=%d relay live=%s keys=%s infos=%d states=%d bound=%s" % [
			di.sources.size(), rs.is_live(), rs.device_keys(), rs.client().devices_info.size(),
			rs.client().devices_state.size(), di.profile.bound_device_keys()])
	if di.wheel_connected:
		await physics_frame
		print("live: steering %.2f throttle %.2f brake %.2f clutch %.2f gear %d keyboard=%s" % [
			di.steering, di.throttle, di.brake, di.clutch, di.gear, di.using_keyboard])
		_check(not di.using_keyboard, "not keyboard when relay live")
		_check(di.throttle >= 0.0 and di.throttle <= 1.0, "throttle in range")
		_check(absf(di.steering) <= 1.0 and absf(di.steering) > 0.0, "steering nonzero from sine")
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)
