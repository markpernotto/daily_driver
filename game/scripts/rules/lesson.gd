class_name Lesson
extends Node
## Runs a LessonSpec: puts the car at the start facing the route, hands the destination to
## the Navigator (which does the routing and the turn-by-turn), coaches before each
## roundabout on the route, scores every RulesEngine infraction, and reports when the car
## arrives. The report goes to the session log and to user://sessions/ as its own file.

signal finished(report: Dictionary)

var spec: LessonSpec
var world: TileWorld
var car: CarController
var nav: Navigator
var rules: RulesEngine
var voice: VoiceGuide
var traffic: TrafficManager

var score: int = 100
var deductions: Array = []  # [rule, points, text]
var roundabouts_passed: int = 0
var roundabout_centers: PackedVector3Array = PackedVector3Array()
var active: bool = false
var report: Dictionary = {}
var _coached: Dictionary = {}
var _in_roundabout := false
var _timer := 0.0
const CHECK_INTERVAL_S := 0.2


## Place the car, route, and begin. False when the start or the route cannot be found.
func start(lesson: LessonSpec, tile_world: TileWorld, vehicle: CarController, navigator: Navigator,
		rules_engine: RulesEngine, guide: VoiceGuide, traffic_manager: TrafficManager) -> bool:
	spec = lesson
	world = tile_world
	car = vehicle
	nav = navigator
	rules = rules_engine
	voice = guide
	traffic = traffic_manager
	var hit := world.nearest_edge_toward(spec.start_position, spec.destination_position)
	if hit.is_empty():
		return false
	var at: Vector3 = hit["point"]
	car.reset_to(Transform3D(Basis.looking_at(hit["dir"], Vector3.UP), at + Vector3.UP * 0.6))
	if voice != null and spec.intro != "":
		voice.say(spec.expand(spec.intro, world.side_sign() > 0.0), true)
	if not nav.set_destination_position(spec.destination_position, spec.destination_name):
		return false
	# Face along the route's first leg: on a two-way road the snap may have faced the other way.
	if nav._route_pts.size() >= 2:
		var d: Vector3 = nav._route_pts[1] - nav._route_pts[0]
		d.y = 0.0
		if d.length_squared() > 0.01:
			car.reset_to(Transform3D(Basis.looking_at(d.normalized(), Vector3.UP), at + Vector3.UP * 0.6))
	roundabout_centers = _route_roundabouts()
	if traffic != null and spec.traffic_density_index >= 0:
		traffic.set_density(spec.traffic_density_index)
	rules.infraction.connect(_on_infraction)
	nav.arrived.connect(_on_arrived)
	rules.log.write({"type": "lesson_start", "lesson": spec.id, "mode": spec.mode,
		"roundabouts": roundabout_centers.size(), "route_m": snappedf(nav._cum[nav._cum.size() - 1], 1.0)})
	active = true
	return true


## Stop without a report (the driver went back to free drive).
func abort() -> void:
	if not active:
		return
	active = false
	if rules.infraction.is_connected(_on_infraction):
		rules.infraction.disconnect(_on_infraction)
	if nav.arrived.is_connected(_on_arrived):
		nav.arrived.disconnect(_on_arrived)
	rules.log.write({"type": "lesson_abort", "lesson": spec.id, "score": score})


## One line for the HUD while the lesson runs.
func status_text() -> String:
	if spec == null:
		return ""
	var kind := "LESSON" if spec.mode == "lesson" else "ASSESSMENT"
	if not report.is_empty():
		return "%s: %s   final score %d  %s" % [kind, spec.title, score, "PASS" if report["passed"] else "FAIL"]
	return "%s: %s   roundabouts %d/%d   score %d" % [kind, spec.title, roundabouts_passed, roundabout_centers.size(), score]


