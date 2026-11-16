extends SceneTree
## Headless Phase 4 check, flat preview (no runtime): the VR rig attaches to the flat drive
## scene, its camera sits at the driver eye and is the current one, recenter puts a tracked
## pose back at the eye facing along the car, the steering wheel mesh follows the real wheel,
## the HUD has moved onto the dash panel, and the sun's shadows are off.
##   godot --headless --path game -s tests/xr_test.gd [-- --city bend]
## With --city it also attaches to that city's drive scene.

var _fails := 0


func _check(ok: bool, what: String) -> void:
	if not ok:
		_fails += 1
		printerr("FAIL: " + what)


func _initialize() -> void:
	XrRig.force_preview = true
	var scene: Node3D = (load("res://scenes/drive_flat.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame
	var car: CarController = scene.get_node("Car")
	var rig: XrRig = scene.get_node_or_null("XrRig")
	_check(rig != null and rig.active, "rig attached to the flat scene")
	if rig == null or not rig.active:
		_finish()
		return
	_check(not rig.in_headset, "no runtime here: flat preview")
	for i in 5:
		await physics_frame
	var eye: Node3D = car.get_node("CockpitEye")
	_check(rig.camera.current, "the rig's camera is the current camera")
	_check(not (car.get_node("CockpitEye/CockpitCamera") as Camera3D).current, "the flat cockpit camera stepped aside")
	var off := rig.camera.global_position.distance_to(eye.global_position)
	print("camera %.3f m from the eye before recenter" % off)
	_check(off < 0.01, "camera starts at the driver eye")
	# A head pose 20 cm right, 10 cm up, turned 30 degrees left and tilted down: recenter
	# brings it back to the eye facing along the car, keeping the tilt.
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(-15.0))
	rig.camera.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(30.0)) * tilt, Vector3(0.2, 0.1, 0.05))
	rig.recenter()
	off = rig.camera.global_position.distance_to(eye.global_position)
	var fwd := -rig.camera.global_transform.basis.z
	var car_fwd := -car.global_transform.basis.z
	var yaw_err := rad_to_deg(atan2(fwd.x * car_fwd.z - fwd.z * car_fwd.x, fwd.x * car_fwd.x + fwd.z * car_fwd.z))
	print("after recenter: %.3f m from the eye, yaw error %.2f deg, pitch %.1f deg" % [off, yaw_err, rad_to_deg(asin(clampf(fwd.y, -1.0, 1.0)))])
	_check(off < 0.001, "recenter puts the head at the eye")
	_check(absf(yaw_err) < 0.1, "recenter faces the head along the car")
	_check(absf(rad_to_deg(asin(clampf(fwd.y, -1.0, 1.0))) + 15.0) < 0.5, "recenter keeps the head's tilt")
	# Steering wheel mesh follows the wheel.
	var spin: Node3D = eye.get_node_or_null("SteeringWheel/Spin")
	_check(spin != null, "steering wheel built under the eye")
	car.input.scripted = true
	car.input.steering = 0.5
	for i in 3:
		await physics_frame
	if spin != null:
		print("steering 0.5: wheel %.0f deg, mesh z %.0f deg" % [car.wheel_angle_deg, spin.rotation_degrees.z])
		_check(car.wheel_angle_deg > 100.0, "half lock on a 900 degree wheel is over 100 degrees")
		_check(is_equal_approx(spin.rotation_degrees.z, -car.wheel_angle_deg), "wheel mesh turns clockwise with a right steer")
	car.input.steering = 0.0
	# Dash: the HUD left the scene root for the rig's viewport, shown on a quad at the eye.
	_check(scene.get_node_or_null("HUD") == null, "HUD no longer under the scene root")
	_check(rig.dash_viewport.get_node_or_null("HUD") != null, "HUD lives in the dash viewport")
	_check(rig.dash != null and rig.dash.get_parent() == eye, "dash quad parented to the eye")
	var mat := rig.dash.material_override as StandardMaterial3D
	_check(mat != null and mat.albedo_texture is ViewportTexture, "dash shows the viewport texture")
	_check(rig.dash.position.z < 0.0 and rig.dash.position.y < 0.0, "dash is ahead of and below the eye")
	_check(not (scene.get_node("Sun") as DirectionalLight3D).shadow_enabled, "shadows off with the rig")
	# A city scene, when asked.
	var city := _arg("--city", "")
	if city != "":
		scene.queue_free()
		await process_frame
		Session.city = city
		var cs: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
		root.add_child(cs)
		for i in 60:
			await physics_frame
		var crig: XrRig = cs.get_node_or_null("XrRig")
		_check(crig != null and crig.active, "rig attached to the city scene")
		if crig != null and crig.active:
			_check(crig.dash_viewport.get_node_or_null("HUD") != null and crig.dash_viewport.get_node_or_null("PauseMenu") != null or crig.dash_viewport.get_child_count() >= 2, "HUD and pause menu on the dash")
			var ccar: CarController = cs.get_node("Car")
			_check(crig.camera.global_position.distance_to(ccar.get_node("CockpitEye").global_position) < 0.01, "city: camera at the eye")
	_finish()


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


func _finish() -> void:
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)
