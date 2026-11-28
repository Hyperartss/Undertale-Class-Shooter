extends CombatEntity

## Deathmatch bot.
##
## What makes it fair to fight (it used to see through walls, lock onto the
## nearest fighter instantly, and fire at max rate with near-perfect aim):
##
## * It only targets fighters it can SEE: inside its view cone, in range, with
##   line of sight - or ones that just hurt it.
## * New targets take a reaction delay before the first shot, and its aim
##   swings toward the target at a limited turn rate with an error cone that
##   only tightens the longer it keeps tracking the same target.
## * It fires slower than a perfect player, by difficulty, and bots that are
##   already busy with someone are less likely to pile onto the same target.
## * It moves like a player: strafes, keeps its preferred range, picks up
##   health when hurt, and roams toward where the action is.
##
## Difficulty comes from GameManager.bot_difficulty (0 easy, 1 normal, 2 hard).

enum AIState { WANDER, CHASE, ATTACK, RETREAT, USE_ABILITY, SEEK_HEALTH }
var current_state: AIState = AIState.WANDER

const PROFILES := [
	{ # EASY
		"reaction": 0.7, "aim_error": 11.0, "aim_settle": 5.0, "settle_time": 2.0,
		"fire_mult": 1.9, "view_dist": 38.0, "fov": 100.0, "turn": 3.5, "strafe": 0.35,
		"ability": 0.3, "seek_health": 0.45, "memory": 2.0, "lead": 0.0, "hop": 0.0,
	},
	{ # NORMAL
		"reaction": 0.42, "aim_error": 7.0, "aim_settle": 2.8, "settle_time": 1.4,
		"fire_mult": 1.4, "view_dist": 55.0, "fov": 125.0, "turn": 5.5, "strafe": 0.65,
		"ability": 0.55, "seek_health": 0.5, "memory": 3.0, "lead": 0.4, "hop": 0.05,
	},
	{ # HARD
		"reaction": 0.24, "aim_error": 4.0, "aim_settle": 1.3, "settle_time": 1.0,
		"fire_mult": 1.05, "view_dist": 80.0, "fov": 160.0, "turn": 9.0, "strafe": 0.9,
		"ability": 0.85, "seek_health": 0.55, "memory": 4.0, "lead": 0.85, "hop": 0.15,
	},
]

var profile: Dictionary = PROFILES[1]

## Targeting
var target = null
var target_last_seen_pos: Vector3 = Vector3.ZERO
var target_visible: bool = false
var lose_target_timer: float = 0.0
var reaction_left: float = 0.0
var track_time: float = 0.0
var _scan_timer: float = 0.0
## Who hurt us last, and when (msec).
var _attacker = null
var _attacked_at: int = -100000

## Aim
var aim_dir: Vector3 = Vector3.FORWARD

## Movement
var wander_target: Vector3 = Vector3.ZERO
var wander_timer: float = 0.0
const WANDER_INTERVAL = 8.0
var stuck_timer: float = 0.0
## Seconds spent at the end of a path that stops short of the goal (it is up
## on a roof only a jump pad reaches, say). Past a few, the goal is dropped.
var _unreachable_time: float = 0.0
var last_position: Vector3 = Vector3.ZERO
var _strafe_dir: float = 1.0
var _strafe_timer: float = 0.0
var _move_wish: Vector3 = Vector3.ZERO
var _want_jump: bool = false
var _health_goal = null
## Unsticking: a short walk away from whatever we're pressed against.
var _escape_time: float = 0.0
var _escape_dir: Vector3 = Vector3.ZERO
## Pickups we gave up on (couldn't reach) -> msec until we try again.
var _ignored_items: Dictionary = {}

## Attack
var attack_timer: float = 0.0
var preferred_range: float = 15.0
var _ability_timer: float = 0.0

## Kept for the old tuning knobs (now driven by the difficulty profile).
@export var reaction_time: float = 0.3
@export var aim_accuracy: float = 0.8
@export var ability_usage_chance: float = 0.3

## References
@onready var navigation_agent: NavigationAgent3D = get_node("NavigationAgent")
@onready var raycast_3d: RayCast3D = get_node("RayCast3D")

