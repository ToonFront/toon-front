extends "res://tests/lib/test_case.gd"
# The physics step cap for a weak device's offline match (scripts/step_cap.gd; feature mobile step 4, main's ruling
# 2026-11-25): which match gets the cap, and that a headless run (every seeded suite) never does. Loaded by path, so
# a tree without the script still runs this suite and says so in a FAIL line.

const PATH := "res://scripts/step_cap.gd"

func run() -> void:
	var script := load(PATH) as GDScript if ResourceLoader.exists(PATH) else null
	if not check("scripts/step_cap.gd exists", script != null):
		return
	var sc: Variant = script
	var k: Dictionary = DeviceClass.Kind
	var off := NetBoot.Mode.OFFLINE
	var project_value := int(ProjectSettings.get_setting("physics/common/max_physics_steps_per_frame", 8))
	var cases := [
		["a Chromebook's offline match", k.CHROMEBOOK, off, false, sc.WEAK_OFFLINE_CAP],
		["an Android phone's offline match", k.ANDROID, off, false, sc.WEAK_OFFLINE_CAP],
		["an iPhone's offline match", k.IOS, off, false, sc.WEAK_OFFLINE_CAP],
		["a desktop's offline match (class A keeps the default)", k.DESKTOP, off, false, project_value],
		["a Chromebook's online match (the server's clock does not wait)", k.CHROMEBOOK, NetBoot.Mode.CLIENT, false, project_value],
		["a server", k.CHROMEBOOK, NetBoot.Mode.SERVER, false, project_value],
		["a headless run on a weak class (the seeded suites)", k.ANDROID, off, true, project_value],
	]
	for c in cases:
		var got: int = sc.steps_for(c[1], c[2], c[3], project_value)
		check("%s gets %d physics steps a frame" % [c[0], c[4]], got == c[4], "got %d" % got)
	check("the cap is below the default (it cuts the catch-up loop)", sc.WEAK_OFFLINE_CAP < project_value,
		"cap %d, project %d" % [sc.WEAK_OFFLINE_CAP, project_value])
	# the hook runs after the device class is known: Main._ready classifies the device, and GameManager (a child of
	# Main) is ready before it, so a hook there saw DESKTOP on every first match and never capped (agent 7, web probe)
	var main_src := FileAccess.get_file_as_string("res://scripts/main.gd")
	var gm_src := FileAccess.get_file_as_string("res://scripts/game_manager.gd")
	var at_class := main_src.find("DeviceClass.apply_detected(")
	var at_cap := main_src.find("StepCap.apply()")
	check("Main._ready applies the cap after DeviceClass.apply_detected, and GameManager does not",
		at_class >= 0 and at_cap > at_class and gm_src.find("StepCap.apply()") < 0,
		"main.gd: class at %d, cap at %d; game_manager.gd: cap at %d" % [at_class, at_cap, gm_src.find("StepCap.apply()")])
	# the real match start: a headless boot keeps the project's value even when the class says weak
	await boot(1)
	check("a headless match keeps the project's steps a frame", Engine.max_physics_steps_per_frame == project_value,
		"%d (project %d)" % [Engine.max_physics_steps_per_frame, project_value])
	var was: int = DeviceClass.current
	DeviceClass.current = k.CHROMEBOOK
	sc.apply()
	check("apply() on a weak class in a headless run still keeps the project's value", Engine.max_physics_steps_per_frame == project_value,
		"%d" % Engine.max_physics_steps_per_frame)
	DeviceClass.current = was
	await unboot()
