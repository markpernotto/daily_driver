class_name TrafficCar
extends AnimatableBody3D
## One computer-driven car: a kinematic box that follows the road graph in its lane,
## obeys the controls it meets, keeps a gap to whatever is ahead, and carries a
## personality drawn at spawn. Plain scripted logic in TrafficManager, nothing learned,
## nothing online: the game never touches the network.

var id: int = 0
var erratic: bool = false
var speed_factor: float = 1.0
var gap_s: float = 1.6
var rolling_stops: bool = false
var runs_fresh_red: bool = false
var signals_turns: bool = true
var wobble: float = 0.0
var brake_check_t: float = INF

## Path of node ids ahead, including the current segment's start and end.
var path: PackedInt64Array = PackedInt64Array()
var path_pts: PackedVector3Array = PackedVector3Array()  # lane-offset points per path node
var seg: int = 0            # index into path of the segment start
var s: float = 0.0          # distance along the current segment
var speed: float = 0.0
var v_target: float = 0.0   # speed the last think settled on; _move steers toward it
var edge_index: int = -1    # edge of the current segment
var edge_dir: int = 1
var heading: Vector3 = Vector3.FORWARD
var stopped_at: int = -1    # stop-sign node currently being served
var stop_timer: float = 0.0
var served: Dictionary = {}  # node id → true once a stop/yield there is done
var over_mps: float = 0.0    # habit: this much over the limit (TrafficConfig *_over_mph)
var gave_way: Dictionary = {}  # node id → true once a give-way wait there timed out
var give_way_node: int = -1  # node it is currently giving way at, and for how long
var give_way_s: float = 0.0
var claimed_node: int = -1
var turn_dir: int = 0        # -1 left, 1 right, 0 none (for blinkers)
var age: float = 0.0
var stuck_s: float = 0.0
var waiting_red: bool = false
## What last lowered the target speed this tick ("limit" when nothing did).
var why: String = "limit"
var length_m: float = 4.5
var _body: MeshInstance3D
var _blink_l: MeshInstance3D
var _blink_r: MeshInstance3D
var _blink_phase := 0.0


func build(color: Color, length: float, width: float, height: float) -> void:
	length_m = length
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	_body = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(width, height * 0.55, length)
	_body.mesh = box
	_body.material_override = mat
	_body.position = Vector3(0, 0.3 + height * 0.275, 0)
	add_child(_body)
	var cabin := MeshInstance3D.new()
	var cb := BoxMesh.new()
	cb.size = Vector3(width * 0.88, height * 0.45, length * 0.5)
	cabin.mesh = cb
	cabin.material_override = mat
	cabin.position = Vector3(0, 0.3 + height * 0.55 + height * 0.225, length * 0.05)
	add_child(cabin)
	var wheel_mat := StandardMaterial3D.new()
	wheel_mat.albedo_color = Color(0.1, 0.1, 0.1)
	for x in [-1.0, 1.0]:
		for z in [-0.32, 0.32]:
			var w := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.32
			cm.bottom_radius = 0.32
			cm.height = 0.22
			w.mesh = cm
			w.material_override = wheel_mat
			w.rotation_degrees = Vector3(0, 0, 90)
			w.position = Vector3(x * width * 0.45, 0.32, z * length)
			add_child(w)
	var blink := StandardMaterial3D.new()
	blink.albedo_color = Color(1.0, 0.6, 0.1)
	blink.emission_enabled = true
	blink.emission = Color(1.0, 0.6, 0.1)
	blink.emission_energy_multiplier = 2.0
	for side in [-1.0, 1.0]:
		var b := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.18, 0.12, 0.08)
		b.mesh = bm
		b.material_override = blink
		b.position = Vector3(side * width * 0.45, 0.3 + height * 0.45, length * 0.5)
		b.visible = false
		add_child(b)
		if side < 0:
			_blink_l = b
		else:
			_blink_r = b
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(width, height, length)
	shape.shape = bs
	shape.position = Vector3(0, 0.3 + height * 0.5, 0)
	add_child(shape)
	sync_to_physics = false


func set_blinkers(delta: float) -> void:
	if turn_dir == 0 or not signals_turns:
		_blink_l.visible = false
		_blink_r.visible = false
		return
	_blink_phase += delta
	var on := fmod(_blink_phase, 0.8) < 0.4
	_blink_l.visible = on and turn_dir < 0
	_blink_r.visible = on and turn_dir > 0


## Segment start/end points and length for the current segment.
func seg_a() -> Vector3:
	return path_pts[seg]


func seg_b() -> Vector3:
	return path_pts[seg + 1]


func seg_len() -> float:
	return maxf(seg_a().distance_to(seg_b()), 0.01)


func position_on_path() -> Vector3:
	return seg_a().lerp(seg_b(), clampf(s / seg_len(), 0.0, 1.0))
