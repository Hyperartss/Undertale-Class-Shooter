extends CanvasLayer

## In-match HUD, laid out like an Undertale battle:
##
##   bottom left   NAME   LV n   HP [yellow/red bar] cur / max   (+ shield)
##   bottom centre three orange ability boxes (M1 / M2 / Q) with cooldowns
##   top centre    match clock and the kill race
##   top right     kill feed ("* SANS  >  PAPYRUS")
##   centre        crosshair + hitmarker, kill / item messages in a text box
##   TAB           full scoreboard
##
## LV is your LOVE - it goes up with every kill. Built entirely in code; the
## scene is just a CanvasLayer with this script.

const UTStyle := preload("res://scripts/ui/ut_style.gd")
const MapList := preload("res://scripts/map_list.gd")

var current_class_data: ClassData = null
var scoreboard_entries: Dictionary = {}
var _player = null

## widgets
var name_label: Label = null
var lv_label: Label = null
var health_bar: ProgressBar = null
var health_text: Label = null
var shield_bar: ProgressBar = null
var shield_text: Label = null
## DETERMINATION meter (pays for secondary/special abilities).
var soul_bar: ProgressBar = null
var soul_text: Label = null
var _team_badge: Label = null
## Objective HUD: the mode line above the clock and the score under it.
var _score_line: Label = null
var _objective_line: Label = null
var _abilities: Dictionary = {}        # "primary" -> {box, fill, key, name, timer}
var _clock: Label = null
var _race: Label = null
var _kill_feed: VBoxContainer = null
var _crosshair: Control = null
var _hitmarker: Control = null
var _hit_alpha: float = 0.0
var _hit_kill: bool = false
var _message_box: PanelContainer = null
var _message_label: Label = null
## Skill check bar (Chara's 9999, Undyne's spear flurry).
var _skill_panel: PanelContainer = null
var _skill_label: Label = null
var _skill_bar: Control = null
var _sc_pos: float = 0.0
var _sc_zone: float = 0.5
var _sc_width: float = 0.2
var _sc_hit: int = 0
var _sc_hits: int = 0
var _message_text: String = ""
var _message_chars: float = 0.0
var _message_hold: float = 0.0
var _vignette: ColorRect = null
var _vignette_alpha: float = 0.0
var _status: Label = null
var _scoreboard: PanelContainer = null
var _score_list: VBoxContainer = null
var _fps: Label = null
var damage_indicators: Control = null
var _low_pulse: float = 0.0
## Big centre call-out (countdown, FIGHT!, OVERTIME, first blood).
var _banner: Label = null
var _banner_hold: float = 0.0
var _banner_age: float = 0.0
## Announcer lines wait their turn instead of overwriting each other.
var _message_queue: Array = []
## Quake-style readouts: speed while bunnyhopping, and powerup timers.
var _speed: Label = null
var _powerups: Label = null
var _power_refresh: float = 0.0

func _ready() -> void:
	layer = 5
	_build()
	if GameManager.local_player:
		_bind_player(GameManager.local_player)
	GameManager.entity_spawned.connect(_on_entity_spawned)
	GameManager.entity_died.connect(_on_entity_died)
	GameManager.score_updated.connect(_on_score_updated)
	GameManager.team_score_updated.connect(_on_team_score_updated)
	GameManager.objective_message.connect(_on_objective_message)
	GameManager.banner.connect(_on_banner)
	_ensure_scoreboard_action()

# ------------------------------------------------------------------ build

