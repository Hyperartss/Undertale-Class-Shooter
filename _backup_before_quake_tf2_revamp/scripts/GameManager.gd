extends Node
class_name GameManagerClass

const MapList := preload("res://scripts/map_list.gd")
const MatchModeScript := preload("res://scripts/MatchMode.gd")

## Team ids. -1 is free-for-all (deathmatch).
const TEAM_BLUE := 0
const TEAM_RED := 1
const TEAM_NAMES: Array[String] = ["BLUE", "RED"]

## Match configuration. start_match() refreshes these from Settings (the match
## setup screen), so the values here are only the fallbacks tests start from.
## An empty arena_scene_path means "use the map chosen in Settings".
@export var arena_scene_path: String = ""
@export var target_kills: int = 15
@export var match_time_seconds: int = 600  # 10 minutes
@export var respawn_time: float = 3.0
@export var bot_count: int = 5
@export var default_camera_third_person: bool = true
## deathmatch / capture_points / payload, refreshed from Settings.
var game_mode: StringName = &"deathmatch"
## 0 = easy, 1 = normal, 2 = hard (see Settings.Difficulty).
var bot_difficulty: int = 1

## Objective controller for the current match (see scripts/MatchMode.gd). Null
## in menus and while a deathmatch is being set up. Untyped on purpose: see the
## parse-order conventions in README.md.
var mode = null
## Team scores for the objective modes; index 0 is BLUE, 1 RED.
var team_scores: Array[int] = [0, 0]
## Winning team of the last match, or -2 when nobody won / not a team mode.
var winning_team: int = -2

## The loaded map, its play bounds (anything outside is put back on a spawn).
var current_arena: Node3D = null
var map_bounds: AABB = AABB(Vector3(-29, -10, -29), Vector3(58, 18, 58))
var current_map_name: String = ""
var _match_timer: Timer = null

## Game state
enum MatchState { MAIN_MENU, CLASS_SELECT, MATCH_RUNNING, MATCH_ENDED, RESULTS }
var current_state: MatchState = MatchState.MAIN_MENU

## Players and entities
var local_player: CharacterBody3D = null
var all_entities: Array[CharacterBody3D] = []
var spawn_points: Array[Node3D] = []
var scoreboard: Dictionary = {}  # entity_id -> {kills, deaths, class_name}

## Class data references
@export var available_classes: Array = []

## Signals
signal match_started
signal match_ended(winner_id: int)
signal entity_spawned(entity: CharacterBody3D)
signal entity_died(victim_id: int, killer_id: int)
signal score_updated(entity_id: int, kills: int, deaths: int)
signal state_changed(new_state: MatchState)
signal team_score_updated(blue: int, red: int)
signal objective_message(text: String, color: Color)

func _ready() -> void:
	_load_class_data()
	
## Where fighter definitions live. Every ClassData .tres under here (any depth)
## joins the roster, so adding a Deltarune or AU character is just a new file.
const CLASS_DIR := "res://resources/classes"
## Roster sections in display order; anything else follows in first-seen order.
const GROUP_ORDER: Array[StringName] = [&"Undertale", &"Deltarune", &"Alternate Universes"]
## Loaded first so the core cast keeps a stable order.
const CORE_CLASS_PATHS: Array[String] = [
	"res://resources/classes/chara.tres",
	"res://resources/classes/sans.tres",
	"res://resources/classes/papyrus.tres",
	"res://resources/classes/frisk.tres",
	"res://resources/classes/toriel.tres",
	"res://resources/classes/undyne.tres",
	"res://resources/classes/asgore.tres",
	"res://resources/classes/mettaton.tres",
	"res://resources/classes/flowey.tres",
	"res://resources/classes/asriel.tres",
]

func _load_class_data() -> void:
	available_classes.clear()
	var paths: Array[String] = []
	for p in CORE_CLASS_PATHS:
		paths.append(p)
	for p in _scan_class_files(CLASS_DIR):
		if not paths.has(p):
			paths.append(p)

	for path in paths:
		var class_data = load(path)
		if class_data is ClassData:
			available_classes.append(class_data)
		else:
			push_error("Failed to load class: %s" % path)

