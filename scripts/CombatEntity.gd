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

## Ring colours (cyan ally, orange-red enemy, gold for what matters) live here
## so the world and the HUD speak the same language.
const UTStyle := preload("res://scripts/ui/ut_style.gd")

## Movement feel (Quake-ish): snappy on the ground, steerable but
## momentum-preserving in the air, so jump pads and dashes actually carry you.
const GROUND_ACCEL: float = 70.0
const AIR_ACCEL: float = 18.0
## Quake air-strafing. In the air, a wish direction only adds speed while your
## velocity along it is under AIR_STRAFE_WISH, so holding a strafe key and
## turning into it keeps gaining speed; landing without jumping bleeds it off.
const AIR_STRAFE_WISH: float = 1.0
const AIR_STRAFE_ACCEL: float = 12.0
## Hard ceiling on bunnyhop speed, as a multiple of the fighter's run speed.
const BHOP_SPEED_CAP: float = 1.9
## Ground friction while faster than run speed (a slide rather than a wall).
const OVERSPEED_FRICTION: float = 16.0
## Speed kept when a dash ends, as a multiple of run speed.
const DASH_EXIT_SPEED: float = 1.45
## Knockback: metres per second per point of damage, and its ceiling.
const KNOCKBACK_PER_DAMAGE: float = 0.14
const KNOCKBACK_MAX: float = 9.0
const TERMINAL_FALL: float = -55.0

## Seconds of spawn protection. Undertale's mercy invincibility: the body
## flickers, and it ends early the moment you attack.
const SPAWN_PROTECTION: float = 2.0
## Seconds of flicker-only invincibility after taking a hit (none: PvP).

## Class data
@export var class_data: Resource

## Shown on the scoreboard, kill feed and nameplates.
var display_name: String = ""

## Team: -1 in free-for-all, 0 = BLUE, 1 = RED. Assigned by GameManager.
var team: int = -1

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

## DETERMINATION: a shared ability resource, built by dealing and taking
## damage (and slowly over time). Primaries are free; secondary and special
## abilities spend it, so fights alternate between pressure and commitment
## instead of both players spamming everything on cooldown.
const SOUL_MAX: float = 100.0
const SOUL_COST_SECONDARY: float = 25.0
const SOUL_COST_SPECIAL: float = 75.0
const SOUL_GAIN_PER_DAMAGE_DEALT: float = 0.55
const SOUL_GAIN_PER_DAMAGE_TAKEN: float = 0.40
const SOUL_REGEN_PER_SECOND: float = 2.0
var soul_charge: float = SOUL_MAX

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

## Kit state and mechanics. See scripts/CombatKit.gd for what drives these.
var kit_state: Dictionary = {}
## Current transformation: undying, spin, healspin, neo, omega, lv20.
var form: StringName = &""
var form_timer: float = 0.0
## Chara's snowball counter and Flowey's SOUL count.
var snowball_lv: int = 0
var souls: int = 0
## Mettaton's views and the number of 500-view rating buffs.
var views: float = 0.0
var views_buff: int = 0
## Damage taken while Omega Flowey (the form breaks after enough).
var omega_damage: float = 0.0
## Chara's SAVE point.
var save_position: Vector3 = Vector3.ZERO
var has_save: bool = false
## Toriel's fire and Sans's karma: damage over time.
var burn_timer: float = 0.0
var burn_dps: float = 0.0
var burn_source = null
var karma_timer: float = 0.0
var karma_dps: float = 0.0
var karma_source = null
## Flowey's vines / Papyrus's blue SOUL.
var root_timer: float = 0.0
var blue_timer: float = 0.0
## Asgore's Break.
var break_timer: float = 0.0
var broken_slot: StringName = &""
## The local player's active skill check (Chara's 9999, Undyne's flurry).
var skill_check: Dictionary = {}
## One entry per hit of the latest skill check, true where it was blocked.
## Undyne's flurry reads it to decide which spears land.
var skill_log: Array = []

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

## Online play (see scripts/net/Net.gd). On the host, net_peer is the peer id
## of the remote human who controls this fighter (0 for the host's own fighter
## and for bots). On a client every fighter is a puppet: it copies the host's
## snapshots and simulates nothing; net_peer says whose it is.
var net_puppet: bool = false
var net_peer: int = 0
var _net_buf: Array = []          # [host time, pos, vel, body yaw, mesh yaw, pitch, flags]
var _net_flags: int = 0
var _net_on_floor: bool = true

## A human is behind this fighter: you, or a friend online.
func is_human() -> bool:
	return is_local_player or net_peer != 0

## Kit lines ("* You SAVED here.") go to whoever plays this fighter.
func tell(text: String) -> void:
	if Net.replaying:
		return
	if is_local_player:
		UIManager.show_item_message(text)
	elif net_peer != 0 and Net.is_host():
		Net.tell(self, text)

## Signals
signal health_changed(current_hp: float, max_hp: float)
signal soul_changed(current: float, max: float)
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
	soul_charge = SOUL_MAX

	_setup_collision()
	_setup_hitbox()
	_setup_animator()
	invuln_timer = SPAWN_PROTECTION
	CombatKit.init_state(self)
	emit_signal("soul_changed", soul_charge, SOUL_MAX)
	_setup_team_ring()

	if is_local:
		_setup_local_player()

	if not GameManager.entity_spawned.is_connected(_on_entity_spawned):
		GameManager.entity_spawned.connect(_on_entity_spawned)

## Chart height of the body currently worn, in metres (the same number the
## select stage scales to). Collision, the damageable hitbox and the local
## camera are all built from it, so a 3 m fighter collides, is hit and is filmed
## as a 3 m fighter. A transformation reports its own height (NEO, OMEGA,
## UNDYING) because the animator wears that body instead.
func body_height() -> float:
	var h := 1.8
	if class_data != null:
		h = float(class_data.get("rigged_height"))
		if form != &"":
			var heights = class_data.get("form_heights")
			if heights is Dictionary and heights.has(form):
				h = float(heights[form])
	return clampf(h, 0.6, 6.5)

## Rebuilds collision, the damageable hitbox and the local camera around the
## current body height. CombatKit calls this whenever a transformation starts
## or ends, since the drawn body (and therefore the fighter's size) changed.
func refresh_body_size() -> void:
	if collision_shape == null or hitbox_area == null:
		return
	_setup_collision()
	_setup_hitbox()
	if is_local_player and has_method(&"apply_body_camera"):
		call(&"apply_body_camera")

