extends SceneTree
## Headless: drive a street of a generated city at a steady speed and measure the ride the
## way DriveTelemetry does (vertical acceleration of the body with every wheel down), so a
## bumpy road can be checked after a pipeline change without the headset.
##   godot --headless --path game -s tools/ride_bench.gd -- --city bend --street "Pilot Butte Road" [--mph 25] [--vehicle sedan] [--near x,z]
## The car follows the street's graph line, a few metres right of centre, with a simple
## look-ahead steer; jolts are counted over TelemetryConfig.jolt_mps2.


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/%s.tres" % _arg("--vehicle", "sedan"))
	var street := _arg("--street", "Pilot Butte Road")
	var mph := float(_arg("--mph", "25"))
	var tcfg: TelemetryConfig = load("res://resources/telemetry.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get("_world")
	var car: CarController = world.get_node("Car")
	world.get("_traffic").set_density(0)
	# The street's lines, longest first, joined end to end where they meet.
	var lines: Array = []
	for e: Dictionary in tw.meta["graph"]["edges"]:
		if str(e.get("name", "")) == street and not bool(e.get("bridge", false)):
			var pts := PackedVector3Array()
			for p: Array in e["points"]:
				pts.append(Vector3(p[0], p[1], p[2]))
			lines.append({"pts": pts, "edge": e})
	if lines.is_empty():
		printerr("no street named %s" % street)
		quit(1)
		return
	lines.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["pts"].size() > b["pts"].size())
	# --near x,z: only the stretch of the street that passes within 150 m of a spot.
	var near := _arg("--near", "")
	if near != "":
		var c := Vector3(float(near.split(",")[0]), 0.0, float(near.split(",")[1]))
		lines = lines.filter(func(l: Dictionary) -> bool:
			for p: Vector3 in l["pts"]:
				if Vector2(p.x - c.x, p.z - c.z).length() < 150.0:
					return true
			return false)
	var total := {"jolts": 0, "sq": 0.0, "n": 0, "max": 0.0, "max_at": Vector3.ZERO, "m": 0.0, "off": 0}
	for line: Dictionary in lines.slice(0, 3):
		var pts: PackedVector3Array = line["pts"]
		if pts.size() < 2:
			continue
		var fwd := (pts[1] - pts[0])
		fwd.y = 0.0
		car.reset_to(tw.lane_transform(tw.nearest_edge_toward(pts[0], pts[0] + fwd), fwd))
		for i in 30:
			await physics_frame
		while not tw.ground_ready(car.global_position):
			await process_frame
		car.input.scripted = true
		car.input.gear = 1
		var target := 1
		var prev_vy := car.linear_velocity.y
		var stuck := 0.0
		var dt := 1.0 / float(Engine.physics_ticks_per_second)
		var guard := 0
		while target < pts.size() and guard < 90 * 300:
			guard += 1
			await physics_frame
			var p := car.global_position
			# Next point at least 8 m ahead.
			while target < pts.size() - 1 and Vector2(pts[target].x - p.x, pts[target].z - p.z).length() < 8.0:
				target += 1
			var to := pts[target] - p
			to.y = 0.0
			if target == pts.size() - 1 and to.length() < 6.0:
				break
			var dir := -car.global_transform.basis.z
			dir.y = 0.0
			# Aim a little right of the line (the kerb lane), as a driver would.
			var right := to.normalized().cross(Vector3.UP) * tw.side_sign()
			var aim := to + right * tw.lane_offset(line["edge"])
			var ang := dir.signed_angle_to(aim, Vector3.UP)  # + is left
			car.input.steering = clampf(-ang * 2.2, -1.0, 1.0)
			var err := mph - car.speed_mph()
			car.input.throttle = clampf(err * 0.15, 0.0, 1.0)
			car.input.brake = clampf(-err * 0.2, 0.0, 1.0)
			var vy := car.linear_velocity.y
			var a := (vy - prev_vy) / dt
			prev_vy = vy
			total["m"] += car.speed_mps * dt
			stuck = stuck + dt if car.speed_mps < 0.5 else 0.0
			if stuck > 5.0:
				print("  stuck at %s" % str(p.round()))
				break
			var hit := tw.nearest_edge(p)
			if hit.is_empty() or float(hit["distance"]) > float(hit["edge"]["width_m"]) * 0.5 + 1.0:
				total["off"] += 1
			if car.speed_mps < tcfg.ride_min_speed_mps:
				continue
			var down := true
			for c in car.get_children():
				if c is VehicleWheel3D and not (c as VehicleWheel3D).is_in_contact():
					down = false
			if not down:
				continue
			total["sq"] += a * a
			total["n"] += 1
			if absf(a) > total["max"]:
				total["max"] = absf(a)
				total["max_at"] = p
			if absf(a) >= tcfg.jolt_mps2:
				total["jolts"] += 1
		car.input.throttle = 0.0
		car.input.brake = 1.0
	var rms := sqrt(total["sq"] / maxf(total["n"], 1))
	print("ride %s at %.0f mph: %.0f m driven, %d ticks over %.0f m/s^2, rms %.2f, worst %.1f m/s^2 at %s, %d ticks off the road" % [
		street, mph, total["m"], total["jolts"], tcfg.jolt_mps2, rms, total["max"], str(total["max_at"].round()), total["off"]])
	quit(0)
