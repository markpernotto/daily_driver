class_name MiniMap
extends SubViewportContainer
## Heading-up bird's-eye map in a screen corner: a second orthographic camera over the car,
## sharing the drive scene's world. The car marker lives on render layer MARKER_LAYER, which
## the driving cameras cull.

const MARKER_LAYER := 2

## The vehicle to follow. Set before adding to the tree.
var target: Node3D
@export var size_px: int = 240
@export var view_size_m: float = 320.0
@export var camera_height_m: float = 400.0
@export var margin_px: int = 16
@export var marker_length_m: float = 14.0

var _cam: Camera3D
var _marker: MeshInstance3D


func _ready() -> void:
	stretch = true
	custom_minimum_size = Vector2(size_px, size_px)
	set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	offset_left = margin_px
	offset_bottom = -margin_px
	offset_top = -margin_px - size_px
	offset_right = margin_px + size_px
	var vp := SubViewport.new()
	vp.size = Vector2i(size_px, size_px)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_DISABLED
	add_child(vp)
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = view_size_m
	_cam.far = camera_height_m * 2.0
	_cam.set_cull_mask_value(MARKER_LAYER, true)
	vp.add_child(_cam)
	_marker = MeshInstance3D.new()
	_marker.mesh = _arrow_mesh(marker_length_m)
	_marker.layers = 1 << (MARKER_LAYER - 1)
	add_child(_marker)
	_marker.top_level = true


## Hide the marker layer from a driving camera.
static func exclude_from(camera: Camera3D) -> void:
	camera.set_cull_mask_value(MARKER_LAYER, false)


func _process(_delta: float) -> void:
	if target == null:
		return
	var forward := -target.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var p := target.global_position
	# Look straight down with the car's heading as screen-up.
	_cam.global_transform = Transform3D(Basis.looking_at(Vector3.DOWN, forward), p + Vector3.UP * camera_height_m)
	_marker.global_transform = Transform3D(Basis.looking_at(forward, Vector3.UP), p + Vector3.UP * 3.0)


## Flat triangle in the XZ plane, tip toward -Z, seen from above.
static func _arrow_mesh(length_m: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	st.add_vertex(Vector3(0.0, 0.0, -length_m * 0.5))
	st.add_vertex(Vector3(length_m * 0.3, 0.0, length_m * 0.5))
	st.add_vertex(Vector3(-length_m * 0.3, 0.0, length_m * 0.5))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.25, 0.2)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(mat)
	return st.commit()