func _setup_collision() -> void:
	var body := body_height()
	var capsule = CapsuleShape3D.new()
	# A body is about 0.55 m wide at 1.8 m tall; the capsule keeps that ratio
	# (and its own rules: height must be at least twice the radius).
	capsule.radius = clampf(0.5 * body / 1.8, 0.28, 0.85)
	capsule.height = maxf(body, capsule.radius * 2.0 + 0.02)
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
	var body := body_height()
	# The damageable capsule spans the whole body, origin at the feet, so a
	# tall fighter can be hit in the chest and a short one is not hit over its
	# head. Slightly wider than the collision capsule: this one is meant to be
	# forgiving.
	var capsule := CapsuleShape3D.new()
	capsule.radius = clampf(0.62 * body / 1.8, 0.45, 1.0)
	capsule.height = maxf(body, capsule.radius * 2.0 + 0.02)
	hitbox_area.position = Vector3(0.0, capsule.height * 0.5, 0.0)
	var shape_node := hitbox_area.get_node_or_null(^"HitboxShape") as CollisionShape3D
	if shape_node != null:
		shape_node.shape = capsule

func _setup_local_player() -> void:
	pass

## A flat ring under every fighter, coloured by what they are to the human:
## white for you, cyan for a teammate, orange-red for an enemy. Friend and foe
## stay readable at a glance in every mode, deathmatch included (there are no
## teams there, so everyone but you is simply an enemy).
var _team_ring: MeshInstance3D = null
var _team_ring_mat: StandardMaterial3D = null

func _setup_team_ring() -> void:
	if _team_ring != null and is_instance_valid(_team_ring):
		return
	var torus := TorusMesh.new()
	torus.inner_radius = 0.5
	torus.outer_radius = 0.62
	torus.rings = 32
	torus.ring_segments = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_team_ring_mat = mat
	_team_ring = MeshInstance3D.new()
	_team_ring.name = "TeamRing"
	_team_ring.mesh = torus
	_team_ring.material_override = mat
	_team_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_team_ring.position.y = 0.04
	add_child(_team_ring)
	refresh_ring_color()

## True when the human would shoot at this fighter. Free-for-all entities have
## team -1, so everyone but you counts.
func is_hostile() -> bool:
	var human = GameManager.local_player
	if human == null or not is_instance_valid(human) or human == self:
		return false
	if team < 0:
		return true
	return int(human.get("team")) != team

## Colours the ring from the local player's point of view. The human (and so
## their team) may not exist yet when a fighter spawns, so this runs both on
## setup and again whenever an entity appears.
func refresh_ring_color() -> void:
	if _team_ring_mat == null or not is_instance_valid(_team_ring_mat):
		return
	var color := UTStyle.ALLY
	if is_local_player:
		color = Color(1.0, 1.0, 1.0)
	elif is_hostile():
		color = UTStyle.ENEMY
	var alpha := 0.70 if color == UTStyle.ENEMY else 0.55
	_team_ring_mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	_team_ring_mat.emission_enabled = true
	_team_ring_mat.emission = color
	# A stranger's ring glows harder, so an enemy reads at range.
	_team_ring_mat.emission_energy_multiplier = 1.6 if color == UTStyle.ENEMY else 0.8

## Attaches the class's character model, rigid, rigged or procedural.
func _setup_animator() -> void:
	if animator == null:
		return
	animator.configure(class_data)
	refresh_held_items()

## ------------------------------------------------------------ held items
# A weapon or charm in the fighter's hands. Real models where the class ships
# one (Chara's knife, Papyrus's bone, Undyne's spear, Frisk's Real Knife), and
# procedural stand-ins for everything in Frisk's wheel.

var _held: Dictionary = {}          # "R"/"L" -> HeldItem
var _held_form: StringName = &"__unset"
var _held_weapon: int = -1
var _held_armor: int = -1

## Equips both hands for the current class, form and wheel picks.
func refresh_held_items() -> void:
	if animator == null or class_data == null or not is_inside_tree():
		return
	_equip_hand("R", _held_spec_main())
	_equip_hand("L", _held_spec_off())

## Re-equips only when the form or a wheel pick actually changed.
func _sync_held_items() -> void:
	if animator == null or class_data == null:
		return
	var w := int(kit_state.get("weapon_index", 0))
	var a := int(kit_state.get("armor_index", 0))
	if form == _held_form and w == _held_weapon and a == _held_armor:
		return
	_held_form = form
	_held_weapon = w
	_held_armor = a
	refresh_held_items()

func _equip_hand(side: String, spec: Dictionary) -> void:
	# Untyped: a hand slot from a previous body may already be freed, and
	# assigning a freed instance to a typed variable is an error in GDScript.
	var item = _held.get(side)
	if item == null or not is_instance_valid(item):
		item = HeldItem.new()
		item.name = "Held_" + side
		animator.hand_slot(side).add_child(item)
		item.anchor = self
		item.side = side
		_held[side] = item
	item.equip(spec.get("model"), spec.get("style", &""), float(spec.get("length", 0.0)))

func _held_spec_main() -> Dictionary:
	var kit := StringName(class_data.get("kit"))
	if kit == &"frisk":
		if form == &"lv20":
			return {"model": class_data.melee_model, "length": class_data.melee_model_length}
		var weapons: Array = kit_state.get("weapons", [])
		var i := clampi(int(kit_state.get("weapon_index", 0)), 0, maxi(weapons.size() - 1, 0))
		if i < weapons.size():
			return {"style": StringName(weapons[i].get("style", ""))}
		return {}
	if class_data.melee_model != null:
		return {"model": class_data.melee_model, "length": class_data.melee_model_length}
	return {"style": class_data.melee_style}

func _held_spec_off() -> Dictionary:
	# Asriel's Chaos Saber is a pair: a sword in each hand.
	if StringName(class_data.get("kit")) == &"asriel" and class_data.melee_model != null:
		return {"model": class_data.melee_model, "length": class_data.melee_model_length}
	if StringName(class_data.get("kit")) != &"frisk" or form == &"lv20":
		return {}
	var armors: Array = kit_state.get("armors", [])
	var i := clampi(int(kit_state.get("armor_index", 0)), 0, maxi(armors.size() - 1, 0))
	if i >= armors.size():
		return {}
	var key := String(armors[i]).to_lower().replace(" ", "_")
	return {"style": StringName("armor_" + key)}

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
	animator.set_airborne(not (_net_on_floor if net_puppet else is_on_floor()))

## Maps an ability effect type to an animation clip.
func _clip_for_effect(effect_type: StringName, is_primary: bool) -> StringName:
	if is_primary:
		if class_data.primary_is_projectile:
			return &"attack_ranged"
		# Melee primaries alternate two swings when the body has both.
		_swing_alt = not _swing_alt
		if _swing_alt and animator != null and animator.has_method(&"has_clip") \
				and animator.has_clip(&"attack_melee_2"):
			return &"attack_melee_2"
		return &"attack_melee"
	match effect_type:
		&"dash", &"teleport", &"dash_slash", &"chainsaw_dash":
			return &"dash"
		&"bone_zone", &"high_damage_shot", &"projectile_burst", &"spike_floor", &"fire_wall", &"fire_tunnel", &"trident_spin", &"falling_stars":
			return &"attack_heavy"
		&"bone_melee", &"knife", &"trident", &"sword_swipe", &"spear_spikes", &"weapon_wheel":
			return &"attack_melee"
		# A piercing bone is still a shot: Papyrus's two attacks read as two
		# different clips now that he has a body.
		&"bone_shot", &"spear", &"vine", &"fireball", &"neo_blaster", &"bone_shot_pierce":
			return &"attack_ranged"
		&"heal_pulse", &"charged_beam", &"damage_boost", &"protective_shield", &"speed_boost", &"blue_soul", &"judgement", &"save_load", &"armor_wheel", &"lv20", &"break", &"healing_spin", &"neo", &"omega", &"blaster_fixed", &"gaster_blaster", &"spear_flurry":
			return &"cast"
		_:
			return &"attack_ranged" if class_data.primary_is_projectile else &"attack_melee"

