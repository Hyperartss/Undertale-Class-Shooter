extends RefCounted

## Undertale-flavoured UI look shared by the menus and the HUD: black boxes with
## thick white borders, hard pixel corners, a monospace face, yellow-on-red HP.
##
## Consumers use  const UTStyle := preload("res://scripts/ui/ut_style.gd")  so
## nothing depends on the editor having registered a global class name.
##
## Font: drop Determination Mono (or any .ttf/.otf named below) into
## res://assets/fonts/ and the whole UI picks it up. Until then a system
## monospace face is used.

const WHITE := Color(1, 1, 1, 1)
const BLACK := Color(0, 0, 0, 1)
const DIM := Color(0.62, 0.62, 0.62, 1)
## The HP bar: yellow remaining on a red loss strip.
const HP_YELLOW := Color(1.0, 1.0, 0.0, 1.0)
const HP_LOSS := Color(0.75, 0.0, 0.0, 1.0)
## Shield uses the cyan of a blue SOUL; spent cooldowns use plain grey.
const SHIELD_CYAN := Color(0.0, 0.9, 1.0, 1.0)
const ORANGE := Color(1.0, 0.63, 0.25, 1.0)

## Who is a threat, who is on your side, and what is worth walking to. The
## rings under fighters, the scoreboard's TEAM column, the cart and the item
## markers all read from these, so one colour always means one thing:
## cyan is a friend, orange-red is an enemy, gold is important.
const ALLY := Color(0.35, 0.85, 1.0, 1.0)
const ENEMY := Color(1.0, 0.28, 0.18, 1.0)
const IMPORTANT := Color(1.0, 0.84, 0.25, 1.0)

const FONT_PATHS: Array[String] = [
	"res://assets/fonts/DeterminationMono.ttf",
	"res://assets/fonts/DeterminationMonoWebRegular.ttf",
	"res://assets/fonts/determination-mono.ttf",
	"res://assets/fonts/ut.ttf",
	"res://assets/fonts/ut.otf",
]

static var _font: Font = null

## The UI font: a bundled Determination-style font if present, else monospace.
static func font() -> Font:
	if _font != null:
		return _font
	for path in FONT_PATHS:
		if ResourceLoader.exists(path):
			var loaded = load(path)
			if loaded is Font:
				_font = loaded
				return _font
	var sys := SystemFont.new()
	sys.font_names = PackedStringArray([
		"Determination Mono", "DejaVu Sans Mono", "Liberation Mono",
		"Courier New", "monospace",
	])
	sys.antialiasing = TextServer.FONT_ANTIALIASING_NONE
	sys.hinting = TextServer.HINTING_NONE
	_font = sys
	return _font

## One number scales the whole interface: the menus, the HUD and the animation
## editor. Every size below is pixels at scale 1.0 and goes through size().
const UI_SCALE := 1.0

## Universal type sizes. Menus, the HUD and the animation editor all pick from
## this ladder, so the same kind of text is the same size on every screen.
const TEXT_TITLE := 84       # the UNDERTALE wordmark
const TEXT_DISPLAY := 72     # GAME OVER
const TEXT_VICTORY := 44     # match result headline
const TEXT_HEADING := 36     # screen titles: PAUSED, OPTIONS, PREPARE FOR BATTLE
const TEXT_MENU := 28        # menu entries and list rows
const TEXT_SUBTITLE := 26    # sub-headings and bottom-bar buttons
const TEXT_ITEM := 22        # info lines and list detail
const TEXT_BODY := 18        # paragraphs, option rows
const TEXT_SMALL := 16       # stats, labels, footnotes
const TEXT_HINT := 13        # faint disclaimers, timeline labels
const TEXT_MICRO := 12       # animation-editor captions

## A size from the ladder (or any pixel value), scaled by [constant UI_SCALE].
static func size(base: int) -> int:
	return maxi(1, int(round(float(base) * UI_SCALE)))

## Applies a scaled size to a control's font, for the places that set one
## directly instead of going through style_label / soul_button.
static func font_size(control: Control, base: int) -> void:
	control.add_theme_font_size_override("font_size", size(base))

