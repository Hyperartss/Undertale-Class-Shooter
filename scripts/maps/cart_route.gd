@tool
extends Node3D
## Holds the payload route's corners (route_corner.gd children). In the editor
## it draws the route: yellow track, orange on rollback slopes, and a gate mark
## at each checkpoint, so moving a corner shows the new route straight away.

var _drawing: MeshInstance3D = null
var _last_signature: String = ""


func _ready() -> void:
	set_process(Engine.is_editor_hint())
	redraw()


func _process(_delta: float) -> void:
	# Corners are moved with the editor's gizmo; redraw when any of them moved.
	var sig := ""
	for c in corners():
		sig += "%s|%s|%s;" % [c.position, c.get_meta(&"checkpoint", false), c.get_meta(&"rollback", false)]
	if sig != _last_signature:
		redraw()


## The corners in route order.
func corners() -> Array:
	var out: Array = []
	for child in get_children():
		if child is Marker3D:
			out.append(child)
	out.sort_custom(func(a, b): return String(a.name) < String(b.name))
	return out


func redraw() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	if _drawing == null:
		_drawing = MeshInstance3D.new()
		add_child(_drawing, false, Node.INTERNAL_MODE_FRONT)
	var list := corners()
	var sig := ""
	for c in list:
		sig += "%s|%s|%s;" % [c.position, c.get_meta(&"checkpoint", false), c.get_meta(&"rollback", false)]
	_last_signature = sig
	var mesh := ImmediateMesh.new()
	if list.size() >= 1:
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.vertex_color_use_as_albedo = true
		mat.no_depth_test = true
		mesh.surface_begin(Mesh.PRIMITIVE_LINES, mat)
		for i in list.size():
			var c: Node3D = list[i]
			var p := c.position + Vector3.UP * 0.3
			if i + 1 < list.size():
				var q: Vector3 = (list[i + 1] as Node3D).position + Vector3.UP * 0.3
				var color := Color(1, 0.55, 0.1) if bool(c.get_meta(&"rollback", false)) else Color(1, 0.95, 0.3)
				mesh.surface_set_color(color)
				mesh.surface_add_vertex(p)
				mesh.surface_add_vertex(q)
			# A post at every corner; a tall one with a crossbar at checkpoints.
			var tall := 6.0 if bool(c.get_meta(&"checkpoint", false)) else 1.5
			mesh.surface_set_color(Color(1, 1, 1))
			mesh.surface_add_vertex(p)
			mesh.surface_add_vertex(p + Vector3.UP * tall)
			if bool(c.get_meta(&"checkpoint", false)):
				mesh.surface_add_vertex(p + Vector3(-3, tall, 0))
				mesh.surface_add_vertex(p + Vector3(3, tall, 0))
		mesh.surface_end()
	_drawing.mesh = mesh
