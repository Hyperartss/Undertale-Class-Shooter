extends Node

const MapList := preload("res://scripts/map_list.gd")

## Team-mode harness: CAPTURE POINTS and PAYLOAD.
##
## Exercises: team assignment, friendly fire, capture progress/scoring, payload
## path + cart movement, objective HUD text and the team win path. Runs on the
## Ruins map with a small lobby so it stays quick.
##
## Run with:  godot --headless --path . res://tests/modes_test.tscn
## Exits non-zero if any assertion fails.

var _failures: int = 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _wait_for_mode(seconds: float = 5.0) -> bool:
	var waited := 0
	while waited < int(seconds * 60.0):
		if GameManager.mode != null and is_instance_valid(GameManager.mode) and GameManager.mode._built:
			return true
		await get_tree().physics_frame
		waited += 1
	return false

func _park_bots() -> void:
	# Take every bot out of the fight so the capture/cart test is driven only by
	# the local player. Marking them dead keeps the AI from wandering back.
	for e in GameManager.all_entities:
		if is_instance_valid(e) and e != GameManager.local_player:
			e.is_dead = true
			e.velocity = Vector3.ZERO
			e.global_position = GameManager.map_bounds.position + Vector3(2, 2, 2)

func _ready() -> void:
	# The harness exercises combat directly: skip the pre-match countdown.
	GameManager.prematch_seconds = 0.0
	await _frames(2)
	Settings.map_id = &"ruins"
	Settings.bot_count = 2
	Settings.bot_difficulty = 1

	# ------------------------------------------------------- match setup screen
	Settings.game_mode = &"deathmatch"
	UIManager.show_match_setup()
	await _frames(2)
	var setup = UIManager.current_menu
	_check("match setup: shows", setup != null)
	if setup != null:
		_check("match setup: mode row exists", setup._rows.has("mode"))
		setup._step("mode", 1)
		_check("match setup: mode cycles", Settings.game_mode == &"capture_points")
		_check("match setup: switching mode picks a map made for it (%s)" % Settings.map_id,
				MapList.supports(Settings.map_id, &"capture_points"))
		var listed: Array = setup._shown.map(func(m): return m["id"])
		_check("match setup: only that mode's maps are listed", not listed.has(&"ruins") and listed.has(&"ruins_granary"))
	UIManager.show_main_menu()
	await _frames(1)
	# The rest runs on a deathmatch arena on purpose: it covers the fallback
	# for maps with no objective markers (points guessed from spawns).
	Settings.map_id = &"ruins"

	# ------------------------------------------------------------ capture points
	Settings.game_mode = &"capture_points"
	GameManager.start_match(GameManager.get_class_data("Chara"))
	await _frames(4)
	_check("capture points: mode controller exists", GameManager.mode != null)
	_check("capture points: team mode", GameManager.is_team_mode())
	_check("capture points: objective built", await _wait_for_mode())

	var mode = GameManager.mode
	if mode == null:
		print("\n==== FAILURES (mode missing) ====")
		get_tree().quit(1)
		return

	_check("capture points: three points", mode._points.size() == 3)
	var p = GameManager.local_player
	_check("capture points: player spawned", p != null)
	_check("capture points: player on BLUE", int(p.get("team")) == 0)

	# DETERMINATION gates abilities: an empty meter must block a special.
	p.soul_charge = 0.0
	_check("DT: empty meter blocks the special", not p.can_use_special())
	p.soul_charge = 100.0
	_check("DT: full meter allows the special", p.can_use_special())
	p.use_secondary()
	_check("DT: secondary spends 25", is_equal_approx(p.soul_charge, 75.0))
	p.respawn()
	_check("DT: respawn refills the meter", is_equal_approx(p.soul_charge, 100.0))

	# Game-feel effects spawn from a world position (footsteps, hits).
	var fx_before := get_tree().get_nodes_in_group(&"transient_fx").size()
	SoulFX.puff(p.global_position, Color.WHITE, 3, 0.2)
	_check("feel: footstep puff spawns",
		get_tree().get_nodes_in_group(&"transient_fx").size() > fx_before)

	var bot_teams: Array[int] = []
	for e in GameManager.all_entities:
		if e != p and is_instance_valid(e):
			bot_teams.append(int(e.get("team")))
	_check("capture points: bots split across teams",
		bot_teams.has(0) and bot_teams.has(1))

	# Friendly fire: a teammate's hit must do nothing.
	var mate = null
	var enemy = null
	for e in GameManager.all_entities:
		if e == p or not is_instance_valid(e):
			continue
		if int(e.get("team")) == int(p.get("team")):
			mate = e
		else:
			enemy = e
	p.end_spawn_protection()
	p.invuln_timer = 0.0
	var hp_before: float = p.current_hp
	if mate != null:
		p.take_damage(20.0, mate)
	_check("capture points: friendly fire ignored", is_equal_approx(p.current_hp, hp_before))
	if enemy != null:
		p.take_damage(20.0, enemy)
	_check("capture points: enemy fire lands", p.current_hp < hp_before)

	# Stand the player on A, park the bots, and let the point flip.
	var point: Dictionary = mode._points[0]
	_check("capture points: point starts neutral", int(point["owner"]) == -1)
	p.global_position = point["pos"]
	_park_bots()
	for i in 4:
		_park_bots()
		mode.tick(3.0)
		await _frames(1)
	_check("capture points: standing captures the point", int(point["owner"]) == 0)
	_check("capture points: holding scores", GameManager.get_team_score(0) >= 10)
	_check("capture points: HUD score line", mode.score_text().contains("BLUE"))
	_check("capture points: HUD objective line", mode.status_text().contains("CAPTURE POINTS"))

	# Team win path.
	GameManager.end_match_for_team(0)
	await _frames(2)
	_check("capture points: team win recorded", GameManager.winning_team == 0)
	_check("capture points: match ended", GameManager.current_state == GameManagerClass.MatchState.RESULTS)

	GameManager._clear_entities()
	await _frames(2)

	# ---------------------------------------------------------------- payload
	Settings.game_mode = &"payload"
	GameManager.start_match(GameManager.get_class_data("Sans"))
	await _frames(4)
	_check("payload: mode controller exists", GameManager.mode != null)
	_check("payload: objective built", await _wait_for_mode())
	mode = GameManager.mode
	if mode == null:
		print("\n==== FAILURES (payload mode missing) ====")
		get_tree().quit(1)
		return

	_check("payload: cart exists", mode.has_cart())
	_check("payload: cart route is long enough", mode._cart_total > 20.0)
	# The match is already live, so a BLUE bot may have nudged the cart the
	# moment it spawned; "starts" only needs to be near the beginning.
	_check("payload: starts near 0%", mode._cart_distance < mode._cart_total * 0.05)

	var cart: Vector3 = mode.cart_position()
	var start_distance: float = mode._cart_distance
	p = GameManager.local_player
	p.global_position = cart
	_park_bots()
	for i in 3:
		_park_bots()
		mode.tick(1.0)
		await _frames(1)
	_check("payload: BLUE escort moves the cart", mode._cart_distance > start_distance + 1.0)
	_check("payload: cart moved in the world", mode.cart_position().distance_to(cart) > 1.0)
	_check("payload: HUD shows progress", mode.status_text().contains("PAYLOAD"))

	# A RED fighter on the cart contests it instead of pushing it.
	var red_bot = null
	for e in GameManager.all_entities:
		if is_instance_valid(e) and e != p and int(e.get("team")) == 1:
			red_bot = e
			break
	if red_bot != null:
		var held: float = mode._cart_distance
		p.global_position = mode.cart_position()
		# Revive just this one defender, standing on the cart.
		red_bot.is_dead = false
		red_bot.current_hp = red_bot.max_hp
		red_bot.global_position = mode.cart_position() + Vector3(0.5, 0, 0.5)
		mode.tick(1.0)
		_check("payload: contested cart holds", is_equal_approx(mode._cart_distance, held))
	else:
		_check("payload: red fighter available to contest", false)

	# Time-out is a defenders' win when the cart never arrives.
	_check("payload: time-out favours RED", mode._timeout_winner() == 1)

	GameManager._clear_entities()
	await _frames(2)

	print("\n==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if _failures == 0 else "FAILURES", _failures])
	get_tree().quit(1 if _failures > 0 else 0)
