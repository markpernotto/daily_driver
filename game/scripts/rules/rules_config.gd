class_name RulesConfig
extends Resource
## Every rules threshold, so each infraction can be logged with the numbers it was judged by.
## Instance: res://resources/rules.tres.

@export_group("Speed")
## Over the limit by more than this, for longer than speed_sustain_s, is speeding.
@export var speed_grace_mph: float = 3.0
@export var speed_sustain_s: float = 3.0
## One speeding event per episode: the episode ends after this long back under the limit.
@export var speed_reset_s: float = 4.0

@export_group("Stops and yields")
## A stop or yield only arms once the car has been on that road this long. The nearest
## road flickers onto a side street for a tick or two while the car passes its junction
## (or circles a roundabout past its exit), and its stop node must not count then.
@export var stop_arm_after_s: float = 0.5
## And only when the car travels along that road: heading within this many degrees of
## the road's line, either way. Cross traffic is at 90.
@export var stop_align_deg: float = 45.0
## Below this the car counts as stopped.
@export var stop_speed_mph: float = 1.5
## The approach window along the road before a stop/yield node that is examined.
@export var stop_zone_before_m: float = 14.0
## Past the node by this much the check is settled.
@export var stop_zone_after_m: float = 4.0
## Through a yield faster than this, with no stop, is failing to yield (no traffic yet).
@export var yield_speed_mph: float = 12.0

@export_group("Roundabouts")
@export var roundabout_entry_mph: float = 20.0
## Right indicator must be on within this long before leaving the roundabout.
@export var exit_signal_window_s: float = 2.5

@export_group("Turns and one-way")
## Heading change at a junction above this is a turn that needs a signal.
@export var turn_signal_angle_deg: float = 40.0
@export var turn_signal_window_s: float = 4.0
## Travelling against a one-way edge for longer than this is wrong-way driving.
@export var wrong_way_sustain_s: float = 1.5
## Wrong side of a two-way road: this far past the centre line onto the oncoming half, for
## this long, above this speed (crossing the centre to turn or pass is not a stretch).
@export var wrong_side_offset_m: float = 1.0
@export var wrong_side_sustain_s: float = 2.5
@export var wrong_side_min_mph: float = 8.0

@export_group("Fines")
## Approximate Oregon presumptive fines (ORS 153.019 classes), dollars, by rule. Speeding
## uses the tiers below by mph over the limit. Shown on the toast, totalled in the log.
@export var fines: Dictionary = {
	"stop_sign": 265, "yield": 265, "wrong_way": 265, "turn_restriction": 265, "red_light": 265,
	"no_signal": 110, "roundabout_signal": 110, "roundabout_speed": 165, "yield_traffic": 265,
	"wrong_side": 265,
}
@export var speeding_fine_tiers: Dictionary = {10: 115, 20: 165, 30: 265, 100: 440}
## Which rules are spoken aloud; everything else is a silent toast plus the log.
@export var spoken_rules: Array[String] = ["stop_sign", "wrong_way", "wrong_side", "turn_restriction", "red_light", "yield_traffic"]

@export_group("Praise")
## Say so when the driver gets it right (a full stop, a signalled turn, waiting out a red,
## a calm roundabout entry, a clean stretch), at about the cadence of the infractions.
@export var praise: bool = true
## No two praises closer than this.
@export var praise_min_interval_s: float = 6.0
## A stretch this long with no infraction earns a word.
@export var clean_streak_s: float = 120.0
## Which praises are spoken aloud; the rest are a toast plus the log.
@export var spoken_praise: Array[String] = ["stop_sign", "red_light", "roundabout", "clean"]

@export_group("Housekeeping")
@export var tick_interval_s: float = 0.1
## Same rule at the same place within this many seconds is one event, not two.
@export var repeat_suppress_s: float = 8.0
