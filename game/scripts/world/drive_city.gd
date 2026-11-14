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
## Stuck: gas on but barely moving, or tilted past this, for stuck_hint_s shows the hint and
## for stuck_reset_s puts the car back on the road by itself.
@export var stuck_speed_mph: float = 2.5
@export var stuck_tilt_up_y: float = 0.8
@export var stuck_hint_s: float = 2.0
@export var stuck_reset_s: float = 7.0
var _stuck_s := 0.0
var _label_timer: float = 0.0
var _minimap: MiniMap
var _nav: Navigator
var _voice: VoiceGuide
var _rules: RulesEngine
var _pause: PauseMenu
var _signals: TrafficSignals
var _traffic: TrafficManager
var _lesson: Lesson
var _lesson_pick := false


func _ready() -> void:
	_cockpit.current = true
	if not _world.has_map():
		get_tree().change_scene_to_file.call_deferred("res://scenes/menu.tscn")
		return
	if Session.has_resume:
		Session.has_resume = false
		_car.reset_to(Session.resume_transform)
	elif Session.start_position != Vector3.INF:
		var at := Session.start_position
		Session.start_position = Vector3.INF
		_start_at_position(at)
	elif Session.start_request != "" and not _start_at(Session.start_request):
		push_warning("No place matching '%s'; starting at the default street" % Session.start_request)
		_car.reset_to(_world.spawn_transform(_world.default_spawn()))
	else:
		_car.reset_to(_world.spawn_transform(_world.default_spawn()))
	_pause = PauseMenu.new()
	add_child(_pause)
	_pause.key_pressed.connect(_on_pause_key)
	_pause.destination_typed.connect(func(text: String) -> void:
		if text == "":
			_nav.pick_destination()
		elif not _nav.set_destination(text):
			_hud.call("toast", "No street or address matching '%s'" % text)
		_pause.hide_menu())
	_pause.start_typed.connect(func(text: String) -> void:
		if text != "" and not _start_at(text):
			_hud.call("toast", "No street or address matching '%s'" % text)
		_pause.hide_menu())
	_minimap = MiniMap.new()
	_minimap.target = _car
	_hud.add_child(_minimap)
	MiniMap.exclude_from(_cockpit)
	MiniMap.exclude_from(_chase)
	_car.hide_wheels_from(_cockpit)
	_nav = Navigator.new()
	add_child(_nav)
	_voice = VoiceGuide.new()
	add_child(_voice)
	_nav.announce.connect(func(text: String) -> void: _voice.say(text))
	_nav.setup(_world, _car)
	_pause.street_matcher = _nav.matching_streets
	_hud.set("imperial", Units.imperial(_world))
	_hud.set("units", Units.mode(_world))
	_signals = TrafficSignals.new()
	add_child(_signals)
	_signals.setup(_world, _car, load("res://resources/signals.tres"))
	_traffic = TrafficManager.new()
	add_child(_traffic)
	_traffic.setup(_world, _nav.graph, _signals, _car, load("res://resources/traffic.tres"))
	_rules = RulesEngine.new()
	add_child(_rules)
	_rules.signals = _signals
	_rules.traffic = _traffic
	_rules.setup(_world, _car, load("res://resources/rules.tres"))
	_refresh_traffic_label()
	print("signals: %d" % _signals.signals.size())
	_rules.notice.connect(func(text: String, spoken: bool) -> void:
		_hud.call("toast", text)
		_hud.call("set_score", _rules.log.counts(), _rules.fines_total)
		if spoken:
			_voice.say(text.split("   ")[0].capitalize(), true))
	print("rules: logging to %s" % _rules.log.path)
	_car.reset_requested.connect(func() -> void:
		_car.reset_to(_world.nearest_road_transform(_car.global_position)))
	if Session.lesson_path != "":
		_start_lesson(Session.lesson_path)
	# Let the first tiles load before physics drops the car.
	_car.freeze = true
	await get_tree().create_timer(0.5).timeout
	_car.freeze = false


