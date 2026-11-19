class_name Navigator
extends Node3D
## Picks a destination street, routes to it on the road graph, draws the route and the
## destination for the minimap (render layer MiniMap.MARKER_LAYER), and keeps a turn-by-turn
## instruction up to date. Reroutes when the car strays, picks a new destination on arrival.

signal destination_changed(name: String)
signal arrived(name: String)
## Spoken prompt requests: "In 500 feet, turn left onto Bond Street".
signal announce(text: String)

@export var min_distance_m: float = 600.0
@export var max_distance_m: float = 2500.0
@export var arrive_radius_m: float = 25.0
@export var reroute_distance_m: float = 60.0
@export var update_interval_s: float = 0.25
@export var route_width_m: float = 8.0
@export var route_lift_m: float = 1.5
## Turns sharper than this are announced; gentler bends are "continue".
@export var turn_angle_deg: float = 35.0
## Each maneuver is spoken twice: once this far ahead, once close.
@export var announce_far_m: float = 250.0
@export var announce_near_m: float = 60.0

var world: TileWorld
var car: Node3D
var graph: RoadGraph
var destination_name: String = ""
var destination_pos: Vector3 = Vector3.ZERO
var instruction: String = ""
var remaining_m: float = 0.0
var route_ids: PackedInt64Array = PackedInt64Array()
var _route_pts: PackedVector3Array = PackedVector3Array()
var _cum: PackedFloat32Array = PackedFloat32Array()  # cumulative distance per route point
var _maneuvers: Array = []  # [point index, text]
var _announced: Dictionary = {}  # maneuver index → stage spoken (1 far, 2 near)
var _units: String = "metric"
var places: Places
var _timer := 0.0
var _arrived_timer := 0.0
var _route_mesh: MeshInstance3D
var _dest_mesh: MeshInstance3D
var _rng := RandomNumberGenerator.new()


## Drop the route and destination: just driving around, no prompts.
func clear_destination() -> void:
	_arrived_timer = 0.0
	destination_name = ""
	destination_pos = Vector3.ZERO
	instruction = ""
	remaining_m = 0.0
	route_ids = PackedInt64Array()
	_route_pts = PackedVector3Array()
	_cum = PackedFloat32Array()
	_maneuvers = []
	_announced.clear()
	if _route_mesh:
		_route_mesh.mesh = null
	if _dest_mesh:
		_dest_mesh.mesh = null
	destination_changed.emit("")


func has_destination() -> bool:
	return destination_name != ""


func setup(tile_world: TileWorld, vehicle: Node3D) -> void:
	world = tile_world
	car = vehicle
	graph = RoadGraph.new(world.meta.get("graph", {}))
	_units = Units.mode(world)
	places = Places.new(world)
	_route_mesh = MeshInstance3D.new()
	_route_mesh.layers = 1 << (MiniMap.MARKER_LAYER - 1)
	add_child(_route_mesh)
	_dest_mesh = MeshInstance3D.new()
	_dest_mesh.layers = 1 << (MiniMap.MARKER_LAYER - 1)
	add_child(_dest_mesh)
	_rng.randomize()


## Choose a random named street at a sensible distance that the graph can reach.
func pick_destination() -> void:
	var spawns: Array = world.spawns()
	if spawns.is_empty() or car == null:
		return
	var here := car.global_position
	for attempt in 40:
		var sp: Dictionary = spawns[_rng.randi_range(0, spawns.size() - 1)]
		var p: Array = sp["position"]
		var pos := Vector3(p[0], p[1], p[2])
		var d := here.distance_to(pos)
		if d < min_distance_m or d > max_distance_m:
			continue
		if str(sp["name"]) == destination_name:
			continue
		if _route_to(pos):
			destination_name = str(sp["name"])
			destination_pos = pos
			_draw_destination()
			destination_changed.emit(destination_name)
			announce.emit("New destination: %s, %s away" % [destination_name, Units.spoken(_cum[_cum.size() - 1], _units)])
			return
	instruction = "No reachable destination found"


## Route to a street or address. False if unknown or unreachable.
func set_destination(text: String) -> bool:
	var place := places.resolve(text)
	if place.is_empty():
		return false
	return set_destination_position(place["position"], str(place["name"]))


## Route to a point on the map (snapped to the nearest road). False if unreachable.
func set_destination_position(pos: Vector3, name: String) -> bool:
	if not _route_to(pos):
		return false
	destination_name = name
	destination_pos = pos
	_draw_destination()
	destination_changed.emit(destination_name)
	announce.emit("New destination: %s, %s away" % [destination_name, Units.spoken(_cum[_cum.size() - 1], _units)])
	return true


## Street names and addresses matching the text, for a picker.
func matching_streets(text: String, limit: int = 8) -> PackedStringArray:
	return places.matches(text, limit)


func _route_to(pos: Vector3) -> bool:
	_arrived_timer = 0.0
	var a := graph.nearest_node(car.global_position)
	var b := graph.nearest_node(pos)
	route_ids = graph.route(a, b)
	if route_ids.size() < 2:
		return false
	_route_pts = PackedVector3Array()
	_cum = PackedFloat32Array()
	var total := 0.0
	for i in route_ids.size():
		var p: Vector3 = graph.nodes[route_ids[i]]
		if i > 0:
			total += p.distance_to(_route_pts[i - 1])
		_route_pts.append(p)
		_cum.append(total)
	_build_maneuvers()
	_announced.clear()
	_draw_route()
	return true


