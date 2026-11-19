class_name RulesEngine
extends Node
## Watches the car against the road graph and the traffic-control data in tiles.json and
## emits structured infraction events: speeding, stop signs, yields, roundabout entry
## speed and exit signal, turning without a signal, wrong way on a one-way, turn
## restrictions. Thresholds come from RulesConfig and are written into every event.

signal infraction(event: Dictionary)
## Toast text; `spoken` says whether the voice should read it too.
## A line for the HUD: `good` is praise (shown green and worded so), else an infraction.
signal notice(text: String, spoken: bool, good: bool)

const MPH := 2.23694

var config: RulesConfig
var world: TileWorld
var car: CarController
var log: InfractionLog
## Optional: traffic lights to judge red-light running against.
var signals: TrafficSignals
## Optional: the other cars, for yielding checks.
var traffic: TrafficManager
var _signal_ahead: Dictionary = {}  # node id → last along-distance to the stop line

var _timer := 0.0
var _edge_index := -1
var _edge: Dictionary = {}
var _edge_dir := 1  # +1 travelling with the edge's node order, -1 against
var _edge_since := 0.0  # when the car's nearest edge last changed
var _edge_align := 1.0  # |cos| between the car's heading and the edge's line
var _speeding_s := 0.0
var _speeding_max := 0.0
var _speeding_limit := 0
var _speeding_active := false
var _speeding_under_s := 0.0
var _speeding_started := 0.0
var fines_total := 0
var _wrong_way_s := 0.0
var _wrong_side_s := 0.0
var _recent: Dictionary = {}  # rule@place → time
var _last_praise := -1000.0
var _clean_since := 0.0
var _waited_red: Dictionary = {}  # signal node id → true once the car stood at its red
var _heading_hist: Array = []  # [time, yaw]
var _left_hist: Array = []   # times the left indicator was on
var _right_hist: Array = []
var _in_roundabout := false
var _controls_by_node: Dictionary = {}  # node id → control dict
var _ways_at_node: Dictionary = {}      # node id → Array of edge indices
var _stop_watch: Dictionary = {}        # control node id → {min_mph, armed}
var _restrictions_from: Dictionary = {} # from edge osm id → Array of restrictions
var _edge_by_osm: Dictionary = {}       # osm way id → edge index
var _last_edges: Array = []            # recent [edge index, via node] transitions


func setup(tile_world: TileWorld, vehicle: CarController, cfg: RulesConfig) -> void:
	world = tile_world
	car = vehicle
	config = cfg
	log = InfractionLog.new(world.city, car.spec.display_name)
	var graph: Dictionary = world.meta.get("graph", {})
	var edges: Array = graph.get("edges", [])
	for i in edges.size():
		var e: Dictionary = edges[i]
		_edge_by_osm[int(e["id"])] = i
		for nid in e["nodes"]:
			var key := int(nid)
			if not _ways_at_node.has(key):
				_ways_at_node[key] = []
			(_ways_at_node[key] as Array).append(i)
	for c: Dictionary in graph.get("controls", []):
		_controls_by_node[int(c["node"])] = c
	for r: Dictionary in graph.get("restrictions", []):
		var frm := int(r.get("from_way", r.get("frm", -1)))
		if not _restrictions_from.has(frm):
			_restrictions_from[frm] = []
		(_restrictions_from[frm] as Array).append(r)


## Off: free driving with no infractions, praise or fines (pause menu "Traffic laws").
## The other cars keep obeying the rules either way. Kept across restarts in `Session`.
var enabled := true


func _physics_process(delta: float) -> void:
	var t_cost := Time.get_ticks_usec()
	_physics_process_body(delta)
	FrameCost.add("rules", t_cost)


