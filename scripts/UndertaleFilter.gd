extends RefCounted

## Installs the Undertale look over a running arena: one full-screen ColorRect
## with assets/shaders/undertale_look.gdshader on its own CanvasLayer (layer 0,
## so the HUD in layer 1 stays crisp on top).
##
## BiomeLook.apply() calls this with LOOKS[biome]["post"]; the palette and band
## count live there. The node lives under the arena, so it goes away with the
## map like the rest of the match.

const SHADER := preload("res://assets/shaders/undertale_look.gdshader")

const NODE_NAME := &"UndertaleLook"


static func apply(arena: Node, post: Dictionary = {}) -> ShaderMaterial:
	if arena == null or not is_instance_valid(arena):
		return null
	var layer := arena.get_node_or_null(NodePath(NODE_NAME)) as CanvasLayer
	var material: ShaderMaterial = null
	if layer != null:
		var rect := layer.get_node_or_null(^"Post") as ColorRect
		if rect != null:
			material = rect.material as ShaderMaterial
	else:
		layer = CanvasLayer.new()
		layer.name = NODE_NAME
		# Under the HUD (CanvasLayer layer 1) and the ability wheel.
		layer.layer = 0
		var rect := ColorRect.new()
		rect.name = "Post"
		rect.color = Color(1, 1, 1, 1)
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		material = ShaderMaterial.new()
		material.shader = SHADER
		rect.material = material
		layer.add_child(rect)
		arena.add_child(layer)
		_watch_size(rect, material)

	_tune(material, post)
	return material


static func _tune(material: ShaderMaterial, post: Dictionary) -> void:
	if material == null or post.is_empty():
		return
	material.set_shader_parameter(&"ink", post.get("ink", Color(0.10, 0.07, 0.06)))
	material.set_shader_parameter(&"paper", post.get("paper", Color(1.0, 0.94, 0.82)))
	material.set_shader_parameter(&"warmth", float(post.get("warmth", 0.18)))
	material.set_shader_parameter(&"steps", float(post.get("steps", 7.0)))
	material.set_shader_parameter(&"dither", float(post.get("dither", 0.05)))
	material.set_shader_parameter(&"saturation", float(post.get("saturation", 1.06)))
	material.set_shader_parameter(&"contrast", float(post.get("contrast", 1.0)))
	material.set_shader_parameter(&"lift", float(post.get("lift", 0.12)))
	material.set_shader_parameter(&"outline", float(post.get("outline", 1.0)))
	material.set_shader_parameter(&"outline_width", float(post.get("outline_width", 1.0)))
	material.set_shader_parameter(&"outline_sensitivity", float(post.get("outline_sensitivity", 0.20)))
	material.set_shader_parameter(&"rim_only", float(post.get("rim_only", 1.0)))
	material.set_shader_parameter(&"rim_radius", float(post.get("rim_radius", 3.0)))
	material.set_shader_parameter(&"band_ink", float(post.get("band_ink", 0.12)))
	material.set_shader_parameter(&"grain", float(post.get("grain", 0.005)))
	material.set_shader_parameter(&"vignette", float(post.get("vignette", 0.12)))
	material.set_shader_parameter(&"strength", float(post.get("strength", 1.0)))


## Keeps the shader's pixel size (its outline width is measured in pixels)
## correct when the window is resized or the game goes fullscreen.
static func _watch_size(control: Control, material: ShaderMaterial) -> void:
	var viewport := control.get_viewport()
	if viewport == null:
		return
	var update := func() -> void:
		if not is_instance_valid(material):
			return
		var size := control.get_viewport_rect().size
		if size.x <= 0.0 or size.y <= 0.0:
			return
		material.set_shader_parameter(&"pixel_size", Vector2(1.0, 1.0) / size)
	update.call()
	viewport.size_changed.connect(update)
