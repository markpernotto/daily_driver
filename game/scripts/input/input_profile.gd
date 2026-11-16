class_name InputProfile
extends RefCounted
## Calibrated bindings, loaded from and saved to JSON (docs/input-profile.md).
## Devices are keyed "vendor:product" in hex, never by device index.

const PATH := "user://input_profile.json"
## A profile packed into the build (tools/quest.sh copies the Mac's in before exporting):
## used when this device has none of its own, so the Quest drives with the wheel calibrated
## on the Mac. Calibrating on the device writes PATH and takes over.
const BUNDLED_PATH := "res://input_profile.json"
const VERSION := 1
const AXIS_NAMES: Array[String] = ["steering", "throttle", "brake", "clutch"]
const BUTTON_NAMES: Array[String] = [
	"gear_1", "gear_2", "gear_3", "gear_4", "gear_5", "gear_6", "gear_7", "gear_r",
	"indicator_left", "indicator_right", "recenter_view", "reset_car", "camera_toggle",
	"horn", "menu",
]

var steering_range_deg: float = 900.0
var devices: Dictionary = {}  # key → {name, axes, buttons, hats}
var axes: Dictionary = {}     # name → {device, index, rest, min, max, deadzone}
var buttons: Dictionary = {}  # name → {device, index} or {device, hat, value}


static func device_key(vendor: int, product: int) -> String:
	return "%04x:%04x" % [vendor, product]


static func load_from(path: String = PATH) -> InputProfile:
	var p := InputProfile.new()
	if path == PATH and not FileAccess.file_exists(path) and FileAccess.file_exists(BUNDLED_PATH):
		path = BUNDLED_PATH
	if not FileAccess.file_exists(path):
		return p
	var text := FileAccess.get_file_as_string(path)
	var data: Variant = JSON.parse_string(text)
	if data is Dictionary:
		p.from_dict(data)
	else:
		push_warning("InputProfile: could not parse %s" % path)
	return p


func from_dict(d: Dictionary) -> void:
	steering_range_deg = float(d.get("steering_range_deg", 900.0))
	devices = d.get("devices", {})
	axes = d.get("axes", {})
	buttons = d.get("buttons", {})


func to_dict() -> Dictionary:
	return {
		"version": VERSION,
		"steering_range_deg": steering_range_deg,
		"devices": devices,
		"axes": axes,
		"buttons": buttons,
	}


func save(path: String = PATH) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(to_dict(), "  "))
	return OK


func is_complete() -> bool:
	for n in AXIS_NAMES:
		if not axes.has(n):
			return false
	return true


func bound_device_keys() -> Array[String]:
	var keys: Array[String] = []
	for b: Dictionary in axes.values():
		var k: String = b.get("device", "")
		if k != "" and not keys.has(k):
			keys.append(k)
	for b: Dictionary in buttons.values():
		var k: String = b.get("device", "")
		if k != "" and not keys.has(k):
			keys.append(k)
	return keys


## Steering: -1..1 from a raw axis value using rest and the larger half-range.
static func normalize_steering(raw: float, b: Dictionary) -> float:
	var rest := float(b.get("rest", 0.0))
	var half := maxf(float(b["max"]) - rest, rest - float(b["min"]))
	if half <= 0.0001:
		return 0.0
	var v := clampf((raw - rest) / half, -1.0, 1.0)
	return 0.0 if absf(v) < float(b.get("deadzone", 0.0)) else v


## Pedal: 0..1 from rest toward whichever extreme is farther. Handles inverted pedals.
static func normalize_pedal(raw: float, b: Dictionary) -> float:
	var rest := float(b.get("rest", 0.0))
	var lo := float(b["min"])
	var hi := float(b["max"])
	var far := hi if (hi - rest) >= (rest - lo) else lo
	var span := far - rest
	if absf(span) <= 0.0001:
		return 0.0
	var v := clampf((raw - rest) / span, 0.0, 1.0)
	return 0.0 if v < float(b.get("deadzone", 0.0)) else v
