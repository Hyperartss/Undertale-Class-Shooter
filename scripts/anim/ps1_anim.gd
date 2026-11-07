class_name PS1Anim
extends RefCounted

## PS1-style animation clips, defined entirely in code.
##
## Every pose is a Dictionary of {part_id: Vector3} euler angles in radians,
## omitting parts means "identity". A clip is a list of keyframes:
##
##     { "t": 0.5, "pose": { Part.HEAD: Vector3(...) } }
##
## Poses blend linearly between keyframes. Because the rig is rigid per part,
## rotations look exactly like the PlayStation's segmented character animation.

const Part := preload("res://scripts/anim/ps1_model.gd").Part
## Clips edited in the animation editor; they replace the built-in ones.
const AnimStore := preload("res://scripts/anim/anim_store.gd")

static func _p(head := Vector3.ZERO, torso := Vector3.ZERO, arm_l := Vector3.ZERO,
		arm_r := Vector3.ZERO, leg_l := Vector3.ZERO, leg_r := Vector3.ZERO) -> Dictionary:
	return {
		Part.HEAD: head, Part.TORSO: torso, Part.ARM_L: arm_l,
		Part.ARM_R: arm_r, Part.LEG_L: leg_l, Part.LEG_R: leg_r,
	}


static func _kf(t: float, pose: Dictionary) -> Dictionary:
	return {"t": t, "pose": pose}


## Damped breathing idle with a slow head sway.
static func idle() -> Dictionary:
	return {
		"name": "idle",
		"loop": true,
		"duration": 3.2,
		"keys": [
			_kf(0.0, _p(Vector3(0.0, 0.0, 0.0), Vector3.ZERO, Vector3(0.06, 0.0, -0.10), Vector3(0.06, 0.0, 0.10))),
			_kf(1.6, _p(Vector3(0.04, 0.06, 0.0), Vector3(0.02, 0.0, 0.0), Vector3(-0.05, 0.0, -0.16), Vector3(-0.05, 0.0, 0.16))),
			_kf(3.2, _p(Vector3(0.0, 0.0, 0.0), Vector3.ZERO, Vector3(0.06, 0.0, -0.10), Vector3(0.06, 0.0, 0.10))),
		],
	}


## Walk cycle: legs counter-swing, arms counter-phase, light torso bob.
static func walk() -> Dictionary:
	return {
		"name": "walk",
		"loop": true,
		"duration": 1.0,
		"keys": [
			_kf(0.00, _p(Vector3.ZERO, Vector3(0.03, 0.0, 0.0), Vector3(0.0, 0.0, 0.42), Vector3(0.0, 0.0, -0.42),
				Vector3(0.0, 0.0, 0.52), Vector3(0.0, 0.0, -0.52))),
			_kf(0.25, _p(Vector3.ZERO, Vector3(0.0, 0.05, 0.0), Vector3(0.0, 0.0, 0.10), Vector3(0.0, 0.0, -0.10),
				Vector3(0.0, 0.0, 0.14), Vector3(0.0, 0.0, -0.14))),
			_kf(0.50, _p(Vector3.ZERO, Vector3(0.03, 0.0, 0.0), Vector3(0.0, 0.0, -0.42), Vector3(0.0, 0.0, 0.42),
				Vector3(0.0, 0.0, -0.52), Vector3(0.0, 0.0, 0.52))),
			_kf(0.75, _p(Vector3.ZERO, Vector3(0.0, -0.05, 0.0), Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10),
				Vector3(0.0, 0.0, -0.14), Vector3(0.0, 0.0, 0.14))),
			_kf(1.00, _p(Vector3.ZERO, Vector3(0.03, 0.0, 0.0), Vector3(0.0, 0.0, 0.42), Vector3(0.0, 0.0, -0.42),
				Vector3(0.0, 0.0, 0.52), Vector3(0.0, 0.0, -0.52))),
		],
	}


