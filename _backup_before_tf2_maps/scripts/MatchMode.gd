extends Node3D

## Match objectives for the three modes: DEATHMATCH, CAPTURE POINTS and
## PAYLOAD. GameManager creates one of these per match and ticks it; the mode
## owns the objective geometry, the scoring and the win condition, while
## GameManager keeps owning the entities and the scoreboard.
##
## Objective placement is generated from the map's own spawn points and
## navmesh, so every map supports every mode without hand-authored markers.
##
## Everything here is deliberately node-local geometry (no collision): capture
## zones and the cart must never block movement or the navmesh bots path on.

const UTStyle := preload("res://scripts/ui/ut_style.gd")

const BLUE := 0
const RED := 1
const BLUE_COLOR := Color(0.35, 0.62, 1.0, 1.0)
const RED_COLOR := Color(1.0, 0.32, 0.32, 1.0)
const NEUTRAL_COLOR := Color(0.85, 0.85, 0.9, 1.0)

const CAPTURE_RADIUS := 5.5
const CAPTURE_RATE := 0.38          # progress per second while uncontested
const CP_SCORE_TARGET := 150        # team points (1 per owned point per second)
const CART_RADIUS := 4.5
const CART_BLOCK_RADIUS := 5.5
const CART_SPEED := 1.9
## Payload checkpoints (fractions of the route). Reaching one adds time and
## becomes the furthest the cart can roll back to.
const CART_CHECKPOINTS: Array[float] = [0.34, 0.67]
const CART_CHECKPOINT_BONUS := 45.0
## Left alone this long, the cart starts rolling back toward its checkpoint.
const CART_ROLLBACK_DELAY := 9.0
const CART_ROLLBACK_SPEED := 0.55
## Overtime lasts while BLUE has touched the cart this recently.
const CART_OVERTIME_GRACE := 3.0

## deathmatch / capture_points / payload
var kind: StringName = &"deathmatch"
## Untyped GameManager reference (see the parse-order conventions in README.md).
var manager = null

var _points: Array = []             # capture point records
var _score_accum: Array[float] = [0.0, 0.0]
var _cart: Node3D = null
var _cart_mats: Array = []          # [body material, heart material, glow material]
var _cart_path: PackedVector3Array = PackedVector3Array()
var _cart_seg_lengths: Array[float] = []
var _cart_total: float = 0.0
var _cart_distance: float = 0.0
var _cart_progress_label: Label3D = null
var _cart_heal_timer: float = 0.0
var _cart_floor: float = 0.0            # last checkpoint, as a distance
var _cart_next_checkpoint: int = 0
var _cart_idle: float = 0.0             # seconds since BLUE last touched it
var _points_contested: bool = false
var _map: RID = RID()
var _built: bool = false
var _winner: int = -2               # -2 = none, -1 = draw
var _last_contested := false

signal objective_changed

func configure(mode_id: StringName, gm) -> void:
	kind = mode_id
	manager = gm
	if kind != &"capture_points" and kind != &"payload":
		kind = &"deathmatch"

func is_team_mode() -> bool:
	return kind != &"deathmatch"

func is_deathmatch() -> bool:
	return kind == &"deathmatch"

func mode_title() -> String:
	match kind:
		&"capture_points":
			return "CAPTURE POINTS"
		&"payload":
			return "PAYLOAD"
	return "DEATHMATCH"

func team_color(team: int) -> Color:
	if team == BLUE:
		return BLUE_COLOR
	if team == RED:
		return RED_COLOR
	return NEUTRAL_COLOR

func team_name(team: int) -> String:
	if team == BLUE:
		return "BLUE"
	if team == RED:
		return "RED"
	return "-"

## Builds the objective for the match. Safe to call before the navmesh has
## synced: the capture points come from spawn points, and the payload path waits
## for navigation (falling back to a straight line).
func setup() -> void:
	_winner = -2
	_clear_objectives()
	if not is_team_mode():
		_built = true
		return
	await _wait_for_map()
	if not is_inside_tree():
		return
	if kind == &"capture_points":
		_build_capture_points()
	elif kind == &"payload":
		_build_payload()
	_built = true
	objective_changed.emit()

