extends Area3D

const ItemModels := preload("res://scripts/ItemModels.gd")
const UTStyle := preload("res://scripts/ui/ut_style.gd")

## An item lying on the floor, Quake-style: walk over it to take it, and it
## comes back after a while. The items are Undertale's own. Three heal; three
## are powerups (Quake's quad, haste and armour) on long timers, so holding
## the spot they spawn on is worth fighting over.
##
## Bots find these through the "pickups" group (see bot.gd) and go for them
## when hurt. Placed by tools/build_maps.py.

const KINDS := {
	"candy": {
		"name": "Monster Candy", "heal": 25.0, "respawn": 12.0,
		"color": Color(1.0, 1.0, 1.0, 1.0), "accent": Color(0.4, 0.75, 1.0, 1.0),
	},
	"nice_cream": {
		"name": "Nice Cream", "heal": 50.0, "respawn": 20.0,
		"color": Color(0.55, 0.85, 1.0, 1.0), "accent": Color(1.0, 0.85, 0.55, 1.0),
	},
	"pie": {
		"name": "Butterscotch Pie", "heal": 999.0, "respawn": 40.0,
		"color": Color(1.0, 0.72, 0.25, 1.0), "accent": Color(0.75, 0.45, 0.15, 1.0),
	},
	# ---- powerups -------------------------------------------------------
	# Quad damage: a red SOUL. Double damage for 20 s.
	"determination": {
		"name": "DETERMINATION", "heal": 0.0, "respawn": 75.0, "power": "damage",
		"value": 2.0, "duration": 20.0,
		"color": Color(1.0, 0.12, 0.12, 1.0), "accent": Color(1.0, 0.85, 0.2, 1.0),
		"line": "* %s is filled with DETERMINATION.",
	},
	# Haste: Sea Tea makes your SPEED go up.
	"sea_tea": {
		"name": "Sea Tea", "heal": 0.0, "respawn": 50.0, "power": "speed",
		"value": 1.35, "duration": 18.0,
		"color": Color(0.25, 0.95, 0.8, 1.0), "accent": Color(0.9, 0.95, 1.0, 1.0),
		"line": "* %s drank the Sea Tea. SPEED up!",
	},
	# Armour: Temmie Armor soaks the next 75 damage.
	"temmie_armor": {
		"name": "Temmie Armor", "heal": 0.0, "respawn": 45.0, "power": "shield",
		"value": 75.0, "duration": 0.0,
		"color": Color(0.75, 0.8, 0.95, 1.0), "accent": Color(1.0, 0.8, 0.3, 1.0),
		"line": "* %s put on the temmie armor. tem approve.",
	},
}

## Food models that stand in for a heal pickup. Each respawn picks one at
## random, so a candy spot might hold a Spider Donut one minute and a
## Glamburger the next. The heal stays the pickup's own; only the look and the
## name change. "" keeps the built-in primitives (the Monster Candy, the Nice
## Cream). Models: Mettaton foods and the Spider Bake Sale by their MMD author
## (see the README in each folder).
const FOOD_DIR := "res://assets/3DModels/Items&Powers/Healing/"
const FOOD_VARIANTS := {
	"candy": [
		{"name": "Monster Candy", "model": ""},
		{"name": "Spider Donut", "model": "spiderbakesale/spider_donut.glb", "size": 0.6, "tilt": 60.0},
		{"name": "Spider Cider", "model": "spiderbakesale/spider_cider.glb", "size": 0.7},
		{"name": "Starfait", "model": "mttfood/starfait.glb", "size": 0.7},
		{"name": "Glamburger", "model": "mttfood/glamburger.glb", "size": 0.6},
	],
	"nice_cream": [
		{"name": "Nice Cream", "model": ""},
		{"name": "Legendary Hero", "model": "mttfood/legendary_hero.glb", "size": 0.8, "tilt": 70.0},
		{"name": "Steak in the Shape of Mettaton's Face", "model": "mttfood/mtt_steak.glb", "size": 0.8},
	],
}

@export_enum("candy", "nice_cream", "pie", "determination", "sea_tea", "temmie_armor") var kind: String = "candy"

