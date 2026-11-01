extends Node

## Feeds synthetic events through the real input path to prove the manager
## reports press/release edges without erroring.
##
## Run with:  godot --headless --path . res://tests/input_test.tscn

var failures := 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])

## Sends a press/release for whatever device the action is actually bound to,
## so this works for keyboard, mouse and controller bindings alike.
##
## Input.parse_input_event() is buffered and only reaches the InputMap on the
## next flush, which happens after the physics step - hence the two-frame wait
## before reading the manager's flags.
func _send(action: StringName, pressed: bool) -> void:
	var events := InputMap.action_get_events(action)
	if events.is_empty():
		_check("action '%s' is bound to something" % action, false)
		return
	var ev: InputEvent = events[0].duplicate()
	ev.pressed = pressed
	Input.parse_input_event(ev)
	# Parsed events are buffered and land a couple of frames later (headless
	# flushes them late), so poll until the engine reports the new state, then
	# give InputManager's own physics poll one more step to pick it up.
	var deadline := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < deadline:
		await get_tree().physics_frame
		if Input.is_action_pressed(action) == pressed:
			await get_tree().physics_frame
			return
	_check("action '%s' registers the synthetic %s" % [action, "press" if pressed else "release"], false)

func _ready() -> void:
	await get_tree().physics_frame

	# --- Jump: press edge, held state, release clears the edge ---
	await _send(&"jump", true)
	_check("jump_pressed reflects held state", InputManager.jump_pressed)
	_check("jump_just_pressed fires on press", InputManager.jump_just_pressed)
	await get_tree().physics_frame
	_check("jump_just_pressed is edge-only", not InputManager.jump_just_pressed)
	await _send(&"jump", false)
	_check("jump_pressed clears on release", not InputManager.jump_pressed)

	# --- Primary attack needs both edges ---
	await _send(&"primary_attack", true)
	_check("primary_just_pressed fires", InputManager.primary_just_pressed)
	_check("primary_just_released stays false", not InputManager.primary_just_released)
	await get_tree().physics_frame
	await _send(&"primary_attack", false)
	_check("primary_just_released fires on release", InputManager.primary_just_released)

	# --- Remaining single-shot actions, checked individually ---
	var edges := {
		&"secondary_ability": "secondary_just_pressed",
		&"special_ability": "special_just_pressed",
		&"toggle_camera": "toggle_camera_just_pressed",
		&"pause": "pause_just_pressed",
		&"respawn": "respawn_just_pressed",
	}
	for action in edges.keys():
		await _send(action, true)
		_check("%s fires" % edges[action], InputManager.get(edges[action]))
		await get_tree().physics_frame
		_check("%s is edge-only" % edges[action], not InputManager.get(edges[action]))
		await _send(action, false)

	# --- Movement axes feed the move vector ---
	await _send(&"move_forward", true)
	await _send(&"move_right", true)
	_check("move_vector.y is forward", InputManager.move_vector.y > 0.5)
	_check("move_vector.x is right", InputManager.move_vector.x > 0.5)
	_check("move_vector is normalised", InputManager.move_vector.length() <= 1.001)
	await _send(&"move_forward", false)
	await _send(&"move_right", false)
	_check("move_vector clears on release", InputManager.move_vector.length() < 0.01)

	print("==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if failures == 0 else "FAILURES", failures])
	get_tree().quit(1 if failures > 0 else 0)