## Run a LessonSpec resource; the car moves to its start and the route is set.
func _start_lesson(path: String) -> bool:
	var spec := load(path) as LessonSpec
	if spec == null or spec.city != _world.city:
		_hud.call("toast", "That lesson is for another city")
		return false
	_end_lesson()
	_lesson = Lesson.new()
	_lesson.name = "Lesson"
	add_child(_lesson)
	if not _lesson.start(spec, _world, _car, _nav, _rules, _voice, _traffic):
		_hud.call("toast", "Could not set up the lesson (no road or route)")
		_lesson.queue_free()
		_lesson = null
		return false
	_refresh_traffic_label()
	_hud.call("toast", "%s: %s" % ["Lesson" if spec.mode == "lesson" else "Assessment", spec.title])
	_lesson.finished.connect(func(_report: Dictionary) -> void:
		_hud.set("lesson_report", _lesson.report_text()))
	return true


func _end_lesson() -> void:
	if _lesson != null:
		_lesson.abort()
		_lesson.queue_free()
		_lesson = null
	_hud.set("lesson_text", "")
	_hud.set("lesson_report", "")
	Session.lesson_path = ""


func _physics_process(_delta: float) -> void:
	if not _car.is_inside_tree() or get_tree().paused:
		return  # scene is being torn down, or the pause menu is up
	if _car.input.just_pressed("camera_toggle"):
		if _chase.current:
			_cockpit.current = true
		else:
			_chase.current = true
	if _car.input.just_pressed("menu"):
		_car.input.clear_edges()  # else this same press re-opens the menu on resume
		_pause.show_menu(_session_summary())
	_watch_stuck(_delta)
	_label_timer -= _delta
	if _label_timer <= 0.0:
		_label_timer = road_label_interval_s
		var hit := _world.nearest_edge(_car.global_position)
		if not hit.is_empty():
			var e: Dictionary = hit["edge"]
			var name := str(e.get("name", ""))
			_hud.set("road_name", name if name != "" else str(e.get("highway", "road")).replace("_", " "))
			_hud.set("limit_mph", roundi(float(e.get("maxspeed_mps", 0.0)) * 2.23694))
			var flags := ""
			if e.get("roundabout", false):
				flags = "roundabout"
			elif int(e.get("oneway", 0)) != 0:
				flags = "one way"
			_hud.set("road_flags", flags)
			if _car.global_position.y < (hit["point"] as Vector3).y - fall_reset_m:
				_car.reset_to(_world.nearest_road_transform(_car.global_position))
		_hud.set("instruction", _nav.instruction)
		_hud.set("destination", _nav.destination_name)
		_hud.set("remaining_m", _nav.remaining_m)
		if _lesson != null:
			_hud.set("lesson_text", _lesson.status_text())


func _watch_stuck(delta: float) -> void:
	var trying := _car.input.throttle > 0.3 and _car.speed_mph() < stuck_speed_mph
	var tilted := _car.global_transform.basis.y.y < stuck_tilt_up_y
	if trying or tilted:
		_stuck_s += delta
	else:
		_stuck_s = 0.0
	if _stuck_s >= stuck_reset_s:
		_stuck_s = 0.0
		_car.reset_to(_world.nearest_road_transform(_car.global_position))
		_hud.set("scene_notice", "")
		_hud.call("toast", "Back on the road")
		_voice.say("Back on the road")
	elif _stuck_s >= stuck_hint_s:
		var left := ceili(stuck_reset_s - _stuck_s)
		_hud.set("scene_notice", "STUCK?  Press R or the wheel's reset button, or wait %d" % left)
	else:
		_hud.set("scene_notice", "")


## Put the car on the road nearest a typed street or address, facing along it.
func _start_at(text: String) -> bool:
	var place := Places.new(_world).resolve(text)
	if place.is_empty():
		return false
	return _start_at_position(place["position"], str(place["name"]))


func _start_at_position(pos: Vector3, name: String = "") -> bool:
	var hit := _world.nearest_edge(pos)
	if hit.is_empty():
		return false
	var dir: Vector3 = hit["dir"]
	_car.reset_to(Transform3D(Basis.looking_at(dir, Vector3.UP), (hit["point"] as Vector3) + Vector3.UP * 0.6))
	var label := name if name != "" else str(hit["edge"].get("name", "the road"))
	_hud.call("toast", "Starting at %s" % label)
	return true


