extends Node
class_name GameManagerClass

const MapList := preload("res://scripts/map_list.gd")
const BiomeLook := preload("res://scripts/BiomeLook.gd")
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
## A big centre-screen call-out: the countdown, FIGHT!, OVERTIME, first blood.
signal banner(text: String, color: Color, hold: float)

## Seconds of countdown before a match goes live. Everyone can move (a Quake
## warm-up) but nobody can attack or be hurt until it reaches zero.
@export var prematch_seconds: float = 4.0
var prematch_left: float = 0.0
## True once the clock has run out but the match is still undecided (TF2).
var overtime: bool = false
const OVERTIME_CAP: float = 120.0
var _overtime_left: float = 0.0
var _first_blood: bool = false
var _intro_banner: String = ""
var _time_calls: Array[int] = []
const UT_YELLOW := Color(1.0, 1.0, 0.0, 1.0)
const UT_RED := Color(1.0, 0.25, 0.25, 1.0)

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

func show_banner(text: String, color: Color = Color.WHITE, hold: float = 1.2) -> void:
	emit_signal("banner", text, color, hold)

## False during the pre-match countdown: attacks and damage are switched off.
func is_combat_live() -> bool:
	return prematch_left <= 0.0

func _process(delta: float) -> void:
	if current_state != MatchState.MATCH_RUNNING:
		return
	# Online client: the clock, the countdown and the objective are the host's.
	if Net.is_client():
		return
	if prematch_left > 0.0:
		_tick_prematch(delta)
		return
	if mode != null and is_instance_valid(mode):
		mode.tick(delta)
	if current_state != MatchState.MATCH_RUNNING:
		return
	_tick_time_calls()
	if overtime:
		_overtime_left -= delta
		if _overtime_left <= 0.0 or not _wants_overtime():
			_finish_on_time()

func _tick_prematch(delta: float) -> void:
	var before := int(ceil(prematch_left))
	prematch_left -= delta
	if _intro_banner != "" and prematch_left < prematch_seconds - 0.3:
		show_banner(_intro_banner, UT_YELLOW, 0.55)
		_intro_banner = ""
	if prematch_left <= 0.0:
		prematch_left = 0.0
		_start_match_timer()
		show_banner("* FIGHT!", UT_YELLOW, 1.0)
		AudioManager.blip("kill", -8.0)
		for e in all_entities:
			if is_instance_valid(e) and e.has_method(&"end_spawn_protection"):
				e.invuln_timer = 1.0
	elif int(ceil(prematch_left)) != before:
		show_banner(str(int(ceil(prematch_left))), Color.WHITE, 0.8)
		AudioManager.blip("type", -10.0)

## "60 seconds remain" and friends, once each.
func _tick_time_calls() -> void:
	if overtime or _match_timer == null or not is_instance_valid(_match_timer):
		return
	var left := _match_timer.time_left
	for mark in [60, 30, 10]:
		if left <= float(mark) and left > float(mark) - 1.0 and not _time_calls.has(mark) \
				and match_time_seconds > mark:
			_time_calls.append(mark)
			announce("* %d seconds remain." % mark, UT_YELLOW if mark > 10 else UT_RED)

