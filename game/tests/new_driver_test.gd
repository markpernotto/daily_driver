extends SceneTree
## New driver: a short headset lift keeps the drive; the headset off past
## XrConfig.new_driver_off_s (or the pause menu entry) starts a fresh drive with its own
## record, no infractions, traffic laws on and the default traffic.
##   godot --headless --path game -s tests/new_driver_test.gd -- --city bend

var _fails := 0


func _check(ok: bool, what: String) -> void:
	if not ok:
		_fails += 1
		printerr("FAIL: " + what)


func _arg(name: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(name)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _initialize() -> void:
	XrRig.force_preview = true
	Session.city = _arg("--city", "bend")
	change_scene_to_file("res://scenes/drive_city.tscn")
	await _frames(10)
	var world: Node = current_scene
	var rig: XrRig = world.get_node_or_null("XrRig")
	_check(rig != null and rig.active, "rig attached")
	if rig == null:
		_finish()
		return
	var off_s := rig.config.new_driver_off_s
	var saved := ResourceLoader.load("res://resources/traffic.tres", "", ResourceLoader.CACHE_MODE_IGNORE) as TrafficConfig
	# The last driver changed things and broke a rule.
	world._traffic.cycle_density()
	world._rules.enabled = false
	Session.rules_on = false
	world._rules.log.write({"type": "infraction", "rule": "speeding"})
	var first_log: String = world._rules.log.path
	_check(world._rules.log.counts().size() == 1, "one infraction on the first driver")
	# A short lift: same drive.
	rig._off_since_msec = Time.get_ticks_msec() - int(off_s * 250.0)
	rig._headset_on()
	await _frames(5)
	_check(current_scene == world, "headset off %.0f s keeps the drive" % (off_s * 0.25))
	# Off long enough: a new driver.
	rig._off_since_msec = Time.get_ticks_msec() - int(off_s * 1250.0)
	rig._headset_on()
	await _frames(10)
	var fresh: Node = current_scene
	_check(fresh != null and fresh != world, "headset off %.0f s starts a new drive" % (off_s * 1.25))
	if fresh != null and fresh != world:
		print("first record %s, new record %s" % [first_log, fresh._rules.log.path])
		_check(fresh._rules.log.path != first_log, "the new driver gets their own record")
		_check(fresh._rules.log.counts().is_empty(), "no infractions carried over")
		_check(fresh._rules.enabled and Session.rules_on, "traffic laws back on")
		_check(fresh._traffic.config.density_index == saved.density_index, "default traffic again")
		_check(fresh._lesson == null, "free drive")
		var old_text := FileAccess.get_file_as_string(first_log)
		_check(old_text.contains("\"new_driver\""), "the first record ends with the hand-over")
		_check(old_text.contains("\"speeding\""), "and keeps the first driver's infraction")
	_finish()


func _finish() -> void:
	print("PASS" if _fails == 0 else "FAILED (%d)" % _fails)
	quit(1 if _fails > 0 else 0)
