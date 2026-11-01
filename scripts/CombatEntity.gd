extends CharacterBody3D
class_name CombatEntity

## Physics layers. These must stay in sync with the [layer_names] block in
## project.godot:
##   layer 1 "world"          - static arena geometry + character bodies
##   layer 2 "entity_hitbox"  - the damageable hitbox Area3D on each combatant
##   layer 3 "projectile"     - in-flight projectiles
const LAYER_WORLD: int = 1 << 0
const LAYER_ENTITY_HITBOX: int = 1 << 1
const LAYER_PROJECTILE: int = 1 << 2

## Movement feel (Quake-ish): snappy on the ground, steerable but
## momentum-preserving in the air, so jump pads and dashes actually carry you.
const GROUND_ACCEL: float = 70.0
const AIR_ACCEL: float = 18.0
const TERMINAL_FALL: float = -55.0

## Seconds of spawn protection. Undertale's mercy invincibility: the body
## flickers, and it ends early the moment you attack.
const SPAWN_PROTECTION: float = 2.0
## Seconds of flicker-only invincibility after taking a hit (none: PvP).

## Class data
@export var class_data: Resource

## Shown on the scoreboard, kill feed and nameplates.
var display_name: String = ""

## Health
var current_hp: float = 100.0
var max_hp: float = 100.0
var is_dead: bool = false
var last_damage_source = null
var last_damage_time: float = 0.0

## Cooldowns
var primary_cooldown_timer: float = 0.0
var secondary_cooldown_timer: float = 0.0
var special_cooldown_timer: float = 0.0
var primary_ready: bool = true
var secondary_ready: bool = true
var special_ready: bool = true

## Status effects
var damage_boost_multiplier: float = 1.0
var damage_boost_timer: float = 0.0
var shield_amount: float = 0.0
var shield_max: float = 0.0
var is_shielded: bool = false
var speed_multiplier: float = 1.0
var speed_boost_timer: float = 0.0
## Spawn protection left, seconds.
var invuln_timer: float = 0.0

## Movement state shared by player and bot.
var launch_timer: float = 0.0        # > 0 right after a jump pad: no ground snap
var dash_timer: float = 0.0
var dash_velocity: Vector3 = Vector3.ZERO
var dash_damage: float = 0.0          # > 0 while a dash-slash is cutting

## Instance ids already hit by the current melee swing / dash.
var _melee_hits: Array = []
var _flicker_time: float = 0.0

## Components
@onready var collision_shape: CollisionShape3D = get_node("CollisionShape")
@onready var hitbox_area: Area3D = get_node("HitboxArea")
@onready var animation_player: AnimationPlayer = get_node("AnimationPlayer")
## Character animator. Present on both player and bot scenes; it picks the
## right back-end (rigid parts, rigged model, or a procedural stand-in) from the
## class's data, and is null-safe so an entity without a model still works.
@onready var animator: CharacterAnimator = get_node_or_null("ThirdPersonMesh")

## References
var is_local_player: bool = false
var camera_controller: Node3D = null

## Signals
signal health_changed(current_hp: float, max_hp: float)
signal died(killer)
signal cooldown_changed(ability: StringName, current: float, max: float)
signal status_effect_applied(effect_type: StringName, value: float, duration: float)
## Emitted on the attacker when one of its hits lands.
signal dealt_damage(target, amount: float)
signal damaged(source, amount: float)

func initialize(class_data, is_local: bool) -> void:
	self.class_data = class_data
	self.is_local_player = is_local
	if display_name.is_empty():
		display_name = String(class_data.class_display_name).to_upper()

	max_hp = class_data.max_hp
	current_hp = max_hp

	_setup_collision()
	_setup_hitbox()
	_setup_animator()
	invuln_timer = SPAWN_PROTECTION

	if is_local:
		_setup_local_player()

	if not GameManager.entity_spawned.is_connected(_on_entity_spawned):
		GameManager.entity_spawned.connect(_on_entity_spawned)

