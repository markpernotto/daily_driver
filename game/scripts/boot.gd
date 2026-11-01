extends Node
## Phase 0 entry point. Loads the OpenXR smoke scene when a runtime is up (always on the
## Quest), otherwise the flat-screen input debug scene. Override with --xr or --debug-input.

const XR_SCENE := "res://scenes/xr_smoke.tscn"
const DEBUG_SCENE := "res://scenes/input_debug.tscn"


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var xr: XRInterface = XRServer.find_interface("OpenXR")
	var xr_ready: bool = xr != null and xr.is_initialized()
	var want_xr: bool = xr_ready or args.has("--xr")
	if args.has("--debug-input"):
		want_xr = false
	var scene: String = XR_SCENE if want_xr else DEBUG_SCENE
	print("boot: openxr initialized=%s → %s" % [xr_ready, scene])
	get_tree().change_scene_to_file.call_deferred(scene)
