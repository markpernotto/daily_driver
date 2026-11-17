extends SceneTree
## Headless: the upcoming cross-street list on a known stretch. `-- --city bend`: southbound
## on Northwest Wall Street from Greenwood, the list must name Oregon Avenue (both sides),
## then Minnesota Avenue (OSM has it on the left only there), then Franklin Avenue with its
## traffic light, distances increasing.


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	var fails := 0
	Session.city = _arg("--city", "bend")
	var tw := TileWorld.new()
	root.add_child(tw)
	await process_frame
	var g := RoadGraph.new(tw.meta["graph"])
	var cs := CrossStreets.new()
	cs.setup(tw, g)
	if Session.city == "bend":
		# Just south of Greenwood on the one-way Wall Street, heading along it (south-west).
		var a: Vector3 = g.nodes[9713515084]
		var b: Vector3 = g.nodes[7539408201]
		var t0 := Time.get_ticks_msec()
		var list := cs.upcoming(a.lerp(b, 0.3), (b - a).normalized())
		var ms := Time.get_ticks_msec() - t0
		print(CrossStreets.text(list, "imperial"))
		print("%d entries in %d ms" % [list.size(), ms])
		var want := ["Northwest Oregon Avenue", "Northwest Minnesota Avenue", "Northwest Franklin Avenue"]
		var sides := ["both", "left", "both"]
		if list.size() != want.size():
			printerr("FAIL: expected %d entries" % want.size())
			fails += 1
		for i in mini(list.size(), want.size()):
			var en: Dictionary = list[i]
			if str(en["name"]) != want[i]:
				printerr("FAIL: entry %d is %s, wanted %s" % [i, en["name"], want[i]])
				fails += 1
			if str(en["side"]) != sides[i]:
				printerr("FAIL: %s should be %s, got %s" % [en["name"], sides[i], en["side"]])
				fails += 1
			if i > 0 and float(en["distance_m"]) <= float((list[i - 1] as Dictionary)["distance_m"]):
				printerr("FAIL: distances not increasing at %d" % i)
				fails += 1
		if list.size() == 3 and not bool((list[2] as Dictionary)["light"]):
			printerr("FAIL: Franklin Avenue should show its traffic light")
			fails += 1
		if list.size() > 0 and (float((list[0] as Dictionary)["distance_m"]) < 50.0 or float((list[0] as Dictionary)["distance_m"]) > 90.0):
			printerr("FAIL: Oregon Avenue distance off: %.0f m" % float((list[0] as Dictionary)["distance_m"]))
			fails += 1
		# Facing the wrong way on the one-way: nothing is reachable, so nothing is listed.
		var back := cs.upcoming(a.lerp(b, 0.3), (a - b).normalized())
		if not back.is_empty():
			printerr("FAIL: wrong-way list should be empty, got %d" % back.size())
			fails += 1
		# Off the network: empty.
		if not cs.upcoming(Vector3(a.x + 500.0, a.y, a.z + 500.0), Vector3.FORWARD).is_empty():
			printerr("FAIL: far off the road should list nothing")
			fails += 1
	# Every spawn point in the city: must not throw, and the walk must stay quick.
	var t1 := Time.get_ticks_msec()
	var n := 0
	for sp: Dictionary in tw.spawns():
		var p: Array = sp["position"]
		var pos := Vector3(p[0], p[1], p[2])
		var hit := tw.nearest_edge(pos)
		if hit.is_empty():
			continue
		cs.upcoming(pos, hit["dir"])
		n += 1
	print("%d spawn points walked in %d ms" % [n, Time.get_ticks_msec() - t1])
	print("PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(1 if fails > 0 else 0)
