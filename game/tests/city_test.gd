extends SceneTree
## Headless: spawn on the default street of a generated city, drive, stay on the road surface,
## and snap back to the nearest road on reset.
##   godot --headless --path game -s tests/city_test.gd -- --city bend --vehicle sedan [--street "Summit Drive"]
## (after `uv run pipeline --city <id> build`). Defaults: bend, sedan, the city's default street.

var _fails := 0


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		printerr("FAIL: " + msg)


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/%s.tres" % _arg("--vehicle", "sedan"))
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get_node("TileWorld")
	var car: CarController = world.get_node("Car")
	_check(tw.has_map(), "tiles.json loaded for %s" % Session.city)
	print("city: %s, vehicle: %s" % [tw.city_name(), car.spec.display_name])
	var want: String = tw.meta.get("city", {}).get("default_spawn_street", "")
	var idx := tw.default_spawn()
	print("spawn %d: %s" % [idx, tw.spawns()[idx] if not tw.spawns().is_empty() else "none"])
	_check((tw.spawns()[idx]["name"] as String).containsn(want), "spawn on the default street")
	_check(car.get_node("CockpitEye/CockpitCamera").current, "first-person camera is the default")
	var street := _arg("--street", "")
	if street != "":
		idx = tw.find_spawn(street)
		print("spawn %d: %s" % [idx, tw.spawns()[idx]])
		_check((tw.spawns()[idx]["name"] as String).containsn(street), "spawn on --street")
		car.reset_to(tw.spawn_transform(idx))
	for i in 90:
		await physics_frame  # tiles stream in, car unfreezes after 0.5 s
	var start := car.global_position
	print("car at %s, loaded tiles: %d" % [start, tw._loaded.size()])
	_check(tw._loaded.size() >= 9, "nearby tiles loaded")
	var signs: SpeedSigns = world._signs
	print("signs: %d limit, %d stop, %d yield" % [signs.count("limit"), signs.count("stop"), signs.count("yield")])
	_check(signs.count("stop") > 0 or tw.meta.get("graph", {}).get("controls", []).is_empty(), "stop signs planned from the graph's stop nodes")
	car.input.scripted = true
	car.input.gear = 1
	car.input.throttle = 0.7
	for i in 270:
		await physics_frame
	var moved := start.distance_to(car.global_position)
	print("after 3 s: moved %.1f m, %.1f mph, y %.2f (start y %.2f)" % [moved, car.speed_mph(), car.global_position.y, start.y])
	_check(moved > 5.0, "car drove on the tiles")
	var road := tw.nearest_edge(car.global_position)
	var road_y: float = (road["point"] as Vector3).y if not road.is_empty() else start.y
	print("road under car y %.2f, car y %.2f" % [road_y, car.global_position.y])
	_check(absf(car.global_position.y - road_y) < 2.0, "car stayed on the road surface, did not fall through")
	var contact := 0
	for w in [car.get_node("WheelFL"), car.get_node("WheelFR"), car.get_node("WheelRL"), car.get_node("WheelRR")]:
		if (w as VehicleWheel3D).is_in_contact():
			contact += 1
	_check(contact == 4, "all four wheels on the ground (%d)" % contact)
	# Reset to nearest road from an offset position.
	car.input.throttle = 0.0
	car.input.brake = 1.0
	for i in 90:
		await physics_frame
	var off := car.global_position + Vector3(20, 0, 20)
	var t := tw.nearest_road_transform(off)
	print("nearest road to offset point: %s (%.1f m away)" % [t.origin, off.distance_to(t.origin)])
	_check(off.distance_to(t.origin) < 40.0, "nearest road found near the offset point")
	car.reset_to(t)
	for i in 90:
		await physics_frame
	_check(car.global_position.distance_to(t.origin) < 2.0, "car sits at the reset point")
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)