func _setup_collision() -> void:
	var capsule = CapsuleShape3D.new()
	capsule.radius = 0.5
	capsule.height = 1.8
	collision_shape.shape = capsule
	# The entity origin is at the character's feet: the model, camera pivot
	# and every aim offset in the code are built around that. A capsule is
	# centred on its origin, so lift it to keep its bottom on the feet.
	collision_shape.position = Vector3(0.0, capsule.height * 0.5, 0.0)
	floor_snap_length = 0.35
	floor_max_angle = deg_to_rad(46.0)

func _setup_hitbox() -> void:
	hitbox_area.monitorable = true
	# Melee is resolved with shape queries (melee_sweep), never by this area
	# monitoring, so it stays off. (It used to be switched on by respawn() and
	# never off again, which made every respawned fighter hurt whatever it
	# brushed against.)
	hitbox_area.monitoring = false
	hitbox_area.collision_layer = LAYER_ENTITY_HITBOX
	hitbox_area.collision_mask = 0
	hitbox_area.position = Vector3(0.0, 0.9, 0.0)
	var shape_node := hitbox_area.get_node_or_null(^"HitboxShape") as CollisionShape3D
	if shape_node != null:
		var capsule := CapsuleShape3D.new()
		capsule.radius = 0.6
		capsule.height = 1.9
		shape_node.shape = capsule

func _setup_local_player() -> void:
	pass

## Attaches the class's character model, rigid, rigged or procedural.
func _setup_animator() -> void:
	if animator == null:
		return
	animator.configure(class_data)

## Feeds locomotion state to the animator. Called every physics frame.
func _update_animator(_delta: float) -> void:
	if animator == null or not animator.enabled:
		return

	var planar := Vector3(velocity.x, 0.0, velocity.z)
	var speed := planar.length()
	animator.set_speed(speed)

	var lateral := 0.0
	if speed > 0.05:
		var right := global_basis.x
		right.y = 0.0
		if right.length() > 0.001:
			lateral = (planar / speed).dot(right.normalized())
	animator.set_strafe(lateral)
	animator.set_airborne(not is_on_floor())

## Maps an ability effect type to an animation clip.
func _clip_for_effect(effect_type: StringName, is_primary: bool) -> StringName:
	if is_primary:
		return &"attack_ranged" if class_data.primary_is_projectile else &"attack_melee"
	match effect_type:
		&"dash", &"teleport", &"dash_slash":
			return &"dash"
		&"bone_zone", &"high_damage_shot", &"projectile_burst":
			return &"attack_heavy"
		&"heal_pulse", &"charged_beam", &"damage_boost", &"protective_shield", &"speed_boost":
			return &"cast"
		_:
			return &"attack_ranged" if class_data.primary_is_projectile else &"attack_melee"

## Kept for scenes that still connect it; melee no longer uses area overlap.
func _on_hitbox_area_entered(_area: Area3D) -> void:
	pass

## Overridden by the player subclass to trigger hitmarker feedback.
func _on_melee_hit_confirm() -> void:
	pass

func _physics_process(delta: float) -> void:
	_update_cooldowns(delta)
	_update_status_effects(delta)
	if launch_timer > 0.0:
		launch_timer -= delta
	if dash_timer > 0.0:
		dash_timer -= delta
		if dash_damage > 0.0:
			melee_sweep(dash_velocity.normalized(), 1.8, dash_damage, true)
		if dash_timer <= 0.0:
			dash_damage = 0.0
			_melee_hits.clear()
	_update_flicker(delta)

# ------------------------------------------------------------- movement

## Horizontal velocity from a wish direction: snappy on the floor, steerable
## in the air without bleeding speed (so pads and dashes carry you), and fully
## overridden while a dash is running.
func apply_horizontal(wish_dir: Vector3, delta: float) -> void:
	if dash_timer > 0.0:
		velocity.x = dash_velocity.x
		velocity.z = dash_velocity.z
		return
	var speed: float = class_data.move_speed * speed_multiplier
	var h := Vector2(velocity.x, velocity.z)
	var want := Vector2(wish_dir.x, wish_dir.z) * speed
	if _grounded():
		h = h.move_toward(want, GROUND_ACCEL * delta)
	elif want.length() > 0.01:
		var cap := maxf(h.length(), speed)
		h += want.normalized() * AIR_ACCEL * delta
		h = h.limit_length(cap)
	velocity.x = h.x
	velocity.z = h.y

