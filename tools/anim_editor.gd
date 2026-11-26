@tool
extends Control
## Blender-style animation editor, usable inside the Godot editor.
##
## With addons/anim_editor enabled it is a top-level "Animation" screen next to
## 2D / 3D / Script, so the tool lives in the editor instead of a second window.
## The same script still runs standalone, which is handy for testing:
##   godot --path . res://tools/anim_editor.tscn
##   (or open tools/anim_editor.tscn and press F6)
##
## The bottom half is a dope sheet (tools/anim_timeline.gd): one channel per
## body part, a key diamond in every channel at each key time, and the playhead.
## Drag a diamond to retime a key, drag the ruler or empty track to scrub, wheel
## to zoom around the cursor, middle-drag to pan. In the 3D preview, drag to
## orbit the body and wheel to zoom; middle-drag pans, and the corner gizmo snaps
## the camera to a side. Shortcuts follow Blender:
## Space plays, Left/Right step a frame, Up/Down change channel, I inserts a key
## at the playhead, X deletes the selected one, Home fits the clip.
##
## Posing: click a dot on the body to select that part and drag it to turn it
## (Shift-drag turns it sideways, Ctrl-drag twists it). The sliders on the left
## do the same with exact numbers. With Auto-Key on, an edit on a frame without
## a key writes one there. Ctrl+Z / Ctrl+Y undo and redo; Ctrl+C / Ctrl+V copy
## and paste a whole pose, and Mirror swaps left and right.
##
## HELD ITEM places what the body carries per body, hand and item; the game
## reads the same file, so the weapon sits where you put it. With "Drag item"
## on, drag in the 3D preview to move the item (Shift: in / out, Ctrl: turn) -
## the number boxes follow. MODEL replaces the slot's model file in
## resources/items/models.json, and Clear goes back to the stand-in.
##
## Save writes the clip to res://resources/anim/clips.json and the item
## placements to res://resources/anim/items.json, which are the files the game
## loads, so the game plays exactly what this window shows. A clip you never
## touch keeps its generated animation.

const AnimStore := preload("res://scripts/anim/anim_store.gd")
const PS1AnimScript := preload("res://scripts/anim/ps1_anim.gd")
const CharacterAnimatorScript := preload("res://scripts/anim/character_animator.gd")
const AnimTimeline := preload("res://tools/anim_timeline.gd")
const AnimGizmo := preload("res://tools/anim_gizmo.gd")
const AnimHandles := preload("res://tools/anim_handles.gd")
const ItemStore := preload("res://scripts/anim/item_store.gd")
const HeldItemScript := preload("res://scripts/HeldItem.gd")
const ItemModels := preload("res://scripts/ItemModels.gd")
const UTStyle := preload("res://scripts/ui/ut_style.gd")

## Clip order in the picker. Only the ones this body actually has are listed.
const GAME_CLIPS: Array[StringName] = [
	&"idle", &"walk", &"run", &"fall", &"jump", &"land",
	&"attack_melee", &"attack_melee_2", &"attack_ranged", &"attack_heavy", &"cast", &"dash",
	&"hurt", &"death", &"spawn", &"taunt", &"menu_intro", &"menu",
]
## What each clip is for, shown under the clip picker.
const CLIP_HELP := {
	&"idle": "Standing still. Loops.",
	&"walk": "Moving slowly. Loops; one full step with each leg.",
	&"run": "Moving at full speed. Loops; one full stride with each leg.",
	&"fall": "In the air. Loops.",
	&"jump": "Leaving the ground.",
	&"land": "Touching down.",
	&"attack_melee": "Melee swing (upper body only; the legs keep running).",
	&"attack_melee_2": "Second melee swing, alternates with attack_melee (upper body only).",
	&"attack_ranged": "Throwing or shooting (upper body only).",
	&"attack_heavy": "The big attack (upper body only).",
	&"cast": "Casting an ability (upper body only).",
	&"dash": "Dashing.",
	&"hurt": "Flinch when hit (upper body only).",
	&"death": "Going limp; the game tips the body over on top of this.",
	&"spawn": "Standing up after a respawn.",
	&"taunt": "The taunt (G), and the winners' pose.",
	&"menu_intro": "Fighter select: the entrance pose when this fighter is picked.",
	&"menu": "Fighter select: the showcase loop after the entrance. Loops.",
}
## Plain names for the body parts.
const PART_NAMES := {
	"hips": "Hips", "spine": "Lower back", "spine2": "Chest", "neck": "Neck", "head": "Head",
	"arm_L": "Left upper arm", "arm_R": "Right upper arm",
	"elbow_L": "Left forearm", "elbow_R": "Right forearm",
	"wrist_L": "Left hand", "wrist_R": "Right hand",
	"thigh_L": "Left thigh", "thigh_R": "Right thigh",
	"knee_L": "Left shin", "knee_R": "Right shin",
	"ankle_L": "Left foot", "ankle_R": "Right foot",
	"torso": "Torso", "arm_l": "Left arm", "arm_r": "Right arm",
	"leg_l": "Left leg", "leg_r": "Right leg",
}
const AXIS_NAMES: Array[String] = ["Bend", "Twist", "Side"]
## Items the game can put in a hand. A model from resources/items/models.json
## (scripts/ItemModels.gd) is used when the slot has one, else the stand-in
## from scripts/ItemPlaceholders.gd.
const ITEM_STYLES: Array[String] = [
	"toy_knife", "tough_glove", "empty_gun", "burnt_pan", "trident",
	"armor_bandage", "armor_stained_apron", "armor_heart_locket",
]
const UNDO_LIMIT := 80
## Clips that loop. The rigid and generated sets agree on these.
const LOOPING: Array[StringName] = [&"idle", &"walk", &"run", &"fall", &"menu"]
## Part order for the rigid part rig (matches PS1Model.Part).
const RIGID_PARTS: Array[String] = ["head", "torso", "arm_l", "arm_r", "leg_l", "leg_r"]
## Timeline frames per second, for snapping and the frame readouts.
const FPS := 24.0

const ACCENT := Color(0.96, 0.63, 0.22)
const AXIS_COLORS: Array[Color] = [
	Color(0.92, 0.38, 0.38), Color(0.55, 0.82, 0.4), Color(0.4, 0.62, 0.95),
]
const PANEL_BG := Color(0.12, 0.12, 0.14)
const HINT_COLOR := Color(0.55, 0.56, 0.6)

## [{label, class_data, form}] - one entry per class, plus one per form body.
var _catalog: Array = []
var _animator = null
var _camera: Camera3D = null
var _spin_root: Node3D = null
var _view: Control = null
var _view_port: SubViewportContainer = null
var _gizmo: Control = null

## Orbit of the preview camera around [member _nav_target]: degrees and units.
var _nav_yaw: float = 0.0
var _nav_pitch: float = 8.0
var _nav_dist: float = 3.6
var _nav_target: Vector3 = Vector3(0.0, 0.9, 0.0)
## 0 none, 1 orbit, 2 pan.
var _nav_drag: int = 0

var _parts: Array = []
var _part: StringName = &""
var _selected_part: int = 0

var _clip: StringName = &"idle"
var _length: float = 1.0
var _loop: bool = false
## "cubic" (one flowing curve through the keys) or "smooth" (ease at every key).
var _interp: String = "cubic"
## [{t: float, pose: {part: Vector3}}] in seconds and euler radians.
var _keys: Array = []
var _time: float = 0.0
var _playing: bool = false
var _selected: int = -1
var _snap: bool = true
var _auto_key: bool = true
## True when an editor plugin hosts this panel (see addons/anim_editor/plugin.gd).
var embedded: bool = false
## True while the UI is being updated from code, so its signals don't loop back.
var _syncing: bool = false

