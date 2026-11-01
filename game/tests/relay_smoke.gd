extends SceneTree
## Headless check that RelayClient decodes what the Python relay sends.
## Run with `uv run relay --fake` already running:
##   godot --headless --path game -s tests/relay_smoke.gd

const TIMEOUT_MS := 8000

var _client: RelayClient
var _started: int


func _initialize() -> void:
	_client = RelayClient.new()
	root.add_child(_client)
	_started = Time.get_ticks_msec()


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() - _started > TIMEOUT_MS:
		printerr("FAIL: no relay state + info within %d ms (%s)" % [TIMEOUT_MS, _client.status_text()])
		quit(1)
		return true
	if not _client.connected or _client.devices_info.is_empty():
		return false
	var ok := true
	print(_client.status_text())
	for info in _client.devices_info:
		print("info  [%d] %s %s axes %d buttons %d hats %d" % [
			info.index, info.name, info.id_string(), info.n_axes, info.n_buttons, info.n_hats])
	for st in _client.devices_state:
		var info: RelayClient.RelayDeviceInfo = _client.devices_info[st.index]
		print("state [%d] axes %s buttons %d hats %s" % [st.index, st.axes, st.buttons.count(true), st.hats])
		if st.axes.size() != info.n_axes or st.buttons.size() != info.n_buttons or st.hats.size() != info.n_hats:
			printerr("FAIL: state shape differs from info for device %d" % st.index)
			ok = false
		for a in st.axes:
			if a < -1.0 or a > 1.0:
				printerr("FAIL: axis out of range %f" % a)
				ok = false
	if _client.devices_info.size() != 2 or _client.devices_info[0].vendor != 0x044F:
		printerr("FAIL: expected the two fake Thrustmaster devices")
		ok = false
	print("PASS" if ok else "FAIL")
	quit(0 if ok else 1)
	return true
