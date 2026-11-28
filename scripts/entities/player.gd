extends CombatEntity

## Camera
## Over-the-shoulder camera. There is no first person: the fighters are the
## point of the game, so the camera always shows yours.
@export var third_person_distance: float = 2.3
@export var third_person_height: float = 1.6
## Lateral shift of the third-person camera toward the right shoulder, so the
## fighter sits beside the crosshair instead of under it. 0 = centred behind.
@export var shoulder_offset: float = 0.62
## Camera lag: how fast the camera catches up with the fighter sideways and
## vertically (higher is tighter), and the furthest it may trail behind. Only
## the position lags; where you aim never does.
@export var camera_lag_speed: float = 13.0
@export var camera_lag_vertical: float = 8.0
@export var camera_lag_max: float = 0.85
## Closer than this to the camera, the body is hidden so a wall at your back
## does not put the lens inside your own head.
const BODY_HIDE_DISTANCE := 0.75
@export var camera_smoothing: float = 10.0
@export var fov: float = 90.0

@onready var camera_pivot: Node3D = get_node("CameraPivot")
@onready var spring_arm: SpringArm3D = get_node("CameraPivot/SpringArm")
@onready var camera: Camera3D = get_node("CameraPivot/SpringArm/Camera")
@onready var third_person_mesh: Node3D = get_node("ThirdPersonMesh")
@onready var viewmodel: Node3D = get_node("CameraPivot/SpringArm/Camera/Viewmodel")
## Current shoulder shift, eased toward shoulder_offset in third person.
var shoulder_shift: float = 0.0
## Extra FOV while dashing, eased in and out so a dash reads as speed.
var _fov_extra: float = 0.0

## Input
var yaw: float = 0.0
var pitch: float = 0.0
## Kept for older call sites; always true now.
var is_third_person: bool = true
## +1 = over the right shoulder, -1 = over the left (C swaps).
var shoulder_side: float = 1.0
var target_yaw: float = 0.0
var target_pitch: float = 0.0
## Starting look direction, from the spawn point.
var spawn_yaw: float = 0.0

## Movement
var wish_dir: Vector3 = Vector3.ZERO
var is_on_floor_cached: bool = false
var coyote_time: float = 0.0
const COYOTE_TIME_MAX = 0.12
var jump_buffer: float = 0.0
const JUMP_BUFFER_MAX = 0.15

## Attack
var primary_attack_index: int = 0
var combo_timer: float = 0.0
const COMBO_WINDOW = 0.5
## Auto-fire: holding the button keeps attacking for these effect types.
var _shake: float = 0.0

## Ability wheels. Holding a slot with several options (Frisk's weapons and
## armour, Omega Flowey's SOULs) opens the picker; a quick tap uses the
## equipped option. [member _wheel_hold] times the press.
const WHEEL_HOLD_TIME := 0.18
var _wheel_slot: StringName = &""
var _wheel_hold: float = 0.0
var _wheel_ui_open: bool = false

## Undyne's spear grapple. Her spears stick where they land (see
## CombatEntity.embed_spear); E pulls her onto one, and jump or E again flings
## her off it.
const GRAB_REACH := 9.0
const GRAPPLE_SPEED := 34.0
const GRAPPLE_TIMEOUT := 1.2
const HANG_TIME := 1.5
const FLING_SPEED := 20.0
## Upward lean added to the fling direction, so a flat look still clears the
## floor. Looking up launches her straight up; looking down drives her down.
const FLING_LIFT := 0.42
## The anchor she is holding. Untyped on purpose: it is looked up through the
## spear_anchors group, so this script need not depend on SpearAnchor.
var _spear_anchor = null
var _grapple_timer: float = 0.0
var _hang_timer: float = 0.0
## Anchors she has already been prompted about, so the hint shows once each.
var _grab_hinted: Array = []

## Online: on the host, a remote human's fighter reads this instead of the
## keyboard (see scripts/net/net_input.gd). Null for everyone else.
var net_input = null
## Online, on the host: the fighter a remote player picked while dead.
var net_pending_class = null
## Set while a client replays an ability: the host's aim for that cast.
var _replay_aim = null

## Where this fighter's controls come from: the keyboard, or a remote player.
func _in():
	return net_input if net_input != null else InputManager

## The ability wheel is a local menu; a remote player's wheel lives on their
## own screen.
func _wheel_open() -> bool:
	return is_local_player and AbilityWheel.is_open

## References
@onready var raycast_3d: RayCast3D = get_node("CameraPivot/SpringArm/Camera/RayCast3D")

func initialize(class_data: ClassData, is_local: bool) -> void:
	super.initialize(class_data, is_local)

	if is_local:
		var settings = get_node_or_null(^"/root/Settings")
		if settings != null:
			fov = settings.fov
		_setup_camera()
		_setup_viewmodel()
		camera.current = true
		InputManager.set_mouse_capture(true)
		UIManager.show_hud()
		# Spring arm must not collide with our own capsule.
		spring_arm.add_excluded_object(get_rid())

