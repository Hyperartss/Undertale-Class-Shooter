extends Node
class_name SettingsClass

## Player options and the last match setup, saved to user://settings.cfg.
## Autoloaded as "Settings". Everything that reads an option reads it from here,
## and apply() pushes the ones that live elsewhere (mouse sensitivity, volume,
## window mode) into the engine.

const PATH := "user://settings.cfg"

enum Difficulty { EASY, NORMAL, HARD }
const DIFFICULTY_NAMES: Array[String] = ["EASY", "NORMAL", "HARD"]

## --- options ---
var player_name: String = "HUMAN"
var mouse_sensitivity: float = 0.002
var invert_y: bool = false
var fov: float = 90.0
var master_volume: float = 0.8
var music_volume: float = 0.6
var sfx_volume: float = 0.9
var fullscreen: bool = false
var show_fps: bool = false
var third_person: bool = true
var screen_shake: bool = true
## CRT look over the menus (scripts/MenuScreenFX.gd).
var menu_crt: bool = true

## --- match setup (remembered between sessions) ---
var map_id: StringName = &"ruins"
## deathmatch / capture_points / payload.
var game_mode: StringName = &"deathmatch"
var bot_count: int = 5
var bot_difficulty: int = Difficulty.NORMAL
var kill_limit: int = 15
var time_limit_minutes: int = 10

## --- online (scripts/net/Net.gd) ---
var net_address: String = "127.0.0.1"
var net_port: int = 24680
## The fighter picked in the online lobby (display name; empty = random).
var net_class: String = ""

signal changed

func _ready() -> void:
	load_settings()
	apply()

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	player_name = String(cfg.get_value("player", "name", player_name)).substr(0, 12)
	mouse_sensitivity = float(cfg.get_value("controls", "mouse_sensitivity", mouse_sensitivity))
	invert_y = bool(cfg.get_value("controls", "invert_y", invert_y))
	fov = float(cfg.get_value("video", "fov", fov))
	fullscreen = bool(cfg.get_value("video", "fullscreen", fullscreen))
	show_fps = bool(cfg.get_value("video", "show_fps", show_fps))
	third_person = bool(cfg.get_value("video", "third_person", third_person))
	screen_shake = bool(cfg.get_value("video", "screen_shake", screen_shake))
	menu_crt = bool(cfg.get_value("video", "menu_crt", menu_crt))
	master_volume = float(cfg.get_value("audio", "master", master_volume))
	music_volume = float(cfg.get_value("audio", "music", music_volume))
	sfx_volume = float(cfg.get_value("audio", "sfx", sfx_volume))
	map_id = StringName(cfg.get_value("match", "map", String(map_id)))
	game_mode = StringName(cfg.get_value("match", "mode", String(game_mode)))
	bot_count = int(cfg.get_value("match", "bots", bot_count))
	bot_difficulty = int(cfg.get_value("match", "difficulty", bot_difficulty))
	kill_limit = int(cfg.get_value("match", "kill_limit", kill_limit))
	time_limit_minutes = int(cfg.get_value("match", "time_limit", time_limit_minutes))
	net_address = String(cfg.get_value("online", "address", net_address))
	net_port = int(cfg.get_value("online", "port", net_port))
	net_class = String(cfg.get_value("online", "fighter", net_class))
	_clamp_all()

func save_settings() -> void:
	_clamp_all()
	var cfg := ConfigFile.new()
	cfg.set_value("player", "name", player_name)
	cfg.set_value("controls", "mouse_sensitivity", mouse_sensitivity)
	cfg.set_value("controls", "invert_y", invert_y)
	cfg.set_value("video", "fov", fov)
	cfg.set_value("video", "fullscreen", fullscreen)
	cfg.set_value("video", "show_fps", show_fps)
	cfg.set_value("video", "third_person", third_person)
	cfg.set_value("video", "screen_shake", screen_shake)
	cfg.set_value("video", "menu_crt", menu_crt)
	cfg.set_value("audio", "master", master_volume)
	cfg.set_value("audio", "music", music_volume)
	cfg.set_value("audio", "sfx", sfx_volume)
	cfg.set_value("match", "map", String(map_id))
	cfg.set_value("match", "mode", String(game_mode))
	cfg.set_value("match", "bots", bot_count)
	cfg.set_value("match", "difficulty", bot_difficulty)
	cfg.set_value("match", "kill_limit", kill_limit)
	cfg.set_value("match", "time_limit", time_limit_minutes)
	cfg.set_value("online", "address", net_address)
	cfg.set_value("online", "port", net_port)
	cfg.set_value("online", "fighter", net_class)
	cfg.save(PATH)

func _clamp_all() -> void:
	player_name = player_name.strip_edges().to_upper()
	if player_name.is_empty():
		player_name = "HUMAN"
	mouse_sensitivity = clampf(mouse_sensitivity, 0.0005, 0.01)
	fov = clampf(fov, 60.0, 120.0)
	master_volume = clampf(master_volume, 0.0, 1.0)
	music_volume = clampf(music_volume, 0.0, 1.0)
	sfx_volume = clampf(sfx_volume, 0.0, 1.0)
	bot_count = clampi(bot_count, 0, 11)
	bot_difficulty = clampi(bot_difficulty, 0, 2)
	if game_mode != &"capture_points" and game_mode != &"payload":
		game_mode = &"deathmatch"
	kill_limit = clampi(kill_limit, 5, 50)
	time_limit_minutes = clampi(time_limit_minutes, 3, 30)
	net_port = clampi(net_port, 1024, 65535)
	net_address = net_address.strip_edges()

## Pushes options into the engine and the other autoloads.
func apply() -> void:
	_clamp_all()
	InputManager.mouse_sensitivity = mouse_sensitivity
	InputManager.invert_y = invert_y
	var master := AudioServer.get_bus_index(&"Master")
	if master >= 0:
		AudioServer.set_bus_volume_db(master, linear_to_db(maxf(master_volume, 0.0001)))
		AudioServer.set_bus_mute(master, master_volume <= 0.001)
	AudioManager.set_volumes(music_volume, sfx_volume)
	# Window mode only matters with a real display; headless runs skip it.
	if DisplayServer.get_name() != "headless":
		var want := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != want and not (want == DisplayServer.WINDOW_MODE_WINDOWED \
				and DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MAXIMIZED):
			DisplayServer.window_set_mode(want)
	changed.emit()

func difficulty_name(level: int = -1) -> String:
	if level < 0:
		level = bot_difficulty
	return DIFFICULTY_NAMES[clampi(level, 0, 2)]
