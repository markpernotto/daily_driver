class_name MiniMap
extends SubViewportContainer
## Heading-up bird's-eye map in a screen corner: a second orthographic camera over the car,
## sharing the drive scene's world. The car is the fixed arrow drawn over the middle of the
## map (yellow with a black edge, so it reads on any road colour and for any colour vision).
## Route and destination markers live on render layer MARKER_LAYER, which the driving
## cameras cull.

const MARKER_LAYER := 2

## The vehicle to follow. Set before adding to the tree.
var target: Node3D
@export var size_px: int = 240
@export var view_size_m: float = 320.0
@export var camera_height_m: float = 400.0
@export var margin_px: int = 16
## Font size of the map credit in the corner, on a 240 px map (scales with size_px).
@export var credit_px: int = 11
## The car arrow's height on screen, in map pixels.
@export var marker_px: float = 26.0

var _cam: Camera3D
var _marker: Node2D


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
	# The arrow: drawn on top of the map (children draw after the container's texture).
	_marker = Node2D.new()
	var edge := Polygon2D.new()
	edge.polygon = _arrow(marker_px + 8.0)
	edge.color = Color.BLACK
	_marker.add_child(edge)
	var fill := Polygon2D.new()
	fill.polygon = _arrow(marker_px)
	fill.color = Color(1.0, 0.9, 0.15)
	_marker.add_child(fill)
	add_child(_marker)
	_marker.position = Vector2(size_px, size_px) * 0.5
	# The map's credit in its corner, as OpenStreetMap asks of any map shown.
	var credit := Label.new()
	credit.text = "© OpenStreetMap"
	credit.add_theme_font_size_override("font_size", roundi(credit_px * size_px / 240.0))
	credit.add_theme_color_override("font_color", Color(0.1, 0.1, 0.1))
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(1, 1, 1, 0.7)
	bg.set_content_margin_all(2)
	credit.add_theme_stylebox_override("normal", bg)
	add_child(credit)
	credit.position = Vector2(size_px - credit.get_minimum_size().x, size_px - credit.get_minimum_size().y)


## Hide the marker layer from a driving camera.
static func exclude_from(camera: Camera3D) -> void:
	camera.set_cull_mask_value(MARKER_LAYER, false)


func _process(_delta: float) -> void:
	var t_cost := Time.get_ticks_usec()
	_process_body(_delta)
	FrameCost.add("minimap", t_cost)


func _process_body(_delta: float) -> void:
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
	_marker.position = size * 0.5


## Notched arrow pointing up the screen, `h` pixels tall, centred on the origin.
static func _arrow(h: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(0.0, -h * 0.5), Vector2(h * 0.4, h * 0.5), Vector2(0.0, h * 0.25), Vector2(-h * 0.4, h * 0.5)])