func _build() -> void:
	var root := Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_vignette = ColorRect.new()
	_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette.color = Color(1, 0, 0, 0)
	var vmat := ShaderMaterial.new()
	var vsh := Shader.new()
	vsh.code = """shader_type canvas_item;
uniform float strength = 0.0;
void fragment() {
	vec2 d = UV - vec2(0.5);
	float edge = smoothstep(0.25, 0.75, length(d * vec2(1.0, 0.8)) * 1.3);
	COLOR = vec4(0.9, 0.0, 0.0, edge * strength);
}"""
	vmat.shader = vsh
	_vignette.material = vmat
	root.add_child(_vignette)

	damage_indicators = Control.new()
	damage_indicators.name = "DamageIndicators"
	damage_indicators.set_anchors_preset(Control.PRESET_FULL_RECT)
	damage_indicators.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(damage_indicators)

	# --- crosshair + hitmarker
	_crosshair = Control.new()
	_crosshair.name = "Crosshair"
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.draw.connect(_draw_crosshair)
	root.add_child(_crosshair)
	_hitmarker = Control.new()
	_hitmarker.set_anchors_preset(Control.PRESET_CENTER)
	_hitmarker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hitmarker.draw.connect(_draw_hitmarker)
	root.add_child(_hitmarker)

	# --- bottom-left: the battle stat line, on a dark strip so it reads on snow
	var stat_panel := PanelContainer.new()
	stat_panel.name = "HealthContainer"
	stat_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	stat_panel.offset_left = 24
	stat_panel.offset_top = -70
	stat_panel.offset_bottom = -24
	stat_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var strip := StyleBoxFlat.new()
	strip.bg_color = Color(0, 0, 0, 0.6)
	strip.set_content_margin_all(8)
	strip.content_margin_left = 14
	strip.content_margin_right = 14
	stat_panel.add_theme_stylebox_override("panel", strip)
	root.add_child(stat_panel)
	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 18)
	stat_panel.add_child(stats)
	name_label = UTStyle.label("FRISK", UTStyle.TEXT_ITEM, UTStyle.WHITE)
	stats.add_child(name_label)
	_team_badge = UTStyle.label("", UTStyle.TEXT_SMALL, UTStyle.WHITE)
	_team_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	stats.add_child(_team_badge)
	lv_label = UTStyle.label("LV 1", UTStyle.TEXT_ITEM, UTStyle.WHITE)
	stats.add_child(lv_label)
	stats.add_child(UTStyle.label("HP", UTStyle.TEXT_SMALL, UTStyle.WHITE))
	var bars := VBoxContainer.new()
	bars.add_theme_constant_override("separation", 2)
	bars.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	stats.add_child(bars)
	health_bar = ProgressBar.new()
	health_bar.custom_minimum_size = Vector2(200, 24)
	health_bar.show_percentage = false
	UTStyle.style_hp_bar(health_bar)
	bars.add_child(health_bar)
	shield_bar = ProgressBar.new()
	shield_bar.custom_minimum_size = Vector2(200, 7)
	shield_bar.visible = false
	UTStyle.style_bar(shield_bar, UTStyle.SHIELD_CYAN, Color(0.05, 0.2, 0.25))
	bars.add_child(shield_bar)
	soul_bar = ProgressBar.new()
	soul_bar.custom_minimum_size = Vector2(200, 6)
	soul_bar.max_value = 100.0
	soul_bar.value = 100.0
	UTStyle.style_bar(soul_bar, Color(1.0, 0.32, 0.32), Color(0.28, 0.04, 0.04))
	bars.add_child(soul_bar)
	health_text = UTStyle.label("100 / 100", UTStyle.TEXT_ITEM, UTStyle.WHITE)
	stats.add_child(health_text)
	shield_text = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.SHIELD_CYAN)
	stats.add_child(shield_text)
	soul_text = UTStyle.label("DT 100", UTStyle.TEXT_SMALL, Color(1.0, 0.45, 0.45))
	stats.add_child(soul_text)

	_status = UTStyle.label("", UTStyle.TEXT_SMALL, UTStyle.HP_YELLOW)
	_status.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_status.offset_left = 32
	# Kept clear of the ability bar (which starts at the centre minus 330), so a
	# long status line wraps upward instead of running under the buttons.
	_status.offset_right = 300
	_status.offset_top = -92
	_status.offset_bottom = -68
	_status.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_status)

	# --- bottom-centre: ability buttons
	var abil := HBoxContainer.new()
	abil.name = "CooldownContainer"
	abil.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	abil.offset_top = -132
	abil.offset_bottom = -78
	abil.offset_left = -330
	abil.offset_right = 330
	abil.alignment = BoxContainer.ALIGNMENT_CENTER
	abil.add_theme_constant_override("separation", 14)
	root.add_child(abil)
	for slot in [["primary", "M1"], ["secondary", "M2"], ["special", "Q"]]:
		_abilities[slot[0]] = _make_ability_box(abil, slot[1])

	# --- top-centre: clock + race
	var top := VBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_CENTER_TOP)
	top.offset_left = -430
	top.offset_right = 430
	top.offset_top = 14
	top.add_theme_constant_override("separation", 0)
	root.add_child(top)
	_score_line = UTStyle.label("", UTStyle.TEXT_ITEM, UTStyle.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	top.add_child(_score_line)
	_clock = UTStyle.label("10:00", UTStyle.TEXT_SUBTITLE, UTStyle.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	top.add_child(_clock)
	_race = UTStyle.label("", UTStyle.TEXT_SMALL, Color(0.85, 0.85, 0.85), HORIZONTAL_ALIGNMENT_CENTER)
	top.add_child(_race)
	_objective_line = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.HP_YELLOW, HORIZONTAL_ALIGNMENT_CENTER)
	_objective_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top.add_child(_objective_line)

	# --- top-right: kill feed
	_kill_feed = VBoxContainer.new()
	_kill_feed.name = "KillFeed"
	_kill_feed.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_kill_feed.offset_left = -420
	_kill_feed.offset_right = -24
	_kill_feed.offset_top = 18
	_kill_feed.alignment = BoxContainer.ALIGNMENT_BEGIN
	root.add_child(_kill_feed)

	# --- message box (items, kills)
	_message_box = UTStyle.panel(UTStyle.WHITE, 4, 12)
	_message_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_message_box.offset_left = -300
	_message_box.offset_right = 300
	_message_box.offset_top = -230
	_message_box.offset_bottom = -160
	_message_box.visible = false
	root.add_child(_message_box)
	_message_label = UTStyle.label("", UTStyle.TEXT_ITEM, UTStyle.WHITE)
	_message_box.add_child(_message_label)

	# --- skill check bar (drawn while a QTE is active)
	_skill_panel = UTStyle.panel(UTStyle.HP_YELLOW, 4, 10)
	_skill_panel.name = "SkillCheck"
	_skill_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_skill_panel.offset_left = -260
	_skill_panel.offset_right = 260
	_skill_panel.offset_top = -300
	_skill_panel.offset_bottom = -215
	_skill_panel.visible = false
	root.add_child(_skill_panel)
	var sc_col := VBoxContainer.new()
	_skill_panel.add_child(sc_col)
	_skill_label = UTStyle.label("PRESS SPACE!", UTStyle.TEXT_ITEM, UTStyle.HP_YELLOW, HORIZONTAL_ALIGNMENT_CENTER)
	sc_col.add_child(_skill_label)
	_skill_bar = Control.new()
	_skill_bar.custom_minimum_size = Vector2(480, 44)
	_skill_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_skill_bar.draw.connect(_draw_skill_bar)
	sc_col.add_child(_skill_bar)

	# --- scoreboard (TAB)
	_scoreboard = UTStyle.panel(UTStyle.WHITE, 4, 18)
	_scoreboard.name = "Scoreboard"
	_scoreboard.set_anchors_preset(Control.PRESET_CENTER)
	_scoreboard.offset_left = -360
	_scoreboard.offset_right = 360
	_scoreboard.offset_top = -220
	_scoreboard.offset_bottom = 220
	_scoreboard.visible = false
	root.add_child(_scoreboard)
	var sb_col := VBoxContainer.new()
	_scoreboard.add_child(sb_col)
	var m: Dictionary = MapList.get_map(Settings.map_id)
	var title := "* %s" % m["name"]
	if GameManager.mode != null and is_instance_valid(GameManager.mode):
		title += "   -   %s" % GameManager.mode.mode_title()
	sb_col.add_child(UTStyle.label(title, UTStyle.TEXT_SUBTITLE, m["color"]))
	_score_list = VBoxContainer.new()
	_score_list.name = "ScoreboardList"
	sb_col.add_child(_score_list)

	# --- centre banner
	_banner = UTStyle.label("", UTStyle.TEXT_VICTORY, UTStyle.HP_YELLOW, HORIZONTAL_ALIGNMENT_CENTER)
	_banner.name = "Banner"
	# Map names and mode titles can be long, so the banner wraps instead of
	# running off both sides of the screen.
	_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_banner.set_anchors_preset(Control.PRESET_CENTER)
	_banner.offset_left = -520
	_banner.offset_right = 520
	_banner.offset_top = -210
	_banner.offset_bottom = -70
	_banner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.visible = false
	root.add_child(_banner)

	# --- speed readout, just under the crosshair
	_speed = UTStyle.label("", UTStyle.TEXT_SMALL, UTStyle.SHIELD_CYAN, HORIZONTAL_ALIGNMENT_CENTER)
	_speed.name = "Speed"
	_speed.set_anchors_preset(Control.PRESET_CENTER)
	_speed.offset_left = -120
	_speed.offset_right = 120
	_speed.offset_top = 34
	_speed.offset_bottom = 56
	_speed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_speed)

	# --- powerup timers, left edge
	_powerups = UTStyle.label("", UTStyle.TEXT_SMALL, UTStyle.WHITE)
	_powerups.name = "PowerupTimers"
	_powerups.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	_powerups.offset_left = 24
	_powerups.offset_right = 360
	_powerups.offset_top = -60
	_powerups.offset_bottom = 60
	_powerups.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_powerups)

	_fps = UTStyle.label("", UTStyle.TEXT_HINT, UTStyle.DIM)
	_fps.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_fps.offset_left = 10
	_fps.offset_top = 8
	root.add_child(_fps)
	_outline_labels(root)

