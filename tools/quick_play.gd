extends Node
## Map Tools > Test play: starts a match straight away on the map that is open
## in the editor, in the chosen mode, with the chosen fighter and bots. Reads
## user://quick_play.json (written by the Map Tools panel).

func _ready() -> void:
	var cfg := {}
	if FileAccess.file_exists("user://quick_play.json"):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://quick_play.json"))
		if parsed is Dictionary:
			cfg = parsed
	var scene := String(cfg.get("scene", ""))
	if scene == "" or not ResourceLoader.exists(scene):
		push_error("[QuickPlay] no map to play. Use Map Tools > Test play from the editor.")
		get_tree().quit()
		return
	GameManager.arena_scene_path = scene
	Settings.game_mode = StringName(String(cfg.get("mode", "deathmatch")))
	Settings.bot_count = int(cfg.get("bots", 5))
	await get_tree().process_frame
	var fighter = GameManager.get_class_data(String(cfg.get("fighter", "Frisk")))
	if fighter == null:
		fighter = GameManager.get_class_data("Frisk")
	GameManager.start_match(fighter)