func _physics_process_body(delta: float) -> void:
	if car == null or not car.is_inside_tree() or not enabled:
		return
	_timer -= delta
	if _timer > 0.0:
		return
	var dt := config.tick_interval_s
	_timer = dt
	var now := Time.get_ticks_msec() / 1000.0
	var pos := car.global_position
	var mph := car.speed_mps * MPH  # signed: forward positive
	var hit := world.nearest_edge(pos)
	if hit.is_empty():
		return
	_track_edge(hit, now)
	_record_indicators(now)
	_record_heading(now)
	if _clean_since <= 0.0:
		_clean_since = now
	elif config.clean_streak_s > 0.0 and now - _clean_since >= config.clean_streak_s and absf(mph) > 5.0:
		_praise("clean", "%d MINUTES CLEAN: SPEED, LANE, STOPS AND SIGNALS ALL IN ORDER" % roundi(config.clean_streak_s / 60.0), {"seconds": config.clean_streak_s}, now, pos)
		_clean_since = now
	_check_speed(dt, mph, now, pos)
	_check_wrong_way(dt, hit, mph, now, pos)
	_check_side(dt, hit, mph, now, pos)
	_check_stops(hit, mph, now, pos)
	_check_roundabout(mph, now, pos)
	_check_signals(mph, now, pos)


# ---------------------------------------------------------------- bookkeeping

func _track_edge(hit: Dictionary, now: float) -> void:
	var e: Dictionary = hit["edge"]
	var idx: int = _edge_by_osm.get(int(e["id"]), -1)
	var dir: Vector3 = hit["dir"]
	var forward := -car.global_transform.basis.z
	_edge_dir = 1 if dir.dot(forward) >= 0.0 else -1
	var flat := dir
	flat.y = 0.0
	var fwd_flat := forward
	fwd_flat.y = 0.0
	_edge_align = absf(flat.normalized().dot(fwd_flat.normalized())) if flat.length_squared() > 0.0001 and fwd_flat.length_squared() > 0.0001 else 1.0
	if idx != _edge_index:
		_edge_since = now
		var via := _shared_node(_edge_index, idx)
		if _edge_index >= 0 and via >= 0:
			_last_edges.append([_edge_index, via, idx, now])
			if _last_edges.size() > 6:
				_last_edges.pop_front()
			_check_turn_restriction(_edge_index, via, idx, now)
			_check_turn_signal(via, now)
		_edge_index = idx
		_edge = e
		_speeding_limit = roundi(float(e.get("maxspeed_mps", 0.0)) * MPH)


func _shared_node(a: int, b: int) -> int:
	if a < 0 or b < 0:
		return -1
	var na: Array = world.meta["graph"]["edges"][a]["nodes"]
	var nb: Array = world.meta["graph"]["edges"][b]["nodes"]
	for n in na:
		if nb.has(n):
			return int(n)
	return -1


func _record_indicators(now: float) -> void:
	if car.input.pressed("indicator_left"):
		_left_hist.append(now)
	if car.input.pressed("indicator_right"):
		_right_hist.append(now)
	while not _left_hist.is_empty() and now - _left_hist[0] > 10.0:
		_left_hist.pop_front()
	while not _right_hist.is_empty() and now - _right_hist[0] > 10.0:
		_right_hist.pop_front()


func _signalled(hist: Array, now: float, window: float) -> bool:
	for t in hist:
		if now - t <= window:
			return true
	return false


func _record_heading(now: float) -> void:
	_heading_hist.append([now, car.global_transform.basis.get_euler().y])
	while not _heading_hist.is_empty() and now - _heading_hist[0][0] > 6.0:
		_heading_hist.pop_front()


func _heading_change(now: float, window: float) -> float:
	var total := 0.0
	var prev := NAN
	for h in _heading_hist:
		if now - h[0] > window:
			continue
		if not is_nan(prev):
			total += wrapf(h[1] - prev, -PI, PI)
		prev = h[1]
	return rad_to_deg(total)