## Every HUD label gets a black outline so it reads over any map.
func _outline_labels(n: Node) -> void:
	if n is Label:
		(n as Label).add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
		(n as Label).add_theme_constant_override("outline_size", 6)
	for c in n.get_children():
		_outline_labels(c)

func _make_ability_box(parent: Control, key: String) -> Dictionary:
	var box := PanelContainer.new()
	box.custom_minimum_size = Vector2(200, 54)
	box.add_theme_stylebox_override("panel", UTStyle.box(UTStyle.BUTTON_ORANGE, UTStyle.BLACK, 3, 0))
	parent.add_child(box)
	var stack := Control.new()
	stack.clip_contents = true
	box.add_child(stack)
	var fill := ColorRect.new()
	fill.color = Color(0.35, 0.18, 0.05, 1.0)
	fill.set_anchors_preset(Control.PRESET_FULL_RECT)
	fill.anchor_right = 0.0
	stack.add_child(fill)
	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 10
	row.offset_right = -8
	row.add_theme_constant_override("separation", 8)
	stack.add_child(row)
	var key_l := UTStyle.label(key, UTStyle.TEXT_BODY, UTStyle.BUTTON_ORANGE)
	key_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(key_l)
	var name_l := UTStyle.label("", UTStyle.TEXT_SMALL, UTStyle.BUTTON_ORANGE)
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_l.clip_text = true
	row.add_child(name_l)
	var timer_l := UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.WHITE)
	timer_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(timer_l)
	# "ready" starts false so the first update paints the box yellow.
	return {"box": box, "fill": fill, "key": key_l, "name": name_l, "timer": timer_l, "ready": false}