## Recursively lists fighter resources under [param dir_path]. Exported builds
## rename resources to "*.tres.remap", so that suffix is stripped.
func _scan_class_files(dir_path: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if dir.current_is_dir():
			if not entry.begins_with("."):
				out.append_array(_scan_class_files(dir_path.path_join(entry)))
		else:
			var file := entry.trim_suffix(".remap")
			if file.ends_with(".tres") or file.ends_with(".res"):
				out.append(dir_path.path_join(file))
		entry = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out

## Roster sections that have at least one fighter, in display order.
func get_universes() -> Array[StringName]:
	var present: Array[StringName] = []
	for cd in available_classes:
		var group: StringName = cd.get_group()
		if not present.has(group):
			present.append(group)
	var ordered: Array[StringName] = []
	for group in GROUP_ORDER:
		if present.has(group):
			ordered.append(group)
	for group in present:
		if not ordered.has(group):
			ordered.append(group)
	return ordered

## Every fighter listed under [param group] (see [method get_universes]).
func get_classes_in_universe(group: StringName) -> Array:
	var out := []
	for cd in available_classes:
		if cd.get_group() == group:
			out.append(cd)
	return out

func get_class_data(selected_class_name: StringName):
	for class_data in available_classes:
		if class_data.class_display_name == selected_class_name:
			return class_data
	return available_classes[0] if available_classes.size() > 0 else null

## Pulls the match setup chosen on the menus out of Settings.
func _apply_match_settings() -> void:
	var settings = get_node_or_null(^"/root/Settings")
	if settings == null:
		return
	target_kills = settings.kill_limit
	match_time_seconds = settings.time_limit_minutes * 60
	bot_count = settings.bot_count
	bot_difficulty = settings.bot_difficulty
	game_mode = StringName(settings.game_mode)

func is_team_mode() -> bool:
	return game_mode != &"deathmatch"

func get_team_score(team: int) -> int:
	if team < 0 or team >= team_scores.size():
		return 0
	return team_scores[team]

func add_team_score(team: int, amount: int) -> void:
	if team < 0 or team >= team_scores.size():
		return
	team_scores[team] += amount
	emit_signal("team_score_updated", team_scores[TEAM_BLUE], team_scores[TEAM_RED])

func get_team_name(team: int) -> String:
	if team < 0 or team >= TEAM_NAMES.size():
		return "-"
	return TEAM_NAMES[team]

## A short Undertale-style line in the centre of the HUD (objective changes).
func announce(text: String, color: Color = Color.WHITE) -> void:
	emit_signal("objective_message", text, color)

## Creates the mode controller for a fresh match and builds its objective.
func _setup_mode() -> void:
	if mode != null and is_instance_valid(mode):
		mode.queue_free()
	mode = MatchModeScript.new()
	mode.name = "MatchMode"
	mode.configure(game_mode, self)
	get_tree().current_scene.add_child(mode)
	# setup() waits for the navmesh internally; callers don't need to await it.
	mode.setup()

func _process(delta: float) -> void:
	if current_state != MatchState.MATCH_RUNNING or mode == null or not is_instance_valid(mode):
		return
	mode.tick(delta)

## The scene to load: an explicit arena_scene_path wins, otherwise the map
## picked in Settings.
func get_selected_map_scene() -> String:
	if not arena_scene_path.is_empty():
		return arena_scene_path
	var settings = get_node_or_null(^"/root/Settings")
	var id: StringName = settings.map_id if settings != null else &"ruins"
	return MapList.get_map(id)["scene"]

func start_match(selected_class) -> void:
	_apply_match_settings()
	current_state = MatchState.MATCH_RUNNING
	team_scores = [0, 0]
	winning_team = -2
	emit_signal("state_changed", current_state)
	emit_signal("team_score_updated", 0, 0)

	await _ensure_arena()

	if spawn_points.is_empty():
		push_error("No spawn points available - cannot start match.")
		current_state = MatchState.CLASS_SELECT
		emit_signal("state_changed", current_state)
		return

	_setup_mode()
	_spawn_local_player(selected_class)
	_spawn_bots()
	_start_match_timer()

	emit_signal("match_started")

## Loads the arena scene into the current scene if it isn't already there,
## and waits for it to register its spawn points with us.
func _ensure_arena() -> void:
	if current_arena != null and is_instance_valid(current_arena):
		return

	var path := get_selected_map_scene()
	var packed = load(path)
	if not packed:
		push_error("Failed to load arena scene: ", path)
		return

	var arena = packed.instantiate()
	arena.name = "Arena"
	current_arena = arena
	get_tree().current_scene.add_child(arena)

	# arena.gd registers spawn points in its own _ready(), which needs one frame.
	await get_tree().process_frame
	await get_tree().process_frame

## Full teardown of a running match (used by Rematch / return-to-menu).
func _clear_entities() -> void:
	for entity in all_entities:
		if is_instance_valid(entity):
			entity.queue_free()
	all_entities.clear()
	local_player = null
	scoreboard.clear()
	if mode != null and is_instance_valid(mode):
		mode.queue_free()
	mode = null
	team_scores = [0, 0]
	winning_team = -2
	if current_arena != null and is_instance_valid(current_arena):
		current_arena.queue_free()
	current_arena = null
	if _match_timer != null and is_instance_valid(_match_timer):
		_match_timer.queue_free()
	_match_timer = null
	spawn_points.clear()
	# Stray projectiles, zones and beams from the old match.
	for group in [&"transient_fx"]:
		for n in get_tree().get_nodes_in_group(group):
			n.queue_free()
	UIManager.hide_hud()
	UIManager.close_overlays()

func _spawn_local_player(class_data) -> void:
	var spawn_point = pick_spawn_point(null)
	if not spawn_point:
		push_error("No spawn points available!")
		return
	
	var player_scene = load("res://scenes/entities/player.tscn")
	var player = player_scene.instantiate() as CharacterBody3D
	player.name = "LocalPlayer"

	# Must be in the tree before setting global_position.
	get_tree().current_scene.add_child(player)
	player.global_position = spawn_point.global_position
	# The player body never rotates (the camera rig and model carry the yaw),
	# so the spawn's facing becomes the starting look direction instead.
	player.set(&"spawn_yaw", spawn_point.global_rotation.y)
	# The human is always on BLUE (the attackers, in payload).
	player.set(&"team", TEAM_BLUE if is_team_mode() else -1)
	var settings = get_node_or_null(^"/root/Settings")
	player.display_name = settings.player_name if settings != null else "YOU"

	# Initialize player with class data (needs @onready vars resolved).
	player.call_deferred("initialize", class_data, true)
	local_player = player
	all_entities.append(player)
	
	_init_scoreboard_entry(player, class_data)
	emit_signal("entity_spawned", player)

func _spawn_bots() -> void:
	var bot_scene = load("res://scenes/entities/bot.tscn")
	# Deal fighters out of a shuffled deck so a lobby gets variety instead of
	# three Sanses; reshuffle once the whole roster has been used.
	var deck: Array = []
	var name_counts: Dictionary = {}
	# Alternate teams so the lobby is balanced: RED gets the odd bot, BLUE the
	# even ones, which pairs with the human on BLUE.
	var next_team := TEAM_RED
	
	for i in range(bot_count):
		if deck.is_empty():
			deck = available_classes.duplicate()
			deck.shuffle()
		var class_data = deck.pop_back()
		var spawn_point = pick_spawn_point(null)
		if not spawn_point:
			continue
		
		var bot = bot_scene.instantiate() as CharacterBody3D
		bot.name = "Bot_%d" % i
		var base_name := String(class_data.class_display_name).to_upper()
		name_counts[base_name] = int(name_counts.get(base_name, 0)) + 1
		bot.display_name = base_name if name_counts[base_name] == 1 else "%s %d" % [base_name, name_counts[base_name]]

		get_tree().current_scene.add_child(bot)
		bot.global_position = spawn_point.global_position
		bot.rotation.y = spawn_point.global_rotation.y
		bot.team = next_team if is_team_mode() else -1
		next_team = TEAM_RED if next_team == TEAM_BLUE else TEAM_BLUE

		bot.call_deferred("initialize", class_data, false)
		all_entities.append(bot)
		_init_scoreboard_entry(bot, class_data)
		emit_signal("entity_spawned", bot)

## Picks a spawn point for [param for_entity], Quake-style: spawns far from
## every living opponent score best, and one of the best few is chosen at random
## so respawns aren't predictable. Returns null if the arena isn't loaded.
func pick_spawn_point(for_entity = null) -> Node3D:
	if spawn_points.is_empty():
		return null
	var others: Array = []
	for e in all_entities:
		if is_instance_valid(e) and e != for_entity and not e.is_dead:
			others.append(e.global_position)
	if others.is_empty():
		return spawn_points.pick_random()
	var scored: Array = []
	for sp in spawn_points:
		var nearest := INF
		for p in others:
			nearest = minf(nearest, sp.global_position.distance_to(p))
		scored.append([nearest, sp])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	var pool := mini(3, scored.size())
	return scored[randi() % pool][1]

func _get_random_spawn_point() -> Node3D:
	if spawn_points.is_empty():
		return null
	return spawn_points.pick_random()

func _init_scoreboard_entry(entity: CharacterBody3D, class_data) -> void:
	var id = entity.get_instance_id()
	scoreboard[id] = {
		"kills": 0,
		"deaths": 0,
		"team": int(entity.get("team")),
		"class_name": class_data.class_display_name,
		"name": String(entity.get("display_name")) if entity.get("display_name") else String(entity.name),
		"color": class_data.soul_color,
		"entity": entity
	}

func register_spawn_points(points) -> void:
	spawn_points.clear()
	for point in points:
		if point is Node3D:
			spawn_points.append(point)

## Called by arena.gd when a map finishes loading.
func register_map(arena) -> void:
	if arena == null:
		return
	current_arena = arena
	if arena.has_method(&"get_bounds"):
		map_bounds = arena.get_bounds()
	current_map_name = String(arena.get("map_name")) if arena.get("map_name") else ""

## Display name for a scoreboard entry or entity id.
func get_entity_name(entity_id: int) -> String:
	if scoreboard.has(entity_id):
		return String(scoreboard[entity_id].get("name", "???"))
	return "???"

func on_entity_death(victim, killer = null) -> void:
	# Both references are untyped on purpose: a delayed projectile can report a
	# killer that was already freed, and a freed object cannot satisfy a typed
	# parameter. Sanitize before touching the scoreboard.
	if not is_instance_valid(victim):
		return
	if not is_instance_valid(killer):
		killer = null
	var victim_id = victim.get_instance_id()
	var killer_id = killer.get_instance_id() if killer != null else -1
	if not scoreboard.has(victim_id):
		return
	
	scoreboard[victim_id].deaths += 1
	var counted_kill: bool = killer_id != -1 and killer_id != victim_id and scoreboard.has(killer_id)
	if counted_kill:
		scoreboard[killer_id].kills += 1
	
	emit_signal("entity_died", victim_id, killer_id)
	if counted_kill:
		_check_win_condition(killer_id)
	emit_signal("score_updated", victim_id, scoreboard[victim_id].kills, scoreboard[victim_id].deaths)
	if killer_id != -1:
		emit_signal("score_updated", killer_id, scoreboard[killer_id].kills, scoreboard[killer_id].deaths)
	
	# Schedule respawn for non-local entities (bots)
	if victim != local_player:
		call_deferred("_respawn_entity", victim)
	else:
		# Local player respawns via UI
		UIManager.show_respawn_screen(respawn_time)

func _respawn_entity(entity: CharacterBody3D) -> void:
	await get_tree().create_timer(respawn_time).timeout
	if not is_instance_valid(entity):
		return
	
	if current_state != MatchState.MATCH_RUNNING:
		return
	var spawn_point = pick_spawn_point(entity)
	if spawn_point:
		entity.global_position = spawn_point.global_position
		entity.rotation.y = spawn_point.global_rotation.y
		entity.velocity = Vector3.ZERO
	entity.call("respawn")

func _check_win_condition(killer_id: int) -> void:
	if current_state != MatchState.MATCH_RUNNING:
		return
	# Objective modes are won by the objective, not by the kill race.
	if is_team_mode():
		return
	if scoreboard[killer_id].kills >= target_kills:
		end_match(killer_id)

func _start_match_timer() -> void:
	if _match_timer != null and is_instance_valid(_match_timer):
		_match_timer.queue_free()
	var timer = Timer.new()
	timer.name = "MatchTimer"
	timer.wait_time = match_time_seconds
	timer.one_shot = true
	timer.timeout.connect(_on_match_time_expired.bind())
	get_tree().current_scene.add_child(timer)
	timer.start()
	_match_timer = timer

## Seconds left in the match, or 0 when no match is running.
func get_time_left() -> float:
	if _match_timer == null or not is_instance_valid(_match_timer):
		return 0.0
	return _match_timer.time_left

func _on_match_time_expired() -> void:
	if current_state != MatchState.MATCH_RUNNING:
		return
	if is_team_mode() and mode != null and is_instance_valid(mode):
		end_match_for_team(mode._timeout_winner())
		return
	var winner_id = -1
	var max_kills = 0
	for id in scoreboard:
		if scoreboard[id].kills > max_kills:
			max_kills = scoreboard[id].kills
			winner_id = id
	end_match(winner_id)

## Ends the match with a team winner (objective modes). Picks a scoreboard
## entity on that team so the existing results screen has someone to name.
func end_match_for_team(team: int) -> void:
	if current_state != MatchState.MATCH_RUNNING:
		return
	winning_team = team
	var winner_id := -1
	if team >= 0:
		var local_team := int(local_player.get("team")) if is_instance_valid(local_player) else -1
		if local_team == team and is_instance_valid(local_player):
			winner_id = local_player.get_instance_id()
		else:
			for id in scoreboard:
				var e = scoreboard[id].get("entity")
				if is_instance_valid(e) and int(e.get("team")) == team:
					winner_id = id
					break
	end_match(winner_id)

func end_match(winner_id: int) -> void:
	if current_state != MatchState.MATCH_RUNNING:
		return
	current_state = MatchState.RESULTS
	emit_signal("state_changed", current_state)
	emit_signal("match_ended", winner_id)
	
	# Show results screen
	UIManager.show_results_screen(scoreboard, winner_id)

func return_to_main_menu() -> void:
	current_state = MatchState.MAIN_MENU
	emit_signal("state_changed", current_state)
	_clear_entities()
	get_tree().paused = false
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")

## Starts a fresh match with the same class, tearing down the previous one first.
func rematch() -> void:
	if local_player == null or not is_instance_valid(local_player):
		return
	var previous_class = local_player.class_data
	_clear_entities()
	start_match(previous_class)

## Bots ask the mode where to go when they have no target. Null in deathmatch.
func get_bot_objective(entity) -> Variant:
	if mode == null or not is_instance_valid(mode) or not is_team_mode():
		return null
	if not mode.has_method("get_bot_objective"):
		return null
	return mode.get_bot_objective(entity)

## How hard bots hit the human player, by difficulty. Bots hit each other
## at full strength.
func get_bot_damage_scale() -> float:
	return [0.5, 0.75, 1.0][clampi(bot_difficulty, 0, 2)]

func get_scoreboard() -> Dictionary:
	return scoreboard

func get_local_player() -> CharacterBody3D:
	return local_player

func is_match_running() -> bool:
	return current_state == MatchState.MATCH_RUNNING