extends "res://tests/lib/test_case.gd"
# Lane kitfeel's LOOK frames: each ability of the 4 roles, used by the player in a match, 4 frames each: aim (before the
# press), act (0.2 s after it), effect (1 s), end (3.2 s). Runs on the base build and on the head alike (nothing of the
# lane is named). A headless engine draws nothing: run it in a headless mutter (tools/snapshot_kits.gd has the line),
# with --fixed-fps 60. Args: out=<dir> tag=<before_1920>. Output: <out>/<tag>_<role>_<slot>_<n>.png.

const KitLedge := preload("res://tests/lib/kit_ledge.gd")
const STRIP := Vector3(-25.0, 0.05, -26.0)
const EAST := Vector3(1.0, 0.0, 0.0)
const ROLES4: Array[StringName] = [&"boarder", &"cook", &"sapper", &"lookout"]
const ACTIONS: Array[StringName] = [&"role_tool", &"ability_bandage", &"ability_blazing"]
const AT: Array[int] = [12, 60, 192] # ticks after the press

var _out := ""
var _tag := ""

func run() -> void:
	timeout_sec = 700.0
	_out = arg("out", "user://kitfeel_sheet")
	_tag = arg("tag", "shot")
	DirAccess.make_dir_recursive_absolute(_out)
	await boot(5)
	await freeze_ai()
	var p := player()
	p.force_mouse_focus = true
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var mate: BaseCharacter = team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)[0]
	for role in ROLES4:
		for slot in 3:
			await stage(p, role, slot, foe, mate)
	check("kitfeel sheet frames taken", true)
	await unboot()

func stage(p: Player, role: StringName, slot: int, foe: BaseCharacter, mate: BaseCharacter) -> void:
	var st := Roles.assign(p, role)
	p.set_physics_process(true)
	p.health_component.reset()
	p.bandage_ticks_remaining = 0
	foe.health_component.reset()
	place(p, STRIP, rad_to_deg(yaw_towards(STRIP, STRIP + EAST)))
	place(foe, STRIP + EAST * (4.5 if slot == 1 else 9.0), -90.0)
	place(mate, STRIP + EAST * 3.5 + Vector3(0.0, 0.0, 2.2), 90.0)
	mate.health_component.current_hp = 50.0 if role == &"cook" else mate.health_component.max_hp
	if role == &"cook":
		p.health_component.current_hp = 60.0
	await frames(20)
	var aim := STRIP + EAST * 9.0 + Vector3(0.0, 1.0, 0.0)
	if role == &"sapper" and slot == 1 or role == &"lookout" and slot == 1:
		aim = STRIP + EAST * 4.0
	if slot == 2:
		aim = STRIP + EAST * 9.0
	st.tool_cooldown = 0.0 if slot == 0 else 9.0
	st.gadget_cooldown = 0.0 if slot == 1 else 9.0
	st.moment_charge = st.role.moment.charge * 0.4
	var waited := 0.0
	while bark_up() and waited < 20.0:
		await sim_seconds(0.25)
		waited += 0.25
	if role == &"boarder" and slot == 0:
		for c: Array in KitLedge.candidates(p, flags()):
			place(p, c[0])
			p.rotation.y = yaw_towards(c[0], Vector3(c[1].x, c[0].y, c[1].z))
			await frames(8)
			await aim_at(p, c[1])
			for i in 6:
				KitLedge.steer(p, c[1])
				await frames(1)
			if KitLedge.camera_takes(p):
				break
	else:
		await aim_at(p, aim)
	if slot == 0:
		st.tool_cooldown = 0.0
	elif slot == 1:
		st.gadget_cooldown = 0.0
	else: # it fills now: its ring stands 1.5 s (K8)
		st.moment_charge = st.role.moment.charge
	await frames(30)
	await shot("%s_%d_0" % [role, slot])
	var before := [st.tool_uses, st.gadget_uses, st.moment_uses][slot] as int
	Input.action_press(ACTIONS[slot])
	await frames(2)
	Input.action_release(ACTIONS[slot])
	var done := 2
	for i in AT.size():
		await frames(AT[i] - done)
		done = AT[i]
		await shot("%s_%d_%d" % [role, slot, i + 1])
	print("USED %s %s %d: %s" % [_tag, role, slot, ([st.tool_uses, st.gadget_uses, st.moment_uses][slot] as int) == before + 1])
	await sim_seconds(7.0)

func bark_up() -> bool:
	for card in root.find_children("*", "RadioCard", true, false):
		if (card as CanvasItem).is_visible_in_tree():
			return true
	return false

func shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png(_out.path_join("%s_%s.png" % [_tag, file]))
