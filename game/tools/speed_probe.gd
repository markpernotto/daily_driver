extends SceneTree
## Headless: how fast traffic drives against each street's limit.
##   godot --headless --path game -s tools/speed_probe.gd -- --city bend [--density 3] [--seconds 40]


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var traffic: TrafficManager = world.get("_traffic")
	var street := _arg("--street", "")
	if street != "":
		var tw: TileWorld = world.get("_world")
		for e: Dictionary in tw.meta["graph"]["edges"]:
			if str(e.get("name", "")) == street and e["points"].size() >= 2:
				var p0 := Vector3(e["points"][0][0], e["points"][0][1], e["points"][0][2])
				var p1 := Vector3(e["points"][1][0], e["points"][1][1], e["points"][1][2])
				var car: CarController = world.get_node("Car")
				car.reset_to(tw.lane_transform(tw.nearest_edge_toward(p0, p1), p1 - p0))
				break
		for i in 90:
			await physics_frame
	traffic.set_density(int(_arg("--density", "3")))
	for i in 90 * 5:
		await physics_frame
	var n := 0
	var over := 0
	var over_big := 0
	var ratio_sum := 0.0
	var worst := {}
	var whys := {}
	for i in int(float(_arg("--seconds", "40")) * 90):
		await physics_frame
		if i % 45 != 0:
			continue
		for c: TrafficCar in traffic.cars:
			if c.edge_index < 0 or c.speed < 1.0:
				continue
			var e: Dictionary = traffic._edges[c.edge_index]
			var lim := float(e.get("maxspeed_mps", 11.0))
			n += 1
			ratio_sum += c.speed / lim
			whys[c.why] = int(whys.get(c.why, 0)) + 1
			if c.speed > lim * 1.02:
				over += 1
				if c.speed > lim + 2.24:
					over_big += 1
				var key := "%s (%d mph)" % [str(e.get("name", e.get("highway", ""))), roundi(lim * 2.237)]
				worst[key] = maxf(float(worst.get(key, 0.0)), c.speed * 2.237)
	print("samples %d, mean speed/limit %.2f, over limit %d (%.0f%%), over by 5+ mph %d" % [n, ratio_sum / maxf(n, 1), over, 100.0 * over / maxf(n, 1), over_big])
	print("why capped: %s" % str(whys))
	for k in worst:
		print("  %s: up to %.0f mph" % [k, worst[k]])
	quit(0)