var _body_pick: OptionButton
var _clip_pick: OptionButton
var _part_pick: OptionButton
var _play_button: Button
var _frame_box: SpinBox
var _frame_label: Label
var _length_box: SpinBox
var _loop_check: CheckBox
var _curve_check: CheckBox
var _auto_check: CheckBox
var _snap_check: CheckBox
var _axis_boxes: Array[SpinBox] = []
var _timeline = null
var _status: Label
var _clip_info: Label
var _clip_help: Label
var _axis_sliders: Array[HSlider] = []
var _bob_box: SpinBox
var _handles = null
var _handles_check: CheckBox
## Undo / redo: snapshots of the clip being edited.
var _undo: Array = []
var _redo: Array = []
var _undo_tag: String = ""
var _undo_time: float = 0.0
var _pose_clipboard: Dictionary = {}
var _dirty: bool = false
## Held item placement.
var _item_side: String = "R"
var _item_id: String = ""
var _item_entries: Array = []       # [{label, id, model, style, length}]
var _held = null
var _item_pick: OptionButton
var _item_side_pick: OptionButton
var _item_boxes: Array[SpinBox] = []
## Model slot controls: the resolved path and whether it can be replaced (a
## manifest slot, not a fighter's own weapon).
var _item_path: LineEdit
var _item_model_button: Button
var _item_in_manifest: bool = false
var _item_model_path: String = ""
var _drag_check: CheckBox
## Left-drag on the preview moves the held item instead of orbiting.
var _drag_item: bool = true


func _ready() -> void:
	# Opening the scene inside the editor must not build a second copy of the
	# tool - the plugin owns that one and sets [member embedded].
	if Engine.is_editor_hint() and not embedded:
		return
	if embedded:
		# The editor main screen is a container: anchors are ignored there, so
		# ask for the whole area instead of trusting PRESET_FULL_RECT (without
		# this the panel keeps its zero minimum height and clips its own UI).
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip_contents = true
	_view = _build_stage()
	_build_ui()
	_build_catalog()


func _process(delta: float) -> void:
	if _animator == null or not is_visible_in_tree():
		return
	_update_overlays()
	if not _playing:
		return
	_time += delta
	if _time >= _length:
		if _loop:
			_time = fposmod(_time, maxf(_length, 0.001))
		else:
			_time = _length
			_set_playing(false)
	_frame_box.set_value_no_signal(float(_frame_of(_time)))
	_timeline.time = _time
	_timeline.queue_redraw()
	_apply_time()


# ------------------------------------------------------------------- stage

func _build_stage() -> Control:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.size = Vector2i(900, 900)
	# The preview has no 2D UI to click, so keep mouse events for the orbit code.
	viewport.gui_disable_input = true

	var container := SubViewportContainer.new()
	container.stretch = true
	container.focus_mode = Control.FOCUS_CLICK
	container.custom_minimum_size = Vector2(420, 320)
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	container.add_child(viewport)

	var world := Node3D.new()
	viewport.add_child(world)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.08, 0.08, 0.1)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.64, 0.72)
	env.ambient_light_energy = 0.7
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	world.add_child(world_env)

	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-42.0, 32.0, 0.0)
	key_light.light_energy = 1.3
	key_light.shadow_enabled = true
	world.add_child(key_light)

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12.0, 12.0)
	floor_mesh.mesh = plane
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.16, 0.16, 0.2)
	floor_mesh.material_override = floor_mat
	world.add_child(floor_mesh)

	_camera = Camera3D.new()
	_camera.fov = 40.0
	_camera.current = true
	world.add_child(_camera)

	# Model yaw lives here so the camera can be left alone while inspecting.
	_spin_root = Node3D.new()
	world.add_child(_spin_root)

	_animator = CharacterAnimatorScript.new()
	# The editor poses the body itself; the gameplay state machine stays out.
	_animator.manual_pose = true
	_spin_root.add_child(_animator)

	# A wrapper hosts the gizmo: SubViewportContainer only accepts a SubViewport
	# child, so the overlay cannot live inside it.
	var view_root := Control.new()
	view_root.name = "View"
	view_root.custom_minimum_size = Vector2(420, 320)
	view_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view_root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	container.gui_input.connect(_on_view_gui_input)
	view_root.add_child(container)

	_handles = AnimHandles.new()
	_handles.name = "Handles"
	_handles.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view_root.add_child(_handles)

	_gizmo = AnimGizmo.new()
	_gizmo.name = "Gizmo"
	_gizmo.anchor_left = 1.0
	_gizmo.anchor_right = 1.0
	_gizmo.offset_left = -96.0
	_gizmo.offset_right = -8.0
	_gizmo.offset_top = 8.0
	_gizmo.offset_bottom = 96.0
	_gizmo.orbit_dragged.connect(_on_gizmo_dragged)
	_gizmo.axis_picked.connect(_on_gizmo_axis)
	view_root.add_child(_gizmo)

	_view_port = container
	_apply_view()
	return view_root


# --------------------------------------------------------------------- ui

func _build_ui() -> void:
	theme = _make_theme()
	var column := VBoxContainer.new()
	column.set_anchors_preset(Control.PRESET_FULL_RECT)
	column.add_theme_constant_override("separation", 4)
	add_child(column)

	column.add_child(_build_top_bar())

	var middle := HSplitContainer.new()
	middle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	middle.split_offset = 296
	middle.add_theme_constant_override("separation", 4)
	column.add_child(middle)
	middle.add_child(_build_side_panel())
	middle.add_child(_view)

	_timeline = AnimTimeline.new()
	_timeline.name = "Timeline"
	column.add_child(_timeline)
	_timeline.scrubbed.connect(_on_scrubbed)
	_timeline.key_picked.connect(_on_key_picked)
	_timeline.key_moved.connect(_on_key_moved)
	_timeline.key_move_finished.connect(_on_key_move_finished)
	_timeline.part_picked.connect(_on_part_picked)


func _build_top_bar() -> Control:
	var bar := PanelContainer.new()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	bar.add_child(row)

	row.add_child(_hint("BODY"))
	_body_pick = OptionButton.new()
	_body_pick.custom_minimum_size = Vector2(158, 0)
	_body_pick.item_selected.connect(_on_body_selected)
	row.add_child(_body_pick)

	row.add_child(_hint("CLIP"))
	_clip_pick = OptionButton.new()
	_clip_pick.custom_minimum_size = Vector2(132, 0)
	_clip_pick.item_selected.connect(_on_clip_selected)
	row.add_child(_clip_pick)

	row.add_child(VSeparator.new())
	row.add_child(_transport_button("|◀", func() -> void: _step_to_edge(-1), "Go to the first frame"))
	row.add_child(_transport_button("◀", func() -> void: _step_frames(-1), "Previous frame"))
	_play_button = _transport_button("▶", _toggle_play, "Play / pause (Space)")
	row.add_child(_play_button)
	row.add_child(_transport_button("▶", func() -> void: _step_frames(1), "Next frame"))
	row.add_child(_transport_button("▶|", func() -> void: _step_to_edge(1), "Go to the last frame"))

	_frame_box = SpinBox.new()
	_frame_box.min_value = 0
	_frame_box.max_value = 100000
	_frame_box.step = 1
	_frame_box.suffix = " f"
	_frame_box.custom_minimum_size = Vector2(86, 0)
	_frame_box.value_changed.connect(_on_frame_box_changed)
	row.add_child(_frame_box)
	_frame_label = _hint("/ 0")
	row.add_child(_frame_label)

	row.add_child(VSeparator.new())
	_snap_check = CheckBox.new()
	_snap_check.text = "Snap"
	_snap_check.button_pressed = true
	_snap_check.toggled.connect(_on_snap_toggled)
	row.add_child(_snap_check)
	_auto_check = CheckBox.new()
	_auto_check.text = "Auto-Key"
	_auto_check.button_pressed = true
	_auto_check.toggled.connect(_on_auto_key_toggled)
	row.add_child(_auto_check)
	_loop_check = CheckBox.new()
	_loop_check.text = "Loop"
	_loop_check.toggled.connect(_on_loop_toggled)
	row.add_child(_loop_check)
	_curve_check = CheckBox.new()
	_curve_check.text = "Flow"
	_curve_check.tooltip_text = "On: motion flows through each key on one smooth curve.\nOff: every key eases in and out (stops on each key)."
	_curve_check.toggled.connect(_on_curve_toggled)
	row.add_child(_curve_check)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	row.add_child(_transport_button("Undo", _undo_action, "Undo the last change (Ctrl+Z)"))
	row.add_child(_transport_button("Redo", _redo_action, "Redo (Ctrl+Y)"))
	row.add_child(VSeparator.new())
	row.add_child(_transport_button("Revert", _on_revert, "Throw away this clip's saved edit and go back to the generated animation"))
	row.add_child(_transport_button("Reload", _on_reload, "Re-read clips.json"))
	var save := _transport_button("Save", _on_save, "Save this clip and the item placements (the game uses them straight away)")
	save.add_theme_color_override("font_color", ACCENT)
	row.add_child(save)
	return bar


