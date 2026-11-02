class_name PauseMenu
extends CanvasLayer
## In-drive menu on Esc: the world freezes behind a dark panel listing what you can do
## without leaving the drive. Built in code so it needs no scene.

var _panel: PanelContainer
var _text: Label


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_panel = PanelContainer.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.12, 0.95)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(28)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	_text = Label.new()
	_text.add_theme_font_size_override("font_size", 24)
	_panel.add_child(_text)


func show_menu(summary: String) -> void:
	_text.text = "PAUSED\n\n" \
		+ "  Esc  Keep driving\n" \
		+ "  N    New destination\n" \
		+ "  V    Change vehicle (stay here)\n" \
		+ "  C    Switch camera\n" \
		+ "  R    Put me back on the road\n" \
		+ "  M    Main menu\n" \
		+ "  Q    Quit\n" \
		+ ("\n" + summary if summary != "" else "")
	visible = true
	get_tree().paused = true


func hide_menu() -> void:
	visible = false
	get_tree().paused = false
