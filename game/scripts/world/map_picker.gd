class_name MapPicker
extends CanvasLayer
## Full-screen city map for choosing a place: the whole road network drawn once from
## tiles.json, then panned and zoomed. Mouse: drag to pan, wheel to zoom, click to choose.
## Keys: arrows pan, + / - zoom, Enter chooses the crosshair, Esc cancels. Type a street
## name in the box to jump there. Emits `picked(position, name)` or `cancelled`.

signal picked(position: Vector3, name: String)
signal cancelled

const MAP_PX := 4096
## Road classes drawn, with line width in map pixels at full zoom.
const WIDTHS := {
	"motorway": 5.0, "trunk": 5.0, "primary": 4.0, "secondary": 3.0, "tertiary": 2.5,
	"residential": 1.5, "unclassified": 1.5, "service": 0.7, "motorway_link": 2.0,
	"trunk_link": 2.0, "primary_link": 2.0, "secondary_link": 2.0, "tertiary_link": 2.0,
}
const LABEL_CLASSES := ["trunk", "primary", "secondary", "tertiary"]

static var _cache: Dictionary = {}  # city → {texture, min_x, min_z, scale}

var world: TileWorld
var title: String = "CHOOSE A PLACE"
var car_position: Vector3 = Vector3.INF
var destination: Vector3 = Vector3.INF

var _tex: TextureRect
var _vp: SubViewport
var _bounds: Dictionary = {}  # min_x, min_z, scale (px per m)
var _zoom := 1.0
var _pan := Vector2.ZERO  # map px offset of the view center
var _dragging := false
var _label: Label
var _hint: Label
var _entry: LineEdit
var _overlay: Control
var _places: Places
var _hover_name := ""
var _hover_timer := 0.0


func open(tile_world: TileWorld, heading: String) -> void:
	world = tile_world
	title = heading
	_places = Places.new(world)
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_ensure_map()
	# Start centred on the car, else the city's default spawn.
	var center := car_position if car_position != Vector3.INF else world.spawn_transform(world.default_spawn()).origin
	_zoom = 4.0
	_pan = _world_to_map(center)
	_layout()


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.09, 0.1)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_tex = TextureRect.new()
	_tex.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(_tex)
	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)
	_label = Label.new()
	_label.position = Vector2(20, 14)
	_label.add_theme_font_size_override("font_size", 28)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	add_child(_label)
	_entry = LineEdit.new()
	_entry.placeholder_text = "type a street to jump there"
	_entry.position = Vector2(20, 56)
	_entry.custom_minimum_size = Vector2(420, 0)
	_entry.text_submitted.connect(_jump_to)
	add_child(_entry)
	_hint = Label.new()
	_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hint.offset_left = 20
	_hint.offset_bottom = -14
	_hint.add_theme_font_size_override("font_size", 18)
	_hint.add_theme_color_override("font_outline_color", Color.BLACK)
	_hint.add_theme_constant_override("outline_size", 5)
	_hint.text = "Drag to pan, scroll to zoom, click a road to choose.   Arrows pan, + / - zoom, Enter chooses the crosshair, Esc cancels."
	add_child(_hint)


## Draw the road network once per city into a texture.
func _ensure_map() -> void:
	if _cache.has(world.city):
		var c: Dictionary = _cache[world.city]
		_bounds = c
		_tex.texture = c["texture"]
		return
	var edges: Array = world.meta.get("graph", {}).get("edges", [])
	# Extent from the road nodes, trimming the 1% outliers: highways leaving the city keep
	# their far nodes and would shrink the town to a dot.
	var xs := PackedFloat32Array()
	var zs := PackedFloat32Array()
	for e: Dictionary in edges:
		for p in e["points"]:
			xs.append(p[0])
			zs.append(p[2])
	xs.sort()
	zs.sort()
	var lo := int(xs.size() * 0.01)
	var hi := int(xs.size() * 0.99) - 1
	var min_x := float(xs[lo]) - 500.0
	var max_x := float(xs[hi]) + 500.0
	var min_z := float(zs[lo]) - 500.0
	var max_z := float(zs[hi]) + 500.0
	var span := maxf(max_x - min_x, max_z - min_z)
	var scale := MAP_PX / span
	_bounds = {"min_x": min_x, "min_z": min_z, "scale": scale}
	_vp = SubViewport.new()
	_vp.size = Vector2i(MAP_PX, MAP_PX)
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_vp.transparent_bg = false
	add_child(_vp)
	var canvas := Node2D.new()
	canvas.draw.connect(func() -> void: _draw_roads(canvas, edges))
	_vp.add_child(canvas)
	canvas.queue_redraw()
	_tex.texture = _vp.get_texture()
	_bounds["texture"] = _tex.texture
	_cache[world.city] = _bounds


