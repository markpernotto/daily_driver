class_name XrStartup
extends Node3D
## Phase 0 OpenXR smoke test: floor, cube, and a Label3D with frame rate and relay status.
## Turns on XR rendering when the runtime initialized, asks for the target refresh rate,
## and recenters on the runtime's recenter gesture.

@export var target_refresh_rate: float = 90.0

@onready var _status: Label3D = $Status
@onready var _relay: RelayClient = $RelayClient

var _xr: OpenXRInterface


func _ready() -> void:
	_xr = XRServer.find_interface("OpenXR") as OpenXRInterface
	if _xr != null and _xr.is_initialized():
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true
		_xr.session_begun.connect(_on_session_begun)
		_xr.pose_recentered.connect(recenter)
		print("xr: OpenXR running")
	else:
		print("xr: no OpenXR runtime, flat preview of the smoke scene")


func _process(_delta: float) -> void:
	_status.text = "Daily Driver — XR smoke test\n%d fps\n%s" % [
		Engine.get_frames_per_second(), _relay.status_text()]
	if _relay.connected and _relay.devices_state.size() > 0:
		var d := _relay.devices_state[0]
		var axes: PackedStringArray = []
		for a in d.axes.size():
			axes.append("%+.2f" % d.axes[a])
		_status.text += "\naxes " + " ".join(axes)


func _on_session_begun() -> void:
	var rates: Array = _xr.get_available_display_refresh_rates()
	print("xr: refresh rates %s" % [rates])
	if rates.has(target_refresh_rate):
		_xr.display_refresh_rate = target_refresh_rate
	Engine.physics_ticks_per_second = ProjectSettings.get_setting(
		"physics/common/physics_ticks_per_second")


func recenter() -> void:
	XRServer.center_on_hmd(XRServer.RESET_BUT_KEEP_TILT, true)
