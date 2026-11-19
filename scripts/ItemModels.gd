extends RefCounted

## Model slots for held items and floor pickups.
##
## Each item id (see scripts/ItemPlaceholders.gd for the held ones and
## scripts/maps/pickup.gd for the pickups) has one entry in
## [constant MANIFEST_PATH]. Put a model path in that entry, or drop a file at
## one of the conventional places and leave the entry empty:
##
##   assets/3DModels/Items&Powers/<id>.glb
##   assets/3DModels/Items&Powers/<id>/<id>.glb
##   assets/3DModels/Items&Powers/Weapons/<id>.glb
##
## Either way the callers fall back to the old procedural stand-in when the slot
## is empty, so a half-filled manifest never leaves an item invisible.
##
## Entry fields: model (path), scale (float), rotation (degrees XYZ),
## offset (metres XYZ).

const MANIFEST_PATH := "res://resources/items/models.json"
const SEARCH_DIRS: Array[String] = [
	"res://assets/3DModels/Items&Powers/",
	"res://assets/3DModels/Items&Powers/Weapons/",
]
const EXTENSIONS: Array[String] = ["glb", "gltf", "obj"]
## Held items and pickups, in the order they are listed in the manifest.
const DEFAULT_IDS: Array[StringName] = [
	&"toy_knife", &"tough_glove", &"empty_gun", &"burnt_pan", &"trident",
	&"armor_bandage", &"armor_stained_apron", &"armor_heart_locket",
	&"candy", &"nice_cream", &"pie", &"determination", &"sea_tea", &"temmie_armor",
]

static var _entries: Dictionary = {}
static var _loaded: bool = false
static var _resolved: Dictionary = {}


## Every slot, in manifest order, with the defaults filled in.
static func slots() -> Dictionary:
	_load()
	return _entries


static func slot_ids() -> Array[StringName]:
	_load()
	var out: Array[StringName] = []
	for id in _entries:
		out.append(StringName(id))
	return out


## The file a slot will load: the manifest path, else the first conventional
## file that exists, else "".
static func model_path(id: StringName) -> String:
	_load()
	var key := String(id)
	if _resolved.has(key):
		return _resolved[key]
	var entry: Dictionary = _entries.get(key, {})
	var path := String(entry.get("model", ""))
	if path.is_empty():
		path = _find_conventional(key)
	if not path.is_empty() and not ResourceLoader.exists(path):
		push_warning("[ItemModels] %s model is missing: %s" % [key, path])
		path = ""
	_resolved[key] = path
	return path


## True when a slot has a model behind it (the stand-in is not needed).
static func has_model(id: StringName) -> bool:
	return model_path(id) != ""


## A held item: turned so its longest axis lies along -Z, like the weapons the
## classes already ship. Returns null when the slot is empty.
static func build_held(id: StringName, model_override: String = "") -> Node3D:
	var path := _path_for(id, model_override)
	if path.is_empty():
		return null
	var packed := load(path) as PackedScene
	if packed == null:
		push_warning("[ItemModels] %s is not a scene: %s" % [String(id), path])
		return null
	var inner := ItemModel.build(packed)
	if inner == null:
		push_warning("[ItemModels] %s has no geometry: %s" % [String(id), path])
		return null
	var holder := Node3D.new()
	holder.name = "Item_" + String(id)
	holder.add_child(inner)
	_apply_entry(holder, id)
	return holder


## A floor pickup: left upright and dropped onto the floor, so a model authored
## with its origin anywhere still stands on the ground. Returns null when the
## slot is empty.
static func build_pickup(id: StringName, model_override: String = "") -> Node3D:
	var path := _path_for(id, model_override)
	if path.is_empty():
		return null
	var packed := load(path) as PackedScene
	if packed == null:
		push_warning("[ItemModels] %s is not a scene: %s" % [String(id), path])
		return null
	var inst := packed.instantiate() as Node3D
	if inst == null:
		push_warning("[ItemModels] %s does not instantiate to a Node3D: %s" % [String(id), path])
		return null
	var holder := Node3D.new()
	holder.name = "Pickup_" + String(id)
	holder.add_child(inst)
	_apply_entry(holder, id)
	# Seat it: centre across X/Z, bottom on y = 0.
	var box := ItemModel.bounds(holder)
	holder.position -= Vector3(box.get_center().x, box.position.y, box.get_center().z)
	return holder


