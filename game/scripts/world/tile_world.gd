class_name TileWorld
extends Node3D
## Streams generated map tiles (world/tiles/<city>/tile_<x>_<z>.glb + tiles.json) around a
## target. Tiles load on a thread; collision is built as they arrive: the terrain as a
## height-field shape (its vertices are a regular grid, so the shape builds in well under a
## millisecond where a trimesh of the same 20 000 triangles took 13 ms on the Mac and a good
## part of a frame on the headset), everything else as trimeshes, a few per frame, nearest
## tile first, and all at once for the tiles around the target. Far tiles are freed.

## City folder under res://world/tiles. Empty means "whatever Session.city says".
@export var city: String = ""
@export var target_path: NodePath
## Full-detail ring (meshes, collision) around the car and around where it will be in
## `lookahead_s`; tiles leave it past `unload_radius_tiles` (hysteresis).
@export var load_radius_tiles: int = 1
@export var unload_radius_tiles: int = 2
## Beyond the full ring, out to here, each tile shows its far version: one mesh, no
## collision (the pipeline's <name>_far.glb). Builds without far tiles keep a full ring of 2.
@export var far_radius_tiles: int = 3
## Seconds of travel the full ring reaches ahead of the car, so it loads before you arrive.
@export var lookahead_s: float = 4.0
## Recently dropped tiles kept in memory, so driving back through them costs no disk load.
@export var cache_tiles: int = 16
## Trimesh shapes built per frame (each is a few ms on the headset; the queue runs nearest
## tile first, and the tile under the target is built in one go).
@export var max_shapes_per_frame: int = 1
## Loaded tiles placed in the scene per frame (instancing a tile's meshes is not free either;
## after a teleport 25 arrive at once).
@export var max_places_per_frame: int = 1
## Log a placement or a shape that takes this long (the headset log shows where frames go).
@export var slow_place_ms: int = 20
## Lane width for older tiles.json files that do not carry the pipeline's `lane_width_m`.
@export var lane_width_m: float = 3.6

var meta: Dictionary = {}
var tile_size: float = 500.0
var _target: Node3D
var _loaded: Dictionary = {}   # "x_z" → Node3D, full-detail tiles
var _far: Dictionary = {}      # "x_z" → Node3D, far versions
var _has_far := false
var _cache: Dictionary = {}    # path → PackedScene, recently dropped tiles
var _cache_order: PackedStringArray = []
## One material for every mesh that carries its colours per vertex (the pipeline's merged
## layers and far tiles): shared, so tiles batch, and it reads the vertex colours, which
## the glTF import does not switch on by itself.
var _vc_material: StandardMaterial3D
var _available: Dictionary = {} # "x_z" → {x, z}
var _requested: Dictionary = {}  # "x_z" or "x_z_far" → path, loading on a thread
var _instancing: Dictionary = {} # same keys → [task id, {node, layers}, scene, path], instancing on a worker
## Layers of placed full tiles still to enter the scene, one per frame ([key, tile, layer]):
## adding a whole tile at once (meshes plus baked collision) took up to 6 ms on the Mac.
var _attach_queue: Array = []
var _shape_queue: Array = []     # [key, MeshInstance3D] waiting for a trimesh shape
## Road graph edges bucketed by cell so nearest-road lookups touch a handful of edges.
const GRID_CELL_M := 250.0
var _edge_cells: Dictionary = {}  # "cx_cz" → PackedInt32Array of edge indices


func _ready() -> void:
	_target = get_node_or_null(target_path)
	_vc_material = StandardMaterial3D.new()
	_vc_material.vertex_color_use_as_albedo = true
	_vc_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_vc_material.roughness = 0.95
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
		_has_far = _has_far or bool(t.get("far", false))
	if not _has_far:
		load_radius_tiles = maxi(load_radius_tiles, 2)
		unload_radius_tiles = maxi(unload_radius_tiles, 3)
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
## {edge: Dictionary, index: int (into graph.edges), segment: int (index of the segment's
## first point), point: Vector3, dir: Vector3 (along the edge), distance: float}.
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
						best["index"] = i
		# A ring fully enclosing the point: nothing in an outer ring can be nearer than
		# the remaining margin to the ring's edge, so stop once a hit is inside that margin.
		if not best.is_empty() and best_d < GRID_CELL_M * ring:
			break
	if best.is_empty():
		for i in edges.size():
			var hit := _nearest_on_edge(edges[i], from)
			if hit["distance"] < best_d:
				best_d = hit["distance"]
				best = hit
				best["index"] = i
	return best


