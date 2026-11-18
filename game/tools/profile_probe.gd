extends SceneTree
## Headless: the road surface's height every metre along a straight line (ray casts on the
## loaded collision), and its sharpest bend as a vertical radius, to check dips and crests
## (bridge underpasses) without driving them.
##   godot --headless --path game -s tools/profile_probe.gd -- --city bend --from 540,217 --to 720,217


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _xz(t: String) -> Vector3:
	var p := t.split(",")
	return Vector3(float(p[0]), 0.0, float(p[1]))


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get("_world")
	var car: CarController = world.get_node("Car")
	world.get("_traffic").set_density(0)
	var a := _xz(_arg("--from", "0,0"))
	var b := _xz(_arg("--to", "10,0"))
	car.reset_to(Transform3D(Basis.IDENTITY, (a + b) * 0.5 + Vector3.UP * 200.0))
	car.freeze = true
	for i in 30:
		await process_frame
	while not tw.ground_ready((a + b) * 0.5):
		await process_frame
	for i in 240:
		await physics_frame  # every layer's collision in
	var space := car.get_world_3d().direct_space_state
	var n := int(a.distance_to(b))
	var ys := PackedFloat32Array()
	var top := 300.0  # first cast from high up, then from just above the last height (under bridges)
	for i in n + 1:
		var p := a.lerp(b, float(i) / n)
		var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * top, p + Vector3.DOWN * 300.0)
		q.exclude = [car.get_rid()]
		var hit := space.intersect_ray(q)
		ys.append(hit["position"].y if not hit.is_empty() else NAN)
		if not hit.is_empty():
			top = hit["position"].y + 2.0
	var worst := 0.0
	var at := 0
	for i in range(1, n):
		var c := absf(ys[i + 1] - 2.0 * ys[i] + ys[i - 1])
		if c > worst:
			worst = c
			at = i
	var low := INF
	for y in ys:
		low = minf(low, y)
	if _arg("--dump", "") != "":
		var line := ""
		for i in range(maxi(0, at - 8), mini(n + 1, at + 9)):
			line += "%d:%.2f " % [i, ys[i]]
		print("around the sharpest bend: " + line)
	print("profile %d m: lowest %.2f m, sharpest bend %.1f%% grade change per metre (radius %.0f m) at %d m" % [
		n, low, worst * 100.0, 1.0 / maxf(worst, 1e-6), at])
	quit(0)
