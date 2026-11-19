@tool
extends Control
## Top-down picture of the open map, for the Map Tools panel.
##
## Solid things are drawn as footprints, spawns as team-coloured dots, capture
## points as their capture ring with the letter, and the cart route as a line
## with a mark at every corner (a cross at checkpoints). Click anything in the
## picture to select it in the 3D view and move it with the usual gizmos.
##
## It reads the same data the game does (the map's collision shapes and the
## metadata on spawns, points and route corners), so what it shows is what the
## map will play.

const Core := preload("res://addons/map_tools/map_tools_core.gd")

const BLUE_COLOR := Color(0.35, 0.62, 1.0)
const RED_COLOR := Color(1.0, 0.32, 0.32)
const ANY_COLOR := Color(0.55, 1.0, 0.55)
const NEUTRAL_COLOR := Color(0.85, 0.85, 0.9)
const ROUTE_COLOR := Color(1.0, 0.92, 0.35)
const ROLLBACK_COLOR := Color(1.0, 0.55, 0.1)

const BG := Color(0.07, 0.07, 0.09, 0.85)
const SOLID := Color(0.55, 0.62, 0.75, 0.16)
const PAD := 8.0
## How often the picture looks for moved / added things while editing.
const POLL_SECONDS := 0.25

## The map root the picture is drawn from (null when no map is open).
var root: Node = null

var _boxes: Array = []          # {rect (x/z metres), round, centre, radius}
var _marks: Array = []          # {node, p (x/z metres), kind, color, text, radius, checkpoint}
var _segments: Array = []       # {a, b, rollback} along the cart route
var _bounds := Rect2(-20.0, -20.0, 40.0, 40.0)
var _scale := 1.0
var _offset := Vector2.ZERO
var _hover: Node = null
var _poll := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	custom_minimum_size = Vector2(210, 180)
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	tooltip_text = "Top-down map - click anything to select it"
	# Only the editor needs to watch for changes; a game run draws once.
	set_process(Engine.is_editor_hint())
	_rebuild()


## Show [param r] (a map root, or null to clear the picture).
func set_root(r: Node) -> void:
	root = r
	_rebuild()


func _process(delta: float) -> void:
	if root == null or not is_instance_valid(root) or not Core.is_map(root):
		return
	_poll += delta
	if _poll >= POLL_SECONDS:
		_poll = 0.0
		_rebuild()


# ------------------------------------------------------------------ reading

func _rebuild() -> void:
	_boxes.clear()
	_marks.clear()
	_segments.clear()
	if root != null and is_instance_valid(root) and Core.is_map(root):
		_collect()
	_fit()
	queue_redraw()


func _collect() -> void:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)

	for b in Core.solid_boxes(root):
		var box: AABB = b[1]
		var round := b[2] != null
		var centre := Vector2(box.get_center().x, box.get_center().z)
		var radius := float(b[2][1]) if round else 0.0
		_boxes.append({
			"rect": Rect2(box.position.x, box.position.z, box.size.x, box.size.z),
			"round": round, "centre": centre, "radius": radius,
		})
		if round:
			lo = lo.min(centre - Vector2(radius, radius))
			hi = hi.max(centre + Vector2(radius, radius))
		else:
			lo = lo.min(Vector2(box.position.x, box.position.z))
			hi = hi.max(Vector2(box.end.x, box.end.z))

	var spawns := root.get_node_or_null(^"SpawnPoints")
	if spawns != null:
		for c in spawns.get_children():
			if not (c is Node3D):
				continue
			var p := _flat(c as Node3D)
			var team := String(c.get_meta(&"team", ""))
			_marks.append({
				"node": c, "p": p, "kind": &"spawn", "text": "", "radius": 0.0,
				"color": BLUE_COLOR if team == "blue" else (RED_COLOR if team == "red" else ANY_COLOR),
				"checkpoint": false,
			})
			lo = lo.min(p)
			hi = hi.max(p)

	var objectives := root.get_node_or_null(^"Objectives")
	if objectives != null:
		for c in objectives.get_children():
			if not c.has_meta(&"letter"):
				continue
			var p := _flat(c as Node3D)
			var radius := float(c.get_meta(&"radius", 5.5))
			var owner := String(c.get_meta(&"owner", ""))
			_marks.append({
				"node": c, "p": p, "kind": &"point", "text": String(c.get_meta(&"letter")),
				"radius": radius, "checkpoint": false,
				"color": BLUE_COLOR if owner == "blue" else (RED_COLOR if owner == "red" else NEUTRAL_COLOR),
			})
			lo = lo.min(p - Vector2(radius, radius))
			hi = hi.max(p + Vector2(radius, radius))

		var route := objectives.get_node_or_null(^"CartRoute")
		if route != null:
			var corners: Array = []
			for c in route.get_children():
				if c is Marker3D:
					corners.append(c)
			corners.sort_custom(func(a, b): return String(a.name) < String(b.name))
			for i in corners.size():
				var c: Node3D = corners[i]
				var p := _flat(c)
				var checkpoint := bool(c.get_meta(&"checkpoint", false))
				_marks.append({
					"node": c, "p": p, "kind": &"corner", "text": "", "radius": 0.0,
					"color": ROUTE_COLOR, "checkpoint": checkpoint,
				})
				lo = lo.min(p)
				hi = hi.max(p)
				if i + 1 < corners.size():
					_segments.append({
						"a": p, "b": _flat(corners[i + 1]),
						"rollback": bool(c.get_meta(&"rollback", false)),
					})

	if lo.x == INF:
		_bounds = Rect2(-20.0, -20.0, 40.0, 40.0)
	else:
		_bounds = Rect2(lo, hi - lo).grow(2.0)


