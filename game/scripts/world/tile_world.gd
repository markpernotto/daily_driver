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
	print("TileWorld: %d tiles available, %s" % [_available.size(), meta.get("attribution", "")])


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
		(mi as MeshInstance3D).create_trimesh_collision()
	_loaded[key] = node


## Nearest road graph point to a world position, for reset-to-road. Linear scan is fine
## for v1 (a few thousand edges); replace with a grid when it shows up in profiling.
func nearest_road_transform(from: Vector3) -> Transform3D:
	var best_d := INF
	var best := Transform3D(Basis.IDENTITY, from)
	for e: Dictionary in meta.get("graph", {}).get("edges", []):
		var pts: Array = e["points"]
		for i in range(pts.size() - 1):
			var a := Vector3(pts[i][0], pts[i][1], pts[i][2])
			var b := Vector3(pts[i + 1][0], pts[i + 1][1], pts[i + 1][2])
			var ab := b - a
			var t := clampf((from - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
			var q := a + ab * t
			var d := from.distance_squared_to(q)
			if d < best_d:
				best_d = d
				var dir := ab.normalized()
				if dir.dot(-(_target.global_transform.basis.z)) < 0.0:
					dir = -dir
				best = Transform3D(Basis.looking_at(dir, Vector3.UP), q + Vector3.UP * 0.6)
	return best
