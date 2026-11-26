extends RefCounted

## Per-fighter styling for the clips scripts/anim/mmd_rig.gd generates.
##
## Every converted PMX body gets the same neutral clip set from mmd_rig.gd: a
## generic sway, walk, run, swing. That is the right default for an anonymous
## body, but the cast should move the way their own game sprites do - Toriel's
## hands folded in her sleeves, Papyrus's marching strut, Undyne's hunched spear
## stance, Mettaton's showman poses, Asriel floating instead of standing.
##
## This file does not replace those clips; it bends them per fighter. A persona
## is three things:
##   * gains on the arm / leg / bob amplitudes (Papyrus swings wide, Asgore
##     barely swings at all),
##   * offsets added to the generated pose (hands on hips, a forward hunch, a
##     floating hip height),
##   * a pace multiplier on the loops (Papyrus marches quicker, Asgore lumbers).
##
## Offsets use mmd_rig's authored units: arms/thighs/knees take
## (forward swing, twist, outward), the spine/head/hips take plain euler, and
## "bob" is a fraction of body height. Positive outward moves a limb away from
## the body. Rotations are relative to the A-pose correction mmd_rig applies, so
## nothing here needs to know a rig's rest orientation.
##
## Sans is deliberately absent: his GLB ships its own hand-animated clips.

## Which persona a model file belongs to. The key is the GLB's base name, which
## CharacterAnimator passes to MmdRig.build_player (form models included, so
## UndyneUndying.glb and MettatonNEO.glb style themselves).
static func persona_for(model_key: StringName) -> StringName:
	var key := String(model_key).to_lower().replace(" ", "").replace("_", "")
	if key.is_empty() or key.contains("sans"):
		return &""
	if key.contains("undying"):
		return &"undyne_undying"
	if key.contains("omega"):
		return &"omega_flowey"
	if key.contains("neo"):
		return &"mettaton_neo"
	for entry in [[&"papyrus", "papyrus"], [&"toriel", "toriel"], [&"undyne", "undyne"],
			[&"flowey", "flowey"], [&"mettaton", "mettaton"], [&"asgore", "asgore"],
			[&"asriel", "asriel"], [&"frisk", "frisk"], [&"chara", "chara"]]:
		if key.contains(String(entry[1])):
			return entry[0] as StringName
	return &""


## Loop-clock multiplier for [param clip]: 0.8 plays it 25% quicker. Only the
## loops are paced, so a one-shot attack keeps the length its hitbox expects.
static func clip_pace(persona: StringName, clip: StringName) -> float:
	if not (clip == &"idle" or clip == &"walk" or clip == &"run"):
		return 1.0
	match persona:
		&"papyrus":
			return 0.78
		&"undyne", &"undyne_undying":
			return 0.84
		&"mettaton", &"mettaton_neo":
			return 0.9
		&"omega_flowey":
			return 1.45
		&"toriel":
			return 1.12
		&"asgore":
			return 1.2
		&"asriel":
			return 1.3
		&"flowey":
			return 1.15
	return 1.0


## The generated pose for [param clip] at [param t] (0..1 through the clip),
## bent to [param persona]. Returns it untouched for the neutral persona.
static func shape(persona: StringName, clip: StringName, t: float, pose: Dictionary) -> Dictionary:
	if persona == &"":
		return pose
	var out := pose.duplicate(true)
	match persona:
		&"toriel":
			_toriel(clip, t, out)
		&"papyrus":
			_papyrus(clip, t, out)
		&"undyne":
			_undyne(clip, t, out, false)
		&"undyne_undying":
			_undyne(clip, t, out, true)
		&"flowey":
			_flowey(clip, t, out, false)
		&"omega_flowey":
			_flowey(clip, t, out, true)
		&"asgore":
			_asgore(clip, t, out)
		&"mettaton":
			_mettaton(clip, t, out, false)
		&"mettaton_neo":
			_mettaton(clip, t, out, true)
		&"asriel":
			_asriel(clip, t, out)
		&"frisk":
			_frisk(clip, t, out)
		&"chara":
			_chara(clip, t, out)
	return out


