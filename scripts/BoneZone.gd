extends Area3D
class_name BoneZone

## A damage-over-time zone on the floor: Papyrus's bones, Toriel's fire ring,
## Flowey's vines, Asriel's lightning... The look is driven by [member zone_color].

@export var damage_per_second: float = 20.0
@export var duration: float = 3.0
@export var radius: float = 6.0
@export var visual_scene: PackedScene
## Colour of the zone. The default is Papyrus's bone white.
@export var zone_color: Color = Color(1.0, 0.95, 0.85, 1.0)

var source_entity = null
var time_alive: float = 0.0
var tick_timer: float = 0.0
const TICK_INTERVAL = 0.5
var visual: Node3D = null
var _disc_mat: StandardMaterial3D = null

func initialize(dps: float, dur: float, rad: float, owner_entity) -> void:
	damage_per_second = dps
	duration = dur
	radius = rad
	source_entity = owner_entity

	collision_layer = 0
	collision_mask = 1 << 1  # Hitboxes only

	var sphere = SphereShape3D.new()
	sphere.radius = radius
	var shape = CollisionShape3D.new()
	shape.shape = sphere
	add_child(shape)

	# The scene's placeholder particle node never had a mesh to draw.
	var old := get_node_or_null(^"ZoneParticles")
	if old != null:
		old.queue_free()
	if visual_scene:
		visual = visual_scene.instantiate()
		add_child(visual)
	else:
		_create_default_visual()
	# First tick lands straight away.
	tick_timer = TICK_INTERVAL

func _physics_process(delta: float) -> void:
	time_alive += delta
	tick_timer += delta

	if tick_timer >= TICK_INTERVAL:
		tick_timer = 0.0
		_damage_tick()

	if _disc_mat != null:
		var fade := clampf((duration - time_alive) / 0.4, 0.0, 1.0)
		_disc_mat.albedo_color.a = 0.28 * fade + sin(time_alive * 8.0) * 0.04

	if time_alive >= duration:
		queue_free()

func _damage_tick() -> void:
	if not is_inside_tree():
		return
	var src = source_entity if is_instance_valid(source_entity) else null
	var space_state = get_world_3d().direct_space_state
	var query = PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	query.shape = sphere
	query.transform = global_transform
	query.collision_mask = 1 << 1
	# Hitboxes are Area3Ds: without this the query only saw bodies and the
	# zone almost never hurt anyone after the first touch.
	query.collide_with_areas = true
	query.collide_with_bodies = false

	for result in space_state.intersect_shape(query, 32):
		var area = result.collider
		var entity = area.get_parent() if area != null else null
		if entity == null or entity == src or entity.get("is_dead") == null or entity.is_dead:
			continue
		entity.take_damage(damage_per_second * TICK_INTERVAL, src)

func _create_default_visual() -> void:
	visual = Node3D.new()
	add_child(visual)

	# A translucent disc marking the danger area.
	var disc := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.06
	cyl.radial_segments = 32
	disc.mesh = cyl
	_disc_mat = StandardMaterial3D.new()
	_disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_disc_mat.albedo_color = Color(zone_color.r, zone_color.g, zone_color.b, 0.28)
	disc.material_override = _disc_mat
	disc.position.y = 0.05
	visual.add_child(disc)

	# A bright rim.
	var rim := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = radius - 0.15
	torus.outer_radius = radius
	torus.rings = 32
	torus.ring_segments = 4
	rim.mesh = torus
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.albedo_color = zone_color
	rim.material_override = rim_mat
	rim.scale = Vector3(1, 0.3, 1)
	rim.position.y = 0.08
	visual.add_child(rim)

	# Bones (or sparks) jutting up and down across the zone.
	var p := GPUParticles3D.new()
	p.amount = int(clampf(radius * radius * 2.0, 20, 120))
	p.lifetime = 0.8
	p.local_coords = true
	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	proc.emission_ring_radius = radius * 0.95
	proc.emission_ring_inner_radius = 0.0
	proc.emission_ring_height = 0.1
	proc.emission_ring_axis = Vector3.UP
	proc.direction = Vector3(0, 1, 0)
	proc.spread = 5.0
	proc.initial_velocity_min = 2.0
	proc.initial_velocity_max = 3.5
	proc.gravity = Vector3(0, -9, 0)
	p.process_material = proc
	var bone := BoxMesh.new()
	bone.size = Vector3(0.12, 0.7, 0.12)
	var bone_mat := StandardMaterial3D.new()
	bone_mat.albedo_color = zone_color
	bone_mat.emission_enabled = true
	bone_mat.emission = zone_color
	bone_mat.emission_energy_multiplier = 0.6
	bone.material = bone_mat
	p.draw_pass_1 = bone
	visual.add_child(p)

	var light := OmniLight3D.new()
	light.light_color = zone_color
	light.light_energy = 1.0
	light.omni_range = radius + 2.0
	light.position.y = 1.0
	visual.add_child(light)