## A battle-box panel: square corners, thick border.
static func box(border: Color = WHITE, bg: Color = BLACK, width: int = 4, margin: int = 8) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(0)
	sb.set_content_margin_all(margin)
	return sb

static func style_label(label: Label, text_size: int = TEXT_SMALL, color: Color = WHITE) -> void:
	label.add_theme_font_override("font", font())
	label.add_theme_font_size_override("font_size", size(text_size))
	label.add_theme_color_override("font_color", color)

## Menu button: white box that turns yellow (or [param accent]) on focus/hover.
static func style_button(button: Button, text_size: int = TEXT_ITEM, accent: Color = HP_YELLOW) -> void:
	button.add_theme_font_override("font", font())
	button.add_theme_font_size_override("font_size", size(text_size))
	button.add_theme_stylebox_override("normal", box(WHITE, BLACK, 3))
	button.add_theme_stylebox_override("hover", box(accent, BLACK, 3))
	button.add_theme_stylebox_override("focus", box(accent, BLACK, 3))
	button.add_theme_stylebox_override("pressed", box(accent, Color(0.12, 0.12, 0.0, 1.0), 3))
	button.add_theme_stylebox_override("disabled", box(DIM, BLACK, 3))
	button.add_theme_color_override("font_color", WHITE)
	button.add_theme_color_override("font_hover_color", accent)
	button.add_theme_color_override("font_focus_color", accent)
	button.add_theme_color_override("font_pressed_color", accent)
	button.add_theme_color_override("font_disabled_color", DIM)

## HP bar look: yellow fill on a dark-red strip, no rounding.
static func style_hp_bar(bar: ProgressBar, fill: Color = HP_YELLOW) -> void:
	var fill_box := StyleBoxFlat.new()
	fill_box.bg_color = fill
	bar.add_theme_stylebox_override("fill", fill_box)
	var back := StyleBoxFlat.new()
	back.bg_color = HP_LOSS
	bar.add_theme_stylebox_override("background", back)

## The orange of Undertale's FIGHT / ACT / ITEM / MERCY buttons.
const BUTTON_ORANGE := Color(1.0, 0.5, 0.15, 1.0)
const RED := Color(1.0, 0.0, 0.0, 1.0)

## Undertale menu entry: plain text, no box, with the red SOUL appearing next to
## whichever entry has focus. Hovering with the mouse moves the focus, so mouse,
## keyboard and gamepad all drive the same cursor. Blips on move and select.
static func soul_button(button: Button, text: String, text_size: int = TEXT_MENU, accent: Color = HP_YELLOW) -> void:
	button.set_meta(&"ut_text", text)
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_override("font", font())
	button.add_theme_font_size_override("font_size", size(text_size))
	var empty := StyleBoxEmpty.new()
	for st in ["normal", "hover", "pressed", "focus", "disabled", "hover_pressed"]:
		button.add_theme_stylebox_override(st, empty)
	button.add_theme_color_override("font_color", WHITE)
	button.add_theme_color_override("font_hover_color", accent)
	button.add_theme_color_override("font_focus_color", accent)
	button.add_theme_color_override("font_pressed_color", accent)
	button.add_theme_color_override("font_hover_pressed_color", accent)
	button.add_theme_color_override("font_disabled_color", DIM)
	button.text = text
	button.icon = blank_icon()
	button.expand_icon = false
	button.add_theme_constant_override("h_separation", 16)
	for st in ["icon_normal_color", "icon_hover_color", "icon_focus_color", "icon_pressed_color",
			"icon_hover_pressed_color", "icon_disabled_color"]:
		button.add_theme_color_override(st, WHITE)
	if not button.focus_entered.is_connected(_on_soul_focus.bind(button)):
		button.focus_entered.connect(_on_soul_focus.bind(button))
		button.focus_exited.connect(_on_soul_blur.bind(button))
		button.mouse_entered.connect(func() -> void:
			if not button.disabled:
				button.grab_focus())
		button.pressed.connect(func() -> void: AudioManager.blip("select"))