func _emit(rule: String, severity: String, text: String, extra: Dictionary, now: float, pos: Vector3) -> void:
	var key := "speeding" if rule == "speeding" else "%s@%d_%d" % [rule, int(pos.x / 20.0), int(pos.z / 20.0)]
	if now - float(_recent.get(key, -1000.0)) < config.repeat_suppress_s:
		return
	_recent[key] = now
	var ev := {
		"type": "infraction", "rule": rule, "severity": severity, "text": text,
		"road": str(_edge.get("name", "")), "speed_mph": snappedf(absf(car.speed_mps) * MPH, 0.1),
		"limit_mph": _speeding_limit, "position": [snappedf(pos.x, 0.1), snappedf(pos.y, 0.1), snappedf(pos.z, 0.1)],
	}
	ev.merge(extra)
	var fine := _fine_for(rule, extra)
	ev["fine_usd"] = fine
	fines_total += fine
	_clean_since = now
	log.write(ev)
	infraction.emit(ev)
	notice.emit("%s   $%d" % [text, fine] if fine > 0 else text, rule in config.spoken_rules, false)


## " ON <ROAD>" for a praise line, or "" off a named road.
func _on_road() -> String:
	var name := str(_edge.get("name", ""))
	return " ON " + name.to_upper() if name != "" else ""


## The good news: logged as `praise` events, shown and sometimes spoken like infractions,
## throttled so they never crowd the HUD.
func _praise(rule: String, text: String, extra: Dictionary, now: float, pos: Vector3) -> void:
	if not config.praise or now - _last_praise < config.praise_min_interval_s:
		return
	_last_praise = now
	var ev := {
		"type": "praise", "rule": rule, "text": text, "road": str(_edge.get("name", "")),
		"speed_mph": snappedf(absf(car.speed_mps) * MPH, 0.1),
		"position": [snappedf(pos.x, 0.1), snappedf(pos.y, 0.1), snappedf(pos.z, 0.1)],
	}
	ev.merge(extra)
	log.write(ev)
	notice.emit("WELL DONE: " + text, rule in config.spoken_praise, true)


func _fine_for(rule: String, extra: Dictionary) -> int:
	if rule == "speeding":
		var over: float = float(extra.get("max_mph", 0.0)) - _speeding_limit
		var tiers: Array = config.speeding_fine_tiers.keys()
		tiers.sort()
		for t in tiers:
			if over <= float(t):
				return int(config.speeding_fine_tiers[t])
		return int(config.speeding_fine_tiers[tiers[-1]])
	return int(config.fines.get(rule, 0))


# ---------------------------------------------------------------- rules

## One event per speeding episode (told once), then a quiet end-of-episode record with
## the duration and peak so the log still has the whole story.
func _check_speed(dt: float, mph: float, now: float, pos: Vector3) -> void:
	if _speeding_limit <= 0:
		return
	var over := absf(mph) > _speeding_limit + config.speed_grace_mph
	if over:
		_speeding_under_s = 0.0
		_speeding_max = maxf(_speeding_max, absf(mph))
		if not _speeding_active:
			_speeding_s += dt
			if _speeding_s >= config.speed_sustain_s:
				_speeding_active = true
				_speeding_started = now
				_recent.erase("speeding")
				_emit("speeding", "minor" if _speeding_max < _speeding_limit + 10 else "major",
					"SPEEDING: %d in a %d" % [int(_speeding_max), _speeding_limit],
					{"max_mph": snappedf(_speeding_max, 0.1), "grace_mph": config.speed_grace_mph, "sustain_s": config.speed_sustain_s}, now, pos)
		return
	_speeding_s = 0.0
	if _speeding_active:
		_speeding_under_s += dt
		if _speeding_under_s >= config.speed_reset_s:
			_speeding_active = false
			log.write({"type": "speeding_end", "road": str(_edge.get("name", "")), "limit_mph": _speeding_limit,
				"max_mph": snappedf(_speeding_max, 0.1), "duration_s": snappedf(now - _speeding_started - config.speed_reset_s, 0.1)})
			_speeding_max = 0.0
	else:
		_speeding_max = 0.0