## Eye level and stand-off follow the body's chart height, so a tall fighter is
## not filmed from the waist and a short one is not filmed from above. 1.8 m
## keeps the old framing exactly (1.62 m / 2.3 m). A transformation (NEO, OMEGA)
## changes the height; CombatKit calls this again through refresh_body_size().
func apply_body_camera() -> void:
	var body := body_height()
	third_person_height = clampf(body * 0.9, 1.45, 4.2)
	third_person_distance = clampf(2.3 + (body - 1.8) * 0.5, 1.9, 5.5)
	if spring_arm != null:
		spring_arm.spring_length = third_person_distance
	if camera_pivot != null:
		camera_pivot.global_position = global_position + Vector3(0.0, third_person_height, 0.0)

func _setup_camera() -> void:
	camera.fov = fov
	is_third_person = true
	shoulder_shift = shoulder_offset * shoulder_side
	spring_arm.position.x = shoulder_shift
	if animator:
		animator.enabled = true
	if viewmodel:
		viewmodel.visible = false
	# The pivot follows the fighter by itself (see _follow_camera), so it can
	# trail behind instead of being bolted to the body.
	camera_pivot.top_level = true
	apply_body_camera()
	rotation = Vector3.ZERO
	yaw = spawn_yaw
	pitch = 0.0
	camera_pivot.rotation = Vector3(pitch, yaw, 0.0)
	if third_person_mesh:
		third_person_mesh.rotation.y = yaw

func _setup_viewmodel() -> void:
	# First person is gone, so there is no viewmodel to build.
	pass

func _process(delta: float) -> void:
	if is_local_player and camera_pivot != null:
		_follow_camera(delta)

## Camera lag. The pivot chases the fighter with a little give - quicker
## sideways than vertically, so jumps and landings read as weight - and is never
## allowed to trail further than camera_lag_max, so a bunnyhop at full speed
## cannot outrun it. A respawn or teleport snaps instead of sweeping across
## the map.
func _follow_camera(delta: float) -> void:
	var target := global_position + Vector3(0.0, third_person_height, 0.0)
	var cur := camera_pivot.global_position
	if cur.distance_to(target) > 5.0:
		cur = target
	var side := 1.0 - exp(-camera_lag_speed * delta)
	var up := 1.0 - exp(-camera_lag_vertical * delta)
	cur.x = lerpf(cur.x, target.x, side)
	cur.z = lerpf(cur.z, target.z, side)
	cur.y = lerpf(cur.y, target.y, up)
	var trail := cur - target
	if trail.length() > camera_lag_max:
		cur = target + trail.normalized() * camera_lag_max
	camera_pivot.global_position = cur
	# Backed against a wall the spring arm pulls the camera right up to the
	# body; hide it rather than look out through its face.
	camera_hides_body = spring_arm.get_hit_length() < BODY_HIDE_DISTANCE

func _physics_process(delta: float) -> void:
	if net_puppet:
		super._physics_process(delta)
		if is_local_player:
			_client_local_tick(delta)
		return
	if net_input != null:
		net_input.begin_tick()
	_controlled_tick(delta)
	if net_input != null:
		net_input.end_tick()

func _controlled_tick(delta: float) -> void:
	super._physics_process(delta)
	var controlled := is_local_player or net_input != null

	if is_dead:
		velocity = Vector3.ZERO
		move_and_slide()
		if controlled:
			_end_grapple()
			_cancel_wheel()
			if _controls_active():
				_handle_dead_input()
			_update_camera(delta)
		return

	if controlled:
		if recover_if_out_of_bounds():
			pass
		if _controls_active():
			_handle_input(delta)
		else:
			wish_dir = Vector3.ZERO
			_cancel_wheel()
			if is_local_player:
				InputManager.consume_look()
		if is_grappling():
			_update_grapple(delta)
		else:
			_handle_movement(delta)
		_update_camera(delta)
		if _controls_active():
			_handle_attacks()

	move_and_slide()

	is_on_floor_cached = is_on_floor()
	_update_animator(delta)

	if is_third_person and third_person_mesh:
		third_person_mesh.global_rotation.y = lerp_angle(third_person_mesh.global_rotation.y, yaw, 0.25)

## Input only drives the fighter while a match is actually running (and,
## online, while no menu is open over it: the game does not pause there).
func _controls_active() -> bool:
	if not GameManager.is_match_running() or get_tree().paused:
		return false
	return not (is_local_player and UIManager.menu_open())

## The few keys that still matter while you are dead and waiting to respawn:
## R comes back now, F opens the fighter picker for the next life (the respawn
## screen promises it), Escape pauses. They used to be read inside
## _handle_input(), which the dead branch above never reaches.
func _handle_dead_input() -> void:
	if not is_local_player:
		return
	if InputManager.respawn_just_pressed:
		request_respawn()
	if InputManager.pause_just_pressed:
		UIManager.show_pause_menu()
	if InputMap.has_action(&"change_fighter") and Input.is_action_just_pressed(&"change_fighter") \
			and GameManager.can_change_class():
		UIManager.show_class_select_picker()

