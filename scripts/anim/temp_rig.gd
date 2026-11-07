extends Node3D

## Stand-in character models, built from primitives in code.
##
## Every fighter without a real model yet (Papyrus, Toriel, Undyne, Asgore,
## Mettaton, Flowey, Asriel) gets a chunky PS1-style figure in their colours,
## recognisable by silhouette: scarf, robe, mane, fins, petals, horns. It has
## the same six parts as the rigid rig (head, torso, arms, legs), each hung on
## a pivot at its joint, and animates procedurally: walk/run cycles from speed,
## jump/fall poses, attack/cast/dash one-shots, a hurt flinch and a death fall.
##
## Swap a fighter to a real model by setting rigged_model (or model) on its
## ClassData; the temp model is only used when neither is available.
##
## Used by CharacterAnimator (Backend.TEMP). Not a class_name on purpose.

enum P { HEAD, TORSO, ARM_L, ARM_R, LEG_L, LEG_R }

var model_id: StringName = &""
var pivots: Dictionary = {}           # P -> Node3D
var body: Node3D = null               # everything below the root, tilted on death
var meshes: Array[MeshInstance3D] = []

## proportions, filled by the recipe
var hip_y: float = 0.9
var arm_len: float = 0.6
var leg_len: float = 0.85
var has_legs: bool = true

## animation state
var _phase: float = 0.0
var _clip: StringName = &""
var _clip_t: float = 0.0
var _clip_len: float = 0.0
var _dead_t: float = -1.0
var _air_blend: float = 0.0
var _move_blend: float = 0.0
var _time: float = 0.0

const CLIP_LENGTHS := {
	&"attack_melee": 0.38, &"attack_ranged": 0.3, &"attack_heavy": 0.6, &"cast": 0.55,
	&"dash": 0.3, &"hurt": 0.3, &"jump": 0.2, &"land": 0.18,
}

# ---------------------------------------------------------------- building

static var _mat_cache: Dictionary = {}

static func _mat(color: Color, emit: float = 0.0) -> StandardMaterial3D:
	var key := "%s|%s" % [color.to_html(), emit]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.95
	if emit > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = emit
	_mat_cache[key] = m
	return m

func _part(parent: Node3D, shape: String, size, pos: Vector3, color: Color,
		rot: Vector3 = Vector3.ZERO, emit: float = 0.0) -> MeshInstance3D:
	var mesh: Mesh
	match shape:
		"box":
			var b := BoxMesh.new()
			b.size = size
			mesh = b
		"sphere":
			var s := SphereMesh.new()
			s.radius = size.x
			s.height = size.y
			s.radial_segments = 8
			s.rings = 5
			mesh = s
		"cyl":
			var c := CylinderMesh.new()
			c.top_radius = size.x
			c.bottom_radius = size.z if size.z > 0.0 else size.x
			c.height = size.y
			c.radial_segments = 8
			c.rings = 1
			mesh = c
		"prism":
			var p := PrismMesh.new()
			p.size = size
			mesh = p
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mat(color, emit)
	mi.position = pos
	mi.rotation_degrees = rot
	parent.add_child(mi)
	meshes.append(mi)
	return mi

## Builds the skeleton of pivots. All lengths in metres.
func _rig(hip: float, hip_w: float, shoulder: float, shoulder_w: float, neck: float,
		arm: float, leg: float) -> void:
	hip_y = hip
	arm_len = arm
	leg_len = leg
	body = Node3D.new()
	body.name = "Body"
	add_child(body)
	var torso := Node3D.new()
	torso.name = "Torso"
	torso.position = Vector3(0, hip, 0)
	body.add_child(torso)
	pivots[P.TORSO] = torso
	for side in [-1, 1]:
		var leg_p := Node3D.new()
		leg_p.name = "LegL" if side < 0 else "LegR"
		leg_p.position = Vector3(hip_w * side, hip, 0)
		body.add_child(leg_p)
		pivots[P.LEG_L if side < 0 else P.LEG_R] = leg_p
		var arm_p := Node3D.new()
		arm_p.name = "ArmL" if side < 0 else "ArmR"
		arm_p.position = Vector3(shoulder_w * side, shoulder, 0)
		torso.add_child(arm_p)
		pivots[P.ARM_L if side < 0 else P.ARM_R] = arm_p
	var head := Node3D.new()
	head.name = "Head"
	head.position = Vector3(0, neck, 0)
	torso.add_child(head)
	pivots[P.HEAD] = head

func t() -> Node3D: return pivots[P.TORSO]
func h() -> Node3D: return pivots[P.HEAD]
func al() -> Node3D: return pivots[P.ARM_L]
func ar() -> Node3D: return pivots[P.ARM_R]
func ll() -> Node3D: return pivots[P.LEG_L]
func lr() -> Node3D: return pivots[P.LEG_R]

## Simple limb: a cylinder hanging from the pivot plus an end cap.
func _limb(pivot: Node3D, length: float, radius: float, color: Color, cap_size: Vector3,
		cap_color: Color, cap_forward: float = 0.0) -> void:
	_part(pivot, "cyl", Vector3(radius, length, radius), Vector3(0, -length * 0.5, 0), color)
	_part(pivot, "box", cap_size, Vector3(0, -length - cap_size.y * 0.3, -cap_forward), cap_color)