func _nearest_on_edge(e: Dictionary, from: Vector3) -> Dictionary:
	var pts: Array = e["points"]
	var best_d := INF
	var best_q := from
	var best_dir := Vector3.FORWARD
	var best_i := 0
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
			best_i = i
	return {"edge": e, "segment": best_i, "point": best_q, "dir": best_dir, "distance": sqrt(best_d)}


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
						best["index"] = i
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


## Map and elevation credit for this city (tiles.json), for every screen that shows the map.
func attribution() -> String:
	return str(meta.get("attribution", "© OpenStreetMap contributors (ODbL)"))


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
	var basis := Basis(Vector3.UP, deg_to_rad(float(sp["yaw_deg"])))
	var at := Vector3(p[0], p[1], p[2])
	var hit := nearest_edge(at)
	if not hit.is_empty() and float(hit["distance"]) < 5.0:
		return lane_transform(hit, -basis.z)
	return Transform3D(basis, at + Vector3.UP * 0.6)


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
	var t_cost := Time.get_ticks_usec()
	_process_body(_delta)
	FrameCost.add("tiles", t_cost)


func _process_body(_delta: float) -> void:
	if _target == null or _available.is_empty():
		return
	var p := _target.global_position
	var cx := floori(p.x / tile_size)
	var cz := floori(p.z / tile_size)
	var ahead := p
	if _target is RigidBody3D:
		var v := (_target as RigidBody3D).linear_velocity
		ahead += Vector3(v.x, 0.0, v.z) * lookahead_s
	var ax := floori(ahead.x / tile_size)
	var az := floori(ahead.z / tile_size)
	# Full tiles around the car and around where it is heading.
	for c: Vector2i in [Vector2i(cx, cz), Vector2i(ax, az)]:
		for dx in range(-load_radius_tiles, load_radius_tiles + 1):
			for dz in range(-load_radius_tiles, load_radius_tiles + 1):
				var key := "%d_%d" % [c.x + dx, c.y + dz]
				if _available.has(key) and not _loaded.has(key) and not _requested.has(key) and not _instancing.has(key):
					_request(key, false)
	# Far versions for the ring beyond.
	if _has_far and DisplayServer.get_name() != "headless":
		for dx in range(-far_radius_tiles, far_radius_tiles + 1):
			for dz in range(-far_radius_tiles, far_radius_tiles + 1):
				var key := "%d_%d" % [cx + dx, cz + dz]
				if maxi(absi(dx), absi(dz)) <= load_radius_tiles or not _available.has(key):
					continue
				if not bool(_available[key].get("far", false)) or _far.has(key) or _requested.has(key + "_far") or _instancing.has(key + "_far"):
					continue
				if _loaded.has(key) and _near_keep(key, cx, cz, ax, az):
					continue
				_request(key, true)
	# Place what has arrived, full tiles before far ones, nearest first, a few per frame.
	var ready: Array = []
	for req: String in _requested.keys():
		var path: String = _requested[req]
		if _cache.has(path):
			ready.append([0, 0, req])
			continue
		match ResourceLoader.load_threaded_get_status(path):
			ResourceLoader.THREAD_LOAD_LOADED:
				var far := req.ends_with("_far")
				ready.append([1 if far else 0, _tile_distance(req.trim_suffix("_far"), cx, cz), req])
			ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				push_warning("TileWorld: cannot load %s" % path)
				_requested.erase(req)
				if not req.ends_with("_far"):
					_available.erase(req)
	ready.sort()
	var placed := 0
	for entry: Array in ready:
		if placed >= max_places_per_frame:
			break
		var req: String = entry[2]
		var path: String = _requested[req]
		_requested.erase(req)
		var scene: PackedScene
		if _cache.has(path):
			scene = _cache[path]
			_cache.erase(path)
			_cache_order.remove_at(_cache_order.find(path))
		else:
			scene = ResourceLoader.load_threaded_get(path) as PackedScene
		# Instancing a tile (its nodes, meshes and baked shapes) runs on a worker thread:
		# 2 to 8 ms each on the Mac, several times that on the headset.
		var holder := {}
		var far_req := req.ends_with("_far")
		var task := WorkerThreadPool.add_task(func() -> void:
			var n: Node = scene.instantiate()
			if far_req:
				for c: Node in n.get_children():
					if c is MeshInstance3D:
						_share_material(c as MeshInstance3D)
			if not far_req:
				# Terrain first (the ground the car stands on), then the rest.
				var layers: Array = n.get_children()
				layers.sort_custom(func(x: Node, y: Node) -> bool: return x.name == "terrain" and y.name != "terrain")
				for c: Node in layers:
					if c is MeshInstance3D:
						_share_material(c as MeshInstance3D)
						if c.name == "terrain":
							_heightfield_from_extras(c as MeshInstance3D)
					for d: Node in c.find_children("*", "", true, false):
						d.owner = null
					c.owner = null
					n.remove_child(c)
				holder["layers"] = layers
			holder["node"] = n)
		_instancing[req] = [task, holder, scene, path]
		placed += 1
	# Tiles whose instancing finished go into the scene, a few per frame.
	var entered := 0
	for req: String in _instancing.keys():
		if entered >= max_places_per_frame:
			break
		var job: Array = _instancing[req]
		if not WorkerThreadPool.is_task_completed(job[0]):
			continue
		entered += 1
		WorkerThreadPool.wait_for_task_completion(job[0])
		_instancing.erase(req)
		var node: Node3D = (job[1] as Dictionary).get("node")
		var t0 := Time.get_ticks_msec()
		if req.ends_with("_far"):
			_place_far(req.trim_suffix("_far"), job[2], job[3], node)
		else:
			_place(req, job[2], false, node)
			for layer: Node in (job[1] as Dictionary).get("layers", []):
				_attach_queue.append([req, node, layer])
		if Time.get_ticks_msec() - t0 >= slow_place_ms:
			print("TileWorld: placing tile_%s took %d ms" % [req, Time.get_ticks_msec() - t0])
	# One layer of a placed tile per frame.
	if not _attach_queue.is_empty():
		var item: Array = _attach_queue.pop_front()
		var key: String = item[0]
		if is_instance_valid(item[1]) and _loaded.get(key) == item[1]:
			var t0 := Time.get_ticks_msec()
			(item[1] as Node3D).add_child(item[2])
			_prepare_layer(key, item[2])
			if Time.get_ticks_msec() - t0 >= slow_place_ms:
				print("TileWorld: %s of tile_%s took %d ms to enter" % [item[2].name, key, Time.get_ticks_msec() - t0])
		else:
			(item[2] as Node).free()  # its tile was dropped meanwhile
	# Trimesh shapes: a few per frame, nearest tile first. The drive scene holds the car
	# until the tiles around it are solid, so nothing needs building in one go.
	var n := 0
	while not _shape_queue.is_empty() and n < max_shapes_per_frame:
		var best := 0
		var best_d := _tile_distance(_shape_queue[0][0], cx, cz)
		for i in range(1, _shape_queue.size()):
			var d := _tile_distance(_shape_queue[i][0], cx, cz)
			if d < best_d:
				best_d = d
				best = i
		var item: Variant = _shape_queue[best][1]  # freed if its tile unloaded meanwhile
		var key: String = _shape_queue[best][0]
		_shape_queue.remove_at(best)
		if is_instance_valid(item) and (item as MeshInstance3D).is_inside_tree():
			var mi := item as MeshInstance3D
			var t0 := Time.get_ticks_msec()
			mi.create_trimesh_collision()
			n += 1
			if Time.get_ticks_msec() - t0 >= slow_place_ms:
				print("TileWorld: %s of tile_%s took %d ms" % [mi.name, key, Time.get_ticks_msec() - t0])
	# Drop full tiles that fell behind: once their far version stands in, or straight away
	# beyond the far ring (or with no far tiles at all).
	for key: String in _loaded.keys():
		if _near_keep(key, cx, cz, ax, az):
			continue
		var beyond := _tile_distance(key, cx, cz) > far_radius_tiles
		if _far.has(key) or beyond or not _has_far or not bool(_available[key].get("far", false)):
			_drop(_loaded, key)
	for key: String in _far.keys():
		if _tile_distance(key, cx, cz) > far_radius_tiles + 1 or (_loaded.has(key) and _near_keep(key, cx, cz, ax, az)):
			_drop(_far, key)


