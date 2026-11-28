extends Control

## "* ONLINE": host a match or join a friend's, then the lobby.
##
## Connect page: your name, the host's address and the port, HOST or JOIN.
## Lobby page: who is here and what they picked; your fighter and team; and,
## for the host, the rules (mode, area, bots, difficulty, limits) and START.
## Setting BOTS to 0 in DEATHMATCH is a straight 1v1 (or a free-for-all of
## friends only). Everything here goes through Net (scripts/net/Net.gd).

const UTStyle := preload("res://scripts/ui/ut_style.gd")
const MapList := preload("res://scripts/map_list.gd")

const MODE_STEPS: Array[StringName] = [&"deathmatch", &"capture_points", &"payload"]
const MODE_NAMES: Dictionary = {
	&"deathmatch": "DEATHMATCH",
	&"capture_points": "CAPTURE POINTS",
	&"payload": "PAYLOAD",
}
const BOT_STEPS: Array[int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
const KILL_STEPS: Array[int] = [5, 10, 15, 20, 25, 30, 40, 50]
const TIME_STEPS: Array[int] = [3, 5, 8, 10, 15, 20, 30]
const TEAM_NAMES := ["AUTO", "BLUE", "RED"]

var _connect_page: Control = null
var _lobby_page: Control = null
var _name_edit: LineEdit = null
var _addr_edit: LineEdit = null
var _port_edit: LineEdit = null
var _status: Label = null
var _host_button: Button = null

var _lobby_title: Label = null
var _address_line: Label = null
var _players_box: VBoxContainer = null
var _rules_box: VBoxContainer = null
var _rule_rows: Dictionary = {}
var _rules_text: Label = null
var _fighter_row: Button = null
var _team_row: Button = null
var _start: Button = null
var _waiting: Label = null
var _lobby_status: Label = null

var _class_names: Array[String] = []
var _class_index: int = 0
var _team_pick: int = -1

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	InputManager.set_mouse_capture(false)
	for cd in GameManager.available_classes:
		_class_names.append(String(cd.class_display_name))
	_class_index = maxi(_class_names.find(Settings.net_class), 0)
	_build()
	Net.lobby_changed.connect(_refresh_lobby)
	Net.connected_to_host.connect(_on_connected)
	Net.connection_failed.connect(_on_failed)
	Net.session_ended.connect(_on_session_ended)
	Net.status.connect(func(t: String) -> void: _set_status(t))
	Net.match_starting.connect(_on_match_starting)
	if Net.is_online() and (Net.is_host() or Net.my_id != 0):
		_show_lobby()
	else:
		_show_connect()

func _exit_tree() -> void:
	for pair in [[Net.lobby_changed, _refresh_lobby], [Net.connected_to_host, _on_connected],
			[Net.connection_failed, _on_failed], [Net.session_ended, _on_session_ended],
			[Net.match_starting, _on_match_starting]]:
		if (pair[0] as Signal).is_connected(pair[1]):
			(pair[0] as Signal).disconnect(pair[1])

# ------------------------------------------------------------------ build

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UTStyle.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_connect_page = _build_connect()
	add_child(_connect_page)
	_lobby_page = _build_lobby()
	add_child(_lobby_page)

func _page() -> VBoxContainer:
	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 48
	root.offset_right = -48
	root.offset_top = 28
	root.offset_bottom = -28
	root.add_theme_constant_override("separation", 12)
	return root

func _edit(text: String, max_len: int) -> LineEdit:
	var e := LineEdit.new()
	e.text = text
	e.max_length = max_len
	e.custom_minimum_size = Vector2(360, 0)
	e.add_theme_font_override("font", UTStyle.font())
	UTStyle.font_size(e, UTStyle.TEXT_BODY)
	e.add_theme_stylebox_override("normal", UTStyle.box(UTStyle.DIM, UTStyle.BLACK, 2, 6))
	e.add_theme_stylebox_override("focus", UTStyle.box(UTStyle.HP_YELLOW, UTStyle.BLACK, 2, 6))
	return e

func _field(col: VBoxContainer, title: String, edit: LineEdit) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	var l := UTStyle.label(title, UTStyle.TEXT_BODY, UTStyle.WHITE)
	l.custom_minimum_size = Vector2(160, 0)
	row.add_child(l)
	row.add_child(edit)
	col.add_child(row)

func _button(text: String, size: int, cb: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 40)
	UTStyle.soul_button(b, text, size)
	b.pressed.connect(cb)
	return b

func _build_connect() -> Control:
	var root := _page()
	root.add_child(UTStyle.label("* ONLINE.", UTStyle.TEXT_HEADING, UTStyle.WHITE))
	root.add_child(UTStyle.label("* Fight your friends. One of you hosts; the rest join with the host's address.",
		UTStyle.TEXT_BODY, UTStyle.DIM))
	var form := VBoxContainer.new()
	form.add_theme_constant_override("separation", 10)
	root.add_child(form)
	_name_edit = _edit(Settings.player_name, 12)
	_field(form, "YOUR NAME", _name_edit)
	_addr_edit = _edit(Settings.net_address, 64)
	_addr_edit.placeholder_text = "the host's IP, e.g. 192.168.1.20"
	_field(form, "HOST ADDRESS", _addr_edit)
	_port_edit = _edit(str(Settings.net_port), 5)
	_field(form, "PORT", _port_edit)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 8)
	root.add_child(gap)
	var buttons := VBoxContainer.new()
	buttons.add_theme_constant_override("separation", 2)
	root.add_child(buttons)
	_host_button = _button("HOST A MATCH", UTStyle.TEXT_MENU, _on_host)
	buttons.add_child(_host_button)
	buttons.add_child(_button("JOIN THE HOST ABOVE", UTStyle.TEXT_MENU, _on_join))
	buttons.add_child(_button("BACK", UTStyle.TEXT_MENU, _on_back))

	_status = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.HP_YELLOW)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_status)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(spacer)
	var help := UTStyle.panel(UTStyle.DIM, 2, 12)
	root.add_child(help)
	var help_text := UTStyle.label(
		"* Same network (LAN, same Wi-Fi): join with the host's local address, shown in their lobby.\n" +
		"* Over the internet: the host forwards UDP port %d on their router and shares their public IP, " % Settings.net_port +
		"or everyone joins the same Tailscale / ZeroTier network and uses that address.\n" +
		"* Up to %d players. The host's game runs the match, so the host should have the best connection." % Net.MAX_PLAYERS,
		UTStyle.TEXT_SMALL, UTStyle.DIM)
	help_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.add_child(help_text)
	return root

