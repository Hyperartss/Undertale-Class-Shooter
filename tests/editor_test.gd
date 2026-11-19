extends Node

## Animation editor harness.
##
## Opens tools/anim_editor.gd the way the standalone scene does and drives it
## through its own functions: joint dots, drag-to-turn, sliders, undo / redo,
## copy / paste / mirror, blank and regenerated clips, and held item placement.
## Nothing is saved: the stores are only changed in memory and put back.
##
## Run with:  godot --headless --path . res://tests/editor_test.tscn
## Exits non-zero if any assertion fails.

const Editor := preload("res://tools/anim_editor.gd")
const ItemStore := preload("res://scripts/anim/item_store.gd")
const AnimStore := preload("res://scripts/anim/anim_store.gd")
const MmdRig := preload("res://scripts/anim/mmd_rig.gd")

var _failures: int = 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _pick(option: OptionButton, text: String) -> int:
	for i in option.item_count:
		if option.get_item_text(i).begins_with(text):
			return i
	return -1

func _ready() -> void:
	var ed = Editor.new()
	ed.size = Vector2(1280, 720)
	add_child(ed)
	await _frames(4)

	# Every body in the list must be editable: parts to pose and clips to open.
	for i in ed._body_pick.item_count:
		ed._body_pick.select(i)
		ed._on_body_selected(i)
		await _frames(3)
		var label: String = ed._body_pick.get_item_text(i)
		if label == "Sans":
			# Ships its own baked clips and no part map: playback only.
			_check("Sans: playback only, and says so", ed._parts.is_empty() and ed._status.text.contains("Blender"))
			continue
		_check("%s: has parts and clips (%d parts, %d clips)" % [label, ed._parts.size(), ed._clip_pick.item_count],
				ed._parts.size() >= 6 and ed._clip_pick.item_count >= 5)

	var body := _pick(ed._body_pick, "Papyrus")
	ed._body_pick.select(body)
	ed._on_body_selected(body)
	await _frames(6)
	_check("new clips are listed", _pick(ed._clip_pick, "taunt") >= 0 and _pick(ed._clip_pick, "attack_melee_2") >= 0
			and _pick(ed._clip_pick, "spawn") >= 0)

	ed._load_clip(&"taunt")
	await _frames(3)
	_check("generated clip opens with enough keys to keep its shape (%d)" % ed._keys.size(), ed._keys.size() >= 6)
	_check("joint dots: one per visible part (%d)" % ed._handles.points.size(), ed._handles.points.size() >= 12)
	var on_screen := true
	for p in ed._handles.points:
		var at: Vector2 = p["pos"]
		if at.x < 0.0 or at.y < 0.0 or at.x > ed._view_port.size.x or at.y > ed._view_port.size.y:
			on_screen = false
	_check("joint dots: all inside the preview", on_screen)
	var first: Dictionary = ed._handles.points[3]
	_check("joint dots: clicking one picks its part", ed._handles.pick(first["pos"]) == int(first["part"]))

	# Drag-to-turn on a frame between keys makes a key there.
	var arm: int = ed._parts.find("arm_R")
	ed._on_part_picked(arm)
	ed._time = 5.0 / 24.0
	var keys_before: int = ed._keys.size()
	var had_key: bool = ed._key_index_at(ed._time) >= 0
	ed._push_undo("test_drag")
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(0, -40)
	ed._drag_rotate(motion)
	var idx: int = ed._key_index_at(ed._time)
	_check("drag: lands on a key at the playhead", idx >= 0 and (had_key or ed._keys.size() == keys_before + 1))
	var bent: Vector3 = ed._pose_value(ed._keys[idx]["pose"], &"arm_R")
	_check("drag: sliders show the new angle", absf(ed._axis_boxes[0].value - rad_to_deg(bent.x)) < 0.6
			and absf(ed._axis_sliders[0].value - rad_to_deg(bent.x)) < 0.6)
	_check("drag: staged for the game", AnimStore.has_clip(ed._animator.get_rig_key(), &"taunt"))
	ed._undo_action()
	_check("undo: removes the change", ed._keys.size() == keys_before)
	ed._redo_action()
	_check("redo: brings it back", ed._key_index_at(5.0 / 24.0) >= 0)

	# Slider edit.
	ed._axis_boxes[2].value = 33.0
	idx = ed._key_index_at(ed._time)
	_check("slider: writes the angle", absf(rad_to_deg(ed._pose_value(ed._keys[idx]["pose"], &"arm_R").z) - 33.0) < 0.2)

	# Copy / paste / mirror.
	ed._copy_pose()
	ed._time = 20.0 / 24.0
	ed._paste_pose()
	idx = ed._key_index_at(20.0 / 24.0)
	_check("paste: makes a key with the copied pose", idx >= 0
			and absf(rad_to_deg(ed._pose_value(ed._keys[idx]["pose"], &"arm_R").z) - 33.0) < 0.2)
	var right: Vector3 = ed._pose_value(ed._keys[idx]["pose"], &"arm_R")
	var left: Vector3 = ed._pose_value(ed._keys[idx]["pose"], &"arm_L")
	ed._mirror_pose()
	_check("mirror: left and right swap", ed._pose_value(ed._keys[idx]["pose"], &"arm_L").is_equal_approx(right)
			and ed._pose_value(ed._keys[idx]["pose"], &"arm_R").is_equal_approx(left))

	# Whole body up / down.
	ed._bob_box.value = -8.0
	_check("body up/down: stored on the key", is_equal_approx(float(ed._keys[idx]["pose"]["bob"]), -0.08))

	ed._blank_clip()
	_check("start blank: two rest keys", ed._keys.size() == 2
			and ed._pose_value(ed._keys[0]["pose"], &"arm_R").is_zero_approx())
	ed._regenerate_clip()
	_check("from generated: keys are back", ed._keys.size() >= 6)

	# A saved-style clip built from these keys plays through the game's rig.
	var clip_len: float = ed._animator.get_clip_length(&"taunt")
	_check("edited clip is what the body plays (%.2fs)" % clip_len, absf(clip_len - ed._length) < 0.05)

	# ---- held item placement
	var key: StringName = ed._animator.get_rig_key()
	_check("item: Papyrus's bone is offered and shown", ed._item_id == "bone" and ed._held != null and ed._held.has_item())
	await _frames(3)
	var slot: Node3D = ed._animator.hand_slot("R")
	_check("item: rides the hand", ed._held.get_parent() == slot and bool(slot.get_meta(&"bone_driven", false)))
	var before: Vector3 = ed._held.global_position
	ed._item_boxes[1].value = 10.0      # 10 cm up the grip
	ed._item_boxes[5].value = 90.0      # roll
	ed._item_boxes[6].value = 150.0     # size
	await _frames(3)
	var moved: float = ed._held.global_position.distance_to(before)
	_check("item: moving it shows at once (%.3f m)" % moved, absf(moved - 0.10) < 0.01)
	_check("item: size applies", absf(ed._held.global_basis.get_scale().x - 1.5) < 0.01)
	var o: Dictionary = ItemStore.get_offset(key, "R", "bone")
	_check("item: stored per body, hand and item", (o["pos"] as Vector3).is_equal_approx(Vector3(0, 0.1, 0))
			and is_equal_approx((o["rot"] as Vector3).z, 90.0))
	_check("item: other bodies are untouched", (ItemStore.get_offset(&"Undyne", "R", "bone")["pos"] as Vector3).is_zero_approx())
	ed._reset_item()
	await _frames(2)
	_check("item: reset goes back to the default grip", ed._held.global_position.distance_to(before) < 0.005)
	ed._on_item_side_picked(1)
	await _frames(3)
	_check("item: can be put in the left hand", ed._held != null and ed._held.get_parent() == ed._animator.hand_slot("L"))

	# Mettaton's bounce must go up and down, not forward and back.
	body = _pick(ed._body_pick, "Mettaton")
	ed._body_pick.select(body)
	ed._on_body_selected(body)
	await _frames(6)
	var rig = ed._animator._mmd_rig
	var skel: Skeleton3D = ed._animator._skeleton
	var root_bone: int = rig._part_bone["root"]
	var parent := skel.get_bone_parent(root_bone)
	var dir: Vector3 = rig._bob_dir
	if parent >= 0:
		dir = rig._global_rest(parent).basis.orthonormalized() * dir
	var world_dir: Vector3 = (skel.global_transform.basis.orthonormalized() * dir).normalized()
	_check("Mettaton: bounce points up (%.2f)" % world_dir.y, world_dir.y > 0.95)
	var metres: float = 0.03 * rig._body_height * skel.global_transform.basis.get_scale().y
	_check("Mettaton: bounce is centimetres, not metres (%.3f m)" % metres, metres < 0.2)

	# Leave the stores as they were found.
	AnimStore.reload()
	ItemStore.reload()
	print("\n==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if _failures == 0 else "FAILURES", _failures])
	get_tree().quit(1 if _failures > 0 else 0)
