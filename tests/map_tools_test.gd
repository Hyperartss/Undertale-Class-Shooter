extends Node

## Map Tools harness (addons/map_tools/map_tools_core.gd), without the editor:
## the checker on every built-in map, catching a blocked cart route and a
## buried spawn, the makers, new map from the template, registering a map,
## and the Test play config. Leaves no files behind.
##
## Run with:  godot --headless --path . res://tests/map_tools_test.tscn

const Core := preload("res://addons/map_tools/map_tools_core.gd")
const MapView := preload("res://addons/map_tools/map_view.gd")
const MapList := preload("res://scripts/map_list.gd")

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
	var saved_custom := FileAccess.get_file_as_string(MapList.CUSTOM_PATH) if FileAccess.file_exists(MapList.CUSTOM_PATH) else ""

	# Every built-in map passes the checker for the modes it is built for.
	for m in MapList.MAPS:
		var root := _open(m["scene"])
		await _frames(1)
		var issues := Core.check(root, m["modes"])
		_check("%s passes for %s %s" % [m["id"], str(m["modes"]), str(issues)], issues.is_empty())
		root.queue_free()
		await _frames(1)

	var root := _open("res://scenes/maps/hotland_core.tscn")
	await _frames(1)
	_check("a map is recognised", Core.is_map(root))
	_check("a payload map fails as a capture map", not Core.check(root, [&"capture_points"]).is_empty())
	_check("map materials are offered (%d)" % Core.map_materials(root).size(), Core.map_materials(root).size() >= 4)

	# A block on the cart route is reported.
	var corner: Node3D = root.get_node(^"Objectives/CartRoute/Cart_00")
	var block := Core.make_block(Vector3(3, 2, 3), Core.map_materials(root)[0])
	Core.geometry_parent(root).add_child(block)
	block.global_position = corner.global_position + Vector3(10, 1, 0)
	var issues := Core.check(root, [&"payload"])
	_check("a block on the route is caught %s" % str(issues), issues.any(func(t): return t.contains("runs into Block")))
	# ...and a spawn buried in it.
	var sp := Core.make_spawn("blue", 0)
	root.get_node(^"SpawnPoints").add_child(sp)
	sp.global_position = block.global_position - Vector3(0, 1, 0)
	issues = Core.check(root, [&"payload"])
	_check("a buried spawn is caught", issues.any(func(t): return t.contains("inside Block")))
	block.queue_free()
	sp.queue_free()

	# Makers.
	var route: Node = root.get_node(^"Objectives/CartRoute")
	var next_corner := Core.make_route_corner(route)
	_check("next route corner comes after the last (%s)" % next_corner.name, String(next_corner.name) == "Cart_13")
	next_corner.free()
	var ramp := Core.make_ramp(8, 3, 4, null)
	_check("a ramp has a solid wedge", (ramp.get_node(^"Collision") as CollisionShape3D).shape is ConvexPolygonShape3D)
	ramp.free()
	var pad := Core.make_jump_pad(Vector3.ZERO, Vector3(1, 0, 0), 10, 4)
	_check("a jump pad aims ahead and up", (pad.get("target") as Vector3).is_equal_approx(Vector3(10, 4, 0)))
	pad.free()
	var item := Core.make_pickup("sea_tea")
	_check("an item is the chosen kind", String(item.get("kind")) == "sea_tea")
	item.free()
	root.queue_free()
	await _frames(1)

	var cp := _open("res://scenes/maps/ruins_granary.tscn")
	await _frames(1)
	_check("next point letter after A..E is F", Core.next_point_letter(cp) == "F")
	var p := Core.make_point("F", 6.0, "red")
	cp.get_node(^"Objectives").add_child(p)
	_check("point marker shows its values", p.get("letter") == "F" and is_equal_approx(float(p.get("radius")), 6.0) and int(p.get("start_owner")) == 2)
	p.set("letter", "b")
	_check("letters are tidied (b -> B)", String(p.get_meta(&"letter")) == "B")
	_check("two points with one letter are caught", Core.check(cp, [&"capture_points"]).any(func(t): return t.contains("both called B")))
	cp.queue_free()
	await _frames(1)

	# Spawn point properties write the metadata the game reads.
	var spawn := Core.make_spawn("", 0)
	add_child(spawn)
	spawn.set("team", 2)
	spawn.set("stage", 3)
	_check("spawn team/stage edit the metadata", String(spawn.get_meta(&"team")) == "red" and int(spawn.get_meta(&"stage")) == 3)
	spawn.queue_free()

	# The Map Tools picture: a top-down view of the open map, and its markers.
	var picture := MapView.new()
	picture.size = Vector2(240, 200)
	add_child(picture)
	var viewed := _open("res://scenes/maps/ruins_granary.tscn")
	await _frames(2)
	picture.set_root(viewed)
	await _frames(2)
	var letters: Array = []
	for m in picture._marks:
		if m["kind"] == &"point":
			letters.append(String(m["text"]))
	_check("picture shows the capture points %s" % str(letters), letters.size() == 5 and letters.has("A") and letters.has("E"))
	var inside := 0
	for m in picture._marks:
		var at: Vector2 = picture._to2d(m["p"])
		if at.x >= 0.0 and at.y >= 0.0 and at.x <= picture.size.x and at.y <= picture.size.y:
			inside += 1
	_check("picture keeps every marker on the canvas (%d/%d)" % [inside, picture._marks.size()], inside == picture._marks.size())
	_check("clicking a marker in the picture picks it", picture._mark_at(picture._to2d(picture._marks[0]["p"])) == 0)
	viewed.queue_free()
	await _frames(1)

	var payload_map := _open("res://scenes/maps/hotland_core.tscn")
	await _frames(2)
	picture.set_root(payload_map)
	await _frames(2)
	_check("picture draws the cart route (%d segments)" % picture._segments.size(), picture._segments.size() >= 10)
	picture.set_root(null)
	_check("picture empties with no map", picture._marks.is_empty())
	picture.queue_free()
	payload_map.queue_free()
	await _frames(1)

	# New map from the template, registered for the match setup list.
	var path := Core.new_map("Test Map Zz", [&"deathmatch", &"capture_points"])
	_check("new map file made (%s)" % path, path == "res://scenes/maps/custom/test_map_zz.tscn" and FileAccess.file_exists(path))
	var entry := MapList.get_map(&"test_map_zz")
	_check("new map is in the list", str(entry.get("scene", "")) == path)
	_check("new map is offered for its modes", MapList.supports(&"test_map_zz", &"capture_points") and not MapList.supports(&"test_map_zz", &"payload"))
	var fresh: Node3D = (ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate()
	fresh.set_script(null)
	add_child(fresh)
	await _frames(1)
	_check("new map loads and passes deathmatch", Core.check(fresh, [&"deathmatch"]).is_empty())
	fresh.queue_free()
	Core.register_map("test_map_zz", path, "Renamed", [&"payload"], "x", Color.RED)
	_check("register updates in place", MapList.get_map(&"test_map_zz")["name"] == "RENAMED" and MapList.supports(&"test_map_zz", &"payload"))
	_check("a duplicate name gets its own file", Core.new_map("Test Map Zz", [&"deathmatch"]).ends_with("test_map_zz_2.tscn"))

	# Test play config.
	Core.write_quick_play(path, &"payload", "Sans", 3)
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Core.QUICK_PLAY_PATH))
	_check("test play config written", cfg.get("scene") == path and cfg.get("mode") == "payload" and cfg.get("fighter") == "Sans")

	# Clean up.
	for f in ["test_map_zz.tscn", "test_map_zz_2.tscn"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path("res://scenes/maps/custom/" + f))
	if saved_custom == "":
		DirAccess.remove_absolute(ProjectSettings.globalize_path(MapList.CUSTOM_PATH))
	else:
		var out := FileAccess.open(MapList.CUSTOM_PATH, FileAccess.WRITE)
		out.store_string(saved_custom)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("res://scenes/maps/custom"))
	_check("cleaned up", not FileAccess.file_exists(path))

	print("\n==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if _failures == 0 else "FAILURES", _failures])
	get_tree().quit(1 if _failures > 0 else 0)
