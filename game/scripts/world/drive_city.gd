extends Node3D
## Drive the generated tiles of Session.city. Spawns on the city's default street, first-person
## by default (V toggles the chase camera), reset snaps to the nearest road.

@onready var _car: CarController = $Car
@onready var _world: TileWorld = $TileWorld
@onready var _cockpit: Camera3D = $Car/CockpitEye/CockpitCamera
@onready var _chase: Camera3D = $ChaseCamera
@onready var _hud: CanvasLayer = $HUD

## Falling this far below the nearest road counts as off the map: snap back to it.
@export var fall_reset_m: float = 30.0
@export var road_label_interval_s: float = 0.25
var _label_timer: float = 0.0
var _minimap: MiniMap


func _ready() -> void:
	_cockpit.current = true
	if not _world.has_map():
		get_tree().change_scene_to_file.call_deferred("res://scenes/menu.tscn")
		return
	_car.reset_to(_world.spawn_transform(_world.default_spawn()))
	_minimap = MiniMap.new()
	_minimap.target = _car
	_hud.add_child(_minimap)
	MiniMap.exclude_from(_cockpit)
	MiniMap.exclude_from(_chase)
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
	_label_timer -= _delta
	if _label_timer <= 0.0:
		_label_timer = road_label_interval_s
		var hit := _world.nearest_edge(_car.global_position)
		if not hit.is_empty():
			_hud.set("road_info", _world.road_label(_car.global_position))
			if _car.global_position.y < (hit["point"] as Vector3).y - fall_reset_m:
				_car.reset_to(_world.nearest_road_transform(_car.global_position))
