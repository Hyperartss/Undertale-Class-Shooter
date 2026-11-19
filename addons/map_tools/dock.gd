@tool
extends ScrollContainer
## The Map Tools panel. Everything it adds goes in front of the 3D editor
## camera (on whatever it is looking at), is selected so you can move it
## straight away, and can be undone with Ctrl+Z.

const Core := preload("res://addons/map_tools/map_tools_core.gd")
const MapView := preload("res://addons/map_tools/map_view.gd")

var plugin: EditorPlugin = null

var _status: Label
var _view: Control
var _team: OptionButton
var _stage: SpinBox
var _point_radius: SpinBox
var _point_owner: OptionButton
var _corner_checkpoint: CheckBox
var _corner_rollback: CheckBox
var _item_kind: OptionButton
var _block_size: Array[SpinBox] = []
var _ramp_size: Array[SpinBox] = []
var _material: OptionButton
var _materials: Array[Material] = []
var _snap: CheckBox
var _report: RichTextLabel
var _play_mode: OptionButton
var _play_fighter: OptionButton
var _play_bots: SpinBox
var _info_name: LineEdit
var _info_modes: Array[CheckBox] = []
var _info_blurb: LineEdit
var _info_color: ColorPickerButton
var _new_name: LineEdit
var _new_modes: Array[CheckBox] = []

const MODE_LABELS: Array[String] = ["Deathmatch", "Capture Points", "Payload"]


func _ready() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	custom_minimum_size = Vector2(250, 0)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 4)
	add_child(box)

	_status = _hint(box, "")
	_hint(box, "Open a map in the 3D view. New things appear where the camera is looking and are selected so you can move them. Ctrl+Z undoes.")
	_snap = CheckBox.new()
	_snap.text = "Snap to a 0.5 m grid"
	_snap.button_pressed = true
	box.add_child(_snap)

	# --- the map at a glance
	_title(box, "MAP PICTURE")
	_view = MapView.new()
	box.add_child(_view)
	_hint(box, "The whole map from above: spawns (green / BLUE / RED), capture rings with their letters and the cart route. Click anything in the picture to select it in the 3D view.")

	# --- spawns
	_title(box, "SPAWN")
	var row := _row(box)
	_team = _options(row, ["Anyone", "BLUE", "RED"])
	_label(row, "Stage")
	_stage = _spin(row, 0, 9, 1, 0)
	_stage.tooltip_text = "Payload only. BLUE: opens after this many checkpoints. RED: used until more than this many are taken (9 = all round)."
	_button(box, "Add spawn", _add_spawn)

	# --- objectives
	_title(box, "CAPTURE POINT")
	row = _row(box)
	_label(row, "Radius")
	_point_radius = _spin(row, 2, 15, 0.5, 5.5)
	_point_owner = _options(row, ["Nobody", "BLUE", "RED"])
	_button(box, "Add capture point (next letter)", _add_point)
	_hint(box, "Name points A, B, C... from BLUE's end to RED's. Five or more use TF2's 5CP rules: take them in order, hold all to win.")

	_title(box, "CART ROUTE (PAYLOAD)")
	row = _row(box)
	_corner_checkpoint = CheckBox.new()
	_corner_checkpoint.text = "Checkpoint"
	row.add_child(_corner_checkpoint)
	_corner_rollback = CheckBox.new()
	_corner_rollback.text = "Rollback slope"
	_corner_rollback.tooltip_text = "The stretch from this corner to the next one rolls back on its own."
	row.add_child(_corner_rollback)
	_button(box, "Add route corner (at the end)", _add_corner)
	_hint(box, "The route goes corner to corner in name order, from BLUE's spawn to the finish. Keep it clear of solid things.")

	# --- items
	_title(box, "ITEMS")
	row = _row(box)
	_item_kind = _options(row, Core.ITEM_KINDS)
	_button(row, "Add item", _add_item)
	_button(box, "Add jump pad (aim it with Target)", _add_pad)

	# --- geometry
	_title(box, "BLOCKS AND RAMPS")
	row = _row(box)
	_label(row, "Material")
	_material = OptionButton.new()
	_material.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_material.clip_text = true
	row.add_child(_material)
	row = _row(box)
	_label(row, "Size")
	for v in [4.0, 2.0, 4.0]:
		_block_size.append(_spin(row, 0.2, 100, 0.1, v))
	_button(box, "Add block", _add_block)
	row = _row(box)
	_label(row, "Run/Rise/Width")
	for v in [8.0, 3.0, 4.0]:
		_ramp_size.append(_spin(row, 0.2, 60, 0.1, v))
	_button(box, "Add ramp (climbs toward its -X)", _add_ramp)
	_hint(box, "Ramps steeper than about 33 degrees are too steep to walk up. Rotate a ramp with the rotate gizmo.")

	# --- check
	_title(box, "CHECK")
	_button(box, "Check map", _check)
	_report = RichTextLabel.new()
	_report.fit_content = true
	_report.bbcode_enabled = true
	_report.selection_enabled = true
	_report.custom_minimum_size = Vector2(0, 40)
	box.add_child(_report)

	# --- test play
	_title(box, "TEST PLAY")
	row = _row(box)
	_play_mode = _options(row, MODE_LABELS)
	_label(row, "Bots")
	_play_bots = _spin(row, 0, 11, 1, 5)
	row = _row(box)
	_label(row, "As")
	_play_fighter = OptionButton.new()
	_play_fighter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_play_fighter)
	_fill_fighters()
	_button(box, "Save and test play", _test_play)

	# --- map info
	_title(box, "MAP INFO (match setup list)")
	_info_name = _line(box, "Name shown in the game")
	row = _row(box)
	for label in MODE_LABELS:
		var c := CheckBox.new()
		c.text = label
		row.add_child(c)
		_info_modes.append(c)
	_info_blurb = _line(box, "One-line description")
	row = _row(box)
	_label(row, "Colour")
	_info_color = ColorPickerButton.new()
	_info_color.custom_minimum_size = Vector2(60, 24)
	_info_color.color = Color(1, 1, 0.4)
	row.add_child(_info_color)
	_button(box, "Save map info", _save_info)

	# --- new map
	_title(box, "NEW MAP")
	_new_name = _line(box, "Name, e.g. Hotland Lab")
	row = _row(box)
	for label in MODE_LABELS:
		var c := CheckBox.new()
		c.text = label
		c.button_pressed = label == "Deathmatch"
		row.add_child(c)
		_new_modes.append(c)
	_button(box, "Create new map from the template", _new_map)
	_hint(box, "Generated maps you edit here are safe: tools/build_maps.py will not overwrite a map file that has been changed by hand (unless you pass --force).")
	on_scene_changed(EditorInterface.get_edited_scene_root())