## Adds time to the running match clock (payload checkpoints).
func add_match_time(seconds: float) -> void:
	if _match_timer == null or not is_instance_valid(_match_timer) or overtime:
		return
	_match_timer.start(_match_timer.time_left + seconds)
	_time_calls.clear()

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

	overtime = false
	_overtime_left = 0.0
	_first_blood = false
	_time_calls.clear()
	# Team modes use a slightly longer respawn so a won fight buys ground.
	respawn_time = 5.0 if is_team_mode() else 3.0

	_setup_mode()
	_spawn_local_player(selected_class)
	# Online: every friend in the lobby gets a fighter too.
	if Net.is_host():
		for id in Net.players:
			if id != 1:
				spawn_remote_player(id)
	_spawn_bots()
	prematch_left = maxf(prematch_seconds, 0.0)
	if prematch_left > 0.0:
		# Shown a beat later by _tick_prematch(): the HUD does not exist yet.
		var title := current_map_name.to_upper() if current_map_name != "" else "BATTLE"
		_intro_banner = "* %s\n* %s" % [title, mode.mode_title()]
	else:
		_start_match_timer()

	AudioManager.blip("loadbattle", -6.0)
	AudioManager.play_music("res://assets/sounds/music/match.ogg", -8.0)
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
	# Biome sky, sun, fog and SSAO/SSIL, applied here so every map (including
	# custom ones) is lit without editing the generated scenes.
	BiomeLook.apply(arena, BiomeLook.id_for_path(path))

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
	overtime = false
	prematch_left = 0.0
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

## The fighter chosen while dead, worn on the next life.
var pending_class = null

## Swapping fighters is offered on death (the respawn screen) and whenever the
## lobby is empty - just you, nobody and no bots left to fight.
func can_change_class() -> bool:
	var lp = local_player
	if lp == null or not is_instance_valid(lp) or not is_match_running():
		return false
	return bool(lp.get("is_dead")) or is_alone()

func is_alone() -> bool:
	for e in all_entities:
		if e != local_player and is_instance_valid(e) and not bool(e.get("is_dead")):
			return false
	return true

## The roster picker's answer: dead means "next life", alive means "now".
func choose_class_for_this_match(class_data) -> void:
	if class_data == null or not can_change_class():
		return
	if Net.is_client():
		Net.send_cmd("class", [String(class_data.class_display_name)])
		return
	var lp = local_player
	if lp != null and is_instance_valid(lp) and not bool(lp.get("is_dead")):
		pending_class = null
		_apply_class_to_local_player(class_data)
	else:
		pending_class = class_data

## Called by the local player right before it respawns.
func apply_pending_class() -> void:
	if pending_class == null:
		return
	var next_class = pending_class
	pending_class = null
	_apply_class_to_local_player(next_class)

## Re-builds the local player as another fighter. Same node, so the HUD, the
## camera rig and the scoreboard entry all stay bound to it; the model, body
## size, hitbox, kit and cooldowns follow the new class.
func _apply_class_to_local_player(class_data) -> void:
	var lp = local_player
	if lp == null or not is_instance_valid(lp):
		return
	lp.call(&"initialize", class_data, true)
	lp.call(&"refresh_body_size")
	var entry = scoreboard.get(lp.get_instance_id())
	if entry != null:
		entry["class_name"] = class_data.class_display_name
		entry["color"] = class_data.soul_color
	var hud = UIManager.current_hud
	if hud != null and is_instance_valid(hud):
		hud.call(&"refresh_class")
	Net.on_reclass(lp, class_data)
	announce("* You are now %s." % class_data.class_display_name, class_data.soul_color)

func _spawn_local_player(class_data) -> void:
	var start_team := TEAM_BLUE
	if Net.is_host():
		start_team = int(Net.team_plan().get(1, TEAM_BLUE))
	var spawn_point = pick_spawn_point(null, start_team if is_team_mode() else -1)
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
	# The human is always on BLUE (the attackers, in payload) - offline. Online
	# the lobby's team plan decides.
	var my_team := TEAM_BLUE
	if Net.is_host():
		my_team = int(Net.team_plan().get(1, TEAM_BLUE))
	player.set(&"team", my_team if is_team_mode() else -1)
	var settings = get_node_or_null(^"/root/Settings")
	player.display_name = settings.player_name if settings != null else "YOU"

	# Initialize player with class data (needs @onready vars resolved).
	player.call_deferred("initialize", class_data, true)
	local_player = player
	all_entities.append(player)
	
	_init_scoreboard_entry(player, class_data)
	Net.register_entity(player, class_data, "human")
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
	# Online the humans may already sit on both sides: deal each bot to the
	# smaller team instead of strictly alternating.
	var counts := [0, 0]
	for e in all_entities:
		var t := int(e.get("team")) if is_instance_valid(e) else -1
		if t == TEAM_BLUE or t == TEAM_RED:
			counts[t] += 1
	
	for i in range(bot_count):
		if Net.is_online():
			next_team = TEAM_RED if counts[TEAM_RED] <= counts[TEAM_BLUE] else TEAM_BLUE
			counts[next_team] += 1
		if deck.is_empty():
			deck = available_classes.duplicate()
			deck.shuffle()
		var class_data = deck.pop_back()
		var spawn_point = pick_spawn_point(null, next_team if is_team_mode() else -1)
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
		Net.register_entity(bot, class_data, "bot")
		emit_signal("entity_spawned", bot)

