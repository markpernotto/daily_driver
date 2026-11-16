extends SceneTree
## Drive straight at a steady speed and measure body bounce and the road surface profile.
##   Godot --headless --fixed-fps 90 --path game -s tools/ride_test.gd -- [--street "Name"] [--mph 25] [--vehicle path] [--seconds 20]
func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default

func _initialize() -> void:
	Session.city = "bend"
	Session.set_vehicle(_arg("--vehicle", "res://resources/vehicles/sedan.tres"))
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var tw: TileWorld = world.get_node("TileWorld")
	var car: CarController = world.get_node("Car")
	var street := _arg("--street", "")
	if street != "":
		car.reset_to(tw.spawn_transform(tw.find_spawn(street)))
	var target_mph := float(_arg("--mph", "25"))
	var seconds := float(_arg("--seconds", "20"))
	for i in 90:
		await physics_frame
	car.input.scripted = true
	car.input.gear = 1
	var fps := float(Engine.physics_ticks_per_second)
	var ys := PackedFloat32Array()
	var pitch := PackedFloat32Array()
	var roll := PackedFloat32Array()
	var dist := PackedFloat32Array()
	var surf := PackedFloat32Array()
	var cols := PackedStringArray()
	var where := PackedVector3Array()
	var travelled := 0.0
	var last := car.global_position
	var warm := 4.0 * fps
	var frames := int((seconds + 4.0) * fps)
	var space := car.get_world_3d().direct_space_state
	var max_speed := 0.0
	for f in frames:
		await physics_frame
		var mph := car.speed_mph()
		car.input.throttle = clampf((target_mph - mph) * 0.15, 0.0, 0.8)
		car.input.brake = 1.0 if mph > target_mph + 4.0 else 0.0
		car.input.steering = 0.0
		var p := car.global_position
		travelled += Vector2(p.x - last.x, p.z - last.z).length()
		last = p
		if f < warm:
			continue
		max_speed = maxf(max_speed, mph)
		ys.append(p.y)
		pitch.append(rad_to_deg(asin(clampf(-car.global_transform.basis.z.y, -1.0, 1.0))))
		roll.append(rad_to_deg(asin(clampf(car.global_transform.basis.x.y, -1.0, 1.0))))
		var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 3.0, p + Vector3.DOWN * 5.0, 1)
		q.exclude = [car.get_rid()]
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			dist.append(travelled)
			surf.append((hit["position"] as Vector3).y)
			var col: Node = hit["collider"]
			cols.append(col.get_parent().name if col.get_parent() != null else col.name)
			where.append(hit["position"])
	# Body: vertical acceleration from second differences of height.
	var acc := PackedFloat32Array()
	for i in range(1, ys.size() - 1):
		acc.append((ys[i + 1] - 2.0 * ys[i] + ys[i - 1]) * fps * fps)
	var rms := 0.0
	var big := 0
	for a in acc:
		rms += a * a
		if absf(a) > 3.0:
			big += 1
	rms = sqrt(rms / maxf(acc.size(), 1))
	var pstd := _std(pitch)
	var rstd := _std(roll)
	# Surface: resample the profile at 1 m and take slope changes per metre.
	var prof := PackedFloat32Array()
	var src := PackedInt32Array()
	var s := dist[0] if not dist.is_empty() else 0.0
	var j := 0
	while j < dist.size() - 1:
		if dist[j] <= s and s < dist[j + 1]:
			var t := (s - dist[j]) / maxf(dist[j + 1] - dist[j], 0.001)
			prof.append(lerpf(surf[j], surf[j + 1], t))
			src.append(j)
			s += 1.0
		else:
			j += 1
	var kinks := PackedFloat32Array()
	var max_kink := 0.0
	var worst := []
	for i in range(1, prof.size() - 1):
		var k := prof[i + 1] - 2.0 * prof[i] + prof[i - 1]
		kinks.append(k)
		max_kink = maxf(max_kink, absf(k))
		worst.append([absf(k), i])
	worst.sort()
	worst.reverse()
	var over := 0
	for k in kinks:
		if absf(k) > 0.02:
			over += 1
	print("bump: %d of %d metres have a kink over 20 mm" % [over, kinks.size()])
	for n in mini(8, worst.size()):
		var wi: int = worst[n][1]
		var sj: int = src[wi]
		print("bump:   kink %4.0f mm at %4d m: heights %.3f %.3f %.3f on %s/%s/%s at %s" % [worst[n][0] * 1000.0, wi, prof[wi - 1], prof[wi], prof[wi + 1], cols[src[wi - 1]], cols[sj], cols[src[wi + 1]], where[sj].snapped(Vector3.ONE * 0.1)])
	var krms := 0.0
	for k in kinks:
		krms += k * k
	krms = sqrt(krms / maxf(kinks.size(), 1))
	print("bump: %s, %s, %.0f mph target (max %.0f), %.0f m driven, %d frames" % [car.spec.display_name, street if street != "" else "default street", target_mph, max_speed, travelled, ys.size()])
	print("bump: body vertical accel rms %.2f m/s2, %d frames over 3 m/s2 (%.1f%%); pitch std %.2f deg, roll std %.2f deg" % [rms, big, 100.0 * big / maxf(acc.size(), 1), pstd, rstd])
	print("bump: road profile over %d m: slope change per metre rms %.1f mm, max %.0f mm" % [prof.size(), krms * 1000.0, max_kink * 1000.0])
	quit()

func _std(v: PackedFloat32Array) -> float:
	if v.is_empty():
		return 0.0
	var m := 0.0
	for x in v:
		m += x
	m /= v.size()
	var s := 0.0
	for x in v:
		s += (x - m) * (x - m)
	return sqrt(s / v.size())
