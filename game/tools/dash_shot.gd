extends SceneTree
## Dev tool, needs a window (not --headless): opens a city drive in the flat VR preview,
## waits for the ground, shows a long praise toast and saves the dash panel and the main
## view as PNGs. `godot --path game -s tools/dash_shot.gd -- --city bend --out /dir`.


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	XrRig.force_preview = true
	Session.city = _arg("--city", "bend")
	var out := _arg("--out", "/tmp")
	var scene: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame
	var rig: XrRig = scene.get_node("XrRig")
	var hud: CanvasLayer = scene.get("_hud")
	for i in 240:
		await process_frame
	hud.call("toast", "WELL DONE: FULL STOP AT THE STOP SIGN ON NORTHWEST FRANKLIN AVENUE", true)
	for i in 6:
		await process_frame
	var dash: Image = rig.dash_viewport.get_texture().get_image()
	dash.save_png(out + "/dash.png")
	var main: Image = root.get_viewport().get_texture().get_image()
	main.save_png(out + "/main.png")
	print("saved %s/dash.png (%dx%d) and main.png" % [out, dash.get_width(), dash.get_height()])
	print("cross: " + str(hud.get("cross_text")).replace("\n", " | "))
	quit(0)
