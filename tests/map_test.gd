extends Node

## Map validation, for every map in scripts/map_list.gd:
##   * the scene loads and the navmesh bakes
##   * spawn points stand on a floor and aren't inside geometry
##   * healing items sit on a floor
##   * every spawn and every item is reachable on the navmesh from spawn 1
##     (except high spots only reachable by jump pad, which are reported)
##   * every jump pad lands on solid ground
##
## Run with:  godot --headless --path . res://tests/map_test.tscn

const MapList := preload("res://scripts/map_list.gd")

var _failures := 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])

func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func _ready() -> void:
	await _frames(2)
	for m in MapList.MAPS:
		await _check_map(m)
	print("\n==== %s (%d failure(s)) ====" % ["ALL CHECKS PASSED" if _failures == 0 else "FAILURES", _failures])
	get_tree().quit(1 if _failures > 0 else 0)

func _floor_below(space: PhysicsDirectSpaceState3D, p: Vector3, reach: float) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.3, p + Vector3.DOWN * reach)
	q.collision_mask = 1
	return space.intersect_ray(q)

func _inside_geometry(space: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.45
	cap.height = 1.6
	q.shape = cap
	q.transform = Transform3D(Basis.IDENTITY, p + Vector3.UP * 1.0)
	q.collision_mask = 1
	return not space.intersect_shape(q, 1).is_empty()

func _check_map(m: Dictionary) -> void:
	var tag: String = m["name"]
	var packed = load(m["scene"])
	_check("%s: scene loads" % tag, packed != null)
	if packed == null:
		return
	var arena: Node3D = packed.instantiate()
	add_child(arena)
	await _frames(4)
	var region: NavigationRegion3D = arena.get_node("NavigationRegion3D")
	_check("%s: navmesh baked (%d polys)" % [tag, region.navigation_mesh.get_polygon_count()],
			region.navigation_mesh.get_polygon_count() > 50)
	var space := arena.get_world_3d().direct_space_state
	var nav_map := region.get_navigation_map()
	# The navigation map syncs asynchronously; wait until it answers queries.
	var probe: Vector3 = arena.get_node("SpawnPoints").get_child(0).global_position
	for i in 240:
		if NavigationServer3D.map_get_closest_point(nav_map, probe).distance_to(probe) < 3.0:
			break
		await _frames(1)

	var spawns: Array = arena.get_node("SpawnPoints").get_children()
	_check("%s: has >= 12 spawns (%d)" % [tag, spawns.size()], spawns.size() >= 12)
	var bad_spawns: Array[String] = []
	for sp in spawns:
		var p: Vector3 = sp.global_position
		var fl := _floor_below(space, p, 1.0)
		if fl.is_empty() or _inside_geometry(space, p):
			bad_spawns.append("%s %s" % [sp.name, p])
	_check("%s: spawns on open floor %s" % [tag, bad_spawns], bad_spawns.is_empty())

	var items: Array = []
	var pads: Array = []
	for n in arena.get_node("Items").get_children():
		if n.get("target") != null:
			pads.append(n)
		else:
			items.append(n)
	var bad_items: Array[String] = []
	for it in items:
		var fl := _floor_below(space, it.global_position, 1.5)
		if fl.is_empty() or _inside_geometry(space, it.global_position):
			bad_items.append("%s(%s) %s" % [it.name, it.kind, it.global_position])
	_check("%s: items on open floor %s" % [tag, bad_items], bad_items.is_empty())

	var bad_pads: Array[String] = []
	for pad in pads:
		var t: Vector3 = pad.target
		if _floor_below(space, t, 1.5).is_empty() or _inside_geometry(space, t):
			bad_pads.append("%s -> %s" % [pad.name, t])
	_check("%s: jump pads land on floor %s" % [tag, bad_pads], bad_pads.is_empty())

	# Reachability on the navmesh from the first spawn.
	var origin: Vector3 = spawns[0].global_position
	var unreachable: Array[String] = []
	var targets: Array = []
	for sp in spawns:
		targets.append([sp.name, sp.global_position])
	for it in items:
		targets.append([String(it.name) + "(" + it.kind + ")", it.global_position])
	var pad_only: Array[String] = []
	for t in targets:
		var path := NavigationServer3D.map_get_path(nav_map, origin, t[1], true)
		var end: Vector3 = path[path.size() - 1] if path.size() > 0 else Vector3(INF, INF, INF)
		var ok := path.size() > 0 and Vector2(end.x, end.z).distance_to(Vector2(t[1].x, t[1].z)) < 2.0 \
				and absf(end.y - t[1].y) < 1.6
		if not ok:
			# Pad-only spots are fine as long as a pad lands there.
			var by_pad := false
			for pad in pads:
				if (pad.target as Vector3).distance_to(t[1]) < 6.0:
					by_pad = true
			if by_pad:
				pad_only.append(t[0])
			else:
				unreachable.append("%s %s" % [t[0], t[1]])
	_check("%s: everything reachable on foot %s" % [tag, unreachable], unreachable.is_empty())
	if not pad_only.is_empty():
		print("      (%s: reached only by jump pad: %s)" % [tag, pad_only])

	arena.queue_free()
	GameManager.spawn_points.clear()
	await _frames(3)
