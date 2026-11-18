class_name TrafficSignals
extends Node3D
## Traffic lights at OSM traffic_signals nodes. Each signal groups its approaches into two
## axes that alternate green; timing is deterministic from engine time plus a per-node
## offset, so anything else on the road (AI later) can agree on the state. Draws far-side
## signal heads near the car and tells the rules engine the state at a stop line.

const RED := 0
const YELLOW := 1
const GREEN := 2

var config: SignalConfig
var world: TileWorld
var car: Node3D
## node id → {pos: Vector3, approaches: Array[{edge, dir, heading, phase, width}], axes: int, offset: float}
var signals: Dictionary = {}
var _edges: Array = []
var _heads: Dictionary = {}  # node id → Array of {node: Node3D, lamps: Array[MeshInstance3D], phase}
var _mats: Dictionary = {}
var _cull_timer := 0.0


func setup(tile_world: TileWorld, vehicle: Node3D, cfg: SignalConfig) -> void:
	world = tile_world
	car = vehicle
	config = cfg
	var graph: Dictionary = world.meta.get("graph", {})
	_edges = graph.get("edges", [])
	var at_node: Dictionary = {}
	for i in _edges.size():
		for n in _edges[i]["nodes"]:
			var key := int(n)
			if not at_node.has(key):
				at_node[key] = []
			(at_node[key] as Array).append(i)
	for c: Dictionary in graph.get("controls", []):
		if str(c.get("type", "")) != "traffic_signals":
			continue
		var nid := int(c["node"])
		var p: Array = c["position"]
		var approaches := []
		for ei in at_node.get(nid, []):
			approaches.append_array(_approaches(ei, nid))
		if approaches.is_empty():
			continue
		var axes := _assign_phases(approaches)
		signals[nid] = {
			"pos": Vector3(p[0], p[1], p[2]), "approaches": approaches, "axes": axes,
			"offset": fmod(float(hash(nid) % 1000) / 1000.0 * cycle_s(), cycle_s()),
		}
	_make_materials()


## Approaches into `nid` along edge `ei`: {edge, dir (+1 with node order), heading, width}.
func _approaches(ei: int, nid: int) -> Array:
	var e: Dictionary = _edges[ei]
	var nodes: Array = e["nodes"]
	var pts: Array = e["points"]
	var oneway := int(e.get("oneway", 0))
	var out := []
	for i in mini(nodes.size(), pts.size()):
		if int(nodes[i]) != nid:
			continue
		var here := Vector3(pts[i][0], pts[i][1], pts[i][2])
		if i > 0 and oneway >= 0:
			var prev := Vector3(pts[i - 1][0], pts[i - 1][1], pts[i - 1][2])
			out.append({"edge": ei, "dir": 1, "heading": _heading(prev, here), "width": float(e.get("width_m", 8.0)), "from": prev})
		if i < pts.size() - 1 and oneway <= 0:
			var next := Vector3(pts[i + 1][0], pts[i + 1][1], pts[i + 1][2])
			out.append({"edge": ei, "dir": -1, "heading": _heading(next, here), "width": float(e.get("width_m", 8.0)), "from": next})
	return out


static func _heading(from: Vector3, to: Vector3) -> float:
	return atan2(to.x - from.x, to.z - from.z)


## Group approaches into axis 0 and axis 1 by heading; returns the number of axes used.
func _assign_phases(approaches: Array) -> int:
	var tol := deg_to_rad(config.axis_tolerance_deg)
	var a0: float = approaches[0]["heading"]
	var used := 1
	for a: Dictionary in approaches:
		var d := absf(wrapf(a["heading"] - a0, -PI, PI))
		var same := d < tol or d > PI - tol
		a["phase"] = 0 if same else 1
		if not same:
			used = 2
	return used


func cycle_s() -> float:
	return 2.0 * (config.green_s + config.yellow_s + config.all_red_s)


