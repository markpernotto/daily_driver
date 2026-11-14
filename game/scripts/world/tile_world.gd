class_name TileWorld
extends Node3D
## Streams generated map tiles (world/tiles/<city>/tile_<x>_<z>.glb + tiles.json) around a
## target. Collision is built at load with create_trimesh_collision(); far tiles are freed.

## City folder under res://world/tiles. Empty means "whatever Session.city says".
@export var city: String = ""
@export var target_path: NodePath
@export var load_radius_tiles: int = 2
@export var unload_radius_tiles: int = 3
@export var max_loads_per_frame: int = 1

var meta: Dictionary = {}
var tile_size: float = 500.0
var _target: Node3D
var _loaded: Dictionary = {}   # "x_z" → Node3D
var _available: Dictionary = {} # "x_z" → {x, z}
var _pending: Array[String] = []
## Road graph edges bucketed by cell so nearest-road lookups touch a handful of edges.
const GRID_CELL_M := 250.0
var _edge_cells: Dictionary = {}  # "cx_cz" → PackedInt32Array of edge indices


func _ready() -> void:
	_target = get_node_or_null(target_path)
	if city == "":
		Session.ensure()
		city = Session.city
	var path := tiles_dir() + "/tiles.json"
	if not FileAccess.file_exists(path):
		push_warning("TileWorld: %s missing. Run `uv run pipeline --city %s build` in pipeline/." % [path, city])
		return
	meta = JSON.parse_string(FileAccess.get_file_as_string(path))
	tile_size = float(meta.get("tile_size_m", 500.0))
	for t: Dictionary in meta.get("tiles", []):
		_available["%d_%d" % [int(t["x"]), int(t["z"])]] = t
	_index_edges()
	print("TileWorld: %d tiles available, %s" % [_available.size(), meta.get("attribution", "")])


func _index_edges() -> void:
	var edges: Array = meta.get("graph", {}).get("edges", [])
	for i in edges.size():
		var pts: Array = edges[i]["points"]
		for j in range(pts.size() - 1):
			var a := Vector3(pts[j][0], pts[j][1], pts[j][2])
			var b := Vector3(pts[j + 1][0], pts[j + 1][1], pts[j + 1][2])
			var steps := maxi(1, ceili(a.distance_to(b) / (GRID_CELL_M * 0.5)))
			for k in steps + 1:
				var q := a.lerp(b, float(k) / steps)
				var key := "%d_%d" % [floori(q.x / GRID_CELL_M), floori(q.z / GRID_CELL_M)]
				if not _edge_cells.has(key):
					_edge_cells[key] = PackedInt32Array()
				var cell: PackedInt32Array = _edge_cells[key]
				if cell.is_empty() or cell[cell.size() - 1] != i:
					cell.append(i)
					_edge_cells[key] = cell


## Nearest road graph edge to a world position. Returns {} when the city has no graph, else
## {edge: Dictionary, point: Vector3, dir: Vector3 (along the edge), distance: float}.
func nearest_edge(from: Vector3) -> Dictionary:
	var edges: Array = meta.get("graph", {}).get("edges", [])
	if edges.is_empty():
		return {}
	var cx := floori(from.x / GRID_CELL_M)
	var cz := floori(from.z / GRID_CELL_M)
	var best := {}
	var best_d := INF
	var seen: Dictionary = {}
	for ring in 3:
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				for i in _edge_cells.get("%d_%d" % [cx + dx, cz + dz], PackedInt32Array()):
					if seen.has(i):
						continue
					seen[i] = true
					var hit := _nearest_on_edge(edges[i], from)
					if hit["distance"] < best_d:
						best_d = hit["distance"]
						best = hit
		# A ring fully enclosing the point: nothing in an outer ring can be nearer than
		# the remaining margin to the ring's edge, so stop once a hit is inside that margin.
		if not best.is_empty() and best_d < GRID_CELL_M * ring:
			break
	if best.is_empty():
		for e: Dictionary in edges:
			var hit := _nearest_on_edge(e, from)
			if hit["distance"] < best_d:
				best_d = hit["distance"]
				best = hit
	return best