# ------------------------------------------------------------------ helpers

static func _add(pose: Dictionary, over: Dictionary) -> void:
	for k in over:
		var v: Variant = over[k]
		if v is Vector3:
			pose[k] = (pose.get(k, Vector3.ZERO) as Vector3) + (v as Vector3)
		else:
			pose[k] = float(pose.get(k, 0.0)) + float(v)


## Amplitudes: a gain below 1 damps the generated motion, above 1 exaggerates
## it. Applied before the persona's own offsets so they stay at their authored
## sizes.
static func _scale(pose: Dictionary, leg: float = 1.0, arm: float = 1.0, bob: float = 1.0,
		torso: float = 1.0) -> void:
	for k in ["thigh_L", "thigh_R", "knee_L", "knee_R", "ankle_L", "ankle_R"]:
		if pose.has(k):
			pose[k] = (pose[k] as Vector3) * leg
	for k in ["arm_L", "arm_R", "elbow_L", "elbow_R", "wrist_L", "wrist_R"]:
		if pose.has(k):
			pose[k] = (pose[k] as Vector3) * arm
	for k in ["spine", "spine2", "neck", "head", "hips"]:
		if pose.has(k):
			pose[k] = (pose[k] as Vector3) * torso
	pose["bob"] = float(pose.get("bob", 0.0)) * bob


## Linear blend of two offset dictionaries (union of keys).
static func _blend(a: Dictionary, b: Dictionary, f: float) -> Dictionary:
	var out := {}
	for k in a:
		var va: Variant = a[k]
		var vb: Variant = b.get(k, Vector3.ZERO if va is Vector3 else 0.0)
		if va is Vector3:
			out[k] = (va as Vector3).lerp(vb as Vector3, f)
		else:
			out[k] = lerpf(float(va), float(vb), f)
	for k in b:
		if not out.has(k):
			var vb: Variant = b[k]
			if vb is Vector3:
				out[k] = (vb as Vector3) * f
			else:
				out[k] = float(vb) * f
	return out


static func _is_one_of(clip: StringName, names: Array) -> bool:
	return names.has(clip)


# ---------------------------------------------------------------- personas

## Toriel: hands folded into her sleeves in front of her, a slow breath and a
## slow look around. She barely moves in her battle sprite; the robe does the
## moving for her. Fires with both hands open, the way she lobs fireballs.
static func _toriel(clip: StringName, t: float, pose: Dictionary) -> void:
	var a := TAU * t
	_scale(pose, 0.55, 0.6, 0.8, 0.8)
	# The sleeves: both arms come forward and in, elbows folded.
	var fold := {"arm_L": Vector3(0.45, 0, -0.26), "arm_R": Vector3(0.48, 0, -0.24),
		"elbow_L": Vector3(1.25, 0, 0), "elbow_R": Vector3(1.2, 0, 0),
		"wrist_L": Vector3(0.15, 0, 0), "wrist_R": Vector3(0.15, 0, 0)}
	if _is_one_of(clip, [&"idle", &"walk", &"run", &"fall"]):
		_add(pose, fold)
	if clip == &"idle":
		_add(pose, {"spine": Vector3(0.01 + 0.012 * sin(a * 2.0), 0, 0.012 * sin(a)),
			"head": Vector3(-0.03, 0.10 * sin(a * 0.5), 0.02 * sin(a * 0.5)),
			"hips": Vector3(0, 0.02 * sin(a), 0.01 * sin(a)),
			"bob": 0.003 * sin(a * 2.0)})
	elif clip == &"walk":
		# Robe glide: the skirt swings, the arms keep their fold.
		_add(pose, {"hips": Vector3(0, 0.05 * sin(a), 0.03 * sin(a * 0.5)),
			"spine2": Vector3(0, 0.04 * sin(a), 0.02 * sin(a * 0.5))})
	elif clip == &"run":
		_add(pose, {"spine": Vector3(0.16, 0, 0), "head": Vector3(-0.12, 0, 0),
			"hips": Vector3(0, 0.06 * sin(a), 0)})
	elif _is_one_of(clip, [&"attack_ranged", &"attack_heavy", &"cast"]):
		# Both palms out: the fire toss from her sprite.
		_add(pose, {"arm_L": Vector3(1.15, 0, 0.12), "arm_R": Vector3(1.15, 0, 0.12),
			"elbow_L": Vector3(0.55, 0, 0), "elbow_R": Vector3(0.55, 0, 0),
			"wrist_L": Vector3(0.35, 0, 0), "wrist_R": Vector3(0.35, 0, 0),
			"spine": Vector3(-0.1, 0, 0), "head": Vector3(0.1, 0, 0)})
	elif clip == &"taunt":
		# A small, warm nod instead of a fist to the sky.
		_add(pose, {"head": Vector3(0.24, 0, 0), "spine": Vector3(0.12, 0, 0),
			"arm_L": Vector3(0.4, 0, -0.1), "arm_R": Vector3(0.4, 0, -0.1),
			"elbow_L": Vector3(1.4, 0, 0), "elbow_R": Vector3(1.4, 0, 0)})


