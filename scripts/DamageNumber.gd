extends Label3D
class_name DamageNumber

@export var float_speed: float = 2.0
@export var fade_time: float = 1.0
@export var is_critical: bool = false
@export var is_heal: bool = false

var timer: float = 0.0
var start_pos: Vector3
var velocity: Vector3 = Vector3.UP

func _ready() -> void:
	start_pos = global_position
	velocity = Vector3.UP * float_speed + Vector3(randf_range(-0.5, 0.5), 0, randf_range(-0.5, 0.5))
	
	outline_size = 2
	
	if is_critical:
		modulate = Color.YELLOW
		font_size = 60
	elif is_heal:
		modulate = Color.GREEN
		font_size = 48
	else:
		modulate = Color.WHITE
		font_size = 48

func _process(delta: float) -> void:
	timer += delta
	global_position += velocity * delta
	velocity.y -= delta * 2.0  # Gravity
	
	var alpha = 1.0 - (timer / fade_time)
	modulate = Color(modulate.r, modulate.g, modulate.b, alpha)
	
	if timer >= fade_time:
		queue_free()

func set_value(value: float, critical: bool = false, heal: bool = false) -> void:
	is_critical = critical
	is_heal = heal
	text = str(int(value))
	if critical:
		text = "CRIT! " + text
	if heal:
		text = "+" + text
	_ready()