class_name FlurrySpear
extends Node3D

## One spear of Undyne's flurry. It materialises in the air above her, hangs
## there pointing at its victim while the flurry gathers, then launches and
## homes in on them. Whether it lands is the victim's skill check: a spear
## they blocked shatters before it reaches them, one they missed hits.
##
## CombatKit._undyne_flurry makes these and calls [method launch] with the
## outcome of that spear's check.

const SPEED := 38.0
## How hard it can turn, radians per second: enough to chase a strafing target,
## not enough to orbit one that dodges past it.
const TURN := 7.5
const LIFETIME := 3.0
const HIT_RADIUS := 0.9
const COLOR := Color(0.3, 0.85, 1.0)

var caster: Node3D = null
var victim: Node3D = null
var damage := 0.0
var blocked := false

var _flying := false
var _dir := Vector3.FORWARD
var _age := 0.0
var _model: Node3D
var _light: OmniLight3D


static func create(model: PackedScene, length: float) -> FlurrySpear:
	var s := FlurrySpear.new()
	s.name = "FlurrySpear"
	var built: Node3D = ItemModel.build(model, length) if model != null else null
	if built == null:
		# Stand-in: a glowing cyan shaft with a point.
		built = Node3D.new()
		var mat := StandardMaterial3D.new()
		mat.albedo_color = COLOR
		mat.emission_enabled = true
		mat.emission = COLOR
		mat.emission_energy_multiplier = 1.5
		var shaft := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.04
		cyl.bottom_radius = 0.04
		cyl.height = length
		shaft.mesh = cyl
		shaft.material_override = mat
		shaft.rotation.x = PI / 2
		built.add_child(shaft)
	# Thickened a little across its length so it reads at a distance.
	var thick := Node3D.new()
	thick.scale = Vector3(1.8, 1.8, 1.0)
	thick.add_child(built)
	s._model = thick
	s.add_child(thick)
	# Undyne's magic spears are glowing cyan, not the steel of her thrown one.
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(0.55, 0.95, 1.0)
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.emission_enabled = true
	glow.emission = COLOR
	glow.emission_energy_multiplier = 2.0
	for mi in built.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_override = glow
	s._light = OmniLight3D.new()
	s._light.light_color = COLOR
	s._light.light_energy = 1.0
	s._light.omni_range = 2.5
	s.add_child(s._light)
	return s


func _ready() -> void:
	scale = Vector3.ONE * 0.05
	create_tween().tween_property(self, "scale", Vector3.ONE, 0.22) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _physics_process(delta: float) -> void:
	_age += delta
	var target := _target_point()
	if not _flying:
		# Hanging: keep pointing at the victim (and drift a touch, so the ring
		# of spears looks alive rather than pinned).
		if target != Vector3.INF:
			_face(target - global_position)
		if _age > 6.0:
			queue_free()
		return
	if target != Vector3.INF:
		var want := (target - global_position).normalized()
		var angle := _dir.angle_to(want)
		var step := TURN * delta
		_dir = want if angle <= step else _dir.slerp(want, step / angle).normalized()
		var dist := global_position.distance_to(target)
		# A blocked spear breaks just short of the victim.
		if blocked and dist < 2.2:
			_shatter(true)
			return
		if not blocked and dist < HIT_RADIUS + SPEED * delta:
			_hit()
			return
	global_position += _dir * SPEED * delta
	_face(_dir)
	if _age > LIFETIME or _hit_wall(delta):
		_shatter(false)


## Fires it at its victim. [param was_blocked] is the victim's skill check for
## this spear.
func launch(was_blocked: bool) -> void:
	if _flying:
		return
	blocked = was_blocked
	_flying = true
	_age = 0.0
	var target := _target_point()
	_dir = (target - global_position).normalized() if target != Vector3.INF else -global_basis.z
	_light.light_energy = 2.0


func _target_point() -> Vector3:
	if victim == null or not is_instance_valid(victim) or victim.get("is_dead") == true:
		return Vector3.INF
	var h := 1.1
	var cd = victim.get("class_data")
	if cd != null and float(cd.get("rigged_height")) > 0.0:
		h = float(cd.get("rigged_height")) * 0.55
	return victim.global_position + Vector3.UP * h


func _face(d: Vector3) -> void:
	if d.length() < 0.001:
		return
	var up := Vector3.UP if absf(d.normalized().dot(Vector3.UP)) < 0.98 else Vector3.BACK
	var s := scale
	global_basis = Basis.looking_at(d.normalized(), up)
	scale = s


func _hit_wall(delta: float) -> bool:
	if not is_inside_tree():
		return false
	var q := PhysicsRayQueryParameters3D.create(global_position, global_position + _dir * SPEED * delta * 1.5)
	q.collision_mask = 1
	if caster != null and is_instance_valid(caster) and caster is CollisionObject3D:
		q.exclude = [(caster as CollisionObject3D).get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return not hit.is_empty() and not (hit.collider is CharacterBody3D)


func _hit() -> void:
	var src = caster if caster != null and is_instance_valid(caster) else null
	if victim != null and is_instance_valid(victim) and victim.has_method(&"take_damage"):
		victim.take_damage(damage, src)
	_shatter(false)


## Breaks apart: a quick cyan flash, then gone. [param clang] is a block.
func _shatter(clang: bool) -> void:
	set_physics_process(false)
	if clang and victim != null and is_instance_valid(victim) and caster != null and is_instance_valid(caster):
		SoulFX.ring(caster, global_position, Color(0.9, 0.95, 1.0, 1.0), 0.8)
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(self, "scale", Vector3(1.6, 1.6, 0.2), 0.12)
	tw.tween_property(_light, "light_energy", 0.0, 0.12)
	tw.chain().tween_callback(queue_free)