## RED / YELLOW / GREEN for a phase of a signal right now.
func state(nid: int, phase: int, now_s: float = -1.0) -> int:
	if not signals.has(nid):
		return GREEN
	if now_s < 0.0:
		now_s = Time.get_ticks_msec() / 1000.0
	var sig: Dictionary = signals[nid]
	if sig["axes"] == 1:
		var t := fmod(now_s + sig["offset"], config.single_axis_red_every_s)
		return RED if t < config.single_axis_red_s else GREEN
	var half := config.green_s + config.yellow_s + config.all_red_s
	var t2 := fmod(now_s + sig["offset"], 2.0 * half)
	var in_phase := 0 if t2 < half else 1
	var tp := t2 - in_phase * half
	if in_phase != phase:
		return RED
	if tp < config.green_s:
		return GREEN
	if tp < config.green_s + config.yellow_s:
		return YELLOW
	return RED


## Seconds until this phase's current state changes.
func time_left(nid: int, phase: int, now_s: float = -1.0) -> float:
	if not signals.has(nid):
		return INF
	if now_s < 0.0:
		now_s = Time.get_ticks_msec() / 1000.0
	var sig: Dictionary = signals[nid]
	if sig["axes"] == 1:
		var t := fmod(now_s + sig["offset"], config.single_axis_red_every_s)
		return (config.single_axis_red_s - t) if t < config.single_axis_red_s else (config.single_axis_red_every_s - t)
	var half := config.green_s + config.yellow_s + config.all_red_s
	var t2 := fmod(now_s + sig["offset"], 2.0 * half)
	var in_phase := 0 if t2 < half else 1
	var tp := t2 - in_phase * half
	if in_phase != phase:
		return half - tp
	if tp < config.green_s:
		return config.green_s - tp
	if tp < config.green_s + config.yellow_s:
		return config.green_s + config.yellow_s - tp
	return half - tp


## Phase index for travelling edge `ei` in direction `dir` into node `nid`, or -1.
func phase_for(nid: int, ei: int, dir: int) -> int:
	if not signals.has(nid):
		return -1
	for a: Dictionary in signals[nid]["approaches"]:
		if a["edge"] == ei and a["dir"] == dir:
			return int(a["phase"])
	return -1


# ---------------------------------------------------------------- visuals

func _make_materials() -> void:
	for name in ["red", "yellow", "green"]:
		var on := StandardMaterial3D.new()
		var off := StandardMaterial3D.new()
		var col: Color = {"red": Color(1, 0.1, 0.05), "yellow": Color(1, 0.75, 0.1), "green": Color(0.1, 1, 0.3)}[name]
		on.albedo_color = col
		on.emission_enabled = true
		on.emission = col
		on.emission_energy_multiplier = 2.5
		off.albedo_color = col.darkened(0.75)
		_mats[name + "_on"] = on
		_mats[name + "_off"] = off
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.15, 0.15, 0.15)
	_mats["box"] = dark


func _process(delta: float) -> void:
	if car == null:
		return
	_cull_timer -= delta
	if _cull_timer <= 0.0:
		_cull_timer = 1.0
		_spawn_near()
	var now := Time.get_ticks_msec() / 1000.0
	for nid in _heads:
		for h: Dictionary in _heads[nid]:
			var st := state(nid, h["phase"], now)
			var lamps: Array = h["lamps"]
			lamps[0].material_override = _mats["red_on" if st == RED else "red_off"]
			lamps[1].material_override = _mats["yellow_on" if st == YELLOW else "yellow_off"]
			lamps[2].material_override = _mats["green_on" if st == GREEN else "green_off"]


func _spawn_near() -> void:
	var p := car.global_position
	for nid in signals:
		var d: float = p.distance_to(signals[nid]["pos"])
		if d < config.spawn_radius_m and not _heads.has(nid):
			_build_heads(nid)
		elif d > config.spawn_radius_m * 1.3 and _heads.has(nid):
			for h: Dictionary in _heads[nid]:
				(h["node"] as Node3D).queue_free()
			_heads.erase(nid)