## Papyrus: chest out, hands on his hips, and a bounce he can't stand still for.
## His overworld walk is a full march - big arm swing, high knees, head bobbing
## on every step - so the walk and run get exaggerated instead of damped.
static func _papyrus(clip: StringName, t: float, pose: Dictionary) -> void:
	var a := TAU * t
	_scale(pose, 1.25, 1.35, 2.0, 0.9)
	# His A-pose is much flatter than the other rigs' (the arms rest almost
	# horizontal, and his elbow hinge flexes sideways), so the shared arm-drop
	# correction leaves him in a T-pose. Bring the upper arms down to his sides
	# for every clip; everything else layers on top of that.
	_add(pose, {"arm_L": Vector3(0, 0, -0.85), "arm_R": Vector3(0, 0, -0.85),
		"elbow_L": Vector3(0.55, 0, 0), "elbow_R": Vector3(0.55, 0, 0)})
	if _is_one_of(clip, [&"idle", &"walk", &"run"]):
		# Shoulders back, chest out, arms loose at his sides, chin up.
		_add(pose, {"spine": Vector3(-0.07, 0, 0), "head": Vector3(-0.07, 0, 0)})
	if clip == &"taunt":
		# NYEH HEH HEH: arm thrown at the sky, other hand on the hip.
		_add(pose, {"arm_R": Vector3(2.1, 0, 0.25), "elbow_R": Vector3(0.1, 0, 0),
			"arm_L": Vector3(0.15, 0, 0.45), "elbow_L": Vector3(0.9, 0, 0),
			"spine": Vector3(-0.14, -0.1, 0), "head": Vector3(-0.2, 0.1, 0)})
	if clip == &"idle":
		# A springy two-beat bob, plus a glance left and right.
		_add(pose, {"bob": 0.012 * absf(sin(a * 2.0)),
			"spine": Vector3(0.012 * sin(a * 4.0), 0, 0.02 * sin(a)),
			"head": Vector3(-0.03 * cos(a * 4.0), 0.16 * sin(a * 0.5), 0)})
	elif clip == &"walk":
		# The march: knees up, arms thrown, head leading.
		_add(pose, {"head": Vector3(-0.06 * cos(a * 2.0), 0.08 * sin(a), 0),
			"spine": Vector3(-0.05, -0.12 * sin(a), 0),
			"bob": 0.02 * absf(cos(a))})
	elif clip == &"run":
		_add(pose, {"spine": Vector3(-0.02, -0.18 * sin(a), 0),
			"head": Vector3(-0.1, 0.1 * sin(a), 0)})
	elif clip == &"attack_ranged":
		# The point: one arm straight down the bone, the other still on the hip.
		_add(pose, {"arm_R": Vector3(0.45, 0, -0.1), "elbow_R": Vector3(-0.25, 0, 0),
			"arm_L": Vector3(-0.1, 0, 0.2), "elbow_L": Vector3(0.2, 0, 0),
			"spine": Vector3(0.04, -0.3, 0), "head": Vector3(0, 0.24, 0)})
	elif clip == &"attack_heavy":
		_add(pose, {"head": Vector3(-0.18, 0, 0), "spine": Vector3(-0.12, 0, 0)})
	elif clip == &"hurt":
		# Indignant rather than hurt: a sharp recoil and a stamped foot.
		_add(pose, {"head": Vector3(-0.15, 0, 0), "hips": Vector3(0, 0.15, 0),
			"knee_L": Vector3(0.5, 0, 0)})


