extends SceneTree
## Headless physics check: the car accelerates under scripted throttle, then brakes to a stop.
##   godot --headless --path game -s tests/drive_test.gd

var _fails := 0
var _world: Node3D
var _car: CarController


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		printerr("FAIL: " + msg)


func _initialize() -> void:
	_world = (load("res://scenes/drive_flat.tscn") as PackedScene).instantiate()
	root.add_child(_world)
	await process_frame
	_car = _world.get_node("Car")
	_car.input.scripted = true
	_car.input.gear = 1
	_car.input.throttle = 1.0
	var start := _car.global_position
	for i in 270:  # 3 s at 90 Hz
		await physics_frame
	var moved := start.distance_to(_car.global_position)
	print("after 3 s full throttle: %.1f m, %.1f mph, gear %s, %.0f rpm, engaged %.2f" % [
		moved, _car.speed_mph(), _car.gear_label(), _car.drivetrain.rpm, _car.drivetrain.engaged])
	_check(moved > 15.0, "car should move more than 15 m")
	_check(_car.speed_mps > 5.0, "car should be going forward faster than 5 m/s")
	_check(_car.global_position.y > -1.0 and _car.global_position.y < 2.0, "car stays on the plane")
	_check(_car.drivetrain.gear >= 2, "automatic should have upshifted")
	_car.input.throttle = 0.0
	_car.input.brake = 1.0
	for i in 360:
		await physics_frame
	print("after 4 s braking: %.1f mph" % _car.speed_mph())
	_check(_car.speed_mph() < 1.0, "car should stop under full brake")
	# Steering: hold the wheel left for 3 s with throttle and expect a left turn (yaw +).
	_car.input.brake = 0.0
	_car.input.throttle = 0.6
	_car.input.steering = -0.5
	var yaw0 := _car.global_transform.basis.get_euler().y
	for i in 270:
		await physics_frame
	var yaw1 := _car.global_transform.basis.get_euler().y
	print("steering -0.5 for 3 s: yaw changed %.2f rad, wheel angle %.0f°" % [
		wrapf(yaw1 - yaw0, -PI, PI), _car.wheel_angle_deg])
	_check(wrapf(yaw1 - yaw0, -PI, PI) > 0.3, "left steering should yaw left (positive)")
	# Reverse.
	_car.input.steering = 0.0
	_car.input.throttle = 0.0
	_car.input.brake = 1.0
	for i in 270:
		await physics_frame
	_car.input.brake = 0.0
	_car.input.gear = -1
	_car.input.throttle = 0.8
	for i in 270:
		await physics_frame
	print("reverse 3 s: %.1f mph, speed_mps %.1f" % [_car.speed_mph(), _car.speed_mps])
	_check(_car.speed_mps < -1.0, "reverse should move backward")
	# Dead-man: not scripted, no sources live → brakes.
	_car.input.scripted = false
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)
