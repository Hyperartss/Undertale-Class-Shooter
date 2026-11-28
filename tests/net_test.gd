extends Node

## Online play, end to end, with two real game processes talking over ENet on
## this machine. Run it as the client; it starts the host itself:
##
##   godot --headless --path . res://tests/net_test.tscn
##
## The host (same scene with --role=host) runs the match with one bot and pokes
## the remote fighter (damage, a kill); this side plays that remote fighter
## through its own keyboard input and checks what it sees. The host writes its
## own findings to a file this side reads at the end.

var _role := "client"
var _port := 0
var _fails: Array[String] = []
var _passes := 0
var _host_pid := -1
var _result_path := ""
## "deathmatch": join in the lobby, play, get hurt, die, respawn, leave.
## "payload": join a match that is already running, on the other team, and
## watch the host push the cart.
var _scenario := "deathmatch"

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--role="):
			_role = a.substr(7)
		elif a.begins_with("--port="):
			_port = int(a.substr(7))
		elif a.begins_with("--out="):
			_result_path = a.substr(6)
		elif a.begins_with("--scenario="):
			_scenario = a.substr(11)
	if _port == 0:
		_port = 25000 + randi() % 2000
	if _result_path == "":
		_result_path = OS.get_cache_dir().path_join("utpvp_net_host_%d.txt" % _port)
	GameManager.prematch_seconds = 0.0
	Settings.game_mode = &"deathmatch"
	Settings.map_id = &"ruins"
	Settings.bot_count = 1
	Settings.kill_limit = 50
	Settings.time_limit_minutes = 10
	if _scenario == "payload":
		Settings.game_mode = &"payload"
		Settings.map_id = &"snowdin_delivery"
		Settings.bot_count = 0
	if _role == "host":
		if _scenario == "payload":
			_run_host_payload()
		else:
			_run_host()
	else:
		_run_client()

func check(ok: bool, what: String) -> void:
	if ok:
		_passes += 1
		print("[PASS] ", what)
	else:
		_fails.append(what)
		print("[FAIL] ", what)

func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout

## Waits until [param cond] is true or [param timeout] runs out.
func until(cond: Callable, timeout: float) -> bool:
	var left := timeout
	while left > 0.0:
		if cond.call():
			return true
		await get_tree().process_frame
		left -= get_process_delta_time()
	return cond.call()

# ==================================================================== host

var _host_lines: Array[String] = []

func hcheck(ok: bool, what: String) -> void:
	_host_lines.append(("PASS " if ok else "FAIL ") + what)
	print("[HOST %s] %s" % ["PASS" if ok else "FAIL", what])

func _remote():
	for e in GameManager.all_entities:
		if is_instance_valid(e) and int(e.get("net_peer")) != 0:
			return e
	return null

func _run_host() -> void:
	Settings.net_class = "Frisk"
	var err := Net.host_game(_port, "HOSTY")
	if err != OK:
		hcheck(false, "host opens port %d (%s)" % [_port, error_string(err)])
		_finish_host()
		return
	var joined := await until(func() -> bool: return Net.players.size() >= 2, 30.0)
	hcheck(joined, "a friend joins the lobby")
	if not joined:
		_finish_host()
		return
	var pid: int = Net.players.keys().filter(func(k): return int(k) != 1)[0]
	await until(func() -> bool: return String(Net.players[pid].get("class", "")) != "", 5.0)
	hcheck(String(Net.players[pid].get("class", "")) == "Toriel", "the friend's pick reaches the host (%s)" % Net.players[pid].get("class", ""))
	Net.host_start_match(GameManager.get_class_data(&"Frisk"))
	var spawned := await until(func() -> bool: return _remote() != null, 20.0)
	hcheck(spawned, "the friend gets a fighter on the host")
	if not spawned:
		_finish_host()
		return
	var r = _remote()
	await until(func() -> bool: return r.class_data != null, 3.0)
	hcheck(r.class_data != null and String(r.class_data.class_display_name) == "Toriel", "the friend plays the fighter they picked")
	hcheck(GameManager.all_entities.size() == 3, "host + friend + 1 bot in the match (%d)" % GameManager.all_entities.size())
	await until(func() -> bool: return bool(Net.players[pid].get("loaded", false)), 30.0)
	hcheck(bool(Net.players[pid].get("loaded", false)), "the friend finished loading")
	var start: Vector3 = r.global_position
	# The client walks forward and fires during these seconds.
	var moved := await until(func() -> bool: return is_instance_valid(r) and r.global_position.distance_to(start) > 1.5, 12.0)
	hcheck(moved, "the friend's keys move their fighter on the host (%.1f m)" % (r.global_position.distance_to(start) if is_instance_valid(r) else -1.0))
	var cast := await until(func() -> bool: return is_instance_valid(r) and not r.primary_ready, 10.0)
	hcheck(cast, "the friend's attack button fires on the host")
	await wait(1.0)
	# Damage, then a kill, dealt by the host's fighter.
	r.invuln_timer = 0.0
	var before: float = r.current_hp
	r.take_damage(30.0, GameManager.local_player)
	hcheck(r.current_hp < before, "host-side damage lands on the friend")
	await wait(2.0)
	r.invuln_timer = 0.0
	r.take_damage(9999.0, GameManager.local_player)
	hcheck(r.is_dead, "the friend dies on the host")
	var sb = GameManager.scoreboard.get(GameManager.local_player.get_instance_id())
	hcheck(sb != null and int(sb.kills) >= 1, "the kill is scored for the host")
	var back := await until(func() -> bool: return is_instance_valid(r) and not r.is_dead, 12.0)
	hcheck(back, "the friend respawns from their own screen")
	# The client leaves; their fighter should go with them.
	var left := await until(func() -> bool: return _remote() == null, 40.0)
	hcheck(left, "a friend who leaves takes their fighter with them")
	hcheck(GameManager.all_entities.size() == 2, "host + bot remain (%d)" % GameManager.all_entities.size())
	_finish_host()

