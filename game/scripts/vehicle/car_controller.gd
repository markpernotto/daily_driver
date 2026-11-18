class_name CarController
extends VehicleBody3D
## The player's vehicle. Reads DriverInput, runs the Drivetrain, applies steering, drive and
## brakes to the VehicleWheel3D nodes. Dead-man: when the wheel is disconnected, brake to a stop.
## Geometry (wheel positions, body boxes, driver eye) is built from the CarSpec at _ready so
## one scene serves every vehicle class; Session.vehicle overrides the scene's spec when set.

signal reset_requested

@export var spec: CarSpec
@export var transmission_mode: Drivetrain.Mode = Drivetrain.Mode.AUTOMATIC

@onready var input: DriverInput = $DriverInput
@onready var _wheels: Array[VehicleWheel3D] = [$WheelFL, $WheelFR, $WheelRL, $WheelRR]

var drivetrain: Drivetrain
var speed_mps: float = 0.0
var _steering_wheel: Node3D  # the spinning part of the cockpit wheel
var wheel_angle_deg: float = 0.0  # physical wheel angle, for the cockpit wheel mesh
var _spawn: Transform3D


func _ready() -> void:
	Session.ensure()
	if Session.vehicle != null:
		spec = Session.vehicle
	if spec == null:
		spec = CarSpec.new()
	drivetrain = Drivetrain.new(spec)
	drivetrain.mode = transmission_mode
	mass = spec.mass_kg
	# Resistance comes from `_apply_resistance` (spec drag and rolling numbers). The default
	# linear damping (0.1 a second) acted like a wall of air at 70 mph on every vehicle.
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = spec.center_of_mass
	var corner_load := spec.mass_kg * 9.81 / 4.0
	for w in _wheels:
		w.wheel_radius = spec.wheel_radius_m
		w.wheel_friction_slip = spec.wheel_friction_slip
		w.suspension_stiffness = spec.suspension_stiffness
		w.suspension_travel = spec.suspension_travel
		w.wheel_rest_length = spec.suspension_rest_length
		w.damping_compression = spec.damping_compression
		w.damping_relaxation = spec.damping_relaxation
		w.wheel_roll_influence = spec.roll_influence
		w.suspension_max_force = corner_load * spec.suspension_force_margin
	_apply_geometry()
	_spawn = global_transform


## Place wheels, body boxes, collision and the driver eye from the spec. Heights in the spec
## are ground-referenced; the body origin is at hub height.
func _apply_geometry() -> void:
	var hx := spec.track_m * 0.5
	var hz := spec.wheelbase_m * 0.5
	$WheelFL.position = Vector3(-hx, 0.0, -hz)
	$WheelFR.position = Vector3(hx, 0.0, -hz)
	$WheelRL.position = Vector3(-hx, 0.0, hz)
	$WheelRR.position = Vector3(hx, 0.0, hz)
	for w in _wheels:
		# VehicleWheel3D caches its chassis attachment point on ENTER_TREE, so re-enter the
		# tree after moving it or the physics keeps the scene's original hub positions.
		remove_child(w)
		add_child(w)
		var mi: MeshInstance3D = w.get_node("Mesh")
		var m: CylinderMesh = mi.mesh
		m.top_radius = spec.wheel_radius_m
		m.bottom_radius = spec.wheel_radius_m
		m.height = spec.wheel_radius_m * 0.7
		mi.position = Vector3(0.0, spec.wheel_visual_lift_m(), 0.0)
	# Three sections along the length: hood (nose to cab front, built in _build_trim),
	# cab floor (under the cabin, up to hood_top), and the rear at body_top_m (a sedan's
	# trunk, a truck's bed). Body = the rear section.
	var cabin_rear_z := spec.cabin_center_z_m + spec.cabin_length_m * 0.5
	var body_len := maxf(spec.length_m * 0.5 - cabin_rear_z, 0.05)
	var body_h := spec.body_top_m - spec.ground_clearance_m
	var body_mid := spec.local_y(spec.ground_clearance_m + body_h * 0.5)
	var body: MeshInstance3D = $Body
	(body.mesh as BoxMesh).size = Vector3(spec.width_m, body_h, body_len)
	body.position = Vector3(0.0, body_mid, cabin_rear_z + body_len * 0.5)
	var cab_floor := spec.sill_height()
	var cabin_h := spec.roof_m - cab_floor
	var cabin: MeshInstance3D = $Cabin
	(cabin.mesh as BoxMesh).size = Vector3(spec.width_m * 0.88, cabin_h, spec.cabin_length_m)
	cabin.position = Vector3(0.0, spec.local_y(cab_floor + cabin_h * 0.5), spec.cabin_center_z_m)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = spec.body_color
	body.material_override = mat
	cabin.material_override = mat
	# One collision box over the whole body so the roof counts in rollovers.
	var shape: CollisionShape3D = $CollisionShape3D
	var total_h := spec.roof_m - spec.ground_clearance_m
	(shape.shape as BoxShape3D).size = Vector3(spec.width_m, total_h, spec.length_m)
	shape.position = Vector3(0.0, spec.local_y(spec.ground_clearance_m + total_h * 0.5), 0.0)
	$CockpitEye.position = Vector3(spec.eye_lateral_m, spec.local_y(spec.eye_height_m), spec.eye_forward_m)
	_build_trim(mat)


