extends Control

## Pause. The match really stops (the tree is paused); this menu, the options
## overlay and UIManager keep processing.

const UTStyle := preload("res://scripts/ui/ut_style.gd")

var _first: Button = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.7)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := UTStyle.panel(UTStyle.WHITE, 4, 24)
	box.custom_minimum_size = Vector2(420, 0)
	center.add_child(box)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	box.add_child(col)
	col.add_child(UTStyle.label("* PAUSED", UTStyle.TEXT_HEADING, UTStyle.WHITE))
	col.add_child(UTStyle.label("* The fight goes on without you." if Net.is_online() else "* The fight can wait.",
		UTStyle.TEXT_BODY, UTStyle.DIM))
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 10)
	col.add_child(gap)
	for entry in [["RESUME", _on_resume], ["OPTIONS", _on_settings], ["END SESSION" if Net.is_host() else ("LEAVE" if Net.is_client() else "MAIN MENU"), _on_main_menu], ["QUIT GAME", _on_quit]]:
		var b := Button.new()
		b.custom_minimum_size = Vector2(0, 42)
		UTStyle.soul_button(b, entry[0], UTStyle.TEXT_MENU)
		b.pressed.connect(entry[1])
		col.add_child(b)
		if _first == null:
			_first = b
	InputManager.set_mouse_capture(false)
	_first.grab_focus()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel"):
		# Escape again closes the options first, then the pause.
		if UIManager.has_overlay_with(&"opened_from_pause", true):
			return
		get_viewport().set_input_as_handled()
		_on_resume()

func _on_resume() -> void:
	UIManager.hide_pause_menu()
	queue_free()

func _on_settings() -> void:
	UIManager.show_options(true)

func _on_main_menu() -> void:
	queue_free()
	GameManager.return_to_main_menu()

func _on_quit() -> void:
	get_tree().quit()
