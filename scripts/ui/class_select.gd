extends Control

## Fighter select. The roster is built from GameManager (grouped by universe),
## so a new Undertale / Deltarune / AU fighter shows up by just adding its
## ClassData .tres under res://resources/classes/.
##
## Left: the roster. Right: the highlighted fighter, turning on a little stage,
## with stat bars and the three abilities.

const UTStyle := preload("res://scripts/ui/ut_style.gd")
const MapList := preload("res://scripts/map_list.gd")
const CharacterAnimatorScript := preload("res://scripts/anim/character_animator.gd")

## Kept for older callers that sized cards from here.
const CARD_SIZE := Vector2(210, 64)

## Standing height (metres) each fighter is shown at on the stage, taken from
## the roster height chart: Flowey is ankle high, Frisk and Chara are children,
## Sans is a little taller, and the boss monsters tower over them - Asriel
## stands with Toriel. The same values are the fighters' rigged_height, so a
## match builds the body at the size the select screen shows.
## The stage keeps one fixed camera and every body is scaled to its chart
## height, so the lineup reads with the reference's proportions instead of
## each fighter being stretched to fill the frame.
const SELECT_HEIGHTS := {
	"flowey": 0.65,
	"frisk": 1.65,
	"chara": 1.65,
	"asriel": 2.90,
	"sans": 1.95,
	"mettaton": 2.70,
	"undyne": 2.75,
	"papyrus": 2.85,
	"toriel": 2.90,
	"asgore": 3.25,
}
## Height for a fighter missing from [constant SELECT_HEIGHTS].
const SELECT_HEIGHT_FALLBACK := 1.8

var title: Label = null
var roster_box: VBoxContainer = null
var back_button: Button = null

var _first_button: Button = null
var _current: ClassData = null
var _detail_name: Label = null
var _detail_tag: Label = null
var _detail_desc: Label = null
var _stat_bars: Dictionary = {}
var _ability_labels: Array[Label] = []
var _stage: SubViewport = null
var _stage_pivot: Node3D = null
var _stage_animator = null
var _detail_panel: PanelContainer = null
var _cards: Dictionary = {}        # ClassData -> Button
var _anim_timer: float = 0.0
## Stage showcase: the fighter's menu_intro plays once, then its menu loop.
## Fighters without them (Sans) keep the turntable and random moves.
var _stage_showcase: bool = false
var _stage_time: float = 0.0
## Three-quarter view the showcase turns gently around.
const STAGE_FACING := PI + 0.35

