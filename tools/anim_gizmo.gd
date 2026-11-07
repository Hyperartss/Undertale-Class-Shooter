@tool
extends Control
## Navigation gizmo for the 3D preview of tools/anim_editor.gd.
##
## Draws the six world axes as balls in a corner of the preview, oriented the way
## the camera sees them. Drag on the gizmo to orbit, or click a ball to snap the
## camera to that side of the body (like Blender's axis gizmo in the top corner).

## Dragged by [param relative] pixels; the editor owns the camera.
signal orbit_dragged(relative: Vector2)
## A ball was clicked: put the camera at [param yaw] / [param pitch] degrees.
signal axis_picked(yaw: float, pitch: float)

const AXES: Array[Vector3] = [
	Vector3.RIGHT, Vector3.UP, Vector3.BACK,
	Vector3.LEFT, Vector3.DOWN, Vector3.FORWARD,
]
## Yaw/pitch that puts the camera on each of [constant AXES].
const SNAPS: Array[Vector2] = [
	Vector2(90.0, 0.0), Vector2(0.0, 88.0), Vector2(0.0, 0.0),
	Vector2(-90.0, 0.0), Vector2(0.0, -88.0), Vector2(180.0, 0.0),
]
const LABELS: Array[String] = ["X", "Y", "Z", "", "", ""]

const RADIUS := 30.0
const BALL := 8.0
const HIT := 11.0
const BG := Color(0.06, 0.06, 0.08, 0.55)
const EDGE := Color(1.0, 1.0, 1.0, 0.14)
const AXIS_COLORS: Array[Color] = [
	Color(0.93, 0.36, 0.36), Color(0.55, 0.84, 0.4), Color(0.42, 0.63, 0.98),
	Color(0.93, 0.36, 0.36), Color(0.55, 0.84, 0.4), Color(0.42, 0.63, 0.98),
]

## Camera basis, so the axes point the way they do on screen.
var cam_basis: Basis = Basis.IDENTITY

## Where each axis ball was drawn, filled in by [method _draw] for hit testing.
var _balls: Array[Vector2] = []
var _hit: int = -1
var _press: Vector2 = Vector2.ZERO
var _dragged: bool = false


func _ready() -> void:
	custom_minimum_size = Vector2(RADIUS * 2.0 + BALL * 2.0, RADIUS * 2.0 + BALL * 2.0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_MOVE
	tooltip_text = "Drag to orbit - click an axis to look from that side"


func _draw() -> void:
	var center := size * 0.5
	draw_circle(center, RADIUS, BG)
	draw_arc(center, RADIUS, 0.0, TAU, 48, EDGE, 1.0, true)

	# Far axes first, so the ones facing the camera land on top.
	var order: Array[int] = []
	_balls.clear()
	for i in AXES.size():
		var view: Vector3 = cam_basis.inverse() * AXES[i]
		_balls.append(center + Vector2(view.x, -view.y) * RADIUS)
		order.append(i)
	var depth := func(i: int) -> float:
		return (cam_basis.inverse() * AXES[i]).z
	order.sort_custom(func(a: int, b: int) -> bool: return depth.call(a) < depth.call(b))

	var font := get_theme_default_font()
	for i in order:
		var positive := i < 3
		var color := AXIS_COLORS[i]
		color.a = 1.0 if positive else 0.55
		var pos := _balls[i]
		draw_line(center, pos, Color(color.r, color.g, color.b, 0.55), 1.5, true)
		if _hit == i:
			draw_circle(pos, BALL + 3.0, Color(color.r, color.g, color.b, 0.25))
		if positive:
			draw_circle(pos, BALL, color)
			if font != null:
				draw_string(font, pos + Vector2(-6.0, 4.0), LABELS[i],
						HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.05, 0.05, 0.07))
		else:
			draw_circle(pos, BALL * 0.75, color)
			draw_arc(pos, BALL * 0.75, 0.0, TAU, 20, Color(color.r, color.g, color.b, 0.9), 1.0, true)


func _gui_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_hit = _ball_at(button.position)
			_press = button.position
			_dragged = false
			queue_redraw()
		else:
			if not _dragged and _hit >= 0:
				axis_picked.emit(SNAPS[_hit].x, SNAPS[_hit].y)
			_hit = -1
			queue_redraw()
		accept_event()
		return

	var motion := event as InputEventMouseMotion
	if motion != null and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		if _press.distance_to(motion.position) > 3.0:
			_dragged = true
		if motion.relative != Vector2.ZERO:
			orbit_dragged.emit(motion.relative)
			accept_event()


func _ball_at(point: Vector2) -> int:
	var best := -1
	var best_distance := HIT
	for i in _balls.size():
		var distance := _balls[i].distance_to(point)
		if distance < best_distance:
			best_distance = distance
			best = i
	return best
