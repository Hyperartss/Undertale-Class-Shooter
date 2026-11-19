@tool
extends RefCounted
## The work behind the Map Tools panel (addons/map_tools/dock.gd), kept apart
## from the UI so it can be tested without the editor (tests/map_tools_test).
##
## Everything here works on a map scene's root node (an arena.gd scene: the
## generated maps, the template, or one you made). The "make_*" functions only
## build nodes; the dock adds them to the scene with undo.

const SpawnScene := preload("res://scenes/entities/spawn_point.tscn")
const PickupScript := preload("res://scripts/maps/pickup.gd")
const JumpPadScript := preload("res://scripts/maps/jump_pad.gd")
const PointMarker := preload("res://scripts/maps/point_marker.gd")
const RouteCorner := preload("res://scripts/maps/route_corner.gd")
const CartRoute := preload("res://scripts/maps/cart_route.gd")
const MapList := preload("res://scripts/map_list.gd")

const TEMPLATE_SCENE := "res://scenes/maps/_template.tscn"
const CUSTOM_DIR := "res://scenes/maps/custom"
const QUICK_PLAY_PATH := "user://quick_play.json"
const ITEM_KINDS: Array[String] = ["candy", "nice_cream", "pie", "determination", "sea_tea", "temmie_armor"]
const MODES: Array[StringName] = [&"deathmatch", &"capture_points", &"payload"]


# ------------------------------------------------------------------ shape

static func is_map(root: Node) -> bool:
	return root != null and root.get_node_or_null(^"SpawnPoints") != null \
			and root.get_node_or_null(^"NavigationRegion3D") != null


## Where solid blocks go: under the navigation region, so bots path round them.
static func geometry_parent(root: Node) -> Node3D:
	var region := root.get_node_or_null(^"NavigationRegion3D") as Node3D
	if region == null:
		return null
	var geo := region.get_node_or_null(^"WorldGeometry") as Node3D
	return geo if geo != null else region


static func items_parent(root: Node) -> Node3D:
	return root.get_node_or_null(^"Items") as Node3D


## Objectives and Objectives/CartRoute, made if missing. Returns
## {objectives, route, created: [[node, parent], ...]} so the dock can add
## the new containers (in that order) with undo.
static func objectives(root: Node, with_route: bool) -> Dictionary:
	var created: Array = []
	var obj := root.get_node_or_null(^"Objectives") as Node3D
	if obj == null:
		obj = Node3D.new()
		obj.name = "Objectives"
		created.append([obj, root])
	var route: Node3D = null
	if with_route:
		route = obj.get_node_or_null(^"CartRoute") as Node3D
		if route == null:
			route = Node3D.new()
			route.name = "CartRoute"
			route.set_script(CartRoute)
			created.append([route, obj])
	return {"objectives": obj, "route": route, "created": created}


# ------------------------------------------------------------------ makers

static func make_spawn(team: String, stage: int) -> Node3D:
	var sp: Node3D = SpawnScene.instantiate()
	sp.set_meta(&"team", team)
	sp.set_meta(&"stage", stage)
	sp.name = "Spawn"
	return sp


static func next_point_letter(root: Node) -> String:
	var used := {}
	var obj := root.get_node_or_null(^"Objectives")
	if obj != null:
		for c in obj.get_children():
			if c.has_meta(&"letter"):
				used[String(c.get_meta(&"letter"))] = true
	for code in range(65, 91):
		var letter := String.chr(code)
		if not used.has(letter):
			return letter
	return "Z"


static func make_point(letter: String, radius: float = 5.5, owner: String = "") -> Marker3D:
	var p := Marker3D.new()
	p.set_script(PointMarker)
	p.name = "Point_" + letter
	p.set_meta(&"letter", letter)
	p.set_meta(&"radius", radius)
	p.set_meta(&"owner", owner)
	return p


## A route corner named to come after the last one (Cart_00, Cart_01...).
static func make_route_corner(route: Node) -> Marker3D:
	var top := -1
	if route != null:
		for c in route.get_children():
			var n := String(c.name)
			if n.begins_with("Cart_") and n.substr(5).is_valid_int():
				top = maxi(top, int(n.substr(5)))
	var m := Marker3D.new()
	m.set_script(RouteCorner)
	m.name = "Cart_%02d" % (top + 1)
	m.set_meta(&"checkpoint", false)
	m.set_meta(&"rollback", false)
	return m


