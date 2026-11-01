extends Node

## Results screen smoke test: all three winner states, theme overrides and the
## scoreboard rows. Catches the theme_override_* property mistakes that only
## appear once a match ends.

var failures := 0

func _check(label: String, ok: bool) -> void:
	if not ok:
		failures += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])

func _ready() -> void:
	await get_tree().process_frame
	var scene: PackedScene = load("res://scenes/ui/results_screen.tscn")

	var local := CharacterBody3D.new()
	local.name = "LocalPlayer"
	add_child(local)
	var bot := CharacterBody3D.new()
	bot.name = "SansBot"
	add_child(bot)
	GameManager.local_player = local

	var scoreboard := {
		local.get_instance_id(): {
			"entity": local, "class_name": "Chara", "kills": 3, "deaths": 1,
		},
		bot.get_instance_id(): {
			"entity": bot, "class_name": "Sans", "kills": 5, "deaths": 0,
		},
	}

	var ui = scene.instantiate()
	add_child(ui)
	await get_tree().process_frame
	var winner_text: Label = ui.get_node("CenterContainer/Panel/VBoxContainer/WinnerText")
	var list: VBoxContainer = ui.get_node("CenterContainer/Panel/VBoxContainer/ScoreboardContainer/ScoreboardList")

	# Local winner.
	ui.call("set_data", scoreboard, local.get_instance_id())
	await get_tree().process_frame
	_check("victory text", winner_text.text == "VICTORY!")
	_check("victory color", winner_text.get_theme_color("font_color") == Color(0.3, 1.0, 0.3, 1.0))
	_check("scoreboard rows", list.get_child_count() == 2)
	var first: HBoxContainer = list.get_child(0)
	_check("winner sorted first", first.get_child_count() >= 3
			and (first.get_child(1) as Label).text.begins_with("SansBot"))
	ui.queue_free()
	await get_tree().process_frame

	# Bot winner.
	ui = scene.instantiate()
	add_child(ui)
	await get_tree().process_frame
	winner_text = ui.get_node("CenterContainer/Panel/VBoxContainer/WinnerText")
	ui.call("set_data", scoreboard, bot.get_instance_id())
	await get_tree().process_frame
	_check("defeat text", winner_text.text == "DEFEAT - SansBot WON")
	_check("defeat color", winner_text.get_theme_color("font_color") == Color(1.0, 0.3, 0.3, 1.0))
	ui.queue_free()
	await get_tree().process_frame

	# Time out / draw.
	ui = scene.instantiate()
	add_child(ui)
	await get_tree().process_frame
	winner_text = ui.get_node("CenterContainer/Panel/VBoxContainer/WinnerText")
	ui.call("set_data", scoreboard, -1)
	await get_tree().process_frame
	_check("time-up text", winner_text.text == "TIME'S UP - NO WINNER")
	_check("time-up color", winner_text.get_theme_color("font_color") == Color.YELLOW)
	ui.queue_free()

	GameManager.local_player = null
	local.queue_free()
	bot.queue_free()
	await get_tree().process_frame

	if failures == 0:
		print("==== ALL CHECKS PASSED (0 failure(s)) ====")
	else:
		print("==== FAILURES (%d failure(s)) ====" % failures)
	get_tree().quit(0 if failures == 0 else 1)