func _finish_host() -> void:
	var f := FileAccess.open(_result_path, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_host_lines))
		f.close()
	Net.leave(false)
	get_tree().quit(0)

# ================================================================== client

func _run_client() -> void:
	if FileAccess.file_exists(_result_path):
		DirAccess.remove_absolute(_result_path)
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "res://tests/net_test.tscn",
			"--", "--role=host", "--port=%d" % _port, "--out=%s" % _result_path, "--scenario=%s" % _scenario]
	_host_pid = OS.create_process(OS.get_executable_path(), args)
	check(_host_pid > 0, "host process starts")
	await wait(2.5)
	Settings.net_class = "Toriel"
	var connected := false
	for attempt in 6:
		Net.join_game("127.0.0.1", _port, "FRIEND")
		connected = await until(func() -> bool: return Net.is_client() and Net.my_id > 1, 4.0)
		if connected:
			break
		await wait(1.0)
	check(connected, "joins the host by IP and port")
	if not connected:
		_finish_client()
		return
	check(Net.players.size() == 2, "the lobby lists both players (%d)" % Net.players.size())
	if _scenario == "payload":
		await _client_payload()
		_finish_client()
		return
	var lp_ready := await until(func() -> bool: return GameManager.local_player != null \
			and is_instance_valid(GameManager.local_player) and GameManager.local_player.class_data != null, 40.0)
	check(lp_ready, "the match loads with our own fighter")
	if not lp_ready:
		_finish_client()
		return
	var me = GameManager.local_player
	check(me.net_puppet and me.is_local_player, "our fighter is a puppet with the camera")
	check(String(me.class_data.class_display_name) == "Toriel", "we play the fighter we picked")
	check(me.camera != null and me.camera.current, "our camera is the active one")
	var all := await until(func() -> bool: return GameManager.all_entities.size() >= 3, 10.0)
	check(all, "we see the host's fighter and the bot (%d fighters)" % GameManager.all_entities.size())
	check(UIManager.current_hud != null, "the HUD is up")
	await until(func() -> bool: return not me._net_buf.is_empty(), 5.0)
	check(not me._net_buf.is_empty(), "snapshots arrive")

	# Walk forward with the real input actions.
	await wait(0.5)
	var start: Vector3 = me.global_position
	Input.action_press(&"move_forward")
	await wait(1.6)
	Input.action_release(&"move_forward")
	await wait(0.5)
	check(me.global_position.distance_to(start) > 1.5, "walking forward moves us (host-run, %.1f m)" % me.global_position.distance_to(start))

	# Fire: the host casts it and we see the replay.
	var replays_before: int = Net.replays
	Input.action_press(&"primary_attack")
	await wait(0.4)
	Input.action_release(&"primary_attack")
	var seen := await until(func() -> bool: return Net.replays > replays_before, 5.0)
	check(seen, "our attack comes back from the host as a replay")

	# The bot moves around on the host; its puppet follows.
	var bot = null
	for e in GameManager.all_entities:
		if is_instance_valid(e) and e != me and String(e.get_meta(&"net_kind", "")) == "" and e.get_script() != me.get_script():
			bot = e
	check(bot != null, "the bot has a puppet")
	if bot != null:
		var bp: Vector3 = bot.global_position
		var bot_moved := await until(func() -> bool: return bot.global_position.distance_to(bp) > 0.5, 8.0)
		check(bot_moved, "the bot's puppet follows the host's bot")

	# The host hurts us, then kills us.
	var hurt := await until(func() -> bool: return me.current_hp < me.max_hp, 12.0)
	check(hurt, "damage from the host shows on our HP (%.0f / %.0f)" % [me.current_hp, me.max_hp])
	var died := await until(func() -> bool: return me.is_dead, 10.0)
	check(died, "our death on the host shows here")
	var respawn_ui := false
	for n in UIManager._overlays:
		if is_instance_valid(n) and n.has_method(&"start_countdown"):
			respawn_ui = true
	check(respawn_ui, "the respawn screen comes up")
	var alive := await until(func() -> bool: return not me.is_dead, 12.0)
	check(alive, "the respawn screen brings us back")
	var entry = GameManager.scoreboard.get(me.get_instance_id())
	check(entry != null and int(entry.deaths) >= 1, "our scoreboard counts the death")
	await wait(1.5)
	Net.leave(false)
	_finish_client()

