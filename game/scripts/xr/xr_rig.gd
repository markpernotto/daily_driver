class_name XrRig
extends Node
## Seated VR rig for the drive scenes (Phase 4). With OpenXR running (always on the Quest) it
## switches the viewport to stereo, parents an XROrigin3D to the car's driver eye so the
## headset sits where the flat cockpit camera sat, moves the 2D HUD layers onto a dash panel
## in the cockpit (a headset shows no 2D), asks for the target refresh rate, turns the sun's
## shadows off, and recenters on the runtime's gesture, the wheel's recenter button, and once
## shortly after the session begins. `--xr` on the Mac (or `force_preview`) builds the same
## rig around a plain camera: a flat preview of the cockpit. Numbers: resources/xr.tres and
## the CarSpec "Cockpit" group.

## Every fps_log_interval_s: frames per second, the span measured, frames that took longer
## than XrConfig.stall_ms (a frozen view, which the headset then blanks), and the longest.
signal fps_sampled(fps: float, seconds: float, stalls: int, longest_stall_ms: int)
## The headset was off at least config.new_driver_off_s and is worn again: someone new may be
## in the seat. drive_city starts a new driver.
signal new_driver(off_s: float)

const CONFIG := "res://resources/xr.tres"
## Tests set this so the rig builds without a runtime or a command line flag.
static var force_preview := false

var config: XrConfig
var active := false
## True when a real headset drives the camera; false in the flat preview.
var in_headset := false
var origin: XROrigin3D
var camera: XRCamera3D
var dash_viewport: SubViewport
var dash: MeshInstance3D
var _dash_mat: StandardMaterial3D
var _dash_mat_top: StandardMaterial3D
var _car: CarController
var _eye: Node3D
var _xr: OpenXRInterface
var _recenter_timer := -1.0
var _fps_timer := 0.0
var _frames := 0
var _last_frame_msec := 0
var _stalls := 0
var _longest_stall_msec := 0
## When the headset came off (0 = worn), and the last frame seen (for the no-frames fallback).
var _off_since_msec := 0
var _seen_msec := 0


static func runtime_ready() -> bool:
	var xr := XRServer.find_interface("OpenXR")
	return xr != null and xr.is_initialized()


## Should a drive scene build the rig: a headset is running, or a preview was asked for.
static func wanted() -> bool:
	return force_preview or runtime_ready() or OS.get_cmdline_user_args().has("--xr")


## Build the rig around `car`. `hud_layers` are CanvasLayers to move onto the dash (null
## entries are skipped). Returns false when no rig is wanted; the scene then keeps its flat
## cameras. Call after the rig is in the tree and the HUD layers are set up.
func attach(car: CarController, hud_layers: Array, sun: DirectionalLight3D = null) -> bool:
	if not wanted():
		return false
	assert(is_inside_tree(), "XrRig.attach: add the rig to the tree first")
	config = load(CONFIG) as XrConfig
	if config == null:
		config = XrConfig.new()
	_car = car
	_eye = car.get_node("CockpitEye")
	_xr = XRServer.find_interface("OpenXR") as OpenXRInterface
	in_headset = _xr != null and _xr.is_initialized()
	process_mode = Node.PROCESS_MODE_ALWAYS
	origin = XROrigin3D.new()
	origin.name = "XROrigin"
	# Keep tracking while the pause menu freezes the world: a frozen view in a headset is sickening.
	origin.process_mode = Node.PROCESS_MODE_ALWAYS
	_eye.add_child(origin)
	camera = XRCamera3D.new()
	camera.name = "XRCamera"
	camera.near = 0.05
	camera.far = 3000.0
	origin.add_child(camera)
	camera.current = true
	_build_dash(hud_layers)
	if in_headset and not config.show_steering_wheel:
		var wheel := _eye.get_node_or_null("SteeringWheel")
		if wheel != null:
			(wheel as Node3D).visible = false
	if sun != null and not config.shadows:
		sun.shadow_enabled = false
	if in_headset:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true
		_xr.session_begun.connect(_on_session_begun)
		_xr.pose_recentered.connect(recenter)
		_recenter_timer = config.recenter_after_s
		# Taking the headset off: the runtime's worn sensor when it has one; the app being
		# paused and a long run of no frames cover a runtime without it.
		if _xr.is_user_presence_supported():
			_xr.user_presence_changed.connect(_on_user_presence)
		else:
			print("xr: no user presence extension; new drivers from app pauses only")
		# The session usually began during the boot scene, before this rig existed, so the
		# signal has already fired: the runtime lists refresh rates once the session is up.
		if not _xr.get_available_display_refresh_rates().is_empty():
			_on_session_begun()
	active = true
	print("xr: rig attached (%s), dash %dx%d" % ["headset" if in_headset else "flat preview", config.dash_pixels.x, config.dash_pixels.y])
	return true


## The HUD rendered to a texture on a quad in front of the driver, below the sightline.
func _build_dash(hud_layers: Array) -> void:
	dash_viewport = SubViewport.new()
	dash_viewport.name = "DashViewport"
	dash_viewport.size = config.dash_pixels
	dash_viewport.transparent_bg = true
	dash_viewport.disable_3d = true
	dash_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	dash_viewport.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(dash_viewport)
	for layer: Variant in hud_layers:
		if layer is CanvasLayer:
			var l := layer as CanvasLayer
			if l.get_parent() != null:
				l.get_parent().remove_child(l)
			dash_viewport.add_child(l)
	var spec := _car.spec
	var quad := QuadMesh.new()
	quad.size = Vector2(spec.dash_width_m, spec.dash_width_m * float(config.dash_pixels.y) / float(config.dash_pixels.x))
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	mat.albedo_texture = dash_viewport.get_texture()
	# While paused the dash draws over everything: a car or a wall inside the driver's
	# view hides the world, and the menu must still show so the drive can be restarted.
	_dash_mat = mat
	_dash_mat_top = mat.duplicate() as StandardMaterial3D
	_dash_mat_top.no_depth_test = true
	_dash_mat_top.render_priority = 100
	dash = MeshInstance3D.new()
	dash.name = "Dash"
	dash.mesh = quad
	dash.material_override = mat
	dash.position = Vector3(spec.dash_lateral_m, -spec.dash_below_eye_m, -spec.dash_reach_m)
	dash.rotation_degrees = Vector3(-spec.dash_tilt_deg, 0.0, 0.0)
	_eye.add_child(dash)