## Returns true if [param id] has a recipe.
static func has_recipe(id: StringName) -> bool:
	return String(id) in ["papyrus", "sans", "frisk", "chara", "toriel", "undyne", "asgore",
		"mettaton", "flowey", "asriel", "mettaton_neo", "omega_flowey"]

func build(id: StringName) -> bool:
	model_id = id
	has_legs = true
	name = "TempModel_" + String(id)
	match String(id):
		"papyrus": _papyrus()
		"sans": _sans()
		"frisk": _kid(Color(0.36, 0.55, 0.9), Color(1.0, 0.55, 0.75), Color(0.45, 0.3, 0.2), false)
		"chara": _kid(Color(0.3, 0.75, 0.35), Color(0.95, 0.85, 0.35), Color(0.5, 0.33, 0.2), true)
		"toriel": _toriel()
		"undyne": _undyne()
		"asgore": _asgore()
		"mettaton": _mettaton()
		"flowey": _flowey()
		"asriel": _asriel()
		"mettaton_neo": _mettaton_neo()
		"omega_flowey": _omega_flowey()
		_:
			return false
	return true

# ------------------------------------------------------------ the recipes

const BONE := Color(0.96, 0.95, 0.9)
const BLACK := Color(0.04, 0.04, 0.05)

func _skull_eyes(head: Node3D, y: float, z: float, spread: float, size: float = 0.075, glow := Color(0, 0, 0, 0)) -> void:
	for s in [-1, 1]:
		_part(head, "box", Vector3(size, size * 0.85, 0.03), Vector3(spread * s, y, z), BLACK)
		if glow.a > 0.0:
			_part(head, "box", Vector3(size * 0.35, size * 0.35, 0.02), Vector3(spread * s, y, z - 0.015), glow, Vector3.ZERO, 2.5)

func _papyrus() -> void:
	_rig(1.02, 0.13, 0.7, 0.34, 0.86, 0.66, 0.9)
	var red := Color(0.85, 0.12, 0.12)
	var gold := Color(0.95, 0.75, 0.2)
	var blue := Color(0.2, 0.3, 0.75)
	# legs: bones + big red boots
	for leg in [ll(), lr()]:
		_limb(leg, 0.82, 0.055, BONE, Vector3(0.2, 0.24, 0.34), red, 0.05)
	# torso: spine, battle body, belt, shorts, shoulder pads, scarf
	_part(t(), "cyl", Vector3(0.05, 0.4, 0.05), Vector3(0, 0.2, 0), BONE)
	_part(t(), "box", Vector3(0.36, 0.2, 0.26), Vector3(0, 0.05, 0), blue)
	_part(t(), "box", Vector3(0.44, 0.08, 0.3), Vector3(0, 0.2, 0), gold)
	_part(t(), "box", Vector3(0.6, 0.42, 0.36), Vector3(0, 0.48, 0), BONE)
	_part(t(), "box", Vector3(0.62, 0.06, 0.38), Vector3(0, 0.3, 0), gold)
	for s in [-1, 1]:
		_part(t(), "box", Vector3(0.22, 0.12, 0.34), Vector3(0.36 * s, 0.68, 0), BONE, Vector3(0, 0, -15 * s))
	_part(t(), "box", Vector3(0.4, 0.12, 0.32), Vector3(0, 0.76, 0), red)
	_part(t(), "box", Vector3(0.12, 0.6, 0.05), Vector3(0.14, 0.5, 0.22), red, Vector3(15, 0, -8))
	_part(t(), "box", Vector3(0.12, 0.5, 0.05), Vector3(-0.08, 0.52, 0.22), red, Vector3(10, 0, 10))
	# arms: bones + red gloves
	for arm in [al(), ar()]:
		_limb(arm, 0.6, 0.045, BONE, Vector3(0.15, 0.17, 0.15), red)
	# head: a long skull
	_part(h(), "box", Vector3(0.32, 0.34, 0.36), Vector3(0, 0.2, 0), BONE)
	_part(h(), "box", Vector3(0.26, 0.12, 0.3), Vector3(0, 0.03, -0.02), BONE)
	_skull_eyes(h(), 0.24, -0.185, 0.08)
	_part(h(), "box", Vector3(0.05, 0.05, 0.02), Vector3(0, 0.14, -0.185), BLACK)
	_part(h(), "box", Vector3(0.2, 0.02, 0.02), Vector3(0, 0.05, -0.175), BLACK)