## Set by the local player's camera when it is too close to show the body.
var camera_hides_body: bool = false
var _swing_alt: bool = true
var _taunt_cooldown: float = 0.0

## A victory flex. Purely for show: it does not stop you moving or attacking,
## and the next attack animation simply replaces it.
func taunt() -> void:
	if is_dead or animator == null or class_data == null:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now < _taunt_cooldown:
		return
	_taunt_cooldown = now + 2.0
	var clip := &"taunt"
	if not (animator.has_method(&"has_clip") and animator.has_clip(clip)):
		clip = &"cast"
	animator.play_once(clip, true)
	if is_inside_tree():
		SoulFX.ring(self, global_position + Vector3.UP * 0.1, class_data.soul_color, 1.8)
	Net.on_taunt(self)

## Kept for scenes that still connect it; melee no longer uses area overlap.
func _on_hitbox_area_entered(_area: Area3D) -> void:
	pass

## Overridden by the player subclass to trigger hitmarker feedback.
func _on_melee_hit_confirm() -> void:
	pass

func _physics_process(delta: float) -> void:
	if net_puppet:
		_net_puppet_tick(delta)
		return
	_update_cooldowns(delta)
	_update_soul(delta)
	_update_footsteps(delta)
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
			_trim_dash_exit()
	_update_skill_check(delta)
	CombatKit.tick(self, delta)
	_sync_held_items()
	_update_flicker(delta)

# ------------------------------------------------------------- movement

## Horizontal velocity from a wish direction. On the floor it is quick to
## start and stop. In the air it is Quake: you keep your momentum, steer freely
## below run speed, and gain speed by strafing while turning (see
## AIR_STRAFE_WISH). [param hopping] is true when a jump is already queued, so
## the landing frame skips ground friction and a bunnyhop keeps its speed.
func apply_horizontal(wish_dir: Vector3, delta: float, hopping: bool = false) -> void:
	if dash_timer > 0.0:
		velocity.x = dash_velocity.x
		velocity.z = dash_velocity.z
		return
	if root_timer > 0.0:
		velocity.x = 0.0
		velocity.z = 0.0
		return
	var speed: float = run_speed()
	var h := Vector2(velocity.x, velocity.z)
	var want := Vector2(wish_dir.x, wish_dir.z) * speed
	if _grounded() and not hopping:
		var accel := GROUND_ACCEL
		if h.length() > speed + 0.5 and want.length() > 0.01 and h.dot(want) > 0.0:
			accel = OVERSPEED_FRICTION
		h = h.move_toward(want, accel * delta)
	elif want.length() > 0.01:
		var wd := want.normalized()
		# Below run speed: plain steering, so a standing jump still goes places.
		if h.length() < speed:
			h += wd * AIR_ACCEL * delta
			h = h.limit_length(speed)
		# Quake term: only the part of the wish not already in the velocity.
		var add := AIR_STRAFE_WISH - h.dot(wd)
		if add > 0.0:
			h += wd * minf(AIR_STRAFE_ACCEL * speed * delta, add)
		h = h.limit_length(maxf(speed * BHOP_SPEED_CAP, speed + 1.0))
	velocity.x = h.x
	velocity.z = h.y

## The fighter's current run speed, with boosts and kit effects applied.
func run_speed() -> float:
	if class_data == null:
		return 8.0
	return class_data.move_speed * speed_multiplier * move_scale()

func horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()

## A dash covers its distance at several times run speed; without this the
## leftover velocity would carry the fighter across the map once it ended.
func _trim_dash_exit() -> void:
	var h := Vector2(velocity.x, velocity.z)
	h = h.limit_length(run_speed() * DASH_EXIT_SPEED)
	velocity.x = h.x
	velocity.z = h.y

## Shoves the fighter away from a hit. Pops them slightly off the floor so the
## push is not eaten by ground friction on the same frame.
func apply_knockback(from: Vector3, damage: float) -> void:
	if Net.blocked():
		return
	if is_dead or root_timer > 0.0 or dash_timer > 0.0 or class_data == null:
		return
	var dir := global_position - from
	dir.y = 0.0
	if dir.length() < 0.05:
		return
	dir = dir.normalized()
	# Heavier fighters (more HP) are harder to move.
	var weight := clampf(max_hp / 120.0, 0.6, 1.6)
	var push := minf(damage * KNOCKBACK_PER_DAMAGE / weight, KNOCKBACK_MAX)
	if push < 0.6:
		return
	velocity.x += dir.x * push
	velocity.z += dir.z * push
	if blue_timer <= 0.0:
		velocity.y = maxf(velocity.y, minf(2.0 + push * 0.35, 5.0))
		launch_timer = maxf(launch_timer, 0.12)

## Gravity and jumping. Returns true if a jump started this frame.
func apply_vertical(want_jump: bool, can_jump: bool, delta: float) -> bool:
	if dash_timer > 0.0 and not is_on_floor():
		# Dashes are flat: hang in the air for their duration.
		velocity.y = maxf(velocity.y, 0.0)
		return false
	if want_jump and can_jump and blue_timer <= 0.0 and root_timer <= 0.0:
		velocity.y = class_data.jump_velocity
		AudioManager.play_sfx_at("res://assets/sounds/jump.wav", self, -14.0,
			randf_range(0.97, 1.05))
		return true
	if _grounded():
		velocity.y = 0.0
	else:
		# A blue SOUL is heavy and cannot jump (Papyrus).
		var blue_gravity := 2.0 if blue_timer > 0.0 else 1.0
		var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity") * class_data.gravity_scale * blue_gravity
		velocity.y = maxf(velocity.y - gravity * delta, TERMINAL_FALL)
	return false

func _grounded() -> bool:
	return is_on_floor() and launch_timer <= 0.0

## Jump pads call this.
func launch(v: Vector3) -> void:
	if Net.blocked():
		return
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
	if class_data != null:
		SoulFX.streak(self, global_position + Vector3.UP * 1.0, dir, class_data.soul_color, distance)

# ------------------------------------------------------------- combat

