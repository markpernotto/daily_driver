class_name TrafficConfig
extends Resource
## Traffic tunables (the other cars). Instance: res://resources/traffic.tres. Presets let the driver cycle
## from sparse and law-abiding to dense with a share of erratic drivers.

@export var enabled: bool = true
## How many cars near the player (T cycles): name and target count.
@export var density_presets: Array[Dictionary] = [
	{"name": "off", "cars": 0},
	{"name": "light", "cars": 10},
	{"name": "normal", "cars": 24},
	{"name": "heavy", "cars": 45},
]
@export var density_index: int = 2
## How they drive (Y cycles): name and share of erratic drivers.
@export var skill_presets: Array[Dictionary] = [
	{"name": "all careful", "erratic": 0.0},
	{"name": "a few erratic", "erratic": 0.15},
	{"name": "many erratic", "erratic": 0.4},
]
@export var skill_index: int = 0
## Cars are solid (H toggles): off lets you drive through them.
@export var solid: bool = true
## Cars react to anything inside this box ahead of them: the player cutting in, a car
## crossing, a stopped vehicle.
@export var obstacle_ahead_m: float = 18.0
@export var obstacle_half_width_m: float = 2.3
## A car that has not moved this long with no red light ahead is removed and respawned.
@export var stuck_despawn_s: float = 20.0

@export_group("Spawning")
@export var spawn_radius_m: float = 450.0
@export var despawn_radius_m: float = 650.0
## Never spawn closer than this to the player.
@export var min_spawn_distance_m: float = 130.0
## Road classes traffic cars use (no driveways or parking aisles).
@export var drive_classes: Array[String] = ["motorway", "trunk", "primary", "secondary", "tertiary", "residential", "unclassified", "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link"]

@export_group("Driving")
@export var accel_mps2: float = 2.2
@export var brake_mps2: float = 4.5
@export var comfortable_brake_mps2: float = 2.5
@export var lateral_accel_mps2: float = 2.2
@export var follow_gap_s: float = 1.6
@export var min_gap_m: float = 2.5
## Stop at a stop sign for this long.
@export var stop_wait_s: float = 1.0
@export var stop_line_m: float = 3.0
## Stops are planned to end this far before the line, on the comfortable brake rate, so
## the lag between target and actual speed never carries a car over the line.
@export var stop_margin_m: float = 0.5
@export var yield_speed_mps: float = 4.0
## Cars inside a roundabout within this distance upstream of an entry make an entering
## car wait.
@export var roundabout_gap_m: float = 22.0
## A car stopped inside the roundabout this close to an entry still blocks it; stopped
## further round it is queued and ignored.
@export var roundabout_block_m: float = 8.0
## Nobody enters a junction while another car from a different street holds it.
@export var junction_claim_m: float = 10.0
## A claim is dropped when its holder has sat still this long (queued, or waiting on the
## car that waits on it), so junctions cannot gridlock.
@export var junction_claim_timeout_s: float = 4.0
@export var max_speed_mps: float = 24.0
@export var car_length_m: float = 4.5
@export var car_width_m: float = 1.85

@export_group("Personalities")
## Careful drivers: speed factor range and headway.
@export var careful_speed_factor: Vector2 = Vector2(0.9, 1.0)
## Erratic drivers: faster, closer, and these habits.
@export var erratic_speed_factor: Vector2 = Vector2(1.05, 1.3)
@export var erratic_gap_s: float = 0.8
@export var rolling_stop_prob: float = 0.6
@export var run_fresh_red_s: float = 1.5
@export var no_signal_prob: float = 0.5
@export var wobble_m: float = 0.5
@export var brake_check_every_s: float = 40.0
