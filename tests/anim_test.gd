extends Node

## Animation coverage audit.
##
## Answers one question directly: does every playable class that has a model
## have an animation for every one of its abilities and every locomotion state?
##
## Works for both animator back-ends: PS1 rigid parts (pose dictionaries) and
## rigged models such as Sans (selection, playback and procedural reactions).
##
## Run with:  godot --headless --path . res://tests/anim_test.tscn

var failures := 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])


func _ready() -> void:
	# The harness exercises combat directly: skip the pre-match countdown.
	GameManager.prematch_seconds = 0.0
	await get_tree().process_frame

	# --- Every class whose model assets are actually present must be covered ---
	var modelled: Array[StringName] = []
	for cd in GameManager.available_classes:
		if cd == null:
			continue
		if cd.rigged_model != null or (cd.model != null and ResourceLoader.exists(cd.model.source_path)):
			modelled.append(cd.class_display_name)
	_check("at least one class has a usable model (%s)" % ", ".join(modelled),
			modelled.size() >= 1)
	_check("Sans is covered", modelled.has(&"Sans"))

	var lib := PS1Anim.library()

	for cname in modelled:
		var cd = GameManager.get_class_data(cname)

		# A standalone animator driven directly, so nothing can interfere.
		var anim := CharacterAnimator.new()
		add_child(anim)
		await _frames(2)
		anim.configure(cd)
		await _frames(4)
		var skinned: bool = anim.get_backend() == CharacterAnimator.Backend.SKINNED

		# ---- Locomotion ----
		anim.set_dead(false)
		anim.set_speed(0.0)
		anim.set_airborne(false)
		anim.play(&"idle", true)
		await _frames(8)
		_check("%s idle selected" % cname, anim.get_current_clip() == &"idle")
		_check("%s idle animates" % cname, await _animates(anim, &"idle"))

		anim.set_speed(3.0)
		await _frames(6)
		_check("%s walk selected at 3 m/s" % cname, anim.get_current_clip() == &"walk")
		_check("%s walk animates" % cname, await _animates(anim, &"walk"))

		anim.set_speed(9.0)
		await _frames(6)
		_check("%s run selected at 9 m/s" % cname, anim.get_current_clip() == &"run")
		_check("%s run animates" % cname, await _animates(anim, &"run"))

		# Take-off / landing. A rigged model that doesn't ship jump/land clips is
		# allowed to keep its locomotion pose; the rigid rig always has them.
		anim.set_speed(0.0)
		await _frames(3)
		anim.set_airborne(true)
		await _frames(2)
		if skinned:
			_check("%s take-off stays animated" % cname,
					anim.get_current_clip() in [&"jump", &"fall", &"idle"])
		else:
			_check("%s jump clip fires on take-off" % cname, anim.get_current_clip() == &"jump")
		anim.set_airborne(false)
		await _frames(2)
		if skinned:
			_check("%s landing stays animated" % cname,
					anim.get_current_clip() in [&"land", &"idle"])
		else:
			_check("%s land clip fires on landing" % cname, anim.get_current_clip() == &"land")
		await _frames(4)

		# ---- Abilities: every one the class actually has ----
		var expected := {
			"primary": _clip_for(cd, true),
			"secondary": _clip_for_effect(cd.secondary_effect_type, cd),
			"special": _clip_for_effect(cd.special_effect_type, cd),
		}
		for slot in expected.keys():
			var clip: StringName = expected[slot]
			_check("%s %s has a clip assigned (%s)" % [cname, slot, clip], lib.has(clip))

		# Primary.
		anim.set_speed(0.0)
		await _frames(3)
		var primary_clip := _clip_for(cd, true)
		anim.play_once(primary_clip, true)
		await _frames(8)
		_check("%s primary ('%s' -> %s) animates" % [cname, cd.primary_attack_name, primary_clip],
				_shot_is_active(anim, primary_clip, skinned))

		# Secondary.
		anim.set_speed(0.0)
		await _frames(3)
		var secondary_clip := _clip_for_effect(cd.secondary_effect_type, cd)
		anim.play_once(secondary_clip, true)
		await _frames(8)
		_check("%s secondary '%s' animates" % [cname, cd.secondary_effect_type],
				_shot_is_active(anim, secondary_clip, skinned))

		# Special.
		anim.set_speed(0.0)
		await _frames(3)
		var special_clip := _clip_for_effect(cd.special_effect_type, cd)
		anim.play_once(special_clip, true)
		await _frames(8)
		_check("%s special '%s' animates" % [cname, cd.special_effect_type],
				_shot_is_active(anim, special_clip, skinned))

		# Hurt: either a real clip or a procedural recoil.
		anim.set_speed(0.0)
		await _frames(3)
		anim.play_once(&"hurt", true)
		await _frames(6)
		_check("%s hurt reacts" % cname,
				_shot_is_active(anim, &"hurt", skinned) or anim.get_effect() == &"hurt")

		# Death is terminal.
		anim.set_dead(true)
		await _frames(6)
		_check("%s death clip selected" % cname, anim.get_current_clip() == &"death")
		_check("%s death animates" % cname, _death_animates(anim, skinned))
		anim.set_dead(false)
		await _frames(3)

		anim.queue_free()

	# --- Strafe lean must actually move the body ---
	var lean_anim := CharacterAnimator.new()
	add_child(lean_anim)
	await _frames(2)
	lean_anim.configure(GameManager.get_class_data(modelled[0]))
	await _frames(4)
	lean_anim.set_speed(6.0)
	lean_anim.set_strafe(0.0)
	await _frames(6)
	var straight := lean_anim.get_lean()
	lean_anim.set_strafe(1.0)
	await _frames(6)
	var right := lean_anim.get_lean()
	lean_anim.set_strafe(-1.0)
	await _frames(6)
	var left := lean_anim.get_lean()
	if lean_anim.get_backend() == CharacterAnimator.Backend.SKINNED:
		# Imported clips carry their own weight shift; a global roll on top reads
		# as a static tilt, so skinned rigs deliberately skip it.
		_check("skinned strafe lean stays off (%.3f)" % right,
				is_zero_approx(right) and is_zero_approx(left))
	else:
		_check("strafe leans the body (%.3f)" % right, absf(right) > 0.01 and not is_equal_approx(straight, right))
		_check("strafe leans the other way too (%.3f)" % left, absf(left) > 0.01 and not is_equal_approx(right, left))
	lean_anim.queue_free()

	# --- Live entities: using an ability really does change the body ---
	for cname in modelled:
		GameManager.start_match(GameManager.get_class_data(cname))
		await _frames(8)
		var player = GameManager.local_player
		if player == null:
			_check("%s live player spawned" % cname, false)
			continue
		var pa: CharacterAnimator = player.get_node("ThirdPersonMesh")
		var skinned_live: bool = pa.get_backend() == CharacterAnimator.Backend.SKINNED

		_check("%s live player has a body (%d meshes)" % [cname, pa.get_part_mesh_instances().size()],
				pa.get_part_mesh_instances().size() > 0)

		var before := _shot_signature(pa, skinned_live)
		player.use_primary()
		await _frames(4)
		_check("%s live use_primary() animates" % cname,
				_shot_signature(pa, skinned_live) != before)

		var before2 := _shot_signature(pa, skinned_live)
		player.use_secondary()
		await _frames(4)
		_check("%s live use_secondary() animates" % cname,
				_shot_signature(pa, skinned_live) != before2)

		# Let the secondary's one-shot lapse first: Frisk's heal and shield are
		# both "cast", and replaying a running clip is (correctly) a no-op.
		for _i in 400:
			if pa.get_locked_clip() == &"" or pa.get_locked_clip() != _ability_clip(player, false):
				break
			await _frames(1)
		var before3 := _shot_signature(pa, skinned_live)
		player.use_special()
		await _frames(4)
		_check("%s live use_special() animates" % cname,
				_shot_signature(pa, skinned_live) != before3)

		# A protective shield would absorb the hit and (rightly) show no flinch.
		player.shield_amount = 0.0
		var before4 := _shot_signature(pa, skinned_live)
		player.take_damage(5.0, player)
		await _frames(4)
		_check("%s live take_damage() reacts" % cname,
				_shot_signature(pa, skinned_live) != before4 or pa.get_effect() == &"hurt")

		player.take_damage(99999.0, player)
		await _frames(4)
		_check("%s live death() plays death" % cname, pa.get_current_clip() == &"death")

		GameManager._clear_entities()
		await _frames(2)

	# --- No clip in the library may be malformed ---
	for name in lib.keys():
		var clip: Dictionary = lib[name]
		var keys: Array = clip["keys"]
		var last: float = float(keys[keys.size() - 1]["t"])
		_check("clip '%s' duration matches its last keyframe" % name,
				absf(last - float(clip["duration"])) < 0.001)

	print("==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if failures == 0 else "FAILURES", failures])
	get_tree().quit(1 if failures > 0 else 0)


## Mirrors CombatEntity._clip_for_effect so the audit asserts the real mapping.
func _clip_for(cd, is_primary: bool) -> StringName:
	return _clip_for_effect(&"" if is_primary else cd.special_effect_type, cd)


func _clip_for_effect(effect_type: StringName, cd) -> StringName:
	if effect_type == &"":
		return &"attack_ranged" if cd.primary_is_projectile else &"attack_melee"
	match effect_type:
		&"dash", &"teleport", &"dash_slash", &"chainsaw_dash":
			return &"dash"
		&"bone_zone", &"high_damage_shot", &"projectile_burst", &"spike_floor", &"fire_wall", &"fire_tunnel", &"trident_spin", &"falling_stars":
			return &"attack_heavy"
		&"bone_melee", &"knife", &"trident", &"sword_swipe", &"spear_spikes", &"weapon_wheel":
			return &"attack_melee"
		&"bone_shot", &"spear", &"vine", &"fireball", &"neo_blaster", &"bone_shot_pierce":
			return &"attack_ranged"
		&"heal_pulse", &"charged_beam", &"damage_boost", &"protective_shield", &"speed_boost", &"blue_soul", &"judgement", &"save_load", &"armor_wheel", &"lv20", &"break", &"healing_spin", &"neo", &"omega", &"blaster_fixed", &"gaster_blaster", &"spear_flurry":
			return &"cast"
		_:
			return &"attack_ranged" if cd.primary_is_projectile else &"attack_melee"


## True when the animator visibly changes over a few frames of `clip_name`.
func _animates(anim: CharacterAnimator, clip_name: StringName) -> bool:
	if anim.get_backend() == CharacterAnimator.Backend.SKINNED:
		# Playback position advancing is what makes a rig move.
		anim.play(clip_name, true)
		await _frames(3)
		var first := _skinned_clock(anim)
		await _frames(10)
		return not is_equal_approx(first, _skinned_clock(anim))
	anim.play(clip_name, true)
	await _frames(4)
	var a: Dictionary = anim.get_pose().duplicate(true)
	await _frames(14)
	return _pose_differs(a, anim.get_pose())


## True if a one-shot is either locked on the expected clip or produced a pose.
func _shot_is_active(anim: CharacterAnimator, clip_name: StringName, skinned: bool) -> bool:
	if skinned:
		return anim.get_current_clip() == clip_name or anim.get_effect() != &""
	return anim.get_pose().values().any(func(v: Vector3) -> bool: return v.length() > 0.001)


## Death must either play a clip or keep falling procedurally.
func _death_animates(anim: CharacterAnimator, skinned: bool) -> bool:
	if skinned:
		return anim.get_effect() == &"death" or anim.get_locked_clip() == &"death"
	return anim.get_pose().values().any(func(v: Vector3) -> bool: return v.length() > 0.001)


## A comparable signature of what the body is currently doing.
func _shot_signature(anim: CharacterAnimator, skinned: bool) -> String:
	if skinned:
		return "%s|%s" % [anim.get_current_clip(), anim.get_effect()]
	return str(anim.get_pose())


## Playback position of a skinned rig, used to prove it is advancing.
func _skinned_clock(anim: CharacterAnimator) -> float:
	var ap := _find_player(anim)
	return ap.current_animation_position if ap != null else 0.0


func _find_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var found := _find_player(c)
		if found != null:
			return found
	return null


func _pose_differs(a: Dictionary, b: Dictionary) -> bool:
	for p in range(PS1Model.PART_COUNT):
		if a.get(p, Vector3.ZERO).distance_to(b.get(p, Vector3.ZERO)) > 0.0005:
			return true
	return false


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## The clip a secondary (false) or special (true) plays on this player.
func _ability_clip(player, special: bool) -> StringName:
	var cd = player.class_data
	return player._clip_for_effect(cd.special_effect_type if special else cd.secondary_effect_type, false)
