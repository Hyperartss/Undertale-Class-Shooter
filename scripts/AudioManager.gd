extends Node
class_name AudioManagerClass

@export var master_volume: float = 1.0:
	set(value):
		master_volume = clamp(value, 0.0, 1.0)
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Master"), linear_to_db(master_volume))

@export var sfx_volume: float = 1.0:
	set(value):
		sfx_volume = clamp(value, 0.0, 1.0)
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index("SFX"), linear_to_db(sfx_volume))

@export var music_volume: float = 0.5:
	set(value):
		music_volume = clamp(value, 0.0, 1.0)
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Music"), linear_to_db(music_volume))

## Sound pool for overlapping sounds
var sound_players: Array[AudioStreamPlayer3D] = []
const MAX_SOUND_PLAYERS = 32

func _ready() -> void:
	# Create sound player pool
	for i in range(MAX_SOUND_PLAYERS):
		var player = AudioStreamPlayer3D.new()
		player.bus = "SFX"
		add_child(player)
		sound_players.append(player)
	
	# Ensure buses exist
	if AudioServer.get_bus_index("SFX") == -1:
		AudioServer.add_bus(AudioServer.get_bus_count())
		AudioServer.set_bus_name(AudioServer.get_bus_count() - 1, "SFX")
	if AudioServer.get_bus_index("Music") == -1:
		AudioServer.add_bus(AudioServer.get_bus_count())
		AudioServer.set_bus_name(AudioServer.get_bus_count() - 1, "Music")

## Resolves a sound path, returning null when the placeholder file has not been
## supplied yet. This keeps the project error-free while assets/sounds/ is empty.
## See assets/PLACEHOLDERS.md for the expected filenames.
func try_load_sound(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		return null
	return load(path) as AudioStream

## Convenience: play a sound if it exists, otherwise no-op.
func play_if_present(path: String, volume_db: float = 0.0) -> void:
	var stream := try_load_sound(path)
	if stream != null:
		play_sound_2d(stream, volume_db)

## Plays a sound at a node's position. Used by the ability and item hooks, so a
## placeholder file that has not been supplied is simply silent.
func play_sfx_at(path: String, node: Node3D, volume_db: float = 0.0, pitch_scale: float = 1.0) -> void:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return
	var stream := try_load_sound(path)
	if stream != null:
		play_sound_at_position(stream, node.global_position, volume_db, pitch_scale, 60.0)

func play_sound_at_position(sound: AudioStream, position: Vector3, volume_db: float = 0.0, pitch_scale: float = 1.0, max_distance: float = 50.0) -> void:
	if not sound:
		return
	
	var player = _get_available_player()
	if not player:
		return
	
	player.stream = sound
	player.global_position = position
	player.volume_db = volume_db
	player.pitch_scale = pitch_scale
	player.max_distance = max_distance
	player.play()

func play_sound_2d(sound: AudioStream, volume_db: float = 0.0, pitch_scale: float = 1.0) -> void:
	if not sound:
		return
	
	var player = AudioStreamPlayer.new()
	player.stream = sound
	player.volume_db = volume_db
	player.pitch_scale = pitch_scale
	player.bus = "SFX"
	add_child(player)
	player.play()
	player.finished.connect(func(): player.queue_free())

func play_sound_on_entity(sound: AudioStream, entity: Node3D, volume_db: float = 0.0, pitch_scale: float = 1.0) -> AudioStreamPlayer3D:
	if not sound:
		return null
	
	var player = AudioStreamPlayer3D.new()
	player.stream = sound
	player.volume_db = volume_db
	player.pitch_scale = pitch_scale
	player.bus = "SFX"
	entity.add_child(player)
	player.play()
	player.finished.connect(func(): player.queue_free())
	return player

func _get_available_player() -> AudioStreamPlayer3D:
	for player in sound_players:
		if not player.playing:
			return player
	# All busy, return first one (will interrupt)
	return sound_players[0]

## --- volumes / music ---------------------------------------------------

var _music: AudioStreamPlayer = null
var _music_path: String = ""

## Called by Settings.apply().
func set_volumes(music: float, sfx: float) -> void:
	music_volume = music
	sfx_volume = sfx

## Loops a music track if the file exists (see assets/PLACEHOLDERS.md).
## Passing the track that is already playing does nothing.
func play_music(path: String, volume_db: float = -4.0) -> void:
	if path == _music_path and _music != null and _music.playing:
		return
	stop_music()
	var stream := try_load_sound(path)
	if stream == null:
		return
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	elif stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	elif stream is AudioStreamWAV:
		(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
	_music = AudioStreamPlayer.new()
	_music.stream = stream
	_music.bus = "Music"
	_music.volume_db = volume_db
	add_child(_music)
	_music.play()
	_music_path = path

func stop_music() -> void:
	if _music != null:
		_music.queue_free()
		_music = null
	_music_path = ""

## --- chiptune UI blips ----------------------------------------------------
## Undertale's menus beep. Until real sound files are dropped into
## assets/sounds/, these little square-wave blips are synthesised in code so the
## menus and hits still give audio feedback.

var _blips: Dictionary = {}

## kind: "move", "select", "back", "hit", "hurt", "heal", "kill", "type"
func blip(kind: String, volume_db: float = -10.0) -> void:
	# A real file wins if one is provided: assets/sounds/ui_<kind>.wav
	var override := try_load_sound("res://assets/sounds/ui_%s.wav" % kind)
	if override != null:
		play_sound_2d(override, volume_db)
		return
	if not _blips.has(kind):
		_blips[kind] = _synth(kind)
	play_sound_2d(_blips[kind], volume_db)

func _synth(kind: String) -> AudioStreamWAV:
	var rate := 22050
	# [frequency Hz, seconds] segments; 0 Hz = noise.
	var notes: Array = []
	match kind:
		"move": notes = [[880.0, 0.035]]
		"select": notes = [[660.0, 0.04], [990.0, 0.06]]
		"back": notes = [[520.0, 0.04], [330.0, 0.06]]
		"hit": notes = [[0.0, 0.05], [220.0, 0.03]]
		"hurt": notes = [[0.0, 0.08], [140.0, 0.06]]
		"heal": notes = [[523.0, 0.05], [659.0, 0.05], [784.0, 0.08]]
		"kill": notes = [[392.0, 0.05], [0.0, 0.05], [196.0, 0.12]]
		"type": notes = [[1200.0, 0.02]]
		_: notes = [[880.0, 0.03]]
	var data := PackedByteArray()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(kind)
	for n in notes:
		var freq: float = n[0]
		var count := int(rate * float(n[1]))
		for i in count:
			var env := 1.0 - float(i) / float(count) * 0.6
			var v := 0.0
			if freq <= 0.0:
				v = rng.randf_range(-1.0, 1.0)
			else:
				v = 1.0 if fmod(float(i) * freq / rate, 1.0) < 0.5 else -1.0
			data.append(int(clampf(v * env * 0.35, -1.0, 1.0) * 127.0) & 0xFF)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_8_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav

func linear_to_db(linear: float) -> float:
	if linear <= 0.0:
		return -80.0
	return 20.0 * log(linear) / log(10.0)

func db_to_linear(db: float) -> float:
	return pow(10.0, db / 20.0)

func play_random_pitch(sound: AudioStream, position: Vector3, base_pitch: float = 1.0, variance: float = 0.1, volume_db: float = 0.0) -> void:
	var pitch = base_pitch + randf_range(-variance, variance)
	play_sound_at_position(sound, position, volume_db, pitch)