## Gravity and jumping. Returns true if a jump started this frame.
func apply_vertical(want_jump: bool, can_jump: bool, delta: float) -> bool:
	if dash_timer > 0.0 and not is_on_floor():
		# Dashes are flat: hang in the air for their duration.
		velocity.y = maxf(velocity.y, 0.0)
		return false
	if want_jump and can_jump:
		velocity.y = class_data.jump_velocity
		return true
	if _grounded():
		velocity.y = 0.0
	else:
		var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity") * class_data.gravity_scale
		velocity.y = maxf(velocity.y - gravity * delta, TERMINAL_FALL)
	return false

func _grounded() -> bool:
	return is_on_floor() and launch_timer <= 0.0

## Jump pads call this.
func launch(v: Vector3) -> void:
	velocity = v
	launch_timer = 0.25
	dash_timer = 0.0

## A burst of speed along [param dir] covering [param distance] metres.
func start_dash(dir: Vector3, distance: float, duration: float = 0.22, damage: float = 0.0) -> void:
	dir.y = 0.0
	if dir.length() < 0.01:
		dir = -global_basis.z
	dir = dir.normalized()
	duration = maxf(duration, 0.08)
	dash_velocity = dir * (distance / duration)
	dash_timer = duration
	dash_damage = damage
	_melee_hits.clear()

# ------------------------------------------------------------- combat

## Melee: hits every opponent inside a short cone in front of the attacker
## (a sphere a little way ahead, filtered by facing and line of sight). Far more
## forgiving than the old single ray, and it can't hit through walls.
## Returns the number of targets hit.
func melee_sweep(dir: Vector3, reach: float, damage: float, once_per_target: bool = false) -> int:
	if not is_inside_tree():
		return 0
	dir.y = 0.0
	if dir.length() < 0.01:
		dir = -global_basis.z
	dir = dir.normalized()
	var chest := global_position + Vector3.UP * 1.0
	var space := get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = maxf(reach * 0.6, 1.1)
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, chest + dir * reach * 0.55)
	query.collision_mask = LAYER_ENTITY_HITBOX
	query.collide_with_areas = true
	query.collide_with_bodies = false
	var hits := 0
	for r in space.intersect_shape(query, 16):
		var area = r.collider
		if area == hitbox_area:
			continue
		var target = area.get_parent() if area != null else null
		if target == null or target == self or target.get("is_dead") == null or target.is_dead:
			continue
		var to: Vector3 = target.global_position - global_position
		to.y = 0.0
		if to.length() > 0.5 and to.normalized().dot(dir) < 0.2:
			continue
		if to.length() > reach + 1.2:
			continue
		if once_per_target:
			if _melee_hits.has(target.get_instance_id()):
				continue
			_melee_hits.append(target.get_instance_id())
		# no hitting through walls
		var ray := PhysicsRayQueryParameters3D.create(chest, target.global_position + Vector3.UP * 1.0)
		ray.collision_mask = LAYER_WORLD
		ray.exclude = [get_rid(), target.get_rid()]
		if not space.intersect_ray(ray).is_empty():
			continue
		target.take_damage(damage, self)
		hits += 1
	if hits > 0 and is_local_player:
		_on_melee_hit_confirm()
	return hits

func _update_cooldowns(delta: float) -> void:
	if not primary_ready:
		primary_cooldown_timer -= delta
		if primary_cooldown_timer <= 0.0:
			primary_ready = true
			primary_cooldown_timer = 0.0
			emit_signal("cooldown_changed", "primary", 0.0, class_data.primary_cooldown)
		else:
			emit_signal("cooldown_changed", "primary", primary_cooldown_timer, class_data.primary_cooldown)

	if not secondary_ready:
		secondary_cooldown_timer -= delta
		if secondary_cooldown_timer <= 0.0:
			secondary_ready = true
			secondary_cooldown_timer = 0.0
			emit_signal("cooldown_changed", "secondary", 0.0, class_data.secondary_cooldown)
		else:
			emit_signal("cooldown_changed", "secondary", secondary_cooldown_timer, class_data.secondary_cooldown)

	if not special_ready:
		special_cooldown_timer -= delta
		if special_cooldown_timer <= 0.0:
			special_ready = true
			special_cooldown_timer = 0.0
			emit_signal("cooldown_changed", "special", 0.0, class_data.special_cooldown)
		else:
			emit_signal("cooldown_changed", "special", special_cooldown_timer, class_data.special_cooldown)