func _build_side_panel() -> Control:
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(316, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var panel := VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_constant_override("separation", 5)
	scroll.add_child(panel)

	panel.add_child(_title("HOW TO"))
	var how := _hint("1. Pick a BODY and a CLIP at the top.\n"
			+ "2. Drag the timeline to the frame you want.\n"
			+ "3. Click a dot on the body and drag it to turn that part. "
			+ "Shift-drag: sideways. Ctrl-drag: twist.\n"
			+ "4. Press Space to play it back.\n"
			+ "5. Save. The game uses it straight away.")
	how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(how)

	panel.add_child(_title("BODY PART"))
	_part_pick = OptionButton.new()
	_part_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_part_pick.item_selected.connect(_on_part_picked)
	panel.add_child(_part_pick)

	for axis in 3:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 4)
		panel.add_child(line)
		var letter := Label.new()
		letter.text = AXIS_NAMES[axis]
		letter.custom_minimum_size = Vector2(42, 0)
		letter.add_theme_color_override("font_color", AXIS_COLORS[axis])
		letter.add_theme_font_size_override("font_size", UTStyle.size(UTStyle.TEXT_HINT))
		line.add_child(letter)
		var slider := HSlider.new()
		slider.min_value = -180
		slider.max_value = 180
		slider.step = 1
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(slider)
		_axis_sliders.append(slider)
		var box := SpinBox.new()
		box.min_value = -180
		box.max_value = 180
		box.step = 1
		box.suffix = "°"
		box.custom_minimum_size = Vector2(84, 0)
		box.value_changed.connect(_on_axis_changed.bind(axis))
		line.add_child(box)
		_axis_boxes.append(box)
		# The slider drives the box, and the box does the edit.
		slider.value_changed.connect(func(v: float) -> void:
			if not _syncing:
				box.value = v)

	var bob_row := HBoxContainer.new()
	panel.add_child(bob_row)
	var bob_label := _hint("Whole body up / down")
	bob_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bob_row.add_child(bob_label)
	_bob_box = SpinBox.new()
	_bob_box.min_value = -30
	_bob_box.max_value = 30
	_bob_box.step = 0.2
	_bob_box.suffix = " %"
	_bob_box.tooltip_text = "Raises or lowers the whole body on this key, as a percentage of its height (a crouch, a hop, the bounce in a run)."
	_bob_box.custom_minimum_size = Vector2(84, 0)
	_bob_box.value_changed.connect(_on_bob_changed)
	bob_row.add_child(_bob_box)

	var part_row := HBoxContainer.new()
	panel.add_child(part_row)
	part_row.add_child(_transport_button("Reset part", _reset_part, "Put the selected part back to its rest angle on this key"))
	part_row.add_child(_transport_button("Reset pose", _reset_pose, "Put every part back to rest on this key"))

	panel.add_child(_title("POSE / KEYS"))
	var keys_row := HBoxContainer.new()
	panel.add_child(keys_row)
	keys_row.add_child(_transport_button("Add key (I)", _insert_key, "Key the pose at the playhead"))
	keys_row.add_child(_transport_button("Delete key (X)", _delete_key, "Remove the selected key"))
	var pose_row := HBoxContainer.new()
	panel.add_child(pose_row)
	pose_row.add_child(_transport_button("Copy", _copy_pose, "Copy the whole pose at the playhead (Ctrl+C)"))
	pose_row.add_child(_transport_button("Paste", _paste_pose, "Paste the copied pose as a key here (Ctrl+V)"))
	pose_row.add_child(_transport_button("Mirror", _mirror_pose, "Swap left and right on this key - pose one step of a walk, copy it, paste it half a cycle later and mirror it"))

	panel.add_child(_title("CLIP"))
	_clip_help = _hint("")
	_clip_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(_clip_help)
	var length_row := HBoxContainer.new()
	panel.add_child(length_row)
	length_row.add_child(_hint("Length"))
	_length_box = SpinBox.new()
	_length_box.min_value = 2
	_length_box.max_value = 1200
	_length_box.step = 1
	_length_box.suffix = " f"
	_length_box.tooltip_text = "Clip length in frames (24 frames = 1 second)."
	_length_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_length_box.value_changed.connect(_on_length_changed)
	length_row.add_child(_length_box)
	var clip_row := HBoxContainer.new()
	panel.add_child(clip_row)
	clip_row.add_child(_transport_button("Start blank", _blank_clip, "Replace this clip with two rest-pose keys, to animate it from nothing"))
	clip_row.add_child(_transport_button("From generated", _regenerate_clip, "Replace this clip with keys sampled from the generated animation"))
	_clip_info = _hint("")
	_clip_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(_clip_info)

	panel.add_child(_title("HELD ITEM"))
	var item_hint := _hint("Where the item sits in the hand, for this body. Drag it in the view, or type exact numbers. Saved with Save.")
	item_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(item_hint)
	var item_row := HBoxContainer.new()
	panel.add_child(item_row)
	_item_side_pick = OptionButton.new()
	_item_side_pick.add_item("Right hand")
	_item_side_pick.add_item("Left hand")
	_item_side_pick.item_selected.connect(_on_item_side_picked)
	item_row.add_child(_item_side_pick)
	_item_pick = OptionButton.new()
	_item_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_item_pick.item_selected.connect(_on_item_picked)
	item_row.add_child(_item_pick)
	var model_row := HBoxContainer.new()
	panel.add_child(model_row)
	_item_path = LineEdit.new()
	_item_path.editable = false
	_item_path.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_item_path.tooltip_text = "The model file this slot loads."
	model_row.add_child(_item_path)
	_item_model_button = _transport_button("MODEL...", _browse_item_model,
			"Replace this item's model with a .glb / .gltf / .obj (written to resources/items/models.json)")
	model_row.add_child(_item_model_button)
	model_row.add_child(_transport_button("Clear", _clear_item_model,
			"Forget the model file and go back to the built-in stand-in"))
	var item_labels: Array[String] = [
		"Move right", "Move up", "Move back", "Tilt", "Turn", "Roll", "Size"]
	for i in 7:
		var line := HBoxContainer.new()
		panel.add_child(line)
		var label := _hint(item_labels[i])
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if i < 6:
			label.add_theme_color_override("font_color", AXIS_COLORS[i % 3])
		line.add_child(label)
		var box := SpinBox.new()
		box.custom_minimum_size = Vector2(104, 0)
		if i < 3:
			box.min_value = -200
			box.max_value = 200
			box.step = 0.5
			box.suffix = " cm"
		elif i < 6:
			box.min_value = -180
			box.max_value = 180
			box.step = 1
			box.suffix = "°"
		else:
			box.min_value = 10
			box.max_value = 500
			box.step = 1
			box.suffix = " %"
			box.value = 100
		box.value_changed.connect(_on_item_value_changed.bind(i))
		line.add_child(box)
		_item_boxes.append(box)
	panel.add_child(_transport_button("Reset item placement", _reset_item, "Back to the default grip for this body, hand and item"))
	_drag_check = CheckBox.new()
	_drag_check.text = "Drag item in the view"
	_drag_check.button_pressed = true
	_drag_check.tooltip_text = "Left-drag the item itself in the 3D preview: across the view, Shift for in / out, Ctrl to turn it."
	_drag_check.toggled.connect(func(on: bool) -> void: _drag_item = on)
	panel.add_child(_drag_check)

	panel.add_child(_title("VIEW"))
	panel.add_child(_hint("Drag empty space: orbit · Wheel: zoom · Middle-drag: pan"))
	_handles_check = CheckBox.new()
	_handles_check.text = "Show the dots"
	_handles_check.button_pressed = true
	_handles_check.toggled.connect(func(on: bool) -> void:
		_handles.show_handles = on
		_handles.queue_redraw())
	panel.add_child(_handles_check)
	panel.add_child(_transport_button("Reset view (F)", _reset_view, "Frame the body again"))
	panel.add_child(_hint("Body turn"))
	var turn := HSlider.new()
	turn.min_value = -180
	turn.max_value = 180
	turn.step = 1
	turn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	turn.value_changed.connect(_on_turn_changed)
	panel.add_child(turn)
	panel.add_child(_transport_button("Fit timeline (Home)", func() -> void: _timeline.frame_all(),
			"Zoom the dope sheet to the whole clip"))

	_status = _hint("")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(_status)
	var keys_hint := _hint("Space play · ←/→ frame · ↑/↓ part · I key · X delete · Ctrl+Z undo · Ctrl+C/V pose · Home fit")
	keys_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(keys_hint)
	return scroll