func _clear_objectives() -> void:
	for p in _points:
		if is_instance_valid(p.get("node")):
			p["node"].queue_free()
	_points.clear()
	if is_instance_valid(_cart):
		_cart.queue_free()
	_cart = null
	_cart_mats.clear()
	_cart_path = PackedVector3Array()
	_cart_seg_lengths.clear()
	_cart_total = 0.0
	_cart_distance = 0.0
	_score_accum = [0.0, 0.0]

# ------------------------------------------------------------------ navmesh

func _nav_region() -> NavigationRegion3D:
	if manager == null or not is_instance_valid(manager.current_arena):
		return null
	return manager.current_arena.get_node_or_null(^"NavigationRegion3D") as NavigationRegion3D

func _wait_for_map() -> void:
	var region := _nav_region()
	if region == null:
		return
	_map = region.get_navigation_map()
	if not _map.is_valid() or manager == null:
		return
	# The arena bakes on load and the map syncs over the next few frames.
	for i in 90:
		if not is_inside_tree():
			return
		if NavigationServer3D.map_get_iteration_id(_map) > 0:
			return
		await get_tree().physics_frame

func _snap_to_floor(at: Vector3) -> Vector3:
	if not _map.is_valid():
		return at
	var closest := NavigationServer3D.map_get_closest_point(_map, at)
	if closest == Vector3.ZERO and at != Vector3.ZERO:
		return at
	if Vector2(closest.x - at.x, closest.z - at.z).length() > 8.0:
		return at
	return closest + Vector3.UP * 0.05

# ------------------------------------------------------------ capture points

func _long_axis() -> int:
	var b: AABB = manager.map_bounds
	return 0 if b.size.x >= b.size.z else 2

func _axis_value(v: Vector3, axis: int) -> float:
	return v.x if axis == 0 else v.z

## Three well-spread spawn points, at roughly 22%, 50% and 78% of the map's
## long axis. Spawns are guaranteed to be on the floor and reachable.
func _pick_capture_spawns(count: int) -> Array:
	var axis := _long_axis()
	var spawns: Array = manager.spawn_points.duplicate()
	if spawns.is_empty():
		return []
	var b: AABB = manager.map_bounds
	var lo := (b.position.x if axis == 0 else b.position.z) + b.size[axis] * 0.18
	var hi := (b.end.x if axis == 0 else b.end.z) - b.size[axis] * 0.18
	var chosen: Array = []
	for i in count:
		var frac := 0.5 if count == 1 else (float(i + 0.5) / float(count))
		var target := lerpf(lo, hi, frac)
		var best = null
		var best_d := INF
		for sp in spawns:
			if chosen.has(sp):
				continue
			var d: float = absf(_axis_value(sp.global_position, axis) - target)
			if d < best_d:
				best_d = d
				best = sp
		if best != null:
			chosen.append(best)
	return chosen

func _build_capture_points() -> void:
	var spawns := _pick_capture_spawns(3)
	var letters := ["A", "B", "C"]
	for i in spawns.size():
		var pos: Vector3 = _snap_to_floor(spawns[i].global_position)
		var rec := _make_capture_point(pos, letters[i])
		_points.append(rec)

