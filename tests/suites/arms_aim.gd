extends "res://tests/lib/test_case.gd"
# Feature arms: what aiming a D20 weapon looks and feels like (GAME_DESIGN 5): the long rifle's 2.5x zoom and 0.35 s to aim
# (other guns keep the rig's own 65 deg and 0.16 s), the Lookout's steady aim when crouched (feature moves owns `crouching`;
# here a stub unit sets it), and the keg mortar's arc shown while aiming. It reaches the arms scripts by path, never by
# class name, so it also runs on a build without them (each check then FAILs).

const ARMS := "res://scripts/arms/arms.gd"
const KEG := "res://scripts/arms/arms_keg.gd"
const RULES := "res://scripts/arms/arms_rules.gd"
const SMG_STATS := "res://data/weapons/peashooter_smg.tres"
const ZOOM := 2.5
const AIM_S := 0.35
const STEADY := 0.5 ## RoleCombat.LOOKOUT_CROUCH_STEADY, the spec's number
const CUE := "res://scripts/arms/arms_range_cue.gd"
## The out-of-range cue's reach (GAME_DESIGN 5): a main weapon to its role's home maximum, the pistol to its falloff start
const REACH := {&"blunderbuss": 10.0, &"peashooter_smg": 20.0, &"keg_mortar": 30.0, &"long_rifle": 50.0, &"pug_pistol": 12.0}

const LABELS := [
	"the SMG keeps the rig's aimed view: 65 deg, reached in 0.16 s (within one frame)",
	"long rifle aimed: the view zooms 2.5x (tan of the half fov, within 2 %)",
	"long rifle: hip to aimed takes 0.35 s (within one frame)",
	"Lookout steady: crouched, the widest of 300 hip rounds from the rifle lies within half its cone (45-50 %); standing, 95-100 %",
	"steady only for its weapon and its pose: standing 1.0, the SMG crouched 1.0",
	"the keg mortar's arc is shown while it is out: the preview bursts where a keg fired now would (within 0.1 m)",
	"the arc hides when another weapon is out",
	"out-of-range cue: a main weapon reaches its role's home maximum (Boarder 10, Cook 20, Sapper 30, Lookout 50 m), the pistol its falloff start (12 m)",
	"out-of-range cue: an enemy under the crosshair shows the hollow ring only past the held weapon's reach (SMG 15/30 m, pistol 10/30 m, rifle 40/60 m)",
]

