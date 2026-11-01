class_name RelaySource
extends InputSource
## Devices streamed from the Mac relay through a RelayClient sibling or child.

@export var client_path: NodePath

var _client: RelayClient
var _index_by_key: Dictionary = {}  # key → device index


func _ready() -> void:
	_client = get_node_or_null(client_path) as RelayClient
	if _client == null:
		_client = RelayClient.new()
		add_child(_client)
	_client.info_updated.connect(_on_info)


func _on_info(infos: Array[RelayClient.RelayDeviceInfo]) -> void:
	_index_by_key.clear()
	for i in infos:
		_index_by_key[InputProfile.device_key(i.vendor, i.product)] = i.index


func client() -> RelayClient:
	return _client


func is_live() -> bool:
	return _client.connected


func has_device(key: String) -> bool:
	return _index_by_key.has(key)


func device_keys() -> Array[String]:
	var out: Array[String] = []
	for k: String in _index_by_key.keys():
		out.append(k)
	return out


func _info(key: String) -> RelayClient.RelayDeviceInfo:
	var idx: int = _index_by_key.get(key, -1)
	for i in _client.devices_info:
		if i.index == idx:
			return i
	return null


func _state(key: String) -> RelayClient.RelayDeviceState:
	var idx: int = _index_by_key.get(key, -1)
	for s in _client.devices_state:
		if s.index == idx:
			return s
	return null


func device_name(key: String) -> String:
	var i := _info(key)
	return i.name if i else ""


func axis_count(key: String) -> int:
	var i := _info(key)
	return i.n_axes if i else 0


func button_count(key: String) -> int:
	var i := _info(key)
	return i.n_buttons if i else 0


func hat_count(key: String) -> int:
	var i := _info(key)
	return i.n_hats if i else 0


func get_axis(key: String, index: int) -> float:
	var s := _state(key)
	return s.axes[index] if s and index >= 0 and index < s.axes.size() else 0.0


func is_button_pressed(key: String, index: int) -> bool:
	var s := _state(key)
	return s.is_pressed(index) if s else false


func get_hat(key: String, index: int) -> int:
	var s := _state(key)
	return s.hats[index] if s and index >= 0 and index < s.hats.size() else 0
