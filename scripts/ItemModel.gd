class_name ItemModel
extends RefCounted

## Builds a weapon/prop model as a node whose longest axis lies along -Z, the
## direction projectiles fly and melee swings face. Imported props have no
## consistent authoring axis (the spear stands up, the knives lie along Z) and
## no consistent scale, so both are measured from the vertices here.


## Returns a holder with [param model] inside, or null when the model has no
## geometry. [param length] > 0 stretches the longest axis to that many metres;
## 0 keeps the size it was authored at.
static func build(model: PackedScene, length: float = 0.0) -> Node3D:
	if model == null:
		return null
	var inst: Node3D = model.instantiate()
	if inst == null:
		return null
	var box := _aabb(inst, Transform3D.IDENTITY)
	if box.size.length() <= 0.001:
		inst.queue_free()
		return null
	var longest := 0
	if box.size.y > box.size[longest]:
		longest = 1
	if box.size.z > box.size[longest]:
		longest = 2
	var axis: Vector3 = [Vector3.RIGHT, Vector3.UP, Vector3.BACK][longest]
	var holder := Node3D.new()
	var s := 1.0
	if length > 0.0:
		s = length / maxf(box.size[longest], 0.0001)
	holder.basis = Basis(Quaternion(axis, Vector3.FORWARD)).scaled(Vector3.ONE * s)
	# Which local axis the model is long on, so a projectile can roll it around
	# its own length without tipping it out of its flight path.
	holder.set_meta(&"long_axis", axis)
	holder.position = -(holder.basis * box.get_center())
	holder.add_child(inst)
	return holder


## Bounds of an already-built node in its parent's space.
static func bounds(n: Node3D) -> AABB:
	return _aabb(n, Transform3D.IDENTITY)


static func _aabb(node: Node, parent_xform: Transform3D) -> AABB:
	var xform := parent_xform
	if node is Node3D:
		xform = parent_xform * (node as Node3D).transform
	var out := AABB()
	var has := false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		out = _mesh_bounds(node as MeshInstance3D, xform)
		has = true
	for child in node.get_children():
		var sub := _aabb(child, xform)
		if sub.size.length() <= 0.0:
			continue
		out = sub if not has else out.merge(sub)
		has = true
	return out


## True geometry bounds. [method MeshInstance3D.get_aabb] is unreliable for
## imported props (it can report padding well past the visible mesh), so this
## walks the surface vertices.
static func _mesh_bounds(mi: MeshInstance3D, xform: Transform3D) -> AABB:
	var mesh := mi.mesh
	var out := AABB()
	var has := false
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		if arrays.is_empty():
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for v in verts:
			var p := xform * v
			if not has:
				out = AABB(p, Vector3.ZERO)
				has = true
			else:
				out = out.expand(p)
	return out