func _draw_roads(canvas: Node2D, edges: Array) -> void:
	canvas.draw_rect(Rect2(0, 0, MAP_PX, MAP_PX), Color(0.16, 0.2, 0.14))
	var font := ThemeDB.fallback_font
	for e: Dictionary in edges:
		var cls := str(e.get("highway", "residential"))
		var width: float = WIDTHS.get(cls, 1.5)
		var pts: Array = e["points"]
		if pts.size() < 2:
			continue
		var poly := PackedVector2Array()
		for p in pts:
			poly.append(_world_to_map(Vector3(p[0], 0.0, p[2])))
		var col := Color(0.85, 0.85, 0.82) if cls in ["service", "residential", "unclassified"] else Color(1.0, 0.9, 0.6)
		canvas.draw_polyline(poly, col, width, true)
	# Names on the bigger roads, once per name, at the longest edge's midpoint.
	var best_len: Dictionary = {}
	var best_mid: Dictionary = {}
	for e: Dictionary in edges:
		var name := str(e.get("name", ""))
		if name == "" or str(e.get("highway", "")) not in LABEL_CLASSES:
			continue
		var pts: Array = e["points"]
		if pts.size() < 2:
			continue
		var a := Vector3(pts[0][0], 0, pts[0][2])
		var b := Vector3(pts[pts.size() - 1][0], 0, pts[pts.size() - 1][2])
		var l := a.distance_to(b)
		if l > float(best_len.get(name, 0.0)):
			best_len[name] = l
			best_mid[name] = _world_to_map((a + b) * 0.5)
	for name in best_mid:
		canvas.draw_string(font, best_mid[name] + Vector2(3, -3), name, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(0.95, 0.95, 1.0))


func _world_to_map(p: Vector3) -> Vector2:
	return Vector2((p.x - _bounds["min_x"]) * _bounds["scale"], (p.z - _bounds["min_z"]) * _bounds["scale"])


func _map_to_world(m: Vector2) -> Vector3:
	return Vector3(m.x / _bounds["scale"] + _bounds["min_x"], 0.0, m.y / _bounds["scale"] + _bounds["min_z"])


func _screen_center() -> Vector2:
	return _overlay.size * 0.5


## Map px → screen px for the current pan/zoom.
func _map_to_screen(m: Vector2) -> Vector2:
	return (m - _pan) * _zoom + _screen_center()


func _screen_to_map(s: Vector2) -> Vector2:
	return (s - _screen_center()) / _zoom + _pan


func _layout() -> void:
	_tex.scale = Vector2.ONE * _zoom
	_tex.position = _map_to_screen(Vector2.ZERO)
	_overlay.queue_redraw()
	_label.text = "%s   %s" % [title, _hover_name]


func _draw_overlay() -> void:
	var c := _screen_center()
	_overlay.draw_line(c - Vector2(18, 0), c + Vector2(18, 0), Color.WHITE, 2.0)
	_overlay.draw_line(c - Vector2(0, 18), c + Vector2(0, 18), Color.WHITE, 2.0)
	if car_position != Vector3.INF:
		_overlay.draw_circle(_map_to_screen(_world_to_map(car_position)), 7.0, Color(1.0, 0.3, 0.2))
	if destination != Vector3.INF:
		_overlay.draw_circle(_map_to_screen(_world_to_map(destination)), 7.0, Color(0.2, 1.0, 0.4))


func _process(delta: float) -> void:
	var pan_px := 400.0 * delta / _zoom
	if Input.is_key_pressed(KEY_LEFT):
		_pan.x -= pan_px
	if Input.is_key_pressed(KEY_RIGHT):
		_pan.x += pan_px
	if Input.is_key_pressed(KEY_UP):
		_pan.y -= pan_px
	if Input.is_key_pressed(KEY_DOWN):
		_pan.y += pan_px
	_hover_timer -= delta
	if _hover_timer <= 0.0:
		_hover_timer = 0.15
		var under := _screen_to_map(_overlay.get_local_mouse_position() if _mouse_inside() else _screen_center())
		var hit := world.nearest_edge(_map_to_world(under))
		_hover_name = "" if hit.is_empty() else str(hit["edge"].get("name", "")) 
	_layout()


func _mouse_inside() -> bool:
	var m := _overlay.get_local_mouse_position()
	return m.x >= 0 and m.y >= 0 and m.x <= _overlay.size.x and m.y <= _overlay.size.y


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, 1.25)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, 0.8)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging = true
				_drag_moved = 0.0
			else:
				_dragging = false
				if _drag_moved < 6.0 and not _entry.has_focus():
					_choose(_screen_to_map(mb.position))
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_pan -= mm.relative / _zoom
		_drag_moved += mm.relative.length()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.is_pressed():
		var key := (event as InputEventKey).keycode
		if _entry.has_focus() and key != KEY_ESCAPE:
			return
		match key:
			KEY_ESCAPE:
				if _entry.has_focus():
					_entry.release_focus()
				else:
					cancelled.emit()
					queue_free()
			KEY_ENTER, KEY_KP_ENTER:
				_choose(_pan)
			KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
				_zoom_at(_screen_center(), 1.25)
			KEY_MINUS, KEY_KP_SUBTRACT:
				_zoom_at(_screen_center(), 0.8)
			KEY_SLASH, KEY_T:
				_entry.grab_focus()
		get_viewport().set_input_as_handled()

var _drag_moved := 0.0


func _zoom_at(screen: Vector2, factor: float) -> void:
	var before := _screen_to_map(screen)
	_zoom = clampf(_zoom * factor, 0.25, 24.0)
	var after := _screen_to_map(screen)
	_pan += before - after


func _jump_to(text: String) -> void:
	var place := _places.resolve(text)
	if place.is_empty():
		_label.text = "%s   no street matching '%s'" % [title, text]
		return
	_pan = _world_to_map(place["position"])
	_zoom = maxf(_zoom, 6.0)
	_entry.release_focus()


func _choose(map_pt: Vector2) -> void:
	var hit := world.nearest_edge(_map_to_world(map_pt))
	if hit.is_empty():
		return
	var name := str(hit["edge"].get("name", ""))
	picked.emit(hit["point"], name if name != "" else "the road")
	queue_free()