## The report card, several lines, for the HUD and the voice.
func report_text() -> String:
	if report.is_empty():
		return ""
	var lines := "%s\n%s   score %d of 100   (pass mark %d)\nroundabouts: %d" % [
		spec.title, "PASSED" if report["passed"] else "NOT PASSED", score, spec.pass_score, roundabouts_passed]
	if deductions.is_empty():
		lines += "\nno infractions. Clean drive."
	else:
		for d: Array in deductions:
			lines += "\n-%d  %s" % [int(d[1]), str(d[2])]
	lines += "\n\nF: back to free drive    Esc: menu"
	return lines


func _process(delta: float) -> void:
	if not active or car == null or not car.is_inside_tree():
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = CHECK_INTERVAL_S
	var pos := car.global_position
	var hit := world.nearest_edge(pos)
	var in_rb := not hit.is_empty() and bool((hit["edge"] as Dictionary).get("roundabout", false)) and float(hit["distance"]) < 12.0
	if in_rb and not _in_roundabout:
		_in_roundabout = true
	elif not in_rb and _in_roundabout:
		_in_roundabout = false
		roundabouts_passed += 1
	if spec.mode == "lesson" and voice != null:
		for i in roundabout_centers.size():
			if not _coached.has(i) and pos.distance_to(roundabout_centers[i]) < spec.coach_distance_m:
				_coached[i] = true
				voice.say(spec.expand(spec.coach_approach, world.side_sign() > 0.0))
				break


func _on_infraction(ev: Dictionary) -> void:
	if not active:
		return
	var rule := str(ev.get("rule", ""))
	var points := int(spec.deductions.get(rule, spec.deductions.get("default", 10)))
	score = maxi(0, score - points)
	deductions.append([rule, points, str(ev.get("text", rule))])


func _on_arrived(_name: String) -> void:
	if not active:
		return
	finish()


func finish() -> void:
	active = false
	if rules.infraction.is_connected(_on_infraction):
		rules.infraction.disconnect(_on_infraction)
	if nav.arrived.is_connected(_on_arrived):
		nav.arrived.disconnect(_on_arrived)
	nav.clear_destination()  # else the Navigator picks a random next destination
	var passed := score >= spec.pass_score
	report = {
		"type": "lesson_result", "lesson": spec.id, "title": spec.title, "mode": spec.mode,
		"city": world.city, "score": score, "pass_score": spec.pass_score, "passed": passed,
		"roundabouts": roundabouts_passed,
		"deductions": deductions.map(func(d: Array) -> Dictionary: return {"rule": d[0], "points": d[1], "text": d[2]}),
		"utc": Time.get_datetime_string_from_system(true),
	}
	rules.log.write(report)
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "-").replace(" ", "_")
	var path := "user://sessions/%s_lesson_%s.json" % [stamp, spec.id]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(report, "  "))
	report["path"] = path
	if voice != null:
		var spoken := "%s complete. Score %d. %s." % ["Lesson" if spec.mode == "lesson" else "Assessment", score, "Pass" if passed else "Not passed"]
		if deductions.is_empty():
			spoken += " A clean drive."
		elif deductions.size() == 1:
			spoken += " One deduction: %s." % str(deductions[0][2]).to_lower()
		else:
			spoken += " %d deductions." % deductions.size()
		voice.say(spoken, true)
	finished.emit(report)


## Centres of the roundabouts the route passes through, in route order.
func _route_roundabouts() -> PackedVector3Array:
	var out := PackedVector3Array()
	var graph := nav.graph
	var ids := nav.route_ids
	var run := PackedVector3Array()
	for i in range(1, ids.size()):
		var e := graph.edge_between(ids[i - 1], ids[i])
		if e >= 0 and graph.edge_is_roundabout(e):
			if run.is_empty():
				run.append(graph.nodes[ids[i - 1]])
			run.append(graph.nodes[ids[i]])
		elif not run.is_empty():
			out.append(_mean(run))
			run = PackedVector3Array()
	if not run.is_empty():
		out.append(_mean(run))
	return out


static func _mean(pts: PackedVector3Array) -> Vector3:
	var s := Vector3.ZERO
	for p in pts:
		s += p
	return s / pts.size()
