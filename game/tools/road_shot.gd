extends SceneTree
## Dev tool, needs a window (not --headless): pictures of the road at a spot, to check
## markings, roundabouts and scenery by eye. Saves <name>_eye.png (driver's view, traffic
## off) and <name>_top.png (looking down from `--height` metres).
##   godot --path game -s tools/road_shot.gd -- --city bend --at -197,823 [--toward -197,780]
##       [--street "Northwest Wall Street"] [--height 60] [--out /dir] [--name shot]
## `--street` picks the start of that street instead of `--at`.


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _xz(text: String) -> Vector3:
	var p := text.split(",")
	return Vector3(float(p[0]), 0.0, float(p[1]))


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var out := _arg("--out", "/tmp")
	var name := _arg("--name", "shot")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get("_world")
	var car: CarController = world.get_node("Car")
	world.get("_traffic").set_density(0)
	var at := _xz(_arg("--at", "0,0"))
	var toward := at + Vector3(0, 0, -10)
	var street := _arg("--street", "")
	if street != "":
		# The middle of the street's longest stretch, away from junctions.
		var best_len := 0.0
		for e: Dictionary in tw.meta["graph"]["edges"]:
			var pts: Array = e["points"]
			if str(e.get("name", "")) != street or pts.size() < 2:
				continue
			var cum := [0.0]
			for i in range(1, pts.size()):
				cum.append(cum[i - 1] + Vector2(pts[i][0] - pts[i - 1][0], pts[i][2] - pts[i - 1][2]).length())
			if cum[-1] <= best_len:
				continue
			best_len = cum[-1]
			var i := 0
			while i < pts.size() - 2 and cum[i + 1] < best_len * 0.5:
				i += 1
			at = Vector3(pts[i][0], 0.0, pts[i][2]).lerp(Vector3(pts[i + 1][0], 0.0, pts[i + 1][2]), 0.5)
			toward = Vector3(pts[i + 1][0], 0.0, pts[i + 1][2])
			if toward.distance_to(at) < 1.0:
				toward = at + (Vector3(pts[i + 1][0], 0.0, pts[i + 1][2]) - Vector3(pts[i][0], 0.0, pts[i][2])).normalized() * 10.0
	elif _arg("--toward", "") != "":
		toward = _xz(_arg("--toward", ""))
	car.reset_to(tw.lane_transform(tw.nearest_edge_toward(at, toward), toward - at))
	for i in 30:
		await process_frame
	while not tw.ground_ready(car.global_position):
		await process_frame
	car.reset_to(tw.lane_transform(tw.nearest_edge_toward(at, toward), toward - at))
	for i in 120:
		await process_frame
	var hud: Node = world.get("_hud")
	if hud is CanvasLayer:
		(hud as CanvasLayer).visible = false
	var cam := Camera3D.new()
	world.add_child(cam)
	var eye: Node3D = car.get_node_or_null("CockpitEye")
	var fwd := -car.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var from := eye.global_position if eye != null else car.global_position + Vector3.UP * 1.2
	# Driver's view without the car body in the way: from just above the roof.
	cam.global_position = from + Vector3.UP * 0.9 + fwd * 0.5
	cam.look_at(cam.global_position + fwd * 20.0 + Vector3.DOWN * 1.5)
	cam.fov = 75.0
	cam.make_current()
	for i in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s_eye.png" % [out, name])
	var h := float(_arg("--height", "60"))
	cam.global_position = car.global_position + Vector3.UP * h + fwd * h * 0.2
	cam.look_at(car.global_position + fwd * h * 0.25, fwd)
	for i in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("%s/%s_top.png" % [out, name])
	print("saved %s/%s_eye.png and _top.png at %s" % [out, name, str(car.global_position.round())])
	quit(0)