## Picks a spawn point for [param for_entity], Quake-style: spawns far from
## every living opponent score best, and one of the best few is chosen at random
## so respawns aren't predictable. In team modes the choice is limited to the
## team's own end of the map (see _team_spawn_pool). Returns null if the arena
## isn't loaded.
func pick_spawn_point(for_entity = null, team: int = -1) -> Node3D:
	if spawn_points.is_empty():
		return null
	if for_entity != null and is_instance_valid(for_entity) and for_entity.get("team") != null:
		team = int(for_entity.get("team"))
	var pool: Array = _team_spawn_pool(team)
	var others: Array = []
	for e in all_entities:
		if not is_instance_valid(e) or e == for_entity or e.is_dead:
			continue
		# Only opponents push a spawn away; teammates are fine to appear beside.
		if team >= 0 and int(e.get("team")) == team:
			continue
		others.append(e.global_position)
	if others.is_empty():
		return pool.pick_random()
	var scored: Array = []
	for sp in pool:
		var nearest := INF
		for p in others:
			nearest = minf(nearest, sp.global_position.distance_to(p))
		scored.append([nearest, sp])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	var take := mini(3, scored.size())
	return scored[randi() % take][1]

## Spawns the map tagged for [param team] ("blue" / "red" metadata), or []
## when the map has no tags. In Payload the tags also carry a stage:
##   BLUE uses its furthest-forward room that is open (stage <= checkpoints
##   taken); RED uses its furthest-forward room still in play (stage >=
##   checkpoints taken), so both sides move up the map with the cart.
func _tagged_spawn_pool(team: int) -> Array:
	var tag := "blue" if team == TEAM_BLUE else "red"
	var mine: Array = []
	for sp in spawn_points:
		if is_instance_valid(sp) and String(sp.get_meta(&"team", "")) == tag:
			mine.append(sp)
	if mine.is_empty():
		return []
	var taken := 0
	if game_mode == &"payload" and mode != null and is_instance_valid(mode) and mode.has_method(&"checkpoints_taken"):
		taken = mode.checkpoints_taken()
	var best_stage := -1
	for sp in mine:
		var stage := int(sp.get_meta(&"stage", 0))
		if team == TEAM_BLUE:
			if stage <= taken and stage > best_stage:
				best_stage = stage
		else:
			if stage >= taken and (best_stage < 0 or stage < best_stage):
				best_stage = stage
	if best_stage < 0:
		return mine
	return mine.filter(func(sp): return int(sp.get_meta(&"stage", 0)) == best_stage)

func _long_axis() -> int:
	return 0 if map_bounds.size.x >= map_bounds.size.z else 2

