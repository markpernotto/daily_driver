class_name InfractionLog
extends RefCounted
## Structured session log: one JSON object per line under user://sessions/, the event
## stream a Mac-side co-pilot will read later. Keep fields flat and stable.

var path: String = ""
var events: Array[Dictionary] = []
var _file: FileAccess


func _init(city: String, vehicle: String) -> void:
	DirAccess.make_dir_recursive_absolute("user://sessions")
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "-").replace(" ", "_")
	path = "user://sessions/%s_%s.jsonl" % [stamp, city]
	_file = FileAccess.open(path, FileAccess.WRITE)
	write({"type": "session_start", "city": city, "vehicle": vehicle, "utc": Time.get_datetime_string_from_system(true)})


func write(event: Dictionary) -> void:
	event["t"] = snappedf(Time.get_ticks_msec() / 1000.0, 0.01)
	events.append(event)
	if _file:
		_file.store_line(JSON.stringify(event))
		_file.flush()


func counts() -> Dictionary:
	var out := {}
	for e in events:
		if e.get("type", "") == "infraction":
			out[e["rule"]] = int(out.get(e["rule"], 0)) + 1
	return out