func initialize(class_data: ClassData, is_local: bool) -> void:
	super.initialize(class_data, is_local)
	profile = PROFILES[clampi(GameManager.bot_difficulty, 0, PROFILES.size() - 1)]
	reaction_time = profile["reaction"]
	_scan_timer = randf() * 0.2
	_ability_timer = randf() * 0.5
	_strafe_dir = 1.0 if randf() < 0.5 else -1.0
	aim_dir = -global_basis.z
	if not damaged.is_connected(_on_damaged):
		damaged.connect(_on_damaged)
	_setup_ai()
	_pick_wander_target()

func _setup_ai() -> void:
	if class_data.primary_is_projectile:
		preferred_range = clampf(class_data.primary_range * 0.5, 8.0, 22.0)
	else:
		preferred_range = maxf(class_data.primary_range * 0.8, 1.6)
	if navigation_agent:
		navigation_agent.path_desired_distance = 1.0
		navigation_agent.target_desired_distance = 1.0
		navigation_agent.radius = 0.6
		navigation_agent.height = 1.8
		navigation_agent.path_max_distance = 4.0

func _on_damaged(src, _amount: float) -> void:
	if src != null and is_instance_valid(src) and src != self and not is_friend(src):
		_attacker = src
		_attacked_at = Time.get_ticks_msec()

func _physics_process(delta: float) -> void:
	# Online, on a client: a puppet of the host's bot. No AI here.
	if net_puppet:
		super._physics_process(delta)
		return
	super._physics_process(delta)

	if is_dead:
		velocity = Vector3.ZERO
		move_and_slide()
		return

	if recover_if_out_of_bounds():
		_pick_wander_target()

	_move_wish = Vector3.ZERO
	_want_jump = false
	if GameManager.is_match_running():
		_update_ai(delta)
	if _escape_time > 0.0:
		_escape_time -= delta
		_move_wish = _escape_dir
	_handle_movement(delta)
	move_and_slide()
	_update_facing(delta)
	_update_animator(delta)

# ------------------------------------------------------------ perception

func _eye() -> Vector3:
	return global_position + Vector3.UP * 1.5

func _chest_of(e) -> Vector3:
	return e.global_position + Vector3.UP * 1.1

func _can_see(e) -> bool:
	if not is_inside_tree():
		return false
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(_eye(), _chest_of(e) + Vector3.UP * 0.3)
	q.collision_mask = LAYER_WORLD
	q.exclude = [get_rid(), e.get_rid()]
	return space.intersect_ray(q).is_empty()

func _in_view_cone(e) -> bool:
	var to: Vector3 = e.global_position - global_position
	to.y = 0.0
	if to.length() < 6.0:
		return true   # close enough to hear
	var fwd := aim_dir
	fwd.y = 0.0
	if fwd.length() < 0.01:
		return true
	return rad_to_deg(fwd.normalized().angle_to(to.normalized())) <= float(profile["fov"]) * 0.5

func _recently_attacked_by(e) -> bool:
	return e == _attacker and Time.get_ticks_msec() - _attacked_at < 3000

## How many other bots already have [param e] as their target.
func _pressure_on(e) -> int:
	var n := 0
	for other in GameManager.all_entities:
		if other != self and is_instance_valid(other) and other.get("target") == e:
			n += 1
	return n

func _scan_for_target() -> void:
	var best = null
	var best_score := INF
	var view_dist: float = profile["view_dist"]
	for e in GameManager.all_entities:
		if e == self or not is_instance_valid(e) or e.is_dead:
			continue
		# Teammates are never targets; in free-for-all team is -1, so every
		# fighter stays valid.
		if is_friend(e):
			continue
		var dist: float = global_position.distance_to(e.global_position)
		var attacked := _recently_attacked_by(e)
		if dist > view_dist and not attacked:
			continue
		if not attacked and not _in_view_cone(e):
			continue
		if not _can_see(e):
			continue
		var score := dist
		if attacked:
			score -= 25.0
		if e == target:
			score -= 6.0          # stickiness, so it doesn't flip every scan
		if e.get("invuln_timer") != null and e.invuln_timer > 0.0:
			score += 30.0         # leave freshly spawned fighters alone
		score += _pressure_on(e) * 12.0
		if score < best_score:
			best_score = score
			best = e
	if best != null:
		if best != target:
			target = best
			reaction_left = float(profile["reaction"]) * randf_range(0.8, 1.25)
			track_time = 0.0
		target_visible = true
		target_last_seen_pos = target.global_position
		lose_target_timer = 0.0
	elif target != null and is_instance_valid(target) and not target.is_dead:
		target_visible = _can_see(target) and global_position.distance_to(target.global_position) < view_dist
		if target_visible:
			target_last_seen_pos = target.global_position
			lose_target_timer = 0.0
	else:
		target = null
		target_visible = false

