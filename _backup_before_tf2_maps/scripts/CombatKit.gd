extends RefCounted
class_name CombatKit

## Every fighter's ability kit lives here: one branch per effect type, called by
## both the player and the bots, so a kit behaves identically for either.
##
## Passive mechanics (Sans's dodge, Chara's snowball, Undyne's Undying phase,
## Mettaton's views, Flowey's souls) are ticked from CombatEntity through
## tick(); damage hooks go through before_damage() and on_kill().
##
## Entity parameters are untyped on purpose: CombatKit must not depend on
## CombatEntity's parse order (see the conventions in README.md). The entity
## fields and methods used here are declared in scripts/CombatEntity.gd.

const LAYER_WORLD := 1 << 0
const LAYER_ENTITY_HITBOX := 1 << 1

const FLOWEY_WHEEL = [&"vine_barrage", &"soul_wheel", &"soul_blaster", &"soul_slam"]
const FLOWEY_WHEEL_NAMES = ["VINE BARRAGE", "SOUL WHEEL", "GASTER BLASTER", "SOUL SLAM"]

# ------------------------------------------------------------------ state

## Called once per entity from CombatEntity.initialize().
static func init_state(e) -> void:
	e.kit_state = {
		"dodge_ready": 0.0,
		"phase_ready": 0.0,
		"views": 0.0,
		"views_buff": 0,
		"wheel_index": 0,
		"spin_tick": 0.0,
		"dodge_stamina": 1.0,
		"dodge_held": false,
		"hold_timer": 0.0,
		"weapon_index": 0,
		"weapons": [
			{"name": "Toy Knife", "damage": 11.0, "reach": 2.6, "style": "toy_knife"},
			{"name": "Tough Glove", "damage": 17.0, "reach": 2.9, "style": "tough_glove"},
			{"name": "Empty Gun", "damage": 15.0, "reach": 30.0, "ranged": true, "style": "empty_gun"},
			{"name": "Burnt Pan", "damage": 15.0, "reach": 3.0, "burn": 4.0, "style": "burnt_pan"},
		],
		"armor_index": 0,
		"armors": ["Bandage", "Stained Apron", "Heart Locket"],
	}

static func _kit(e) -> StringName:
	if e == null or e.class_data == null:
		return &""
	return StringName(e.class_data.get("kit"))

static func _gm(e):
	if e == null or not e.is_inside_tree():
		return null
	return e.get_tree().root.get_node_or_null("GameManager")

static func _ui_message(e, text: String) -> void:
	if e == null or not e.is_inside_tree():
		return
	var ui = e.get_tree().root.get_node_or_null("UIManager")
	if ui != null and ui.has_method("show_item_message"):
		ui.show_item_message(text)

# ------------------------------------------------------------------ wheels

## Slots with several options open a picker instead of cycling blindly:
## Frisk's weapons (M1) and armour (M2), and Omega Flowey's SOULs (Q).
static func wheel_available(e, slot: StringName) -> bool:
	if e == null or e.class_data == null:
		return false
	match slot:
		&"primary":
			return _kit(e) == &"frisk" and e.form != &"lv20"
		&"secondary":
			return _kit(e) == &"frisk"
		&"special":
			return _kit(e) == &"flowey" and e.form == &"omega"
	return false

static func wheel_title(e, slot: StringName) -> String:
	match slot:
		&"primary":
			return "WEAPON WHEEL"
		&"secondary":
			return "ARMOR WHEEL"
		&"special":
			return "SOUL WHEEL"
	return "WHEEL"

static func wheel_options(e, slot: StringName) -> Array:
	var out := []
	if e == null or e.class_data == null:
		return out
	if slot == &"primary":
		for w in e.kit_state.get("weapons", []):
			out.append(String(w.get("name", "Weapon")))
	elif slot == &"secondary":
		for a in e.kit_state.get("armors", []):
			out.append(String(a))
	elif slot == &"special" and e.form == &"omega":
		for n in FLOWEY_WHEEL_NAMES:
			out.append(String(n))
	return out

static func wheel_selected(e, slot: StringName) -> int:
	if e == null:
		return 0
	match slot:
		&"primary":
			return maxi(int(e.kit_state.get("weapon_index", 0)), 0)
		&"secondary":
			return maxi(int(e.kit_state.get("armor_index", 0)), 0)
		&"special":
			return maxi(int(e.kit_state.get("wheel_index", 0)), 0)
	return 0

## Takes a pick from the wheel. Weapons and armour become the new loadout; a
## SOUL attack is cast by the caller right after this.
static func wheel_choose(e, slot: StringName, idx: int) -> void:
	if e == null or e.class_data == null:
		return
	match slot:
		&"primary":
			var weapons: Array = e.kit_state.get("weapons", [])
			if weapons.is_empty():
				return
			idx = clampi(idx, 0, weapons.size() - 1)
			e.kit_state["weapon_index"] = idx
			if e.is_local_player:
				_ui_message(e, "* Equipped the %s." % String(weapons[idx].get("name", "weapon")))
		&"secondary":
			var armors: Array = e.kit_state.get("armors", [])
			if armors.is_empty():
				return
			idx = clampi(idx, 0, armors.size() - 1)
			var old := int(e.kit_state.get("armor_index", 0))
			e.kit_state["armor_index"] = idx
			if idx == 2 and old != 2:
				e.apply_shield(25.0, 0.0)
			if e.is_local_player:
				_ui_message(e, "* Armor: %s." % String(armors[idx]))
		&"special":
			var chosen := clampi(idx, 0, FLOWEY_WHEEL.size() - 1)
			e.kit_state["wheel_index"] = chosen
			if e.is_local_player:
				_ui_message(e, "* %s" % String(FLOWEY_WHEEL_NAMES[chosen]))

