extends SceneTree
## Headless: addresses and streets resolve to road positions, with abbreviations. `-- --city bend`.


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	var fails := 0
	Session.city = _arg("--city", "bend")
	var tw := TileWorld.new()
	root.add_child(tw)
	await process_frame
	var places := Places.new(tw)
	for q in ["680 SW Powerhouse Dr", "680 Southwest Powerhouse Drive", "NW Wall St", "Wall Street", "Pilot Butte Drive"]:
		var hit := places.resolve(q)
		print("'%s' → %s" % [q, hit.get("name", "(none)")])
		if hit.is_empty():
			printerr("FAIL: no match for " + q)
			fails += 1
		elif tw.nearest_edge(hit["position"])["distance"] > 15.0:
			printerr("FAIL: %s is not on a road" % q)
			fails += 1
	if not places.resolve("99999 Nowhere Lane").is_empty():
		printerr("FAIL: bogus address matched")
		fails += 1
	print("matches for '680 sw': %s" % [places.matches("680 sw")])
	print("PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)
