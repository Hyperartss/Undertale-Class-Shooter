class_name PS1Model
extends Resource

## Bakes an unskinned low-poly character mesh into a PS1-style rigid-part rig.
##
## The characters are unskinned, so PS1-style rigid vertex animation is exactly
## the right technique: each vertex belongs to one body part, and that part is
## transformed as a rigid unit by a matrix the animator uploads every frame.
##
## Segmentation is done from geometry alone - no authored bone weights needed:
##
##   1. Collect every surface of the source (OBJ/DAE/GLTF all work).
##   2. Normalise each vertex's height within the model's bounds.
##   3. Assign it to a part by which band that height falls in:
##        top            -> HEAD
##        shoulder band  -> ARM_L / ARM_R (split on the X sign)
##        middle         -> TORSO
##        bottom         -> LEG_L / LEG_R (split on the X sign)
##   4. Write the part id into UV2.x for the shader to read, and compute a
##      pivot per part: limbs rotate about their top (the joint), head and
##      torso about their centroid.
##
## The bake runs once per distinct configuration and is cached in memory, so
## spawning many bots costs nothing after the first.

## Part ids are stored in UV2.x and consumed by CharacterAnimator.
enum Part { HEAD, TORSO, ARM_L, ARM_R, LEG_L, LEG_R }
const PART_COUNT := 6

## Source model: a bare Mesh (OBJ) or a PackedScene (GLTF/DAE) containing
## MeshInstance3D nodes.
@export var source_path: String = ""

## Uniform scale so the character ends up roughly `target_height` tall. Leave
## scale at 0 to use `auto_fit`.
@export var scale: float = 0.0
@export var auto_fit: bool = true
@export var target_height: float = 1.8

## Height of the model above the entity origin, after scaling.
@export var ground_offset: float = 0.0
## Rotate around Y (radians) if the source faces a different way.
@export var yaw: float = 0.0

## Band boundaries, as a fraction of model height (0 = feet, 1 = crown).
## Defaults are tuned for the chibi proportions of these models: the head is
## large and the legs are short.
@export var leg_max: float = 0.20
@export var arm_min: float = 0.33
@export var head_min: float = 0.44

## --- baked output (runtime only) ---
var mesh: ArrayMesh
var part_pivots: PackedVector3Array = PackedVector3Array()
## Albedo texture per mesh surface, so the animator can give each surface its own
## material instance and keep the source model's per-surface texturing.
var surface_textures: Array[Texture2D] = []

## Per-part meshes. The animator builds these into a node hierarchy of pivots
## rather than using a shader, which keeps the PS1-style rigid vertex animation
## with no custom vertex stage required.
var part_meshes: Array[ArrayMesh] = []

static var _cache: Dictionary = {}


static func clear_cache() -> void:
	_cache.clear()


static func _cache_key(m: PS1Model) -> String:
	return "%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
		m.source_path, m.scale, m.auto_fit, m.target_height,
		m.ground_offset, m.yaw, m.leg_max, m.arm_min, m.head_min,
	]


## Returns the shared baked rig, baking it on first request.
static func get_baked(model: PS1Model) -> PS1Model:
	var key := _cache_key(model)
	if _cache.has(key):
		return _cache[key]
	model._bake()
	_cache[key] = model
	return model


func bake() -> PS1Model:
	return get_baked(self)