# ------------------------------------------------------------ brain

func _update_ai(delta: float) -> void:
	if target != null and (not is_instance_valid(target) or target.is_dead):
		target = null
		target_visible = false
	_scan_timer -= delta
	if _scan_timer <= 0.0:
		_scan_timer = 0.2
		_scan_for_target()
	if target != null and not target_visible:
		lose_target_timer += delta
		if lose_target_timer > float(profile["memory"]):
			target = null
	if target_visible:
		track_time += delta
		reaction_left -= delta

	_update_state(delta)
	_execute_state(delta)

func _update_state(_delta: float) -> void:
	# Health first: a hurt bot goes for food unless an enemy is in its face.
	var hp_frac := current_hp / max_hp
	if hp_frac < float(profile["seek_health"]):
		var close_fight := target_visible and global_position.distance_to(target.global_position) < 6.0
		if not close_fight:
			var item = _nearest_health()
			if item != null:
				_health_goal = item
				current_state = AIState.SEEK_HEALTH
				return
	if current_state == AIState.SEEK_HEALTH:
		if _health_goal == null or not is_instance_valid(_health_goal) or not _health_goal.available \
				or current_hp >= max_hp * 0.95:
			_health_goal = null
			current_state = AIState.WANDER
		else:
			return

	if target == null:
		current_state = AIState.WANDER
		return
	if not target_visible:
		current_state = AIState.CHASE   # go to last seen position
		return
	var dist: float = global_position.distance_to(target.global_position)
	if class_data.primary_is_projectile:
		current_state = AIState.ATTACK if dist <= class_data.primary_range * 0.95 else AIState.CHASE
	else:
		current_state = AIState.ATTACK if dist <= preferred_range + 6.0 else AIState.CHASE

func _execute_state(delta: float) -> void:
	match current_state:
		AIState.WANDER:
			_execute_wander(delta)
		AIState.CHASE:
			_execute_chase(delta)
		AIState.ATTACK:
			_execute_attack(delta)
		AIState.SEEK_HEALTH:
			_execute_seek_health(delta)
		AIState.RETREAT, AIState.USE_ABILITY:
			_execute_attack(delta)
	# Opportunistic abilities in any combat state.
	_ability_timer -= delta
	if _ability_timer <= 0.0:
		_ability_timer = 0.5
		if target != null and target_visible and reaction_left <= 0.0:
			if randf() < float(profile["ability"]):
				_execute_ability()
		elif current_hp < max_hp * 0.6 and randf() < float(profile["ability"]):
			_try_self_heal()

func _execute_wander(delta: float) -> void:
	wander_timer += delta
	# Objective modes keep bots on the point/cart instead of drifting off.
	var interval := 4.0 if GameManager.is_team_mode() else WANDER_INTERVAL
	if wander_timer >= interval or global_position.distance_to(wander_target) < 2.5:
		_pick_wander_target()
		wander_timer = 0.0
	_path_to(wander_target)

func _execute_chase(_delta: float) -> void:
	if target == null:
		return
	var goal: Vector3 = target.global_position if target_visible else target_last_seen_pos
	_path_to(goal)
	if target_visible:
		_aim_at_target(_delta)
		_try_fire(_delta)
	elif global_position.distance_to(target_last_seen_pos) < 2.0:
		target = null

func _execute_seek_health(_delta: float) -> void:
	if _health_goal == null or not is_instance_valid(_health_goal):
		return
	_path_to(_health_goal.global_position)
	if target != null and target_visible:
		_aim_at_target(_delta)
		_try_fire(_delta)