# ------------------------------------------------------------------ passives

## Per-frame kit state: damage over time, forms, views, souls, Undying.
static func tick(e, delta: float) -> void:
	if e == null or not is_instance_valid(e):
		return
	_tick_dots(e, delta)
	if e.is_dead:
		return

	if e.form == &"healspin":
		e.heal_silent(16.0 * delta)

	if e.form_timer > 0.0:
		e.form_timer = maxf(e.form_timer - delta, 0.0)
		if e.form_timer <= 0.0:
			_end_form(e)
			return

	match _kit(e):
		&"sans":
			_tick_sans(e, delta)
		&"frisk":
			_tick_frisk(e, delta)
		&"undyne":
			_tick_undyne(e)
		&"mettaton":
			_tick_mettaton(e, delta)
		&"flowey":
			_tick_flowey(e)
		&"asgore":
			_tick_asgore(e, delta)

static func _tick_dots(e, delta: float) -> void:
	if e.burn_timer > 0.0:
		e.burn_timer = maxf(e.burn_timer - delta, 0.0)
		e.apply_dot(e.burn_dps * delta, e.burn_source)
		if e.is_dead:
			return
		if e.burn_timer <= 0.0:
			e.burn_dps = 0.0
			e.burn_source = null

	if e.karma_timer > 0.0:
		e.karma_timer = maxf(e.karma_timer - delta, 0.0)
		e.apply_dot(e.karma_dps * delta, e.karma_source)
		if e.is_dead:
			return
		if e.karma_timer <= 0.0:
			e.karma_dps = 0.0
			e.karma_source = null

	e.root_timer = maxf(e.root_timer - delta, 0.0)
	e.blue_timer = maxf(e.blue_timer - delta, 0.0)
	if e.break_timer > 0.0:
		e.break_timer = maxf(e.break_timer - delta, 0.0)
		if e.break_timer <= 0.0:
			e.broken_slot = &""

static func _tick_sans(e, delta: float) -> void:
	# Holding the dodge button skips recovery; letting go refills the stamina.
	if not bool(e.kit_state.get("dodge_held", false)):
		e.kit_state["dodge_stamina"] = minf(float(e.kit_state.get("dodge_stamina", 1.0)) + 0.30 * delta, 1.0)
	e.kit_state["dodge_held"] = false

static func _tick_frisk(e, delta: float) -> void:
	# Bandage regenerates; the other armors are passive damage reduction.
	if int(e.kit_state.get("armor_index", 0)) == 0:
		e.heal_silent(1.6 * delta)

static func _tick_undyne(e) -> void:
	if e.form == &"undying":
		return
	var now := Time.get_ticks_msec() / 1000.0
	if e.current_hp <= e.max_hp * 0.4 and now >= float(e.kit_state.get("phase_ready", 0.0)):
		var up_time: float = e.class_data.param("undying_time", 14.0)
		_start_form(e, &"undying", up_time)
		e.kit_state["phase_ready"] = now + up_time + e.class_data.param("undying_cooldown", 18.0)
		e.spawn_cast_ring(Color(1.0, 0.15, 0.2, 1.0), 3.5)
		if e.is_local_player:
			_ui_message(e, "* You won't give up. (UNDYING)")

static func _tick_mettaton(e, delta: float) -> void:
	var rate := 20.0 if e.form == &"neo" else 10.0
	e.views += rate * delta
	e.kit_state["views"] = e.views
	var rating := int(e.views / 300.0)
	if rating > e.views_buff:
		var gained: int = rating - int(e.views_buff)
		e.views_buff = rating
		e.kit_state["views_buff"] = rating
		e.heal_silent(12.0 * float(gained))
		e.spawn_cast_ring(Color(1.0, 0.9, 0.2, 1.0), 2.0)
		if e.is_local_player:
			_ui_message(e, "* RATINGS UP! Damage x%.2f" % (1.0 + 0.06 * float(rating)))

static func _tick_flowey(e) -> void:
	if e.form == &"omega" and e.omega_damage >= e.class_data.param("omega_break", 340.0):
		_end_form(e)

static func _tick_asgore(e, delta: float) -> void:
	if e.form != &"spin":
		return
	e.kit_state["spin_tick"] = float(e.kit_state.get("spin_tick", 0.0)) - delta
	if float(e.kit_state["spin_tick"]) > 0.0:
		return
	e.kit_state["spin_tick"] = 0.22
	var dmg: float = e.class_data.param("spin_dps", 30.0) * 0.22 * e.attack_multiplier()
	for ent in _entities_in_radius(e, e.global_position + Vector3.UP, 3.6):
		ent.take_damage(dmg, e)

static func _start_form(e, form: StringName, time: float) -> void:
	e.form = form
	e.form_timer = time
	_update_form_body(e)

static func _end_form(e) -> void:
	var old: StringName = e.form
	e.form = &""
	e.form_timer = 0.0
	_update_form_body(e)
	match old:
		&"omega":
			e.omega_damage = 0.0
			e.kit_state["wheel_index"] = 0
			if e.is_local_player:
				_ui_message(e, "* Your power fades...")
		&"neo":
			if e.is_local_player:
				_ui_message(e, "* The cameras move on.")
		&"undying":
			if e.is_local_player:
				_ui_message(e, "* Undyne's determination wavers.")
		_:
			pass
	e.spawn_cast_ring(e.class_data.soul_color, 2.0)

## Gives the fighter the body its transformation needs (Undyne the Undying,
## Mettaton NEO...) and puts the base body back when the form ends. Classes with
## no model for a form fall back to ClassData.form_tints.
static func _update_form_body(e) -> void:
	var anim = e.get("animator")
	if anim != null and is_instance_valid(anim) and anim.has_method(&"set_form"):
		anim.set_form(e.form)

