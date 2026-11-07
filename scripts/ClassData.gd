extends Resource
class_name ClassData

## PS1-style low-poly character model, baked into a rigid-part rig at load.
## Leave null for a class that only has [member rigged_model] (every fighter
## converted from PMX does) — the entity renders no rigid body then.
@export var model: PS1Model

## Rigged alternative to [member model]: a scene with a Skeleton3D and an
## AnimationPlayer, such as Sans's Armature.glb. Takes priority when set.
@export var rigged_model: PackedScene

## Height in metres to scale [member rigged_model] to. 0 leaves it as authored.
@export var rigged_height: float = 1.8

## Alternate bodies for transformations: form name ("undying", "neo",
## "omega") -> a rigged PackedScene, or the name of a stand-in recipe in
## scripts/anim/temp_rig.gd (&"mettaton_neo", &"omega_flowey"), which builds a
## primitive body in code. A form with neither keeps the base body and falls
## back to [member form_tints].
@export var form_models: Dictionary = {}

## Height in metres for each form's body. Forms without an entry keep
## [member rigged_height].
@export var form_heights: Dictionary = {}

## Tint per form (same keys as [member form_models]). Used on the form's own
## model, or on the base body for a form that has no model yet, so the change
## still reads on screen.
@export var form_tints: Dictionary = {}

## Yaw (degrees) applied so the rigged model faces Godot's forward (-Z).
@export var rigged_yaw_degrees: float = 0.0

## Playback rate multiplier for the rigged model's clips. The imported
## animations are authored slowly, so 2x reads better at these move speeds.
@export var rigged_anim_speed: float = 2.0

## Game clip name -> animation name inside [member rigged_model]. Clips a model
## doesn't ship fall back to procedural reactions (hurt, death) or are skipped.
@export var clip_map: Dictionary = {}

## Built-in stand-in model (see scripts/anim/temp_models.gd), used when the
## class has neither [member rigged_model] nor [member model] - or when that
## asset is missing. "papyrus", "toriel", "undyne"...
@export var temp_model_id: StringName = &""

## Tint applied to the character model.
@export var model_tint: Color = Color(1, 1, 1, 1)

## Base stats
@export var max_hp: float = 100.0
@export var move_speed: float = 8.0
@export var jump_velocity: float = 12.0
@export var gravity_scale: float = 1.0

## Primary Attack
@export var primary_attack_name: StringName = "Primary"
## What the primary actually does when it is not just "melee or a projectile":
## bone_shot, bone_melee, knife, weapon_wheel, fireball, spear, trident,
## chainsaw_dash, vine, sword_swipe. Empty falls back to
## [member primary_is_projectile].
@export var primary_effect_type: StringName = &""
@export var primary_damage: float = 25.0
@export var primary_cooldown: float = 0.5
@export var primary_range: float = 3.0
@export var primary_is_projectile: bool = false
@export var primary_projectile_speed: float = 50.0
@export var primary_projectile_scene: PackedScene
@export var primary_ammo: int = -1  # -1 = infinite
@export var primary_spread_degrees: float = 0.0
@export var primary_hitscan: bool = false
## Projectiles per shot. >1 fires an even fan across primary_spread_degrees
## (Toriel's fire, Flowey's pellets).
@export var primary_pellets: int = 1
## Colour of this fighter's projectiles (alpha 0 keeps the scene's own).
@export var projectile_color: Color = Color(0, 0, 0, 0)
## Size multiplier for this fighter's projectiles.
@export var projectile_scale: float = 1.0
## Optional 3D model this fighter's shots fly as (a spear, a bone, a fireball).
## Leave empty to keep the plain glowing sphere.
@export var projectile_model: PackedScene
## Metres the model is stretched to along its longest axis (0 = as authored).
@export var projectile_model_length: float = 1.5
## Optional 3D model for melee swings (Chara's knife, Frisk's Real Knife).
@export var melee_model: PackedScene
## Metres the swing model is stretched to along its longest axis (0 = authored).
@export var melee_model_length: float = 0.0
## Procedural stand-in (see scripts/ItemPlaceholders.gd) used when no
## [member melee_model] ships: "trident" for Asgore.
@export var melee_style: StringName = &""
## Colour of this fighter's damage zones (alpha 0 = bone white).
@export var zone_color: Color = Color(0, 0, 0, 0)

