class_name RelayClient
extends Node
## Receives wheel/pedal/shifter state from the Mac relay. See docs/relay-protocol.md.
## Keeps only the newest STATE (by seq, wrap-safe), emits `disconnected` after `deadman_ms`
## without one. Devices are identified by vendor/product/guid from INFO, never by index.

signal relay_found(ip: String, port: int)
signal info_updated(devices: Array[RelayDeviceInfo])
signal state_updated(devices: Array[RelayDeviceState])
signal disconnected

const MAGIC_BEACON := "BDRB"
const MAGIC_HELLO := "BDRH"
const MAGIC_STATE := "BDRS"
const MAGIC_INFO := "BDRI"
const VERSION := 1
const STATE_HEADER_SIZE := 18

## Ports must match relay/config.toml.
@export var beacon_port: int = 47800
@export var peer_port: int = 47802
@export var deadman_ms: int = 250
@export var hello_interval_s: float = 1.0

var relay_ip: String = ""
var relay_port: int = 0
var connected: bool = false
var last_seq: int = -1
var last_state_msec: int = 0
var packets_received: int = 0
var packets_dropped: int = 0
var devices_info: Array[RelayDeviceInfo] = []
var devices_state: Array[RelayDeviceState] = []

var _beacon_socket := PacketPeerUDP.new()
var _peer_socket := PacketPeerUDP.new()
var _hello_timer: float = 0.0


class RelayDeviceInfo:
	extends RefCounted
	var index: int
	var vendor: int
	var product: int
	var guid: PackedByteArray
	var n_axes: int
	var n_buttons: int
	var n_hats: int
	var name: String

	func id_string() -> String:
		return "%04x:%04x" % [vendor, product]


class RelayDeviceState:
	extends RefCounted
	var index: int
	var axes: PackedFloat32Array
	var buttons: Array[bool]
	var hats: PackedByteArray

	func is_pressed(button: int) -> bool:
		return button >= 0 and button < buttons.size() and buttons[button]


func _ready() -> void:
	var err := _beacon_socket.bind(beacon_port, "0.0.0.0")
	if err != OK:
		push_warning("RelayClient: cannot bind beacon port %d (%s)" % [beacon_port, error_string(err)])
	err = _peer_socket.bind(peer_port, "0.0.0.0")
	if err != OK:
		push_warning("RelayClient: cannot bind peer port %d (%s)" % [peer_port, error_string(err)])


func _process(delta: float) -> void:
	_poll_beacons()
	_poll_peer()
	if relay_port > 0:
		_hello_timer -= delta
		if _hello_timer <= 0.0:
			_hello_timer = hello_interval_s
			_send_hello()
	if connected and Time.get_ticks_msec() - last_state_msec > deadman_ms:
		connected = false
		disconnected.emit()


func status_text() -> String:
	if relay_port == 0:
		return "relay: searching for beacon on udp/%d" % beacon_port
	if not connected:
		return "relay: %s found, no state (wheel disconnected)" % relay_ip
	var age := Time.get_ticks_msec() - last_state_msec
	return "relay: %s seq %d age %d ms rx %d dropped %d" % [
		relay_ip, last_seq, age, packets_received, packets_dropped]


func _poll_beacons() -> void:
	while _beacon_socket.get_available_packet_count() > 0:
		var p := _beacon_socket.get_packet()
		if not _has_magic(p, MAGIC_BEACON) or p.size() < 8:
			continue
		var port := p.decode_u16(5)
		var ip := _beacon_socket.get_packet_ip()
		if ip != relay_ip or port != relay_port:
			relay_ip = ip
			relay_port = port
			_hello_timer = 0.0
			print("RelayClient: relay at %s:%d" % [ip, port])
			relay_found.emit(ip, port)


func _poll_peer() -> void:
	while _peer_socket.get_available_packet_count() > 0:
		var p := _peer_socket.get_packet()
		if _has_magic(p, MAGIC_STATE):
			_parse_state(p)
		elif _has_magic(p, MAGIC_INFO):
			_parse_info(p)


func _send_hello() -> void:
	_peer_socket.set_dest_address(relay_ip, relay_port)
	var pkt := MAGIC_HELLO.to_ascii_buffer()
	pkt.append(VERSION)
	_peer_socket.put_packet(pkt)


func _has_magic(p: PackedByteArray, magic: String) -> bool:
	return p.size() >= 5 and p.slice(0, 4).get_string_from_ascii() == magic and p[4] == VERSION


static func _is_newer(seq: int, than: int) -> bool:
	var diff := (seq - than) & 0xFFFFFFFF
	return diff != 0 and diff < 0x80000000


func _parse_state(p: PackedByteArray) -> void:
	if p.size() < STATE_HEADER_SIZE:
		return
	var count := p.decode_u8(5)
	var seq := p.decode_u32(6)
	# Out-of-order packets are dropped, but only while the stream is live: a relay that was
	# restarted starts its count over, and its first packets would otherwise be refused
	# until it caught up with the old count (half an hour at 250 Hz).
	if connected and last_seq >= 0 and not _is_newer(seq, last_seq):
		packets_dropped += 1
		return
	var off := STATE_HEADER_SIZE
	var states: Array[RelayDeviceState] = []
	for _i in count:
		if off + 4 > p.size():
			return
		var d := RelayDeviceState.new()
		d.index = p.decode_u8(off)
		var n_axes := p.decode_u8(off + 1)
		var n_buttons := p.decode_u8(off + 2)
		var n_hats := p.decode_u8(off + 3)
		off += 4
		var n_button_bytes := (n_buttons + 7) >> 3
		if off + 4 * n_axes + n_button_bytes + n_hats > p.size():
			return
		d.axes.resize(n_axes)
		for a in n_axes:
			d.axes[a] = p.decode_float(off)
			off += 4
		d.buttons.resize(n_buttons)
		for b in n_buttons:
			d.buttons[b] = ((p[off + (b >> 3)] >> (b & 7)) & 1) == 1
		off += n_button_bytes
		d.hats = p.slice(off, off + n_hats)
		off += n_hats
		states.append(d)
	last_seq = seq
	last_state_msec = Time.get_ticks_msec()
	packets_received += 1
	devices_state = states
	connected = true
	state_updated.emit(states)


func _parse_info(p: PackedByteArray) -> void:
	if p.size() < 6:
		return
	var count := p.decode_u8(5)
	var off := 6
	var infos: Array[RelayDeviceInfo] = []
	for _i in count:
		if off + 25 > p.size():
			return
		var d := RelayDeviceInfo.new()
		d.index = p.decode_u8(off)
		d.vendor = p.decode_u16(off + 1)
		d.product = p.decode_u16(off + 3)
		off += 5
		d.guid = p.slice(off, off + 16)
		off += 16
		d.n_axes = p.decode_u8(off)
		d.n_buttons = p.decode_u8(off + 1)
		d.n_hats = p.decode_u8(off + 2)
		var name_len := p.decode_u8(off + 3)
		off += 4
		if off + name_len > p.size():
			return
		d.name = p.slice(off, off + name_len).get_string_from_utf8()
		off += name_len
		infos.append(d)
	devices_info = infos
	info_updated.emit(infos)
