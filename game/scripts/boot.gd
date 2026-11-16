extends Node
## Entry point. In a headset (OpenXR running, always on the Quest) it drives the selected
## city straight away; the Phase 0 smoke scene stays reachable with --xr-smoke or when no
## city tiles are in the build. On a flat screen it opens the menu. `--xr` on the Mac drives
## the city with the VR rig as a flat preview; --debug-input forces the menu.

const XR_SMOKE := "res://scenes/xr_smoke.tscn"
const DRIVE := "res://scenes/drive_city.tscn"
const MENU := "res://scenes/menu.tscn"


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var xr_ready := XrRig.runtime_ready()
	var want_xr: bool = xr_ready or args.has("--xr")
	if args.has("--debug-input"):
		want_xr = false
	var scene := MENU
	if want_xr:
		Session.ensure()
		scene = XR_SMOKE if args.has("--xr-smoke") or Session.city_ids.is_empty() else DRIVE
	print("boot: openxr initialized=%s → %s" % [xr_ready, scene])
	get_tree().change_scene_to_file.call_deferred(scene)
