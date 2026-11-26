extends RefCounted
## Procedural animation for MMD-derived rigs (see tools/pmx_to_glb.py).
##
## A converted PMX model has a skeleton and a mesh but no clips, and its rest
## pose is an A-pose with the arms held out. This builds an AnimationPlayer with
## the game's clip names (idle, walk, run, attack_*, cast, dash, fall) from
## code, so the rest of CharacterAnimator treats it like any other skinned rig.
##
## Bone names come from the <model>.rig.json that the converter writes next to
## the GLB. Poses are authored as small Euler rotations per body part; they are
## turned into bone rotations using each bone's own rest orientation, and MMD
## "append rotation" bones (the leg D-bones that actually carry the skin, twist
## bones) are driven from their source bone, like MMD does.

const FPS := 30.0

## Clips edited in the animation editor; they replace the generated ones.
const AnimStore := preload("res://scripts/anim/anim_store.gd")
## Per-fighter styling of the generated poses (scripts/anim/anim_styles.gd).
const AnimStyles := preload("res://scripts/anim/anim_styles.gd")

## Body parts the poses address. Each maps to a bone through the sidecar.
const PARTS: Array[String] = [
	"hips", "spine", "spine2", "neck", "head",
	"arm_L", "arm_R", "elbow_L", "elbow_R", "wrist_L", "wrist_R",
	"thigh_L", "thigh_R", "knee_L", "knee_R", "ankle_L", "ankle_R",
]

## Clips this class can generate: name -> [length in seconds, loops].
const CLIPS := {
	&"idle": [3.2, true],
	&"walk": [0.9, true],
	&"run": [0.6, true],
	&"jump": [0.45, false],
	&"fall": [1.0, true],
	&"land": [0.30, false],
	&"attack_melee": [0.5, false],
	&"attack_ranged": [0.4, false],
	&"attack_heavy": [0.9, false],
	&"cast": [0.8, false],
	&"dash": [0.35, false],
	# Second melee swing (a backhand), alternated with attack_melee.
	&"attack_melee_2": [0.5, false],
	# Flinch when hit: layered, so the legs keep running.
	&"hurt": [0.32, false],
	# Going limp; CharacterAnimator's fall tips the body over on top of this.
	&"death": [0.9, false],
	# Rising out of a crouch as the SOUL reforms.
	&"spawn": [0.55, false],
	# Victory flex: the taunt key, a bot after a kill, the winners at the end.
	&"taunt": [1.7, false],
	# Fighter-select stage only: the entrance pose when the fighter is picked,
	# then a long showcase loop (see scripts/ui/class_select.gd).
	&"menu_intro": [1.4, false],
	&"menu": [5.0, true],
}

## Clips that only move the upper body; they layer over the leg cycle.
const UPPER_ONLY: Array[StringName] = [&"attack_melee", &"attack_melee_2", &"attack_ranged",
		&"attack_heavy", &"cast", &"hurt"]

var _skel: Skeleton3D
var _part_bone: Dictionary = {}     # part name -> bone index
var _side: Dictionary = {}          # "L" / "R" -> +1.0 or -1.0 (sign of the limb's X)
var _base: Dictionary = {}          # part -> Quaternion that lowers the A-pose arms
## Rotation taking the rig's own up axis to +Y. Poses are authored with +Y up,
## and converted FBX rigs often keep their source axes (Z-up), so every pose
## rotation has to be mapped through this or it spins about the wrong axis.
var _up_basis := Quaternion.IDENTITY
var _copies: Array = []             # [dest bone, source bone, weight]
var _body_height: float = 20.0
var _center_rest: Vector3 = Vector3.ZERO
var _bob_dir: Vector3 = Vector3.UP
var _lower_bones: Dictionary = {}   # bone index -> true for hips, legs and their copies
## Key the animation editor saves this rig's edits under (its file name).
var _model_key: StringName = &""
## Which fighter's movement style to bend the generated poses with, or &"" for
## the neutral set. See scripts/anim/anim_styles.gd.
var _persona: StringName = &""


## Reads the converter's sidecar next to [param model_path]. Empty when absent.
static func load_sidecar(model_path: String) -> Dictionary:
	if model_path.is_empty():
		return {}
	var path := model_path.get_basename() + ".rig.json"
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	var data: Variant = JSON.parse_string(text)
	if data is Dictionary:
		return data
	return {}


## Builds an AnimationPlayer (not yet in the tree) holding every clip, or null if
## the skeleton lacks the bones needed to animate it.
func build_player(root: Node3D, skeleton: Skeleton3D, sidecar: Dictionary,
		model_key: StringName = &"") -> AnimationPlayer:
	_skel = skeleton
	_model_key = model_key
	_persona = AnimStyles.persona_for(model_key)
	if not _resolve(sidecar):
		return null

	var player := AnimationPlayer.new()
	player.name = "MmdAnimationPlayer"
	player.add_animation_library("", build_library(root))
	return player


