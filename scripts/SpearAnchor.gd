extends Node3D
class_name SpearAnchor

## One of Undyne's spears, left standing where it hit a WALL instead of
## vanishing (a spear that hits the floor or a ceiling shatters - see
## CombatEntity.embed_spear). It is a grapple point: see the spear grapple in
## scripts/entities/player.gd (grab with E, fling off with jump or E again).

## How long a stuck spear stays in the world before it disappears.
const LIFETIME := 12.0
## Metres out along the shaft from the impact point to the point a fighter
## hangs from.
const HANG_OFFSET := 1.05

var spear_scene: PackedScene = null
var spear_length: float = 2.4
## Direction the spear was flying when it hit, so it leans into the surface.
var facing: Vector3 = Vector3.FORWARD
var owner_entity = null

func _ready() -> void:
	add_to_group(&"spear_anchors")
	_build()
	# _spawn_node_at() places the anchor after it enters the tree, so aim it
	# once the caller has had its say.
	call_deferred(&"_orient")
	var timer := Timer.new()
	timer.wait_time = LIFETIME
	timer.one_shot = true
	timer.autostart = true
	timer.timeout.connect(queue_free)
	add_child(timer)

func _build() -> void:
	var holder := ItemModel.build(spear_scene, spear_length)
	if holder == null:
		holder = _fallback_shaft()
	add_child(holder)
	# A small glow at the butt of the shaft marks where to grab.
	var glow := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.12
	sphere.height = 0.24
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.45, 0.9, 1.0, 0.85)
	sphere.material = mat
	glow.mesh = sphere
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# ItemModel points the long axis down -Z, so the butt end is +Z.
	glow.position = Vector3(0.0, 0.0, spear_length * 0.5)
	add_child(glow)

## On a map with no spear model to borrow: a plain cyan shaft, so the spear can
## still be seen and grabbed.
func _fallback_shaft() -> Node3D:
	var holder := Node3D.new()
	var shaft := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.07, 0.07, maxf(spear_length, 0.5))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.85, 1.0, 1.0)
	box.material = mat
	shaft.mesh = box
	holder.add_child(shaft)
	return holder

func _orient() -> void:
	if not is_inside_tree():
		return
	var dir := _dir()
	var up := Vector3.UP
	if absf(dir.dot(Vector3.UP)) > 0.99:
		up = Vector3.RIGHT
	look_at(global_position + dir, up)

func _dir() -> Vector3:
	return facing.normalized() if facing.length() > 0.01 else Vector3.FORWARD

## True while the spear is still stuck and can be grabbed.
func is_available() -> bool:
	return is_inside_tree() and not is_queued_for_deletion()

## Where a fighter's hands are when hanging on it: a little out along the shaft,
## clear of the wall the tip is buried in.
func hang_point() -> Vector3:
	return global_position - _dir() * HANG_OFFSET

## Undyne pulled the spear out of the wall to fling herself: it leaves with her.
func consume() -> void:
	if not is_inside_tree():
		return
	var tint := Color(0.45, 0.9, 1.0)
	if owner_entity != null and is_instance_valid(owner_entity) and owner_entity.class_data != null:
		tint = owner_entity.class_data.soul_color
	SoulFX.impact(global_position, tint)
	queue_free()