## Melee: hits every opponent inside a short cone in front of the attacker
## (a sphere a little way ahead, filtered by facing and line of sight). Far more
## forgiving than the old single ray, and it can't hit through walls.
## Returns the number of targets hit.
func melee_sweep(dir: Vector3, reach: float, damage: float, once_per_target: bool = false,
		hit_kind: StringName = &"", hit_value: float = 0.0) -> int:
	if not is_inside_tree():
		return 0
	dir.y = 0.0
	if dir.length() < 0.01:
		dir = -global_basis.z
	dir = dir.normalized()
	var chest_scale := body_height() * 0.55
	var chest := global_position + Vector3.UP * chest_scale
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
		if is_friend(target):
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
		var target_chest: float = 1.0
		if target.has_method(&"body_height"):
			target_chest = target.body_height() * 0.55
		var ray := PhysicsRayQueryParameters3D.create(chest, target.global_position + Vector3.UP * target_chest)
		ray.collision_mask = LAYER_WORLD
		ray.exclude = [get_rid(), target.get_rid()]
		if not space.intersect_ray(ray).is_empty():
			continue
		target.take_damage(damage, self)
		if hit_kind != &"" and target.has_method(&"apply_hit_effect"):
			target.apply_hit_effect(hit_kind, hit_value, self)
		hits += 1
	# Undertale's own knife streak along the swing. Skipped for the dash slash,
	# which runs every frame of the dash and would stack a trail of them.
	if hits > 0 and not once_per_target:
		var swing: Color = class_data.soul_color if class_data != null else Color.WHITE
		SpriteFX.slash(chest + dir * maxf(reach * 0.6, 1.0), Color.WHITE.lerp(swing, 0.35))
	if hits > 0 and is_local_player:
		_on_melee_hit_confirm()
	return hits

## Natural determination trickle, on top of what combat gives. Kept small so
## meter growth is earned rather than waited out.
func _update_soul(delta: float) -> void:
	if is_dead:
		return
	add_soul_charge(SOUL_REGEN_PER_SECOND * delta)

## Adds to the determination meter and tells the HUD. Everything that grants
## charge (damage, kills, regeneration) goes through here.
func add_soul_charge(amount: float) -> void:
	if amount <= 0.0:
		return
	var before := soul_charge
	soul_charge = minf(soul_charge + amount, SOUL_MAX)
	if not is_equal_approx(before, soul_charge):
		emit_signal("soul_changed", soul_charge, SOUL_MAX)

func has_soul(amount: float) -> bool:
	return soul_charge >= amount - 0.001

func _spend_soul(amount: float) -> void:
	if amount <= 0.0:
		return
	soul_charge = maxf(soul_charge - amount, 0.0)
	emit_signal("soul_changed", soul_charge, SOUL_MAX)

## Seconds of walk cycle between footsteps, scaled by how fast we're moving.
var _step_timer: float = 0.0
var _was_on_floor: bool = true

## Landing dust and running footsteps. Cheap, but they make movement read as
## contact with the world instead of gliding.
func _update_footsteps(delta: float) -> void:
	if class_data == null:
		return
	var grounded := _net_on_floor if net_puppet else is_on_floor()
	if grounded and not _was_on_floor and not is_dead:
		SoulFX.puff(global_position + Vector3.UP * 0.05, class_data.soul_color, 8, 0.42)
		AudioManager.play_sfx_at("res://assets/sounds/land.wav", self, -12.0)
		if is_local_player and has_method(&"add_shake"):
			call(&"add_shake", 0.12)
	_was_on_floor = grounded
	if not grounded or is_dead or dash_timer > 0.0:
		_step_timer = 0.0
		return
	var speed := Vector2(velocity.x, velocity.z).length()
	if speed < 3.0:
		_step_timer = 0.0
		return
	_step_timer -= delta * (speed / maxf(class_data.move_speed, 0.1))
	if _step_timer <= 0.0:
		_step_timer = 0.40
		SoulFX.puff(global_position + Vector3.UP * 0.02, class_data.soul_color, 3, 0.22)
		AudioManager.play_sfx_at("res://assets/sounds/step.wav", self, -17.0,
			randf_range(0.92, 1.08))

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
	if camera_hides_body and not is_dead:
		# The shoulder camera is pressed up against this body (a wall behind
		# the player): keep it hidden so the lens is not inside its head.
		animator.visible = false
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
	if is_dead or Net.blocked():
		return

	# A projectile, beam or zone can outlive the entity that spawned it. A
	# freed source is treated as unknown.
	var src = source if is_instance_valid(source) else null
	if src != null and src != self and is_friend(src):
		return
	if src != null and src != self and invuln_timer > 0.0:
		return
	# Nobody is hurt during the pre-match countdown.
	if src != null and src != self and not GameManager.is_combat_live():
		return
	# The attacker's damage boost is already folded into [param amount] by
	# whatever fired the hit; multiplying again here double-applied it.
	# Kit armour (Chara's snowball, Frisk's apron, transformations) applies here.
	var final_damage: float = amount * damage_taken_multiplier()
	# Bots hit the human player for less on the lower difficulties.
	if is_human() and src != null and src != self and src.has_method(&"is_human") and not src.is_human():
		final_damage *= GameManager.get_bot_damage_scale()
	# Kit damage hooks (Sans's dodge). A negative result cancels the hit.
	if final_damage > 0.0:
		var adjusted = CombatKit.before_damage(self, final_damage, src)
		if adjusted < 0.0:
			return
		final_damage = adjusted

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
		# Damage builds DETERMINATION for both sides: the attacker gets a little
		# more, and getting hit fills yours so a losing fight still lets you
		# answer with an ability instead of only firing the primary.
		add_soul_charge(final_damage * SOUL_GAIN_PER_DAMAGE_TAKEN)
		if src != null and src != self and src.get("soul_charge") != null:
			src.add_soul_charge(final_damage * SOUL_GAIN_PER_DAMAGE_DEALT)
		SoulFX.impact(global_position + Vector3.UP * 1.15, class_data.soul_color if class_data != null else Color.WHITE)
		if form == &"omega":
			omega_damage += final_damage
		last_damage_source = src
		last_damage_time = Time.get_ticks_msec() / 1000.0
		if src != null and src != self and src is Node3D and current_hp > 0.0:
			apply_knockback((src as Node3D).global_position, final_damage)

		emit_signal("health_changed", current_hp, max_hp)
		emit_signal("damaged", src, final_damage)
		Net.on_hit(self, src, final_damage)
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
	if is_dead or current_hp >= max_hp or Net.blocked():
		return

	var before := current_hp
	current_hp = min(max_hp, current_hp + amount)
	emit_signal("health_changed", current_hp, max_hp)

	if is_local_player:
		UIManager.show_heal_effect(current_hp - before)

func apply_damage_boost(multiplier: float, duration: float) -> void:
	if Net.blocked():
		return
	damage_boost_multiplier = multiplier
	damage_boost_timer = duration
	emit_signal("status_effect_applied", "damage_boost", multiplier, duration)

func apply_speed_boost(multiplier: float, duration: float) -> void:
	if Net.blocked():
		return
	speed_multiplier = multiplier
	speed_boost_timer = duration
	emit_signal("status_effect_applied", "speed_boost", multiplier, duration)

