class_name ChaseCamera
extends Camera3D
## Smooth third-person follow for the flat-screen build.

@export var target_path: NodePath
@export var distance: float = 6.5
@export var height: float = 2.2
@export var follow_lerp: float = 6.0

var _target: Node3D


func _ready() -> void:
	_target = get_node_or_null(target_path)
	top_level = true


func _physics_process(delta: float) -> void:
	if _target == null:
		return
	var back := _target.global_transform.basis.z
	back.y = 0.0
	back = back.normalized()
	var want := _target.global_position + back * distance + Vector3.UP * height
	global_position = global_position.lerp(want, clampf(follow_lerp * delta, 0.0, 1.0))
	look_at(_target.global_position + Vector3.UP * 0.8, Vector3.UP)
