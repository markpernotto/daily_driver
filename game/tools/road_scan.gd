extends SceneTree
## Raycast the road surface along a named street's graph edges, in the right-hand lane, and
## report height steps between samples 0.5 m apart.
##   Godot --headless --path game -s tools/road_scan.gd -- --street "Wall Street" [--offset 2.0]
func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default

func _initialize() -> void:
	var root3 := Node3D.new()
	root.add_child(root3)
	var target := Node3D.new()
	root3.add_child(target)
	var tw := TileWorld.new()
	tw.city = "bend"
	tw.load_radius_tiles = 1
	tw.unload_radius_tiles = 2
	root3.add_child(tw)
	await process_frame
	tw._target = target  # after _ready, which would reset it from target_path
	var street := _arg("--street", "Wall Street")
	var offset := float(_arg("--offset", "2.0"))
	var edges: Array = tw.meta["graph"]["edges"]
	var mine := []
	for e: Dictionary in edges:
		if str(e.get("name", "")).containsn(street):
			mine.append(e)
	print("scan: %d edges named like '%s'" % [mine.size(), street])
	var space := root3.get_world_3d().direct_space_state
	var total_m := 0.0
	var misses := 0
	var steps := []
	var kinks := PackedFloat32Array()
	var last_h := NAN
	var last_slope := NAN
	for e: Dictionary in mine:
		var pts: Array = e["points"]
		last_h = NAN
		last_slope = NAN
		for i in range(pts.size() - 1):
			var a := Vector3(pts[i][0], pts[i][1], pts[i][2])
			var b := Vector3(pts[i + 1][0], pts[i + 1][1], pts[i + 1][2])
			var dir := b - a
			dir.y = 0.0
			if dir.length() < 0.5:
				continue
			dir = dir.normalized()
			var right := dir.cross(Vector3.UP) * tw.side_sign()
			var n := int(a.distance_to(b) / 0.5)
			for k in n:
				var q := a.lerp(b, float(k) / n) + right * offset
				target.global_position = q
				var before := tw._loaded.size()
				tw._process(0.0)
				if tw._loaded.size() != before or k == 0:
					for w in 3:
						await physics_frame
				var ray := PhysicsRayQueryParameters3D.create(q + Vector3.UP * 20.0, q + Vector3.DOWN * 30.0, 1)
				var hit := space.intersect_ray(ray)
				if hit.is_empty():
					if misses < 3:
						print("scan: miss at %s, %d tiles loaded, queue %d" % [q, tw._loaded.size(), tw._shape_queue.size()])
					misses += 1
					continue
				var h: float = (hit["position"] as Vector3).y
				total_m += 0.5
				if not is_nan(last_h):
					var slope := (h - last_h) / 0.5
					if not is_nan(last_slope):
						kinks.append(slope - last_slope)
					if absf(h - last_h) > 0.01:
						steps.append([absf(h - last_h), q.snapped(Vector3.ONE * 0.1), str(e.get("name", "")), (hit["collider"] as Node).get_parent().name])
					last_slope = slope
				last_h = h
	steps.sort()
	steps.reverse()
	var rms := 0.0
	for k in kinks:
		rms += k * k
	rms = sqrt(rms / maxf(kinks.size(), 1))
	var over := 0
	for k in kinks:
		if absf(k) > 0.02:
			over += 1
	print("scan: %.0f m sampled; %d steps over 10 mm (%.1f per km); slope change per half metre rms %.1f mm/m, %d samples over 20 mm/m" % [total_m, steps.size(), 1000.0 * steps.size() / maxf(total_m, 1), rms * 1000.0, over])
	for s in steps.slice(0, 12):
		print("scan:   step %3.0f mm at %s (%s, on %s)" % [s[0] * 1000.0, s[1], s[2], s[3]])
	quit()
