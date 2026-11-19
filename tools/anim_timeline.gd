extends Control
## Blender-style dope sheet for tools/anim_editor.gd.
##
## One channel row per body part, a diamond at every key (a key poses the whole
## body, so its diamonds line up down the column), a frame ruler and the
## playhead. Drag a diamond to retime its key, drag the ruler or the empty track
## to scrub, wheel to zoom around the cursor, middle-drag to pan.
##
## The editor owns the data: it assigns [member rows] and [member keys] and the
## node only draws them and reports what the mouse did.

signal scrubbed(time: float)
signal key_picked(index: int, part: int)
signal key_moved(index: int, time: float)
signal key_move_finished()
signal part_picked(part: int)

const UTStyle := preload("res://scripts/ui/ut_style.gd")

const GUTTER := 126.0
const RULER_H := 26.0
const ROW_H := 22.0
const DIAMOND := 5.0
const MIN_ZOOM := 26.0
const MAX_ZOOM := 2400.0
const HIT_X := 9.0

const BG := Color(0.10, 0.10, 0.12)
const PANEL := Color(0.145, 0.145, 0.165)
const ROW_A := Color(0.135, 0.135, 0.155)
const ROW_B := Color(0.165, 0.165, 0.19)
const ROW_SELECTED := Color(0.25, 0.22, 0.17)
const ROW_LINE := Color(1, 1, 1, 0.05)
const GRID := Color(1, 1, 1, 0.07)
const TEXT := Color(0.80, 0.81, 0.84)
const TEXT_BRIGHT := Color(1, 1, 1)
const TEXT_DIM := Color(0.52, 0.53, 0.57)
const KEY := Color(0.84, 0.85, 0.88)
const KEY_SELECTED := Color(0.96, 0.63, 0.22)
const PLAYHEAD := Color(0.45, 0.72, 1.0)
const BORDER := Color(1, 1, 1, 0.08)

## Channel names, top to bottom.
var rows: Array = []
## [{t: float, pose: Dictionary}] in seconds, shared with the editor.
var keys: Array = []
var duration: float = 1.0
var fps: float = 24.0
var time: float = 0.0
var selected_key: int = -1
var selected_part: int = 0
## Pixels per second.
var zoom: float = 130.0
## Seconds at the left edge of the track area.
var scroll: float = 0.0
var snap: bool = true

## 0 none, 1 scrub, 2 key, 3 pan.
var _drag: int = 0
## The dragged key itself, so it survives the editor re-sorting the array.
var _drag_ref: Variant = null
var _drag_offset: float = 0.0
var _pan_from: Vector2 = Vector2.ZERO


func _ready() -> void:
	focus_mode = Control.FOCUS_CLICK
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	custom_minimum_size = Vector2(0.0, 250.0)


# -------------------------------------------------------------------- time

## Pixels for [param seconds] on the track.
func x_of(seconds: float) -> float:
	return GUTTER + (seconds - scroll) * zoom


## Seconds at [param x].
func t_at_x(x: float) -> float:
	return scroll + (x - GUTTER) / maxf(zoom, 0.001)


## Time snapped to the frame grid, as the editor stores it. (Named
## snap_time: `snapped` is a global scope function.)
func snap_time(seconds: float) -> float:
	if not snap or fps <= 0.0:
		return seconds
	return round(seconds * fps) / fps


## Index of the key under [param pos], or -1.
func key_at(pos: Vector2) -> int:
	if pos.y < RULER_H:
		return -1
	var best := -1
	var best_dx := HIT_X
	for i in keys.size():
		var dx := absf(x_of(float(keys[i].get("t", 0.0))) - pos.x)
		if dx <= best_dx:
			best_dx = dx
			best = i
	return best


## Channel row under [param y], or -1 in the ruler / empty space.
func row_at(y: float) -> int:
	if y < RULER_H:
		return -1
	var row := int((y - RULER_H) / row_height())
	return row if row >= 0 and row < rows.size() else -1


