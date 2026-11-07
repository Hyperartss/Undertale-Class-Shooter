extends SceneTree
## Re-exports a rigged FBX as a GLB with its side texture embedded, plus the
## <name>.rig.json sidecar MmdRig needs, so it uses the same pipeline as the PMX
## conversions in tools/pmx_to_glb.py.
##
##   godot --headless --path . --script res://tools/fbx_to_glb.gd
##
## The sidecar names bones the way the glTF importer will: it replaces the dots
## and spaces FBX uses ("Uppearm.L") with underscores ("Uppearm_L"), and a part
## that matches nothing is written as null rather than to a bone that will not
## exist at runtime.

const JOBS := [
	{
		"fbx": "res://assets/3DModels/Characters/Mettaton/Mettaton EX/Mettaton EX.fbx",
		"tex": "res://assets/3DModels/Characters/Mettaton/Mettaton EX/Mettaton EX Texture.png",
		"out": "res://assets/3DModels/Characters/Mettaton/Mettaton EX/MettatonEX.glb",
		"roughness": 0.75,
	},
	{
		"fbx": "res://assets/3DModels/Characters/Mettaton/Mettaton NEO/Mettaton NEO.fbx",
		"tex": "res://assets/3DModels/Characters/Mettaton/Mettaton NEO/Mettaton NEO Texture.png",
		"out": "res://assets/3DModels/Characters/Mettaton/Mettaton NEO/MettatonNEO.glb",
		"roughness": 0.6,
	},
]

## Body part -> candidate bone names, best first. Stems are matched after the
## name has been normalised the way the importer does it.
const PARTS := {
	"hips": ["Hips", "Root", "Pelvis"],
	"spine": ["Spine", "Spine 1", "Chest"],
	"spine2": ["Spine 1", "Chest", "Spine 2"],
	"neck": ["Neck"],
	"head": ["Head"],
	"arm_L": ["Uppearm.L", "Upperarm.L", "Upper Arm.L", "Arm.L", "Shoulder.L"],
	"elbow_L": ["Forearm.L", "LowerArm.L", "Elbow.L"],
	"wrist_L": ["Hand.L", "Wrist.L"],
	"arm_R": ["Uppearm.R", "Upperarm.R", "Upper Arm.R", "Arm.R", "Shoulder.R"],
	"elbow_R": ["Forearm.R", "LowerArm.R", "Elbow.R"],
	"wrist_R": ["Hand.R", "Wrist.R"],
	"thigh_L": ["Thigh.L", "UpperLeg.L", "Upper Leg.L", "Leg.L"],
	"knee_L": ["Calf.L", "Shin.L", "LowerLeg.L", "Lower Leg.L", "Knee.L"],
	"ankle_L": ["Foot.L", "Ankle.L"],
	"thigh_R": ["Thigh.R", "UpperLeg.R", "Upper Leg.R", "Leg.R"],
	"knee_R": ["Calf.R", "Shin.R", "LowerLeg.R", "Lower Leg.R", "Knee.R"],
	"ankle_R": ["Foot.R", "Ankle.R"],
}


func _init() -> void:
	for job in JOBS:
		var packed: PackedScene = load(job["fbx"])
		if packed == null:
			print("FBX %s: load failed" % job["fbx"])
			continue
		var inst: Node3D = packed.instantiate()
		get_root().add_child(inst)

		# The FBX's own materials have no image; the texture sits beside it.
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = load(job["tex"])
		mat.roughness = float(job["roughness"])
		mat.metallic_specular = 0.25
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		var body := 0
		for mi in _meshes(inst):
			if "outline" in String(mi.name).to_lower():
				continue
			var mesh: Mesh = mi.mesh.duplicate()
			for surface in mesh.get_surface_count():
				mesh.surface_set_material(surface, mat)
			mi.mesh = mesh
			body += 1

		var legs := _rehang_feet(inst)
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var err := doc.append_from_scene(inst, state)
		if err == OK:
			err = doc.write_to_filesystem(state, ProjectSettings.globalize_path(job["out"]))
		var sidecar_err := _write_sidecar(inst, job["out"])
		print("FBX %s -> %s meshes=%d legs=%d err=%d sidecar=%d size=%d" % [job["fbx"].get_file(),
			job["out"].get_file(), body, legs, err, sidecar_err,
			FileAccess.get_file_as_bytes(job["out"]).size()])
		inst.queue_free()
	quit()