## Every clip this rig generates, as a fresh library. Rebuilt from scratch so
## the animation editor can refresh one in place after an edit.
func build_library(root: Node3D) -> AnimationLibrary:
	var lib := AnimationLibrary.new()
	for clip_name in CLIPS:
		lib.add_animation(clip_name, _make_clip(root, clip_name,
				clip_length(clip_name), clip_loops(clip_name)))
	return lib


## Length of [param clip], honouring a saved edit. Loops are paced per fighter,
## so Papyrus's march is quicker than Asgore's lope.
func clip_length(clip: StringName) -> float:
	var edit := AnimStore.get_clip(_model_key, clip)
	if not edit.is_empty():
		return float(edit.get("length", CLIPS[clip][0]))
	return float(CLIPS[clip][0]) * AnimStyles.clip_pace(_persona, clip)


## Whether [param clip] loops, honouring a saved edit.
func clip_loops(clip: StringName) -> bool:
	var edit := AnimStore.get_clip(_model_key, clip)
	return bool(edit.get("loop", CLIPS[clip][1])) if not edit.is_empty() else bool(CLIPS[clip][1])


## The generated pose for [param clip] at [param time] seconds, before any saved
## edit. The animation editor seeds a new key from this.
func placeholder_pose(clip: StringName, time: float) -> Dictionary:
	var info: Array = CLIPS.get(clip, [1.0, false])
	var length := maxf(float(info[0]), 0.0001)
	var at := fposmod(time, length) if bool(info[1]) else clampf(time, 0.0, length)
	return _pose_for(clip, at / length)


## Bone rotations for a per-part pose. Public so the animation editor can pose a
## rig without rebuilding its clips.
func solve(pose: Dictionary) -> Dictionary:
	return _solve(pose)


# ------------------------------------------------------------------- setup

func _find_bone(bone_name: String) -> int:
	if bone_name.is_empty():
		return -1
	var i := _skel.find_bone(bone_name)
	if i >= 0:
		return i
	# The importer may have rewritten the name; try the usual changes.
	var alt := bone_name.replace(" ", "_")
	i = _skel.find_bone(alt)
	if i >= 0:
		return i
	var lowered := bone_name.to_lower()
	for b in _skel.get_bone_count():
		var n := _skel.get_bone_name(b).to_lower()
		if n == lowered or n == alt.to_lower():
			return b
	return -1


func _global_rest(bone: int) -> Transform3D:
	return _skel.get_bone_global_rest(bone)


func _resolve(sidecar: Dictionary) -> bool:
	var parts: Dictionary = sidecar.get("parts", {})
	if parts.is_empty():
		push_error("[MmdRig] no part map in rig.json; cannot animate this model")
		return false

	for part in PARTS:
		var b := _find_bone(str(parts.get(part, "")))
		if b >= 0:
			_part_bone[part] = b
	# Only the torso and head are required: Flowey is a flower with no arms or
	# legs, and his rig still animates the stem and face.
	for must in ["spine", "head"]:
		if not _part_bone.has(must):
			push_error("[MmdRig] bone for '%s' not found in the skeleton" % must)
			return false

	var root_bone := _find_bone(str(parts.get("root", "")))
	if root_bone >= 0:
		_center_rest = _skel.get_bone_rest(root_bone).origin
		_part_bone["root"] = root_bone
	_body_height = maxf(float(sidecar.get("max_y", 20.0)) - float(sidecar.get("min_y", 0.0)), 1.0)

	# Where "up" is in this skeleton: from the hips to the head. MMD rigs are
	# already Y-up (identity); an FBX rig that kept Z-up needs the whole pose
	# rotated into its own space.
	_up_basis = Quaternion.IDENTITY
	if _part_bone.has("hips") and _part_bone.has("head"):
		var up_dir := (_global_rest(_part_bone["head"]).origin
				- _global_rest(_part_bone["hips"]).origin)
		if up_dir.length() > 0.001:
			_up_basis = Quaternion(up_dir.normalized(), Vector3.UP)

	# The bounce has to travel along that same "up", in the root bone's own
	# parent frame and in the skeleton's own units. A Z-up FBX rig bounced
	# along Y otherwise slides forward and back instead of up and down, and a
	# sidecar measured in the source file's units (centimetres) makes that
	# slide metres long.
	_bob_dir = Vector3.UP
	if _part_bone.has("hips") and _part_bone.has("head"):
		var span := _global_rest(_part_bone["head"]).origin - _global_rest(_part_bone["hips"]).origin
		if span.length() > 0.001:
			_bob_dir = span.normalized()
			# Hips to head is roughly a third of a body or more.
			_body_height = minf(_body_height, span.length() / 0.33)
	if root_bone >= 0:
		var root_parent := _skel.get_bone_parent(root_bone)
		if root_parent >= 0:
			_bob_dir = (_global_rest(root_parent).basis.orthonormalized().inverse() * _bob_dir).normalized()

	# Which side of the body each limb sits on.
	for side in ["L", "R"]:
		if not _part_bone.has("arm_" + side):
			continue
		var arm: int = _part_bone["arm_" + side]
		_side[side] = 1.0 if _global_rest(arm).origin.x >= 0.0 else -1.0

	# Rotations that take the A-pose arms down to the sides. Everything the clips
	# do to an arm is layered on top of these.
	for side in ["L", "R"]:
		if not _part_bone.has("arm_" + side):
			continue
		var s: float = _side.get(side, 1.0)
		var arm: int = _part_bone["arm_" + side]
		var arm_target := Vector3(s * 0.10, -1.0, 0.0).normalized()
		var arm_dir := _up_basis * _limb_dir(arm, _part_bone.get("elbow_" + side, -1))
		var q_arm := Quaternion(arm_dir, arm_target)
		_base["arm_" + side] = q_arm
		if _part_bone.has("elbow_" + side) and _part_bone.has("wrist_" + side):
			var elbow: int = _part_bone["elbow_" + side]
			var fore_dir := _limb_dir(elbow, _part_bone["wrist_" + side])
			var fore_target := Vector3(s * 0.04, -1.0, 0.22).normalized()
			# The elbow's rotation is relative to the arm's, so remove the arm's.
			_base["elbow_" + side] = q_arm.inverse() * Quaternion(fore_dir, fore_target)

	# Append-rotation (inherit) bones: dest copies a fraction of source's motion.
	for entry in sidecar.get("bones", []):
		var inh: Variant = entry.get("inherit")
		if inh == null or not (inh is Dictionary):
			continue
		var d := _find_bone(str(entry.get("name", "")))
		var src := _find_bone(str(inh.get("from", "")))
		if d >= 0 and src >= 0:
			_copies.append([d, src, float(inh.get("weight", 1.0))])

	# Hips and legs (and the D-bones that follow them). Attack and cast clips
	# leave these out so the layered action never overrides the walk cycle.
	for part in ["hips", "thigh_L", "thigh_R", "knee_L", "knee_R", "ankle_L", "ankle_R"]:
		if _part_bone.has(part):
			_lower_bones[_part_bone[part]] = true
	for _pass in range(3):
		for entry in _copies:
			if _lower_bones.has(entry[1]):
				_lower_bones[entry[0]] = true
	return true


