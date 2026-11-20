extends RefCounted
class_name SpriteFX

## Undertale's own effect art, cut from the rip sheets in
## replacementassets/sprites (see assets/PLACEHOLDERS.md for what each piece is).
##
## Everything here is a single camera-facing Sprite3D that fades out and frees
## itself, so a hit costs one quad instead of a mesh tree, and it uses the
## game's real pixels instead of a code-drawn shape.

## White four-point burst: a hit landing.
const HIT_SPARK := "res://assets/sprites/attackeffects/attackeffects_047.png"
## The big star-burst: heavy blows and a spear being pulled out of a wall.
const HIT_SPARK_BIG := "res://assets/sprites/attackeffects/attackeffects_078.png"
## The red streak Undertale draws along a knife swing.
const SLASH := "res://assets/sprites/attackeffects/attackeffects_048.png"
## The human SOUL (20x16), the same art the menus use as a cursor.
const SOUL := "res://assets/ui/souls/red.png"

static func texture(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D

## Current scene, so effects spawned from a bare position have a parent.
static func _scene() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).current_scene
	return null

## A camera-facing sprite of [param path]'s pixels, [param metres] tall, with
## [param region] cutting a piece out of it (whole texture when empty). It is
## NOT added to the tree: the caller places it, so shatter can keep pieces of one
## effect under a single root.
static func sprite_node(path: String, metres: float, tint: Color = Color.WHITE,
		region: Rect2 = Rect2()) -> Sprite3D:
	var tex := texture(path)
	if tex == null:
		return null
	var s := Sprite3D.new()
	s.texture = tex
	var height := float(tex.get_height())
	if region.size != Vector2.ZERO:
		s.region_enabled = true
		s.region_rect = region
		height = region.size.y
	s.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	s.shaded = false
	s.transparent = true
	# Crisp Undertale pixels: no filtering, no mip blur.
	s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	s.pixel_size = metres / maxf(height, 1.0)
	s.modulate = tint
	s.add_to_group(&"transient_fx")
	return s

## [method sprite_node] added to the current scene at [param pos].
static func sprite(path: String, pos: Vector3, metres: float, tint: Color = Color.WHITE,
		region: Rect2 = Rect2()) -> Sprite3D:
	var scene := _scene()
	if scene == null:
		return null
	var s := sprite_node(path, metres, tint, region)
	if s == null:
		return null
	scene.add_child(s)
	s.global_position = pos
	return s

## Fades [param s] out over [param life] seconds while it drifts [param rise]
## metres upward, then frees it. Safe to call with null.
static func fade(s: Sprite3D, life: float, rise: float = 0.0) -> void:
	if s == null:
		return
	var tw := s.create_tween()
	if is_zero_approx(rise):
		tw.tween_interval(life)
	else:
		tw.tween_property(s, "global_position", s.global_position + Vector3.UP * rise, life)
	tw.parallel().tween_property(s, "modulate:a", 0.0, life)
	tw.tween_callback(s.queue_free)

## A hit landing: Undertale's four-point spark, the big star burst for heavy
## blows, tinted toward the fighter's SOUL colour.
static func hit_spark(pos: Vector3, tint: Color = Color.WHITE, big: bool = false) -> void:
	var s := sprite(HIT_SPARK_BIG if big else HIT_SPARK, pos, 1.1 if big else 0.6, tint)
	fade(s, 0.3 if big else 0.2, 0.3)

## The streak along a melee swing.
static func slash(pos: Vector3, tint: Color = Color.WHITE) -> void:
	fade(sprite(SLASH, pos, 1.6, tint), 0.18, 0.2)