func _check_wrong_way(dt: float, hit: Dictionary, mph: float, now: float, pos: Vector3) -> void:
	var oneway := int(_edge.get("oneway", 0))
	if oneway == 0 or absf(mph) < 2.0 or float(hit["distance"]) > 8.0:
		_wrong_way_s = 0.0
		return
	var travel := _edge_dir * (1 if mph >= 0.0 else -1)
	if travel != oneway:
		_wrong_way_s += dt
		if _wrong_way_s >= config.wrong_way_sustain_s:
			_emit("wrong_way", "major", "WRONG WAY on a one-way street", {"sustain_s": config.wrong_way_sustain_s}, now, pos)
			_wrong_way_s = 0.0
	else:
		_wrong_way_s = 0.0


## Two-way road, driving on the half that belongs to oncoming traffic (the left half in the
## US, the right half in the UK) for a sustained stretch. The edge line is the road centre.
func _check_side(dt: float, hit: Dictionary, mph: float, now: float, pos: Vector3) -> void:
	if int(_edge.get("oneway", 0)) != 0 or absf(mph) < config.wrong_side_min_mph or float(hit["distance"]) > float(_edge.get("width_m", 8.0)):
		_wrong_side_s = 0.0
		return
	var dir: Vector3 = hit["dir"]
	var kerb := dir.cross(Vector3.UP) * float(_edge_dir) * world.side_sign()  # my side of the centre
	var offset := (pos - (hit["point"] as Vector3)).dot(kerb)
	if offset < -config.wrong_side_offset_m:
		_wrong_side_s += dt
		if _wrong_side_s >= config.wrong_side_sustain_s:
			_emit("wrong_side", "major", "WRONG SIDE OF THE ROAD", {"offset_m": snappedf(-offset, 0.1), "sustain_s": config.wrong_side_sustain_s}, now, pos)
			_wrong_side_s = 0.0
	else:
		_wrong_side_s = 0.0


## Stop signs and yields: watch the approach window before each control node on the current
## edge and judge the minimum speed once the car is past it.
## True while the car has been travelling along its current road long enough and straight
## enough for that road's controls to be its own (see RulesConfig.stop_arm_after_s).
func _on_this_road(now: float) -> bool:
	return now - _edge_since >= config.stop_arm_after_s and _edge_align >= cos(deg_to_rad(config.stop_align_deg))


func _check_stops(hit: Dictionary, mph: float, now: float, pos: Vector3) -> void:
	if _edge.is_empty():
		return
	var settled := _on_this_road(now)
	var pts: Array = _edge["points"]
	var nodes: Array = _edge["nodes"]
	var forward := -car.global_transform.basis.z
	for i in mini(pts.size(), nodes.size()):
		var nid := int(nodes[i])
		if not _controls_by_node.has(nid):
			continue
		var c: Dictionary = _controls_by_node[nid]
		var kind := str(c.get("type", ""))
		if kind != "stop" and kind != "give_way":
			continue
		if not _applies(c, nid):
			continue
		var npos := Vector3(pts[i][0], pts[i][1], pts[i][2])
		var to_node := npos - pos
		to_node.y = 0.0
		var ahead := to_node.dot(forward)  # positive: node still ahead
		var dist := to_node.length()
		var w: Dictionary = _stop_watch.get(nid, {"min_mph": INF, "armed": false, "seen": 0.0})
		if ahead > 0.0 and dist <= config.stop_zone_before_m and dist > 0.5 and (settled or w["armed"]):
			w["armed"] = true
			w["min_mph"] = minf(w["min_mph"], absf(mph))
			w["seen"] = now
		elif w["armed"] and ahead <= 0.0 and dist >= config.stop_zone_after_m:
			w["armed"] = false
			var min_mph: float = w["min_mph"]
			if kind == "stop" and min_mph > config.stop_speed_mph:
				_emit("stop_sign", "major", "RAN THE STOP SIGN (slowest %d mph)" % int(min_mph),
					{"min_mph": snappedf(min_mph, 0.1), "stop_speed_mph": config.stop_speed_mph, "node": nid}, now, pos)
			elif kind == "stop":
				_praise("stop_sign", "FULL STOP AT THE STOP SIGN%s" % _on_road(), {"node": nid}, now, pos)
			elif kind == "give_way" and min_mph > config.yield_speed_mph:
				_emit("yield", "minor", "DID NOT SLOW FOR THE YIELD (slowest %d mph)" % int(min_mph),
					{"min_mph": snappedf(min_mph, 0.1), "yield_speed_mph": config.yield_speed_mph, "node": nid}, now, pos)
			elif kind == "give_way":
				_praise("yield", "SLOWED TO %d MPH FOR THE YIELD SIGN%s" % [int(min_mph), _on_road()], {"min_mph": snappedf(min_mph, 0.1), "node": nid}, now, pos)
			w["min_mph"] = INF
		elif w["armed"] and now - float(w["seen"]) > 20.0:
			w["armed"] = false
			w["min_mph"] = INF
		_stop_watch[nid] = w


