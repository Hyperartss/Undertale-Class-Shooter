extends Node

## Lighting + item slots harness:
## every built-in map gets a sky, SSAO, SSIL, fog and a shadow-casting sun from
## scripts/BiomeLook.gd; only the caves get volumetric fog; unknown maps fall
## back to the default biome; and every item slot resolves to nothing today,
## then to a real model when one is passed in.
##
## Run with:  godot --headless --path . res://tests/lighting_test.tscn

const BiomeLook := preload("res://scripts/BiomeLook.gd")
const MapList := preload("res://scripts/map_list.gd")
const ItemModels := preload("res://scripts/ItemModels.gd")
const UTStyle := preload("res://scripts/ui/ut_style.gd")
const CombatKit := preload("res://scripts/CombatKit.gd")

var _failures: int = 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _open(path: String) -> Node3D:
	var root: Node3D = (load(path) as PackedScene).instantiate()
	# The arena registers with GameManager on _ready; keep it out of the way.
	root.set_script(null)
	add_child(root)
	return root

func _ready() -> void:
	await _frames(2)

	for m in MapList.MAPS:
		var root := _open(m["scene"])
		await _frames(1)
		BiomeLook.apply(root, m["id"])

		var we := root.get_node_or_null(^"Lighting/WorldEnvironment") as WorldEnvironment
		_check("%s has a WorldEnvironment" % m["id"], we != null)
		var env: Environment = we.environment if we != null else null
		_check("%s draws a sky, not a flat clear colour" % m["id"],
			env != null and env.background_mode == Environment.BG_SKY and env.sky != null)
		_check("%s has a sky material" % m["id"],
			env != null and env.sky != null and env.sky.sky_material != null)
		_check("%s enables SSAO and SSIL" % m["id"], env != null and env.ssao_enabled and env.ssil_enabled)
		_check("%s lights from the sky" % m["id"],
			env != null and (env.ambient_light_source == Environment.AMBIENT_SOURCE_SKY
				or env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR))

		var sun := root.get_node_or_null(^"Lighting/Sun") as DirectionalLight3D
		_check("%s sun casts shadows" % m["id"], sun != null and sun.shadow_enabled)
		if env != null and env.sky != null and env.sky.sky_material is ShaderMaterial and sun != null:
			var disc: Vector3 = (env.sky.sky_material as ShaderMaterial).get_shader_parameter(&"sun_dir")
			_check("%s sky sun lines up with the light" % m["id"],
				disc.distance_to(sun.global_basis.z.normalized()) < 0.01)
		_check("%s sun uses split shadows" % m["id"],
			sun != null and sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)

		var biome := BiomeLook.biome_for(m["id"])
		var want_vol: bool = biome == &"waterfall" or biome == &"hotland"
		_check("%s volumetric fog %s" % [m["id"], "on" if want_vol else "off"],
			env != null and env.volumetric_fog_enabled == want_vol)

		root.queue_free()
		await _frames(1)

	_check("a custom map falls back to %s" % BiomeLook.DEFAULT_BIOME,
		BiomeLook.biome_for(&"my_arena") == BiomeLook.DEFAULT_BIOME)
	_check("a themed custom map still picks a biome",
		BiomeLook.biome_for(&"snow_cave") == &"snowdin")
	_check("a scene path resolves to its map id",
		BiomeLook.id_for_path("res://scenes/maps/snowdin.tscn") == &"snowdin")
	_check("the look table has every biome",
		BiomeLook.LOOKS.size() == BiomeLook.BIOMES.size())

	# The replacement assets that are wired up: the cut SOUL sprite, the GAME
	# OVER art and the converted Toy Knife model.
	_check("the cut SOUL sprite loads", ResourceLoader.exists("res://assets/ui/souls/red.png"))
	_check("the GAME OVER art loads", ResourceLoader.exists("res://assets/ui/game_over.png"))
	var cursor := UTStyle.heart_icon()
	_check("the menu cursor uses the 20x16 SOUL sprite",
		cursor != null and cursor.get_width() == 20 and cursor.get_height() == 16)

	ItemModels.reload()
	var slots := ItemModels.slot_ids()
	_check("all %d item slots are listed (%d)" % [ItemModels.DEFAULT_IDS.size(), slots.size()],
		slots.size() == ItemModels.DEFAULT_IDS.size())
	var empty := 0
	for id in ItemModels.DEFAULT_IDS:
		if not ItemModels.has_model(id):
			empty += 1
	# Every slot but the Toy Knife is still on its stand-in.
	_check("empty slots fall back to stand-ins (%d/%d)" % [empty, ItemModels.DEFAULT_IDS.size()],
		empty == ItemModels.DEFAULT_IDS.size() - 1)
	_check("the Toy Knife slot uses the converted model", ItemModels.has_model(&"toy_knife"))
	# Every ability sound the kit table names has a file on disk, so a rename
	# cannot silently mute an ability.
	var missing_sfx: Array = []
	for effect in CombatKit.ABILITY_SFX:
		var file: String = String(CombatKit.ABILITY_SFX[effect][0])
		if not ResourceLoader.exists("res://assets/sounds/abilities/" + file):
			missing_sfx.append(file)
	# Per-fighter takes are picked by kit, not by effect, so they need their own
	# sweep: a dropped .import leaves the file on disk but ResourceLoader can't
	# see it, which is exactly how they stayed silent before.
	for kit in CombatKit.KIT_SFX:
		for effect in CombatKit.KIT_SFX[kit]:
			var file: String = String(CombatKit.KIT_SFX[kit][effect][0])
			if not ResourceLoader.exists("res://assets/sounds/abilities/" + file):
				missing_sfx.append("%s/%s" % [kit, file])
	_check("every ability and per-fighter sound exists (%d effects, %d kit clips)"
			% [CombatKit.ABILITY_SFX.size(), CombatKit.KIT_SFX.size()],
		missing_sfx.is_empty())
	if not missing_sfx.is_empty():
		print("     missing: ", missing_sfx)

	var toy := ItemModels.build_held(&"toy_knife")
	var toy_length := 0.0
	if toy != null:
		var toy_box := ItemModel.bounds(toy)
		toy_length = maxf(toy_box.size.x, maxf(toy_box.size.y, toy_box.size.z))
		toy.free()
	_check("the Toy Knife is knife-sized (%.2f m)" % toy_length, toy_length > 0.2 and toy_length < 0.5)

	var knife := "res://assets/3DModels/Items&Powers/Weapons/Chara's knife/knife.glb"
	var held := ItemModels.build_held(&"toy_knife", knife)
	_check("a held item slot builds a dropped-in model", held != null)
	if held != null:
		held.free()
	var pickup := ItemModels.build_pickup(&"candy", knife)
	_check("a pickup slot builds and seats a model on the floor",
		pickup != null and absf(ItemModel.bounds(pickup).position.y) < 0.01)
	if pickup != null:
		pickup.free()

	print("ALL CHECKS PASSED" if _failures == 0 else "%d FAILURE(S)" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)