func _handle_input(delta: float) -> void:
	if net_input != null:
		# A remote player's camera is on their screen; they send where it points.
		yaw = net_input.yaw
		pitch = clamp(net_input.pitch, -1.4, 1.4)
	else:
		var look = InputManager.consume_look()
		if AbilityWheel.is_open:
			# The picker is cursor-driven; swallow look so the camera stays still.
			pass
		else:
			yaw -= look.x
			pitch -= look.y * (-1.0 if InputManager.invert_y else 1.0)
			pitch = clamp(pitch, -1.4, 1.4)

	camera_pivot.rotation.y = yaw
	camera_pivot.rotation.x = pitch

	wish_dir = _in().get_move_direction(camera_pivot.global_basis)
	_update_ability_wheel(delta)

	# Sans: holding dodge is a stance; the blink itself only fires when a hit
	# would land (CombatKit.before_damage).
	if _in().dodge_pressed and not _wheel_open():
		CombatKit.manual_dodge(self, wish_dir, delta)
	else:
		CombatKit.release_dodge(self)

	# Holding jump keeps hopping (Quake 3 style), which is what makes
	# bunnyhopping playable without frame-perfect presses.
	if _in().jump_just_pressed or (_in().jump_pressed and not _wheel_open()):
		jump_buffer = JUMP_BUFFER_MAX
	else:
		jump_buffer -= delta

	if is_on_floor_cached:
		coyote_time = COYOTE_TIME_MAX
	else:
		coyote_time -= delta

	if _in().toggle_camera_just_pressed:
		toggle_camera()

	if _in().taunt_just_pressed and not _wheel_open():
		taunt()

	_handle_spear_grab()

	if not is_local_player:
		return

	if InputManager.pause_just_pressed:
		_cancel_wheel()
		UIManager.show_pause_menu()

	# Change fighter: while dead, or any time nobody else is around.
	if InputMap.has_action(&"change_fighter") and Input.is_action_just_pressed(&"change_fighter") \
			and not AbilityWheel.is_open and GameManager.can_change_class():
		_cancel_wheel()
		UIManager.show_class_select_picker()

## Hold-to-open, release-to-pick. Slots without a wheel behave exactly as
## before; a wheel slot is swallowed here so it does not also attack on press.
func _update_ability_wheel(delta: float) -> void:
	# A remote player works their wheel on their own screen and sends the pick.
	if net_input != null:
		return
	if _wheel_slot == &"":
		for slot in [&"primary", &"secondary", &"special"]:
			if _slot_just_pressed(slot) and CombatKit.wheel_available(self, slot):
				_wheel_slot = slot
				_wheel_hold = 0.0
				return
		return

	var pressed := _slot_pressed(_wheel_slot)
	if _wheel_ui_open:
		if not pressed:
			_finish_wheel()
		return

	_wheel_hold += delta
	if pressed and _wheel_hold >= WHEEL_HOLD_TIME:
		_open_wheel()
		return
	if not pressed:
		var slot := _wheel_slot
		_wheel_slot = &""
		_cast_slot(slot)

func _open_wheel() -> void:
	var opts: Array = CombatKit.wheel_options(self, _wheel_slot)
	if opts.size() < 2:
		var slot := _wheel_slot
		_wheel_slot = &""
		_cast_slot(slot)
		return
	var accent: Color = class_data.soul_color if class_data != null else Color.WHITE
	AbilityWheel.open_wheel(self, CombatKit.wheel_title(self, _wheel_slot), opts,
		CombatKit.wheel_selected(self, _wheel_slot), accent)
	_wheel_ui_open = true

func _finish_wheel() -> void:
	var slot := _wheel_slot
	var idx: int = AbilityWheel.selected
	_wheel_slot = &""
	_wheel_ui_open = false
	AbilityWheel.close_wheel()
	if Net.is_client():
		Net.send_cmd("wheel", [String(slot), idx, slot == &"special"])
		return
	CombatKit.wheel_choose(self, slot, idx)
	# Picking a SOUL attack should fire it right away; weapons and armour only
	# change what the next tap will use.
	if slot == &"special" and can_use_special():
		use_special()

func _cancel_wheel() -> void:
	_wheel_slot = &""
	_wheel_ui_open = false
	if is_local_player and AbilityWheel.is_open:
		AbilityWheel.close_wheel()

func _cast_slot(slot: StringName) -> void:
	if Net.is_client():
		Net.send_cmd("cast", [String(slot)])
		return
	net_cast_slot(slot)

## Casts [param slot] if it is ready (the host runs this for remote wheels).
func net_cast_slot(slot: StringName) -> void:
	match slot:
		&"primary":
			if can_use_primary():
				use_primary()
		&"secondary":
			if can_use_secondary():
				use_secondary()
		&"special":
			if can_use_special():
				use_special()

func _slot_pressed(slot: StringName) -> bool:
	match slot:
		&"primary":
			return _in().primary_pressed
		&"secondary":
			return _in().secondary_pressed
		&"special":
			return _in().special_pressed
	return false

