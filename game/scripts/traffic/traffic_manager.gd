class_name TrafficManager
extends Node3D
## Spawns and drives the other cars on the road graph around the player (scripted, offline). Each car follows its
## lane along a path of graph nodes, obeys lights, stop signs, yields and roundabout
## entries, keeps a headway to the car (or player) ahead, and waits its turn at
## uncontrolled junctions. Density and the share of erratic drivers come from
## TrafficConfig presets.

## The frame rate guard thinned the traffic to this many cars.
signal thinned(cars: int)

const UP := Vector3.UP

var config: TrafficConfig
var world: TileWorld
var graph: RoadGraph
var signals: TrafficSignals
var player: Node3D
var cars: Array[TrafficCar] = []
var preset_name: String = ""
var skill_name: String = ""

var _edges: Array = []
var _edge_by_osm: Dictionary = {}
var _controls: Dictionary = {}        # node id → control dict (stop / give_way)
var _ways_at_node: Dictionary = {}    # node id → Array of edge indices
var _restrictions_from: Dictionary = {}
var _drivable: Dictionary = {}        # edge index → true
var _edge_cum: Dictionary = {}        # edge index → PackedFloat32Array cumulative length
var _claims: Dictionary = {}          # node id → car id
var _claim_since: Dictionary = {}     # node id → seconds when the claim was taken
var _lanes: Dictionary = {}           # "edge_dir" → Array of [t, car or null(player), speed]
var _player_lane: Dictionary = {}
## node id → Array of approaches [car or null (player), edge, dir, metres to the node
## (negative: past it, still inside), speed, flat heading], rebuilt with the lane index.
var _approach: Dictionary = {}
## "node_edge_dir" → true for every approach to a junction that has a stop or yield sign:
## at the junction itself, or (as most OSM stop signs are mapped) on the way a few metres
## before it.
var _controlled: Dictionary = {}
var _next_id := 1
var _rng := RandomNumberGenerator.new()
var _spawn_timer := 0.0
var _target_cars := 0
## Spawn ring and despawn distance for the current preset (a preset may pack its cars into
## a smaller area than the config's defaults: city-centre density).
var _spawn_r := 450.0
var _despawn_r := 650.0
var _min_spawn := 130.0
var _erratic_share := 0.0
var _tick := 0
var _busy_usec := 0
var _busy_ticks := 0
var _low_fps_windows := 0
## -1 when the frame rate guard has not stepped in.
var thinned_to := -1
## Set by the drive scene: the headset thins on `throttle_below_fps_xr`.
var in_headset := false


func setup(tile_world: TileWorld, road_graph: RoadGraph, traffic_signals: TrafficSignals, driver: Node3D, cfg: TrafficConfig) -> void:
	world = tile_world
	graph = road_graph
	signals = traffic_signals
	player = driver
	config = cfg
	_rng.randomize()
	var g: Dictionary = world.meta.get("graph", {})
	_edges = g.get("edges", [])
	for i in _edges.size():
		var e: Dictionary = _edges[i]
		_edge_by_osm[int(e["id"])] = i
		if str(e.get("highway", "")) in config.drive_classes and e["points"].size() >= 2:
			_drivable[i] = true
		for n in e["nodes"]:
			var key := int(n)
			if not _ways_at_node.has(key):
				_ways_at_node[key] = []
			(_ways_at_node[key] as Array).append(i)
	for c: Dictionary in g.get("controls", []):
		var t := str(c.get("type", ""))
		if t == "stop" or t == "give_way":
			_controls[int(c["node"])] = c
	_link_controls()
	for r: Dictionary in g.get("restrictions", []):
		var frm := int(r.get("from_way", -1))
		if not _restrictions_from.has(frm):
			_restrictions_from[frm] = []
		(_restrictions_from[frm] as Array).append(r)
	set_density(config.density_index)
	set_skill(config.skill_index)
	set_solid(config.solid)


func set_density(index: int) -> void:
	config.density_index = posmod(index, config.density_presets.size())
	var p: Dictionary = config.density_presets[config.density_index]
	preset_name = str(p["name"])
	_target_cars = int(p["cars"])
	_spawn_r = float(p.get("spawn_radius_m", config.spawn_radius_m))
	_despawn_r = _spawn_r + (config.despawn_radius_m - config.spawn_radius_m)
	_min_spawn = minf(float(p.get("min_spawn_m", config.min_spawn_distance_m)), _spawn_r * 0.8)
	thinned_to = -1
	_low_fps_windows = 0
	if _target_cars == 0:
		for c in cars:
			c.queue_free()
		cars.clear()


func set_skill(index: int) -> void:
	config.skill_index = posmod(index, config.skill_presets.size())
	var p: Dictionary = config.skill_presets[config.skill_index]
	skill_name = str(p["name"])
	_erratic_share = float(p["erratic"])
	for c in cars:
		_give_personality(c)


## Solid cars collide with the player (layer 2 in the player's mask).
func set_solid(on: bool) -> void:
	config.solid = on
	if player is PhysicsBody3D:
		(player as PhysicsBody3D).set_collision_mask_value(2, on)


## Back to traffic.tres as saved (a new driver starts on the default traffic, whatever the
## last one switched to: the loaded config is shared and outlives the scene).
func reset_to_defaults() -> void:
	var saved := ResourceLoader.load(config.resource_path, "", ResourceLoader.CACHE_MODE_IGNORE) as TrafficConfig
	if saved == null:
		return
	set_density(saved.density_index)
	set_skill(saved.skill_index)
	set_solid(saved.solid)


func cycle_density() -> String:
	set_density(config.density_index + 1)
	return preset_name


func cycle_skill() -> String:
	set_skill(config.skill_index + 1)
	return skill_name


