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
# Every pole, arm, head box and lamp near the car is one instance in one of four
# MultiMeshes: four draw calls for all the lights in view. One mesh per piece was six
# draws a head, 834 in Manhattan, most of the headset's frame. Lamps are coloured per
# instance (lit bright, unlit dark) and only rewritten when a signal changes state.
# Poles within `solid_radius_m` also get a collision body (the telemetry names it).

var _pieces: Dictionary = {}       # "pole" | "arm" | "box" | "lamp" → MultiMeshInstance3D
var _near: Dictionary = {}         # node id → Array of head dicts {pole, arm, box, lamps, phase}
var _build_queue: Array[int] = []  # node ids waiting to be added, nearest first
var _dirty := false                # instance buffers need rewriting
var _lamp_timer := 0.0
var _lamp_index: Array = []        # [node id, head index, lamp 0..2] per lamp instance
var _lamp_state: PackedInt32Array = []
var _bodies: Dictionary = {}       # node id → Array of StaticBody3D
var _cells: Dictionary = {}        # "cx_cz" → Array of node ids (spatial buckets)
const CELL_M := 250.0
const LAMP_COLORS := [Color(1, 0.1, 0.05), Color(1, 0.75, 0.1), Color(0.1, 1, 0.3)]


func _make_materials() -> void:
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.15, 0.15, 0.15)
	var lamp := StandardMaterial3D.new()
	lamp.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lamp.vertex_color_use_as_albedo = true
	var pole := CylinderMesh.new()
	pole.top_radius = 0.1
	pole.bottom_radius = 0.14
	pole.height = 1.0
	pole.radial_segments = 8
	pole.rings = 1
	var arm := CylinderMesh.new()
	arm.top_radius = 0.07
	arm.bottom_radius = 0.07
	arm.height = 1.0
	arm.radial_segments = 6
	arm.rings = 1
	var box := BoxMesh.new()
	box.size = Vector3(0.4, 1.1, 0.3)
	var sphere := SphereMesh.new()
	sphere.radius = 0.14
	sphere.height = 0.28
	sphere.radial_segments = 8
	sphere.rings = 4
	for name: String in ["pole", "arm", "box", "lamp"]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = name == "lamp"
		mm.mesh = {"pole": pole, "arm": arm, "box": box, "lamp": sphere}[name]
		var mmi := MultiMeshInstance3D.new()
		mmi.name = name
		mmi.multimesh = mm
		mmi.material_override = lamp if name == "lamp" else dark
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
		_pieces[name] = mmi
	for nid: int in signals:
		var pos: Vector3 = signals[nid]["pos"]
		var key := "%d_%d" % [floori(pos.x / CELL_M), floori(pos.z / CELL_M)]
		if not _cells.has(key):
			_cells[key] = []
		(_cells[key] as Array).append(nid)


func _process(delta: float) -> void:
	var t_cost := Time.get_ticks_usec()
	_process_body(delta)
	FrameCost.add("signals", t_cost)


func _process_body(delta: float) -> void:
	if car == null:
		return
	_cull_timer -= delta
	if _cull_timer <= 0.0:
		_cull_timer = 1.0
		_spawn_near()
	# A few signals built per frame, so a dense block never lands in one frame.
	var built := 0
	while not _build_queue.is_empty() and built < config.builds_per_frame:
		var nid: int = _build_queue.pop_front()
		if not _near.has(nid) and signals.has(nid):
			_near[nid] = _build_heads(nid)
			_dirty = true
			built += 1
	_lamp_timer -= delta
	if _dirty:
		_dirty = false
		_rebuild_instances()
		_lamp_timer = 0.0
	if _lamp_timer <= 0.0:
		_lamp_timer = config.lamp_update_s
		_update_lamps()


