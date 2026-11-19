@tool
extends Node3D
## A spawn point. In team modes [member team] decides who may spawn here; in
## Payload [member stage] moves spawns along with the cart:
##   BLUE  - this spawn opens once [member stage] checkpoints have been taken.
##   RED   - this spawn is used until more than [member stage] are taken.
## (Use stage 9 for RED's last spawn, which is used all round.)
##
## The values live in node metadata ("team", "stage"), which is what
## GameManager reads; these properties just make them editable in the
## Inspector, and tint the disc so you can see whose spawn it is.

const TEAM_TAGS: Array[String] = ["", "blue", "red"]
const TEAM_COLORS: Array[Color] = [Color(0.3, 1, 0.3, 0.5), Color(0.3, 0.55, 1, 0.6), Color(1, 0.3, 0.3, 0.6)]

@export_enum("Anyone", "BLUE", "RED") var team: int:
	get:
		return maxi(TEAM_TAGS.find(String(get_meta(&"team", ""))), 0)
	set(value):
		set_meta(&"team", TEAM_TAGS[clampi(value, 0, 2)])
		_tint()

@export_range(0, 9) var stage: int:
	get:
		return int(get_meta(&"stage", 0))
	set(value):
		set_meta(&"stage", clampi(value, 0, 9))


func _ready() -> void:
	_tint()


func _tint() -> void:
	var marker := get_node_or_null(^"Marker") as MeshInstance3D
	if marker == null or marker.material_override == null:
		return
	# Each spawn gets its own copy, so tinting one does not tint them all.
	if not marker.has_meta(&"own_material"):
		marker.material_override = marker.material_override.duplicate()
		marker.set_meta(&"own_material", true)
	(marker.material_override as StandardMaterial3D).albedo_color = TEAM_COLORS[team]