## Damage hook. Returns the amount to apply, or -1 to cancel the hit entirely.
static func before_damage(e, amount: float, source) -> float:
	if e == null or e.class_data == null or amount <= 0.0:
		return amount
	if _kit(e) != &"sans":
		return amount
	if source == null or source == e or not is_instance_valid(source):
		return amount
	var now := Time.get_ticks_msec() / 1000.0
	if now < float(e.kit_state.get("dodge_ready", 0.0)):
		return amount
	_sans_dodge(e, source)
	return -1.0

static func _sans_dodge(e, source) -> void:
	if not e.is_inside_tree() or not is_instance_valid(source):
		return
	var away: Vector3 = e.global_position - source.global_position
	away.y = 0.0
	if away.length() < 0.1:
		away = -e.global_basis.z
	away = away.normalized()
	_sans_blink(e, away, e.class_data.param("dodge_distance", 6.0), e.class_data.param("dodge_invuln", 0.4))
	e.kit_state["dodge_ready"] = Time.get_ticks_msec() / 1000.0 + e.class_data.param("dodge_cooldown", 1.2)

## Hold-to-dodge: Sans blinks repeatedly while the button is held, and tires
## out if he keeps it up. Tired dodges are slower and shorter, never disabled.
static func manual_dodge(e, wish: Vector3, delta: float) -> bool:
	if e == null or not is_instance_valid(e) or e.is_dead or e.class_data == null:
		return false
	if _kit(e) != &"sans" or not e.is_inside_tree():
		return false
	e.kit_state["dodge_held"] = true
	var stamina: float = clampf(float(e.kit_state.get("dodge_stamina", 1.0)), 0.0, 1.0)
	var interval: float = 0.30 if stamina > 0.35 else lerpf(0.36, 0.95, 1.0 - stamina / 0.35)
	var wait: float = float(e.kit_state.get("hold_timer", 0.0)) - delta
	if wait > 0.0:
		e.kit_state["hold_timer"] = wait
		return false
	var dir := Vector3(wish.x, 0.0, wish.z)
	if dir.length() < 0.1:
		dir = _away_from_threat(e)
	_sans_blink(e, dir, 3.8 if stamina > 0.15 else 2.2, 0.32)
	e.kit_state["hold_timer"] = interval
	e.kit_state["dodge_stamina"] = maxf(stamina - 0.16, 0.0)
	return true

static func _away_from_threat(e) -> Vector3:
	var nearest = null
	var best := 40.0
	for ent in _living_enemies(e):
		var d: float = e.global_position.distance_to(ent.global_position)
		if d < best:
			best = d
			nearest = ent
	if nearest != null:
		var away: Vector3 = e.global_position - nearest.global_position
		away.y = 0.0
		if away.length() > 0.1:
			return away.normalized()
	return Vector3(-e.global_basis.z.x, 0.0, -e.global_basis.z.z).normalized()

## Shared blink body: wall-aware, ground-snapped, with invincibility frames.
static func _sans_blink(e, dir: Vector3, distance: float, invuln: float) -> void:
	dir.y = 0.0
	if dir.length() < 0.1:
		dir = -e.global_basis.z
	dir = dir.normalized()
	var to: Vector3 = e.global_position + dir * distance
	var space = e.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(e.global_position + Vector3.UP * 1.0, to + Vector3.UP * 1.0)
	q.collision_mask = LAYER_WORLD
	q.exclude = [e.get_rid()]
	var hit: Dictionary = space.intersect_ray(q)
	if not hit.is_empty():
		to = hit.position - dir * 0.8
	SoulFX.ring(e, e.global_position + Vector3.UP * 0.1, Color(0.4, 0.8, 1.0, 1.0), 1.4)
	e.global_position = _ground_point(e, to)
	e.velocity = Vector3.ZERO
	e.invuln_timer = maxf(e.invuln_timer, invuln)
	SoulFX.ring(e, e.global_position + Vector3.UP * 0.1, Color(0.4, 0.8, 1.0, 1.0), 1.4)

## Kills feed the snowball (Chara) and the soul count (Flowey).
static func on_kill(killer, victim = null) -> void:
	if killer == null or not is_instance_valid(killer) or killer.class_data == null:
		return
	match _kit(killer):
		&"chara":
			killer.snowball_lv = mini(killer.snowball_lv + 1, 19)
			var hp_gain: float = killer.class_data.param("hp_per_lv", 10.0)
			killer.max_hp += hp_gain
			killer.current_hp = minf(killer.current_hp + hp_gain, killer.max_hp)
			killer.emit_signal("health_changed", killer.current_hp, killer.max_hp)
			if killer.is_local_player:
				_ui_message(killer, "* You feel your sins crawling on your back. (POWER %d)" % killer.snowball_lv)
		&"flowey":
			var need := int(killer.class_data.param("souls_needed", 7.0))
			killer.souls = mini(killer.souls + 1, need)
			if killer.is_local_player:
				var text := "* You absorbed a SOUL. (%d/%d)" % [killer.souls, need]
				if killer.souls >= need:
					text = "* SEVEN SOULS. Press Q."
				_ui_message(killer, text)

# ------------------------------------------------------------------ casting

## Entry point for every ability, for the player and for bots.
## [param dir] is the aim direction, [param point] the aimed world point and
## [param target] the fighter being aimed at (may be null).
static func cast(e, slot: StringName, dir: Vector3, point: Vector3, target) -> void:
	if e == null or not is_instance_valid(e) or e.is_dead or e.class_data == null:
		return
	dir = _safe_dir(e, dir)

	# Omega Flowey's ultimate slot becomes the wheel of SOUL attacks.
	if slot == &"special" and e.form == &"omega" and _kit(e) == &"flowey":
		_flowey_wheel(e, dir, point, target)
		return

	var effect: StringName = _effect_of(e, slot)
	_resolve(e, slot, effect, dir, point, target)

