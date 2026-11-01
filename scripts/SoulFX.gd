extends RefCounted
class_name SoulFX

## Small Undertale-flavoured visual effects built entirely in code:
##   shatter() - the SOUL breaks in two, then bursts into shards (on death)
##   ring()    - an expanding coloured ring on the floor (casts, heals)
##   heart_mesh() - a flat heart, shared by the HUD-less 3D effects
##
## Everything here self-frees; callers only pass a node that is inside the
## tree so the effect can find the current scene.

static var _heart: ArrayMesh = null
static var _halves: Array[ArrayMesh] = []

static func _heart_point(t: float) -> Vector2:
	var x := 16.0 * pow(sin(t), 3)
	var y := 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
	return Vector2(x, y) / 34.0

static func _fan(points: PackedVector2Array, centre: Vector2) -> ArrayMesh:
	var verts := PackedVector3Array()
	for i in points.size():
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		verts.append(Vector3(centre.x, centre.y, 0))
		verts.append(Vector3(a.x, a.y, 0))
		verts.append(Vector3(b.x, b.y, 0))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## A heart ~0.95 m wide, in the XY plane.
static func heart_mesh() -> ArrayMesh:
	if _heart == null:
		var pts := PackedVector2Array()
		for i in 48:
			pts.append(_heart_point(float(i) / 48.0 * TAU))
		_heart = _fan(pts, Vector2(0, -0.1))
	return _heart

static func _half_meshes() -> Array[ArrayMesh]:
	if _halves.is_empty():
		for side in [0, 1]:
			var pts := PackedVector2Array()
			for i in 25:
				var t := float(i) / 24.0 * PI + (PI if side == 1 else 0.0)
				pts.append(_heart_point(t))
			var cx := 0.15 if side == 0 else -0.15
			_halves.append(_fan(pts, Vector2(cx, -0.12)))
	return _halves

static func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	mat.no_depth_test = false
	return mat

static func _scene_of(node: Node) -> Node:
	if node == null or not node.is_inside_tree():
		return null
	return node.get_tree().current_scene

## The SOUL pops, cracks in two, then bursts into shards.
static func shatter(from: Node, pos: Vector3, color: Color) -> void:
	var scene := _scene_of(from)
	if scene == null:
		return
	var root := Node3D.new()
	root.name = "SoulShatter"
	root.add_to_group(&"transient_fx")
	scene.add_child(root)
	root.global_position = pos

	var mat := _material(color)
	var whole := MeshInstance3D.new()
	whole.mesh = heart_mesh()
	whole.material_override = mat
	whole.scale = Vector3.ONE * 0.5
	root.add_child(whole)

	var halves: Array[MeshInstance3D] = []
	for i in 2:
		var h := MeshInstance3D.new()
		h.mesh = _half_meshes()[i]
		h.material_override = mat
		h.visible = false
		h.scale = Vector3.ONE * 0.85
		root.add_child(h)
		halves.append(h)

	var tw := root.create_tween()
	tw.tween_property(whole, "scale", Vector3.ONE * 0.85, 0.12).set_trans(Tween.TRANS_BACK)
	tw.tween_interval(0.25)
	tw.tween_callback(func() -> void:
		whole.visible = false
		for h in halves:
			h.visible = true
		AudioManager.blip("hurt", -14.0))
	tw.tween_property(halves[0], "position", Vector3(0.18, -0.05, 0), 0.2)
	tw.parallel().tween_property(halves[1], "position", Vector3(-0.18, -0.05, 0), 0.2)
	tw.tween_interval(0.2)
	tw.tween_callback(func() -> void:
		for h in halves:
			h.visible = false
		_burst(root, color))
	tw.tween_interval(1.4)
	tw.tween_callback(root.queue_free)

static func _burst(root: Node3D, color: Color) -> void:
	var p := GPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = 10
	p.lifetime = 1.2
	var proc := ParticleProcessMaterial.new()
	proc.direction = Vector3(0, 1, 0)
	proc.spread = 180.0
	proc.initial_velocity_min = 3.0
	proc.initial_velocity_max = 6.0
	proc.gravity = Vector3(0, -14, 0)
	proc.angular_velocity_min = -400
	proc.angular_velocity_max = 400
	proc.scale_min = 0.6
	proc.scale_max = 1.0
	p.process_material = proc
	var quad := QuadMesh.new()
	quad.size = Vector2(0.14, 0.18)
	quad.material = _material(color)
	p.draw_pass_1 = quad
	root.add_child(p)
	p.emitting = true

## An expanding flat ring on the floor, for casts and heals.
static func ring(from: Node, pos: Vector3, color: Color, radius: float = 2.0) -> void:
	var scene := _scene_of(from)
	if scene == null:
		return
	var torus := TorusMesh.new()
	torus.inner_radius = 0.85
	torus.outer_radius = 1.0
	torus.rings = 24
	torus.ring_segments = 4
	var mi := MeshInstance3D.new()
	mi.mesh = torus
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	mi.material_override = mat
	mi.add_to_group(&"transient_fx")
	scene.add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3(0.3, 0.05, 0.3)
	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", Vector3(radius, 0.05, radius), 0.35).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 0.45)
	tw.tween_callback(mi.queue_free)