func _make_capture_point(pos: Vector3, letter: String) -> Dictionary:
	var root := Node3D.new()
	root.name = "CapturePoint_" + letter
	root.position = pos
	add_child(root)

	var base_mat := StandardMaterial3D.new()
	base_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	base_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	base_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	base_mat.albedo_color = Color(NEUTRAL_COLOR.r, NEUTRAL_COLOR.g, NEUTRAL_COLOR.b, 0.55)
	base_mat.emission_enabled = true
	base_mat.emission = NEUTRAL_COLOR
	base_mat.emission_energy_multiplier = 0.6

	# Floor ring, at two scales so the zone edge reads from a distance.
	var ring_mats: Array = []
	for scale_radius in [CAPTURE_RADIUS, CAPTURE_RADIUS * 0.42]:
		var torus := TorusMesh.new()
		torus.inner_radius = scale_radius * 0.94
		torus.outer_radius = scale_radius
		torus.rings = 40
		torus.ring_segments = 4
		var ring := MeshInstance3D.new()
		ring.mesh = torus
		var mat := base_mat.duplicate() as StandardMaterial3D
		ring.material_override = mat
		ring.position.y = 0.06
		root.add_child(ring)
		ring_mats.append(mat)

	# A soft column of light, so the point is visible over cover.
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.55
	cyl.bottom_radius = 0.9
	cyl.height = 16.0
	cyl.radial_segments = 20
	cyl.rings = 1
	var beam := MeshInstance3D.new()
	beam.mesh = cyl
	var beam_mat := base_mat.duplicate() as StandardMaterial3D
	beam_mat.albedo_color = Color(NEUTRAL_COLOR.r, NEUTRAL_COLOR.g, NEUTRAL_COLOR.b, 0.08)
	beam_mat.emission_energy_multiplier = 1.0
	beam.material_override = beam_mat
	beam.position.y = 8.0
	root.add_child(beam)

	var label := Label3D.new()
	label.text = letter
	label.font = UTStyle.font()
	label.font_size = 96
	label.outline_size = 18
	label.modulate = NEUTRAL_COLOR
	label.outline_modulate = Color(0, 0, 0, 1)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = true
	label.pixel_size = 0.0035
	label.position = Vector3(0, 3.4, 0)
	root.add_child(label)

	var light := OmniLight3D.new()
	light.light_color = NEUTRAL_COLOR
	light.light_energy = 1.6
	light.omni_range = 9.0
	light.position = Vector3(0, 2.4, 0)
	root.add_child(light)

	return {
		"node": root,
		"pos": pos,
		"letter": letter,
		"progress": 0.0,
		"owner": -1,
		"label": label,
		"beam_mat": beam_mat,
		"ring_mats": ring_mats,
		"light": light,
	}

func _tick_capture_points(delta: float) -> void:
	_points_contested = false
	for p in _points:
		var blue := 0
		var red := 0
		for e in manager.all_entities:
			if not is_instance_valid(e) or (e.get("is_dead") == true):
				continue
			if e.global_position.distance_to(p["pos"]) > CAPTURE_RADIUS:
				continue
			var t := int(e.get("team"))
			if t == BLUE:
				blue += 1
			elif t == RED:
				red += 1
		var progress: float = float(p["progress"])
		var contested := blue > 0 and red > 0
		if contested:
			_points_contested = true
		if not contested:
			if blue > 0:
				progress += CAPTURE_RATE * delta * clampf(0.6 + 0.2 * float(blue - 1), 0.6, 1.6)
			elif red > 0:
				progress -= CAPTURE_RATE * delta * clampf(0.6 + 0.2 * float(red - 1), 0.6, 1.6)
			elif int(p["owner"]) == -1:
				progress = move_toward(progress, 0.0, CAPTURE_RATE * 0.5 * delta)
		progress = clampf(progress, -1.0, 1.0)
		p["progress"] = progress
		var owner := int(p["owner"])
		if progress >= 1.0 and owner != BLUE:
			owner = BLUE
			p["owner"] = owner
			# A flip is worth a chunk straight away, so captures visibly move
			# the score even before the hold starts ticking.
			manager.add_team_score(BLUE, 10)
			_announce("%s captured by BLUE." % p["letter"], BLUE_COLOR)
		elif progress <= -1.0 and owner != RED:
			owner = RED
			p["owner"] = owner
			manager.add_team_score(RED, 10)
			_announce("%s captured by RED." % p["letter"], RED_COLOR)

		# Each owned point scores for its team once a second, unless it is
		# currently contested (a stall should not still pay the holder).
		if owner >= 0 and not contested:
			_score_accum[owner] += delta
			while _score_accum[owner] >= 1.0:
				_score_accum[owner] -= 1.0
				manager.add_team_score(owner, 1)

		_paint_point(p, owner, contested)

	# Win at the score target.
	for team in [BLUE, RED]:
		if manager.get_team_score(team) >= CP_SCORE_TARGET:
			_finish(team)
			return