## A full tile stays while it is within the unload radius of the car or of the point ahead.
func _near_keep(key: String, cx: int, cz: int, ax: int, az: int) -> bool:
	return _tile_distance(key, cx, cz) <= unload_radius_tiles or _tile_distance(key, ax, az) <= unload_radius_tiles


## Frees a tile node and keeps its scene in the cache (oldest out first).
func _drop(from: Dictionary, key: String) -> void:
	var node: Node3D = from[key]
	from.erase(key)
	if node.has_meta("scene_path") and cache_tiles > 0:
		var path: String = node.get_meta("scene_path")
		_cache[path] = node.get_meta("scene")
		_cache_order.append(path)
		while _cache_order.size() > cache_tiles:
			_release(_cache[_cache_order[0]])
			_cache.erase(_cache_order[0])
			_cache_order.remove_at(0)
	node.queue_free()


## Loads still on a thread when the world goes away are finished first: tearing down the
## scene under a loader thread trips rendering-server errors at quit.
func _exit_tree() -> void:
	for key: String in _requested.keys():
		if not _cache.has(_requested[key]):
			ResourceLoader.load_threaded_get(_requested[key])
	_requested.clear()
	for key: String in _instancing.keys():
		WorkerThreadPool.wait_for_task_completion(_instancing[key][0])
		var node: Variant = (_instancing[key][1] as Dictionary).get("node")
		if node is Node:
			(node as Node).free()
	_instancing.clear()
	for item: Array in _attach_queue:
		if is_instance_valid(item[2]) and not (item[2] as Node).is_inside_tree():
			(item[2] as Node).free()
	_attach_queue.clear()


