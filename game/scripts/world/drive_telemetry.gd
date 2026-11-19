class_name DriveTelemetry
extends Node
## What a drive cost and how it felt, written every `interval_s` as a `perf` event to the
## session record and one `perf:` line to the log: frame rate and stalls, where the main
## thread's time went (process, physics, traffic), how many cars, tiles, nodes and draw
## calls were live, memory, and ride roughness (vertical acceleration of the body) with the
## worst spot's road. Jolts over `jolt_mps2` get their own `jolt` event with the road and
## position, so bumpy stretches can be mapped from the record. Runs flat and in VR, so a
## Mac drive and a headset drive read the same. `tools/drive_report.py` sums it up.

## Emitted with each sample's average frame rate (the traffic manager thins on it).
signal sampled(fps: float)

var config: TelemetryConfig
var car: CarController
var world: TileWorld
var traffic: TrafficManager
var rig: XrRig
var log: InfractionLog

var _frames := 0
var _timer := 0.0
var _last_frame_msec := 0
var _stalls := 0
var _longest_stall_msec := 0
var _process_s := 0.0
var _physics_s := 0.0
var _ride_sq := 0.0
var _ride_n := 0
var _ride_max := 0.0
var _ride_max_pos := Vector3.ZERO
var _ride_max_mph := 0.0
var _prev_vy := 0.0
var _jolt_cool := 0.0
var _wheels: Array = []
var _hit_cool := {}
var _brake_max := 0.0
var _decel_max := 0.0
var _prev_speed := 0.0
var _brake_hist: Array = []


func setup(cfg: TelemetryConfig, vehicle: CarController, tile_world: TileWorld, traffic_manager: TrafficManager, xr_rig: XrRig, session_log: InfractionLog) -> void:
	config = cfg
	car = vehicle
	world = tile_world
	traffic = traffic_manager
	rig = xr_rig
	log = session_log
	process_mode = Node.PROCESS_MODE_ALWAYS
	for c in car.get_children():
		if c is VehicleWheel3D:
			_wheels.append(c)
	# Anything the body itself touches (not the wheels): another car, a kerb, a building,
	# a tree, or the road under a bottomed-out chassis, as `hit` events.
	car.contact_monitor = true
	car.max_contacts_reported = maxi(car.max_contacts_reported, 4)
	car.body_entered.connect(_on_hit)


func _on_hit(body: Node) -> void:
	if log == null or get_tree().paused:
		return
	var what := "traffic car" if body is TrafficCar else str(body.name).trim_suffix("_col")
	var now := Time.get_ticks_msec() / 1000.0
	if now < float(_hit_cool.get(what, 0.0)):
		return
	_hit_cool[what] = now + config.jolt_cooldown_s
	var p := car.global_position
	log.write({"type": "hit", "what": what, "speed_mph": roundi(car.speed_mph()), "road": _road_at(p),
		"position": [snappedf(p.x, 0.1), snappedf(p.y, 0.1), snappedf(p.z, 0.1)]})


func _process(delta: float) -> void:
	var t_cost := Time.get_ticks_usec()
	_process_body(delta)
	FrameCost.add("telemetry", t_cost)


func _process_body(delta: float) -> void:
	_frames += 1
	_timer += delta
	var now := Time.get_ticks_msec()
	if _last_frame_msec > 0:
		var gap := now - _last_frame_msec
		if gap >= config.stall_ms and gap < config.sleep_gap_ms:
			_stalls += 1
			_longest_stall_msec = maxi(_longest_stall_msec, gap)
	_last_frame_msec = now
	_process_s += Performance.get_monitor(Performance.TIME_PROCESS)
	_physics_s += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)
	if _timer >= config.interval_s:
		_sample()


