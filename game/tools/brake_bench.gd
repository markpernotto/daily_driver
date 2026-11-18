extends SceneTree
## Headless: stopping distance from a speed at full and half brake pedal for every
## vehicle, on the flat test ground, so brake tuning can be checked against real numbers
## (a car on dry pavement stops from 60 mph in about 40 to 45 m at 0.8 to 0.9 g).
##   godot --headless --path game -s tools/brake_bench.gd [-- --mph 60]


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	var mph := float(_arg("--mph", "60"))
	for f in DirAccess.get_files_at("res://resources/vehicles"):
		if not f.ends_with(".tres"):
			continue
		for pedal in [1.0, 0.5]:
			Session.set_vehicle("res://resources/vehicles/" + f)
			var world: Node3D = (load("res://scenes/drive_flat.tscn") as PackedScene).instantiate()
			root.add_child(world)
			await process_frame
			var car: CarController = world.get_node("Car")
			for i in 120:
				await physics_frame
			car.input.scripted = true
			car.input.gear = 1
			car.input.throttle = 1.0
			var guard := 0
			while car.speed_mph() < mph and guard < 90 * 60:
				guard += 1
				await physics_frame
			var v0 := car.speed_mps
			car.input.throttle = 0.0
			car.input.brake = pedal
			var start := car.global_position
			var t := 0.0
			while car.speed_mps > 0.3 and t < 30.0:
				await physics_frame
				t += 1.0 / Engine.physics_ticks_per_second
			var d := start.distance_to(car.global_position)
			print("%-14s %3.0f%% pedal from %.0f mph: %5.1f m (%3.0f ft) in %4.1f s, average %.2f g" % [
				car.spec.display_name, pedal * 100.0, v0 * 2.237, d, d * 3.281, t, v0 / maxf(t, 0.01) / 9.81])
			world.queue_free()
			await process_frame
	quit(0)
