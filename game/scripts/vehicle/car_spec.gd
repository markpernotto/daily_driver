class_name CarSpec
extends Resource
## Every tunable number for one vehicle. Instances live in res://resources/vehicles/*.tres.
## Units: kg, m, N, N·m, RPM, degrees here (converted to radians in code).
## Heights are measured from the ground with the vehicle at rest; CarController converts them
## to body-local offsets (the body origin sits at wheel-hub height).

@export_group("Identity")
@export var display_name: String = "Sedan"
## Short class tag for lessons and logs: car, suv, van, truck.
@export var vehicle_class: String = "car"

@export_group("Body")
@export var mass_kg: float = 1400.0
## Relative to the body origin (hub height). Raise it for tall vehicles.
@export var center_of_mass: Vector3 = Vector3(0.0, 0.05, 0.0)
@export var length_m: float = 4.5
@export var width_m: float = 1.85
@export var wheelbase_m: float = 2.7
@export var track_m: float = 1.6
## Lower body box (hood/bed/frame): from ground_clearance_m up to body_top_m.
@export var ground_clearance_m: float = 0.25
@export var body_top_m: float = 0.85
## Cabin box sits on the body from body_top_m up to roof_m, centered at cabin_center_z_m
## (negative = toward the nose) and cabin_length_m long.
@export var roof_m: float = 1.4
@export var cabin_center_z_m: float = 0.2
@export var cabin_length_m: float = 2.2
@export var body_color: Color = Color(0.2, 0.45, 0.8)

@export_group("Driver eye")
## Where the first-person camera (and later the XR origin) sits. Left-hand drive: negative x.
## Height of the hood where it meets the cab (the cab floor line). 0 means body_top_m.
## Trucks: the bed or trailer deck (body_top_m) is far above the hood.
@export var hood_top_m: float = 0.0
## How far the hood slopes down from the cab to the nose.
@export var hood_drop_m: float = 0.25


func hood_top() -> float:
	return hood_top_m if hood_top_m > 0.0 else body_top_m
@export var eye_height_m: float = 1.15
@export var eye_forward_m: float = -0.1
@export var eye_lateral_m: float = -0.37

@export_group("Steering")
@export var max_steer_deg: float = 32.0
@export var steering_ratio: float = 15.0

@export_group("Engine")
## (rpm, torque N·m) points, sorted by rpm. Linear interpolation between.
@export var torque_curve: PackedVector2Array = PackedVector2Array([
	Vector2(0, 60), Vector2(800, 110), Vector2(1500, 160), Vector2(3000, 200),
	Vector2(4500, 210), Vector2(5500, 190), Vector2(6500, 150), Vector2(7000, 0)])
@export var idle_rpm: float = 800.0
@export var redline_rpm: float = 6500.0
@export var stall_rpm: float = 400.0
@export var engine_inertia: float = 0.25  # kg·m², crank + flywheel
@export var engine_friction_nm_per_krpm: float = 12.0  # drag torque per 1000 rpm
@export var engine_brake_nm: float = 35.0

@export_group("Drivetrain")
@export var gear_ratios: PackedFloat32Array = PackedFloat32Array([3.6, 2.1, 1.4, 1.0, 0.82, 0.68])
@export var reverse_ratio: float = 3.5
@export var final_drive: float = 3.7
@export var drivetrain_efficiency: float = 0.9
@export var wheel_radius_m: float = 0.32
@export var clutch_engage_threshold: float = 0.3  # pedal fraction below which clutch is locked
@export var clutch_slip_band: float = 0.4         # pedal fraction over which it slips
## Torque converter: how fast engine rpm is pulled toward wheel speed, per second at full
## coupling. Lower revs higher at stall (looser converter).
@export var converter_coupling_per_s: float = 6.0
## Torque converter stall speed: engine rpm above wheel-matched rpm at full throttle, stalled.
@export var converter_stall_rpm: float = 2200.0
## Fraction of idle torque an automatic passes with the throttle closed (creep). 0 disables.
@export var converter_creep: float = 0.12

@export_group("Automatic")
@export var shift_up_rpm: float = 5200.0
@export var shift_down_rpm: float = 1800.0
@export var shift_time_s: float = 0.35
## Automatic mode launches in this gear and never drops below it (trucks skip their crawler
## gears, which exist for the manual modes).
@export var auto_start_gear: int = 1

@export_group("Brakes")
@export var brake_force: float = 60.0        # VehicleBody3D brake units at full pedal
@export var brake_curve_power: float = 1.3   # >1 softens the first part of the travel
@export var handbrake_force: float = 40.0

@export_group("Wheels")
@export var wheel_friction_slip: float = 2.2
@export var suspension_stiffness: float = 45.0
@export var suspension_travel: float = 0.18
@export var suspension_rest_length: float = 0.15
@export var damping_compression: float = 0.9
@export var damping_relaxation: float = 1.6
@export var roll_influence: float = 0.12
## Per-wheel suspension force cap as a multiple of the static corner load (mass·g/4).
@export var suspension_force_margin: float = 3.0


## Suspension length once settled under the vehicle's own weight. Godot multiplies the
## spring force by chassis mass, so the sag is g / (4 · stiffness) whatever the mass.
func settled_suspension_length_m() -> float:
	var g: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
	return suspension_rest_length - g / (4.0 * maxf(suspension_stiffness, 1.0))


## Height of the body origin (wheel hubs) above the ground, settled on its suspension.
## VehicleBody3D casts its wheel ray from one radius above the hub but scales the hit
## fraction by (rest + radius) instead of (rest + 2·radius), so the hub sits higher than
## rest + radius would suggest. Inverting that: hub = (L + r)(rest + 2r)/(rest + r) − r.
func hub_height_m() -> float:
	var r := wheel_radius_m
	var raylen := suspension_rest_length + r
	return (settled_suspension_length_m() + r) * (raylen + r) / raylen - r


## The same quirk sinks the drawn wheel into the road by this much at rest; the wheel mesh
## is lifted by it so tires sit on the surface.
func wheel_visual_lift_m() -> float:
	return wheel_radius_m + settled_suspension_length_m() - hub_height_m()


## Convert a ground-referenced height to the body frame.
func local_y(ground_height_m: float) -> float:
	return ground_height_m - hub_height_m()


func torque_at(rpm: float) -> float:
	if torque_curve.is_empty():
		return 0.0
	if rpm <= torque_curve[0].x:
		return torque_curve[0].y
	for i in range(1, torque_curve.size()):
		if rpm <= torque_curve[i].x:
			var a := torque_curve[i - 1]
			var b := torque_curve[i]
			return lerpf(a.y, b.y, (rpm - a.x) / maxf(b.x - a.x, 1.0))
	return torque_curve[-1].y


## Ratio for a gear index: -1 reverse (negative), 0 neutral (0), 1..n forward.
func ratio_for(gear: int) -> float:
	if gear == 0:
		return 0.0
	if gear < 0:
		return -reverse_ratio
	if gear > gear_ratios.size():
		return 0.0
	return gear_ratios[gear - 1]
