class_name ItemPlaceholders
extends RefCounted

## Procedural stand-ins for the held items that have no 3D asset: the weapons and
## armour in Frisk's wheel, and Asgore's trident. Each is built upright along +Y
## so a hand can hold it by the grip at the origin.


## Returns a node for [param kind], or null when there is no stand-in for it.
static func build(kind: StringName) -> Node3D:
	match kind:
		&"toy_knife":
			return _toy_knife()
		&"tough_glove":
			return _tough_glove()
		&"empty_gun":
			return _empty_gun()
		&"burnt_pan":
			return _burnt_pan()
		&"trident":
			return _trident()
		&"armor_bandage":
			return _bandage()
		&"armor_stained_apron":
			return _apron()
		&"armor_heart_locket":
			return _locket()
	return null


static func _add(parent: Node3D, mesh: Mesh, pos: Vector3, rot: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.7
	mi.material_override = mat
	parent.add_child(mi)
	return mi


static func _box(size: Vector3) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = size
	return m


static func _cylinder(radius: float, height: float) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius
	m.height = height
	return m


## Frisk's Toy Knife: a stubby grey blade on a wooden grip.
static func _toy_knife() -> Node3D:
	var root := Node3D.new()
	_add(root, _box(Vector3(0.05, 0.09, 0.16)), Vector3(0, 0.02, 0), Vector3.ZERO, Color(0.36, 0.24, 0.16))
	_add(root, _box(Vector3(0.018, 0.3, 0.1)), Vector3(0, 0.22, 0.02), Vector3(0, 0, 0), Color(0.78, 0.8, 0.84))
	return root


## Frisk's Tough Glove: a padded fist with a cuff.
static func _tough_glove() -> Node3D:
	var root := Node3D.new()
	_add(root, _box(Vector3(0.13, 0.15, 0.15)), Vector3(0, 0.1, 0), Vector3.ZERO, Color(0.82, 0.18, 0.22))
	_add(root, _box(Vector3(0.15, 0.05, 0.16)), Vector3(0, 0.01, 0), Vector3.ZERO, Color(0.92, 0.9, 0.85))
	return root


## Frisk's Empty Gun: a small dark pistol.
static func _empty_gun() -> Node3D:
	var root := Node3D.new()
	_add(root, _box(Vector3(0.045, 0.05, 0.2)), Vector3(0, 0.16, -0.03), Vector3.ZERO, Color(0.16, 0.16, 0.19))
	_add(root, _box(Vector3(0.04, 0.12, 0.05)), Vector3(0, 0.06, 0.05), Vector3(-12, 0, 0), Color(0.28, 0.2, 0.16))
	return root


## Frisk's Burnt Pan: a sooty pan on a short handle.
static func _burnt_pan() -> Node3D:
	var root := Node3D.new()
	_add(root, _cylinder(0.17, 0.035), Vector3(0, 0.36, 0.02), Vector3(0, 0, 0), Color(0.22, 0.21, 0.2))
	_add(root, _cylinder(0.025, 0.26), Vector3(0, 0.16, 0.02), Vector3.ZERO, Color(0.3, 0.24, 0.2))
	return root


## Asgore's trident: a long shaft with three prongs.
static func _trident() -> Node3D:
	var root := Node3D.new()
	_add(root, _cylinder(0.03, 1.9), Vector3(0, 0.95, 0), Vector3.ZERO, Color(0.55, 0.52, 0.45))
	_add(root, _box(Vector3(0.42, 0.05, 0.05)), Vector3(0, 1.94, 0), Vector3.ZERO, Color(0.6, 0.56, 0.48))
	for x in [-0.19, 0.0, 0.19]:
		_add(root, _box(Vector3(0.04, 0.22, 0.04)), Vector3(x, 2.06, 0), Vector3.ZERO, Color(0.64, 0.6, 0.52))
	return root


## Bandage: a small roll of cloth.
static func _bandage() -> Node3D:
	var root := Node3D.new()
	_add(root, _cylinder(0.045, 0.11), Vector3(0, 0.06, 0), Vector3(0, 0, 18), Color(0.94, 0.92, 0.86))
	return root


## Stained Apron: a folded cloth panel.
static func _apron() -> Node3D:
	var root := Node3D.new()
	_add(root, _box(Vector3(0.2, 0.26, 0.02)), Vector3(0, 0.16, 0), Vector3.ZERO, Color(0.85, 0.66, 0.68))
	_add(root, _box(Vector3(0.06, 0.03, 0.02)), Vector3(0, 0.3, 0), Vector3.ZERO, Color(0.6, 0.42, 0.4))
	return root


## Heart Locket: a red pendant on a short chain.
static func _locket() -> Node3D:
	var root := Node3D.new()
	var heart := SphereMesh.new()
	heart.radius = 0.045
	heart.height = 0.09
	_add(root, heart, Vector3(-0.03, 0.1, 0), Vector3.ZERO, Color(0.85, 0.12, 0.2))
	_add(root, heart, Vector3(0.03, 0.1, 0), Vector3.ZERO, Color(0.85, 0.12, 0.2))
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.06
	cone.height = 0.09
	_add(root, cone, Vector3(0, 0.04, 0), Vector3(180, 0, 0), Color(0.85, 0.12, 0.2))
	return root