func _build_maneuvers() -> void:
	_maneuvers = []
	var n := route_ids.size()
	for i in range(1, n - 1):
		var e_in := graph.edge_between(route_ids[i - 1], route_ids[i])
		var e_out := graph.edge_between(route_ids[i], route_ids[i + 1])
		var din := (_route_pts[i] - _route_pts[i - 1])
		var dout := (_route_pts[i + 1] - _route_pts[i])
		din.y = 0.0
		dout.y = 0.0
		if din.length_squared() < 0.01 or dout.length_squared() < 0.01:
			continue
		var angle := rad_to_deg(din.signed_angle_to(dout, Vector3.UP))
		var in_rb := graph.edge_is_roundabout(e_in)
		var out_rb := graph.edge_is_roundabout(e_out)
		var name_out := graph.edge_name(e_out)
		if out_rb and not in_rb:
			_maneuvers.append([i, "enter the roundabout"])
		elif in_rb and not out_rb:
			_maneuvers.append([i, "exit the roundabout onto %s" % name_out])
		elif not in_rb and absf(angle) >= turn_angle_deg:
			var side := "left" if angle > 0.0 else "right"
			_maneuvers.append([i, "turn %s onto %s" % [side, name_out]])
		elif not in_rb and e_out != e_in and name_out != graph.edge_name(e_in) and absf(angle) >= 15.0:
			var side2 := "left" if angle > 0.0 else "right"
			_maneuvers.append([i, "bear %s onto %s" % [side2, name_out]])
	_maneuvers.append([n - 1, "arrive at %s" % destination_name])


func _process(delta: float) -> void:
	var t_cost := Time.get_ticks_usec()
	_process_body(delta)
	FrameCost.add("navigator", t_cost)


func _process_body(delta: float) -> void:
	if car == null or _route_pts.is_empty():
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = update_interval_s
	var here := car.global_position
	if here.distance_to(destination_pos) < arrive_radius_m or here.distance_to(_route_pts[_route_pts.size() - 1]) < arrive_radius_m:
		if _arrived_timer <= 0.0:
			arrived.emit(destination_name)
			instruction = "You have arrived at %s" % destination_name
			announce.emit("You have arrived at %s" % destination_name)
		_arrived_timer += update_interval_s
		if _arrived_timer > 3.0:
			_arrived_timer = 0.0
			pick_destination()
		return
	# Nearest route segment to the car.
	var best_i := 0
	var best_d := INF
	var best_t := 0.0
	for i in range(_route_pts.size() - 1):
		var a := _route_pts[i]
		var ab := _route_pts[i + 1] - a
		var t := clampf((here - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
		var d := here.distance_squared_to(a + ab * t)
		if d < best_d:
			best_d = d
			best_i = i
			best_t = t
	if sqrt(best_d) > reroute_distance_m:
		if _route_to(destination_pos):
			instruction = "Rerouting"
			announce.emit("Rerouting")
		return
	var along := _cum[best_i] + best_t * (_cum[best_i + 1] - _cum[best_i])
	remaining_m = _cum[_cum.size() - 1] - along
	for mi in _maneuvers.size():
		var m: Array = _maneuvers[mi]
		var idx: int = m[0]
		if idx > best_i or (idx == best_i + 1):
			var dist := _cum[idx] - along
			if dist < -5.0:
				continue
			var text: String = m[1]
			if text.begins_with("arrive"):
				instruction = "Arrive at %s in %s" % [destination_name, _fmt(dist)]
			else:
				instruction = "In %s, %s" % [_fmt(dist), text]
			var stage: int = _announced.get(mi, 0)
			if stage < 1 and dist <= announce_far_m:
				_announced[mi] = 1
				announce.emit("In %s, %s" % [Units.spoken(dist, _units), text])
			elif stage < 2 and announce_near_m > 0.0 and dist <= announce_near_m:
				_announced[mi] = 2
				announce.emit(text)
			return
	instruction = "Continue"


func _fmt(d: float) -> String:
	return Units.distance(d, _units)


func _draw_route() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := route_width_m * 0.5
	var n := _route_pts.size()
	var left := PackedVector3Array()
	var right := PackedVector3Array()
	for i in n:
		var t := Vector3.ZERO
		if i > 0:
			t += _route_pts[i] - _route_pts[i - 1]
		if i < n - 1:
			t += _route_pts[i + 1] - _route_pts[i]
		t.y = 0.0
		t = t.normalized() if t.length_squared() > 0.0001 else Vector3.FORWARD
		var side := Vector3(t.z, 0.0, -t.x) * half
		var p := _route_pts[i] + Vector3.UP * route_lift_m
		left.append(p + side)
		right.append(p - side)
	for i in range(n - 1):
		st.set_normal(Vector3.UP)
		st.add_vertex(left[i])
		st.add_vertex(right[i])
		st.add_vertex(left[i + 1])
		st.add_vertex(right[i])
		st.add_vertex(right[i + 1])
		st.add_vertex(left[i + 1])
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.2, 0.8, 1.0)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(mat)
	_route_mesh.mesh = st.commit()


func _draw_destination() -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 14.0
	mesh.bottom_radius = 14.0
	mesh.height = 0.5
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.2, 1.0, 0.4)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material = mat
	_dest_mesh.mesh = mesh
	_dest_mesh.global_position = destination_pos + Vector3.UP * (route_lift_m + 0.5)