## Render layer for the wheel meshes; the driver's camera leaves it out (you cannot see
## your own wheels from the seat, and a steered one pokes out past the body box).
const WHEEL_LAYER := 3


func hide_wheels_from(camera: Camera3D) -> void:
	for w in [$WheelFL, $WheelFR, $WheelRL, $WheelRR]:
		(w.get_node("Mesh") as MeshInstance3D).layers = 1 << (WHEEL_LAYER - 1)
	camera.set_cull_mask_value(WHEEL_LAYER, false)


## From the seat you see one thing of the car: a hood that slopes down to the nose, one
## piece, full width, from the cab front to the nose at hood_top() (not the bed height).
func _build_trim(body_mat: StandardMaterial3D) -> void:
	var old := get_node_or_null("Trim")
	if old:
		old.free()
	var trim := Node3D.new()
	trim.name = "Trim"
	add_child(trim)
	var w := spec.width_m
	var nose_z := -spec.length_m * 0.5
	var cabin_front_z := spec.cabin_center_z_m - spec.cabin_length_m * 0.5
	var hood_len := maxf(cabin_front_z - nose_z, 0.2)
	var top := spec.hood_top()
	var hood_drop := clampf(spec.hood_drop_m, 0.05, top - spec.ground_clearance_m - 0.1)
	# Cab floor: the doors and sills under the cabin, up to the sill line (the hood line
	# unless the spec lowers it).
	var floor := MeshInstance3D.new()
	var flb := BoxMesh.new()
	var floor_h := spec.sill_height() - spec.ground_clearance_m
	flb.size = Vector3(w, floor_h, spec.cabin_length_m)
	floor.mesh = flb
	floor.material_override = body_mat
	floor.position = Vector3(0.0, spec.local_y(spec.ground_clearance_m + floor_h * 0.5), spec.cabin_center_z_m)
	trim.add_child(floor)
	# Front box under the wedge.
	var front := MeshInstance3D.new()
	var fb := BoxMesh.new()
	var front_h := top - hood_drop - spec.ground_clearance_m
	fb.size = Vector3(w, front_h, hood_len)
	front.mesh = fb
	front.material_override = body_mat
	front.position = Vector3(0.0, spec.local_y(spec.ground_clearance_m + front_h * 0.5), nose_z + hood_len * 0.5)
	trim.add_child(front)
	var hood := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(w, hood_drop, hood_len)
	prism.left_to_right = 0.0  # apex at the cab (after the +90° yaw, local -X is +Z)
	hood.mesh = prism
	hood.material_override = body_mat
	hood.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	hood.position = Vector3(0.0, spec.local_y(top - hood_drop * 0.5), nose_z + hood_len * 0.5)
	trim.add_child(hood)
	_build_cockpit()


