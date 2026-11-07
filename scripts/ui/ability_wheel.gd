extends CanvasLayer

## Radial picker for any ability slot with more than one option: Frisk's
## weapons and armour, Omega Flowey's SOUL attacks. The player holds the ability
## key to open it, points at a wedge with the mouse, and releases to take it.
## Built in code like the HUD, so it needs no scene or art.
##
## The player owns the hold/release timing and calls [method open_wheel] and
## [method close_wheel]; this node only draws and tracks the pointer.

const DIM := Color(0, 0, 0, 0.58)
const UNSELECTED_FILL := Color(0.04, 0.04, 0.05, 0.92)
const UNSELECTED_EDGE := Color(0.55, 0.55, 0.55, 0.9)
## Pixels from the centre that count as "no choice yet", so a still mouse does
## not flicker between neighbouring wedges.
const MOUSE_DEADZONE := 26.0

var is_open: bool = false
var selected: int = 0

var _title: String = "WHEEL"
var _options: Array[String] = []
var _accent: Color = Color(1, 1, 1, 1)
var _owner = null
var _angle: float = -PI * 0.5
var _root: Control = null
var _wheel: Control = null
var _ut_style = null
var _prev_mouse_mode: int = Input.MOUSE_MODE_CAPTURED

func _ready() -> void:
	layer = 20
	_root = Control.new()
	_root.name = "WheelRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.visible = false
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = DIM
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(dim)

	_wheel = Control.new()
	_wheel.name = "Wheel"
	_wheel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_wheel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wheel.draw.connect(_draw_wheel)
	_root.add_child(_wheel)

func _font() -> Font:
	if _ut_style == null:
		_ut_style = load("res://scripts/ui/ut_style.gd")
	return _ut_style.font()

## Opens the picker. Returns false (and stays closed) when there is nothing
## worth choosing between.
func open_wheel(owner, title: String, options: Array, index: int, accent: Color = Color.WHITE) -> bool:
	if options.size() < 2:
		return false
	_owner = owner
	_title = title
	_options.clear()
	for o in options:
		_options.append(String(o))
	_accent = Color(accent.r, accent.g, accent.b, 1.0)
	selected = clampi(index, 0, _options.size() - 1)
	_angle = _slot_angle(selected)
	is_open = true
	# Gameplay keeps the mouse captured. The wheel needs a real cursor, so put
	# it back exactly as it was when the picker closes.
	_prev_mouse_mode = Input.get_mouse_mode()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_root.visible = true
	_wheel.queue_redraw()
	return true

func close_wheel() -> void:
	if not is_open:
		return
	is_open = false
	_owner = null
	if _root != null:
		_root.visible = false
	if _prev_mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.set_mouse_mode(_prev_mouse_mode)

func select_index(i: int) -> void:
	if not is_open:
		return
	selected = clampi(i, 0, _options.size() - 1)
	_angle = _slot_angle(selected)
	_wheel.queue_redraw()

func _process(_delta: float) -> void:
	if not is_open:
		return
	if _owner != null and (not is_instance_valid(_owner) or _owner.is_dead or not _owner.is_inside_tree()):
		close_wheel()
		return
	# Number keys remain a keyboard shortcut for accessibility.
	if _options.size() <= 9:
		for i in _options.size():
			if Input.is_physical_key_pressed(KEY_1 + i):
				select_index(i)
				break
	# The cursor is the authority: the wedge under the pointer is the pick.
	var view: Vector2 = get_viewport().get_visible_rect().size
	var to_mouse: Vector2 = get_viewport().get_mouse_position() - view * 0.5
	if to_mouse.length() > MOUSE_DEADZONE:
		_set_angle(atan2(to_mouse.y, to_mouse.x))

func _set_angle(a: float) -> void:
	_angle = wrapf(a, -PI, PI)
	var count: int = maxi(_options.size(), 1)
	var step: float = TAU / float(count)
	var idx: int = int(round(wrapf(_angle + PI * 0.5, 0.0, TAU) / step)) % count
	selected = idx
	_wheel.queue_redraw()

