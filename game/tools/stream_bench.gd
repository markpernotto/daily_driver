extends SceneTree
## Streaming cost at speed. Carries the car (frozen, no physics) along a street at a steady
## speed and records the main thread's time per frame, split by system (FrameCost), so a
## change to tile, signal or sign loading can be measured on the Mac before the headset.
##   godot --path game -s tools/stream_bench.gd -- --city manhattan --street "1st Avenue" [--mph 100] [--metres 4000]
## Needs a window (threaded tile loading and rendering are what is being measured). The
## Quest runs this GDScript roughly five times slower than an Apple silicon Mac.


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _initialize() -> void:
	Session.city = _arg("--city", "manhattan")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var street := _arg("--street", "1st Avenue")
	var mps := float(_arg("--mph", "100")) * 0.44704
	var metres := float(_arg("--metres", "4000"))
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get("_world")
	var car: CarController = world.get_node("Car")
	world.get("_traffic").set_density(0)
	# The street's points, ordered along its overall direction.
	var pts: Array[Vector3] = []
	for e: Dictionary in tw.meta["graph"]["edges"]:
		if str(e.get("name", "")) == street and not bool(e.get("bridge", false)):
			for p: Array in e["points"]:
				pts.append(Vector3(p[0], p[1], p[2]))
	if pts.size() < 2:
		printerr("no street named %s" % street)
		quit(1)
		return
	var a := pts[0]
	var b := pts[0]
	for p in pts:
		if p.distance_to(pts[0]) > b.distance_to(pts[0]):
			b = p
	for p in pts:
		if p.distance_to(b) > a.distance_to(b):
			a = p
	var axis := (b - a).normalized()
	pts.sort_custom(func(p: Vector3, q: Vector3) -> bool: return (p - a).dot(axis) < (q - a).dot(axis))
	car.freeze = true
	car.global_position = pts[0] + Vector3.UP * 1.5
	while not tw.ground_ready(car.global_position):
		await process_frame
	for i in 30:
		await process_frame
	FrameCost.take()
	var frames := 0
	var over := 0
	var worst := 0.0
	var worst_at := Vector3.ZERO
	var totals: Dictionary = {}
	var peaks: Dictionary = {}
	var proc: Array[float] = []
	var i := 0
	var at := pts[0]
	var t0 := Time.get_ticks_msec()
	var last_us := Time.get_ticks_usec()
	var run := 0.0
	while i < pts.size() - 1 and run < metres:
		await process_frame
		run += mps / 72.0
		var step := mps / 72.0  # as if every frame were on time at the headset's 72 Hz
		var left := step
		while left > 0.0 and i < pts.size() - 1:
			var seg := pts[i + 1] - at
			if seg.length() <= left:
				left -= seg.length()
				i += 1
				at = pts[i]
			else:
				at += seg.normalized() * left
				left = 0.0
		var fwd := (pts[mini(i + 1, pts.size() - 1)] - at)
		fwd.y = 0.0
		if fwd.length() > 0.1:
			car.global_transform = Transform3D(Basis.looking_at(fwd.normalized(), Vector3.UP), at + Vector3.UP * 1.5)
		var now_us := Time.get_ticks_usec()
		var ms := (now_us - last_us) / 1000.0  # wall time of the frame
		last_us = now_us
		proc.append(ms)
		frames += 1
		if ms > worst:
			worst = ms
			worst_at = at
		var costs := FrameCost.take()
		for k: String in costs:
			totals[k] = float(totals.get(k, 0.0)) + costs[k]
			peaks[k] = maxf(float(peaks.get(k, 0.0)), costs[k])
	proc.sort()
	# Visible meshes by owner: every mesh is at least one draw call.
	for child in world.get_children():
		var meshes := 0
		var surfaces := 0
		for mi: MeshInstance3D in child.find_children("*", "MeshInstance3D", true, false):
			if mi.is_visible_in_tree() and mi.mesh != null:
				meshes += 1
				surfaces += mi.mesh.get_surface_count()
		if meshes > 0:
			print("  meshes under %s: %d (%d surfaces)" % [child.name, meshes, surfaces])
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	print("stream %s, %s at %.0f mph: %.0f m in %d frames (%.0f s)" % [Session.city, street, mps / 0.44704, run, frames, secs])
	print("  frame ms (wall): median %.2f, 95th %.2f, 99th %.2f, worst %.1f at %s" % [
		proc[proc.size() / 2], proc[int(proc.size() * 0.95)], proc[int(proc.size() * 0.99)], worst, str(worst_at.round())])
	for k: String in totals:
		print("  %-10s %.3f ms per frame, worst frame %.1f ms" % [k, totals[k] / frames, peaks[k]])
	quit(0)