func apply_shield(amount: float, duration: float = 0.0) -> void:
	if Net.blocked():
		return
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
	if is_dead or Net.blocked():
		return
	if not is_instance_valid(killer):
		killer = null

	is_dead = true
	skill_check = {}
	burn_timer = 0.0
	burn_dps = 0.0
	karma_timer = 0.0
	karma_dps = 0.0
	root_timer = 0.0
	blue_timer = 0.0
	if killer != null and killer != self and not Net.is_client():
		CombatKit.on_kill(killer, self)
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
	if _team_ring != null and is_instance_valid(_team_ring):
		_team_ring.visible = false

	# The SOUL shatters.
	if is_inside_tree():
		SoulFX.shatter(self, global_position + Vector3.UP * 1.1, class_data.soul_color)

	emit_signal("died", killer)
	if Net.is_client():
		return
	Net.on_died(self, killer)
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
	if Net.blocked():
		return
	is_dead = false
	current_hp = max_hp
	soul_charge = SOUL_MAX
	_was_on_floor = true
	_step_timer = 0.0
	emit_signal("soul_changed", soul_charge, SOUL_MAX)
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
	form = &""
	form_timer = 0.0
	omega_damage = 0.0
	has_save = false
	burn_timer = 0.0
	burn_dps = 0.0
	burn_source = null
	karma_timer = 0.0
	karma_dps = 0.0
	karma_source = null
	root_timer = 0.0
	blue_timer = 0.0
	break_timer = 0.0
	broken_slot = &""
	skill_check = {}
	CombatKit.reset_sans(self)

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
		animator.set_form(&"")
		animator.set_dead(false)
		if animator.has_method(&"has_clip") and animator.has_clip(&"spawn"):
			animator.play_once(&"spawn", true)
	if _team_ring != null and is_instance_valid(_team_ring):
		_team_ring.visible = true

	emit_signal("health_changed", current_hp, max_hp)
	emit_signal("cooldown_changed", "primary", 0.0, class_data.primary_cooldown)
	emit_signal("cooldown_changed", "secondary", 0.0, class_data.secondary_cooldown)
	emit_signal("cooldown_changed", "special", 0.0, class_data.special_cooldown)
	Net.on_respawned(self)

func start_primary_cooldown() -> void:
	primary_ready = false
	primary_cooldown_timer = class_data.primary_cooldown * cooldown_scale()
	end_spawn_protection()
	emit_signal("cooldown_changed", "primary", primary_cooldown_timer, primary_cooldown_timer)

func start_secondary_cooldown() -> void:
	secondary_ready = false
	_spend_soul(SOUL_COST_SECONDARY)
	secondary_cooldown_timer = class_data.secondary_cooldown * cooldown_scale()
	emit_signal("cooldown_changed", "secondary", secondary_cooldown_timer, secondary_cooldown_timer)

func start_special_cooldown() -> void:
	special_ready = false
	# Omega Flowey's ultimate is the SOUL wheel: it stays usable while the
	# transformation lasts, on a short cycle, instead of a 20 s cooldown.
	var cooldown: float = class_data.special_cooldown * cooldown_scale()
	if form == &"omega":
		cooldown = 0.7
	else:
		_spend_soul(SOUL_COST_SPECIAL)
	special_cooldown_timer = cooldown
	end_spawn_protection()
	emit_signal("cooldown_changed", "special", special_cooldown_timer, special_cooldown_timer)

func can_use_primary() -> bool:
	return primary_ready and not is_dead and GameManager.is_combat_live()

func can_use_secondary() -> bool:
	return secondary_ready and not is_dead and has_soul(SOUL_COST_SECONDARY) and GameManager.is_combat_live()

func can_use_special() -> bool:
	if not GameManager.is_combat_live():
		return false
	# Flowey cannot transform until seven SOULs are collected.
	if class_data != null and StringName(class_data.get("kit")) == &"flowey" and form != &"omega":
		if souls < int(class_data.param("souls_needed", 7.0)):
			return false
	if form == &"omega":
		return special_ready and not is_dead
	return special_ready and not is_dead and has_soul(SOUL_COST_SPECIAL)

## True when [param other] is on the same team (and teams are in use).
## Free-for-all entities have team -1 and never count as friends.
func is_friend(other) -> bool:
	if other == null or not is_instance_valid(other) or other == self:
		return false
	if team < 0:
		return false
	# Damage sources are not always fighters (a zone or a beam can report
	# itself), so a missing team means "not a teammate".
	var other_team = other.get("team")
	return other_team != null and int(other_team) == team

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
	# The human's team may land after this fighter spawned; settle the ring then.
	refresh_ring_color()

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
				class_data.primary_damage * attack_multiplier(), class_data.primary_range,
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
		_launch_projectile(scene, origin, dir, speed, damage * attack_multiplier(), reach,
				class_data.get("projectile_color"), float(class_data.get("projectile_scale")) * 1.3)

func _launch_projectile(scene: PackedScene, origin: Vector3, dir: Vector3, speed: float,
		damage: float, reach: float, tint = null, scale_mult: float = 1.0) -> Node:
	var projectile = scene.instantiate()
	# Weapons that ship a model (Undyne's spear, Papyrus's bone...) fly as that
	# model instead of the plain glow sphere. Set before it enters the tree so
	# BaseProjectile can build it in _ready.
	if class_data != null and class_data.projectile_model != null and projectile is BaseProjectile:
		var shot := projectile as BaseProjectile
		shot.model_scene = class_data.projectile_model
		shot.model_length = class_data.projectile_model_length
	_spawn_node_at(projectile, origin)
	if tint is Color and tint.a > 0.0 and projectile.has_method(&"set_tint"):
		projectile.set_tint(tint)
	if scale_mult > 0.0 and not is_equal_approx(scale_mult, 1.0):
		projectile.scale = Vector3.ONE * scale_mult
	projectile.call_deferred("initialize", dir, speed, damage, self, reach)
	return projectile

## How many stuck spears one map keeps at once; the oldest gives way.
const SPEAR_ANCHOR_LIMIT: int = 12

## How far off vertical a surface's normal may be and still hold a spear: in
## other words, walls only. A floor or ceiling is too flat to keep one.
const SPEAR_WALL_NORMAL_LIMIT: float = 0.6

## Undyne's spears stay where they hit instead of vanishing, and the stuck
## spear is a grapple point she can pull herself onto and fling off (see the
## spear grapple in scripts/entities/player.gd). Every kit's projectiles ask;
## only her spears leave an anchor behind, and only in a wall - a spear that
## hits the floor or a ceiling shatters like any other shot.
func embed_spear(at: Vector3, dir: Vector3, scene: PackedScene, length: float,
		normal: Vector3 = Vector3.DOWN) -> void:
	if class_data == null or StringName(class_data.get("kit")) != &"undyne":
		return
	# No surface information counts as flat ground: an older caller must not be
	# able to leave spears stuck in the floor.
	var surface: Vector3 = normal.normalized() if normal.length() > 0.01 else Vector3.DOWN
	if absf(surface.y) >= SPEAR_WALL_NORMAL_LIMIT:
		return
	var stuck := get_tree().get_nodes_in_group(&"spear_anchors")
	if stuck.size() >= SPEAR_ANCHOR_LIMIT:
		var oldest = stuck[0]
		if is_instance_valid(oldest):
			oldest.queue_free()
	var anchor := SpearAnchor.new()
	anchor.spear_scene = scene
	anchor.spear_length = length
	anchor.facing = dir
	anchor.owner_entity = self
	# The tip is buried: pull the shaft back out of the surface a little.
	_spawn_node_at(anchor, at - dir.normalized() * 0.3)
	var thunk := AudioManager.try_load_sound("res://assets/sounds/abilities/impact.wav")
	if thunk != null:
		AudioManager.play_sound_at_position(thunk, at, -12.0, randf_range(0.95, 1.06), 45.0)