func _ensure_scoreboard_action() -> void:
	if not InputMap.has_action(&"scoreboard"):
		InputMap.add_action(&"scoreboard")
		var ev := InputEventKey.new()
		ev.physical_keycode = KEY_TAB
		InputMap.action_add_event(&"scoreboard", ev)
		var pad := InputEventJoypadButton.new()
		pad.button_index = JOY_BUTTON_BACK
		InputMap.action_add_event(&"scoreboard", pad)

# ------------------------------------------------------------------ binding

func _on_entity_spawned(entity: CharacterBody3D) -> void:
	if entity != null and entity.get("is_local_player") != null and entity.is_local_player:
		_bind_player(entity)

func _bind_player(player, force: bool = false) -> void:
	if _player == player and not force:
		return
	_player = player
	current_class_data = player.class_data
	if current_class_data == null:
		# initialize() is deferred on spawn; try again next frame.
		_player = null
		call_deferred("_bind_player", player)
		return
	name_label.text = String(player.display_name if player.display_name != "" else "YOU")
	if not player.health_changed.is_connected(_on_health_changed):
		player.health_changed.connect(_on_health_changed)
	if not player.cooldown_changed.is_connected(_on_cooldown_changed):
		player.cooldown_changed.connect(_on_cooldown_changed)
	if not player.status_effect_applied.is_connected(_on_status_effect):
		player.status_effect_applied.connect(_on_status_effect)
	if player.has_signal("soul_changed") and not player.soul_changed.is_connected(_on_soul_changed):
		player.soul_changed.connect(_on_soul_changed)
	var my_team := int(player.get("team"))
	if my_team >= 0:
		_team_badge.text = GameManager.get_team_name(my_team)
		_team_badge.add_theme_color_override("font_color",
			Color(0.45, 0.7, 1.0) if my_team == 0 else Color(1.0, 0.42, 0.42))
	else:
		_team_badge.text = ""
	_on_soul_changed(player.soul_charge, 100.0)
	for slot in ["primary", "secondary", "special"]:
		var nm: String = ""
		match slot:
			"primary": nm = current_class_data.primary_attack_name
			"secondary": nm = current_class_data.secondary_name
			"special": nm = current_class_data.special_name
		_abilities[slot]["name"].text = nm.to_upper()
	_on_health_changed(player.current_hp, player.max_hp)
	_on_cooldown_changed("primary", 0.0, current_class_data.primary_cooldown)
	_on_cooldown_changed("secondary", 0.0, current_class_data.secondary_cooldown)
	_on_cooldown_changed("special", 0.0, current_class_data.special_cooldown)
	_refresh_score()

## Re-reads the class after a mid-match fighter change.
func refresh_class() -> void:
	var player = GameManager.local_player
	if player == null or not is_instance_valid(player):
		return
	_bind_player(player, true)

func _on_health_changed(current: float, max: float) -> void:
	health_bar.max_value = max
	health_bar.value = current
	health_bar.custom_minimum_size.x = clampf(max * 1.4, 120.0, 300.0)
	health_text.text = "%d / %d" % [int(ceil(current)), int(max)]
	var percent := current / max if max > 0.0 else 0.0
	health_text.add_theme_color_override("font_color", UTStyle.WHITE if percent > 0.3 else Color(1.0, 0.25, 0.25))

func _on_cooldown_changed(ability: StringName, current: float, max: float) -> void:
	var a: Dictionary = _abilities.get(String(ability), {})
	if a.is_empty():
		return
	var progress := 1.0 - (current / max) if max > 0.0 and current > 0.0 else 1.0
	var fill: ColorRect = a["fill"]
	fill.anchor_right = progress if current > 0.0 else 0.0
	var ready := current <= 0.0
	a["timer"].text = "" if ready or max < 1.0 else ("%.0f" % ceil(current))
	if ready != a["ready"]:
		a["ready"] = ready
		var c := UTStyle.HP_YELLOW if ready else UTStyle.BUTTON_ORANGE
		a["box"].add_theme_stylebox_override("panel", UTStyle.box(c, UTStyle.BLACK, 3, 0))
		a["key"].add_theme_color_override("font_color", c)
		a["name"].add_theme_color_override("font_color", c)
		if ready and String(ability) != "primary":
			AudioManager.blip("move", -20.0)