## Secondary Ability
@export var secondary_name: StringName = "Secondary"
@export var secondary_cooldown: float = 8.0
@export var secondary_duration: float = 0.0  # 0 = instant
@export var secondary_effect_type: StringName = "dash"  # dash, dash_slash, teleport, heal_pulse, bone_zone, projectile_burst, speed_boost
@export var secondary_range: float = 10.0
@export var secondary_effect_value: float = 0.0  # damage, heal amount, dash distance, etc.
@export var secondary_projectile_scene: PackedScene

## Special/Ultimate
@export var special_name: StringName = "Special"
@export var special_cooldown: float = 30.0
@export var special_duration: float = 5.0
@export var special_effect_type: StringName = "damage_boost"  # damage_boost, charged_beam, high_damage_shot, protective_shield, bone_zone, projectile_burst, speed_boost
@export var special_effect_value: float = 0.0
@export var special_range: float = 20.0
@export var special_projectile_scene: PackedScene
@export var special_charge_time: float = 0.0  # for charged abilities
## For "projectile_burst" abilities: shots per burst and fan width (degrees).
## The burst uses the effect_value as damage per shot and range as reach.
@export var burst_count: int = 7
@export var burst_fan_degrees: float = 50.0

## Visuals
@export var class_color: Color = Color.WHITE
@export var character_model: PackedScene
@export var viewmodel_model: PackedScene

## Audio
@export var primary_sound: AudioStream
@export var secondary_sound: AudioStream
@export var special_sound: AudioStream
@export var hit_sound: AudioStream
@export var death_sound: AudioStream

## Identification
@export var class_display_name: StringName = "Unknown"
@export var class_description: String = ""
@export var class_icon: Texture2D

## The fighter's ability kit, which drives the passive mechanics (Sans's
## dodge, Chara's snowball, Undyne's Undying phase, Mettaton's views,
## Flowey's souls...). See scripts/CombatKit.gd. Empty means no kit and the
## generic effect types only.
@export var kit: StringName = &""
## Per-kit tuning numbers, read with [method param]. Keys are documented per
## kit in scripts/CombatKit.gd.
@export var kit_params: Dictionary = {}

## A tuning number from [member kit_params], or [param fallback] when the key
## is missing or not a number.
func param(key: String, fallback: float = 0.0) -> float:
	if kit_params.has(key):
		var v = kit_params[key]
		if v is float or v is int:
			return float(v)
	return fallback

## Roster placement. [member universe] is the world the fighter comes from
## ("Undertale", "Deltarune", ...). A fighter from an alternate universe sets
## [member au_name] too ("Underswap", "Underfell", ...) and is listed under
## "Alternate Universes" instead of its home world. Dropping a new .tres in
## res://resources/classes/ (any subfolder) is all it takes to add one.
@export var universe: StringName = &"Undertale"
@export var au_name: StringName = &""
## Colour of this fighter's SOUL: the heart on the HUD and the card accent.
@export var soul_color: Color = Color(1.0, 0.0, 0.0, 1.0)

const GROUP_AU: StringName = &"Alternate Universes"

## The roster section this fighter is listed under.
func get_group() -> StringName:
	return GROUP_AU if au_name != &"" else universe

## "Sans" or "Sans (Underswap)".
func get_full_name() -> String:
	if au_name != &"":
		return "%s (%s)" % [class_display_name, au_name]
	return String(class_display_name)

func _validate_property(property: Dictionary) -> void:
	pass

func get_primary_cooldown() -> float:
	return primary_cooldown

func get_secondary_cooldown() -> float:
	return secondary_cooldown

func get_special_cooldown() -> float:
	return special_cooldown