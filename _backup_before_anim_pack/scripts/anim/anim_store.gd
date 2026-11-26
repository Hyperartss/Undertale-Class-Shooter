extends RefCounted
## Editable animation clips, saved to res://resources/anim/clips.json.
##
## The in-engine animation editor (tools/anim_editor.tscn) writes these, and
## both animation back-ends read them when they build clips, so an edit made in
## the editor is what the game plays. A clip with no saved edit falls back to
## the generated placeholder (scripts/anim/mmd_rig.gd) or the authored clip
## (scripts/anim/ps1_anim.gd), so the file only holds what was actually
## touched.
##
## File layout:
##
##     {
##       "version": 1,
##       "models": {
##         "Toriel": {                    # rigged model file name
##           "idle": {
##             "length": 3.2,
##             "loop": true,
##             "keys": [
##               { "t": 0.0, "pose": { "head": [0.0, 0.0, 0.0] } }
##             ]
##           }
##         },
##         "rigid": { "walk": { ... } }   # the PS1 part rig
##       }
##     }
##
## Key times are seconds and pose values are euler radians per body part -
## exactly the numbers mmd_rig.gd and ps1_anim.gd author - so nothing has to be
## converted on the way in or out.

const PATH := "res://resources/anim/clips.json"
## Key the rigid part rig (ps1_anim.gd) saves its edits under.
const RIGID_KEY := &"rigid"
const VERSION := 1

## model key -> { clip -> {length, loop, keys: [{t, pose}]} }
static var _models: Dictionary = {}
static var _loaded: bool = false


## Every saved edit, by model key.
static func all() -> Dictionary:
	_ensure()
	return _models


## The edits saved for one model, or an empty dictionary.
static func get_clips(model_key: StringName) -> Dictionary:
	_ensure()
	var clips: Variant = _models.get(model_key)
	return clips if clips is Dictionary else {}


## One saved clip, or an empty dictionary when it has not been edited.
static func get_clip(model_key: StringName, clip: StringName) -> Dictionary:
	var clips := get_clips(model_key)
	var found: Variant = clips.get(clip)
	return found if found is Dictionary else {}


static func has_clip(model_key: StringName, clip: StringName) -> bool:
	return not get_clip(model_key, clip).is_empty()


## Stages one clip in memory (keys sorted, values normalised) without writing
## anything, so the editor can preview a slider drag. [method commit] writes.
static func stage_clip(model_key: StringName, clip: StringName, clip_data: Dictionary) -> void:
	_ensure()
	var normalised := _decode_clip(_encode_clip(clip_data))
	if normalised.is_empty():
		return
	if not _models.has(model_key) or not (_models[model_key] is Dictionary):
		_models[model_key] = {}
	_models[model_key][clip] = normalised


## Writes every staged clip to disk.
static func commit() -> Error:
	_ensure()
	return save()


## Drops one clip's edits, restoring the generated / authored clip.
static func erase_clip(model_key: StringName, clip: StringName) -> void:
	_ensure()
	if not _models.has(model_key):
		return
	var clips: Dictionary = _models[model_key]
	clips.erase(clip)
	if clips.is_empty():
		_models.erase(model_key)
	save()


## Forgets everything in memory and re-reads the file.
static func reload() -> void:
	_loaded = false
	_models = {}
	_ensure()


## Writes the store out. Returns OK, or the error the file could not be opened
## with (the in-memory edits stay valid either way).
static func save() -> Error:
	var payload := {"version": VERSION, "models": {}}
	for model_key in _models:
		var clips := {}
		var saved: Dictionary = _models[model_key]
		for clip_name in saved:
			clips[String(clip_name)] = _encode_clip(saved[clip_name])
		payload["models"][String(model_key)] = clips

	var dir := PATH.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	if file == null:
		var err := FileAccess.get_open_error()
		push_error("[AnimStore] cannot write %s: %s" % [PATH, error_string(err)])
		return err
	file.store_string(JSON.stringify(payload, "\t") + "\n")
	file.close()
	return OK


static func _ensure() -> void:
	if _loaded:
		return
	_loaded = true
	_models = {}
	if not FileAccess.file_exists(PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not (parsed is Dictionary):
		push_warning("[AnimStore] %s is not valid JSON; ignoring it" % PATH)
		return
	var raw: Variant = parsed.get("models", {})
	if not (raw is Dictionary):
		return
	for model_key in raw:
		var source: Variant = raw[model_key]
		if not (source is Dictionary):
			continue
		var clips := {}
		for clip_name in source:
			var clip := _decode_clip(source[clip_name])
			if not clip.is_empty():
				clips[StringName(clip_name)] = clip
		if not clips.is_empty():
			_models[StringName(model_key)] = clips


## In-memory clip -> the shape stored on disk (Vector3 written as an array).
static func _encode_clip(clip_data: Dictionary) -> Dictionary:
	var keys := []
	for entry in clip_data.get("keys", []):
		if not (entry is Dictionary):
			continue
		var pose := {}
		var source: Variant = entry.get("pose", {})
		if source is Dictionary:
			for part in source:
				var value: Variant = source[part]
				if value is Vector3:
					pose[String(part)] = [value.x, value.y, value.z]
				elif value is Array and value.size() >= 3:
					pose[String(part)] = [float(value[0]), float(value[1]), float(value[2])]
		keys.append({"t": float(entry.get("t", 0.0)), "pose": pose})
	return {
		"length": float(clip_data.get("length", 1.0)),
		"loop": bool(clip_data.get("loop", false)),
		"keys": keys,
	}


## On-disk shape -> in-memory clip, with keys ordered. Empty when the clip is
## unusable (fewer than two keys), which is how a broken entry is ignored.
static func _decode_clip(data: Variant) -> Dictionary:
	if not (data is Dictionary):
		return {}
	var keys := []
	for entry in data.get("keys", []):
		if not (entry is Dictionary):
			continue
		var pose := {}
		var source: Variant = entry.get("pose", {})
		if source is Dictionary:
			for part in source:
				var value: Variant = source[part]
				if value is Vector3:
					pose[StringName(part)] = value
				elif value is Array and value.size() >= 3:
					pose[StringName(part)] = Vector3(float(value[0]), float(value[1]), float(value[2]))
		keys.append({"t": float(entry.get("t", 0.0)), "pose": pose})
	if keys.size() < 2:
		return {}
	keys.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["t"]) < float(b["t"]))
	return {
		"length": maxf(float(data.get("length", 1.0)), 0.0001),
		"loop": bool(data.get("loop", false)),
		"keys": keys,
	}
