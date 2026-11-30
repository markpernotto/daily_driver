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
## Longest the car is held for its tile to load (start, and after a move to a new place).
@export var ground_wait_s: float = 5.0
## Start card (free drive only): what this drive is and where the lessons are. It goes once
## the car passes welcome_clear_mph, or after welcome_s.
@export var welcome_s: float = 25.0
@export var welcome_clear_mph: float = 5.0
var _welcome_left := 0.0
var _stuck_s := 0.0
var _label_timer: float = 0.0
var _minimap: MiniMap
var _nav: Navigator
var _cross := CrossStreets.new()
var _telemetry := DriveTelemetry.new()
var _voice: VoiceGuide
var _rules: RulesEngine
var _pause: PauseMenu
var _signals: TrafficSignals
var _traffic: TrafficManager
var _signs: SpeedSigns
var _lesson: Lesson
var _lesson_pick := false
var _bench_fov := 0
var _rig: XrRig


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
	_pause.menu_builder = _menu_entries
	_pause.input = _car.input
	# The wheel keeps being read while the menu has the tree paused.
	_car.input.process_mode = Node.PROCESS_MODE_ALWAYS
	_pause.key_pressed.connect(_on_pause_key)
	_pause.restart_held.connect(_restart_drive)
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
	if XrRig.wanted():
		_minimap.size_px = (load(XrRig.CONFIG) as XrConfig).minimap_px
	_hud.add_child(_minimap)
	MiniMap.exclude_from(_cockpit)
	MiniMap.exclude_from(_chase)
	_car.hide_wheels_from(_cockpit)
	# VR (or the --xr flat preview): the headset takes the eye and the HUD moves to the dash.
	_rig = XrRig.new()
	_rig.name = "XrRig"
	add_child(_rig)
	if _rig.attach(_car, [_hud, _pause], $Sun):
		MiniMap.exclude_from(_rig.camera)
		_car.hide_wheels_from(_rig.camera)
		_pause.show_keys = false  # no keyboard in a headset
		_hud.set("show_keys", false)
		_hud.set("small_font_size", _rig.config.small_font_px)
		_rig.new_driver.connect(func(off_s: float) -> void: _new_driver("headset off %.0f s" % off_s))
	_nav = Navigator.new()
	add_child(_nav)
	_voice = VoiceGuide.new()
	add_child(_voice)
	_nav.announce.connect(func(text: String) -> void: _voice.say(text))
	_nav.setup(_world, _car)
	_cross.setup(_world, _nav.graph)
	_pause.street_matcher = _nav.matching_streets
	_hud.set("imperial", Units.imperial(_world))
	_hud.set("units", Units.mode(_world))
	_signals = TrafficSignals.new()
	add_child(_signals)
	_signals.setup(_world, _car, load("res://resources/signals.tres"))
	_traffic = TrafficManager.new()
	add_child(_traffic)
	_traffic.setup(_world, _nav.graph, _signals, _car, load("res://resources/traffic.tres"))
	_signs = SpeedSigns.new()
	add_child(_signs)
	_signs.setup(_world, _car, load("res://resources/signs.tres"))
	_rules = RulesEngine.new()
	add_child(_rules)
	_rules.signals = _signals
	_rules.traffic = _traffic
	_rules.setup(_world, _car, load("res://resources/rules.tres"))
	_rules.enabled = Session.rules_on
	_refresh_traffic_label()
	print("signals: %d" % _signals.signals.size())
	_rules.notice.connect(func(text: String, spoken: bool, good: bool) -> void:
		_hud.call("toast", text, good)
		_hud.call("set_score", _rules.log.counts(), _rules.fines_total)
		if spoken:
			_voice.say(text.split("   ")[0].capitalize(), true))
	print("rules: logging to %s" % _rules.log.path)
	# Frame rate, load, ride roughness and jolts into the drive's own record (perf and jolt
	# events), flat or in the headset; the traffic thins itself when the frame rate drops.
	add_child(_telemetry)
	_telemetry.setup(load("res://resources/telemetry.tres"), _car, _world, _traffic, _rig, _rules.log)
	_telemetry.sampled.connect(func(fps: float) -> void:
		_traffic.in_headset = _rig != null and _rig.active
		_traffic.on_fps(fps))
	_traffic.thinned.connect(func(n: int) -> void:
		_rules.log.write({"type": "traffic_thinned", "cars": n})
		_hud.call("toast", "Traffic thinned to %d cars to keep the picture smooth" % n)
		_hud.set("traffic_name", _traffic.describe()))
	_car.reset_requested.connect(func() -> void:
		_car.reset_to(_world.nearest_road_transform(_car.global_position)))
	if Session.lesson_path != "":
		_start_lesson(Session.lesson_path)
	# Hold the car until the ground under it is in (tiles load on a thread).
	await _hold_for_ground()
	if is_inside_tree() and _lesson == null:
		_show_welcome()


