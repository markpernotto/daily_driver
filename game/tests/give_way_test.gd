extends SceneTree
## Headless: the traffic's give-way rules on real junctions of a city.
##   godot --headless --path game -s tests/give_way_test.gd -- --city bend
## A car with a stop sign waits for the player coming along the main road, and not for
## one far off; a car turning across oncoming traffic waits for it; at an all-way stop
## a car lets the player, already at the line, go first.

var _fails := 0


func _check(cond: bool, msg: String) -> void:
	print(("PASS: " if cond else "FAIL: ") + msg)
	if not cond:
		_fails += 1


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


## A traffic car arriving at `nid` from `from_node`, leaving toward `to_node`.
func _car(tm: TrafficManager, from_node: int, nid: int, to_node: int) -> TrafficCar:
	var c := TrafficCar.new()
	c.id = 99999
	c.path = PackedInt64Array([from_node, nid, to_node])
	return c


## Neighbour of `nid` along edge `ei` on the given side (-1 before it, +1 after it).
func _neighbour(tm: TrafficManager, ei: int, nid: int, side: int) -> int:
	var nodes: Array = tm._edges[ei]["nodes"]
	for i in nodes.size():
		if int(nodes[i]) == nid:
			var j := i + side
			return int(nodes[j]) if j >= 0 and j < nodes.size() else -1
	return -1


func _heading(tm: TrafficManager, a: int, b: int) -> Vector3:
	return tm._flat_dir(a, b)


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tm: TrafficManager = world.get("_traffic")
	tm.set_density(0)
	var cfg := tm.config
	# 1. Two-way stop: a junction where one approach has a stop or yield sign (mapped at
	# the junction or on the way before it) and a crossing way has none.
	var tested_stop := false
	for key: String in tm._controlled:
		var parts := key.split("_")
		var nid := int(parts[0])
		var side_e := int(parts[1])
		var s_dir := int(parts[2])
		var ways: Array = tm._ways_at_node.get(nid, [])
		var main_e := -1
		for ei: int in ways:
			if ei != side_e and not tm._is_controlled(nid, ei, 1) and not tm._is_controlled(nid, ei, -1) and int(tm._edges[ei].get("oneway", 0)) == 0:
				main_e = ei
		if main_e < 0:
			continue
		var s_prev := _neighbour(tm, side_e, nid, -s_dir)
		var m_prev := _neighbour(tm, main_e, nid, -1)
		var m_next := _neighbour(tm, main_e, nid, 1)
		if s_prev < 0 or m_prev < 0 or m_next < 0:
			continue
		var car := _car(tm, s_prev, nid, m_next)
		var main_dir := tm._flat_dir(m_prev, nid)
		tm._approach = {nid: [[null, main_e, 1, 25.0, 11.0, main_dir]]}
		var near := tm._must_give_way(car, nid, side_e, s_dir, 1, 4.0, false)
		tm._approach = {nid: [[null, main_e, 1, 250.0, 11.0, main_dir]]}
		var far := tm._must_give_way(car, nid, side_e, s_dir, 1, 4.0, false)
		print("stop at node %d: player 25 m off at 25 mph -> '%s', 250 m off -> '%s'" % [nid, near, far])
		_check(near == "cross traffic", "a car at a stop sign waits for the player on the main road")
		_check(far == "", "it does not wait for a player far away")
		# The car on the main road does not give way to a car waiting at the stop sign.
		var main_car := _car(tm, m_prev, nid, m_next)
		tm._approach = {nid: [[car, side_e, s_dir, 3.0, 0.0, tm._flat_dir(s_prev, nid)]]}
		_check(tm._must_give_way(main_car, nid, main_e, 1, 1, 20.0, false) == "", "the main road does not wait for the stop sign")
		tested_stop = true
		break
	_check(tested_stop, "found a two-way stop to test")
	# 2. Left turn across oncoming traffic, at a signal.
	var tested_left := false
	for nid: int in tm.signals.signals if tm.signals != null else {}:
		var ways: Array = tm._ways_at_node.get(nid, [])
		if ways.size() != 2:
			continue
		var a_e: int = ways[0]
		var b_e: int = ways[1]
		var a_prev := _neighbour(tm, a_e, nid, -1)
		var a_next := _neighbour(tm, a_e, nid, 1)
		var b_prev := _neighbour(tm, b_e, nid, -1)
		var b_next := _neighbour(tm, b_e, nid, 1)
		if a_prev < 0 or a_next < 0 or b_prev < 0 or b_next < 0:
			continue
		if int(tm._edges[a_e].get("oneway", 0)) != 0 or int(tm._edges[b_e].get("oneway", 0)) != 0:
			continue
		# Turn across: from a_prev onto whichever b end is on the far side.
		var to := b_next if tm._turns_far(a_prev, nid, b_next) else (b_prev if tm._turns_far(a_prev, nid, b_prev) else -1)
		if to < 0:
			continue
		var car := _car(tm, a_prev, nid, to)
		var oncoming := tm._flat_dir(a_next, nid)
		tm._approach = {nid: [[null, a_e, -1, 30.0, 13.0, oncoming]]}
		var r := tm._must_give_way(car, nid, a_e, 1, 1, 10.0, true)
		tm._approach = {nid: [[null, a_e, -1, 30.0, 13.0, oncoming]]}
		var straight := _car(tm, a_prev, nid, a_next)
		var r2 := tm._must_give_way(straight, nid, a_e, 1, 1, 10.0, true)
		print("signal %d: turning across oncoming player -> '%s', going straight -> '%s'" % [nid, r, r2])
		_check(r == "oncoming", "a car turning across waits for oncoming traffic, at a green light too")
		_check(r2 == "", "a car going straight does not")
		tested_left = true
		break
	_check(tested_left, "found a signal to test a left turn at")
	# 3. All-way stop: the player is already waiting at its line.
	var tested_all := false
	for nid: int in tm._controls:
		var c: Dictionary = tm._controls[nid]
		if str(c.get("stop", "")) != "all":
			continue
		var ways: Array = tm._ways_at_node.get(nid, [])
		if ways.size() != 2:
			continue
		var a_e: int = ways[0]
		var b_e: int = ways[1]
		var a_prev := _neighbour(tm, a_e, nid, -1)
		var a_next := _neighbour(tm, a_e, nid, 1)
		var b_prev := _neighbour(tm, b_e, nid, -1)
		if a_prev < 0 or a_next < 0 or b_prev < 0:
			continue
		var car := _car(tm, a_prev, nid, a_next)
		tm._approach = {nid: [[null, b_e, 1, 4.0, 0.0, tm._flat_dir(b_prev, nid)]]}
		var r := tm._must_give_way(car, nid, a_e, 1, 1, 12.0, false)
		print("all-way stop %d: player waiting at the line -> '%s'" % [nid, r])
		_check(r == "your turn", "at an all-way stop a car lets the waiting player go first")
		tested_all = true
		break
	if not tested_all:
		print("(no all-way stop with two ways in this city; skipped)")
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(1 if _fails > 0 else 0)
