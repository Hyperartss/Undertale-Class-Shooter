extends Area3D
class_name BaseProjectile

@export var speed: float = 50.0
@export var damage: float = 25.0
@export var max_range: float = 50.0
@export var lifetime: float = 5.0
@export var pierce_count: int = 0
## Status applied to whatever this hits: "karma", "burn", "root", "blue".
@export var hit_effect: StringName = &""
@export var hit_effect_value: float = 0.0
@export var hit_effect_scene: PackedScene
@export var trail_effect_scene: PackedScene
## Optional 3D model this shot flies as (a spear, a bone, a flame...). The glow
## sphere is hidden and the model is turned to point down the flight path.
@export var model_scene: PackedScene
## Metres the model is stretched to along its longest axis (0 = as authored).
@export var model_length: float = 0.0
## Roll of the model around its long (flight) axis, radians per second. The
## model still points along its flight direction; this only spins it, so a
## thrown bone tumbles without ever flying sideways.
@export var model_spin: float = 0.0

var direction: Vector3 = Vector3.FORWARD
## The built weapon model, when this shot flies as one (see ItemModel).
var _model_holder: Node3D = null
var source_entity = null
var distance_traveled: float = 0.0
var time_alive: float = 0.0
var hits: Array[RID] = []

@onready var collision_shape: CollisionShape3D = get_node("CollisionShape")
@onready var mesh_instance: MeshInstance3D = get_node("MeshInstance")

func _ready() -> void:
	if model_scene != null:
		_build_model()

## Swaps the glow sphere for the weapon model: longest axis along the flight
## direction (the mesh node is turned with look_at, so that is -Z) and centred
## on the projectile.
func _build_model() -> void:
	var holder := ItemModel.build(model_scene, model_length)
	if holder == null:
		return
	_model_holder = holder
	add_child(holder)
	if mesh_instance != null:
		mesh_instance.visible = false

func initialize(dir: Vector3, spd: float, dmg: float, owner_entity, range: float) -> void:
	direction = dir.normalized()
	speed = spd
	damage = dmg
	source_entity = owner_entity
	max_range = range

	# Point the whole shot down its flight path. Turning only the glow mesh
	# left a model (bone, spear, knife) at its authored world rotation, so it
	# flew sideways; the holder inherits this rotation instead.
	if is_inside_tree():
		var up := Vector3.UP
		if absf(direction.dot(Vector3.UP)) > 0.99:
			up = Vector3.RIGHT
		look_at(global_position + direction, up)
	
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

	if _model_holder != null and not is_zero_approx(model_spin):
		# Roll around the model's own long axis (ItemModel records which one),
		# so it spins in place instead of tipping off the flight path.
		var axis: Vector3 = _model_holder.get_meta(&"long_axis", Vector3.BACK)
		_model_holder.rotate_object_local(axis, model_spin * delta)

## Recolours the shot (mesh + glow) for fighters with their own colour. Models
## keep their own textures.
func set_tint(color: Color) -> void:
	if model_scene != null:
		return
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
	_embed()
	_spawn_hit_effect(global_position)
	_on_world_hit()
	queue_free()

## Undyne's spears stay in the wall they hit (see CombatEntity.embed_spear).
## Every shot asks; only her kit leaves anything behind, and only a wall holds
## one - the surface normal says whether this was a wall or a floor.
func _embed() -> void:
	if source_entity == null or not is_instance_valid(source_entity):
		return
	if source_entity.has_method(&"embed_spear"):
		source_entity.embed_spear(global_position, direction, model_scene, model_length,
			_surface_normal())

## Outward normal of the face this shot just hit. Shots move in straight steps,
## so a short ray back along the flight path finds the surface they landed on;
## with no hit to read, the flight direction stands in for it.
func _surface_normal() -> Vector3:
	if not is_inside_tree():
		return -direction
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(global_position - direction * 2.5,
			global_position + direction * 0.25)
	q.collision_mask = 1 << 0  # world (LAYER_WORLD in CombatEntity.gd)
	if source_entity != null and is_instance_valid(source_entity) and source_entity is CollisionObject3D:
		q.exclude = [source_entity.get_rid()]
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return -direction
	return hit.normal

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
		# Shots pass through teammates; free-for-all entities have team -1 and
		# take every hit.
		if is_instance_valid(source_entity) and source_entity.has_method(&"is_friend") \
				and source_entity.is_friend(entity):
			return
		# Asgore's trident spin bats projectiles away (and takes ownership).
		if entity.has_method(&"reflect_projectile") and entity.reflect_projectile(self):
			return
		
		hits.append(area.get_rid())
		if damage > 0.0:
			entity.take_damage(damage, source_entity)
		if hit_effect != &"" and entity.has_method(&"apply_hit_effect"):
			entity.apply_hit_effect(hit_effect, hit_effect_value, source_entity)
		_spawn_hit_effect(global_position)
		
		pierce_count -= 1
		if pierce_count < 0:
			queue_free()
	else:
		# Hit world geometry
		_embed()
		_spawn_hit_effect(global_position)
		queue_free()

func _spawn_hit_effect(position: Vector3) -> void:
	if hit_effect_scene and is_inside_tree():
		var effect = hit_effect_scene.instantiate()
		effect.add_to_group(&"transient_fx")
		get_tree().current_scene.add_child(effect)
		effect.global_position = position