static func make_pickup(kind: String) -> Area3D:
	var item := Area3D.new()
	item.set_script(PickupScript)
	item.set("kind", kind if ITEM_KINDS.has(kind) else "candy")
	item.name = "Item_" + kind
	return item


## A jump pad that lands [param reach] metres ahead of where it stands,
## [param rise] metres up. Move its Target in the Inspector to aim it.
static func make_jump_pad(at: Vector3, forward: Vector3, reach: float = 10.0, rise: float = 4.0) -> Area3D:
	var pad := Area3D.new()
	pad.set_script(JumpPadScript)
	pad.name = "JumpPad"
	var flat := Vector3(forward.x, 0, forward.z)
	flat = flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD
	pad.set("target", at + flat * reach + Vector3.UP * rise)
	pad.set("apex_height", 2.5)
	return pad


## A solid box (walkable, collides, baked into the bots' navigation).
static func make_block(size: Vector3, material: Material) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Block"
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = material
	body.add_child(mesh)
	var col := CollisionShape3D.new()
	col.name = "Collision"
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	return body


## A solid ramp [param run] long rising [param rise] metres, [param width]
## wide. It climbs toward its local -X; turn it with the rotate gizmo.
static func make_ramp(run: float, rise: float, width: float, material: Material) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Ramp"
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	var prism := PrismMesh.new()
	prism.left_to_right = 0.0
	prism.size = Vector3(run, rise, width)
	mesh.mesh = prism
	mesh.material_override = material
	body.add_child(mesh)
	var col := CollisionShape3D.new()
	col.name = "Collision"
	var shape := ConvexPolygonShape3D.new()
	var hx := run / 2.0
	var hy := rise / 2.0
	var hz := width / 2.0
	var pts := PackedVector3Array()
	for z in [-hz, hz]:
		pts.append(Vector3(-hx, -hy, z))
		pts.append(Vector3(hx, -hy, z))
		pts.append(Vector3(-hx, hy, z))
	shape.points = pts
	col.shape = shape
	body.add_child(col)
	return body


## The materials this map already uses, so new blocks can match it.
static func map_materials(root: Node) -> Array[Material]:
	var out: Array[Material] = []
	var geo := geometry_parent(root)
	if geo == null:
		return out
	for body in geo.get_children():
		for c in body.get_children():
			if c is MeshInstance3D and c.material_override != null and not out.has(c.material_override):
				out.append(c.material_override)
	return out


static func material_label(mat: Material) -> String:
	if mat == null:
		return "(none)"
	if mat.resource_name != "":
		return mat.resource_name
	var tex: Variant = mat.get("albedo_texture")
	if tex is Texture2D and (tex as Texture2D).resource_path != "":
		return (tex as Texture2D).resource_path.get_file().get_basename()
	var col: Variant = mat.get("albedo_color")
	if col is Color:
		return "#" + (col as Color).to_html(false)
	return "material"


# ------------------------------------------------------------------ checking

## Everything solid in the map as world-space boxes: [name, AABB, round],
## where round is [centre, radius] for an upright cylinder (else null), so a
## spawn beside a round pillar is not mistaken for one inside its corner.
static func solid_boxes(root: Node) -> Array:
	var out: Array = []
	var geo := geometry_parent(root)
	if geo == null:
		return out
	for body in geo.get_children():
		if not (body is StaticBody3D):
			continue
		for c in body.get_children():
			if c is CollisionShape3D and c.shape != null:
				var box := _shape_aabb(c.shape)
				var xf := (c as Node3D).global_transform
				var round = null
				if c.shape is CylinderShape3D and xf.basis.y.normalized().dot(Vector3.UP) > 0.99:
					round = [xf.origin, (c.shape as CylinderShape3D).radius * xf.basis.get_scale().x]
				out.append([String(body.name), xf * box, round])
	return out


static func _shape_aabb(shape: Shape3D) -> AABB:
	if shape is BoxShape3D:
		var size: Vector3 = (shape as BoxShape3D).size
		return AABB(-size / 2.0, size)
	if shape is CylinderShape3D:
		var c := shape as CylinderShape3D
		return AABB(Vector3(-c.radius, -c.height / 2.0, -c.radius), Vector3(c.radius * 2.0, c.height, c.radius * 2.0))
	if shape is ConvexPolygonShape3D:
		var pts := (shape as ConvexPolygonShape3D).points
		if pts.is_empty():
			return AABB()
		var box := AABB(pts[0], Vector3.ZERO)
		for p in pts:
			box = box.expand(p)
		return box
	return AABB()