## Feet hang off root-level IK handles in the source rigs. glTF carries no IK
## constraint, so the handle never moves and the feet stay planted while the
## shins bend. Re-parent each foot to its knee, keeping it in the same place, so
## rotating the leg carries the foot with it. Bone order and rest positions stay
## as they were, so the skin's bind poses remain valid.
func _rehang_feet(inst: Node3D) -> int:
	var skeleton: Skeleton3D = null
	for node in _nodes(inst):
		if node is Skeleton3D:
			skeleton = node
			break
	if skeleton == null:
		return 0
	# The FBX still names bones "Foot.L"; match the way the importer will.
	var by_key := {}
	for i in skeleton.get_bone_count():
		by_key[_normalise(skeleton.get_bone_name(i))] = i
	var moved := 0
	for side in ["L", "R"]:
		var foot: int = by_key.get("Foot_" + side, -1)
		var knee: int = by_key.get("Calf_" + side, -1)
		if foot < 0 or knee < 0 or skeleton.get_bone_parent(foot) == knee:
			continue
		var world := skeleton.get_bone_global_rest(foot)
		var local := skeleton.get_bone_global_rest(knee).affine_inverse() * world
		skeleton.set_bone_parent(foot, knee)
		# Rest *and* pose: the exporter writes the bone's pose, so setting only
		# the rest would leave the foot sitting on the knee (a zero-length shin).
		skeleton.set_bone_rest(foot, local)
		skeleton.set_bone_pose_position(foot, local.origin)
		skeleton.set_bone_pose_rotation(foot, local.basis.get_rotation_quaternion())
		skeleton.set_bone_pose_scale(foot, local.basis.get_scale())
		moved += 1
	return moved


## The part map and mesh extent MmdRig reads from <glb>.rig.json.
func _write_sidecar(inst: Node3D, out_path: String) -> int:
	var skeleton: Skeleton3D = null
	for node in _nodes(inst):
		if node is Skeleton3D:
			skeleton = node
			break
	if skeleton == null:
		return FAILED

	var names := {}
	for i in skeleton.get_bone_count():
		names[_normalise(skeleton.get_bone_name(i))] = skeleton.get_bone_name(i)

	var parts := {}
	var used := {}
	var parts_order := PARTS.keys()
	for part in parts_order:
		var picked: Variant = null
		for candidate in PARTS[part]:
			var key := _normalise(candidate)
			if names.has(key) and not used.has(key):
				picked = key
				used[key] = true
				break
		parts[part] = picked
	parts["root"] = parts.get("hips")

	var box := _model_aabb(inst)

	var bones := []
	for i in skeleton.get_bone_count():
		bones.append({
			"name": skeleton.get_bone_name(i),
			"parent": null,
			"rest": [0.0, 0.0, 0.0],
			"deforms": false,
			"inherit": null,
		})
	var data := {
		"source": out_path.get_file(),
		"bone_count": skeleton.get_bone_count(),
		"min_y": box.position.y,
		"max_y": box.end.y,
		"parts": parts,
		"bones": bones,
	}
	var file := FileAccess.open(out_path.get_basename() + ".rig.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(data, " ", false, true))
	file.close()
	var mapped := 0
	for part in parts:
		if parts[part] != null:
			mapped += 1
	print("  bones=%d mapped=%d/%d parts=%s" % [skeleton.get_bone_count(), mapped,
		parts.size(), str(parts)])
	return OK


## Mesh bounds in the scene root's space. Composed by hand: this runs before the
## tree exists, so global transforms are not available yet.
func _model_aabb(root: Node3D) -> AABB:
	var box := AABB()
	var started := false
	var stack: Array = [[root, root.transform]]
	while not stack.is_empty():
		var entry: Array = stack.pop_back()
		var node: Node = entry[0]
		var xform: Transform3D = entry[1]
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			var bounds: AABB = xform * (node as MeshInstance3D).get_aabb()
			box = bounds if not started else box.merge(bounds)
			started = true
		for child in node.get_children():
			var child_xform := xform
			if child is Node3D:
				child_xform = xform * (child as Node3D).transform
			stack.append([child, child_xform])
	return box


## "Uppearm.L" -> "Uppearm_L", the name the glTF importer records.
static func _normalise(name: String) -> String:
	return name.replace(".", "_").replace(" ", "_").replace("-", "_")


func _meshes(node: Node) -> Array:
	var out := []
	if node is MeshInstance3D:
		out.append(node)
	for child in node.get_children():
		out.append_array(_meshes(child))
	return out


func _nodes(node: Node) -> Array:
	var out := [node]
	for child in node.get_children():
		out.append_array(_nodes(child))
	return out
