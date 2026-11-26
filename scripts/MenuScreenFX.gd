extends RefCounted

## Puts the menu CRT look (assets/shaders/menu_screen.gdshader) over every
## menu. UIManager owns the layer; it sits above the menus and overlays, and
## UIManager hides it while a match runs - the arena has its own look
## (UndertaleFilter) and the HUD has to stay crisp.

const SHADER := preload("res://assets/shaders/menu_screen.gdshader")
const NODE_NAME := &"MenuScreenFX"
## Above the menus (layer 0), the HUD (1) and the overlays (2).
const LAYER := 50


static func install(host: Node) -> CanvasLayer:
	var layer := host.get_node_or_null(NodePath(NODE_NAME)) as CanvasLayer
	if layer != null:
		return layer
	layer = CanvasLayer.new()
	layer.name = NODE_NAME
	layer.layer = LAYER
	var rect := ColorRect.new()
	rect.name = "Screen"
	rect.color = Color(1, 1, 1, 1)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var material := ShaderMaterial.new()
	material.shader = SHADER
	rect.material = material
	layer.add_child(rect)
	host.add_child(layer)
	var update := func() -> void:
		if not is_instance_valid(rect) or not rect.is_inside_tree():
			return
		var size := rect.get_viewport_rect().size
		if size.x > 0.0 and size.y > 0.0:
			material.set_shader_parameter(&"pixel_size", Vector2.ONE / size)
	update.call()
	host.get_viewport().size_changed.connect(update)
	return layer


## Turns the look on or off (and down: [param strength] 0..1).
static func set_enabled(host: Node, on: bool, strength: float = 1.0) -> void:
	var layer := host.get_node_or_null(NodePath(NODE_NAME)) as CanvasLayer
	if layer == null:
		return
	layer.visible = on and strength > 0.0
	var rect := layer.get_node_or_null(^"Screen") as ColorRect
	if rect != null and rect.material is ShaderMaterial:
		(rect.material as ShaderMaterial).set_shader_parameter(&"strength", strength)