func _build_lobby() -> Control:
	var root := _page()
	_lobby_title = UTStyle.label("* LOBBY.", UTStyle.TEXT_HEADING, UTStyle.WHITE)
	root.add_child(_lobby_title)
	_address_line = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.HP_YELLOW)
	_address_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_address_line)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 28)
	root.add_child(body)

	# left: players + your pick
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(440, 0)
	left.add_theme_constant_override("separation", 6)
	body.add_child(left)
	left.add_child(UTStyle.label("PLAYERS", UTStyle.TEXT_BODY, UTStyle.HP_YELLOW))
	var pbox := UTStyle.panel(UTStyle.WHITE, 3, 12)
	pbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(pbox)
	_players_box = VBoxContainer.new()
	_players_box.add_theme_constant_override("separation", 4)
	pbox.add_child(_players_box)
	left.add_child(UTStyle.label("YOU   (LEFT / RIGHT or click to change)", UTStyle.TEXT_SMALL, UTStyle.HP_YELLOW))
	_fighter_row = _button("", UTStyle.TEXT_ITEM, _step_mine.bind("fighter", 1))
	_fighter_row.gui_input.connect(_row_input.bind("fighter", true))
	left.add_child(_fighter_row)
	_team_row = _button("", UTStyle.TEXT_ITEM, _step_mine.bind("team", 1))
	_team_row.gui_input.connect(_row_input.bind("team", true))
	left.add_child(_team_row)

	# right: rules
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 4)
	body.add_child(right)
	right.add_child(UTStyle.label("RULES", UTStyle.TEXT_BODY, UTStyle.HP_YELLOW))
	_rules_box = VBoxContainer.new()
	_rules_box.add_theme_constant_override("separation", 2)
	right.add_child(_rules_box)
	for key in ["mode", "map", "bots", "difficulty", "kills", "time"]:
		var b := _button("", UTStyle.TEXT_ITEM, _step_rule.bind(key, 1))
		b.custom_minimum_size = Vector2(0, 32)
		b.gui_input.connect(_row_input.bind(key, false))
		_rules_box.add_child(b)
		_rule_rows[key] = b
	_rules_box.add_child(_button("1V1 SETUP  (deathmatch, no bots)", UTStyle.TEXT_ITEM, _one_v_one))
	_rules_text = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.WHITE)
	_rules_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_rules_text)
	var hint := UTStyle.label("* BOTS 0 in DEATHMATCH is a straight 1v1, or a brawl of friends only. " +
			"Bots fill the teams in CAPTURE POINTS and PAYLOAD.", UTStyle.TEXT_SMALL, UTStyle.DIM)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(hint)

	_lobby_status = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.HP_YELLOW)
	_lobby_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_lobby_status)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 30)
	root.add_child(bottom)
	bottom.add_child(_button("LEAVE", UTStyle.TEXT_SUBTITLE, _on_leave))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(spacer)
	_waiting = UTStyle.label("* Waiting for the host to start...", UTStyle.TEXT_BODY, UTStyle.DIM)
	bottom.add_child(_waiting)
	_start = _button("START", UTStyle.TEXT_SUBTITLE, _on_start)
	bottom.add_child(_start)
	return root

