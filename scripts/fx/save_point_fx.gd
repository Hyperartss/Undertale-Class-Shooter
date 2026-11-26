class_name SavePointFX
extends Node3D

## Chara's SAVE: the yellow save-point star from the game, turning and bobbing
## over the spot she saved, until she LOADs back to it (or dies, which loses
## the save). Star model: MMD save point by its author (see the README in
## assets/.../Weapons/savepoint).

const SIZE := 0.75
const HEIGHT := 1.1

var owner_entity: Node3D = null
var _spin: Node3D
var _t := 0.0
var _going := false


static func create(model_path: String, who: Node3D = null) -> SavePointFX:
	var fx := SavePointFX.new()
	fx.name = "SavePoint"
	fx.owner_entity = who
	fx._spin = Node3D.new()
	fx.add_child(fx._spin)
	var model: Node3D = null
	if ResourceLoader.exists(model_path):
		var packed := load(model_path) as PackedScene
		if packed != null:
			model = packed.instantiate()
	if model != null:
		var holder := Node3D.new()
		holder.add_child(model)
		var box := ItemModel.bounds(holder)
		model.scale = Vector3.ONE * (SIZE / maxf(maxf(box.size.x, box.size.y), 0.001))
		box = ItemModel.bounds(holder)
		model.position -= box.get_center()
		fx._spin.add_child(holder)
		var glow := StandardMaterial3D.new()
		glow.albedo_color = Color(1.0, 0.92, 0.2)
		glow.emission_enabled = true
		glow.emission = Color(1.0, 0.85, 0.1)
		glow.emission_energy_multiplier = 1.6
		glow.cull_mode = BaseMaterial3D.CULL_DISABLED
		for mi in holder.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).material_override = glow
	else:
		# No model: a plain glowing diamond in the same colour.
		var mi := MeshInstance3D.new()
		var prism := PrismMesh.new()
		prism.size = Vector3(SIZE * 0.6, SIZE, 0.12)
		mi.mesh = prism
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(1.0, 0.92, 0.2)
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.85, 0.1)
		mi.material_override = mat
		fx._spin.add_child(mi)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.85, 0.3)
	light.light_energy = 1.2
	light.omni_range = 4.0
	fx._spin.add_child(light)
	return fx


func _ready() -> void:
	_spin.scale = Vector3.ONE * 0.05
	create_tween().tween_property(_spin, "scale", Vector3.ONE, 0.3) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _process(delta: float) -> void:
	_t += delta
	_spin.position.y = HEIGHT + sin(_t * 2.2) * 0.08
	_spin.rotation.y = _t * 1.4
	# The save is gone (she died, or a new match) - so is the star.
	if not _going and owner_entity != null and \
			(not is_instance_valid(owner_entity) or owner_entity.get("has_save") == false):
		vanish()


## Shrinks away and frees itself.
func vanish() -> void:
	if _going:
		return
	_going = true
	var tw := create_tween()
	tw.tween_property(_spin, "scale", Vector3.ONE * 0.05, 0.2)
	tw.tween_callback(queue_free)
