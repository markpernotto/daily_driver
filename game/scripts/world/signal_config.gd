class_name SignalConfig
extends Resource
## Traffic signal timing and placement. Instance: res://resources/signals.tres.

@export var green_s: float = 18.0
@export var yellow_s: float = 3.5
## Both directions red between phases.
@export var all_red_s: float = 1.5
## A signal with one axis only (mid-block crossing): green except a red every so often.
@export var single_axis_red_every_s: float = 60.0
@export var single_axis_red_s: float = 8.0
## Stop line this far before the node along the approach.
@export var stop_line_m: float = 4.0
## Approaches within this angle of each other (or opposite) share a phase.
@export var axis_tolerance_deg: float = 45.0
## Signal heads exist only within this radius of the car; freed beyond 1.3x.
@export var spawn_radius_m: float = 700.0
@export var head_height_m: float = 5.0
## Far-side head: this far past the node along the approach, right of the lane.
@export var far_side_extra_m: float = 2.0
## Signals added per frame as the car moves (spread out so a dense block costs no stall).
@export var builds_per_frame: int = 4
## Poles closer than this get a collision body (farther ones are only drawn).
@export var solid_radius_m: float = 200.0
## Lamp colours are checked this often (every frame cost 2 ms on the headset in Manhattan).
@export var lamp_update_s: float = 0.1