## Set before instantiate when the roster is opened mid-match: the pick changes
## this life's fighter instead of starting a new match.
var mid_match: bool = false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	if mid_match:
		process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	_build_roster()
	if mid_match and title != null:
		title.text = "* CHANGE YOUR FIGHTER"
	InputManager.set_mouse_capture(false)
	if _first_button != null:
		_first_button.grab_focus()

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UTStyle.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 40
	root.offset_right = -40
	root.offset_top = 24
	root.offset_bottom = -24
	root.add_theme_constant_override("separation", 12)
	add_child(root)

	var head := HBoxContainer.new()
	root.add_child(head)
	title = UTStyle.label("* CHOOSE YOUR FIGHTER", UTStyle.TEXT_HEADING, UTStyle.WHITE)
	title.name = "Title"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var m: Dictionary = MapList.get_map(Settings.map_id)
	var info := UTStyle.label("%s  -  %d BOTS (%s)  -  %d KILLS" % [m["name"], Settings.bot_count,
			Settings.difficulty_name(), Settings.kill_limit], 16, m["color"])
	head.add_child(info)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 20)
	root.add_child(body)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.custom_minimum_size = Vector2(470, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	roster_box = VBoxContainer.new()
	roster_box.name = "Roster"
	roster_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	roster_box.add_theme_constant_override("separation", 10)
	scroll.add_child(roster_box)

	# --- detail panel
	_detail_panel = UTStyle.panel(UTStyle.WHITE, 4, 14)
	_detail_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(_detail_panel)
	var detail := HBoxContainer.new()
	detail.add_theme_constant_override("separation", 16)
	_detail_panel.add_child(detail)

	var stage_box := SubViewportContainer.new()
	stage_box.stretch = true
	stage_box.custom_minimum_size = Vector2(280, 0)
	stage_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail.add_child(stage_box)
	_stage = SubViewport.new()
	_stage.own_world_3d = true
	_stage.transparent_bg = false
	_stage.msaa_3d = Viewport.MSAA_2X
	stage_box.add_child(_stage)
	_build_stage()

	var info_col := VBoxContainer.new()
	info_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_col.add_theme_constant_override("separation", 8)
	detail.add_child(info_col)
	_detail_name = UTStyle.label("", UTStyle.TEXT_VICTORY, UTStyle.WHITE)
	info_col.add_child(_detail_name)
	_detail_tag = UTStyle.label("", UTStyle.TEXT_HINT, UTStyle.ORANGE)
	info_col.add_child(_detail_tag)
	_detail_desc = UTStyle.label("", UTStyle.TEXT_BODY, UTStyle.WHITE)
	_detail_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_col.add_child(_detail_desc)

	for stat in ["HP", "SPEED", "DAMAGE", "RANGE"]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var l := UTStyle.label(stat, UTStyle.TEXT_HINT, UTStyle.WHITE)
		l.custom_minimum_size = Vector2(80, 0)
		row.add_child(l)
		var bar := ProgressBar.new()
		bar.custom_minimum_size = Vector2(0, 16)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.max_value = 1.0
		UTStyle.style_bar(bar, UTStyle.HP_YELLOW, UTStyle.HP_LOSS)
		row.add_child(bar)
		info_col.add_child(row)
		_stat_bars[stat] = bar

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 6)
	info_col.add_child(gap)
	for i in 3:
		var al := UTStyle.label("", UTStyle.TEXT_SMALL, UTStyle.WHITE)
		al.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		info_col.add_child(al)
		_ability_labels.append(al)

	var bottom := HBoxContainer.new()
	root.add_child(bottom)
	back_button = Button.new()
	back_button.name = "BackButton"
	UTStyle.soul_button(back_button, "BACK", UTStyle.TEXT_MENU)
	back_button.pressed.connect(_on_back_pressed)
	bottom.add_child(back_button)
	var hint := UTStyle.label("[ENTER] / click to fight", UTStyle.TEXT_HINT, UTStyle.DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(hint)

func _build_stage() -> void:
	var world := Node3D.new()
	_stage.add_child(world)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.6, 0.65)
	e.ambient_light_energy = 0.9
	env.environment = e
	world.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35, 30, 0)
	key.light_energy = 1.2
	world.add_child(key)
	var floor_mi := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = 1.8
	disc.bottom_radius = 1.8
	disc.height = 0.05
	disc.radial_segments = 24
	floor_mi.mesh = disc
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.12, 0.12, 0.14)
	floor_mi.material_override = fm
	floor_mi.position.y = -0.03
	world.add_child(floor_mi)
	_stage_pivot = Node3D.new()
	world.add_child(_stage_pivot)
	# One fixed framing tall enough for Asgore at his chart height, so switching
	# fighters shows their real relative height instead of rescaling each one.
	var cam := Camera3D.new()
	cam.fov = 35
	cam.position = Vector3(0, 1.65, 7.4)
	cam.rotation_degrees = Vector3(-2, 0, 0)
	world.add_child(cam)
	cam.current = true

func _show_on_stage(cd: ClassData) -> void:
	if _stage_animator != null and is_instance_valid(_stage_animator):
		_stage_animator.queue_free()
	var anim = CharacterAnimatorScript.new()
	_stage_pivot.add_child(anim)
	anim.configure(cd)
	_stage_animator = anim
	# Scale the body to its chart height. The pivot is reset first: the animator
	# inherits the previous fighter's scale until then.
	_stage_pivot.scale = Vector3.ONE
	var s := clampf(_chart_height(cd) / _stage_body_height(anim), 0.2, 6.0)
	_stage_pivot.scale = Vector3.ONE * s
	_stage_pivot.rotation.y = STAGE_FACING
	_arm_stage_fighter(anim, cd)
	_stage_time = 0.0
	_stage_showcase = anim.has_method(&"has_clip") and anim.has_clip(&"menu")
	if _stage_showcase:
		# Standing still plays the showcase loop; the entrance plays over it once.
		anim.idle_override = &"menu"
		anim.play(&"idle", true)
		if anim.has_clip(&"menu_intro"):
			anim.play_once(&"menu_intro", true)
	else:
		_stage_pivot.rotation.y = PI   # start facing the camera