func _physics_process(delta: float) -> void:
	if get_tree().paused or car == null or not car.is_inside_tree():
		return
	_jolt_cool -= delta
	# How hard the driver brakes: the pedal as read (0..1) and the car's deceleration,
	# averaged over `brake_window_s` while braking with every wheel down. A crash or a
	# reset stops the car in one tick; anything over `brake_max_plausible_g` is one.
	_brake_max = maxf(_brake_max, car.input.brake)
	var sp := absf(car.speed_mps)
	var down := true
	for w: VehicleWheel3D in _wheels:
		down = down and w.is_in_contact()
	var tick_g := (_prev_speed - sp) / maxf(delta, 0.0001) / 9.81
	_prev_speed = sp
	if car.input.brake > 0.05 and down and tick_g < config.brake_max_plausible_g:
		_brake_hist.append(sp)
		var n := maxi(2, roundi(config.brake_window_s / delta))
		if _brake_hist.size() > n:
			_brake_hist.pop_front()
		if _brake_hist.size() == n:
			var g := (float(_brake_hist[0]) - sp) / (config.brake_window_s * 9.81)
			_decel_max = maxf(_decel_max, g * 9.81)
	else:
		_brake_hist.clear()
	var vy := car.linear_velocity.y
	var a := (vy - _prev_vy) / maxf(delta, 0.0001)
	_prev_vy = vy
	if absf(car.speed_mps) < config.ride_min_speed_mps:
		return
	for w: VehicleWheel3D in _wheels:
		if not w.is_in_contact():
			return
	_ride_sq += a * a
	_ride_n += 1
	if absf(a) > _ride_max:
		_ride_max = absf(a)
		_ride_max_pos = car.global_position
		_ride_max_mph = car.speed_mph()
	if absf(a) >= config.jolt_mps2 and _jolt_cool <= 0.0:
		_jolt_cool = config.jolt_cooldown_s
		var p := car.global_position
		if log != null:
			log.write({"type": "jolt", "accel_mps2": snappedf(a, 0.1), "speed_mph": roundi(car.speed_mph()),
				"road": _road_at(p), "position": [snappedf(p.x, 0.1), snappedf(p.y, 0.1), snappedf(p.z, 0.1)]})


func _road_at(p: Vector3) -> String:
	if world == null:
		return ""
	var hit := world.nearest_edge(p)
	if hit.is_empty() or float(hit["distance"]) > 20.0:
		return ""
	var e: Dictionary = hit["edge"]
	var n := str(e.get("name", ""))
	return n if n != "" else str(e.get("highway", "road")).replace("_", " ")


func _sample() -> void:
	var fps := _frames / _timer
	var ms := 1000.0 * _timer / _frames
	var rms := sqrt(_ride_sq / _ride_n) if _ride_n > 0 else 0.0
	var p := car.global_position if car != null and car.is_inside_tree() else Vector3.ZERO
	var cars := traffic.cars.size() if traffic != null else 0
	var traffic_ms := traffic.busy_ms() if traffic != null else 0.0
	var ride_road := _road_at(_ride_max_pos) if _ride_n > 0 else ""
	var ev := {
		"type": "perf", "fps": snappedf(fps, 0.1), "seconds": snappedf(_timer, 0.1), "ms_avg": snappedf(ms, 0.1),
		"stalls": _stalls, "longest_stall_ms": _longest_stall_msec,
		"process_ms": snappedf(1000.0 * _process_s / _frames, 0.1),
		"physics_ms": snappedf(1000.0 * _physics_s / _frames, 0.1),
		"traffic_ms": snappedf(traffic_ms, 0.01), "traffic_cars": cars,
		"traffic": traffic.describe() if traffic != null else "",
		"tiles": world._loaded.size() if world != null else 0,
		"far_tiles": world._far.size() if world != null else 0,
		"shapes_queued": world._shape_queue.size() if world != null else 0,
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"mem_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.1),
		"ride_rms": snappedf(rms, 0.01), "ride_max": snappedf(_ride_max, 0.1), "ride_max_mph": roundi(_ride_max_mph),
		"ride_max_road": ride_road,
		"brake_max": snappedf(_brake_max, 0.01), "decel_max_g": snappedf(_decel_max / 9.81, 0.01),
		"ride_max_position": [snappedf(_ride_max_pos.x, 0.1), snappedf(_ride_max_pos.y, 0.1), snappedf(_ride_max_pos.z, 0.1)],
		"position": [snappedf(p.x, 0.1), snappedf(p.y, 0.1), snappedf(p.z, 0.1)],
		"speed_mph": roundi(car.speed_mph()) if car != null else 0,
		"road": _road_at(p),
	}
	if rig != null and rig.active:
		ev["where"] = rig.describe()
	if log != null:
		log.write(ev)
	print("perf: %.1f fps %.1f ms (process %.1f, physics %.1f, traffic %.2f ms for %d cars), %d stalls (longest %d ms), ride %.2f rms / %.1f max%s, %d+%d tiles %d nodes %d draws %.0f MB | %s %d mph" % [
		fps, ms, ev["process_ms"], ev["physics_ms"], traffic_ms, cars, _stalls, _longest_stall_msec, rms, _ride_max,
		" on " + ride_road if ride_road != "" else "", ev["tiles"], ev["far_tiles"], ev["nodes"], ev["draw_calls"], ev["mem_mb"],
		ev["road"] if ev["road"] != "" else "off road", ev["speed_mph"]])
	sampled.emit(fps)
	_frames = 0
	_timer = 0.0
	_stalls = 0
	_longest_stall_msec = 0
	_process_s = 0.0
	_physics_s = 0.0
	_ride_sq = 0.0
	_ride_n = 0
	_ride_max = 0.0
	_ride_max_mph = 0.0
	_brake_max = 0.0
	_decel_max = 0.0