## Does this stop/yield apply to a car on the current edge, travelling the way it is?
func _applies(c: Dictionary, nid: int) -> bool:
	var direction := str(c.get("direction", ""))
	if direction == "forward":
		return _edge_dir == 1
	if direction == "backward":
		return _edge_dir == -1
	if str(c.get("stop", "")) == "all":
		return true
	var ways: Array = _ways_at_node.get(nid, [])
	if ways.size() <= 1:
		return true
	# Shared junction node with no direction: the sign belongs to the minor street.
	var my_rank := _class_rank(str(_edge.get("highway", "")))
	for i in ways:
		if i == _edge_index:
			continue
		if _class_rank(str(world.meta["graph"]["edges"][i].get("highway", ""))) < my_rank:
			return true
	return false


static func _class_rank(h: String) -> int:
	const ORDER := ["motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential", "service"]
	var base := h.replace("_link", "")
	var i := ORDER.find(base)
	return i if i >= 0 else ORDER.size()


## Red light: crossing the stop line of a signal on the current edge while its phase is red.
func _check_signals(mph: float, now: float, pos: Vector3) -> void:
	if signals == null or _edge.is_empty():
		return
	var moving := absf(mph) >= 0.5
	if not _on_this_road(now):
		return  # a side street's light is not ours while we only brush its junction
	var pts: Array = _edge["points"]
	var nodes: Array = _edge["nodes"]
	var forward := -car.global_transform.basis.z
	for i in mini(pts.size(), nodes.size()):
		var nid := int(nodes[i])
		var phase := signals.phase_for(nid, _edge_index, _edge_dir)
		if phase < 0:
			continue
		var npos := Vector3(pts[i][0], pts[i][1], pts[i][2])
		var to_node := npos - pos
		to_node.y = 0.0
		if to_node.length() > 80.0:
			continue
		var ahead := to_node.dot(forward) - signals.config.stop_line_m  # distance to the stop line
		if not moving:
			# Standing within a car length or two of a red: that is waiting for it.
			if ahead > -3.0 and ahead < 20.0 and signals.state(nid, phase, now) == TrafficSignals.RED:
				_waited_red[nid] = true
			continue
		var prev: float = _signal_ahead.get(nid, INF)
		_signal_ahead[nid] = ahead
		if prev > 0.0 and ahead <= 0.0 and prev != INF:
			var st := signals.state(nid, phase, now)
			if st == TrafficSignals.RED:
				_emit("red_light", "major", "RAN A RED LIGHT", {"node": nid, "phase": phase}, now, pos)
			else:
				log.write({"type": "signal_pass", "node": nid, "state": ["red", "yellow", "green"][st], "speed_mph": snappedf(absf(mph), 0.1)})
				if _waited_red.erase(nid):
					_praise("red_light", "STOPPED AT THE RED AND WENT ON GREEN%s" % _on_road(), {"node": nid}, now, pos)


