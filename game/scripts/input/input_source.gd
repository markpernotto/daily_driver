class_name InputSource
extends Node
## Raw access to a set of input devices, keyed by "vendor:product". Subclasses: local
## Godot joypads and the Mac relay. DriverInput asks every source and takes the first that
## has the device.

func has_device(_key: String) -> bool:
	return false


func device_keys() -> Array[String]:
	return []


func device_name(_key: String) -> String:
	return ""


func axis_count(_key: String) -> int:
	return 0


func button_count(_key: String) -> int:
	return 0


func hat_count(_key: String) -> int:
	return 0


func get_axis(_key: String, _index: int) -> float:
	return 0.0


func is_button_pressed(_key: String, _index: int) -> bool:
	return false


func get_hat(_key: String, _index: int) -> int:
	return 0


## True when this source is delivering fresh data (relay dead-man, joypad connected).
func is_live() -> bool:
	return not device_keys().is_empty()