func _update_status_effects(delta: float) -> void:
	if damage_boost_timer > 0.0:
		damage_boost_timer -= delta
		if damage_boost_timer <= 0.0:
			damage_boost_multiplier = 1.0
			damage_boost_timer = 0.0
	if speed_boost_timer > 0.0:
		speed_boost_timer -= delta
		if speed_boost_timer <= 0.0:
			speed_multiplier = 1.0
			speed_boost_timer = 0.0
	if invuln_timer > 0.0:
		invuln_timer -= delta

## Undertale's mercy-invincibility flicker while spawn protection lasts.
func _update_flicker(delta: float) -> void:
	if animator == null:
		return
	if invuln_timer > 0.0 and not is_dead:
		_flicker_time += delta
		animator.visible = animator.enabled and int(_flicker_time / 0.08) % 2 == 0
	elif not animator.visible and animator.enabled:
		animator.visible = true
		_flicker_time = 0.0

## Attacking drops spawn protection, so it can't be abused to fight for free.
func end_spawn_protection() -> void:
	invuln_timer = 0.0

func is_invulnerable() -> bool:
	return invuln_timer > 0.0

func take_damage(amount: float, source, is_critical: bool = false) -> void:
	if is_dead:
		return

	# A projectile, beam or zone can outlive the entity that spawned it. A
	# freed source is treated as unknown.
	var src = source if is_instance_valid(source) else null
	if src != null and src != self and invuln_timer > 0.0:
		return
	# The attacker's damage boost is already folded into [param amount] by
	# whatever fired the hit; multiplying again here double-applied it.
	var final_damage: float = amount
	# Bots hit the human player for less on the lower difficulties.
	if is_local_player and src != null and src != self and not bool(src.get("is_local_player")):
		final_damage *= GameManager.get_bot_damage_scale()

	# Apply shield first
	if shield_amount > 0.0:
		var shield_damage = min(final_damage, shield_amount)
		shield_amount -= shield_damage
		final_damage -= shield_damage
		if shield_amount <= 0.0:
			shield_amount = 0.0
			is_shielded = false
			_on_shield_broken()

	if final_damage > 0.0:
		current_hp -= final_damage
		current_hp = max(0.0, current_hp)
		last_damage_source = src
		last_damage_time = Time.get_ticks_msec() / 1000.0

		emit_signal("health_changed", current_hp, max_hp)
		emit_signal("damaged", src, final_damage)
		if src != null and src != self:
			src.emit_signal("dealt_damage", self, final_damage)
			if src.get("is_local_player") == true:
				UIManager.show_damage_number(global_position + Vector3.UP * 2.1, final_damage)

		if animator != null and not is_dead:
			animator.play_once(&"hurt")

		if is_local_player:
			UIManager.show_damage_indicator((global_position - src.global_position).normalized() if src else Vector3.DOWN)
			UIManager.on_local_player_hurt(final_damage, max_hp)

		if current_hp <= 0.0:
			die(src)

func heal(amount: float, source = null) -> void:
	if is_dead or current_hp >= max_hp:
		return

	var before := current_hp
	current_hp = min(max_hp, current_hp + amount)
	emit_signal("health_changed", current_hp, max_hp)

	if is_local_player:
		UIManager.show_heal_effect(current_hp - before)

func apply_damage_boost(multiplier: float, duration: float) -> void:
	damage_boost_multiplier = multiplier
	damage_boost_timer = duration
	emit_signal("status_effect_applied", "damage_boost", multiplier, duration)

func apply_speed_boost(multiplier: float, duration: float) -> void:
	speed_multiplier = multiplier
	speed_boost_timer = duration
	emit_signal("status_effect_applied", "speed_boost", multiplier, duration)