## Undyne: hunched forward, feet apart, spear hand up, breathing hard. Her
## battle sprite leans; the UNDYING form doubles down on all of it - spear over
## her head, bigger sway, faster pulse.
static func _undyne(clip: StringName, t: float, pose: Dictionary, undying: bool) -> void:
	var a := TAU * t
	var k := 2.0 if undying else 1.0
	_scale(pose, 1.1, 1.0 * k, 1.0, 1.0)
	# Weight forward, legs braced apart, spear hand raised across the chest.
	var stance := {"spine": Vector3(0.14 * k, 0, 0), "spine2": Vector3(0.05, 0, 0),
		"head": Vector3(-0.1, 0, 0), "hips": Vector3(0.04, 0, 0),
		"thigh_L": Vector3(0, 0, 0.16), "thigh_R": Vector3(0, 0, 0.16),
		"knee_L": Vector3(0.2, 0, 0), "knee_R": Vector3(0.14, 0, 0),
		"arm_R": Vector3(0.95 * k, 0, 0.05), "elbow_R": Vector3(1.35, 0, 0),
		"wrist_R": Vector3(0.3, 0, 0),
		"arm_L": Vector3(0.15, 0, 0.22), "elbow_L": Vector3(0.7, 0, 0)}
	if _is_one_of(clip, [&"idle", &"walk", &"run", &"fall"]):
		_add(pose, stance)
	if clip == &"idle":
		# Quick, impatient breathing with a shift from one foot to the other.
		_add(pose, {"spine": Vector3(0.02 * sin(a * 4.0), 0.03 * sin(a * 2.0), 0.02 * sin(a)),
			"head": Vector3(0, 0.08 * sin(a * 2.0), 0),
			"hips": Vector3(0, 0.06 * sin(a * 2.0), 0),
			"arm_R": Vector3(0.05 * sin(a * 4.0), 0, 0),
			"bob": 0.004 * absf(sin(a * 4.0))})
	elif clip == &"walk":
		# A stomping march: each step lands hard.
		_add(pose, {"hips": Vector3(0, 0.12 * sin(a), 0.04 * sin(a)),
			"bob": 0.014 * absf(cos(a)), "head": Vector3(0, 0.06 * sin(a), 0)})
	elif clip == &"run":
		_add(pose, {"spine": Vector3(0.24 * k, 0, 0), "head": Vector3(-0.2, 0, 0),
			"arm_L": Vector3(-0.6, 0, 0.25), "elbow_L": Vector3(1.1, 0, 0)})
	elif clip == &"attack_ranged":
		# Overhand spear throw: spear arm back, then all the way through.
		_add(pose, {"arm_R": Vector3(0.2, 0, 0.4), "elbow_R": Vector3(0.5, 0, 0),
			"spine2": Vector3(-0.1, -0.35, 0), "head": Vector3(0, 0.2, 0)})
	elif clip == &"cast":
		_add(pose, {"arm_R": Vector3(0.4, 0, 0.65), "arm_L": Vector3(0.3, 0, 0.75),
			"elbow_R": Vector3(0.4, 0, 0), "elbow_L": Vector3(0.5, 0, 0),
			"head": Vector3(-0.2, 0, 0)})
	elif clip == &"taunt":
		_add(pose, {"head": Vector3(-0.16, 0, 0), "arm_R": Vector3(0.3, 0, 0.5),
			"spine": Vector3(-0.1, 0, 0)})