## Which signals should be up: queues new ones (nearest first), drops far ones, and keeps
## collision on the poles close to the car. Looks only at the buckets around the car.
func _spawn_near() -> void:
	var p := car.global_position
	var r := config.spawn_radius_m
	var reach := ceili(r * 1.3 / CELL_M)
	var cx := floori(p.x / CELL_M)
	var cz := floori(p.z / CELL_M)
	var want: Array = []
	var seen: Dictionary = {}
	for dx in range(-reach, reach + 1):
		for dz in range(-reach, reach + 1):
			for nid: int in _cells.get("%d_%d" % [cx + dx, cz + dz], []):
				var d: float = p.distance_to(signals[nid]["pos"])
				seen[nid] = d
				if d < r and not _near.has(nid) and not _build_queue.has(nid):
					want.append([d, nid])
	want.sort()
	for w: Array in want:
		_build_queue.append(w[1])
	for nid: int in _near.keys():
		if float(seen.get(nid, INF)) > r * 1.3:
			_near.erase(nid)
			_dirty = true
	for nid: int in _bodies.keys():
		if float(seen.get(nid, INF)) > config.solid_radius_m * 1.3 or not _near.has(nid):
			for b: StaticBody3D in _bodies[nid]:
				b.queue_free()
			_bodies.erase(nid)
	for nid: int in _near:
		if not _bodies.has(nid) and float(seen.get(nid, INF)) < config.solid_radius_m:
			var list: Array = []
			for h: Dictionary in _near[nid]:
				var body := StaticBody3D.new()
				body.name = "signal pole"
				var shape := CollisionShape3D.new()
				var cyl := CylinderShape3D.new()
				cyl.radius = 0.14
				cyl.height = config.head_height_m + 1.0
				shape.shape = cyl
				body.add_child(shape)
				add_child(body)
				body.global_transform = Transform3D(Basis(), (h["pole"] as Transform3D).origin)
				list.append(body)
			_bodies[nid] = list


## The heads of one signal as transforms (no nodes): pole on the far kerb corner, arm out
## over the approach lanes, head hanging over the middle of the lanes it faces.
func _build_heads(nid: int) -> Array:
	var sig: Dictionary = signals[nid]
	var heads := []
	var h := config.head_height_m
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
		base.y = sig["pos"].y
		var arm_len := (half + 1.0) - lane_mid
		var arm_basis := Basis.looking_at(right, Vector3.UP) * Basis(Vector3.RIGHT, PI / 2)
		var head := Transform3D(Basis.looking_at(dir, Vector3.UP), base - right * arm_len + Vector3.UP * h)
		var lamps := []
		for i in 3:
			lamps.append(head * Transform3D(Basis(), Vector3(0, 0.35 - i * 0.35, 0.16)))
		heads.append({
			"pole": Transform3D(Basis.from_scale(Vector3(1, h + 1.0, 1)), base + Vector3.UP * (h + 1.0) * 0.5),
			"arm": Transform3D(arm_basis * Basis.from_scale(Vector3(1, arm_len, 1)),
				base - right * (arm_len * 0.5) + Vector3.UP * (h + 0.9)),
			"box": head, "lamps": lamps, "phase": int(a["phase"]),
		})
	return heads


func _rebuild_instances() -> void:
	var heads: Array = []
	_lamp_index.clear()
	for nid: int in _near:
		var list: Array = _near[nid]
		for i in list.size():
			heads.append(list[i])
			for l in 3:
				_lamp_index.append([nid, i, l])
	for name: String in ["pole", "arm", "box"]:
		var mm := (_pieces[name] as MultiMeshInstance3D).multimesh
		mm.instance_count = heads.size()
		for i in heads.size():
			mm.set_instance_transform(i, heads[i][name])
	var lamps := (_pieces["lamp"] as MultiMeshInstance3D).multimesh
	lamps.instance_count = _lamp_index.size()
	var k := 0
	for hd: Dictionary in heads:
		for xf: Transform3D in hd["lamps"]:
			lamps.set_instance_transform(k, xf)
			k += 1
	_lamp_state.resize(_lamp_index.size())
	_lamp_state.fill(-1)


## Lamp colours: lit or dark per the signal's state, written only where it changed.
func _update_lamps() -> void:
	var lamps := (_pieces["lamp"] as MultiMeshInstance3D).multimesh
	var now := Time.get_ticks_msec() / 1000.0
	var last_nid := -1
	var last_phase := -1
	var st := RED
	for i in _lamp_index.size():
		var idx: Array = _lamp_index[i]
		var nid: int = idx[0]
		var phase: int = (_near[nid][idx[1]] as Dictionary)["phase"]
		if nid != last_nid or phase != last_phase:
			st = state(nid, phase, now)
			last_nid = nid
			last_phase = phase
		var lamp: int = idx[2]
		var lit := int(lamp == 0 and st == RED or lamp == 1 and st == YELLOW or lamp == 2 and st == GREEN)
		if _lamp_state[i] != lit:
			_lamp_state[i] = lit
			var c: Color = LAMP_COLORS[lamp]
			lamps.set_instance_color(i, c if lit else c.darkened(0.75))