func _limb_dir(from_bone: int, to_bone: int) -> Vector3:
	if from_bone < 0 or to_bone < 0:
		return Vector3.DOWN
	var d := _global_rest(to_bone).origin - _global_rest(from_bone).origin
	if d.length() < 0.0001:
		return Vector3.DOWN
	return d.normalized()


# ------------------------------------------------------------------- poses

func _p(overrides: Dictionary = {}) -> Dictionary:
	# Neutral standing pose. Arm/leg vectors are (forward swing, twist, outward):
	# arms and thighs swing forward with +x, elbows and knees flex with +x, ankles
	# lift the toes with +x. Spine and head use plain axes (+x leans/nods forward).
	var pose := {
		"hips": Vector3.ZERO, "spine": Vector3.ZERO, "spine2": Vector3.ZERO,
		"neck": Vector3.ZERO, "head": Vector3.ZERO,
		"arm_L": Vector3.ZERO, "arm_R": Vector3.ZERO,
		"elbow_L": Vector3(0.25, 0, 0), "elbow_R": Vector3(0.25, 0, 0),
		"wrist_L": Vector3.ZERO, "wrist_R": Vector3.ZERO,
		"thigh_L": Vector3.ZERO, "thigh_R": Vector3.ZERO,
		"knee_L": Vector3.ZERO, "knee_R": Vector3.ZERO,
		"ankle_L": Vector3.ZERO, "ankle_R": Vector3.ZERO,
		"bob": 0.0,
	}
	for k in overrides:
		pose[k] = overrides[k]
	return pose


## Blends between pose keys. [param keys] is [[t, pose], ...] with t in 0..1.
func _sample_keys(keys: Array, t: float) -> Dictionary:
	var a: Array = keys[0]
	var b: Array = keys[keys.size() - 1]
	for i in range(keys.size() - 1):
		if t >= float(keys[i][0]) and t <= float(keys[i + 1][0]):
			a = keys[i]
			b = keys[i + 1]
			break
	if t <= float(keys[0][0]):
		return keys[0][1]
	if t >= float(keys[keys.size() - 1][0]):
		return keys[keys.size() - 1][1]
	var span := float(b[0]) - float(a[0])
	var f := 0.0 if span <= 0.0 else (t - float(a[0])) / span
	f = f * f * (3.0 - 2.0 * f)  # smoothstep
	return _mix(a[1], b[1], f)


func _mix(a: Dictionary, b: Dictionary, f: float) -> Dictionary:
	var out := {}
	for k in a:
		var va: Variant = a[k]
		var vb: Variant = b.get(k, va)
		if va is Vector3:
			out[k] = (va as Vector3).lerp(vb as Vector3, f)
		else:
			out[k] = lerpf(float(va), float(vb), f)
	return out