func _execute_attack(delta: float) -> void:
	if target == null:
		return
	_aim_at_target(delta)
	var to: Vector3 = target.global_position - global_position
	to.y = 0.0
	var dist := to.length()
	var toward := to.normalized() if dist > 0.01 else -global_basis.z
	var side := toward.cross(Vector3.UP).normalized()

	_strafe_timer -= delta
	if _strafe_timer <= 0.0:
		_strafe_timer = randf_range(0.5, 1.6)
		if randf() < 0.55:
			_strafe_dir = -_strafe_dir
	var strafe: float = float(profile["strafe"])

	var wish := Vector3.ZERO
	if class_data.primary_is_projectile:
		# Hold the preferred range band while strafing.
		if dist > preferred_range * 1.25:
			wish += toward
		elif dist < preferred_range * 0.6:
			wish -= toward
		wish += side * _strafe_dir * strafe
	else:
		# Melee: close in, weaving a little.
		if dist > class_data.primary_range * 0.7:
			wish += toward
		wish += side * _strafe_dir * strafe * 0.5
	if _blocked(wish):
		_strafe_dir = -_strafe_dir
		wish = toward if not class_data.primary_is_projectile else side * _strafe_dir
	if _drops_off(wish):
		wish = Vector3.ZERO
	_move_wish = wish.normalized() if wish.length() > 0.01 else Vector3.ZERO
	if is_on_floor() and randf() < float(profile["hop"]) * delta * 4.0:
		_want_jump = true
	_try_fire(delta)

# ------------------------------------------------------------ aiming / fire

func _aim_at_target(delta: float) -> void:
	if target == null:
		return
	var aim_point := _chest_of(target)
	if class_data.primary_is_projectile and float(profile["lead"]) > 0.0:
		var t: float = _eye().distance_to(aim_point) / maxf(class_data.primary_projectile_speed, 1.0)
		aim_point += target.velocity * Vector3(1, 0.3, 1) * t * float(profile["lead"])
	var want := (aim_point - (global_position + Vector3.UP * 1.25)).normalized()
	var angle := aim_dir.angle_to(want)
	var step := float(profile["turn"]) * delta
	if angle <= step or angle < 0.0001:
		aim_dir = want
	else:
		aim_dir = aim_dir.slerp(want, step / angle).normalized()

## Current aim error (degrees): starts wide and tightens while tracking.
func _aim_error() -> float:
	var t := clampf(track_time / float(profile["settle_time"]), 0.0, 1.0)
	var err: float = lerpf(float(profile["aim_error"]), float(profile["aim_settle"]), t)
	if target != null and target.velocity.length() > 6.0:
		err *= 1.25   # fast movers are harder to hit
	return err

func _jitter(dir: Vector3, degrees: float) -> Vector3:
	var r := deg_to_rad(degrees)
	var out := dir.rotated(Vector3.UP, randf_range(-r, r))
	var side := out.cross(Vector3.UP)
	if side.length() > 0.01:
		out = out.rotated(side.normalized(), randf_range(-r, r) * 0.6)
	return out.normalized()

func _on_target() -> bool:
	if target == null:
		return false
	var want := (_chest_of(target) - (global_position + Vector3.UP * 1.25)).normalized()
	return rad_to_deg(aim_dir.angle_to(want)) < 14.0

func _try_fire(delta: float) -> void:
	attack_timer += delta
	if target == null or not target_visible or reaction_left > 0.0 or not _on_target():
		return
	var interval: float = class_data.primary_cooldown * float(profile["fire_mult"]) * randf_range(0.9, 1.15)
	if attack_timer < interval or not can_use_primary():
		return
	var dist: float = global_position.distance_to(target.global_position)
	if class_data.primary_effect_type == &"weapon_wheel":
		if not CombatKit.bot_fits(self, class_data.primary_effect_type, class_data.primary_range, dist, true):
			return
	elif class_data.primary_is_projectile:
		if dist > class_data.primary_range:
			return
	elif dist > class_data.primary_range + 1.0:
		return
	attack_timer = 0.0
	_bot_use_primary()

func _bot_use_primary() -> void:
	# Melee bots whiff sometimes too, more on easy.
	if not class_data.primary_is_projectile and randf() < clampf(_aim_error() / 25.0, 0.0, 0.4):
		return
	var dir := _jitter(aim_dir, _aim_error())
	CombatKit.cast(self, &"primary", dir, _bot_aim_point(), target)
	if animator != null:
		animator.play_once(_clip_for_effect(class_data.primary_effect_type, true))
	start_primary_cooldown()
	if class_data.primary_sound:
		AudioManager.play_sound_on_entity(class_data.primary_sound, self)