static func _is_ground(name: String) -> bool:
	return name.begins_with("Floor") or name.begins_with("Wall_") or name.contains("Ramp")


## Spawns, objectives and the cart route checked against the map's modes.
## Returns readable problems; empty means the map is good to play.
## [param modes] defaults to the modes the map is registered for.
static func check(root: Node, modes: Array = []) -> Array[String]:
	var issues: Array[String] = []
	if not is_map(root):
		issues.append("This scene is not a map (it needs SpawnPoints and NavigationRegion3D).")
		return issues
	if modes.is_empty():
		modes = registered_modes(root)
	var boxes := solid_boxes(root)

	# --- spawns
	var counts := {"": 0, "blue": 0, "red": 0}
	for sp in root.get_node(^"SpawnPoints").get_children():
		if not (sp is Node3D):
			continue
		var tag := String(sp.get_meta(&"team", ""))
		counts[tag] = int(counts.get(tag, 0)) + 1
		var feet: Vector3 = (sp as Node3D).global_position
		for b in boxes:
			if _is_ground(String(b[0])):
				continue
			var body: AABB = b[1]
			# Anything low enough to step onto is floor, not an obstruction.
			if body.end.y <= feet.y + 0.55:
				continue
			var person := AABB(feet + Vector3(-0.4, 0.2, -0.4), Vector3(0.8, 1.5, 0.8))
			if b[2] != null:
				var centre: Vector3 = b[2][0]
				if Vector2(feet.x - centre.x, feet.z - centre.z).length() >= float(b[2][1]) + 0.4:
					continue
			if body.intersects(person):
				issues.append("Spawn %s at %s is inside %s." % [sp.name, _v(feet), b[0]])
				break
	var total := int(counts[""]) + int(counts["blue"]) + int(counts["red"])
	if modes.has(&"deathmatch") and total < 8:
		issues.append("Deathmatch wants at least 8 spawns (has %d)." % total)
	for team in ["blue", "red"]:
		if (modes.has(&"capture_points") or modes.has(&"payload")) and int(counts[team]) < 3:
			issues.append("Team modes want at least 3 %s spawns (has %d)." % [team.to_upper(), int(counts[team])])

	# --- capture points
	var obj := root.get_node_or_null(^"Objectives")
	var letters: Array[String] = []
	if obj != null:
		for c in obj.get_children():
			if c.has_meta(&"letter"):
				var letter := String(c.get_meta(&"letter"))
				if letters.has(letter):
					issues.append("Two capture points are both called %s." % letter)
				letters.append(letter)
	if modes.has(&"capture_points") and letters.size() < 3:
		issues.append("Capture Points wants at least 3 points (has %d). Without them the mode guesses spots from spawns." % letters.size())

	# --- cart route
	var route := obj.get_node_or_null(^"CartRoute") if obj != null else null
	var corners: Array = []
	if route != null:
		for c in route.get_children():
			if c is Marker3D:
				corners.append(c)
		corners.sort_custom(func(a, b): return String(a.name) < String(b.name))
	if modes.has(&"payload"):
		if corners.size() < 2:
			issues.append("Payload wants a cart route of at least 2 corners (has %d)." % corners.size())
		else:
			var length := 0.0
			var cps := 0
			for i in corners.size():
				if bool(corners[i].get_meta(&"checkpoint", false)):
					cps += 1
				if i + 1 < corners.size():
					var a: Vector3 = corners[i].global_position
					var b2: Vector3 = corners[i + 1].global_position
					length += a.distance_to(b2)
					var blocker := _route_blocker(a, b2, boxes)
					if blocker != "":
						issues.append("The cart route from %s to %s runs into %s." % [corners[i].name, corners[i + 1].name, blocker])
			if length < 40.0:
				issues.append("The cart route is only %d m long; payload wants 100 m or more." % int(length))
			if cps == 0:
				issues.append("No checkpoints on the cart route (tick Checkpoint on a corner).")
	return issues