## The pose for [param clip] at [param t], with this fighter's style applied.
func _pose_for(clip: StringName, t: float) -> Dictionary:
	return AnimStyles.shape(_persona, clip, t, _base_pose_for(clip, t))


## The neutral pose every fighter shares, before styling.
func _base_pose_for(clip: StringName, t: float) -> Dictionary:
	# The menu clips are authored per fighter in clips.json; without one they
	# fall back to the idle and the taunt.
	if clip == &"menu":
		return _base_pose_for(&"idle", t)
	if clip == &"menu_intro":
		return _base_pose_for(&"taunt", t)
	match clip:
		&"idle":
			# A slow, asymmetric weight shift: breathing in the spine, a small
			# head turn, and relaxed arms that drift a beat behind the body.
			var a := TAU * t
			var sway := sin(a)
			var breath := sin(a * 2.0)
			return _p({
				"hips": Vector3(0.0, 0.035 * sway, 0.02 * sway),
				"spine": Vector3(0.02 + 0.022 * breath, -0.02 * sway, 0.015 * sway),
				"spine2": Vector3(0.012 * sin(a + 0.5), 0.0, -0.01 * sway),
				"neck": Vector3(0.01 * sin(a + 0.9), 0.02 * sin(a * 0.5), 0.0),
				"head": Vector3(-0.02 - 0.02 * sin(a + 0.3), 0.06 * sin(a * 0.5), 0.0),
				"arm_L": Vector3(0.04 * sin(a + 0.4), 0.0, 0.07 + 0.025 * sin(a + 0.7)),
				"arm_R": Vector3(0.04 * sin(a + 1.1), 0.0, 0.07 + 0.025 * sin(a + 1.4)),
				"elbow_L": Vector3(0.22 + 0.04 * sin(a + 0.3), 0, 0),
				"elbow_R": Vector3(0.26 + 0.04 * sin(a + 1.0), 0, 0),
				"bob": 0.004 * breath,
			})
		&"walk":
			return _gait(t, 0.5, 0.65, 0.55, 0.45, 0.08, 0.35)
		&"run":
			return _gait(t, 0.95, 1.7, 1.0, 1.35, 0.2, 0.9)
		&"jump":
			# Push-off, then tuck: knees up, arms back and up.
			var push := _p({"spine": Vector3(0.25, 0, 0), "head": Vector3(-0.15, 0, 0),
					"arm_L": Vector3(-0.7, 0, 0.45), "arm_R": Vector3(-0.7, 0, 0.45),
					"thigh_L": Vector3(0.7, 0, 0.03), "thigh_R": Vector3(0.5, 0, 0.03),
					"knee_L": Vector3(1.2, 0, 0), "knee_R": Vector3(1.0, 0, 0), "bob": -0.02})
			var tuck := _p({"spine": Vector3(0.12, 0, 0), "head": Vector3(0.05, 0, 0),
					"arm_L": Vector3(-0.45, 0, 0.7), "arm_R": Vector3(-0.45, 0, 0.7),
					"elbow_L": Vector3(0.7, 0, 0), "elbow_R": Vector3(0.7, 0, 0),
					"thigh_L": Vector3(1.0, 0, 0.05), "thigh_R": Vector3(0.7, 0, 0.05),
					"knee_L": Vector3(1.6, 0, 0), "knee_R": Vector3(1.3, 0, 0), "bob": 0.01})
			return _sample_keys([[0.0, _p()], [0.18, push], [0.55, tuck], [1.0, tuck]], t)
		&"fall":
			var wob := sin(TAU * t)
			return _p({
				"spine": Vector3(-0.05, 0.0, 0.0),
				"arm_L": Vector3(0.2, 0.0, 0.9 + 0.1 * wob),
				"arm_R": Vector3(0.2, 0.0, 0.9 - 0.1 * wob),
				"elbow_L": Vector3(0.5, 0, 0), "elbow_R": Vector3(0.5, 0, 0),
				"thigh_L": Vector3(0.5, 0, 0.05), "thigh_R": Vector3(-0.15, 0, 0.05),
				"knee_L": Vector3(0.9, 0, 0), "knee_R": Vector3(0.5, 0, 0),
			})
		&"attack_melee":
			# Anticipation (coil away from the target, weapon high), a fast cut
			# through the centre with the hips turning first, then a slow recovery.
			var ready := _p({"arm_R": Vector3(0.5, 0, 0.1), "elbow_R": Vector3(1.0, 0, 0),
					"spine": Vector3(0.05, 0.0, 0.0)})
			var wind := _p({"hips": Vector3(0, -0.35, 0),
					"arm_R": Vector3(2.3, 0, 0.45), "elbow_R": Vector3(0.9, 0, 0),
					"spine": Vector3(-0.12, -0.5, 0.0), "spine2": Vector3(0.0, -0.28, 0.0),
					"head": Vector3(-0.05, 0.24, 0.0),
					"arm_L": Vector3(-0.45, 0, 0.35), "thigh_R": Vector3(-0.22, 0, 0)})
			var cut := _p({"hips": Vector3(0, 0.4, 0),
					"arm_R": Vector3(0.7, 0, -0.35), "elbow_R": Vector3(0.25, 0, 0),
					"spine": Vector3(0.3, 0.55, 0.0), "spine2": Vector3(0.0, 0.28, 0.0),
					"arm_L": Vector3(-0.3, 0, 0.3), "head": Vector3(0.08, -0.24, 0.0),
					"thigh_L": Vector3(0.3, 0, 0.02), "knee_L": Vector3(0.35, 0, 0)})
			var settle := _p({"hips": Vector3(0, 0.12, 0),
					"arm_R": Vector3(0.9, 0, -0.05), "elbow_R": Vector3(0.7, 0, 0),
					"spine": Vector3(0.16, 0.18, 0.0), "head": Vector3(0.02, -0.08, 0.0)})
			return _sample_keys([[0.0, ready], [0.24, wind], [0.44, cut], [0.7, settle], [1.0, ready]], t)
		&"attack_ranged":
			# Raise the arm, snap the shot, let the recoil rock the torso back.
			var aim := _p({"arm_R": Vector3(1.55, 0, 0.05), "elbow_R": Vector3(0.1, 0, 0),
					"arm_L": Vector3(0.4, 0, 0.25), "spine": Vector3(0.05, -0.2, 0.0),
					"head": Vector3(0.0, 0.15, 0.0), "hips": Vector3(0, -0.08, 0)})
			var kick := _p({"arm_R": Vector3(1.9, 0, 0.05), "elbow_R": Vector3(0.02, 0, 0),
					"arm_L": Vector3(0.55, 0, 0.35), "spine": Vector3(-0.14, -0.28, 0.0),
					"head": Vector3(-0.03, 0.18, 0.0), "hips": Vector3(0, -0.12, 0),
					"thigh_L": Vector3(0.12, 0, 0.02)})
			var recover := _p({"arm_R": Vector3(1.35, 0, 0.06), "elbow_R": Vector3(0.2, 0, 0),
					"arm_L": Vector3(0.35, 0, 0.28), "spine": Vector3(0.12, -0.15, 0.0),
					"head": Vector3(0.02, 0.12, 0.0)})
			return _sample_keys([[0.0, _p()], [0.18, aim], [0.32, kick], [0.6, recover], [1.0, aim]], t)
		&"land":
			# Absorb the fall, then straighten up.
			var crouch := _p({"spine": Vector3(0.42, 0, 0), "head": Vector3(-0.1, 0, 0),
					"thigh_L": Vector3(0.75, 0, 0.06), "thigh_R": Vector3(0.75, 0, 0.06),
					"knee_L": Vector3(1.4, 0, 0), "knee_R": Vector3(1.4, 0, 0),
					"ankle_L": Vector3(0.5, 0, 0), "ankle_R": Vector3(0.5, 0, 0),
					"arm_L": Vector3(0.3, 0, 0.1), "arm_R": Vector3(0.3, 0, 0.1), "bob": -0.035})
			return _sample_keys([[0.0, crouch], [0.55, crouch], [1.0, _p()]], t)
		&"attack_heavy":
			var up := _p({"arm_L": Vector3(2.7, 0, 0.1), "arm_R": Vector3(2.7, 0, 0.1),
					"elbow_L": Vector3(0.5, 0, 0), "elbow_R": Vector3(0.5, 0, 0),
					"spine": Vector3(-0.25, 0.0, 0.0), "head": Vector3(-0.2, 0.0, 0.0)})
			var slam := _p({"arm_L": Vector3(0.7, 0, 0.05), "arm_R": Vector3(0.7, 0, 0.05),
					"elbow_L": Vector3(0.2, 0, 0), "elbow_R": Vector3(0.2, 0, 0),
					"spine": Vector3(0.55, 0.0, 0.0), "head": Vector3(0.2, 0.0, 0.0)})
			return _sample_keys([[0.0, _p()], [0.4, up], [0.6, slam], [1.0, slam]], t)
		&"cast":
			# Gather inward, then throw the arms out as the ability lands.
			var gather := _p({"arm_L": Vector3(1.25, 0, 0.55), "arm_R": Vector3(1.25, 0, 0.55),
					"elbow_L": Vector3(1.4, 0, 0), "elbow_R": Vector3(1.4, 0, 0),
					"spine": Vector3(0.2, 0.0, 0.0), "head": Vector3(-0.2, 0.0, 0.0),
					"knee_L": Vector3(0.15, 0, 0), "knee_R": Vector3(0.15, 0, 0), "bob": -0.01})
			var release := _p({"arm_L": Vector3(0.95, 0, 1.05), "arm_R": Vector3(0.95, 0, 1.05),
					"elbow_L": Vector3(0.12, 0, 0), "elbow_R": Vector3(0.12, 0, 0),
					"spine": Vector3(-0.22, 0.0, 0.0), "head": Vector3(-0.3, 0.0, 0.0),
					"thigh_L": Vector3(0.18, 0, 0.03), "thigh_R": Vector3(0.18, 0, 0.03)})
			return _sample_keys([[0.0, _p()], [0.35, gather], [0.55, release], [1.0, release]], t)
		&"dash":
			var lunge := _p({"spine": Vector3(0.55, 0.0, 0.0), "head": Vector3(-0.3, 0.0, 0.0),
					"arm_R": Vector3(-0.9, 0, 0.1), "arm_L": Vector3(0.7, 0, 0.2),
					"elbow_R": Vector3(0.6, 0, 0), "elbow_L": Vector3(0.9, 0, 0),
					"thigh_L": Vector3(1.0, 0, 0.0), "knee_L": Vector3(0.7, 0, 0),
					"thigh_R": Vector3(-0.7, 0, 0.0), "knee_R": Vector3(0.9, 0, 0),
					"bob": -0.02})
			return _sample_keys([[0.0, _p()], [0.25, lunge], [1.0, lunge]], t)
		&"attack_melee_2":
			# The return stroke: weapon low on the off side, a rising backhand
			# across the body, finishing high and open.
			var low := _p({"hips": Vector3(0, 0.3, 0),
					"arm_R": Vector3(0.55, 0, -0.5), "elbow_R": Vector3(0.9, 0, 0),
					"spine": Vector3(0.22, 0.45, 0.0), "spine2": Vector3(0.0, 0.25, 0.0),
					"head": Vector3(0.05, -0.2, 0.0), "arm_L": Vector3(-0.2, 0, 0.3)})
			var rise := _p({"hips": Vector3(0, -0.38, 0),
					"arm_R": Vector3(1.9, 0, 0.75), "elbow_R": Vector3(0.15, 0, 0),
					"spine": Vector3(-0.1, -0.5, 0.0), "spine2": Vector3(0.0, -0.3, 0.0),
					"head": Vector3(-0.06, 0.22, 0.0), "arm_L": Vector3(-0.5, 0, 0.4),
					"thigh_R": Vector3(0.28, 0, 0.02), "knee_R": Vector3(0.3, 0, 0)})
			var open := _p({"hips": Vector3(0, -0.12, 0),
					"arm_R": Vector3(1.3, 0, 0.5), "elbow_R": Vector3(0.6, 0, 0),
					"spine": Vector3(0.05, -0.18, 0.0), "head": Vector3(0.0, 0.08, 0.0)})
			return _sample_keys([[0.0, low], [0.22, low], [0.46, rise], [0.72, open], [1.0, _p()]], t)
		&"hurt":
			# Head and shoulders snap back and twist, arms jerk in, then recover.
			var hit := _p({"spine": Vector3(-0.3, 0.22, 0.06), "spine2": Vector3(-0.15, 0.12, 0.0),
					"neck": Vector3(-0.15, 0, 0), "head": Vector3(-0.3, -0.18, 0.08),
					"arm_L": Vector3(0.5, 0, 0.5), "arm_R": Vector3(0.3, 0, 0.35),
					"elbow_L": Vector3(1.2, 0, 0), "elbow_R": Vector3(1.0, 0, 0)})
			return _sample_keys([[0.0, _p()], [0.25, hit], [0.5, hit], [1.0, _p()]], t)
		&"death":
			# Stagger, then everything lets go: head back, arms wide, knees give.
			var stagger := _p({"spine": Vector3(-0.35, 0.15, 0.0), "head": Vector3(-0.4, 0.1, 0.0),
					"arm_L": Vector3(0.6, 0, 0.9), "arm_R": Vector3(0.4, 0, 0.8),
					"elbow_L": Vector3(0.9, 0, 0), "elbow_R": Vector3(0.7, 0, 0),
					"thigh_L": Vector3(0.25, 0, 0.05), "knee_L": Vector3(0.5, 0, 0),
					"thigh_R": Vector3(-0.2, 0, 0.05), "knee_R": Vector3(0.3, 0, 0)})
			var limp := _p({"spine": Vector3(-0.2, 0.05, 0.0), "spine2": Vector3(-0.15, 0, 0),
					"neck": Vector3(-0.25, 0, 0), "head": Vector3(-0.45, 0.25, 0.0),
					"arm_L": Vector3(-0.3, 0, 1.15), "arm_R": Vector3(-0.2, 0, 1.0),
					"elbow_L": Vector3(0.35, 0, 0), "elbow_R": Vector3(0.5, 0, 0),
					"wrist_L": Vector3(0.4, 0, 0), "wrist_R": Vector3(0.4, 0, 0),
					"thigh_L": Vector3(0.45, 0, 0.12), "knee_L": Vector3(0.9, 0, 0),
					"thigh_R": Vector3(0.15, 0, 0.1), "knee_R": Vector3(0.55, 0, 0),
					"ankle_L": Vector3(-0.4, 0, 0), "ankle_R": Vector3(-0.4, 0, 0)})
			return _sample_keys([[0.0, _p()], [0.22, stagger], [0.7, limp], [1.0, limp]], t)
		&"spawn":
			# Kneeling with the head down, then standing up into the fight.
			var kneel := _p({"spine": Vector3(0.6, 0, 0), "head": Vector3(0.35, 0, 0),
					"thigh_L": Vector3(0.95, 0, 0.06), "thigh_R": Vector3(0.95, 0, 0.06),
					"knee_L": Vector3(1.7, 0, 0), "knee_R": Vector3(1.7, 0, 0),
					"ankle_L": Vector3(0.55, 0, 0), "ankle_R": Vector3(0.55, 0, 0),
					"arm_L": Vector3(0.5, 0, 0.15), "arm_R": Vector3(0.5, 0, 0.15),
					"elbow_L": Vector3(0.9, 0, 0), "elbow_R": Vector3(0.9, 0, 0), "bob": -0.05})
			var rise_up := _p({"spine": Vector3(-0.1, 0, 0), "head": Vector3(-0.12, 0, 0),
					"arm_L": Vector3(-0.2, 0, 0.45), "arm_R": Vector3(-0.2, 0, 0.45),
					"bob": 0.004})
			return _sample_keys([[0.0, kneel], [0.3, kneel], [0.8, rise_up], [1.0, _p()]], t)
		&"taunt":
			# Wind down, then throw one fist at the sky and hold it, weight on
			# the back leg, with two small pumps before relaxing.
			var coil := _p({"spine": Vector3(0.35, 0.2, 0.0), "head": Vector3(0.2, 0, 0),
					"arm_R": Vector3(0.3, 0, 0.2), "elbow_R": Vector3(1.7, 0, 0),
					"arm_L": Vector3(0.3, 0, 0.2), "elbow_L": Vector3(1.4, 0, 0),
					"thigh_L": Vector3(0.4, 0, 0.08), "knee_L": Vector3(0.8, 0, 0),
					"thigh_R": Vector3(0.4, 0, 0.08), "knee_R": Vector3(0.8, 0, 0), "bob": -0.03})
			var up := _p({"hips": Vector3(0, -0.15, 0), "spine": Vector3(-0.22, -0.15, 0.0),
					"head": Vector3(-0.3, 0.1, 0.0),
					"arm_R": Vector3(2.9, 0, 0.15), "elbow_R": Vector3(0.1, 0, 0),
					"arm_L": Vector3(-0.3, 0, 0.5), "elbow_L": Vector3(1.1, 0, 0),
					"thigh_L": Vector3(0.2, 0, 0.1), "thigh_R": Vector3(-0.15, 0, 0.1), "bob": 0.012})
			var pump := _p({"hips": Vector3(0, -0.15, 0), "spine": Vector3(-0.12, -0.15, 0.0),
					"head": Vector3(-0.2, 0.1, 0.0),
					"arm_R": Vector3(2.5, 0, 0.2), "elbow_R": Vector3(0.9, 0, 0),
					"arm_L": Vector3(-0.3, 0, 0.5), "elbow_L": Vector3(1.1, 0, 0),
					"thigh_L": Vector3(0.2, 0, 0.1), "thigh_R": Vector3(-0.15, 0, 0.1)})
			return _sample_keys([[0.0, _p()], [0.14, coil], [0.3, up], [0.46, pump], [0.58, up],
					[0.72, pump], [0.84, up], [1.0, _p()]], t)
	return _p()