func _slot_just_pressed(slot: StringName) -> bool:
	match slot:
		&"primary":
			return _in().primary_just_pressed
		&"secondary":
			return _in().secondary_just_pressed
		&"special":
			return _in().special_just_pressed
	return false

func _handle_movement(delta: float) -> void:
	var hop := jump_buffer > 0.0 and blue_timer <= 0.0 and root_timer <= 0.0
	apply_horizontal(wish_dir, delta, hop)
	var jumped := apply_vertical(jump_buffer > 0.0, coyote_time > 0.0 and launch_timer <= 0.0, delta)
	if jumped:
		jump_buffer = 0.0
		coyote_time = 0.0

func _update_camera(delta: float) -> void:
	var t := minf(camera_smoothing * delta, 1.0)
	spring_arm.spring_length = lerp(spring_arm.spring_length, third_person_distance, t)
	# Dash FOV kick: a short widening that settles back on its own.
	var want_kick := 7.0 if dash_timer > 0.0 else 0.0
	# Bunnyhop speed widens the view a little too, so going fast feels fast.
	var run := run_speed()
	if run > 0.1:
		want_kick = maxf(want_kick, clampf((horizontal_speed() - run) / run, 0.0, 1.0) * 9.0)
	_fov_extra = lerp(_fov_extra, want_kick, minf(delta * 9.0, 1.0))
	camera.fov = fov + _fov_extra
	# Ease the shoulder shift, so swapping shoulders slides across.
	shoulder_shift = lerp(shoulder_shift, shoulder_offset * shoulder_side, t)
	spring_arm.position.x = shoulder_shift
	# Screen shake when hurt.
	if _shake > 0.0:
		_shake = maxf(_shake - delta * 2.5, 0.0)
		var amt := _shake * _shake * 0.25
		camera.h_offset = randf_range(-amt, amt)
		camera.v_offset = randf_range(-amt, amt)
	else:
		camera.h_offset = 0.0
		camera.v_offset = 0.0

func add_shake(amount: float) -> void:
	var settings = get_node_or_null(^"/root/Settings")
	if settings != null and not settings.screen_shake:
		return
	_shake = clampf(_shake + amount, 0.0, 1.2)

## The camera key swaps shoulders (it used to switch to first person), which
## is what you want when a corner is on the wrong side.
func toggle_camera() -> void:
	shoulder_side = -shoulder_side

func _handle_attacks() -> void:
	# A wheel slot is handled on release by _update_ability_wheel().
	if _wheel_slot != &"" or _wheel_open():
		return
	# Primary is automatic: hold to keep attacking.
	if _in().primary_pressed and can_use_primary():
		use_primary()
	if _in().secondary_just_pressed and can_use_secondary():
		use_secondary()
	if _in().special_just_pressed and can_use_special():
		use_special()

# ---------------------------------------------------------------- aiming

func _chest() -> Vector3:
	return global_position + Vector3.UP * 1.25

## Where the crosshair points in the world: the first wall or fighter along
## the camera ray, or a point far away.
func get_aim_point(max_dist: float = 250.0) -> Vector3:
	if _replay_aim != null:
		return _replay_aim[1]
	if net_input != null and net_input.has_aim:
		return net_input.aim_point
	var from := camera.global_position
	var dir := -camera.global_basis.z
	if not is_inside_tree():
		return from + dir * max_dist
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * max_dist)
	q.collision_mask = LAYER_WORLD | LAYER_ENTITY_HITBOX
	q.collide_with_areas = true
	q.exclude = [get_rid(), hitbox_area.get_rid()]
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return from + dir * max_dist
	return hit.position

## Unit direction from the chest to the crosshair target.
func get_aim_direction() -> Vector3:
	if _replay_aim != null:
		return _replay_aim[0]
	if net_input != null and net_input.has_aim:
		return net_input.aim_dir
	var to := get_aim_point() - _chest()
	if to.length() < 1.5:
		return -camera.global_basis.z
	return to.normalized()

func get_flat_aim() -> Vector3:
	var d := -camera.global_basis.z
	d.y = 0.0
	return d.normalized() if d.length() > 0.01 else -global_basis.z

## The fighter under (or nearest) the crosshair, for targeted abilities such as
## Asgore's Break and Chara's 9999.
func get_aim_target():
	if _replay_aim != null:
		return _replay_aim[2]
	if net_input != null and net_input.aim_target_nid != 0:
		var t = Net.entity(net_input.aim_target_nid)
		if t != null:
			return t
	var point := get_aim_point()
	var best = null
	var best_d := 3.5
	for e in GameManager.all_entities:
		if e == self or not is_instance_valid(e) or e.get("is_dead") == null or e.is_dead:
			continue
		var d: float = e.global_position.distance_to(point)
		if d < best_d:
			best_d = d
			best = e
	return best

# --------------------------------------------------------------- abilities

func use_primary() -> void:
	CombatKit.cast(self, &"primary", get_aim_direction(), get_aim_point(), get_aim_target())

	if animator != null:
		animator.play_once(_clip_for_effect(class_data.primary_effect_type, true))

	start_primary_cooldown()

	if class_data.primary_sound:
		AudioManager.play_sound_on_entity(class_data.primary_sound, self)