func _finish_client() -> void:
	# Let the host finish its own checks and write them out.
	var left := 45.0
	while _host_pid > 0 and OS.is_process_running(_host_pid) and left > 0.0:
		await wait(0.5)
		left -= 0.5
	if _host_pid > 0 and OS.is_process_running(_host_pid):
		OS.kill(_host_pid)
		check(false, "host process finished on its own")
	if FileAccess.file_exists(_result_path):
		var text := FileAccess.get_file_as_string(_result_path)
		for line in text.split("\n"):
			if line.begins_with("PASS "):
				check(true, "host: " + line.substr(5))
			elif line.begins_with("FAIL "):
				check(false, "host: " + line.substr(5))
	else:
		check(false, "host wrote its results")
	print("")
	if _fails.is_empty():
		print("==== ALL %d CHECKS PASSED ====" % _passes)
		get_tree().quit(0)
	else:
		print("==== FAILURES (%d failure(s)) ====" % _fails.size())
		for f in _fails:
			print("  - ", f)
		get_tree().quit(1)

# ============================================================ payload run

func _run_host_payload() -> void:
	Settings.net_class = "Asgore"
	var err := Net.host_game(_port, "HOSTY")
	if err != OK:
		hcheck(false, "host opens port %d" % _port)
		_finish_host()
		return
	# The match starts before anyone joins.
	Net.host_start_match(GameManager.get_class_data(&"Asgore"))
	var built := await until(func() -> bool: return GameManager.mode != null and GameManager.mode.has_cart(), 20.0)
	hcheck(built, "payload cart built on the host")
	var spawned := await until(func() -> bool: return _remote() != null, 40.0)
	hcheck(spawned, "a friend who joins mid-match gets a fighter")
	if not spawned:
		_finish_host()
		return
	var r = _remote()
	hcheck(int(r.team) != int(GameManager.local_player.team), "the late friend is put on the other team (%d vs %d)" % [r.team, GameManager.local_player.team])
	await wait(3.0)
	# Stand the host's fighter (BLUE) on the cart so it rolls.
	var lp = GameManager.local_player
	var pushed := await until(func() -> bool:
		if is_instance_valid(lp) and not lp.is_dead:
			lp.global_position = GameManager.mode.cart_position() + Vector3(0, 0.5, 0)
			lp.velocity = Vector3.ZERO
		return GameManager.mode._cart_distance > 4.0, 20.0)
	hcheck(pushed, "the host pushes the cart (%.1f m)" % GameManager.mode._cart_distance)
	var left := await until(func() -> bool: return _remote() == null, 40.0)
	hcheck(left, "the friend leaves")
	_finish_host()

func _client_payload() -> void:
	var lp_ready := await until(func() -> bool: return GameManager.local_player != null \
			and is_instance_valid(GameManager.local_player) and GameManager.local_player.class_data != null, 40.0)
	check(lp_ready, "joining mid-match drops us into it")
	if not lp_ready:
		return
	var me = GameManager.local_player
	check(String(me.class_data.class_display_name) == "Toriel", "with the fighter we picked")
	var both := await until(func() -> bool: return GameManager.all_entities.size() >= 2, 10.0)
	check(both, "we see the host's fighter")
	check(int(me.team) == 1, "we are on RED (the defenders) (%d)" % me.team)
	var cart := await until(func() -> bool: return GameManager.mode != null and GameManager.mode.has_cart(), 20.0)
	check(cart, "the cart is built on our side too")
	var start_pos: Vector3 = GameManager.mode.cart_position() if cart else Vector3.ZERO
	var moving := await until(func() -> bool: return GameManager.mode._cart_distance > 3.0, 30.0)
	check(moving, "the host's push shows on our cart (%.1f m)" % GameManager.mode._cart_distance)
	check(GameManager.mode.cart_position().distance_to(start_pos) > 2.0, "our cart model moves with it")
	check(GameManager.mode.status_text().begins_with("PAYLOAD") and not GameManager.mode.status_text().begins_with("PAYLOAD 0%"),
		"the objective HUD line follows (%s)" % GameManager.mode.status_text())
	check(GameManager.get_time_left() > 0.0, "the match clock comes from the host (%.0f s)" % GameManager.get_time_left())
	await wait(1.0)
	Net.leave(false)
