extends Node

## Online play over direct IP (ENet).
##
## The host runs the real game: every fighter, bot, projectile, objective and
## score lives on the host exactly as in a single-player match. A remote
## human's fighter on the host is an ordinary player.gd driven by a NetInput
## (scripts/net/net_input.gd) instead of the keyboard.
##
## A client loads the same map and shows "puppets": fighters that do not
## simulate anything and copy the host's snapshots instead (position, facing,
## health, form...). The client's own puppet also carries the camera, reads
## the keyboard and mouse and sends them to the host every physics tick. When a
## fighter on the host uses an ability, the host tells everyone and each client
## plays the same ability on its puppet for show; on a client nothing can deal
## damage, heal, kill or score (see Net.blocked()), so those copies are only
## pictures and the host's numbers are the truth.
##
## Friends connect with the host's IP and port: on the same network that is
## the host's LAN address; over the internet the host forwards the port (UDP)
## on their router, or everyone joins the same Tailscale / ZeroTier network.

const NetInput := preload("res://scripts/net/net_input.gd")

const DEFAULT_PORT := 24680
const MAX_PLAYERS := 8
## Bumped whenever the packets change, so old builds are told to update.
const PROTOCOL := 1
const SNAP_RATE := 20.0
const OWNER_RATE := 10.0
## How far behind the newest snapshot other fighters are drawn, so there are
## always two snapshots to blend between.
const INTERP_DELAY := 0.1
## Your own fighter is drawn closer to the newest snapshot (less smoothing,
## less delay).
const OWN_INTERP_DELAY := 0.04
const CONNECT_TIMEOUT := 8.0

enum Role { OFFLINE, HOST, CLIENT }

signal lobby_changed
signal connected_to_host
signal connection_failed(reason: String)
signal session_ended(reason: String)
signal status(text: String)
## A match is about to load (both sides): the lobby screen closes.
signal match_starting

## Shown on the title screen after a session ends ("* The host left.").
var notice: String = ""

var role: int = Role.OFFLINE
var my_id: int = 1
## peer id -> {name, class, team (-1 = auto), in_match}
var players: Dictionary = {}
## The match rules, as chosen by the host.
var lobby: Dictionary = {}
var match_live: bool = false
var host_address: String = ""

## True while a client applies something the host said (a death, a respawn),
## so the gates in CombatEntity let it through.
var applying: bool = false
## True while a client replays an ability for show.
var replaying: bool = false

# --- entity registry (both sides): network id -> fighter
var _next_nid: int = 1
var ents: Dictionary = {}

# --- host
var _snap_accum: float = 0.0
var _owner_accum: float = 0.0
var _scores_dirty: bool = false
var _hooked: bool = false

# --- client
var _seq: int = 0
var _press_counts: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])
var _clock_offset: float = 0.0
var _clock_set: bool = false
var _pending_spawns: Array = []
var _arena_ready: bool = false
var _connect_left: float = 0.0
var ping_ms: float = 0.0
## Abilities replayed on this client so far (the network test reads it).
var replays: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connect_failed)
	multiplayer.server_disconnected.connect(_on_server_gone)

# =================================================================== queries

func is_online() -> bool:
	return role != Role.OFFLINE

func is_host() -> bool:
	return role == Role.HOST

func is_client() -> bool:
	return role == Role.CLIENT

## A client may not change game state on its own: damage, healing, deaths,
## pickups and scoring only happen on the host and are copied over.
func blocked() -> bool:
	return role == Role.CLIENT and not applying

func now() -> float:
	return Time.get_ticks_msec() / 1000.0

## The host's clock, as best the client knows it.
func host_time() -> float:
	return now() + _clock_offset

func entity(nid: int):
	var e = ents.get(nid)
	return e if is_instance_valid(e) else null

static func nid_of(e) -> int:
	if e == null or not is_instance_valid(e) or not e.has_meta(&"nid"):
		return 0
	return int(e.get_meta(&"nid"))

func player_name(id: int) -> String:
	return String(players.get(id, {}).get("name", "???"))

## Human count, host included.
func human_count() -> int:
	return players.size()

# ================================================================= sessions

func host_game(port: int, player_name: String) -> Error:
	leave(false)
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_PLAYERS - 1)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	role = Role.HOST
	my_id = 1
	players = {1: _new_player(player_name)}
	lobby = _lobby_from_settings()
	match_live = false
	host_address = ""
	lobby_changed.emit()
	return OK

