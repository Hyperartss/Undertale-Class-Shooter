extends Control

## OPTIONS. Opened from the title screen (as a menu) or over the pause menu
## (as an overlay). Changes apply live and are saved on the way out.

const UTStyle := preload("res://scripts/ui/ut_style.gd")

var opened_from_pause: bool = false
var _first: Control = null
var _name_edit: LineEdit = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	if _first != null:
		_first.grab_focus()

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.92 if opened_from_pause else 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := UTStyle.panel(UTStyle.WHITE, 4, 22)
	box.custom_minimum_size = Vector2(720, 0)
	center.add_child(box)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	box.add_child(col)
	col.add_child(UTStyle.label("* OPTIONS", UTStyle.TEXT_HEADING, UTStyle.WHITE))

	_name_row(col)
	_slider_row(col, "MOUSE SPEED", 0.0005, 0.008, 0.0001, Settings.mouse_sensitivity,
			func(v): Settings.mouse_sensitivity = v, func(v): return "%d" % int(round(v * 10000.0)))
	_slider_row(col, "FIELD OF VIEW", 60, 120, 1, Settings.fov,
			func(v): Settings.fov = v, func(v): return "%d" % int(v))
	_slider_row(col, "MASTER VOLUME", 0, 1, 0.05, Settings.master_volume,
			func(v): Settings.master_volume = v, func(v): return "%d%%" % int(v * 100))
	_slider_row(col, "MUSIC", 0, 1, 0.05, Settings.music_volume,
			func(v): Settings.music_volume = v, func(v): return "%d%%" % int(v * 100))
	_slider_row(col, "SOUND FX", 0, 1, 0.05, Settings.sfx_volume,
			func(v): Settings.sfx_volume = v, func(v): return "%d%%" % int(v * 100))
	_toggle_row(col, "INVERT MOUSE Y", Settings.invert_y, func(v): Settings.invert_y = v)
	_toggle_row(col, "SCREEN SHAKE", Settings.screen_shake, func(v): Settings.screen_shake = v)
	_toggle_row(col, "SHOW FPS", Settings.show_fps, func(v): Settings.show_fps = v)
	_toggle_row(col, "MENU CRT EFFECT", Settings.menu_crt, func(v): Settings.menu_crt = v)
	_toggle_row(col, "FULLSCREEN", Settings.fullscreen, func(v): Settings.fullscreen = v)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 10)
	col.add_child(gap)
	var done := Button.new()
	UTStyle.soul_button(done, "SAVE & RETURN", UTStyle.TEXT_SUBTITLE)
	done.pressed.connect(_on_done)
	col.add_child(done)

func _row(col: VBoxContainer, text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	var l := UTStyle.label(text, UTStyle.TEXT_BODY, UTStyle.WHITE)
	l.custom_minimum_size = Vector2(240, 0)
	row.add_child(l)
	col.add_child(row)
	return row

func _name_row(col: VBoxContainer) -> void:
	var row := _row(col, "YOUR NAME")
	_name_edit = LineEdit.new()
	_name_edit.text = Settings.player_name
	_name_edit.max_length = 12
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.add_theme_font_override("font", UTStyle.font())
	UTStyle.font_size(_name_edit, UTStyle.TEXT_BODY)
	_name_edit.add_theme_stylebox_override("normal", UTStyle.box(UTStyle.DIM, UTStyle.BLACK, 2, 6))
	_name_edit.add_theme_stylebox_override("focus", UTStyle.box(UTStyle.HP_YELLOW, UTStyle.BLACK, 2, 6))
	_name_edit.text_changed.connect(func(t: String) -> void: Settings.player_name = t)
	row.add_child(_name_edit)
	_first = _name_edit

func _slider_row(col: VBoxContainer, text: String, lo: float, hi: float, step: float, value: float,
		setter: Callable, fmt: Callable) -> void:
	var row := _row(col, text)
	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UTStyle.style_slider(slider)
	row.add_child(slider)
	var val := UTStyle.label(fmt.call(value), 18, UTStyle.HP_YELLOW)
	val.custom_minimum_size = Vector2(70, 0)
	row.add_child(val)
	slider.value_changed.connect(func(v: float) -> void:
		setter.call(v)
		val.text = fmt.call(v)
		Settings.apply())
	slider.focus_entered.connect(func() -> void: AudioManager.blip("move", -16.0))

func _toggle_row(col: VBoxContainer, text: String, value: bool, setter: Callable) -> void:
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = value
	UTStyle.soul_button(b, _toggle_text(text, value), UTStyle.TEXT_BODY)
	b.toggled.connect(func(on: bool) -> void:
		setter.call(on)
		UTStyle.set_soul_text(b, _toggle_text(text, on))
		AudioManager.blip("setting", -12.0)
		Settings.apply())
	col.add_child(b)

func _toggle_text(text: String, on: bool) -> String:
	return "%-22s %s" % [text, "[ ON ]" if on else "[ OFF ]"]

func _on_done() -> void:
	AudioManager.blip("save", -12.0)
	Settings.save_settings()
	Settings.apply()
	if opened_from_pause:
		queue_free()
	else:
		UIManager.show_main_menu()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		_on_done()
		accept_event()
