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

## Current scene for effects spawned from a bare world position.
static func _current_scene() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).current_scene
	return null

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
		AudioManager.play_if_present("res://assets/sounds/abilities/soul_break.wav", -8.0))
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

## A small cloud of billboard motes at the feet: footsteps and landings.
## Deliberately cheap (a handful of quads on one shared material).
static func puff(from_or_pos, color: Color, count: int = 5, size: float = 0.3) -> void:
	var scene := _scene_of(from_or_pos) if from_or_pos is Node else null
	if scene == null:
		scene = _current_scene()
	var pos: Vector3 = from_or_pos if from_or_pos is Vector3 else Vector3.ZERO
	if scene == null:
		return
	var root := Node3D.new()
	root.add_to_group(&"transient_fx")
	scene.add_child(root)
	root.global_position = pos
	var mat := _material(Color(color.r, color.g, color.b, 0.55))
	for i in count:
		var quad := QuadMesh.new()
		quad.size = Vector2(size, size)
		quad.material = mat
		var mi := MeshInstance3D.new()
		mi.mesh = quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		mi.position = Vector3(randf_range(-0.25, 0.25), 0.05, randf_range(-0.25, 0.25))
		var tw := mi.create_tween()
		var out := mi.position + Vector3(randf_range(-0.5, 0.5), randf_range(0.15, 0.55), randf_range(-0.5, 0.5))
		tw.tween_property(mi, "position", out, randf_range(0.3, 0.5)).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(mi, "transparency", 1.0, randf_range(0.3, 0.5))
	var life := Timer.new()
	life.wait_time = 0.6
	life.one_shot = true
	life.autostart = true
	life.timeout.connect(root.queue_free)
	root.add_child(life)

## A sharp little burst where a hit lands. Reads as contact without the cost of
## a full particle system per hit.
static func impact(from_or_pos, color: Color) -> void:
	var scene := _scene_of(from_or_pos) if from_or_pos is Node else null
	if scene == null:
		scene = _current_scene()
	var pos: Vector3 = from_or_pos if from_or_pos is Vector3 else Vector3.ZERO
	if scene == null:
		return
	var root := Node3D.new()
	root.add_to_group(&"transient_fx")
	scene.add_child(root)
	root.global_position = pos
	var mat := _material(Color(1.0, 0.95, 0.75, 0.95))
	var accent := _material(Color(color.r, color.g, color.b, 0.9))
	for i in 6:
		var quad := QuadMesh.new()
		quad.size = Vector2(0.16, 0.16)
		quad.material = accent if i % 2 == 0 else mat
		var mi := MeshInstance3D.new()
		mi.mesh = quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		var angle := TAU * float(i) / 6.0 + randf_range(-0.3, 0.3)
		var out := Vector3(sin(angle), randf_range(0.1, 0.7), cos(angle)) * randf_range(0.5, 1.1)
		var tw := mi.create_tween()
		tw.tween_property(mi, "position", out, 0.22).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(mi, "transparency", 1.0, 0.22)
	var life := Timer.new()
	life.wait_time = 0.3
	life.one_shot = true
	life.autostart = true
	life.timeout.connect(root.queue_free)
	root.add_child(life)

## A fading streak along the dash path, so a blink or chainsaw dash has
## direction and length instead of just a position change.
static func streak(from: Node, pos: Vector3, dir: Vector3, color: Color, length: float) -> void:
	var scene := _scene_of(from)
	if scene == null:
		return
	dir.y = 0.0
	if dir.length() < 0.01:
		return
	dir = dir.normalized()
	var box := BoxMesh.new()
	box.size = Vector3(0.18, 0.08, maxf(length, 1.0))
	var mat := _material(Color(color.r, color.g, color.b, 0.45))
	box.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = box
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.add_to_group(&"transient_fx")
	scene.add_child(mi)
	mi.global_position = pos + dir * maxf(length, 1.0) * 0.5
	mi.look_at(mi.global_position + dir, Vector3.UP)
	var tw := mi.create_tween()
	tw.tween_property(mi, "transparency", 1.0, 0.3).set_ease(Tween.EASE_OUT)
	tw.tween_callback(mi.queue_free)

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