static func _effect_of(e, slot: StringName) -> StringName:
	if slot == &"primary":
		return e.class_data.primary_effect_type
	if slot == &"secondary":
		if _kit(e) == &"mettaton" and e.form == &"neo":
			return &"neo_blaster"
		return e.class_data.secondary_effect_type
	return e.class_data.special_effect_type

static func _reach(e, slot: StringName) -> float:
	if slot == &"special":
		return e.class_data.special_range
	if slot == &"secondary":
		return e.class_data.secondary_range
	return e.class_data.primary_range

static func _value(e, slot: StringName) -> float:
	if slot == &"special":
		return e.class_data.special_effect_value
	if slot == &"secondary":
		return e.class_data.secondary_effect_value
	return e.class_data.primary_damage

static func _duration(e, slot: StringName) -> float:
	if slot == &"special":
		return e.class_data.special_duration
	if slot == &"secondary":
		return e.class_data.secondary_duration
	return 0.0

static func _resolve(e, slot: StringName, effect: StringName, dir: Vector3, point: Vector3, target) -> void:
	var reach: float = _reach(e, slot)
	var value: float = _value(e, slot)
	var duration: float = _duration(e, slot)
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.01:
		flat = -e.global_basis.z
	flat = flat.normalized()

	match effect:
		# ---- generic effect types (old roster, AU fighters) ----
		&"":
			if e.class_data.primary_is_projectile:
				e.fire_primary_projectiles(e.global_position + Vector3.UP * 1.25 + dir * 0.7, dir)
			else:
				_melee(e, dir, e.class_data.primary_range, e.class_data.primary_damage)
		&"dash":
			e.start_dash(flat, value if value > 0.0 else reach)
		&"dash_slash":
			e.start_dash(flat, reach, 0.22, value * e.attack_multiplier())
		&"teleport":
			_teleport(e, flat, reach)
		&"heal_pulse":
			e.do_heal_pulse(value)
			e.spawn_cast_ring(Color(0.3, 1.0, 0.4, 1.0), 2.5)
		&"bone_zone":
			_place_zone(e, point, value, maxf(duration, 1.0), reach)
		&"damage_boost":
			e.apply_damage_boost(maxf(value, 1.2), maxf(duration, 1.0))
			e.spawn_cast_ring(Color(1.0, 0.3, 0.2, 1.0), 2.2)
		&"speed_boost":
			e.apply_speed_boost(maxf(value, 1.2), maxf(duration, 1.0))
			e.spawn_cast_ring(e.class_data.soul_color, 2.2)
		&"protective_shield":
			e.apply_shield(value, duration)
			e.spawn_cast_ring(Color(0.3, 0.8, 1.0, 1.0), 2.4)
		&"charged_beam":
			_beam(e, dir, value if value > 0.0 else 60.0, maxf(duration, 0.5), reach, true)
		&"high_damage_shot":
			_high_damage_shot(e, dir, value, reach)
		&"projectile_burst":
			e.fire_burst(e.global_position + Vector3.UP * 1.25 + dir * 0.7, dir,
				e.class_data.burst_count, e.class_data.burst_fan_degrees, value,
				maxf(e.class_data.primary_projectile_speed, 30.0), reach)

		# ---- Sans ----
		&"bone_shot":
			_shoot(e, dir, e.class_data.primary_projectile_speed, e.class_data.primary_damage,
				reach, 1.2, &"karma", e.class_data.param("karma_dps", 2.6))
		&"gaster_blaster":
			_beam(e, dir, e.class_data.param("blaster_dps", 70.0), maxf(duration, 0.8), reach, true)
			e.spawn_cast_ring(Color(0.4, 0.8, 1.0, 1.0), 3.0)

		# ---- Papyrus ----
		&"bone_melee":
			_melee(e, dir, e.class_data.primary_range, e.class_data.primary_damage)
		&"bone_shot_pierce":
			_shoot(e, dir, e.class_data.primary_projectile_speed, value, reach, 1.5, &"", 0.0, 2)
		&"blue_soul":
			var blue_at: Vector3 = _clamp_point(e, point, 12.0)
			for ent in _entities_in_radius(e, blue_at, maxf(reach, 4.0)):
				ent.take_damage(value * e.attack_multiplier(), e)
				ent.apply_hit_effect(&"blue", 3.0, e)
			SoulFX.ring(e, blue_at + Vector3.UP * 0.1, Color(0.3, 0.6, 1.0, 1.0), maxf(reach, 4.0))

		# ---- Chara ----
		&"knife":
			_melee(e, dir, e.class_data.primary_range, e.class_data.primary_damage)
		&"save_load":
			_chara_save_load(e)
		&"judgement":
			_chara_judgement(e, point, target)

		# ---- Frisk ----
		&"weapon_wheel":
			if e.form == &"lv20":
				_melee(e, dir, e.class_data.param("lv20_reach", 3.2), e.class_data.param("lv20_damage", 70.0))
			else:
				_frisk_weapons(e, dir)
		&"armor_wheel":
			_frisk_armor(e)
		&"lv20":
			_start_form(e, &"lv20", maxf(duration, 8.0))
			e.apply_shield(30.0, maxf(duration, 8.0))
			e.spawn_cast_ring(Color(1.0, 0.3, 0.5, 1.0), 3.0)
			if e.is_local_player:
				_ui_message(e, "* The REAL KNIFE and the Heart Locket.")

		# ---- Toriel ----
		&"fireball":
			_fireball(e, dir, reach)
		&"fire_wall":
			_zones_across(e, _clamp_point(e, point, 16.0), dir, 7, 2.0,
				value, maxf(duration, 2.0), 1.7)
		&"fire_tunnel":
			_fire_tunnel(e, flat, value, maxf(duration, 3.0))

		# ---- Undyne ----
		&"spear":
			_shoot(e, dir, e.class_data.primary_projectile_speed, e.class_data.primary_damage, reach, 1.4)
		&"spear_spikes":
			_spikes(e, flat, point, 6, value, maxf(duration, 1.5), 1.3)
		&"spear_flurry":
			_undyne_flurry(e, target)

		# ---- Asgore ----
		&"trident":
			_melee(e, dir, e.class_data.primary_range, e.class_data.primary_damage,
				&"burn", e.class_data.param("burn_dps", 4.0))
		&"break":
			_asgore_break(e, point, target)
		&"trident_spin":
			_start_form(e, &"spin", maxf(duration, 3.0))
			e.kit_state["spin_tick"] = 0.0
			e.spawn_cast_ring(Color(1.0, 0.45, 0.15, 1.0), 3.6)

		# ---- Mettaton ----
		&"chainsaw_dash":
			e.start_dash(flat, e.class_data.param("chainsaw_distance", 7.0), 0.24,
				e.class_data.param("chainsaw_damage", 30.0) * e.attack_multiplier())
		&"healing_spin":
			_start_form(e, &"healspin", maxf(duration, 1.5))
			e.spawn_cast_ring(Color(1.0, 0.35, 0.7, 1.0), 2.6)
		&"neo":
			e.heal_silent(e.max_hp)
			_start_form(e, &"neo", maxf(duration, 12.0))
			e.spawn_cast_ring(Color(1.0, 0.2, 0.6, 1.0), 4.0)
			if e.is_local_player:
				_ui_message(e, "* METTATON NEO! The ratings soar.")
		&"neo_blaster":
			for i in 3:
				_shoot(e, _spread(dir, 3.0 * float(i - 1)), 70.0,
					e.class_data.param("neo_blast", 16.0), reach, 1.0)

		# ---- Flowey ----
		&"vine":
			_shoot(e, dir, e.class_data.primary_projectile_speed, e.class_data.primary_damage,
				reach, 1.1, &"root", 1.5)
		&"spike_floor":
			_spikes(e, flat, point, 5, value, maxf(duration, 2.0), 1.4)
		&"omega":
			_flowey_omega(e)

		# ---- Asriel ----
		&"sword_swipe":
			_melee(e, dir, e.class_data.primary_range, e.class_data.primary_damage)
		&"blaster_fixed":
			_beam(e, dir, value, maxf(duration, 0.9), reach, false)
		&"falling_stars":
			_asriel_stars(e)
		_:
			pass