func describe() -> String:
	var name := preset_name if thinned_to < 0 else "%s thinned to %d" % [preset_name, thinned_to]
	return "%s, %s, %s" % [name, skill_name, "solid" if config.solid else "ghost"]


## Physics ticks between one car's decisions.
func think_every() -> int:
	return maxi(1, roundi(float(Engine.physics_ticks_per_second) / maxf(config.think_hz, 1.0)))


## Average milliseconds this manager spent per physics tick since the last call.
func busy_ms() -> float:
	var ms := 0.001 * _busy_usec / _busy_ticks if _busy_ticks > 0 else 0.0
	_busy_usec = 0
	_busy_ticks = 0
	return ms


## Frame rate guard, fed by DriveTelemetry: two low samples in a row thin the traffic.
func on_fps(fps: float) -> void:
	var floor_fps := config.throttle_below_fps_xr if in_headset else config.throttle_below_fps
	if fps >= floor_fps or _target_cars <= config.throttle_min_cars:
		_low_fps_windows = 0
		return
	_low_fps_windows += 1
	if _low_fps_windows < 2:
		return
	_low_fps_windows = 0
	_target_cars = maxi(config.throttle_min_cars, int(_target_cars * config.throttle_factor))
	thinned_to = _target_cars
	print("traffic: %.0f fps, thinned to %d cars" % [fps, _target_cars])
	thinned.emit(_target_cars)


# ---------------------------------------------------------------- spawning

func _physics_process(delta: float) -> void:
	if player == null or not player.is_inside_tree() or not config.enabled:
		return
	var t0 := Time.get_ticks_usec()
	_spawn_timer -= delta
	if _spawn_timer <= 0.0:
		_spawn_timer = 0.3
		_maintain_population()
	# Decisions run at think_hz per car, staggered by id so every tick does a share of
	# them; the lane index they read is rebuilt at the same rate. Movement is every tick.
	_tick += 1
	var every := think_every()
	if _tick % every == 0:
		_index_lanes()
	var dt_think := delta * every
	for car in cars:
		if (car.id + _tick) % every == 0:
			_think(car, dt_think)
		_move(car, delta)
	_busy_usec += Time.get_ticks_usec() - t0
	_busy_ticks += 1


func _maintain_population() -> void:
	var p := player.global_position
	for i in range(cars.size() - 1, -1, -1):
		var c := cars[i]
		var d := c.global_position.distance_to(p)
		var stuck := c.stuck_s > config.stuck_despawn_s and not c.waiting_red and d > 40.0
		if d > _despawn_r or d < config.player_clear_m or c.age > 600.0 or stuck:
			_release_claim(c)
			c.queue_free()
			cars.remove_at(i)
	# Thinned by the frame rate guard: the farthest cars go first.
	if cars.size() > _target_cars:
		cars.sort_custom(func(a: TrafficCar, b: TrafficCar) -> bool:
			return a.global_position.distance_squared_to(p) < b.global_position.distance_squared_to(p))
		while cars.size() > _target_cars:
			var far: TrafficCar = cars.pop_back()
			_release_claim(far)
			far.queue_free()
	var tries := 0
	while cars.size() < _target_cars and tries < 6:
		tries += 1
		var car := _spawn_one(p)
		if car:
			cars.append(car)


## Drivable edges whose bucket cells lie within the spawn radius of a point.
func _edges_near(center: Vector3) -> PackedInt32Array:
	var out := PackedInt32Array()
	var cell := TileWorld.GRID_CELL_M
	var reach := ceili(_spawn_r / cell)
	var cx := floori(center.x / cell)
	var cz := floori(center.z / cell)
	var seen := {}
	for dx in range(-reach, reach + 1):
		for dz in range(-reach, reach + 1):
			for ei in world._edge_cells.get("%d_%d" % [cx + dx, cz + dz], PackedInt32Array()):
				if _drivable.has(ei) and not seen.has(ei):
					seen[ei] = true
					out.append(ei)
	return out


func _spawn_one(center: Vector3) -> TrafficCar:
	var near := _edges_near(center)
	if near.is_empty():
		return null
	for attempt in 25:
		var ei: int = near[_rng.randi_range(0, near.size() - 1)]
		var e: Dictionary = _edges[ei]
		var pts: Array = e["points"]
		var i := _rng.randi_range(0, pts.size() - 2)
		var a := _pt(pts[i])
		var b := _pt(pts[i + 1])
		var mid := a.lerp(b, _rng.randf())
		var d := mid.distance_to(center)
		if d > _spawn_r or d < _min_spawn:
			continue
		var oneway := int(e.get("oneway", 0))
		var dir := 1
		if oneway == -1 or (oneway == 0 and _rng.randf() < 0.5):
			dir = -1
		var nodes: Array = e["nodes"]
		var n0 := int(nodes[i] if dir == 1 else nodes[i + 1])
		var n1 := int(nodes[i + 1] if dir == 1 else nodes[i])
		if not (graph.nodes.has(n0) and graph.nodes.has(n1)):
			continue
		# Keep a gap from cars already there.
		var crowded := false
		for c in cars:
			if c.global_position.distance_to(mid) < 12.0:
				crowded = true
				break
		if crowded:
			continue
		var car := TrafficCar.new()
		car.id = _next_id
		_next_id += 1
		_give_personality(car)
		car.collision_layer = 2
		car.collision_mask = 0
		car.build(_random_color(), config.car_length_m, config.car_width_m, 1.45)
		car.path = PackedInt64Array([n0, n1])
		add_child(car)
		_extend_path(car)
		_rebuild_lane_points(car)
		car.seg = 0
		var frac := (a.lerp(b, 0.0)).distance_to(mid) / maxf(a.distance_to(b), 0.01)
		car.s = (frac if dir == 1 else 1.0 - frac) * car.seg_len()
		var limit := float(e.get("maxspeed_mps", 11.0))
		car.speed = minf((limit * car.speed_factor + car.over_mps) * 0.7, config.max_speed_mps)
		_place(car, 0.0)
		return car
	return null