func refresh() -> void:
	queue_redraw()


## Row height, shrunk so every channel fits in the visible track.
func row_height() -> float:
	if rows.is_empty():
		return ROW_H
	return clampf((size.y - RULER_H) / float(rows.size()), 11.0, ROW_H)


# -------------------------------------------------------------------- draw

func _draw() -> void:
	var font := get_theme_default_font()
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	draw_rect(Rect2(0.0, 0.0, GUTTER, size.y), PANEL)

	var area_w := maxf(size.x - GUTTER, 1.0)
	_draw_rows(font)
	_draw_ruler(font, area_w)
	_draw_keys()
	_draw_playhead()
	draw_line(Vector2(GUTTER, 0.0), Vector2(GUTTER, size.y), BORDER)
	draw_line(Vector2(0.0, RULER_H), Vector2(size.x, RULER_H), BORDER)

	if rows.is_empty():
		draw_rect(Rect2(GUTTER, RULER_H, area_w, size.y - RULER_H), BG)
		if font != null:
			draw_string(font, Vector2(GUTTER + 14.0, RULER_H + 26.0),
					"No channels: this body has no editable parts",
					HORIZONTAL_ALIGNMENT_LEFT, -1, 12, TEXT_DIM)
		return

	if keys.is_empty() and font != null:
		draw_string(font, Vector2(GUTTER + 14.0, RULER_H + 26.0),
				"No keys yet: press I to insert one at the playhead",
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12, TEXT_DIM)


func _draw_rows(font: Font) -> void:
	var h := row_height()
	var font_size := int(clampf(h - 3.0, 8.0, float(UTStyle.size(UTStyle.TEXT_MICRO))))
	for i in rows.size():
		var y := RULER_H + i * h
		if y > size.y:
			return
		var selected := i == selected_part
		var color := ROW_SELECTED if selected else (ROW_A if i % 2 == 0 else ROW_B)
		draw_rect(Rect2(0.0, y, size.x, h), color)
		draw_line(Vector2(0.0, y + h), Vector2(size.x, y + h), ROW_LINE)
		if font != null:
			draw_string(font, Vector2(12.0, y + h * 0.5 + font_size * 0.36), String(rows[i]),
					HORIZONTAL_ALIGNMENT_LEFT, GUTTER - 18.0, font_size,
					TEXT_BRIGHT if selected else TEXT)


func _draw_ruler(font: Font, area_w: float) -> void:
	draw_rect(Rect2(GUTTER, 0.0, area_w, RULER_H), PANEL)
	var step := _tick_step()
	var frame := 0.0
	# One guard against a runaway loop if the tick step ever comes back as 0.
	while step > 0.0 and frame <= duration * fps + step:
		var x := x_of(frame / fps)
		if x > size.x:
			break
		if x >= GUTTER:
			draw_line(Vector2(x, RULER_H), Vector2(x, size.y), GRID)
			draw_line(Vector2(x, RULER_H - 5.0), Vector2(x, RULER_H), TEXT_DIM)
			if font != null:
				draw_string(font, Vector2(x + 3.0, RULER_H - 8.0), str(int(frame)),
						HORIZONTAL_ALIGNMENT_LEFT, -1, 10, TEXT_DIM)
		frame += step


## Frame step whose labels stay at least ~48 px apart at the current zoom.
func _tick_step() -> float:
	for step in [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]:
		if float(step) * zoom / maxf(fps, 0.001) >= 48.0:
			return float(step)
	return 1000.0


func _draw_keys() -> void:
	if rows.is_empty():
		return
	for i in keys.size():
		var x := x_of(float(keys[i].get("t", 0.0)))
		if x < GUTTER - DIAMOND or x > size.x + DIAMOND:
			continue
		var color := KEY_SELECTED if i == selected_key else KEY
		var h := row_height()
		var radius := minf(DIAMOND, h * 0.4) * (1.25 if i == selected_key else 1.0)
		for row in rows.size():
			var y := RULER_H + row * h + h * 0.5
			if y > size.y:
				break
			draw_colored_polygon(PackedVector2Array([
				Vector2(x, y - radius), Vector2(x + radius, y),
				Vector2(x, y + radius), Vector2(x - radius, y),
			]), color)