func _paint_point(p: Dictionary, owner: int, contested: bool) -> void:
	var color := NEUTRAL_COLOR
	if owner == BLUE:
		color = BLUE_COLOR
	elif owner == RED:
		color = RED_COLOR
	if contested:
		# A contested point pulses white so players can see the stall.
		var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() / 120.0)
		color = color.lerp(Color.WHITE, 0.55 + 0.25 * pulse)
	(p["label"] as Label3D).modulate = color
	for mat in p["ring_mats"]:
		if mat is StandardMaterial3D:
			(mat as StandardMaterial3D).albedo_color = Color(color.r, color.g, color.b, 0.6)
			(mat as StandardMaterial3D).emission = color
	var beam_mat: StandardMaterial3D = p["beam_mat"]
	beam_mat.albedo_color = Color(color.r, color.g, color.b, 0.09 if not contested else 0.16)
	beam_mat.emission = color
	var light: OmniLight3D = p["light"]
	light.light_color = color
	light.light_energy = 1.4 if not contested else 2.4

# ------------------------------------------------------------------ payload

func _build_payload() -> void:
	var ends := _payload_ends()
	if ends.is_empty():
		return
	var a: Vector3 = ends[0].global_position
	var b: Vector3 = ends[1].global_position
	_cart_path = _path_between(a, b)
	if _cart_path.size() < 2:
		return
	_cart_seg_lengths.clear()
	_cart_total = 0.0
	for i in range(_cart_path.size() - 1):
		var seg := _cart_path[i].distance_to(_cart_path[i + 1])
		_cart_seg_lengths.append(seg)
		_cart_total += seg
	if _cart_total < 12.0:
		# Too short to be a payload route: stretch the ends out along the axis.
		_cart_path = PackedVector3Array()
		return
	_cart_distance = 0.0
	_cart_floor = 0.0
	_cart_next_checkpoint = 0
	_cart_idle = 0.0
	_make_cart(_cart_path[0])
	_place_cart_at(0.0)
	_announce("BLUE pushes the cart. RED must stop it.", BLUE_COLOR)

## The two furthest-apart spawn points along the map's long axis.
func _payload_ends() -> Array:
	var axis := _long_axis()
	var spawns: Array = manager.spawn_points.duplicate()
	if spawns.size() < 2:
		return []
	spawns.sort_custom(func(x, y):
		return _axis_value(x.global_position, axis) < _axis_value(y.global_position, axis))
	return [spawns[0], spawns[spawns.size() - 1]]

## A navmesh route between two points, sampled every ~2 m. Falls back to a
## straight line snapped to the floor when navigation is not available.
func _path_between(from: Vector3, to: Vector3) -> PackedVector3Array:
	var raw := PackedVector3Array()
	if _map.is_valid():
		raw = NavigationServer3D.map_get_path(_map, from, to, true)
	if raw.size() < 2:
		raw = PackedVector3Array([from, to])
	var out := PackedVector3Array()
	for i in range(raw.size() - 1):
		var a := raw[i]
		var b := raw[i + 1]
		var dist := a.distance_to(b)
		var steps := maxi(int(ceil(dist / 2.0)), 1)
		for s in steps:
			out.append(a.lerp(b, float(s) / float(steps)))
	out.append(raw[raw.size() - 1])
	# Keep every point on the walkable floor.
	for i in out.size():
		out[i] = _snap_to_floor(out[i])
	return out