func _on_soul_changed(current: float, max_value: float) -> void:
	if soul_bar == null:
		return
	soul_bar.max_value = maxf(max_value, 1.0)
	soul_bar.value = current
	var full := current >= max_value - 0.5
	soul_text.text = "DT %d" % int(round(current))
	soul_text.add_theme_color_override("font_color",
		Color(1.0, 0.55, 0.45) if full else Color(0.72, 0.55, 0.55))

func _on_team_score_updated(_blue: int, _red: int) -> void:
	_refresh_score()

func _on_objective_message(text: String, color: Color) -> void:
	# Queue behind whatever is on screen; drop the oldest if they pile up.
	if _message_box.visible:
		_message_queue.append([text, color])
		while _message_queue.size() > 3:
			_message_queue.pop_front()
		return
	show_message(text, 2.0)
	_message_label.add_theme_color_override("font_color", color)

func _on_banner(text: String, color: Color, hold: float) -> void:
	_banner.text = text
	_banner.add_theme_color_override("font_color", color)
	UTStyle.font_size(_banner, UTStyle.TEXT_TITLE if text.length() <= 2 else UTStyle.TEXT_VICTORY)
	_banner.visible = true
	_banner.modulate.a = 1.0
	_banner_hold = hold
	_banner_age = 0.0

func _update_banner(delta: float) -> void:
	if not _banner.visible:
		return
	_banner_age += delta
	# A quick punch-in, then a fade once the hold is over.
	var punch := 1.0 + 0.35 * maxf(1.0 - _banner_age * 6.0, 0.0)
	_banner.pivot_offset = _banner.size * 0.5
	_banner.scale = Vector2(punch, punch)
	if _banner_age > _banner_hold:
		_banner.modulate.a = maxf(1.0 - (_banner_age - _banner_hold) * 3.0, 0.0)
		if _banner.modulate.a <= 0.0:
			_banner.visible = false

func _update_quake_readouts(delta: float, p) -> void:
	# Speed only shows while you are actually faster than a run.
	var text := ""
	if p != null and is_instance_valid(p) and not p.is_dead and p.has_method(&"horizontal_speed"):
		var run: float = p.run_speed()
		var hs: float = p.horizontal_speed()
		if hs > run * 1.08 and p.dash_timer <= 0.0:
			text = "SPEED %d%%" % int(round(hs / maxf(run, 0.1) * 100.0))
	_speed.text = text
	_power_refresh -= delta
	if _power_refresh > 0.0:
		return
	_power_refresh = 0.25
	var lines: Array[String] = []
	for item in get_tree().get_nodes_in_group(&"powerups"):
		if not is_instance_valid(item):
			continue
		var wait: float = item.time_until_available()
		var item_name := String(item.get_info()["name"]).to_upper()
		lines.append("* %s  %s" % [item_name, "READY" if wait <= 0.0 else "%d" % int(ceil(wait))])
	_powerups.text = "\n".join(lines)

func _on_status_effect(effect_type: StringName, value: float, _duration: float) -> void:
	match effect_type:
		"shield":
			shield_bar.max_value = maxf(value, 1.0)
			shield_bar.value = value
			shield_bar.visible = value > 0.0

# ------------------------------------------------------------------ per frame