## Flowey: no legs to walk with, so he bobs and sways on the stem, petals
## fluttering, and hops when he moves. Omega Flowey is the same motion at six
## times the size, slower and heavier, with the whole stem lurching.
static func _flowey(clip: StringName, t: float, pose: Dictionary, omega: bool) -> void:
	var a := TAU * t
	var k := 2.4 if omega else 1.0
	_scale(pose, 0.0, 1.0, 1.0, 0.75)
	# Legs are gone; replace the walk's stride with a stem sway.
	if clip == &"idle":
		_add(pose, {"bob": 0.035 * sin(a) * k,
			"spine": Vector3(0.05 * sin(a * 2.0), 0.16 * sin(a), 0.12 * sin(a)),
			"spine2": Vector3(0, 0.1 * sin(a + 0.6), 0.06 * sin(a + 0.6)),
			"head": Vector3(0.06 * sin(a * 2.0), 0.2 * sin(a + 0.3), 0.08 * sin(a + 0.3)),
			"arm_L": Vector3(0, 0, 0.1 * sin(a + 1.0)), "arm_R": Vector3(0, 0, 0.1 * sin(a + 2.0))})
	elif _is_one_of(clip, [&"walk", &"run"]):
		# Hops: up off the ground, stem stretching, then compressing.
		_add(pose, {"bob": 0.055 * maxf(0.0, sin(a)) * k,
			"spine": Vector3(-0.1 * maxf(0.0, sin(a)), 0.12 * sin(a), 0.1 * sin(a)),
			"head": Vector3(0.1 * maxf(0.0, -sin(a)), 0.18 * sin(a), 0),
			"arm_L": Vector3(0.2 * sin(a), 0, 0.25), "arm_R": Vector3(-0.2 * sin(a), 0, 0.25)})
	elif clip == &"attack_ranged":
		# A vine lunge: the whole flower snaps forward and back.
		_add(pose, {"spine": Vector3(0.3, 0, 0), "head": Vector3(0.2, 0, 0),
			"bob": -0.02})
	elif clip == &"cast":
		_add(pose, {"spine": Vector3(-0.25, 0, 0), "head": Vector3(-0.2, 0, 0),
			"arm_L": Vector3(0.4, 0, 0.6), "arm_R": Vector3(0.4, 0, 0.6), "bob": 0.03})
	elif clip == &"taunt":
		# The laugh: head thrown back, petals shaking.
		_add(pose, {"head": Vector3(-0.35, 0, 0.1), "spine": Vector3(-0.15, 0, 0),
			"bob": 0.02 * absf(sin(a * 3.0))})