func _draw_playhead() -> void:
	var x := x_of(time)
	if x < GUTTER - 1.0:
		return
	draw_line(Vector2(x, RULER_H), Vector2(x, size.y), PLAYHEAD, 1.5)
	draw_colored_polygon(PackedVector2Array([
		Vector2(x - 6.0, 0.0), Vector2(x + 6.0, 0.0), Vector2(x, 9.0),
	]), PLAYHEAD)
	draw_line(Vector2(x, 0.0), Vector2(x, 9.0), PLAYHEAD, 1.5)


# ------------------------------------------------------------------- input

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		_handle_button(event as InputEventMouseButton)
	elif event is InputEventMouseMotion:
		_handle_motion(event as InputEventMouseMotion)


func _handle_button(mb: InputEventMouseButton) -> void:
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			if mb.pressed:
				_zoom_at(mb.position, 1.15)
				accept_event()
		MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				_zoom_at(mb.position, 1.0 / 1.15)
				accept_event()
		MOUSE_BUTTON_MIDDLE:
			_drag = 3 if mb.pressed else 0
			_pan_from = mb.position
			accept_event()
		MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_press(mb.position)
			elif _drag == 2:
				_drag = 0
				_drag_ref = null
				key_move_finished.emit()
			else:
				_drag = 0
			accept_event()


func _press(pos: Vector2) -> void:
	grab_focus()
	var row := row_at(pos.y)
	if pos.x < GUTTER:
		if row >= 0:
			selected_part = row
			part_picked.emit(row)
			queue_redraw()
		return
	var hit := key_at(pos)
	if hit >= 0:
		selected_key = hit
		if row >= 0:
			selected_part = row
		key_picked.emit(hit, row)
		_drag = 2
		_drag_ref = keys[hit]
		_drag_offset = t_at_x(pos.x) - float(keys[hit].get("t", 0.0))
		queue_redraw()
		return
	_drag = 1
	_scrub_to(pos.x)


func _handle_motion(mm: InputEventMouseMotion) -> void:
	match _drag:
		1:
			_scrub_to(mm.position.x)
		2:
			# Retime by identity: the editor may re-sort the array under us.
			var index := keys.find(_drag_ref)
			if index >= 0:
				key_moved.emit(index, maxf(snap_time(t_at_x(mm.position.x) - _drag_offset), 0.0))
		3:
			scroll -= (mm.position.x - _pan_from.x) / maxf(zoom, 0.001)
			_pan_from = mm.position
			_clamp_scroll()
			queue_redraw()
		_:
			var over := key_at(mm.position) >= 0 or mm.position.x < GUTTER
			mouse_default_cursor_shape = (Control.CURSOR_POINTING_HAND if over
					else Control.CURSOR_HSIZE)


func _scrub_to(x: float) -> void:
	time = clampf(snap_time(t_at_x(x)), 0.0, duration)
	scrubbed.emit(time)
	queue_redraw()


func _zoom_at(pos: Vector2, factor: float) -> void:
	var focus := t_at_x(pos.x)
	zoom = clampf(zoom * factor, MIN_ZOOM, MAX_ZOOM)
	scroll = focus - (pos.x - GUTTER) / zoom
	_clamp_scroll()
	queue_redraw()


func _clamp_scroll() -> void:
	var visible := maxf(size.x - GUTTER, 1.0) / maxf(zoom, 0.001)
	scroll = clampf(scroll, -0.25, maxf(duration - visible, 0.0) + 0.25)


## Fits the whole clip and every channel in view.
func frame_all() -> void:
	zoom = clampf(maxf(size.x - GUTTER, 1.0) / maxf(duration, 0.05), MIN_ZOOM, MAX_ZOOM)
	scroll = 0.0
	queue_redraw()