func _sans() -> void:
	_rig(0.66, 0.13, 0.52, 0.32, 0.6, 0.48, 0.6)
	var blue := Color(0.2, 0.35, 0.8)
	var black := Color(0.1, 0.1, 0.12)
	var pink := Color(1.0, 0.55, 0.7)
	for leg in [ll(), lr()]:
		_limb(leg, 0.5, 0.06, BONE, Vector3(0.2, 0.12, 0.3), pink, 0.05)
	_part(t(), "box", Vector3(0.44, 0.24, 0.34), Vector3(0, 0.04, 0), black)
	_part(t(), "box", Vector3(0.6, 0.5, 0.42), Vector3(0, 0.38, 0), blue)
	_part(t(), "box", Vector3(0.2, 0.42, 0.02), Vector3(0, 0.38, -0.215), Color(0.9, 0.9, 0.95))
	_part(t(), "box", Vector3(0.62, 0.12, 0.44), Vector3(0, 0.62, 0.02), Color(0.85, 0.85, 0.9))
	for arm in [al(), ar()]:
		_part(arm, "cyl", Vector3(0.1, 0.42, 0.1), Vector3(0, -0.21, 0), blue)
		_part(arm, "box", Vector3(0.13, 0.13, 0.13), Vector3(0, -0.47, 0), BONE)
	_part(h(), "sphere", Vector3(0.24, 0.44, 0), Vector3(0, 0.2, 0), BONE)
	_skull_eyes(h(), 0.24, -0.215, 0.09, 0.09, Color(1, 1, 1))
	_part(h(), "box", Vector3(0.24, 0.04, 0.02), Vector3(0, 0.1, -0.21), BLACK)

func _kid(sweater: Color, stripe: Color, hair: Color, red_eyes: bool) -> void:
	_rig(0.62, 0.11, 0.5, 0.28, 0.6, 0.48, 0.6)
	var skin := Color(1.0, 0.85, 0.7)
	var shorts := Color(0.3, 0.25, 0.6) if not red_eyes else Color(0.5, 0.35, 0.25)
	for leg in [ll(), lr()]:
		_part(leg, "cyl", Vector3(0.07, 0.45, 0.07), Vector3(0, -0.22, 0), skin)
		_part(leg, "box", Vector3(0.14, 0.12, 0.24), Vector3(0, -0.52, -0.04), Color(0.4, 0.25, 0.15))
	_part(t(), "box", Vector3(0.34, 0.16, 0.24), Vector3(0, 0.05, 0), shorts)
	_part(t(), "box", Vector3(0.44, 0.46, 0.3), Vector3(0, 0.34, 0), sweater)
	for y in [0.26, 0.42]:
		_part(t(), "box", Vector3(0.45, 0.07, 0.31), Vector3(0, y, 0), stripe)
	for arm in [al(), ar()]:
		_part(arm, "cyl", Vector3(0.075, 0.38, 0.075), Vector3(0, -0.19, 0), sweater)
		_part(arm, "box", Vector3(0.1, 0.1, 0.1), Vector3(0, -0.43, 0), skin)
	_part(h(), "box", Vector3(0.36, 0.36, 0.34), Vector3(0, 0.2, 0), skin)
	_part(h(), "box", Vector3(0.4, 0.2, 0.38), Vector3(0, 0.34, 0.02), hair)
	_part(h(), "box", Vector3(0.4, 0.3, 0.1), Vector3(0, 0.22, 0.18), hair)
	for s in [-1, 1]:
		var eye := Color(0.85, 0.05, 0.05) if red_eyes else BLACK
		_part(h(), "box", Vector3(0.07, 0.025 if not red_eyes else 0.05, 0.02), Vector3(0.08 * s, 0.2, -0.175), eye,
				Vector3.ZERO, 1.5 if red_eyes else 0.0)
		if red_eyes:
			_part(h(), "sphere", Vector3(0.035, 0.05, 0), Vector3(0.12 * s, 0.12, -0.17), Color(1, 0.5, 0.5))

func _toriel() -> void:
	_rig(1.0, 0.13, 0.66, 0.36, 0.8, 0.62, 0.9)
	var fur := Color(0.97, 0.96, 0.95)
	var robe := Color(0.45, 0.25, 0.6)
	var trim := Color(0.95, 0.95, 0.95)
	for leg in [ll(), lr()]:
		_part(leg, "box", Vector3(0.16, 0.12, 0.26), Vector3(0, -0.92, -0.05), fur)
	# robe skirt hides the legs; it swings with the torso
	_part(t(), "cyl", Vector3(0.36, 1.0, 0.56), Vector3(0, -0.42, 0), robe)
	_part(t(), "box", Vector3(0.66, 0.62, 0.44), Vector3(0, 0.34, 0), robe)
	_part(t(), "box", Vector3(0.3, 0.06, 0.02), Vector3(0, 0.62, -0.225), trim)
	# the Delta Rune
	_part(t(), "sphere", Vector3(0.09, 0.12, 0), Vector3(0, 0.42, -0.23), trim)
	for s in [-1, 0, 1]:
		_part(t(), "prism", Vector3(0.08, 0.08, 0.02), Vector3(0.1 * s, 0.26, -0.225), trim, Vector3(0, 0, 180))
	for arm in [al(), ar()]:
		_part(arm, "cyl", Vector3(0.1, 0.5, 0.15), Vector3(0, -0.25, 0), robe)
		_part(arm, "box", Vector3(0.14, 0.14, 0.14), Vector3(0, -0.58, 0), fur)
	_part(h(), "box", Vector3(0.4, 0.42, 0.4), Vector3(0, 0.22, 0), fur)
	_part(h(), "box", Vector3(0.24, 0.16, 0.2), Vector3(0, 0.12, -0.26), fur)
	_part(h(), "box", Vector3(0.08, 0.05, 0.03), Vector3(0, 0.17, -0.37), Color(0.35, 0.3, 0.3))
	for s in [-1, 1]:
		_part(h(), "box", Vector3(0.08, 0.34, 0.18), Vector3(0.25 * s, 0.14, 0.02), fur, Vector3(0, 0, 22 * s))
		_part(h(), "cyl", Vector3(0.0, 0.14, 0.04), Vector3(0.1 * s, 0.48, 0.02), trim, Vector3(0, 0, -20 * s))
		_part(h(), "box", Vector3(0.06, 0.05, 0.02), Vector3(0.1 * s, 0.26, -0.205), Color(0.6, 0.1, 0.15))