## Zone ability (Papyrus's bone zone, Toriel's fire ring, Flowey's vines...).
func place_zone(at: Vector3, dps: float, duration: float, radius: float) -> void:
	var zone = preload("res://scenes/effects/bone_zone.tscn").instantiate()
	var tint = class_data.get("zone_color")
	if tint is Color and tint.a > 0.0:
		zone.zone_color = tint
	_spawn_node_at(zone, at)
	zone.call_deferred("initialize", dps * attack_multiplier(), duration, radius, self)

## Self + nearby heal (Frisk / Toriel). Heals the caster only in FFA.
func do_heal_pulse(amount: float) -> void:
	heal(amount, self)

func spawn_cast_ring(color: Color, radius: float = 2.0) -> void:
	SoulFX.ring(self, global_position + Vector3.UP * 0.1, color, radius)

# ------------------------------------------------------- kit mechanics

## Outgoing damage multiplier for kits (snowball, ratings, forms).
func attack_multiplier() -> float:
	var m: float = damage_boost_multiplier
	if class_data == null:
		return m
	match StringName(class_data.get("kit")):
		&"chara":
			m *= 1.0 + 0.06 * float(snowball_lv)
		&"mettaton":
			m *= 1.0 + 0.06 * float(views_buff)
	match form:
		&"undying":
			m *= 1.4
		&"neo":
			m *= 1.35
		&"lv20":
			m *= 1.8
		&"omega":
			m *= 1.7
	return m

## Incoming damage multiplier for kits (Chara's armour, Frisk's apron, forms).
func damage_taken_multiplier() -> float:
	var m := 1.0
	if class_data == null:
		return m
	var kit := StringName(class_data.get("kit"))
	if kit == &"chara":
		m *= 1.0 - minf(0.02 * float(snowball_lv), 0.40)
	if kit == &"frisk" and int(kit_state.get("armor_index", 0)) == 1:
		m *= 0.86
	match form:
		&"lv20":
			m *= 0.75
		&"neo":
			m *= 0.7
		&"omega":
			m *= 0.67
	return m

## Movement multiplier for kits (blue SOUL, Undying, NEO...).
func move_scale() -> float:
	var m := 1.0
	if blue_timer > 0.0:
		m *= 0.55
	# Sans: the dodge stance costs a little speed, being TIRED a lot more.
	if kit_state != null and not kit_state.is_empty():
		if float(kit_state.get("tired_timer", 0.0)) > 0.0:
			m *= 0.6
		elif bool(kit_state.get("dodge_stance", false)):
			m *= 0.85
	match form:
		&"undying":
			m *= 1.15
		&"neo", &"lv20":
			m *= 1.1
		&"spin":
			m *= 1.15
		&"omega":
			m *= 1.1
	return m

## Undying mode lowers every cooldown while it lasts.
func cooldown_scale() -> float:
	if form == &"undying":
		return 0.6
	return 1.0

## Damage over time that ignores shields, armour and dodges (fire, karma).
func apply_dot(amount: float, source = null) -> void:
	if is_dead or amount <= 0.0 or Net.blocked():
		return
	var src = source if is_instance_valid(source) else null
	current_hp = maxf(current_hp - amount, 0.0)
	emit_signal("health_changed", current_hp, max_hp)
	if current_hp <= 0.0:
		die(src)

## A heal that updates the bar without spawning a floating "+HP" label
## (regeneration ticks would otherwise spam the screen).
func heal_silent(amount: float) -> void:
	if is_dead or amount <= 0.0 or current_hp >= max_hp or Net.blocked():
		return
	current_hp = minf(max_hp, current_hp + amount)
	emit_signal("health_changed", current_hp, max_hp)

## Status effects applied by projectiles and melee (burn, karma, root, blue).
func apply_hit_effect(kind: StringName, value: float, source = null) -> void:
	if is_dead or value <= 0.0 or Net.blocked():
		return
	var src = source if is_instance_valid(source) else null
	match kind:
		&"burn":
			burn_dps = maxf(burn_dps, value)
			burn_timer = maxf(burn_timer, 3.0)
			burn_source = src
		&"karma":
			karma_dps = minf(karma_dps + value, 10.0)
			karma_timer = maxf(karma_timer, 4.0)
			karma_source = src
		&"root":
			root_timer = maxf(root_timer, value)
		&"blue":
			blue_timer = maxf(blue_timer, value)
		_:
			pass

## Asgore's Break: a random ability's cooldown doubles for [param duration].
func apply_break(duration: float) -> void:
	if is_dead or Net.blocked():
		return
	var slots := [&"primary", &"secondary", &"special"]
	var slot: StringName = slots[randi() % slots.size()]
	match slot:
		&"primary":
			primary_ready = false
			primary_cooldown_timer = maxf(primary_cooldown_timer, class_data.primary_cooldown * 2.0)
			emit_signal("cooldown_changed", "primary", primary_cooldown_timer, primary_cooldown_timer)
		&"secondary":
			secondary_ready = false
			secondary_cooldown_timer = maxf(secondary_cooldown_timer, class_data.secondary_cooldown * 2.0)
			emit_signal("cooldown_changed", "secondary", secondary_cooldown_timer, secondary_cooldown_timer)
		&"special":
			special_ready = false
			special_cooldown_timer = maxf(special_cooldown_timer, class_data.special_cooldown * 2.0)
			emit_signal("cooldown_changed", "special", special_cooldown_timer, special_cooldown_timer)
	broken_slot = slot
	break_timer = duration
	emit_signal("status_effect_applied", &"break", duration, duration)
	tell("* Your %s is broken!" % String(slot).to_upper())

## Asgore's trident spin reflects every projectile that touches it.
func is_reflecting() -> bool:
	return form == &"spin"

func reflect_projectile(proj) -> bool:
	if not is_reflecting() or proj == null or not is_instance_valid(proj):
		return false
	var rev: Vector3 = -proj.direction
	rev = rev.rotated(Vector3.UP, randf_range(-0.7, 0.7))
	rev.y = clampf(rev.y, -0.3, 0.3)
	rev = rev.normalized()
	proj.direction = rev
	proj.source_entity = self
	proj.hits.clear()
	proj.global_position += rev * 0.8
	proj.distance_traveled = 0.0
	return true

# --------------------------------------------------------- skill checks

func is_skill_check_active() -> bool:
	return bool(skill_check.get("active", false))