## The spawn points a team may use. BLUE owns the low end of the map's long
## axis and RED the high end, which is also the way the payload travels (BLUE
## pushes low to high). In payload, BLUE's spawn moves up behind the cart as it
## advances, like TF2's forward spawns.
func _team_spawn_pool(team: int) -> Array:
	if not is_team_mode() or team < 0 or spawn_points.size() < 6:
		return spawn_points
	# Maps built for a team mode tag their spawn rooms; use those.
	var tagged := _tagged_spawn_pool(team)
	if not tagged.is_empty():
		return tagged
	var axis := _long_axis()
	var sorted: Array = spawn_points.duplicate()
	sorted.sort_custom(func(a, b): return a.global_position[axis] < b.global_position[axis])
	var n := maxi(3, int(ceil(sorted.size() * 0.26)))
	if team == TEAM_RED:
		return sorted.slice(sorted.size() - n)
	var pool: Array = sorted.slice(0, n)
	if game_mode == &"payload" and mode != null and is_instance_valid(mode) and mode.has_cart():
		var cart_v: float = mode.cart_position()[axis]
		var behind: Array = sorted.filter(func(sp): return sp.global_position[axis] < cart_v - 8.0)
		# Never hand BLUE the defenders' own spawn band.
		behind = behind.filter(func(sp): return sorted.find(sp) < sorted.size() - n)
		if behind.size() >= 3:
			pool = behind.slice(maxi(0, behind.size() - n))
	return pool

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
		"entity": entity,
		"streak": 0,
		"best_streak": 0,
		# victim id -> kills on them since they last killed us (domination)
		"dom": {},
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
	_track_streaks(victim_id, killer_id if counted_kill else -1)
	
	emit_signal("entity_died", victim_id, killer_id)
	if counted_kill:
		_check_win_condition(killer_id)
	emit_signal("score_updated", victim_id, scoreboard[victim_id].kills, scoreboard[victim_id].deaths)
	if killer_id != -1:
		emit_signal("score_updated", killer_id, scoreboard[killer_id].kills, scoreboard[killer_id].deaths)
	
	# Schedule respawn for non-local entities (bots). A remote human comes back
	# from their own respawn screen; the late timer is only a safety net.
	if victim != local_player and int(victim.get("net_peer")) != 0:
		call_deferred("_respawn_entity", victim, respawn_time + 4.0)
	elif victim != local_player:
		call_deferred("_respawn_entity", victim)
	else:
		# Local player respawns via UI
		UIManager.show_respawn_screen(respawn_time)

## Kill streaks, first blood, domination and revenge: TF2's call-outs, spoken
## in Undertale's voice.
func _track_streaks(victim_id: int, killer_id: int) -> void:
	var v: Dictionary = scoreboard[victim_id]
	var vname := String(v.get("name", "???"))
	var ended := int(v.get("streak", 0))
	v["streak"] = 0
	if killer_id == -1:
		return
	var k: Dictionary = scoreboard[killer_id]
	var kname := String(k.get("name", "???"))
	var kcol: Color = k.get("color", Color.WHITE)
	k["streak"] = int(k.get("streak", 0)) + 1
	var killer_entity = k.get("entity")
	if is_instance_valid(killer_entity) and killer_entity.has_method(&"on_scored_kill"):
		killer_entity.on_scored_kill()
	k["best_streak"] = maxi(int(k.get("best_streak", 0)), int(k["streak"]))
	if not _first_blood:
		_first_blood = true
		show_banner("* FIRST BLOOD\n* %s" % kname, UT_RED, 1.6)
	if ended >= 3:
		announce("* %s ended %s's streak of %d." % [kname, vname, ended], kcol)
	match int(k["streak"]):
		3:
			announce("* %s is on a streak. LOVE x3." % kname, kcol)
		5:
			announce("* %s can't be stopped. LOVE x5." % kname, kcol)
		8:
			announce("* %s. In this world, it's kill or be killed. (x8)" % kname, UT_RED)
		12:
			announce("* %s has reached LV 20 in spirit. (x12)" % kname, UT_RED)
	# Domination: three kills on the same fighter without an answer.
	var kd: Dictionary = k["dom"]
	var vd: Dictionary = v["dom"]
	if int(vd.get(killer_id, 0)) >= 3:
		announce("* %s got REVENGE on %s!" % [kname, vname], kcol)
	vd[killer_id] = 0
	kd[victim_id] = int(kd.get(victim_id, 0)) + 1
	if int(kd[victim_id]) == 3:
		announce("* %s is DOMINATING %s." % [kname, vname], kcol)