func _bake() -> void:
	part_pivots = PackedVector3Array()
	part_pivots.resize(PART_COUNT)

	mesh = ArrayMesh.new()
	if source_path == "":
		push_error("[PS1Model] source_path is empty")
		return

	if not ResourceLoader.exists(source_path):
		# The source asset isn't in the project (yet). That's not fatal: the
		# class simply renders no body until the model is added back.
		return

	var res: Resource = load(source_path)
	if res == null:
		push_warning("[PS1Model] cannot load '%s'" % source_path)
		return

	var surfaces: Array[Dictionary] = []
	_collect_surfaces(res, surfaces)
	if surfaces.is_empty():
		push_warning("[PS1Model] '%s' contains no meshes" % source_path)
		return

	# --- Global bounds ---
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for s in surfaces:
		for v in (s["verts"] as PackedVector3Array):
			lo = lo.min(v)
			hi = hi.max(v)

	var height: float = maxf(hi.y - lo.y, 0.0001)
	var centre_x: float = (lo.x + hi.x) * 0.5

	var s_scale: float = scale
	if auto_fit and s_scale <= 0.0:
		s_scale = target_height / height

	# --- Per-part accumulators, in source space (pivots must match the mesh) ---
	var sum := PackedVector3Array()
	sum.resize(PART_COUNT)
	for p in range(PART_COUNT):
		sum[p] = Vector3.ZERO
	var counts := PackedInt32Array()
	counts.resize(PART_COUNT)
	counts.fill(0)

	# Limbs pivot about their joint, which sits at the TOP of the limb
	# (shoulder / hip), so track the maximum Y of each part.
	var top_y := PackedFloat32Array()
	top_y.resize(PART_COUNT)
	top_y.fill(-INF)

	# --- Rebuild each surface with UV2 = part id ---
	for s in surfaces:
		var verts: PackedVector3Array = s["verts"]
		var idx: PackedInt32Array = s["indices"]
		var uv2 := PackedVector2Array()
		uv2.resize(verts.size())

		for i in range(verts.size()):
			var v: Vector3 = verts[i]
			var t: float = (v.y - lo.y) / height
			var part := _classify(t, v.x, centre_x)

			uv2[i] = Vector2(float(part), 0.0)
			sum[part] += v
			top_y[part] = maxf(top_y[part], v.y)
			counts[part] += 1

		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_TEX_UV] = s["uv"]
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		if (s["normals"] as PackedVector3Array).size() == verts.size():
			arrays[Mesh.ARRAY_NORMAL] = s["normals"]
		if (s["tangents"] as PackedFloat32Array).size() == verts.size() * 4:
			arrays[Mesh.ARRAY_TANGENT] = s["tangents"]
		arrays[Mesh.ARRAY_INDEX] = idx
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

		# Keep the source material's albedo texture; the animator rebuilds the
		# material anyway (the PS1 shader replaces the source one).
		var src_mat: Material = s["material"]
		var tex: Texture2D = null
		if src_mat is StandardMaterial3D:
			tex = (src_mat as StandardMaterial3D).albedo_texture
		elif src_mat is ShaderMaterial:
			tex = (src_mat as ShaderMaterial).get_shader_parameter(&"albedo_tex") as Texture2D
		surface_textures.append(tex)

	# --- Pivots ---
	for p in range(PART_COUNT):
		if counts[p] == 0:
			part_pivots[p] = Vector3.ZERO
			continue
		var centroid: Vector3 = sum[p] / float(counts[p])
		match p:
			Part.HEAD, Part.TORSO:
				part_pivots[p] = centroid
			_:
				# Limbs rotate about the joint: the top of the limb, centred on
				# its own X/Z footprint.
				part_pivots[p] = Vector3(centroid.x, top_y[p], centroid.z)

	if counts[Part.HEAD] == 0:
		push_warning("[PS1Model] '%s': no head found - check head_min (%.2f)." % [source_path, head_min])

	# --- Split into one mesh per part, so each can hang off a pivot node ---
	part_meshes.clear()
	part_meshes.resize(PART_COUNT)
	for p in range(PART_COUNT):
		part_meshes[p] = ArrayMesh.new()

	for s in surfaces:
		var verts: PackedVector3Array = s["verts"]
		var idx: PackedInt32Array = s["indices"]
		var normals: PackedVector3Array = s["normals"]
		var uv: PackedVector2Array = s["uv"]
		var surface_mat: Material = s["material"]

		# Bucket this surface's triangles by the part their first vertex is in.
		var by_part := {}
		for p in range(PART_COUNT):
			if counts[p] > 0:
				by_part[p] = []
		for t in range(idx.size() / 3):
			var v0: int = idx[t * 3 + 0]
			var part: int = _classify((verts[v0].y - lo.y) / height, verts[v0].x, centre_x)
			if by_part.has(part):
				by_part[part].append([v0, idx[t * 3 + 1], idx[t * 3 + 2]])

		for p in by_part.keys():
			var tris: Array = by_part[p]
			if tris.is_empty():
				continue
			var used := {}
			var nverts := PackedVector3Array()
			var nuvs := PackedVector2Array()
			var nnorms := PackedVector3Array()
			var nidx := PackedInt32Array()
			for tri in tris:
				var new_tri := PackedInt32Array()
				for src_i in tri:
					if not used.has(src_i):
						used[src_i] = nverts.size()
						nverts.append(verts[src_i])
						nuvs.append(uv[src_i] if uv.size() == verts.size() else Vector2.ZERO)
						nnorms.append(normals[src_i] if normals.size() == verts.size() else Vector3.UP)
					new_tri.append(used[src_i])
				nidx.append(new_tri[0]); nidx.append(new_tri[1]); nidx.append(new_tri[2])

			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = nverts
			arrays[Mesh.ARRAY_TEX_UV] = nuvs
			arrays[Mesh.ARRAY_NORMAL] = nnorms
			arrays[Mesh.ARRAY_INDEX] = nidx
			part_meshes[p].add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			part_meshes[p].surface_set_material(part_meshes[p].get_surface_count() - 1, surface_mat)

	set_meta("fit_scale", s_scale)
	set_meta("fit_origin", lo * s_scale)
	set_meta("model_height", height * s_scale)