## Bot decision helper: does [param effect] make sense at this distance?
static func bot_fits(e, effect: StringName, reach: float, dist: float, on_target: bool) -> bool:
	var hurt: bool = e.current_hp < e.max_hp * 0.55
	match effect:
		&"bone_melee", &"knife", &"trident", &"sword_swipe":
			return dist <= reach + 1.5
		&"bone_shot", &"bone_shot_pierce", &"spear", &"vine", &"fireball":
			return dist <= maxf(reach, 6.0) * 0.95 and on_target
		&"bone_zone", &"spike_floor", &"fire_wall":
			return dist < 15.0
		&"fire_tunnel", &"falling_stars":
			return dist < 24.0
		&"blue_soul":
			return dist < 16.0
		&"save_load":
			return e.has_save or dist < 10.0
		&"judgement":
			return dist < 22.0 and on_target
		&"weapon_wheel":
			return dist <= 31.0 and on_target
		&"armor_wheel":
			return randf() < 0.35
		&"lv20", &"neo", &"omega":
			return true
		&"break":
			return dist < 20.0 and on_target
		&"trident_spin":
			return dist < 10.0
		&"chainsaw_dash":
			return dist > 3.0 and dist < 16.0
		&"healing_spin":
			return e.current_hp < e.max_hp * 0.7
		&"blaster_fixed", &"gaster_blaster", &"charged_beam":
			return dist < maxf(reach, 8.0) * 0.85 and on_target
		&"spear_flurry":
			return dist < 20.0 and on_target
		&"dash_slash":
			return dist > 3.0 and dist < reach + 2.0
		&"dash":
			return (not e.class_data.primary_is_projectile and dist > 4.0 and dist < reach + 4.0) or (hurt and dist < 12.0)
		&"teleport":
			return dist < 7.0 or hurt
		&"heal_pulse":
			return e.current_hp < e.max_hp * 0.7
		&"protective_shield":
			return hurt
		&"damage_boost", &"speed_boost":
			return dist < 18.0
		&"high_damage_shot":
			return dist < reach and on_target
		&"projectile_burst":
			return dist < minf(reach, 24.0) and on_target
	return dist < maxf(reach, 2.0)

# ------------------------------------------------------------------ helpers

static func _safe_dir(e, dir: Vector3) -> Vector3:
	if dir.length() < 0.01:
		return -e.global_basis.z
	return dir.normalized()

static func _spread(dir: Vector3, degrees: float) -> Vector3:
	return dir.rotated(Vector3.UP, deg_to_rad(degrees))

static func _shot_scene(e):
	var scene = e.class_data.primary_projectile_scene
	if scene == null:
		scene = load("res://scenes/projectiles/basic_projectile.tscn")
	return scene

static func _shoot(e, dir: Vector3, speed: float, dmg: float, reach: float,
		scale: float = 1.0, hit_kind: StringName = &"", hit_value: float = 0.0,
		pierce: int = 0) -> Node:
	return _shoot_scene(e, _shot_scene(e), dir, speed, dmg, reach, scale, hit_kind, hit_value, pierce)

