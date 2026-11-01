extends SceneTree
## Headless: spawn on Wall St in the generated Bend tiles, drive, stay on the road surface,
## and snap back to the nearest road on reset.
##   godot --headless --path game -s tests/bend_test.gd   (after `uv run pipeline build`)

var _fails := 0


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		printerr("FAIL: " + msg)


func _initialize() -> void:
	var world: Node3D = (load("res://scenes/drive_bend.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get_node("TileWorld")
	var car: CarController = world.get_node("Car")
	_check(tw.has_map(), "tiles.json loaded")
	var idx := tw.find_spawn("Wall")
	print("spawn %d: %s" % [idx, tw.spawns()[idx] if not tw.spawns().is_empty() else "none"])
	_check((tw.spawns()[idx]["name"] as String).containsn("Wall"), "spawn on Wall St")
	for i in 90:
		await physics_frame  # tiles stream in, car unfreezes after 0.5 s
	var start := car.global_position
	print("car at %s, loaded tiles: %d" % [start, tw._loaded.size()])
	_check(tw._loaded.size() >= 9, "nearby tiles loaded")
	car.input.scripted = true
	car.input.gear = 1
	car.input.throttle = 0.7
	for i in 270:
		await physics_frame
	var moved := start.distance_to(car.global_position)
	print("after 3 s: moved %.1f m, %.1f mph, y %.2f (start y %.2f)" % [moved, car.speed_mph(), car.global_position.y, start.y])
	_check(moved > 5.0, "car drove on the tiles")
	_check(absf(car.global_position.y - start.y) < 3.0, "car stayed on the flat road surface, did not fall through")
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
