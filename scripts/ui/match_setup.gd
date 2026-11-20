extends Control

## "* PREPARE FOR BATTLE": pick the map and the match rules, then go on to
## the fighter select. Everything chosen here is remembered in Settings.

const UTStyle := preload("res://scripts/ui/ut_style.gd")
const MapList := preload("res://scripts/map_list.gd")

const BOT_STEPS: Array[int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
const MODE_STEPS: Array[StringName] = [&"deathmatch", &"capture_points", &"payload"]
const MODE_NAMES: Dictionary = {
	&"deathmatch": "DEATHMATCH",
	&"capture_points": "CAPTURE POINTS",
	&"payload": "PAYLOAD",
}
const MODE_BLURBS: Dictionary = {
	&"deathmatch": "Free-for-all. First fighter to the kill limit wins.",
	&"capture_points": "Two teams fight for three points. Hold them to score, first to 150 wins.",
	&"payload": "BLUE escorts the cart to the far end; RED has the clock to stop it. The cart heals its escorts.",
}
const KILL_STEPS: Array[int] = [5, 10, 15, 20, 25, 30, 40, 50]
const TIME_STEPS: Array[int] = [3, 5, 8, 10, 15, 20, 30]

var _map_buttons: Array[Button] = []
## The maps shown right now: the ones built for the selected mode.
var _shown: Array[Dictionary] = []
var _map_list: VBoxContainer = null
var _rows: Dictionary = {}      # key -> Button
var _preview_name: Label = null
var _preview_blurb: Label = null
var _preview_mode: Label = null
var _preview_size: Label = null
var _preview_art: TextureRect = null
var _preview_box: PanelContainer = null
var _preview_fill: ColorRect = null
var _go: Button = null

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	InputManager.set_mouse_capture(false)
	_fit_map_to_mode()
	var idx := _shown_index(Settings.map_id)
	_map_buttons[idx].grab_focus()
	_show_map(idx)

## Keeps the chosen map one that is built for the chosen mode.
func _fit_map_to_mode() -> void:
	if not MapList.supports(Settings.map_id, Settings.game_mode):
		var options := MapList.maps_for(Settings.game_mode)
		if not options.is_empty():
			Settings.map_id = options[0]["id"]

func _shown_index(id: StringName) -> int:
	for i in _shown.size():
		if _shown[i]["id"] == id:
			return i
	return 0

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UTStyle.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 48
	root.offset_right = -48
	root.offset_top = 28
	root.offset_bottom = -28
	root.add_theme_constant_override("separation", 14)
	add_child(root)

	root.add_child(UTStyle.label("* PREPARE FOR BATTLE.", UTStyle.TEXT_HEADING, UTStyle.WHITE))

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 24)
	root.add_child(body)

	# --- left: map list + rules
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(380, 0)
	left.add_theme_constant_override("separation", 2)
	body.add_child(left)
	left.add_child(UTStyle.label("AREA", UTStyle.TEXT_BODY, UTStyle.HP_YELLOW))
	# The list scrolls (and follows the SOUL cursor), so the rotation can keep
	# growing without pushing the rules and BACK off the bottom of the screen.
	var many := true
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	left.add_child(scroll)
	_map_list = VBoxContainer.new()
	_map_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_list.add_theme_constant_override("separation", 2)
	scroll.add_child(_map_list)
	_fill_map_list()

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 6 if many else 14)
	left.add_child(gap)
	left.add_child(UTStyle.label("RULES   (LEFT / RIGHT or click to change)", UTStyle.TEXT_SMALL, UTStyle.HP_YELLOW))
	for key in ["mode", "bots", "difficulty", "kills", "time"]:
		var b := Button.new()
		b.custom_minimum_size = Vector2(0, 30 if many else 36)
		UTStyle.soul_button(b, "", UTStyle.TEXT_ITEM if many else UTStyle.TEXT_MENU)
		b.pressed.connect(_step.bind(key, 1))
		b.gui_input.connect(_row_input.bind(key))
		left.add_child(b)
		_rows[key] = b
	_refresh_rows()

	# --- right: preview
	_preview_box = UTStyle.panel(UTStyle.WHITE, 4, 16)
	_preview_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(_preview_box)
	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 10)
	_preview_box.add_child(pv)
	var art_holder := Control.new()
	art_holder.custom_minimum_size = Vector2(0, 300)
	art_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	art_holder.clip_contents = true
	pv.add_child(art_holder)
	_preview_fill = ColorRect.new()
	_preview_fill.set_anchors_preset(Control.PRESET_FULL_RECT)
	art_holder.add_child(_preview_fill)
	_preview_art = TextureRect.new()
	_preview_art.set_anchors_preset(Control.PRESET_FULL_RECT)
	_preview_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_preview_art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	art_holder.add_child(_preview_art)
	_preview_name = UTStyle.label("", UTStyle.TEXT_HEADING, UTStyle.WHITE)
	# "MTT RESORT TO THE CORE" is long enough to run past the panel.
	_preview_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pv.add_child(_preview_name)
	_preview_size = UTStyle.label("", UTStyle.TEXT_SMALL, UTStyle.DIM)
	pv.add_child(_preview_size)
	_preview_blurb = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.WHITE)
	_preview_blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pv.add_child(_preview_blurb)
	_preview_mode = UTStyle.label("", UTStyle.TEXT_SMALL, UTStyle.HP_YELLOW)
	_preview_mode.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pv.add_child(_preview_mode)

	# --- bottom buttons
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 30)
	root.add_child(bottom)
	var back := Button.new()
	UTStyle.soul_button(back, "BACK", UTStyle.TEXT_SUBTITLE)
	back.pressed.connect(_on_back)
	bottom.add_child(back)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(spacer)
	_go = Button.new()
	UTStyle.soul_button(_go, "CHOOSE YOUR FIGHTER", UTStyle.TEXT_SUBTITLE)
	_go.pressed.connect(_on_continue)
	bottom.add_child(_go)