## Free drive has no objective; say so, so nobody sits waiting for one.
func _show_welcome() -> void:
	var n := Session.lesson_paths(_world.city).size()
	var open := "Press Esc" if _hud.get("show_keys") else "Press the wheel's menu button"
	var goal := "No lessons for this town yet." if n == 0 else \
		"Want a goal? %s and choose Lessons: %d coached or scored drive%s here." % [open, n, "" if n == 1 else "s"]
	_hud.set("lesson_report", "%s:  FREE DRIVE, no goal, no score, no clock.\nDrive the way you would on an ordinary day. The sim points out mistakes (speeding, missed stops, roundabouts taken wrong) and tells you when you get things right.\n\n%s\n\nPress the gas to go.\n\nMap data %s" % [_world.city_name(), goal, _world.attribution()])
	_welcome_left = welcome_s
	if _voice != null:
		_voice.say("Free drive in %s. No goal and no score: drive the way you would on an ordinary day." % _world.city_name())


## Freeze the car until its tile is placed with collision, or ground_wait_s at most.
func _hold_for_ground() -> void:
	_car.freeze = true
	var waited := 0.0
	while is_inside_tree() and not _world.ground_ready(_car.global_position) and waited < ground_wait_s:
		waited += get_process_delta_time()
		await get_tree().process_frame
	if is_inside_tree():  # a restart can replace the scene while it waits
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


## Debug F3: carries the car (frozen) along the street it is on at `GLIDE_MPH`, for
## measuring streaming at speed in the headset with nobody at the wheel. F3 again stops.
const GLIDE_MPH := 100.0
var _glide: Array[Vector3] = []
var _glide_i := 0
var _glide_no_traffic := false
var _glide_at := Vector3.ZERO
var _glide_fwd := Vector3.FORWARD


func _start_glide() -> void:
	if not _glide.is_empty():
		_glide.clear()
		_car.freeze = false
		_car.reset_to(_world.nearest_road_transform(_car.global_position))
		print("bench: glide off")
		return
	var hit := _world.nearest_edge(_car.global_position)
	if hit.is_empty():
		return
	var street := str(hit["edge"].get("name", ""))
	var pts: Array[Vector3] = []
	for e: Dictionary in _world.meta["graph"]["edges"]:
		if str(e.get("name", "")) == street and not bool(e.get("bridge", false)):
			for q: Array in e["points"]:
				pts.append(Vector3(q[0], q[1], q[2]))
	var here := _car.global_position
	var fwd := -_car.global_transform.basis.z
	pts = pts.filter(func(q: Vector3) -> bool: return (q - here).dot(fwd) > 0.0)
	pts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return (a - here).dot(fwd) < (b - here).dot(fwd))
	if pts.size() < 2:
		return
	if _glide_no_traffic:
		_traffic.set_density(0)
	_glide = pts
	_glide_i = 0
	_glide_at = here
	_glide_fwd = fwd
	_car.freeze = true
	print("bench: glide along %s, %d points" % [street, pts.size()])