func _give_personality(car: TrafficCar) -> void:
	car.erratic = _rng.randf() < _erratic_share
	if car.erratic:
		car.speed_factor = _rng.randf_range(config.erratic_speed_factor.x, config.erratic_speed_factor.y)
		car.gap_s = config.erratic_gap_s
		car.rolling_stops = _rng.randf() < config.rolling_stop_prob
		car.runs_fresh_red = _rng.randf() < 0.5
		car.signals_turns = _rng.randf() > config.no_signal_prob
		car.wobble = config.wobble_m * _rng.randf()
		car.brake_check_t = _rng.randf_range(10.0, config.brake_check_every_s)
		car.over_mps = _rng.randf_range(config.erratic_over_mph.x, config.erratic_over_mph.y) * 0.44704
	else:
		car.over_mps = _rng.randf_range(config.careful_over_mph.x, config.careful_over_mph.y) * 0.44704
		car.speed_factor = _rng.randf_range(config.careful_speed_factor.x, config.careful_speed_factor.y)
		car.gap_s = config.follow_gap_s


func _random_color() -> Color:
	const PALETTE := [Color(0.85, 0.85, 0.88), Color(0.15, 0.15, 0.17), Color(0.6, 0.6, 0.63), Color(0.55, 0.1, 0.1), Color(0.1, 0.25, 0.55), Color(0.2, 0.4, 0.25), Color(0.75, 0.65, 0.4)]
	return PALETTE[_rng.randi_range(0, PALETTE.size() - 1)]


# ---------------------------------------------------------------- paths

static func _pt(p: Array) -> Vector3:
	return Vector3(p[0], p[1], p[2])


func _edge_between(a: int, b: int) -> int:
	return graph.edge_between(a, b)


## Where the segment a→b sits in an edge's node list: [index of a, direction] with
## direction +1 when b follows a in the list, -1 when it precedes it. Scans every
## occurrence, since a roundabout is a closed loop whose first node is also its last and
## a cul-de-sac bulb repeats nodes too; `find` would pick the wrong one there.
func _segment_on_edge(ei: int, a: int, b: int) -> Array:
	var nodes: Array = _edges[ei]["nodes"]
	for i in range(nodes.size() - 1):
		if int(nodes[i]) == a and int(nodes[i + 1]) == b:
			return [i, 1]
	for i in range(nodes.size() - 1):
		if int(nodes[i]) == b and int(nodes[i + 1]) == a:
			return [i + 1, -1]
	return [maxi(nodes.find(a), 0), 1]


## Direction of travel along an edge's node order: +1 if b follows a.
func _dir_on_edge(ei: int, a: int, b: int) -> int:
	return _segment_on_edge(ei, a, b)[1]


func _extend_path(car: TrafficCar) -> void:
	var guard := 0
	while car.path.size() - car.seg < 8 and guard < 12:
		guard += 1
		var last := car.path[car.path.size() - 1]
		var prev := car.path[car.path.size() - 2] if car.path.size() >= 2 else -1
		var nxt := _choose_next(prev, last)
		if nxt < 0:
			break
		car.path.append(nxt)


func _choose_next(prev: int, node: int) -> int:
	var links: Array = graph.adjacency.get(node, [])
	if links.is_empty():
		return -1
	var in_dir := Vector3.ZERO
	var node_pos: Vector3 = graph.nodes[node]
	if prev >= 0:
		var prev_pos: Vector3 = graph.nodes[prev]
		in_dir = node_pos - prev_pos
		in_dir.y = 0.0
		in_dir = in_dir.normalized()
	var from_edge := _edge_between(prev, node) if prev >= 0 else -1
	var options := []  # [node, weight]
	for link: Array in links:
		var nb: int = link[0]
		var ei: int = link[1]
		if not _drivable.has(ei):
			continue
		if nb == prev and links.size() > 1:
			continue  # no U-turns unless it's a dead end
		if from_edge >= 0 and _turn_forbidden(from_edge, node, ei):
			continue
		var nb_pos: Vector3 = graph.nodes[nb]
		var out_dir: Vector3 = nb_pos - node_pos
		out_dir.y = 0.0
		out_dir = out_dir.normalized()
		var angle := absf(in_dir.angle_to(out_dir)) if prev >= 0 else 0.0
		# Straight on is favoured; a highway class keeps its traffic.
		var w := 1.0 + 3.0 * maxf(0.0, 1.0 - angle / (PI * 0.5))
		if from_edge >= 0 and str(_edges[ei].get("highway", "")) == str(_edges[from_edge].get("highway", "")):
			w += 0.5
		options.append([nb, w])
	if options.is_empty():
		return prev if prev >= 0 else -1
	var total := 0.0
	for o in options:
		total += o[1]
	var pick := _rng.randf() * total
	for o in options:
		pick -= o[1]
		if pick <= 0.0:
			return o[0]
	return options[options.size() - 1][0]


func _turn_forbidden(from_edge: int, via: int, to_edge: int) -> bool:
	var from_id := int(_edges[from_edge]["id"])
	var to_id := int(_edges[to_edge]["id"])
	for r: Dictionary in _restrictions_from.get(from_id, []):
		if int(r.get("via_node", -1)) != via:
			continue
		var kind := str(r.get("kind", ""))
		var r_to := int(r.get("to_way", -1))
		if kind.begins_with("no_") and r_to == to_id:
			return true
		if kind.begins_with("only_") and r_to != to_id:
			return true
	return false


