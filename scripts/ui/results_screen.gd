extends Control

const UTStyle := preload("res://scripts/ui/ut_style.gd")
## GAME OVER lettering, cut from replacementassets/sprites/gmaeover.png.
const GAME_OVER_ART := "res://assets/ui/game_over.png"

var _game_over_art: TextureRect = null

@onready var winner_text: Label = get_node("CenterContainer/Panel/VBoxContainer/WinnerText")
@onready var scoreboard_list: VBoxContainer = get_node("CenterContainer/Panel/VBoxContainer/ScoreboardContainer/ScoreboardList")
@onready var rematch_button: Button = get_node("CenterContainer/Panel/VBoxContainer/ButtonContainer/RematchButton")
@onready var menu_button: Button = get_node("CenterContainer/Panel/VBoxContainer/ButtonContainer/MenuButton")

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# The match track stops so the win/lose jingle is heard on its own.
	AudioManager.stop_music()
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
			UTStyle.style_label(l, UTStyle.TEXT_ITEM, UTStyle.HP_YELLOW)
	var rt := get_node_or_null(^"CenterContainer/Panel/VBoxContainer/ResultTitle") as Label
	if rt != null:
		rt.text = "* THE BATTLE IS OVER."
	var w := winner_text
	w.add_theme_font_override("font", UTStyle.font())
	UTStyle.font_size(w, UTStyle.TEXT_VICTORY)
	var sc := get_node_or_null(^"CenterContainer/Panel/VBoxContainer/ScoreboardContainer") as ScrollContainer
	if sc != null:
		sc.custom_minimum_size = Vector2(0, 260)
	# Online the host decides what happens next; a friend can only wait or go.
	UTStyle.soul_button(rematch_button, "REMATCH", UTStyle.TEXT_SUBTITLE)
	UTStyle.soul_button(menu_button, "LOBBY" if Net.is_host() else ("LEAVE" if Net.is_client() else "MAIN MENU"),
		UTStyle.TEXT_SUBTITLE)
	if Net.is_client():
		rematch_button.visible = false
		var wait := UTStyle.label("* Waiting for the host...", UTStyle.TEXT_BODY, UTStyle.DIM)
		rematch_button.get_parent().add_child(wait)
		rematch_button.get_parent().move_child(wait, 0)
		menu_button.call_deferred("grab_focus")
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
	
	var winning_team: int = GameManager.winning_team
	var local_team: int = _team_of(GameManager.local_player)
	var team_mode: bool = winning_team >= 0 or (winning_team == -1 and local_team >= 0)
	if team_mode and winning_team >= 0:
		var team_name: String = GameManager.get_team_name(winning_team)
		if local_team == winning_team:
			winner_text.text = "VICTORY!\n%s TEAM WINS" % team_name
			winner_text.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3, 1.0))
			AudioManager.play_if_present("res://assets/sounds/victory.ogg")
		else:
			winner_text.text = "DEFEAT\n%s TEAM WINS" % team_name
			winner_text.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3, 1.0))
			AudioManager.play_if_present("res://assets/sounds/defeat.ogg")
			_show_game_over_art()
	elif team_mode:
		winner_text.text = "TIME'S UP - DRAW"
		winner_text.add_theme_color_override("font_color", Color.YELLOW)
	elif winner_id == -1:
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
		_show_game_over_art()
	
	# Populate scoreboard
	for entry in sorted:
		var entry_ui = _create_entry(entry, entry.entity.get_instance_id() == winner_id)
		scoreboard_list.add_child(entry_ui)

## Puts the GAME OVER lettering above the result line, once, when the local
## player lost. Missing art is simply skipped.
func _show_game_over_art() -> void:
	if _game_over_art != null and is_instance_valid(_game_over_art):
		return
	if not ResourceLoader.exists(GAME_OVER_ART):
		return
	_game_over_art = TextureRect.new()
	_game_over_art.texture = load(GAME_OVER_ART) as Texture2D
	_game_over_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_game_over_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_game_over_art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_game_over_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_game_over_art.custom_minimum_size = Vector2(0, 120)
	var parent := winner_text.get_parent()
	parent.add_child(_game_over_art)
	parent.move_child(_game_over_art, winner_text.get_index())