func _undyne() -> void:
	_rig(0.98, 0.13, 0.66, 0.34, 0.8, 0.6, 0.88)
	var skin := Color(0.25, 0.6, 0.85)
	var armor := Color(0.2, 0.22, 0.28)
	var silver := Color(0.72, 0.75, 0.82)
	var hair := Color(0.85, 0.12, 0.15)
	var spear := Color(0.3, 0.85, 1.0)
	for leg in [ll(), lr()]:
		_limb(leg, 0.8, 0.08, armor, Vector3(0.18, 0.2, 0.3), silver, 0.05)
		_part(leg, "box", Vector3(0.16, 0.14, 0.16), Vector3(0, -0.4, -0.04), silver)
	_part(t(), "box", Vector3(0.36, 0.22, 0.28), Vector3(0, 0.06, 0), armor)
	_part(t(), "box", Vector3(0.58, 0.5, 0.36), Vector3(0, 0.42, 0), armor)
	_part(t(), "box", Vector3(0.2, 0.2, 0.02), Vector3(0, 0.46, -0.19), silver)
	for s in [-1, 1]:
		_part(t(), "sphere", Vector3(0.16, 0.24, 0), Vector3(0.36 * s, 0.66, 0), silver)
	for arm in [al(), ar()]:
		_limb(arm, 0.54, 0.07, skin, Vector3(0.14, 0.16, 0.14), armor)
		_part(arm, "box", Vector3(0.15, 0.2, 0.15), Vector3(0, -0.4, 0), silver)
	# a spear held point-up in the right hand
	_part(ar(), "cyl", Vector3(0.03, 1.8, 0.03), Vector3(0, -0.45, -0.12), spear, Vector3(0, 0, 0), 2.0)
	_part(ar(), "prism", Vector3(0.14, 0.3, 0.05), Vector3(0, 0.6, -0.12), spear, Vector3.ZERO, 2.5)
	_part(h(), "box", Vector3(0.34, 0.36, 0.36), Vector3(0, 0.2, 0), skin)
	_part(h(), "box", Vector3(0.24, 0.05, 0.02), Vector3(0, 0.07, -0.185), Color(1, 1, 1))
	_part(h(), "box", Vector3(0.09, 0.08, 0.02), Vector3(-0.09, 0.24, -0.185), BLACK)
	_part(h(), "box", Vector3(0.36, 0.03, 0.02), Vector3(0, 0.28, -0.183), BLACK, Vector3(0, 0, -18))
	_part(h(), "box", Vector3(0.07, 0.06, 0.02), Vector3(0.09, 0.24, -0.185), Color(1, 0.9, 0.3), Vector3.ZERO, 1.0)
	for s in [-1, 1]:
		_part(h(), "prism", Vector3(0.05, 0.3, 0.2), Vector3(0.2 * s, 0.24, 0.02), Color(0.2, 0.45, 0.75),
				Vector3(0, 0, -60 * s))
	_part(h(), "box", Vector3(0.36, 0.12, 0.38), Vector3(0, 0.4, 0.02), hair)
	_part(h(), "box", Vector3(0.16, 0.5, 0.14), Vector3(0, 0.3, 0.26), hair, Vector3(35, 0, 0))