## Asgore: heavy and still. Barely any arm swing, a slow deep breath, the cape
## moving instead of him. He holds his spear upright at his right side.
static func _asgore(clip: StringName, t: float, pose: Dictionary) -> void:
	var a := TAU * t
	_scale(pose, 0.9, 0.45, 0.7, 0.7)
	var grip := {"arm_R": Vector3(0.3, 0, 0.2), "elbow_R": Vector3(0.5, 0, 0),
		"wrist_R": Vector3(-0.2, 0, 0), "arm_L": Vector3(0.1, 0, 0.35),
		"elbow_L": Vector3(0.45, 0, 0)}
	if _is_one_of(clip, [&"idle", &"walk", &"run"]):
		_add(pose, grip)
	if clip == &"idle":
		# One slow breath per clip rather than a sway.
		_add(pose, {"spine": Vector3(0.015 * sin(a), 0, 0),
			"spine2": Vector3(0.01 * sin(a + 0.4), 0, 0.01 * sin(a * 0.5)),
			"head": Vector3(-0.02, 0.05 * sin(a * 0.5), 0),
			"bob": 0.002 * sin(a)})
	elif clip == &"walk":
		# Lumbering: long slow strides, shoulders hardly moving.
		_add(pose, {"spine": Vector3(0.1, -0.06 * sin(a), 0),
			"head": Vector3(-0.05, 0.05 * sin(a), 0), "hips": Vector3(0, 0.06 * sin(a), 0)})
	elif clip == &"run":
		_add(pose, {"spine": Vector3(0.18, 0, 0), "head": Vector3(-0.12, 0, 0)})
	elif _is_one_of(clip, [&"attack_melee", &"attack_heavy", &"attack_ranged"]):
		# Two-handed trident sweep, all shoulders and hips.
		_add(pose, {"arm_L": Vector3(0.5, 0, 0.2), "arm_R": Vector3(0.5, 0, 0.1),
			"elbow_L": Vector3(0.6, 0, 0), "elbow_R": Vector3(0.5, 0, 0),
			"spine2": Vector3(0, -0.2, 0)})
	elif clip == &"taunt":
		_add(pose, {"head": Vector3(0.2, 0, 0), "spine": Vector3(0.15, 0, 0)})


## Mettaton EX: a showman. Hip out, one hand on it, the other waving at the
## audience; the pose changes halfway through the idle. NEO is the same rig as a
## box: stiff, straight arms, tiny mechanical twitches.
static func _mettaton(clip: StringName, t: float, pose: Dictionary, neo: bool) -> void:
	var a := TAU * t
	if neo:
		_scale(pose, 0.7, 0.35, 0.4, 0.5)
		_add(pose, {"arm_L": Vector3(0.1, 0, 0.12), "arm_R": Vector3(0.1, 0, 0.12),
			"elbow_L": Vector3(-0.2, 0, 0), "elbow_R": Vector3(-0.2, 0, 0),
			"spine": Vector3(-0.04, 0, 0), "head": Vector3(-0.04, 0, 0)})
		if clip == &"idle":
			# Mechanical: a head tick every beat, otherwise dead still.
			var tick := 0.05 if sin(a * 2.0) > 0.0 else 0.0
			_add(pose, {"head": Vector3(0, tick, 0), "bob": 0.001 * absf(sin(a * 4.0))})
		elif _is_one_of(clip, [&"walk", &"run"]):
			_add(pose, {"bob": 0.01 * absf(cos(a)), "hips": Vector3(0, 0.08 * sin(a), 0)})
		elif clip == &"attack_ranged":
			_add(pose, {"arm_R": Vector3(0.5, 0, 0), "elbow_R": Vector3(-0.15, 0, 0)})
		return

	_scale(pose, 1.0, 1.0, 1.1, 0.9)
	if clip == &"idle":
		# Two poses, cross-faded: hand on hip with a wave, then arm up.
		var wave := {"hips": Vector3(0, 0.12, 0.07), "spine": Vector3(0.04, -0.1, -0.03),
			"spine2": Vector3(0, -0.06, 0), "head": Vector3(-0.06, 0.18, 0.04),
			"arm_L": Vector3(0.2, 0, 0.45), "elbow_L": Vector3(1.55, 0, 0),
			"arm_R": Vector3(0.85, 0, 0.6), "elbow_R": Vector3(0.35, 0, 0),
			"wrist_R": Vector3(0, 0, 0.4 * sin(a * 4.0))}
		var up := {"hips": Vector3(0, -0.14, -0.06), "spine": Vector3(0.03, 0.12, 0.02),
			"spine2": Vector3(0, 0.05, 0), "head": Vector3(-0.1, -0.2, -0.03),
			"arm_R": Vector3(2.3, 0, 0.35), "elbow_R": Vector3(0.15, 0, 0),
			"arm_L": Vector3(0.3, 0, 0.5), "elbow_L": Vector3(1.2, 0, 0),
			"bob": 0.006 * sin(a * 2.0)}
		var f := 0.5 - 0.5 * cos(a)
		_add(pose, _blend(wave, up, f))
	elif clip == &"walk":
		# Catwalk: big hip sway, shoulders counter-rotating, chin up.
		_add(pose, {"hips": Vector3(0, 0.22 * sin(a), 0.06 * sin(a)),
			"spine": Vector3(-0.04, -0.18 * sin(a), -0.04 * sin(a)),
			"head": Vector3(-0.1, 0.14 * sin(a), 0.05 * sin(a)),
			"arm_L": Vector3(0, 0, 0.25), "arm_R": Vector3(0, 0, 0.25),
			"bob": 0.012 * absf(cos(a))})
	elif clip == &"run":
		_add(pose, {"hips": Vector3(0, 0.16 * sin(a), 0), "head": Vector3(-0.14, 0, 0),
			"spine": Vector3(-0.06, -0.1 * sin(a), 0)})
	elif clip == &"attack_melee":
		# The chainsaw dash starts with a showy kick.
		_add(pose, {"thigh_R": Vector3(0.9, 0, 0), "knee_R": Vector3(-0.4, 0, 0),
			"spine": Vector3(-0.2, 0, 0), "head": Vector3(-0.1, 0, 0)})
	elif clip == &"cast":
		# Healing spin: arms out and up, head back, mid-twirl.
		_add(pose, {"arm_L": Vector3(0.3, 0, 1.0), "arm_R": Vector3(0.3, 0, 1.0),
			"head": Vector3(-0.25, 0, 0), "spine": Vector3(-0.15, 0, 0),
			"hips": Vector3(0, 0.2 * sin(a), 0)})
	elif clip == &"taunt":
		_add(pose, {"arm_R": Vector3(2.5, 0, 0.4), "arm_L": Vector3(0.2, 0, 0.5),
			"elbow_L": Vector3(1.5, 0, 0), "head": Vector3(-0.2, 0.2, 0),
			"hips": Vector3(0, 0.15, 0.06)})