func join_game(address: String, port: int, player_name: String) -> Error:
	leave(false)
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	role = Role.CLIENT
	my_id = 0
	players = {}
	host_address = address
	_pending_name = player_name
	_connect_left = CONNECT_TIMEOUT
	status.emit("* Calling %s:%d ..." % [address, port])
	return OK

var _pending_name: String = ""

## Ends the session. The host's leaving ends it for everyone.
func leave(announce_end: bool = true) -> void:
	var was := role
	if multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	role = Role.OFFLINE
	my_id = 1
	players = {}
	ents.clear()
	match_live = false
	_pending_spawns.clear()
	_arena_ready = false
	_clock_set = false
	_connect_left = 0.0
	_unhook_host()
	if announce_end and was != Role.OFFLINE:
		session_ended.emit("* You left the session.")

func _new_player(n: String) -> Dictionary:
	var cls := String(Settings.get("net_class")) if Settings.get("net_class") != null else ""
	return {"name": _clean_name(n), "class": cls, "team": -1, "in_match": false}

static func _clean_name(n: String) -> String:
	n = n.strip_edges().replace("\n", " ")
	if n.is_empty():
		n = "HUMAN"
	return n.substr(0, 16).to_upper()

func _lobby_from_settings() -> Dictionary:
	return {
		"mode": String(Settings.game_mode),
		"map": String(Settings.map_id),
		"bots": Settings.bot_count,
		"difficulty": Settings.bot_difficulty,
		"kills": Settings.kill_limit,
		"time": Settings.time_limit_minutes,
	}

func _settings_from_lobby(l: Dictionary) -> void:
	Settings.game_mode = StringName(String(l.get("mode", "deathmatch")))
	Settings.map_id = StringName(String(l.get("map", "ruins")))
	Settings.bot_count = int(l.get("bots", 0))
	Settings.bot_difficulty = int(l.get("difficulty", 1))
	Settings.kill_limit = int(l.get("kills", 15))
	Settings.time_limit_minutes = int(l.get("time", 10))

## Host: the rules changed on the lobby screen.
func host_update_lobby() -> void:
	if not is_host():
		return
	lobby = _lobby_from_settings()
	_broadcast_lobby()

## Either side: this machine's fighter and team for the next match.
func set_my_pick(class_display_name: String, team: int) -> void:
	Settings.set("net_class", class_display_name)
	if is_host():
		_set_pick(1, class_display_name, team)
	elif is_client():
		_c_pick.rpc_id(1, class_display_name, team)

func _set_pick(id: int, cls: String, team: int) -> void:
	if not players.has(id):
		return
	players[id]["class"] = cls
	players[id]["team"] = clampi(team, -1, 1)
	_broadcast_lobby()

func _broadcast_lobby() -> void:
	lobby_changed.emit()
	if is_host():
		_h_lobby.rpc(players, lobby, match_live)

## Local IPv4 addresses worth telling friends about.
static func local_addresses() -> Array[String]:
	var out: Array[String] = []
	for a in IP.get_local_addresses():
		if a.contains(":") or a.begins_with("127.") or a.begins_with("169.254."):
			continue
		out.append(a)
	return out

# ============================================================ host: peers

func _on_peer_connected(_id: int) -> void:
	pass

func _on_peer_disconnected(id: int) -> void:
	if not is_host():
		return
	var name_left := player_name(id)
	players.erase(id)
	# Their fighter leaves with them.
	for nid in ents.keys():
		var e = entity(nid)
		if e != null and int(e.get("net_peer")) == id:
			_remove_entity(e)
	_broadcast_lobby()
	if match_live:
		GameManager.announce("* %s left." % name_left, Color(0.8, 0.8, 0.8))

@rpc("any_peer", "reliable")
func _c_hello(player_name: String, protocol: int) -> void:
	if not is_host():
		return
	var id := multiplayer.get_remote_sender_id()
	if protocol != PROTOCOL:
		_h_refuse.rpc_id(id, "* The host is on a different version of the game.")
		_kick_later(id)
		return
	if players.size() >= MAX_PLAYERS:
		_h_refuse.rpc_id(id, "* The session is full.")
		_kick_later(id)
		return
	players[id] = _new_player(player_name)
	players[id]["class"] = ""
	_h_welcome.rpc_id(id, id, players, lobby, match_live)
	_broadcast_lobby()
	if match_live:
		GameManager.announce("* %s joined." % player_name(id), Color(1, 1, 0))
		# Late joiners load the match straight away; they pick a fighter there.
		_send_match_to(id)