func _make_cart(at: Vector3) -> void:
	_cart = Node3D.new()
	_cart.name = "PayloadCart"
	_cart.position = at
	add_child(_cart)

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.16, 0.18, 0.24, 1.0)
	body_mat.metallic = 0.35
	body_mat.roughness = 0.5
	var body := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.7, 1.15, 2.3)
	body.mesh = box
	body.material_override = body_mat
	body.position.y = 0.75
	_cart.add_child(body)

	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.albedo_color = BLUE_COLOR
	rim_mat.emission_enabled = true
	rim_mat.emission = BLUE_COLOR
	rim_mat.emission_energy_multiplier = 1.6
	var rim := MeshInstance3D.new()
	var rim_box := BoxMesh.new()
	rim_box.size = Vector3(1.78, 0.12, 2.38)
	rim.mesh = rim_box
	rim.material_override = rim_mat
	rim.position.y = 1.33
	_cart.add_child(rim)

	var heart_mat := StandardMaterial3D.new()
	heart_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	heart_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	heart_mat.albedo_color = BLUE_COLOR
	heart_mat.emission_enabled = true
	heart_mat.emission = BLUE_COLOR
	heart_mat.emission_energy_multiplier = 1.4
	var heart := MeshInstance3D.new()
	heart.mesh = SoulFX.heart_mesh()
	heart.material_override = heart_mat
	heart.scale = Vector3.ONE * 0.85
	heart.position = Vector3(0, 1.95, 0)
	_cart.add_child(heart)

	var light := OmniLight3D.new()
	light.light_color = BLUE_COLOR
	light.light_energy = 2.0
	light.omni_range = 8.0
	light.position = Vector3(0, 1.8, 0)
	_cart.add_child(light)

	# A short trail of blue motes so the cart reads as "alive".
	var particles := GPUParticles3D.new()
	particles.amount = 26
	particles.lifetime = 1.6
	particles.local_coords = false
	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.7
	proc.direction = Vector3(0, 1, 0)
	proc.spread = 25.0
	proc.initial_velocity_min = 0.4
	proc.initial_velocity_max = 1.1
	proc.gravity = Vector3(0, 0.6, 0)
	proc.scale_min = 0.4
	proc.scale_max = 0.9
	particles.process_material = proc
	var quad := QuadMesh.new()
	quad.size = Vector2(0.12, 0.12)
	var mote_mat := StandardMaterial3D.new()
	mote_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mote_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mote_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mote_mat.albedo_color = Color(BLUE_COLOR.r, BLUE_COLOR.g, BLUE_COLOR.b, 0.8)
	quad.material = mote_mat
	particles.draw_pass_1 = quad
	particles.position = Vector3(0, 0.5, 0)
	_cart.add_child(particles)

	_cart_progress_label = Label3D.new()
	_cart_progress_label.text = "PAYLOAD 0%"
	_cart_progress_label.font = UTStyle.font()
	_cart_progress_label.font_size = 64
	_cart_progress_label.outline_size = 14
	_cart_progress_label.modulate = BLUE_COLOR
	_cart_progress_label.outline_modulate = Color(0, 0, 0, 1)
	_cart_progress_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_cart_progress_label.no_depth_test = true
	_cart_progress_label.fixed_size = true
	_cart_progress_label.pixel_size = 0.003
	_cart_progress_label.position = Vector3(0, 3.0, 0)
	_cart.add_child(_cart_progress_label)

	_cart_mats = [rim_mat, heart_mat]

func _cart_between(dist: float) -> Vector3:
	if _cart_path.size() < 2:
		return Vector3.ZERO
	var remaining := maxf(dist, 0.0)
	for i in _cart_seg_lengths.size():
		var seg: float = _cart_seg_lengths[i]
		if remaining <= seg or i == _cart_seg_lengths.size() - 1:
			var t := 0.0 if seg <= 0.0001 else clampf(remaining / seg, 0.0, 1.0)
			return _cart_path[i].lerp(_cart_path[i + 1], t)
		remaining -= seg
	return _cart_path[_cart_path.size() - 1]