## Lane-offset points for every node of the path, in the middle of a lane between the
## painted lines (`TileWorld.lane_offset`): the kerb lane, or the innermost lane going this
## way when the edge ends in a turn toward the far side (a left turn in the US) of at least
## `far_lane_turn_deg`. Each corner sits where the two lane lines cross. Points the car is
## already driving toward stay put; only the path ahead is laid out again.
func _rebuild_lane_points(car: TrafficCar) -> void:
	var n := car.path.size()
	var keep := clampi(mini(car.path_pts.size() - 1, car.seg + 2), 0, n)
	car.path_pts.resize(n)
	if n < 2:
		if n == 1:
			car.path_pts[0] = graph.nodes[car.path[0]]
		return
	# Per segment: its edge and lane, walked back from the end so each edge knows its exit turn.
	var lo := maxi(0, keep - 1)
	var seg_edge := PackedInt32Array()
	var seg_lane := PackedInt32Array()
	var seg_along := PackedByteArray()
	seg_edge.resize(n - 1)
	seg_lane.resize(n - 1)
	seg_along.resize(n - 1)
	var far_exit := false
	for a in range(n - 2, lo - 1, -1):
		var ei := _edge_between(car.path[a], car.path[a + 1])
		seg_edge[a] = ei
		seg_along[a] = 1 if ei < 0 or _dir_on_edge(ei, car.path[a], car.path[a + 1]) >= 0 else 0
		if a == n - 2 or seg_edge[a + 1] != ei:
			far_exit = a < n - 2 and _turns_far(car.path[a], car.path[a + 1], car.path[a + 2])
		seg_lane[a] = 99 if far_exit else 0
	for i in range(keep, n):
		var a := mini(i, n - 2)
		var d_out := _flat_dir(car.path[a], car.path[a + 1])
		var o_out := _lane_off(seg_edge[a], seg_lane[a], seg_along[a] == 1)
		var node_pos: Vector3 = graph.nodes[car.path[i]]
		var r_out := d_out.cross(UP) * world.side_sign()  # the kerb side of travel
		if i == 0 or i == n - 1:
			car.path_pts[i] = node_pos + r_out * o_out
			continue
		# Interior node: where the incoming lane line meets the outgoing one, so a bend or a
		# turn keeps the lane right up to the corner (offsetting only along the outgoing
		# road put the corner point on the incoming road's centreline).
		var d_in := _flat_dir(car.path[i - 1], car.path[i])
		var o_in := _lane_off(seg_edge[i - 1], seg_lane[i - 1], seg_along[i - 1] == 1)
		var r_in := d_in.cross(UP) * world.side_sign()
		var den := d_in.dot(r_out)
		var limit := 1.5 * maxf(absf(o_in), absf(o_out))
		if absf(den) < 0.17:  # within about 10 degrees of straight (or a U-turn): blend
			car.path_pts[i] = node_pos + (r_in * o_in + r_out * o_out) * 0.5
			continue
		var t := clampf((o_out - o_in * r_in.dot(r_out)) / den, -limit, limit)
		car.path_pts[i] = node_pos + r_in * o_in + d_in * t


func _lane_off(ei: int, lane: int, along: bool) -> float:
	return world.lane_offset(_edges[ei], lane, along) if ei >= 0 else 0.0


func _flat_dir(from_node: int, to_node: int) -> Vector3:
	var d: Vector3 = (graph.nodes[to_node] as Vector3) - (graph.nodes[from_node] as Vector3)
	d.y = 0.0
	return d.normalized() if d.length_squared() > 0.0001 else Vector3.FORWARD


## Whether the path turns toward the far side of the road (across oncoming traffic) at `via`.
func _turns_far(from_node: int, via: int, to_node: int) -> bool:
	var d_in := _flat_dir(from_node, via)
	var far := -d_in.cross(UP) * world.side_sign()
	return _flat_dir(via, to_node).dot(far) > sin(deg_to_rad(config.far_lane_turn_deg))


## Cumulative distances along an edge's own node list.
func _cum_for(ei: int) -> PackedFloat32Array:
	if _edge_cum.has(ei):
		return _edge_cum[ei]
	var pts: Array = _edges[ei]["points"]
	var cum := PackedFloat32Array()
	var total := 0.0
	cum.append(0.0)
	for i in range(1, pts.size()):
		total += _pt(pts[i - 1]).distance_to(_pt(pts[i]))
		cum.append(total)
	_edge_cum[ei] = cum
	return cum


## Travel coordinate t along the edge in the direction of travel (s_along metres past
## node a toward node b), and the edge length.
func _t_on_edge(ei: int, a: int, b: int, s_along: float) -> Vector2:
	var cum := _cum_for(ei)
	var seg_info := _segment_on_edge(ei, a, b)
	var ia: int = seg_info[0]
	var dir: int = seg_info[1]
	if ia < 0 or ia >= cum.size():
		return Vector2(0.0, 1.0)
	var length := cum[cum.size() - 1]
	var progress := cum[ia] + (s_along if dir == 1 else -s_along)
	return Vector2(progress if dir == 1 else length - progress, length)


# ---------------------------------------------------------------- lanes (who is ahead)

