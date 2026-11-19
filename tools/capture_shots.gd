extends Node

## Renders screenshots: one overview per map (also saved as the map-select
## preview in assets/ui/maps/), the fighter line-up, the menus and an in-match
## HUD shot. Needs a real renderer (not --headless), e.g. on Linux:
##
##   xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 \
##       --path . res://tools/capture_shots.tscn
##
## Writes to res://_shots/ and res://assets/ui/maps/.

const MapList := preload("res://scripts/map_list.gd")
const BiomeLook := preload("res://scripts/BiomeLook.gd")
const CharacterAnimatorScript := preload("res://scripts/anim/character_animator.gd")

const VIEWS := {
	&"ruins": [Vector3(30, 26, 58), Vector3(0, 2, 0)],
	&"snowdin": [Vector3(-20, 20, 46), Vector3(0, 3, -8)],
	&"waterfall": [Vector3(38, 20, 44), Vector3(-12, 2, -2)],
	&"new_home": [Vector3(26, 24, 52), Vector3(0, 2, -12)],
	&"judgement_hall": [Vector3(-66, 13, 16), Vector3(20, 4, -4)],
	&"hotland_core": [Vector3(-8, 24, 52), Vector3(-20, 2, 4)],
	&"snowdin_delivery": [Vector3(-60, 22, 44), Vector3(-30, 3, 6)],
	&"ruins_granary": [Vector3(-30, 22, 44), Vector3(0, 1, 0)],
	&"snowdin_granary": [Vector3(30, 22, 44), Vector3(0, 1, 0)],
	&"new_home_granary": [Vector3(-30, 22, -44), Vector3(0, 1, 0)],
	&"waterfall_badlands": [Vector3(34, 20, 44), Vector3(0, -1, 0)],
	&"judgement_badlands": [Vector3(-34, 20, 44), Vector3(0, 1, 0)],
}

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://_shots"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/ui/maps"))
	await _frames(3)
	for m in MapList.all():
		await _shoot_map(m)
	await _shoot_lineup()
	await _shoot_menus()
	await _shoot_match()
	print("[CAPTURE] done")
	get_tree().quit()

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _save(path: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("[CAPTURE] ", path)
	return img

func _shoot_map(m: Dictionary) -> void:
	var arena: Node3D = load(m["scene"]).instantiate()
	add_child(arena)
	# Previews show the same biome lighting the match will.
	BiomeLook.apply(arena, m["id"])
	var cam := Camera3D.new()
	cam.fov = 70
	arena.add_child(cam)
	var v: Array = VIEWS.get(m["id"], [Vector3(0, 30, 60), Vector3.ZERO])
	cam.global_position = v[0]
	cam.look_at(v[1])
	cam.current = true
	await _frames(40)
	var img := await _save("res://_shots/map_%s.png" % m["id"])
	var thumb := img.duplicate() as Image
	thumb.resize(640, 360, Image.INTERPOLATE_BILINEAR)
	thumb.save_png("res://assets/ui/maps/%s.png" % m["id"])
	arena.queue_free()
	GameManager.spawn_points.clear()
	await _frames(3)

func _shoot_lineup() -> void:
	var root := Node3D.new()
	add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.55, 0.6)
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, 25, 0)
	sun.light_energy = 1.2
	root.add_child(sun)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 10)
	floor_mi.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.1, 0.1, 0.12)
	floor_mi.material_override = fm
	root.add_child(floor_mi)
	var n := GameManager.available_classes.size()
	var spacing := 1.75
	for i in n:
		var a = CharacterAnimatorScript.new()
		root.add_child(a)
		a.position = Vector3((i - (n - 1) * 0.5) * spacing, 0, 0)
		a.rotation.y = PI   # models face -Z; turn them toward the camera
		a.configure(GameManager.available_classes[i])
		var label := Label3D.new()
		label.text = String(GameManager.available_classes[i].class_display_name).to_upper()
		label.font = preload("res://scripts/ui/ut_style.gd").font()
		label.font_size = 40
		label.pixel_size = 0.004
		label.modulate = GameManager.available_classes[i].soul_color
		label.position = a.position + Vector3(0, -0.25, 0.9)
		root.add_child(label)
	var cam := Camera3D.new()
	cam.fov = 40
	root.add_child(cam)
	cam.global_position = Vector3(0, 1.6, 15.5)
	cam.look_at(Vector3(0, 1.1, 0))
	cam.current = true
	await _frames(30)
	await _save("res://_shots/fighters.png")
	root.queue_free()
	await _frames(3)

func _shoot_menus() -> void:
	UIManager.show_main_menu()
	await _frames(150)
	await _save("res://_shots/menu_title.png")
	UIManager.show_match_setup()
	await _frames(20)
	await _save("res://_shots/menu_match_setup.png")
	UIManager.show_class_select()
	await _frames(40)
	await _save("res://_shots/menu_fighter_select.png")
	UIManager._clear_current_menu()
	await _frames(3)

func _shoot_match() -> void:
	Settings.map_id = &"snowdin"
	Settings.bot_count = 5
	GameManager.start_match(GameManager.get_class_data("Undyne"))
	await _frames(240)
	var p = GameManager.local_player
	if p != null:
		p.yaw = deg_to_rad(90)
		p.pitch = -0.1
		p.camera_pivot.rotation = Vector3(p.pitch, p.yaw, 0)
		p.use_primary()
	await _frames(12)
	await _save("res://_shots/in_match.png")