func _make_theme() -> Theme:
	var theme := Theme.new()
	# One text size for the whole tool, from the shared UI ladder, so labels,
	# spin boxes and buttons read as one interface instead of three.
	theme.default_font_size = UTStyle.size(UTStyle.TEXT_HINT)
	theme.set_stylebox("panel", "PanelContainer", _box(PANEL_BG, 4))
	theme.set_stylebox("normal", "Button", _box(Color(0.2, 0.2, 0.23), 4))
	theme.set_stylebox("hover", "Button", _box(Color(0.27, 0.27, 0.31), 4))
	theme.set_stylebox("pressed", "Button", _box(Color(0.34, 0.29, 0.21), 4))
	theme.set_color("font_color", "Button", Color(0.85, 0.86, 0.9))
	theme.set_color("font_color", "Label", Color(0.82, 0.83, 0.86))
	theme.set_color("font_color", "CheckBox", Color(0.82, 0.83, 0.86))
	theme.set_color("font_color", "ItemList", Color(0.85, 0.86, 0.9))
	theme.set_stylebox("panel", "ItemList", _box(PANEL_BG, 4))
	theme.set_font_size("font_size", "Label", UTStyle.size(UTStyle.TEXT_HINT))
	return theme


func _box(color: Color, pad: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(3)
	box.content_margin_left = pad
	box.content_margin_right = pad
	box.content_margin_top = 2
	box.content_margin_bottom = 2
	return box


func _transport_button(text: String, action: Callable, tooltip: String) -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	return button


func _title(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", UTStyle.size(UTStyle.TEXT_MICRO))
	label.add_theme_color_override("font_color", HINT_COLOR)
	return label


func _hint(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", UTStyle.size(UTStyle.TEXT_MICRO))
	label.add_theme_color_override("font_color", HINT_COLOR)
	return label


# ------------------------------------------------------------------ bodies

## One entry per class that ships a rigged model, plus one per form model.
func _build_catalog() -> void:
	var files := DirAccess.get_files_at("res://resources/classes")
	files.sort()
	for file in files:
		if not file.ends_with(".tres"):
			continue
		var class_data: Resource = load("res://resources/classes/" + file)
		if class_data == null or class_data.get("rigged_model") == null:
			continue
		var name := String(class_data.get("class_display_name"))
		_catalog.append({"label": name, "class_data": class_data, "form": &""})
		var forms: Variant = class_data.get("form_models")
		if forms is Dictionary:
			for form in forms:
				_catalog.append({
					"label": "%s (%s)" % [name, String(form)],
					"class_data": class_data,
					"form": StringName(form),
				})
	_populate_bodies()


func _populate_bodies() -> void:
	_body_pick.clear()
	for entry in _catalog:
		_body_pick.add_item(String(entry["label"]))
	if _catalog.is_empty():
		_status.text = "No rigged models found. Convert a PMX first (tools/pmx_to_glb.py)."
		return
	_body_pick.select(0)
	_on_body_selected(0)


func _on_body_selected(index: int) -> void:
	if index < 0 or index >= _catalog.size():
		return
	var entry: Dictionary = _catalog[index]
	var class_data: Resource = entry["class_data"]
	_set_playing(false)
	_keys.clear()
	_selected = -1
	_time = 0.0
	_animator.manual_pose = true
	_animator.configure(class_data)
	var form: StringName = entry["form"]
	if form != &"":
		_animator.set_form(form)
	_animator.manual_pose = true
	_frame_camera()
	_populate_parts()
	_populate_clips()
	_populate_items(class_data)
	if _animator.get_backend() == CharacterAnimatorScript.Backend.NONE:
		_status.text = "This body failed to load (see the Output panel)."
		_sync_all()
	elif _parts.is_empty():
		# A model that came with its own animations baked in (Sans): there is
		# no part map to pose it with, so it can be played back but not edited.
		_status.text = ("This body uses the animations that came inside its model file. "
				+ "You can play them here, but they are edited in Blender, not in this tool.")


func _frame_camera() -> void:
	# The model's fit transform lands on the next frame, so bounds read straight
	# after configure() still describe the unscaled asset.
	await get_tree().process_frame
	await get_tree().process_frame
	var bounds: AABB = _animator.get_world_aabb()
	var height := clampf(bounds.size.y, 0.6, 6.0)
	_nav_target = Vector3(0.0, height * 0.55, 0.0)
	_nav_dist = clampf(height * 2.2, 1.6, 16.0)
	_nav_yaw = _front_yaw()
	_nav_pitch = 8.0
	_apply_view()


## Yaw that looks at the body's front. Rigs are turned by
## [member CharacterAnimator.rigged_yaw_degrees] so their forward matches -Z,
## and framing from the default side (+Z) would show the back - which on a
## caped model is just a cone of cloth.
func _front_yaw() -> float:
	if _animator != null and _animator.get_backend() == CharacterAnimatorScript.Backend.SKINNED:
		return float(_animator.rigged_yaw_degrees)
	return 0.0


# -------------------------------------------------------------------- view

## Places the camera on its orbit around [member _nav_target].
func _apply_view() -> void:
	if _camera == null:
		return
	var yaw := deg_to_rad(_nav_yaw)
	var pitch := deg_to_rad(clampf(_nav_pitch, -88.0, 88.0))
	var offset := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * _nav_dist
	_camera.look_at_from_position(_nav_target + offset, _nav_target, Vector3.UP)
	if _gizmo != null:
		# _build_stage() calls this before the panel is in the tree, where
		# global_transform warns and returns identity.
		_gizmo.cam_basis = (_camera.global_transform.basis if _camera.is_inside_tree()
				else _camera.transform.basis)
		_gizmo.queue_redraw()


func _on_view_gui_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed:
		return
	match button.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			_zoom_view(0.88)
		MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_view(1.0 / 0.88)
		MOUSE_BUTTON_LEFT:
			# A dot under the cursor: select that part and turn it by dragging.
			var hit: int = _handles.pick(button.position) if _handles != null else -1
			if hit >= 0 and not _keys.is_empty():
				_on_part_picked(hit)
				_push_undo("drag%d" % Time.get_ticks_msec())
				_nav_drag = 3
			elif _drag_item and _held != null and is_instance_valid(_held) and _held.has_item():
				# Drag the item itself instead of orbiting the camera.
				_nav_drag = 4
			else:
				_nav_drag = 1
		MOUSE_BUTTON_RIGHT:
			_nav_drag = 1
		MOUSE_BUTTON_MIDDLE:
			_nav_drag = 2
		_:
			return
	accept_event()


## Motion keeps coming after the cursor leaves the preview, so drags read here.
func _input(event: InputEvent) -> void:
	if _nav_drag == 0:
		return
	var motion := event as InputEventMouseMotion
	if motion != null:
		if _nav_drag == 3:
			_drag_rotate(motion)
		elif _nav_drag == 4:
			_drag_item_place(motion)
		else:
			_orbit_or_pan(motion.relative)
		get_viewport().set_input_as_handled()
		return
	var button := event as InputEventMouseButton
	if button != null and not button.pressed:
		_nav_drag = 0


func _orbit_or_pan(relative: Vector2) -> void:
	if _nav_drag == 2:
		var basis := _camera.global_transform.basis
		_nav_target += (-basis.x * relative.x + basis.y * relative.y) * (0.0022 * _nav_dist)
	else:
		_nav_yaw = wrapf(_nav_yaw - relative.x * 0.45, -180.0, 180.0)
		_nav_pitch = clampf(_nav_pitch + relative.y * 0.45, -88.0, 88.0)
	_apply_view()


func _zoom_view(factor: float) -> void:
	_nav_dist = clampf(_nav_dist * factor, 0.8, 20.0)
	_apply_view()


func _on_gizmo_dragged(relative: Vector2) -> void:
	_nav_yaw = wrapf(_nav_yaw - relative.x * 0.6, -180.0, 180.0)
	_nav_pitch = clampf(_nav_pitch + relative.y * 0.6, -88.0, 88.0)
	_apply_view()


func _on_gizmo_axis(yaw: float, pitch: float) -> void:
	_nav_yaw = yaw
	_nav_pitch = pitch
	_apply_view()


func _reset_view() -> void:
	_frame_camera()


func _populate_parts() -> void:
	_parts = _animator.get_rig_parts()
	_part_pick.clear()
	for part in _parts:
		_part_pick.add_item(_part_name(String(part)))
	_selected_part = 0
	_part = StringName(_parts[0]) if not _parts.is_empty() else &""
	if not _parts.is_empty():
		_part_pick.select(0)


# ------------------------------------------------------------------- clips

func _populate_clips() -> void:
	_clip_pick.clear()
	var available: Array[StringName] = []
	for clip in GAME_CLIPS:
		if _animator.get_clip_length(clip) > 0.0:
			available.append(clip)
	for clip in available:
		_clip_pick.add_item(String(clip))
	if available.is_empty():
		_clip_info.text = ""
		_status.text = ("Stand-in body: preview only, its animation is procedural."
				if _animator.get_backend() == CharacterAnimatorScript.Backend.TEMP
				else "This body has no animation clips to edit.")
		_sync_all()
		return
	_clip_pick.select(0)
	_load_clip(available[0])


func _on_clip_selected(index: int) -> void:
	if index < 0 or index >= _clip_pick.item_count:
		return
	_load_clip(StringName(_clip_pick.get_item_text(index)))


func _load_clip(clip: StringName) -> void:
	_clip = clip
	_undo.clear()
	_redo.clear()
	_dirty = false
	if _clip_help != null:
		_clip_help.text = String(CLIP_HELP.get(clip, ""))
	for i in _clip_pick.item_count:
		if _clip_pick.get_item_text(i) == String(clip):
			_clip_pick.select(i)
	_set_playing(false)
	var saved: Dictionary = AnimStore.get_clip(_animator.get_rig_key(), clip)
	if saved.is_empty():
		_length = maxf(_animator.get_clip_length(clip), 0.05)
		_loop = LOOPING.has(clip)
		_interp = AnimStore.INTERP_CUBIC
		_keys = _seed_keys(clip)
		_status.text = "This is the generated animation. Click a dot on the body and drag to change it, then Save."
	else:
		_length = float(saved["length"])
		_loop = bool(saved["loop"])
		_interp = str(saved.get("interp", AnimStore.INTERP_SMOOTH))
		_keys = (saved["keys"] as Array).duplicate(true)
		_status.text = "Editing the saved clip for %s." % String(_animator.get_rig_key())
	_sort_keys()
	_time = 0.0 if _keys.is_empty() else float(_keys[0]["t"])
	_selected = 0 if not _keys.is_empty() else -1
	_frame_box.max_value = maxf(round(_length * FPS), 2.0)
	_length_box.set_value_no_signal(maxf(round(_length * FPS), 2.0))
	_loop_check.set_pressed_no_signal(_loop)
	_curve_check.set_pressed_no_signal(_interp == AnimStore.INTERP_CUBIC)
	_clip_info.text = "%s · %d keys · %s" % [
		String(_animator.get_rig_key()), _keys.size(), "loop" if _loop else "once"]
	_sync_all()


## Starting keys for a clip with no saved edit: the generated placeholder,
## sampled at the start, middle and end so there is a curve to shape.
func _seed_keys(clip: StringName) -> Array:
	if _animator.get_backend() == CharacterAnimatorScript.Backend.RIGID:
		var lib: Dictionary = PS1AnimScript.library()
		if not lib.has(String(clip)):
			return []
		var from_library := []
		for entry in lib[String(clip)]["keys"]:
			var pose := {}
			for id in entry["pose"]:
				if int(id) >= 0 and int(id) < RIGID_PARTS.size():
					pose[RIGID_PARTS[int(id)]] = entry["pose"][id]
			from_library.append({"t": float(entry["t"]), "pose": pose})
		return from_library

	var first: Dictionary = _animator.placeholder_pose(clip, 0.0)
	if first.is_empty():
		return []
	# Enough keys to keep the shape of the generated motion (three keys turned
	# a windup, a swing and a recovery into one slow wave), few enough to edit:
	# about one every sixth of a second, on whole frames.
	var steps := clampi(int(round(_length * 6.0)), 4, 12)
	var seeded := []
	var used := {}
	for i in steps + 1:
		var t := _length * float(i) / float(steps)
		if i < steps:
			t = round(t * FPS) / FPS
		if used.has(_frame_of(t)):
			continue
		used[_frame_of(t)] = true
		var pose: Dictionary = first if (_loop and i == steps) else _animator.placeholder_pose(clip, t)
		seeded.append({"t": t, "pose": pose.duplicate(true)})
	return seeded


# ------------------------------------------------------------------ frames

func _frame_of(seconds: float) -> int:
	return int(round(seconds * FPS))


func _snap_time(seconds: float) -> float:
	if not _snap:
		return seconds
	return round(seconds * FPS) / FPS


## Index of the key sitting exactly on [param seconds] (within half a frame).
func _key_index_at(seconds: float) -> int:
	var tolerance := 0.5 / FPS
	for i in _keys.size():
		if absf(float(_keys[i]["t"]) - seconds) <= tolerance:
			return i
	return -1


func _sort_keys() -> void:
	_keys.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["t"]) < float(b["t"]))


# ------------------------------------------------------------------ posing

## Pose between the surrounding keys, through AnimStore.sample() - the same
## function the game's mmd_rig.gd bakes clips with - so the preview is the
## played curve.
func _pose_at(seconds: float) -> Dictionary:
	if _keys.is_empty():
		return {}
	return AnimStore.sample({"keys": _keys, "length": _length, "loop": _loop,
			"interp": _interp}, seconds)


## Interpolates two poses part by part. A pose also carries non-rotation entries
## (mmd_rig's "bob" float), so only Vector3 channels lerp as rotations.
func _mix_pose(a: Dictionary, b: Dictionary, f: float) -> Dictionary:
	var out := {}
	for part in a:
		var from: Variant = a[part]
		var to: Variant = b[part] if b.has(part) else from
		if from is Vector3 and to is Vector3:
			out[part] = (from as Vector3).lerp(to, f)
		elif from is float and to is float:
			out[part] = lerpf(from, to, f)
		else:
			out[part] = from
	for part in b:
		if not out.has(part):
			out[part] = b[part]
	return out


## The euler rotation stored for [param part], whether the pose was keyed by
## String or StringName. Anything that is not a rotation reads as zero.
func _pose_value(pose: Dictionary, part: Variant) -> Vector3:
	var value: Variant = null
	if pose.has(part):
		value = pose[part]
	elif pose.has(String(part)):
		value = pose[String(part)]
	elif pose.has(StringName(part)):
		value = pose[StringName(part)]
	return value if value is Vector3 else Vector3.ZERO


func _apply_time() -> void:
	if _animator == null or _animator.get_backend() == CharacterAnimatorScript.Backend.NONE:
		return
	var pose := _pose_at(_time)
	if not pose.is_empty():
		_animator.apply_pose_now(pose)


func _select_key(index: int, move_playhead: bool = true) -> void:
	if index < 0 or index >= _keys.size():
		return
	_selected = index
	if move_playhead:
		_time = clampf(float(_keys[index]["t"]), 0.0, _length)
	_sync_all()


## The key an edit at the playhead lands on: the one already there, a new one
## when Auto-Key is on, otherwise the selected key. -1 when there is none.
func _edit_key() -> int:
	if _keys.is_empty():
		return -1
	var seconds := _snap_time(_time)
	var index := _key_index_at(seconds)
	if index < 0 and _auto_key:
		index = _add_key_at(seconds)
	if index < 0:
		index = _selected
	if index >= 0:
		_selected = index
		_time = float(_keys[index]["t"])
	return index


func _part_name(part: String) -> String:
	return String(PART_NAMES.get(part, part))


func _on_axis_changed(value: float, axis: int) -> void:
	if _syncing or _part == &"" or _keys.is_empty():
		return
	_push_undo("axis%d_%s" % [axis, _part])
	var index := _edit_key()
	if index < 0:
		return
	var pose: Dictionary = _keys[index]["pose"]
	var rotation := _pose_value(pose, _part)
	rotation[axis] = deg_to_rad(value)
	pose[_part] = rotation
	_touch()
	_status.text = "Frame %d: %s, %s %+.0f°" % [
		_frame_of(_time), _part_name(String(_part)), AXIS_NAMES[axis].to_lower(), value]


## Dragging a dot: up/down bends the part, left/right twists it with Ctrl and
## swings it sideways with Shift; plain left/right swings whichever of the two
## the part mostly uses (sideways for a limb root, twist for the spine).
func _drag_rotate(motion: InputEventMouseMotion) -> void:
	if _part == &"" or _keys.is_empty():
		return
	var index := _edit_key()
	if index < 0:
		return
	var pose: Dictionary = _keys[index]["pose"]
	var rotation := _pose_value(pose, _part)
	var step := deg_to_rad(0.5)
	if motion.shift_pressed:
		rotation.z = clampf(rotation.z + motion.relative.x * step, -PI, PI)
	elif motion.ctrl_pressed:
		rotation.y = clampf(rotation.y + motion.relative.x * step, -PI, PI)
	else:
		rotation.x = clampf(rotation.x - motion.relative.y * step, -PI, PI)
		var name := String(_part)
		var twisty := name in ["hips", "spine", "spine2", "neck", "head", "torso"]
		if twisty:
			rotation.y = clampf(rotation.y + motion.relative.x * step, -PI, PI)
		else:
			rotation.z = clampf(rotation.z + motion.relative.x * step, -PI, PI)
	pose[_part] = rotation
	_touch()
	_status.text = "Frame %d: %s  bend %+.0f°  twist %+.0f°  side %+.0f°" % [
		_frame_of(_time), _part_name(String(_part)),
		rad_to_deg(rotation.x), rad_to_deg(rotation.y), rad_to_deg(rotation.z)]


## Left-drag with an item shown: move it across the view; Shift moves it in
## and out; Ctrl turns it. The numbers on the left follow along, and Save keeps
## the placement with the clips.
func _drag_item_place(motion: InputEventMouseMotion) -> void:
	if _item_id == "" or _held == null or not is_instance_valid(_held) or _camera == null:
		return
	var slot := _held.get_parent() as Node3D
	if slot == null:
		return
	var o: Dictionary = ItemStore.get_offset(_animator.get_rig_key(), _item_side, _item_id)
	var pos: Vector3 = o["pos"]
	var rot: Vector3 = o["rot"]
	if motion.ctrl_pressed:
		rot += Vector3(motion.relative.y, motion.relative.x, 0.0) * 0.5
	else:
		# Metres per pixel, scaled by the zoom, so a drag feels the same at any
		# distance from the body.
		var step := 0.0012 * _nav_dist
		var basis := _camera.global_transform.basis
		var world := basis.x * motion.relative.x * step - basis.y * motion.relative.y * step
		if motion.shift_pressed:
			world = -basis.z * (motion.relative.x - motion.relative.y) * step
		# The saved offset is relative to the hand slot, so bring the screen
		# direction into the slot's own frame.
		pos += slot.global_basis.orthonormalized().inverse() * world
	ItemStore.set_offset(_animator.get_rig_key(), _item_side, _item_id, pos, rot, float(o["scale"]))
	_dirty = true
	_sync_item_fields()
	_status.text = "Item %s: %+.0f / %+.0f / %+.0f cm, turn %+.0f / %+.0f / %+.0f°." % [
		_item_id, pos.x * 100.0, pos.y * 100.0, pos.z * 100.0, rot.x, rot.y, rot.z]


func _on_bob_changed(value: float) -> void:
	if _syncing or _keys.is_empty():
		return
	_push_undo("bob")
	var index := _edit_key()
	if index < 0:
		return
	_keys[index]["pose"]["bob"] = value / 100.0
	_touch()


## After any change to the clip: push it to the preview and the widgets.
func _touch() -> void:
	_dirty = true
	_stage()
	_sync_all()


func _reset_part() -> void:
	if _part == &"" or _keys.is_empty():
		return
	_push_undo("reset_part")
	var index := _edit_key()
	if index < 0:
		return
	_keys[index]["pose"][_part] = Vector3.ZERO
	_touch()
	_status.text = "%s back to rest on frame %d." % [_part_name(String(_part)), _frame_of(_time)]


func _reset_pose() -> void:
	if _keys.is_empty():
		return
	_push_undo("reset_pose")
	var index := _edit_key()
	if index < 0:
		return
	var pose: Dictionary = _keys[index]["pose"]
	for part in pose.keys():
		pose[part] = Vector3.ZERO if pose[part] is Vector3 else 0.0
	_touch()
	_status.text = "Rest pose on frame %d." % _frame_of(_time)


func _copy_pose() -> void:
	var pose := _pose_at(_time)
	if pose.is_empty():
		return
	_pose_clipboard = pose.duplicate(true)
	_status.text = "Copied the pose on frame %d." % _frame_of(_time)


func _paste_pose() -> void:
	if _pose_clipboard.is_empty():
		_status.text = "Nothing copied yet. Copy a pose first."
		return
	if _keys.is_empty():
		return
	_push_undo("paste")
	var was_auto := _auto_key
	_auto_key = true
	var index := _edit_key()
	_auto_key = was_auto
	if index < 0:
		return
	_keys[index]["pose"] = _pose_clipboard.duplicate(true)
	_touch()
	_status.text = "Pasted the pose on frame %d." % _frame_of(_time)


## Swaps left and right on the key at the playhead. Sided parts trade values
## (the rig already mirrors their axes); centre parts flip their twist and lean.
func _mirror_pose() -> void:
	if _keys.is_empty():
		return
	_push_undo("mirror")
	var index := _edit_key()
	if index < 0:
		return
	var pose: Dictionary = _keys[index]["pose"]
	var out := {}
	for part in pose:
		var name := String(part)
		var value: Variant = pose[part]
		var other := name
		if name.ends_with("_L"):
			other = name.trim_suffix("_L") + "_R"
		elif name.ends_with("_R"):
			other = name.trim_suffix("_R") + "_L"
		elif name.ends_with("_l"):
			other = name.trim_suffix("_l") + "_r"
		elif name.ends_with("_r"):
			other = name.trim_suffix("_r") + "_l"
		if other == name and value is Vector3:
			var v: Vector3 = value
			value = Vector3(v.x, -v.y, -v.z)
		# Keep the key type the pose already uses (String or StringName).
		out[StringName(other) if part is StringName else other] = value
	_keys[index]["pose"] = out
	_touch()
	_status.text = "Mirrored the pose on frame %d." % _frame_of(_time)


func _blank_clip() -> void:
	if _animator.get_backend() == CharacterAnimatorScript.Backend.NONE or _parts.is_empty():
		return
	_push_undo("blank")
	var rest := {}
	for part in _parts:
		rest[String(part)] = Vector3.ZERO
	if _animator.get_backend() == CharacterAnimatorScript.Backend.SKINNED:
		rest["bob"] = 0.0
	_keys = [{"t": 0.0, "pose": rest.duplicate(true)}, {"t": _length, "pose": rest.duplicate(true)}]
	_time = 0.0
	_selected = 0
	_touch()
	_status.text = "Blank clip: every part at rest. Move along the timeline and pose."


func _regenerate_clip() -> void:
	var seeded := _seed_keys(_clip)
	if seeded.is_empty():
		_status.text = "This body has no generated animation for this clip."
		return
	_push_undo("regen")
	_keys = seeded
	_sort_keys()
	_time = 0.0
	_selected = 0
	_touch()
	_status.text = "Keys taken from the generated animation."


# -------------------------------------------------------------- undo / redo

func _snapshot() -> Dictionary:
	return {"keys": _keys.duplicate(true), "length": _length, "loop": _loop,
			"interp": _interp, "time": _time, "selected": _selected}


## Remembers the clip before a change. A run of the same kind of change (one
## slider being dragged) inside half a second is one undo step.
func _push_undo(tag: String) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if tag == _undo_tag and now - _undo_time < 0.5 and not _undo.is_empty():
		_undo_time = now
		return
	_undo_tag = tag
	_undo_time = now
	_undo.append(_snapshot())
	if _undo.size() > UNDO_LIMIT:
		_undo.pop_front()
	_redo.clear()


func _restore(state: Dictionary) -> void:
	_keys = (state["keys"] as Array).duplicate(true)
	_length = float(state["length"])
	_loop = bool(state["loop"])
	_interp = str(state.get("interp", _interp))
	_curve_check.set_pressed_no_signal(_interp == AnimStore.INTERP_CUBIC)
	_time = float(state["time"])
	_selected = clampi(int(state["selected"]), -1, _keys.size() - 1)
	_frame_box.max_value = maxf(round(_length * FPS), 2.0)
	_length_box.set_value_no_signal(maxf(round(_length * FPS), 2.0))
	_loop_check.set_pressed_no_signal(_loop)
	_undo_tag = ""
	_stage()
	_refresh()
	_sync_all()


func _undo_action() -> void:
	if _undo.is_empty():
		_status.text = "Nothing to undo."
		return
	_redo.append(_snapshot())
	_restore(_undo.pop_back())
	_status.text = "Undo."


func _redo_action() -> void:
	if _redo.is_empty():
		_status.text = "Nothing to redo."
		return
	_undo.append(_snapshot())
	_restore(_redo.pop_back())
	_status.text = "Redo."


# ---------------------------------------------------------------- overlays

## Per frame: the joint dots follow the body, and the held item follows the hand.
func _update_overlays() -> void:
	if _animator.has_method(&"update_hand_slots_now"):
		_animator.update_hand_slots_now()
	if _held != null and is_instance_valid(_held):
		_held.update_grip()
	if _handles == null or _camera == null:
		return
	var points := []
	for i in _parts.size():
		var where: Variant = _animator.get_part_position(String(_parts[i]))
		if where == null or _camera.is_position_behind(where):
			continue
		points.append({"pos": _camera.unproject_position(where), "part": i,
				"name": _part_name(String(_parts[i]))})
	_handles.points = points
	_handles.selected = _selected_part
	_handles.hovered = _handles.pick(_handles.get_local_mouse_position())
	_handles.queue_redraw()


# --------------------------------------------------------------- held item

func _populate_items(class_data: Resource) -> void:
	_item_entries = [{"label": "(nothing)", "id": "", "model": null, "style": &"", "length": 0.0}]
	var model: Variant = class_data.get("melee_model")
	if model is PackedScene:
		var id := (model as PackedScene).resource_path.get_file().get_basename()
		_item_entries.append({"label": id + " (this fighter's)", "id": id, "model": model,
				"style": &"", "length": float(class_data.get("melee_model_length"))})
	var own_style := String(class_data.get("melee_style")) if class_data.get("melee_style") != null else ""
	var own_id := ""
	if _item_entries.size() > 1:
		own_id = String(_item_entries[1]["id"])
	# Every slot in resources/items/models.json, in manifest order: adding or
	# replacing a slot's model there shows up here without touching this tool.
	for id in ItemModels.slot_ids():
		var key := String(id)
		if key == own_id:
			continue  # already offered as this fighter's own weapon
		var label := key.replace("armor_", "").replace("_", " ")
		if ItemModels.has_model(id):
			label += "  *"
		if key == own_style:
			label += " (this fighter's)"
		_item_entries.append({"label": label, "id": key, "model": null,
				"style": id, "length": 0.0})
	_item_pick.clear()
	var pick := 0
	for i in _item_entries.size():
		_item_pick.add_item(String(_item_entries[i]["label"]))
		if String(_item_entries[i]["label"]).ends_with("(this fighter's)") and pick == 0:
			pick = i
	_item_pick.select(pick)
	_show_item(pick)


func _on_item_side_picked(index: int) -> void:
	_item_side = "R" if index == 0 else "L"
	_show_item(_item_pick.selected)


func _on_item_picked(index: int) -> void:
	_show_item(index)


## Puts the chosen item in the chosen hand of the preview body.
func _show_item(index: int) -> void:
	if _held != null and is_instance_valid(_held):
		_held.queue_free()
	_held = null
	if index < 0 or index >= _item_entries.size():
		return
	var entry: Dictionary = _item_entries[index]
	_item_id = String(entry["id"])
	_item_in_manifest = _item_id != "" and entry["style"] != &""
	var model_entry: Variant = entry["model"]
	if model_entry is PackedScene:
		_item_model_path = (model_entry as PackedScene).resource_path
	elif _item_id != "":
		_item_model_path = ItemModels.model_path(StringName(_item_id))
	else:
		_item_model_path = ""
	if _item_id != "" and _animator.get_backend() != CharacterAnimatorScript.Backend.NONE:
		_held = HeldItemScript.new()
		_held.name = "Held_" + _item_side
		_held.side = _item_side
		_held.anchor = _animator
		_animator.hand_slot(_item_side).add_child(_held)
		_held.equip(entry["model"], entry["style"], float(entry["length"]))
	_sync_item_fields()


func _sync_item_fields() -> void:
	var o: Dictionary = ItemStore.get_offset(_animator.get_rig_key(), _item_side, _item_id)
	var pos: Vector3 = o["pos"]
	var rot: Vector3 = o["rot"]
	var values := [pos.x * 100.0, pos.y * 100.0, pos.z * 100.0, rot.x, rot.y, rot.z, float(o["scale"]) * 100.0]
	for i in 7:
		_item_boxes[i].set_value_no_signal(values[i])
		_item_boxes[i].editable = _item_id != ""
	if _item_path != null:
		if _item_id == "":
			_item_path.text = ""
		elif _item_model_path.is_empty():
			_item_path.text = "(built-in stand-in)"
		else:
			_item_path.text = _item_model_path
		_item_path.tooltip_text = _item_path.text
	if _item_model_button != null:
		_item_model_button.disabled = not _item_in_manifest


func _on_item_value_changed(_value: float, _index: int) -> void:
	if _item_id == "":
		return
	var b := _item_boxes
	ItemStore.set_offset(_animator.get_rig_key(), _item_side, _item_id,
			Vector3(b[0].value, b[1].value, b[2].value) / 100.0,
			Vector3(b[3].value, b[4].value, b[5].value), b[6].value / 100.0)
	_dirty = true
	_status.text = "Item placement changed for %s (%s hand). Save to keep it." % [
		String(_animator.get_rig_key()), "right" if _item_side == "R" else "left"]


func _reset_item() -> void:
	if _item_id == "":
		return
	ItemStore.set_offset(_animator.get_rig_key(), _item_side, _item_id, Vector3.ZERO, Vector3.ZERO, 1.0)
	_sync_item_fields()
	_status.text = "Item back to the default grip."


## Replaces the selected slot's model file, writing it into the manifest the
## game loads. A fighter's own weapon is not a manifest slot, so it is skipped.
func _browse_item_model() -> void:
	if _item_id == "" or not _item_in_manifest:
		_status.text = "Pick an item slot first (a fighter's own weapon is not a slot)."
		return
	var dialog := FileDialog.new()
	dialog.title = "Model for %s" % _item_id
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_RESOURCES
	dialog.filters = PackedStringArray(["*.glb, *.gltf, *.obj ; 3D model"])
	dialog.use_native_dialog = true
	dialog.file_selected.connect(_on_item_model_picked)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.7)