func _process(delta: float) -> void:
	var p = _player
	if p == null or not is_instance_valid(p):
		_skill_panel.visible = false
	if p != null and is_instance_valid(p):
		# shield + buffs
		shield_bar.visible = p.shield_amount > 0.0
		if shield_bar.visible:
			shield_bar.value = p.shield_amount
		shield_text.text = ("+%d" % int(p.shield_amount)) if p.shield_amount > 0.0 else ""
		var buffs: Array[String] = []
		if p.damage_boost_timer > 0.0:
			buffs.append("ATK x%.1f %ds" % [p.damage_boost_multiplier, ceil(p.damage_boost_timer)])
		if p.speed_boost_timer > 0.0:
			buffs.append("SPD x%.1f %ds" % [p.speed_multiplier, ceil(p.speed_boost_timer)])
		if p.invuln_timer > 0.0 and not p.is_dead:
			buffs.append("* (You feel protected.)")
		if p.has_method("get_kit_status"):
			var kit_text: String = p.get_kit_status()
			if kit_text != "":
				buffs.append(kit_text)
		_status.text = "   ".join(buffs)

		# Skill check bar: read straight off the player's state.
		var sc: Dictionary = p.skill_check
		var sc_active: bool = bool(sc.get("active", false)) and not p.is_dead
		_skill_panel.visible = sc_active
		if sc_active:
			_sc_pos = float(sc.get("pos", 0.0))
			_sc_zone = float(sc.get("zone", 0.5))
			_sc_width = float(sc.get("width", 0.2))
			_sc_hit = int(sc.get("hit", 0))
			_sc_hits = int(sc.get("hits", 1))
			_skill_label.text = "PRESS SPACE!  (%d/%d)" % [_sc_hit + 1, _sc_hits]
			_skill_bar.queue_redraw()
		else:
			_skill_panel.visible = false

		# DETERMINATION readout + ability affordability.
		_on_soul_changed(p.soul_charge, 100.0)
		for slot in ["secondary", "special"]:
			var a: Dictionary = _abilities.get(slot, {})
			if a.is_empty():
				continue
			var need: float = 25.0 if slot == "secondary" else 75.0
			if a["ready"] and p.soul_charge < need - 0.5 and p.skill_check.is_empty():
				a["timer"].text = "%d DT" % int(need)
				a["name"].add_theme_color_override("font_color", UTStyle.DIM)
			else:
				a["name"].add_theme_color_override("font_color",
					UTStyle.HP_YELLOW if a["ready"] else UTStyle.BUTTON_ORANGE)

		# low HP heartbeat
		var frac: float = p.current_hp / maxf(p.max_hp, 1.0)
		if frac < 0.3 and not p.is_dead:
			_low_pulse += delta * 5.0
			_vignette_alpha = maxf(_vignette_alpha, 0.25 + 0.15 * sin(_low_pulse))
		_crosshair.visible = not p.is_dead
	_vignette_alpha = maxf(_vignette_alpha - delta * 1.6, 0.0)
	(_vignette.material as ShaderMaterial).set_shader_parameter(&"strength", _vignette_alpha)

	_update_banner(delta)
	_update_quake_readouts(delta, p)

	var left := GameManager.get_time_left()
	if GameManager.overtime:
		_clock.text = "OVERTIME"
	else:
		_clock.text = "%d:%02d" % [int(left) / 60, int(left) % 60]
	_clock.add_theme_color_override("font_color", UTStyle.WHITE if left > 30.0 else UTStyle.RED)
	var mode = GameManager.mode
	if mode != null and is_instance_valid(mode):
		_objective_line.text = mode.status_text()
		var score_text: String = mode.score_text()
		_score_line.text = score_text
		_score_line.visible = score_text != ""
	else:
		_objective_line.text = ""
		_score_line.visible = false

	if _hit_alpha > 0.0:
		_hit_alpha = maxf(_hit_alpha - delta * 4.0, 0.0)
		_hitmarker.queue_redraw()

	# typewriter message box
	if _message_box.visible:
		if _message_chars < _message_text.length():
			var before := int(_message_chars)
			_message_chars += delta * 45.0
			if int(_message_chars) != before and int(_message_chars) % 2 == 0:
				AudioManager.blip("type", -24.0)
			_message_label.text = _message_text.substr(0, int(_message_chars))
		else:
			_message_hold -= delta
			if _message_hold <= 0.0:
				_message_box.visible = false
				if not _message_queue.is_empty():
					var next: Array = _message_queue.pop_front()
					show_message(String(next[0]), 1.7)
					_message_label.add_theme_color_override("font_color", next[1])

	var show_board := InputMap.has_action(&"scoreboard") and Input.is_action_pressed(&"scoreboard")
	if show_board and not _scoreboard.visible:
		update_scoreboard(GameManager.get_scoreboard())
	_scoreboard.visible = show_board

	_fps.visible = Settings.show_fps
	if _fps.visible:
		_fps.text = "FPS %d" % Engine.get_frames_per_second()

# ------------------------------------------------------------------ crosshair

func _draw_crosshair() -> void:
	var c := Color(1, 1, 1, 0.9)
	var g := 5.0
	var l := 7.0
	_crosshair.draw_rect(Rect2(-1, -g - l, 2, l), c)
	_crosshair.draw_rect(Rect2(-1, g, 2, l), c)
	_crosshair.draw_rect(Rect2(-g - l, -1, l, 2), c)
	_crosshair.draw_rect(Rect2(g, -1, l, 2), c)
	_crosshair.draw_rect(Rect2(-1, -1, 2, 2), c)

func _draw_skill_bar() -> void:
	var w: float = _skill_bar.size.x
	var h: float = _skill_bar.size.y
	_skill_bar.draw_rect(Rect2(0, 0, w, h), Color(0, 0, 0, 1))
	_skill_bar.draw_rect(Rect2(2, 2, w - 4, h - 4), Color(0.1, 0.1, 0.1, 1))
	var zone_x: float = (_sc_zone - _sc_width * 0.5) * w
	_skill_bar.draw_rect(Rect2(zone_x, 4, _sc_width * w, h - 8), Color(0.2, 0.9, 0.3, 0.85))
	var cx: float = clampf(_sc_pos, 0.0, 1.0) * w
	_skill_bar.draw_rect(Rect2(cx - 3, 0, 6, h), Color(1, 1, 1, 1))

