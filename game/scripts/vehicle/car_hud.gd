extends CanvasLayer
## Flat-screen HUD: speed, gear, rpm, input source and the wheel-disconnected notice.

@export var car_path: NodePath
var _car: CarController
var _label: Label
var _notice: Label
## Set by the drive scene: current road name and limit.
var road_info: String = ""


func _ready() -> void:
	_car = get_node(car_path)
	_label = Label.new()
	_label.position = Vector2(16, 16)
	add_child(_label)
	_notice = Label.new()
	_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_notice.add_theme_font_size_override("font_size", 40)
	_notice.modulate = Color(1, 0.3, 0.2)
	add_child(_notice)


func _process(_delta: float) -> void:
	var i := _car.input
	var d := _car.drivetrain
	_label.text = "%s   %3.0f mph   gear %s   %4.0f rpm%s\n%s\nsteer %+.2f  thr %.2f  brk %.2f  clu %.2f   %s\nV camera  R reset  Esc menu" % [
		_car.spec.display_name, _car.speed_mph(), _car.gear_label(), d.rpm, "  STALLED" if d.stalled else "",
		road_info,
		i.steering, i.throttle, i.brake, i.clutch,
		"keyboard" if i.using_keyboard else ("wheel" if i.wheel_connected else "no input")]
	if not (i.wheel_connected or i.using_keyboard):
		_notice.text = "WHEEL DISCONNECTED"
	elif d.gear == 0 and i.throttle > 0.2:
		_notice.text = "IN NEUTRAL: SHIFT INTO GEAR"
	else:
		_notice.text = ""
