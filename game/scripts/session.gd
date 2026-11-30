class_name Session
extends RefCounted
## Static session state: what the player picked in the menu (vehicle, city) so drive scenes
## and the car read it without scene-to-scene plumbing. Static rather than an autoload so the
## headless `-s` test scripts (which get no autoloads) see the same state. Lists come from
## disk: vehicles are the .tres files in res://resources/vehicles, cities are the folders
## under res://world/tiles that hold a tiles.json.

const VEHICLES_DIR := "res://resources/vehicles"
const LESSONS_DIR := "res://resources/lessons"
const TILES_DIR := "res://world/tiles"

static var vehicle: CarSpec = null
static var vehicle_path: String = ""
static var city: String = ""
## Traffic laws enforced (pause menu switch); off is free driving.
static var rules_on: bool = true

static var vehicle_paths: PackedStringArray = []
static var city_ids: PackedStringArray = []
static var _city_names: Dictionary = {}
static var _city_credits: Dictionary = {}
static var _scanned := false
## Set by the pause menu before reloading the drive scene so the new vehicle appears where
## the old one was instead of at the default spawn.
static var resume_transform: Transform3D = Transform3D.IDENTITY
static var has_resume: bool = false
## Typed in the main menu: a street or address to start from ("" = the city default).
static var start_request: String = ""
## Chosen on the map in the main menu: start on the road nearest this point.
static var start_position: Vector3 = Vector3.INF
## A LessonSpec resource path to run when the drive scene opens ("" = free drive).
static var lesson_path: String = ""


## Scan disk once and pick defaults (sedan, first city) when nothing is chosen yet.
static func ensure() -> void:
	if _scanned:
		return
	_scanned = true
	vehicle_paths = _list_vehicles()
	city_ids = _list_cities()
	if vehicle_paths.size() > 0 and vehicle == null:
		set_vehicle(vehicle_paths[0])
	if city_ids.size() > 0 and city == "":
		city = city_ids[0]


static func set_vehicle(path: String) -> void:
	var res := load(path)
	if res is CarSpec:
		vehicle = res
		vehicle_path = path


## Display names in vehicle_paths order, for menus.
static func vehicle_names() -> PackedStringArray:
	ensure()
	var out := PackedStringArray()
	for path in vehicle_paths:
		var res := load(path)
		out.append(res.display_name if res is CarSpec else path.get_file())
	return out


## Pick by 1-based index (menu number keys). Returns false when out of range.
static func choose_vehicle(index: int) -> bool:
	ensure()
	if index < 1 or index > vehicle_paths.size():
		return false
	set_vehicle(vehicle_paths[index - 1])
	return true


## "1 Sedan   2 SUV ..." with the current one marked.
static func vehicle_menu_line() -> String:
	var names := vehicle_names()
	var parts := PackedStringArray()
	for i in names.size():
		var mark := "[%s]" if vehicle_paths[i] == vehicle_path else "%s"
		parts.append("%d %s" % [i + 1, mark % names[i]])
	return "   ".join(parts)


static func cycle_vehicle(step: int = 1) -> void:
	ensure()
	if vehicle_paths.is_empty():
		return
	var i := maxi(vehicle_paths.find(vehicle_path), 0)
	set_vehicle(vehicle_paths[posmod(i + step, vehicle_paths.size())])


static func cycle_city(step: int = 1) -> void:
	ensure()
	if city_ids.is_empty():
		return
	var i := maxi(city_ids.find(city), 0)
	city = city_ids[posmod(i + step, city_ids.size())]


## A city's display name without parsing its whole tiles.json (megabytes): the "city"
## block sits in the first few hundred bytes. Cached; falls back to the id.
static func city_display_name(id: String) -> String:
	if _city_names.has(id):
		return _city_names[id]
	var name := id.capitalize()
	var f := FileAccess.open(TILES_DIR + "/" + id + "/tiles.json", FileAccess.READ)
	if f != null:
		var head := f.get_buffer(4096).get_string_from_utf8()
		var at := head.find('"city": {')
		var end := head.find("}", at)
		if at >= 0 and end > at:
			var block: Variant = JSON.parse_string(head.substr(at + 8, end - at - 7))
			if block is Dictionary:
				name = str((block as Dictionary).get("name", name))
	_city_names[id] = name
	return name


## A city's map and elevation credit, the first key of its tiles.json, read without parsing
## the rest. Cached; falls back to the OpenStreetMap line. Shown wherever the map is.
static func city_attribution(id: String) -> String:
	if _city_credits.has(id):
		return _city_credits[id]
	var text := "© OpenStreetMap contributors (ODbL)"
	var f := FileAccess.open(TILES_DIR + "/" + id + "/tiles.json", FileAccess.READ)
	if f != null:
		var head := f.get_buffer(1024).get_string_from_utf8()
		var end := head.find(', "city"')
		if head.begins_with('{"attribution"') and end > 0:
			var d: Variant = JSON.parse_string(head.substr(0, end) + "}")
			if d is Dictionary:
				text = str((d as Dictionary).get("attribution", text))
	_city_credits[id] = text
	return text


static func tiles_dir() -> String:
	return TILES_DIR + "/" + city


static func city_name() -> String:
	var path := tiles_dir() + "/tiles.json"
	if city == "" or not FileAccess.file_exists(path):
		return "(no city tiles, run the pipeline)"
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	return str(meta.get("city", {}).get("name", city))


## Lesson resource paths for a city, in file order.
static func lesson_paths(city_id: String) -> PackedStringArray:
	var out: PackedStringArray = []
	var dir := DirAccess.open(LESSONS_DIR)
	if dir == null:
		return out
	var files := dir.get_files()
	files.sort()
	for f in files:
		var name := f.trim_suffix(".remap")
		if not name.ends_with(".tres"):
			continue
		var res := load(LESSONS_DIR + "/" + name)
		if res is LessonSpec and (res as LessonSpec).city == city_id:
			out.append(LESSONS_DIR + "/" + name)
	return out


## "1  Reed Market and 15th: third exit (lesson)" per line, for menus.
static func lesson_menu_text(city_id: String) -> String:
	var paths := lesson_paths(city_id)
	if paths.is_empty():
		return "No lessons for this city yet."
	var lines := PackedStringArray()
	for i in paths.size():
		var spec := load(paths[i]) as LessonSpec
		lines.append("  %d  %s (%s)" % [i + 1, spec.title, spec.mode])
	return "\n".join(lines)


static func _list_vehicles() -> PackedStringArray:
	var out: PackedStringArray = []
	var dir := DirAccess.open(VEHICLES_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		# Exported builds list .tres as .tres.remap; strip it.
		var name := f.trim_suffix(".remap")
		if name.ends_with(".tres"):
			out.append(VEHICLES_DIR + "/" + name)
	out.sort()
	# Sedan first: it is the teaching default.
	var sedan := VEHICLES_DIR + "/sedan.tres"
	var i := out.find(sedan)
	if i > 0:
		out.remove_at(i)
		out.insert(0, sedan)
	return out


static func _list_cities() -> PackedStringArray:
	var out: PackedStringArray = []
	var dir := DirAccess.open(TILES_DIR)
	if dir == null:
		return out
	for d in dir.get_directories():
		if FileAccess.file_exists("%s/%s/tiles.json" % [TILES_DIR, d]):
			out.append(d)
	out.sort()
	return out