static func _shoot_scene(e, scene, dir: Vector3, speed: float, dmg: float, reach: float,
		scale: float = 1.0, hit_kind: StringName = &"", hit_value: float = 0.0,
		pierce: int = 0) -> Node:
	if scene == null:
		return null
	var origin: Vector3 = e.global_position + Vector3.UP * 1.25
	var p = e._launch_projectile(scene, origin + dir * 0.7, dir, speed,
		dmg * e.attack_multiplier(), reach, e.class_data.get("projectile_color"), scale)
	if p != null:
		p.hit_effect = hit_kind
		p.hit_effect_value = hit_value
		if pierce > 0:
			p.pierce_count = pierce
	return p

static func _melee(e, dir: Vector3, reach: float, dmg: float,
		hit_kind: StringName = &"", hit_value: float = 0.0) -> int:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.01:
		flat = -e.global_basis.z
	flat = flat.normalized()
	return e.melee_sweep(flat, reach, dmg * e.attack_multiplier(), false, hit_kind, hit_value)

static func _teleport(e, dir: Vector3, distance: float) -> void:
	var from: Vector3 = e.global_position + Vector3.UP * 1.0
	var to: Vector3 = from + dir * distance
	var space = e.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = LAYER_WORLD
	q.exclude = [e.get_rid()]
	var hit: Dictionary = space.intersect_ray(q)
	if not hit.is_empty():
		to = hit.position - dir * 0.8
	SoulFX.ring(e, e.global_position + Vector3.UP * 0.1, e.class_data.soul_color, 1.5)
	e.global_position = _ground_point(e, to)
	e.velocity = Vector3.ZERO
	SoulFX.ring(e, e.global_position + Vector3.UP * 0.1, e.class_data.soul_color, 1.5)

static func _ground_point(e, at: Vector3) -> Vector3:
	if e == null or not e.is_inside_tree():
		return at
	var space = e.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 1.5, at - Vector3.UP * 20.0)
	q.collision_mask = LAYER_WORLD
	q.exclude = [e.get_rid()]
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		return at
	return hit.position + Vector3.UP * 0.05

static func _clamp_point(e, point: Vector3, max_dist: float) -> Vector3:
	var from: Vector3 = e.global_position + Vector3.UP
	var off: Vector3 = point - from
	off.y = 0.0
	if off.length() < 0.01:
		return from
	if off.length() > max_dist:
		return from + off.normalized() * max_dist
	return point

static func _place_zone(e, at: Vector3, dps: float, duration: float, radius: float) -> void:
	e.place_zone(_ground_point(e, at), dps, duration, radius)

static func _spikes(e, dir: Vector3, point: Vector3, count: int, dps: float,
		duration: float, radius: float) -> void:
	var start: Vector3 = e.global_position
	var end: Vector3 = _clamp_point(e, point, 18.0)
	var span: Vector3 = end - start
	span.y = 0.0
	if span.length() < 1.0:
		span = dir * 10.0
	for i in count:
		_place_zone(e, start + span * (float(i + 1) / float(count)), dps, duration, radius)

static func _zones_across(e, center: Vector3, dir: Vector3, count: int, spacing: float,
		dps: float, duration: float, radius: float) -> void:
	var right := dir.cross(Vector3.UP)
	if right.length() < 0.01:
		right = Vector3.RIGHT
	right = right.normalized()
	for i in count:
		var offset := (float(i) - float(count - 1) * 0.5) * spacing
		_place_zone(e, center + right * offset, dps, duration, radius)

static func _fire_tunnel(e, dir: Vector3, dps: float, duration: float) -> void:
	var start: Vector3 = e.global_position
	for i in 10:
		_place_zone(e, start + dir * (2.0 + float(i) * 1.9), dps, duration, 2.1)

static func _beam(e, dir: Vector3, dps: float, duration: float, reach: float, follow: bool) -> void:
	var scene = load("res://scenes/projectiles/charged_beam.tscn")
	if scene == null:
		return
	var beam = scene.instantiate()
	var tint = e.class_data.get("projectile_color")
	if tint is Color and tint.a > 0.0:
		beam.beam_color = tint
	if follow:
		beam.follow = e
	e._spawn_node_at(beam, e.global_position + Vector3.UP * 1.25)
	var up := Vector3.UP
	if absf(dir.normalized().dot(Vector3.UP)) > 0.99:
		up = Vector3.RIGHT
	beam.look_at(beam.global_position + dir, up)
	beam.call_deferred("initialize", dps * e.attack_multiplier(), duration, reach, e)

static func _high_damage_shot(e, dir: Vector3, dmg: float, reach: float) -> void:
	var scene = e.class_data.special_projectile_scene
	if scene == null:
		scene = load("res://scenes/projectiles/high_damage_projectile.tscn")
	_shoot_scene(e, scene, dir, 80.0, dmg, reach, 1.6)

static func _entities_in_radius(e, at: Vector3, radius: float) -> Array:
	var out := []
	if e == null or not e.is_inside_tree():
		return out
	var space = e.get_world_3d().direct_space_state
	var q := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = maxf(radius, 0.5)
	q.shape = sphere
	q.transform = Transform3D(Basis.IDENTITY, at)
	q.collision_mask = LAYER_ENTITY_HITBOX
	q.collide_with_areas = true
	q.collide_with_bodies = false
	for r in space.intersect_shape(q, 32):
		var area = r.collider
		var ent = area.get_parent() if area != null else null
		if ent == null or ent == e:
			continue
		if ent.get("is_dead") == null or ent.is_dead:
			continue
		if e.is_friend(ent):
			continue
		out.append(ent)
	return out