## Asriel: floats. Toby made him hover because standing looked wrong, so the
## legs hang, the arms stay open, and there is always a slow drift in the bob.
static func _asriel(clip: StringName, t: float, pose: Dictionary) -> void:
	var a := TAU * t
	_scale(pose, 0.25, 0.8, 1.6, 0.7)
	# Nothing to push against: legs trail instead of striding.
	var hover := {"arm_L": Vector3(0.15, 0, 0.85), "arm_R": Vector3(0.15, 0, 0.85),
		"elbow_L": Vector3(0.3, 0, 0), "elbow_R": Vector3(0.3, 0, 0),
		"thigh_L": Vector3(0.15, 0, 0.12), "thigh_R": Vector3(0.1, 0, 0.12),
		"knee_L": Vector3(0.25, 0, 0), "knee_R": Vector3(0.2, 0, 0),
		"ankle_L": Vector3(-0.2, 0, 0), "ankle_R": Vector3(-0.2, 0, 0)}
	if _is_one_of(clip, [&"idle", &"walk", &"run", &"fall", &"land"]):
		_add(pose, hover)
	if clip == &"idle" or clip == &"walk" or clip == &"run":
		_add(pose, {"bob": 0.03 + 0.012 * sin(a),
			"spine": Vector3(0.02 * sin(a + 0.5), 0.04 * sin(a * 0.5), 0.02 * sin(a)),
			"head": Vector3(0.03 * sin(a), 0.06 * sin(a * 0.5), 0),
			"hips": Vector3(0, 0.03 * sin(a * 0.5), 0),
			"arm_L": Vector3(0, 0, 0.06 * sin(a + 1.0)),
			"arm_R": Vector3(0, 0, 0.06 * sin(a + 1.6))})
	elif clip == &"cast":
		_add(pose, {"arm_L": Vector3(0.6, 0, 1.1), "arm_R": Vector3(0.6, 0, 1.1),
			"head": Vector3(-0.2, 0, 0), "bob": 0.05})
	elif _is_one_of(clip, [&"attack_melee", &"attack_ranged"]):
		_add(pose, {"arm_R": Vector3(0.9, 0, 0.35), "elbow_R": Vector3(0.2, 0, 0),
			"spine": Vector3(-0.1, -0.2, 0), "bob": 0.02})
	elif clip == &"taunt":
		_add(pose, {"arm_L": Vector3(0.3, 0, 1.2), "arm_R": Vector3(0.3, 0, 1.2),
			"head": Vector3(-0.3, 0, 0), "bob": 0.06})


