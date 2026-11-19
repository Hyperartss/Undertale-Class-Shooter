class_name HeldItem
extends Node3D

## Something a fighter carries in a hand: a real model when the class ships one
## (Chara's knife, Papyrus's bone, Undyne's spear) and a procedural stand-in
## otherwise (Frisk's wheel weapons, armour charms). Lives under
## [method CharacterAnimator.hand_slot], which rides the wrist bone, so the
## item stays in the fist through every animation.

## Fighter whose facing the item follows. Bone frames differ per model (a wrist
## bone's axes are whatever the author used), so the hand supplies only the
## position and this node supplies the orientation.
var anchor: Node3D
## How far the weapon is pitched up out of the hand, degrees.
const PITCH_DEGREES := 90.0
## How far it is angled away from the body, degrees (mirrored per hand).
const OUTWARD_DEGREES := 8.0
## "R" or "L"; the left hand mirrors the outward tilt.
var side: String = "R"

var _grip: Node3D


## [param model] wins when set; otherwise [param style] picks a stand-in from
## [ItemPlaceholders]. [param length] > 0 stretches the model's longest axis.
func equip(model: PackedScene, style: StringName = &"", length: float = 0.0) -> void:
	clear()
	var built: Node3D = null
	if model != null:
		built = ItemModel.build(model, length)
	if built == null and style != &"":
		# Stand-ins are authored upright; turn them along -Z like a model.
		var stand_in := ItemPlaceholders.build(style)
		if stand_in != null:
			built = Node3D.new()
			built.rotation_degrees.x = -90.0
			built.add_child(stand_in)
	if built == null:
		return
	# Grip at the weapon's back end, so it extends forward out of the fist
	# instead of going through the body, and centred across the hand. Measured
	# rather than assumed: models and stand-ins don't share an origin.
	var box := ItemModel.bounds(built)
	var centre := box.get_center()
	built.position += Vector3(-centre.x, -centre.y, -box.end.z)
	# Long weapons (a spear, a trident) are held a third of the way up the
	# shaft rather than by the very end.
	if box.size.z > 1.3:
		built.position.z += box.size.z * 0.3
	_grip = Node3D.new()
	_grip.name = "Grip"
	add_child(_grip)
	_grip.add_child(built)


func _process(_delta: float) -> void:
	# On a skinned body the hand slot already sits on the wrist and turns with
	# the forearm (CharacterAnimator._update_hand_slots); just ride it.
	var slot := get_parent()
	if slot != null and bool(slot.get_meta(&"bone_driven", false)):
		transform = Transform3D.IDENTITY
		return
	if anchor != null and is_instance_valid(anchor) and is_inside_tree():
		var yaw := deg_to_rad(-OUTWARD_DEGREES if side == "R" else OUTWARD_DEGREES)
		global_basis = anchor.global_basis * Basis.from_euler(
			Vector3(deg_to_rad(PITCH_DEGREES), yaw, 0.0))

func clear() -> void:
	for child in get_children():
		child.queue_free()
	_grip = null


func has_item() -> bool:
	return _grip != null and _grip.get_child_count() > 0