# ------------------------------------------------------------------ pages

func _show_connect() -> void:
	_connect_page.visible = true
	_lobby_page.visible = false
	_host_button.grab_focus()

func _show_lobby() -> void:
	_connect_page.visible = false
	_lobby_page.visible = true
	# Your saved pick goes to the host as you arrive.
	Net.set_my_pick(_my_class(), _team_pick)
	_refresh_lobby()
	if Net.is_host():
		_start.grab_focus()
	else:
		_fighter_row.grab_focus()

func _set_status(t: String) -> void:
	if _status != null:
		_status.text = t
	if _lobby_status != null:
		_lobby_status.text = t

func _save_connect_fields() -> bool:
	Settings.player_name = _name_edit.text
	Settings.net_address = _addr_edit.text.strip_edges()
	var port := int(_port_edit.text)
	if port < 1024 or port > 65535:
		_set_status("* The port must be a number from 1024 to 65535.")
		return false
	Settings.net_port = port
	Settings.save_settings()
	return true

func _on_host() -> void:
	if not _save_connect_fields():
		return
	var err := Net.host_game(Settings.net_port, Settings.player_name)
	if err != OK:
		_set_status("* Couldn't open port %d (%s). Is another game using it?" % [Settings.net_port, error_string(err)])
		return
	_set_status("")
	_show_lobby()

func _on_join() -> void:
	if not _save_connect_fields():
		return
	if Settings.net_address.is_empty():
		_set_status("* Type the host's address first.")
		return
	var err := Net.join_game(Settings.net_address, Settings.net_port, Settings.player_name)
	if err != OK:
		_set_status("* Couldn't start the connection (%s)." % error_string(err))

func _on_connected() -> void:
	_set_status("")
	_show_lobby()
	if Net.match_live:
		_set_status("* A match is running. You'll drop in as soon as it loads.")

func _on_failed(reason: String) -> void:
	_show_connect()
	_set_status(reason)

func _on_session_ended(reason: String) -> void:
	if not is_inside_tree():
		return
	_show_connect()
	_set_status(reason)

func _on_back() -> void:
	Net.leave(false)
	UIManager.show_main_menu()

