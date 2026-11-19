class_name SpeedSigns
extends Node3D
## Roadside signs built from the road graph. Speed limits: one where a road's limit changes
## (no other road at that node carries the same limit) or where a road begins, and a
## reminder every spacing_m along it. Stop and yield: at the graph's stop and give_way
## nodes, on each approach they apply to (the same rule RulesEngine uses: a directed
## control follows its direction; an undirected one at a junction belongs to the
## lowest-class street there). All on the kerb side for the city's driving side, facing the
## traffic they apply to. Placements are computed once; only signs within spawn_radius_m of
## the car exist as nodes. Numbers in resources/signs.tres; units from the city.

var config: SignConfig
var world: TileWorld
var car: Node3D
## Every sign: {pos: Vector3, facing: Vector3 (toward the traffic), kind: "limit" | "stop"
## | "yield", mph: int (limit signs)}
var placements: Array[Dictionary] = []
var _stop_mat: StandardMaterial3D
var _spawned: Dictionary = {}  # placement index → Node3D
var _cull_timer := 0.0
var _face_mat: StandardMaterial3D
var _post_mat: StandardMaterial3D
var _units := "metric"


func setup(tile_world: TileWorld, vehicle: Node3D, cfg: SignConfig) -> void:
	world = tile_world
	car = vehicle
	config = cfg
	_units = Units.mode(world)
	_face_mat = StandardMaterial3D.new()
	_face_mat.albedo_color = Color.WHITE
	_face_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_post_mat = StandardMaterial3D.new()
	_post_mat.albedo_color = Color(0.45, 0.45, 0.47)
	_stop_mat = StandardMaterial3D.new()
	_stop_mat.albedo_color = config.stop_color
	_stop_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	placements = _plan()
	var stops := _plan_stops()
	placements.append_array(stops)
	print("signs: %d speed limit, %d stop and yield placed" % [placements.size() - stops.size(), stops.size()])


## How many placements of a kind ("limit", "stop", "yield").
func count(kind: String) -> int:
	var n := 0
	for pl in placements:
		if str(pl.get("kind", "limit")) == kind:
			n += 1
	return n


## Stop and yield signs on every approach their control applies to.
func _plan_stops() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var g: Dictionary = world.meta.get("graph", {})
	var edges: Array = g.get("edges", [])
	var side := world.side_sign()
	# Edges touching each node anywhere along them (stop nodes are often mid-way).
	var at_node: Dictionary = {}
	for i in edges.size():
		for n: Variant in edges[i]["nodes"]:
			var key := int(n)
			if not at_node.has(key):
				at_node[key] = []
			(at_node[key] as Array).append(i)
	for c: Dictionary in g.get("controls", []):
		var kind := str(c.get("type", ""))
		if kind != "stop" and kind != "give_way":
			continue
		var nid := int(c["node"])
		var ways: Array = at_node.get(nid, [])
		for i: int in ways:
			var e: Dictionary = edges[i]
			var nodes: Array = e["nodes"]
			var pts: Array = e["points"]
			var k := -1  # JSON numbers are floats: Array.find(int) never matches, so compare by value
			for ni in nodes.size():
				if int(nodes[ni]) == nid:
					k = ni
					break
			if k < 0 or k >= pts.size() or pts.size() < 2:
				continue
			for forward: bool in _control_directions(c, i, k, nodes.size(), ways, edges):
				# The approach runs toward the node in this direction; stand the sign just
				# before it, kerb side, facing back at the traffic.
				var prev_i := k - 1 if forward else k + 1
				if prev_i < 0 or prev_i >= pts.size():
					prev_i = k + 1 if forward else k - 1  # the node ends the edge: use the other side
					if prev_i < 0 or prev_i >= pts.size():
						continue
				var node_p := Vector3(pts[k][0], pts[k][1], pts[k][2])
				var prev_p := Vector3(pts[prev_i][0], pts[prev_i][1], pts[prev_i][2])
				var dir := node_p - prev_p  # direction of travel toward the node
				if (prev_i > k) == forward:
					dir = -dir
				dir.y = 0.0
				if dir.length_squared() < 0.0001:
					continue
				dir = dir.normalized()
				var kerb := dir.cross(Vector3.UP) * side
				var half_w := float(e.get("width_m", 8.0)) * 0.5 + config.kerb_margin_m
				var pos := node_p - dir * config.stop_setback_m + kerb * half_w
				out.append({"pos": pos, "facing": -dir, "kind": "stop" if kind == "stop" else "yield", "mph": 0})
	return out


