extends Control

## Title screen, Undertale style: black screen, a floating red SOUL, plain
## white menu entries with the SOUL as the cursor, and a typewriter tip line.

const UTStyle := preload("res://scripts/ui/ut_style.gd")
const VERSION := "v0.3 - DEATHMATCH UPDATE"

const TIPS: Array[String] = [
	"* Monster Candy heals 25 HP. Butterscotch Pie heals you completely.",
	"* Jump pads glow. Step on one to fly to the high ground.",
	"* You flicker after respawning. Attacking ends the protection.",
	"* Your LV goes up every time you win a fight. LOVE, that is.",
	"* Hold TAB to see the scoreboard.",
	"* Bots on EASY hit softer and react slower. Try HARD if you dare.",
	"* Grillby's in Snowdin has a pie behind the bar.",
	"* The Judgement Hall balconies overlook the whole nave.",
	"* Toriel's fire spreads out. Undyne's spears do not miss often.",
	"* Press C to switch the camera to your other shoulder.",
	"* ONLINE: host a match and your friends join with your IP address.",
]

var _buttons: Array[Button] = []
var _tip_label: Label = null
var _tip_index: int = 0
var _tip_chars: float = 0.0
var _tip_hold: float = 0.0
var _soul: Control = null
var _soul_tex: Texture2D = null
var _time: float = 0.0
var _stars: Array = []
var _tip_override: String = ""

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	InputManager.set_mouse_capture(false)
	AudioManager.play_music("res://assets/sounds/music/menu.ogg")
	_tip_index = randi() % TIPS.size()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 90:
		_stars.append([Vector2(rng.randf(), rng.randf()), rng.randf_range(0.2, 1.0), rng.randf() * TAU])
	if not _buttons.is_empty():
		_buttons[0].grab_focus()
	# Back from an online match with the session still open: straight to the
	# lobby. A session that ended says why on the tip line.
	if Net.is_online():
		call_deferred("_on_online_pressed")
	elif Net.notice != "":
		_tip_override = Net.notice
		Net.notice = ""

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UTStyle.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	move_child(bg, 0)

	var col := VBoxContainer.new()
	col.set_anchors_preset(Control.PRESET_FULL_RECT)
	col.offset_left = 80
	col.offset_right = -80
	col.offset_top = 70
	col.offset_bottom = -40
	col.add_theme_constant_override("separation", 6)
	add_child(col)

	var title := UTStyle.label("UNDERTALE", UTStyle.TEXT_TITLE, UTStyle.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	title.add_theme_constant_override("outline_size", 0)
	col.add_child(title)
	var sub := UTStyle.label("P  V  P     A  R  E  N  A", UTStyle.TEXT_SUBTITLE, UTStyle.RED, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(sub)

	# Room for the floating SOUL.
	_soul = Control.new()
	_soul.custom_minimum_size = Vector2(0, 110)
	_soul.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_soul.draw.connect(_draw_soul)
	col.add_child(_soul)

	var center := CenterContainer.new()
	col.add_child(center)
	var menu := VBoxContainer.new()
	menu.add_theme_constant_override("separation", 4)
	center.add_child(menu)

	for entry in [["FIGHT", _on_start_pressed], ["ONLINE", _on_online_pressed], ["OPTIONS", _on_settings_pressed], ["MERCY", _on_quit_pressed]]:
		var b := Button.new()
		b.custom_minimum_size = Vector2(320, 46)
		UTStyle.soul_button(b, entry[0], UTStyle.TEXT_MENU)
		b.pressed.connect(entry[1])
		menu.add_child(b)
		_buttons.append(b)
	# Wrap focus top <-> bottom like the game's menus.
	_buttons[0].focus_neighbor_top = _buttons[-1].get_path()
	_buttons[-1].focus_neighbor_bottom = _buttons[0].get_path()

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(spacer)

	var tip_box := UTStyle.panel(UTStyle.WHITE, 4, 14)
	tip_box.custom_minimum_size = Vector2(0, 70)
	col.add_child(tip_box)
	_tip_label = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.WHITE)
	_tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip_box.add_child(_tip_label)

	var footer := HBoxContainer.new()
	col.add_child(footer)
	var credit := UTStyle.label("UNDERTALE (c) Toby Fox - non-commercial fan game", UTStyle.TEXT_HINT, UTStyle.DIM)
	credit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(credit)
	footer.add_child(UTStyle.label(VERSION, UTStyle.TEXT_HINT, UTStyle.DIM))

func _process(delta: float) -> void:
	_time += delta
	if _soul != null:
		_soul.queue_redraw()
	queue_redraw()
	# Typewriter tips.
	if _tip_label == null:
		return
	var tip: String = _tip_override if _tip_override != "" else TIPS[_tip_index]
	if _tip_chars < tip.length():
		var before := int(_tip_chars)
		_tip_chars += delta * 38.0
		if int(_tip_chars) != before and int(_tip_chars) % 2 == 0 and tip[mini(int(_tip_chars), tip.length() - 1)] != " ":
			AudioManager.blip("type", -26.0)
		_tip_label.text = tip.substr(0, int(_tip_chars))
	else:
		_tip_hold += delta
		if _tip_hold > 4.0:
			_tip_hold = 0.0
			_tip_chars = 0.0
			_tip_override = ""
			_tip_index = (_tip_index + 1) % TIPS.size()

## Twinkling specks behind everything.
func _draw() -> void:
	for s in _stars:
		var a: float = 0.25 + 0.35 * (0.5 + 0.5 * sin(_time * 1.5 + s[2]))
		var p: Vector2 = s[0] * size
		draw_rect(Rect2(p, Vector2(2, 2) * s[1] * 1.5), Color(1, 1, 1, a * s[1]))

## The REAL 20x16 menu SOUL cut from the rip sheet (tools/cut_sprites.py), falling
## back to a drawn heart if the art is missing.
const SOUL_PATH := "res://assets/ui/souls/red.png"

func _draw_soul() -> void:
	var c := Vector2(_soul.size.x * 0.5, _soul.size.y * 0.5 + sin(_time * 2.0) * 6.0)
	var s := 1.6 + sin(_time * 4.0) * 0.06
	if _soul_tex == null:
		_soul_tex = load(SOUL_PATH) as Texture2D
	if _soul_tex != null:
		var w := 44.0 * s
		var h := w * float(_soul_tex.get_height()) / float(_soul_tex.get_width())
		_soul.draw_texture_rect(_soul_tex, Rect2(c - Vector2(w, h) * 0.5, Vector2(w, h)), false)
		return
	draw_heart(_soul, c, 22.0 * s, UTStyle.RED)

## A pixel-ish heart polygon, shared by the menus.
static func draw_heart(canvas: CanvasItem, centre: Vector2, size: float, color: Color) -> void:
	var pts := PackedVector2Array()
	for i in 32:
		var t := float(i) / 32.0 * TAU
		var x := 16.0 * pow(sin(t), 3)
		var y := -(13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t))
		pts.append(centre + Vector2(x, y) / 17.0 * size)
	canvas.draw_colored_polygon(pts, color)

func _on_start_pressed() -> void:
	UIManager.show_match_setup()
	_leave()

## Host or join a match with friends over the network.
func _on_online_pressed() -> void:
	UIManager.show_multiplayer()
	_leave()

func _on_settings_pressed() -> void:
	UIManager.show_options(false)
	_leave()

## The first title screen is part of main_menu.tscn rather than a UIManager
## menu, so it has to remove itself when moving on.
func _leave() -> void:
	if UIManager.current_menu != self:
		queue_free()

func _on_quit_pressed() -> void:
	get_tree().quit()
