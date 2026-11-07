@tool
extends EditorPlugin
## Adds the animation editor as a top-level "Animation" screen in the Godot
## editor, next to 2D / 3D / Script, so the tool runs inside the editor window
## instead of a separate game window.
##
## The panel is the same script as tools/anim_editor.tscn, which still runs
## standalone (open the scene and press F6) for testing without the editor.

const PANEL := preload("res://tools/anim_editor.gd")

var _panel: Control = null


func _enter_tree() -> void:
	_panel = PANEL.new()
	_panel.embedded = true
	_panel.name = "Animation"
	# The main screen lays its children out as a container, so the panel has to
	# expand to fill it; anchors alone leave it at zero height there.
	_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_panel.hide()
	get_editor_interface().get_editor_main_screen().add_child(_panel)


func _exit_tree() -> void:
	if _panel != null:
		_panel.queue_free()
		_panel = null


func _has_main_screen() -> bool:
	return true


func _get_plugin_name() -> String:
	return "Animation"


func _make_visible(visible: bool) -> void:
	if _panel != null:
		_panel.visible = visible

