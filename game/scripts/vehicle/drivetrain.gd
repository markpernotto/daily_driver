class_name Drivetrain
extends RefCounted
## Engine + clutch + gearbox as a pure model stepped by the car each physics tick.
## Outputs wheel torque (N·m at the driven wheels) and keeps engine rpm.
## Modes: AUTOMATIC (torque converter, auto shifts), H_PATTERN_AUTO_CLUTCH, H_PATTERN.

enum Mode { AUTOMATIC, H_PATTERN_AUTO_CLUTCH, H_PATTERN }

var spec: CarSpec
var mode: Mode = Mode.AUTOMATIC
var rpm: float = 0.0
var gear: int = 0          # -1 R, 0 N, 1..6
var engaged: float = 0.0   # 0 clutch open .. 1 locked
var stalled: bool = false
var running: bool = true
var _shift_timer: float = 0.0


func _init(car_spec: CarSpec) -> void:
	spec = car_spec
	rpm = spec.idle_rpm


## wheel_rpm: average rpm of the driven wheels (signed, forward positive).
## Returns torque at the driven wheels (N·m, signed).
func step(delta: float, throttle: float, clutch_pedal: float, requested_gear: int, wheel_rpm: float) -> float:
	_select_gear(delta, requested_gear, wheel_rpm)
	var ratio := spec.ratio_for(gear) * spec.final_drive
	var locked_rpm := wheel_rpm * ratio
	engaged = _engagement(clutch_pedal, locked_rpm)
	if _shift_timer > 0.0:
		_shift_timer -= delta
		throttle = 0.0
		engaged = 0.0
	# Engine torque with rev limiter.
	var engine_torque := spec.torque_at(rpm) * throttle if rpm < spec.redline_rpm else 0.0
	var friction := spec.engine_friction_nm_per_krpm * rpm / 1000.0
	if not running:
		engine_torque = 0.0
	# Free-spinning rpm integration (used in proportion to how open the clutch is).
	var net := engine_torque - friction - (spec.engine_brake_nm if throttle <= 0.01 and running else 0.0)
	var free_rpm := rpm + (net / spec.engine_inertia) * delta * 60.0 / TAU
	free_rpm = maxf(free_rpm, spec.idle_rpm if running and throttle <= 0.01 else 0.0)
	if ratio == 0.0:
		rpm = free_rpm
		return 0.0
	if mode == Mode.H_PATTERN:
		rpm = lerpf(free_rpm, absf(locked_rpm), engaged)
	else:
		# Torque converter: the engine spins up freely and is pulled toward wheel speed at a
		# rate, so it revs to its stall speed on a hill instead of being dragged to idle.
		var k := clampf(spec.converter_coupling_per_s * engaged * delta, 0.0, 1.0)
		rpm = maxf(lerpf(free_rpm, absf(locked_rpm), k), spec.idle_rpm)
		# The converter absorbs torque at stall: the engine cannot run away past its stall
		# speed over the wheel speed, which is what keeps a 16 t truck from bouncing off the
		# rev limiter at launch.
		rpm = minf(rpm, absf(locked_rpm) + spec.converter_stall_rpm)
	# Stall only matters with a real clutch.
	if mode == Mode.H_PATTERN and running and engaged > 0.99 and absf(locked_rpm) < spec.stall_rpm and throttle < 0.5:
		running = false
		stalled = true
	if not running:
		rpm = 0.0
		return 0.0
	# Engine braking opposes the wheels' motion and fades out at a standstill; a fixed
	# negative torque would push a stopped car backward through the gearbox.
	var motion := clampf(locked_rpm / spec.idle_rpm, -1.0, 1.0)
	var brake_torque := 0.0 if throttle > 0.01 else spec.engine_brake_nm * motion
	var crank_torque := spec.torque_at(rpm) * throttle - brake_torque
	if rpm >= spec.redline_rpm:
		crank_torque = minf(crank_torque, 0.0)
	if mode != Mode.H_PATTERN and throttle <= 0.01 and absf(locked_rpm) < spec.idle_rpm:
		# Torque converter creep at idle, as a real automatic does with your foot off the gas.
		crank_torque += spec.torque_at(spec.idle_rpm) * spec.converter_creep * (1.0 - absf(motion))
	# A converter multiplies torque at stall rather than slipping it away; only a real clutch
	# scales output by its engagement. Nothing goes through while a shift is in progress.
	if _shift_timer > 0.0:
		return 0.0
	var output_scale := engaged if mode == Mode.H_PATTERN else 1.0
	return crank_torque * ratio * spec.drivetrain_efficiency * output_scale


func restart() -> void:
	running = true
	stalled = false
	rpm = spec.idle_rpm


func _engagement(clutch_pedal: float, locked_rpm: float) -> float:
	match mode:
		Mode.AUTOMATIC:
			# Torque converter: soft at a standstill, locked once the wheels spin up.
			return clampf(absf(locked_rpm) / spec.idle_rpm, 0.25, 1.0)
		Mode.H_PATTERN_AUTO_CLUTCH:
			return clampf(absf(locked_rpm) / spec.idle_rpm, 0.15, 1.0)
		_:
			var t := spec.clutch_engage_threshold
			return 1.0 - clampf((clutch_pedal - t) / maxf(spec.clutch_slip_band, 0.01), 0.0, 1.0)


func _select_gear(delta: float, requested: int, wheel_rpm: float) -> void:
	# A 7-position shifter on a 6-speed car: positions past the top ratio act as top gear.
	requested = mini(requested, spec.gear_ratios.size())
	if mode != Mode.AUTOMATIC:
		if requested != gear:
			gear = requested
			_shift_timer = spec.shift_time_s * 0.5
		return
	# Automatic: the shifter only means reverse or drive (neutral counts as drive, so an
	# H-pattern lever at rest never strands the car); we pick the forward gear.
	var first := clampi(spec.auto_start_gear, 1, spec.gear_ratios.size())
	if requested < 0:
		if gear >= 0:
			_shift_timer = spec.shift_time_s
		gear = -1
		return
	if gear <= 0:
		gear = first
		_shift_timer = spec.shift_time_s
		return
	if _shift_timer > 0.0:
		return
	var ratio := spec.ratio_for(gear) * spec.final_drive
	var engine_from_wheels := absf(wheel_rpm) * ratio
	if engine_from_wheels > spec.shift_up_rpm and gear < spec.gear_ratios.size():
		gear += 1
		_shift_timer = spec.shift_time_s
	elif engine_from_wheels < spec.shift_down_rpm and gear > first:
		gear -= 1
		_shift_timer = spec.shift_time_s
