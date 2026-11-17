extends CanvasLayer
## Flat-screen HUD. Big: current speed, speed limit sign, road name, next instruction,
## destination. Small: gear, rpm, inputs and the input source. Center: notices.

@export var car_path: NodePath
var _car: CarController
var _speed: Label
var _limit_sign: PanelContainer
var _limit: Label
var _road: Label
var _turn: Label
var _dest: Label
var _debug: Label
var _notice: Label
var _toast: Label
var _score: Label
var _lesson: Label
var _report: Label
var _toast_timer := 0.0
@export var toast_seconds: float = 4.0

## Set by the drive scene each update.
var road_name: String = ""
var limit_mph: int = 0
var road_flags: String = ""
var instruction: String = ""
var destination: String = ""
var remaining_m: float = 0.0
var imperial: bool = false
var units: String = "metric"
## Set by the drive scene (stuck countdown etc.); shown in the center when not empty.
var scene_notice: String = ""
var traffic_name: String = ""
## Lesson status line (top left) and the report card (centre) from the drive scene.
var lesson_text: String = ""
var lesson_report: String = ""


func _ready() -> void:
	_car = get_node(car_path)
	# Top left: road, instruction, destination.
	var left := VBoxContainer.new()
	left.position = Vector2(20, 16)
	add_child(left)
	_road = _label(left, 30)
	_turn = _label(left, 26, Color(1.0, 0.95, 0.6))
	_dest = _label(left, 20, Color(0.75, 0.9, 1.0))
	_lesson = _label(left, 22, Color(0.7, 1.0, 0.7))
	# Top right: speed and limit sign.
	var right := HBoxContainer.new()
	right.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	right.offset_left = -360
	right.offset_right = -20
	right.offset_top = 16
	right.alignment = BoxContainer.ALIGNMENT_END
	right.add_theme_constant_override("separation", 20)
	add_child(right)
	_speed = Label.new()
	_speed.add_theme_font_size_override("font_size", 56)
	_speed.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_speed.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	right.add_child(_speed)
	_limit_sign = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color.WHITE
	style.border_color = Color.BLACK
	style.set_border_width_all(4)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	_limit_sign.add_theme_stylebox_override("panel", style)
	right.add_child(_limit_sign)
	_limit = Label.new()
	_limit.add_theme_font_size_override("font_size", 22)
	_limit.add_theme_color_override("font_color", Color.BLACK)
	_limit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_limit_sign.add_child(_limit)
	# Bottom right: the small numbers.
	_debug = Label.new()
	_debug.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_debug.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_debug.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_debug.offset_right = -20
	_debug.offset_bottom = -16
	_debug.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_debug.add_theme_font_size_override("font_size", 14)
	_debug.modulate = Color(1, 1, 1, 0.8)
	add_child(_debug)
	# Rules toast, top center, and the running infraction count under the speed.
	_toast = Label.new()
	_toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.offset_top = 90
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_font_size_override("font_size", 34)
	_toast.add_theme_color_override("font_color", Color(1.0, 0.45, 0.3))
	_toast.add_theme_color_override("font_outline_color", Color.BLACK)
	_toast.add_theme_constant_override("outline_size", 8)
	add_child(_toast)
	_score = Label.new()
	_score.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_score.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_score.offset_right = -20
	_score.offset_top = 110
	_score.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_score.add_theme_font_size_override("font_size", 18)
	_score.add_theme_color_override("font_outline_color", Color.BLACK)
	_score.add_theme_constant_override("outline_size", 5)
	add_child(_score)
	_report = Label.new()
	_report.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_report.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_report.grow_vertical = Control.GROW_DIRECTION_BOTH
	_report.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_report.add_theme_font_size_override("font_size", 26)
	_report.add_theme_color_override("font_color", Color(0.85, 1.0, 0.85))
	_report.add_theme_color_override("font_outline_color", Color.BLACK)
	_report.add_theme_constant_override("outline_size", 8)
	add_child(_report)
	_notice = Label.new()
	_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_notice.add_theme_font_size_override("font_size", 40)
	_notice.modulate = Color(1, 0.3, 0.2)
	add_child(_notice)


func _label(parent: Control, size: int, color: Color = Color.WHITE) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	parent.add_child(l)
	return l


## Show a rules message for a few seconds: orange for an infraction, green for praise
## (the words say which too).
func toast(text: String, good: bool = false) -> void:
	_toast.text = text
	_toast.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6) if good else Color(1.0, 0.45, 0.3))
	_toast_timer = toast_seconds


func set_score(counts: Dictionary, fines_usd: int = 0) -> void:
	var total := 0
	for k in counts:
		total += int(counts[k])
	_score.text = "" if total == 0 else "infractions: %d   fines: $%d" % [total, fines_usd]


func _process(_delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= _delta
		if _toast_timer <= 0.0:
			_toast.text = ""
	var i := _car.input
	var d := _car.drivetrain
	var mph := _car.speed_mph()
	_speed.text = "%d mph" % int(roundf(mph))
	var over := limit_mph > 0 and mph > limit_mph + 1.0
	_speed.add_theme_color_override("font_color", Color(1.0, 0.35, 0.3) if over else Color.WHITE)
	_limit.text = "SPEED\nLIMIT\n%d" % limit_mph if limit_mph > 0 else "SPEED\nLIMIT\n--"
	_road.text = road_name + ("   " + road_flags if road_flags != "" else "")
	_turn.text = instruction
	_dest.text = "Drive to %s (%s)" % [destination, Units.distance(remaining_m, units)] if destination != "" else "Free drive   (N: destination on the map   G: move to a new starting point)"
	_lesson.text = lesson_text
	_report.text = lesson_report
	_debug.text = "%s   gear %s   %4.0f rpm%s   traffic: %s\nsteer %+.2f  thr %.2f  brk %.2f  clu %.2f   %s\nV camera  R reset  N destination  G start point  F free drive  Esc pause menu" % [
		_car.spec.display_name, _car.gear_label(), d.rpm, "  STALLED" if d.stalled else "", traffic_name,
		i.steering, i.throttle, i.brake, i.clutch,
		"keyboard" if i.using_keyboard else ("wheel" if i.wheel_connected else "no input")]
	if not (i.wheel_connected or i.using_keyboard):
		_notice.text = "WHEEL DISCONNECTED\nstart the relay on the Mac"
	elif d.gear == 0 and i.throttle > 0.2:
		_notice.text = "IN NEUTRAL: SHIFT INTO GEAR"
	else:
		_notice.text = scene_notice
