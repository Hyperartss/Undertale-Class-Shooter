@tool
extends Marker3D
## A capture point placed by the map (Capture Points mode). MatchMode builds the
## real point here at match start. Points are taken in letter order, so name
## them A, B, C... from BLUE's end to RED's; five or more turns on TF2's 5CP
## rules (take them in order, hold them all to win).
##
## Values live in metadata ("letter", "radius", "owner"), read by MatchMode;
## the properties make them editable, and in the editor the zone is drawn.

const OWNER_TAGS: Array[String] = ["", "blue", "red"]
const OWNER_COLORS: Array[Color] = [Color(0.9, 0.9, 0.95), Color(0.35, 0.62, 1.0), Color(1.0, 0.32, 0.32)]

@export var letter: String:
	get:
		return String(get_meta(&"letter", "A"))
	set(value):
		set_meta(&"letter", value.strip_edges().to_upper().left(1) if value.strip_edges() != "" else "A")
		_redraw()

## Stand inside this many metres to capture.
@export_range(2.0, 15.0, 0.1) var radius: float:
	get:
		return float(get_meta(&"radius", 5.5))
	set(value):
		set_meta(&"radius", clampf(value, 2.0, 15.0))
		_redraw()

## Who holds it when the round starts.
@export_enum("Nobody", "BLUE", "RED") var start_owner: int:
	get:
		return maxi(OWNER_TAGS.find(String(get_meta(&"owner", ""))), 0)
	set(value):
		set_meta(&"owner", OWNER_TAGS[clampi(value, 0, 2)])
		_redraw()

var _drawing: MeshInstance3D = null
var _label: Label3D = null


func _ready() -> void:
	_redraw()


## Editor only: a ring at the capture radius and the letter above it.
func _redraw() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	if _drawing == null:
		_drawing = MeshInstance3D.new()
		add_child(_drawing, false, Node.INTERNAL_MODE_FRONT)
		_label = Label3D.new()
		_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_label.font_size = 160
		_label.outline_size = 24
		_label.no_depth_test = true
		add_child(_label, false, Node.INTERNAL_MODE_FRONT)
	var color: Color = OWNER_COLORS[start_owner]
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.no_depth_test = true
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	var steps := 48
	for ring in [radius, radius * 0.42]:
		for i in steps:
			var a := TAU * float(i) / steps
			var b := TAU * float(i + 1) / steps
			mesh.surface_add_vertex(Vector3(cos(a) * ring, 0.05, sin(a) * ring))
			mesh.surface_add_vertex(Vector3(cos(b) * ring, 0.05, sin(b) * ring))
	mesh.surface_add_vertex(Vector3(0, 0, 0))
	mesh.surface_add_vertex(Vector3(0, 4, 0))
	mesh.surface_end()
	_drawing.mesh = mesh
	_label.text = letter
	_label.modulate = color
	_label.position = Vector3(0, 4.6, 0)