func _slot_angle(i: int) -> float:
	return -PI * 0.5 + TAU * float(i) / float(maxi(_options.size(), 1))

# ------------------------------------------------------------------ drawing

func _draw_wheel() -> void:
	if not is_open or _options.is_empty() or _wheel == null:
		return
	var view: Vector2 = _wheel.size
	var center: Vector2 = view * 0.5
	var r_out: float = minf(view.x, view.y) * 0.24
	var r_in: float = r_out * 0.40
	var count: int = _options.size()
	var step: float = TAU / float(count)
	var font: Font = _font()
	for i in count:
		var a0: float = -PI * 0.5 - step * 0.5 + step * float(i)
		var a1: float = a0 + step
		var on: bool = i == selected
		var pts: PackedVector2Array = _ring_wedge(center, r_in, r_out, a0, a1)
		var fill: Color = Color(_accent.r, _accent.g, _accent.b, 0.32) if on else UNSELECTED_FILL
		_wheel.draw_colored_polygon(pts, fill)
		var edge: Color = _accent if on else UNSELECTED_EDGE
		_wheel.draw_polyline(_closed(pts), edge, 3.0 if on else 2.0)
		var mid: float = (a0 + a1) * 0.5
		var at: Vector2 = center + Vector2(cos(mid), sin(mid)) * (r_out + 14.0)
		var label_w: float = 210.0
		var box := Rect2(at.x - label_w * 0.5, at.y - 17.0, label_w, 30.0)
		_wheel.draw_rect(box, Color(0, 0, 0, 0.78), true)
		_wheel.draw_rect(box, edge, false, 1.0)
		_wheel.draw_string(font, box.position + Vector2(0, 22), _options[i],
			HORIZONTAL_ALIGNMENT_CENTER, label_w, 18, _accent if on else Color.WHITE)

	var centre_box := Rect2(center.x - 160.0, center.y - 46.0, 320.0, 92.0)
	_wheel.draw_rect(centre_box, Color(0, 0, 0, 0.9), true)
	_wheel.draw_rect(centre_box, _accent, false, 2.0)
	_wheel.draw_string(font, Vector2(center.x - 160.0, center.y - 18.0), _title,
		HORIZONTAL_ALIGNMENT_CENTER, 320.0, 14, Color(0.75, 0.75, 0.75))
	_wheel.draw_string(font, Vector2(center.x - 160.0, center.y + 18.0), _options[selected],
		HORIZONTAL_ALIGNMENT_CENTER, 320.0, 24, _accent)

	# A line from the centre toward the cursor makes the selection obvious.
	var dir := Vector2(cos(_angle), sin(_angle))
	_wheel.draw_line(center + dir * (r_in * 0.55), center + dir * (r_in - 4.0), _accent, 3.0)
	_wheel.draw_circle(center + dir * (r_in - 2.0), 5.0, _accent)

	_wheel.draw_string(font, Vector2(center.x - 360.0, view.y - 34.0),
		"MOVE THE MOUSE TO CHOOSE   -   RELEASE TO PICK",
		HORIZONTAL_ALIGNMENT_CENTER, 720.0, 16, Color(0.8, 0.8, 0.8))

func _ring_wedge(c: Vector2, r0: float, r1: float, a0: float, a1: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var steps := 20
	for i in steps + 1:
		var a: float = lerpf(a0, a1, float(i) / float(steps))
		pts.append(c + Vector2(cos(a), sin(a)) * r1)
	for i in range(steps, -1, -1):
		var a: float = lerpf(a0, a1, float(i) / float(steps))
		pts.append(c + Vector2(cos(a), sin(a)) * r0)
	return pts

func _closed(pts: PackedVector2Array) -> PackedVector2Array:
	var out := pts.duplicate()
	out.append(pts[0])
	return out
