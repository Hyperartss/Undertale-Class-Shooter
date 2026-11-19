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
## Pose the selected part with the X/Y/Z fields on the left; with Auto-Key on an
## edit on a frame without a key writes one there. Save writes the clip to
## res://resources/anim/clips.json, which is the file CharacterAnimator loads, so
## the game plays exactly what this window shows. A clip you never touch keeps
## its generated placeholder animation.

const AnimStore := preload("res://scripts/anim/anim_store.gd")
const PS1AnimScript := preload("res://scripts/anim/ps1_anim.gd")
const CharacterAnimatorScript := preload("res://scripts/anim/character_animator.gd")
const AnimTimeline := preload("res://tools/anim_timeline.gd")
const AnimGizmo := preload("res://tools/anim_gizmo.gd")

## Clip order in the picker. Only the ones this body actually has are listed.
const GAME_CLIPS: Array[StringName] = [
	&"idle", &"walk", &"run", &"fall", &"jump", &"land",
	&"attack_melee", &"attack_ranged", &"attack_heavy", &"cast", &"dash",
	&"hurt", &"death",
]
## Clips that loop. The rigid and generated sets agree on these.
const LOOPING: Array[StringName] = [&"idle", &"walk", &"run", &"fall"]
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
var _auto_check: CheckBox
var _snap_check: CheckBox
var _axis_boxes: Array[SpinBox] = []
var _timeline = null
var _status: Label
var _clip_info: Label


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
	if not _playing or _animator == null or not is_visible_in_tree():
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

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	row.add_child(_transport_button("Revert", _on_revert, "Drop this clip's saved edit"))
	row.add_child(_transport_button("Reload", _on_reload, "Re-read clips.json"))
	var save := _transport_button("Save", _on_save, "Write clips.json")
	save.add_theme_color_override("font_color", ACCENT)
	row.add_child(save)
	return bar


func _build_side_panel() -> Control:
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(296, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var panel := VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_constant_override("separation", 5)
	scroll.add_child(panel)

	panel.add_child(_title("TRANSFORM"))
	_part_pick = OptionButton.new()
	_part_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_part_pick.item_selected.connect(_on_part_picked)
	panel.add_child(_part_pick)

	for axis in 3:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 4)
		panel.add_child(line)
		var letter := Label.new()
		letter.text = ["X", "Y", "Z"][axis]
		letter.custom_minimum_size = Vector2(18, 0)
		letter.add_theme_color_override("font_color", AXIS_COLORS[axis])
		letter.add_theme_font_size_override("font_size", 14)
		line.add_child(letter)
		var box := SpinBox.new()
		box.min_value = -180
		box.max_value = 180
		box.step = 1
		box.suffix = "°"
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.value_changed.connect(_on_axis_changed.bind(axis))
		line.add_child(box)
		_axis_boxes.append(box)

	var keys_row := HBoxContainer.new()
	panel.add_child(keys_row)
	keys_row.add_child(_transport_button("Insert key (I)", _insert_key, "Key the pose at the playhead"))
	keys_row.add_child(_transport_button("Delete (X)", _delete_key, "Remove the selected key"))

	panel.add_child(_title("CLIP"))
	var length_row := HBoxContainer.new()
	panel.add_child(length_row)
	length_row.add_child(_hint("Length"))
	_length_box = SpinBox.new()
	_length_box.min_value = 2
	_length_box.max_value = 1200
	_length_box.step = 1
	_length_box.suffix = " f"
	_length_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_length_box.value_changed.connect(_on_length_changed)
	length_row.add_child(_length_box)
	_clip_info = _hint("")
	_clip_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(_clip_info)

	panel.add_child(_title("VIEW"))
	panel.add_child(_hint("Drag: orbit · Wheel: zoom · Middle-drag: pan"))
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
	panel.add_child(_hint("Space play · ←/→ frame · ↑/↓ channel · I key · X delete · Home fit"))
	return scroll


func _make_theme() -> Theme:
	var theme := Theme.new()
	theme.set_stylebox("panel", "PanelContainer", _box(PANEL_BG, 4))
	theme.set_stylebox("normal", "Button", _box(Color(0.2, 0.2, 0.23), 4))
	theme.set_stylebox("hover", "Button", _box(Color(0.27, 0.27, 0.31), 4))
	theme.set_stylebox("pressed", "Button", _box(Color(0.34, 0.29, 0.21), 4))
	theme.set_color("font_color", "Button", Color(0.85, 0.86, 0.9))
	theme.set_color("font_color", "Label", Color(0.82, 0.83, 0.86))
	theme.set_color("font_color", "CheckBox", Color(0.82, 0.83, 0.86))
	theme.set_color("font_color", "ItemList", Color(0.85, 0.86, 0.9))
	theme.set_stylebox("panel", "ItemList", _box(PANEL_BG, 4))
	theme.set_font_size("font_size", "Label", 13)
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
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", HINT_COLOR)
	return label


