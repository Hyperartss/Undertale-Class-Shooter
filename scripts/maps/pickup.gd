extends Area3D

## A healing item lying on the floor, Quake-style: walk over it to eat it, and
## it comes back after a while. The items are Undertale's own.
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
}

@export_enum("candy", "nice_cream", "pie") var kind: String = "candy"

var available: bool = true
var _visual: Node3D = null
var _time: float = 0.0
var _respawn_left: float = 0.0

func _ready() -> void:
	add_to_group(&"pickups")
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

	_visual = _build_visual()
	add_child(_visual)
	body_entered.connect(_on_body_entered)

func get_info() -> Dictionary:
	return KINDS.get(kind, KINDS["candy"])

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

	var light := OmniLight3D.new()
	light.light_color = info["color"]
	light.light_energy = 0.8
	light.omni_range = 3.0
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
	if body.get("is_dead") == null or body.is_dead:
		return false
	if float(body.current_hp) >= float(body.max_hp):
		return false
	body.heal(get_heal_amount(), body)
	if body.get("is_local_player") == true:
		UIManager.show_item_message("* You ate the %s." % get_info()["name"])
		AudioManager.play_if_present("res://assets/sounds/heal.wav", -4.0)
	_set_available(false)
	return true

func _set_available(value: bool) -> void:
	available = value
	if _visual != null:
		_visual.visible = value
	if not value:
		_respawn_left = float(get_info()["respawn"])
	# A body standing on the spot when it respawns still gets it.
	if value:
		for b in get_overlapping_bodies():
			if try_consume(b):
				break