## Starts a timing bar on this entity. The local player presses jump inside the
## green zone; bots resolve it straight away by difficulty.
func start_skill_check(kind: StringName, hits: int, window: float, source,
		pass_damage: float = 0.0, fail_damage: float = 0.0, per_hit: float = 0.0) -> void:
	if is_dead or Net.blocked():
		return
	hits = maxi(hits, 1)
	skill_log = []
	if not is_human():
		var chance := 0.35 + 0.18 * float(GameManager.bot_difficulty)
		var blocked := 0
		for i in hits:
			var ok := randf() < chance
			skill_log.append(ok)
			if ok:
				blocked += 1
		_resolve_skill_check(kind, blocked, hits, source, pass_damage, fail_damage, per_hit)
		return
	var src = source if is_instance_valid(source) else null
	skill_check = {
		"active": true,
		"kind": kind,
		"hits": hits,
		"hit": 0,
		"blocked": 0,
		"pos": 0.0,
		"dir": 1.0,
		"speed": 1.35,
		"zone": randf_range(0.3, 0.7),
		"width": clampf(window, 0.08, 0.5),
		"timeout": 1.4,
		"source": src,
		"pass_damage": pass_damage,
		"fail_damage": fail_damage,
		"per_hit": per_hit,
	}

func _update_skill_check(delta: float) -> void:
	if not is_skill_check_active():
		return
	if is_dead:
		skill_check = {}
		return
	var pos: float = float(skill_check.get("pos", 0.0)) + float(skill_check.get("dir", 1.0)) * float(skill_check.get("speed", 1.35)) * delta
	var dir: float = float(skill_check.get("dir", 1.0))
	if pos >= 1.0:
		pos = 1.0
		dir = -1.0
	elif pos <= 0.0:
		pos = 0.0
		dir = 1.0
	skill_check["pos"] = pos
	skill_check["dir"] = dir
	skill_check["timeout"] = float(skill_check.get("timeout", 1.2)) - delta
	var timed_out := float(skill_check["timeout"]) <= 0.0
	if _skill_press() or timed_out:
		_resolve_skill_hit(not timed_out)

## The key that answers a skill check: jump, from whoever plays this fighter.
func _skill_press() -> bool:
	return InputManager.jump_just_pressed

func _resolve_skill_hit(hit_in_time: bool) -> void:
	var window: float = float(skill_check.get("width", 0.2))
	var ok: bool = hit_in_time and absf(float(skill_check.get("pos", 0.0)) - float(skill_check.get("zone", 0.5))) <= window * 0.5
	skill_log.append(ok)
	if ok:
		skill_check["blocked"] = int(skill_check.get("blocked", 0)) + 1
	var hit: int = int(skill_check.get("hit", 0)) + 1
	skill_check["hit"] = hit
	var total: int = int(skill_check.get("hits", 1))
	if hit >= total:
		var kind: StringName = skill_check.get("kind", &"")
		var blocked: int = int(skill_check.get("blocked", 0))
		var src = skill_check.get("source", null)
		var pass_damage: float = float(skill_check.get("pass_damage", 0.0))
		var fail_damage: float = float(skill_check.get("fail_damage", 0.0))
		var per_hit: float = float(skill_check.get("per_hit", 0.0))
		skill_check = {}
		_resolve_skill_check(kind, blocked, total, src, pass_damage, fail_damage, per_hit)
		return
	skill_check["pos"] = 0.0
	skill_check["dir"] = 1.0
	skill_check["zone"] = randf_range(0.3, 0.7)
	skill_check["speed"] = float(skill_check.get("speed", 1.35)) + 0.2
	skill_check["timeout"] = 1.35

func _resolve_skill_check(kind: StringName, blocked: int, total: int, source,
		pass_damage: float, fail_damage: float, per_hit: float) -> void:
	var src = source if is_instance_valid(source) else null
	match kind:
		&"judgement":
			if blocked > 0:
				take_damage(pass_damage, src)
				tell("* You survived the 9999!")
			else:
				take_damage(fail_damage, src)
				tell("* You failed the skill check.")
		&"spear_flurry":
			var missed: int = maxi(total - blocked, 0)
			# per_hit 0: the spears themselves deal the damage as they land.
			if missed > 0 and per_hit > 0.0:
				take_damage(per_hit * float(missed), src)
			tell("* Blocked %d/%d spears." % [blocked, total])
		_:
			pass

## One-line kit summary for the HUD's status strip.
func get_kit_status() -> String:
	if class_data == null:
		return ""
	var parts: Array[String] = []
	if break_timer > 0.0 and broken_slot != &"":
		parts.append("%s BROKEN %.0fs" % [String(broken_slot).to_upper(), ceil(break_timer)])
	if burn_timer > 0.0:
		parts.append("BURNING")
	if karma_timer > 0.0:
		parts.append("KARMA")
	if blue_timer > 0.0:
		parts.append("BLUE SOUL")
	if root_timer > 0.0:
		parts.append("ROOTED")
	match StringName(class_data.get("kit")):
		&"sans":
			var tired := float(kit_state.get("tired_timer", 0.0))
			if tired > 0.0:
				parts.append("TIRED %.0fs (NO DODGE)" % ceil(tired))
			else:
				var stamina := float(kit_state.get("dodge_stamina", 1.0))
				# One pip per dodge left in the bar.
				var cost: float = class_data.param("dodge_cost", 0.26)
				var left_dodges := int(ceil(stamina / maxf(cost, 0.01) - 0.001))
				parts.append("DODGES %s" % "*".repeat(maxi(left_dodges, 0)))
				if bool(kit_state.get("dodge_stance", false)):
					parts.append("DODGE STANCE")
				else:
					var left: float = float(kit_state.get("dodge_ready", 0.0)) - Time.get_ticks_msec() / 1000.0
					parts.append("AUTO-DODGE READY" if left <= 0.0 else "AUTO-DODGE %.1fs" % left)
		&"chara":
			parts.append("POWER %d" % snowball_lv)
			parts.append("SAVE ARMED" if has_save else "NO SAVE")
		&"frisk":
			var weapons: Array = kit_state.get("weapons", [])
			var wi := maxi(int(kit_state.get("weapon_index", 0)), 0)
			if not weapons.is_empty() and wi < weapons.size():
				var weapon: Dictionary = weapons[wi]
				parts.append(String(weapon.get("name", "WEAPON")).to_upper())
			var armors: Array = kit_state.get("armors", [])
			var ai := int(kit_state.get("armor_index", 0))
			if not armors.is_empty() and ai < armors.size():
				parts.append(String(armors[ai]))
		&"undyne":
			parts.append("UNDYING %.0fs" % ceil(form_timer) if form == &"undying" else "PHASE 1")
		&"asgore":
			if form == &"spin":
				parts.append("SPIN %.1fs" % form_timer)
		&"mettaton":
			parts.append("VIEWS %d" % int(views))
			parts.append("RATING x%.2f" % (1.0 + 0.06 * float(views_buff)))
			if form == &"neo":
				parts.append("NEO %.0fs" % ceil(form_timer))
		&"flowey":
			if form == &"omega":
				parts.append("OMEGA %.0fs" % ceil(form_timer))
				var soul_idx: int = clampi(int(kit_state.get("wheel_index", 0)), 0, CombatKit.FLOWEY_WHEEL_NAMES.size() - 1)
				parts.append(String(CombatKit.FLOWEY_WHEEL_NAMES[soul_idx]))
			else:
				parts.append("SOULS %d/%d" % [souls, int(class_data.param("souls_needed", 7.0))])
	if form == &"lv20":
		parts.append("LV 20 %.0fs" % ceil(form_timer))
	if form == &"healspin":
		parts.append("HEALING")
	return "   ".join(parts)

