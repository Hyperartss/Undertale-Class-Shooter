extends Node

## Soak harness: runs a live match on every map so bot AI, projectiles,
## collisions, pickups, jump pads and respawns all get exercised over many
## frames - the smoke test only pokes the API directly.
##
## Per map it reports kills, how far bots roam, whether any bot gets stuck,
## and how often an idle local player dies (a rough "are bots fair" number).
##
## Run with:  godot --headless --path . res://tests/soak_test.tscn
##   optional: -- --seconds=45 --difficulty=1 --map=snowdin
## Exits non-zero if any entity escapes the world or a bot stays stuck.

const MapList := preload("res://scripts/map_list.gd")

func _arg(key: String, fallback: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.split("=", true, 1)[1]
	return fallback

func _ready() -> void:
	# The harness exercises combat directly: skip the pre-match countdown.
	GameManager.prematch_seconds = 0.0
	await get_tree().process_frame
	var seconds := float(_arg("seconds", "45"))
	var only := _arg("map", "")
	Settings.bot_count = int(_arg("bots", "5"))
	Settings.bot_difficulty = int(_arg("difficulty", "1"))
	Settings.game_mode = &"deathmatch"
	Settings.kill_limit = 50
	Settings.time_limit_minutes = 30
	var fatal := 0
	for m in MapList.MAPS:
		if only != "" and String(m["id"]) != only:
			continue
		fatal += await _soak(m, seconds)
	print("[SOAK] DONE fatal=", fatal)
	get_tree().quit(1 if fatal > 0 else 0)

func _soak(m: Dictionary, seconds: float) -> int:
	Settings.map_id = m["id"]
	# Each map is played in the mode it is built for.
	Settings.game_mode = (m.get("modes", [&"deathmatch"]) as Array)[0]
	GameManager.start_match(GameManager.get_class_data("Frisk"))
	for i in 5:
		await get_tree().process_frame
	var ents: Array = GameManager.all_entities.duplicate()
	var last_pos := {}
	var travelled := {}
	var still := {}
	var max_still := {}
	for e in ents:
		last_pos[e] = e.global_position
		travelled[e] = 0.0
		still[e] = 0.0
		max_still[e] = 0.0
	var fatal := 0
	var frames := int(seconds * 60.0)
	var player = GameManager.local_player
	for i in frames:
		await get_tree().physics_frame
		for e in ents:
			if not is_instance_valid(e):
				continue
			if e.global_position.y < -20.0:
				print("[SOAK] !! %s fell out of the world at %s" % [e.name, e.global_position])
				fatal += 1
			var d: float = (e.global_position - last_pos[e]).length()
			if e.is_dead or d > 6.0:
				still[e] = 0.0   # dead, respawned or teleported
			elif d < 0.02:
				still[e] += 1.0 / 60.0
			else:
				still[e] = 0.0
			if d <= 6.0:
				travelled[e] += d
			if e != player and still[e] > 8.0 and max_still[e] <= 8.0:
				print("[SOAK]    %s standing still at %s (state %s, on_floor %s)" % [
					e.get("display_name"), e.global_position, e.get("current_state"), e.is_on_floor()])
			max_still[e] = maxf(max_still[e], still[e])
			last_pos[e] = e.global_position
	var kills := 0
	for id in GameManager.scoreboard:
		kills += GameManager.scoreboard[id].kills
	var p_deaths: int = GameManager.scoreboard[player.get_instance_id()].deaths
	var bot_dist := 0.0
	var worst_still := 0.0
	var n := 0
	for e in ents:
		if e == player:
			continue
		bot_dist += travelled[e]
		worst_still = maxf(worst_still, max_still[e])
		n += 1
	var stuck: bool = worst_still > 12.0
	var objective := ""
	var mode = GameManager.mode
	if mode != null and is_instance_valid(mode):
		if Settings.game_mode == &"payload" and mode._cart_total > 0.0:
			objective = "cart %d%% (checkpoints %d)" % [int(mode._cart_distance / mode._cart_total * 100.0), mode._cart_next_checkpoint]
		elif Settings.game_mode == &"capture_points":
			objective = "points %s  score %d:%d" % [str(mode._points.map(func(pt): return int(pt["owner"]))),
					GameManager.get_team_score(0), GameManager.get_team_score(1)]
	print("[SOAK] %-30s %-15s %3ds  kills=%3d  idle-player deaths=%2d  bot avg travel=%5.0fm  longest standstill=%4.1fs %s %s" % [
		m["name"], String(Settings.game_mode), int(seconds), kills, p_deaths, bot_dist / maxf(n, 1), worst_still,
		objective, "STUCK!" if stuck else ""])
	if stuck:
		fatal += 1
	GameManager._clear_entities()
	GameManager.current_state = GameManager.MatchState.MAIN_MENU
	for i in 4:
		await get_tree().process_frame
	return fatal
