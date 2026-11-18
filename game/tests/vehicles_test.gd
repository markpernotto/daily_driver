extends SceneTree
## Headless: every vehicle spec in res://resources/vehicles drives on the flat plane, stays
## upright through a hard turn, brakes to a stop, and its driver eye sits where the spec says.
##   godot --headless --path game -s tests/vehicles_test.gd

var _fails := 0


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		printerr("FAIL: " + msg)


func _initialize() -> void:
	Session.ensure()
	_check(Session.vehicle_paths.size() >= 5, "at least five vehicle specs listed")
	for path in Session.vehicle_paths:
		await _drive_one(path)
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)


func _drive_one(path: String) -> void:
	Session.set_vehicle(path)
	var world: Node3D = (load("res://scenes/drive_flat.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var car: CarController = world.get_node("Car")
	var spec := car.spec
	var tag := spec.display_name
	_check(spec.resource_path == path, "%s: Session vehicle applied" % tag)
	for i in 180:
		await physics_frame  # settle on the suspension
	# Eye height above the ground (the plane top is y = 0) matches the spec once settled.
	var eye_y: float = (car.get_node("CockpitEye") as Node3D).global_position.y
	var wheel: VehicleWheel3D = car.get_node("WheelFL")
	print("%s: eye %.2f m above ground (spec %.2f), hub %.2f (spec %.2f), contact %s, mass %.0f kg" % [
		tag, eye_y, spec.eye_height_m, car.global_position.y, spec.hub_height_m(),
		wheel.is_in_contact(), spec.mass_kg])
	_check(absf(eye_y - spec.eye_height_m) < 0.1, "%s: eye height within 10 cm of spec" % tag)
	_check(wheel.is_in_contact(), "%s: wheels touch the ground" % tag)
	# Full throttle 4 s.
	car.input.scripted = true
	car.input.gear = 1
	car.input.throttle = 1.0
	var start := car.global_position
	for i in 360:
		await physics_frame
	var moved := start.distance_to(car.global_position)
	print("%s: 4 s full throttle: %.1f m, %.1f mph, gear %s" % [tag, moved, car.speed_mph(), car.gear_label()])
	_check(moved > 8.0, "%s: moves more than 8 m in 4 s" % tag)
	_check(car.speed_mps > 3.0, "%s: going forward" % tag)
	# Slow to town speed, then a firm turn for 3 s: must not roll over.
	car.input.throttle = 0.0
	car.input.brake = 0.6
	for i in 540:
		if car.speed_mph() < 20.0:
			break
		await physics_frame
	print("%s: firm turn from %.0f mph" % [tag, car.speed_mph()])
	car.input.brake = 0.0
	car.input.throttle = 0.4
	car.input.steering = -0.6
	var yaw_prev := car.global_transform.basis.get_euler().y
	var turned := 0.0  # accumulated per frame so a turn past 180° does not wrap
	for i in 270:
		await physics_frame
		var yaw := car.global_transform.basis.get_euler().y
		turned += wrapf(yaw - yaw_prev, -PI, PI)
		yaw_prev = yaw
	var up := car.global_transform.basis.y.y
	print("%s: after firm turn up=%.2f, turned %.2f rad, %+.1f m/s" % [tag, up, turned, car.speed_mps])
	_check(up > 0.95, "%s: stays upright in a firm turn" % tag)
	_check(turned > 0.1, "%s: turns left" % tag)
	# Brake to a stop within 6 s.
	car.input.steering = 0.0
	car.input.throttle = 0.0
	car.input.brake = 1.0
	for i in 540:
		await physics_frame
	print("%s: after 6 s braking %.1f mph" % [tag, car.speed_mph()])
	_check(car.speed_mph() < 1.5, "%s: stops under full brake" % tag)
	car.input.scripted = false
	root.remove_child(world)
	world.free()
