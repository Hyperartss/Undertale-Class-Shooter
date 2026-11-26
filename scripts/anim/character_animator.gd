class_name CharacterAnimator
extends Node3D

## Drives a character body from entity state. One class, two back-ends, so the
## player and bot scenes never have to care which kind of model a class ships:
##
##   RIGID   - a [PS1Model] baked into per-part meshes, posed by rotating a
##             Node3D pivot per body part. This is the PlayStation's rigid-part
##             vertex animation: the same height-band segmentation, the same
##             code-driven clips, just done on nodes instead of in a shader.
##             (Writing POSITION in a spatial vertex() renders nothing at all in
##             this build, so a custom vertex stage is off the table.)
##
##   SKINNED - a rigged model (Skeleton3D + AnimationPlayer) such as Sans's
##             Armature.glb. The model's own clips are mapped onto the game's
##             clip names and locomotion playback is scaled by movement speed.
##
## Add as a child of the entity, call configure() once with the ClassData, then
## feed set_speed() / set_strafe() / set_airborne() every physics frame and fire
## one-shots with play_once().

## Cross-fade between clips, seconds. The rigged clips play at 2x or faster, and
## a 0.12 s fade at that rate is over in a few frames, which reads as a hard cut
## (and flashes the rest pose when the clips differ). 0.2 s actually blends.
const BLEND_TIME := 0.2
## How far (1 - |dot| of two quaternions) a bone must sit from its bind pose to
## count as "posed" rather than "at rest". ~3.6 degrees.
const UNKEYED_EPSILON := 0.0005
## Locomotion state hysteresis (m/s). Entering a faster state needs a higher
## speed than leaving it, so a speed hovering at a threshold can't flip the clip
## (and restart the cross-fade) every frame.
const WALK_ENTER_SPEED := 0.6
const WALK_EXIT_SPEED := 0.25
const RUN_ENTER_SPEED := 6.5
const RUN_EXIT_SPEED := 5.2
## Max torso roll (radians) at full strafe and full speed.
const STRAFE_LEAN := 0.18
## Total height of the rigid model in metres.
const MODEL_HEIGHT := 1.8
## Speed (m/s) a walk / run clip is authored for; playback is scaled by the
## ratio of actual speed to these.
const WALK_REF_SPEED := 4.5
const RUN_REF_SPEED := 9.0
const RUN_THRESHOLD := 6.0
## Clamp on locomotion playback speed, so a fast fall or slow crawl doesn't
## turn into a slideshow.
const SPEED_SCALE_MIN := 0.45
## Limits for stride-matched pacing (see _measure_strides()).
const STRIDE_RATE_MIN := 0.35
const STRIDE_RATE_MAX := 3.0
const SPEED_SCALE_MAX := 1.75
## Procedural times for the clips a skinned model may not ship.
const HURT_RECOIL_TIME := 0.12
const HURT_RECOVER_TIME := 0.34
const HURT_RECOIL_ANGLE := 0.30
## A skinned rig already animates its own weight shifts; a big whole-body
## recoil on top of that reads as a static tilt.
const SKINNED_HURT_ANGLE := 0.08
## Seconds for an upper-body action blend to fade in/out.
const LAYER_FADE := 0.12
## Clips that move the legs on purpose and therefore own the whole body: death
## topples it, jump/land crouch and absorb on it, spawn rises out of a crouch.
## Every other one-shot only drives the upper body and layers over the
## locomotion cycle, so an attack, dash, taunt or flinch never freezes the legs.
const FULL_BODY_CLIPS: Array[StringName] = [&"death", &"jump", &"land", &"spawn", &"menu_intro"]
## Bone-name prefixes/fragments that start a leg chain. Used to find the legs in
## a rig whose bones are not named in English (converted MMD rigs use 足/もも).
const LEG_HINTS: Array[String] = [
	"thigh", "upperleg", "upper_leg", "upper leg", "leg", "shin", "calf",
	"knee", "ankle", "foot", "toe", "足", "もも", "ひざ", "すね", "腿", "脚",
]
## True when an AnimationPlayer playing state is externally paused (unused).
const DEATH_FALL_TIME := 0.75
const DEATH_FALL_ANGLE := 1.40

## Re-exported so pose keys can be written as Part.TORSO etc.
const Part := preload("res://scripts/anim/ps1_model.gd").Part
const MmdRig := preload("res://scripts/anim/mmd_rig.gd")
const AnimStore := preload("res://scripts/anim/anim_store.gd")
const TempRig := preload("res://scripts/anim/temp_rig.gd")

## TEMP is the procedural stand-in body (scripts/anim/temp_rig.gd), used for
## fighters that don't have a real model yet.
enum Backend { NONE, RIGID, SKINNED, TEMP }

## Stand-in model recipe used when neither a rigged nor a rigid model is set
## (or the asset is missing). See temp_rig.gd for the list.
var temp_model_id: StringName = &""
var _temp = null

@export var model: PS1Model:
	set(value):
		model = value
		if is_inside_tree() and not _batching:
			_configure_backend()

## Rigged alternative to [member model]: a scene containing a Skeleton3D and an
## AnimationPlayer. Takes priority when both are set.
@export var rigged_model: PackedScene:
	set(value):
		rigged_model = value
		if is_inside_tree() and not _batching:
			_configure_backend()

## Height in metres the rigged model is scaled to. 0 leaves it as authored.
@export var rigged_height: float = 1.8
## Yaw (degrees) applied so the rigged model's forward matches Godot's -Z.
@export var rigged_yaw_degrees: float = 0.0
## Game clip name -> animation name in [member rigged_model]. Clips the model
## doesn't ship are either handled procedurally (hurt, death) or ignored.
@export var clip_map: Dictionary = {}

## Playback rate for every animation on a rigged model. The imported clips are
## authored slowly; 2x reads better at this game's movement speeds.
@export var rigged_anim_speed: float = 2.0

@export var enabled: bool = true:
	set(value):
		enabled = value
		visible = enabled

## "/R"/"/L" -> node riding that hand (see hand_slot()).
var _hand_slots: Dictionary = {}
## Wrist bone per side for the current skeleton (looked up once per body).
var _hand_bone_cache: Dictionary = {}
var _hand_bone_owner = null
var _backend: int = Backend.NONE
var _rig: Node3D = null
## True while configure() is assigning several properties, so the setters don't
## each rebuild the rig (the first rebuild used the previous class's clip map,
## and left a stale rig alive until the end of the frame).
var _batching: bool = false
## Current locomotion clip for the skinned back-end, with hysteresis.
var _loco_clip: StringName = &"idle"

## --- rigid back-end state ---
var _library: Dictionary = {}
var _current: Dictionary = {}
var _previous: Dictionary = {}
var _blend: float = 1.0
var _pose: Dictionary = {}
var _pose_prev: Dictionary = {}
var _pivots: Array[Node3D] = []

## --- skinned back-end state ---
var _player: AnimationPlayer = null
var _skeleton: Skeleton3D = null
var _fit: Node3D = null
var _fit_transform: Transform3D = Transform3D.IDENTITY
var _skinned_anim: StringName = &""
## The converter's .rig.json when the rig's clips are generated (MMD models).
var _mmd_info: Dictionary = {}
## Generated-clip source and the model root it animates, kept so the animation
## editor can rebuild the clips in place after an edit.
var _mmd_rig = null
var _mmd_root: Node3D = null
## The class this animator was configured from and its untransformed body, so a
## form change can swap models and put the base body back.
var _class_data: Resource = null
var _base_model: PackedScene = null
var _base_height: float = 1.8
## Stand-in recipe the class configured, restored when a form lapses.
var _base_temp_id: StringName = &""
## Current transformation ("" is the base body). See [method set_form].
var _form: StringName = &""
## Stops the animator's own state machine: the animation editor poses the body
## itself through [method preview_clip_time] / [method apply_pose_now].
var manual_pose: bool = false
## When set (and the body has the clip), standing still plays this loop instead
## of idle. The fighter-select stage sets it to &"menu" for its showcase.
var idle_override: StringName = &""
## Game clip name the current skinned animation was chosen for.
var _skinned_clip: StringName = &""
## Upper-body bone indices of the current rig, for layered attacks.
var _upper_bones: PackedInt32Array = []
## Baked [bone, Animation.TYPE_*, animation, track] pairs of the upper-body
## action the layer mixes in; kept through the fade-out hold afterwards.
var _tracks: Array = []
## Action name while its lock runs, or &"" once it lapses into the hold.
var _type_lock: StringName = &""
## Seconds elapsed in the fade-out hold (after the action's lock ends).
var _layer_fade_time: float = 0.0
## Measured posed bounds of a rigged model, shared by every instance.
static var _mesh_bounds_cache: Dictionary = {}

## --- shared state ---
var _time: float = 0.0
var _speed: float = 0.0
var _locked: StringName = &""
var _locked_time: float = 0.0
var _locked_duration: float = 0.0
var _airborne: bool = false
var _dead: bool = false
var _strafe: float = 0.0
## Procedural pose overrides, for clips a skinned model doesn't ship.
var _effect_kind: StringName = &""
var _effect_time: float = 0.0

func _ready() -> void:
	# The skinned AnimationPlayer writes the skeleton during idle processing.
	# Running later in the frame lets layered upper-body actions override only
	# its arm/head bones while its legs keep the locomotion pose.
	process_priority = 100
	_library = PS1Anim.library()
	_pivots.resize(PS1Model.PART_COUNT)
	for i in range(PS1Model.PART_COUNT):
		_pivots[i] = null
	_configure_backend()
	if _backend != Backend.NONE:
		play(&"idle")