func _on_leave() -> void:
	Net.leave(false)
	_show_connect()
	_set_status("* You left the lobby.")

func _on_match_starting() -> void:
	InputManager.set_mouse_capture(true)
	if UIManager.current_menu == self:
		UIManager.current_menu = null
	queue_free()

func _on_start() -> void:
	if not Net.is_host():
		return
	Settings.save_settings()
	var cd = GameManager.get_class_data(StringName(_my_class())) if _my_class() != "" else GameManager.available_classes.pick_random()
	Net.host_start_match(cd)

# ------------------------------------------------------------------ lobby

func _my_class() -> String:
	if _class_names.is_empty():
		return ""
	return _class_names[clampi(_class_index, 0, _class_names.size() - 1)]

func _refresh_lobby() -> void:
	if _lobby_page == null or not _lobby_page.visible:
		return
	var host := Net.is_host()
	_lobby_title.text = "* LOBBY.   %d / %d" % [Net.players.size(), Net.MAX_PLAYERS]
	if host:
		var addrs := Net.local_addresses()
		var addr_text := "  or  ".join(addrs) if not addrs.is_empty() else "your IP address"
		_address_line.text = "* Friends join with  %s  port %d" % [addr_text, Settings.net_port]
	else:
		_address_line.text = "* Connected to %s." % Net.host_address

	for c in _players_box.get_children():
		c.queue_free()
	var team_mode := String(Net.lobby.get("mode", "deathmatch")) != "deathmatch"
	var plan := Net.team_plan() if team_mode else {}
	var ids := Net.players.keys()
	ids.sort()
	for id in ids:
		var p: Dictionary = Net.players[id]
		var cls := String(p.get("class", ""))
		var line := "%s%s   %s" % [String(p.get("name", "???")), "  (HOST)" if int(id) == 1 else "",
				cls.to_upper() if cls != "" else "RANDOM"]
		var color := UTStyle.WHITE
		if team_mode:
			var t := int(plan.get(id, -1))
			line += "   %s%s" % ["BLUE" if t == 0 else "RED", "" if int(p.get("team", -1)) >= 0 else " (auto)"]
			color = Color(0.45, 0.7, 1.0) if t == 0 else Color(1.0, 0.45, 0.45)
		if int(id) == Net.my_id:
			line = "> " + line
		_players_box.add_child(UTStyle.label(line, UTStyle.TEXT_ITEM, color))

	UTStyle.set_soul_text(_fighter_row, "FIGHTER   < %s >" % _my_class().to_upper())
	_team_row.visible = team_mode
	UTStyle.set_soul_text(_team_row, "TEAM      < %s >" % TEAM_NAMES[_team_pick + 1])

	_rules_box.visible = host
	_rules_text.visible = not host
	if host:
		_refresh_rule_rows()
	else:
		var m := MapList.get_map(StringName(String(Net.lobby.get("map", "ruins"))))
		var mode := StringName(String(Net.lobby.get("mode", "deathmatch")))
		var text := "* MODE: %s\n* AREA: %s\n* BOTS: %d (%s)" % [MODE_NAMES.get(mode, "DEATHMATCH"), m.get("name", "?"),
				int(Net.lobby.get("bots", 0)), Settings.difficulty_name(int(Net.lobby.get("difficulty", 1)))]
		if mode == &"deathmatch":
			text += "\n* KILL LIMIT: %d" % int(Net.lobby.get("kills", 15))
		text += "\n* TIME LIMIT: %d MIN" % int(Net.lobby.get("time", 10))
		_rules_text.text = text
	_start.visible = host
	_waiting.visible = not host
	if not host:
		_waiting.text = "* A match is running - loading in..." if Net.match_live else "* Waiting for the host to start..."