func _asgore() -> void:
	_rig(1.2, 0.18, 0.86, 0.5, 1.02, 0.8, 1.08)
	var fur := Color(0.97, 0.95, 0.92)
	var armor := Color(0.32, 0.25, 0.4)
	var gold := Color(0.95, 0.78, 0.25)
	var cape := Color(0.75, 0.1, 0.12)
	var mane := Color(0.98, 0.85, 0.35)
	var trident := Color(1.0, 0.25, 0.2)
	for leg in [ll(), lr()]:
		_limb(leg, 1.0, 0.13, armor, Vector3(0.28, 0.24, 0.42), gold, 0.06)
	_part(t(), "box", Vector3(0.62, 0.3, 0.46), Vector3(0, 0.08, 0), armor)
	_part(t(), "box", Vector3(0.96, 0.78, 0.62), Vector3(0, 0.58, 0), armor)
	_part(t(), "box", Vector3(0.98, 0.08, 0.64), Vector3(0, 0.26, 0), gold)
	_part(t(), "sphere", Vector3(0.12, 0.16, 0), Vector3(0, 0.6, -0.32), gold, Vector3.ZERO, 0.5)
	_part(t(), "box", Vector3(1.0, 1.6, 0.06), Vector3(0, 0.1, 0.36), cape)
	for s in [-1, 1]:
		_part(t(), "box", Vector3(0.4, 0.22, 0.6), Vector3(0.52 * s, 0.9, 0), gold, Vector3(0, 0, -18 * s))
	for arm in [al(), ar()]:
		_limb(arm, 0.72, 0.12, armor, Vector3(0.22, 0.24, 0.22), fur)
	_part(ar(), "cyl", Vector3(0.04, 2.6, 0.04), Vector3(0, -0.6, -0.18), trident, Vector3.ZERO, 1.2)
	for k in [-1, 0, 1]:
		_part(ar(), "prism", Vector3(0.08, 0.36, 0.04), Vector3(0.12 * k, 0.88, -0.18), trident, Vector3.ZERO, 1.6)
	_part(h(), "box", Vector3(0.66, 0.5, 0.54), Vector3(0, 0.22, 0.08), mane)
	_part(h(), "box", Vector3(0.48, 0.5, 0.48), Vector3(0, 0.26, -0.02), fur)
	_part(h(), "box", Vector3(0.28, 0.2, 0.22), Vector3(0, 0.16, -0.3), fur)
	_part(h(), "box", Vector3(0.36, 0.22, 0.12), Vector3(0, -0.02, -0.28), mane)
	for s in [-1, 1]:
		_part(h(), "cyl", Vector3(0.0, 0.34, 0.07), Vector3(0.22 * s, 0.6, 0), fur, Vector3(0, 0, -35 * s))
		_part(h(), "box", Vector3(0.1, 0.36, 0.22), Vector3(0.33 * s, 0.22, 0.04), fur, Vector3(0, 0, 25 * s))
		_part(h(), "box", Vector3(0.07, 0.05, 0.02), Vector3(0.11 * s, 0.32, -0.255), BLACK)

func _mettaton() -> void:
	_rig(1.1, 0.12, 0.62, 0.33, 0.78, 0.6, 1.0)
	var black := Color(0.08, 0.08, 0.1)
	var pink := Color(1.0, 0.35, 0.65)
	var face := Color(0.82, 0.8, 0.85)
	var glove := Color(0.95, 0.95, 0.95)
	for leg in [ll(), lr()]:
		_part(leg, "cyl", Vector3(0.06, 0.92, 0.07), Vector3(0, -0.46, 0), black)
		_part(leg, "box", Vector3(0.14, 0.28, 0.22), Vector3(0, -0.94, -0.02), pink)
	_part(t(), "box", Vector3(0.36, 0.22, 0.26), Vector3(0, 0.06, 0), black)
	_part(t(), "box", Vector3(0.52, 0.56, 0.32), Vector3(0, 0.42, 0), black)
	_part(t(), "box", Vector3(0.18, 0.18, 0.04), Vector3(0, 0.42, -0.17), pink, Vector3(0, 0, 45), 1.5)
	_part(t(), "box", Vector3(0.6, 0.12, 0.36), Vector3(0, 0.66, 0), Color(0.25, 0.25, 0.3))
	for arm in [al(), ar()]:
		_limb(arm, 0.54, 0.05, black, Vector3(0.14, 0.16, 0.14), glove)
	_part(h(), "box", Vector3(0.3, 0.34, 0.32), Vector3(0, 0.2, 0), face)
	_part(h(), "box", Vector3(0.38, 0.3, 0.4), Vector3(0.05, 0.36, 0.02), black, Vector3(0, 0, -10))
	_part(h(), "box", Vector3(0.22, 0.3, 0.06), Vector3(0.1, 0.24, -0.17), black)
	_part(h(), "box", Vector3(0.06, 0.04, 0.02), Vector3(-0.07, 0.22, -0.165), BLACK)
	_part(h(), "box", Vector3(0.1, 0.02, 0.02), Vector3(-0.03, 0.1, -0.165), pink)

## Mettaton NEO: the black-and-chrome box body from the Genocide route. Taller
## and squarer than Mettaton, with no face behind the visor.
func _mettaton_neo() -> void:
	_rig(1.2, 0.14, 0.7, 0.42, 0.88, 0.66, 1.08)
	var chrome := Color(0.55, 0.58, 0.66)
	var black := Color(0.05, 0.05, 0.07)
	var pink := Color(1.0, 0.2, 0.55)
	for leg in [ll(), lr()]:
		_part(leg, "box", Vector3(0.22, 0.9, 0.24), Vector3(0, -0.45, 0), black)
		_part(leg, "box", Vector3(0.1, 0.5, 0.02), Vector3(0, -0.5, -0.13), pink, Vector3.ZERO, 1.5)
		_part(leg, "box", Vector3(0.26, 0.3, 0.32), Vector3(0, -0.96, -0.03), chrome)
	_part(t(), "box", Vector3(0.5, 0.26, 0.34), Vector3(0, 0.08, 0), black)
	_part(t(), "box", Vector3(0.7, 0.66, 0.42), Vector3(0, 0.5, 0), black)
	_part(t(), "box", Vector3(0.34, 0.2, 0.04), Vector3(0, 0.56, -0.22), pink, Vector3(0, 0, 45), 2.0)
	# shoulder blocks stand wider than the torso
	for s in [-1, 1]:
		_part(t(), "box", Vector3(0.34, 0.36, 0.44), Vector3(0.46 * s, 0.72, 0), chrome)
		_part(t(), "box", Vector3(0.06, 0.28, 0.3), Vector3(0.64 * s, 0.72, 0), pink, Vector3.ZERO, 1.2)
	for arm in [al(), ar()]:
		_part(arm, "cyl", Vector3(0.08, 0.6, 0.08), Vector3(0, -0.3, 0), chrome)
		_part(arm, "box", Vector3(0.18, 0.22, 0.18), Vector3(0, -0.64, 0), black)
		_part(arm, "box", Vector3(0.08, 0.08, 0.02), Vector3(0, -0.64, -0.1), pink, Vector3.ZERO, 1.5)
	_part(h(), "box", Vector3(0.4, 0.4, 0.38), Vector3(0, 0.24, 0), black)
	_part(h(), "box", Vector3(0.32, 0.14, 0.04), Vector3(0, 0.28, -0.2), pink, Vector3.ZERO, 2.5)
	_part(h(), "box", Vector3(0.44, 0.06, 0.4), Vector3(0, 0.45, 0), chrome)
	_part(h(), "cyl", Vector3(0.03, 0.2, 0.03), Vector3(0, 0.58, 0.06), chrome)

