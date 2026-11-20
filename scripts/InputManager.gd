extends Node
class_name InputManagerClass

## Central input state. Purely a reporter: it holds no gameplay logic.
##
## Polling happens in _physics_process (not _process) so that this autoload and
## the entities that read these flags run in the same physics tick. Doing the
## edge detection in _process instead means any frame the renderer runs faster
## than 60 Hz has no physics step, so a key press that lands on one of those
## frames is cleared before anything ever reads it.
##
## Mouse/joystick look deltas still arrive via _unhandled_input, because motion
## events don't map cleanly onto actions.

## Input state
var move_vector: Vector2 = Vector2.ZERO
var look_vector: Vector2 = Vector2.ZERO
var jump_pressed: bool = false
var jump_just_pressed: bool = false
var taunt_just_pressed: bool = false
var dodge_pressed: bool = false
var primary_pressed: bool = false
var primary_just_pressed: bool = false
var primary_just_released: bool = false
var secondary_pressed: bool = false
var secondary_just_pressed: bool = false
var special_pressed: bool = false
var special_just_pressed: bool = false
var grab_just_pressed: bool = false
var toggle_camera_just_pressed: bool = false
var pause_just_pressed: bool = false
var respawn_just_pressed: bool = false

## Sensitivity
@export var mouse_sensitivity: float = 0.002
@export var controller_sensitivity: float = 2.0

## Inversion
@export var invert_y: bool = false

## Taunt (G, or d-pad up) is registered here rather than in project.godot, so
## the hand-edit hazards of the [input] section never come into it.
func _ensure_taunt_action() -> void:
	if InputMap.has_action(&"taunt"):
		return
	InputMap.add_action(&"taunt")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_G
	InputMap.action_add_event(&"taunt", key)
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_DPAD_UP
	InputMap.action_add_event(&"taunt", pad)

## F opens the fighter picker mid-match (dead, or alone with nobody around).
func _ensure_change_fighter_action() -> void:
	if InputMap.has_action(&"change_fighter"):
		return
	InputMap.add_action(&"change_fighter")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_F
	InputMap.action_add_event(&"change_fighter", key)

## E grabs one of Undyne's spears out of the wall and flings her off it.
func _ensure_grab_action() -> void:
	if InputMap.has_action(&"grab"):
		return
	InputMap.add_action(&"grab")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_E
	InputMap.action_add_event(&"grab", key)
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_X
	InputMap.action_add_event(&"grab", pad)

## Right stick axes (Godot 4 JoyAxis enum values).
const STICK_X: int = JOY_AXIS_RIGHT_X
const STICK_Y: int = JOY_AXIS_RIGHT_Y

func _ready() -> void:
	_ensure_taunt_action()
	_ensure_change_fighter_action()
	_ensure_grab_action()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _physics_process(_delta: float) -> void:
	_poll_input()

func _poll_input() -> void:
	# Movement. move_vector is "forward/back, left/right" with forward and right
	# positive, which is what get_move_direction() multiplies the camera basis by.
	move_vector.x = Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	move_vector.y = Input.get_action_strength("move_forward") - Input.get_action_strength("move_backward")
	move_vector = move_vector.limit_length(1.0)

	# Held state
	jump_pressed = Input.is_action_pressed("jump")
	dodge_pressed = Input.is_action_pressed("dodge")
	primary_pressed = Input.is_action_pressed("primary_attack")
	secondary_pressed = Input.is_action_pressed("secondary_ability")
	special_pressed = Input.is_action_pressed("special_ability")

	# Edge state. The engine tracks these against the current physics frame, so
	# no input is dropped regardless of render framerate.
	jump_just_pressed = Input.is_action_just_pressed("jump")
	taunt_just_pressed = InputMap.has_action(&"taunt") and Input.is_action_just_pressed(&"taunt")
	primary_just_pressed = Input.is_action_just_pressed("primary_attack")
	primary_just_released = Input.is_action_just_released("primary_attack")
	secondary_just_pressed = Input.is_action_just_pressed("secondary_ability")
	special_just_pressed = Input.is_action_just_pressed("special_ability")
	grab_just_pressed = InputMap.has_action(&"grab") and Input.is_action_just_pressed(&"grab")
	toggle_camera_just_pressed = Input.is_action_just_pressed("toggle_camera")
	pause_just_pressed = Input.is_action_just_pressed("pause")
	respawn_just_pressed = Input.is_action_just_pressed("respawn")

## Look deltas are accumulated here and drained by consume_look(), because they
## are events rather than actions.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		look_vector += (event as InputEventMouseMotion).relative * mouse_sensitivity
	elif event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis == STICK_X:
			look_vector.x += motion.axis_value * controller_sensitivity * 0.01
		elif motion.axis == STICK_Y:
			look_vector.y += motion.axis_value * controller_sensitivity * 0.01

func consume_look() -> Vector2:
	var look = look_vector
	look_vector = Vector2.ZERO
	return look

func get_move_direction(camera_basis: Basis) -> Vector3:
	var forward = -camera_basis.z
	forward.y = 0
	forward = forward.normalized()
	var right = camera_basis.x
	right.y = 0
	right = right.normalized()
	return (forward * move_vector.y + right * move_vector.x).normalized()

static func set_mouse_capture(capture: bool) -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if capture else Input.MOUSE_MODE_VISIBLE

func get_mouse_sensitivity() -> float:
	return mouse_sensitivity

func set_mouse_sensitivity(sens: float) -> void:
	mouse_sensitivity = clamp(sens, 0.0005, 0.01)