static func _living_enemies(e) -> Array:
	var out := []
	var gm = _gm(e)
	if gm == null:
		return out
	for ent in gm.all_entities:
		if ent != e and is_instance_valid(ent) and ent.get("is_dead") != null and not ent.is_dead:
			if e.is_friend(ent):
				continue
			out.append(ent)
	return out

# ------------------------------------------------------------------ kits

## Papyrus: melee bone (generic _melee), piercing bone, blue SOUL slam.

## Chara: save a spot, load back to it later.
static func _chara_save_load(e) -> void:
	if e.has_save:
		SoulFX.ring(e, e.global_position + Vector3.UP * 0.1, Color(1.0, 0.1, 0.15, 1.0), 1.8)
		e.global_position = _ground_point(e, e.save_position)
		e.velocity = Vector3.ZERO
		e.invuln_timer = maxf(e.invuln_timer, 0.5)
		e.has_save = false
		SoulFX.ring(e, e.global_position + Vector3.UP * 0.1, Color(1.0, 0.1, 0.15, 1.0), 1.8)
		if e.is_local_player:
			_ui_message(e, "* You returned to your SAVE.")
	else:
		e.save_position = e.global_position
		e.has_save = true
		SoulFX.ring(e, e.global_position + Vector3.UP * 0.1, Color(1.0, 0.9, 0.2, 1.0), 2.0)
		if e.is_local_player:
			_ui_message(e, "* You SAVED here. Press M2 again to LOAD.")

## Chara: 9999. The victim gets one skill check; failing it costs 99% of HP.
static func _chara_judgement(e, point: Vector3, target) -> void:
	var victim = target
	if victim == null or not is_instance_valid(victim) or victim.is_dead:
		var best := 6.0
		for ent in _living_enemies(e):
			var d: float = ent.global_position.distance_to(point)
			if d < best:
				best = d
				victim = ent
	if victim == null or not is_instance_valid(victim) or victim == e:
		return
	var lv := float(e.snowball_lv)
	var width := clampf(0.26 - 0.006 * lv, 0.12, 0.26)
	var pass_dmg: float = victim.max_hp * clampf(0.15 + 0.015 * lv, 0.15, 0.45)
	victim.start_skill_check(&"judgement", 1, width, e, pass_dmg, victim.max_hp * 0.99, 0.0)
	SoulFX.ring(e, victim.global_position + Vector3.UP * 0.1, Color(1.0, 0.1, 0.15, 1.0), 3.0)
	if e.is_local_player:
		_ui_message(e, "* 9999!")

## Frisk: swings the equipped weapon (chosen from the weapon wheel with M1).
static func _frisk_weapons(e, dir: Vector3) -> void:
	var weapons: Array = e.kit_state.get("weapons", [])
	if weapons.is_empty():
		return
	var idx: int = clampi(int(e.kit_state.get("weapon_index", 0)), 0, weapons.size() - 1)
	# Bots pick the shortest weapon that reaches their target.
	if not e.is_local_player and e.get("target") != null:
		idx = _frisk_weapon_for_distance(weapons, e.global_position.distance_to(e.target.global_position))
		e.kit_state["weapon_index"] = idx
	var w: Dictionary = weapons[idx]
	var dmg: float = float(w.get("damage", 10.0)) * e.attack_multiplier()
	if bool(w.get("ranged", false)):
		_shoot(e, dir, 72.0, dmg, float(w.get("reach", 26.0)), 1.0)
	else:
		var kind: StringName = &"burn" if w.has("burn") else &""
		_melee(e, dir, float(w.get("reach", 2.6)), dmg, kind, float(w.get("burn", 0.0)))
	if e.is_local_player:
		_ui_message(e, "* You used the %s." % String(w.get("name", "weapon")))
		e.spawn_cast_ring(Color(0.75, 0.9, 1.0, 1.0), 1.6)

## Bots pick the shortest-reaching weapon that still covers the distance.
static func _frisk_weapon_for_distance(weapons: Array, dist: float) -> int:
	var best := 0
	var best_reach := 999.0
	for i in weapons.size():
		var w: Dictionary = weapons[i]
		var reach: float = float(w.get("reach", 2.6))
		if dist <= reach + 1.0 and reach < best_reach:
			best = i
			best_reach = reach
	return best

## Frisk: applies the equipped armour passive (chosen from the armour wheel).
static func _frisk_armor(e) -> void:
	var armors: Array = e.kit_state.get("armors", [])
	if armors.is_empty():
		return
	var idx: int = clampi(int(e.kit_state.get("armor_index", 0)), 0, armors.size() - 1)
	if not e.is_local_player:
		idx = randi() % armors.size()
		e.kit_state["armor_index"] = idx
	match idx:
		0:
			if e.is_local_player:
				_ui_message(e, "* Armor: Bandage. (regeneration)")
		1:
			if e.is_local_player:
				_ui_message(e, "* Armor: Stained Apron. (less damage taken)")
		2:
			e.apply_shield(25.0, 0.0)
			if e.is_local_player:
				_ui_message(e, "* Armor: Heart Locket. (+25 shield)")
	e.spawn_cast_ring(Color(0.4, 1.0, 0.5, 1.0), 2.0)

## Toriel: a three-ball fan that sets targets burning.
static func _fireball(e, dir: Vector3, reach: float) -> void:
	var count: int = maxi(int(e.class_data.primary_pellets), 1)
	var fan: float = e.class_data.primary_spread_degrees
	var burn: float = e.class_data.param("burn_dps", 4.0)
	for i in count:
		var t: float = 0.0 if count == 1 else (float(i) / float(count - 1)) - 0.5
		_shoot(e, dir.rotated(Vector3.UP, deg_to_rad(fan) * t * 2.0),
			e.class_data.primary_projectile_speed, e.class_data.primary_damage, reach, 1.7, &"burn", burn)

