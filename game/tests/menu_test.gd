extends SceneTree
## Headless: the pause menu as a list. Open it, walk to "Start somewhere else", pick a letter
## and a street, and the car moves there with the tree unpaused; "Drive to" sets a destination.
##   godot --headless --path game -s tests/menu_test.gd -- --city bend

var _fails := 0


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		printerr("FAIL: " + msg)


func _arg(flag: String, default: String) -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(flag)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else default


func _find(menu: PauseMenu, prefix: String) -> int:
	for i in menu._entries.size():
		if str(menu._entries[i][0]).begins_with(prefix):
			return i
	return -1


func _initialize() -> void:
	Session.city = _arg("--city", "bend")
	Session.set_vehicle("res://resources/vehicles/sedan.tres")
	var world: Node3D = (load("res://scenes/drive_city.tscn") as PackedScene).instantiate()
	root.add_child(world)
	await process_frame
	var car: CarController = world.get_node("Car")
	var menu: PauseMenu = world._pause
	for n in 30:
		await physics_frame
	var start := car.global_position
	menu.show_menu("")
	_check(menu.visible and paused, "menu shows and pauses")
	_check(menu._entries.size() >= 10, "menu has entries (%d)" % menu._entries.size())
	_check(_find(menu, "Restart this drive") >= 0, "restart entry present")
	print("menu: " + ", ".join(menu._entries.map(func(e: Array) -> String: return str(e[0]))))
	menu.list_move(1)
	menu.list_move(-1)
	menu.list_move(-1)
	_check(menu._cursor == 0, "cursor stays in range")
	var i := _find(menu, "Start somewhere")
	_check(i >= 0, "start entry present")
	menu._cursor = i
	menu.list_select()
	_check(menu._entries.size() > 2 and str(menu._entries[0][0]) == "Back", "letter list with Back")
	menu._cursor = 1
	var letter := str(menu._entries[1][0])
	menu.list_select()
	_check(menu._entries.size() > 1, "streets under %s" % letter)
	var street := str(menu._entries[1][0])
	menu._cursor = 1
	menu.list_select()
	_check(not paused and not menu.visible, "chose a street: menu closed, tree unpaused")
	for n in 20:
		await physics_frame
	print("menu: started at %s, car moved %.0f m" % [street, start.distance_to(car.global_position)])
	_check(start.distance_to(car.global_position) > 20.0, "car moved to the chosen street")
	menu.show_menu("")
	i = _find(menu, "Drive to")
	menu._cursor = i
	menu.list_select()
	menu._cursor = 2
	menu.list_select()
	menu._cursor = 1
	menu.list_select()
	await physics_frame
	var nav: Navigator = world._nav
	print("menu: destination %s" % nav.destination_name)
	_check(nav.destination_name != "", "destination set from the list")
	menu.show_menu("")
	i = _find(menu, "Traffic:")
	var before := str(menu._entries[i][0])
	menu._cursor = i
	menu.list_select()
	_check(menu.visible and menu._cursor == i and str(menu._entries[i][0]) != before, "traffic cycled, menu re-shown with the cursor kept")
	i = _find(menu, "Traffic laws:")
	menu._cursor = i
	menu.list_select()
	_check(not world._rules.enabled and not Session.rules_on and str(menu._entries[i][0]).contains("off"), "traffic laws switch off")
	menu._cursor = _find(menu, "Traffic laws:")
	menu.list_select()
	_check(world._rules.enabled and Session.rules_on, "and back on")
	menu.list_move(-1)
	menu._cursor = 0
	menu.list_select()
	_check(not paused, "keep driving resumes")
	# Holding the menu button restarts the drive (the way out of a blank headset view):
	# the first press opens the menu, the hold carries on while paused.
	current_scene = world
	var where := car.global_position
	var held := [0]
	menu.restart_held.connect(func() -> void: held[0] += 1)
	car.input.scripted = true
	car.input._update_button("menu", true)
	var hz := float(Engine.physics_ticks_per_second)
	var hold_s := menu.restart_hold_s  # the menu is freed by the restart
	for n in int(hold_s * hz * 0.5):  # half the hold: nothing yet
		await physics_frame
	_check(held[0] == 0, "no restart before the hold time")
	for n in int(hold_s * hz):
		await physics_frame
		if held[0] > 0:
			break
	_check(held[0] == 1, "restart after holding the menu button %.0f s" % hold_s)
	for n in 30:
		await process_frame
	var again: Node = current_scene
	_check(again != null and again != world and is_instance_valid(again), "drive scene reloaded")
	if again != null and again.has_node("Car"):
		var d := (again.get_node("Car") as Node3D).global_position.distance_to(where)
		print("menu: restarted %.1f m from where the car was" % d)
		_check(d < 15.0 and not paused, "restarted on the same road, driving")
	print("PASS" if _fails == 0 else "FAILED: %d" % _fails)
	quit(_fails)