## Which directions of travel along edge `ei` (true = node order) a control at the node
## (index `k` of that edge's nodes) applies to. Mirrors RulesEngine._applies.
func _control_directions(c: Dictionary, ei: int, k: int, n_nodes: int, ways: Array, edges: Array) -> Array:
	var direction := str(c.get("direction", ""))
	if direction == "forward":
		return [true]
	if direction == "backward":
		return [false]
	if direction == "both":
		return [true, false]
	# Undirected. At an edge end the approach is the direction that reaches the node; in
	# the middle of an edge both directions pass it.
	var toward: Array = []
	if k == n_nodes - 1:
		toward = [true]
	elif k == 0:
		toward = [false]
	else:
		toward = [true, false]
	if str(c.get("stop", "")) == "all" or ways.size() <= 1:
		return toward
	var my_rank := RulesEngine._class_rank(str(edges[ei].get("highway", "")))
	for j: int in ways:
		if j != ei and RulesEngine._class_rank(str(edges[j].get("highway", ""))) < my_rank:
			return toward
	return []


## Speed shown on a sign for an edge, in the city's unit (mph, or km/h for metric).
func limit_for(e: Dictionary) -> int:
	var mps := float(e.get("maxspeed_mps", 0.0))
	if mps <= 0.0:
		return 0
	return roundi(mps * 2.23694) if _units != "metric" else roundi(mps * 3.6)


func _plan() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var edges: Array = world.meta.get("graph", {}).get("edges", [])
	var at_node: Dictionary = {}  # node id → Array of edge indices
	for i in edges.size():
		var nodes: Array = edges[i]["nodes"]
		for key: Variant in [int(nodes[0]), int(nodes[nodes.size() - 1])]:
			if not at_node.has(key):
				at_node[key] = []
			(at_node[key] as Array).append(i)
	var side := world.side_sign()
	for i in edges.size():
		var e: Dictionary = edges[i]
		var limit := limit_for(e)
		if limit <= 0 or bool(e.get("roundabout", false)) or config.skip_highway.has(str(e.get("highway", ""))):
			continue
		var pts: Array = e["points"]
		if pts.size() < 2:
			continue
		var p := PackedVector3Array()
		for q: Array in pts:
			p.append(Vector3(q[0], q[1], q[2]))
		var nodes: Array = e["nodes"]
		var oneway := int(e.get("oneway", 0))
		var half_w := float(e.get("width_m", 8.0)) * 0.5 + config.kerb_margin_m
		# Each direction of travel: forward (node order) always; backward on two-way roads.
		for forward: bool in ([true] if oneway != 0 else [true, false]):
			var line := p if forward else _reversed(p)
			var entry := int(nodes[0]) if forward else int(nodes[nodes.size() - 1])
			var changes := true
			for j: int in at_node.get(entry, []):
				if j != i and limit_for(edges[j]) == limit:
					changes = false
					break
			var length := _length(line)
			var marks := PackedFloat32Array()
			if changes:
				marks.append(minf(config.setback_m, length * 0.5))
			var s := config.spacing_m
			while s < length - config.setback_m:
				marks.append(s)
				s += config.spacing_m
			for m in marks:
				var at := _along(line, m)
				var dir: Vector3 = at["dir"]
				var kerb := dir.cross(Vector3.UP).normalized() * side
				out.append({"pos": (at["point"] as Vector3) + kerb * half_w, "facing": -dir, "mph": limit})
	return out


func _process(delta: float) -> void:
	var t_cost := Time.get_ticks_usec()
	_process_body(delta)
	FrameCost.add("signs", t_cost)


func _process_body(delta: float) -> void:
	if car == null or placements.is_empty():
		return
	_cull_timer -= delta
	if _cull_timer > 0.0:
		return
	_cull_timer = config.cull_s
	var here := car.global_position
	var r2 := config.spawn_radius_m * config.spawn_radius_m
	for i in placements.size():
		var near := here.distance_squared_to(placements[i]["pos"]) < r2
		if near and not _spawned.has(i):
			_spawned[i] = _make_sign(placements[i])
		elif not near and _spawned.has(i):
			(_spawned[i] as Node3D).queue_free()
			_spawned.erase(i)