func _bot_fire_projectile() -> void:
	if not target:
		return
	var origin := global_position + Vector3.UP * 1.25
	var dir := _jitter(aim_dir, _aim_error())
	fire_primary_projectiles(origin + dir * 0.7, dir, 1.0)

func _bot_melee_attack() -> void:
	var flat := aim_dir
	flat.y = 0.0
	# Melee bots whiff sometimes too, more on easy.
	var whiff := clampf(_aim_error() / 25.0, 0.0, 0.4)
	if randf() < whiff:
		return
	melee_sweep(flat, class_data.primary_range, class_data.primary_damage * damage_boost_multiplier)

# ------------------------------------------------------------ abilities

## Picks a sensible ability for the situation, by what each ability DOES
## (so new fighters get decent bot play with no per-class code).
func _execute_ability() -> void:
	if target == null:
		return
	var dist: float = global_position.distance_to(target.global_position)
	if can_use_special() and _special_fits(dist):
		_bot_use_special()
		return
	if can_use_secondary() and _effect_fits(class_data.secondary_effect_type, class_data.secondary_range, dist):
		_bot_use_secondary()

func _try_self_heal() -> void:
	if can_use_secondary() and class_data.secondary_effect_type == &"heal_pulse":
		_bot_use_secondary()
	elif can_use_special() and class_data.special_effect_type in [&"heal_pulse", &"protective_shield"]:
		_bot_use_special()

func _special_fits(dist: float) -> bool:
	return _effect_fits(class_data.special_effect_type, class_data.special_range, dist)

func _effect_fits(effect: StringName, reach: float, dist: float) -> bool:
	return CombatKit.bot_fits(self, effect, reach, dist, _on_target())

## Where a bot aims world-space abilities.
func _bot_aim_point() -> Vector3:
	if target != null and is_instance_valid(target) and not target.is_dead:
		return target.global_position + Vector3.UP * 1.1
	return global_position + aim_dir * 12.0

func _bot_use_secondary() -> void:
	CombatKit.cast(self, &"secondary", aim_dir, _bot_aim_point(), target)
	if animator != null:
		animator.play_once(_clip_for_effect(class_data.secondary_effect_type, false))
	start_secondary_cooldown()
	if class_data.secondary_sound:
		AudioManager.play_sound_on_entity(class_data.secondary_sound, self)

func _bot_use_special() -> void:
	CombatKit.cast(self, &"special", aim_dir, _bot_aim_point(), target)
	if animator != null:
		animator.play_once(_clip_for_effect(class_data.special_effect_type, false))
	start_special_cooldown()
	if class_data.special_sound:
		AudioManager.play_sound_on_entity(class_data.special_sound, self)

func _bot_run_effect(effect: StringName, value: float, duration: float, reach: float) -> void:
	var to_target := Vector3.ZERO
	if target != null and is_instance_valid(target):
		to_target = target.global_position - global_position
		to_target.y = 0.0
	var hurt := current_hp < max_hp * 0.4
	match effect:
		&"dash":
			var dir := to_target.normalized()
			if hurt or class_data.primary_is_projectile:
				dir = -dir.rotated(Vector3.UP, randf_range(-0.8, 0.8))
			start_dash(dir, value if value > 0.0 else reach)
		&"dash_slash":
			start_dash(to_target.normalized(), minf(reach, to_target.length() + 1.0), 0.22,
					value * damage_boost_multiplier)
		&"teleport":
			_bot_teleport(reach)
		&"heal_pulse":
			do_heal_pulse(value)
			spawn_cast_ring(Color(0.3, 1.0, 0.4, 1.0), 3.0)
		&"bone_zone":
			if target != null:
				place_zone(target.global_position, value, duration, reach)
		&"damage_boost":
			apply_damage_boost(value, duration)
			spawn_cast_ring(Color(1.0, 0.3, 0.2, 1.0), 2.2)
		&"speed_boost":
			apply_speed_boost(value, duration)
			spawn_cast_ring(class_data.soul_color, 2.2)
		&"protective_shield":
			apply_shield(value, duration)
			spawn_cast_ring(Color(0.3, 0.8, 1.0, 1.0), 2.2)
		&"charged_beam":
			_bot_charged_beam(value, duration, reach)
		&"high_damage_shot":
			_bot_high_damage_shot(value, reach)
		&"projectile_burst":
			var origin := global_position + Vector3.UP * 1.25
			var dir := _jitter(aim_dir, _aim_error() * 0.5)
			fire_burst(origin + dir * 0.7, dir, class_data.burst_count, class_data.burst_fan_degrees,
					value, maxf(class_data.primary_projectile_speed, 30.0), reach)

