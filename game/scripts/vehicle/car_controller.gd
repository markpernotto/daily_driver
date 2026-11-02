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
var _steering_wheel: MeshInstance3D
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
	# The main box stops one hood-drop below the body top; the hood wedge and a rear deck
	# (built in _build_trim) make up the difference, so the nose sits lower than the cowl.
	var hood_drop := minf(spec.hood_drop_m, spec.body_top_m - spec.ground_clearance_m - 0.1)
	var body_h := spec.body_top_m - hood_drop - spec.ground_clearance_m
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
	_build_trim(mat)


## The bits that make the view from the seat read as a car: a hood that slopes down to the
## nose, fenders, side mirrors, a dash, A-pillars and a steering wheel that turns.
func _build_trim(body_mat: StandardMaterial3D) -> void:
	var old := get_node_or_null("Trim")
	if old:
		old.free()
	var trim := Node3D.new()
	trim.name = "Trim"
	add_child(trim)
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.12, 0.12, 0.13)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.5, 0.65, 0.8, 0.35)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var w := spec.width_m
	var nose_z := -spec.length_m * 0.5
	var cabin_front_z := spec.cabin_center_z_m - spec.cabin_length_m * 0.5
	var hood_len := maxf(cabin_front_z - nose_z, 0.3)
	var hood_drop := minf(spec.hood_drop_m, spec.body_top_m - spec.ground_clearance_m - 0.1)
	# Hood: a wedge from the cabin base down to the nose, replacing the flat top at the front.
	var hood := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(w * 0.96, hood_drop, hood_len)
	prism.left_to_right = 0.0  # apex at the cowl (after the +90° yaw, local -X is +Z)
	hood.mesh = prism
	hood.material_override = body_mat
	hood.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	hood.position = Vector3(0.0, spec.local_y(spec.body_top_m - hood_drop * 0.5), nose_z + hood_len * 0.5)
	trim.add_child(hood)
	# Rear deck: fills the step between the lowered main box and the cabin base.
	var deck := MeshInstance3D.new()
	var deck_box := BoxMesh.new()
	var deck_len := spec.length_m * 0.5 - cabin_front_z
	deck_box.size = Vector3(w, hood_drop, deck_len)
	deck.mesh = deck_box
	deck.material_override = body_mat
	deck.position = Vector3(0.0, spec.local_y(spec.body_top_m - hood_drop * 0.5), cabin_front_z + deck_len * 0.5)
	trim.add_child(deck)
	# Fenders: slightly raised strips along the hood edges.
	for side in [-1.0, 1.0]:
		var fender := MeshInstance3D.new()
		var fb := BoxMesh.new()
		fb.size = Vector3(w * 0.1, hood_drop * 0.5, hood_len * 0.9)
		fender.mesh = fb
		fender.material_override = body_mat
		fender.position = Vector3(side * w * 0.45, spec.local_y(spec.body_top_m - hood_drop * 0.25), nose_z + hood_len * 0.5)
		trim.add_child(fender)
		# Mirrors on the A-pillar line.
		var mirror := MeshInstance3D.new()
		var mb := BoxMesh.new()
		mb.size = Vector3(0.22, 0.14, 0.1)
		mirror.mesh = mb
		mirror.material_override = dark
		mirror.position = Vector3(side * (w * 0.5 + 0.12), spec.local_y(spec.body_top_m + 0.18), cabin_front_z + 0.15)
		trim.add_child(mirror)
		# A-pillars: thin posts from the hood line to the roof at the windshield edges.
		var pillar := MeshInstance3D.new()
		var pb := BoxMesh.new()
		var pillar_h := spec.roof_m - spec.body_top_m
		pb.size = Vector3(0.08, pillar_h, 0.08)
		pillar.mesh = pb
		pillar.material_override = dark
		pillar.position = Vector3(side * w * 0.43, spec.local_y(spec.body_top_m + pillar_h * 0.5), cabin_front_z + 0.05)
		pillar.rotation_degrees = Vector3(-25.0, 0.0, 0.0)
		trim.add_child(pillar)
	# Dash: a dark shelf under the windshield.
	var dash := MeshInstance3D.new()
	var db := BoxMesh.new()
	db.size = Vector3(w * 0.86, 0.12, 0.5)
	dash.mesh = db
	dash.material_override = dark
	dash.position = Vector3(0.0, spec.local_y(spec.body_top_m + 0.06), cabin_front_z + 0.3)
	trim.add_child(dash)
	# Windshield: a tinted pane leaning back from the dash to the roof.
	var shield := MeshInstance3D.new()
	var sb := BoxMesh.new()
	var shield_h := (spec.roof_m - spec.body_top_m) * 1.05
	sb.size = Vector3(w * 0.86, shield_h, 0.02)
	shield.mesh = sb
	shield.material_override = glass
	shield.position = Vector3(0.0, spec.local_y(spec.body_top_m + shield_h * 0.45), cabin_front_z + 0.12)
	shield.rotation_degrees = Vector3(-25.0, 0.0, 0.0)
	trim.add_child(shield)
	# Steering wheel in front of the driver, tilted, turns with the real wheel.
	var wheel := MeshInstance3D.new()
	wheel.name = "SteeringWheel"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.16
	torus.outer_radius = 0.19
	wheel.mesh = torus
	wheel.material_override = dark
	wheel.position = Vector3(spec.eye_lateral_m, spec.local_y(spec.eye_height_m - 0.32), spec.eye_forward_m - 0.45)
	wheel.rotation_degrees = Vector3(65.0, 0.0, 0.0)
	trim.add_child(wheel)
	_steering_wheel = wheel


func _physics_process(delta: float) -> void:
	speed_mps = linear_velocity.dot(-global_transform.basis.z)
	var dead := not input.wheel_connected and not input.using_keyboard
	# Steering: physical wheel angle through the steering ratio, clamped to max lock.
	wheel_angle_deg = input.steering * input.profile.steering_range_deg * 0.5
	var steer_deg := clampf(wheel_angle_deg / spec.steering_ratio, -spec.max_steer_deg, spec.max_steer_deg)
	steering = deg_to_rad(-steer_deg)  # Godot: positive steering turns left
	if _steering_wheel:
		_steering_wheel.rotation_degrees = Vector3(65.0, 0.0, -wheel_angle_deg)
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
