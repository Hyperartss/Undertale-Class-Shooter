class_name GasterBlasterModel
extends Node3D

## The Gaster Blaster skull (assets/.../gaster_blaster). The FBX ships with no
## animation and no material bound, so this wires up the textures, turns it so
## its mouth faces -Z (the way beams fire), puts its origin at the mouth, and
## opens the jaw and lights the eyes from code.
##
## Fan model by Pipann (deviantart.com/pipann); Gaster Blaster (c) Toby Fox.

const MODEL := "res://assets/3DModels/Items&Powers/Weapons/gaster_blaster/gaster_blaster.FBX"
const DIF := "res://assets/3DModels/Items&Powers/Weapons/gaster_blaster/gaster_blaster_dif.png"
const ILLUM := "res://assets/3DModels/Items&Powers/Weapons/gaster_blaster/gaster_blaster_illum.png"

## How far the jaw halves swing apart when fully open, degrees.
@export var jaw_degrees: float = JAW_DEGREES
## Local bone axis the jaw halves hinge on (found by eye from test renders).
const JAW_AXIS := Vector3(0, 0, 1)
const JAW_DEGREES := 35.0

var glow_color := Color(0.55, 0.85, 1.0)

var _skel: Skeleton3D
var _jaws: Array = []          # [[bone, rest_rotation], ...]
var _eyes_idle: Array = []
var _eyes_hot: Array = []
var _open := 0.0
var _glow: OmniLight3D

static var _mat_cache: Dictionary = {}


## A blaster whose skull is [param length] metres from the back of the head to
## the tip of the snout. Returns null when the model is missing.
static func create(length: float = 1.6) -> GasterBlasterModel:
	var ps: PackedScene = load(MODEL) if ResourceLoader.exists(MODEL) else null
	if ps == null:
		return null
	var out := GasterBlasterModel.new()
	out.name = "GasterBlaster"
	var inst: Node3D = ps.instantiate()
	# The skull is authored with its snout on +Z; turn it to face -Z.
	var pivot := Node3D.new()
	pivot.name = "Pivot"
	out.add_child(pivot)
	pivot.add_child(inst)
	pivot.rotation.y = PI
	# Measured from the skinned pose: the FBX's vertices sit in bind space,
	# well away from where the skeleton actually draws them.
	var box := _skinned_bounds(inst)
	var s := length / maxf(box.size.z, 0.001)
	pivot.scale = Vector3.ONE * s
	# Origin at the mouth: the front of the snout, a third of the way up.
	var mouth := Vector3(box.get_center().x, box.position.y + box.size.y * 0.3, box.end.z)
	pivot.position = -(pivot.basis * mouth)
	out._wire(inst)
	return out


func _wire(inst: Node3D) -> void:
	_skel = inst.find_child("Skeleton3D", true, false) as Skeleton3D
	var skull := _material(false)
	var hot := _material(true)
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		var blasting := String(m.name).contains("blasting")
		m.material_override = hot if blasting else skull
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if blasting \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if blasting:
			_eyes_hot.append(m)
		elif String(m.name).contains("eye"):
			_eyes_idle.append(m)
	if _skel != null:
		for b in _skel.get_bone_count():
			var n := _skel.get_bone_name(b)
			if n.contains("jaw"):
				_jaws.append([b, _skel.get_bone_pose_rotation(b)])
	_glow = OmniLight3D.new()
	_glow.light_color = glow_color
	_glow.light_energy = 0.0
	_glow.omni_range = 4.0
	_glow.position = Vector3(0, 0.3, 0.6)
	add_child(_glow)
	set_open(0.0)


static func _material(hot: bool) -> StandardMaterial3D:
	if _mat_cache.has(hot):
		return _mat_cache[hot]
	var m := StandardMaterial3D.new()
	if ResourceLoader.exists(DIF):
		m.albedo_texture = load(DIF)
	m.roughness = 0.75
	if hot:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(0.75, 0.95, 1.0)
		if ResourceLoader.exists(ILLUM):
			m.emission_enabled = true
			m.emission_texture = load(ILLUM)
			m.emission = Color(0.5, 0.85, 1.0)
			m.emission_energy_multiplier = 3.0
	_mat_cache[hot] = m
	return m


## 0 = jaw shut and eyes dark, 1 = jaw wide and eyes blazing.
func set_open(t: float) -> void:
	_open = clampf(t, 0.0, 1.0)
	if _skel != null:
		var axis := JAW_AXIS
		for j in _jaws:
			# Both halves turn the same way on their own bone axis: the jaw drops.
			var q := Quaternion(axis.normalized(), deg_to_rad(jaw_degrees) * _open)
			_skel.set_bone_pose_rotation(int(j[0]), (j[1] as Quaternion) * q)
	var hot := _open > 0.35
	for m in _eyes_hot:
		(m as Node3D).visible = hot
	for m in _eyes_idle:
		(m as Node3D).visible = not hot
	if _glow != null:
		_glow.light_energy = 2.5 * _open


## One shot: the skull fades in, opens up for [param hold] seconds while its
## beam fires, then shuts and frees itself. [param arrive] seconds of wind-up
## happen before the jaw opens.
func play_shot(hold: float, arrive: float = 0.12) -> void:
	scale = Vector3.ONE * 0.05
	var tw := create_tween()
	tw.tween_property(self, "scale", Vector3.ONE, arrive).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_method(set_open, 0.0, 1.0, 0.1)
	tw.tween_interval(maxf(hold - 0.1, 0.05))
	tw.tween_method(set_open, 1.0, 0.0, 0.15)
	tw.tween_property(self, "scale", Vector3.ONE * 0.05, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.tween_callback(queue_free)


## Bounds of the skull as drawn: every vertex run through its skin weights and
## the skeleton's current pose, in [param root]'s parent space.
static func _skinned_bounds(root: Node3D) -> AABB:
	var out := AABB()
	var has := false
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		var skel := mi.get_node_or_null(mi.skeleton) as Skeleton3D
		var skin := mi.skin
		var to_root := _xform_to(root, skel if skel != null else mi)
		for si in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(si)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var bones = arr[Mesh.ARRAY_BONES]
			var weights = arr[Mesh.ARRAY_WEIGHTS]
			var skinned: bool = skel != null and skin != null and bones != null and weights != null \
					and (bones as Array).size() > 0
			var per := 4
			if skinned and (bones as Array).size() >= verts.size() * 8:
				per = 8
			var mats: Array = []
			if skinned:
				for b in skin.get_bind_count():
					var bone := skin.get_bind_bone(b)
					if bone < 0:
						bone = skel.find_bone(skin.get_bind_name(b))
					mats.append(skel.get_bone_global_pose(maxi(bone, 0)) * skin.get_bind_pose(b))
			for vi in range(0, verts.size(), 3):
				var v := verts[vi]
				var p := v
				if skinned:
					var acc := Vector3.ZERO
					var wsum := 0.0
					for k in per:
						var w: float = weights[vi * per + k]
						if w <= 0.0:
							continue
						var bi: int = bones[vi * per + k]
						if bi < mats.size():
							acc += (mats[bi] as Transform3D) * v * w
							wsum += w
					if wsum > 0.0:
						p = acc / wsum
				p = to_root * p
				if not has:
					out = AABB(p, Vector3.ZERO)
					has = true
				else:
					out = out.expand(p)
	return out


static func _xform_to(root: Node3D, n: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != root.get_parent():
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		if cur == root:
			break
		cur = cur.get_parent()
	return t