func _glide_step(delta: float) -> void:
	var left := GLIDE_MPH * 0.44704 * delta
	while left > 0.0 and _glide_i < _glide.size():
		var seg := _glide[_glide_i] - _glide_at
		if seg.length() <= left:
			left -= seg.length()
			_glide_at = _glide[_glide_i]
			_glide_i += 1
		else:
			_glide_at += seg.normalized() * left
			left = 0.0
	if _glide_i >= _glide.size():
		_start_glide()  # end of the street: stop
		return
	var fwd := _glide[_glide_i] - _glide_at
	fwd.y = 0.0
	if fwd.length() > 0.5:
		_glide_fwd = fwd.normalized()
	_car.global_transform = Transform3D(Basis.looking_at(_glide_fwd, Vector3.UP), _glide_at + Vector3.UP * 1.5)


func _physics_process(_delta: float) -> void:
	if not _car.is_inside_tree() or get_tree().paused:
		return  # scene is being torn down, or the pause menu is up
	if not _glide.is_empty():
		_glide_step(_delta)
	if _welcome_left > 0.0:
		_welcome_left -= _delta
		if _lesson != null:
			_welcome_left = 0.0  # the lesson owns the panel now
		elif _welcome_left <= 0.0 or _car.speed_mph() > welcome_clear_mph:
			_welcome_left = 0.0
			_hud.set("lesson_report", "")
	if _car.input.just_pressed("camera_toggle") and not _rig.active:  # no chase view in a headset
		if _chase.current:
			_cockpit.current = true
		else:
			_chase.current = true
	# In a headset the view button opens the menu too: there is no other view to switch
	# to, and not every wheel profile has a menu button.
	if (_car.input.just_pressed("menu") or (_rig.active and _car.input.just_pressed("camera_toggle"))) and _pause.can_open():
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
		_hud.set("cross_text", CrossStreets.text(
			_cross.upcoming(_car.global_position, -_car.global_transform.basis.z), str(_hud.get("units"))))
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
	_car.reset_to(_world.lane_transform(hit, hit["dir"]))
	var label := name if name != "" else str(hit["edge"].get("name", "the road"))
	_hud.call("toast", "Starting at %s" % label)
	_hold_for_ground()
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