## Points the animator at a class's model. This is what entities call.
## [param class_data] is a [ClassData]; a class with neither a rigid nor a
## rigged model simply renders no body.
func configure(class_data: Resource) -> void:
	if class_data == null:
		return
	# Assign everything first, rebuild exactly once afterwards.
	_batching = true
	var temp_id = class_data.get("temp_model_id")
	temp_model_id = StringName(temp_id) if temp_id != null else &""
	if class_data.get("rigged_model") != null:
		rigged_model = class_data.rigged_model
		rigged_height = class_data.get("rigged_height")
		rigged_yaw_degrees = class_data.get("rigged_yaw_degrees")
		clip_map = class_data.get("clip_map")
		var rate = class_data.get("rigged_anim_speed")
		if rate != null:
			rigged_anim_speed = float(rate)
	else:
		rigged_model = null
		model = class_data.get("model")
	_batching = false
	_configure_backend()
	_class_data = class_data
	_base_model = rigged_model
	_base_height = rigged_height
	_base_temp_id = temp_model_id
	_form = &""
	enabled = _backend != Backend.NONE
	set_tint(class_data.get("model_tint"))
	if _backend != Backend.NONE:
		play(&"idle", true)

## Picks the back-end for whatever model is currently assigned and builds it.
func _configure_backend() -> void:
	_teardown()
	if rigged_model != null:
		_build_skinned()
	elif model != null:
		_build_rigid()
	# Fall back to the stand-in body when there's no model, or it failed.
	if _backend == Backend.NONE and temp_model_id != &"":
		_build_temp()

func _build_temp() -> void:
	if not TempRig.has_recipe(temp_model_id):
		return
	var rig = TempRig.new()
	if not rig.build(temp_model_id):
		rig.free()
		return
	_rig = rig
	_temp = rig
	add_child(rig)
	_backend = Backend.TEMP

func _teardown() -> void:
	if _rig != null:
		# Detach now: queue_free() alone leaves the old rig (and its own
		# AnimationPlayer) in the tree until the end of the frame.
		if _rig.get_parent() != null:
			_rig.get_parent().remove_child(_rig)
		_rig.queue_free()
		_rig = null
	_loco_clip = &"idle"
	_mmd_info = {}
	_fit = null
	_player = null
	_skeleton = null
	_backend = Backend.NONE
	_pivots.clear()
	_pivots.resize(PS1Model.PART_COUNT)
	for i in range(PS1Model.PART_COUNT):
		_pivots[i] = null
	_pose = {}
	_current = {}
	_previous = {}
	_skinned_anim = &""
	_locked = &""
	_type_lock = &""
	_tracks = []
	_layer_fade_time = 0.0
	_upper_bones = []
	_effect_kind = &""
	_effect_time = 0.0
	_temp = null
	_mmd_rig = null
	_mmd_root = null
	_hand_cache.clear()
	_hand_cache_owner = null

# ---------------------------------------------------------------- rigid rig

func _build_rigid() -> void:
	if not ResourceLoader.exists(model.source_path):
		return
	var baked := PS1Model.get_baked(model)
	if baked.mesh == null or baked.mesh.get_surface_count() == 0:
		push_warning("[CharacterAnimator] model '%s' produced no rig" % model.source_path)
		return

	_rig = Node3D.new()
	_rig.name = "MeshRoot"
	add_child(_rig)
	_backend = Backend.RIGID

	# Scale/centring lives on the root; the pivots below it work in model space.
	_rig.transform = baked.get_fit_transform()

	for p in range(PS1Model.PART_COUNT):
		var part_mesh: ArrayMesh = baked.part_meshes[p]
		if part_mesh == null or part_mesh.get_surface_count() == 0:
			continue
		if baked.part_pivots[p] == Vector3.ZERO:
			continue

		var pivot: Vector3 = baked.part_pivots[p]

		# Rotate about the joint, in model space.
		var pivot_node := Node3D.new()
		pivot_node.name = "Pivot_" + PS1Model.Part.find_key(p).to_lower()
		pivot_node.position = pivot
		_rig.add_child(pivot_node)

		# Offset the geometry back so the joint is the pivot's origin.
		var offset := Node3D.new()
		offset.name = "Offset"
		offset.position = -pivot
		pivot_node.add_child(offset)

		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = part_mesh
		# Surface materials already carry the source model's per-part textures.
		offset.add_child(mi)

		_pivots[p] = pivot_node

	_apply_pose()

# -------------------------------------------------------------- skinned rig

func _build_skinned() -> void:
	var inst: Node3D = rigged_model.instantiate()
	if inst == null:
		push_error("[CharacterAnimator] could not instantiate rigged model")
		return

	_player = _find_animation_player(inst)
	_mmd_info = {}
	if _player != null:
		_add_generated_clips(inst)
	if _player == null:
		# No authored animation: this is probably an MMD model converted by
		# tools/pmx_to_glb.py. Generate the clips from code.
		_player = _build_mmd_player(inst)
	if _player == null:
		push_error("[CharacterAnimator] rigged model has no AnimationPlayer")
		inst.free()
		return

	# Locomotion cycles must loop. If the importer didn't honour the "_loop"
	# suffix the clip would stop at its end and the player would sit on the bind
	# pose (the T-pose) until something restarted it.
	_force_locomotion_loops()

	# Autoplay only takes effect if it is set before the node enters the tree.
	# Idle is the rig's default, so a fresh player never starts in a bind pose.
	var default_anim := _default_anim()
	if default_anim != &"":
		_player.autoplay = String(default_anim)

	# Effects (lean, hurt recoil, death fall) rotate about the feet, so they get
	# their own parent; the fit transform lives on the node below it.
	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig)

	_fit = Node3D.new()
	_fit.name = "Fit"
	_rig.add_child(_fit)
	_fit.add_child(inst)

	_backend = Backend.SKINNED
	_skeleton = _skeletons(inst)[0] if not _skeletons(inst).is_empty() else null
	if _skeleton != null:
		_upper_bones = _collect_upper_bones(_skeleton)
		_patch_unkeyed_bones()
	_fit_transform = _compute_fit(inst)
	_fit.transform = _fit_transform

	_measure_strides()

	# Apply idle immediately too, so the very first rendered frame is posed.
	# Every later path that would stop the player falls back to idle instead.
	if default_anim != &"":
		_player.play(String(default_anim))
		_player.advance(0.0)
		_skinned_anim = default_anim
		_skinned_clip = &"idle"

## Ground covered by one walk / run cycle, in the body's own metres, keyed by
## clip. Filled by _measure_strides(); empty for bodies with no feet to plant.
var _stride: Dictionary = {}

## Measures how far each foot travels front to back in one walk and run cycle,
## so playback can be paced to the fighter's real speed: a cycle then covers
## the distance the body moves and the planted foot stays put instead of
## skating (small fighters) or stomping in place (big ones). Hovering bodies
## (Asriel, NEO) barely move their feet and keep the reference-speed pacing.
func _measure_strides() -> void:
	_stride.clear()
	if _player == null or _skeleton == null or _mmd_rig == null or _rig == null:
		return
	var feet: Array[int] = []
	for side in ["L", "R"]:
		if _mmd_rig._part_bone.has("ankle_" + side):
			feet.append(int(_mmd_rig._part_bone["ankle_" + side]))
	if feet.size() < 2:
		return
	var to_rig := _relative_xform(_skeleton, _rig)
	var height := maxf(rigged_height, 0.5)
	for clip in [&"walk", &"run"]:
		var anim := _clip_name(clip)
		if anim == &"" or not _player.has_animation(String(anim)):
			continue
		var length := _player.get_animation(String(anim)).length
		if length <= 0.0:
			continue
		var reach := 0.0
		for bone in feet:
			var lo := INF
			var hi := -INF
			for i in 24:
				_player.play(String(anim), 0.0)
				_player.seek(length * float(i) / 24.0, true)
				var at: Vector3 = to_rig * _skeleton.get_bone_global_pose(bone).origin
				lo = minf(lo, at.z)
				hi = maxf(hi, at.z)
			reach = maxf(reach, hi - lo)
		# A foot that hardly travels is a hover or a shuffle, not a stride.
		if reach > height * 0.12:
			_stride[clip] = reach * 2.0
	_player.stop()