## True when [param killer_id] currently dominates [param victim_id].
func is_dominating(killer_id: int, victim_id: int) -> bool:
	if not scoreboard.has(killer_id):
		return false
	return int(scoreboard[killer_id]["dom"].get(victim_id, 0)) >= 3

func _respawn_entity(entity: CharacterBody3D, delay: float = -1.0) -> void:
	await get_tree().create_timer(respawn_time if delay < 0.0 else delay).timeout
	if not is_instance_valid(entity) or not bool(entity.get("is_dead")):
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

## Seconds left in the match, or 0 when no match is running. During the
## countdown the full match length is reported so the clock reads right.
func get_time_left() -> float:
	if Net.is_client():
		return _net_time_left
	if prematch_left > 0.0 and current_state == MatchState.MATCH_RUNNING:
		return float(match_time_seconds)
	if _match_timer == null or not is_instance_valid(_match_timer):
		return 0.0
	return _match_timer.time_left

func _on_match_time_expired() -> void:
	if current_state != MatchState.MATCH_RUNNING:
		return
	if _wants_overtime():
		overtime = true
		_overtime_left = OVERTIME_CAP
		show_banner("* OVERTIME!", UT_RED, 1.8)
		if is_team_mode():
			announce("* The clock is out, but the objective is still live.", UT_RED)
		else:
			announce("* SUDDEN DEATH. Next kill takes it.", UT_RED)
		return
	_finish_on_time()

## Should the match keep going past the clock? Team modes ask the objective
## (a cart being pushed, a tied or contested point); deathmatch goes to sudden
## death while the lead is shared.
func _wants_overtime() -> bool:
	if is_team_mode():
		return mode != null and is_instance_valid(mode) and mode.wants_overtime()
	var best := -1
	var leaders := 0
	for id in scoreboard:
		var kills: int = scoreboard[id].kills
		if kills > best:
			best = kills
			leaders = 1
		elif kills == best:
			leaders += 1
	return leaders > 1 and scoreboard.size() > 1

func _finish_on_time() -> void:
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
	overtime = false
	prematch_left = 0.0
	emit_signal("state_changed", current_state)
	emit_signal("match_ended", winner_id)
	_winners_taunt(winner_id)
	
	# Show results screen
	UIManager.show_results_screen(scoreboard, winner_id)

## The winning side strikes a pose as the results come up.
func _winners_taunt(winner_id: int) -> void:
	for e in all_entities:
		if not is_instance_valid(e) or e.is_dead or not e.has_method(&"taunt"):
			continue
		var won: bool = e.get_instance_id() == winner_id
		if is_team_mode() and winning_team >= 0:
			won = int(e.get("team")) == winning_team
		if won:
			e.taunt()

func return_to_main_menu() -> void:
	# Leaving a match online leaves the session (the host's leaving ends it).
	if Net.is_online():
		Net.leave()
	current_state = MatchState.MAIN_MENU
	emit_signal("state_changed", current_state)
	_clear_entities()
	get_tree().paused = false
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")

## Starts a fresh match with the same class, tearing down the previous one first.
func rematch() -> void:
	if local_player == null or not is_instance_valid(local_player):
		return
	if Net.is_client():
		return
	var previous_class = local_player.class_data
	_clear_entities()
	if Net.is_host():
		Net.host_start_match(previous_class)
		return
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
# ================================================================== online
# See scripts/net/Net.gd. The host runs the match as usual; these are the
# extra pieces for remote players (host side) and for puppets (client side).

var _net_time_left: float = 0.0