var available: bool = true
## The food this spot is showing right now (one of [constant FOOD_VARIANTS]).
var _food: Dictionary = {}
var _visual: Node3D = null
var _ring: MeshInstance3D = null
var _time: float = 0.0
var _respawn_left: float = 0.0

func _ready() -> void:
	# Bots look for healing in "pickups"; powerups get their own group so a
	# hurt bot does not run to a powerup expecting food.
	add_to_group(&"powerups" if is_powerup() else &"pickups")
	_time = randf() * TAU
	collision_layer = 0
	collision_mask = 1
	monitoring = true
	monitorable = false

	var shape := SphereShape3D.new()
	shape.radius = 1.0
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0, 0.8, 0)
	add_child(col)

	_food = _pick_food()
	_visual = _build_visual()
	add_child(_visual)
	body_entered.connect(_on_body_entered)

func get_info() -> Dictionary:
	return KINDS.get(kind, KINDS["candy"])

func is_powerup() -> bool:
	return get_info().has("power")

## The name shown when it is eaten: the food on display, or the kind's own.
func get_display_name() -> String:
	return String(_food.get("name", get_info()["name"]))

func _pick_food() -> Dictionary:
	var list: Array = FOOD_VARIANTS.get(kind, [])
	if list.is_empty():
		return {}
	return list[randi() % list.size()]

## The chosen food's model, sized to [param size] metres across its longest
## side and seated on y = 0, or null for the built-in look.
func _food_model() -> Node3D:
	var rel := String(_food.get("model", ""))
	if rel.is_empty() or not ResourceLoader.exists(FOOD_DIR + rel):
		return null
	var packed := load(FOOD_DIR + rel) as PackedScene
	if packed == null:
		return null
	var inst := packed.instantiate() as Node3D
	var holder := Node3D.new()
	holder.name = "Food"
	holder.add_child(inst)
	# Flat foods (a donut, a sandwich) are stood up to face the room.
	inst.rotation_degrees.x = float(_food.get("tilt", 0.0))
	var box := ItemModel.bounds(holder)
	var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
	inst.scale = Vector3.ONE * (float(_food.get("size", 0.6)) / maxf(longest, 0.001))
	box = ItemModel.bounds(holder)
	inst.position -= Vector3(box.get_center().x, box.get_center().y, box.get_center().z)
	return holder

func get_heal_amount() -> float:
	return float(get_info()["heal"])