func _draw_hitmarker() -> void:
	if _hit_alpha <= 0.0:
		return
	var col := Color(1, 0.15, 0.15, _hit_alpha) if _hit_kill else Color(1, 1, 1, _hit_alpha)
	for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		_hitmarker.draw_line(d * 7.0, d * 15.0, col, 3.0)

func show_hitmarker(kill: bool = false) -> void:
	_hit_alpha = 1.0
	_hit_kill = kill
	_hitmarker.queue_redraw()

# ------------------------------------------------------------------ events

func flash_hurt(fraction: float) -> void:
	_vignette_alpha = clampf(_vignette_alpha + 0.35 + fraction * 1.5, 0.0, 0.85)

func show_message(text: String, hold: float = 1.6) -> void:
	_message_text = text
	_message_chars = 0.0
	_message_hold = hold
	_message_label.text = ""
	_message_label.add_theme_color_override("font_color", UTStyle.WHITE)
	_message_box.visible = true

func _on_entity_died(victim_id: int, killer_id: int) -> void:
	var victim := GameManager.get_entity_name(victim_id)
	var vcol: Color = _entity_color(victim_id)
	if killer_id == -1 or killer_id == victim_id:
		add_kill_feed("", victim, "", Color.WHITE, vcol)
	else:
		var tag := "DOMINATION" if GameManager.is_dominating(killer_id, victim_id) else ""
		add_kill_feed(GameManager.get_entity_name(killer_id), victim, tag, _entity_color(killer_id), vcol)
	var lp = GameManager.local_player
	if lp != null and is_instance_valid(lp):
		var lid: int = lp.get_instance_id()
		if killer_id == lid and victim_id != lid:
			show_hitmarker(true)
			AudioManager.blip("kill", -10.0)
			var kills: int = GameManager.scoreboard[lid].kills if GameManager.scoreboard.has(lid) else 0
			show_message("* You defeated %s.\n* Your LOVE increased. (LV %d)" % [victim, kills + 1], 1.4)
	_refresh_score()

func _on_score_updated(_id: int, _kills: int, _deaths: int) -> void:
	_refresh_score()

func _entity_color(id: int) -> Color:
	if GameManager.scoreboard.has(id):
		var c = GameManager.scoreboard[id].get("color", Color.WHITE)
		return c if c is Color and c.get_luminance() > 0.25 else Color.WHITE
	return Color.WHITE

func _refresh_score() -> void:
	var lp = GameManager.local_player
	var my_kills := 0
	if lp != null and is_instance_valid(lp) and GameManager.scoreboard.has(lp.get_instance_id()):
		my_kills = GameManager.scoreboard[lp.get_instance_id()].kills
	lv_label.text = "LV %d" % (my_kills + 1)
	if GameManager.is_team_mode():
		var team_name := "-"
		if lp != null and is_instance_valid(lp):
			team_name = GameManager.get_team_name(int(lp.get("team")))
		_race.text = "YOU ARE %s" % team_name
		return
	var leader_name := "-"
	var leader_kills := 0
	for id in GameManager.scoreboard:
		var e: Dictionary = GameManager.scoreboard[id]
		if e.kills > leader_kills:
			leader_kills = e.kills
			leader_name = String(e.get("name", "???"))
	_race.text = "YOU %d   -   FIRST TO %d   -   LEADER %s %d" % [my_kills, GameManager.target_kills,
			leader_name, leader_kills]

# ------------------------------------------------------------------ API kept for UIManager

func update_health(current: float, max: float) -> void:
	_on_health_changed(current, max)

func update_cooldowns(primary_cd: float, primary_max: float, secondary_cd: float, secondary_max: float, special_cd: float, special_max: float) -> void:
	_on_cooldown_changed("primary", primary_cd, primary_max)
	_on_cooldown_changed("secondary", secondary_cd, secondary_max)
	_on_cooldown_changed("special", special_cd, special_max)

func update_ammo(_current: int, _max: int) -> void:
	pass