## Puts the fighter's weapon in their hand on the stage, as in a match.
func _arm_stage_fighter(anim, cd: ClassData) -> void:
	if not anim.has_method(&"hand_slot"):
		return
	var model: PackedScene = cd.melee_model
	var style: StringName = &"" if model != null else cd.melee_style
	if model == null and style == &"":
		return
	var item := HeldItem.new()
	item.name = "Held_R"
	anim.hand_slot("R").add_child(item)
	item.anchor = _stage_pivot
	item.side = "R"
	item.equip(model, style, cd.melee_model_length)

## Height the animator actually builds the body at, in metres. Measured from
## the posed meshes: rigged_height fits the bone span, which leaves a skull,
## hair or bind-pose mesh sticking out above the top bone.
func _stage_body_height(anim) -> float:
	var h: float = anim.get_visible_height() if anim.has_method(&"get_visible_height") else 0.0
	if h > 0.05:
		return h
	var aabb: AABB = anim.get_world_aabb() if anim.has_method(&"get_world_aabb") else AABB()
	return aabb.size.y if aabb.size.y > 0.05 else SELECT_HEIGHT_FALLBACK

## The fighter's height on the reference chart, in metres.
func _chart_height(cd: ClassData) -> float:
	var key := String(cd.class_display_name).to_lower()
	# Kept in step with rigged_height on every resources/classes/*.tres.
	if SELECT_HEIGHTS.has(key):
		return float(SELECT_HEIGHTS[key])
	key = cd.resource_path.get_file().get_basename().to_lower()
	if SELECT_HEIGHTS.has(key):
		return float(SELECT_HEIGHTS[key])
	return cd.rigged_height if cd.rigged_height > 0.0 else SELECT_HEIGHT_FALLBACK

func _process(delta: float) -> void:
	_stage_time += delta
	if _stage_showcase:
		# A slow sway around the three-quarter view, so the pose reads.
		if _stage_pivot != null:
			_stage_pivot.rotation.y = STAGE_FACING + sin(_stage_time * 0.45) * 0.3
		return
	if _stage_pivot != null:
		_stage_pivot.rotation.y += delta * 0.6
	_anim_timer -= delta
	if _anim_timer <= 0.0 and _stage_animator != null and is_instance_valid(_stage_animator):
		_anim_timer = 2.4
		var clips := [&"attack_ranged", &"cast", &"attack_melee", &"attack_heavy"]
		_stage_animator.play_once(clips.pick_random())

func _build_roster() -> void:
	for child in roster_box.get_children():
		child.queue_free()

	for group in GameManager.get_universes():
		roster_box.add_child(UTStyle.label("= %s =" % String(group).to_upper(), UTStyle.TEXT_ITEM, UTStyle.HP_YELLOW))
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 8)
		grid.add_theme_constant_override("v_separation", 4)
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		roster_box.add_child(grid)
		for class_data in GameManager.get_classes_in_universe(group):
			grid.add_child(_make_card(class_data))

func _make_card(class_data: ClassData) -> Control:
	var b := Button.new()
	b.custom_minimum_size = Vector2(220, 40)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var accent: Color = class_data.soul_color
	if accent.get_luminance() < 0.3:
		accent = UTStyle.HP_YELLOW
	UTStyle.soul_button(b, class_data.get_full_name().to_upper(), UTStyle.TEXT_MENU, accent)
	b.focus_entered.connect(_show_detail.bind(class_data))
	b.pressed.connect(_on_class_selected.bind(class_data))
	_cards[class_data] = b
	if _first_button == null:
		_first_button = b
	return b