## Open the city map over the pause menu; `mode` is "destination" or "start".
func _open_map(mode: String) -> void:
	var picker := MapPicker.new()
	picker.car_position = _car.global_position
	picker.destination = _nav.destination_pos if _nav.destination_name != "" else Vector3.INF
	add_child(picker)
	picker.open(_world, "WHERE TO?" if mode == "destination" else "GO TO")
	_pause.set_picker_open(true)
	picker.picked.connect(func(pos: Vector3, name: String) -> void:
		if mode == "destination":
			if not _nav.set_destination_position(pos, name):
				_hud.call("toast", "Can't find a route to %s" % name)
		else:
			_start_at_position(pos, name)
		_pause.hide_menu())
	picker.cancelled.connect(func() -> void: _pause.set_picker_open(false))


func _refresh_traffic_label() -> void:
	_hud.set("traffic_name", _traffic.describe())
	_pause.traffic_name = _traffic.describe()
	if get_tree().paused:
		_pause.show_menu(_session_summary())


func _session_summary() -> String:
	var counts := _rules.log.counts()
	if counts.is_empty():
		return "No infractions this drive."
	var lines := "This drive:"
	for rule in counts:
		lines += "\n  %s: %d" % [str(rule).replace("_", " "), counts[rule]]
	lines += "\n  fines: $%d" % _rules.fines_total
	return lines


func _unhandled_input(event: InputEvent) -> void:
	if get_tree().paused:
		return  # the pause menu owns input while it is up
	if event is InputEventKey and event.is_pressed() and not event.is_echo():
		var key := (event as InputEventKey).keycode
		if key == KEY_N:
			_pause.show_menu(_session_summary())
			_open_map("destination")
		elif key == KEY_G:
			_pause.show_menu(_session_summary())
			_open_map("start")
		elif key == KEY_F:
			_end_lesson()
			_nav.clear_destination()
			_hud.call("toast", "Free drive")


## Keys from the pause menu. Runs while the tree is paused (signals are not paused).
func _on_pause_key(key: int) -> void:
	if _lesson_pick:
		_lesson_pick = false
		if key >= KEY_1 and key <= KEY_9:
			var paths := Session.lesson_paths(_world.city)
			var i := key - KEY_1
			if i < paths.size():
				_pause.hide_menu()
				_start_lesson(paths[i])
			return
		if key != KEY_ESCAPE and key != KEY_BACKSPACE:
			return
	match key:
		KEY_BACKSPACE:
			_pause.show_menu(_session_summary())
		KEY_ESCAPE:
			_car.input.clear_edges()
			_pause.hide_menu()
		KEY_L:
			_lesson_pick = true
			_pause.show_menu("LESSONS (press the number; Esc or Backspace to go back):\n" + Session.lesson_menu_text(_world.city))
		KEY_N:
			_open_map("destination")
		KEY_X:
			_nav.pick_destination()
			_pause.hide_menu()
		KEY_F:
			_end_lesson()
			_nav.clear_destination()
			_hud.call("toast", "Free drive")
			_pause.hide_menu()
		KEY_T:
			_traffic.cycle_density()
			_refresh_traffic_label()
		KEY_Y:
			_traffic.cycle_skill()
			_refresh_traffic_label()
		KEY_H:
			_traffic.set_solid(not _traffic.config.solid)
			_refresh_traffic_label()
		KEY_G:
			_open_map("start")
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
			if Session.choose_vehicle(key - KEY_0):
				Session.resume_transform = _car.global_transform
				Session.has_resume = true
				_pause.hide_menu()
				get_tree().reload_current_scene()
		KEY_V:
			Session.cycle_vehicle()
			Session.resume_transform = _car.global_transform
			Session.has_resume = true
			_pause.hide_menu()
			get_tree().reload_current_scene()
		KEY_C:
			if _chase.current:
				_cockpit.current = true
			else:
				_chase.current = true
			_pause.hide_menu()
		KEY_R:
			_car.reset_to(_world.nearest_road_transform(_car.global_position))
			_pause.hide_menu()
		KEY_M:
			Session.lesson_path = ""
			_pause.hide_menu()
			get_tree().change_scene_to_file("res://scenes/menu.tscn")
		KEY_Q:
			get_tree().quit()
