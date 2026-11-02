extends SceneTree
## Headless Phase 6 check on a generated city: run a stop sign and get flagged, stop
## properly and don't; hold 40 in a 25 and get flagged. `-- --city bend`.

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


func _rule_count(rule: String) -> int:
	var n := 0
	for e in _events:
		if e["rule"] == rule:
			n += 1
	return n


## A stop=all node on a road with at least 40 m of straight approach inside the same edge.
func _find_stop(tw: TileWorld) -> Dictionary:
	var g: Dictionary = tw.meta["graph"]
	var stops := {}
	for c in g["controls"]:
		if c["type"] == "stop" and c.get("stop", "") == "all":
			stops[int(c["node"])] = c
	for e in g["edges"]:
		if e["highway"] != "residential" or e.get("oneway", 0) != 0:
			continue
		var nodes: Array = e["nodes"]
		var pts: Array = e["points"]
		for i in range(1, mini(nodes.size(), pts.size())):
			if not stops.has(int(nodes[i])):
				continue
			var a := Vector3(pts[i - 1][0], pts[i - 1][1], pts[i - 1][2])
			var b := Vector3(pts[i][0], pts[i][1], pts[i][2])
			if a.distance_to(b) >= 45.0 and absf(a.y - b.y) < 2.0:
				return {"edge": e, "from": a, "node": b, "id": int(nodes[i])}
	return {}


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get_node("TileWorld")
	var car: CarController = world.get_node("Car")
	var rules: RulesEngine = world.get("_rules")
	_check(rules != null, "rules engine present")
	rules.infraction.connect(func(e: Dictionary) -> void:
		_events.append(e)
		print("  event: %s %s" % [e["rule"], e["text"]]))
	var stop := _find_stop(tw)
	_check(not stop.is_empty(), "found an all-way stop with a straight approach")
	if stop.is_empty():
		quit(1)
		return
	print("stop sign on %s at node %d" % [stop["edge"]["name"], stop["id"]])
	var dir: Vector3 = (stop["node"] - stop["from"])
	dir.y = 0.0
	dir = dir.normalized()
	var start: Vector3 = stop["node"] - dir * 40.0
	car.input.scripted = true
	car.input.gear = 1
	# 1. Blow through at speed.
	car.reset_to(Transform3D(Basis.looking_at(dir, Vector3.UP), start))
	for i in 60:
		await physics_frame
	car.input.throttle = 0.6
	for i in 400:
		await physics_frame
	car.input.throttle = 0.0
	car.input.brake = 1.0
	for i in 120:
		await physics_frame
	print("run 1: ran the sign; stop_sign events %d" % _rule_count("stop_sign"))
	_check(_rule_count("stop_sign") == 1, "running the stop sign is flagged once")
	# 2. Approach, stop fully inside the zone, then go.
	_events.clear()
	rules._recent.clear()
	car.input.brake = 0.0
	car.reset_to(Transform3D(Basis.looking_at(dir, Vector3.UP), start))
	for i in 60:
		await physics_frame
	car.input.throttle = 0.5
	while car.global_position.distance_to(stop["node"]) > 11.0:
		await physics_frame
	car.input.throttle = 0.0
	car.input.brake = 1.0
	for i in 180:
		await physics_frame
	print("  stopped at %.1f m from the sign, %.1f mph" % [car.global_position.distance_to(stop["node"]), car.speed_mph()])
	car.input.brake = 0.0
	car.input.throttle = 0.5
	for i in 300:
		await physics_frame
	car.input.throttle = 0.0
	car.input.brake = 1.0
	for i in 90:
		await physics_frame
	print("run 2: proper stop; stop_sign events %d" % _rule_count("stop_sign"))
	_check(_rule_count("stop_sign") == 0, "a proper stop is not flagged")
	# 3. Speeding: 25 mph residential, hold throttle until well over for > 3 s.
	_events.clear()
	rules._recent.clear()
	car.input.brake = 0.0
	car.reset_to(Transform3D(Basis.looking_at(-dir, Vector3.UP), start))
	for i in 60:
		await physics_frame
	car.input.throttle = 1.0
	for i in 540:
		await physics_frame
	car.input.throttle = 0.0
	car.input.brake = 1.0
	for i in 60:
		await physics_frame
	print("run 3: speeding events %d (limit %d mph)" % [_rule_count("speeding"), rules._speeding_limit])
	_check(_rule_count("speeding") >= 1, "sustained speeding is flagged")
	if not _events.is_empty():
		_check(_events[0].has("grace_mph") and _events[0].has("limit_mph"), "event carries its thresholds")
	print("log: %s (%d lines)" % [rules.log.path, rules.log.events.size()])
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)