## Faster, bigger swing than walk.
static func run() -> Dictionary:
	return {
		"name": "run",
		"loop": true,
		"duration": 0.7,
		"keys": [
			_kf(0.00, _p(Vector3(0.10, 0.0, 0.0), Vector3(0.14, 0.0, 0.0), Vector3(0.0, 0.0, 0.90), Vector3(0.0, 0.0, -0.90),
				Vector3(0.0, 0.0, 0.95), Vector3(0.0, 0.0, -0.95))),
			_kf(0.175, _p(Vector3(0.06, 0.0, 0.0), Vector3(-0.08, 0.08, 0.0), Vector3(0.0, 0.0, 0.10), Vector3(0.0, 0.0, -0.10),
				Vector3(0.0, 0.0, 0.20), Vector3(0.0, 0.0, -0.20))),
			_kf(0.35, _p(Vector3(0.10, 0.0, 0.0), Vector3(0.14, 0.0, 0.0), Vector3(0.0, 0.0, -0.90), Vector3(0.0, 0.0, 0.90),
				Vector3(0.0, 0.0, -0.95), Vector3(0.0, 0.0, 0.95))),
			_kf(0.525, _p(Vector3(0.06, 0.0, 0.0), Vector3(-0.08, -0.08, 0.0), Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10),
				Vector3(0.0, 0.0, -0.20), Vector3(0.0, 0.0, 0.20))),
			_kf(0.70, _p(Vector3(0.10, 0.0, 0.0), Vector3(0.14, 0.0, 0.0), Vector3(0.0, 0.0, 0.90), Vector3(0.0, 0.0, -0.90),
				Vector3(0.0, 0.0, 0.95), Vector3(0.0, 0.0, -0.95))),
		],
	}


## Take-off: crouch, extend, tuck the legs.
static func jump() -> Dictionary:
	return {
		"name": "jump",
		"loop": false,
		"duration": 0.34,
		"keys": [
			_kf(0.00, _p(Vector3.ZERO, Vector3(0.22, 0.0, 0.0), Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10),
				Vector3(0.0, 0.0, 0.55), Vector3(0.0, 0.0, 0.55))),
			_kf(0.12, _p(Vector3(0.10, 0.0, 0.0), Vector3(-0.16, 0.0, 0.0), Vector3(0.0, 0.0, -1.05), Vector3(0.0, 0.0, 1.05),
				Vector3(0.0, 0.0, -0.85), Vector3(0.0, 0.0, 0.30))),
			_kf(0.34, _p(Vector3(-0.10, 0.0, 0.0), Vector3(-0.08, 0.0, 0.0), Vector3(0.0, 0.0, -0.80), Vector3(0.0, 0.0, 0.80),
				Vector3(0.0, 0.0, -0.60), Vector3(0.0, 0.0, 0.30))),
		],
	}


## Landing impact: absorb, then push back up. Leads into locomotion.
static func land() -> Dictionary:
	return {
		"name": "land",
		"loop": false,
		"duration": 0.26,
		"keys": [
			_kf(0.00, _p(Vector3(0.14, 0.0, 0.0), Vector3(0.34, 0.0, 0.0), Vector3(0.0, 0.0, -0.55), Vector3(0.0, 0.0, 0.55),
				Vector3(0.0, 0.0, 0.75), Vector3(0.0, 0.0, 0.75))),
			_kf(0.12, _p(Vector3(-0.08, 0.0, 0.0), Vector3(-0.14, 0.0, 0.0), Vector3(0.0, 0.0, -0.20), Vector3(0.0, 0.0, 0.20),
				Vector3(0.0, 0.0, 0.25), Vector3(0.0, 0.0, 0.25))),
			_kf(0.26, _p()),
		],
	}


## Falling: arms windmill, legs trail.
static func fall() -> Dictionary:
	return {
		"name": "fall",
		"loop": true,
		"duration": 0.6,
		"keys": [
			_kf(0.0, _p(Vector3(-0.10, 0.0, 0.0), Vector3(-0.06, 0.0, 0.0), Vector3(0.0, 0.0, -1.10), Vector3(0.0, 0.0, 1.10),
				Vector3(0.0, 0.0, -0.40), Vector3(0.0, 0.0, 0.20))),
			_kf(0.3, _p(Vector3(-0.06, 0.0, 0.0), Vector3(-0.02, 0.0, 0.0), Vector3(0.0, 0.0, 0.95), Vector3(0.0, 0.0, -0.95),
				Vector3(0.0, 0.0, 0.25), Vector3(0.0, 0.0, -0.15))),
			_kf(0.6, _p(Vector3(-0.10, 0.0, 0.0), Vector3(-0.06, 0.0, 0.0), Vector3(0.0, 0.0, -1.10), Vector3(0.0, 0.0, 1.10),
				Vector3(0.0, 0.0, -0.40), Vector3(0.0, 0.0, 0.20))),
		],
	}


