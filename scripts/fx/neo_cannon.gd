class_name NeoCannon
extends Node3D

## Mettaton NEO's arm cannon: a Gaster Blaster skull worn on his right arm.
## It sits on the hand and always points where he is looking (the player's
## crosshair, or a bot's aim), so its beam sweeps with his view. Made by
## CombatKit when NEO starts and freed when the form ends.

## Skull length in metres on a 2.35 m NEO.
const SIZE := 0.8
## How far ahead of the palm the cannon's back sits, in skull lengths.
const FORWARD := 0.75

var entity: Node3D = null
var skull: GasterBlasterModel = null
## The beam leaves from here; ChargedBeam rides it while it fires.
var muzzle: Node3D = null
var _fire_left := 0.0
## Points NEO's cannon arm along the aim; null on a body without that arm.
var _arm: ArmAimModifier = null
## The arm's end this frame (set by the arm solve), or INF before it ran.
var _tip := Vector3.INF

## NEO's rig: the right forearm ends in a "Cannon" bone instead of a hand.
const ARM_BONES := ["Upperarm_R", "Forearm_R", "Cannon"]


static func attach(e: Node3D) -> NeoCannon:
	var c := NeoCannon.new()
	c.name = "NeoCannon"
	c.entity = e
	c.top_level = true
	e.add_child(c)
	return c


func _ready() -> void:
	var grow := 1.0
	var anim = entity.get("animator") if entity != null else null
	if anim != null and is_instance_valid(anim):
		grow = maxf((anim as Node3D).global_basis.get_scale().x, 0.01)
	skull = GasterBlasterModel.create(SIZE)
	if skull != null:
		skull.glow_color = Color(1.0, 0.45, 0.75)
		add_child(skull)
		# The model's origin is its mouth; push it forward so the back of the
		# skull is what sits on the arm.
		skull.position = Vector3(0, 0, -SIZE * FORWARD)
	muzzle = Node3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = Vector3(0, 0, -SIZE * (FORWARD + 0.05))
	add_child(muzzle)
	_mount_arm()
	scale = Vector3.ONE * 0.05
	create_tween().tween_property(self, "scale", Vector3.ONE * grow, 0.25) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_follow()


func _exit_tree() -> void:
	if _arm != null and is_instance_valid(_arm):
		_arm.queue_free()
	_arm = null


## Finds the body's skeleton and, when it has NEO's cannon arm, adds the
## modifier that raises that arm to follow the aim.
func _mount_arm() -> void:
	var anim = entity.get("animator")
	if anim == null or not is_instance_valid(anim):
		return
	for sk in (anim as Node).find_children("*", "Skeleton3D", true, false):
		var skel := sk as Skeleton3D
		if skel.find_bone(ARM_BONES[2]) < 0:
			continue
		var mod := ArmAimModifier.new()
		mod.name = "NeoArmAim"
		if not mod.setup(skel, ARM_BONES[0], ARM_BONES[1], ARM_BONES[2]):
			mod.free()
			return
		mod.on_solved = func(tip: Vector3) -> void: _tip = tip
		skel.add_child(mod)
		_arm = mod
		return


func _process(delta: float) -> void:
	if entity == null or not is_instance_valid(entity) or entity.get("is_dead") == true \
			or entity.get("form") != &"neo":
		queue_free()
		return
	# The NEO body can finish building a frame after the form starts; keep
	# looking for its cannon arm until it is there (or the arm's body is gone).
	if _arm == null or not is_instance_valid(_arm) or not _arm.is_inside_tree():
		_arm = null
		_tip = Vector3.INF
		_mount_arm()
	_follow()
	if _fire_left > 0.0:
		_fire_left -= delta
		if _fire_left <= 0.0 and skull != null:
			create_tween().tween_method(skull.set_open, 1.0, 0.0, 0.15)


## Opens the jaw for [param seconds]; the beam itself is made by CombatKit.
func fire(seconds: float) -> void:
	if skull != null and _fire_left <= 0.0:
		create_tween().tween_method(skull.set_open, 0.0, 1.0, 0.08)
	_fire_left = maxf(_fire_left, seconds)


## Where he is looking: the player's crosshair, a bot's aim, else his facing.
func aim_direction() -> Vector3:
	var d := Vector3.ZERO
	if entity.has_method(&"get_aim_direction"):
		d = entity.get_aim_direction()
	elif entity.get("aim_dir") is Vector3:
		d = entity.get("aim_dir")
	if d.length() < 0.01:
		d = -entity.global_basis.z
	return d.normalized()


func _follow() -> void:
	var anim = entity.get("animator")
	var at: Vector3 = entity.global_position + Vector3.UP * 1.6
	if _arm != null and is_instance_valid(_arm) and _tip != Vector3.INF:
		at = _tip
	elif anim != null and is_instance_valid(anim) and anim.has_method(&"hand_slot"):
		var slot: Node3D = anim.hand_slot("R")
		if slot != null and slot.is_inside_tree():
			at = slot.global_position
	var aim := aim_direction()
	# The player's cannon converges on the crosshair point from the hand, so
	# the beam lands where the reticle is rather than parallel to it.
	if entity.has_method(&"get_aim_point"):
		var to: Vector3 = entity.get_aim_point() - at
		if to.length() > 2.0:
			aim = to.normalized()
	else:
		# A bot: straight from the cannon to the chest of whoever it is
		# tracking, so its beam does not sail over their head.
		var tgt = entity.get("target")
		if tgt != null and is_instance_valid(tgt) and tgt.get("is_dead") == false:
			var to: Vector3 = (tgt as Node3D).global_position + Vector3.UP * 1.1 - at
			if to.length() > 2.0 and to.normalized().dot(aim) > 0.5:
				aim = to.normalized()
	if _arm != null and is_instance_valid(_arm):
		_arm.aim = aim
	var up := Vector3.UP if absf(aim.dot(Vector3.UP)) < 0.98 else Vector3.BACK
	var s := scale
	global_transform = Transform3D(Basis.looking_at(aim, up), at)
	scale = s