## Omega Flowey: the towering flower from the Genocide route. A thick stem, a
## ring of big petals, a second ring of smaller ones, a wide toothy grin and
## vines for arms. No legs - the stem is the body.
func _omega_flowey() -> void:
	has_legs = false
	_rig(0.0, 0.2, 1.5, 0.7, 2.4, 0.9, 0.1)
	var stem := Color(0.16, 0.42, 0.18)
	var petal := Color(1.0, 0.78, 0.12)
	var inner := Color(0.95, 0.45, 0.1)
	var teeth := Color(0.98, 0.97, 0.9)
	_part(t(), "cyl", Vector3(0.22, 2.4, 0.3), Vector3(0, 1.2, 0), stem)
	_part(t(), "cyl", Vector3(0.62, 0.22, 0.72), Vector3(0, 0.1, 0), Color(0.28, 0.18, 0.1))
	for s in [-1, 1]:
		_part(t(), "box", Vector3(0.4, 1.5, 0.18), Vector3(0.36 * s, 1.05, 0.06), stem, Vector3(0, 0, -8 * s))
	for i in 8:
		var a := float(i) / 8.0 * TAU
		_part(h(), "box", Vector3(0.44, 0.8, 0.1), Vector3(cos(a) * 0.64, 0.6 + sin(a) * 0.64, 0.12),
				petal, Vector3(0, 0, rad_to_deg(a) - 90.0))
	for i in 6:
		var a := float(i) / 6.0 * TAU + 0.4
		_part(h(), "box", Vector3(0.3, 0.52, 0.08), Vector3(cos(a) * 0.4, 0.6 + sin(a) * 0.4, 0.02),
				inner, Vector3(0, 0, rad_to_deg(a) - 90.0))
	# face: a pale disc, two rows of teeth and the eyes above them
	_part(h(), "cyl", Vector3(0.54, 0.1, 0.54), Vector3(0, 0.6, -0.06), Color(1, 1, 0.95), Vector3(90, 0, 0))
	for i in 7:
		var x := -0.36 + i * 0.12
		_part(h(), "box", Vector3(0.09, 0.13, 0.05), Vector3(x, 0.5, -0.17), teeth)
		_part(h(), "box", Vector3(0.09, 0.13, 0.05), Vector3(x, 0.7, -0.17), teeth)
	for s in [-1, 1]:
		_part(h(), "box", Vector3(0.16, 0.2, 0.06), Vector3(0.22 * s, 0.85, -0.14), BLACK)
		_part(h(), "box", Vector3(0.06, 0.08, 0.02), Vector3(0.2 * s, 0.87, -0.18), Color(1, 0.9, 0.3), Vector3.ZERO, 2.0)
	for arm in [al(), ar()]:
		var side := -1.0 if arm == al() else 1.0
		_part(arm, "cyl", Vector3(0.07, 0.9, 0.07), Vector3(0.16 * side, -0.45, 0), stem, Vector3(0, 0, 12 * side))
		_part(arm, "box", Vector3(0.3, 0.16, 0.16), Vector3(0.34 * side, -0.86, -0.02), stem, Vector3(0, 0, 20 * side))

func _flowey() -> void:
	has_legs = false
	_rig(0.0, 0.1, 0.42, 0.12, 0.82, 0.28, 0.1)
	var stem := Color(0.25, 0.65, 0.25)
	var petal := Color(1.0, 0.85, 0.15)
	_part(t(), "cyl", Vector3(0.05, 0.85, 0.06), Vector3(0, 0.42, 0), stem)
	_part(t(), "cyl", Vector3(0.18, 0.12, 0.22), Vector3(0, 0.03, 0), Color(0.3, 0.2, 0.12))
	for arm in [al(), ar()]:
		_part(arm, "box", Vector3(0.28, 0.03, 0.14), Vector3(0.12 * (1 if arm == ar() else -1), -0.04, 0), stem,
				Vector3(0, 0, 20 * (1 if arm == ar() else -1)))
	for i in 6:
		var a := float(i) / 6.0 * TAU
		_part(h(), "box", Vector3(0.14, 0.24, 0.05), Vector3(cos(a) * 0.2, 0.2 + sin(a) * 0.2, 0.02), petal,
				Vector3(0, 0, rad_to_deg(a) - 90.0))
	_part(h(), "cyl", Vector3(0.17, 0.05, 0.17), Vector3(0, 0.2, -0.01), Color(1, 1, 1), Vector3(90, 0, 0))
	for s in [-1, 1]:
		_part(h(), "box", Vector3(0.04, 0.08, 0.02), Vector3(0.06 * s, 0.24, -0.04), BLACK)
	_part(h(), "box", Vector3(0.14, 0.03, 0.02), Vector3(0, 0.13, -0.04), BLACK)
	_part(h(), "box", Vector3(0.03, 0.04, 0.02), Vector3(0.07, 0.15, -0.04), BLACK)
	_part(h(), "box", Vector3(0.03, 0.04, 0.02), Vector3(-0.07, 0.15, -0.04), BLACK)