# ------------------------------------------------------------- scene state

func on_scene_changed(root: Node) -> void:
	if _status == null:
		return
	if _view != null:
		_view.set_root(root if root != null and Core.is_map(root) else null)
	if root == null or not Core.is_map(root):
		_status.text = "No map open. Open one from scenes/maps/."
		return
	_status.text = "Editing: %s" % root.scene_file_path.get_file()
	_materials = Core.map_materials(root)
	_material.clear()
	for m in _materials:
		_material.add_item(Core.material_label(m))
	if _materials.is_empty():
		_material.add_item("(default)")
	var entry := Core.registered_entry(root.scene_file_path)
	_info_name.text = String(entry.get("name", root.get("map_name") if root.get("map_name") != null else ""))
	var modes: Array = entry.get("modes", [&"deathmatch"])
	for i in _info_modes.size():
		_info_modes[i].button_pressed = modes.has(Core.MODES[i])
	_info_blurb.text = String(entry.get("blurb", ""))
	if entry.has("color"):
		_info_color.color = entry["color"]
	_play_mode.select(maxi(Core.MODES.find(modes[0] if not modes.is_empty() else &"deathmatch"), 0))


func _root() -> Node:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or not Core.is_map(root):
		_say("[color=orange]Open a map scene first.[/color]")
		return null
	return root


# ------------------------------------------------------------- placement

## Where the editor camera is looking: the first solid it sees, else the
## ground plane, else 10 m in front of it.
func _target() -> Vector3:
	var vp := EditorInterface.get_editor_viewport_3d(0)
	var cam := vp.get_camera_3d() if vp != null else null
	if cam == null:
		return Vector3.ZERO
	var from := cam.global_position
	var dir := -cam.global_basis.z
	var at := from + dir * 10.0
	var root := EditorInterface.get_edited_scene_root() as Node3D
	if root != null and root.get_world_3d() != null:
		var space := root.get_world_3d().direct_space_state
		if space != null:
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 300.0))
			if not hit.is_empty():
				at = hit.position
			elif dir.y < -0.01:
				at = from + dir * (-from.y / dir.y)
	elif dir.y < -0.01:
		at = from + dir * (-from.y / dir.y)
	if _snap.button_pressed:
		at = Vector3(snappedf(at.x, 0.5), snappedf(at.y, 0.05), snappedf(at.z, 0.5))
	return at