## Frisk: a kid. Small steps, hands loose at the sides, a bob on every step and
## an occasional look around. Nothing exaggerated.
static func _frisk(clip: StringName, t: float, pose: Dictionary) -> void:
	var a := TAU * t
	_scale(pose, 1.0, 0.85, 1.2, 1.0)
	if clip == &"idle":
		_add(pose, {"head": Vector3(0.02, 0.12 * sin(a * 0.5), 0.02 * sin(a)),
			"spine": Vector3(0.01 * sin(a * 2.0), 0, 0.02 * sin(a * 0.5)),
			"hips": Vector3(0, 0.03 * sin(a), 0.015 * sin(a)),
			"bob": 0.003 * sin(a * 2.0)})
	elif clip == &"walk":
		_add(pose, {"head": Vector3(-0.03 * cos(a * 2.0), 0.05 * sin(a), 0),
			"bob": 0.012 * absf(cos(a))})
	elif clip == &"run":
		_add(pose, {"spine": Vector3(0.12, 0, 0), "head": Vector3(-0.1, 0, 0)})
	elif clip == &"attack_melee":
		_add(pose, {"head": Vector3(0, 0.15, 0), "spine": Vector3(0, 0.2, 0)})
	elif clip == &"taunt":
		_add(pose, {"arm_R": Vector3(2.2, 0, 0.2), "head": Vector3(-0.15, 0, 0)})


## Chara: head down, shoulders slack, stiller than Frisk, with a slow unsettling
## head tilt. The knife hand hangs a little away from the body.
static func _chara(clip: StringName, t: float, pose: Dictionary) -> void:
	var a := TAU * t
	_scale(pose, 0.85, 0.7, 0.45, 0.8)
	_add(pose, {"head": Vector3(0.16, 0, 0.03), "spine": Vector3(0.06, 0, 0),
		"arm_R": Vector3(0.1, 0, 0.15), "elbow_R": Vector3(0.15, 0, 0)})
	if clip == &"idle":
		# A slow tilt to one side, then back. Barely breathing.
		_add(pose, {"head": Vector3(0.02 * sin(a), 0.05 * sin(a * 0.5), 0.09 * sin(a * 0.5)),
			"spine": Vector3(0.008 * sin(a * 2.0), 0, 0.03 * sin(a * 0.5)),
			"bob": 0.0015 * sin(a * 2.0)})
	elif clip == &"walk":
		_add(pose, {"head": Vector3(0, 0.08 * sin(a), 0.04 * sin(a)),
			"bob": 0.008 * absf(cos(a))})
	elif clip == &"run":
		_add(pose, {"spine": Vector3(0.2, 0, 0), "head": Vector3(-0.1, 0, 0)})
	elif clip == &"attack_melee":
		_add(pose, {"spine": Vector3(0.1, 0.15, 0), "head": Vector3(0.1, -0.1, 0)})
	elif clip == &"taunt":
		_add(pose, {"head": Vector3(-0.3, 0, 0.15), "arm_L": Vector3(0.5, 0, 0.6),
			"elbow_L": Vector3(1.2, 0, 0)})
