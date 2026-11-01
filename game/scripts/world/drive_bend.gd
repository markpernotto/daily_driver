extends Node3D
## Phase 2: drive the generated Bend tiles. Spawns on Wall St, reset snaps to the nearest road.

@onready var _car: CarController = $Car
@onready var _world: TileWorld = $TileWorld
@onready var _cockpit: Camera3D = $Car/CockpitEye/CockpitCamera
@onready var _chase: Camera3D = $ChaseCamera


func _ready() -> void:
	_chase.current = true
	if not _world.has_map():
		get_tree().change_scene_to_file.call_deferred("res://scenes/menu.tscn")
		return
	_car.reset_to(_world.spawn_transform(_world.find_spawn("Wall")))
	_car.reset_requested.connect(func() -> void:
		_car.reset_to(_world.nearest_road_transform(_car.global_position)))
	# Let the first tiles load before physics drops the car.
	_car.freeze = true
	await get_tree().create_timer(0.5).timeout
	_car.freeze = false


func _physics_process(_delta: float) -> void:
	if _car.input.just_pressed("camera_toggle"):
		if _chase.current:
			_cockpit.current = true
		else:
			_chase.current = true
	if _car.input.just_pressed("menu"):
		get_tree().change_scene_to_file("res://scenes/menu.tscn")