## Undyne: a flurry the victim has to block with a skill check.
static func _undyne_flurry(e, target) -> void:
	if target == null or not is_instance_valid(target) or target.is_dead:
		return
	var hits := int(e.class_data.param("flurry_hits", 5.0))
	var per: float = e.class_data.param("flurry_damage", 20.0)
	target.start_skill_check(&"spear_flurry", hits, 0.26, e, 0.0, 0.0, per)
	var victim = target
	for i in hits:
		if not is_instance_valid(e) or not is_instance_valid(victim) or victim.is_dead:
			return
		SoulFX.ring(e, victim.global_position + Vector3.UP * 0.1, Color(0.3, 0.85, 1.0, 1.0), 1.4)
		await e.get_tree().create_timer(0.42).timeout

## Asgore: shatter one random ability's cooldown on the target.
static func _asgore_break(e, point: Vector3, target) -> void:
	var victim = target
	if victim == null or not is_instance_valid(victim) or victim.is_dead:
		var best := 8.0
		for ent in _living_enemies(e):
			var d: float = ent.global_position.distance_to(point)
			if d < best:
				best = d
				victim = ent
	if victim == null or not is_instance_valid(victim) or victim == e:
		return
	victim.apply_break(e.class_data.param("break_time", 10.0))
	SoulFX.ring(e, victim.global_position + Vector3.UP * 0.1, Color(1.0, 0.45, 0.15, 1.0), 2.4)
	if e.is_local_player:
		_ui_message(e, "* BREAK! Their ability is shattered.")

## Flowey: seven SOULs become Omega Flowey.
static func _flowey_omega(e) -> void:
	var need := int(e.class_data.param("souls_needed", 7.0))
	if e.souls < need:
		if e.is_local_player:
			_ui_message(e, "* You need %d SOULs. (%d/%d)" % [need, e.souls, need])
		return
	e.souls = 0
	e.omega_damage = 0.0
	e.kit_state["wheel_index"] = 0
	e.heal_silent(e.max_hp)
	_start_form(e, &"omega", e.class_data.param("omega_time", 25.0))
	e.spawn_cast_ring(Color(1.0, 0.95, 0.35, 1.0), 4.0)
	if e.is_local_player:
		_ui_message(e, "* OMEGA FLOWEY. The wheel turns.")

## Omega Flowey's ultimate: casts the SOUL attack picked from the wheel.
static func _flowey_wheel(e, dir: Vector3, point: Vector3, target) -> void:
	var idx: int = clampi(int(e.kit_state.get("wheel_index", 0)), 0, FLOWEY_WHEEL.size() - 1)
	# Bots have no picker, so they keep cycling through the SOUL attacks.
	if not e.is_local_player:
		idx = (idx + 1) % FLOWEY_WHEEL.size()
		e.kit_state["wheel_index"] = idx
	var effect: StringName = FLOWEY_WHEEL[idx]
	match effect:
		&"vine_barrage":
			for i in 9:
				var t: float = 0.0 if i == 0 else (float(i) / 8.0) - 0.5
				_shoot(e, dir.rotated(Vector3.UP, deg_to_rad(70.0) * t), 55.0, 10.0, 40.0,
					1.0, &"root", 1.2)
		&"soul_wheel":
			for i in 14:
				var angle := TAU * float(i) / 14.0
				_shoot(e, Vector3(sin(angle), 0.0, cos(angle)), 40.0, 8.0, 30.0, 1.1)
		&"soul_blaster":				_beam(e, dir, 75.0, 0.9, 40.0, true)
		&"soul_slam":
			var at: Vector3 = _clamp_point(e, point, 14.0)
			for ent in _entities_in_radius(e, at, 5.0):
				ent.take_damage(40.0 * e.attack_multiplier(), e)
			SoulFX.ring(e, at + Vector3.UP * 0.1, Color(1.0, 0.3, 0.3, 1.0), 5.0)
	if e.is_local_player:
		_ui_message(e, "* %s" % String(FLOWEY_WHEEL_NAMES[idx]))

## Asriel: the whole map gets bombarded with falling stars.
static func _asriel_stars(e) -> void:
	if e == null or not e.is_inside_tree():
		return
	var gm = _gm(e)
	var bounds := AABB(e.global_position - Vector3(45.0, 30.0, 45.0), Vector3(90.0, 60.0, 90.0))
	if gm != null:
		bounds = gm.map_bounds
	var count := int(e.class_data.param("star_count", 18.0))
	var dmg: float = e.class_data.param("star_damage", 26.0) * e.attack_multiplier()
	var radius: float = e.class_data.param("star_radius", 4.0)
	var enemies := _living_enemies(e)
	for i in count:
		if not is_instance_valid(e) or not e.is_inside_tree():
			return
		var at := Vector3(
			randf_range(bounds.position.x + 5.0, bounds.end.x - 5.0),
			e.global_position.y,
			randf_range(bounds.position.z + 5.0, bounds.end.z - 5.0))
		if not enemies.is_empty() and randf() < 0.65:
			var mark = enemies.pick_random()
			if is_instance_valid(mark):
				at = mark.global_position + Vector3(randf_range(-5.0, 5.0), 0.0, randf_range(-5.0, 5.0))
		SoulFX.ring(e, at + Vector3.UP * 0.1, Color(1.0, 0.95, 0.5, 1.0), radius)
		await e.get_tree().create_timer(0.4).timeout
		if not is_instance_valid(e):
			return
		for ent in _entities_in_radius(e, at, radius):
			ent.take_damage(dmg, e)