func _place_cart_at(dist: float) -> void:
	if not is_instance_valid(_cart):
		return
	_cart.global_position = _cart_between(dist)
	if _cart_total > 0.0001:
		var ahead := _cart_between(minf(dist + 1.0, _cart_total))
		var flat := ahead - _cart.global_position
		flat.y = 0.0
		if flat.length() > 0.05:
			_cart.look_at(_cart.global_position + flat.normalized(), Vector3.UP)
			_cart.rotate_object_local(Vector3.UP, PI)

func _tick_payload(delta: float) -> void:
	if not is_instance_valid(_cart) or _cart_total <= 0.0:
		return
	var blue := 0
	var red := 0
	for e in manager.all_entities:
		if not is_instance_valid(e) or (e.get("is_dead") == true):
			continue
		var d: float = e.global_position.distance_to(_cart.global_position)
		var t := int(e.get("team"))
		if t == BLUE and d <= CART_RADIUS:
			blue += 1
		elif t == RED and d <= CART_BLOCK_RADIUS:
			red += 1
	var contested := blue > 0 and red > 0
	_last_contested = contested
	var moving := blue > 0 and red == 0
	if blue > 0:
		_cart_idle = 0.0
	else:
		_cart_idle += delta
		# An abandoned cart rolls back, but never past its last checkpoint.
		if _cart_idle > CART_ROLLBACK_DELAY and red == 0 and _cart_distance > _cart_floor \
				and not manager.overtime:
			_cart_distance = maxf(_cart_distance - CART_ROLLBACK_SPEED * delta, _cart_floor)
			_place_cart_at(_cart_distance)
	if moving:
		_cart_distance = minf(_cart_distance + CART_SPEED * delta, _cart_total)
		_place_cart_at(_cart_distance)
		# The cart mends its escorts, TF2-style.
		_cart_heal_timer -= delta
		if _cart_heal_timer <= 0.0:
			_cart_heal_timer = 0.5
			for e in manager.all_entities:
				if not is_instance_valid(e) or (e.get("is_dead") == true):
					continue
				if int(e.get("team")) == BLUE \
						and e.global_position.distance_to(_cart.global_position) <= CART_RADIUS + 2.5:
					# Silent: a floating +HP label twice a second would spam the screen.
					e.heal_silent(6.0)

	var pct := int(round(_cart_distance / _cart_total * 100.0))
	if _cart_progress_label != null:
		_cart_progress_label.text = "PAYLOAD %d%%" % pct
		_cart_progress_label.modulate = RED_COLOR if contested else BLUE_COLOR
	for mat in _cart_mats:
		if mat is StandardMaterial3D:
			var tint := RED_COLOR if contested else BLUE_COLOR
			(mat as StandardMaterial3D).albedo_color = tint
			(mat as StandardMaterial3D).emission = tint

	if _cart_next_checkpoint < CART_CHECKPOINTS.size() \
			and _cart_distance >= _cart_total * CART_CHECKPOINTS[_cart_next_checkpoint]:
		_cart_floor = _cart_total * CART_CHECKPOINTS[_cart_next_checkpoint]
		_cart_next_checkpoint += 1
		manager.add_match_time(CART_CHECKPOINT_BONUS)
		_announce("* CHECKPOINT %d reached. (+%d s)" % [_cart_next_checkpoint, int(CART_CHECKPOINT_BONUS)], BLUE_COLOR)
		if manager.has_method("show_banner"):
			manager.show_banner("* CHECKPOINT!", BLUE_COLOR, 1.2)

	if _cart_distance >= _cart_total - 0.02:
		_finish(BLUE)
		return