func _make_sign(pl: Dictionary) -> Node3D:
	var kind := str(pl.get("kind", "limit"))
	if kind != "limit":
		return _make_stop_sign(pl, kind == "stop")
	var root := Node3D.new()
	var facing: Vector3 = pl["facing"]
	root.global_transform = Transform3D(Basis.looking_at(facing, Vector3.UP), pl["pos"])
	add_child(root)
	var post := MeshInstance3D.new()
	var pm := BoxMesh.new()
	var post_h := config.post_height_m + config.face_size_m.y * 0.5
	pm.size = Vector3(0.07, post_h, 0.07)
	post.mesh = pm
	post.material_override = _post_mat
	post.position = Vector3(0.0, post_h * 0.5, 0.0)
	root.add_child(post)
	var face := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = config.face_size_m
	face.mesh = quad
	face.material_override = _face_mat
	# QuadMesh faces +Z; looking_at points -Z at the traffic, so turn the face around.
	face.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	face.position = Vector3(0.0, config.post_height_m + config.face_size_m.y * 0.5, -0.04)
	root.add_child(face)
	var label := Label3D.new()
	label.text = (config.text_imperial if _units != "metric" else config.text_metric) % int(pl["mph"])
	label.font_size = config.font_size
	label.pixel_size = 0.0018
	label.modulate = Color.BLACK
	label.outline_size = 0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	label.position = Vector3(0.0, config.post_height_m + config.face_size_m.y * 0.5, -0.05)
	root.add_child(label)
	return root


## A red octagon reading STOP, or a red triangle (point down) reading YIELD, on a post.
func _make_stop_sign(pl: Dictionary, stop: bool) -> Node3D:
	var root := Node3D.new()
	var facing: Vector3 = pl["facing"]
	root.global_transform = Transform3D(Basis.looking_at(facing, Vector3.UP), pl["pos"])
	add_child(root)
	var size := config.stop_face_m
	var centre_h := config.stop_post_height_m + size * 0.5
	var post := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(0.07, centre_h, 0.07)
	post.mesh = pm
	post.material_override = _post_mat
	post.position = Vector3(0.0, centre_h * 0.5, 0.0)
	root.add_child(post)
	var face := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.radial_segments = 8 if stop else 3
	cm.top_radius = size * 0.5
	cm.bottom_radius = size * 0.5
	cm.height = 0.03
	face.mesh = cm
	face.material_override = _stop_mat
	# The cylinder's axis is Y; lay it along the road so the flat face meets the traffic,
	# then spin it about its own axis: an octagon with a flat edge on top, a triangle with
	# its point down. (Spinning about Z instead tilts the face and it hides the lettering.)
	face.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	face.rotate_object_local(Vector3.UP, deg_to_rad(22.5 if stop else 180.0))
	face.position = Vector3(0.0, centre_h, -0.04)
	root.add_child(face)
	var label := Label3D.new()
	label.text = config.stop_text if stop else config.yield_text
	label.font_size = config.stop_font_size if stop else int(config.stop_font_size * 0.5)
	label.pixel_size = 0.0018
	label.modulate = Color.WHITE
	label.outline_size = 0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	label.position = Vector3(0.0, centre_h + (0.0 if stop else size * 0.1), -0.07)
	root.add_child(label)
	return root


static func _reversed(p: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in range(p.size() - 1, -1, -1):
		out.append(p[i])
	return out


static func _length(p: PackedVector3Array) -> float:
	var s := 0.0
	for i in range(p.size() - 1):
		s += p[i].distance_to(p[i + 1])
	return s


## Point and direction `dist` metres along the line.
static func _along(p: PackedVector3Array, dist: float) -> Dictionary:
	var s := 0.0
	for i in range(p.size() - 1):
		var seg := p[i].distance_to(p[i + 1])
		if s + seg >= dist or i == p.size() - 2:
			var t := clampf((dist - s) / maxf(seg, 0.001), 0.0, 1.0)
			var d := p[i + 1] - p[i]
			d.y = 0.0
			return {"point": p[i].lerp(p[i + 1], t), "dir": d.normalized() if d.length_squared() > 0.0001 else Vector3.FORWARD}
		s += seg
	return {"point": p[0], "dir": Vector3.FORWARD}