## Move the origin so the headset's current pose sits at the driver eye, looking along the
## car. Keeps head pitch and roll (the driver may be looking down at the dash).
func recenter() -> void:
	if origin == null or camera == null:
		return
	var cam := camera.transform  # tracked pose, in origin space
	var fwd := -cam.basis.z
	fwd.y = 0.0
	var yaw := atan2(-fwd.x, -fwd.z) if fwd.length_squared() > 0.0001 else 0.0
	var yaw_only := Transform3D(Basis(Vector3.UP, yaw), cam.origin)
	origin.transform = yaw_only.affine_inverse()
	print("xr: recenter: tracked pose at %s yaw %.0f deg, origin now %s" % [cam.origin, rad_to_deg(yaw), origin.position])


## One line of where things are, for the headset log and the drive record: the car's
## position, how upright it is, its speed, how far the tracked head sits from the driver
## eye (should be near zero after a recenter), and what input the car is getting.
func describe() -> String:
	if _car == null or camera == null or _eye == null:
		return ""
	var head := camera.global_position - _eye.global_position
	var i := _car.input
	var src := "keyboard" if i.using_keyboard else ("wheel" if i.wheel_connected else "no input")
	for source in i.sources:
		if source is RelaySource:
			src += " (" + (source as RelaySource).client().status_text() + ")"
	return "car %s up %.2f %.0f mph | head-eye %s | %s thr %.2f brk %.2f str %+.2f gear %d" % [
		_car.global_position.snapped(Vector3.ONE * 0.1), _car.global_transform.basis.y.y, _car.speed_mph(),
		head.snapped(Vector3.ONE * 0.01), src, i.throttle, i.brake, i.steering, _car.drivetrain.gear]


func _on_session_begun() -> void:
	var rates: Array = _xr.get_available_display_refresh_rates()
	print("xr: refresh rates %s, asking %.0f" % [rates, config.target_refresh_rate])
	if rates.has(config.target_refresh_rate):
		_xr.display_refresh_rate = config.target_refresh_rate
	Engine.physics_ticks_per_second = ProjectSettings.get_setting("physics/common/physics_ticks_per_second")
	_recenter_timer = config.recenter_after_s


func _on_user_presence(present: bool) -> void:
	print("xr: headset %s" % ("worn" if present else "off"))
	if present:
		_headset_on()
	else:
		_headset_off()


func _notification(what: int) -> void:
	if not active:
		return
	if what == NOTIFICATION_APPLICATION_PAUSED:
		_headset_off()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_headset_on()


func _headset_off() -> void:
	if _off_since_msec == 0:
		_off_since_msec = Time.get_ticks_msec()


func _headset_on() -> void:
	if _off_since_msec == 0:
		return
	var off_s := (Time.get_ticks_msec() - _off_since_msec) / 1000.0
	_off_since_msec = 0
	_maybe_new_driver(off_s)


func _maybe_new_driver(off_s: float) -> void:
	_seen_msec = 0  # the frame gap that follows a pause is the same absence, not a second one
	if config.new_driver_off_s > 0.0 and off_s >= config.new_driver_off_s:
		print("xr: headset off %.0f s: new driver" % off_s)
		new_driver.emit(off_s)


func _physics_process(_delta: float) -> void:
	if active and _car != null and _car.input.just_pressed("recenter_view"):
		recenter()


func _process(delta: float) -> void:
	if not active:
		return
	if in_headset:
		var seen := Time.get_ticks_msec()
		if _seen_msec > 0 and _off_since_msec == 0 and seen - _seen_msec >= config.new_driver_off_s * 1000.0:
			_maybe_new_driver((seen - _seen_msec) / 1000.0)
		_seen_msec = seen
	if dash != null and _dash_mat_top != null:
		var want := _dash_mat_top if get_tree().paused else _dash_mat
		if dash.material_override != want:
			dash.material_override = want
	if _recenter_timer > 0.0:
		_recenter_timer -= delta
		if _recenter_timer <= 0.0:
			recenter()
	if config.fps_log_interval_s > 0.0:
		var now := Time.get_ticks_msec()
		# Gaps over ten seconds are the headset asleep or the app in the background, not a stall.
		if _last_frame_msec > 0 and now - _last_frame_msec >= config.stall_ms and now - _last_frame_msec < 10000:
			_stalls += 1
			_longest_stall_msec = maxi(_longest_stall_msec, now - _last_frame_msec)
			print("xr: stall %d ms | %s" % [now - _last_frame_msec, describe()])
		_last_frame_msec = now
		_frames += 1
		_fps_timer += delta
		if _fps_timer >= config.fps_log_interval_s:
			print("xr: %.1f fps over %.0f s, %.1f ms/frame, %d stalls (longest %d ms) | %s" % [
				_frames / _fps_timer, _fps_timer, 1000.0 * _fps_timer / _frames, _stalls, _longest_stall_msec, describe()])
			fps_sampled.emit(_frames / _fps_timer, _fps_timer, _stalls, _longest_stall_msec)
			_fps_timer = 0.0
			_frames = 0
			_stalls = 0
			_longest_stall_msec = 0