func _show_detail(cd: ClassData) -> void:
	if cd == _current:
		return
	_current = cd
	var accent: Color = cd.soul_color if cd.soul_color.get_luminance() > 0.3 else UTStyle.HP_YELLOW
	_detail_name.text = cd.get_full_name().to_upper()
	_detail_name.add_theme_color_override("font_color", accent)
	_detail_tag.text = _role(cd)
	_detail_desc.text = "* " + cd.class_description
	_detail_panel.add_theme_stylebox_override("panel", UTStyle.box(accent, UTStyle.BLACK, 4, 14))
	_stat_bars["HP"].value = clampf(cd.max_hp / 210.0, 0.05, 1.0)
	_stat_bars["SPEED"].value = clampf((cd.move_speed - 5.0) / 5.5, 0.05, 1.0)
	_stat_bars["DAMAGE"].value = clampf(_dps(cd) / 110.0, 0.05, 1.0)
	_stat_bars["RANGE"].value = clampf(cd.primary_range / 45.0, 0.05, 1.0)
	_ability_labels[0].text = "M1   %s  -  %s" % [String(cd.primary_attack_name).to_upper(), _primary_blurb(cd)]
	_ability_labels[1].text = "M2   %s  -  %s" % [String(cd.secondary_name).to_upper(),
			_effect_blurb(cd.secondary_effect_type, cd.secondary_effect_value, cd.secondary_cooldown)]
	_ability_labels[2].text = "Q    %s  -  %s" % [String(cd.special_name).to_upper(),
			_effect_blurb(cd.special_effect_type, cd.special_effect_value, cd.special_cooldown)]
	_show_on_stage(cd)

func _dps(cd: ClassData) -> float:
	return cd.primary_damage * maxi(cd.primary_pellets, 1) / maxf(cd.primary_cooldown, 0.05)

func _role(cd: ClassData) -> String:
	var parts: Array[String] = []
	if cd.max_hp >= 170:
		parts.append("TANK")
	elif cd.max_hp <= 80:
		parts.append("GLASS CANNON")
	parts.append("RANGED" if cd.primary_is_projectile else "MELEE")
	if cd.secondary_effect_type == &"heal_pulse" or cd.special_effect_type == &"heal_pulse":
		parts.append("SELF-HEAL")
	if cd.secondary_effect_type in [&"dash", &"dash_slash", &"teleport"]:
		parts.append("MOBILE")
	return "  /  ".join(parts)

func _primary_blurb(cd: ClassData) -> String:
	if cd.primary_effect_type == &"weapon_wheel":
		return "weapon wheel (hold M1), %.2fs" % cd.primary_cooldown
	var pellets := maxi(cd.primary_pellets, 1)
	var dmg := ("%d x%d" % [int(cd.primary_damage), pellets]) if pellets > 1 else str(int(cd.primary_damage))
	if cd.primary_is_projectile:
		return "%s dmg, %.2fs, %dm" % [dmg, cd.primary_cooldown, int(cd.primary_range)]
	return "%s dmg melee, %.2fs" % [dmg, cd.primary_cooldown]

func _effect_blurb(effect: StringName, value: float, cooldown: float) -> String:
	var what := ""
	match effect:
		&"dash": what = "quick dash"
		&"dash_slash": what = "dash that cuts for %d" % int(value)
		&"teleport": what = "teleport"
		&"heal_pulse": what = "heal %d HP" % int(value)
		&"bone_zone": what = "damage zone, %d/s" % int(value)
		&"damage_boost": what = "x%.1f damage" % value
		&"speed_boost": what = "x%.1f speed" % value
		&"charged_beam": what = "beam, %d/s" % int(value)
		&"high_damage_shot": what = "heavy shot, %d" % int(value)
		&"protective_shield": what = "%d HP shield" % int(value)
		&"projectile_burst": what = "burst of shots, %d each" % int(value)
		_: what = String(effect)
	return "%s  (%ds)" % [what, int(cooldown)]

func _on_class_selected(class_data: ClassData) -> void:
	if class_data == null:
		return
	if mid_match:
		GameManager.choose_class_for_this_match(class_data)
		_close_picker()
		return
	InputManager.set_mouse_capture(true)
	GameManager.start_match(class_data)
	queue_free()

## Leaves the mid-match picker and hands control back to the running match.
func _close_picker() -> void:
	if get_tree() != null:
		get_tree().paused = false
	if GameManager.is_match_running():
		InputManager.set_mouse_capture(true)
	queue_free()

func _on_back_pressed() -> void:
	if mid_match:
		_close_picker()
		return
	UIManager.show_match_setup()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		_on_back_pressed()
		accept_event()
