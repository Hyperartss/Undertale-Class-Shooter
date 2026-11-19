extends Node

## Functional end-to-end harness.
## Exercises: autoloads -> main menu -> class select -> match for every class
## -> abilities -> damage/heal/shield -> death -> respawn -> rematch.
##
## Run with:  godot --headless --path . res://tests/smoke_test.tscn
## Exits non-zero if any assertion fails.

var _failures: int = 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _ready() -> void:
	# The harness exercises combat directly: skip the pre-match countdown.
	GameManager.prematch_seconds = 0.0
	await _frames(2)

	# --- Autoloads + class registry ---
	_check("autoloads present", GameManager != null and InputManager != null
			and AudioManager != null and UIManager != null)
	_check("10 classes registered", GameManager.available_classes.size() == 10)
	# Small, fast lobby on the Ruins for every class.
	Settings.map_id = &"ruins"
	# Deterministic: a saved objective mode would end matches by objective.
	Settings.game_mode = &"deathmatch"
	Settings.bot_count = 3
	Settings.bot_difficulty = 1

	# --- UI flow ---
	UIManager.show_main_menu()
	await _frames(2)
	_check("main menu shows", UIManager.current_menu != null)

	UIManager.show_class_select()
	await _frames(2)
	_check("class select shows", UIManager.current_menu != null)

	# --- Every class end-to-end ---
	for cname in ["Chara", "Sans", "Papyrus", "Frisk", "Toriel", "Undyne", "Asgore", "Mettaton", "Flowey", "Asriel"]:
		var cd = GameManager.get_class_data(cname)
		if cd == null:
			_check(cname + " ClassData loads", false)
			continue

		GameManager.start_match(cd)
		await _frames(6)

		var p = GameManager.local_player
		_check(cname + ": player spawned", p != null)
		if p == null:
			continue

		_check(cname + ": 4 entities in match", GameManager.all_entities.size() == 4)
		_check(cname + ": arena spawn points registered", GameManager.spawn_points.size() >= 8)
		var anim = p.get_node_or_null("ThirdPersonMesh")
		_check(cname + ": has a body", anim != null and anim.get_backend() != 0)
		_check(cname + ": uses own class data", p.class_data == cd)

		# Abilities + cooldowns.
		_check(cname + ": primary usable", p.primary_ready)
		p.use_primary()
		await _frames(1)
		_check(cname + ": primary goes on cooldown", not p.primary_ready)

		_check(cname + ": secondary usable", p.secondary_ready)
		p.use_secondary()
		await _frames(1)
		_check(cname + ": secondary goes on cooldown", not p.secondary_ready)

		_check(cname + ": special usable", p.special_ready)
		p.use_special()
		await _frames(1)
		_check(cname + ": special goes on cooldown", not p.special_ready)

		# Damage. Shielded classes legitimately show no HP loss.
		p.end_spawn_protection()
		var hp0: float = p.current_hp
		var shield0: float = p.shield_amount
		# Keep the damage nonlethal so the heal check below is meaningful even
		# for Sans, whose max HP is 1. The one-shot kill test comes later.
		p.take_damage(minf(30.0, p.max_hp * 0.5), p)
		await _frames(1)
		var effective_damage: float = hp0 - p.current_hp
		if shield0 > 0.0:
			_check(cname + ": shield absorbs damage (hp unchanged)",
					effective_damage == 0.0 and p.shield_amount < shield0)
		else:
			_check(cname + ": damage applies", effective_damage > 0.0)

		# Heal. Only meaningful below max HP.
		var hp1: float = p.current_hp
		p.heal(10.0)
		await _frames(1)
		if hp1 < p.max_hp:
			_check(cname + ": heal applies", p.current_hp > hp1)
		else:
			_check(cname + ": heal capped at max", p.current_hp <= p.max_hp)

		# Let bot AI run to catch runtime errors in their ability paths.
		await _frames(40)

		# Death + respawn.
		p.take_damage(999999.0, p)
		await _frames(1)
		_check(cname + ": death detected", p.is_dead)
		p.respawn()
		# Respawn is synchronous; check hp right away so stray bot hits inside
		# the awaited frames can't flake the assertion.
		_check(cname + ": respawn restores hp", is_equal_approx(p.current_hp, p.max_hp))
		await _frames(1)
		_check(cname + ": respawn clears death", not p.is_dead)

		GameManager._clear_entities()
		await _frames(2)

	# --- Rematch path ---
	GameManager.start_match(GameManager.get_class_data("Chara"))
	await _frames(6)
	_check("rematch spawns a fresh match", GameManager.local_player != null
			and GameManager.all_entities.size() == 4)

	print("\n==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if _failures == 0 else "FAILURES", _failures])
	get_tree().quit(1 if _failures > 0 else 0)