static func _on_soul_focus(button: Button) -> void:
	button.icon = heart_icon()
	AudioManager.blip("move", -16.0)

static func _on_soul_blur(button: Button) -> void:
	button.icon = blank_icon()

## Updates a soul_button's label without losing the cursor.
static func set_soul_text(button: Button, text: String) -> void:
	button.set_meta(&"ut_text", text)
	button.text = text

## Puts the mouse cursor on a control, once this frame's layout has settled.
## Hovering is what highlights a row in these menus, so dragging the pointer
## from one list to the next button re-picks whatever it crosses on the way;
## jumping straight there is what keeps a click from changing something else.
## Keyboards and pads are unaffected - the caller has already focused the
## control, so Enter / A goes to the same place.
static func warp_to(control: Control) -> void:
	if not is_instance_valid(control) or not control.is_inside_tree():
		return
	var tree := control.get_tree()
	if tree == null:
		return
	tree.process_frame.connect(func() -> void:
		if is_instance_valid(control) and control.is_inside_tree() and control.is_visible_in_tree():
			Input.warp_mouse(control.get_global_rect().get_center()), CONNECT_ONE_SHOT)

static var _heart_icon: Texture2D = null
static var _blank_icon: ImageTexture = null
## The SOUL sprite cut from replacementassets/sprites/humansouls.png by
## tools/cut_sprites.py. Falls back to a drawn heart when it is missing.
const SOUL_ICON_PATH := "res://assets/ui/souls/red.png"

## The red SOUL as a small pixel-art icon (the menu cursor).
static func heart_icon() -> Texture2D:
	if _heart_icon == null:
		if ResourceLoader.exists(SOUL_ICON_PATH):
			_heart_icon = load(SOUL_ICON_PATH) as Texture2D
			return _heart_icon
		var w := 20
		var h := 18
		var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		var pts := PackedVector2Array()
		for i in 48:
			var t := float(i) / 48.0 * TAU
			var x := 16.0 * pow(sin(t), 3)
			var y := -(13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t))
			pts.append(Vector2(w * 0.5 + x * (w * 0.5 / 16.5), h * 0.36 + y * (h * 0.5 / 17.0)))
		for py in h:
			for px in w:
				if Geometry2D.is_point_in_polygon(Vector2(px + 0.5, py + 0.5), pts):
					img.set_pixel(px, py, RED)
		_heart_icon = ImageTexture.create_from_image(img)
	return _heart_icon

static func blank_icon() -> ImageTexture:
	if _blank_icon == null:
		var img := Image.create(20, 18, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		_blank_icon = ImageTexture.create_from_image(img)
	return _blank_icon

## Thin progress bar in a flat colour (cooldowns, stat bars).
static func style_bar(bar: ProgressBar, fill: Color, back: Color = Color(0.2, 0.2, 0.2, 1.0)) -> void:
	var f := StyleBoxFlat.new()
	f.bg_color = fill
	bar.add_theme_stylebox_override("fill", f)
	var b := StyleBoxFlat.new()
	b.bg_color = back
	bar.add_theme_stylebox_override("background", b)
	bar.show_percentage = false

## Undertale-style slider: white track, yellow grabber square.
static func style_slider(slider: HSlider) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.3, 0.3, 0.3)
	track.content_margin_top = 4
	track.content_margin_bottom = 4
	slider.add_theme_stylebox_override("slider", track)
	var fill := StyleBoxFlat.new()
	fill.bg_color = HP_YELLOW
	fill.content_margin_top = 4
	fill.content_margin_bottom = 4
	slider.add_theme_stylebox_override("grabber_area", fill)
	slider.add_theme_stylebox_override("grabber_area_highlight", fill)
	var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	img.fill(WHITE)
	var tex := ImageTexture.create_from_image(img)
	slider.add_theme_icon_override("grabber", tex)
	slider.add_theme_icon_override("grabber_highlight", tex)

static func label(text: String, text_size: int = TEXT_SMALL, color: Color = WHITE, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align
	style_label(l, text_size, color)
	return l

static func panel(border: Color = WHITE, width: int = 4, margin: int = 12) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(border, BLACK, width, margin))
	return p
