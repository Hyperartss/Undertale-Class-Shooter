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

##
## A clip may also carry "interp": "smooth" (the default, and what older files
## mean) eases in and out of every key; "cubic" runs one continuous curve
## through the keys, so motion flows through a key instead of stopping on it,
## while a held pose (two equal keys) still holds without drifting. A pose may
## carry "bob" (whole body up / down, a fraction of body height) next to its
## part rotations.

const PATH := "res://resources/anim/clips.json"
const INTERP_SMOOTH := "smooth"
const INTERP_CUBIC := "cubic"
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
				elif value is float or value is int:
					pose[String(part)] = float(value)
		keys.append({"t": float(entry.get("t", 0.0)), "pose": pose})
	return {
		"length": float(clip_data.get("length", 1.0)),
		"loop": bool(clip_data.get("loop", false)),
		"interp": _interp_of(clip_data),
		"keys": keys,
	}


static func _interp_of(clip_data: Variant) -> String:
	if clip_data is Dictionary and str(clip_data.get("interp", INTERP_SMOOTH)) == INTERP_CUBIC:
		return INTERP_CUBIC
	return INTERP_SMOOTH


## The pose of [param clip_data] ({length, loop, interp, keys}) at
## [param time] seconds. Shared by the game (mmd_rig.gd) and the animation
## editor's preview, so both play exactly the same curve.
static func sample(clip_data: Dictionary, time: float) -> Dictionary:
	var keys: Array = clip_data.get("keys", [])
	if keys.is_empty():
		return {}
	var n := keys.size()
	if n == 1 or time <= float(keys[0]["t"]):
		return keys[0]["pose"]
	if time >= float(keys[n - 1]["t"]):
		return keys[n - 1]["pose"]
	var i := 0
	while i < n - 2 and time > float(keys[i + 1]["t"]):
		i += 1
	var ta := float(keys[i]["t"])
	var tb := float(keys[i + 1]["t"])
	var span := tb - ta
	var f := 0.0 if span <= 0.0 else clampf((time - ta) / span, 0.0, 1.0)
	var a: Dictionary = keys[i]["pose"]
	var b: Dictionary = keys[i + 1]["pose"]
	if _interp_of(clip_data) != INTERP_CUBIC or span <= 0.0:
		return _mix(a, b, f * f * (3.0 - 2.0 * f))

	# Monotone cubic Hermite: the neighbours set each key's slope, a key that is
	# a peak or a hold gets a flat slope, so the curve never overshoots a pose.
	var loop := bool(clip_data.get("loop", false))
	var length := float(clip_data.get("length", 1.0))
	var prev: Dictionary = {}
	var prev_t := 0.0
	if i > 0:
		prev = keys[i - 1]["pose"]
		prev_t = float(keys[i - 1]["t"])
	elif loop and n > 2:
		prev = keys[n - 2]["pose"]
		prev_t = float(keys[n - 2]["t"]) - length
	var next: Dictionary = {}
	var next_t := 0.0
	if i + 2 < n:
		next = keys[i + 2]["pose"]
		next_t = float(keys[i + 2]["t"])
	elif loop and n > 2:
		next = keys[1]["pose"]
		next_t = float(keys[1]["t"]) + length
	var f2 := f * f
	var f3 := f2 * f
	var h00 := 2.0 * f3 - 3.0 * f2 + 1.0
	var h10 := f3 - 2.0 * f2 + f
	var h01 := -2.0 * f3 + 3.0 * f2
	var h11 := f3 - f2
	var out := {}
	for part in a:
		var va: Variant = a[part]
		var vb: Variant = b.get(part, va)
		if va is Vector3 and vb is Vector3:
			var r := Vector3.ZERO
			for c in 3:
				var p0 := float((va as Vector3)[c])
				var p1 := float((vb as Vector3)[c])
				var m0 := _slope(prev, part, c, prev_t, p0, ta, p1, tb, true)
				var m1 := _slope(next, part, c, next_t, p0, ta, p1, tb, false)
				r[c] = h00 * p0 + h10 * span * m0 + h01 * p1 + h11 * span * m1
			out[part] = r
		elif (va is float or va is int) and (vb is float or vb is int):
			var q0 := float(va)
			var q1 := float(vb)
			var s0 := _slope(prev, part, -1, prev_t, q0, ta, q1, tb, true)
			var s1 := _slope(next, part, -1, next_t, q0, ta, q1, tb, false)
			out[part] = h00 * q0 + h10 * span * s0 + h01 * q1 + h11 * span * s1
		else:
			out[part] = va
	for part in b:
		if not out.has(part):
			out[part] = b[part]
	return out


## Slope at one end of the segment (p0 at ta, p1 at tb) for one channel, from
## the neighbouring key [param other] (before ta when [param at_start], after
## tb otherwise). Flat at a peak, a hold, or with no neighbour.
static func _slope(other: Dictionary, part: Variant, c: int, other_t: float,
		p0: float, ta: float, p1: float, tb: float, at_start: bool) -> float:
	if other.is_empty() or not other.has(part):
		return 0.0
	var ov: Variant = other[part]
	var o := 0.0
	if c >= 0:
		if not (ov is Vector3):
			return 0.0
		o = float((ov as Vector3)[c])
	elif ov is float or ov is int:
		o = float(ov)
	else:
		return 0.0
	var h_mid := tb - ta
	var d_mid := (p1 - p0) / h_mid
	var h_out := (ta - other_t) if at_start else (other_t - tb)
	if h_out <= 0.0:
		return 0.0
	var d_out := (p0 - o) / h_out if at_start else (o - p1) / h_out
	if d_out * d_mid <= 0.0:
		return 0.0
	# Weighted harmonic mean (Fritsch-Butland), which keeps the curve monotone.
	var h0 := h_out if at_start else h_mid
	var h1 := h_mid if at_start else h_out
	var d0 := d_out if at_start else d_mid
	var d1 := d_mid if at_start else d_out
	return 3.0 * (h0 + h1) / ((2.0 * h1 + h0) / d0 + (h1 + 2.0 * h0) / d1)


static func _mix(a: Dictionary, b: Dictionary, f: float) -> Dictionary:
	var out := {}
	for part in a:
		var va: Variant = a[part]
		var vb: Variant = b.get(part, va)
		if va is Vector3 and vb is Vector3:
			out[part] = (va as Vector3).lerp(vb, f)
		elif (va is float or va is int) and (vb is float or vb is int):
			out[part] = lerpf(float(va), float(vb), f)
		else:
			out[part] = va
	for part in b:
		if not out.has(part):
			out[part] = b[part]
	return out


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
				elif value is float or value is int:
					pose[StringName(part)] = float(value)
		keys.append({"t": float(entry.get("t", 0.0)), "pose": pose})
	if keys.size() < 2:
		return {}
	keys.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["t"]) < float(b["t"]))
	return {
		"length": maxf(float(data.get("length", 1.0)), 0.0001),
		"loop": bool(data.get("loop", false)),
		"interp": _interp_of(data),
		"keys": keys,
	}