func _on_item_model_picked(path: String) -> void:
	for child in get_children():
		if child is FileDialog:
			child.queue_free()
	var err := ItemModels.set_model_path(StringName(_item_id), path)
	if err != OK:
		_status.text = "Could not write %s (%s)." % [ItemModels.MANIFEST_PATH, error_string(err)]
		return
	_dirty = true
	_show_item(_item_pick.selected)
	_status.text = "%s now uses %s. The model is saved at once; Save keeps the placements." % [
		_item_id, path.get_file()]


func _clear_item_model() -> void:
	if _item_id == "" or not _item_in_manifest:
		return
	ItemModels.set_model_path(StringName(_item_id), "")
	_show_item(_item_pick.selected)
	_status.text = "%s is back to the built-in stand-in." % _item_id


func _sync_fields() -> void:
	_syncing = true
	var rotation := Vector3.ZERO
	if _part != &"":
		rotation = _pose_value(_pose_at(_time), _part)
	for axis in 3:
		_axis_boxes[axis].set_value_no_signal(snappedf(rad_to_deg(rotation[axis]), 0.1))
		_axis_boxes[axis].editable = _part != &""
		_axis_sliders[axis].set_value_no_signal(rad_to_deg(rotation[axis]))
		_axis_sliders[axis].editable = _part != &""
	var pose_now := _pose_at(_time)
	var has_bob := pose_now.has("bob") or pose_now.has(&"bob")
	_bob_box.editable = has_bob
	if has_bob:
		var bob: Variant = pose_now.get("bob", pose_now.get(&"bob", 0.0))
		_bob_box.set_value_no_signal(float(bob) * 100.0)
	if _part_pick.item_count > _selected_part and _selected_part >= 0:
		_part_pick.select(_selected_part)
	_syncing = false


