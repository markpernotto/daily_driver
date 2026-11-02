extends SceneTree
## Headless: Esc from the keyboard opens the pause menu, Esc again closes it and it stays closed.


func _key(code: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _initialize() -> void:
	var fails := 0
	Session.city = "bend"
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	for i in 60:
		await physics_frame
	var pause: PauseMenu = world.get("_pause")
	_key(KEY_ESCAPE, true)
	for i in 6:
		await physics_frame
	_key(KEY_ESCAPE, false)
	for i in 6:
		await physics_frame
	print("after Esc: paused=%s" % paused)
	if not paused:
		printerr("FAIL: Esc should pause")
		fails += 1
	_key(KEY_ESCAPE, true)
	for i in 6:
		await physics_frame
	_key(KEY_ESCAPE, false)
	for i in 30:
		await physics_frame
	print("after second Esc: paused=%s menu visible=%s" % [paused, pause.visible])
	if paused or pause.visible:
		printerr("FAIL: second Esc should resume and stay resumed")
		fails += 1
	print("PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)