## The steering wheel the driver sees: a rim, three spokes and a hub on a tilted column in
## front of the eye, spun by the real wheel's angle in _physics_process. Positions come from
## the CarSpec "Cockpit" group so a truck's wheel is bigger and flatter than a sedan's.
func _build_cockpit() -> void:
	var eye: Node3D = $CockpitEye
	var old := eye.get_node_or_null("SteeringWheel")
	if old:
		old.free()
	var pivot := Node3D.new()
	pivot.name = "SteeringWheel"
	pivot.position = Vector3(0.0, -spec.steering_wheel_below_eye_m, -spec.steering_wheel_reach_m)
	pivot.rotation_degrees = Vector3(spec.steering_wheel_tilt_deg, 0.0, 0.0)
	eye.add_child(pivot)
	var spin := Node3D.new()
	spin.name = "Spin"
	pivot.add_child(spin)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = spec.steering_wheel_color
	var r := spec.steering_wheel_radius_m
	var tube := 0.017
	var rim := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = r - tube
	torus.outer_radius = r + tube
	torus.rings = 36
	torus.ring_segments = 10
	rim.mesh = torus
	rim.material_override = mat
	rim.rotation_degrees = Vector3(90.0, 0.0, 0.0)  # torus axis along the column
	spin.add_child(rim)
	var hub := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = r * 0.25
	cyl.bottom_radius = r * 0.25
	cyl.height = 0.05
	cyl.radial_segments = 16
	hub.mesh = cyl
	hub.material_override = mat
	hub.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	spin.add_child(hub)
	# Spokes: a bar across (left and right at nine and three o'clock) and one down to six.
	var across := MeshInstance3D.new()
	var bar := BoxMesh.new()
	bar.size = Vector3(2.0 * r * 0.92, tube * 1.6, tube * 1.2)
	across.mesh = bar
	across.material_override = mat
	spin.add_child(across)
	var down := MeshInstance3D.new()
	var post := BoxMesh.new()
	post.size = Vector3(tube * 1.6, r * 0.92, tube * 1.2)
	down.mesh = post
	down.material_override = mat
	down.position = Vector3(0.0, -r * 0.46, 0.0)
	spin.add_child(down)
	_steering_wheel = spin


func _physics_process(delta: float) -> void:
	speed_mps = linear_velocity.dot(-global_transform.basis.z)
	_apply_resistance()
	var dead := not input.wheel_connected and not input.using_keyboard
	# Steering: physical wheel angle through the steering ratio, clamped to max lock.
	wheel_angle_deg = input.steering * input.profile.steering_range_deg * 0.5
	var steer_deg := clampf(wheel_angle_deg / spec.steering_ratio, -spec.max_steer_deg, spec.max_steer_deg)
	steering = deg_to_rad(-steer_deg)  # Godot: positive steering turns left
	if _steering_wheel:
		# Clockwise from the seat (steering right) is a negative turn about the column's +Z.
		_steering_wheel.rotation_degrees = Vector3(0.0, 0.0, -wheel_angle_deg)
	# Drivetrain.
	var driven := [$WheelRL, $WheelRR]
	var wheel_rpm := 0.0
	for w: VehicleWheel3D in driven:
		wheel_rpm += w.get_rpm()
	wheel_rpm /= driven.size()
	wheel_rpm = -wheel_rpm  # same +Z convention: make forward travel positive
	var torque := drivetrain.step(delta, 0.0 if dead else input.throttle, input.clutch, input.gear, wheel_rpm)
	# VehicleBody3D applies positive engine_force along the body's +Z; our nose is -Z.
	engine_force = -torque / spec.wheel_radius_m
	# Brakes with a mild curve; dead-man brakes hard.
	var pedal := 1.0 if dead else pow(input.brake, spec.brake_curve_power)
	brake = pedal * spec.brake_force
	if drivetrain.stalled and (input.gear == 0 or input.clutch > spec.clutch_engage_threshold):
		drivetrain.restart()
	if input.just_pressed("reset_car"):
		reset_requested.emit()
		if get_signal_connection_list("reset_requested").is_empty():
			reset_to(_spawn)


## Air drag on the whole velocity, rolling resistance along the body while a wheel touches
## the ground (faded in over the first 0.5 m/s so a parked car does not jitter).
func _apply_resistance() -> void:
	var v := linear_velocity
	var spd := v.length()
	if spd > 0.05:
		apply_central_force(-v * (0.5 * spec.air_density_kgm3 * spec.drag_area_m2 * spd))
	var grounded := false
	for w in _wheels:
		if w.is_in_contact():
			grounded = true
			break
	if grounded and absf(speed_mps) > 0.01:
		var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
		var roll := spec.rolling_resistance * spec.mass_kg * g * minf(absf(speed_mps) / 0.5, 1.0)
		apply_central_force(global_transform.basis.z * signf(speed_mps) * roll)


func reset_to(t: Transform3D) -> void:
	# Upright, keep yaw only, zero motion.
	var yaw := t.basis.get_euler().y
	# Drop in from just above the fully extended suspension so nothing starts compressed.
	global_transform = Transform3D(Basis(Vector3.UP, yaw),
		t.origin + Vector3.UP * (spec.suspension_rest_length + spec.wheel_radius_m + 0.1))
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	drivetrain.restart()


func speed_mph() -> float:
	return absf(speed_mps) * 2.23694


func gear_label() -> String:
	var g := drivetrain.gear
	return "R" if g < 0 else ("N" if g == 0 else str(g))