## Samples a saved edit at [param time] seconds. AnimStore.sample() is shared
## with the animation editor's preview, so the game plays the curve it shows
## (smoothstep per key, or one continuous curve for "cubic" clips).
func _sample_edit(edit: Dictionary, time: float) -> Dictionary:
	var pose := AnimStore.sample(edit, time)
	return pose if not pose.is_empty() else _p()


## A walk/run cycle. [param leg] and [param arm] are swing amplitudes (radians),
## [param knee] the peak knee flex, [param elbow] the elbow bend, [param lean]
## the forward lean, [param bob_amount] the vertical bounce.
func _gait(t: float, leg: float, knee: float, arm: float, elbow: float,
		lean: float, bob_amount: float) -> Dictionary:
	var a := TAU * t
	var s := sin(a)
	var c := cos(a)
	var swing_l := maxf(0.0, c)
	var swing_r := maxf(0.0, -c)
	return _p({
		"hips": Vector3(0.0, 0.1 * s, 0.0),
		"spine": Vector3(lean, -0.14 * s, 0.0),
		"spine2": Vector3(lean * 0.3, -0.08 * s, 0.0),
		"head": Vector3(-lean * 0.7, 0.1 * s, 0.0),
		"thigh_L": Vector3(leg * s, 0.0, 0.02),
		"thigh_R": Vector3(-leg * s, 0.0, 0.02),
		"knee_L": Vector3(0.05 + knee * swing_l, 0.0, 0.0),
		"knee_R": Vector3(0.05 + knee * swing_r, 0.0, 0.0),
		"ankle_L": Vector3(-0.3 * leg * s + 0.15 * swing_l, 0.0, 0.0),
		"ankle_R": Vector3(0.3 * leg * s + 0.15 * swing_r, 0.0, 0.0),
		"arm_L": Vector3(-arm * s, 0.0, 0.05),
		"arm_R": Vector3(arm * s, 0.0, 0.05),
		"elbow_L": Vector3(0.2 + elbow * (0.5 - 0.5 * s), 0.0, 0.0),
		"elbow_R": Vector3(0.2 + elbow * (0.5 + 0.5 * s), 0.0, 0.0),
		"bob": -bob_amount * 0.03 * absf(c),
	})


