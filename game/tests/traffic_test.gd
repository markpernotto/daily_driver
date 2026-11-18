extends SceneTree
## Headless: traffic spawns around the player, drives on the roads, keeps spacing, and
## careful drivers never cross a stop line on red. `-- --city bend`.

var _fails := 0


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		printerr("FAIL: " + msg)


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get_node("TileWorld")
	var car: CarController = world.get_node("Car")
	var traffic: TrafficManager = world.get("_traffic")
	var sig: TrafficSignals = world.get("_signals")
	traffic.set_density(1)  # light: 10 cars
	traffic.set_skill(0)    # all careful
	for i in 180:
		await physics_frame
	print("preset '%s': %d cars after 2 s" % [traffic.preset_name, traffic.cars.size()])
	_check(traffic.cars.size() >= 8, "cars spawned near the player")
	var moved := {}
	var start_pos := {}
	for c in traffic.cars:
		start_pos[c.id] = c.global_position
	var red_crossings := 0
	var off_road := 0
	var wrong_side := 0
	var too_close := 0
	var max_over := 0.0
	var last_line: Dictionary = {}  # car id → last signed distance to the next stop line
	for tick in 90 * 25:
		await physics_frame
		# Stop-line crossings every tick, the rest every 9th.
		for c in traffic.cars:
			if sig != null and c.edge_index >= 0 and c.seg + 1 < c.path.size():
				var nid := c.path[c.seg + 1]
				var phase := sig.phase_for(nid, c.edge_index, c.edge_dir)
				if phase >= 0:
					var npos: Vector3 = traffic.graph.nodes[nid]
					var d: float = (npos - c.global_position).dot(c.heading) - traffic.config.stop_line_m
					var prev: float = last_line.get(c.id, INF)
					if prev != INF and prev > 0.0 and d <= 0.0 and sig.state(nid, phase) == TrafficSignals.RED:
						var half := sig.config.green_s + sig.config.yellow_s + sig.config.all_red_s
						var red_for := half - sig.time_left(nid, phase)  # time since this phase's red began
						if red_for > 0.3:
							red_crossings += 1
							print("  red crossing: car %d at node %d, red for %.1f s, speed %.1f" % [c.id, nid, red_for, c.speed])
					last_line[c.id] = d
				else:
					last_line.erase(c.id)
		if tick % 9 != 0:
			continue
		for c in traffic.cars:
			if c.edge_index < 0:
				continue
			var hit := tw.nearest_edge(c.global_position)
			# Off road: outside the nearest road and outside the car's own road (a car in the
			# kerb lane of a wide road can be nearer a driveway's centreline than its own).
			var own_hit := tw._nearest_on_edge(traffic._edges[c.edge_index], c.global_position)
			var on_own := float(own_hit.get("distance", INF)) <= float(traffic._edges[c.edge_index]["width_m"]) * 0.5 + 1.0
			if not hit.is_empty() and not on_own and float(hit["distance"]) > float(hit["edge"]["width_m"]) * 0.5 + 1.0:
				off_road += 1
				var mine: Dictionary = traffic._edges[c.edge_index]
				print("  off road: car %d %.1f m from %s %s (%.1f m wide), on its path %s %s (%.1f m wide, %s lanes, oneway %s) at %s" % [
					c.id, float(hit["distance"]), hit["edge"].get("highway", ""), hit["edge"].get("name", ""), float(hit["edge"]["width_m"]),
					mine.get("highway", ""), mine.get("name", ""), float(mine.get("width_m", 0)), str(mine.get("lanes")), str(mine.get("oneway")), str(c.global_position.round())])
			# On a two-way road the car must be on the city's side of the centre line.
			# Only judged against the car's own edge, well aligned with it, so a nearby
			# cross street at a junction cannot be mistaken for the car's centre line.
			var own := not hit.is_empty() and int(hit["edge"]["id"]) == int(traffic._edges[c.edge_index]["id"])
			if own and int(hit["edge"].get("oneway", 0)) == 0 and c.speed > 1.0 and absf((hit["dir"] as Vector3).dot(c.heading)) > 0.95:
				var kerb: Vector3 = (hit["dir"] as Vector3).cross(Vector3.UP)
				if (hit["dir"] as Vector3).dot(c.heading) < 0.0:
					kerb = -kerb
				kerb *= tw.side_sign()
				var side_m := (c.global_position - (hit["point"] as Vector3)).dot(kerb)
				if side_m < -0.3:
					wrong_side += 1
					print("  wrong side: car %d %.1f m past the centre of %s (%s lanes, %.1f m wide), segment %d of %d" % [
						c.id, -side_m, hit["edge"].get("name", ""), str(hit["edge"].get("lanes")), float(hit["edge"]["width_m"]), c.seg, c.path.size()])
			var limit := float(tw.meta["graph"]["edges"][c.edge_index].get("maxspeed_mps", 11.0))
			max_over = maxf(max_over, c.speed - limit * c.speed_factor)
			for o in traffic.cars:
				if o != c and o.global_position.distance_to(c.global_position) < 1.5:
					too_close += 1
	var n_moved := 0
	for c in traffic.cars:
		if start_pos.has(c.id) and c.global_position.distance_to(start_pos[c.id]) > 20.0:
			n_moved += 1
	print("after 25 s: %d cars, %d of the originals moved > 20 m, off-road samples %d, red crossings %d, overlap samples %d, max over own target %.1f m/s" % [traffic.cars.size(), n_moved, off_road, red_crossings, too_close, max_over])
	_check(n_moved >= 3, "cars drive")
	_check(off_road == 0, "cars stay on the road")
	print("  wrong-side samples: %d (city drives on the %s)" % [wrong_side, "left" if tw.side_sign() < 0.0 else "right"])
	_check(wrong_side == 0, "cars keep to the city's side of the road")
	_check(red_crossings == 0, "careful drivers stop for red")
	_check(too_close == 0, "cars do not overlap")
	# A car entering a slower road sheds speed at its braking rate, so a brief overshoot
	# is expected; a runaway is not.
	_check(max_over < 4.0, "no car runs away past its speed target")
	# Cut in: park the player 14 m ahead of a moving car, in its lane, facing the same way.
	# The victim must be on a straight run so the spot 14 m ahead is on its path.
	var victim: TrafficCar = null
	var spot := Vector3.ZERO
	for c in traffic.cars:
		if c.speed > 5.0:
			var ahead: Variant = _point_along(c, 14.0)
			if ahead != null and _straight_for(c, 30.0):
				victim = c
				spot = ahead
				break
	if victim == null:
		printerr("FAIL: no moving car on a straight to test the cut-in against")
		_fails += 1
	else:
		car.reset_to(Transform3D(Basis.looking_at(victim.heading, Vector3.UP), spot))
		car.input.throttle = 0.0
		car.input.brake = 1.0
		var closest := INF
		for i in 90 * 8:  # a 60 mph grid road needs longer to come to rest than a 25 mph street
			await physics_frame
			closest = minf(closest, victim.global_position.distance_to(car.global_position))
		print("cut-in: car behind now at %.1f m/s, closest approach %.1f m" % [victim.speed, closest])
		_check(victim.speed < 1.0, "car stops behind the parked player")
		_check(closest > 3.0, "car does not hit the parked player")
	print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)


## Point `d` m ahead of the car along its own path, or null if the path ends first.
func _point_along(c: TrafficCar, d: float) -> Variant:
	var pos := c.position_on_path()
	var k := c.seg + 1
	while k < c.path_pts.size():
		var nxt := c.path_pts[k]
		var seg := pos.distance_to(nxt)
		if seg >= d:
			return pos.lerp(nxt, d / maxf(seg, 0.001))
		d -= seg
		pos = nxt
		k += 1
	return null


## True when every path segment within `d` m ahead stays within 15 degrees of the heading.
func _straight_for(c: TrafficCar, d: float) -> bool:
	var pos := c.position_on_path()
	var k := c.seg + 1
	while k < c.path_pts.size() and d > 0.0:
		var seg := c.path_pts[k] - pos
		seg.y = 0.0
		if seg.length() > 0.5 and rad_to_deg(seg.angle_to(c.heading)) > 15.0:
			return false
		d -= seg.length()
		pos = c.path_pts[k]
		k += 1
	return d <= 0.0