func _refresh_rule_rows() -> void:
	var m := MapList.get_map(Settings.map_id)
	UTStyle.set_soul_text(_rule_rows["mode"], "MODE        < %s >" % MODE_NAMES.get(Settings.game_mode, "DEATHMATCH"))
	UTStyle.set_soul_text(_rule_rows["map"], "AREA        < %s >" % String(m.get("name", "?")))
	UTStyle.set_soul_text(_rule_rows["bots"], "BOTS        < %d >" % Settings.bot_count)
	UTStyle.set_soul_text(_rule_rows["difficulty"], "DIFFICULTY  < %s >" % Settings.difficulty_name())
	UTStyle.set_soul_text(_rule_rows["kills"], "KILL LIMIT  < %d >" % Settings.kill_limit)
	_rule_rows["kills"].visible = Settings.game_mode == &"deathmatch"
	UTStyle.set_soul_text(_rule_rows["time"], "TIME LIMIT  < %d MIN >" % Settings.time_limit_minutes)

func _row_input(event: InputEvent, key: String, mine: bool) -> void:
	var dir := 0
	if event.is_action_pressed(&"ui_left"):
		dir = -1
	elif event.is_action_pressed(&"ui_right"):
		dir = 1
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		dir = -1
	if dir == 0:
		return
	if mine:
		_step_mine(key, dir)
	else:
		_step_rule(key, dir)
	accept_event()

func _step_mine(key: String, dir: int) -> void:
	match key:
		"fighter":
			if not _class_names.is_empty():
				_class_index = wrapi(_class_index + dir, 0, _class_names.size())
		"team":
			_team_pick = wrapi(_team_pick + 1 + dir, 0, 3) - 1
	AudioManager.blip("move", -14.0)
	Settings.net_class = _my_class()
	Settings.save_settings()
	Net.set_my_pick(_my_class(), _team_pick)
	_refresh_lobby()

func _cycle(steps: Array[int], value: int, dir: int) -> int:
	var idx := steps.find(value)
	if idx < 0:
		idx = 0
	return steps[wrapi(idx + dir, 0, steps.size())]

func _step_rule(key: String, dir: int) -> void:
	if not Net.is_host():
		return
	match key:
		"mode":
			var idx := maxi(MODE_STEPS.find(Settings.game_mode), 0)
			Settings.game_mode = MODE_STEPS[wrapi(idx + dir, 0, MODE_STEPS.size())]
			if not MapList.supports(Settings.map_id, Settings.game_mode):
				var options := MapList.maps_for(Settings.game_mode)
				if not options.is_empty():
					Settings.map_id = options[0]["id"]
		"map":
			var options := MapList.maps_for(Settings.game_mode)
			if options.is_empty():
				options.assign(MapList.all())
			var idx := 0
			for i in options.size():
				if options[i]["id"] == Settings.map_id:
					idx = i
			Settings.map_id = options[wrapi(idx + dir, 0, options.size())]["id"]
		"bots":
			Settings.bot_count = _cycle(BOT_STEPS, Settings.bot_count, dir)
		"difficulty":
			Settings.bot_difficulty = wrapi(Settings.bot_difficulty + dir, 0, 3)
		"kills":
			Settings.kill_limit = _cycle(KILL_STEPS, Settings.kill_limit, dir)
		"time":
			Settings.time_limit_minutes = _cycle(TIME_STEPS, Settings.time_limit_minutes, dir)
	AudioManager.blip("move", -14.0)
	Settings.save_settings()
	Net.host_update_lobby()
	_refresh_lobby()

func _one_v_one() -> void:
	if not Net.is_host():
		return
	Settings.game_mode = &"deathmatch"
	if not MapList.supports(Settings.map_id, Settings.game_mode):
		var options := MapList.maps_for(Settings.game_mode)
		if not options.is_empty():
			Settings.map_id = options[0]["id"]
	Settings.bot_count = 0
	Settings.save_settings()
	Net.host_update_lobby()
	_refresh_lobby()
	_set_status("* 1v1: deathmatch, no bots. First to the kill limit.")

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		if _lobby_page.visible:
			_on_leave()
		else:
			_on_back()
		get_viewport().set_input_as_handled()
