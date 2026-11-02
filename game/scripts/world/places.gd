class_name Places
extends RefCounted
## Turns what a person types into a spot on the map: a street name ("Wall Street") or an
## address ("680 SW Powerhouse Dr"). Addresses come from addresses.json beside tiles.json;
## streets from the spawn list. Common US abbreviations are expanded before matching.

const ABBREV := {
	"nw": "northwest", "ne": "northeast", "sw": "southwest", "se": "southeast",
	"n": "north", "s": "south", "e": "east", "w": "west",
	"st": "street", "ave": "avenue", "av": "avenue", "dr": "drive", "rd": "road",
	"blvd": "boulevard", "ct": "court", "ln": "lane", "pl": "place", "hwy": "highway",
	"pkwy": "parkway", "cir": "circle", "ter": "terrace", "trl": "trail", "lp": "loop",
}

var world: TileWorld
var _addresses: Array = []  # [number, street, x, z]
var _loaded := false


func _init(tile_world: TileWorld) -> void:
	world = tile_world


func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var path := world.tiles_dir() + "/addresses.json"
	if FileAccess.file_exists(path):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary:
			_addresses = data.get("addresses", [])


static func normalize(text: String) -> String:
	var out := PackedStringArray()
	for w in text.to_lower().replace(",", " ").replace(".", " ").split(" ", false):
		out.append(ABBREV.get(w, w))
	return " ".join(out)


## {name, position} or {} when nothing matches. A leading number means an address.
func resolve(text: String) -> Dictionary:
	var q := text.strip_edges()
	if q == "":
		return {}
	var parts := q.split(" ", false)
	if parts.size() >= 2 and parts[0].is_valid_int():
		var hit := _address(parts[0], " ".join(parts.slice(1)))
		if not hit.is_empty():
			return hit
	return _street(q)


func _address(number: String, street: String) -> Dictionary:
	_load()
	var want := normalize(street)
	var best := {}
	var best_len := 0
	for row: Array in _addresses:
		if str(row[0]) != number:
			continue
		var name := normalize(str(row[1]))
		if name == want or name.ends_with(" " + want) or name.contains(want):
			# Prefer the fullest match (a short query like "3rd" hits several streets).
			if best.is_empty() or (name == want and best_len != -1):
				best = {"name": "%s %s" % [row[0], row[1]], "position": _on_road(Vector3(row[2], 0.0, row[3]))}
				best_len = -1 if name == want else name.length()
	return best


func _street(text: String) -> Dictionary:
	var want := normalize(text)
	var idx := world.find_spawn(text)
	var spawns := world.spawns()
	if spawns.is_empty():
		return {}
	var sp: Dictionary = spawns[idx]
	var name: String = sp["name"]
	if not (name.containsn(text) or normalize(name).contains(want)):
		# find_spawn works on raw text; retry with the expanded form.
		for i in spawns.size():
			if normalize(spawns[i]["name"]).contains(want):
				sp = spawns[i]
				name = sp["name"]
				break
		if not normalize(name).contains(want):
			return {}
	var p: Array = sp["position"]
	return {"name": name, "position": Vector3(p[0], p[1], p[2])}


## Street names and addresses matching the text, for a picker.
func matches(text: String, limit: int = 8) -> PackedStringArray:
	var out := PackedStringArray()
	var q := text.strip_edges()
	if q == "":
		return out
	var parts := q.split(" ", false)
	if parts[0].is_valid_int():
		_load()
		var want := normalize(" ".join(parts.slice(1)))
		for row: Array in _addresses:
			if str(row[0]).begins_with(parts[0]) and (want == "" or normalize(str(row[1])).contains(want)):
				out.append("%s %s" % [row[0], row[1]])
				if out.size() >= limit:
					return out
		return out
	var want2 := normalize(q)
	for sp: Dictionary in world.spawns():
		var n: String = sp["name"]
		if (n.containsn(q) or normalize(n).contains(want2)) and not out.has(n):
			out.append(n)
			if out.size() >= limit:
				break
	return out


## Snap an address point onto the nearest road so cars start and finish on pavement.
func _on_road(p: Vector3) -> Vector3:
	var hit := world.nearest_edge(p)
	if hit.is_empty():
		return p
	return hit["point"]