## The pause menu's list. Each entry is [label, action]; actions that change a setting
## re-show the menu so the label updates and the cursor stays put.
func _menu_entries() -> Array:
	var again := func() -> void: _pause.show_menu(_session_summary())
	var entries := [
		["Keep driving", func() -> void:
			_car.input.clear_edges()
			_pause.hide_menu()],
		["Put me back on the road", func() -> void:
			_car.reset_to(_world.nearest_road_transform(_car.global_position))
			_pause.hide_menu()],
		["Restart this drive  (or hold the menu button %d s)" % roundi(_pause.restart_hold_s), _restart_drive],
		["New driver  (fresh start, infractions cleared)", func() -> void: _new_driver("menu")],
		["Turn around  (face the other way)", func() -> void:
			_car.reset_to(_world.turned_around_transform(_car.global_position))
			_pause.hide_menu()],
		["Gear: %s  (switch to %s)" % (["Reverse", "Drive"] if _car.input.gear_override < 0 else ["Drive", "Reverse"]), func() -> void:
			_car.input.gear_override = 0 if _car.input.gear_override < 0 else -1
			_hud.call("toast", "In reverse" if _car.input.gear_override < 0 else "In drive")
			_pause.hide_menu()],
		["Start somewhere else  (pick a street)", func() -> void:
			_show_streets("START AT", func(sp: Dictionary) -> void:
				var p: Array = sp["position"]
				_start_at_position(Vector3(p[0], p[1], p[2]), str(sp["name"]))
				_pause.hide_menu())],
		["Drive to  (pick a street)", func() -> void:
			_show_streets("DRIVE TO", func(sp: Dictionary) -> void:
				var p: Array = sp["position"]
				if not _nav.set_destination_position(Vector3(p[0], p[1], p[2]), str(sp["name"])):
					_hud.call("toast", "Can't find a route to %s" % str(sp["name"]))
				_pause.hide_menu())],
		["Random destination", func() -> void:
			_nav.pick_destination()
			_pause.hide_menu()],
		["Free drive  (no destination, no directions)", func() -> void:
			_end_lesson()
			_nav.clear_destination()
			_hud.call("toast", "Free drive")
			_pause.hide_menu()],
		["Lessons", func() -> void: _show_lessons()],
		["Traffic: %s  (next)" % _traffic.preset_name, func() -> void:
			_traffic.cycle_density()
			_refresh_traffic_label()
			again.call()],
		["Drivers: %s  (next)" % _traffic.skill_name, func() -> void:
			_traffic.cycle_skill()
			_refresh_traffic_label()
			again.call()],
		["Other cars: %s  (switch)" % ("solid" if _traffic.config.solid else "ghost, drive through them"), func() -> void:
			_traffic.set_solid(not _traffic.config.solid)
			_refresh_traffic_label()
			again.call()],
		["Traffic laws: %s  (switch)" % ("on, infractions and praise" if _rules.enabled else "off, free driving"), func() -> void:
			_rules.enabled = not _rules.enabled
			Session.rules_on = _rules.enabled
			_rules.log.write({"type": "rules_switched", "on": _rules.enabled})
			_hud.call("toast", "Traffic laws on" if _rules.enabled else "Traffic laws off: free driving")
			again.call()],
		["Vehicle: %s  (next, stay here)" % (Session.vehicle.display_name if Session.vehicle else "?"), func() -> void:
			Session.cycle_vehicle()
			Session.resume_transform = _car.global_transform
			Session.has_resume = true
			_pause.hide_menu()
			get_tree().reload_current_scene()],
	]
	# One entry per other city, named, so the list shows where each one goes.
	for id: String in Session.city_ids:
		if id == Session.city:
			continue
		entries.append(["Drive in %s" % Session.city_display_name(id), func() -> void:
			Session.city = id
			Session.has_resume = false
			Session.lesson_path = ""
			_pause.hide_menu()
			get_tree().reload_current_scene()])
	if not _rig.active:
		entries.append(["Main menu", func() -> void:
			Session.lesson_path = ""
			_pause.hide_menu()
			get_tree().change_scene_to_file("res://scenes/menu.tscn")])
	entries.append(["Quit", func() -> void: get_tree().quit()])
	return entries


## Load the drive again with the car in the nearest lane, same vehicle, city and lesson:
## the way out of anything stuck, from a blank headset view to a wedged car. From the menu,
## or the menu button held for `PauseMenu.restart_hold_s` when nothing can be seen.
func _restart_drive() -> void:
	Session.resume_transform = _world.nearest_road_transform(_car.global_position)
	Session.has_resume = true
	_rules.log.write({"type": "restart"})
	print("drive: restarting")
	_pause.hide_menu()
	get_tree().reload_current_scene()


## Someone new in the seat: a fresh drive with its own record and an empty infraction count,
## free drive with traffic laws on and the default traffic, from the town's usual street.
## Same vehicle. From the menu, or the headset taken off long enough (XrRig.new_driver).
func _new_driver(why: String) -> void:
	_rules.log.write({"type": "new_driver", "why": why})
	print("drive: new driver (%s)" % why)
	Session.lesson_path = ""
	Session.rules_on = true
	Session.has_resume = false
	Session.start_request = ""
	Session.start_position = Vector3.INF
	_traffic.reset_to_defaults()
	_pause.hide_menu()
	get_tree().paused = false
	get_tree().reload_current_scene()


