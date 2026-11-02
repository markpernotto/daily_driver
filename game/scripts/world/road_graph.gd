class_name RoadGraph
extends RefCounted
## Routable view of tiles.json's road graph: nodes, directed adjacency honoring oneway,
## A* shortest path, and a bucket grid for nearest-node lookups.

const CELL_M := 250.0

var nodes: Dictionary = {}       # int id → Vector3
var adjacency: Dictionary = {}   # int id → Array of [neighbor id, edge index, length]
var edges: Array = []            # tiles.json edge dicts
var _cells: Dictionary = {}      # "cx_cz" → PackedInt64Array of node ids


func _init(graph: Dictionary) -> void:
	edges = graph.get("edges", [])
	var raw: Dictionary = graph.get("nodes", {})
	for key: String in raw:
		var p: Array = raw[key]
		var id := int(key)
		nodes[id] = Vector3(p[0], p[1], p[2])
		var cell := _cell_key(nodes[id])
		if not _cells.has(cell):
			_cells[cell] = PackedInt64Array()
		var arr: PackedInt64Array = _cells[cell]
		arr.append(id)
		_cells[cell] = arr
	for i in edges.size():
		var e: Dictionary = edges[i]
		var ids: Array = e["nodes"]
		var oneway := int(e.get("oneway", 0))
		for j in range(ids.size() - 1):
			var a := int(ids[j])
			var b := int(ids[j + 1])
			if not (nodes.has(a) and nodes.has(b)):
				continue
			var length: float = nodes[a].distance_to(nodes[b])
			if oneway >= 0:
				_link(a, b, i, length)
			if oneway <= 0:
				_link(b, a, i, length)


func _link(a: int, b: int, edge_index: int, length: float) -> void:
	if not adjacency.has(a):
		adjacency[a] = []
	(adjacency[a] as Array).append([b, edge_index, length])


func _cell_key(p: Vector3) -> String:
	return "%d_%d" % [floori(p.x / CELL_M), floori(p.z / CELL_M)]


## Nearest node to a position that has at least one outgoing link.
func nearest_node(p: Vector3) -> int:
	var cx := floori(p.x / CELL_M)
	var cz := floori(p.z / CELL_M)
	var best := -1
	var best_d := INF
	for ring in 4:
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				for id in _cells.get("%d_%d" % [cx + dx, cz + dz], PackedInt64Array()):
					if not adjacency.has(id):
						continue
					var d: float = p.distance_squared_to(nodes[id])
					if d < best_d:
						best_d = d
						best = id
		if best >= 0 and sqrt(best_d) < CELL_M * ring:
			break
	return best


## A* over node ids. Empty array when unreachable.
func route(from_id: int, to_id: int) -> PackedInt64Array:
	if from_id < 0 or to_id < 0 or not nodes.has(from_id) or not nodes.has(to_id):
		return PackedInt64Array()
	var goal: Vector3 = nodes[to_id]
	var heap := _Heap.new()
	var g: Dictionary = {from_id: 0.0}
	var came: Dictionary = {}
	var closed: Dictionary = {}
	heap.push(nodes[from_id].distance_to(goal), from_id)
	while not heap.is_empty():
		var cur: int = heap.pop()
		if cur == to_id:
			return _unwind(came, cur)
		if closed.has(cur):
			continue
		closed[cur] = true
		for link: Array in adjacency.get(cur, []):
			var nb: int = link[0]
			if closed.has(nb):
				continue
			var ng: float = g[cur] + link[2]
			if ng < float(g.get(nb, INF)):
				g[nb] = ng
				came[nb] = [cur, link[1]]
				heap.push(ng + nodes[nb].distance_to(goal), nb)
	return PackedInt64Array()


func _unwind(came: Dictionary, end: int) -> PackedInt64Array:
	var out := PackedInt64Array([end])
	var cur := end
	while came.has(cur):
		cur = came[cur][0]
		out.append(cur)
	out.reverse()
	return out


## Edge index used between two consecutive route nodes, or -1.
func edge_between(a: int, b: int) -> int:
	for link: Array in adjacency.get(a, []):
		if link[0] == b:
			return link[1]
	return -1


func edge_name(index: int) -> String:
	if index < 0:
		return ""
	var e: Dictionary = edges[index]
	var n := str(e.get("name", ""))
	return n if n != "" else str(e.get("highway", "road")).replace("_", " ")


func edge_is_roundabout(index: int) -> bool:
	return index >= 0 and bool(edges[index].get("roundabout", false))


## Minimal binary min-heap of [priority, value].
class _Heap:
	var _a: Array = []

	func is_empty() -> bool:
		return _a.is_empty()

	func push(priority: float, value: int) -> void:
		_a.append([priority, value])
		var i := _a.size() - 1
		while i > 0:
			var parent := (i - 1) >> 1
			if _a[parent][0] <= _a[i][0]:
				break
			var t: Array = _a[parent]
			_a[parent] = _a[i]
			_a[i] = t
			i = parent

	func pop() -> int:
		var top: Array = _a[0]
		var last: Array = _a.pop_back()
		if not _a.is_empty():
			_a[0] = last
			var i := 0
			var n := _a.size()
			while true:
				var l := 2 * i + 1
				var r := l + 1
				var m := i
				if l < n and _a[l][0] < _a[m][0]:
					m = l
				if r < n and _a[r][0] < _a[m][0]:
					m = r
				if m == i:
					break
				var t: Array = _a[m]
				_a[m] = _a[i]
				_a[i] = t
				i = m
		return top[1]