func _bot_teleport(reach: float) -> void:
	if not target:
		return
	var space := get_world_3d().direct_space_state
	var best_pos := global_position
	var best_score := -INF
	var hurt := current_hp < max_hp * 0.4
	for i in 8:
		var angle := randf() * TAU
		var d := randf_range(reach * 0.5, reach)
		var test := global_position + Vector3(sin(angle), 0, cos(angle)) * d
		var q := PhysicsRayQueryParameters3D.create(test + Vector3.UP * 6.0, test + Vector3.DOWN * 8.0)
		q.collision_mask = LAYER_WORLD
		q.exclude = [get_rid()]
		var hit := space.intersect_ray(q)
		if hit.is_empty() or hit.collider is CharacterBody3D:
			continue
		var p: Vector3 = hit.position
		if absf(p.y - global_position.y) > 4.0:
			continue
		var td := p.distance_to(target.global_position)
		# Flank (stay mid-range) or, if hurt, get away.
		var score := td if hurt else -absf(td - preferred_range)
		if score > best_score:
			best_score = score
			best_pos = p + Vector3.UP * 0.05
	SoulFX.ring(self, global_position + Vector3.UP * 0.1, class_data.soul_color, 1.5)
	global_position = best_pos
	velocity = Vector3.ZERO

func _bot_charged_beam(dps: float, duration: float, reach: float) -> void:
	if not target:
		return
	var beam = preload("res://scenes/projectiles/charged_beam.tscn").instantiate()
	var tint = class_data.get("projectile_color")
	if tint is Color and tint.a > 0.0:
		beam.beam_color = tint
	_spawn_node_at(beam, global_position + Vector3.UP * 1.25)
	beam.look_at(beam.global_position + _jitter(aim_dir, _aim_error()))
	# Bots get a shorter beam than the player's swept one.
	beam.call_deferred("initialize", dps * damage_boost_multiplier, duration * 0.6, reach, self)

func _bot_high_damage_shot(damage: float, reach: float) -> void:
	if not target:
		return
	var scene = class_data.special_projectile_scene
	if not scene:
		scene = preload("res://scenes/projectiles/high_damage_projectile.tscn")
	var origin := global_position + Vector3.UP * 1.25
	var dir := _jitter(aim_dir, _aim_error())
	_launch_projectile(scene, origin + dir * 0.8, dir, 80.0, damage * damage_boost_multiplier, reach,
			class_data.get("projectile_color"), 1.6)

# ------------------------------------------------------------ movement

func _nearest_health():
	var best = null
	var best_d := 45.0
	var now := Time.get_ticks_msec()
	for item in get_tree().get_nodes_in_group(&"pickups"):
		if not item.available:
			continue
		if _ignored_items.has(item) and now < int(_ignored_items[item]):
			continue
		var d: float = global_position.distance_to(item.global_position)
		if d < best_d:
			best_d = d
			best = item
	return best

## Called by GameManager when this bot gets a kill: gloat, if the coast is clear.
func on_scored_kill() -> void:
	if randf() < 0.4 and not (target != null and target_visible and target.is_dead == false and target != last_damage_source):
		taunt()

## The closest powerup that is lying there right now, within a short run.
func _nearest_powerup():
	var best = null
	var best_d := 38.0
	for item in get_tree().get_nodes_in_group(&"powerups"):
		if not item.available:
			continue
		var d: float = global_position.distance_to(item.global_position)
		if d < best_d:
			best_d = d
			best = item
	return best