## Streets by first letter, then the street: `on_pick` gets the spawn entry.
func _show_streets(title: String, on_pick: Callable) -> void:
	var by_letter := {}
	for sp: Dictionary in _world.spawns():
		var name := str(sp["name"])
		if name == "":
			continue
		var letter := name.substr(0, 1).to_upper()
		if not by_letter.has(letter):
			by_letter[letter] = {}
		(by_letter[letter] as Dictionary)[name] = sp  # one entry per street name
	var letters := by_letter.keys()
	letters.sort()
	var entries := [["Back", func() -> void: _pause.show_menu(_session_summary())]]
	for letter: String in letters:
		var streets: Dictionary = by_letter[letter]
		entries.append(["%s  (%d streets)" % [letter, streets.size()], func() -> void:
			var names := streets.keys()
			names.sort()
			var inner := [["Back", func() -> void: _show_streets(title, on_pick)]]
			for name: String in names:
				inner.append([name, on_pick.bind(streets[name])])
			_pause.show_list(title + "   " + letter, inner)])
	_pause.show_list(title + "   pick the first letter", entries)


func _show_lessons() -> void:
	var entries := [["Back", func() -> void: _pause.show_menu(_session_summary())]]
	for path: String in Session.lesson_paths(_world.city):
		var spec := load(path) as LessonSpec
		if spec == null:
			continue
		entries.append(["%s  (%s)" % [spec.title, spec.mode], func() -> void:
			_pause.hide_menu()
			_start_lesson(path)])
	_pause.show_list("LESSONS", entries)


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
		elif OS.is_debug_build() and key >= KEY_F1 and key <= KEY_F12:
			_bench_key(key)


## Debug builds only: F keys sent over adb (`input keyevent KEYCODE_F5`...) for headset
## bench work without the menu. F3 glide at speed; F5 next city; F6..F12 hide or show one part of the scene
## (buildings, signals, signs, trees, dash, terrain, roads) to find what breaks a view.
func _bench_key(key: int) -> void:
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	var vp := get_viewport()
	if key == KEY_F1 and xr != null:
		# Cycle: off, 1, 2, 3 fixed, then 1, 2, 3 dynamic.
		_bench_fov = (_bench_fov + 1) % 7
		xr.foveation_level = 0 if _bench_fov == 0 else (_bench_fov - 1) % 3 + 1
		xr.foveation_dynamic = _bench_fov >= 4
	elif key == KEY_F2:
		_glide_no_traffic = true  # F2: glide with traffic off
		_start_glide()
		return
	elif key == KEY_F3:
		_start_glide()
		return
	if key <= KEY_F4:
		print("bench: F%d foveation %s dynamic %s, msaa %d, render target %s, viewport %s, scale %.2f, %d draws, %d objects, %d primitives" % [
			key - KEY_F1 + 1, xr.foveation_level if xr else -1, xr.foveation_dynamic if xr else false,
			vp.msaa_3d, xr.get_render_target_size() if xr else Vector2.ZERO, vp.size, vp.scaling_3d_scale,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
		return
	if key == KEY_F5:
		Session.cycle_city()
		Session.has_resume = false
		get_tree().reload_current_scene()
		return
	var layers := {KEY_F6: ["buildings"], KEY_F9: ["trunks", "canopy"], KEY_F11: ["terrain", "far"],
		KEY_F12: ["roads", "markings", "curbs"]}
	var shown := true
	if key == KEY_F7:
		_signals.visible = not _signals.visible
		shown = _signals.visible
	elif key == KEY_F8:
		_signs.visible = not _signs.visible
		shown = _signs.visible
	elif key == KEY_F10:
		if _rig.dash != null:
			_rig.dash.visible = not _rig.dash.visible
			shown = _rig.dash.visible
	elif layers.has(key):
		var names: Array = layers[key]
		for mi in _world.find_children("*", "MeshInstance3D", true, false):
			if names.has(String(mi.name)):
				(mi as Node3D).visible = not (mi as Node3D).visible
				shown = (mi as Node3D).visible
	print("bench: F%d now %s, %d draws" % [key - KEY_F1 + 1, "shown" if shown else "hidden",
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])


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
			if _rig.active:
				pass  # the headset is the only view in VR
			elif _chase.current:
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
