extends Node3D
class_name ChargedBeam

@export var damage_per_second: float = 80.0
@export var duration: float = 2.0
@export var range: float = 40.0
@export var beam_width: float = 1.5
@export var beam_color: Color = Color(0.3, 0.7, 1.0, 1.0)
@export var beam_scene: PackedScene
@export var hit_effect_scene: PackedScene

var source_entity = null
## While set, the beam stays on this caster's chest and tracks its aim (the
## player sweeps Megalovania across the room); bots leave it fixed.
var follow = null
## While set, the beam rides this node instead (Mettaton NEO's arm cannon):
## it starts at the node and fires down its -Z, so it sweeps wherever the
## cannon points. The beam ends when the node goes away.
var muzzle: Node3D = null
var time_alive: float = 0.0
var beam_visual: Node3D = null
var tick_timer: float = 0.0
const TICK_INTERVAL = 0.1

func initialize(dps: float, dur: float, rng: float, owner_entity) -> void:
	damage_per_second = dps
	duration = dur
	range = rng
	source_entity = owner_entity
	
	# Create beam visual
	# The scene's placeholder 1 m cylinder sat centred on the muzzle; the
	# default beam below replaces it.
	for n in [&"BeamMesh", &"BeamParticles"]:
		var old := get_node_or_null(NodePath(n))
		if old != null:
			old.queue_free()
	if beam_scene:
		beam_visual = beam_scene.instantiate()
		add_child(beam_visual)
		_update_beam_visual()
	else:
		_create_default_beam()

func _physics_process(delta: float) -> void:
	time_alive += delta
	tick_timer += delta
	if muzzle != null:
		if not is_instance_valid(muzzle) or not muzzle.is_inside_tree():
			queue_free()
			return
		global_transform = Transform3D(muzzle.global_basis.orthonormalized(), muzzle.global_position)
	elif follow != null and is_instance_valid(follow) and not follow.is_dead:
		global_position = follow.global_position + Vector3.UP * 1.25
		if follow.has_method(&"get_aim_direction"):
			var dir: Vector3 = follow.get_aim_direction()
			global_position += dir * 0.7
			look_at(global_position + dir)
	elif follow != null:
		queue_free()
		return
	
	_update_beam_visual()
	_damage_tick(delta)
	
	if time_alive >= duration:
		queue_free()

func _update_beam_visual() -> void:
	if _core != null:
		_layout_beam()
	if not beam_visual:
		return
	# Scale beam to range
	if beam_visual is MeshInstance3D:
		beam_visual.scale = Vector3(beam_width, beam_width, range)
	elif beam_visual is GPUParticles3D:
		# Stretch the mote stream along the beam by scaling the emitter.
		beam_visual.scale = Vector3(1.0, 1.0, range)
		var proc = beam_visual.process_material
		if proc is ShaderMaterial:
			proc.set_shader_parameter(&"color", beam_color)

func _damage_tick(delta: float) -> void:
	if tick_timer < TICK_INTERVAL:
		return
	tick_timer = 0.0
	
	var src = source_entity if is_instance_valid(source_entity) else null
	var space_state = get_world_3d().direct_space_state
	# A thick beam: sweep a sphere down its length rather than a thin ray, and
	# stop it at the first wall.
	var from := global_position
	var to := global_position + -global_basis.z * range
	var wall_q := PhysicsRayQueryParameters3D.create(from, to)
	wall_q.collision_mask = 1
	if src:
		wall_q.exclude = [src.get_rid()]
	var wall := space_state.intersect_ray(wall_q)
	var length := range
	if not wall.is_empty() and not (wall.collider is CharacterBody3D):
		length = from.distance_to(wall.position)
	_visible_length = length
	var query := PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(beam_width, beam_width, length)
	query.shape = box
	query.transform = Transform3D(global_basis, from + -global_basis.z * length * 0.5)
	query.collision_mask = 1 << 1
	query.collide_with_areas = true
	query.collide_with_bodies = false
	for r in space_state.intersect_shape(query, 16):
		var entity = r.collider.get_parent() if r.collider != null else null
		if entity == null or entity == src or entity.get("is_dead") == null or entity.is_dead:
			continue
		entity.take_damage(damage_per_second * TICK_INTERVAL, src)

var _visible_length: float = 0.0
var _core: MeshInstance3D = null
var _glow: MeshInstance3D = null

func _create_default_beam() -> void:
	_visible_length = range
	# Bright white core inside a coloured glow, like a Gaster Blaster.
	_core = _beam_cylinder(beam_width * 0.22, Color(1, 1, 1, 0.95))
	_glow = _beam_cylinder(beam_width * 0.5, Color(beam_color.r, beam_color.g, beam_color.b, 0.45))
	var light := OmniLight3D.new()
	light.light_color = beam_color
	light.light_energy = 2.0
	light.omni_range = 6.0
	add_child(light)
	beam_visual = null
	_layout_beam()

func _beam_cylinder(radius: float, color: Color) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.height = 1.0
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.radial_segments = 12
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.transparency = StandardMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = StandardMaterial3D.CULL_DISABLED
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.rotation.x = PI / 2
	add_child(mi)
	return mi

## Stretches the cylinders from the muzzle to the end of the beam (the
## cylinder used to be centred on the muzzle, so half of it shot backwards).
func _layout_beam() -> void:
	var pulse := 1.0 + sin(time_alive * 30.0) * 0.08
	var grow := clampf(time_alive / 0.12, 0.15, 1.0)
	var fade := clampf((duration - time_alive) / 0.2, 0.0, 1.0)
	for mi in [_core, _glow]:
		if mi == null:
			continue
		mi.scale = Vector3(pulse * grow * fade, maxf(_visible_length, 0.1), pulse * grow * fade)
		mi.position = Vector3(0, 0, -_visible_length * 0.5)