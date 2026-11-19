class_name FrameCost
## Per-system main-thread time, summed between reads. Systems wrap their per-frame work:
##   var t := Time.get_ticks_usec()  ...  FrameCost.add("signals", t)
## Benches and telemetry read `take()` (milliseconds per system since the last take) and
## `worst` (the longest single call per system since the last take).

static var _sum: Dictionary = {}
static var worst: Dictionary = {}


static func add(system: String, since_usec: int) -> void:
	var ms := (Time.get_ticks_usec() - since_usec) / 1000.0
	_sum[system] = float(_sum.get(system, 0.0)) + ms
	if ms > float(worst.get(system, 0.0)):
		worst[system] = ms


## Milliseconds per system since the last call; resets the sums and worsts.
static func take() -> Dictionary:
	var out := _sum
	_sum = {}
	worst = {}
	return out
