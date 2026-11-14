class_name LessonSpec
extends Resource
## A scripted drive with a score: where to start, where to go, what to say on the way and
## how to mark it. Data only (resources/lessons/*.tres); `Lesson` runs it. Text tokens:
## {side} is the kerb side (where you signal before leaving a roundabout: right in the US,
## left in the UK), {far_side} the side circulating traffic comes from.

@export var id: String = ""
@export var title: String = ""
## City id the lesson belongs to (its folder under world/tiles).
@export var city: String = ""
## "lesson" coaches aloud before each roundabout; "assessment" stays quiet and only reports.
@export var mode: String = "lesson"

@export_group("Route")
## The car starts on the road nearest this point, facing the way the route goes.
@export var start_position: Vector3 = Vector3.ZERO
@export var start_name: String = ""
@export var destination_position: Vector3 = Vector3.ZERO
@export var destination_name: String = ""
## Traffic density preset at the start (index into TrafficConfig.density_presets; -1 keeps
## whatever is set).
@export var traffic_density_index: int = 1

@export_group("Coaching")
## Spoken once at the start.
@export_multiline var intro: String = ""
## Spoken coach_distance_m before each roundabout on the route, lesson mode only.
@export_multiline var coach_approach: String = "Roundabout ahead. Slow down, yield to traffic already in it coming from your {far_side}, and signal {side} before your exit."
@export var coach_distance_m: float = 150.0

@export_group("Scoring")
## The score starts at 100 and each infraction takes its rule's points ("default" when the
## rule is not listed).
@export var deductions: Dictionary = {
	"roundabout_speed": 15, "yield_traffic": 25, "roundabout_signal": 10, "no_signal": 5,
	"speeding": 10, "stop_sign": 20, "yield": 15, "red_light": 30, "wrong_way": 30,
	"wrong_side": 20, "turn_restriction": 15, "default": 10,
}
@export var pass_score: int = 80


func side_words(keep_right: bool) -> Dictionary:
	return {"side": "right" if keep_right else "left", "far_side": "left" if keep_right else "right"}


func expand(text: String, keep_right: bool) -> String:
	return text.format(side_words(keep_right))