## One button per map built for the selected mode.
func _fill_map_list() -> void:
	for child in _map_list.get_children():
		_map_list.remove_child(child)
		child.queue_free()
	_map_buttons.clear()
	_shown = MapList.maps_for(Settings.game_mode)
	if _shown.is_empty():
		_shown.assign(MapList.all())
	for i in _shown.size():
		var m: Dictionary = _shown[i]
		var b := Button.new()
		b.custom_minimum_size = Vector2(0, 34)
		UTStyle.soul_button(b, m["name"], UTStyle.TEXT_ITEM, m["color"])
		b.focus_entered.connect(_show_map.bind(i))
		b.pressed.connect(_pick_map.bind(i))
		_map_list.add_child(b)
		_map_buttons.append(b)

func _show_map(i: int) -> void:
	if i < 0 or i >= _shown.size():
		return
	var m: Dictionary = _shown[i]
	# The highlighted area is the chosen one.
	Settings.map_id = m["id"]
	_preview_name.text = m["name"]
	_preview_name.add_theme_color_override("font_color", m["color"])
	_preview_size.text = "SIZE: %s" % m["size"]
	_preview_blurb.text = "* " + m["blurb"]
	_preview_fill.color = m["bg"]
	_preview_box.add_theme_stylebox_override("panel", UTStyle.box(m["color"], UTStyle.BLACK, 4, 16))
	var art_path := "res://assets/ui/maps/%s.png" % m["id"]
	_preview_art.texture = load(art_path) if ResourceLoader.exists(art_path) else null
	if _preview_mode != null:
		_preview_mode.text = "* %s" % MODE_BLURBS.get(Settings.game_mode, "")

func _pick_map(i: int) -> void:
	Settings.map_id = _shown[i]["id"]
	Settings.save_settings()
	_go.grab_focus()
	# Send the cursor to the button that carries on to the fight, instead of
	# leaving it over the list where the next press could pick another area.
	UTStyle.warp_to(_go)

func _row_input(event: InputEvent, key: String) -> void:
	if event.is_action_pressed(&"ui_left"):
		_step(key, -1)
		accept_event()
	elif event.is_action_pressed(&"ui_right"):
		_step(key, 1)
		accept_event()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		_step(key, -1)
		accept_event()

func _cycle(steps: Array[int], value: int, dir: int) -> int:
	var idx := steps.find(value)
	if idx < 0:
		idx = 0
	return steps[wrapi(idx + dir, 0, steps.size())]

func _step(key: String, dir: int) -> void:
	match key:
		"mode":
			var idx := MODE_STEPS.find(Settings.game_mode)
			if idx < 0:
				idx = 0
			Settings.game_mode = MODE_STEPS[wrapi(idx + dir, 0, MODE_STEPS.size())]
			# A new mode means a new set of maps.
			_fit_map_to_mode()
			_fill_map_list()
			_show_map(_shown_index(Settings.map_id))
		"bots":
			Settings.bot_count = _cycle(BOT_STEPS, Settings.bot_count, dir)
		"difficulty":
			Settings.bot_difficulty = wrapi(Settings.bot_difficulty + dir, 0, 3)
		"kills":
			Settings.kill_limit = _cycle(KILL_STEPS, Settings.kill_limit, dir)
		"time":
			Settings.time_limit_minutes = _cycle(TIME_STEPS, Settings.time_limit_minutes, dir)
	AudioManager.blip("move", -14.0)
	Settings.save_settings()
	_refresh_rows()

func _refresh_rows() -> void:
	UTStyle.set_soul_text(_rows["mode"], "MODE        < %s >" % MODE_NAMES.get(Settings.game_mode, "DEATHMATCH"))
	UTStyle.set_soul_text(_rows["bots"], "BOTS        < %d >" % Settings.bot_count)
	UTStyle.set_soul_text(_rows["difficulty"], "DIFFICULTY  < %s >" % Settings.difficulty_name())
	UTStyle.set_soul_text(_rows["kills"], "KILL LIMIT  < %d >" % Settings.kill_limit)
	# The kill race only decides deathmatch; the objective modes ignore it.
	_rows["kills"].visible = Settings.game_mode == &"deathmatch"
	UTStyle.set_soul_text(_rows["time"], "TIME LIMIT  < %d MIN >" % Settings.time_limit_minutes)
	if _preview_mode != null:
		_preview_mode.text = "* %s" % MODE_BLURBS.get(Settings.game_mode, "")

func _on_continue() -> void:
	Settings.save_settings()
	UIManager.show_class_select()

func _on_back() -> void:
	UIManager.show_main_menu()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		_on_back()
		accept_event()