## Chebyshev distance in tiles from a tile key to the tile (cx, cz).
static func _tile_distance(key: String, cx: int, cz: int) -> int:
	var parts := key.split("_")
	return maxi(absi(int(parts[0]) - cx), absi(int(parts[1]) - cz))


## True once the tile under a position and its eight neighbours are placed with their
## collision. The drive scene holds the car until then, at the start and after a teleport.
func ground_ready(pos: Vector3) -> bool:
	if _available.is_empty():
		return true
	var cx := floori(pos.x / tile_size)
	var cz := floori(pos.z / tile_size)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var key := "%d_%d" % [cx + dx, cz + dz]
			if not _available.has(key):
				continue  # off the map: nothing to wait for
			if not _loaded.has(key):
				return false
			for entry: Array in _shape_queue:
				if entry[0] == key:
					return false
			for entry: Array in _attach_queue:
				if entry[0] == key:
					return false
	return true


func _request(key: String, far: bool = false) -> void:
	var path := "%s/tile_%s%s.glb" % [tiles_dir(), key, "_far" if far else ""]
	var req := key + ("_far" if far else "")
	if _cache.has(path):
		_requested[req] = path  # placed from memory on the next pass
		return
	if DisplayServer.get_name() == "headless":
		# The headless (test) renderer is not safe to feed from a loader thread: it trips
		# RID errors at random. Load on the spot there; the shape queue still applies.
		_place(key, load(path) as PackedScene, false)
		return
	if ResourceLoader.load_threaded_request(path) != OK:
		push_warning("TileWorld: cannot load %s" % path)
		if not far:
			_available.erase(key)
		return
	_requested[req] = path


func _place(key: String, scene: PackedScene, all_at_once: bool, node: Node3D = null) -> void:
	if scene == null:
		push_warning("TileWorld: cannot load tile %s" % key)
		_available.erase(key)
		return
	if node == null:
		node = scene.instantiate()
	node.name = "tile_" + key
	node.set_meta("scene", scene)
	node.set_meta("scene_path", scene.resource_path)
	add_child(node)
	if _far.has(key):
		_drop(_far, key)  # the full tile stands in for it now
	_loaded[key] = node
	for layer in node.get_children():
		_prepare_layer(key, layer, all_at_once)


