@tool
extends Marker3D
## One corner of the payload cart's route (Payload mode). The cart runs from
## corner to corner in name order (Cart_00, Cart_01, ...), BLUE's end first.
##
##   checkpoint - reaching this corner is a checkpoint: more time, the cart
##                can't roll back past it, and both teams' spawns move up.
##   rollback   - the stretch from here to the next corner is a rollback
##                slope: an unpushed cart slides straight back down it.
##
## Values live in metadata ("checkpoint", "rollback"), read by MatchMode. Keep
## the route clear of solid objects (Map Tools > Check map finds problems).

@export var checkpoint: bool:
	get:
		return bool(get_meta(&"checkpoint", false))
	set(value):
		set_meta(&"checkpoint", value)
		_changed()

@export var rollback: bool:
	get:
		return bool(get_meta(&"rollback", false))
	set(value):
		set_meta(&"rollback", value)
		_changed()


func _changed() -> void:
	var route := get_parent()
	if route != null and route.has_method(&"redraw"):
		route.redraw()