## The first solid the cart would hit between [param a] and [param b], or "".
static func _route_blocker(a: Vector3, b: Vector3, boxes: Array) -> String:
	var steps := maxi(int(a.distance_to(b) / 0.5), 1)
	for i in steps + 1:
		var p := a.lerp(b, float(i) / steps)
		var cart := AABB(p + Vector3(-1.2, 0.3, -1.2), Vector3(2.4, 1.6, 2.4))
		for box in boxes:
			if _is_ground(String(box[0])):
				continue
			if (box[1] as AABB).intersects(cart):
				return String(box[0])
	return ""


static func _v(p: Vector3) -> String:
	return "(%d, %d, %d)" % [roundi(p.x), roundi(p.y), roundi(p.z)]


# ------------------------------------------------------------------ registry

## The modes [param root]'s map is registered for (built-in or custom).
static func registered_modes(root: Node) -> Array:
	var path := String(root.scene_file_path)
	for m in MapList.all():
		if String(m["scene"]) == path:
			return m.get("modes", [])
	return [&"deathmatch"]


static func registered_entry(scene_path: String) -> Dictionary:
	for m in MapList.all():
		if String(m["scene"]) == scene_path:
			return m
	return {}


## Adds or updates a map in resources/maps/custom_maps.json.
static func register_map(id: String, scene_path: String, display_name: String, modes: Array,
		blurb: String, color: Color) -> Error:
	var data := {"maps": []}
	if FileAccess.file_exists(MapList.CUSTOM_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MapList.CUSTOM_PATH))
		if parsed is Dictionary and parsed.get("maps") is Array:
			data = parsed
	var entry := {
		"id": id, "scene": scene_path, "name": display_name,
		"modes": modes.map(func(m): return String(m)),
		"blurb": blurb, "size": "CUSTOM",
		"color": "#" + color.to_html(false), "bg": "#" + (color.darkened(0.88)).to_html(false),
	}
	var maps: Array = data["maps"]
	var replaced := false
	for i in maps.size():
		if String(maps[i].get("id", "")) == id:
			maps[i] = entry
			replaced = true
	if not replaced:
		maps.append(entry)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(MapList.CUSTOM_PATH.get_base_dir()))
	var f := FileAccess.open(MapList.CUSTOM_PATH, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(data, "\t") + "\n")
	return OK


## A safe id from a display name: "My Cool Map!" -> "my_cool_map".
static func id_from_name(display_name: String) -> String:
	var out := ""
	for ch in display_name.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			out += ch
		elif not out.ends_with("_"):
			out += "_"
	out = out.strip_edges().trim_prefix("_").trim_suffix("_")
	return out if out != "" else "custom_map"


## Copies the template into scenes/maps/custom/<id>.tscn, names it, and
## registers it. Returns the new scene's path, or "" on failure.
static func new_map(display_name: String, modes: Array) -> String:
	var id := id_from_name(display_name)
	var path := "%s/%s.tscn" % [CUSTOM_DIR, id]
	var n := 2
	while FileAccess.file_exists(path):
		id = "%s_%d" % [id_from_name(display_name), n]
		path = "%s/%s.tscn" % [CUSTOM_DIR, id]
		n += 1
	if not FileAccess.file_exists(TEMPLATE_SCENE):
		push_error("[MapTools] the template map is missing: " + TEMPLATE_SCENE)
		return ""
	var text := FileAccess.get_file_as_string(TEMPLATE_SCENE)
	# A fresh scene: no uid (Godot assigns one), its own id and name.
	text = text.replace(' uid="uid://map__template"', "")
	text = text.replace('map_id = &"_template"', 'map_id = &"%s"' % id)
	text = text.replace('map_name = "New Map"', 'map_name = "%s"' % display_name.replace('"', "'"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CUSTOM_DIR))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(text)
	f.close()
	register_map(id, path, display_name, modes, "A custom map.", Color(1, 1, 0.4))
	return path


# ------------------------------------------------------------------ test play

## What tools/quick_play.tscn starts: this scene, in this mode, as this fighter.
static func write_quick_play(scene_path: String, mode: StringName, fighter: String, bots: int) -> Error:
	var f := FileAccess.open(QUICK_PLAY_PATH, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify({"scene": scene_path, "mode": String(mode), "fighter": fighter, "bots": bots}))
	return OK