func apply_shield(amount: float, duration: float = 0.0) -> void:
	shield_amount = amount
	shield_max = amount
	is_shielded = true
	emit_signal("status_effect_applied", "shield", amount, duration)

	if duration > 0.0:
		var timer = Timer.new()
		timer.wait_time = duration
		timer.one_shot = true
		timer.timeout.connect(_on_shield_expired.bind())
		timer.timeout.connect(timer.queue_free)
		add_child(timer)
		timer.start()

func _on_shield_broken() -> void:
	pass

func _on_shield_expired() -> void:
	shield_amount = 0.0
	shield_max = 0.0
	is_shielded = false
	emit_signal("status_effect_applied", "shield", 0.0, 0.0)

func die(killer = null) -> void:
	if is_dead:
		return
	if not is_instance_valid(killer):
		killer = null

	is_dead = true
	velocity = Vector3.ZERO
	dash_timer = 0.0
	dash_damage = 0.0

	if class_data.death_sound:
		AudioManager.play_sound_on_entity(class_data.death_sound, self)

	collision_shape.set_deferred(&"disabled", true)
	hitbox_area.set_deferred(&"monitorable", false)
	set_collision_layer_value(1, false)
	set_collision_mask_value(1, false)

	if animator != null:
		animator.set_dead(true)
		animator.visible = true

	# The SOUL shatters.
	if is_inside_tree():
		SoulFX.shatter(self, global_position + Vector3.UP * 1.1, class_data.soul_color)

	emit_signal("died", killer)
	GameManager.on_entity_death(self, killer)

## Safety net: anything that ends up outside the map (fell off, launched over
## a wall) is dropped back on a spawn point. Returns true when it intervened.
func recover_if_out_of_bounds() -> bool:
	var b: AABB = GameManager.map_bounds
	var p := global_position
	if p.y < b.position.y or p.y > b.end.y or p.x < b.position.x or p.x > b.end.x \
			or p.z < b.position.z or p.z > b.end.z:
		var sp = GameManager.pick_spawn_point(self)
		if sp != null:
			global_position = sp.global_position
			velocity = Vector3.ZERO
			return true
	return false

func respawn() -> void:
	is_dead = false
	current_hp = max_hp
	damage_boost_multiplier = 1.0
	damage_boost_timer = 0.0
	speed_multiplier = 1.0
	speed_boost_timer = 0.0
	shield_amount = 0.0
	shield_max = 0.0
	is_shielded = false
	dash_timer = 0.0
	dash_damage = 0.0
	launch_timer = 0.0
	invuln_timer = SPAWN_PROTECTION

	primary_cooldown_timer = 0.0
	secondary_cooldown_timer = 0.0
	special_cooldown_timer = 0.0
	primary_ready = true
	secondary_ready = true
	special_ready = true

	collision_shape.disabled = false
	hitbox_area.set_deferred(&"monitorable", true)
	set_collision_layer_value(1, true)
	set_collision_mask_value(1, true)

	if animator != null:
		animator.set_dead(false)

	emit_signal("health_changed", current_hp, max_hp)
	emit_signal("cooldown_changed", "primary", 0.0, class_data.primary_cooldown)
	emit_signal("cooldown_changed", "secondary", 0.0, class_data.secondary_cooldown)
	emit_signal("cooldown_changed", "special", 0.0, class_data.special_cooldown)

func start_primary_cooldown() -> void:
	primary_ready = false
	primary_cooldown_timer = class_data.primary_cooldown
	end_spawn_protection()
	emit_signal("cooldown_changed", "primary", primary_cooldown_timer, class_data.primary_cooldown)

func start_secondary_cooldown() -> void:
	secondary_ready = false
	secondary_cooldown_timer = class_data.secondary_cooldown
	emit_signal("cooldown_changed", "secondary", secondary_cooldown_timer, class_data.secondary_cooldown)

func start_special_cooldown() -> void:
	special_ready = false
	special_cooldown_timer = class_data.special_cooldown
	end_spawn_protection()
	emit_signal("cooldown_changed", "special", special_cooldown_timer, class_data.special_cooldown)

func can_use_primary() -> bool:
	return primary_ready and not is_dead

func can_use_secondary() -> bool:
	return secondary_ready and not is_dead

func can_use_special() -> bool:
	return special_ready and not is_dead

## Kept for compatibility: melee is a shape sweep now, these only reset the
## per-swing hit list.
func _enable_hitbox() -> void:
	_melee_hits.clear()