func use_secondary() -> void:
	CombatKit.cast(self, &"secondary", get_aim_direction(), get_aim_point(), get_aim_target())

	if animator != null:
		animator.play_once(_clip_for_effect(class_data.secondary_effect_type, false))

	start_secondary_cooldown()

	if class_data.secondary_sound:
		AudioManager.play_sound_on_entity(class_data.secondary_sound, self)

func use_special() -> void:
	CombatKit.cast(self, &"special", get_aim_direction(), get_aim_point(), get_aim_target())

	if animator != null:
		animator.play_once(_clip_for_effect(class_data.special_effect_type, false))

	start_special_cooldown()

	if class_data.special_sound:
		AudioManager.play_sound_on_entity(class_data.special_sound, self)

## One dispatcher for both the secondary and the special slot, so any effect
## type works in either.
func _run_effect(effect: StringName, value: float, duration: float, reach: float, is_special: bool) -> void:
	match effect:
		&"dash":
			perform_dash(value if value > 0.0 else reach, 0.0)
		&"dash_slash":
			perform_dash(reach, value)
		&"teleport":
			perform_teleport(reach)
		&"heal_pulse":
			perform_heal_pulse(value)
		&"bone_zone":
			perform_bone_zone(value, duration, reach)
		&"damage_boost":
			activate_damage_boost(value, duration)
		&"speed_boost":
			apply_speed_boost(value, duration)
			spawn_cast_ring(class_data.soul_color, 2.5)
		&"charged_beam":
			fire_charged_beam(value, duration, reach)
		&"high_damage_shot":
			fire_high_damage_shot(value, reach)
		&"protective_shield":
			apply_shield(value, duration)
			create_buff_effect("shield", duration)
		&"projectile_burst":
			fire_burst(_chest() + get_aim_direction() * 0.7, get_aim_direction(), class_data.burst_count,
					class_data.burst_fan_degrees, value, maxf(class_data.primary_projectile_speed, 30.0), reach)

func fire_projectile(_attack_type: StringName = &"primary"):
	var dir := get_aim_direction()
	fire_primary_projectiles(_chest() + dir * 0.7, dir)

func melee_attack(_attack_type: StringName = &"primary") -> void:
	if animation_player:
		var anim_name = "attack_%d" % primary_attack_index
		if animation_player.has_animation(anim_name):
			animation_player.play(anim_name)
	primary_attack_index = (primary_attack_index + 1) % 3
	combo_timer = COMBO_WINDOW
	melee_sweep(get_flat_aim(), class_data.primary_range, class_data.primary_damage * damage_boost_multiplier)

func get_projectile_spawn_position() -> Vector3:
	return _chest() + get_aim_direction() * 0.7

func perform_dash(distance: float = -1.0, slash_damage: float = 0.0) -> void:
	if distance <= 0.0:
		distance = class_data.secondary_range
	# Dash where you're moving, or where you're looking if standing still.
	var dir := wish_dir if wish_dir.length() > 0.1 else get_flat_aim()
	start_dash(dir, distance, 0.22, slash_damage * damage_boost_multiplier)

func perform_teleport(distance: float = -1.0) -> void:
	if distance <= 0.0:
		distance = class_data.secondary_range
	var dir := wish_dir if wish_dir.length() > 0.1 else get_flat_aim()
	var from := global_position + Vector3.UP * 1.0
	var target := from + dir * distance
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, target)
	q.collision_mask = LAYER_WORLD
	q.exclude = [get_rid()]
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		target = hit.position - dir * 0.8
	# Settle onto whatever floor is under the destination.
	var down := PhysicsRayQueryParameters3D.create(target, target + Vector3.DOWN * 12.0)
	down.collision_mask = LAYER_WORLD
	down.exclude = [get_rid()]
	var floor_hit := space.intersect_ray(down)
	SoulFX.ring(self, global_position + Vector3.UP * 0.1, class_data.soul_color, 1.5)
	global_position = floor_hit.position + Vector3.UP * 0.05 if not floor_hit.is_empty() else target - Vector3.UP
	velocity.y = 0.0
	SoulFX.ring(self, global_position + Vector3.UP * 0.1, class_data.soul_color, 1.5)

# ---------------------------------------------------------- spear grapple

## True while she is zipping onto, or hanging from, one of her spears.
func is_grappling() -> bool:
	return _spear_anchor != null and is_instance_valid(_spear_anchor)

## Only Undyne's kit leaves spears stuck in walls, so only she can grab them.
func _spears_stick() -> bool:
	return class_data != null and StringName(class_data.get("kit")) == &"undyne"

func _handle_spear_grab() -> void:
	if not _spears_stick():
		return
	if is_grappling():
		# Jump (or E again) launches her off the shaft.
		if _in().jump_just_pressed or _in().grab_just_pressed:
			_fling_off_spear()
		return
	var anchor = _grabbable_spear()
	if anchor == null:
		return
	if is_human() and not _grab_hinted.has(anchor.get_instance_id()):
		_grab_hinted.append(anchor.get_instance_id())
		tell("* Press E to grab the spear.")
	if _in().grab_just_pressed:
		_start_grapple(anchor)