func _classify(t: float, x: float, centre_x: float) -> int:
	if t >= head_min:
		return Part.HEAD
	if t >= arm_min:
		return Part.ARM_L if x < centre_x else Part.ARM_R
	if t >= leg_max:
		return Part.TORSO
	return Part.LEG_L if x < centre_x else Part.LEG_R


func get_fit_scale() -> float:
	return float(get_meta("fit_scale", 1.0))


## Transform that maps the source mesh into entity space, feet on the origin.
func get_fit_transform() -> Transform3D:
	var s: float = get_fit_scale()
	var origin: Vector3 = get_meta("fit_origin", Vector3.ZERO)
	var basis := Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s))
	return Transform3D(basis, Vector3(-origin.x, ground_offset, -origin.z))


## Vertex count per part, for diagnostics and tests.
func get_part_counts() -> PackedInt32Array:
	var counts := PackedInt32Array()
	counts.resize(PART_COUNT)
	counts.fill(0)
	if mesh == null:
		return counts
	for surf in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(surf)
		var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		for u in uv2:
			var p := int(clampf(u.x, 0.0, float(PART_COUNT - 1)) + 0.5)
			if p >= 0 and p < PART_COUNT:
				counts[p] += 1
	return counts


func _collect_surfaces(res: Resource, out: Array[Dictionary]) -> void:
	if res is Mesh:
		_collect_from_mesh(res as Mesh, out)
	elif res is PackedScene:
		var inst = (res as PackedScene).instantiate()
		_walk(inst, out)
		inst.free()


func _walk(node: Node, out: Array[Dictionary]) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			_collect_from_mesh(mi.mesh, out)
	for c in node.get_children():
		_walk(c, out)


func _collect_from_mesh(src: Mesh, out: Array[Dictionary]) -> void:
	for s in src.get_surface_count():
		var arrays: Array = src.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue

		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			idx = PackedInt32Array()
			idx.resize(verts.size())
			for i in range(verts.size()):
				idx[i] = i

		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		if uv.size() != verts.size():
			uv = PackedVector2Array()
			uv.resize(verts.size())
			for i in range(verts.size()):
				uv[i] = Vector2.ZERO

		out.append({
			"verts": verts,
			"indices": idx,
			"uv": uv,
			"normals": arrays[Mesh.ARRAY_NORMAL],
			"tangents": arrays[Mesh.ARRAY_TANGENT],
			"material": src.surface_get_material(s),
		})