## [param node]'s transform in [param ancestor]'s space, without needing the
## tree (the body is measured while it is being built).
func _relative_xform(node: Node3D, ancestor: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != ancestor:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf

## Sans's bind pose is a T-pose, and his idle holds his right arm in his pocket.
## Several clips (run, blaster, bone, teleport) only key the LEFT arm: their
## right-arm tracks sit at the bind pose, so the arm snaps out into a T-pose
## whenever one plays, and cross-fades drag it there too.
##
## This copies the idle pose into every other clip for each bone that idle holds
## away from the bind pose and that clip leaves at the bind pose (or doesn't key
## at all, which the importer does for unchanged tracks). Clips that animate the
## bone themselves, like walk's arm swing, are left alone. The patched clips are
## shared, so it only does work the first time; later calls find nothing to fix.
func _patch_unkeyed_bones() -> void:
	if _player == null or _skeleton == null:
		return
	var idle_name := _default_anim()
	if idle_name == &"" or not _player.has_animation(String(idle_name)):
		return
	var idle: Animation = _player.get_animation(String(idle_name))

	# [track path, idle rotation, bind rotation] for every bone idle holds posed.
	var held: Array = []
	for t in idle.get_track_count():
		if idle.track_get_type(t) != Animation.TYPE_ROTATION_3D:
			continue
		var path: NodePath = idle.track_get_path(t)
		var bone := _skeleton.find_bone(str(path).get_slice(":", 1))
		if bone < 0:
			continue
		var bind_q := _skeleton.get_bone_rest(bone).basis.orthonormalized().get_rotation_quaternion()
		var idle_q: Quaternion = idle.rotation_track_interpolate(t, 0.0)
		if _quat_gap(idle_q, bind_q) > UNKEYED_EPSILON:
			held.append([path, idle_q, bind_q])
	if held.is_empty():
		return

	var patched := 0
	for anim_name in _player.get_animation_list():
		if anim_name == String(idle_name) or anim_name == "RESET":
			continue
		var anim: Animation = _player.get_animation(anim_name)
		for entry in held:
			var path: NodePath = entry[0]
			var t := anim.find_track(path, Animation.TYPE_ROTATION_3D)
			if t >= 0 and not _track_is_at(anim, t, entry[2]):
				continue  # this clip animates the bone itself
			if t >= 0:
				anim.remove_track(t)
			var nt := anim.add_track(Animation.TYPE_ROTATION_3D)
			anim.track_set_path(nt, path)
			anim.rotation_track_insert_key(nt, 0.0, entry[1])
			anim.rotation_track_insert_key(nt, maxf(anim.length, 0.01), entry[1])
			patched += 1
	if patched > 0:
		# Tracks changed under the player; drop anything it resolved already.
		_player.clear_caches()

func _quat_gap(a: Quaternion, b: Quaternion) -> float:
	return 1.0 - absf(a.dot(b))

## True when every key of rotation track [param t] equals [param q].
func _track_is_at(anim: Animation, t: int, q: Quaternion) -> bool:
	for k in anim.track_get_key_count(t):
		var v: Quaternion = anim.track_get_key_value(t, k)
		if _quat_gap(v, q) > UNKEYED_EPSILON:
			return false
	return true

## Makes the idle / walk / run / fall clips of the current rig loop.
func _force_locomotion_loops() -> void:
	if _player == null:
		return
	for clip in [&"idle", &"walk", &"run", &"fall"]:
		var anim_name := _clip_name(clip)
		if anim_name == &"":
			continue
		var anim: Animation = _player.get_animation(String(anim_name))
		if anim != null and anim.loop_mode == Animation.LOOP_NONE:
			anim.loop_mode = Animation.LOOP_LINEAR

## Gives a clip-less rigged model (a converted MMD model) an AnimationPlayer with
## generated clips. Returns null if the model has no skeleton or no <name>.rig.json.
func _build_mmd_player(inst: Node3D) -> AnimationPlayer:
	var skeletons := _skeletons(inst)
	if skeletons.is_empty():
		return null
	var sidecar := MmdRig.load_sidecar(rigged_model.resource_path)
	if sidecar.is_empty():
		push_warning("[CharacterAnimator] '%s' has no animations and no .rig.json beside it"
				% rigged_model.resource_path)
		return null
	var generator := MmdRig.new()
	var player := generator.build_player(inst, skeletons[0], sidecar,
			StringName(rigged_model.resource_path.get_file().get_basename()))
	if player == null:
		return null
	inst.add_child(player)
	_mmd_info = sidecar
	_mmd_rig = generator
	_mmd_root = inst
	return player

## A model that ships its own animations (Sans) can still get the clips it
## lacks - the menu showcase, a taunt, hurt, death... - when a .rig.json part
## map sits beside it and clips.json has them authored for this body. Baked
## clips always win; generated ones only fill the gaps.
## Clips this body got from clips.json rather than from its own file. They
## are authored in real time, so the rig's playback rate (which speeds up a
## model's own slow baked clips, Sans's 2x) must not apply to them.
var _generated_anims: Dictionary = {}


## Playback rate for [param anim]: the rig's rate for its own baked clips, 1 for
## generated ones and for the idle/menu loops (those were authored to be
## watched at their own pace; at 2x Sans's idle bobbed twice a second).
func _anim_rate(anim: StringName, clip: StringName = &"") -> float:
	if _generated_anims.has(anim) or clip in [&"idle", &"menu"]:
		return 1.0
	return maxf(rigged_anim_speed, 0.01)


func _add_generated_clips(inst: Node3D) -> void:
	_generated_anims.clear()
	var sidecar := MmdRig.load_sidecar(rigged_model.resource_path)
	if sidecar.is_empty():
		return
	var skeletons := _skeletons(inst)
	if skeletons.is_empty():
		return
	var key := StringName(rigged_model.resource_path.get_file().get_basename())
	var wanted: Array[StringName] = []
	for clip in MmdRig.CLIPS:
		if _clip_name(clip) == &"" and not AnimStore.get_clip(key, clip).is_empty():
			wanted.append(clip)
	if wanted.is_empty():
		return
	var generator := MmdRig.new()
	if not generator.setup(skeletons[0], sidecar, key):
		return
	# Generated tracks are addressed from the model's root, like the baked ones.
	var root := _player.get_node_or_null(_player.root_node) as Node3D
	if root == null:
		root = inst
	var lib := _player.get_animation_library(&"")
	if lib == null:
		lib = AnimationLibrary.new()
		_player.add_animation_library(&"", lib)
	for clip in wanted:
		lib.add_animation(clip, generator.make_clip(root, clip))
		_generated_anims[clip] = true


func _find_animation_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var found := _find_animation_player(c)
		if found != null:
			return found
	return null

## Builds the transform that scales the rig to [member rigged_height] and puts
## its feet on the animator's origin.
##
## Skinned meshes report a bind-pose AABB, and this GLB's bind pose is bigger
## than the posed model, so the height is measured with the idle animation
## applied - in the rig's own space, which includes the Armature node's own
## scale. It measures the posed meshes rather than the bones: a skull, hair or
## boot can hang past the last bone, and scaling by the bone span alone then
## draws the body taller than [member rigged_height].
func _compute_fit(inst: Node3D) -> Transform3D:
	var yaw := deg_to_rad(rigged_yaw_degrees)
	var basis := Basis(Vector3.UP, yaw)
	var scale_factor := 1.0

	var span := _bone_y_range(inst)
	if not _mmd_info.is_empty():
		# MMD rigs carry helper bones far outside the body (camera/IK targets), so
		# bone extents are meaningless; the converter recorded the mesh's extent.
		span = Vector2(float(_mmd_info.get("min_y", 0.0)), float(_mmd_info.get("max_y", 1.0)))
	var height := span.y - span.x
	# The soles of a skinned mesh usually sit below the lowest bone. Ground on
	# the posed mesh instead, or the character hovers by that gap - and measure
	# the drawn height from those same bounds.
	var ground := span.x
	if height > 0.01:
		var mesh_bounds := Vector2(INF, -INF)
		if _mmd_info.is_empty():
			mesh_bounds = _posed_mesh_bounds_total(inst)
		if is_finite(mesh_bounds.x):
			ground = mesh_bounds.x
			if is_finite(mesh_bounds.y) and mesh_bounds.y > ground:
				height = mesh_bounds.y - ground
		if rigged_height > 0.0:
			scale_factor = rigged_height / height
			basis = basis.scaled(Vector3.ONE * scale_factor)

	# Where the feet end up in the model's own space, after yaw+scale.
	var foot_y := ground * scale_factor
	return Transform3D(basis, Vector3(0.0, -foot_y, 0.0))

## Lowest and highest bone Y with the model's idle pose applied, in the rig's
## own space (so the Armature node's scale is included).
func _bone_y_range(inst: Node3D) -> Vector2:
	_apply_rest_pose(inst)
	var lo := INF
	var hi := -INF
	var to_rig := inst.global_transform.affine_inverse()
	for s in _skeletons(inst):
		var to_rig_skel: Transform3D = to_rig * s.global_transform
		for b in range(s.get_bone_count()):
			var y: float = (to_rig_skel * s.get_bone_global_pose(b).origin).y
			lo = minf(lo, y)
			hi = maxf(hi, y)
	if lo == INF:
		return Vector2.ZERO
	return Vector2(lo, hi)

## Lowest visible point of the posed meshes (preferring the feet), measured in
## the model's own space. Cached per model because every bot shares one GLB.
func _posed_mesh_bounds_total(inst: Node3D) -> Vector2:
	var key := "%s|%s" % [str(rigged_model.resource_path), str(_default_anim())]
	if _mesh_bounds_cache.has(key):
		return _mesh_bounds_cache[key]
	if _skeleton == null:
		return Vector2(INF, -INF)

	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(inst, meshes)
	var to_inst := inst.global_transform.affine_inverse()
	var lo := INF
	var hi := -INF
	var foot_lo := INF
	for m in meshes:
		var b := _posed_mesh_bounds(m, to_inst)
		if not is_finite(b.x):
			continue
		lo = minf(lo, b.x)
		hi = maxf(hi, b.y)
		var n := String(m.name).to_lower()
		if n.contains("feet") or n.contains("foot") or n.contains("shoe") or n.contains("slipper"):
			foot_lo = minf(foot_lo, b.x)
	var result := Vector2(foot_lo if is_finite(foot_lo) else lo, hi)
	_mesh_bounds_cache[key] = result
	return result

## Skinned Y bounds of one mesh at the currently applied skeleton pose.
func _posed_mesh_bounds(mi: MeshInstance3D, to_inst: Transform3D) -> Vector2:
	if mi.mesh == null or mi.skin == null or _skeleton == null:
		return Vector2(INF, -INF)
	var skin: Skin = mi.skin
	var skel := _skeleton
	var xform := to_inst * skel.global_transform
	var lo := INF
	var hi := -INF
	var bone_cache := {}
	for s in mi.mesh.get_surface_count():
		var arrays: Array = mi.mesh.surface_get_arrays(s)
		if arrays.size() <= Mesh.ARRAY_WEIGHTS:
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		if verts == null or bones == null or weights == null or weights.is_empty():
			continue
		for v in verts.size():
			var p := Vector3.ZERO
			for k in 4:
				var w := weights[v * 4 + k]
				if w <= 0.0001:
					continue
				var bind := bones[v * 4 + k]
				if bind < 0 or bind >= skin.get_bind_count():
					continue
				var bone := skin.get_bind_bone(bind)
				if bone < 0:
					bone = skel.find_bone(str(skin.get_bind_name(bind)))
				if bone < 0:
					continue
				var bx: Transform3D
				if bone_cache.has(bind):
					bx = bone_cache[bind]
				else:
					bx = skel.get_bone_global_pose(bone) * skin.get_bind_pose(bind)
					bone_cache[bind] = bx
				p += (bx * verts[v]) * w
			var y := (xform * p).y
			lo = minf(lo, y)
			hi = maxf(hi, y)
	return Vector2(lo, hi)

## Bones that a layered upper-body action is allowed to drive. The hips and
## the whole leg chain stay on the locomotion clip, so an action can play while
## walking without freezing or sliding the feet.
##
## The mask comes from the skeleton's own hierarchy rather than a list of bone
## names: it is every descendant of the highest ancestor of the head that has no
## leg bone under it. On an English rig that is the spine, on a converted MMD rig
## it is 上半身 - and 下半身, 足, the skirts and the root bone all fall outside it
## either way. Only a rig with no recognisable head or legs falls back to names.
func _collect_upper_bones(skel: Skeleton3D) -> PackedInt32Array:
	var head := _head_bone(skel)
	var legs := _leg_bones(skel)
	if head >= 0 and not legs.is_empty():
		var blocked := {}
		for b in legs:
			_mark_subtree(skel, b, blocked)
		# Climb from the head while the parent's subtree still holds no leg.
		var root := head
		var node := head
		while node >= 0:
			var parent := skel.get_bone_parent(node)
			if parent < 0:
				break
			if blocked.has(parent) or _subtree_touches(skel, parent, blocked):
				break
			root = parent
			node = parent
		var out := PackedInt32Array()
		var stack: Array[int] = [root]
		while not stack.is_empty():
			var b: int = stack.pop_back()
			if blocked.has(b):
				continue
			out.append(b)
			for c in skel.get_bone_children(b):
				stack.append(c)
		if out.size() >= 3:
			return out

	# No head/leg chain (a prop, a flower): fall back to names.
	var by_name := PackedInt32Array()
	for i in skel.get_bone_count():
		var n := skel.get_bone_name(i).to_lower()
		if _is_legation(n) or n == "hips" or n == "center" or n == "centre" \
				or n == "groove" or n == "mother" or n == "master" or n == "root" \
				or n.begins_with("lower") or n == "下半身" or n == "センター" \
				or n == "waist" or n == "pelvis":
			continue
		by_name.append(i)
	return by_name


## True when a bone name starts a leg chain (or is part of one).
func _is_legation(bone_name: String) -> bool:
	for hint in LEG_HINTS:
		if bone_name.begins_with(hint):
			return true
	return false


## Bone indices whose names look like a leg root; their subtrees are the legs.
func _leg_bones(skel: Skeleton3D) -> Array[int]:
	var out: Array[int] = []
	for i in skel.get_bone_count():
		if _is_legation(skel.get_bone_name(i).to_lower()):
			out.append(i)
	return out


## The rig's head bone, by exact then partial name (MMD calls it 頭).
func _head_bone(skel: Skeleton3D) -> int:
	var partial := -1
	for i in skel.get_bone_count():
		var n := skel.get_bone_name(i).to_lower()
		if n == "head" or n == "頭":
			return i
		if partial < 0 and (n.contains("head") or n.contains("頭")):
			partial = i
	return partial


## Marks [param root] and every bone below it in [param out].
func _mark_subtree(skel: Skeleton3D, root: int, out: Dictionary) -> void:
	var stack: Array[int] = [root]
	while not stack.is_empty():
		var b: int = stack.pop_back()
		out[b] = true
		for c in skel.get_bone_children(b):
			stack.append(c)


## True when any bone in [param root]'s subtree is in [param set].
func _subtree_touches(skel: Skeleton3D, root: int, set: Dictionary) -> bool:
	var stack: Array[int] = [root]
	while not stack.is_empty():
		var b: int = stack.pop_back()
		if set.has(b):
			return true
		for c in skel.get_bone_children(b):
			stack.append(c)
	return false

## Puts the rig into its idle pose (or the first available one) so bone-driven
## measurements reflect what the player will actually see.
func _apply_rest_pose(inst: Node3D) -> void:
	var anim := _default_anim()
	if _player != null and anim != &"":
		_player.play(anim)
		_player.seek(0.0, true)
		_player.advance(0.0)
	for s in _skeletons(inst):
		s.force_update_all_bone_transforms()

func _skeletons(n: Node) -> Array[Skeleton3D]:
	var out: Array[Skeleton3D] = []
	if n is Skeleton3D:
		out.append(n)
	for c in n.get_children():
		out.append_array(_skeletons(c))
	return out

## The rig's fallback animation: idle when mapped, otherwise whatever the model
## ships first. Used so the bind pose is never displayed.
func _default_anim() -> StringName:
	var idle := _clip_name(&"idle")
	if idle != &"":
		return idle
	if _player != null:
		var names := _player.get_animation_list()
		if not names.is_empty():
			return StringName(names[0])
	return &""


## Maps a game clip name onto an animation this rig actually ships.
## Returns &"" when the model has no equivalent.
func _clip_name(clip: StringName) -> StringName:
	if clip_map.has(clip):
		return _find_anim(str(clip_map[clip]))
	# No explicit map: fall back to a name match.
	return _find_anim(String(clip))

## Looks an animation up by name, tolerating the importer's loop-suffix
## handling: Sans's clips are authored as "idle_loop" / "walk_loop" / "run_loop",
## and depending on import settings they keep or lose the suffix.
func _find_anim(anim_name: String) -> StringName:
	if _player == null or anim_name.is_empty():
		return &""
	for candidate in [anim_name, anim_name + "_loop", anim_name + "-loop"]:
		if _player.has_animation(candidate):
			return StringName(candidate)
	return &""

func _play_anim(anim: StringName, speed: float = 1.0, clip: StringName = &"") -> void:
	if _player == null or anim == &"" or not _player.has_animation(String(anim)):
		return
	var rate := speed * _anim_rate(anim, clip)
	if _skinned_anim == anim and _player.is_playing():
		# Already running: only refresh the playback rate.
		_player.speed_scale = rate
		_skinned_clip = clip
		return

	# Walk <-> run share a stride, so carry the cycle phase across. Starting the
	# new clip at 0 while the old one is mid-stride makes the feet pop.
	var phase := -1.0
	if _is_cycle(_skinned_clip) and _is_cycle(clip) and _player.is_playing():
		var old_name := String(_player.current_animation)
		if _player.has_animation(old_name):
			var old_len := _player.get_animation(old_name).length
			if old_len > 0.0:
				phase = fposmod(_player.current_animation_position / old_len, 1.0)

	_skinned_anim = anim
	_skinned_clip = clip
	_player.speed_scale = rate
	# The fade is measured in the player's own scaled time, so a fast clip eats
	# it quickly; stretch it a little to compensate.
	_player.play(String(anim), BLEND_TIME * clampf(rate, 1.0, 2.0))
	if phase >= 0.0:
		var new_len := _player.get_animation(String(anim)).length
		_player.seek(phase * new_len, false)

func _is_cycle(clip: StringName) -> bool:
	return clip == &"walk" or clip == &"run"

# ------------------------------------------------------------ state machine

func _process(delta: float) -> void:
	if not enabled:
		return
	if manual_pose:
		# The animation editor poses the rig itself; props still follow it.
		_update_hand_slots()
		return

	if _backend == Backend.TEMP:
		if _temp != null:
			_temp.update(delta, _speed, _airborne, _strafe)
	elif _backend == Backend.SKINNED:
		_update_skinned(delta)
		_apply_layered_action()
	else:
		_update_rigid(delta)
	_update_hand_slots()

## Puts each hand slot in its palm and turns it with the hand, every frame.
## Done in world space instead of with a BoneAttachment3D: the slot never
## inherits bone space, so the per-rig scale and rest-pose differences that used
## to throw props around cannot reach it.
##
## Where the rig has finger bones (_hand_info()), the item sits in the palm and
## the fingers close around it; rigs without fingers hold it just past the
## wrist.
func _update_hand_slots() -> void:
	if _hand_slots.is_empty():
		return
	for side in _hand_slots:
		var holder = _hand_slots[side]
		if holder == null or not is_instance_valid(holder) or not holder.is_inside_tree():
			continue
		var bone := _cached_hand_bone(side)
		if _backend != Backend.SKINNED or _skeleton == null or bone < 0:
			holder.set_meta(&"bone_driven", false)
			continue
		var skel_xf := _skeleton.global_transform
		var body := global_basis.orthonormalized()
		# Scaled with the body: the fighter-select stage scales a fighter to its
		# chart height, and the weapon has to grow with the hand holding it.
		var grow := global_basis.get_scale().x
		var wrist_pose := _skeleton.get_bone_global_pose(bone)
		var wrist: Vector3 = skel_xf * wrist_pose.origin
		# Forearm direction: from the nearest ancestor that is not sitting on
		# the wrist itself (MMD rigs put a twist bone in between).
		var fore := -body.y
		var up_chain := _skeleton.get_bone_parent(bone)
		for hop in 3:
			if up_chain < 0:
				break
			var joint: Vector3 = skel_xf * _skeleton.get_bone_global_pose(up_chain).origin
			if joint.distance_to(wrist) > 0.02:
				fore = (wrist - joint).normalized()
				break
			up_chain = _skeleton.get_bone_parent(up_chain)

		var info := _hand_info(side)
		var holding := _slot_holds_item(holder)
		_close_fist(info, holding)
		# A gripped weapon stands at right angles to the forearm: arm hanging
		# down, it points ahead; arm raised to the front, it points up; arm
		# overhead, it lies back for the swing. A fist's knuckle line runs the
		# same way, so the weapon passes through the closed fingers.
		# A blade (a knife, a sword) is held with the wrist cocked down a
		# little, so at rest it points ahead rather than standing up past the
		# face; a polearm (spear, trident) keeps the lift that clears the ground.
		var lift := 0.3 if _slot_item_reach(holder) > 1.6 else -0.3
		var point := body.x.cross(fore) + body.y * lift
		if point.length() < 0.05:
			point = body.y
		point = point.normalized()
		var palm: Vector3 = wrist + fore * 0.05 * grow
		if not info.is_empty():
			palm = skel_xf * (wrist_pose * (info["grip"] as Vector3))
		var roll := -fore
		if absf(roll.dot(point)) > 0.95:
			roll = body.y if absf(body.y.dot(point)) < 0.95 else -body.z
		holder.global_transform = Transform3D(Basis.looking_at(point, roll) * Basis.from_scale(Vector3.ONE * grow), palm)
		holder.set_meta(&"bone_driven", true)


func _slot_item_reach(holder: Node) -> float:
	for child in holder.get_children():
		var r: Variant = child.get(&"reach")
		if r != null:
			return float(r)
	return 0.0


func _slot_holds_item(holder: Node) -> bool:
	for child in holder.get_children():
		if child.has_method(&"has_item") and child.has_item():
			return true
	return false


## Per hand: the grip point and weapon axis in the wrist bone's own frame, and
## the finger bones with their fist rotations. Measured once per body from the
## rest pose. Empty when the rig has no usable finger bones.
var _hand_cache: Dictionary = {}
var _hand_cache_owner: Skeleton3D = null

const FINGER_KEYS := {
	"thumb": ["thumb", "親指"],
	"index": ["fore", "pointer", "index", "人指", "人差"],
	"middle": ["middle", "中指"],
	"ring": ["third", "ring", "薬指"],
	"little": ["little", "pinky", "小指"],
}
## Helper and tip bones that sit in the finger chains but do not bend skin.
const FINGER_SKIP := ["握", "拡", "先", "hid", "dummy", "_end", "tip"]
## Fist: how far each finger segment closes (base, middle, tip), radians.
const FIST_CURL := [1.15, 1.35, 0.95]
const THUMB_CURL := [0.25, 0.45, 0.55]


func _hand_info(side: String) -> Dictionary:
	if _skeleton == null:
		return {}
	if _hand_cache_owner != _skeleton:
		_hand_cache.clear()
		_hand_cache_owner = _skeleton
	if _hand_cache.has(side):
		return _hand_cache[side]
	var info := _measure_hand(side)
	_hand_cache[side] = info
	return info


func _finger_kind(bone_name: String) -> String:
	var n := bone_name.to_lower()
	for skip in FINGER_SKIP:
		if n.contains(skip):
			return ""
	for kind in FINGER_KEYS:
		for key in FINGER_KEYS[kind]:
			if n.contains(key):
				return kind
	return ""


func _measure_hand(side: String) -> Dictionary:
	var wrist := _cached_hand_bone(side)
	if wrist < 0:
		return {}
	var chains := {}
	for child in _skeleton.get_bone_children(wrist):
		var kind := _finger_kind(_skeleton.get_bone_name(child))
		if kind == "" or chains.has(kind):
			continue
		var chain: Array[int] = [child]
		var at := child
		for i in 3:
			var next := -1
			for c in _skeleton.get_bone_children(at):
				if _finger_kind(_skeleton.get_bone_name(c)) == kind:
					next = c
					break
			if next < 0:
				break
			chain.append(next)
			at = next
		chains[kind] = chain
	var across: Array[String] = []
	for kind in ["index", "middle", "ring", "little"]:
		if chains.has(kind):
			across.append(kind)
	if across.size() < 2:
		return {}
	var rest := func(b: int) -> Vector3:
		return _skeleton.get_bone_global_rest(b).origin
	var wrist_rest := _skeleton.get_bone_global_rest(wrist)
	var first: int = chains[across[0]][0]
	var last: int = chains[across[-1]][0]
	var knuckle := Vector3.ZERO
	for kind in across:
		knuckle += rest.call(chains[kind][0])
	knuckle /= float(across.size())
	var palm_len := knuckle.distance_to(wrist_rest.origin)
	if palm_len < 0.0001:
		return {}
	# Across the knuckles, little finger to index.
	var axis: Vector3 = (rest.call(first) - rest.call(last)).normalized()
	var along := (knuckle - wrist_rest.origin) / palm_len
	# Palm side: perpendicular to both, on the side the thumb sits.
	var palm_n := axis.cross(along).normalized()
	if chains.has("thumb"):
		var t: Vector3 = rest.call(chains["thumb"][0]) - knuckle
		if t.dot(palm_n) < 0.0:
			palm_n = -palm_n
	var grip_rest := wrist_rest.origin + along * palm_len * 0.85 + palm_n * palm_len * 0.3
	# Fingers close toward the palm: rotate about along x palm_n.
	var bend_axis := along.cross(palm_n).normalized()
	var curls: Array = []
	for kind in chains:
		var chain: Array = chains[kind]
		var amounts: Array = THUMB_CURL if kind == "thumb" else FIST_CURL
		var k := bend_axis
		if kind == "thumb":
			var tdir: Vector3 = (rest.call(chain[-1]) - rest.call(chain[0]))
			if tdir.length() > 0.0001:
				k = tdir.normalized().cross(palm_n).normalized()
		for i in chain.size():
			var b: int = chain[i]
			var local_axis := (_skeleton.get_bone_global_rest(b).basis.inverse() * k).normalized()
			var rest_rot := _skeleton.get_bone_rest(b).basis.get_rotation_quaternion()
			var amount: float = amounts[mini(i, amounts.size() - 1)]
			curls.append([b, rest_rot, rest_rot * Quaternion(local_axis, amount)])
	return {
		"grip": wrist_rest.affine_inverse() * grip_rest,
		"curls": curls,
	}


## Closes (or opens) the fingers of [param info]'s hand.
func _close_fist(info: Dictionary, closed: bool) -> void:
	if info.is_empty() or _skeleton == null:
		return
	if bool(info.get("closed", false)) == closed:
		if not closed:
			return
	for entry in info["curls"]:
		_skeleton.set_bone_pose_rotation(int(entry[0]), entry[2] if closed else entry[1])
	info["closed"] = closed

func _cached_hand_bone(side: String) -> int:
	if _hand_bone_cache.has(side) and _hand_bone_owner == _skeleton:
		return int(_hand_bone_cache[side])
	if _hand_bone_owner != _skeleton:
		_hand_bone_cache.clear()
		_hand_bone_owner = _skeleton
	_hand_bone_cache[side] = _hand_bone(side)
	return int(_hand_bone_cache[side])

# --- rigid ---

func _update_rigid(delta: float) -> void:
	if _dead:
		# The death clip holds on its final keyframe; just keep advancing time.
		_time += delta
		_blend = minf(_blend + delta / BLEND_TIME, 1.0)
		_pose = _evaluate(_current, _time)
		_apply_pose()
		return

	if not _locked.is_empty():
		_locked_time += delta
		if _locked_time >= float(_library[_locked]["duration"]):
			_locked = &""
			_time = 0.0
			_play_locomotion()
	else:
		# Re-pick the locomotion clip every frame so speed / airborne changes
		# take effect immediately. play() is a no-op when unchanged.
		_play_locomotion()

	_time += delta
	_blend = minf(_blend + delta / BLEND_TIME, 1.0)

	_pose_prev = _pose
	_pose = _evaluate(_current, _time)
	if _blend < 1.0 and not _previous.is_empty():
		var from := _evaluate(_previous, _time)
		_pose = _lerp_pose(from, _pose, _blend)

	_apply_pose()

## Rotates each part's pivot node from the current pose.
func _apply_pose() -> void:
	if _pivots.is_empty():
		return

	# Strafe lean is layered on top of the clip pose, scaled by how fast the
	# character is moving so a stationary turn doesn't tilt anything.
	var lean := _strafe_lean()
	for p in range(PS1Model.PART_COUNT):
		var node: Node3D = _pivots[p]
		if node == null:
			continue
		var euler: Vector3 = _pose.get(p, Vector3.ZERO)
		match p:
			Part.TORSO:
				euler.z += lean
			Part.HEAD:
				euler.z += lean * 0.45
		node.rotation = euler

# --- skinned ---

func _update_skinned(delta: float) -> void:
	if _dead:
		_locked = &""
		_locked_time = 0.0
		_type_lock = &""
		_tracks = []
		_layer_fade_time = 0.0
		_update_skin_effect(delta)
		return

	# A lapsed action's pose fades back into the leg cycle over LAYER_FADE.
	if _type_lock.is_empty() and not _tracks.is_empty():
		_layer_fade_time += delta
	if _locked.is_empty():
		_play_skinned_locomotion()
	else:
		if not _tracks.is_empty():
			# Upper-body action: keep re-picking the leg cycle from the live
			# speed, so walk/run/airborne stays moving under the arm motion.
			_play_skinned_locomotion()
		_locked_time += delta
		if _locked_time >= _locked_duration:
			var was_layered := not _tracks.is_empty()
			_locked = &""
			_locked_time = 0.0
			if was_layered:
				# Hold: keep the last action pose and fade it out; the leg
				# cycle is already running underneath.
				_type_lock = &""
				_layer_fade_time = 0.0
			else:
				_play_skinned_locomotion()

	_update_skin_effect(delta)

func _play_skinned_locomotion() -> void:
	var fall := _clip_name(&"fall")
	if _airborne and fall != &"":
		_play_anim(fall, 1.0, &"fall")
		return

	# Pick the locomotion state with hysteresis (see WALK_ENTER_SPEED etc.).
	match _loco_clip:
		&"run":
			if _speed < WALK_EXIT_SPEED:
				_loco_clip = &"idle"
			elif _speed < RUN_EXIT_SPEED:
				_loco_clip = &"walk"
		&"walk":
			if _speed < WALK_EXIT_SPEED:
				_loco_clip = &"idle"
			elif _speed > RUN_ENTER_SPEED:
				_loco_clip = &"run"
		_:
			if _speed > RUN_ENTER_SPEED:
				_loco_clip = &"run"
			elif _speed > WALK_ENTER_SPEED:
				_loco_clip = &"walk"

	var clip: StringName = _loco_clip
	if clip == &"idle" and idle_override != &"" and _clip_name(idle_override) != &"":
		clip = idle_override
	var speed_scale := 1.0
	if _stride.has(clip) and _player != null and _player.has_animation(String(_clip_name(clip))):
		# One cycle covers exactly the ground the body crosses in that time.
		var cycle := _player.get_animation(String(_clip_name(clip))).length
		speed_scale = clampf(_speed * cycle / float(_stride[clip]), STRIDE_RATE_MIN, STRIDE_RATE_MAX) \
				/ _anim_rate(_clip_name(clip), clip)
	elif clip == &"walk":
		speed_scale = clampf(_speed / WALK_REF_SPEED, SPEED_SCALE_MIN, SPEED_SCALE_MAX)
	elif clip == &"run":
		speed_scale = clampf(_speed / RUN_REF_SPEED, SPEED_SCALE_MIN, SPEED_SCALE_MAX)

	var anim := _clip_name(clip)
	if anim == &"":
		# No clip for this state: stay on the rig's default, never the bind pose.
		anim = _default_anim()
		clip = &"idle"
		speed_scale = 1.0
	_play_anim(anim, speed_scale, clip)

## Advances the procedural hurt recoil / death fall, if one is running.
func _update_skin_effect(delta: float) -> void:
	if _rig == null:
		return

	# Death owns the body until respawn, no matter what else lands.
	if _dead and _effect_kind != &"death":
		_effect_kind = &"death"
		_effect_time = 0.0

	if _effect_kind == &"hurt":
		_effect_time += delta
		var total := HURT_RECOIL_TIME + HURT_RECOVER_TIME
		# Snap back, then settle.
		var t := clampf(_effect_time / total, 0.0, 1.0)
		var amount := sin(t * PI)
		var angle := SKINNED_HURT_ANGLE if _backend == Backend.SKINNED else HURT_RECOIL_ANGLE
		_set_effect_pose(amount * angle, 0.0)
		if _effect_time >= total:
			_effect_kind = &""
			_effect_time = 0.0
			_set_effect_pose(0.0, 0.0)
	elif _effect_kind == &"death":
		_effect_time += delta
		var t := clampf(_effect_time / DEATH_FALL_TIME, 0.0, 1.0)
		# Ease out so the body accelerates into the ground.
		var eased := 1.0 - pow(1.0 - t, 3.0)
		_set_effect_pose(-eased * DEATH_FALL_ANGLE, 0.0)
	else:
		_set_effect_pose(0.0, _strafe_lean())

## Applies pitch (procedural) and roll (strafe lean) about the feet.
func _set_effect_pose(pitch: float, roll: float) -> void:
	if _rig == null:
		return
	var basis := Basis(Vector3.RIGHT, pitch) * Basis(Vector3.BACK, roll)
	_rig.transform = Transform3D(basis, Vector3.ZERO)

# ------------------------------------------------------------------- API

func _strafe_lean() -> float:
	if _backend == Backend.SKINNED:
		# Imported clips carry their own weight shifts. A global roll on top
		# reads as a static tilt, not as animation.
		return 0.0
	return _strafe * minf(_speed / RUN_THRESHOLD, 1.0) * STRAFE_LEAN

func _play_locomotion() -> void:
	var next: StringName = &"idle"
	if _airborne:
		next = &"fall"
	elif _speed > 0.35:
		next = &"walk" if _speed < RUN_THRESHOLD else &"run"
	play(next)

## Feeds locomotion state. Airborne transitions drive the jump/land one-shots.
func set_speed(speed: float) -> void:
	_speed = speed

func set_airborne(airborne: bool) -> void:
	if airborne == _airborne:
		return
	_airborne = airborne
	if _dead:
		return
	if airborne:
		play_once(&"jump", true)
	else:
		play_once(&"land", true)

func set_strafe(lateral: float) -> void:
	_strafe = clampf(lateral, -1.0, 1.0)

func set_dead(dead: bool) -> void:
	if _dead == dead:
		return
	_dead = dead
	if _backend == Backend.TEMP:
		if _temp != null:
			_temp.set_dead(dead)
		if not dead:
			_airborne = false
		return
	_locked = &""
	_locked_time = 0.0
	_type_lock = &""
	_tracks = []
	_layer_fade_time = 0.0
	_time = 0.0
	if dead:
		if _backend == Backend.SKINNED:
			_effect_kind = &"death"
			_effect_time = 0.0
			var death_anim := _clip_name(&"death")
			if death_anim != &"":
				_play_anim(death_anim, 1.0)
			else:
				# No death clip: stop the rig and let the fall sell it.
				if _player != null:
					_player.speed_scale = 0.0
		else:
			_previous = _current
			_blend = 0.0
			_current = _library["death"]
	else:
		_airborne = false
		_effect_kind = &""
		_effect_time = 0.0
		if _backend == Backend.SKINNED:
			_set_effect_pose(0.0, 0.0)
			# Do NOT call AnimationPlayer.stop(): it clears the pose back to the
			# skeleton's bind pose (a T-pose) for a frame. Blending straight into
			# idle keeps a valid pose on screen the whole time.
			if _player != null:
				_player.speed_scale = maxf(rigged_anim_speed, 0.01)
			_play_skinned_locomotion()
		else:
			_play_locomotion()

## Blends the attack/cast pose over the AnimationPlayer's pose, AFTER the
## player wrote this frame. The player keeps driving the whole skeleton, so
## legs never stop; the layer only re-mixes the upper-body bones toward the
## action sample. While the lock runs the mix fades in; when it lapses the
## final pose fades back out over LAYER_FADE, so nothing ever snaps.
func _apply_layered_action() -> void:
	if _skeleton == null or _dead or _tracks.is_empty():
		return
	var weight := 0.0
	var sample_time := 0.0
	var sample_anim: Animation = _tracks[0][2]
	if not _type_lock.is_empty():
		# Action running: fade in and chase the clip's own clock.
		sample_time = clampf(_locked_time * _anim_rate(_clip_name(_type_lock)), 0.0, sample_anim.length)
		weight = clampf(_locked_time / LAYER_FADE, 0.0, 1.0)
	else:
		# Fading hold: hold the final pose while the player's pose takes
		# the body back.
		if _layer_fade_time >= LAYER_FADE:
			_tracks = []
			return
		weight = 1.0 - _layer_fade_time / LAYER_FADE
		sample_time = sample_anim.length
	if weight <= 0.0:
		return
	for pair in _tracks:
		var bone: int = pair[0]
		var track_type: int = pair[1]
		var anim: Animation = pair[2]
		var track: int = pair[3]
		var value: Variant = _sample_action(anim, track, sample_time)
		if value == null:
			continue
		match track_type:
			Animation.TYPE_ROTATION_3D:
				var q: Quaternion = value
				var cur := _skeleton.get_bone_pose_rotation(bone)
				_skeleton.set_bone_pose_rotation(bone, cur.slerp(q, weight))
			Animation.TYPE_POSITION_3D:
				var p: Vector3 = value
				var cur_pos := _skeleton.get_bone_pose_position(bone)
				_skeleton.set_bone_pose_position(bone, cur_pos.lerp(p, weight))
			Animation.TYPE_SCALE_3D:
				var sc: Vector3 = value
				var cur_sc := _skeleton.get_bone_pose_scale(bone)
				_skeleton.set_bone_pose_scale(bone, cur_sc.lerp(sc, weight))

## Samples [param track] of [param anim] at [param time], interpolating between
## the surrounding keys.
func _sample_action(anim: Animation, track: int, time: float) -> Variant:
	var count := anim.track_get_key_count(track)
	if count == 0:
		return null
	if count == 1:
		return anim.track_get_key_value(track, 0)
	var i := 0
	while i < count and anim.track_get_key_time(track, i) <= time:
		i += 1
	if i <= 0:
		return anim.track_get_key_value(track, 0)
	if i >= count:
		return anim.track_get_key_value(track, count - 1)
	var t0 := anim.track_get_key_time(track, i - 1)
	var t1 := anim.track_get_key_time(track, i)
	var f := clampf((time - t0) / (t1 - t0), 0.0, 1.0) if t1 > t0 else 0.0
	var a: Variant = anim.track_get_key_value(track, i - 1)
	var b: Variant = anim.track_get_key_value(track, i)
	if a is Quaternion and b is Quaternion:
		return (a as Quaternion).slerp(b as Quaternion, f)
	if a is Vector3 and b is Vector3:
		return (a as Vector3).lerp(b as Vector3, f)
	return b

## True when [param clip] should only drive the upper body, leaving the legs on
## their locomotion cycle. Every clip layers unless it deliberately moves the
## legs as well (see [constant FULL_BODY_CLIPS]), so a new attack, dash, cast,
## taunt or flinch never freezes the walk cycle underneath it.
func _is_layered_action(clip: StringName) -> bool:
	return not FULL_BODY_CLIPS.has(clip)

## True when this body can actually play [param clip] (a skinned rig that ships
## or generates it). Lets callers pick an optional clip (a second swing, a
## taunt) and fall back when the model has none.
func has_clip(clip: StringName) -> bool:
	if _backend != Backend.SKINNED:
		return false
	return _clip_name(clip) != &""

## Bakes the upper-body track list of [param anim] into pairs, filtered to what
## the layer can chase, so the per-frame loop skips unused tracks entirely.
func _bake_layer_tracks(anim: Animation) -> Array:
	if _skeleton == null or anim == null:
		return []
	var bones := {}
	for bone in _upper_bones:
		bones[_skeleton.get_bone_name(bone)] = bone
	var out := []
	for t in anim.get_track_count():
		var path := anim.track_get_path(t)
		var bone_name := str(path).get_slice(":", 1)
		if not bones.has(bone_name):
			continue
		out.append([bones[bone_name], anim.track_get_type(t), anim, t])
	return out

func play(clip_name: StringName, restart: bool = false) -> void:
	if _backend == Backend.TEMP:
		return   # locomotion is derived from speed every frame
	if _backend == Backend.SKINNED:
		# A running one-shot owns the rig until it lapses: every later
		# locomotion call has to wait it out.
		if not restart and not _locked.is_empty() and _locked_duration > 0.0:
			return
		if not restart and _locked == clip_name:
			_play_anim(_clip_name(clip_name), 1.0, clip_name)
			return
		# Plain locomotion handover. A fading hold keeps blending through it:
		# the layer re-mixes toward the live pose, so both settle together.
		var anim := _clip_name(clip_name)
		if anim == &"":
			return
		_locked = clip_name
		_locked_time = 0.0
		_locked_duration = 0.0
		_play_anim(anim, 1.0, clip_name)
		return

	if _current.has("name") and _current["name"] == String(clip_name) and not restart:
		return
	_previous = _current
	_blend = 0.0
	_time = 0.0
	_current = _library.get(clip_name, _library["idle"])

func play_once(clip_name: StringName, restart: bool = false) -> void:
	if _dead:
		return
	if _backend == Backend.TEMP:
		if _temp != null:
			_temp.play_once(clip_name)
		return
	if _backend == Backend.SKINNED:
		if _locked == clip_name and not restart:
			return
		# A hit always rocks the whole body back; a rig with a hurt clip
		# adds its upper-body flinch on top.
		if clip_name == &"hurt":
			_effect_kind = &"hurt"
			_effect_time = 0.0
		var anim := _clip_name(clip_name)
		if anim == &"":
			return
		# A new one-shot replaces the old one.
		_locked = clip_name
		_locked_time = 0.0
		_locked_duration = _player.get_animation(String(anim)).length / _anim_rate(anim)
		_layer_fade_time = 0.0
		var tracks := []
		if _is_layered_action(clip_name):
			tracks = _bake_layer_tracks(_player.get_animation(String(anim)))
		if not tracks.is_empty():
			# Layered: the player keeps running the locomotion clip, and the
			# action only re-mixes the upper-body bones on top of it.
			_type_lock = clip_name
			_tracks = tracks
			return
		# Full-body clip, or one with no upper-body tracks to layer.
		_type_lock = &""
		_tracks = []
		_play_anim(anim, 1.0, clip_name)
		return

	if not _library.has(clip_name):
		play(clip_name)
		return
	if _locked == clip_name and not restart:
		return
	_previous = _current
	_blend = 0.0
	_time = 0.0
	_locked = clip_name
	_locked_time = 0.0
	_current = _library[clip_name]

func get_current_clip() -> StringName:
	if _backend == Backend.TEMP:
		return _temp.get_current_clip(_speed, _airborne) if _temp != null else &"idle"
	if _backend == Backend.SKINNED:
		if _dead:
			return &"death"
		if not _locked.is_empty():
			return _locked
		return _skinned_clip
	return StringName(_current.get("name", &"idle"))

## The game clip a one-shot is currently playing, or &"" when the model is on
## its locomotion cycle.
func get_locked_clip() -> StringName:
	return _locked

func get_backend() -> int:
	return _backend

## The rig's AnimationPlayer when driving a skinned model, otherwise null.
## Exposed so tests can verify the default pose and playback rate.
func get_animation_player() -> AnimationPlayer:
	return _player

## How strongly the body is leaning into a strafe, in radians.
func get_lean() -> float:
	return _strafe_lean()

## The procedural reaction currently playing (&"hurt", &"death"), or &"".
func get_effect() -> StringName:
	return _effect_kind

## Transform applied on top of the model for procedural reactions and lean.
## A node that rides the model's hand, for held props: a BoneAttachment3D on a
## skinned rig (so the weapon follows the arm) and a fixed offset otherwise.
func hand_slot(side: String = "R") -> Node3D:
	var cached = _hand_slots.get(side)
	if cached != null and is_instance_valid(cached) and cached.is_inside_tree():
		return cached as Node3D
	# The slot starts at a body-relative grip, which is where it stays for a
	# body with no skeleton. On a skinned rig _update_hand_slots() moves it
	# onto the wrist bone every frame, so the prop follows the arm.
	# Parented to the animator, not to the body model: a form change (UNDYING,
	# NEO, Omega, LV20) or a respawn rebuilds the body, and a slot inside it
	# took the held weapon down with it. Its transform is set in world space
	# every frame anyway, so it does not need to live in the body.
	var holder := Node3D.new()
	holder.name = "Hand_" + side
	add_child(holder)
	holder.position = Vector3(0.38 if side == "R" else -0.38, 0.9, -0.02)
	_hand_slots[side] = holder
	return holder


## Bone index of the wrist for [param side]: from the MMD part map when the
## model has one, by name afterwards (MMD calls the wrist 手首).
func _hand_bone(side: String) -> int:
	if _skeleton == null:
		return -1
	if _mmd_rig != null and _mmd_rig._part_bone.has("wrist_" + side):
		return int(_mmd_rig._part_bone["wrist_" + side])
	var want_right := side == "R"
	for i in _skeleton.get_bone_count():
		var n := _skeleton.get_bone_name(i).to_lower()
		if not (n.contains("hand") or n.contains("wrist") or n.contains("手首")):
			continue
		var is_right := n.contains("_r") or n.contains(".r") or n.ends_with("r") \
			or n.contains("右") or n.contains("right")
		if is_right == want_right:
			return i
	return -1


func get_visual_transform() -> Transform3D:
	return _rig.transform if _rig != null else Transform3D.IDENTITY

## Current per-part euler pose, for diagnostics and tests. Empty for a skinned
## rig, which is posed by its own animation data.
func get_pose() -> Dictionary:
	return _pose

## The MeshInstance3D nodes making up the body, for tests and diagnostics.
func get_part_mesh_instances() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if _backend == Backend.SKINNED or _backend == Backend.TEMP:
		_collect_meshes(_rig, out)
		return out
	for p in range(PS1Model.PART_COUNT):
		var node: Node3D = _pivots[p]
		if node == null:
			continue
		var offset: Node3D = node.get_node_or_null("Offset")
		var mi: MeshInstance3D = offset.get_node_or_null("Mesh") if offset != null else null
		if mi != null:
			out.append(mi)
	return out

func _collect_meshes(n: Node, out: Array[MeshInstance3D]) -> void:
	if n == null:
		return
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append(n)
	for c in n.get_children():
		_collect_meshes(c, out)

## Height of the body as drawn, in metres, before any parent scale. Measured
## from the posed mesh bounds so it includes what the rig scale doesn't (a
## skull or hair above the top bone, a bind pose bigger than the idle pose).
## Falls back to the world AABB for bodies without skinned meshes.
func get_visible_height() -> float:
	if _backend == Backend.SKINNED and _fit != null and _skeleton != null and _fit.get_child_count() > 0:
		var inst := _fit.get_child(0) as Node3D
		if inst != null:
			var span := _posed_mesh_bounds_total(inst)
			if is_finite(span.x) and is_finite(span.y):
				return (span.y - span.x) * _fit.transform.basis.get_scale().y
	return get_world_aabb().size.y

## World-space bounds of the body, for diagnostics.
##
## A skinned mesh's own AABB is its bind pose, which for this GLB is noticeably
## larger than the posed model, so the skinned bounds are measured from the
## bones and padded by a body-thickness margin instead.
func get_world_aabb() -> AABB:
	if _backend == Backend.SKINNED and _skeleton != null:
		var lo := Vector3(INF, INF, INF)
		var hi := Vector3(-INF, -INF, -INF)
		for b in range(_skeleton.get_bone_count()):
			var p: Vector3 = _skeleton.global_transform * _skeleton.get_bone_global_pose(b).origin
			lo = lo.min(p)
			hi = hi.max(p)
		if lo.x != INF:
			return AABB(lo, Vector3.ZERO).expand(hi).grow(0.06)

	var out := AABB()
	var any := false
	for mi in get_part_mesh_instances():
		var a: AABB = mi.global_transform * mi.mesh.get_aabb()
		if not any:
			out = a
			any = true
		else:
			out = out.merge(a)
	return out

# -------------------------------------------------------- pose interpolation

func _evaluate(clip: Dictionary, t: float) -> Dictionary:
	var keys: Array = clip.get("keys", [])
	if keys.is_empty():
		return {}
	var duration: float = maxf(float(clip.get("duration", 1.0)), 0.0001)

	var local: float = t
	if bool(clip.get("loop", false)):
		local = fposmod(local, duration)
	else:
		local = clampf(local, 0.0, duration)

	var prev_k: Dictionary = keys[0]
	var next_k: Dictionary = keys[keys.size() - 1]
	var weight := 0.0
	var found := false
	for i in range(keys.size() - 1):
		var a: float = float(keys[i]["t"])
		var b: float = float(keys[i + 1]["t"])
		if local >= a and local <= b:
			prev_k = keys[i]
			next_k = keys[i + 1]
			weight = 0.0 if is_equal_approx(b, a) else (local - a) / (b - a)
			found = true
			break

	if not found:
		prev_k = keys[keys.size() - 1]
		next_k = prev_k
		weight = 0.0

	return _lerp_pose(prev_k["pose"], next_k["pose"], weight)

func _lerp_pose(a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	var out := {}
	for part in range(PS1Model.PART_COUNT):
		out[part] = (a.get(part, Vector3.ZERO)).lerp(b.get(part, Vector3.ZERO), w)
	return out

## Tints the current body's materials by multiplying their albedo. White (or a
## colour with no alpha) restores the model's own look, which is how ending a
## form puts the base body back. Rigid models bake their own textures, so only
## the skinned and stand-in bodies tint.
func set_tint(color: Color) -> void:
	if _backend != Backend.SKINNED and _backend != Backend.TEMP:
		return
	var tint := color if color.a > 0.0 else Color.WHITE
	var meshes := get_part_mesh_instances()
	var tinted := false
	for mi in meshes:
		if mi.has_meta(&"tint_materials"):
			tinted = true
			break
	if tint == Color.WHITE and not tinted:
		return
	for mi in meshes:
		for material in _tintable_materials(mi):
			var standard := material as StandardMaterial3D
			if standard == null:
				continue
			if not standard.has_meta(&"base_albedo"):
				standard.set_meta(&"base_albedo", standard.albedo_color)
			var base: Color = standard.get_meta(&"base_albedo")
			standard.albedo_color = Color(base.r * tint.r, base.g * tint.g,
					base.b * tint.b, base.a)


## Per-surface copies of [param mi]'s materials, made once so a tint can be
## applied and undone without touching the shared imported materials.
func _tintable_materials(mi: MeshInstance3D) -> Array:
	if mi.has_meta(&"tint_materials"):
		return mi.get_meta(&"tint_materials")
	var out := []
	# A stand-in body drives its colour through material_override, which wins
	# over surface overrides, so the tint copy has to go back into the override.
	if mi.material_override != null:
		var override_copy := mi.material_override.duplicate() as Material
		mi.material_override = override_copy
		out.append(override_copy)
		mi.set_meta(&"tint_materials", out)
		return out
	if mi.mesh == null:
		return out
	for surface in mi.mesh.get_surface_count():
		var source: Material = mi.get_active_material(surface)
		if source == null:
			continue
		var copy := source.duplicate() as Material
		out.append(copy)
		mi.set_surface_override_material(surface, copy)
	mi.set_meta(&"tint_materials", out)
	return out

# ------------------------------------------------------- transformations

## Swaps in a transformation's body (ClassData.form_models) and back. A form's
## entry is either a rigged PackedScene or the name of a stand-in recipe in
## temp_rig.gd (Mettaton NEO, Omega Flowey); a form with neither keeps the base
## body and reads as ClassData.form_tints. CombatKit calls this whenever
## [member form] changes; "" restores the class's own body.
func set_form(form: StringName) -> void:
	if form == _form:
		return
	_form = form
	if _class_data == null:
		return

	var forms: Variant = _class_data.get("form_models")
	var heights: Variant = _class_data.get("form_heights")
	var tints: Variant = _class_data.get("form_tints")
	var base_tint: Variant = _class_data.get("model_tint")
	var tint: Color = base_tint if base_tint is Color else Color.WHITE
	var body: PackedScene = null
	var temp_id: StringName = &""
	var height := _base_height
	if form != &"":
		if forms is Dictionary and forms.has(form):
			var entry: Variant = forms[form]
			if entry is PackedScene:
				body = entry
			elif entry is StringName or entry is String:
				# A stand-in recipe for a form with no exported body of its own.
				temp_id = StringName(entry)
		if heights is Dictionary and heights.has(form):
			height = float(heights[form])
		if tints is Dictionary and tints.has(form):
			tint = tints[form]
	if body == null and temp_id == &"":
		# No body of its own: the base body stays, and the change is its tint.
		body = _base_model
		temp_id = _base_temp_id
		height = _base_height

	if body != rigged_model or temp_id != temp_model_id:
		_batching = true
		rigged_model = body
		temp_model_id = temp_id
		if body == null and temp_id == &"":
			# Back to a class that renders its own rigid model.
			model = _class_data.get("model")
		rigged_height = height
		_batching = false
		_configure_backend()
		enabled = _backend != Backend.NONE
		if _backend != Backend.NONE:
			play(&"idle", true)
	set_tint(tint)

# --------------------------------------------------------- editor support

## Rebuilds the animation tracks from the clips saved in AnimStore and restarts
## the current clip. The animation editor calls this after every edit.
func refresh_animation_library() -> void:
	match _backend:
		Backend.SKINNED:
			if _mmd_rig == null or _mmd_root == null or _player == null:
				return
			var fresh: AnimationLibrary = _mmd_rig.build_library(_mmd_root)
			var target: AnimationLibrary = _player.get_animation_library(&"")
			if target == null:
				_player.add_animation_library(&"", fresh)
			else:
				for clip_name in fresh.get_animation_list():
					if target.has_animation(clip_name):
						target.remove_animation(clip_name)
					target.add_animation(clip_name, fresh.get_animation(clip_name))
			_player.clear_caches()
			_skinned_anim = &""
		Backend.RIGID:
			_library = PS1Anim.library()
			var clip_name := StringName(_current.get("name", &"idle"))
			_current = _library.get(String(clip_name), _library["idle"])
			_pose = _evaluate(_current, _time)
			_apply_pose()


## Poses the body at exactly [param time] seconds into [param clip] and holds it
## there. Set [member manual_pose] first: this bypasses the gameplay state
## machine, so it is the editor's scrubbing path, not something entities call.
func preview_clip_time(clip: StringName, time: float) -> void:
	if _backend == Backend.SKINNED:
		if _player == null:
			return
		var anim_name := _clip_name(clip)
		if anim_name == &"" or not _player.has_animation(String(anim_name)):
			return
		var anim: Animation = _player.get_animation(String(anim_name))
		_player.speed_scale = 1.0
		_player.play(String(anim_name))
		_player.seek(clampf(time, 0.0, anim.length), true)
		_player.pause()
		_skinned_anim = anim_name
		_skinned_clip = clip
	elif _backend == Backend.RIGID:
		var found: Dictionary = _library.get(String(clip), {})
		if found.is_empty():
			return
		_current = found
		_previous = found
		_blend = 1.0
		_time = time
		_pose = _evaluate(found, time)
		_apply_pose()


## Poses the body straight from a per-part euler pose, for the immediate
## feedback the editor needs while a slider is being dragged. Editor only.
func apply_pose_now(pose: Dictionary) -> void:
	if _backend == Backend.SKINNED:
		if _mmd_rig == null or _skeleton == null:
			return
		# A playing clip writes its own bone values every frame, which would
		# overwrite this pose - the editor would show the clip, not the edit.
		if _player != null and _player.is_playing():
			_player.stop()
		var solved: Dictionary = _mmd_rig.solve(pose)
		for bone in solved:
			_skeleton.set_bone_pose_rotation(bone, solved[bone])
	elif _backend == Backend.RIGID:
		_pose = pose
		_apply_pose()


## Key this rig's edits are saved under in AnimStore.
func get_rig_key() -> StringName:
	if _backend == Backend.SKINNED and rigged_model != null:
		return StringName(rigged_model.resource_path.get_file().get_basename())
	return AnimStore.RIGID_KEY


## Length of [param clip] in seconds, or 0 when this body has no such clip.
func get_clip_length(clip: StringName) -> float:
	if _backend == Backend.SKINNED and _player != null:
		var anim_name := _clip_name(clip)
		if anim_name != &"" and _player.has_animation(String(anim_name)):
			return _player.get_animation(String(anim_name)).length
	elif _backend == Backend.RIGID and _library.has(String(clip)):
		return float(_library[String(clip)].get("duration", 0.0))
	return 0.0


## Where [param part]'s joint is in the world right now, or null when this body
## has no such part. The animation editor draws its clickable handles here.
func get_part_position(part: String) -> Variant:
	if _backend == Backend.SKINNED and _mmd_rig != null and _skeleton != null:
		if not _mmd_rig._part_bone.has(part):
			return null
		var bone: int = _mmd_rig._part_bone[part]
		return _skeleton.global_transform * _skeleton.get_bone_global_pose(bone).origin
	if _backend == Backend.RIGID:
		var index := ["head", "torso", "arm_l", "arm_r", "leg_l", "leg_r"].find(part)
		if index >= 0 and index < _pivots.size() and _pivots[index] != null:
			return (_pivots[index] as Node3D).global_position
	return null


## Moves the hand slots onto the wrists now. The game does this every frame in
## _process(); the animation editor poses by hand and calls it itself.
func update_hand_slots_now() -> void:
	_update_hand_slots()


## Body parts this body can pose, for the animation editor's sliders.
func get_rig_parts() -> Array:
	if _backend == Backend.SKINNED:
		var out := []
		var parts: Dictionary = _mmd_info.get("parts", {})
		for part in MmdRig.PARTS:
			if str(parts.get(part, "")) != "":
				out.append(part)
		return out
	if _backend == Backend.RIGID:
		return ["head", "torso", "arm_l", "arm_r", "leg_l", "leg_r"]
	return []


## The generated pose for [param clip] at [param time] seconds, before any saved
## edit. The editor seeds a new key from it.
func placeholder_pose(clip: StringName, time: float) -> Dictionary:
	if _backend == Backend.SKINNED and _mmd_rig != null:
		return _mmd_rig.placeholder_pose(clip, time)
	return {}

## Compatibility shim for older call sites.
func set_snap(_enabled_snap: bool, _strength: float, _jitter: float) -> void:
	pass