## Melee swing (Chara / Frisk style): wind up, chop down.
static func attack_melee() -> Dictionary:
	return {
		"name": "attack_melee",
		"loop": false,
		"duration": 0.45,
		"keys": [
			_kf(0.00, _p()),
			_kf(0.14, _p(Vector3(0.05, 0.25, 0.0), Vector3(0.0, -0.45, 0.0), Vector3(0.0, 0.0, -1.70), Vector3(0.0, 0.0, 0.55),
				Vector3(0.0, 0.0, 0.20), Vector3(0.0, 0.0, -0.20))),
			_kf(0.26, _p(Vector3(-0.10, -0.15, 0.0), Vector3(0.18, 0.35, 0.0), Vector3(0.0, 0.0, 0.95), Vector3(0.0, 0.0, -0.35),
				Vector3(0.0, 0.0, -0.35), Vector3(0.0, 0.0, 0.30))),
			_kf(0.45, _p(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10))),
		],
	}


## Ranged shot (Sans / Papyrus): both arms snap forward.
static func attack_ranged() -> Dictionary:
	return {
		"name": "attack_ranged",
		"loop": false,
		"duration": 0.35,
		"keys": [
			_kf(0.00, _p()),
			_kf(0.10, _p(Vector3(0.0, 0.0, 0.0), Vector3(0.0, -0.12, 0.0), Vector3(0.0, 0.0, -1.25), Vector3(0.0, 0.0, 1.25))),
			_kf(0.18, _p(Vector3(-0.05, 0.0, 0.0), Vector3(0.08, 0.0, 0.0), Vector3(0.0, 0.0, -1.52), Vector3(0.0, 0.0, 1.52))),
			_kf(0.35, _p(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10))),
		],
	}


## Heavy wind-up (Papyrus special / bone zone).
static func attack_heavy() -> Dictionary:
	return {
		"name": "attack_heavy",
		"loop": false,
		"duration": 0.7,
		"keys": [
			_kf(0.00, _p()),
			_kf(0.22, _p(Vector3(0.12, -0.30, 0.0), Vector3(-0.10, -0.50, 0.0), Vector3(0.0, 0.0, 1.95), Vector3(0.0, 0.0, 1.95),
				Vector3(0.0, 0.0, 0.28), Vector3(0.0, 0.0, -0.28))),
			_kf(0.40, _p(Vector3(-0.20, 0.0, 0.0), Vector3(0.28, 0.0, 0.0), Vector3(0.0, 0.0, 0.30), Vector3(0.0, 0.0, 0.30),
				Vector3(0.0, 0.0, -0.45), Vector3(0.0, 0.0, -0.45))),
			_kf(0.70, _p(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10))),
		],
	}


## Casting / charging (Sans special, Frisk heal).
static func cast() -> Dictionary:
	return {
		"name": "cast",
		"loop": false,
		"duration": 0.6,
		"keys": [
			_kf(0.00, _p()),
			_kf(0.25, _p(Vector3(-0.15, 0.0, 0.0), Vector3(-0.12, 0.0, 0.0), Vector3(0.0, 0.0, -1.35), Vector3(0.0, 0.0, 1.35),
				Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10))),
			_kf(0.45, _p(Vector3(-0.10, 0.0, 0.0), Vector3(-0.05, 0.0, 0.0), Vector3(0.0, 0.0, -1.55), Vector3(0.0, 0.0, 1.55),
				Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10))),
			_kf(0.60, _p(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, -0.10), Vector3(0.0, 0.0, 0.10))),
		],
	}


## Dash / teleport flourish.
static func dash() -> Dictionary:
	return {
		"name": "dash",
		"loop": false,
		"duration": 0.3,
		"keys": [
			_kf(0.00, _p(Vector3(0.10, 0.0, 0.0), Vector3(0.20, 0.0, 0.0), Vector3(0.0, 0.0, -0.55), Vector3(0.0, 0.0, -0.55),
				Vector3(0.0, 0.0, 0.30), Vector3(0.0, 0.0, -0.30))),
			_kf(0.15, _p(Vector3(-0.08, 0.0, 0.0), Vector3(-0.10, 0.0, 0.0), Vector3(0.0, 0.0, 0.35), Vector3(0.0, 0.0, 0.35),
				Vector3(0.0, 0.0, -0.55), Vector3(0.0, 0.0, 0.55))),
			_kf(0.30, _p()),
		],
	}


