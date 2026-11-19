@tool
extends Control
## Clickable joint handles drawn over the 3D preview of tools/anim_editor.gd.
##
## One dot per body part, placed where that joint is on screen. Click a dot to
## select the part; drag it to turn the part. The editor owns the data: this
## control only draws the dots and answers "which one is under the cursor".

const RADIUS := 6.0
const HIT := 13.0
const IDLE := Color(1.0, 1.0, 1.0, 0.55)
const EDGE := Color(0.0, 0.0, 0.0, 0.7)
const HOT := Color(0.96, 0.63, 0.22)

## [{pos: Vector2, part: int, name: String}]
var points: Array = []
var selected: int = -1
var hovered: int = -1
var show_handles: bool = true


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Index (into the editor's part list) of the handle under [param at], or -1.
func pick(at: Vector2) -> int:
	if not show_handles:
		return -1
	var best := -1
	var best_d := HIT
	for p in points:
		var d: float = (p["pos"] as Vector2).distance_to(at)
		if d < best_d:
			best_d = d
			best = int(p["part"])
	return best


func _draw() -> void:
	if not show_handles:
		return
	var font := get_theme_default_font()
	for p in points:
		var part := int(p["part"])
		var pos: Vector2 = p["pos"]
		var is_selected := part == selected
		var is_hover := part == hovered
		var r := RADIUS + (2.5 if is_selected else (1.5 if is_hover else 0.0))
		draw_circle(pos, r + 1.5, EDGE)
		draw_circle(pos, r, HOT if is_selected else (Color.WHITE if is_hover else IDLE))
		if (is_selected or is_hover) and font != null:
			var text := String(p.get("name", ""))
			var at := pos + Vector2(12.0, 4.0)
			draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, EDGE)
			draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
					HOT if is_selected else Color.WHITE)