func _index_lanes() -> void:
	_lanes.clear()
	for car in cars:
		if car.path.size() < 2:
			continue
		var ei := _edge_between(car.path[car.seg], car.path[car.seg + 1])
		if ei < 0:
			continue
		var dir := _dir_on_edge(ei, car.path[car.seg], car.path[car.seg + 1])
		car.edge_index = ei
		car.edge_dir = dir
		var t := _t_on_edge(ei, car.path[car.seg], car.path[car.seg + 1], car.s)
		_lane_add("%d_%d" % [ei, dir], t.x, car, car.speed)
	_index_approaches()
	# The player is traffic too.
	_player_lane = {}
	var hit := world.nearest_edge(player.global_position)
	if not hit.is_empty() and float(hit["distance"]) < 6.0:
		var ei: int = _edge_by_osm.get(int(hit["edge"]["id"]), -1)
		if ei >= 0:
			var forward := -player.global_transform.basis.z
			var dir := 1 if (hit["dir"] as Vector3).dot(forward) >= 0.0 else -1
			# t: distance along the edge to the nearest point.
			var pts: Array = _edges[ei]["points"]
			var cum := _cum_for(ei)
			var best := 0.0
			var best_d := INF
			var q: Vector3 = hit["point"]
			for i in range(pts.size() - 1):
				var a := _pt(pts[i])
				var b := _pt(pts[i + 1])
				var ab := b - a
				var f := clampf((q - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
				var d := q.distance_squared_to(a + ab * f)
				if d < best_d:
					best_d = d
					best = cum[i] + f * ab.length()
			var length := cum[cum.size() - 1]
			var t := best if dir == 1 else length - best
			var sp: Variant = player.get("speed_mps")
			var pspeed: float = float(sp) if sp != null else 0.0
			_lane_add("%d_%d" % [ei, dir], t, null, absf(pspeed))
			_player_lane = {"edge": ei, "dir": dir, "t": t}
			# Junctions ahead of the player (and the one it is still crossing).
			var nodes: Array = _edges[ei]["nodes"]
			var flat := forward
			flat.y = 0.0
			flat = flat.normalized()
			var found := 0
			var order := range(nodes.size()) if dir == 1 else range(nodes.size() - 1, -1, -1)
			for i: int in order:
				var along: float = cum[i] if dir == 1 else length - cum[i]
				var d: float = along - t
				if d < -config.junction_inside_m:
					continue
				if d > config.give_way_look_m or found >= 2:
					break
				var nid := int(nodes[i])
				if (_ways_at_node.get(nid, []) as Array).size() >= 2:
					_approach_add(nid, [null, ei, dir, d, absf(pspeed), flat])
					found += 1


func _approach_add(nid: int, entry: Array) -> void:
	if not _approach.has(nid):
		_approach[nid] = []
	(_approach[nid] as Array).append(entry)


## Where every traffic car is heading: the next junctions on its path within
## `give_way_look_m`, and the one it is still inside.
func _index_approaches() -> void:
	_approach.clear()
	for car in cars:
		if car.path.size() < 2 or car.seg >= car.path.size() - 1:
			continue
		var behind := car.path[car.seg]
		if car.s < config.junction_inside_m and (_ways_at_node.get(behind, []) as Array).size() >= 2:
			_approach_add(behind, [car, car.edge_index, car.edge_dir, -car.s, car.speed, car.heading])
		var dist := car.seg_len() - car.s
		var k := car.seg + 1
		var found := 0
		while k < car.path.size() and dist < config.give_way_look_m and found < 2:
			var nid := car.path[k]
			if (_ways_at_node.get(nid, []) as Array).size() >= 2:
				var ei := _edge_between(car.path[k - 1], nid)
				var dir := _dir_on_edge(ei, car.path[k - 1], nid) if ei >= 0 else 1
				_approach_add(nid, [car, ei, dir, dist, car.speed, _flat_dir(car.path[k - 1], nid)])
				found += 1
			if k + 1 < car.path.size():
				dist += car.path_pts[k].distance_to(car.path_pts[k + 1])
			k += 1


## Ties each stop or yield sign to the junction approaches it guards (`_controlled`).
func _link_controls() -> void:
	for nid: int in _controls:
		var c: Dictionary = _controls[nid]
		for ei: int in _ways_at_node.get(nid, []):
			var nodes: Array = _edges[ei]["nodes"]
			var cum := _cum_for(ei)
			for i in nodes.size():
				if int(nodes[i]) != nid:
					continue
				for dir in [1, -1]:
					if not _control_applies(c, nid, ei, dir):
						continue
					# Walk on in the direction of travel to the junction the sign is for.
					var j := i
					while j >= 0 and j < nodes.size():
						var jid := int(nodes[j])
						if absf(cum[j] - cum[i]) > config.sign_to_junction_m:
							break
						if (_ways_at_node.get(jid, []) as Array).size() >= 2:
							_controlled["%d_%d_%d" % [jid, ei, dir]] = true
							break
						j += dir


func _is_controlled(nid: int, ei: int, dir: int) -> bool:
	return _controlled.has("%d_%d_%d" % [nid, ei, dir])


## Why `car`, approaching junction `nid` along edge `e_in`, must wait there, or "".
func _must_give_way(car: TrafficCar, nid: int, e_in: int, dir_in: int, k: int, dist_node: float, lit: bool) -> String:
	var me_ctrl := _is_controlled(nid, e_in, dir_in)
	var my_dir := _flat_dir(car.path[k - 1], nid)
	var across := k + 1 < car.path.size() and _turns_far(car.path[k - 1], nid, car.path[k + 1])
	var gap := config.give_way_gap_s * (config.erratic_gap_share if car.erratic else 1.0)
	for a: Array in _approach.get(nid, []):
		if a[0] == car:
			continue
		var heading: Vector3 = a[5]
		var same := heading.dot(my_dir)
		if same > 0.7:
			continue  # going my way: ahead of me or behind me, following handles it
		var a_dist: float = a[3]
		var a_speed: float = a[4]
		var moving := a_speed > 0.5
		var eta := INF
		if moving:
			eta = maxf(a_dist, 0.0) / a_speed
		var is_player: bool = a[0] == null
		if same < -0.7:
			# Oncoming: only a turn across its path waits for it.
			if across and eta < gap:
				return "oncoming"
			continue
		if lit:
			continue  # the lights decide crossing traffic
		if moving and a_dist < 0.0:
			return "junction busy"
		var a_ctrl := int(a[1]) >= 0 and _is_controlled(nid, int(a[1]), int(a[2]))
		if me_ctrl and not a_ctrl and eta < gap:
			return "cross traffic"
		if is_player and me_ctrl == a_ctrl and a_dist < config.junction_claim_m + config.stop_line_m:
			# Equal priority (all-way stop, unsigned junction): the player goes first when
			# it is closer, or already waiting at its line.
			if a_dist < dist_node or not moving:
				return "your turn"
	return ""


func _lane_add(key: String, t: float, car: TrafficCar, speed: float) -> void:
	if not _lanes.has(key):
		_lanes[key] = []
	(_lanes[key] as Array).append([t, car, speed])


## Gap (m) and speed of the nearest vehicle ahead on this edge/dir beyond t, else [INF, 0].
func _ahead_on(key: String, t: float, me: TrafficCar) -> Array:
	var best_gap := INF
	var best_speed := 0.0
	for entry: Array in _lanes.get(key, []):
		if entry[1] == me:
			continue
		var gap: float = entry[0] - t
		if gap > 0.0 and gap < best_gap:
			best_gap = gap
			best_speed = entry[2]
	return [best_gap, best_speed]


## Cars on roundabout edges within `radius` of an entry point that are heading for it:
## moving toward it, or stopped right at it. A car already past the entry, or queued and
## stopped further round, is no reason to wait.
func roundabout_cars_near(pos: Vector3, radius: float) -> int:
	var n := 0
	for car in cars:
		if car.edge_index >= 0 and bool(_edges[car.edge_index].get("roundabout", false)):
			var to_entry := pos - car.global_position
			var d := to_entry.length()
			if d < radius and to_entry.dot(car.heading) > 0.0 and (car.speed > 0.5 or d < config.roundabout_block_m):
				n += 1
	return n


## A claim whose holder has not moved for a while (queued behind something, or waiting
## on the car that waits on it) is let go so the junction cannot gridlock.
func _claim_stale(nid: int, holder_id: int) -> bool:
	var since: float = _claim_since.get(nid, Time.get_ticks_msec() / 1000.0)
	if Time.get_ticks_msec() / 1000.0 - since < config.junction_claim_timeout_s:
		return false
	for c in cars:
		if c.id == holder_id:
			return c.speed < 0.3
	return true


## Lower a car's target speed, remembering what for (HUD and tests).
static func _cap(car: TrafficCar, v: float, cap: float, why: String) -> float:
	if cap < v:
		car.why = why
		return cap
	return v


# ---------------------------------------------------------------- driving

## Decide the speed to aim for: limit, turns, lights, stops, roundabout gaps, junction
## turns, the car ahead, anything in the box ahead. `delta` is the time since this car
## last thought (think_every ticks), used by its timers.
func _think(car: TrafficCar, delta: float) -> void:
	if car.path.size() < 2 or car.seg >= car.path.size() - 1:
		return
	var ei := car.edge_index
	if ei < 0:
		ei = _edge_between(car.path[car.seg], car.path[car.seg + 1])
		car.edge_index = ei
	var e: Dictionary = _edges[ei] if ei >= 0 else {}
	var limit := float(e.get("maxspeed_mps", 11.0)) if ei >= 0 else 11.0
	var v_target := minf(limit * car.speed_factor + car.over_mps, config.max_speed_mps)
	car.why = "limit"
	var b := config.brake_mps2
	var now := Time.get_ticks_msec() / 1000.0
	# Look ahead node by node.
	var dist := car.seg_len() - car.s
	car.turn_dir = 0
	var lookahead := 90.0
	var k := car.seg + 1
	while k < car.path.size() and dist < lookahead:
		var nid := car.path[k]
		var e_in := _edge_between(car.path[k - 1], nid)
		var e_out := _edge_between(nid, car.path[k + 1]) if k + 1 < car.path.size() else -1
		var dir_in := _dir_on_edge(e_in, car.path[k - 1], nid) if e_in >= 0 else 1
		# Turn speed and blinkers.
		if e_out >= 0:
			var a := car.path_pts[k] - car.path_pts[k - 1]
			var c := car.path_pts[k + 1] - car.path_pts[k]
			a.y = 0.0
			c.y = 0.0
			if a.length_squared() > 0.01 and c.length_squared() > 0.01:
				var ang := rad_to_deg(a.signed_angle_to(c, UP))
				var v_turn := lerpf(limit, 3.5, clampf(absf(ang) / 90.0, 0.0, 1.0))
				v_target = _cap(car, v_target, _v_allowed(v_turn, dist, b), "turn")
				if absf(ang) > 30.0 and dist < 45.0 and car.turn_dir == 0:
					car.turn_dir = -1 if ang > 0.0 else 1
		# Stop lines and junctions are measured to the node itself: a corner point sits
		# where the lane lines cross, which can be metres past the node on a turn.
		var into := car.path_pts[k] - car.path_pts[k - 1]
		into.y = 0.0
		var past := 0.0
		if into.length_squared() > 0.0001:
			past = (car.path_pts[k] - (graph.nodes[nid] as Vector3)).dot(into.normalized())
		var dist_node := dist - past
		# Traffic signal.
		if signals != null and e_in >= 0:
			var phase := signals.phase_for(nid, e_in, dir_in)
			if phase >= 0:
				# The car's position is its middle: the front bumper stops at the line.
				var line := dist_node - _stop_back(nid, e_in) - config.car_length_m * 0.5
				# Past the line by more than 1 m the car is in the box and goes, unless it
				# crept over slowly: then it holds until green.
				if line > -1.0 or (line > -config.stop_line_m and car.speed < 1.5):
					var st := signals.state(nid, phase, now)
					var must_stop := st == TrafficSignals.RED
					if st == TrafficSignals.YELLOW:
						var can_stop := line > car.speed * car.speed / (2.0 * config.comfortable_brake_mps2)
						var can_clear := line < maxf(car.speed, 0.1) * (signals.time_left(nid, phase, now) - 0.3)
						must_stop = can_stop or not can_clear
					if must_stop and car.runs_fresh_red and signals.state(nid, phase, now - config.run_fresh_red_s) != TrafficSignals.RED:
						must_stop = false
					if must_stop:
						v_target = _cap(car, v_target, _stop_speed(line), "red light")
		# Stop sign / yield.
		if _controls.has(nid) and not car.served.has(nid) and e_in >= 0:
			var c: Dictionary = _controls[nid]
			if _control_applies(c, nid, e_in, dir_in):
				var line := dist_node - config.stop_line_m
				if str(c["type"]) == "stop":
					# Like a red light: the front bumper stops at the painted line.
					line = dist_node - _stop_back(nid, e_in) - config.car_length_m * 0.5
					v_target = _cap(car, v_target, _stop_speed(line), "stop sign")
					if line < 1.5 and car.speed < (2.0 if car.rolling_stops else 0.3):
						car.stop_timer += delta
						if car.stop_timer >= (0.0 if car.rolling_stops else config.stop_wait_s):
							car.served[nid] = true
							car.stop_timer = 0.0
				else:
					v_target = _cap(car, v_target, _v_allowed(config.yield_speed_mps, maxf(line, 0.0), b), "yield")
					if line < 2.0:
						car.served[nid] = true
		# Roundabout entry: wait for a gap. Traffic already circulating has priority, so
		# roundabout nodes never take junction claims (an entering car holding the claim
		# while it waits for the gap would stop the car it is waiting for: gridlock).
		var in_rb := e_in >= 0 and bool(_edges[e_in].get("roundabout", false))
		var out_rb := e_out >= 0 and bool(_edges[e_out].get("roundabout", false))
		if e_in >= 0 and e_out >= 0 and not in_rb and out_rb:
			var entry_pos: Vector3 = graph.nodes[nid]
			if dist_node > 1.0 and roundabout_cars_near(entry_pos, config.roundabout_gap_m) > 0:
				v_target = _cap(car, v_target, _v_allowed(0.0, maxf(dist_node - 3.0, 0.0), b), "roundabout gap")
		# Uncontrolled junction: one car at a time from different streets.
		if e_in >= 0 and not in_rb and not out_rb and (_ways_at_node.get(nid, []) as Array).size() >= 2 and (signals == null or signals.phase_for(nid, e_in, dir_in) < 0):
			if dist_node < config.junction_claim_m:
				var holder: int = _claims.get(nid, -1)
				if holder >= 0 and holder != car.id and _claim_stale(nid, holder):
					_claims.erase(nid)
					holder = -1
				if holder < 0 or holder == car.id:
					if holder < 0:
						_claim_since[nid] = now
					_claims[nid] = car.id
					car.claimed_node = nid
				elif _holder_elsewhere(holder, car):
					v_target = _cap(car, v_target, _v_allowed(0.0, maxf(dist_node - 4.0, 0.0), b), "junction held")
		# Giving way: cross traffic with priority, oncoming traffic on a turn across it,
		# and the player when the player is at an equal-priority junction first.
		if e_in >= 0 and not in_rb and not out_rb and dist_node > 0.5 and dist_node < config.give_way_decide_m and not car.gave_way.has(nid):
			var lit := signals != null and signals.phase_for(nid, e_in, dir_in) >= 0
			var reason := _must_give_way(car, nid, e_in, dir_in, k, dist_node, lit)
			if reason != "":
				if car.give_way_node != nid:
					car.give_way_node = nid
					car.give_way_s = 0.0
				if car.speed < 0.5:
					car.give_way_s += delta
				if car.give_way_s > config.give_way_timeout_s:
					car.gave_way[nid] = true
				else:
					v_target = _cap(car, v_target, _stop_speed(dist_node - config.stop_line_m), reason)
		if k + 1 < car.path.size():
			dist += car.path_pts[k].distance_to(car.path_pts[k + 1])
		k += 1
	# Following on this edge and the next.
	var key := "%d_%d" % [car.edge_index, car.edge_dir]
	var t := _t_on_edge(car.edge_index, car.path[car.seg], car.path[car.seg + 1], car.s)
	var ahead := _ahead_on(key, t.x, car)
	var gap: float = ahead[0]
	if gap == INF and car.seg + 2 < car.path.size():
		var e2 := _edge_between(car.path[car.seg + 1], car.path[car.seg + 2])
		if e2 >= 0:
			var d2 := _dir_on_edge(e2, car.path[car.seg + 1], car.path[car.seg + 2])
			var a2 := _ahead_on("%d_%d" % [e2, d2], -1.0, car)
			if a2[0] != INF:
				gap = (t.y - t.x) + a2[0] + 1.0
	if gap != INF:
		var free := maxf(gap - config.min_gap_m - car.length_m, 0.0)
		v_target = _cap(car, v_target, free / car.gap_s, "following")
		v_target = _cap(car, v_target, sqrt(2.0 * b * free), "following")
	# Anything in the box ahead: the player cutting in or crossing, a car at an angle.
	var ahead_obstacle := _obstacle_ahead(car)
	if ahead_obstacle < INF:
		v_target = _cap(car, v_target, _v_allowed(0.0, maxf(ahead_obstacle - 3.0, 0.0), b), "obstacle")
	# Stuck watchdog: not moving, not at a red → go away and come back elsewhere.
	if car.speed < 0.2:
		car.stuck_s += delta
	else:
		car.stuck_s = 0.0
	car.waiting_red = v_target < 0.5 and car.stuck_s > 0.0 and _red_ahead(car)
	# Erratic: an occasional brake check.
	if car.erratic:
		car.brake_check_t -= delta
		if car.brake_check_t < 0.0:
			v_target = 0.0
			car.why = "brake check"
			if car.brake_check_t < -1.2:
				car.brake_check_t = _rng.randf_range(15.0, config.brake_check_every_s)
	car.v_target = v_target


## Every physics tick: extend the path when it runs short, steer the speed toward the
## last decision, advance along the lane, release junction claims, place the body.
func _move(car: TrafficCar, delta: float) -> void:
	car.age += delta
	if car.path.size() - car.seg < 4:
		_extend_path(car)
		_rebuild_lane_points(car)
	if car.path.size() < 2 or car.seg >= car.path.size() - 1:
		return
	var v_target := car.v_target
	# Accelerate or brake toward the target.
	if v_target > car.speed:
		car.speed = minf(car.speed + config.accel_mps2 * delta, v_target)
	else:
		car.speed = maxf(car.speed - config.brake_mps2 * delta, maxf(v_target, 0.0))
	car.s += car.speed * delta
	while car.s >= car.seg_len() and car.seg < car.path.size() - 2:
		car.s -= car.seg_len()
		var passed := car.path[car.seg + 1]
		car.seg += 1
		car.served.erase(car.path[car.seg - 1])
		car.gave_way.erase(car.path[car.seg - 1])
		if car.claimed_node == passed:
			pass  # released once 6 m past, below
		car.edge_index = -1
	if car.claimed_node >= 0 and _claims.get(car.claimed_node, -1) == car.id:
		var claimed_pos: Vector3 = graph.nodes[car.claimed_node]
		var dn := car.global_position.distance_to(claimed_pos)
		if car.path.find(car.claimed_node) < car.seg + 1 and dn > 6.0:
			_release_claim(car)
	_place(car, delta)
	car.set_blinkers(delta)


## Distance to the nearest vehicle (player included) inside the box ahead of a car.
func _obstacle_ahead(car: TrafficCar) -> float:
	var best := INF
	var fwd := car.heading
	var right := fwd.cross(UP)
	var origin := car.global_position
	var half_w := config.obstacle_half_width_m
	for other in cars:
		if other == car:
			continue
		var rel := other.global_position - origin
		var d := rel.dot(fwd)
		if d > 0.0 and d < config.obstacle_ahead_m and absf(rel.dot(right)) < half_w and absf(rel.y) < 3.0:
			best = minf(best, d - other.length_m * 0.5)
	var prel := player.global_position - origin
	var pd := prel.dot(fwd)
	if pd > 0.0 and pd < config.obstacle_ahead_m and absf(prel.dot(right)) < half_w + 0.6 and absf(prel.y) < 3.0:
		best = minf(best, pd - 2.3)
	return best


func _red_ahead(car: TrafficCar) -> bool:
	if signals == null or car.seg + 1 >= car.path.size():
		return false
	var nid := car.path[car.seg + 1]
	var phase := signals.phase_for(nid, car.edge_index, car.edge_dir)
	if phase < 0:
		return false
	var npos: Vector3 = graph.nodes[nid]
	return npos.distance_to(car.global_position) < 30.0 and signals.state(nid, phase) != TrafficSignals.GREEN


func _holder_elsewhere(holder_id: int, me: TrafficCar) -> bool:
	for c in cars:
		if c.id == holder_id:
			return c.edge_index != me.edge_index
	_claims.erase(me.claimed_node)
	return false


func _release_claim(car: TrafficCar) -> void:
	if car.claimed_node >= 0 and _claims.get(car.claimed_node, -1) == car.id:
		_claims.erase(car.claimed_node)
		_claim_since.erase(car.claimed_node)
	car.claimed_node = -1


## Speed allowed now so that `v_req` can be reached after `dist` metres at decel `b`.
static func _v_allowed(v_req: float, dist: float, b: float) -> float:
	return sqrt(v_req * v_req + 2.0 * b * maxf(dist, 0.0))


## Distance from a junction node with a light or stop sign back to its stop line: the
## widest other road's half width plus stop_line_back_m (as painted), at least stop_line_m.
func _stop_back(nid: int, e_in: int) -> float:
	var half := 0.0
	for ei: int in _ways_at_node.get(nid, []):
		if ei != e_in:
			half = maxf(half, float((_edges[ei] as Dictionary).get("width_m", 0.0)) * 0.5)
	return maxf(config.stop_line_m, half + config.stop_line_back_m if half > 0.0 else 0.0)


## Speed that still stops before a line `line` m ahead with the margin, braking comfortably.
func _stop_speed(line: float) -> float:
	return _v_allowed(0.0, line - config.stop_margin_m, config.comfortable_brake_mps2)


func _control_applies(c: Dictionary, nid: int, ei: int, dir: int) -> bool:
	var direction := str(c.get("direction", ""))
	if direction == "forward":
		return dir == 1
	if direction == "backward":
		return dir == -1
	if str(c.get("stop", "")) == "all":
		return true
	var ways: Array = _ways_at_node.get(nid, [])
	if ways.size() <= 1:
		return true
	var my_rank := RulesEngine._class_rank(str(_edges[ei].get("highway", "")))
	for i in ways:
		if i != ei and RulesEngine._class_rank(str(_edges[i].get("highway", ""))) < my_rank:
			return true
	return false


func _place(car: TrafficCar, delta: float) -> void:
	var p := car.position_on_path()
	var dir := car.seg_b() - car.seg_a()
	dir.y = 0.0
	if dir.length_squared() > 0.0001:
		dir = dir.normalized()
		car.heading = car.heading.slerp(dir, clampf(delta * 6.0, 0.0, 1.0)) if car.heading.length_squared() > 0.5 else dir
	if car.wobble > 0.0:
		p += car.heading.cross(UP) * sin(car.age * 0.7) * car.wobble
	car.global_transform = Transform3D(Basis.looking_at(car.heading, UP), p)