# ================================================================== online

const NET_F_FLOOR := 2
const NET_F_INVULN := 4

## Client: one row of a host snapshot, see Net._send_snapshot():
## [nid, pos, vel, body yaw, mesh yaw, pitch, hp, max hp, shield, flags, form, team]
func net_snapshot(t: float, row: Array) -> void:
	_net_buf.append([t, row[1], row[2], float(row[3]), float(row[4]), float(row[5]), int(row[9])])
	while _net_buf.size() > 30:
		_net_buf.pop_front()
	var hp := float(row[6])
	var mhp := float(row[7])
	if absf(hp - current_hp) > 0.01 or absf(mhp - max_hp) > 0.01:
		current_hp = hp
		max_hp = mhp
		emit_signal("health_changed", current_hp, max_hp)
	shield_amount = float(row[8])
	is_shielded = shield_amount > 0.0
	_net_flags = int(row[9])
	# Keeps the spawn-protection flicker going while the host says so.
	invuln_timer = 0.3 if _net_flags & NET_F_INVULN else 0.0
	var f := StringName(String(row[10]))
	if f != form:
		form = f
		CombatKit._update_form_body(self)
	var t2 := int(row[11])
	if t2 != team:
		team = t2
		refresh_ring_color()

## Client: where the host had this fighter at host time [param rt], blended
## between the two snapshots around it. [pos, vel, body yaw, mesh yaw, pitch, flags]
func _net_sample(rt: float):
	if _net_buf.is_empty():
		return null
	# Drop what is too old to ever be drawn again (keep one before rt).
	while _net_buf.size() > 2 and float(_net_buf[1][0]) < rt:
		_net_buf.pop_front()
	var a: Array = _net_buf[0]
	if _net_buf.size() == 1 or rt <= float(a[0]):
		return [a[1], a[2], a[3], a[4], a[5], a[6]]
	var b: Array = _net_buf[1]
	var ta := float(a[0])
	var tb := float(b[0])
	if rt >= tb:
		# Past the newest snapshot: carry on along its velocity for a moment.
		var ahead := minf(rt - tb, 0.12)
		return [(b[1] as Vector3) + (b[2] as Vector3) * ahead, b[2], b[3], b[4], b[5], b[6]]
	var w := clampf((rt - ta) / maxf(tb - ta, 0.0001), 0.0, 1.0)
	var pa: Vector3 = a[1]
	var pb: Vector3 = b[1]
	var pos := pa.lerp(pb, w) if pa.distance_to(pb) < 6.0 else pb
	return [pos, (a[2] as Vector3).lerp(b[2], w), lerp_angle(float(a[3]), float(b[3]), w),
			lerp_angle(float(a[4]), float(b[4]), w), lerpf(float(a[5]), float(b[5]), w), b[6]]

## Client: puppets draw, they do not simulate.
func _net_puppet_tick(delta: float) -> void:
	var delay := Net.OWN_INTERP_DELAY if is_local_player else Net.INTERP_DELAY
	var st = _net_sample(Net.host_time() - delay)
	if st != null:
		global_position = st[0]
		velocity = st[1]
		rotation.y = float(st[2])
		_net_apply_facing(float(st[3]), float(st[4]))
		_net_on_floor = int(st[5]) & NET_F_FLOOR != 0
	_update_animator(delta)
	_update_footsteps(delta)
	_sync_held_items()
	_update_flicker(delta)

## Overridden by the player, whose model (not body) carries the facing.
func _net_apply_facing(_mesh_yaw: float, _pitch: float) -> void:
	pass

## Client: the host's cooldowns, DETERMINATION and kit state for your fighter.
func net_owner_state(d: Dictionary) -> void:
	for k in d:
		if k == &"kit_state" and d[k] is Dictionary:
			# Merged, so the lists the host leaves out (Frisk's weapons) stay.
			for kk in d[k]:
				kit_state[kk] = d[k][kk]
			continue
		set(k, d[k])
	emit_signal("soul_changed", soul_charge, SOUL_MAX)
	if class_data != null:
		emit_signal("cooldown_changed", "primary", primary_cooldown_timer, class_data.primary_cooldown)
		emit_signal("cooldown_changed", "secondary", secondary_cooldown_timer, class_data.secondary_cooldown)
		emit_signal("cooldown_changed", "special", special_cooldown_timer, class_data.special_cooldown)

## Client: the host's fighter used an ability; play it here for show.
func net_replay_cast(slot: StringName, dir: Vector3, point: Vector3, target) -> void:
	if class_data == null:
		return
	_net_prepare_replay(dir, point, target)
	CombatKit.cast(self, slot, dir, point, target)
	if animator != null:
		animator.play_once(_clip_for_effect(CombatKit._effect_of(self, slot), slot == &"primary"))
	var snd = class_data.get(String(slot) + "_sound")
	if snd:
		AudioManager.play_sound_on_entity(snd, self)
	_net_end_replay()

## Hooks for subclasses that aim from their own state (camera, bot aim).
func _net_prepare_replay(_dir: Vector3, _point: Vector3, _target) -> void:
	pass

func _net_end_replay() -> void:
	pass

## Client: someone was hit on the host. Numbers, hurt flinch and feedback.
func net_hit_fx(src, amount: float) -> void:
	if class_data == null or amount <= 0.0:
		return
	SoulFX.impact(global_position + Vector3.UP * 1.15, class_data.soul_color)
	if animator != null and not is_dead:
		animator.play_once(&"hurt")
	if src != null and is_instance_valid(src):
		last_damage_source = src
		if src != self and bool(src.get("is_local_player")):
			UIManager.show_damage_number(global_position + Vector3.UP * 2.1, amount)
	if is_local_player:
		var from: Vector3 = (global_position - src.global_position).normalized() if src != null and is_instance_valid(src) else Vector3.DOWN
		UIManager.show_damage_indicator(from)
		UIManager.on_local_player_hurt(amount, max_hp)

## Client: the host respawned this fighter at [param at].
func net_respawn(at: Vector3, yaw_at: float) -> void:
	_net_buf.clear()
	global_position = at
	velocity = Vector3.ZERO
	if is_dead:
		respawn()
	_net_after_respawn(yaw_at)

func _net_after_respawn(_yaw_at: float) -> void:
	pass