func _check_roundabout(mph: float, now: float, pos: Vector3) -> void:
	var rb := bool(_edge.get("roundabout", false))
	if rb and not _in_roundabout:
		_in_roundabout = true
		if traffic != null and absf(mph) > config.yield_speed_mph * 0.5:
			var entry := _shared_node(_last_edges[_last_edges.size() - 1][0], _edge_index) if not _last_edges.is_empty() else -1
			var raw: Variant = world.meta["graph"]["nodes"].get(str(entry), null) if entry >= 0 else null
			var entry_pos := Vector3(raw[0], raw[1], raw[2]) if raw is Array else Vector3.INF
			if entry_pos != Vector3.INF and traffic.roundabout_cars_near(entry_pos, traffic.config.roundabout_gap_m) > 0:
				_emit("yield_traffic", "major", "DID NOT YIELD TO TRAFFIC IN THE ROUNDABOUT",
					{"gap_m": traffic.config.roundabout_gap_m}, now, pos)
		if absf(mph) > config.roundabout_entry_mph:
			_emit("roundabout_speed", "minor", "TOO FAST INTO THE ROUNDABOUT (%d mph)" % int(absf(mph)),
				{"entry_mph": config.roundabout_entry_mph}, now, pos)
		else:
			_praise("roundabout", "ENTERED THE ROUNDABOUT AT %d MPH, UNDER THE %d LIMIT" % [int(absf(mph)), int(config.roundabout_entry_mph)], {"entry_mph": config.roundabout_entry_mph}, now, pos)
	elif not rb and _in_roundabout:
		_in_roundabout = false
		var keep_right := world.side_sign() > 0.0
		var exit_hist := _right_hist if keep_right else _left_hist
		if not _signalled(exit_hist, now, config.exit_signal_window_s):
			_emit("roundabout_signal", "minor", "NO %s SIGNAL LEAVING THE ROUNDABOUT" % ("RIGHT" if keep_right else "LEFT"),
				{"window_s": config.exit_signal_window_s}, now, pos)
		else:
			_praise("roundabout_signal", "%s SIGNAL ON LEAVING THE ROUNDABOUT%s" % ["RIGHT" if keep_right else "LEFT", _on_road()], {}, now, pos)


func _check_turn_signal(via: int, now: float) -> void:
	if _in_roundabout:
		return
	var change := _heading_change(now, config.turn_signal_window_s)
	if absf(change) < config.turn_signal_angle_deg:
		return
	var left := change > 0.0
	var hist := _left_hist if left else _right_hist
	if not _signalled(hist, now, config.turn_signal_window_s + 1.0):
		_emit("no_signal", "minor", "TURNED %s WITHOUT SIGNALLING" % ("LEFT" if left else "RIGHT"),
			{"heading_change_deg": snappedf(change, 0.1), "node": via}, now, car.global_position)
	else:
		_praise("signal", "SIGNALLED BEFORE THE %s TURN%s" % ["LEFT" if left else "RIGHT", _on_road()],
			{"heading_change_deg": snappedf(change, 0.1), "node": via}, now, car.global_position)


func _check_turn_restriction(from_idx: int, via: int, to_idx: int, now: float) -> void:
	var edges: Array = world.meta["graph"]["edges"]
	var from_id := int(edges[from_idx]["id"])
	var to_id := int(edges[to_idx]["id"])
	for r: Dictionary in _restrictions_from.get(from_id, []):
		if int(r.get("via_node", r.get("via", -1))) != via:
			continue
		var kind := str(r.get("kind", ""))
		var r_to := int(r.get("to_way", r.get("to", -1)))
		if kind.begins_with("no_") and r_to == to_id:
			_emit("turn_restriction", "major", "ILLEGAL TURN (%s)" % kind.replace("_", " "), {"restriction": r.get("osm_id", r.get("id", 0))}, now, car.global_position)
		elif kind.begins_with("only_") and r_to != to_id:
			_emit("turn_restriction", "major", "ILLEGAL TURN (%s)" % kind.replace("_", " "), {"restriction": r.get("osm_id", r.get("id", 0))}, now, car.global_position)
