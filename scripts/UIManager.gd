extends Node
class_name UIManagerClass

## Owns every screen: menus are swapped in and out as current_menu; the HUD
## and the overlays (pause, options, respawn, results) sit on top of a match.

## UI Scene paths
@export var main_menu_scene_path: String = "res://scenes/ui/main_menu.tscn"
@export var match_setup_scene_path: String = "res://scenes/ui/match_setup.tscn"
@export var class_select_scene_path: String = "res://scenes/ui/class_select.tscn"
@export var options_scene_path: String = "res://scenes/ui/options_menu.tscn"
@export var hud_scene_path: String = "res://scenes/ui/hud.tscn"
@export var respawn_scene_path: String = "res://scenes/ui/respawn_screen.tscn"
@export var results_scene_path: String = "res://scenes/ui/results_screen.tscn"
@export var pause_menu_scene_path: String = "res://scenes/ui/pause_menu.tscn"

var current_hud: Node = null
var current_menu: Node = null
var _overlays: Array[Node] = []
var _pause_menu: Node = null
## Overlays (pause, options, respawn, results, the mid-match picker) get their
## own layer above the HUD (layer 1). They are screen-space UI, and anything
## left in canvas layer 0 is run through the match's UndertaleLook shader - the
## pause menu used to come out with ink outlines for exactly that reason.
const OVERLAY_LAYER := 2
var _overlay_layer: CanvasLayer = null

const MenuScreenFX := preload("res://scripts/MenuScreenFX.gd")

func _ready() -> void:
	# Menus keep working while the match is paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	# The CRT look over every menu; off while a match runs (the arena has its
	# own UndertaleLook and the HUD must stay crisp).
	MenuScreenFX.install(self)

func _process(_delta: float) -> void:
	MenuScreenFX.set_enabled(self, Settings.menu_crt and not GameManager.is_match_running())

func _swap_menu(path: String) -> Node:
	_clear_current_menu()
	var scene = load(path)
	if scene:
		current_menu = scene.instantiate()
		add_child(current_menu)
	return current_menu

func show_main_menu() -> void:
	_swap_menu(main_menu_scene_path)

func show_match_setup() -> void:
	_swap_menu(match_setup_scene_path)

func show_class_select() -> void:
	_swap_menu(class_select_scene_path)

## The mid-match fighter picker (dead, or alone): the roster over the frozen
## match, so the respawn countdown waits for the pick.
func show_class_select_picker() -> void:
	var scene = load(class_select_scene_path)
	if scene == null:
		return
	var ui = scene.instantiate()
	ui.set(&"mid_match", true)
	_add_overlay(ui)
	_picker = ui
	InputManager.set_mouse_capture(false)
	# Online the match cannot stop for one player.
	if not Net.is_online():
		get_tree().paused = true

## Options open as their own screen from the title, or over the pause menu.
func show_options(over_pause: bool = false) -> Node:
	var scene = load(options_scene_path)
	if scene == null:
		return null
	var ui = scene.instantiate()
	ui.set(&"opened_from_pause", over_pause)
	if over_pause:
		_add_overlay(ui)
	else:
		_clear_current_menu()
		current_menu = ui
		add_child(ui)
	return ui

func show_hud() -> void:
	if current_hud:
		current_hud.queue_free()
	var scene = load(hud_scene_path)
	if scene:
		current_hud = scene.instantiate()
		add_child(current_hud)

func hide_hud() -> void:
	if current_hud:
		current_hud.queue_free()
		current_hud = null

## The CanvasLayer the overlays live in, created on first use.
func _overlay_host() -> CanvasLayer:
	if _overlay_layer == null or not is_instance_valid(_overlay_layer):
		_overlay_layer = CanvasLayer.new()
		_overlay_layer.name = "Overlays"
		_overlay_layer.layer = OVERLAY_LAYER
		add_child(_overlay_layer)
	return _overlay_layer

func _add_overlay(node: Node) -> void:
	_overlays.append(node)
	node.tree_exited.connect(func() -> void: _overlays.erase(node))
	_overlay_host().add_child(node)

## Frees the pause/options/respawn/results overlays (match teardown).
func close_overlays() -> void:
	for n in _overlays.duplicate():
		if is_instance_valid(n):
			n.queue_free()
	_overlays.clear()
	_pause_menu = null
	if get_tree() != null:
		get_tree().paused = false

func show_respawn_screen(respawn_time: float) -> void:
	var scene = load(respawn_scene_path)
	if scene:
		var respawn_ui = scene.instantiate()
		respawn_ui.call_deferred("start_countdown", respawn_time)
		_add_overlay(respawn_ui)

