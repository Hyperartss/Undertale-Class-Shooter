class_name ArmAimModifier
extends SkeletonModifier3D

## Swings one arm so it points along [member aim] (world space), on top of
## whatever the animation is doing. Used for Mettaton NEO, whose right forearm
## ends in a cannon: the arm comes up and follows his view, and the Gaster
## Blaster skull is mounted on the end of it.
##
## The forearm and the cannon/hand are put back to their rest bend (straight on
## NEO's rig) and the upper arm is turned so the whole chain lines up with the
## aim. [member influence] (from SkeletonModifier3D) fades it in and out.

var upper_bone := -1
var fore_bone := -1
var tip_bone := -1
## World-space direction to point the arm along.
var aim := Vector3.FORWARD
## Called after each solve with the tip's world transform (the arm's end,
## facing along the aim), so the mounted skull never lags a frame behind.
var on_solved: Callable


func setup(skel: Skeleton3D, upper: String, fore: String, tip: String) -> bool:
	upper_bone = skel.find_bone(upper)
	fore_bone = skel.find_bone(fore)
	tip_bone = skel.find_bone(tip)
	return upper_bone >= 0 and fore_bone >= 0 and tip_bone >= 0


func _process_modification() -> void:
	var skel := get_skeleton()
	if skel == null or upper_bone < 0:
		return
	# Straighten the lower chain to its rest bend.
	for b in [fore_bone, tip_bone]:
		skel.set_bone_pose_rotation(b, skel.get_bone_rest(b).basis.get_rotation_quaternion())
	var parent := skel.get_bone_parent(upper_bone)
	var parent_g := skel.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	var upper_g := skel.get_bone_global_pose(upper_bone)
	var tip_g := skel.get_bone_global_pose(tip_bone)
	var now := tip_g.origin - upper_g.origin
	var want := (skel.global_basis.orthonormalized().inverse() * aim).normalized()
	if now.length() < 0.0001 or want.length() < 0.5:
		return
	var turn := Quaternion(now.normalized(), want)
	var new_g := Basis(turn) * upper_g.basis.orthonormalized()
	var local := (parent_g.basis.orthonormalized().inverse() * new_g).get_rotation_quaternion()
	skel.set_bone_pose_rotation(upper_bone, local)
	if on_solved.is_valid():
		var tip_world := skel.global_transform * skel.get_bone_global_pose(tip_bone)
		on_solved.call(tip_world.origin)
