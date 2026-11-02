extends SceneTree
## Headless: approach a two-axis traffic signal, cross on red (flagged), cross on green
## (clean). Uses a fast cycle so the wait is short. `-- --city bend`.

var _fails := 0
var _events: Array[Dictionary] = []


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		printerr("FAIL: " + msg)


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _count(rule: String) -> int:
	var n := 0
	for e in _events:
		if e["rule"] == rule:
			n += 1
	return n


## A two-axis signal with a straight, nearly level approach of at least 50 m.
func _find_signal(sig: TrafficSignals) -> Dictionary:
	for nid in sig.signals:
		var s: Dictionary = sig.signals[nid]
		if s["axes"] != 2:
			continue
		for a: Dictionary in s["approaches"]:
			var from: Vector3 = a["from"]
			if from.distance_to(s["pos"]) >= 50.0 and absf(from.y - s["pos"].y) < 2.0:
				return {"nid": nid, "pos": s["pos"], "from": from, "phase": a["phase"], "edge": a["edge"]}
	return {}


func _wait_state(sig: TrafficSignals, nid: int, phase: int, want: int) -> void:
	var guard := 0
	while sig.state(nid, phase) != want and guard < 90 * 40:
		await physics_frame
		guard += 1


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var car: CarController = world.get_node("Car")
	var rules: RulesEngine = world.get("_rules")
	var sig: TrafficSignals = world.get("_signals")
	# Fast cycle for the test.
	sig.config = sig.config.duplicate()
	sig.config.green_s = 5.0
	sig.config.yellow_s = 1.0
	sig.config.all_red_s = 1.0
	rules.infraction.connect(func(e: Dictionary) -> void:
		_events.append(e)
		print("  event: %s %s" % [e["rule"], e["text"]]))
	var pick := _find_signal(sig)
	_check(not pick.is_empty(), "found a two-axis signal with a straight approach")
	if pick.is_empty():
		quit(1)
		return
	print("signal node %d on edge %s, phase %d, %d signals in city" % [pick["nid"], world.get("_world").meta["graph"]["edges"][pick["edge"]]["name"], pick["phase"], sig.signals.size()])
	var dir: Vector3 = pick["pos"] - pick["from"]
	dir.y = 0.0
	dir = dir.normalized()
	var start: Vector3 = pick["pos"] - dir * 45.0
	car.input.scripted = true
	car.input.gear = 1
	for pass_on in [TrafficSignals.RED, TrafficSignals.GREEN]:
		_events.clear()
		rules._recent.clear()
		car.input.throttle = 0.0
		car.input.brake = 1.0
		car.reset_to(Transform3D(Basis.looking_at(dir, Vector3.UP), start))
		for i in 45:
			await physics_frame
		# Roll up to 12 m short of the line and hold.
		car.input.brake = 0.0
		car.input.throttle = 0.4
		while car.global_position.distance_to(pick["pos"]) > 16.0:
			await physics_frame
		car.input.throttle = 0.0
		car.input.brake = 1.0
		for i in 90:
			await physics_frame
		# Wait for the wanted state at the start of its window, then go.
		var other: int = TrafficSignals.GREEN if pass_on == TrafficSignals.RED else TrafficSignals.RED
		await _wait_state(sig, pick["nid"], pick["phase"], other)
		await _wait_state(sig, pick["nid"], pick["phase"], pass_on)
		var st_go := sig.state(pick["nid"], pick["phase"])
		car.input.brake = 0.0
		car.input.throttle = 0.8
		for i in 240:
			await physics_frame
		car.input.throttle = 0.0
		car.input.brake = 1.0
		for i in 45:
			await physics_frame
		var name := "red" if pass_on == TrafficSignals.RED else "green"
		print("went on %s (state at go %d): red_light events %d" % [name, st_go, _count("red_light")])
		if pass_on == TrafficSignals.RED:
			_check(_count("red_light") == 1, "crossing on red is flagged once")
		else:
			_check(_count("red_light") == 0, "crossing on green is clean")
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)