func _disable_hitbox() -> void:
	_melee_hits.clear()

## Adds `node` to the current scene and places it at `position`.
## The node MUST be inside the tree before setting global_position.
func _spawn_node_at(node: Node, position: Vector3) -> void:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return
	node.add_to_group(&"transient_fx")
	tree.current_scene.add_child(node)
	node.global_position = position

func _on_entity_spawned(entity: CharacterBody3D) -> void:
	pass

# ------------------------------------------------- shared ability bodies
# Player and bot both route their abilities through these, differing only in
# where they aim (the camera for the player, the target for a bot).

## Fires the primary projectile(s) along [param direction].
func fire_primary_projectiles(origin: Vector3, direction: Vector3, spread_scale: float = 1.0) -> void:
	var count: int = maxi(int(class_data.get("primary_pellets")), 1)
	var fan: float = class_data.primary_spread_degrees * spread_scale
	var scene: PackedScene = class_data.primary_projectile_scene
	if scene == null:
		scene = preload("res://scenes/projectiles/basic_projectile.tscn")
	for i in count:
		var dir := direction
		if count > 1:
			# an even horizontal fan, plus a touch of random wobble
			var t := (float(i) / float(count - 1)) - 0.5
			dir = dir.rotated(Vector3.UP, deg_to_rad(fan) * t * 2.0)
		elif fan > 0.0:
			var r := deg_to_rad(fan)
			dir = dir.rotated(Vector3.UP, randf_range(-r, r))
			var side := dir.cross(Vector3.UP).normalized()
			if side.length() > 0.1:
				dir = dir.rotated(side, randf_range(-r, r))
		_launch_projectile(scene, origin, dir, class_data.primary_projectile_speed,
				class_data.primary_damage * damage_boost_multiplier, class_data.primary_range,
				class_data.get("projectile_color"), float(class_data.get("projectile_scale")))

## The burst special/secondary: [param count] shots fanned over [param fan] degrees.
func fire_burst(origin: Vector3, direction: Vector3, count: int, fan: float, damage: float,
		speed: float, reach: float) -> void:
	var scene: PackedScene = class_data.primary_projectile_scene
	if scene == null:
		scene = preload("res://scenes/projectiles/basic_projectile.tscn")
	count = maxi(count, 1)
	for i in count:
		var t := 0.0 if count == 1 else (float(i) / float(count - 1)) - 0.5
		var dir := direction.rotated(Vector3.UP, deg_to_rad(fan) * t)
		_launch_projectile(scene, origin, dir, speed, damage * damage_boost_multiplier, reach,
				class_data.get("projectile_color"), float(class_data.get("projectile_scale")) * 1.3)

func _launch_projectile(scene: PackedScene, origin: Vector3, dir: Vector3, speed: float,
		damage: float, reach: float, tint = null, scale_mult: float = 1.0) -> Node:
	var projectile = scene.instantiate()
	_spawn_node_at(projectile, origin)
	if tint is Color and tint.a > 0.0 and projectile.has_method(&"set_tint"):
		projectile.set_tint(tint)
	if scale_mult > 0.0 and not is_equal_approx(scale_mult, 1.0):
		projectile.scale = Vector3.ONE * scale_mult
	projectile.call_deferred("initialize", dir, speed, damage, self, reach)
	return projectile

## Zone ability (Papyrus's bone zone, Toriel's fire ring, Flowey's vines...).
func place_zone(at: Vector3, dps: float, duration: float, radius: float) -> void:
	var zone = preload("res://scenes/effects/bone_zone.tscn").instantiate()
	var tint = class_data.get("zone_color")
	if tint is Color and tint.a > 0.0:
		zone.zone_color = tint
	_spawn_node_at(zone, at)
	zone.call_deferred("initialize", dps * damage_boost_multiplier, duration, radius, self)

## Self + nearby heal (Frisk / Toriel). Heals the caster only in FFA.
func do_heal_pulse(amount: float) -> void:
	heal(amount, self)

func spawn_cast_ring(color: Color, radius: float = 2.0) -> void:
	SoulFX.ring(self, global_position + Vector3.UP * 0.1, color, radius)