## Colours and collision for one layer of a full tile once it is in the scene.
func _prepare_layer(key: String, layer: Node, all_at_once: bool = false) -> void:
	_use_vertex_colors(layer)
	var meshes: Array = layer.find_children("*", "MeshInstance3D", true, false)
	if layer is MeshInstance3D:
		meshes.append(layer)
	for mi: MeshInstance3D in meshes:
		# Painted lines sit a centimeter above the road and tree canopies float above the
		# trunks: neither needs collision.
		if mi.name.begins_with("markings") or mi.name.begins_with("canopy"):
			continue
		# Collision baked by the importer (the pipeline's "-col" layers): nothing to build.
		var baked := false
		for c in mi.get_children():
			if c is StaticBody3D:
				c.name = mi.name + "_col"  # hit events name the layer, as before
				baked = true
		if baked:
			continue
		# Older builds: terrain as a height field, the rest as trimeshes built here.
		if mi.name == "terrain" and _add_heightfield(mi):
			continue
		if all_at_once:
			mi.create_trimesh_collision()
		else:
			_shape_queue.append([key, mi])


## Terrain collision as a height field from the heights the pipeline put on the terrain
## node (glTF extras, imported as metadata). Runs on the instancing worker: no GPU read
## back, nothing on the main thread but adding the finished body.
func _heightfield_from_extras(mi: MeshInstance3D) -> bool:
	if not mi.has_meta("extras"):
		return false
	var ex: Dictionary = mi.get_meta("extras")
	if not ex.has("heights"):
		return false
	var n := int(ex["grid_n"])
	var step := float(ex["grid_step"])
	var data := PackedFloat32Array(ex["heights"])
	if n < 2 or data.size() != n * n or step <= 0.0:
		return false
	var shape := HeightMapShape3D.new()
	shape.map_width = n
	shape.map_depth = n
	shape.map_data = data
	var cs := CollisionShape3D.new()
	cs.shape = shape
	var half := step * (n - 1) * 0.5
	cs.position = Vector3(float(ex["grid_x0"]) + half, 0.0, float(ex["grid_z0"]) + half)
	cs.scale = Vector3(step, 1.0, step)
	var body := StaticBody3D.new()
	body.name = mi.name + "_col"
	body.add_child(cs)
	mi.add_child(body)
	mi.remove_meta("extras")  # the heights are in the shape now
	return true


## Every tile's imported copy of a single-colour layer material (terrain, roads, trees) is
## swapped for one shared material per layer: a new material per tile cost the headset
## 11 to 18 ms each time a terrain entered the scene. Runs on the instancing worker.
var _shared_mats: Dictionary = {}
var _shared_lock := Mutex.new()


func _share_material(mi: MeshInstance3D) -> void:
	if mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return
	if mi.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR:
		mi.material_override = _vc_material
		return
	var own := mi.mesh.surface_get_material(0)
	if own == null:
		return
	_shared_lock.lock()
	if not _shared_mats.has(mi.name):
		_shared_mats[mi.name] = own
	mi.material_override = _shared_mats[mi.name]
	_shared_lock.unlock()


## Lets go of a cached tile scene on a worker thread: freeing its meshes and shapes cost up
## to 6 ms on the Mac's main thread. The holder keeps the only reference until the task
## clears it.
func _release(scene: PackedScene) -> void:
	var holder := [scene]
	scene = null
	WorkerThreadPool.add_task(func() -> void: holder.clear())


## A far tile: one mesh, no collision. Where the full tile is still up, the unload pass
## drops whichever of the two is not wanted.
func _place_far(key: String, scene: PackedScene, path: String, node: Node3D = null) -> void:
	if scene == null or _far.has(key):
		if node != null:
			node.free()
		return
	if node == null:
		node = scene.instantiate()
	node.name = "far_" + key
	node.set_meta("scene", scene)
	node.set_meta("scene_path", path)
	add_child(node)
	_far[key] = node
	_use_vertex_colors(node)


