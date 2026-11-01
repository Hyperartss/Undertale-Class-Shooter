extends Area3D

## Quake-style launch pad. Any combatant that steps on it is thrown on a
## ballistic arc that lands on [member target]; the arc peaks
## [member apex_height] metres above the higher of the two ends.
##
## The launch velocity is solved per body at the moment of contact, using that
## fighter's own gravity scale, so light (Sans) and heavy (Asgore) fighters
## land on the same spot. Placed by tools/build_maps.py.

## Landing point, in world space.
@export var target: Vector3 = Vector3.ZERO
## Height of the arc above the higher end, in metres.
@export var apex_height: float = 3.0
## Glow colour of the pad.
@export var color: Color = Color(1.0, 0.85, 0.2, 1.0)

## instance id -> msec of last launch, so one step doesn't fire twice.
var _recent: Dictionary = {}
var _ring: MeshInstance3D = null
var _time: float = 0.0

func _ready() -> void:
	add_to_group(&"jump_pads")
	collision_layer = 0
	collision_mask = 1  # character bodies live on the world layer
	monitoring = true
	monitorable = false

	var shape := CylinderShape3D.new()
	shape.radius = 1.1
	shape.height = 0.8
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0, 0.4, 0)
	add_child(col)

	_build_visual()
	body_entered.connect(_on_body_entered)

func _build_visual() -> void:
	var base := MeshInstance3D.new()
	var base_mesh := CylinderMesh.new()
	base_mesh.top_radius = 1.25
	base_mesh.bottom_radius = 1.4
	base_mesh.height = 0.16
	base_mesh.radial_segments = 16
	base.mesh = base_mesh
	var base_mat := StandardMaterial3D.new()
	base_mat.albedo_color = Color(0.08, 0.08, 0.1, 1.0)
	base.material_override = base_mat
	base.position = Vector3(0, 0.08, 0)
	add_child(base)

	_ring = MeshInstance3D.new()
	var ring_mesh := CylinderMesh.new()
	ring_mesh.top_radius = 0.95
	ring_mesh.bottom_radius = 0.95
	ring_mesh.height = 0.04
	ring_mesh.radial_segments = 16
	_ring.mesh = ring_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 2.5
	_ring.material_override = mat
	_ring.position = Vector3(0, 0.18, 0)
	add_child(_ring)

	# A little chevron so the pad reads as "this goes somewhere".
	var arrow := MeshInstance3D.new()
	var arrow_mesh := PrismMesh.new()
	arrow_mesh.size = Vector3(0.9, 0.5, 0.08)
	arrow.mesh = arrow_mesh
	arrow.material_override = mat
	arrow.position = Vector3(0, 0.75, 0)
	arrow.name = "Arrow"
	add_child(arrow)
	var flat := Vector3(target.x - global_position.x, 0, target.z - global_position.z) if is_inside_tree() else Vector3.ZERO
	if flat.length() > 0.1:
		arrow.rotation.y = atan2(flat.x, flat.z)

	var light := OmniLight3D.new()
	light.light_color = color
	light.light_energy = 1.2
	light.omni_range = 4.0
	light.position = Vector3(0, 0.6, 0)
	add_child(light)

func _process(delta: float) -> void:
	_time += delta
	var arrow := get_node_or_null(^"Arrow") as Node3D
	if arrow != null:
		arrow.position.y = 0.75 + sin(_time * 4.0) * 0.15
	if _ring != null:
		var s := 1.0 + sin(_time * 6.0) * 0.06
		_ring.scale = Vector3(s, 1.0, s)

func _on_body_entered(body: Node3D) -> void:
	if not (body is CharacterBody3D) or body.get("is_dead") == null or body.is_dead:
		return
	var id := body.get_instance_id()
	var now := Time.get_ticks_msec()
	if _recent.has(id) and now - int(_recent[id]) < 600:
		return
	_recent[id] = now
	var v := solve_launch(body.global_position, _gravity_for(body))
	if body.has_method(&"launch"):
		body.launch(v)
	else:
		body.velocity = v
	AudioManager.play_if_present("res://assets/sounds/jump_pad.wav", -4.0)

func _gravity_for(body: Node) -> float:
	var g: float = ProjectSettings.get_setting("physics/3d/default_gravity")
	var cd = body.get("class_data")
	if cd != null:
		g *= float(cd.gravity_scale)
	return g

## Velocity that carries a body from [param from] to [member target].
func solve_launch(from: Vector3, gravity: float) -> Vector3:
	gravity = maxf(gravity, 0.1)
	var top := maxf(from.y, target.y) + apex_height
	var vy := sqrt(2.0 * gravity * (top - from.y))
	var t_up := vy / gravity
	var t_down := sqrt(2.0 * maxf(top - target.y, 0.01) / gravity)
	var flat := Vector3(target.x - from.x, 0.0, target.z - from.z)
	var vh := flat / (t_up + t_down)
	return Vector3(vh.x, vy, vh.z)