## Flinch.
static func hurt() -> Dictionary:
	return {
		"name": "hurt",
		"loop": false,
		"duration": 0.35,
		"keys": [
			_kf(0.00, _p(Vector3.ZERO, Vector3.ZERO, Vector3(0.0, 0.0, 0.20), Vector3(0.0, 0.0, -0.20))),
			_kf(0.12, _p(Vector3(-0.28, 0.15, 0.0), Vector3(-0.30, 0.0, 0.0), Vector3(0.0, 0.0, 0.75), Vector3(0.0, 0.0, -0.75),
				Vector3(0.0, 0.0, -0.25), Vector3(0.0, 0.0, 0.25))),
			_kf(0.35, _p()),
		],
	}


## Collapse forward, then stay down. Loops on the last key so a corpse holds.
static func death() -> Dictionary:
	return {
		"name": "death",
		"loop": false,
		"duration": 1.1,
		"keys": [
			_kf(0.00, _p()),
			_kf(0.18, _p(Vector3(-0.35, 0.0, 0.0), Vector3(-0.45, 0.0, 0.0), Vector3(0.0, 0.0, 1.10), Vector3(0.0, 0.0, 1.10),
				Vector3(0.0, 0.0, 0.35), Vector3(0.0, 0.0, 0.35))),
			_kf(0.45, _p(Vector3(-0.55, 0.0, 0.0), Vector3(-0.85, 0.0, 0.0), Vector3(0.0, 0.0, 1.45), Vector3(0.0, 0.0, 1.45),
				Vector3(0.0, 0.0, 0.85), Vector3(0.0, 0.0, 0.85))),
			_kf(1.10, _p(Vector3(-0.55, 0.0, 0.0), Vector3(-0.85, 0.0, 0.0), Vector3(0.0, 0.0, 1.45), Vector3(0.0, 0.0, 1.45),
				Vector3(0.0, 0.0, 0.85), Vector3(0.0, 0.0, 0.85))),
		],
	}


## The full set the animator can pick from by name, with any clip saved in the
## animation editor taking the place of the built-in one.
static func library() -> Dictionary:
	var out := {
		"idle": idle(),
		"walk": walk(),
		"run": run(),
		"jump": jump(),
		"land": land(),
		"fall": fall(),
		"attack_melee": attack_melee(),
		"attack_ranged": attack_ranged(),
		"attack_heavy": attack_heavy(),
		"cast": cast(),
		"dash": dash(),
		"hurt": hurt(),
		"death": death(),
	}
	var edits: Dictionary = AnimStore.get_clips(AnimStore.RIGID_KEY)
	for clip_name in edits:
		var key := String(clip_name)
		if not out.has(key):
			continue
		var edit: Dictionary = edits[clip_name]
		var base: Dictionary = out[key]
		out[key] = {
			"name": key,
			"loop": bool(edit.get("loop", base.get("loop", false))),
			"duration": float(edit.get("length", base.get("duration", 1.0))),
			"keys": _decoded_keys(edit),
		}
	return out


## Editor keys (part names, seconds) in the rigid rig's own shape (Part ids).
static func _decoded_keys(edit: Dictionary) -> Array:
	var keys := []
	for entry in edit.get("keys", []):
		var pose := {}
		var source: Variant = entry.get("pose", {})
		if source is Dictionary:
			for part_name in source:
				var id := _part_id(StringName(part_name))
				if id >= 0:
					pose[id] = source[part_name]
		keys.append({"t": float(entry.get("t", 0.0)), "pose": pose})
	return keys


## Part name used by the animation editor -> PS1Model.Part id.
static func _part_id(part_name: StringName) -> int:
	match part_name:
		&"head":
			return Part.HEAD
		&"torso":
			return Part.TORSO
		&"arm_l":
			return Part.ARM_L
		&"arm_r":
			return Part.ARM_R
		&"leg_l":
			return Part.LEG_L
		&"leg_r":
			return Part.LEG_R
	return -1