func _use_vertex_colors(node: Node) -> void:
	var meshes: Array = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for mi: MeshInstance3D in meshes:
		if mi.mesh != null and mi.mesh.get_surface_count() > 0 \
				and mi.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR:
			mi.material_override = _vc_material


## A HeightMapShape3D from a terrain mesh whose vertices lie on a regular grid (the pipeline's
## tile-aligned grid, or the flat build's quad). False when the mesh is not such a grid; the
## caller then falls back to a trimesh.
func _add_heightfield(mi: MeshInstance3D) -> bool:
	if mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return false
	var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	if verts.size() < 4:
		return false
	if _add_grid_heightfield(mi, verts):
		return true
	var xs := {}
	var zs := {}
	for v in verts:
		xs[snappedf(v.x, 0.001)] = true
		zs[snappedf(v.z, 0.001)] = true
	var w := xs.size()
	var d := zs.size()
	if w < 2 or d < 2 or w * d != verts.size():
		return false
	var xk := xs.keys()
	var zk := zs.keys()
	xk.sort()
	zk.sort()
	var x0: float = xk[0]
	var z0: float = zk[0]
	var sx: float = (xk[w - 1] - x0) / (w - 1)
	var sz: float = (zk[d - 1] - z0) / (d - 1)
	var data := PackedFloat32Array()
	data.resize(w * d)
	var seen := PackedByteArray()
	seen.resize(w * d)
	var filled := 0
	for v in verts:
		var ix := roundi((v.x - x0) / sx)
		var iz := roundi((v.z - z0) / sz)
		if ix < 0 or ix >= w or iz < 0 or iz >= d:
			return false
		var i := iz * w + ix
		if seen[i] == 0:
			seen[i] = 1
			filled += 1
		data[i] = v.y
	if filled != w * d:
		return false
	var shape := HeightMapShape3D.new()
	shape.map_width = w
	shape.map_depth = d
	shape.map_data = data
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3((x0 + xk[w - 1]) * 0.5, 0.0, (z0 + zk[d - 1]) * 0.5)
	cs.scale = Vector3(sx, 1.0, sz)
	var body := StaticBody3D.new()
	body.name = mi.name + "_col"
	body.add_child(cs)
	mi.add_child(body)
	return true


## The pipeline writes terrain as an n x n grid. The importer reorders vertices, so each
## one is put in its cell from its position (the mesh's bounds give the grid): no sorting
## or dictionaries, which took up to 9 ms a tile on the Mac in the general path below.
func _add_grid_heightfield(mi: MeshInstance3D, verts: PackedVector3Array) -> bool:
	var n := roundi(sqrt(float(verts.size())))
	if n < 2 or n * n != verts.size():
		return false
	var box := mi.mesh.get_aabb()
	var sx := box.size.x / (n - 1)
	var sz := box.size.z / (n - 1)
	if sx <= 0.0 or sz <= 0.0:
		return false
	var x0 := box.position.x
	var z0 := box.position.z
	var data := PackedFloat32Array()
	data.resize(n * n)
	var seen := PackedByteArray()
	seen.resize(n * n)
	for v in verts:
		var ix := roundi((v.x - x0) / sx)
		var iz := roundi((v.z - z0) / sz)
		if ix < 0 or ix >= n or iz < 0 or iz >= n:
			return false
		var k := iz * n + ix
		if seen[k] != 0:
			return false  # two vertices in one cell: not a plain grid
		seen[k] = 1
		data[k] = v.y
	var shape := HeightMapShape3D.new()
	shape.map_width = n
	shape.map_depth = n
	shape.map_data = data
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(x0 + box.size.x * 0.5, 0.0, z0 + box.size.z * 0.5)
	cs.scale = Vector3(sx, 1.0, sz)
	var body := StaticBody3D.new()
	body.name = mi.name + "_col"
	body.add_child(cs)
	mi.add_child(body)
	return true


