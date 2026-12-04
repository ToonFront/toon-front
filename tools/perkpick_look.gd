extends "res://tests/lib/test_case.gd"
# Lane perkpick: LOOK frames of the pick cards at 1366x768. A headless engine draws nothing: run it in a headless
# mutter whose monitor is 1366x768 (tools/perkpick_look.sh does it):
#   <out>/perkpick_l2_sapper.png  crew level 2, the player a Sapper: the general card and the Sapper's own card
#   <out>/perkpick_l3_lookout.png crew level 3, the player a Lookout: the longest role line (Twin Bells)
#   <out>/perkpick_l3_cook.png    crew level 3, the player a Cook (Mess Kit)

func run() -> void:
	timeout_sec = 300.0
	var out := str(arg("out", ProjectSettings.globalize_path("user://perkpick_look")))
	DirAccess.make_dir_recursive_absolute(out)
	var TL: Script = load("res://scripts/perks/team_levels.gd")
	TL.set("mode_override", "on")
	await boot(25)
	await freeze_ai()
	TL.set("mode_override", "")
	var p := player()
	var tl := main_node.get_node("TeamLevels")
	var bar: Node = main_node.get_node("HUD/PerkBar")
	Roles.assign(p, &"sapper")
	tl.earned[BaseCharacter.Team.BLUE] = 100.0
	await frames(30)
	await _shot(out.path_join("perkpick_l2_sapper.png"), bar)
	tl.pick_card(p, 0)
	await frames(10)
	Roles.assign(p, &"lookout")
	tl.earned[BaseCharacter.Team.BLUE] = 200.0
	await frames(30)
	await _shot(out.path_join("perkpick_l3_lookout.png"), bar)
	tl.pick_card(p, 1)
	await frames(10)
	check("perkpick look frames taken", true)
	await unboot()

func _shot(path: String, bar: Node) -> void:
	var texts: Array = bar.cards.map(func(b: Button) -> String: return b.text.replace("\n", " | "))
	print("CARDS %s %s  title %s  visible %s" % [path.get_file(), str(texts), bar.cards_title.text, bar.cards_box.visible])
	for b: Button in bar.cards:
		print("CARD_RECT %s size %s lines %d" % [b.text.get_slice("\n", 0), str(b.size), b.text.count("\n") + 1])
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)
	print("SHOT %s window %s" % [path, str(root.get_visible_rect().size)])
