extends SceneTree
## Headless: the map picker draws a city and resolves a chosen point to a road.


func _initialize() -> void:
	var fails := 0
	Session.city = "bend"
	var tw := TileWorld.new()
	root.add_child(tw)
	await process_frame
	var picker := MapPicker.new()
	root.add_child(picker)
	var t0 := Time.get_ticks_msec()
	picker.open(tw, "TEST")
	await process_frame
	await process_frame
	print("map built in %d ms, bounds %s" % [Time.get_ticks_msec() - t0, {"min_x": picker._bounds["min_x"], "scale": picker._bounds["scale"]}])
	var got := {}
	picker.picked.connect(func(pos: Vector3, name: String) -> void:
		got["pos"] = pos
		got["name"] = name)
	picker._choose(picker._pan)  # the crosshair, which starts on the default spawn street
	await process_frame
	print("picked: %s" % got)
	if got.is_empty() or not (got["name"] as String).containsn("Wall"):
		printerr("FAIL: crosshair pick should land on Wall Street")
		fails += 1
	print("PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)