## A node's position on the picture's plane (world x/z).
func _flat(n: Node3D) -> Vector2:
	return Vector2(n.global_position.x, n.global_position.z)


# ------------------------------------------------------------------ layout

## Fit the whole map into the control, keeping its shape.
func _fit() -> void:
	var b := _bounds
	var avail := Vector2(maxf(size.x - PAD * 2.0, 8.0), maxf(size.y - PAD * 2.0, 8.0))
	_scale = minf(avail.x / maxf(b.size.x, 0.1), avail.y / maxf(b.size.y, 0.1))
	_offset = size * 0.5 - b.get_center() * _scale


func _to2d(p: Vector2) -> Vector2:
	return p * _scale + _offset


# ------------------------------------------------------------------ drawing

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	_fit()
	if not (root != null and is_instance_valid(root) and Core.is_map(root)):
		_text("No map open", Vector2(size.x * 0.5, size.y * 0.5), Color(1, 1, 1, 0.45), 11, true)
		return

	for b in _boxes:
		if b["round"]:
			draw_circle(_to2d(b["centre"]), maxf(float(b["radius"]) * _scale, 1.0), SOLID)
			continue
		var tl := _to2d(b["rect"].position)
		var br := _to2d(b["rect"].end)
		if br.x - tl.x >= 0.05 and br.y - tl.y >= 0.05:
			draw_rect(Rect2(tl, br - tl), SOLID, true)

	for s in _segments:
		draw_line(_to2d(s["a"]), _to2d(s["b"]), ROLLBACK_COLOR if s["rollback"] else ROUTE_COLOR, 1.5, true)

	for m in _marks:
		var p := _to2d(m["p"])
		match m["kind"]:
			&"point":
				draw_arc(p, maxf(float(m["radius"]) * _scale, 3.0), 0.0, TAU, 32, m["color"], 1.5, true)
				_text(String(m["text"]), p, m["color"], 11, true)
			&"corner":
				var half := Vector2(2.5, 2.5)
				draw_rect(Rect2(p - half, half * 2.0), m["color"], true)
				if m["checkpoint"]:
					draw_line(p - Vector2(5, 0), p + Vector2(5, 0), Color.WHITE, 1.0)
					draw_line(p - Vector2(0, 5), p + Vector2(0, 5), Color.WHITE, 1.0)
			_:
				draw_circle(p, 2.5, m["color"])

	# Whatever the mouse is over, ringed in white.
	for m in _marks:
		if m["node"] == _hover:
			draw_arc(_to2d(m["p"]), 7.0, 0.0, TAU, 20, Color.WHITE, 1.0, true)
			break


func _text(text: String, at: Vector2, color: Color, font_size: int, centred: bool) -> void:
	var font := get_theme_default_font()
	if font == null or text == "":
		return
	var size_px := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var pos := at + Vector2(-size_px.x * 0.5 if centred else 0.0, font_size * 0.38)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


# ------------------------------------------------------------------ clicking

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var i := _mark_at(event.position)
		_hover = _marks[i]["node"] if i >= 0 else null
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if i >= 0 else Control.CURSOR_ARROW
		queue_redraw()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var i := _mark_at(event.position)
		if i >= 0:
			_select(_marks[i]["node"])
			accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT and _hover != null:
		_hover = null
		queue_redraw()


## The marker under [param at], if any. A capture point can be picked anywhere
## inside its ring, not only on the letter.
func _mark_at(at: Vector2) -> int:
	_fit()
	var best := -1
	var best_d := 10.0
	for i in _marks.size():
		var m: Dictionary = _marks[i]
		var d := _to2d(m["p"]).distance_to(at)
		if m["kind"] == &"point":
			d = maxf(d - maxf(float(m["radius"]) * _scale, 0.0), 0.0)
		if d < best_d:
			best_d = d
			best = i
	return best


func _select(node: Node) -> void:
	if not Engine.is_editor_hint() or node == null or not is_instance_valid(node):
		return
	var selection := EditorInterface.get_selection()
	if selection == null:
		return
	selection.clear()
	selection.add_node(node)
