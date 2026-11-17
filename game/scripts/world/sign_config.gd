class_name SignConfig
extends Resource
## Roadside speed limit signs (resources/signs.tres). Where they stand and how they look.

## Metres past the start of a road (or past the limit change) to the sign post.
@export var setback_m: float = 12.0
## Along a long road, a reminder sign every this many metres.
@export var spacing_m: float = 450.0
## Extra distance from the kerb (half the road width) to the post.
@export var kerb_margin_m: float = 1.2
## Bottom edge of the sign face above the ground.
@export var post_height_m: float = 2.0
@export var face_size_m: Vector2 = Vector2(0.6, 0.75)
## Signs appear within this radius of the car and go away beyond it (checked every cull_s).
@export var spawn_radius_m: float = 450.0
@export var cull_s: float = 1.0
## Road classes that get no sign (alleys, driveways, parking aisles).
@export var skip_highway: PackedStringArray = PackedStringArray(["service", "track", "living_street", "path", "footway"])
@export var text_imperial: String = "SPEED\nLIMIT\n%d"
@export var text_metric: String = "%d"
@export var font_size: int = 110

@export_group("Stop and yield")
## Octagon (stop) and triangle (yield) across, metres; bottom edge above the ground.
@export var stop_face_m: float = 0.75
@export var stop_post_height_m: float = 2.1
## Metres before the stop or yield node, along the approach, to the post.
@export var stop_setback_m: float = 2.0
@export var stop_color: Color = Color(0.72, 0.05, 0.08)
@export var stop_text: String = "STOP"
@export var yield_text: String = "YIELD"
@export var stop_font_size: int = 100
