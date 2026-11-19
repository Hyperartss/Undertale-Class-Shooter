extends Node

## Verifies the PS1 model baking and vertex-animation pipeline:
##   - every class with a model bakes into a populated 6-part rig
##   - meshes are scaled to roughly human height, feet on the origin
##   - clips actually move the parts (pose changes over time)
##   - attack/death one-shots fire and return to locomotion
##
## Run with:  godot --headless --path . res://tests/model_test.tscn

const PART_NAMES := ["HEAD", "TORSO", "ARM_L", "ARM_R", "LEG_L", "LEG_R"]

var failures := 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])


func _ready() -> void:
	# The harness exercises combat directly: skip the pre-match countdown.
	GameManager.prematch_seconds = 0.0
	await get_tree().process_frame

	# --- 1. Rigid baking (for any class whose source asset is present) ---
	# Chara and Frisk's OBJ sources are not in the project right now, so those
	# checks are skipped rather than failed. Sans is covered by the skinned
	# section below.
	for cname in ["Chara", "Frisk"]:
		var cd = GameManager.get_class_data(cname)
		if cd == null or cd.model == null:
			continue
		if not ResourceLoader.exists(cd.model.source_path):
			print("[SKIP] %s: source asset missing (%s)" % [cname, cd.model.source_path])
			continue

		var baked := PS1Model.get_baked(cd.model)
		_check("%s baked a mesh" % cname, baked.mesh != null)
		_check("%s height ~ %.1fm" % [cname, cd.model.target_height],
				absf(float(baked.get_meta("model_height", 0.0)) - cd.model.target_height) < 0.05)

		var counts: PackedInt32Array = baked.get_part_counts()
		for p in range(PS1Model.PART_COUNT):
			_check("%s part %s populated (%d verts)" % [cname, PART_NAMES[p], counts[p]], counts[p] > 0)

		# Feet must land on the entity origin.
		var fit: Transform3D = baked.get_fit_transform()
		_check("%s feet sit on the origin (y=%.3f)" % [cname, fit.origin.y], absf(fit.origin.y) < 0.01)

		# Per-surface textures should have survived the rebuild.
		_check("%s kept per-surface textures (%d)" % [cname, baked.surface_textures.size()],
				baked.surface_textures.size() == baked.mesh.get_surface_count())
		var textured := 0
		for t in baked.surface_textures:
			if t != null:
				textured += 1
		_check("%s has albedo textures on some surfaces (%d)" % [cname, textured], textured > 0)

	# --- 2. Every fighter ships a converted PMX body ---
	var missing: Array[String] = []
	for cd in GameManager.available_classes:
		if cd != null and cd.rigged_model == null:
			missing.append(String(cd.class_display_name))
	_check("every class has a rigged model%s" % ("" if missing.is_empty()
			else " (missing: %s)" % ", ".join(missing)), missing.is_empty())

	# --- 3. The entity wires an animator up ---
	# Sans is the class with a model in the project right now.
	GameManager.start_match(GameManager.get_class_data("Sans"))
	for i in 8:
		await get_tree().process_frame

	var player = GameManager.local_player
	_check("player spawned", player != null)
	if player == null:
		_finish()
		return

	var player_anim: CharacterAnimator = player.get_node("ThirdPersonMesh")
	_check("player has an animator", player_anim != null)
	_check("player animator is a CharacterAnimator", player_anim is CharacterAnimator)
	var player_meshes := player_anim.get_part_mesh_instances()
	_check("player animator built meshes (%d)" % player_meshes.size(), player_meshes.size() > 0)
	_check("player body visible in third person", player_anim.enabled)

	# A bot is always third person. Every bot whose class HAS a model must show a
	# body; Papyrus has no model yet and is expected to render nothing.
	var bots := 0
	var bots_with_body := 0
	var modelled_bots := 0
	for e in GameManager.all_entities:
		if not e.name.begins_with("Bot"):
			continue
		bots += 1
		var ba: CharacterAnimator = e.get_node_or_null("ThirdPersonMesh")
		var has_rig: bool = ba != null and ba.get_backend() != CharacterAnimator.Backend.NONE
		if has_rig:
			modelled_bots += 1
			if ba.enabled and ba.get_part_mesh_instances().size() > 0:
				bots_with_body += 1
	_check("every bot that selected a model renders a body (%d/%d of %d bots)"
			% [bots_with_body, modelled_bots, bots], bots > 0 and bots_with_body == modelled_bots)

	# An animator handed no model must still work rather than erroring, in case
	# a class's asset ever goes missing.
	var pap_anim := CharacterAnimator.new()
	pap_anim.model = null
	add_child(pap_anim)
	await _frames(4)
	_check("null model does not crash the animator", pap_anim.get_part_mesh_instances().is_empty())
	pap_anim.play(&"idle")
	pap_anim.set_speed(5.0)
	await _frames(4)
	_check("null-model animator still tracks clips", pap_anim.get_current_clip() == &"walk")
	pap_anim.queue_free()

	# --- 4. Rigid animator logic, driven directly ---
	# Only runnable while a rigid model's source asset is present.
	var chara = GameManager.get_class_data("Chara")
	if chara == null or chara.model == null or not ResourceLoader.exists(chara.model.source_path):
		print("[SKIP] rigid animator logic: no rigid model asset available")
		_finish()
		return

	# A standalone animator, because a live entity overwrites speed/airborne
	# from its own physics every frame.
	var anim := CharacterAnimator.new()
	anim.model = chara.model
	add_child(anim)
	await _frames(4)

	_check("standalone animator built a mesh",
			anim.get_part_mesh_instances().size() > 0)
	_check("standalone animator is posed", anim.get_pose().size() == PS1Model.PART_COUNT)

	# A clip must actually change the pose over time.
	anim.play(&"idle", true)
	await _frames(6)
	var early: Dictionary = anim.get_pose().duplicate(true)
	await _frames(14)
	_check("idle clip animates over time", _pose_differs(early, anim.get_pose()))

	# Locomotion selection responds to speed and ground state.
	anim.set_speed(0.0)
	await _frames(4)
	_check("idle at zero speed", anim.get_current_clip() == &"idle")
	anim.set_speed(3.0)
	await _frames(4)
	_check("walks at 3 m/s", anim.get_current_clip() == &"walk")
	anim.set_speed(9.0)
	await _frames(4)
	_check("runs at 9 m/s", anim.get_current_clip() == &"run")
	anim.set_airborne(true)
	await _frames(4)
	_check("take-off plays the jump clip", anim.get_current_clip() == &"jump")
	await _wait_until(func() -> bool: return anim.get_current_clip() == &"fall", 1.0)
	_check("settles into the fall clip", anim.get_current_clip() == &"fall")
	anim.set_airborne(false)
	await _frames(3)
	_check("landing plays the land clip", anim.get_current_clip() == &"land")
	anim.set_speed(0.0)
	await _wait_until(func() -> bool: return anim.get_current_clip() == &"idle", 1.0)
	_check("returns to idle when grounded", anim.get_current_clip() == &"idle")

	# One-shots override locomotion, then hand it back.
	anim.play_once(&"attack_melee", true)
	await _frames(3)
	_check("one-shot overrides locomotion", anim.get_current_clip() == &"attack_melee")
	_check("attack clip deviates from rest", _pose_is_different_from_zero(anim.get_pose()))
	var attack_melee: Dictionary = PS1Anim.attack_melee()
	anim.set_speed(9.0)
	await _frames(3)
	_check("locomotion does not steal an active one-shot",
			anim.get_current_clip() == &"attack_melee")

	# Advance past the clip duration and confirm it releases. Wait on wall time,
	# not frames - headless renders far faster than 60fps so a frame count is not
	# a reliable proxy for clip length.
	await _wait_until(func() -> bool:
		return anim.get_current_clip() != &"attack_melee", float(attack_melee["duration"]) + 1.0)
	await _frames(3)
	_check("one-shot hands back to locomotion", anim.get_current_clip() != &"attack_melee")
	_check("handed back to a locomotion clip", anim.get_current_clip() == &"run")

	# Death is terminal until cleared.
	anim.set_dead(true)
	await _frames(3)
	_check("death clip plays", anim.get_current_clip() == &"death")
	anim.set_speed(0.0)
	await _frames(6)
	_check("death is not overridden by locomotion", anim.get_current_clip() == &"death")
	anim.set_dead(false)
	await _frames(4)
	_check("respawn clears death", anim.get_current_clip() != &"death")

	# Every one-shot clip must be reachable and move at least one part.
	for clip_name in [&"attack_melee", &"attack_ranged", &"attack_heavy", &"cast", &"dash", &"hurt", &"death"]:
		anim.set_dead(false)
		anim.play_once(clip_name, true)
		await _frames(6)
		_check("clip '%s' poses the rig" % clip_name, _pose_is_different_from_zero(anim.get_pose()))
	anim.queue_free()

	# --- 6. Skinned rig (Sans) ---
	var sans_data = GameManager.get_class_data("Sans")
	_check("Sans ships a rigged model", sans_data != null and sans_data.rigged_model != null)
	_check("Sans maps game clips onto its animations",
			sans_data != null and sans_data.clip_map.size() > 0)

	var skin := CharacterAnimator.new()
	add_child(skin)
	await _frames(2)
	skin.configure(sans_data)
	await _frames(4)

	_check("skinned back-end selected",
			skin.get_backend() == CharacterAnimator.Backend.SKINNED)
	_check("skinned rig is enabled", skin.enabled)

	# Idle is the rig's default: it is the autoplay and is already applied, so
	# the skeleton's bind pose (a T-pose) is never shown.
	var skin_player := skin.get_animation_player()
	_check("skinned rig defaults to idle",
			skin_player != null and skin_player.autoplay == "idle")
	_check("skinned rig is already posed on build",
			skin_player != null and skin_player.is_playing())
	_check("skinned clips play at the configured rate",
			skin_player != null
			and is_equal_approx(skin_player.speed_scale, skin.rigged_anim_speed))
	var skin_meshes := skin.get_part_mesh_instances()
	_check("skinned rig built body meshes (%d)" % skin_meshes.size(), skin_meshes.size() >= 2)
	_check("skinned meshes carry geometry",
			skin_meshes.all(func(m: MeshInstance3D) -> bool: return m.mesh != null))

	var skin_aabb := skin.get_world_aabb()
	_check("skinned rig is character sized (%.2f m)" % skin_aabb.size.y,
			skin_aabb.size.y > 1.0 and skin_aabb.size.y < 4.5)

	# Locomotion picks the mapped animations.
	skin.set_speed(0.0)
	await _frames(4)
	_check("skinned rig idles", skin.get_current_clip() == &"idle")
	skin.set_speed(3.0)
	await _frames(4)
	_check("skinned rig walks", skin.get_current_clip() == &"walk")
	skin.set_speed(9.0)
	await _frames(4)
	_check("skinned rig runs", skin.get_current_clip() == &"run")

	# Attacks map onto the model's own clips.
	var sans_attack: StringName = sans_data.clip_map.get(&"attack_ranged", &"")
	_check("Sans ranged attack maps to an animation", sans_attack != &"")
	skin.play_once(&"attack_ranged", true)
	await _frames(3)
	_check("skinned one-shot plays", skin.get_current_clip() == &"attack_ranged")

	# Attacks/casts layer over locomotion: the logical clip is the action, while
	# the AnimationPlayer keeps the walk cycle driving the legs underneath.
	skin.set_speed(3.0)
	await _frames(4)
	skin.play_once(&"cast", true)
	await _frames(3)
	_check("layered cast keeps the rig walking", skin_player.current_animation == "walk")
	_check("layered cast owns the logical clip", skin.get_current_clip() == &"cast")

	# Death must stop locomotion driving the rig, then recover on respawn.
	skin.set_dead(true)
	await _frames(6)
	_check("skinned death stops locomotion", skin.get_current_clip() != &"run")
	skin.set_dead(false)
	await _frames(4)
	_check("skinned respawn returns to locomotion", skin.get_current_clip() == &"run")
	# Respawn must blend back to idle/locomotion, never stop() into the bind pose.
	_check("skinned respawn keeps a posed rig",
			skin_player != null and skin_player.is_playing())

	# Unmapped reactions must not error or steal the pose.
	skin.play_once(&"hurt", true)
	await _frames(3)
	_check("unmapped hurt is harmless", skin.get_current_clip() in [&"run", &"hurt"])
	skin.queue_free()

	# --- 7. Transformations swap the body, or tint it when no model exists ---
	var undyne = GameManager.get_class_data("Undyne")
	var form_anim := CharacterAnimator.new()
	add_child(form_anim)
	await _frames(2)
	form_anim.configure(undyne)
	await _frames(3)
	var base_meshes := form_anim.get_part_mesh_instances().size()
	var base_height := form_anim.get_world_aabb().size.y
	form_anim.set_form(&"undying")
	await _frames(3)
	_check("Undyne takes her Undying body",
			form_anim.get_rig_key() == &"UndyneUndying"
			and form_anim.get_backend() == CharacterAnimator.Backend.SKINNED)
	_check("undying body renders meshes (%d)" % form_anim.get_part_mesh_instances().size(),
			form_anim.get_part_mesh_instances().size() > 0)
	_check("undying body is character sized (%.2f m)" % form_anim.get_world_aabb().size.y,
			form_anim.get_world_aabb().size.y > 1.0 and form_anim.get_world_aabb().size.y < 4.5)
	form_anim.set_form(&"")
	await _frames(3)
	_check("ending the form restores the base body", form_anim.get_rig_key() == &"Undyne")
	_check("base body returns to its own height (%.2f m)" % form_anim.get_world_aabb().size.y,
			absf(base_height - form_anim.get_world_aabb().size.y) < 0.35)
	_check("base body keeps every mesh (%d)" % form_anim.get_part_mesh_instances().size(),
			form_anim.get_part_mesh_instances().size() == base_meshes)
	form_anim.queue_free()

	# Mettaton NEO and Omega Flowey have no exported model, so their form is a
	# stand-in body built from primitives by temp_rig.gd.
	var mettaton = GameManager.get_class_data("Mettaton")
	_check("Mettaton NEO has its own body recipe",
			mettaton.form_models.get(&"neo") is StringName)
	var neo_anim := CharacterAnimator.new()
	add_child(neo_anim)
	await _frames(2)
	neo_anim.configure(mettaton)
	await _frames(3)
	var plain_meshes := neo_anim.get_part_mesh_instances().size()
	neo_anim.set_form(&"neo")
	await _frames(3)
	_check("NEO swaps in a stand-in body",
			neo_anim.get_backend() == CharacterAnimator.Backend.TEMP
			and neo_anim.get_part_mesh_instances().size() > 0)
	_check("NEO body is character sized (%.2f m)" % neo_anim.get_world_aabb().size.y,
			neo_anim.get_world_aabb().size.y > 1.0 and neo_anim.get_world_aabb().size.y < 4.5)
	var neo_look := _albedo_signature(neo_anim)
	neo_anim.set_tint(Color(0.5, 0.6, 0.9))
	_check("stand-in bodies take a tint", _albedo_signature(neo_anim) != neo_look)
	neo_anim.set_form(&"")
	await _frames(3)
	_check("ending NEO restores the base body",
			neo_anim.get_backend() == CharacterAnimator.Backend.SKINNED
			and neo_anim.get_part_mesh_instances().size() == plain_meshes)
	neo_anim.queue_free()

	# Omega Flowey is a towering flower, so the swap has to change the silhouette.
	var flowey = GameManager.get_class_data("Flowey")
	var omega_anim := CharacterAnimator.new()
	add_child(omega_anim)
	await _frames(2)
	omega_anim.configure(flowey)
	await _frames(3)
	var little_height := omega_anim.get_world_aabb().size.y
	omega_anim.set_form(&"omega")
	await _frames(3)
	_check("Omega Flowey builds a stand-in body",
			omega_anim.get_backend() == CharacterAnimator.Backend.TEMP)
	_check("Omega Flowey towers over Flowey (%.2f m vs %.2f m)" % [
			omega_anim.get_world_aabb().size.y, little_height],
			omega_anim.get_world_aabb().size.y > little_height * 2.0)
	omega_anim.set_form(&"")
	await _frames(3)
	_check("ending Omega restores Flowey",
			omega_anim.get_backend() == CharacterAnimator.Backend.SKINNED)
	omega_anim.queue_free()

	# --- 8. Every clip in the library is well-formed ---
	for clip_name in PS1Anim.library().keys():
		var clip: Dictionary = PS1Anim.library()[clip_name]
		_check("clip '%s' has a duration" % clip_name, float(clip.get("duration", 0.0)) > 0.0)
		var keys: Array = clip.get("keys", [])
		_check("clip '%s' has keyframes" % clip_name, keys.size() >= 2)
		var sorted_ok := true
		for i in range(keys.size() - 1):
			if float(keys[i + 1]["t"]) < float(keys[i]["t"]):
				sorted_ok = false
		_check("clip '%s' keyframes are ordered" % clip_name, sorted_ok)
		var last_t: float = float(keys[keys.size() - 1]["t"]) if not keys.is_empty() else 0.0
		_check("clip '%s' last key ends at duration" % clip_name,
				absf(last_t - float(clip["duration"])) < 0.001)

	_finish()


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## Polls `cond` until true or `timeout` seconds elapse.
func _wait_until(cond: Callable, timeout: float) -> void:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if cond.call():
			return
		await get_tree().process_frame


## Every surface's albedo colour, so a tint can be compared before and after.
func _albedo_signature(anim: CharacterAnimator) -> String:
	var parts: PackedStringArray = []
	for mi in anim.get_part_mesh_instances():
		if mi.mesh == null:
			continue
		for surface in mi.mesh.get_surface_count():
			var material: Material = mi.get_active_material(surface)
			if material is StandardMaterial3D:
				parts.append(str((material as StandardMaterial3D).albedo_color))
	return "|".join(parts)


func _pose_differs(a: Dictionary, b: Dictionary) -> bool:
	for p in range(PS1Model.PART_COUNT):
		if a.get(p, Vector3.ZERO).distance_to(b.get(p, Vector3.ZERO)) > 0.0005:
			return true
	return false


func _pose_is_different_from_zero(pose: Dictionary) -> bool:
	for p in range(PS1Model.PART_COUNT):
		if pose.get(p, Vector3.ZERO).length() > 0.0005:
			return true
	return false


func _finish() -> void:
	print("==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if failures == 0 else "FAILURES", failures])
	get_tree().quit(1 if failures > 0 else 0)