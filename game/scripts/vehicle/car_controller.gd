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
	var body_h := spec.body_top_m - spec.ground_clearance_m
	var body_mid := spec.local_y(spec.ground_clearance_m + body_h * 0.5)
	var body: MeshInstance3D = $Body
	(body.mesh as BoxMesh).size = Vector3(spec.width_m, body_h, spec.length_m)
	body.position = Vector3(0.0, body_mid, 0.0)
	var cabin_h := spec.roof_m - spec.body_top_m
	var cabin: MeshInstance3D = $Cabin
	(cabin.mesh as BoxMesh).size = Vector3(spec.width_m * 0.88, cabin_h, spec.cabin_length_m)
	cabin.position = Vector3(0.0, spec.local_y(spec.body_top_m + cabin_h * 0.5), spec.cabin_center_z_m)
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


func _physics_process(delta: float) -> void:
	speed_mps = linear_velocity.dot(-global_transform.basis.z)
	var dead := not input.wheel_connected and not input.using_keyboard
	# Steering: physical wheel angle through the steering ratio, clamped to max lock.
	wheel_angle_deg = input.steering * input.profile.steering_range_deg * 0.5
	var steer_deg := clampf(wheel_angle_deg / spec.steering_ratio, -spec.max_steer_deg, spec.max_steer_deg)
	steering = deg_to_rad(-steer_deg)  # Godot: positive steering turns left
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
