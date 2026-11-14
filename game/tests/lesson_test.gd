extends SceneTree
## Headless Phase 6 acceptance: the Colorado Avenue lesson in Bend places the car on Colorado
## Avenue and routes through two roundabouts; a scripted clean lap (13 mph, right indicator
## on) scores 100 and passes; a scripted bad lap (27 mph, no indicator) loses points for
## entry speed and for leaving without a signal at both roundabouts, and fails.
##   godot --headless --path game -s tests/lesson_test.gd -- --city bend

const LESSON := "res://resources/lessons/bend_colorado_lap.tres"
var _fails := 0


func _check(ok: bool, what: String) -> void:
	if not ok:
		_fails += 1
		printerr("FAIL: " + what)


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.ensure()
	Session.lesson_path = LESSON
	var scene: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	for i in 90 * 3:
		await physics_frame
	var car: CarController = scene.get_node("Car")
	var tw: TileWorld = scene.get_node("TileWorld")
	var lesson: Lesson = scene.get_node_or_null("Lesson")
	_check(lesson != null and lesson.active, "lesson started")
	if lesson == null:
		_finish()
		return
	var nav: Navigator = lesson.nav
	var traffic: TrafficManager = lesson.traffic
	traffic.set_density(0)  # no other cars: the yield rule must not depend on luck here
	var hit := tw.nearest_edge(car.global_position)
	print("car on %s, %d m from the lesson start" % [hit["edge"]["name"], int(car.global_position.distance_to(lesson.spec.start_position))])
	_check(str(hit["edge"]["name"]).contains("Colorado"), "car starts on Colorado Avenue")
	print("route %d m through %d roundabouts" % [int(nav._cum[nav._cum.size() - 1]), lesson.roundabout_centers.size()])
	_check(lesson.roundabout_centers.size() == 2, "route passes two roundabouts")
	car.input.scripted = true
	# Clean lap.
	var clean := await _lap(lesson, car, 6.0, true)
	print("clean lap: score %d, roundabouts %d, deductions %s, passed %s" % [clean.get("score", -1), clean.get("roundabouts", -1), str(lesson.deductions), str(clean.get("passed", false))])
	_check(clean.get("score", -1) == 100, "clean lap scores 100")
	_check(bool(clean.get("passed", false)), "clean lap passes")
	_check(int(clean.get("roundabouts", 0)) == 2, "clean lap counted two roundabouts")
	# Bad lap, same route, fresh lesson.
	var spec := lesson.spec
	var bad_lesson := Lesson.new()
	bad_lesson.name = "Lesson2"
	scene.add_child(bad_lesson)
	_check(bad_lesson.start(spec, tw, car, nav, lesson.rules, null, traffic), "second lesson starts")
	traffic.set_density(0)
	for i in 30:
		await physics_frame
	var bad := await _lap(bad_lesson, car, 12.0, false)
	var rules_hit := bad_lesson.deductions.map(func(d: Array) -> String: return str(d[0]))
	print("bad lap: score %d, deductions %s, passed %s" % [bad.get("score", -1), str(rules_hit), str(bad.get("passed", true))])
	_check(rules_hit.count("roundabout_speed") == 2, "bad lap: too fast into both roundabouts")
	_check(rules_hit.count("roundabout_signal") == 2, "bad lap: no exit signal at both roundabouts")
	_check(not bool(bad.get("passed", true)), "bad lap fails")
	_check(int(bad.get("score", 100)) <= 100 - 2 * 15 - 2 * 10, "bad lap score reflects the deductions")
	_check(FileAccess.file_exists(str(bad.get("path", ""))), "report written to user://sessions")
	_finish()


## Drive the lesson's route by moving the car along it at `speed` m/s; return the report.
func _lap(lesson: Lesson, car: CarController, speed: float, indicator: bool) -> Dictionary:
	var pts: PackedVector3Array = lesson.nav._route_pts.duplicate()
	var s := 0.0
	var seg := 0
	var seg_start := 0.0
	var frames := 0
	car.input._pressed["indicator_right"] = indicator
	while seg < pts.size() - 1 and lesson.active and frames < 90 * 240:
		await physics_frame
		frames += 1
		s += speed / 90.0
		while seg < pts.size() - 1 and s - seg_start > pts[seg].distance_to(pts[seg + 1]):
			seg_start += pts[seg].distance_to(pts[seg + 1])
			seg += 1
		if seg >= pts.size() - 1:
			break
		var a := pts[seg]
		var b := pts[seg + 1]
		var dir := b - a
		dir.y = 0.0
		if dir.length_squared() < 0.001:
			continue
		dir = dir.normalized()
		var p := a.lerp(b, (s - seg_start) / maxf(a.distance_to(b), 0.001))
		car.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP), p + Vector3.UP * 0.6)
		car.linear_velocity = dir * speed
		car.angular_velocity = Vector3.ZERO
	# Hold at the end until the Navigator notices the arrival.
	for i in 90 * 4:
		if not lesson.active:
			break
		await physics_frame
	car.input._pressed["indicator_right"] = false
	return lesson.report


func _arg(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


func _finish() -> void:
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)