## Host: a fighter for the remote player [param peer_id], with the fighter and
## team they picked in the lobby.
func spawn_remote_player(peer_id: int) -> void:
	if not Net.is_host() or spawn_points.is_empty():
		return
	for e in all_entities:
		if is_instance_valid(e) and int(e.get("net_peer")) == peer_id:
			return
	var class_data = Net.class_for_peer(peer_id)
	if class_data == null:
		return
	var team := int(Net.team_plan().get(peer_id, TEAM_RED)) if is_team_mode() else -1
	var spawn_point = pick_spawn_point(null, team)
	if spawn_point == null:
		return
	var player = load("res://scenes/entities/player.tscn").instantiate()
	player.name = "Remote_%d" % peer_id
	player.net_peer = peer_id
	player.net_input = load("res://scripts/net/net_input.gd").new()
	get_tree().current_scene.add_child(player)
	player.global_position = spawn_point.global_position
	player.set(&"spawn_yaw", spawn_point.global_rotation.y)
	player.set(&"yaw", spawn_point.global_rotation.y)
	player.net_input.yaw = spawn_point.global_rotation.y
	player.team = team
	player.display_name = Net.player_name(peer_id)
	player.call_deferred("initialize", class_data, false)
	all_entities.append(player)
	_init_scoreboard_entry(player, class_data)
	Net.register_entity(player, class_data, "human")
	emit_signal("entity_spawned", player)

## Host: [param e] (a remote player's fighter) picked [param class_data] on
## their picker. Same rules as the local picker: now if nobody is around,
## otherwise on the next life.
func choose_class_for(e, class_data) -> void:
	if e == null or not is_instance_valid(e) or class_data == null:
		return
	if bool(e.get("is_dead")):
		e.set(&"net_pending_class", class_data)
		return
	for other in all_entities:
		if other != e and is_instance_valid(other) and not bool(other.get("is_dead")):
			return
	apply_class_to(e, class_data)

## Host: re-builds any fighter as another class, keeping the scoreboard entry.
func apply_class_to(e, class_data) -> void:
	if e == local_player:
		_apply_class_to_local_player(class_data)
		return
	e.call(&"initialize", class_data, bool(e.get("is_local_player")))
	e.call(&"refresh_body_size")
	var entry = scoreboard.get(e.get_instance_id())
	if entry != null:
		entry["class_name"] = class_data.class_display_name
		entry["color"] = class_data.soul_color
	Net.on_reclass(e, class_data)
	announce("* %s is now %s." % [String(e.get("display_name")), class_data.class_display_name], class_data.soul_color)

## Takes a fighter out of the match (a remote player left).
func remove_entity(e) -> void:
	if e == null or not is_instance_valid(e):
		return
	all_entities.erase(e)
	scoreboard.erase(e.get_instance_id())
	if e == local_player:
		local_player = null
	e.queue_free()

## Client: loads the host's map and objective, without fighters (they arrive
## as puppets from the host).
func start_client_match() -> void:
	_clear_entities()
	_apply_match_settings()
	current_state = MatchState.MATCH_RUNNING
	team_scores = [0, 0]
	winning_team = -2
	emit_signal("state_changed", current_state)
	emit_signal("team_score_updated", 0, 0)
	await _ensure_arena()
	overtime = false
	_first_blood = false
	_time_calls.clear()
	respawn_time = 5.0 if is_team_mode() else 3.0
	_setup_mode()
	prematch_left = prematch_seconds
	_net_time_left = float(match_time_seconds)
	AudioManager.blip("loadbattle", -6.0)
	AudioManager.play_music("res://assets/sounds/music/match.ogg", -8.0)
	emit_signal("match_started")