func _build_heads(nid: int) -> void:
	var sig: Dictionary = signals[nid]
	var heads := []
	for a: Dictionary in sig["approaches"]:
		var from: Vector3 = a["from"]
		var dir: Vector3 = sig["pos"] - from
		dir.y = 0.0
		if dir.length_squared() < 0.01:
			continue
		dir = dir.normalized()
		# Kerb side of travel (right of travel for -Z forward frames, mirrored where
		# traffic keeps left), so the mast stands on the far kerb corner.
		var right := Vector3(-dir.z, 0.0, dir.x) * world.side_sign()
		var half: float = a["width"] * 0.5
		var oneway := int(_edges[a["edge"]].get("oneway", 0)) != 0
		# Mast arm: pole on the far-right corner, arm out over the approach lanes, head
		# hanging over the middle of the lanes coming toward the signal.
		var lane_mid := 0.0 if oneway else half * 0.5
		# Past the junction by the widest road crossing this approach, not by the
		# approach's own width: a narrow street's pole stood in the lanes of the wide road
		# it crosses (Greenwood Avenue at 3rd Street).
		var cross_half := half
		for o: Dictionary in sig["approaches"]:
			var od: Vector3 = sig["pos"] - (o["from"] as Vector3)
			od.y = 0.0
			if od.length_squared() > 0.01 and absf(od.normalized().dot(dir)) < 0.7:
				cross_half = maxf(cross_half, float(o["width"]) * 0.5)
		var base: Vector3 = sig["pos"] + dir * (cross_half + config.far_side_extra_m) + right * (half + 1.0)
		var root := Node3D.new()
		add_child(root)
		root.global_position = Vector3(base.x, sig["pos"].y, base.z)
		var pole := MeshInstance3D.new()
		var pm := CylinderMesh.new()
		pm.top_radius = 0.1
		pm.bottom_radius = 0.14
		pm.height = config.head_height_m + 1.0
		pole.mesh = pm
		pole.material_override = _mats["box"]
		pole.position = Vector3(0, (config.head_height_m + 1.0) * 0.5, 0)
		root.add_child(pole)
		# Solid, like a real pole (the telemetry names it in `hit` events).
		var body := StaticBody3D.new()
		body.name = "signal pole"
		var shape := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.14
		cyl.height = config.head_height_m + 1.0
		shape.shape = cyl
		body.add_child(shape)
		body.position = pole.position
		root.add_child(body)
		var arm_len := (half + 1.0) - lane_mid
		var arm := MeshInstance3D.new()
		var am := CylinderMesh.new()
		am.top_radius = 0.07
		am.bottom_radius = 0.07
		am.height = arm_len
		arm.mesh = am
		arm.material_override = _mats["box"]
		var arm_mid := -right * (arm_len * 0.5)
		arm.position = Vector3(arm_mid.x, config.head_height_m + 0.9, arm_mid.z)
		arm.look_at_from_position(arm.position, arm.position + right, Vector3.UP)
		arm.rotate_object_local(Vector3.RIGHT, PI / 2)  # cylinder axis (Y) along the arm
		root.add_child(arm)
		var head := Node3D.new()
		var hang := -right * arm_len
		head.position = Vector3(hang.x, config.head_height_m, hang.z)
		head.look_at_from_position(head.position, head.position + dir, Vector3.UP)
		root.add_child(head)
		var box := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.4, 1.1, 0.3)
		box.mesh = bm
		box.material_override = _mats["box"]
		head.add_child(box)
		var lamps := []
		for i in 3:
			var lamp := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.14
			sm.height = 0.28
			lamp.mesh = sm
			lamp.position = Vector3(0, 0.35 - i * 0.35, 0.16)  # +Z faces the approach after look_at(dir)
			head.add_child(lamp)
			lamps.append(lamp)
		heads.append({"node": root, "lamps": lamps, "phase": int(a["phase"])})
	_heads[nid] = heads
