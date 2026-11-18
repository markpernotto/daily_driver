extends SceneTree
## Headless: what the traffic costs per physics tick at each density, and that no car ends
## up inside the player. `godot --headless --path game -s tools/traffic_bench.gd -- --city bend
## [--seconds 20] [--think_hz 15]`. The Quest 3 is roughly five times slower than an Apple
## silicon Mac at this GDScript, so multiply.


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var seconds := float(_arg("--seconds", "20"))
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var traffic: TrafficManager = world.get("_traffic")
	var car: CarController = world.get_node("Car")
	traffic.config.think_hz = float(_arg("--think_hz", str(traffic.config.think_hz)))
	print("think every %d ticks (%.0f Hz)" % [traffic.think_every(), traffic.config.think_hz])
	var fails := 0
	for density in range(1, traffic.config.density_presets.size()):
		traffic.set_density(density)
		for i in 90 * 3:
			await physics_frame  # let the population fill
		traffic.busy_ms()
		var worst := 0.0
		var ticks := int(seconds * 90.0)
		var moving := 0
		var samples := 0
		for i in ticks:
			await physics_frame
			if i % 30 == 0:
				for c in traffic.cars:
					samples += 1
					if c.speed > 0.5:
						moving += 1
					if c.global_position.distance_to(car.global_position) < traffic.config.player_clear_m:
						worst = maxf(worst, 1.0)
		var ms := traffic.busy_ms()
		print("%-7s %2d cars: %.3f ms per tick (%.1f ms per second of game), %.0f%% of cars moving%s" % [
			traffic.preset_name, traffic.cars.size(), ms, ms * 90.0, 100.0 * moving / maxi(samples, 1),
			"  CAR INSIDE PLAYER" if worst > 0.0 else ""])
		if worst > 0.0:
			fails += 1
	print("PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(1 if fails > 0 else 0)