## Points a slot at another model file ("" clears it) by rewriting
## [constant MANIFEST_PATH], so the animation editor's picker and the game read
## the same slot. [param item_scale] >= 0 also sets the slot's scale. Returns OK
## or the write error.
static func set_model_path(id: StringName, path: String, item_scale: float = -1.0) -> Error:
	var data: Dictionary = {}
	if FileAccess.file_exists(MANIFEST_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST_PATH))
		if parsed is Dictionary:
			data = parsed
	var items: Dictionary = {}
	if data.get("items") is Dictionary:
		items = data["items"]
	var entry: Dictionary = {}
	if items.get(String(id)) is Dictionary:
		entry = (items[String(id)] as Dictionary).duplicate()
	if not entry.has("scale"):
		entry["scale"] = 1.0
	if not entry.has("rotation"):
		entry["rotation"] = [0, 0, 0]
	if not entry.has("offset"):
		entry["offset"] = [0, 0, 0]
	entry["model"] = path
	if item_scale >= 0.0:
		entry["scale"] = item_scale
	items[String(id)] = entry
	data["items"] = items
	var file := FileAccess.open(MANIFEST_PATH, FileAccess.WRITE)
	if file == null:
		var err := FileAccess.get_open_error()
		push_error("[ItemModels] cannot write %s: %s" % [MANIFEST_PATH, error_string(err)])
		return err
	file.store_string(JSON.stringify(data, "\t") + "\n")
	file.close()
	reload()
	return OK


## Drops the cached lookup, for after editing the manifest.
static func reload() -> void:
	_entries.clear()
	_resolved.clear()
	_loaded = false
	_load()


static func _path_for(id: StringName, model_override: String) -> String:
	if not model_override.is_empty():
		return model_override if ResourceLoader.exists(model_override) else ""
	return model_path(id)


static func _apply_entry(holder: Node3D, id: StringName) -> void:
	var entry: Dictionary = _entries.get(String(id), {})
	holder.scale = Vector3.ONE * float(entry.get("scale", 1.0))
	var rotation: Array = entry.get("rotation", [0, 0, 0])
	var offset: Array = entry.get("offset", [0, 0, 0])
	if rotation.size() == 3:
		holder.rotation_degrees = Vector3(float(rotation[0]), float(rotation[1]), float(rotation[2]))
	if offset.size() == 3:
		holder.position = Vector3(float(offset[0]), float(offset[1]), float(offset[2]))


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var parsed: Variant = null
	if FileAccess.file_exists(MANIFEST_PATH):
		parsed = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST_PATH))
	var raw: Dictionary = {}
	if parsed is Dictionary and (parsed as Dictionary).get("items") is Dictionary:
		raw = (parsed as Dictionary)["items"]
	else:
		push_warning("[ItemModels] %s is missing or invalid; using empty slots" % MANIFEST_PATH)
	# Start from the defaults so a half-written manifest keeps every slot.
	for id in DEFAULT_IDS:
		_entries[String(id)] = {"model": "", "scale": 1.0, "rotation": [0, 0, 0], "offset": [0, 0, 0]}
	for key in raw:
		if not (raw[key] is Dictionary):
			continue
		var entry: Dictionary = _entries.get(String(key), {}).duplicate()
		for field in raw[key]:
			entry[field] = (raw[key] as Dictionary)[field]
		_entries[String(key)] = entry


static func _find_conventional(id: String) -> String:
	for dir in SEARCH_DIRS:
		for ext in EXTENSIONS:
			for candidate in [dir + id + "." + ext, dir + id + "/" + id + "." + ext]:
				if ResourceLoader.exists(candidate):
					return candidate
	return ""
