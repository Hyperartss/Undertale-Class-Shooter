extends Control

const UTStyle := preload("res://scripts/ui/ut_style.gd")

@onready var winner_text: Label = get_node("CenterContainer/Panel/VBoxContainer/WinnerText")
@onready var scoreboard_list: VBoxContainer = get_node("CenterContainer/Panel/VBoxContainer/ScoreboardContainer/ScoreboardList")
@onready var rematch_button: Button = get_node("CenterContainer/Panel/VBoxContainer/ButtonContainer/RematchButton")
@onready var menu_button: Button = get_node("CenterContainer/Panel/VBoxContainer/ButtonContainer/MenuButton")

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	rematch_button.pressed.connect(_on_rematch.bind())
	menu_button.pressed.connect(_on_menu.bind())
	InputManager.set_mouse_capture(false)
	_apply_style()

## Undertale look over the scene's layout (node paths stay the same).
func _apply_style() -> void:
	var bg := get_node_or_null(^"Background") as ColorRect
	if bg != null:
		bg.color = Color(0, 0, 0, 0.85)
	var panel := get_node_or_null(^"CenterContainer/Panel") as PanelContainer
	if panel != null:
		panel.add_theme_stylebox_override("panel", UTStyle.box(UTStyle.WHITE, UTStyle.BLACK, 4, 24))
		panel.custom_minimum_size = Vector2(760, 0)
	for path in ["CenterContainer/Panel/VBoxContainer/ResultTitle", "CenterContainer/Panel/VBoxContainer/ScoreboardTitle"]:
		var l := get_node_or_null(NodePath(path)) as Label
		if l != null:
			UTStyle.style_label(l, 22, UTStyle.HP_YELLOW)
	var rt := get_node_or_null(^"CenterContainer/Panel/VBoxContainer/ResultTitle") as Label
	if rt != null:
		rt.text = "* THE BATTLE IS OVER."
	var w := winner_text
	w.add_theme_font_override("font", UTStyle.font())
	w.add_theme_font_size_override("font_size", 44)
	var sc := get_node_or_null(^"CenterContainer/Panel/VBoxContainer/ScoreboardContainer") as ScrollContainer
	if sc != null:
		sc.custom_minimum_size = Vector2(0, 260)
	UTStyle.soul_button(rematch_button, "REMATCH", 26)
	UTStyle.soul_button(menu_button, "MAIN MENU", 26)
	rematch_button.custom_minimum_size = Vector2(240, 44)
	menu_button.custom_minimum_size = Vector2(240, 44)
	rematch_button.call_deferred("grab_focus")

func set_data(scoreboard: Dictionary, winner_id: int) -> void:
	var winner_name = "Unknown"
	var is_local_winner = false
	
	# Sort by kills
	var sorted = []
	for id in scoreboard:
		sorted.append(scoreboard[id])
	sorted.sort_custom(_sort_by_kills)
	
	# Find winner
	for entry in sorted:
		if entry.entity and entry.entity.get_instance_id() == winner_id:
			winner_name = String(entry.get("name", entry.entity.name))
			if entry.entity == GameManager.local_player:
				is_local_winner = true
			break
	
	if winner_id == -1:
		winner_text.text = "TIME'S UP - NO WINNER"
		winner_text.add_theme_color_override("font_color", Color.YELLOW)
	elif is_local_winner:
		winner_text.text = "VICTORY!"
		winner_text.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3, 1.0))
		AudioManager.play_if_present("res://assets/sounds/victory.ogg")
	else:
		winner_text.text = "DEFEAT - %s WON" % winner_name
		winner_text.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3, 1.0))
		AudioManager.play_if_present("res://assets/sounds/defeat.ogg")
	
	# Populate scoreboard
	for entry in sorted:
		var entry_ui = _create_entry(entry, entry.entity.get_instance_id() == winner_id)
		scoreboard_list.add_child(entry_ui)

func _sort_by_kills(a: Dictionary, b: Dictionary) -> int:
	return b.kills - a.kills

func _create_entry(entry: Dictionary, is_winner: bool) -> HBoxContainer:
	var container = HBoxContainer.new()
	container.child_entered_tree.connect(func(n: Node) -> void:
		if n is Label:
			(n as Label).add_theme_font_override("font", UTStyle.font()))
	
	var rank_label = Label.new()
	rank_label.text = "#%d" % (scoreboard_list.get_child_count() + 1)
	rank_label.custom_minimum_size = Vector2(40, 0)
	rank_label.add_theme_font_size_override("font_size", 18)
	container.add_child(rank_label)
	
	var name_label = Label.new()
	var shown_name := String(entry.get("name", entry.entity.name if entry.entity else "Unknown"))
	name_label.text = "%s (%s)" % [shown_name, entry.class_name]
	name_label.add_theme_font_size_override("font_size", 18)
	name_label.size_flags_horizontal = 3
	if is_winner:
		name_label.add_theme_color_override("font_color", Color.GOLD)
	if entry.entity == GameManager.local_player:
		name_label.add_theme_color_override("font_color", Color.CYAN)
	container.add_child(name_label)
	
	var kills_label = Label.new()
	kills_label.text = "K: %d" % entry.kills
	kills_label.custom_minimum_size = Vector2(60, 0)
	kills_label.add_theme_font_size_override("font_size", 18)
	kills_label.horizontal_alignment = 1
	container.add_child(kills_label)
	
	var deaths_label = Label.new()
	deaths_label.text = "D: %d" % entry.deaths
	deaths_label.custom_minimum_size = Vector2(60, 0)
	deaths_label.add_theme_font_size_override("font_size", 18)
	deaths_label.horizontal_alignment = 1
	container.add_child(deaths_label)
	
	var kd_label = Label.new()
	var kd = float(entry.kills) / entry.deaths if entry.deaths > 0 else float(entry.kills)
	kd_label.text = "K/D: %.2f" % kd
	kd_label.custom_minimum_size = Vector2(80, 0)
	kd_label.add_theme_font_size_override("font_size", 18)
	kd_label.horizontal_alignment = 1
	container.add_child(kd_label)
	
	if is_winner:
		var crown = Label.new()
		crown.text = "♥"
		crown.add_theme_color_override("font_color", Color(1, 0, 0))
		crown.add_theme_font_size_override("font_size", 24)
		container.add_child(crown)
	
	return container

func _on_rematch() -> void:
	GameManager.rematch()
	queue_free()

func _on_menu() -> void:
	GameManager.return_to_main_menu()
	queue_free()