func _asriel() -> void:
	_rig(1.05, 0.14, 0.72, 0.38, 0.86, 0.64, 0.95)
	var fur := Color(0.97, 0.96, 0.95)
	var robe := Color(0.07, 0.07, 0.09)
	var trim := Color(0.95, 0.95, 0.95)
	var rainbow := [Color(1, 0.2, 0.2), Color(1, 0.6, 0.15), Color(1, 0.95, 0.2), Color(0.3, 1, 0.35),
			Color(0.3, 0.6, 1), Color(0.75, 0.35, 1)]
	for leg in [ll(), lr()]:
		_part(leg, "box", Vector3(0.18, 0.14, 0.28), Vector3(0, -0.98, -0.05), robe)
	_part(t(), "cyl", Vector3(0.36, 1.05, 0.58), Vector3(0, -0.44, 0), robe)
	_part(t(), "box", Vector3(0.6, 0.62, 0.42), Vector3(0, 0.36, 0), robe)
	_part(t(), "box", Vector3(0.12, 0.6, 0.02), Vector3(0, 0.36, -0.215), trim)
	_part(t(), "sphere", Vector3(0.08, 0.12, 0), Vector3(0, 0.5, -0.23), Color(0.95, 0.8, 0.2), Vector3.ZERO, 1.0)
	for s in [-1, 1]:
		_part(t(), "box", Vector3(0.44, 0.24, 0.6), Vector3(0.42 * s, 0.7, 0), robe, Vector3(0, 0, -22 * s))
		for i in rainbow.size():
			_part(t(), "box", Vector3(0.07, 0.05, 0.62), Vector3((0.26 + i * 0.06) * s, 0.58 - i * 0.02, 0),
					rainbow[i], Vector3(0, 0, -22 * s), 2.0)
	for arm in [al(), ar()]:
		_part(arm, "cyl", Vector3(0.1, 0.54, 0.14), Vector3(0, -0.27, 0), robe)
		_part(arm, "box", Vector3(0.14, 0.14, 0.14), Vector3(0, -0.6, 0), fur)
	_part(h(), "box", Vector3(0.4, 0.42, 0.4), Vector3(0, 0.22, 0), fur)
	_part(h(), "box", Vector3(0.22, 0.16, 0.2), Vector3(0, 0.12, -0.26), fur)
	for s in [-1, 1]:
		_part(h(), "box", Vector3(0.09, 0.5, 0.2), Vector3(0.26 * s, 0.06, 0.02), fur, Vector3(0, 0, 14 * s))
		_part(h(), "cyl", Vector3(0.0, 0.3, 0.06), Vector3(0.12 * s, 0.52, 0.04), trim, Vector3(0, 0, -30 * s))
		_part(h(), "box", Vector3(0.08, 0.06, 0.02), Vector3(0.1 * s, 0.26, -0.205), Color(0.1, 0.6, 0.2))
		_part(h(), "box", Vector3(0.02, 0.18, 0.02), Vector3(0.1 * s, 0.15, -0.205), BLACK)

# ---------------------------------------------------------------- animation

func play_once(clip: StringName) -> void:
	if _dead_t >= 0.0:
		return
	if not CLIP_LENGTHS.has(clip):
		return
	_clip = clip
	_clip_t = 0.0
	_clip_len = CLIP_LENGTHS[clip]

func set_dead(dead: bool) -> void:
	_dead_t = 0.0 if dead else -1.0
	_clip = &""
	if not dead and body != null:
		body.rotation = Vector3.ZERO
		body.position = Vector3.ZERO

func get_current_clip(speed: float, airborne: bool) -> StringName:
	if _dead_t >= 0.0:
		return &"death"
	if _clip != &"":
		return _clip
	if airborne:
		return &"fall"
	if speed > 0.35:
		return &"run" if speed >= 6.0 else &"walk"
	return &"idle"

