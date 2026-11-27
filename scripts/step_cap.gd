class_name StepCap
extends RefCounted
# How many physics steps one frame may catch up (feature mobile, 2026-11-25; GAME_DESIGN 14.1, the weak-laptop gate).
# A device too slow for 60 physics steps a second runs a catch-up loop: at 4x CPU slowdown a step costs ~31 ms (the
# bot brains ~22 of it), so Godot's default of 8 steps a frame makes a frame cost ~6 steps and the game stutters at
# ~5 fps. Capping the steps a frame keeps the frames short; the match then runs slower than real time on that device
# (the sim speed: steps a second of 60), which an offline match can afford and an online one cannot (the server's
# clock does not wait).
# Applied by Main._ready right after DeviceClass.apply_detected, every match. Not in GameManager._ready: GameManager is
# a child of Main, so its _ready runs first and still sees the default DESKTOP class (the cap never applied there;
# agent 7, 2026-11-26). The cap only for an OFFLINE match on a weak class (not class A desktop) on a real display;
# every other match gets the project's own value back (an online match after an offline one, a headless run: the
# seeded suites never see it). ?step_cap=N on the page sets the cap (a measurement switch).

## The cap for a weak device's offline match (main's ruling: start at 3; picked by measurement, PROGRESS.md agent 7: at 4x
## a step costs ~31 ms, so 2 steps a frame gave work p95 141 ms against 391 uncapped; 1 step 118-126, at ~10 sim steps a second)
const WEAK_OFFLINE_CAP := 2

## The steps a frame for a match. Pure: the unit test feeds it every case.
static func steps_for(kind: DeviceClass.Kind, mode: NetBoot.Mode, headless: bool, project_value: int, cap: int = WEAK_OFFLINE_CAP) -> int:
	if headless or mode != NetBoot.Mode.OFFLINE or kind == DeviceClass.Kind.DESKTOP:
		return project_value
	return mini(cap, project_value)

## Sets Engine.max_physics_steps_per_frame for the match that starts now (one line in Main._ready, after the device class)
static func apply() -> void:
	NetBoot.parse()
	var project_value := int(ProjectSettings.get_setting("physics/common/max_physics_steps_per_frame", 8))
	var cap := int(NetBoot.options.get("step_cap", WEAK_OFFLINE_CAP))
	Engine.max_physics_steps_per_frame = steps_for(DeviceClass.current, NetBoot.mode, DisplayServer.get_name() == "headless", project_value, cap)
	if Engine.max_physics_steps_per_frame != project_value:
		print_rich("[step cap] %d physics steps a frame (offline, %s)" % [Engine.max_physics_steps_per_frame, DeviceClass.NAMES[DeviceClass.current]])