## Where a car goes when it is put on a road: on the edge at `hit["point"]`, facing `facing`
## (a one-way road overrides that with its own way), moved a quarter of the road's width
## toward the kerb, the lane traffic drives in (`side_sign`: right in the US, left in the
## UK), and 0.6 m up for `CarController.reset_to`. Never the centreline: a driver dropped
## astride the middle of a two-way road starts in the oncoming lane.
func lane_transform(hit: Dictionary, facing: Vector3) -> Transform3D:
	var e: Dictionary = hit["edge"]
	var dir := facing
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		dir = hit["dir"]
	dir = dir.normalized()
	var oneway := int(e.get("oneway", 0))
	if oneway != 0:
		var along: Vector3 = (hit["dir"] as Vector3) * oneway
		along.y = 0.0
		dir = along.normalized()
	var kerb_side := dir.cross(Vector3.UP) * side_sign()
	var offset := lane_offset(e, 0, dir.dot(_edge_dir(e, int(hit.get("segment", 0)))) >= 0.0)
	return Transform3D(Basis.looking_at(dir, Vector3.UP), (hit["point"] as Vector3) + kerb_side * offset + Vector3.UP * 0.6)


## Direction of an edge's point order at a segment, flat.
func _edge_dir(e: Dictionary, segment: int) -> Vector3:
	var pts: Array = e["points"]
	var i := clampi(segment, 0, pts.size() - 2)
	var d := Vector3(pts[i + 1][0] - pts[i][0], 0.0, pts[i + 1][2] - pts[i][2])
	return d.normalized() if d.length_squared() > 0.0001 else Vector3.FORWARD


## Lanes on an edge: the `lanes` tag, else the width over the lane width. Only for tiles
## built before the pipeline wrote `lane_kerb`.
func lane_count(e: Dictionary) -> int:
	var tagged: Variant = e.get("lanes")
	if tagged != null and int(tagged) > 0:
		return int(tagged)
	var lw := float(meta.get("lane_width_m", lane_width_m))
	return maxi(1, roundi(float(e.get("width_m", 8.0)) / lw))


## Distance from an edge's centreline to the middle of a lane, toward the kerb side of
## travel (negative: past the centreline). `from_kerb` 0 is the kerb lane, 1 the next lane
## in, clamped to the lanes going this way; `along` is travel in the edge's point order.
## The pipeline writes each edge's lane centres (`lane_kerb`, from the same layout it
## paints the lines with: bike lanes and parking are not driving lanes).
func lane_offset(e: Dictionary, from_kerb: int = 0, along: bool = true) -> float:
	var lk: Variant = e.get("lane_kerb")
	if lk is Dictionary:
		var list: Array = (lk as Dictionary).get("fwd" if along else "bwd", [])
		if list.is_empty():  # against a one-way's flow: whichever lanes it has
			list = (lk as Dictionary).get("bwd" if along else "fwd", [])
		if not list.is_empty():
			return float(list[clampi(from_kerb, 0, list.size() - 1)])
	var width := float(e.get("width_m", 8.0))
	var n := lane_count(e)
	var spacing := width / float(n)
	if int(e.get("oneway", 0)) != 0:
		return width * 0.5 - spacing * (float(clampi(from_kerb, 0, n - 1)) + 0.5)
	var m := maxi(1, n / 2)
	var i := m - 1 - clampi(from_kerb, 0, m - 1)  # lane index counted out from the centre
	if i == m - 1:  # the kerb lane runs to the edge (an odd middle lane is shared)
		return (spacing * float(m - 1) + width * 0.5) * 0.5
	return spacing * (float(i) + 0.5)


## Nearest road graph point to a world position, in the driving lane, facing along the
## road the way the target is already facing, for reset-to-road.
func nearest_road_transform(from: Vector3) -> Transform3D:
	var hit := nearest_edge(from)
	if hit.is_empty():
		return Transform3D(Basis.IDENTITY, from)
	var dir: Vector3 = hit["dir"]
	if _target != null and dir.dot(-(_target.global_transform.basis.z)) < 0.0:
		dir = -dir
	return lane_transform(hit, dir)


## The same spot facing the other way, in that direction's lane (a one-way road keeps its
## way). The pause menu's "turn around".
func turned_around_transform(from: Vector3) -> Transform3D:
	var hit := nearest_edge(from)
	if hit.is_empty():
		return Transform3D(Basis.IDENTITY, from)
	var dir: Vector3 = hit["dir"]
	if _target != null and dir.dot(-(_target.global_transform.basis.z)) > 0.0:
		dir = -dir
	return lane_transform(hit, dir)
