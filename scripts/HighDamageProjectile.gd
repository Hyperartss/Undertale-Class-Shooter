extends BaseProjectile
class_name HighDamageProjectile

@export var explosion_radius: float = 3.0
@export var explosion_damage: float = 0.0  # 0 = no explosion
@export var explosion_scene: PackedScene

func _on_area_entered(area: Area3D) -> void:
	super._on_area_entered(area)
	
	# Check if we hit something that should trigger explosion
	if explosion_damage > 0.0 and explosion_radius > 0.0:
		_explode()

func _on_world_hit() -> void:
	if explosion_damage > 0.0 and explosion_radius > 0.0:
		_explode()

func _explode() -> void:
	var space_state = get_world_3d().direct_space_state
	var query = PhysicsShapeQueryParameters3D.new()
	query.shape = SphereShape3D.new()
	query.transform = Transform3D.IDENTITY.translated(global_position)
	query.shape.radius = explosion_radius
	query.collision_mask = 1 << 1
	query.collide_with_areas = true
	query.collide_with_bodies = false
	var src = source_entity if is_instance_valid(source_entity) else null
	
	var results = space_state.intersect_shape(query)
	for result in results:
		var entity = result.collider.get_parent() if result.collider != null else null
		if entity == null or entity == src or entity.get("is_dead") == null or entity.is_dead:
			continue
		entity.take_damage(explosion_damage, src)
	
	if explosion_scene and is_inside_tree():
		var effect = explosion_scene.instantiate()
		effect.add_to_group(&"transient_fx")
		get_tree().current_scene.add_child(effect)
		effect.global_position = global_position