func show_results_screen(scoreboard: Dictionary, winner_id: int) -> void:
	_close_pause()
	var scene = load(results_scene_path)
	if scene:
		var results_ui = scene.instantiate()
		results_ui.call_deferred("set_data", scoreboard, winner_id)
		_add_overlay(results_ui)

func show_pause_menu() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		return
	var scene = load(pause_menu_scene_path)
	if scene:
		_pause_menu = scene.instantiate()
		_add_overlay(_pause_menu)
		InputManager.set_mouse_capture(false)
		if not Net.is_online():
			get_tree().paused = true

func hide_pause_menu() -> void:
	_pause_menu = null
	get_tree().paused = false
	if GameManager.is_match_running():
		InputManager.set_mouse_capture(true)

func _close_pause() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.queue_free()
	_pause_menu = null
	get_tree().paused = false

func is_paused() -> bool:
	return _pause_menu != null and is_instance_valid(_pause_menu)

var _picker: Node = null

## A menu is open over the match (online the match keeps running under it,
## so the player's controls switch off instead).
func menu_open() -> bool:
	return is_paused() or (_picker != null and is_instance_valid(_picker))

func show_multiplayer() -> void:
	_swap_menu("res://scenes/ui/multiplayer_menu.tscn")

## True when an open overlay has [param key] set to [param value]. The pause
## menu uses it to let Escape close the options before the pause itself.
func has_overlay_with(key: StringName, value: Variant) -> bool:
	for n in _overlays:
		if is_instance_valid(n) and n.get(key) == value:
			return true
	return false

# ------------------------------------------------------------ HUD relays

func _hud_call(method: StringName, args: Array = []) -> void:
	if current_hud and is_instance_valid(current_hud) and current_hud.has_method(method):
		current_hud.callv(method, args)

func update_hud_health(current: float, max: float) -> void:
	_hud_call(&"update_health", [current, max])

func update_hud_cooldowns(primary_cd: float, primary_max: float, secondary_cd: float, secondary_max: float, special_cd: float, special_max: float) -> void:
	_hud_call(&"update_cooldowns", [primary_cd, primary_max, secondary_cd, secondary_max, special_cd, special_max])

func update_hud_ammo(current: int, max: int) -> void:
	_hud_call(&"update_ammo", [current, max])

func update_hud_scoreboard(scoreboard: Dictionary) -> void:
	_hud_call(&"update_scoreboard", [scoreboard])

func update_hud_kill_feed(killer_name: String, victim_name: String, weapon_name: String) -> void:
	_hud_call(&"add_kill_feed", [killer_name, victim_name, weapon_name])

func show_damage_indicator(direction: Vector3) -> void:
	_hud_call(&"show_damage_indicator", [direction])

func show_heal_effect(amount: float) -> void:
	_hud_call(&"show_heal_effect", [amount])

func show_hitmarker(kill: bool = false) -> void:
	_hud_call(&"show_hitmarker", [kill])

func show_item_message(text: String) -> void:
	_hud_call(&"show_message", [text])

func on_local_player_hurt(amount: float, max_hp: float) -> void:
	var ratio := amount / maxf(max_hp, 1.0)
	_hud_call(&"flash_hurt", [ratio])
	var p = GameManager.local_player
	if p != null and is_instance_valid(p) and p.has_method(&"add_shake"):
		p.add_shake(clampf(ratio * 3.0, 0.15, 0.8))
	# A heavy hit gets its own clip (assets/sounds/ui_heavy.wav).
	AudioManager.blip("heavy" if ratio >= 0.3 else "hurt", -12.0)

## Undertale's red damage numbers, floating above whoever you hit.
func show_damage_number(world_pos: Vector3, amount: float) -> void:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return
	var label := Label3D.new()
	label.text = str(int(round(amount)))
	label.font = preload("res://scripts/ui/ut_style.gd").font()
	label.font_size = 72
	label.outline_size = 12
	label.modulate = Color(1.0, 0.15, 0.15, 1.0)
	label.outline_modulate = Color(0, 0, 0, 1)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = true
	label.pixel_size = 0.0006
	label.add_to_group(&"transient_fx")
	tree.current_scene.add_child(label)
	label.global_position = world_pos + Vector3(randf_range(-0.3, 0.3), 0, randf_range(-0.3, 0.3))
	var tw := label.create_tween()
	tw.tween_property(label, "global_position:y", label.global_position.y + 0.9, 0.7) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(label, "modulate:a", 0.0, 0.7).set_delay(0.3)
	tw.tween_callback(label.queue_free)
	_hud_call(&"show_hitmarker", [false])
	AudioManager.blip("hit", -16.0)

func _clear_current_menu() -> void:
	if current_menu != null and is_instance_valid(current_menu):
		current_menu.queue_free()
	current_menu = null