## Nearest stuck spear she has a clear line to, within reach, or null.
func _grabbable_spear():
	var best = null
	var best_d := GRAB_REACH
	for anchor in get_tree().get_nodes_in_group(&"spear_anchors"):
		if not is_instance_valid(anchor) or not anchor.is_available():
			continue
		var at: Vector3 = anchor.hang_point()
		var d: float = global_position.distance_to(at)
		if d >= best_d or not _clear_line(at):
			continue
		best_d = d
		best = anchor
	return best

## Spears are grabbed over open air, never through the wall they are stuck in.
func _clear_line(at: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(_chest(), at)
	q.collision_mask = LAYER_WORLD
	q.exclude = [get_rid()]
	return space.intersect_ray(q).is_empty()

func _start_grapple(anchor) -> void:
	_spear_anchor = anchor
	_grapple_timer = GRAPPLE_TIMEOUT
	_hang_timer = 0.0
	velocity = Vector3.ZERO
	dash_timer = 0.0
	launch_timer = 0.0
	var tint: Color = class_data.soul_color if class_data != null else Color(0.4, 0.9, 1.0)
	SoulFX.streak(self, global_position + Vector3.UP, anchor.global_position - global_position, tint, 3.0)
	AudioManager.play_sfx_at("res://assets/sounds/abilities/spear.wav", self, -6.0, 1.15)
	tell("* Jump or E again to fling off.")

## Pulls her onto the shaft, then holds her there. Gravity and movement input
## are skipped for as long as this runs (see _physics_process).
func _update_grapple(delta: float) -> void:
	var anchor = _spear_anchor
	if anchor == null or not is_instance_valid(anchor) or not anchor.is_available():
		_end_grapple()
		return
	var at: Vector3 = anchor.hang_point() - Vector3.UP * _hang_drop()
	if _grapple_timer > 0.0:
		_grapple_timer = maxf(_grapple_timer - delta, 0.0)
		var to: Vector3 = at - global_position
		if to.length() <= 1.0 or _grapple_timer <= 0.0:
			_grapple_timer = 0.0
			_hang_timer = 0.0
			global_position = at
			velocity = Vector3.ZERO
			return
		velocity = to.normalized() * minf(GRAPPLE_SPEED, to.length() / maxf(delta, 0.0001))
		return
	global_position = at
	velocity = Vector3.ZERO
	_hang_timer += delta
	if _hang_timer >= HANG_TIME:
		_end_grapple()

## How far below the grab point the body hangs (her feet are the origin).
func _hang_drop() -> float:
	return clampf(body_height() * 0.45, 0.7, 1.9)

## Launches her off the shaft along wherever she is looking - pitch included,
## so looking up sends her high and a flat look still hops clear of the floor -
## and pulls the spear out of the wall with her.
func _fling_off_spear() -> void:
	if not is_grappling():
		_end_grapple()
		return
	var dir := get_aim_direction()
	dir.y += FLING_LIFT
	if dir.length() < 0.01:
		dir = Vector3.UP
	dir = dir.normalized()
	velocity = dir * FLING_SPEED
	launch_timer = 0.25
	jump_buffer = 0.0
	coyote_time = 0.0
	var tint: Color = class_data.soul_color if class_data != null else Color(0.4, 0.9, 1.0)
	SoulFX.streak(self, global_position + Vector3.UP, Vector3(dir.x, 0.0, dir.z), tint, 4.5)
	AudioManager.play_sfx_at("res://assets/sounds/abilities/spear.wav", self, -5.0, 0.9)
	_end_grapple(true)

## Drops the hold. [param pull_out] is true when she flung herself off, which
## takes the spear out of the wall; letting go leaves it there for next time.
func _end_grapple(pull_out: bool = false) -> void:
	var anchor = _spear_anchor
	_spear_anchor = null
	_grapple_timer = 0.0
	_hang_timer = 0.0
	if not pull_out:
		return
	if anchor != null and is_instance_valid(anchor) and anchor.is_available():
		anchor.consume()

func perform_heal_pulse(amount: float = -1.0) -> void:
	if amount <= 0.0:
		amount = class_data.secondary_effect_value
	create_heal_effect(2.0)
	spawn_cast_ring(Color(0.3, 1.0, 0.4, 1.0), 3.0)
	do_heal_pulse(amount)

func perform_bone_zone(dps: float = -1.0, duration: float = -1.0, radius: float = -1.0) -> void:
	if dps < 0.0:
		dps = class_data.secondary_effect_value
	if duration < 0.0:
		duration = class_data.secondary_duration
	if radius < 0.0:
		radius = class_data.secondary_range
	# Drop it where you're aiming, up to 14 m away, snapped to the floor.
	var at := get_aim_point(14.0)
	var space := get_world_3d().direct_space_state
	var down := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.5, at + Vector3.DOWN * 20.0)
	down.collision_mask = LAYER_WORLD
	down.exclude = [get_rid()]
	var hit := space.intersect_ray(down)
	if not hit.is_empty():
		at = hit.position
	place_zone(at, dps, duration, radius)