func _hint(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 12)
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
	if _animator.get_backend() == CharacterAnimatorScript.Backend.NONE:
		_status.text = "This body failed to load (see the Output panel)."
		_sync_all()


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
		MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT:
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
		_part_pick.add_item(String(part))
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
	_set_playing(false)
	var saved: Dictionary = AnimStore.get_clip(_animator.get_rig_key(), clip)
	if saved.is_empty():
		_length = maxf(_animator.get_clip_length(clip), 0.05)
		_loop = LOOPING.has(clip)
		_keys = _seed_keys(clip)
		_status.text = "Placeholder animation. Pose a part, press I to key it, then Save."
	else:
		_length = float(saved["length"])
		_loop = bool(saved["loop"])
		_keys = (saved["keys"] as Array).duplicate(true)
		_status.text = "Editing the saved clip for %s." % String(_animator.get_rig_key())
	_sort_keys()
	_time = 0.0 if _keys.is_empty() else float(_keys[0]["t"])
	_selected = 0 if not _keys.is_empty() else -1
	_frame_box.max_value = maxf(round(_length * FPS), 2.0)
	_length_box.set_value_no_signal(maxf(round(_length * FPS), 2.0))
	_loop_check.set_pressed_no_signal(_loop)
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
	var middle: Dictionary = _animator.placeholder_pose(clip, _length * 0.5)
	var last: Dictionary = first if _loop else _animator.placeholder_pose(clip, _length)
	return [
		{"t": 0.0, "pose": first.duplicate(true)},
		{"t": _length * 0.5, "pose": middle.duplicate(true)},
		{"t": _length, "pose": last.duplicate(true)},
	]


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

## Pose between the surrounding keys, using the same smoothstep the game's
## mmd_rig.gd uses for saved edits, so the preview is the played curve.
func _pose_at(seconds: float) -> Dictionary:
	if _keys.is_empty():
		return {}
	if seconds <= float(_keys[0]["t"]):
		return _keys[0]["pose"]
	var last: Dictionary = _keys[_keys.size() - 1]
	if seconds >= float(last["t"]):
		return last["pose"]
	for i in range(_keys.size() - 1):
		var a: Dictionary = _keys[i]
		var b: Dictionary = _keys[i + 1]
		var ta := float(a["t"])
		var tb := float(b["t"])
		if seconds >= ta and seconds <= tb:
			var span := tb - ta
			var f := 0.0 if span <= 0.0 else (seconds - ta) / span
			f = f * f * (3.0 - 2.0 * f)
			return _mix_pose(a["pose"], b["pose"], f)
	return last["pose"]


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


func _on_axis_changed(value: float, axis: int) -> void:
	if _syncing or _part == &"" or _keys.is_empty():
		return
	var seconds := _snap_time(_time)
	var index := _key_index_at(seconds)
	if index < 0 and _auto_key:
		index = _add_key_at(seconds)
	if index < 0:
		index = _selected
	if index < 0:
		return
	var pose: Dictionary = _keys[index]["pose"]
	var rotation := _pose_value(pose, _part)
	rotation[axis] = deg_to_rad(value)
	pose[_part] = rotation
	_selected = index
	_time = seconds
	_stage()
	_sync_all()
	_status.text = "Key %d on frame %d: %s %+.0f°" % [
		index + 1, _frame_of(seconds), String(_part).to_upper(), value]


func _sync_fields() -> void:
	_syncing = true
	var rotation := Vector3.ZERO
	if _part != &"":
		rotation = _pose_value(_pose_at(_time), _part)
	for axis in 3:
		_axis_boxes[axis].set_value_no_signal(snappedf(rad_to_deg(rotation[axis]), 0.1))
		_axis_boxes[axis].editable = _part != &""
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
	_timeline.rows = _parts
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
	var index := _add_key_at(seconds)
	if index < 0:
		_status.text = "This body has no pose to key."
		return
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
	_keys.remove_at(_selected)
	_selected = mini(_selected, _keys.size() - 1)
	_select_key(_selected)
	_stage()
	_refresh()
	_status.text = "Deleted a key."


func _on_length_changed(frames: float) -> void:
	if _syncing:
		return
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
	if err == OK:
		_status.text = "Saved %s / %s to %s." % [
			String(_animator.get_rig_key()), String(_clip), AnimStore.PATH]
	else:
		_status.text = "Could not write %s (%s)." % [AnimStore.PATH, error_string(err)]
	_refresh()


func _on_revert() -> void:
	AnimStore.erase_clip(_animator.get_rig_key(), _clip)
	_load_clip(_clip)
	_status.text = "Reverted to the placeholder animation."


func _on_reload() -> void:
	AnimStore.reload()
	_load_clip(_clip)
	_status.text = "Reloaded %s." % AnimStore.PATH
