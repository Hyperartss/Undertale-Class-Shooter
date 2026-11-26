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

## How far up a short weapon the fist closes, as a fraction of its length.
const GRIP_FRACTION := 0.16

## Length of the equipped item in metres (0 when empty); the hand tilts a
## short blade forward and stands a long shaft up.
var reach: float = 0.0

var _grip: Node3D
## What is being held: the model's file name or the stand-in's style. This is
## the name its placement is saved under (see scripts/anim/item_store.gd).
var item_id: String = ""
const ItemStore := preload("res://scripts/anim/item_store.gd")
const ItemModels := preload("res://scripts/ItemModels.gd")
var _placement := Transform3D.IDENTITY
var _placement_rev: int = -1
var _placement_owner: int = 0


## [param model] wins when set; otherwise [param style] picks a stand-in from
## [ItemPlaceholders]. [param length] > 0 stretches the model's longest axis.
func equip(model: PackedScene, style: StringName = &"", length: float = 0.0) -> void:
	clear()
	item_id = ""
	_placement_rev = -1
	if model != null:
		item_id = model.resource_path.get_file().get_basename()
	elif style != &"":
		item_id = String(style)
	var built: Node3D = null
	if model != null:
		built = ItemModel.build(model, length)
	if built == null and style != &"":
		# A model dropped into resources/items/models.json wins; otherwise a
		# stand-in, which is authored upright and turned along -Z like a model.
		built = ItemModels.build_held(style)
		if built == null:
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
	reach = box.size.z
	# A model split into named parts (a sword's Blade / Handle / Pommel) is
	# centred on its handle rather than on the overall box: a wide, lopsided
	# guard pulled the box centre off the blade, so the blade passed beside
	# the fist instead of through it.
	var handle := _part_bounds(built, ["handle", "grip", "hilt"])
	if handle.size.length() > 0.0:
		centre.x = handle.get_center().x
		centre.y = handle.get_center().y
		var blade := _part_bounds(built, ["blade"])
		if blade.size.length() > 0.0:
			centre.x = blade.get_center().x
			centre.y = blade.get_center().y
	built.position += Vector3(-centre.x, -centre.y, -box.end.z)
	# Long weapons (a spear, a trident) are held a third of the way up the
	# shaft rather than by the very end.
	# Short ones (knives, a pan) are held round the middle of the handle, which
	# sits on the back sixth or so, so the fist closes on the handle and not
	# on the pommel with the whole handle hanging out below.
	if handle.size.length() > 0.0:
		# Named handle: the fist closes a third of the way up it from the back
		# (its front end is the guard).
		built.position.z += box.end.z - (handle.end.z - handle.size.z * 0.3)
	elif box.size.z > 1.3:
		built.position.z += box.size.z * 0.3
	else:
		built.position.z += box.size.z * GRIP_FRACTION
	_grip = Node3D.new()
	_grip.name = "Grip"
	add_child(_grip)
	_grip.add_child(built)


## Bounds, in [param built]'s parent space, of its mesh parts whose names
## contain any of [param keys] (case-insensitive). Empty when none match.
static func _part_bounds(built: Node3D, keys: Array) -> AABB:
	var out := AABB()
	var has := false
	for node in built.find_children("*", "MeshInstance3D", true, false):
		var lower := String(node.name).to_lower()
		var hit := false
		for k in keys:
			if lower.contains(k):
				hit = true
		if not hit:
			continue
		var t := Transform3D.IDENTITY
		var n: Node = node
		while n != null and n != built.get_parent():
			if n is Node3D:
				t = (n as Node3D).transform * t
			n = n.get_parent()
		var b := ItemModel._mesh_bounds(node as MeshInstance3D, t)
		out = b if not has else out.merge(b)
		has = true
	return out


func _process(_delta: float) -> void:
	update_grip()

## Places the item for this frame. Called every frame in game; the animation
## editor calls it directly, because it poses the body by hand.
func update_grip() -> void:
	# On a skinned body the hand slot already sits on the wrist and turns with
	# the forearm (CharacterAnimator._update_hand_slots); ride it, plus the
	# placement saved for this body, hand and item in the animation editor.
	var slot := get_parent()
	if slot != null and bool(slot.get_meta(&"bone_driven", false)):
		transform = _saved_placement()
		return
	if anchor != null and is_instance_valid(anchor) and is_inside_tree():
		var yaw := deg_to_rad(-OUTWARD_DEGREES if side == "R" else OUTWARD_DEGREES)
		global_basis = anchor.global_basis * Basis.from_euler(
			Vector3(deg_to_rad(PITCH_DEGREES), yaw, 0.0))

## The saved placement, re-read only when the store or the body changes.
func _saved_placement() -> Transform3D:
	var slot := get_parent()
	# Keyed on the body too: the slot now survives a form change, and each body
	# has its own saved placement.
	var owner_id := slot.get_instance_id() if slot != null else 0
	var rig := _rig_key()
	if rig != &"":
		owner_id = hash([owner_id, rig])
	if _placement_rev == ItemStore.revision and _placement_owner == owner_id:
		return _placement
	_placement_rev = ItemStore.revision
	_placement_owner = owner_id
	_placement = Transform3D.IDENTITY
	var n: Node = slot
	while n != null:
		if n.has_method(&"get_rig_key"):
			_placement = ItemStore.get_transform(n.get_rig_key(), side, item_id)
			break
		n = n.get_parent()
	return _placement

func _rig_key() -> StringName:
	var n: Node = get_parent()
	while n != null:
		if n.has_method(&"get_rig_key"):
			return n.get_rig_key()
		n = n.get_parent()
	return &""


func clear() -> void:
	for child in get_children():
		child.queue_free()
	_grip = null
	reach = 0.0


func has_item() -> bool:
	return _grip != null and _grip.get_child_count() > 0