func update_scoreboard(scoreboard: Dictionary) -> void:
	for child in _score_list.get_children():
		child.queue_free()
	var team_mode := GameManager.is_team_mode()
	if team_mode:
		_score_list.add_child(_score_row("NAME", "TEAM", "FIGHTER", "KILLS", "DEATHS", UTStyle.HP_YELLOW))
	else:
		_score_list.add_child(_score_row("NAME", "", "FIGHTER", "KILLS", "DEATHS", UTStyle.HP_YELLOW))
	# Teams are read the same way the fighter rings are: cyan is your side,
	# orange-red is the other one. Team identity is still spelled out.
	var lp = GameManager.local_player
	var my_team := int(lp.get("team")) if lp != null and is_instance_valid(lp) and lp.get("team") != null else -1
	var sorted_entries := []
	for id in scoreboard:
		sorted_entries.append(scoreboard[id])
	sorted_entries.sort_custom(func(a, b): return a.kills > b.kills or (a.kills == b.kills and a.deaths < b.deaths))
	for entry in sorted_entries:
		var is_me: bool = entry.get("entity") == GameManager.local_player
		var team_name := ""
		var team_color := UTStyle.WHITE
		if team_mode:
			var t := int(entry.get("team", -1))
			team_name = GameManager.get_team_name(t)
			team_color = UTStyle.ALLY if t == my_team and my_team >= 0 else UTStyle.ENEMY
		var row := _score_row(String(entry.get("name", "???")), team_name,
				String(entry.class_name).to_upper(), str(entry.kills), str(entry.deaths),
				UTStyle.HP_YELLOW if is_me else UTStyle.WHITE, team_color)
		_score_list.add_child(row)

func _score_row(a: String, b: String, c: String, d: String, e: String, color: Color,
		team_color: Color = UTStyle.WHITE) -> HBoxContainer:
	var row := HBoxContainer.new()
	var widths := [200, 80, 150, 80, 80]
	var texts := [a, b, c, d, e]
	for i in 5:
		var l := UTStyle.label(texts[i], UTStyle.TEXT_ITEM, color)
		if i == 1:
			l.add_theme_color_override("font_color", team_color)
		l.custom_minimum_size = Vector2(widths[i], 0)
		row.add_child(l)
	return row

func add_kill_feed(killer_name: String, victim_name: String, tag: String,
		killer_color: Color = Color.WHITE, victim_color: Color = Color.WHITE) -> void:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 10)
	if killer_name != "":
		row.add_child(UTStyle.label("* " + killer_name, UTStyle.TEXT_BODY, killer_color))
		row.add_child(UTStyle.label("♥>", UTStyle.TEXT_BODY, UTStyle.RED))
	else:
		row.add_child(UTStyle.label("*", UTStyle.TEXT_BODY, UTStyle.WHITE))
	row.add_child(UTStyle.label(victim_name, UTStyle.TEXT_BODY, victim_color))
	if tag != "":
		row.add_child(UTStyle.label("[%s]" % tag, UTStyle.TEXT_HINT, UTStyle.RED))
	_kill_feed.add_child(row)
	_outline_labels(row)
	while _kill_feed.get_child_count() > 6:
		var old := _kill_feed.get_child(0)
		_kill_feed.remove_child(old)
		old.queue_free()
	var tween := create_tween()
	tween.tween_property(row, "modulate:a", 0.0, 1.0).set_delay(5.0)
	tween.tween_callback(row.queue_free)

func show_damage_indicator(direction: Vector3) -> void:
	# A red wedge at the screen edge pointing toward whoever hit you.
	var p = _player
	if p == null or not is_instance_valid(p):
		return
	var cam: Camera3D = p.get_viewport().get_camera_3d() if p.is_inside_tree() else null
	var angle := 0.0
	if cam != null:
		var to_src := -direction
		var fwd := -cam.global_basis.z
		fwd.y = 0.0
		to_src.y = 0.0
		if fwd.length() > 0.01 and to_src.length() > 0.01:
			angle = fwd.normalized().signed_angle_to(to_src.normalized(), Vector3.UP)
	var indicator := Polygon2D.new()
	indicator.polygon = PackedVector2Array([Vector2(0, -22), Vector2(-16, 10), Vector2(16, 10)])
	indicator.color = Color(1.0, 0.15, 0.15, 0.85)
	var vp := damage_indicators.get_viewport_rect().size
	indicator.position = vp * 0.5 + Vector2(sin(-angle), -cos(-angle)) * minf(vp.x, vp.y) * 0.32
	indicator.rotation = -angle
	damage_indicators.add_child(indicator)
	var tween := create_tween()
	tween.tween_property(indicator, "modulate:a", 0.0, 0.7)
	tween.tween_callback(indicator.queue_free)

func show_heal_effect(amount: float) -> void:
	if amount <= 0.0:
		return
	var label := UTStyle.label("+%d HP" % int(amount), UTStyle.TEXT_SUBTITLE, Color(0.3, 1.0, 0.3), HORIZONTAL_ALIGNMENT_CENTER)
	label.set_anchors_preset(Control.PRESET_CENTER)
	label.offset_left = -100
	label.offset_right = 100
	label.offset_top = 40
	label.offset_bottom = 80
	get_node("Root").add_child(label)
	var tween := create_tween()
	tween.tween_property(label, "offset_top", 0.0, 0.9)
	tween.parallel().tween_property(label, "modulate:a", 0.0, 0.9).set_delay(0.3)
	tween.tween_callback(label.queue_free)
	AudioManager.blip("heal", -12.0)
