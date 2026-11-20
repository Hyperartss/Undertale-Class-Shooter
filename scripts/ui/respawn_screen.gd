extends Control

## Shown while the local player is dead: the screen dims, "GAME OVER" style,
## with Asgore's line from the real thing, and you're back in a few seconds.

const UTStyle := preload("res://scripts/ui/ut_style.gd")

const LINES: Array[String] = [
	"* You cannot give up just yet...",
	"* Stay determined...",
	"* Don't lose hope!",
	"* Our fate rests upon you...",
]

var total_time: float = 3.0
var timer: float = 0.0
var _title: Label = null
var _killer: Label = null
var _count: Label = null
var _hint: Label = null
var _line: Label = null
var _line_text: String = ""
var _chars: float = 0.0
var _bg: ColorRect = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg = ColorRect.new()
	_bg.color = Color(0, 0, 0, 0)
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bg)
	var col := VBoxContainer.new()
	col.set_anchors_preset(Control.PRESET_CENTER)
	col.offset_left = -360
	col.offset_right = 360
	col.offset_top = -140
	col.offset_bottom = 140
	col.add_theme_constant_override("separation", 16)
	add_child(col)
	_title = UTStyle.label("GAME OVER", UTStyle.TEXT_DISPLAY, UTStyle.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_title)
	_killer = UTStyle.label("", UTStyle.TEXT_ITEM, UTStyle.RED, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_killer)
	_line = UTStyle.label("", UTStyle.TEXT_ITEM, UTStyle.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_line)
	_count = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.DIM, HORIZONTAL_ALIGNMENT_CENTER)
	col.add_child(_count)
	if GameManager.can_change_class():
		_hint = UTStyle.label("* Press F to change fighter.", UTStyle.TEXT_BODY, UTStyle.DIM,
			HORIZONTAL_ALIGNMENT_CENTER)
		col.add_child(_hint)
	_line_text = LINES.pick_random()
	var lp = GameManager.local_player
	if lp != null and is_instance_valid(lp) and lp.last_damage_source != null and is_instance_valid(lp.last_damage_source) \
			and lp.last_damage_source != lp:
		_killer.text = "%s struck you down." % String(lp.last_damage_source.display_name)
	modulate.a = 0.0
	create_tween().tween_property(self, "modulate:a", 1.0, 0.5)

func start_countdown(time: float) -> void:
	total_time = time
	timer = time

func _process(delta: float) -> void:
	timer -= delta
	_bg.color.a = minf(_bg.color.a + delta * 1.5, 0.75)
	if _chars < _line_text.length():
		_chars += delta * 30.0
		_line.text = _line_text.substr(0, int(_chars))
	_count.text = "Respawning in %d..." % maxi(int(ceil(timer)), 0)
	if timer <= 0.0:
		_on_respawn()

func _on_respawn() -> void:
	if GameManager.local_player and is_instance_valid(GameManager.local_player) and GameManager.local_player.is_dead:
		GameManager.local_player.request_respawn()
	if GameManager.is_match_running():
		InputManager.set_mouse_capture(true)
	queue_free()
