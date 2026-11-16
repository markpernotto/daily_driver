extends Node3D
## Phase 1 test plane. Camera toggle, reset to origin, Esc to menu.

@onready var _car: CarController = $Car
@onready var _cockpit: Camera3D = $Car/CockpitEye/CockpitCamera
@onready var _chase: Camera3D = $ChaseCamera
var _rig: XrRig


func _ready() -> void:
	_cockpit.current = true
	_rig = XrRig.new()
	_rig.name = "XrRig"
	add_child(_rig)
	if _rig.attach(_car, [$HUD], $Sun):
		_car.hide_wheels_from(_rig.camera)
	# Place the vehicle at its own rest height: a 16 t truck spawned with its wheels already
	# compressed gets launched by the suspension.
	_car.reset_to(Transform3D.IDENTITY)
	_car.reset_requested.connect(func() -> void: _car.reset_to(Transform3D.IDENTITY))


func _physics_process(_delta: float) -> void:
	if _car.input.just_pressed("camera_toggle") and not _rig.active:
		if _chase.current:
			_cockpit.current = true
		else:
			_chase.current = true
	if _car.input.just_pressed("menu"):
		get_tree().change_scene_to_file("res://scenes/menu.tscn")


func _enter_tree() -> void:
	call_deferred("_build_markers")


func _build_markers() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1, 1, 1)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.9, 0.7, 0.2)
	mesh.material = mat
	mm.mesh = mesh
	var n := 41
	mm.instance_count = n * n
	var i := 0
	for x in n:
		for z in n:
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3((x - n / 2) * 50.0, 0.5, (z - n / 2) * 50.0)))
			i += 1
	($Markers as MultiMeshInstance3D).multimesh = mm