func _sort_by_kills(a: Dictionary, b: Dictionary) -> int:
	return b.kills - a.kills

## Team of any entity, tolerant of stubs without a team property (tests) and
## of a missing local player.
func _team_of(entity) -> int:
	if not is_instance_valid(entity):
		return -1
	var t = entity.get("team")
	return int(t) if t != null else -1

func _create_entry(entry: Dictionary, is_winner: bool) -> HBoxContainer:
	var container = HBoxContainer.new()
	container.child_entered_tree.connect(func(n: Node) -> void:
		if n is Label:
			(n as Label).add_theme_font_override("font", UTStyle.font()))
	
	var rank_label = Label.new()
	rank_label.text = "#%d" % (scoreboard_list.get_child_count() + 1)
	rank_label.custom_minimum_size = Vector2(40, 0)
	UTStyle.font_size(rank_label, UTStyle.TEXT_BODY)
	container.add_child(rank_label)
	
	var name_label = Label.new()
	var shown_name := String(entry.get("name", entry.entity.name if entry.entity else "Unknown"))
	var team := int(entry.get("team", -1))
	if team >= 0:
		name_label.text = "[%s] %s (%s)" % [GameManager.get_team_name(team), shown_name, entry.class_name]
		name_label.add_theme_color_override("font_color",
			Color(0.45, 0.7, 1.0) if team == 0 else Color(1.0, 0.42, 0.42))
	else:
		name_label.text = "%s (%s)" % [shown_name, entry.class_name]
	UTStyle.font_size(name_label, UTStyle.TEXT_BODY)
	name_label.size_flags_horizontal = 3
	if is_winner:
		name_label.add_theme_color_override("font_color", Color.GOLD)
	if entry.entity == GameManager.local_player:
		name_label.add_theme_color_override("font_color", Color.CYAN)
	container.add_child(name_label)
	
	var kills_label = Label.new()
	kills_label.text = "K: %d" % entry.kills
	kills_label.custom_minimum_size = Vector2(60, 0)
	UTStyle.font_size(kills_label, UTStyle.TEXT_BODY)
	kills_label.horizontal_alignment = 1
	container.add_child(kills_label)
	
	var deaths_label = Label.new()
	deaths_label.text = "D: %d" % entry.deaths
	deaths_label.custom_minimum_size = Vector2(60, 0)
	UTStyle.font_size(deaths_label, UTStyle.TEXT_BODY)
	deaths_label.horizontal_alignment = 1
	container.add_child(deaths_label)
	
	var kd_label = Label.new()
	var kd = float(entry.kills) / entry.deaths if entry.deaths > 0 else float(entry.kills)
	kd_label.text = "K/D: %.2f" % kd
	kd_label.custom_minimum_size = Vector2(80, 0)
	UTStyle.font_size(kd_label, UTStyle.TEXT_BODY)
	kd_label.horizontal_alignment = 1
	container.add_child(kd_label)
	
	if is_winner:
		var crown = Label.new()
		crown.text = "♥"
		crown.add_theme_color_override("font_color", Color(1, 0, 0))
		UTStyle.font_size(crown, UTStyle.TEXT_ITEM)
		container.add_child(crown)
	
	return container

func _on_rematch() -> void:
	GameManager.rematch()
	queue_free()

func _on_menu() -> void:
	if Net.is_host():
		# Everyone back to the lobby to change the map or the rules.
		Net.host_back_to_lobby()
		GameManager.client_back_to_lobby()
		queue_free()
		return
	GameManager.return_to_main_menu()
	queue_free()
