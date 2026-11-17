class_name DriverInput
extends Node
## The one place the car reads input from. Applies the InputProfile to whichever source has
## each bound device (relay first, then local joypads), overlays a keyboard fallback for dev,
## and reports `wheel_connected` for the dead-man stop.
##
## Keyboard: arrows steer/throttle/brake, C clutch, Z/X gear down/up, R reset, V camera,
## Home recenter. Steering ramps so it is drivable.

signal profile_changed(profile: InputProfile)

@export var keyboard_steer_rate: float = 2.5  # full lock per second
@export var keyboard_return_rate: float = 4.0
## When true nothing is read; steering/throttle/brake/clutch/gear are set by code (tests, replays).
@export var scripted: bool = false
## Arrow keys drive when no wheel is bound and live. Off on Android (the Quest has no
## keyboard): there the dead-man brake must hold the car until the relay is heard, or an
## automatic in Drive creeps off the road on its own.
@export var keyboard_fallback: bool = not OS.has_feature("android")

var profile: InputProfile = InputProfile.new()
var sources: Array[InputSource] = []

var steering: float = 0.0  # -1 left .. +1 right
var throttle: float = 0.0
var brake: float = 0.0
var clutch: float = 0.0
var gear: int = 0  # -1 R, 0 N, 1..6
## From the pause menu, for a drive without a shifter: -1 puts the car in reverse while no
## shifter gear is held, 0 leaves it in drive. A held shifter position always wins.
var gear_override: int = 0
var wheel_connected: bool = false
var using_keyboard: bool = false

var _pressed: Dictionary = {}
var _just_pressed: Dictionary = {}
var _kb_steer: float = 0.0
## Highest forward gear a shifter can select (TH8A: 7 + R). Vehicles with fewer ratios
## treat anything above their top gear as top gear (Drivetrain), so 7th on a 6-speed is 6th.
const MAX_GEARS := 7
var _kb_gear: int = 0

const KB_ACTIONS := {
	"kb_steer_left": KEY_LEFT, "kb_steer_right": KEY_RIGHT, "kb_throttle": KEY_UP,
	"kb_brake": KEY_DOWN, "kb_clutch": KEY_C, "kb_gear_down": KEY_Z, "kb_gear_up": KEY_X,
	"kb_reset_car": KEY_R, "kb_camera_toggle": KEY_V, "kb_recenter_view": KEY_HOME,
	"kb_indicator_left": KEY_Q, "kb_indicator_right": KEY_E, "kb_menu": KEY_ESCAPE,
}


func _ready() -> void:
	_ensure_keyboard_actions()
	for child in get_children():
		if child is InputSource:
			sources.append(child)
	reload_profile()


func reload_profile() -> void:
	profile = InputProfile.load_from()
	profile_changed.emit(profile)


func _ensure_keyboard_actions() -> void:
	for action: String in KB_ACTIONS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		var ev := InputEventKey.new()
		ev.physical_keycode = KB_ACTIONS[action]
		InputMap.action_add_event(action, ev)


func source_for(key: String) -> InputSource:
	for s in sources:
		if s.has_device(key):
			return s
	return null


func _physics_process(delta: float) -> void:
	_just_pressed.clear()
	if scripted:
		wheel_connected = true
		using_keyboard = false
		return
	# The wheel counts as connected when the device that steers is live. Other bound devices
	# (the shifter) are optional: unplugged, their buttons just read released, so a missing
	# shifter never parks the car with the dead-man brake on.
	var steering_dev := str((profile.axes.get("steering", {}) as Dictionary).get("device", ""))
	var any_bound := false
	var live := true
	for key in profile.bound_device_keys():
		var s := source_for(key)
		if s != null and s.is_live():
			any_bound = true
		elif key == steering_dev or steering_dev == "":
			live = false
	wheel_connected = any_bound and live

	if wheel_connected:
		steering = _axis("steering", true)
		throttle = _axis("throttle", false)
		brake = _axis("brake", false)
		clutch = _axis("clutch", false)
		gear = _gear_from_buttons()
		for name in InputProfile.BUTTON_NAMES:
			# Keyboard keys for the same actions stay live (Esc, R, V) so a flat-screen session
			# is never stuck when a wheel button is unbound.
			var kb := KB_ACTIONS.has("kb_" + name) and (Input.is_action_pressed("kb_" + name) or Input.is_action_just_pressed("kb_" + name))
			_update_button(name, _button(name) or kb)
		using_keyboard = false
	elif keyboard_fallback:
		_keyboard(delta)
		using_keyboard = true
	else:
		steering = 0.0
		throttle = 0.0
		brake = 0.0
		clutch = 0.0
		gear = 0
		using_keyboard = false
		for name in InputProfile.BUTTON_NAMES:
			_update_button(name, false)


## Forget this tick's presses. Call when something consumed one and the input node is
## about to stop running (pausing the tree), or the same press fires again on resume.
func clear_edges() -> void:
	_just_pressed.clear()


func pressed(name: String) -> bool:
	return _pressed.get(name, false)


func just_pressed(name: String) -> bool:
	return _just_pressed.get(name, false)


func _update_button(name: String, now: bool) -> void:
	var was: bool = _pressed.get(name, false)
	_pressed[name] = now
	if now and not was:
		_just_pressed[name] = true


func _axis(name: String, is_steering: bool) -> float:
	if not profile.axes.has(name):
		return 0.0
	var b: Dictionary = profile.axes[name]
	var s := source_for(b["device"])
	if s == null:
		return 0.0
	var raw := s.get_axis(b["device"], int(b["index"]))
	return InputProfile.normalize_steering(raw, b) if is_steering else InputProfile.normalize_pedal(raw, b)


func _button(name: String) -> bool:
	if not profile.buttons.has(name):
		return false
	var b: Dictionary = profile.buttons[name]
	var s := source_for(b["device"])
	if s == null:
		return false
	if b.has("hat"):
		return s.get_hat(b["device"], int(b["hat"])) == int(b["value"])
	return s.is_button_pressed(b["device"], int(b["index"]))


func _gear_from_buttons() -> int:
	if _button("gear_r"):
		return -1
	for g in range(1, MAX_GEARS + 1):
		if _button("gear_%d" % g):
			return g
	return gear_override


func _keyboard(delta: float) -> void:
	var dir := Input.get_action_strength("kb_steer_right") - Input.get_action_strength("kb_steer_left")
	if absf(dir) > 0.0:
		_kb_steer = clampf(_kb_steer + dir * keyboard_steer_rate * delta, -1.0, 1.0)
	else:
		_kb_steer = move_toward(_kb_steer, 0.0, keyboard_return_rate * delta)
	steering = _kb_steer
	throttle = Input.get_action_strength("kb_throttle")
	brake = Input.get_action_strength("kb_brake")
	clutch = Input.get_action_strength("kb_clutch")
	if Input.is_action_just_pressed("kb_gear_up"):
		_kb_gear = mini(_kb_gear + 1, MAX_GEARS)
	if Input.is_action_just_pressed("kb_gear_down"):
		_kb_gear = maxi(_kb_gear - 1, -1)
	gear = _kb_gear
	for name in ["reset_car", "camera_toggle", "recenter_view", "indicator_left", "indicator_right", "menu"]:
		_update_button(name, Input.is_action_pressed("kb_" + name))