func _facing() -> Vector3:
	var vp := EditorInterface.get_editor_viewport_3d(0)
	var cam := vp.get_camera_3d() if vp != null else null
	return -cam.global_basis.z if cam != null else Vector3.FORWARD


## Adds [param node] under [param parent] at [param at] (world) with undo.
## [param also] lists containers to create first, as [node, parent] pairs
## (Objectives / CartRoute when the map has none yet).
func _add(node: Node3D, parent: Node, at: Vector3, also: Array = []) -> void:
	var root := EditorInterface.get_edited_scene_root()
	var ur := plugin.get_undo_redo()
	ur.create_action("Map Tools: add %s" % node.name)
	for pair in also:
		ur.add_do_method(pair[1], "add_child", pair[0], true)
		ur.add_do_method(self, "_own", pair[0], root)
		ur.add_do_reference(pair[0])
	ur.add_do_method(parent, "add_child", node, true)
	ur.add_do_method(self, "_own", node, root)
	ur.add_do_method(self, "_place", node, at)
	ur.add_do_reference(node)
	ur.add_undo_method(parent, "remove_child", node)
	for i in range(also.size() - 1, -1, -1):
		ur.add_undo_method(also[i][1], "remove_child", also[i][0])
	ur.commit_action()
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(node)
	_say("Added %s at (%.1f, %.1f, %.1f)." % [node.name, at.x, at.y, at.z])


func _own(node: Node, root: Node) -> void:
	node.owner = root
	# Children of an instanced scene belong to that scene, not to the map.
	if node.scene_file_path == "":
		for c in node.get_children():
			_own(c, root)


func _place(node: Node3D, at: Vector3) -> void:
	node.global_position = at


# ------------------------------------------------------------- add actions

func _add_spawn() -> void:
	var root := _root()
	if root == null:
		return
	var tag: String = ["", "blue", "red"][_team.selected]
	var sp := Core.make_spawn(tag, int(_stage.value))
	var flat := _facing()
	sp.rotation.y = atan2(-flat.x, -flat.z)
	_add(sp, root.get_node(^"SpawnPoints"), _target() + Vector3.UP * 0.05)


func _add_point() -> void:
	var root := _root()
	if root == null:
		return
	var made := Core.objectives(root, false)
	var owner_tag: String = ["", "blue", "red"][_point_owner.selected]
	var p := Core.make_point(Core.next_point_letter(root), _point_radius.value, owner_tag)
	_add(p, made["objectives"], _target() + Vector3.UP * 0.05, made["created"])


func _add_corner() -> void:
	var root := _root()
	if root == null:
		return
	var made := Core.objectives(root, true)
	var corner := Core.make_route_corner(made["route"])
	corner.set_meta(&"checkpoint", _corner_checkpoint.button_pressed)
	corner.set_meta(&"rollback", _corner_rollback.button_pressed)
	_add(corner, made["route"], _target(), made["created"])


func _add_item() -> void:
	var root := _root()
	if root == null:
		return
	var parent := Core.items_parent(root)
	if parent == null:
		parent = root
	_add(Core.make_pickup(Core.ITEM_KINDS[_item_kind.selected]), parent, _target())


func _add_pad() -> void:
	var root := _root()
	if root == null:
		return
	var parent := Core.items_parent(root)
	if parent == null:
		parent = root
	var at := _target()
	_add(Core.make_jump_pad(at, _facing()), parent, at)


func _picked_material() -> Material:
	if _materials.is_empty():
		return StandardMaterial3D.new()
	return _materials[clampi(_material.selected, 0, _materials.size() - 1)]


func _add_block() -> void:
	var root := _root()
	if root == null:
		return
	var size := Vector3(_block_size[0].value, _block_size[1].value, _block_size[2].value)
	# Sits on what the camera is looking at instead of half inside it.
	_add(Core.make_block(size, _picked_material()), Core.geometry_parent(root), _target() + Vector3.UP * size.y / 2.0)


