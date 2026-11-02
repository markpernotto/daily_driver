extends SceneTree
## Headless: build the road graph of a city, route between two streets, check the path and
## the instructions. `-- --city bend`.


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
	var t0 := Time.get_ticks_msec()
	var g := RoadGraph.new(tw.meta["graph"])
	print("graph: %d nodes, %d with links, built in %d ms" % [g.nodes.size(), g.adjacency.size(), Time.get_ticks_msec() - t0])
	var a := tw.spawn_transform(tw.default_spawn()).origin
	var b_idx := tw.find_spawn(_arg("--to", ""))
	var b := tw.spawn_transform(b_idx).origin
	print("from %s to %s (%s), straight line %.0f m" % [a, b, tw.spawns()[b_idx]["name"], a.distance_to(b)])
	t0 = Time.get_ticks_msec()
	var na := g.nearest_node(a)
	var nb := g.nearest_node(b)
	var path := g.route(na, nb)
	print("route: %d nodes in %d ms" % [path.size(), Time.get_ticks_msec() - t0])
	if path.size() < 2:
		printerr("FAIL: no route")
		fails += 1
	else:
		var length := 0.0
		for i in range(path.size() - 1):
			length += (g.nodes[path[i]] as Vector3).distance_to(g.nodes[path[i + 1]])
		print("route length %.0f m" % length)
		if length < a.distance_to(b) * 0.9:
			printerr("FAIL: route shorter than straight line")
			fails += 1
	# Navigator end to end on a stand-in car.
	var car := Node3D.new()
	root.add_child(car)
	car.global_position = a
	var nav := Navigator.new()
	root.add_child(nav)
	nav.setup(tw, car)
	if nav.has_destination():
		printerr("FAIL: free drive should be the default")
		fails += 1
	nav.pick_destination()
	print("destination: %s, instruction after setup: '%s'" % [nav.destination_name, nav.instruction])
	if nav.destination_name == "":
		printerr("FAIL: no destination picked")
		fails += 1
	for i in 3:
		await process_frame
		await create_timer(0.3).timeout
	print("instruction: '%s', remaining %.0f m" % [nav.instruction, nav.remaining_m])
	if nav.instruction == "" or nav.remaining_m <= 0.0:
		printerr("FAIL: no instruction")
		fails += 1
	print("PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)
