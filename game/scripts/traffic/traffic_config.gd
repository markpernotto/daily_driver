class_name TrafficConfig
extends Resource
## Traffic tunables (the other cars). Instance: res://resources/traffic.tres. Presets let the driver cycle
## from sparse and law-abiding to dense with a share of erratic drivers.

@export var enabled: bool = true
## How many cars near the player (T cycles): name, target count, and optionally the
## `spawn_radius_m` and `min_spawn_m` they fill (default `spawn_radius_m` and
## `min_spawn_distance_m`). Density is cars per area: 45 cars over a 450 m radius is one
## every few blocks; the same cars within 250 m fill the streets around you.
@export var density_presets: Array[Dictionary] = [
	{"name": "off", "cars": 0},
	{"name": "light", "cars": 10},
	{"name": "normal", "cars": 24},
	{"name": "heavy", "cars": 45, "spawn_radius_m": 260.0, "min_spawn_m": 110.0},
	{"name": "rush hour", "cars": 70, "spawn_radius_m": 220.0, "min_spawn_m": 100.0},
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
## Cars decide their speed (lights, gaps, turns, obstacles) this many times a second,
## staggered so a share of them thinks each physics tick; they all move every tick.
## Thinking at 90 Hz cost 33 ms a frame for 45 cars on the Quest 3 (2026-11-17).
@export var think_hz: float = 15.0
## A car whose centre comes this close to the player's is inside the player's car (a
## merge or spawn gone wrong, and a blue wall in the headset) and is removed.
@export var player_clear_m: float = 2.5
@export_group("Frame rate guard")
## Two telemetry samples in a row under this frame rate thin the traffic by
## `throttle_factor`, down to `throttle_min_cars`; the preset itself is unchanged.
@export var throttle_below_fps: float = 60.0
## The same in the headset, which runs at `XrConfig.target_refresh_rate` (72): rush hour
## held 64 to 69 there on 2026-11-18 without ever reaching the flat-screen threshold.
@export var throttle_below_fps_xr: float = 69.0
@export var throttle_factor: float = 0.75
@export var throttle_min_cars: int = 6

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
## At a traffic light or stop sign with cross streets, cars stop this far back from the widest cross
## street's edge (half its width_m from the junction node): where the pipeline paints the
## stop line (pipeline/config.yaml roads.markings stop_line_back_m). Never nearer the node
## than stop_line_m. Measured to the node alone, cars on wide streets stopped in the box.
@export var stop_line_back_m: float = 1.0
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
@export var max_speed_mps: float = 31.0
@export var car_length_m: float = 4.5
@export var car_width_m: float = 1.85
@export_group("Giving way")
## Who goes first at junctions without a signal, and on left turns. A car with a stop or
## yield sign waits after its stop until cross traffic without one (the player too) is
## more than `give_way_gap_s` from the junction; a car turning across oncoming traffic
## waits for the same gap, at signals too; at an all-way stop or an unsigned junction a
## car lets the player go when the player is there first. Erratic drivers take
## `erratic_gap_share` of the gap.
@export var give_way_gap_s: float = 5.0
@export var erratic_gap_share: float = 0.6
## Vehicles this far from a junction (m) count as approaching it.
@export var give_way_look_m: float = 70.0
## A car decides whether to give way from this far out, so it can slow in time.
@export var give_way_decide_m: float = 30.0
## A vehicle this far past a junction's centre (m) is still in it.
@export var junction_inside_m: float = 6.0
## A stop or yield sign mapped on the way before a junction (most OSM stop signs are)
## belongs to the first junction within this distance (m) in its direction.
@export var sign_to_junction_m: float = 30.0
## Waiting longer than this, a car goes anyway (nothing gridlocks).
@export var give_way_timeout_s: float = 8.0

## On a road with more than one lane each way, a car moves to the inner lane for a turn
## across oncoming traffic sharper than this (degrees); otherwise it keeps to the kerb lane.
@export var far_lane_turn_deg: float = 30.0

@export_group("Personalities")
## Careful drivers: speed factor range and headway.
@export var careful_speed_factor: Vector2 = Vector2(0.95, 1.0)
## Miles per hour over the limit each driver habitually keeps (drawn per car in this
## range). Oregon drivers commonly run up to 10 over (local knowledge, 2026-11-18).
@export var careful_over_mph: Vector2 = Vector2(0.0, 8.0)
@export var erratic_over_mph: Vector2 = Vector2(5.0, 15.0)
## Erratic drivers: faster, closer, and these habits.
@export var erratic_speed_factor: Vector2 = Vector2(1.05, 1.3)
@export var erratic_gap_s: float = 0.8
@export var rolling_stop_prob: float = 0.6
@export var run_fresh_red_s: float = 1.5
@export var no_signal_prob: float = 0.5
@export var wobble_m: float = 0.5
@export var brake_check_every_s: float = 40.0