# ---------------------------------------------------------- pose -> bones

## One part's rotation as a delta in the model's rest frame.
func _part_rotation(part: String, v: Vector3) -> Quaternion:
	var side := part.get_slice("_", 1) if part.contains("_") else ""
	var s: float = _side.get(side, 1.0)
	var base: Quaternion = _base.get(part, Quaternion.IDENTITY)
	if part.begins_with("arm_") or part.begins_with("elbow_"):
		return Quaternion.from_euler(Vector3(-v.x, s * v.y, s * v.z)) * base
	if part.begins_with("thigh_"):
		return Quaternion.from_euler(Vector3(-v.x, s * v.y, s * v.z))
	if part.begins_with("knee_"):
		return Quaternion.from_euler(Vector3(v.x, 0.0, 0.0))
	if part.begins_with("ankle_"):
		return Quaternion.from_euler(Vector3(-v.x, 0.0, 0.0))
	return Quaternion.from_euler(v)


## Local pose rotation for every bone the pose touches (including the
## append-rotation bones that follow them).
func _solve(pose: Dictionary) -> Dictionary:
	var out := {}
	for part in _part_bone:
		if part == "root":
			continue
		var bone: int = _part_bone[part]
		# _part_rotation works in the authored Y-up convention; bring it into
		# this skeleton's own axes before it is applied.
		var delta := _up_basis.inverse() * _part_rotation(part, pose.get(part, Vector3.ZERO)) * _up_basis
		var parent := _skel.get_bone_parent(bone)
		var frame := Quaternion.IDENTITY
		if parent >= 0:
			frame = _global_rest(parent).basis.get_rotation_quaternion()
		var rest := _skel.get_bone_rest(bone).basis.get_rotation_quaternion()
		out[bone] = (frame.inverse() * delta * frame * rest).normalized()

	# A few passes so copies of copies (twist chains) resolve whatever the order.
	for _pass in range(3):
		for entry in _copies:
			var d: int = entry[0]
			var src: int = entry[1]
			var w: float = entry[2]
			if not out.has(src):
				continue
			var src_rest := _skel.get_bone_rest(src).basis.get_rotation_quaternion()
			var motion: Quaternion = src_rest.inverse() * (out[src] as Quaternion)
			var frac := Quaternion.IDENTITY.slerp(motion, absf(w))
			if w < 0.0:
				frac = frac.inverse()
			var d_rest := _skel.get_bone_rest(d).basis.get_rotation_quaternion()
			out[d] = (d_rest * frac).normalized()
	return out


