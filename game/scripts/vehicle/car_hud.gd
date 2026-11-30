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
var _report_panel: PanelContainer
var _cross: Label
var _toast_timer := 0.0
@export var toast_seconds: float = 4.0
## Font size of the small numbers bottom right (the headset's dash sets a bigger one).
@export var small_font_size: int = 14
## Show the keyboard hints in the small numbers (off in a headset: there is no keyboard).
var show_keys: bool = true

## Set by the drive scene each update.
var road_name: String = ""
var limit_mph: int = 0
## Lines from CrossStreets.text: the streets coming up and which side they are on.
var cross_text: String = ""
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
	_cross = _label(left, 22, Color(0.95, 0.95, 0.85))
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
	_speed.add_theme_color_override("font_outline_color", Color.BLACK)
	_speed.add_theme_constant_override("outline_size", 8)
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
	_debug.add_theme_font_size_override("font_size", small_font_size)
	_debug.add_theme_color_override("font_outline_color", Color.BLACK)
	_debug.add_theme_constant_override("outline_size", 5)
	add_child(_debug)
	# Rules toast, top center, and the running infraction count under the speed.
	# Full width with a margin and word wrap: a long praise line on the headset's dash was
	# cut off at both ends ("LL DONE: ...").
	_toast = Label.new()
	_toast.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_toast.offset_left = 40
	_toast.offset_right = -40
	_toast.offset_top = 230  # under the road, destination and cross-street lines, clear of the speed
	_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_font_size_override("font_size", 34)
	_toast.add_theme_color_override("font_color", Color(1.0, 0.45, 0.3))
	_toast.add_theme_color_override("font_outline_color", Color.BLACK)
	_toast.add_theme_constant_override("outline_size", 8)
	_toast.z_index = 2  # over the report panel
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
	# Lesson reports and the start card: a dark panel below the toast row, drawn over the
	# minimap (bottom left) so no line runs under it.
	_report_panel = PanelContainer.new()
	_report_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_report_panel.anchor_left = 0.18
	_report_panel.anchor_right = 0.82
	_report_panel.anchor_top = 0.4
	_report_panel.anchor_bottom = 0.98
	_report_panel.offset_left = 0
	_report_panel.offset_right = 0
	_report_panel.offset_top = 0
	_report_panel.offset_bottom = 0
	_report_panel.z_index = 1
	_report_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN  # a long report grows upward, not off the bottom
	var card := StyleBoxFlat.new()
	card.bg_color = Color(0.0, 0.0, 0.0, 0.8)
	card.set_corner_radius_all(12)
	card.set_content_margin_all(16)
	_report_panel.add_theme_stylebox_override("panel", card)
	_report_panel.visible = false
	add_child(_report_panel)
	_report = Label.new()
	_report.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_report.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_report.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_report.add_theme_font_size_override("font_size", 22)
	_report.add_theme_color_override("font_color", Color(0.85, 1.0, 0.85))
	_report.add_theme_color_override("font_outline_color", Color.BLACK)
	_report.add_theme_constant_override("outline_size", 8)
	_report_panel.add_child(_report)
	_notice = Label.new()
	_notice.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_notice.offset_left = 40
	_notice.offset_right = -40
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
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
	var t_cost := Time.get_ticks_usec()
	_process_body(_delta)
	FrameCost.add("hud", t_cost)


func _process_body(_delta: float) -> void:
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
	_dest.text = "Drive to %s (%s)" % [destination, Units.distance(remaining_m, units)] if destination != "" else ("Free drive   (N: destination on the map   G: move to a new starting point)" if show_keys else "Free drive")
	_cross.text = cross_text
	_cross.visible = cross_text != ""
	_lesson.text = lesson_text
	_report.text = lesson_report
	_report_panel.visible = lesson_report != ""
	if _debug.get_theme_font_size("font_size") != small_font_size:
		_debug.add_theme_font_size_override("font_size", small_font_size)
	_debug.text = "%s   gear %s   %4.0f rpm%s   traffic: %s\nsteer %+.2f  throttle %.2f  brake %.2f  clutch %.2f   input: %s" % [
		_car.spec.display_name, _car.gear_label(), d.rpm, "  STALLED" if d.stalled else "", traffic_name,
		i.steering, i.throttle, i.brake, i.clutch,
		"keyboard" if i.using_keyboard else ("wheel" if i.wheel_connected else "no input")]
	if show_keys:
		_debug.text += "\nV camera  R reset  N destination  G start point  F free drive  Esc pause menu"
	if not (i.wheel_connected or i.using_keyboard):
		_notice.text = "WHEEL DISCONNECTED\nstart the relay on the Mac"
	elif d.gear == 0 and i.throttle > 0.2:
		_notice.text = "IN NEUTRAL: SHIFT INTO GEAR"
	else:
		_notice.text = scene_notice