func _build_visual() -> Node3D:
	var info := get_info()
	var root := Node3D.new()
	root.name = "Visual"
	root.position = Vector3(0, 0.8, 0)

	var main := StandardMaterial3D.new()
	main.albedo_color = info["color"]
	main.emission_enabled = true
	main.emission = info["color"]
	main.emission_energy_multiplier = 0.35
	var accent := StandardMaterial3D.new()
	accent.albedo_color = info["accent"]

	match kind:
		"determination":
			# A SOUL: two lobes and a point, built from primitives.
			for side in [-1.0, 1.0]:
				var lobe := _mesh(SphereMesh.new(), main)
				(lobe.mesh as SphereMesh).radius = 0.26
				(lobe.mesh as SphereMesh).height = 0.52
				lobe.position = Vector3(side * 0.19, 0.14, 0.0)
				root.add_child(lobe)
			var tip := _mesh(PrismMesh.new(), main)
			(tip.mesh as PrismMesh).size = Vector3(0.84, 0.5, 0.36)
			tip.position.y = -0.2
			tip.rotation.z = PI
			root.add_child(tip)
			main.emission_energy_multiplier = 2.2
		"sea_tea":
			var cup := _mesh(CylinderMesh.new(), accent)
			(cup.mesh as CylinderMesh).top_radius = 0.3
			(cup.mesh as CylinderMesh).bottom_radius = 0.2
			(cup.mesh as CylinderMesh).height = 0.42
			root.add_child(cup)
			var tea := _mesh(CylinderMesh.new(), main)
			(tea.mesh as CylinderMesh).top_radius = 0.27
			(tea.mesh as CylinderMesh).bottom_radius = 0.27
			(tea.mesh as CylinderMesh).height = 0.05
			tea.position.y = 0.2
			root.add_child(tea)
			main.emission_energy_multiplier = 1.8
		"temmie_armor":
			var plate := _mesh(BoxMesh.new(), main)
			(plate.mesh as BoxMesh).size = Vector3(0.62, 0.7, 0.3)
			root.add_child(plate)
			for side in [-1.0, 1.0]:
				var pauldron := _mesh(SphereMesh.new(), accent)
				(pauldron.mesh as SphereMesh).radius = 0.2
				(pauldron.mesh as SphereMesh).height = 0.4
				pauldron.position = Vector3(side * 0.4, 0.3, 0.0)
				root.add_child(pauldron)
			main.emission_energy_multiplier = 0.9
		"pie":
			var crust := _mesh(CylinderMesh.new(), accent)
			(crust.mesh as CylinderMesh).top_radius = 0.55
			(crust.mesh as CylinderMesh).bottom_radius = 0.45
			(crust.mesh as CylinderMesh).height = 0.22
			root.add_child(crust)
			var filling := _mesh(CylinderMesh.new(), main)
			(filling.mesh as CylinderMesh).top_radius = 0.48
			(filling.mesh as CylinderMesh).bottom_radius = 0.48
			(filling.mesh as CylinderMesh).height = 0.06
			filling.position.y = 0.12
			root.add_child(filling)
		"nice_cream":
			var cone := _mesh(CylinderMesh.new(), accent)
			(cone.mesh as CylinderMesh).top_radius = 0.22
			(cone.mesh as CylinderMesh).bottom_radius = 0.0
			(cone.mesh as CylinderMesh).height = 0.55
			root.add_child(cone)
			var scoop := _mesh(SphereMesh.new(), main)
			(scoop.mesh as SphereMesh).radius = 0.25
			(scoop.mesh as SphereMesh).height = 0.5
			scoop.position.y = 0.32
			root.add_child(scoop)
		_:
			var ball := _mesh(SphereMesh.new(), main)
			(ball.mesh as SphereMesh).radius = 0.28
			(ball.mesh as SphereMesh).height = 0.56
			root.add_child(ball)
			for side in [-1.0, 1.0]:
				var twist := _mesh(PrismMesh.new(), accent)
				(twist.mesh as PrismMesh).size = Vector3(0.3, 0.26, 0.12)
				twist.position.x = side * 0.36
				twist.rotation.z = -side * PI * 0.5
				root.add_child(twist)

	# A model dropped into resources/items/models.json replaces the primitives
	# above. The glow and the powerup ring below are added either way.
	var modelled := _food_model()
	if modelled == null and String(_food.get("model", "-")) != "":
		modelled = ItemModels.build_pickup(kind)
	if modelled != null:
		for child in root.get_children():
			root.remove_child(child)
			child.free()
		root.add_child(modelled)

	var light := OmniLight3D.new()
	light.light_color = info["color"]
	light.light_energy = 0.8
	light.omni_range = 3.0
	if is_powerup():
		light.light_energy = 2.4
		light.omni_range = 7.0
	# Everything worth picking up gets the same gold floor ring, so "walk over
	# there" is one colour across the map; powerups get a wider one. A powerup
	# ring stays lit while the item is away, marking the place to camp.
	var torus := TorusMesh.new()
	torus.inner_radius = 1.0 if is_powerup() else 0.55
	torus.outer_radius = 1.14 if is_powerup() else 0.66
	torus.rings = 24
	torus.ring_segments = 6
	var ring_mat := StandardMaterial3D.new()
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.albedo_color = Color(UTStyle.IMPORTANT.r, UTStyle.IMPORTANT.g, UTStyle.IMPORTANT.b, 0.7)
	ring_mat.emission_enabled = true
	ring_mat.emission = UTStyle.IMPORTANT
	ring_mat.emission_energy_multiplier = 0.6
	_ring = MeshInstance3D.new()
	_ring.mesh = torus
	_ring.material_override = ring_mat
	_ring.name = "ItemRing"
	_ring.position = Vector3(0, 0.06, 0)
	add_child(_ring)
	root.add_child(light)
	return root

