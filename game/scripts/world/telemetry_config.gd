class_name TelemetryConfig
extends Resource
## Tunables for DriveTelemetry (resources/telemetry.tres): how often a `perf` line goes
## to the log and the session record, what counts as a stall, and what counts as a jolt
## worth noting with its road.

## Seconds between `perf` samples.
@export var interval_s: float = 10.0
## A frame that takes at least this long counts as a stall (the headset blanks a frozen view).
@export var stall_ms: int = 50
## Frame gaps at least this long are the app asleep or in the background, not a stall.
@export var sleep_gap_ms: int = 10000
## Vertical acceleration of the car body (m/s^2) that counts as a jolt: a `jolt` event with
## the road name and position, so bumpy stretches can be mapped from the record.
@export var jolt_mps2: float = 8.0
## At most one jolt event per this many seconds (a washboard stretch is one event).
@export var jolt_cooldown_s: float = 1.0
## Ride roughness is only measured above this speed with every wheel on the ground
## (resets and drops are not road quality).
@export var ride_min_speed_mps: float = 3.0
## Braking is measured over this long while the brake is pressed with every wheel down.
@export var brake_window_s: float = 0.5
## A single-tick slowdown over this (g) is a crash or a reset, not braking.
@export var brake_max_plausible_g: float = 2.0
