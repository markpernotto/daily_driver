class_name CrossStreets
extends RefCounted
## The named streets coming up on the road the car is on: how far, which side (left, right,
## both) or straight ahead when the road changes name, and whether a traffic light or a
## roundabout sits there. Walks the road graph from the car's segment in its direction of
## travel, following the same edge through interior nodes and the same name through
## junctions, until `lookahead_m` or `max_entries`. Only streets you can turn onto count
## (the graph's links honour one-way), unnamed service roads and alleys are skipped.

## How far ahead to look.
var lookahead_m: float = 400.0
## At most this many lines.
var max_entries: int = 3
## A link within this angle of the heading continues the road rather than leaving it.
var side_deg: float = 35.0
## Off the network by more than this and nothing is listed.
var max_off_road_m: float = 25.0

var _world: TileWorld
var _graph: RoadGraph
var _lights: Dictionary = {}  # node id → true where a traffic signal stands


func setup(world: TileWorld, graph: RoadGraph) -> void:
	_world = world
	_graph = graph
	for c: Dictionary in world.meta.get("graph", {}).get("controls", []):
		if str(c.get("type", "")) == "traffic_signals":
			_lights[int(c["node"])] = true


## Entries ahead of a car at `pos` heading along `forward`: Array of
## {distance_m: float, name: String, side: "left" | "right" | "both" | "ahead", light: bool,
## roundabout: bool}. "ahead" means the road itself becomes that street.
func upcoming(pos: Vector3, forward: Vector3) -> Array:
	var out: Array = []
	if _graph == null or _world == null:
		return out
	var hit := _world.nearest_edge(pos)
	if hit.is_empty() or float(hit["distance"]) > max_off_road_m:
		return out
	var e: Dictionary = hit["edge"]
	var ids: Array = e["nodes"]
	var seg := int(hit["segment"])
	var along: Vector3 = hit["dir"]
	along.y = 0.0
	var fwd := forward
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001 or along.length_squared() < 0.0001:
		return out
	var ahead := along.dot(fwd) >= 0.0
	if e.get("roundabout", false):
		return out  # inside one: the Navigator says which exit
	var prev_id := int(ids[seg]) if ahead else int(ids[seg + 1])
	var nid := int(ids[seg + 1]) if ahead else int(ids[seg])
	if not (_graph.nodes.has(nid) and _graph.nodes.has(prev_id)):
		return out
	var heading := (along if ahead else -along).normalized()
	var cur_name := _graph.edge_name(int(hit["index"]))
	var cur_edge := int(hit["index"])
	var flat_pos := pos
	flat_pos.y = 0.0
	var dist := _flat(_graph.nodes[nid]).distance_to(flat_pos)
	var limit := cos(deg_to_rad(side_deg))
	for _guard in 400:
		if dist > lookahead_m or out.size() >= max_entries:
			break
		var here: Vector3 = _graph.nodes[nid]
		var right := heading.cross(Vector3.UP)
		var sides: Dictionary = {}  # name → bitmask 1 left, 2 right
		var cont_id := -1
		var cont_edge := -1
		var cont_cos := -2.0
		var cont_same_edge := false
		var cont_same_name := false
		var roundabout := false
		for link: Array in _graph.adjacency.get(nid, []):
			var other := int(link[0])
			var lei := int(link[1])
			if other == prev_id or not _graph.nodes.has(other):
				continue
			var ldir := _flat(_graph.nodes[other] - here)
			if ldir.length_squared() < 0.0001:
				continue
			ldir = ldir.normalized()
			var c := ldir.dot(heading)
			var lname := _graph.edge_name(lei)
			if _graph.edge_is_roundabout(lei):
				roundabout = true
				continue
			if c >= limit:
				# Continuation: the edge we are on beats the same name beats the straightest.
				var same_edge := lei == cur_edge
				var same_name := lname == cur_name
				var better := false
				if same_edge != cont_same_edge:
					better = same_edge
				elif same_name != cont_same_name:
					better = same_name
				else:
					better = c > cont_cos
				if better:
					cont_id = other
					cont_edge = lei
					cont_cos = c
					cont_same_edge = same_edge
					cont_same_name = same_name
				continue
			if str((_graph.edges[lei] as Dictionary).get("name", "")) == "" or lname == cur_name:
				continue
			sides[lname] = int(sides.get(lname, 0)) | (2 if ldir.dot(right) > 0.0 else 1)
		for lname: String in sides:
			var mask := int(sides[lname])
			out.append({"distance_m": dist, "name": lname,
				"side": "both" if mask == 3 else ("right" if mask == 2 else "left"),
				"light": _lights.has(nid), "roundabout": false})
		if roundabout:
			out.append({"distance_m": dist, "name": "Roundabout", "side": "ahead", "light": false, "roundabout": true})
			break
		if cont_id < 0:
			break
		var next_name := _graph.edge_name(cont_edge)
		if next_name != cur_name and str((_graph.edges[cont_edge] as Dictionary).get("name", "")) != "":
			out.append({"distance_m": dist, "name": next_name, "side": "ahead", "light": _lights.has(nid), "roundabout": false})
			cur_name = next_name
		heading = _flat(_graph.nodes[cont_id] - here).normalized()
		dist += _flat(_graph.nodes[cont_id] - here).length()
		prev_id = nid
		nid = cont_id
		cur_edge = cont_edge
	if out.size() > max_entries:
		out.resize(max_entries)
	return out


## HUD lines: one per entry, "300 ft  <- LEFT   Northwest Bond Street  (traffic light)".
static func text(entries: Array, units: String) -> String:
	var lines := PackedStringArray()
	for en: Dictionary in entries:
		var side := ""
		match str(en["side"]):
			"left":
				side = "<- LEFT  "
			"right":
				side = "RIGHT -> "
			"both":
				side = "<- BOTH ->"
			_:
				side = "AHEAD    " if en.get("roundabout", false) else "BECOMES  "
		var extra := "  (traffic light)" if en.get("light", false) else ""
		lines.append("%s  %s  %s%s" % [Units.distance(float(en["distance_m"]), units), side, en["name"], extra])
	return "\n".join(lines)


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)
