@tool
extends EditorPlugin
## Adds the Map Tools panel (dock.gd) to the editor's right-hand dock. Open a
## map scene (scenes/maps/*.tscn) in the 3D view and use the panel to add
## things in front of the camera; move them with the usual gizmos.

const Dock := preload("res://addons/map_tools/dock.gd")

var _dock: Control = null


func _enter_tree() -> void:
	_dock = Dock.new()
	_dock.name = "Map Tools"
	_dock.plugin = self
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)
	scene_changed.connect(_dock.on_scene_changed)


func _exit_tree() -> void:
	if _dock != null:
		if scene_changed.is_connected(_dock.on_scene_changed):
			scene_changed.disconnect(_dock.on_scene_changed)
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null