func run() -> void:
	var A: GDScript = load(ARMS) if ResourceLoader.exists(ARMS) else null
	var K: GDScript = load(KEG) if ResourceLoader.exists(KEG) else null
	var R: GDScript = load(RULES) if ResourceLoader.exists(RULES) else null
	if A == null or K == null or R == null:
		for label: String in LABELS:
			check(label, false, "no arms scripts on this build (%s)" % ARMS)
		return
	await boot(7)
	await freeze_ai()
	var p := player()
	p.set_physics_process(true) # the player reads the aim button in its own physics step
	p.force_mouse_focus = true
	p.camera_pivot.rotation.x = 0.0
	var gun: WeaponBase = p.weapons[0]

	# 1. the stock SMG: the rig's own aimed view and blend
	var smg := await aim_frames(p)
	check(LABELS[0], absf(p.camera.fov - p.camera_pivot.ads_fov) < 0.5 and absi(smg - roundi(0.16 * 60.0)) <= 1, "%.2f deg in %d frames" % [p.camera.fov, smg])
	await unaim(p)

	# 2-3. the long rifle
	var ok: bool = A.equip(gun, &"long_rifle")
	var rifle := await aim_frames(p)
	var mag := tan(deg_to_rad(p.camera_pivot.base_fov) * 0.5) / tan(deg_to_rad(p.camera.fov) * 0.5)
	check(LABELS[1], ok and absf(mag / ZOOM - 1.0) <= 0.02, "%.2fx (fov %.2f deg)" % [mag, p.camera.fov])
	check(LABELS[2], ok and absi(rifle - roundi(AIM_S * 60.0)) <= 1, "%d frames" % rifle)
	await unaim(p)

	# 4-5. steady when crouched: a stub unit holds the trigger; rounds strike a wall 20 m off, high above the map
	var stub_src := GDScript.new()
	stub_src.source_code = "extends Node3D\nvar crouching := false\n"
	stub_src.reload()
	var stub: Node3D = stub_src.new()
	root.add_child(stub)
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1, 60, 60)
	shape.shape = box
	wall.add_child(shape)
	root.add_child(wall)
	var high := Vector3(0, 300, 0)
	stub.global_position = high
	wall.global_position = high + Vector3(20, 0, 0)
	await frames(2)
	stub.set("crouching", false)
	var standing := widest(gun, stub, high)
	stub.set("crouching", true)
	var crouched := widest(gun, stub, high)
	var cone := gun.stats.base_spread_deg
	check(LABELS[3], crouched <= STEADY * cone + 0.001 and crouched >= 0.9 * STEADY * cone and standing >= 0.95 * cone and standing <= cone + 0.001,
		"cone %.2f deg: standing %.3f deg, crouched %.3f deg" % [cone, standing, crouched])
	var smg_stats := load(SMG_STATS) as WeaponStats
	var rifle_stats := gun.stats
	gun.stats = smg_stats
	var smg_crouched: float = R.steady(gun, stub)
	gun.stats = rifle_stats
	stub.set("crouching", false)
	var standing_steady: float = R.steady(gun, stub)
	check(LABELS[4], is_equal_approx(standing_steady, 1.0) and is_equal_approx(smg_crouched, 1.0), "standing %.2f, SMG crouched %.2f" % [standing_steady, smg_crouched])
	stub.queue_free()
	wall.queue_free()

	# 6-7. the keg mortar's arc
	A.equip(gun, &"keg_mortar")
	p.camera_pivot.rotation.x = deg_to_rad(8.0)
	await frames(30) # the view and the held weapon settle on the new aim (the preview draws a frame's aim)
	var preview := gun.get_node_or_null("ArcPreview")
	var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	var planned: Array = K.plan(gun, ray[1])
	var off: float = preview.end_point.distance_to(planned[0]) if preview else INF
	check(LABELS[5], preview != null and preview.visible and off <= 0.1, "visible %s, %.3f m off" % [preview != null and preview.visible, off])
	p.switch_weapon(1)
	await frames(3)
	check(LABELS[6], preview != null and is_instance_valid(preview) and not preview.visible)
	p.switch_weapon(0)

	# 8-9. the out-of-range cue
	var C: GDScript = load(CUE) if ResourceLoader.exists(CUE) else null
	var reaches := {}
	var reach_ok := C != null
	for id: StringName in REACH:
		A.equip(gun, id)
		reaches[id] = C.reach(gun) if C else -1.0
		reach_ok = reach_ok and is_equal_approx(reaches[id], REACH[id])
	check(LABELS[7], reach_ok, str(reaches))
	p.camera_pivot.rotation.x = deg_to_rad(10.0) # into the open sky: nothing of the map in the way
	var foe := lone_character(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE, Vector3(0, -50, 0))
	var seen: Array = []
	for c: Array in [[&"peashooter_smg", 0, 15.0], [&"peashooter_smg", 0, 30.0], [&"", 1, 10.0], [&"", 1, 30.0], [&"long_rifle", 0, 40.0], [&"long_rifle", 0, 60.0]]:
		if c[0] != &"":
			A.equip(gun, c[0])
		p.switch_weapon(c[1])
		await frames(10)
		var aim := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
		foe.global_position = aim[0] + aim[1] * c[2] - Vector3(0.0, foe.aim_height, 0.0)
		await frames(3)
		var cue := main_node.find_child("RangeCue", true, false) as CanvasItem
		seen.append(cue != null and cue.visible)
	check(LABELS[8], seen == [false, true, false, true, false, true], "ring shown %s" % str(seen))
	foe.queue_free()
	p.switch_weapon(0)
	await unboot()

## Presses aim and counts the frames until the view is fully aimed (from the first frame it moves)
func aim_frames(p: Player) -> int:
	Input.action_press("aim")
	var moving := 0
	for f in 120:
		await frames(1)
		if p.camera_pivot.aim_blend > 0.0:
			moving += 1
		if p.camera_pivot.aim_blend >= 1.0:
			break
	return moving

func unaim(p: Player) -> void:
	Input.action_release("aim")
	await sim_seconds(0.8)

## The widest angle (deg) off the aim of 300 rounds at the base cone, fired by `by` from `at` along +X
func widest(gun: WeaponBase, by: Node, at: Vector3) -> float:
	gun.reset_state()
	var dir := Vector3.RIGHT
	gun.fire(at, dir, false, by) # the first round after a pause is exact; the rest carry the cone
	var most := 0.0
	for i in 300:
		gun.fire_cooldown = 0.0
		gun.current_ammo = gun.stats.magazine_size
		gun.continuous_shots = 0.0
		var r: Dictionary = gun.fire(at, dir, false, by)
		if r.has("position"):
			most = maxf(most, rad_to_deg(dir.angle_to((r.position as Vector3) - at)))
	return most