func _add_ramp() -> void:
	var root := _root()
	if root == null:
		return
	var run := _ramp_size[0].value
	var rise := _ramp_size[1].value
	if rad_to_deg(atan2(rise, run)) > 33.0:
		_say("[color=orange]That ramp is %.0f degrees; fighters cannot walk up more than about 33. Make it longer or lower.[/color]" % rad_to_deg(atan2(rise, run)))
	_add(Core.make_ramp(run, rise, _ramp_size[2].value, _picked_material()), Core.geometry_parent(root),
			_target() + Vector3.UP * rise / 2.0)


# ------------------------------------------------------------- check / play

func _check() -> void:
	var root := _root()
	if root == null:
		return
	var modes: Array = []
	for i in _info_modes.size():
		if _info_modes[i].button_pressed:
			modes.append(Core.MODES[i])
	var issues := Core.check(root, modes)
	if issues.is_empty():
		_say("[color=lime]No problems found for %s.[/color]" % ", ".join(modes.map(func(m): return String(m))))
	else:
		_say("[color=orange]%d problem(s):[/color]\n- %s" % [issues.size(), "\n- ".join(issues)])


func _fill_fighters() -> void:
	_play_fighter.clear()
	var dir := DirAccess.open("res://resources/classes")
	if dir == null:
		return
	for f in dir.get_files():
		if not f.ends_with(".tres"):
			continue
		var data: Resource = load("res://resources/classes/" + f)
		var display: Variant = data.get("class_display_name") if data != null else null
		if display != null and String(display) != "":
			_play_fighter.add_item(String(display))


func _test_play() -> void:
	var root := _root()
	if root == null:
		return
	EditorInterface.save_scene()
	var fighter := _play_fighter.get_item_text(_play_fighter.selected) if _play_fighter.item_count > 0 else "Frisk"
	Core.write_quick_play(root.scene_file_path, Core.MODES[_play_mode.selected], fighter, int(_play_bots.value))
	EditorInterface.play_custom_scene("res://tools/quick_play.tscn")


func _save_info() -> void:
	var root := _root()
	if root == null:
		return
	var modes: Array = []
	for i in _info_modes.size():
		if _info_modes[i].button_pressed:
			modes.append(Core.MODES[i])
	if modes.is_empty():
		_say("[color=orange]Tick at least one mode.[/color]")
		return
	var id := String(root.get("map_id")) if root.get("map_id") != null else Core.id_from_name(_info_name.text)
	var err := Core.register_map(id, root.scene_file_path, _info_name.text, modes, _info_blurb.text, _info_color.color)
	_say("Saved map info for %s." % id if err == OK else "[color=red]Could not save map info (%s).[/color]" % error_string(err))


func _new_map() -> void:
	var name := _new_name.text.strip_edges()
	if name == "":
		_say("[color=orange]Give the new map a name first.[/color]")
		return
	var modes: Array = []
	for i in _new_modes.size():
		if _new_modes[i].button_pressed:
			modes.append(Core.MODES[i])
	if modes.is_empty():
		modes = [&"deathmatch"]
	var path := Core.new_map(name, modes)
	if path == "":
		_say("[color=red]Could not create the map.[/color]")
		return
	EditorInterface.get_resource_filesystem().scan()
	EditorInterface.open_scene_from_path(path)
	_say("Created %s. It is in the match setup list for %s." % [path, ", ".join(modes.map(func(m): return String(m)))])


# ------------------------------------------------------------- widgets

func _say(text: String) -> void:
	if _report != null:
		_report.text = text


func _title(parent: Control, text: String) -> void:
	var sep := HSeparator.new()
	parent.add_child(sep)
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Color(1, 0.85, 0.3))
	parent.add_child(l)


func _hint(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 12)
	l.modulate = Color(1, 1, 1, 0.7)
	parent.add_child(l)
	return l


func _label(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	parent.add_child(l)


func _row(parent: Control) -> HBoxContainer:
	var r := HBoxContainer.new()
	parent.add_child(r)
	return r


func _button(parent: Control, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _options(parent: Control, labels: Array) -> OptionButton:
	var o := OptionButton.new()
	for t in labels:
		o.add_item(String(t))
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(o)
	return o


func _spin(parent: Control, lo: float, hi: float, step: float, value: float) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(62, 0)
	parent.add_child(s)
	return s


func _line(parent: Control, placeholder: String) -> LineEdit:
	var l := LineEdit.new()
	l.placeholder_text = placeholder
	parent.add_child(l)
	return l