func _sync_all() -> void:
	_sync_fields()
	_sync_transport()
	_sync_timeline()
	_apply_time()


func _sync_transport() -> void:
	_time = clampf(_time, 0.0, _length)
	_frame_box.set_value_no_signal(float(_frame_of(_time)))
	_frame_label.text = "/ %d" % _frame_of(_length)
	_timeline.time = _time
	_timeline.queue_redraw()


func _sync_timeline() -> void:
	_timeline.rows = _parts.map(func(part: Variant) -> String: return _part_name(String(part)))
	_timeline.keys = _keys
	_timeline.duration = _length
	_timeline.fps = FPS
	_timeline.snap = _snap
	_timeline.selected_key = _selected
	_timeline.selected_part = _selected_part
	_timeline.time = _time
	_timeline.queue_redraw()


# ------------------------------------------------------------------- input

## Blender-style shortcuts, but only while focus is inside the panel: in the
## editor, Delete and friends belong to Godot whenever the tool is not in use.
## Ctrl+S is deliberately not bound - that is the editor's Save Scene.
func _shortcut_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	# Let a SpinBox's text field have the keyboard while it is focused.
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return
	if not _has_local_focus():
		return
	var handled := true
	if key.ctrl_pressed or key.meta_pressed:
		match key.keycode:
			KEY_Z:
				if key.shift_pressed:
					_redo_action()
				else:
					_undo_action()
			KEY_Y:
				_redo_action()
			KEY_C:
				_copy_pose()
			KEY_V:
				_paste_pose()
			_:
				handled = false
		if handled:
			get_viewport().set_input_as_handled()
		return
	match key.keycode:
		KEY_SPACE:
			_toggle_play()
		KEY_LEFT:
			_step_frames(-10 if key.shift_pressed else -1)
		KEY_RIGHT:
			_step_frames(10 if key.shift_pressed else 1)
		KEY_UP:
			_on_part_picked(maxi(_selected_part - 1, 0))
		KEY_DOWN:
			_on_part_picked(mini(_selected_part + 1, _parts.size() - 1))
		KEY_I:
			_insert_key()
		KEY_F:
			_reset_view()
		KEY_X, KEY_DELETE:
			_delete_key()
		KEY_HOME:
			_timeline.frame_all()
		_:
			handled = false
	if handled:
		get_viewport().set_input_as_handled()