func _make_clip(root: Node3D, clip: StringName, length: float, loops: bool) -> Animation:
	var anim := Animation.new()
	anim.length = length
	anim.loop_mode = Animation.LOOP_LINEAR if loops else Animation.LOOP_NONE
	var skel_path := str(root.get_path_to(_skel))
	var upper_only := UPPER_ONLY.has(clip)

	var frames := maxi(int(ceil(length * FPS)), 2)
	var edit: Dictionary = AnimStore.get_clip(_model_key, clip)
	var tracks := {}   # bone index -> track index
	var root_track := -1
	for f in range(frames + 1):
		var time := minf(float(f) / FPS, length)
		# Looping clips wrap so the last key equals the first.
		var phase := float(f % frames) / float(frames) if loops else minf(float(f) / float(frames), 1.0)
		var pose := _sample_edit(edit, time) if not edit.is_empty() else _pose_for(clip, phase)
		var solved := _solve(pose)
		for bone in solved:
			if upper_only and _lower_bones.has(bone):
				continue
			if not tracks.has(bone):
				var ti := anim.add_track(Animation.TYPE_ROTATION_3D)
				anim.track_set_path(ti, NodePath("%s:%s" % [skel_path, _skel.get_bone_name(bone)]))
				tracks[bone] = ti
			anim.rotation_track_insert_key(tracks[bone], time, solved[bone])
		if _part_bone.has("root") and not upper_only:
			if root_track < 0:
				root_track = anim.add_track(Animation.TYPE_POSITION_3D)
				anim.track_set_path(root_track, NodePath("%s:%s" % [skel_path,
						_skel.get_bone_name(_part_bone["root"])]))
			var bob: float = float(pose.get("bob", 0.0)) * _body_height
			anim.position_track_insert_key(root_track, time, _center_rest + _bob_dir * bob)
	return anim