## Client: a puppet for one of the host's fighters.
func spawn_puppet(spec: Dictionary, is_mine: bool):
	var class_data = get_class_data(StringName(String(spec.get("class", ""))))
	if class_data == null:
		return null
	var scene_path := "res://scenes/entities/player.tscn" if String(spec.get("kind", "")) == "human" \
			else "res://scenes/entities/bot.tscn"
	var e = load(scene_path).instantiate()
	e.name = "Net_%d" % int(spec.get("nid", 0))
	e.net_puppet = true
	e.net_peer = int(spec.get("peer", 0))
	get_tree().current_scene.add_child(e)
	e.global_position = spec.get("pos", Vector3.ZERO)
	var yaw_at := float(spec.get("yaw", 0.0))
	if e.get("spawn_yaw") != null:
		e.set(&"spawn_yaw", yaw_at)
	else:
		e.rotation.y = yaw_at
	e.team = int(spec.get("team", -1))
	e.display_name = String(spec.get("name", ""))
	if is_mine:
		local_player = e
	e.call_deferred("initialize", class_data, is_mine)
	all_entities.append(e)
	_init_scoreboard_entry(e, class_data)
	emit_signal("entity_spawned", e)
	return e

## Client: the host's clock and countdown.
func apply_net_world(world: Array) -> void:
	if world.size() < 3:
		return
	_net_time_left = float(world[0])
	var was := prematch_left
	prematch_left = float(world[1])
	overtime = bool(world[2])
	if was > 0.0 and prematch_left <= 0.0:
		for e in all_entities:
			if is_instance_valid(e):
				e.invuln_timer = 0.0

## Client: the host's scoreboard (keyed by network id) onto ours.
func apply_net_scores(sb: Dictionary, teams) -> void:
	for nid in sb:
		var e = Net.entity(int(nid))
		if e == null:
			continue
		var entry = scoreboard.get(e.get_instance_id())
		if entry == null:
			continue
		var row: Dictionary = sb[nid]
		entry["kills"] = int(row.get("kills", 0))
		entry["deaths"] = int(row.get("deaths", 0))
		entry["streak"] = int(row.get("streak", 0))
		entry["best_streak"] = int(row.get("best_streak", 0))
		var dom := {}
		var row_dom: Dictionary = row.get("dom", {})
		for vn in row_dom:
			var v = Net.entity(int(vn))
			if v != null:
				dom[v.get_instance_id()] = row_dom[vn]
		entry["dom"] = dom
		emit_signal("score_updated", e.get_instance_id(), entry["kills"], entry["deaths"])
	if teams is Array and teams.size() == 2:
		team_scores = [int(teams[0]), int(teams[1])]
		emit_signal("team_score_updated", team_scores[0], team_scores[1])

## Client: the host changed a fighter's class.
func apply_puppet_class(e, class_data) -> void:
	e.call(&"initialize", class_data, bool(e.get("is_local_player")))
	e.call(&"refresh_body_size")
	var entry = scoreboard.get(e.get_instance_id())
	if entry != null:
		entry["class_name"] = class_data.class_display_name
		entry["color"] = class_data.soul_color
	if e == local_player:
		var hud = UIManager.current_hud
		if hud != null and is_instance_valid(hud):
			hud.call(&"refresh_class")

## Client: the host's match is over.
func end_client_match(winner, team: int) -> void:
	if current_state != MatchState.MATCH_RUNNING:
		return
	winning_team = team
	var winner_id: int = winner.get_instance_id() if winner != null else -1
	if team >= 0 and is_instance_valid(local_player) and int(local_player.get("team")) == team:
		winner_id = local_player.get_instance_id()
	current_state = MatchState.RESULTS
	overtime = false
	prematch_left = 0.0
	emit_signal("state_changed", current_state)
	emit_signal("match_ended", winner_id)
	UIManager.show_results_screen(scoreboard, winner_id)

## Online, after a match: everyone goes back to the lobby screen.
func client_back_to_lobby() -> void:
	current_state = MatchState.MAIN_MENU
	emit_signal("state_changed", current_state)
	_clear_entities()
	get_tree().paused = false
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