func _nearest_on_edge(e: Dictionary, from: Vector3) -> Dictionary:
	var pts: Array = e["points"]
	var best_d := INF
	var best_q := from
	var best_dir := Vector3.FORWARD
	for i in range(pts.size() - 1):
		var a := Vector3(pts[i][0], pts[i][1], pts[i][2])
		var b := Vector3(pts[i + 1][0], pts[i + 1][1], pts[i + 1][2])
		var ab := b - a
		var t := clampf((from - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
		var q := a + ab * t
		var d := from.distance_squared_to(q)
		if d < best_d:
			best_d = d
			best_q = q
			best_dir = ab.normalized()
	return {"edge": e, "point": best_q, "dir": best_dir, "distance": sqrt(best_d)}


## Like nearest_edge, but a one-way edge pointing away from `toward` is passed over, so a
## lesson start snaps to the carriageway that leads to its destination. The returned "dir"
## points toward the destination along the edge.
func nearest_edge_toward(from: Vector3, toward: Vector3) -> Dictionary:
	var edges: Array = meta.get("graph", {}).get("edges", [])
	if edges.is_empty():
		return {}
	var cx := floori(from.x / GRID_CELL_M)
	var cz := floori(from.z / GRID_CELL_M)
	var want := toward - from
	want.y = 0.0
	var best := {}
	var best_d := INF
	var seen: Dictionary = {}
	for ring in 3:
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				for i in _edge_cells.get("%d_%d" % [cx + dx, cz + dz], PackedInt32Array()):
					if seen.has(i):
						continue
					seen[i] = true
					var hit := _nearest_on_edge(edges[i], from)
					var oneway := int((edges[i] as Dictionary).get("oneway", 0))
					var dir: Vector3 = hit["dir"] * (oneway if oneway != 0 else 1)
					if oneway != 0 and dir.dot(want) < 0.0:
						continue  # leads away from where we are going
					if oneway == 0 and dir.dot(want) < 0.0:
						dir = -dir
					if hit["distance"] < best_d:
						best_d = hit["distance"]
						best = hit
						best["dir"] = dir
		if not best.is_empty() and best_d < GRID_CELL_M * ring:
			break
	return best


## +1.0 where traffic keeps right, -1.0 where it keeps left (tiles.json city.drive_side).
func side_sign() -> float:
	return -1.0 if str(meta.get("city", {}).get("drive_side", "right")) == "left" else 1.0


## "Wall Street · 25 mph" for the road nearest a position; "" off the network.
func road_label(from: Vector3) -> String:
	var hit := nearest_edge(from)
	if hit.is_empty():
		return ""
	var e: Dictionary = hit["edge"]
	var name := str(e.get("name", ""))
	if name == "":
		name = str(e.get("highway", "road")).replace("_", " ")
	var limit_mph := roundi(float(e.get("maxspeed_mps", 0.0)) * 2.23694)
	var label := "%s  limit %d mph" % [name, limit_mph]
	if e.get("roundabout", false):
		label += "  roundabout"
	if int(e.get("oneway", 0)) != 0:
		label += "  one way"
	return label


func tiles_dir() -> String:
	return "res://world/tiles/" + city


func has_map() -> bool:
	return not meta.is_empty()


func city_name() -> String:
	return str(meta.get("city", {}).get("name", city))


## Index of the city's configured default spawn street (from tiles.json), else 0.
func default_spawn() -> int:
	return find_spawn(str(meta.get("city", {}).get("default_spawn_street", "")))


func spawns() -> Array:
	return meta.get("spawns", [])


func spawn_transform(index: int = 0) -> Transform3D:
	var s := spawns()
	if s.is_empty():
		return Transform3D(Basis.IDENTITY, Vector3.UP)
	var sp: Dictionary = s[clampi(index, 0, s.size() - 1)]
	var p: Array = sp["position"]
	return Transform3D(Basis(Vector3.UP, deg_to_rad(float(sp["yaw_deg"]))),
		Vector3(p[0], p[1], p[2]) + Vector3.UP * 0.6)


## Exact (case-insensitive) street name first, then substring match, else 0.
func find_spawn(name_contains: String) -> int:
	if name_contains == "":
		return 0
	var first_partial := -1
	var i := 0
	for sp: Dictionary in spawns():
		var n: String = sp["name"]
		if n.nocasecmp_to(name_contains) == 0:
			return i
		if first_partial < 0 and n.containsn(name_contains):
			first_partial = i
		i += 1
	return maxi(first_partial, 0)


func _process(_delta: float) -> void:
	if _target == null or _available.is_empty():
		return
	var p := _target.global_position
	var cx := floori(p.x / tile_size)
	var cz := floori(p.z / tile_size)
	# Queue nearby tiles not yet loaded.
	for dx in range(-load_radius_tiles, load_radius_tiles + 1):
		for dz in range(-load_radius_tiles, load_radius_tiles + 1):
			var key := "%d_%d" % [cx + dx, cz + dz]
			if _available.has(key) and not _loaded.has(key) and not _pending.has(key):
				_pending.append(key)
	# Load a few per frame to avoid hitches.
	var n := 0
	while not _pending.is_empty() and n < max_loads_per_frame:
		_load_tile(_pending.pop_front())
		n += 1
	# Unload far tiles.
	for key: String in _loaded.keys():
		var parts := key.split("_")
		if absi(int(parts[0]) - cx) > unload_radius_tiles or absi(int(parts[1]) - cz) > unload_radius_tiles:
			_loaded[key].queue_free()
			_loaded.erase(key)


func _load_tile(key: String) -> void:
	var path := "%s/tile_%s.glb" % [tiles_dir(), key]
	var scene: PackedScene = load(path)
	if scene == null:
		push_warning("TileWorld: cannot load %s" % path)
		_available.erase(key)
		return
	var node: Node3D = scene.instantiate()
	node.name = "tile_" + key
	add_child(node)
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		# Painted lines sit a centimeter above the road and tree canopies float above the
		# trunks: neither needs collision.
		if mi.name.begins_with("markings") or mi.name.begins_with("canopy"):
			continue
		(mi as MeshInstance3D).create_trimesh_collision()
	_loaded[key] = node


## Nearest road graph point to a world position, facing along the road the way the target
## is already facing, for reset-to-road.
func nearest_road_transform(from: Vector3) -> Transform3D:
	var hit := nearest_edge(from)
	if hit.is_empty():
		return Transform3D(Basis.IDENTITY, from)
	var dir: Vector3 = hit["dir"]
	if _target != null and dir.dot(-(_target.global_transform.basis.z)) < 0.0:
		dir = -dir
	return Transform3D(Basis.looking_at(dir, Vector3.UP), hit["point"] + Vector3.UP * 0.6)