func _path_to(goal: Vector3) -> void:
	if navigation_agent == null:
		_move_wish = (goal - global_position) * Vector3(1, 0, 1)
		_move_wish = _move_wish.normalized() if _move_wish.length() > 0.1 else Vector3.ZERO
		return
	if navigation_agent.target_position.distance_to(goal) > 1.0:
		navigation_agent.target_position = goal
	if navigation_agent.is_navigation_finished():
		var d := (goal - global_position) * Vector3(1, 0, 1)
		_move_wish = d.normalized() if d.length() > 1.0 else Vector3.ZERO
		# Arrived as close as the navmesh allows, but the goal is still well
		# away (usually straight up): give it a few seconds, then let it go.
		if global_position.distance_to(goal) > 2.5:
			_unreachable_time += get_physics_process_delta_time()
			if _unreachable_time > 3.0:
				_unreachable_time = 0.0
				_give_up_goal()
		else:
			_unreachable_time = 0.0
		return
	_unreachable_time = 0.0
	var next := navigation_agent.get_next_path_position()
	var dir := next - global_position
	dir.y = 0.0
	_move_wish = dir.normalized() if dir.length() > 0.05 else Vector3.ZERO

func _handle_movement(delta: float) -> void:
	apply_horizontal(_move_wish, delta)
	var jump := _want_jump or (is_on_floor() and _should_jump())
	apply_vertical(jump, is_on_floor() and launch_timer <= 0.0, delta)

	# Stuck detection: wanting to move but not getting anywhere.
	if _move_wish.length() > 0.1 and dash_timer <= 0.0:
		if global_position.distance_to(last_position) < 0.04:
			stuck_timer += delta
			if stuck_timer > 0.5 and is_on_floor():
				_want_jump = true
			if stuck_timer > 1.2:
				stuck_timer = 0.0
				_unstick()
		else:
			stuck_timer = maxf(stuck_timer - delta, 0.0)
	last_position = global_position

## The current goal can't be reached on foot: forget the item or the enemy
## and go back to the objective.
func _give_up_goal() -> void:
	if current_state == AIState.SEEK_HEALTH and _health_goal != null:
		_ignored_items[_health_goal] = Time.get_ticks_msec() + 10000
		_health_goal = null
	elif current_state == AIState.CHASE:
		target = null
		target_visible = false
	current_state = AIState.WANDER
	_pick_wander_target()
	if navigation_agent:
		navigation_agent.target_position = wander_target

## Walk away from whatever we're wedged against for a moment, and drop the
## goal that led us here.
func _unstick() -> void:
	var away := Vector3.ZERO
	for i in get_slide_collision_count():
		var n := get_slide_collision(i).get_normal()
		n.y = 0.0
		away += n
	if away.length() < 0.1:
		away = -_move_wish
	if away.length() < 0.1:
		away = Vector3(randf_range(-1, 1), 0, randf_range(-1, 1))
	_escape_dir = away.normalized().rotated(Vector3.UP, randf_range(-0.9, 0.9))
	_escape_time = 0.7
	_strafe_dir = -_strafe_dir
	if current_state == AIState.SEEK_HEALTH and _health_goal != null:
		_ignored_items[_health_goal] = Time.get_ticks_msec() + 10000
		_health_goal = null
		current_state = AIState.WANDER
	_pick_wander_target()
	if navigation_agent:
		navigation_agent.target_position = wander_target

## Face where it's aiming in combat, otherwise where it's going.
func _update_facing(delta: float) -> void:
	var face := Vector3.ZERO
	if target != null and target_visible:
		face = aim_dir
	else:
		face = Vector3(velocity.x, 0, velocity.z)
		if face.length() > 0.5:
			aim_dir = aim_dir.slerp(face.normalized(), minf(delta * 6.0, 1.0)).normalized()
	face.y = 0.0
	if face.length() > 0.01:
		var want_yaw := atan2(-face.x, -face.z)
		rotation.y = lerp_angle(rotation.y, want_yaw, minf(delta * 10.0, 1.0))

## Hop genuinely low obstacles only (knee height, not walls).
func _should_jump() -> bool:
	if _move_wish.length() < 0.1:
		return false
	raycast_3d.global_position = global_position + Vector3.UP * 0.4
	raycast_3d.target_position = raycast_3d.to_local(raycast_3d.global_position + _move_wish * 1.0)
	raycast_3d.force_raycast_update()
	if not raycast_3d.is_colliding():
		return false
	# ...and only if there is room above it.
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 2.0,
			global_position + Vector3.UP * 2.0 + _move_wish * 1.4)
	q.collision_mask = LAYER_WORLD
	q.exclude = [get_rid()]
	return space.intersect_ray(q).is_empty()