func _mesh(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	return mi

func _process(delta: float) -> void:
	_time += delta
	if not available:
		_respawn_left -= delta
		if _respawn_left <= 0.0:
			_set_available(true)
		return
	if _visual != null:
		_visual.rotation.y = _time * 1.6
		_visual.position.y = 0.8 + sin(_time * 2.5) * 0.12

func _on_body_entered(body: Node3D) -> void:
	try_consume(body)

## Gives the item to [param body] if it can use it. Returns true when eaten.
func try_consume(body: Node) -> bool:
	if not available or body == null or not body.has_method(&"heal"):
		return false
	# Online, only the host hands out items (a client hears about it).
	if Net.is_client():
		return false
	if body.get("is_dead") == null or body.is_dead:
		return false
	if is_powerup():
		return _grant_power(body)
	if float(body.current_hp) >= float(body.max_hp):
		return false
	body.heal(get_heal_amount(), body)
	Net.on_pickup(self, body)
	if body.get("is_local_player") == true:
		UIManager.show_item_message("* You ate the %s." % get_display_name())
		AudioManager.play_if_present("res://assets/sounds/abilities/eat.wav", -4.0)
		AudioManager.play_if_present("res://assets/sounds/heal.wav", -10.0)
	_set_available(false)
	return true

func _grant_power(body: Node) -> bool:
	var info := get_info()
	var value := float(info["value"])
	var duration := float(info["duration"])
	match String(info["power"]):
		"damage":
			body.apply_damage_boost(value, duration)
		"speed":
			body.apply_speed_boost(value, duration)
		"shield":
			# Don't waste it on someone already wearing a better one.
			if float(body.get("shield_amount")) >= value:
				return false
			# A 1 HP fighter (Sans) lives by dodging; armour would undo that.
			if float(body.max_hp) <= 1.0:
				return false
			body.apply_shield(value, 0.0)
	if body.has_method(&"spawn_cast_ring"):
		body.spawn_cast_ring(info["color"], 3.0)
	var who := String(body.get("display_name")) if body.get("display_name") else "Someone"
	GameManager.announce(String(info["line"]) % who, info["color"])
	Net.on_pickup(self, body)
	if body.get("is_local_player") == true:
		AudioManager.play_if_present("res://assets/sounds/abilities/item.wav", -6.0)
		AudioManager.play_if_present("res://assets/sounds/powerup.wav", -2.0)
	_set_available(false)
	return true

## Online, on a client: the host says [param body] took this.
func net_taken(body) -> void:
	if body != null and is_instance_valid(body) and body.get("is_local_player") == true:
		if is_powerup():
			AudioManager.play_if_present("res://assets/sounds/abilities/item.wav", -6.0)
			AudioManager.play_if_present("res://assets/sounds/powerup.wav", -2.0)
		else:
			UIManager.show_item_message("* You ate the %s." % get_display_name())
			AudioManager.play_if_present("res://assets/sounds/abilities/eat.wav", -4.0)
			AudioManager.play_if_present("res://assets/sounds/heal.wav", -10.0)
	if available:
		_set_available(false)

## Seconds until this item is back (0 when it is lying there).
func time_until_available() -> float:
	return 0.0 if available else maxf(_respawn_left, 0.0)

func _set_available(value: bool) -> void:
	available = value
	if _visual != null:
		_visual.visible = value
	# Heal items take their marker with them; a powerup's ring is left behind
	# on purpose, so the contested spot stays readable.
	if _ring != null:
		_ring.visible = value or is_powerup()
	if not value:
		_respawn_left = float(get_info()["respawn"])
	# A body standing on the spot when it respawns still gets it.
	# Something new on the plate each time it comes back.
	if value and not FOOD_VARIANTS.get(kind, []).is_empty():
		_food = _pick_food()
		if _visual != null:
			_visual.queue_free()
		_ring = null
		for child in get_children():
			if child.name == &"ItemRing":
				child.queue_free()
		_visual = _build_visual()
		add_child(_visual)
	if value:
		for b in get_overlapping_bodies():
			if try_consume(b):
				break
