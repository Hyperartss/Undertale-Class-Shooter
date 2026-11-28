extends Node

## Every fighter's three abilities, played the way a client plays them: on
## puppets, for show only. Nothing may crash, and nobody's health may change
## (a client never deals damage; the host does).
##
##   godot --headless --path . res://tests/net_replay_test.tscn

var _fails: Array[String] = []

func check(ok: bool, what: String) -> void:
	print("[PASS] " if ok else "[FAIL] ", what)
	if not ok:
		_fails.append(what)

func _ready() -> void:
	GameManager.prematch_seconds = 0.0
	Settings.game_mode = &"deathmatch"
	Settings.map_id = &"ruins"
	Settings.bot_count = GameManager.available_classes.size() - 1
	await GameManager.start_match(GameManager.available_classes[0])
	for i in 30:
		await get_tree().physics_frame
	var ents: Array = GameManager.all_entities.duplicate()
	check(ents.size() == GameManager.available_classes.size(), "one fighter per class (%d)" % ents.size())
	# Pretend to be a client from here on.
	Net.role = Net.Role.CLIENT
	for e in ents:
		e.net_puppet = true
		e.invuln_timer = 0.0
	var hp_before := {}
	for e in ents:
		hp_before[e] = e.current_hp
	for e in ents:
		var other = ents[(ents.find(e) + 1) % ents.size()]
		for slot in [&"primary", &"secondary", &"special"]:
			var dir: Vector3 = (other.global_position - e.global_position).normalized()
			if dir.length() < 0.1:
				dir = Vector3.FORWARD
			Net.replaying = true
			e.net_replay_cast(slot, dir, other.global_position + Vector3.UP, other)
			Net.replaying = false
			for i in 6:
				await get_tree().physics_frame
	# Let projectiles, beams and zones play out against the puppets.
	for i in 180:
		await get_tree().physics_frame
	var unchanged := true
	for e in ents:
		if is_instance_valid(e) and absf(e.current_hp - float(hp_before[e])) > 0.01:
			unchanged = false
			print("  ", e.display_name, " ", hp_before[e], " -> ", e.current_hp)
	check(unchanged, "replayed abilities hurt or heal nobody on a client")
	var dead := 0
	for e in ents:
		if is_instance_valid(e) and e.is_dead:
			dead += 1
	check(dead == 0, "replayed abilities kill nobody on a client (%d)" % dead)
	Net.role = Net.Role.OFFLINE
	print("")
	if _fails.is_empty():
		print("==== ALL CHECKS PASSED ====")
		get_tree().quit(0)
	else:
		print("==== FAILURES (%d failure(s)) ====" % _fails.size())
		get_tree().quit(1)