func _kick_later(id: int) -> void:
	await get_tree().create_timer(0.5).timeout
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		(multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(id)

@rpc("any_peer", "reliable")
func _c_pick(cls: String, team: int) -> void:
	if is_host():
		_set_pick(multiplayer.get_remote_sender_id(), cls, team)

# =========================================================== client: link

func _process(delta: float) -> void:
	if role == Role.CLIENT and my_id == 0 and _connect_left > 0.0:
		_connect_left -= delta
		if _connect_left <= 0.0:
			leave(false)
			connection_failed.emit("* Nobody answered. Check the address, the port and the host's firewall.")
	if role == Role.HOST and match_live:
		_host_tick(delta)

func _on_connected() -> void:
	if not is_client():
		return
	_connect_left = 0.0
	_c_hello.rpc_id(1, _pending_name, PROTOCOL)

func _on_connect_failed() -> void:
	if not is_client():
		return
	leave(false)
	connection_failed.emit("* Couldn't reach the host.")

func _on_server_gone() -> void:
	if not is_client():
		return
	var was_in_match := match_live
	leave(false)
	notice = "* The host ended the session."
	session_ended.emit(notice)
	if was_in_match or GameManager.is_match_running():
		GameManager.return_to_main_menu()

@rpc("authority", "reliable")
func _h_refuse(reason: String) -> void:
	leave(false)
	connection_failed.emit(reason)

@rpc("authority", "reliable")
func _h_welcome(your_id: int, p: Dictionary, l: Dictionary, live: bool) -> void:
	my_id = your_id
	players = p
	lobby = l
	match_live = live
	connected_to_host.emit()
	lobby_changed.emit()
	var mine := String(Settings.get("net_class")) if Settings.get("net_class") != null else ""
	if mine != "":
		_c_pick.rpc_id(1, mine, -1)

@rpc("authority", "reliable")
func _h_lobby(p: Dictionary, l: Dictionary, live: bool) -> void:
	players = p
	lobby = l
	match_live = live
	lobby_changed.emit()

# ============================================================ host: match

## Host: start (or restart) the match for everyone in the lobby.
func host_start_match(host_class) -> void:
	if not is_host():
		return
	lobby = _lobby_from_settings()
	ents.clear()
	_next_nid = 1
	match_live = true
	for id in players:
		players[id]["in_match"] = true
		players[id]["loaded"] = false
	_broadcast_lobby()
	_hook_host()
	match_starting.emit()
	for id in players:
		if id != 1:
			_h_start.rpc_id(id, lobby)
	await GameManager.start_match(host_class)

## Teams for the humans: picked ones keep their pick, the rest are dealt out
## to whichever side is smaller (the host first, on BLUE).
func team_plan() -> Dictionary:
	var out := {}
	var counts := [0, 0]
	var ids := players.keys()
	ids.sort()
	for id in ids:
		var t := int(players[id].get("team", -1))
		if t == 0 or t == 1:
			out[id] = t
			counts[t] += 1
	for id in ids:
		if out.has(id):
			continue
		var t := 0 if counts[0] <= counts[1] else 1
		out[id] = t
		counts[t] += 1
	return out

## The fighter a peer asked for, or a random one.
func class_for_peer(id: int):
	var want := String(players.get(id, {}).get("class", ""))
	for cd in GameManager.available_classes:
		if String(cd.class_display_name) == want:
			return cd
	return GameManager.available_classes.pick_random() if not GameManager.available_classes.is_empty() else null

## Called by GameManager for every fighter it creates on the host.
func register_entity(e, class_data, kind: String) -> void:
	if not is_host() or e == null:
		return
	var nid := _next_nid
	_next_nid += 1
	e.set_meta(&"nid", nid)
	e.set_meta(&"net_kind", kind)
	if class_data != null:
		e.set_meta(&"net_class", String(class_data.class_display_name))
	ents[nid] = e
	var spec := _spec_of(e, class_data, kind)
	for id in players:
		if id != 1 and bool(players[id].get("loaded", false)):
			_h_spawn.rpc_id(id, spec)

func _spec_of(e, class_data, kind: String) -> Dictionary:
	return {
		"nid": nid_of(e),
		"kind": kind,
		"peer": int(e.get("net_peer")) if e.get("net_peer") != null else 0,
		"class": String(class_data.class_display_name) if class_data != null else String(e.get_meta(&"net_class", "")),
		"team": int(e.get("team")),
		"name": String(e.get("display_name")),
		"pos": e.global_position if e.is_inside_tree() else Vector3.ZERO,
		"yaw": float(e.get("spawn_yaw")) if e.get("spawn_yaw") != null else e.rotation.y,
	}

func _remove_entity(e) -> void:
	var nid := nid_of(e)
	ents.erase(nid)
	GameManager.remove_entity(e)
	if is_host():
		_h_despawn.rpc(nid)

## A client finished loading the arena: send it everything that exists.
@rpc("any_peer", "reliable")
func _c_loaded() -> void:
	if not is_host():
		return
	var id := multiplayer.get_remote_sender_id()
	if not players.has(id):
		return
	players[id]["loaded"] = true
	for nid in ents:
		var e = entity(nid)
		if e == null:
			continue
		_h_spawn.rpc_id(id, _spec_of(e, e.class_data, String(e.get_meta(&"net_kind", "bot"))))
		if bool(e.get("is_dead")):
			_h_ev.rpc_id(id, "dead", [nid])
	_h_ev.rpc_id(id, "scores", [_scoreboard_packet(), GameManager.team_scores])
	if GameManager.mode != null and is_instance_valid(GameManager.mode) and GameManager.mode.has_method(&"net_route"):
		_h_ev.rpc_id(id, "route", [GameManager.mode.net_route()])
	# No fighter yet: the host spawns one now that they can see the map.
	var has_fighter := false
	for nid in ents:
		var e = entity(nid)
		if e != null and int(e.get("net_peer")) == id:
			has_fighter = true
	if not has_fighter and GameManager.is_match_running() and not GameManager.spawn_points.is_empty() \
			and GameManager.local_player != null:
		GameManager.spawn_remote_player(id)

func _send_match_to(id: int) -> void:
	players[id]["in_match"] = true
	players[id]["loaded"] = false
	_h_start.rpc_id(id, lobby)

func _hook_host() -> void:
	if _hooked:
		return
	_hooked = true
	GameManager.banner.connect(_relay_banner)
	GameManager.objective_message.connect(_relay_announce)
	GameManager.entity_died.connect(_relay_entity_died)
	GameManager.score_updated.connect(_relay_score)
	GameManager.team_score_updated.connect(_relay_team_score)
	GameManager.match_ended.connect(_relay_match_end)

func _unhook_host() -> void:
	if not _hooked:
		return
	_hooked = false
	for pair in [[GameManager.banner, _relay_banner], [GameManager.objective_message, _relay_announce],
			[GameManager.entity_died, _relay_entity_died], [GameManager.score_updated, _relay_score],
			[GameManager.team_score_updated, _relay_team_score], [GameManager.match_ended, _relay_match_end]]:
		if (pair[0] as Signal).is_connected(pair[1]):
			(pair[0] as Signal).disconnect(pair[1])

func _relay_banner(text: String, color: Color, hold: float) -> void:
	_h_ev.rpc("banner", [text, color, hold])

func _relay_announce(text: String, color: Color) -> void:
	_h_ev.rpc("announce", [text, color])

func _relay_entity_died(victim_id: int, killer_id: int) -> void:
	_h_ev.rpc("feed", [nid_of(instance_from_id(victim_id)), nid_of(instance_from_id(killer_id)) if killer_id != -1 else 0])

func _relay_score(_id: int, _k: int, _d: int) -> void:
	_scores_dirty = true

func _relay_team_score(blue: int, red: int) -> void:
	_h_ev.rpc("team", [blue, red])

func _relay_match_end(winner_id: int) -> void:
	_send_scores()
	_h_ev.rpc("end", [nid_of(instance_from_id(winner_id)) if winner_id != -1 else 0, GameManager.winning_team])
	match_live = false
	for id in players:
		players[id]["in_match"] = false
		players[id]["loaded"] = false
	_broadcast_lobby()

func _scoreboard_packet() -> Dictionary:
	var out := {}
	for id in GameManager.scoreboard:
		var entry: Dictionary = GameManager.scoreboard[id]
		var nid := nid_of(entry.get("entity"))
		if nid == 0:
			continue
		var dom := {}
		for vid in entry.get("dom", {}):
			var vn := nid_of(instance_from_id(vid))
			if vn != 0:
				dom[vn] = entry["dom"][vid]
		out[nid] = {"kills": entry.kills, "deaths": entry.deaths, "streak": entry.get("streak", 0),
				"best_streak": entry.get("best_streak", 0), "dom": dom}
	return out

func _send_scores() -> void:
	_scores_dirty = false
	_h_ev.rpc("scores", [_scoreboard_packet(), GameManager.team_scores])

func _host_tick(delta: float) -> void:
	_snap_accum += delta
	_owner_accum += delta
	if _scores_dirty:
		_send_scores()
	if _snap_accum >= 1.0 / SNAP_RATE:
		_snap_accum = 0.0
		_send_snapshot()
	if _owner_accum >= 1.0 / OWNER_RATE:
		_owner_accum = 0.0
		_send_owner_states()

## Flag bits in a snapshot entry.
const F_DEAD := 1
const F_FLOOR := 2
const F_INVULN := 4
const F_SHIELD := 8
const F_DASH := 16

func _send_snapshot() -> void:
	var list := []
	for nid in ents:
		var e = entity(nid)
		if e == null or not e.is_inside_tree():
			continue
		var flags := 0
		if e.is_dead:
			flags |= F_DEAD
		if e.is_on_floor():
			flags |= F_FLOOR
		if e.invuln_timer > 0.0:
			flags |= F_INVULN
		if e.shield_amount > 0.0:
			flags |= F_SHIELD
		if e.dash_timer > 0.0:
			flags |= F_DASH
		var mesh = e.get("third_person_mesh")
		var mesh_yaw: float = (mesh as Node3D).global_rotation.y if mesh is Node3D and is_instance_valid(mesh) else e.rotation.y
		list.append([nid, e.global_position, e.velocity, e.rotation.y, mesh_yaw,
				float(e.get("pitch")) if e.get("pitch") != null else 0.0,
				e.current_hp, e.max_hp, e.shield_amount, flags, String(e.form), e.team])
	var packed := pack_snapshot(list)
	var gm = GameManager
	var world := [gm.get_time_left(), gm.prematch_left, gm.overtime, int(gm.current_state)]
	var mode_state = null
	if gm.mode != null and is_instance_valid(gm.mode) and gm.mode.has_method(&"net_state"):
		mode_state = gm.mode.net_state()
	for id in players:
		if id != 1 and bool(players[id].get("loaded", false)):
			_h_snap.rpc_id(id, now(), packed, world, mode_state)

## A snapshot row is [nid, pos, vel, body yaw, mesh yaw, pitch, hp, max hp,
## shield, flags, form, team]. Packed by hand it is about 60 bytes a fighter
## (instead of ~150 as Variants), so a full lobby fits in one UDP packet.
const SNAP_ROW_BYTES := 59

static func pack_snapshot(list: Array) -> PackedByteArray:
	var size := 0
	for row in list:
		size += SNAP_ROW_BYTES + String(row[10]).to_utf8_buffer().size()
	var b := PackedByteArray()
	b.resize(size)
	var o := 0
	for row in list:
		b.encode_u16(o, int(row[0])); o += 2
		var p: Vector3 = row[1]
		var v: Vector3 = row[2]
		for f in [p.x, p.y, p.z, v.x, v.y, v.z, row[3], row[4], row[5], row[6], row[7], row[8]]:
			b.encode_float(o, float(f)); o += 4
		b.encode_u8(o, int(row[9]) & 0xFF); o += 1
		b.encode_s8(o, int(row[11])); o += 1
		var form_bytes := String(row[10]).to_utf8_buffer()
		b.encode_u8(o, form_bytes.size()); o += 1
		for i in form_bytes.size():
			b[o + i] = form_bytes[i]
		o += form_bytes.size()
		# 2 + 48 + 3 = 53 so far; pad the fixed part to SNAP_ROW_BYTES.
		o += SNAP_ROW_BYTES - 53
	return b

static func unpack_snapshot(b: PackedByteArray) -> Array:
	var out := []
	var o := 0
	while o + SNAP_ROW_BYTES <= b.size():
		var nid := b.decode_u16(o); o += 2
		var f := []
		for i in 12:
			f.append(b.decode_float(o)); o += 4
		var flags := b.decode_u8(o); o += 1
		var team := b.decode_s8(o); o += 1
		var n := b.decode_u8(o); o += 1
		var form := b.slice(o, o + n).get_string_from_utf8() if n > 0 else ""
		o += n
		o += SNAP_ROW_BYTES - 53
		out.append([nid, Vector3(f[0], f[1], f[2]), Vector3(f[3], f[4], f[5]), f[6], f[7], f[8],
				f[9], f[10], f[11], flags, form, team])
	return out

## Things only the fighter's own player needs: cooldowns, DETERMINATION,
## the kit's state for the HUD and the ability wheels.
const OWNER_PROPS: Array[StringName] = [
	&"primary_cooldown_timer", &"secondary_cooldown_timer", &"special_cooldown_timer",
	&"primary_ready", &"secondary_ready", &"special_ready", &"soul_charge",
	&"damage_boost_multiplier", &"damage_boost_timer", &"speed_multiplier", &"speed_boost_timer",
	&"shield_max", &"form_timer", &"snowball_lv", &"souls", &"views", &"views_buff", &"omega_damage",
	&"has_save", &"burn_timer", &"karma_timer", &"root_timer", &"blue_timer", &"break_timer",
	&"broken_slot", &"skill_check", &"kit_state",
]

func _send_owner_states() -> void:
	for nid in ents:
		var e = entity(nid)
		if e == null:
			continue
		var peer_id := int(e.get("net_peer")) if e.get("net_peer") != null else 0
		if peer_id == 0 or not players.has(peer_id) or not bool(players[peer_id].get("loaded", false)):
			continue
		var d := {}
		for p in OWNER_PROPS:
			var v = e.get(p)
			if p == &"skill_check" and v is Dictionary:
				v = (v as Dictionary).duplicate()
				v.erase("source")
			elif p == &"kit_state" and v is Dictionary:
				# The weapon and armour lists never change; the client has them.
				v = (v as Dictionary).duplicate()
				v.erase("weapons")
				v.erase("armors")
			d[p] = v
		_h_owner.rpc_id(peer_id, nid, d)

# ------------------------------------------------- host: hooks from the game

## CombatKit.cast on the host: everyone else plays it on their puppet.
func on_cast(e, slot: StringName, dir: Vector3, point: Vector3, target) -> void:
	if not is_host() or not match_live:
		return
	var nid := nid_of(e)
	if nid == 0:
		return
	_h_cast.rpc(nid, slot, dir, point, nid_of(target))

func on_hit(victim, source, amount: float) -> void:
	if not is_host() or not match_live:
		return
	_h_hit.rpc(nid_of(victim), nid_of(source), amount)

func on_died(victim, killer) -> void:
	if not is_host() or not match_live:
		return
	_h_ev.rpc("die", [nid_of(victim), nid_of(killer), GameManager.respawn_time])

func on_respawned(e) -> void:
	if not is_host() or not match_live:
		return
	var yaw: float = float(e.get("yaw")) if e.get("yaw") != null else e.rotation.y
	_h_ev.rpc("respawn", [nid_of(e), e.global_position, yaw])

func on_taunt(e) -> void:
	if not is_host() or not match_live:
		return
	_h_ev.rpc("taunt", [nid_of(e)])

func on_reclass(e, class_data) -> void:
	if not is_host() or class_data == null or e == null:
		return
	e.set_meta(&"net_class", String(class_data.class_display_name))
	if not match_live:
		return
	_h_ev.rpc("reclass", [nid_of(e), String(class_data.class_display_name)])

func on_pickup(pickup: Node, body) -> void:
	if not is_host() or not match_live or GameManager.current_arena == null:
		return
	var path := String(GameManager.current_arena.get_path_to(pickup))
	_h_ev.rpc("pickup", [path, nid_of(body)])

## A kit line ("* You SAVED here.") meant for a remote player's screen.
func tell(e, text: String) -> void:
	if not is_host():
		return
	var peer_id := int(e.get("net_peer")) if e != null and e.get("net_peer") != null else 0
	if peer_id != 0 and players.has(peer_id):
		_h_ev.rpc_id(peer_id, "msg", [text])

# ------------------------------------------------- host: remote input

@rpc("any_peer", "unreliable_ordered")
func _c_input(pkt: Array) -> void:
	if not is_host():
		return
	var id := multiplayer.get_remote_sender_id()
	var e = _fighter_of(id)
	if e == null:
		return
	var inp = e.get("net_input")
	if inp != null:
		inp.apply_packet(pkt)

@rpc("any_peer", "reliable")
func _c_cmd(kind: String, args: Array) -> void:
	if not is_host():
		return
	var id := multiplayer.get_remote_sender_id()
	var e = _fighter_of(id)
	match kind:
		"respawn":
			if e != null and e.is_dead:
				e.request_respawn()
		"class":
			if e != null and not args.is_empty():
				GameManager.choose_class_for(e, GameManager.get_class_data(StringName(String(args[0]))))
		"wheel":
			# [slot, index, cast]: a pick from the client's wheel.
			if e != null and args.size() >= 3:
				var slot := StringName(String(args[0]))
				CombatKit.wheel_choose(e, slot, int(args[1]))
				if bool(args[2]):
					e.net_cast_slot(slot)
		"cast":
			if e != null and not args.is_empty():
				e.net_cast_slot(StringName(String(args[0])))
		"join":
			if e == null and match_live and players.has(id):
				if not args.is_empty():
					players[id]["class"] = String(args[0])
				GameManager.spawn_remote_player(id)

func _fighter_of(peer_id: int):
	for nid in ents:
		var e = entity(nid)
		if e != null and int(e.get("net_peer")) == peer_id:
			return e
	return null

# ========================================================== client: match

@rpc("authority", "reliable")
func _h_start(l: Dictionary) -> void:
	match_starting.emit()
	lobby = l
	_settings_from_lobby(l)
	ents.clear()
	_pending_spawns.clear()
	_arena_ready = false
	match_live = true
	await GameManager.start_client_match()
	_arena_ready = true
	_c_loaded.rpc_id(1)
	for spec in _pending_spawns:
		_spawn_puppet(spec)
	_pending_spawns.clear()

@rpc("authority", "reliable")
func _h_spawn(spec: Dictionary) -> void:
	if not _arena_ready:
		_pending_spawns.append(spec)
		return
	_spawn_puppet(spec)

func _spawn_puppet(spec: Dictionary) -> void:
	var nid := int(spec.get("nid", 0))
	if entity(nid) != null:
		return
	var e = GameManager.spawn_puppet(spec, int(spec.get("peer", 0)) == my_id and my_id != 0)
	if e != null:
		e.set_meta(&"nid", nid)
		ents[nid] = e

@rpc("authority", "reliable")
func _h_despawn(nid: int) -> void:
	var e = entity(nid)
	ents.erase(nid)
	if e != null:
		GameManager.remove_entity(e)

@rpc("authority", "unreliable_ordered")
func _h_snap(t: float, packed: PackedByteArray, world: Array, mode_state) -> void:
	if not is_client() or not _arena_ready:
		return
	var list := unpack_snapshot(packed)
	var offset := t - now()
	if not _clock_set:
		_clock_offset = offset
		_clock_set = true
	else:
		# Follow the host's clock gently, but jump forward at once if packets
		# start arriving early (the offset only grows when latency drops).
		_clock_offset = maxf(lerpf(_clock_offset, offset, 0.05), offset - 0.25)
	for row in list:
		var e = entity(int(row[0]))
		if e != null:
			e.net_snapshot(t, row)
	GameManager.apply_net_world(world)
	if mode_state != null and GameManager.mode != null and is_instance_valid(GameManager.mode) \
			and GameManager.mode.has_method(&"apply_net_state"):
		GameManager.mode.apply_net_state(mode_state)

@rpc("authority", "unreliable")
func _h_owner(nid: int, d: Dictionary) -> void:
	var e = entity(nid)
	if e == null:
		return
	e.net_owner_state(d)

@rpc("authority", "reliable")
func _h_cast(nid: int, slot: StringName, dir: Vector3, point: Vector3, target_nid: int) -> void:
	var e = entity(nid)
	if e == null or e.is_dead:
		return
	replaying = true
	replays += 1
	e.net_replay_cast(slot, dir, point, entity(target_nid))
	replaying = false

@rpc("authority", "unreliable")
func _h_hit(nid: int, src_nid: int, amount: float) -> void:
	var e = entity(nid)
	if e != null:
		e.net_hit_fx(entity(src_nid), amount)

@rpc("authority", "reliable")
func _h_ev(kind: String, args: Array) -> void:
	applying = true
	_apply_event(kind, args)
	applying = false

func _apply_event(kind: String, a: Array) -> void:
	match kind:
		"banner":
			GameManager.show_banner(a[0], a[1], a[2])
		"announce":
			GameManager.announce(a[0], a[1])
		"msg":
			UIManager.show_item_message(String(a[0]))
		"feed":
			var v = entity(int(a[0]))
			var k = entity(int(a[1]))
			if v != null:
				GameManager.emit_signal("entity_died", v.get_instance_id(), k.get_instance_id() if k != null else -1)
		"scores":
			GameManager.apply_net_scores(a[0], a[1])
		"team":
			GameManager.team_scores = [int(a[0]), int(a[1])]
			GameManager.emit_signal("team_score_updated", int(a[0]), int(a[1]))
		"die":
			var e = entity(int(a[0]))
			if e != null and not e.is_dead:
				var killer = entity(int(a[1]))
				e.last_damage_source = killer
				GameManager.respawn_time = float(a[2])
				e.die(killer)
				if e == GameManager.local_player:
					UIManager.show_respawn_screen(float(a[2]))
		"dead":
			var e = entity(int(a[0]))
			if e != null and not e.is_dead:
				e.die(null)
		"respawn":
			var e = entity(int(a[0]))
			if e != null:
				e.net_respawn(a[1], float(a[2]))
		"taunt":
			var e = entity(int(a[0]))
			if e != null:
				e.taunt()
		"reclass":
			var e = entity(int(a[0]))
			var cd = GameManager.get_class_data(StringName(String(a[1])))
			if e != null and cd != null:
				GameManager.apply_puppet_class(e, cd)
		"pickup":
			if GameManager.current_arena != null:
				var p = GameManager.current_arena.get_node_or_null(NodePath(String(a[0])))
				if p != null and p.has_method(&"net_taken"):
					p.net_taken(entity(int(a[1])))
		"route":
			if GameManager.mode != null and is_instance_valid(GameManager.mode) and GameManager.mode.has_method(&"apply_net_route"):
				GameManager.mode.apply_net_route(a[0])
		"end":
			match_live = false
			GameManager.end_client_match(entity(int(a[0])), int(a[1]))
		"lobby":
			GameManager.client_back_to_lobby()

## Host: send everyone back to the lobby screen after a match.
func host_back_to_lobby() -> void:
	if not is_host():
		return
	match_live = false
	_unhook_host()
	_h_ev.rpc("lobby", [])
	_broadcast_lobby()

# ========================================================== client: input

func _physics_process(_delta: float) -> void:
	if role != Role.CLIENT or not _arena_ready or my_id == 0:
		return
	var lp = GameManager.local_player
	if lp == null or not is_instance_valid(lp) or not lp.has_method(&"net_input_packet"):
		return
	# Count presses every tick, even when the packet is skipped.
	var presses := [InputManager.jump_just_pressed, InputManager.primary_just_pressed,
			InputManager.secondary_just_pressed, InputManager.special_just_pressed,
			InputManager.grab_just_pressed, InputManager.taunt_just_pressed]
	var masks: Array = lp.net_masked_slots()
	for i in presses.size():
		if not bool(presses[i]):
			continue
		# A wheel slot is the wheel's business (sent as a command).
		if (i == 1 and masks.has(&"primary")) or (i == 2 and masks.has(&"secondary")) or (i == 3 and masks.has(&"special")):
			continue
		_press_counts[i] += 1
	_seq += 1
	var pkt: Array = lp.net_input_packet()
	pkt.push_front(_seq)
	pkt.append(_press_counts)
	_c_input.rpc_id(1, pkt)

## A one-off action from this client (respawn, change fighter, wheel picks).
func send_cmd(kind: String, args: Array = []) -> void:
	if is_client():
		_c_cmd.rpc_id(1, kind, args)

## Late joiner: take part in the running match as [param class_display_name].
func join_running_match(class_display_name: String) -> void:
	if is_client():
		Settings.set("net_class", class_display_name)
		_c_cmd.rpc_id(1, "join", [class_display_name])