func activate_damage_boost(mult: float = -1.0, duration: float = -1.0) -> void:
	if mult <= 0.0:
		mult = class_data.special_effect_value
	if duration <= 0.0:
		duration = class_data.special_duration
	apply_damage_boost(mult, duration)
	create_buff_effect("damage_boost", duration)

func fire_charged_beam(dps: float = -1.0, duration: float = -1.0, reach: float = -1.0) -> void:
	if dps <= 0.0:
		dps = class_data.special_effect_value
	if duration <= 0.0:
		duration = class_data.special_duration
	if reach <= 0.0:
		reach = class_data.special_range
	var beam = preload("res://scenes/projectiles/charged_beam.tscn").instantiate()
	var tint = class_data.get("projectile_color")
	if tint is Color and tint.a > 0.0:
		beam.beam_color = tint
	beam.follow = self
	_spawn_node_at(beam, get_projectile_spawn_position())
	beam.look_at(beam.global_position + get_aim_direction())
	beam.call_deferred("initialize", dps * damage_boost_multiplier, duration, reach, self)

func fire_high_damage_shot(damage: float = -1.0, reach: float = -1.0) -> void:
	if damage <= 0.0:
		damage = class_data.special_effect_value
	if reach <= 0.0:
		reach = class_data.special_range
	var scene = class_data.special_projectile_scene
	if not scene:
		scene = preload("res://scenes/projectiles/high_damage_projectile.tscn")
	var dir := get_aim_direction()
	_launch_projectile(scene, _chest() + dir * 0.8, dir, 80.0, damage * damage_boost_multiplier, reach,
			class_data.get("projectile_color"), 1.6)

## Legacy entry points kept for anything still calling them.
func activate_protective_shield() -> void:
	apply_shield(class_data.special_effect_value, class_data.special_duration)
	create_buff_effect("shield", class_data.special_duration)

func create_heal_effect(radius: float) -> Node3D:
	var effect = GPUParticles3D.new()
	effect.emitting = true
	effect.amount = 24
	effect.lifetime = 0.6
	effect.one_shot = true
	effect.explosiveness = 0.6
	effect.local_coords = false

	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = radius
	proc.direction = Vector3(0, 1, 0)
	proc.spread = 15.0
	proc.initial_velocity_min = 1.0
	proc.initial_velocity_max = 2.5
	proc.gravity = Vector3(0, 0.5, 0)
	proc.scale_min = 0.6
	proc.scale_max = 1.0
	effect.process_material = proc
	effect.draw_pass_1 = _plus_mesh(Color(0.3, 1.0, 0.4, 1.0))

	add_child(effect)
	_auto_free(effect, 0.9)
	return effect

func create_buff_effect(type: StringName, duration: float = -1.0) -> Node3D:
	if duration <= 0.0:
		duration = class_data.special_duration
	var effect = GPUParticles3D.new()
	effect.emitting = true
	effect.amount = 24
	effect.lifetime = 0.8
	effect.local_coords = true

	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.9
	proc.direction = Vector3(0, 1, 0)
	proc.spread = 25.0
	proc.initial_velocity_min = 0.6
	proc.initial_velocity_max = 1.4
	proc.gravity = Vector3(0, 0.3, 0)
	proc.scale_min = 0.5
	proc.scale_max = 1.0
	effect.process_material = proc
	var tint := Color(1.0, 0.3, 0.2, 1.0)
	if type == "shield":
		tint = Color(0.3, 0.8, 1.0, 1.0)
	effect.draw_pass_1 = _plus_mesh(tint, 0.12)
	effect.position = Vector3.UP * 1.0
	add_child(effect)
	_auto_free(effect, duration + 0.5)
	spawn_cast_ring(tint, 2.2)
	return effect

## A tiny glowing billboard square, for buff/heal motes.
func _plus_mesh(color: Color, size: float = 0.16) -> QuadMesh:
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_color = color
	quad.material = mat
	return quad

## Frees a transient visual effect node after `delay` seconds.
## The timer lives inside the node, so nothing fires after it's gone.
func _auto_free(node: Node, delay: float) -> void:
	var timer := Timer.new()
	timer.wait_time = maxf(delay, 0.05)
	timer.one_shot = true
	timer.autostart = true
	timer.timeout.connect(node.queue_free)
	node.add_child(timer)

func hit_confirm() -> void:
	if is_local_player:
		UIManager.show_hitmarker()

func _on_melee_hit_confirm() -> void:
	hit_confirm()

