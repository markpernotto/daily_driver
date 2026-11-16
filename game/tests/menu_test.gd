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
	menu.list_move(-1)
	menu._cursor = 0
	menu.list_select()
	_check(not paused, "keep driving resumes")
	print("PASS" if _fails == 0 else "FAILED: %d" % _fails)
	quit(_fails)
