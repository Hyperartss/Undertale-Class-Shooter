extends Area3D
class_name BaseProjectile

@export var speed: float = 50.0
@export var damage: float = 25.0
@export var max_range: float = 50.0
@export var lifetime: float = 5.0
@export var pierce_count: int = 0
@export var hit_effect_scene: PackedScene
@export var trail_effect_scene: PackedScene

var direction: Vector3 = Vector3.FORWARD
var source_entity = null
var distance_traveled: float = 0.0
var time_alive: float = 0.0
var hits: Array[RID] = []

@onready var collision_shape: CollisionShape3D = get_node("CollisionShape")
@onready var mesh_instance: MeshInstance3D = get_node("MeshInstance")

func initialize(dir: Vector3, spd: float, dmg: float, owner_entity, range: float) -> void:
	direction = dir.normalized()
	speed = spd
	damage = dmg
	source_entity = owner_entity
	max_range = range

	# Orient mesh (needs the node in the tree; look_at errors otherwise).
	if is_inside_tree() and mesh_instance:
		mesh_instance.look_at(mesh_instance.global_position + direction, Vector3.UP)
	
	# Trail effect
	if trail_effect_scene:
		var trail = trail_effect_scene.instantiate()
		add_child(trail)
	
	# Projectiles live on the projectile layer and detect world + hitboxes.
	# See the LAYER_* constants in CombatEntity.gd.
	collision_layer = 1 << 2          # projectile
	collision_mask = (1 << 0) | (1 << 1)  # world + entity_hitbox
	
	if not area_entered.is_connected(_on_area_entered):
		area_entered.connect(_on_area_entered)
	# World geometry is StaticBody3D, which only body_entered reports. Without
	# this, shots sailed straight through walls.
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)

func _physics_process(delta: float) -> void:
	if time_alive >= lifetime or distance_traveled >= max_range:
		queue_free()
		return
	
	var move_delta = direction * speed * delta
	global_position += move_delta
	distance_traveled += move_delta.length()
	time_alive += delta

## Recolours the shot (mesh + glow) for fighters with their own colour.
func set_tint(color: Color) -> void:
	if mesh_instance == null:
		mesh_instance = get_node_or_null(^"MeshInstance")
	if mesh_instance != null and mesh_instance.material_override is StandardMaterial3D:
		var mat := (mesh_instance.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
		mat.albedo_color = color
		mat.emission = color
		mesh_instance.material_override = mat

func _on_body_entered(body: Node3D) -> void:
	# Characters are on the world layer too; their hitbox areas handle hits.
	if body is CharacterBody3D:
		return
	_spawn_hit_effect(global_position)
	_on_world_hit()
	queue_free()

## Hook for subclasses (explosions).
func _on_world_hit() -> void:
	pass

func _on_area_entered(area: Area3D) -> void:
	if area.get_rid() in hits:
		return
	
	if is_instance_valid(source_entity) and area == source_entity.hitbox_area:
		return  # Don't hit owner
	if not is_instance_valid(source_entity):
		source_entity = null
	
	var entity = area.get_parent()
	if entity != null and entity.get("is_dead") != null:
		if entity.is_dead:
			return
		
		hits.append(area.get_rid())
		entity.take_damage(damage, source_entity)
		_spawn_hit_effect(global_position)
		
		pierce_count -= 1
		if pierce_count < 0:
			queue_free()
	else:
		# Hit world geometry
		_spawn_hit_effect(global_position)
		queue_free()

func _spawn_hit_effect(position: Vector3) -> void:
	if hit_effect_scene and is_inside_tree():
		var effect = hit_effect_scene.instantiate()
		effect.add_to_group(&"transient_fx")
		get_tree().current_scene.add_child(effect)
		effect.global_position = position