## Poses every part for this frame.
func update(delta: float, speed: float, airborne: bool, strafe: float) -> void:
	if body == null:
		return
	_time += delta
	if _dead_t >= 0.0:
		_dead_t += delta
		var k := clampf(_dead_t / 0.55, 0.0, 1.0)
		k = 1.0 - pow(1.0 - k, 3.0)
		body.rotation = Vector3(deg_to_rad(85.0) * k, 0, 0)
		body.position = Vector3(0, -0.05 * k, 0)
		_pose_part(P.ARM_L, Vector3(deg_to_rad(-40) * k, 0, deg_to_rad(-30) * k))
		_pose_part(P.ARM_R, Vector3(deg_to_rad(-40) * k, 0, deg_to_rad(30) * k))
		return

	# blend weights
	var moving := clampf(speed / 6.0, 0.0, 1.5)
	_move_blend = lerpf(_move_blend, moving, minf(delta * 8.0, 1.0))
	_air_blend = lerpf(_air_blend, 1.0 if airborne else 0.0, minf(delta * 10.0, 1.0))
	var run := clampf((speed - 4.0) / 4.0, 0.0, 1.0)
	_phase += delta * (4.0 + speed * 1.15)

	var leg_amp := lerpf(0.55, 0.95, run) * minf(_move_blend, 1.0)
	var arm_amp := lerpf(0.45, 0.9, run) * minf(_move_blend, 1.0)
	var swing := sin(_phase)
	var breath := sin(_time * 2.2)

	var torso := Vector3(-0.22 * run * minf(_move_blend, 1.0) + breath * 0.015, 0, -strafe * 0.12 * minf(_move_blend, 1.0))
	var head := Vector3(-torso.x * 0.6, 0, -torso.z * 0.5)
	var arm_l := Vector3(-swing * arm_amp + 0.05, 0, -0.08 - breath * 0.02)
	var arm_r := Vector3(swing * arm_amp + 0.05, 0, 0.08 + breath * 0.02)
	var leg_l := Vector3(swing * leg_amp, 0, 0)
	var leg_r := Vector3(-swing * leg_amp, 0, 0)
	var bob := absf(cos(_phase)) * 0.05 * minf(_move_blend, 1.0) + breath * 0.008

	# airborne: tuck the legs, spread the arms
	if _air_blend > 0.01:
		arm_l = arm_l.lerp(Vector3(0.4, 0, -1.0), _air_blend)
		arm_r = arm_r.lerp(Vector3(0.4, 0, 1.0), _air_blend)
		leg_l = leg_l.lerp(Vector3(0.7, 0, -0.1), _air_blend)
		leg_r = leg_r.lerp(Vector3(-0.2, 0, 0.1), _air_blend)
		bob *= 1.0 - _air_blend

	# one-shots, layered over the upper body
	if _clip != &"":
		_clip_t += delta
		var u := clampf(_clip_t / maxf(_clip_len, 0.01), 0.0, 1.0)
		var w := sin(u * PI)   # in and out
		match _clip:
			&"attack_melee":
				var wind := u < 0.35
				var a := lerpf(-1.4, 1.9, smoothstep(0.25, 0.6, u))
				arm_r = arm_r.lerp(Vector3(a if not wind else lerpf(0.0, -1.4, u / 0.35), 0, 0.3), w)
				torso += Vector3(0, lerpf(0.5, -0.5, u), 0) * w
			&"attack_ranged":
				arm_r = arm_r.lerp(Vector3(1.55, 0, 0.1), w)
				arm_l = arm_l.lerp(Vector3(1.2, 0, -0.2), w * 0.6)
				torso += Vector3(0.06 * w, 0, 0)
			&"attack_heavy":
				var up := u < 0.45
				var lift := lerpf(0.0, 2.8, u / 0.45) if up else lerpf(2.8, 0.6, (u - 0.45) / 0.55)
				arm_l = arm_l.lerp(Vector3(lift, 0, -0.15), w)
				arm_r = arm_r.lerp(Vector3(lift, 0, 0.15), w)
				torso += Vector3((0.15 if up else -0.3) * w, 0, 0)
			&"cast":
				arm_l = arm_l.lerp(Vector3(2.4, 0, -0.5), w)
				arm_r = arm_r.lerp(Vector3(2.4, 0, 0.5), w)
				head += Vector3(0.2 * w, 0, 0)
			&"dash":
				torso += Vector3(-0.5 * w, 0, 0)
				arm_l = arm_l.lerp(Vector3(-1.0, 0, -0.3), w)
				arm_r = arm_r.lerp(Vector3(-1.0, 0, 0.3), w)
			&"hurt":
				torso += Vector3(0.35 * w, 0, 0)
				head += Vector3(0.3 * w, 0, 0)
				arm_l = arm_l.lerp(Vector3(-0.4, 0, -0.7), w)
				arm_r = arm_r.lerp(Vector3(-0.4, 0, 0.7), w)
			&"land":
				bob -= 0.08 * w
				leg_l = leg_l.lerp(Vector3(0.3, 0, 0), w)
				leg_r = leg_r.lerp(Vector3(0.3, 0, 0), w)
		if _clip_t >= _clip_len:
			_clip = &""

	body.position = Vector3(0, bob, 0)
	body.rotation = Vector3.ZERO
	_pose_part(P.TORSO, torso)
	_pose_part(P.HEAD, head)
	_pose_part(P.ARM_L, arm_l)
	_pose_part(P.ARM_R, arm_r)
	if has_legs:
		_pose_part(P.LEG_L, leg_l)
		_pose_part(P.LEG_R, leg_r)

func _pose_part(part: int, euler: Vector3) -> void:
	var n: Node3D = pivots.get(part)
	if n != null:
		n.rotation = euler