## True while keyboard focus is on this panel or one of its children.
func _has_local_focus() -> bool:
	var owner := get_viewport().gui_get_focus_owner()
	return owner != null and (owner == self or is_ancestor_of(owner))


func _toggle_play() -> void:
	_set_playing(not _playing)


func _set_playing(on: bool) -> void:
	_playing = on
	if _play_button != null:
		_play_button.text = "❚❚" if on else "▶"


func _step_frames(frames: int) -> void:
	_playing = false
	_play_button.text = "▶"
	_time = clampf(float(_frame_of(_time) + frames) / FPS, 0.0, _length)
	_sync_all()


func _step_to_edge(direction: int) -> void:
	_time = 0.0 if direction < 0 else _length
	_sync_all()


func _on_scrubbed(seconds: float) -> void:
	_set_playing(false)
	_time = clampf(seconds, 0.0, _length)
	_sync_transport()
	_sync_fields()
	_apply_time()


func _on_frame_box_changed(value: float) -> void:
	if _syncing:
		return
	_time = clampf(value / FPS, 0.0, _length)
	_sync_all()


func _on_part_picked(index: int) -> void:
	if index < 0 or index >= _parts.size():
		return
	_selected_part = index
	_part = StringName(_parts[index])
	_part_pick.select(index)
	_sync_fields()
	_sync_timeline()