func _blocked(dir: Vector3) -> bool:
	if dir.length() < 0.01 or not is_inside_tree():
		return false
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3.UP * 0.9
	var q := PhysicsRayQueryParameters3D.create(from, from + dir.normalized() * 1.4)
	q.collision_mask = LAYER_WORLD
	q.exclude = [get_rid()]
	return not space.intersect_ray(q).is_empty()

## True if walking along [param dir] would step off a big drop.
func _drops_off(dir: Vector3) -> bool:
	if dir.length() < 0.01 or not is_inside_tree() or not is_on_floor():
		return false
	var space := get_world_3d().direct_space_state
	var ahead := global_position + dir.normalized() * 1.5 + Vector3.UP * 0.5
	var q := PhysicsRayQueryParameters3D.create(ahead, ahead + Vector3.DOWN * 4.0)
	q.collision_mask = LAYER_WORLD
	q.exclude = [get_rid()]
	return space.intersect_ray(q).is_empty()

func _check_line_of_sight(target_pos: Vector3) -> bool:
	var space_state = get_world_3d().direct_space_state
	var query = PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 1.0, target_pos + Vector3.UP * 1.0)
	query.collision_mask = 1
	query.exclude = [self.get_rid()]
	return space_state.intersect_ray(query).is_empty()

## Roam: half the time toward another fighter's rough position (so bots find
## the fight on big maps), otherwise a random reachable point on the navmesh.
func _pick_wander_target() -> void:
	# Team modes: most roaming is toward the objective (the point to take, the
	# cart to push, or the cart's path to defend).
	# Powerups are worth a detour (Quake item control): the nearer and the
	# harder the bot, the more likely it goes.
	# Already on the objective (a point being taken, the cart): stay on it.
	var goal = GameManager.get_bot_objective(self)
	if GameManager.is_team_mode() and goal is Vector3 and goal != Vector3.ZERO \
			and global_position.distance_to(goal) < 5.0:
		wander_target = goal + Vector3(randf_range(-1.5, 1.5), 0, randf_range(-1.5, 1.5))
		return
	var power = _nearest_powerup()
	var power_odds: float = [0.25, 0.45, 0.7][clampi(GameManager.bot_difficulty, 0, 2)]
	# In team modes the objective comes first: only grab a powerup now and
	# then, and only one close by.
	if GameManager.is_team_mode():
		power_odds *= 0.35
		if power != null and global_position.distance_to(power.global_position) > 20.0:
			power = null
	if power != null and randf() < power_odds:
		wander_target = power.global_position
		return
	var objective = GameManager.get_bot_objective(self)
	if objective is Vector3 and objective != Vector3.ZERO and randf() < 0.8:
		wander_target = objective + Vector3(randf_range(-2.5, 2.5), 0, randf_range(-2.5, 2.5))
		return
	var others: Array = []
	for e in GameManager.all_entities:
		if e != self and is_instance_valid(e) and not e.is_dead:
			others.append(e)
	if not others.is_empty() and randf() < 0.55:
		var e = others.pick_random()
		wander_target = e.global_position + Vector3(randf_range(-8, 8), 0, randf_range(-8, 8))
		return
	if navigation_agent and is_inside_tree():
		var map := navigation_agent.get_navigation_map()
		if map.is_valid() and NavigationServer3D.map_get_iteration_id(map) > 0:
			wander_target = NavigationServer3D.map_get_random_point(map, navigation_agent.navigation_layers, false)
			return
	var b: AABB = GameManager.map_bounds
	wander_target = Vector3(randf_range(b.position.x, b.end.x) * 0.8, global_position.y,
			randf_range(b.position.z, b.end.z) * 0.8)

func lerp_angle(from: float, to: float, weight: float) -> float:
	return from + wrapf(to - from, -PI, PI) * weight

# ================================================================== online

var _replay_saved: Array = []

## Client: aim the replayed ability where the host's bot aimed it.
func _net_prepare_replay(dir: Vector3, _point: Vector3, target_e) -> void:
	_replay_saved = [aim_dir, target]
	aim_dir = dir
	target = target_e

func _net_end_replay() -> void:
	if _replay_saved.size() == 2:
		aim_dir = _replay_saved[0]
		target = _replay_saved[1]
	_replay_saved = []
