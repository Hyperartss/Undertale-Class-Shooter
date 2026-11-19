extends Node

## Quake / TF2 revamp harness.
##
## Exercises: air-strafing and the bunnyhop speed cap, hit knockback, the
## pre-match countdown lock, sudden-death overtime, team spawn ends, powerups,
## streak and domination tracking, payload checkpoints and overtime, the new
## animation clips, and that every Crossfire variant gives the modes sane
## objectives.
##
## Run with:  godot --headless --path . res://tests/revamp_test.tscn
## Exits non-zero if any assertion fails.

const MapList := preload("res://scripts/map_list.gd")
const PickupScript := preload("res://scripts/maps/pickup.gd")

var _failures: int = 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _physics(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func _wait_for_mode(seconds: float = 6.0) -> bool:
	var waited := 0
	while waited < int(seconds * 60.0):
		if GameManager.mode != null and is_instance_valid(GameManager.mode) and GameManager.mode._built:
			return true
		await get_tree().physics_frame
		waited += 1
	return false

func _park_bots() -> void:
	for e in GameManager.all_entities:
		if is_instance_valid(e) and e != GameManager.local_player:
			e.is_dead = true
			e.velocity = Vector3.ZERO
			e.global_position = GameManager.map_bounds.position + Vector3(2, 2, 2)

func _bots() -> Array:
	var out: Array = []
	for e in GameManager.all_entities:
		if is_instance_valid(e) and e != GameManager.local_player:
			out.append(e)
	return out

func _ready() -> void:
	await _frames(2)
	Settings.bot_count = 3
	Settings.bot_difficulty = 1
	Settings.kill_limit = 50
	Settings.time_limit_minutes = 5

	_check("map list: twelve built-in maps", MapList.MAPS.size() == 12)
	for m in MapList.MAPS:
		_check("map list: %s scene exists" % m["id"], ResourceLoader.exists(m["scene"]))
	for mode_id in [&"deathmatch", &"capture_points", &"payload"]:
		_check("map list: %s has its own maps (%d)" % [mode_id, MapList.maps_for(mode_id).size()],
				MapList.maps_for(mode_id).size() >= 2)
	_check("map list: maps are tied to one mode", not MapList.supports(&"hotland_core", &"deathmatch")
			and not MapList.supports(&"ruins", &"payload") and MapList.supports(&"ruins_granary", &"capture_points"))

	# ------------------------------------------------------ countdown lock
	Settings.map_id = &"ruins"
	Settings.game_mode = &"deathmatch"
	GameManager.prematch_seconds = 1.0
	GameManager.start_match(GameManager.get_class_data("Papyrus"))
	await _frames(6)
	var p = GameManager.local_player
	_check("countdown: combat is not live", not GameManager.is_combat_live())
	_check("countdown: primary locked", not p.can_use_primary())
	var bot = _bots()[0]
	var hp_before: float = p.current_hp
	p.invuln_timer = 0.0
	p.take_damage(30.0, bot)
	_check("countdown: no damage taken", is_equal_approx(p.current_hp, hp_before))
	_check("countdown: clock shows the full match", GameManager.get_time_left() > 299.0)
	await get_tree().create_timer(1.3).timeout
	_check("countdown: combat goes live", GameManager.is_combat_live())
	_check("countdown: primary unlocked", p.can_use_primary())
	_check("countdown: match clock started", GameManager.get_time_left() > 290.0 and GameManager.get_time_left() < 300.0)
	GameManager.prematch_seconds = 0.0

	# ------------------------------------------------------------ movement
	_park_bots()
	var run: float = p.run_speed()
	# Airborne, moving forward at run speed, strafing right while turning into
	# it: the Quake recipe. Driven directly so no input is needed.
	p.velocity = Vector3(0, 0, -run)
	p.launch_timer = 10.0   # treated as airborne for the whole sample
	var yaw := 0.0
	for i in 90:
		yaw -= 0.02
		var v := Vector3(p.velocity.x, 0, p.velocity.z).normalized()
		var right := v.cross(Vector3.UP).normalized()
		p.apply_horizontal(right, 1.0 / 60.0)
	var strafe_speed: float = p.horizontal_speed()
	_check("air strafe gains speed (%.1f > %.1f)" % [strafe_speed, run], strafe_speed > run * 1.25)
	for i in 600:
		var v2 := Vector3(p.velocity.x, 0, p.velocity.z).normalized()
		p.apply_horizontal(v2.cross(Vector3.UP).normalized(), 1.0 / 60.0)
	_check("bunnyhop speed is capped", p.horizontal_speed() <= run * p.BHOP_SPEED_CAP + 0.01)
	# Holding forward in the air does not add speed on its own.
	p.velocity = Vector3(0, 0, -run)
	for i in 60:
		p.apply_horizontal(Vector3(0, 0, -1), 1.0 / 60.0)
	_check("holding forward in the air adds nothing", absf(p.horizontal_speed() - run) < 0.05)
	# Holding back brakes.
	for i in 3:
		p.apply_horizontal(Vector3(0, 0, 1), 1.0 / 60.0)
	_check("holding back in the air brakes", p.horizontal_speed() < run * 0.8 and p.velocity.z < 0.0)
	p.launch_timer = 0.0
	p.velocity = Vector3.ZERO

	# ----------------------------------------------------------- knockback
	bot = _bots()[0]
	bot.is_dead = false
	p.global_position = Vector3(20, 0.1, 5)
	bot.global_position = Vector3(20, 0.1, 9)
	p.velocity = Vector3.ZERO
	p.invuln_timer = 0.0
	hp_before = p.current_hp
	p.take_damage(40.0, bot)
	_check("knockback: damage landed", p.current_hp < hp_before)
	_check("knockback: pushed away from the attacker", p.velocity.z < -1.5)
	_check("knockback: popped off the floor", p.velocity.y > 1.0)
	bot.is_dead = true
	p.velocity = Vector3.ZERO
	p.current_hp = p.max_hp

	# ------------------------------------------------------------ powerups
	var power = PickupScript.new()
	power.kind = "determination"
	add_child(power)
	_check("powerup: in the powerups group", power.is_in_group(&"powerups") and not power.is_in_group(&"pickups"))
	_check("powerup: taken at full health", power.try_consume(p))
	_check("powerup: doubles damage", is_equal_approx(p.damage_boost_multiplier, 2.0) and p.damage_boost_timer > 15.0)
	_check("powerup: goes away and reports its timer", not power.available and power.time_until_available() > 60.0)
	power.queue_free()
	var armor = PickupScript.new()
	armor.kind = "temmie_armor"
	add_child(armor)
	_check("armor: taken", armor.try_consume(p))
	_check("armor: 75 shield", is_equal_approx(p.shield_amount, 75.0))
	armor.queue_free()
	var tea = PickupScript.new()
	tea.kind = "sea_tea"
	add_child(tea)
	_check("sea tea: taken", tea.try_consume(p))
	_check("sea tea: speed up", p.speed_multiplier > 1.3)
	tea.queue_free()

	# ----------------------------------------------- streaks and domination
	var a = _bots()[0]
	var b = _bots()[1]
	var aid: int = a.get_instance_id()
	var bid: int = b.get_instance_id()
	for i in 3:
		GameManager._track_streaks(bid, aid)
	_check("streak: counted", int(GameManager.scoreboard[aid]["streak"]) == 3)
	_check("domination: after three unanswered kills", GameManager.is_dominating(aid, bid))
	GameManager._track_streaks(aid, bid)
	_check("revenge: clears the domination", not GameManager.is_dominating(aid, bid))
	_check("streak: death ends it", int(GameManager.scoreboard[aid]["streak"]) == 0)
	_check("streak: best is remembered", int(GameManager.scoreboard[aid]["best_streak"]) == 3)

	# ----------------------------------------------- sudden death overtime
	for id in GameManager.scoreboard:
		GameManager.scoreboard[id].kills = 2
	GameManager._on_match_time_expired()
	_check("deathmatch: a tie goes to overtime", GameManager.overtime
			and GameManager.current_state == GameManagerClass.MatchState.MATCH_RUNNING)
	GameManager.scoreboard[p.get_instance_id()].kills = 3
	await _frames(3)
	_check("deathmatch: the next kill ends overtime", GameManager.current_state == GameManagerClass.MatchState.RESULTS)

	# ------------------------------------------------- new animation clips
	var anim = p.animator
	for clip in [&"attack_melee_2", &"hurt", &"death", &"spawn", &"taunt"]:
		_check("animation: converted rig has '%s'" % clip, anim != null and anim.has_clip(clip))
	var first: StringName = p._clip_for_effect(&"", true)
	var second: StringName = p._clip_for_effect(&"", true)
	_check("animation: melee swings alternate (%s, %s)" % [first, second], first != second)

	# ------------------------------------------ held items ride the hand
	p.refresh_held_items()
	await _frames(3)
	var slot: Node3D = anim.hand_slot("R")
	var wrist_bone: int = anim._hand_bone("R")
	_check("held item: the rig has a wrist bone", wrist_bone >= 0)
	_check("held item: Papyrus is holding his bone", slot.get_child_count() > 0 and slot.get_child(0).has_item())
	var worst := 0.0
	for clip in [&"idle", &"attack_melee", &"attack_melee_2", &"taunt", &"cast"]:
		anim.play_once(clip, true)
		for i in 12:
			await _frames(1)
			var wrist: Vector3 = anim._skeleton.global_transform * anim._skeleton.get_bone_global_pose(wrist_bone).origin
			worst = maxf(worst, slot.global_position.distance_to(wrist))
	_check("held item: stays on the wrist through every clip (max %.2f m off)" % worst, worst < 0.12)
	_check("held item: slot is bone driven", bool(slot.get_meta(&"bone_driven", false)))
	var item_scale: Vector3 = slot.global_basis.get_scale()
	_check("held item: not scaled by the rig", absf(item_scale.x - 1.0) < 0.01 and absf(item_scale.y - 1.0) < 0.01)

	GameManager._clear_entities()
	await _frames(3)

	# ------------------------- 5CP maps: marked points, sides and TF2 rules
	for m in MapList.maps_for(&"capture_points"):
		var label := String(m["id"])
		Settings.map_id = m["id"]
		Settings.game_mode = &"capture_points"
		Settings.bot_count = 5
		GameManager.start_match(GameManager.get_class_data("Chara"))
		await _frames(4)
		_check("%s: objective built" % label, await _wait_for_mode())
		var mode = GameManager.mode
		_check("%s: points come from the map" % label, mode.map_objectives)
		_check("%s: five points, 5CP rules (%d)" % [label, mode._points.size()], mode._points.size() == 5 and mode.control_rules)
		if mode._points.size() == 5:
			var owners: Array = mode._points.map(func(pt): return int(pt["owner"]))
			_check("%s: A,B BLUE / C neutral / D,E RED %s" % [label, str(owners)], owners == [0, 0, -1, 1, 1])
			_check("%s: BLUE can only take C at the start" % label,
					mode.can_capture(mode._points[2], 0) and not mode.can_capture(mode._points[3], 0)
					and not mode.can_capture(mode._points[4], 0))
			_check("%s: score is points held (2 : 2)" % label,
					GameManager.get_team_score(0) == 2 and GameManager.get_team_score(1) == 2)
			var xs: Array = mode._points.map(func(pt): return (pt["pos"] as Vector3).x)
			_check("%s: points run A..E from BLUE's end to RED's" % label, xs[0] < xs[1] and xs[1] < xs[2] and xs[2] < xs[3] and xs[3] < xs[4])
		var blue_x := -INF
		var red_x := INF
		for sp in GameManager._team_spawn_pool(GameManagerClass.TEAM_BLUE):
			blue_x = maxf(blue_x, sp.global_position.x)
		for sp in GameManager._team_spawn_pool(GameManagerClass.TEAM_RED):
			red_x = minf(red_x, sp.global_position.x)
		_check("%s: BLUE and RED spawn in their own bases (%.0f / %.0f)" % [label, blue_x, red_x], blue_x < -70.0 and red_x > 70.0)
		GameManager._clear_entities()
		await _frames(3)

	# Capture order and the hold-all win, on one map.
	Settings.map_id = &"waterfall_badlands"
	Settings.game_mode = &"capture_points"
	Settings.bot_count = 2
	GameManager.start_match(GameManager.get_class_data("Frisk"))
	await _frames(4)
	await _wait_for_mode()
	var cp_mode = GameManager.mode
	_park_bots()
	var me = GameManager.local_player
	var point_d: Dictionary = cp_mode._points[3]
	me.global_position = point_d["pos"] + Vector3.UP * 0.2
	for i in 20:
		_park_bots()
		cp_mode.tick(0.25)
	_check("5CP: BLUE cannot take D while C is not theirs", int(point_d["owner"]) == 1 and absf(float(point_d["progress"]) + 1.0) < 0.01)
	var point_c: Dictionary = cp_mode._points[2]
	me.global_position = point_c["pos"] + Vector3.UP * 0.2
	for i in 40:
		_park_bots()
		cp_mode.tick(0.25)
	_check("5CP: BLUE takes C", int(point_c["owner"]) == 0)
	_check("5CP: score follows (3 : 2)", GameManager.get_team_score(0) == 3 and GameManager.get_team_score(1) == 2)
	_check("5CP: D is open to BLUE now", cp_mode.can_capture(point_d, 0))
	cp_mode._points[3]["owner"] = 0
	cp_mode._points[3]["progress"] = 1.0
	cp_mode._points[4]["owner"] = 0
	cp_mode._points[4]["progress"] = 1.0
	me.global_position = Vector3(0, 30, 0)
	cp_mode.tick(0.1)
	_check("5CP: holding all five wins", GameManager.current_state == GameManagerClass.MatchState.RESULTS
			and GameManager.winning_team == 0)
	GameManager._clear_entities()
	await _frames(3)

	# ------------------------------------------------- Sans's dodge stance
	# On the open template map, so walls never cut a sidestep short.
	GameManager.arena_scene_path = "res://scenes/maps/_template.tscn"
	Settings.game_mode = &"deathmatch"
	Settings.bot_count = 1
	GameManager.start_match(GameManager.get_class_data("Sans"))
	await _frames(4)
	var sans = GameManager.local_player
	_park_bots()
	var shooter = _bots()[0]
	shooter.is_dead = false
	sans.global_position = Vector3(-15, 0.1, -15)
	shooter.global_position = Vector3(-15, 0.1, -3)
	await _physics(2)
	var start: Vector3 = sans.global_position
	# Hold the real dodge action, as the player would.
	Input.action_press(&"dodge")
	await _physics(90)
	_check("sans: holding dodge does not teleport on its own (moved %.2f m)" % sans.global_position.distance_to(start),
			sans.global_position.distance_to(start) < 0.3)
	_check("sans: holding dodge is a stance", CombatKit.is_dodge_stance(sans))
	_check("sans: the stance costs no stamina", is_equal_approx(float(sans.kit_state["dodge_stamina"]), 1.0))
	var dodged := 0
	for i in 4:
		sans.invuln_timer = 0.0
		var before_hit: Vector3 = sans.global_position
		sans.take_damage(20.0, shooter)
		if not sans.is_dead and sans.global_position.distance_to(before_hit) > 1.0:
			dodged += 1
		await _physics(2)
	_check("sans: four hits, four dodges (%d)" % dodged, dodged == 4)
	_check("sans: tired after the fourth", CombatKit.is_tired(sans))
	_check("sans: tired is slowed", sans.move_scale() < 0.7)
	await _physics(2)
	_check("sans: no stance while tired", not CombatKit.is_dodge_stance(sans))
	sans.invuln_timer = 0.0
	sans.take_damage(20.0, shooter)
	_check("sans: the next hit lands while tired", sans.is_dead)
	sans.respawn()
	await _physics(2)
	_check("sans: respawn clears tired and refills the bar", not CombatKit.is_tired(sans)
			and is_equal_approx(float(sans.kit_state["dodge_stamina"]), 1.0))
	# Without the button: one dodge on its own, then the cooldown.
	Input.action_release(&"dodge")
	await _physics(2)
	sans.invuln_timer = 0.0
	sans.take_damage(20.0, shooter)
	_check("sans: auto-dodge without the button", not sans.is_dead)
	sans.invuln_timer = 0.0
	sans.take_damage(20.0, shooter)
	_check("sans: auto-dodge has a cooldown", sans.is_dead)
	GameManager._clear_entities()
	GameManager.arena_scene_path = ""
	await _frames(3)

	# ----------------------------------------- payload checkpoint + overtime
	Settings.map_id = &"snowdin_delivery"
	Settings.game_mode = &"payload"
	Settings.bot_count = 2
	GameManager.start_match(GameManager.get_class_data("Sans"))
	await _frames(4)
	_check("payload: objective built", await _wait_for_mode())
	var pl = GameManager.mode
	p = GameManager.local_player
	_check("payload: route comes from the map", pl.map_objectives)
	_check("payload: cart route crosses the map (%.0f m)" % pl._cart_total, pl._cart_total > 200.0)
	_check("payload: the map's three checkpoints %s" % str(pl._checkpoints), pl._checkpoints.size() == 3)
	_check("payload: rollback slopes marked (%d)" % pl._rollback_zones.size(), pl._rollback_zones.size() == 3)
	_park_bots()
	var blue_start: Array = GameManager._team_spawn_pool(GameManagerClass.TEAM_BLUE)
	_check("payload: BLUE starts in its first room", blue_start.size() == 6
			and blue_start.all(func(sp): return int(sp.get_meta(&"stage", -1)) == 0))
	# A rollback slope: leave the cart halfway up and it slides to the foot.
	var zone: Array = pl._rollback_zones[0]
	pl._cart_distance = (float(zone[0]) + float(zone[1])) / 2.0
	pl._place_cart_at(pl._cart_distance)
	p.global_position = Vector3(-90, 0.1, -40)
	# 5 s: long enough to slide 9 m down the slope, short of the 9 s after which
	# any abandoned cart starts its slow roll back.
	for i in 20:
		_park_bots()
		pl.tick(0.25)
	_check("payload: unpushed cart rolls down the slope", absf(pl._cart_distance - float(zone[0])) < 0.05)
	var time_before: float = GameManager.get_time_left()
	pl._cart_distance = pl._cart_total * pl._checkpoints[0] - 0.4
	pl._place_cart_at(pl._cart_distance)
	for i in 3:
		_park_bots()
		p.global_position = pl.cart_position()
		pl.tick(0.5)
	_check("payload: checkpoint passed", pl._cart_next_checkpoint == 1 and pl._cart_floor > 0.0)
	_check("payload: checkpoint adds time", GameManager.get_time_left() > time_before + 30.0)
	_check("payload: overtime while BLUE is on the cart", pl.wants_overtime())
	var blue_now: Array = GameManager._team_spawn_pool(GameManagerClass.TEAM_BLUE)
	var red_now: Array = GameManager._team_spawn_pool(GameManagerClass.TEAM_RED)
	_check("payload: BLUE moves up to its stage-1 room", blue_now.all(func(sp): return int(sp.get_meta(&"stage", -1)) == 1))
	_check("payload: RED falls back to its stage-1 room", red_now.all(func(sp): return int(sp.get_meta(&"stage", -1)) == 1))
	# Walk away: the cart rolls back, but only as far as the checkpoint.
	pl._cart_distance += 6.0
	pl._place_cart_at(pl._cart_distance)
	p.global_position = Vector3(-90, 0.1, -40)
	var held: float = pl._cart_distance
	for i in 60:
		_park_bots()
		pl.tick(1.0)
	_check("payload: no overtime once abandoned", not pl.wants_overtime())
	_check("payload: abandoned cart rolls back", pl._cart_distance < held)
	_check("payload: never past its checkpoint", pl._cart_distance >= pl._cart_floor - 0.01)
	GameManager._clear_entities()
	await _frames(2)

	# The other payload map: four stages.
	Settings.map_id = &"hotland_core"
	GameManager.start_match(GameManager.get_class_data("Frisk"))
	await _frames(4)
	await _wait_for_mode()
	pl = GameManager.mode
	_check("hotland_core: three checkpoints, one rollback hill", pl._checkpoints.size() == 3 and pl._rollback_zones.size() == 1)
	pl._place_cart_at(pl._cart_total)
	_check("hotland_core: the route ends down in the pit (%.1f)" % pl.cart_position().y, pl.cart_position().y < -3.5)
	GameManager._clear_entities()
	await _frames(2)

	print("\n==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if _failures == 0 else "FAILURES", _failures])
	get_tree().quit(1 if _failures > 0 else 0)