func _on_key_picked(index: int, part: int) -> void:
	if part >= 0 and part < _parts.size():
		_selected_part = part
		_part = StringName(_parts[part])
		_part_pick.select(part)
	_select_key(index)


func _on_key_moved(index: int, seconds: float) -> void:
	if index < 0 or index >= _keys.size():
		return
	_push_undo("move_key")
	_dirty = true
	var moved: Variant = _keys[index]
	if _selected >= 0 and _selected < _keys.size():
		moved = _keys[_selected]
	moved["t"] = clampf(seconds, 0.0, _length)
	_sort_keys()
	_selected = _keys.find(moved)
	_time = float(moved["t"])
	_stage()
	_sync_all()


func _on_key_move_finished() -> void:
	_refresh()
	_status.text = "Retimed key to frame %d." % _frame_of(_time)


func _insert_key() -> void:
	if _animator.get_backend() == CharacterAnimatorScript.Backend.NONE:
		return
	var seconds := _snap_time(_time)
	var existing := _key_index_at(seconds)
	if existing >= 0:
		_select_key(existing)
		_status.text = "There is already a key on frame %d." % _frame_of(seconds)
		return
	_push_undo("insert")
	var index := _add_key_at(seconds)
	if index < 0:
		_status.text = "This body has no pose to key."
		return
	_dirty = true
	_select_key(index)
	_stage()
	_status.text = "Inserted a key on frame %d." % _frame_of(seconds)


## Adds a key at [param seconds] from the pose shown there and returns its index.
func _add_key_at(seconds: float) -> int:
	var pose := _pose_at(seconds)
	if pose.is_empty():
		pose = _animator.placeholder_pose(_clip, seconds)
	if pose.is_empty():
		return -1
	_keys.append({"t": clampf(seconds, 0.0, _length), "pose": pose.duplicate(true)})
	_sort_keys()
	return _key_index_at(clampf(seconds, 0.0, _length))


func _delete_key() -> void:
	if _selected < 0 or _selected >= _keys.size():
		_status.text = "Select a key first."
		return
	if _keys.size() <= 2:
		_status.text = "A clip needs at least two keys."
		return
	_push_undo("delete")
	_dirty = true
	_keys.remove_at(_selected)
	_selected = mini(_selected, _keys.size() - 1)
	_select_key(_selected)
	_stage()
	_refresh()
	_status.text = "Deleted a key."


func _on_length_changed(frames: float) -> void:
	if _syncing:
		return
	_push_undo("length")
	_dirty = true
	_length = maxf(frames / FPS, 2.0 / FPS)
	for entry in _keys:
		entry["t"] = minf(float(entry["t"]), _length)
	if not _keys.is_empty():
		(_keys[_keys.size() - 1] as Dictionary)["t"] = _length
	_sort_keys()
	_time = minf(_time, _length)
	_frame_box.max_value = maxf(frames, 2.0)
	_stage()
	_sync_all()


func _on_snap_toggled(on: bool) -> void:
	_snap = on
	if _timeline != null:
		_timeline.snap = on


func _on_auto_key_toggled(on: bool) -> void:
	_auto_key = on


func _on_loop_toggled(on: bool) -> void:
	_loop = on
	_stage()
	_sync_timeline()


func _on_curve_toggled(on: bool) -> void:
	_push_undo("interp")
	_interp = AnimStore.INTERP_CUBIC if on else AnimStore.INTERP_SMOOTH
	_stage()
	_refresh()
	_apply_time()


func _on_turn_changed(value: float) -> void:
	_spin_root.rotation_degrees.y = value


# -------------------------------------------------------------------- files

## Pushes the in-memory clip into the store (memory only; Save writes it).
func _stage() -> void:
	if _animator == null or _animator.get_backend() == CharacterAnimatorScript.Backend.NONE:
		return
	if _keys.size() < 2:
		return
	AnimStore.stage_clip(_animator.get_rig_key(), _clip, {
		"length": _length,
		"loop": _loop,
		"interp": _interp,
		"keys": _keys.duplicate(true),
	})


func _refresh() -> void:
	if _animator.get_backend() == CharacterAnimatorScript.Backend.NONE:
		return
	_animator.refresh_animation_library()
	_apply_time()


func _on_save() -> void:
	if _keys.size() < 2:
		_status.text = "A clip needs at least two keys."
		return
	_stage()
	var err := AnimStore.commit()
	var item_err := ItemStore.save()
	if err == OK and item_err != OK:
		err = item_err
	if err == OK:
		_dirty = false
		_status.text = "Saved %s / %s and the item placements. The game will use them the next time it starts a match." % [
			String(_animator.get_rig_key()), String(_clip)]
	else:
		_status.text = "Could not write %s (%s)." % [AnimStore.PATH, error_string(err)]
	_refresh()


func _on_revert() -> void:
	AnimStore.erase_clip(_animator.get_rig_key(), _clip)
	_load_clip(_clip)
	_status.text = "Reverted to the placeholder animation."


func _on_reload() -> void:
	AnimStore.reload()
	ItemStore.reload()
	_sync_item_fields()
	_load_clip(_clip)
	_status.text = "Reloaded %s." % AnimStore.PATH