## TF2's overtime rule. Payload: the clock cannot end the round while BLUE is
## on the cart (or was a moment ago). Capture points: not while the scores are
## level or a point is being fought over.
func wants_overtime() -> bool:
	if not _built or _winner != -2:
		return false
	if kind == &"payload":
		return is_instance_valid(_cart) and _cart_idle <= CART_OVERTIME_GRACE
	if kind == &"capture_points":
		return _points_contested or manager.get_team_score(BLUE) == manager.get_team_score(RED)
	return false

# ------------------------------------------------------------------- ticking

func tick(delta: float) -> void:
	if not is_team_mode() or not _built:
		return
	if kind == &"capture_points":
		_tick_capture_points(delta)
	elif kind == &"payload":
		_tick_payload(delta)

func _finish(team: int) -> void:
	if _winner != -2:
		return
	_winner = team
	_announce("%s WINS!" % team_name(team), team_color(team))
	manager.end_match_for_team(team)

func _announce(text: String, color: Color) -> void:
	if is_instance_valid(manager) and manager.has_method("announce"):
		manager.announce(text, color)

# --------------------------------------------------------------------- HUD

## One short line for the top-of-screen objective HUD.
func status_text() -> String:
	match kind:
		&"capture_points":
			var parts: Array[String] = []
			for p in _points:
				var owner := int(p["owner"])
				var mark := "-" if owner < 0 else ("B" if owner == BLUE else "R")
				parts.append("%s:%s" % [p["letter"], mark])
			return "CAPTURE POINTS   %s" % "   ".join(parts)
		&"payload":
			if _cart_total <= 0.0:
				return "PAYLOAD"
			var pct := int(round(_cart_distance / _cart_total * 100.0))
			return "PAYLOAD  %d%%   %s" % [pct, "CONTESTED" if _last_contested else "PUSH THE CART"]
	return "DEATHMATCH  -  FIRST TO %d KILLS" % manager.target_kills

## Team scores for the top of the HUD, or empty for deathmatch.
func score_text() -> String:
	if not is_team_mode():
		return ""
	if kind == &"payload":
		if _cart_total <= 0.0:
			return "BLUE 0 : 0 RED"
		var pct := int(round(_cart_distance / _cart_total * 100.0))
		return "BLUE %d%%  :  RED %d%%" % [pct, 100 - pct]
	return "BLUE %d  :  %d RED" % [manager.get_team_score(BLUE), manager.get_team_score(RED)]

## Furthest progress the cart has made, for bots that defend it.
func cart_position() -> Vector3:
	return _cart.global_position if is_instance_valid(_cart) else Vector3.ZERO

func has_cart() -> bool:
	return is_instance_valid(_cart)

func _timeout_winner() -> int:
	if kind == &"payload":
		# Defenders hold the line if the cart never made it.
		if _cart_total > 0.0 and _cart_distance >= _cart_total - 0.02:
			return BLUE
		return RED
	var blue: int = manager.get_team_score(BLUE)
	var red: int = manager.get_team_score(RED)
	if blue == red:
		return -1
	return BLUE if blue > red else RED

# ---------------------------------------------------------------- bot goals

## Where a bot of [param entity]'s team should head when it has nothing to
## shoot.
func get_bot_objective(entity) -> Vector3:
	var team := int(entity.get("team"))
	if kind == &"payload":
		if not is_instance_valid(_cart):
			return Vector3.ZERO
		if team == BLUE:
			return _cart.global_position
		# Defenders stand in the cart's path, a little ahead of it.
		var ahead := _cart_between(minf(_cart_distance + 7.0, _cart_total))
		return ahead
	if kind == &"capture_points":
		var point = null
		var best_d := INF
		for p in _points:
			if int(p["owner"]) == team:
				continue
			var d: float = entity.global_position.distance_to(p["pos"])
			if d < best_d:
				best_d = d
				point = p
		if point != null:
			return point["pos"]
		# Everything is ours: hold the middle.
		if not _points.is_empty():
			return _points[_points.size() / 2]["pos"]
	return Vector3.ZERO
