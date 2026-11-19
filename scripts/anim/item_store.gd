extends RefCounted
## Where each held item sits in the hand, saved to res://resources/anim/items.json.
##
## The animation editor's HELD ITEM panel writes these and [HeldItem] reads
## them, so the placement you set in the editor is the one the game uses. An
## entry is an offset from the default grip (the fist, weapon at right angles to
## the forearm): a move in metres, a turn in degrees and a size multiplier.
##
## Entries are per body, per hand and per item, because the same knife sits
## differently in Chara's hand than in Frisk's:
##
##     {
##       "version": 1,
##       "models": {
##         "Papyrus": {                 # rigged model file name (the body)
##           "R": {                     # hand
##             "bone": { "pos": [0, 0, -0.05], "rot": [0, 0, 90], "scale": 1.0 }
##           }
##         }
##       }
##     }
##
## The item name is the model's file name ("bone", "Spear", "knife") or the
## stand-in's style ("trident", "toy_knife"). "*" is used for any item with no
## entry of its own.

const PATH := "res://resources/anim/items.json"
const VERSION := 1

static var _models: Dictionary = {}
static var _loaded: bool = false
## Bumped on every change, so a HeldItem knows to re-read its placement.
static var revision: int = 0


## The stored offset: {pos: Vector3, rot: Vector3 (degrees), scale: float}.
## Identity when nothing was saved.
static func get_offset(model_key: StringName, side: String, item: String) -> Dictionary:
	_ensure()
	var out := {"pos": Vector3.ZERO, "rot": Vector3.ZERO, "scale": 1.0}
	var hands: Variant = _models.get(String(model_key))
	if not (hands is Dictionary):
		return out
	var items: Variant = (hands as Dictionary).get(side)
	if not (items is Dictionary):
		return out
	var entry: Variant = (items as Dictionary).get(item, (items as Dictionary).get("*"))
	if not (entry is Dictionary):
		return out
	out["pos"] = _vec(entry.get("pos"))
	out["rot"] = _vec(entry.get("rot"))
	out["scale"] = clampf(float(entry.get("scale", 1.0)), 0.05, 20.0)
	return out


## The same offset as a transform, relative to the hand slot.
static func get_transform(model_key: StringName, side: String, item: String) -> Transform3D:
	var o := get_offset(model_key, side, item)
	var r: Vector3 = o["rot"]
	var basis := Basis.from_euler(Vector3(deg_to_rad(r.x), deg_to_rad(r.y), deg_to_rad(r.z)))
	return Transform3D(basis.scaled(Vector3.ONE * float(o["scale"])), o["pos"])


## Sets an offset in memory (the preview updates at once). [method save] writes.
static func set_offset(model_key: StringName, side: String, item: String,
		pos: Vector3, rot_degrees: Vector3, item_scale: float) -> void:
	_ensure()
	var key := String(model_key)
	if not (_models.get(key) is Dictionary):
		_models[key] = {}
	if not (_models[key].get(side) is Dictionary):
		_models[key][side] = {}
	var is_default := pos.is_zero_approx() and rot_degrees.is_zero_approx() and is_equal_approx(item_scale, 1.0)
	if is_default:
		_models[key][side].erase(item)
	else:
		_models[key][side][item] = {
			"pos": [snappedf(pos.x, 0.0001), snappedf(pos.y, 0.0001), snappedf(pos.z, 0.0001)],
			"rot": [snappedf(rot_degrees.x, 0.01), snappedf(rot_degrees.y, 0.01), snappedf(rot_degrees.z, 0.01)],
			"scale": snappedf(item_scale, 0.001),
		}
	revision += 1


static func save() -> Error:
	_ensure()
	# Drop empty shells so the file only holds what was actually placed.
	var payload := {"version": VERSION, "models": {}}
	for key in _models:
		var hands := {}
		for side in _models[key]:
			if _models[key][side] is Dictionary and not (_models[key][side] as Dictionary).is_empty():
				hands[side] = _models[key][side]
		if not hands.is_empty():
			payload["models"][key] = hands
	var dir := PATH.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	if file == null:
		var err := FileAccess.get_open_error()
		push_error("[ItemStore] cannot write %s: %s" % [PATH, error_string(err)])
		return err
	file.store_string(JSON.stringify(payload, "\t") + "\n")
	file.close()
	return OK


static func reload() -> void:
	_loaded = false
	_models = {}
	_ensure()
	revision += 1


static func _vec(value: Variant) -> Vector3:
	if value is Array and (value as Array).size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return Vector3.ZERO


static func _ensure() -> void:
	if _loaded:
		return
	_loaded = true
	_models = {}
	if not FileAccess.file_exists(PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not (parsed is Dictionary):
		push_warning("[ItemStore] %s is not valid JSON; ignoring it" % PATH)
		return
	var raw: Variant = parsed.get("models", {})
	if raw is Dictionary:
		_models = raw