## Puts the local player back in the fight. Deliberately does NOT go through
## GameManager.on_entity_death() - the death was already recorded when die()
## fired, and routing through it again double-counted the death.
func request_respawn() -> void:
	if not is_dead:
		return
	if Net.is_client():
		Net.send_cmd("respawn")
		return
	# A fighter picked while dead is the one this life is played as.
	if net_peer != 0:
		if net_pending_class != null:
			var next_class = net_pending_class
			net_pending_class = null
			GameManager.apply_class_to(self, next_class)
	else:
		GameManager.apply_pending_class()
	var spawn_point = GameManager.pick_spawn_point(self)
	if spawn_point:
		global_position = spawn_point.global_position
		velocity = Vector3.ZERO
		yaw = spawn_point.global_rotation.y
		pitch = 0.0
		camera_pivot.rotation = Vector3(pitch, yaw, 0)
	respawn()

func lerp_angle(from: float, to: float, weight: float) -> float:
	return from + wrapf(to - from, -PI, PI) * weight

func _exit_tree() -> void:
	if is_local_player and (_wheel_slot != &"" or _wheel_ui_open):
		AbilityWheel.close_wheel()

# ================================================================== online

## The skill-check key comes from whoever plays this fighter.
func _skill_press() -> bool:
	return _in().jump_just_pressed

## Client, your own fighter: camera, look, the ability wheel and the menus run
## here; movement and attacks are the host's (see Net._physics_process for the
## packet that carries the keys there).
func _client_local_tick(delta: float) -> void:
	if is_dead:
		_cancel_wheel()
		if _controls_active():
			_handle_dead_input()
		_update_camera(delta)
		return
	if _controls_active():
		var look = InputManager.consume_look()
		if not AbilityWheel.is_open:
			yaw -= look.x
			pitch -= look.y * (-1.0 if InputManager.invert_y else 1.0)
			pitch = clamp(pitch, -1.4, 1.4)
		camera_pivot.rotation = Vector3(pitch, yaw, 0.0)
		wish_dir = InputManager.get_move_direction(camera_pivot.global_basis)
		_update_ability_wheel(delta)
		if InputManager.toggle_camera_just_pressed:
			toggle_camera()
		if InputManager.pause_just_pressed:
			_cancel_wheel()
			UIManager.show_pause_menu()
		if InputMap.has_action(&"change_fighter") and Input.is_action_just_pressed(&"change_fighter") \
				and not AbilityWheel.is_open and GameManager.can_change_class():
			_cancel_wheel()
			UIManager.show_class_select_picker()
	else:
		wish_dir = Vector3.ZERO
		_cancel_wheel()
		InputManager.consume_look()
	_update_camera(delta)
	# Your own turning shows at once instead of waiting for the host.
	if third_person_mesh:
		third_person_mesh.global_rotation.y = lerp_angle(third_person_mesh.global_rotation.y, yaw, 0.35)

## Client: the keys and the aim for this tick, sent to the host (Net adds the
## sequence number and the press counters).
func net_input_packet() -> Array:
	var NI := preload("res://scripts/net/net_input.gd")
	var active := _controls_active() and not is_dead
	var held := 0
	var masked := net_masked_slots()
	if active:
		if InputManager.jump_pressed and not AbilityWheel.is_open:
			held |= NI.HELD_JUMP
		if InputManager.dodge_pressed and not AbilityWheel.is_open:
			held |= NI.HELD_DODGE
		if InputManager.primary_pressed and not masked.has(&"primary") and _wheel_slot == &"":
			held |= NI.HELD_PRIMARY
		if InputManager.secondary_pressed and not masked.has(&"secondary") and _wheel_slot == &"":
			held |= NI.HELD_SECONDARY
		if InputManager.special_pressed and not masked.has(&"special") and _wheel_slot == &"":
			held |= NI.HELD_SPECIAL
	var point := get_aim_point() if active else _chest() - camera_pivot.global_basis.z * 50.0
	var dir := get_aim_direction() if active else -camera_pivot.global_basis.z
	return [wish_dir if active else Vector3.ZERO, yaw, pitch, point, dir,
			Net.nid_of(get_aim_target()) if active else 0, held]

## Slots that open a wheel for this fighter right now: their presses are the
## wheel's, sent as commands rather than as held keys.
func net_masked_slots() -> Array:
	var out := []
	for slot in [&"primary", &"secondary", &"special"]:
		if CombatKit.wheel_available(self, slot):
			out.append(slot)
	return out

## Client: other players' puppets face where the host says they do. Your own
## keeps your camera's facing.
func _net_apply_facing(mesh_yaw: float, p: float) -> void:
	if is_local_player:
		return
	yaw = mesh_yaw
	pitch = p
	if third_person_mesh:
		third_person_mesh.global_rotation.y = mesh_yaw
	if camera_pivot != null:
		camera_pivot.rotation = Vector3(p, mesh_yaw, 0.0)

func _net_prepare_replay(dir: Vector3, point: Vector3, target) -> void:
	_replay_aim = [dir, point, target]

func _net_end_replay() -> void:
	_replay_aim = null

func _net_after_respawn(yaw_at: float) -> void:
	if not is_local_player:
		return
	yaw = yaw_at
	pitch = 0.0
	if camera_pivot != null:
		camera_pivot.rotation = Vector3(pitch, yaw, 0.0)
