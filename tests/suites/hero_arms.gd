extends "res://tests/lib/test_case.gd"
# Feature heroarms (2026-11-23): every gun is its faction's hero prop. Each team skin wears its own model of each of the
# five D20 weapons, assets/weapons/hero/<faction>_<gun>.glb (our Gemini concept + TRELLIS mesh, fitted in Blender to
# the kit gun's length and grips). The goals as numbers:
#   wear   on each skin, a unit holds its role's main and its pistol in that skin's hero model, through both ways a
#          weapon is given (RoleBody at spawn, Arms.equip); a skin with no override keeps today's models
#   hold   the hold contract of arms_models / unit_character on each skin with each hero gun: reach 0.97 at most in
#          the hold stance, and standing, right palm within 1 cm and left within 2 cm of the grips
#   rules  the model is art: a hitscan round and a keg land where they land with the kit model (fairness), while the
#          tracer and the muzzle flash start at the hero model's own MuzzlePoint
# It reaches the lane scripts by path, so it also runs on a build without them (each check then FAILs).

const HERO := "res://scripts/arms/hero_arms.gd"
const ARMS := "res://scripts/arms/arms.gd"
const ROLE_COMBAT := "res://scripts/roles/role_combat.gd"
const ROLE_BODY := "res://scripts/roles/role_body.gd"
const KEG := "res://scripts/arms/arms_keg.gd"
const ROBOT := "res://data/skins/robot.tres"
const HERO_PATH := "res://assets/weapons/hero/%s_%s.glb" ## faction (the skin model's file name), gun
## RoleCombat weapon id -> the hero file's gun name (the pepperbox is the SMG)
const GUN := {&"blunderbuss": "blunderbuss", &"long_rifle": "long_rifle", &"keg_mortar": "keg_mortar", &"peashooter_smg": "pepperbox", &"pug_pistol": "pistol"}
const REACH := 0.97 ## CharacterVisual.TWO_HAND_REACH
const GAP := Vector2(0.01, 0.02) ## right, left palm to grip, metres (unit_character's STRICT hold)

const LABELS := [
	"each team skin has a hero model of every D20 weapon: assets/weapons/hero/<faction>_<gun>.glb, one mesh, MuzzlePoint and Hold/RightGrip (Hold/LeftGrip on a two-handed gun)",
	"on each skin, a unit given each D20 role (RoleBody, the spawn path) holds its main and its pistol in its faction's hero model",
	"Arms.equip puts the skin's hero model in the hand too: every D20 weapon on both skins",
	"a skin without an override keeps today's models: on the robot skin each main wears its kit model and the SMG and pistol their scene's own; an old smg/pistol field still names a model",
	"hold stance on each skin: both arms reach every hero gun's grips (0.97 of the straight arm at most)",
	"STRICT hold on each skin, standing 1 s with each hero gun drawn: right palm within 1 cm and left within 2 cm of the grips, reach 0.97 at most",
	"the model is art: a rested hitscan round and a keg's burst point and flight are the same with the kit model, each skin's hero model, and its MuzzlePoint moved 1 m",
	"the tracer, the muzzle flash and a keg in flight start at the hero model's own MuzzlePoint (tracer and keg within 1 mm, flash 8 cm ahead of it)",
]

var H: GDScript = null
var A: GDScript = null
var RC: GDScript = null
var RB: GDScript = null
var K: GDScript = null

func run() -> void:
	timeout_sec = 300.0
	for path: String in [HERO, ARMS, ROLE_COMBAT, ROLE_BODY, KEG]:
		if not ResourceLoader.exists(path):
			for label: String in LABELS:
				check(label, false, "no %s on this build" % path)
			return
	H = load(HERO)
	A = load(ARMS)
	RC = load(ROLE_COMBAT)
	RB = load(ROLE_BODY)
	K = load(KEG)
	# every weapon a role holds, read from the table: the mains and the sidearm
	var ids: Array[StringName] = []
	for role: StringName in RC.TABLE:
		for slot: String in ["primary", "sidearm"]:
			var id: StringName = RC.TABLE[role][slot]
			if not ids.has(id):
				ids.append(id)

	await boot(11)
	await freeze_ai()
	var units := []
	for team: int in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for u: BaseCharacter in team_units(team):
			if u.visual and u.visual.holds_weapon() and u.weapons.size() >= 2:
				units.append(u)
				break
	var ran := units.size() == 2

	# ---- the files ----
	var file_bad := []
	for u: BaseCharacter in units:
		for id in ids:
			var want := hero_path(u, id)
			if want == "" or not ResourceLoader.exists(want):
				file_bad.append("%s: no %s" % [id, want])
				continue
			var m := markers(load(want) as PackedScene)
			if m.meshes != 1 or not m.muzzle or not m.right or (id != RC.PUG_PISTOL and not m.left):
				file_bad.append("%s: %s" % [want.get_file(), str(m)])
	check(LABELS[0], ran and file_bad.is_empty(), "units %d; %s" % [units.size(), str(file_bad)])

	# ---- worn through RoleBody (spawn) and through Arms.equip ----
	var role_bad := []
	var equip_bad := []
	for u: BaseCharacter in units:
		place(u, Vector3(-20 + 4 * units.find(u), 0.1, 25))
		for role: StringName in RC.TABLE:
			RB.apply(u, role)
			await frames(1)
			for slot in 2:
				var id: StringName = RC.TABLE[role]["primary" if slot == 0 else "sidearm"]
				var worn := model_of(u.weapons[slot])
				if worn != hero_path(u, id):
					role_bad.append("%s %s slot %d: %s" % [skin_name(u), role, slot, worn])
		for id in ids:
			var w: Node = u.weapons[1 if id == RC.PUG_PISTOL else 0]
			A.equip(w, id)
			await frames(1)
			if model_of(w) != hero_path(u, id):
				equip_bad.append("%s %s: %s" % [skin_name(u), id, model_of(w)])
	check(LABELS[1], ran and role_bad.is_empty(), str(role_bad))
	check(LABELS[2], ran and equip_bad.is_empty(), str(equip_bad))

	# ---- a skin without an override ----
	var robot_bad := []
	var robot := load(ROBOT) as CharacterSkin
	for id in ids:
		if H.model_path(robot, id) != "":
			robot_bad.append("robot names %s for %s" % [H.model_path(robot, id), id])
	CharacterVisual.forced_skin_path = ROBOT
	var bot := lone_character(BaseCharacter.Team.BLUE, Vector3(-30, 0.1, 25))
	CharacterVisual.forced_skin_path = ""
	await frames(2)
	var own_smg := model_of(bot.weapons[0])
	var own_pistol := model_of(bot.weapons[1])
	for id in ids:
		var w: Node = bot.weapons[1 if id == RC.PUG_PISTOL else 0]
		var before := model_of(w)
		A.equip(w, id)
		await frames(1)
		var stats := RC.weapon_or_null(id) as WeaponStats
		var want: String = stats.model_scene.resource_path if stats.model_scene else before
		if model_of(w) != want:
			robot_bad.append("robot %s: %s, want %s" % [id, model_of(w), want])
	var old_field := (load("res://data/skins/blue.tres") as CharacterSkin).duplicate() as CharacterSkin
	old_field.set("weapon_models", {})
	old_field.smg_model_path = "res://assets/weapons/carbine.glb"
	old_field.pistol_model_path = ""
	if H.model_path(old_field, RC.PEPPERBOX) != old_field.smg_model_path or H.model_path(old_field, RC.PUG_PISTOL) != "":
		robot_bad.append("old fields: smg %s, pistol %s" % [H.model_path(old_field, RC.PEPPERBOX), H.model_path(old_field, RC.PUG_PISTOL)])
	print("INFO  robot skin: own SMG %s, own pistol %s" % [own_smg, own_pistol])
	check(LABELS[3], robot_bad.is_empty(), str(robot_bad))
	bot.queue_free()

	# ---- the hold, each hero gun drawn ----
	var stance_bad := []
	var hold_bad := []
	for u: BaseCharacter in units:
		for id in ids:
			var slot := 1 if id == RC.PUG_PISTOL else 0
			A.equip(u.weapons[slot], id)
			u.switch_weapon(slot)
			await sim_seconds(0.4)
			var who := "%s %s" % [skin_name(u), id]
			if not u.visual.fit_for_two_hands():
				stance_bad.append("%s: %s" % [who, u.visual.arm_fit_report()])
			var gap := Vector2.ZERO
			var reach := 0.0
			var held := true
			for f in 60:
				await frames(1)
				held = held and u.visual.holds_weapon()
				gap = gap.max(u.visual.hold_gap())
				reach = maxf(reach, maxf(u.visual.hold_reach().x, u.visual.hold_reach().y))
			var w: Node = u.weapons[slot]
			var muzzle: Vector3 = w.to_local(w.muzzle_point.global_position)
			var right: Vector3 = w.to_local(w.grip(&"RightGrip").global_position)
			print("INFO  %s standing: gap right %.1f mm, left %.1f mm, reach %.3f; muzzle %.0f cm %s the right grip, %.0f cm ahead" % [who,
				gap.x * 1000.0, gap.y * 1000.0, reach, absf(muzzle.y - right.y) * 100.0, "above" if muzzle.y > right.y else "below", (right.z - muzzle.z) * 100.0])
			if not held or gap.x > GAP.x or gap.y > GAP.y or reach > REACH:
				hold_bad.append("%s: held %s, gap %.1f/%.1f mm, reach %.3f" % [who, held, gap.x * 1000.0, gap.y * 1000.0, reach])
		u.switch_weapon(0)
	check(LABELS[4], ran and stance_bad.is_empty(), str(stance_bad))
	check(LABELS[5], ran and hold_bad.is_empty(), str(hold_bad))

	# ---- the rules do not read the art ----
	var rules_bad := []
	var fx_bad := []
	if ran:
		var u: BaseCharacter = units[0]
		var foe: BaseCharacter = units[1]
		place(u, Vector3(-20, 0.1, 25), 0.0)
		place(foe, Vector3(-20, 0.1, 13), 0.0)
		foe.health_component.max_hp = 1.0e6 # a target that never dies, so every round meets the same body
		foe.health_component.current_hp = 1.0e6
		await frames(2)
		var skins := [robot, units[0].visual.skin, units[1].visual.skin]
		for id in ids:
			var stats := RC.weapon_or_null(id) as WeaponStats
			var slot := 1 if id == RC.PUG_PISTOL else 0
			var w: Node = u.weapons[slot]
			u.switch_weapon(slot)
			var seen := []
			for i in skins.size() + 1:
				A.equip(w, id)
				H.dress(w, id, skins[mini(i, skins.size() - 1)])
				if i == skins.size():
					w.muzzle_point.position += Vector3(0.3, 1.0, 0.2) # the art's muzzle moved: the rules must not care
				if not stats.lobbed:
					await frames(1)
				# a keg is planned for every variant in one frame: the gun rides the chest bone, so a launch point read
				# at another sim time drifts by a mm with the idle (dress swaps the model at once; no frame needed)
				var origin := u.global_position + Vector3(0, 1.5, 0)
				var aim := (body_point(foe) - origin).normalized()
				if stats.lobbed:
					aim = (aim + Vector3(0, 0.6, 0)).normalized()
					var plan: Array = K.plan(w, aim)
					seen.append([plan[0], plan[1]])
					if i > 0 and i < skins.size(): # the keg seen in flight leaves this model's own muzzle (a net client draws it there too)
						var keg: Node3D = K.launch(w, origin, aim, u).get("keg")
						var art: Vector3 = w.muzzle_point.global_position
						if keg == null or keg.global_position.distance_to(art) > 0.001 or (keg.get("from") as Vector3).distance_to(art) > 0.001:
							fx_bad.append("%s %s: keg starts %.4f m from the model's muzzle" % [skin_name_of(skins[i]), id,
								keg.global_position.distance_to(art) if keg else INF])
						if keg:
							keg.free()
				else:
					await sim_seconds(0.5) # the last round's kick has settled: the model is at rest, where the flash was bound
					var rest_muzzle: Vector3 = w.to_local(w.muzzle_point.global_position)
					var from := [Vector3.INF]
					var catch := func(f: Vector3, _t: Vector3, _n: Vector3, _s: int, _b: bool) -> void: from[0] = f
					w.shot_resolved.connect(catch)
					w.reset_state()
					w.spread_rng = RandomNumberGenerator.new()
					w.spread_rng.seed = 7 # the blunderbuss's pellets take the same cone every time
					var shot: Dictionary = w.fire(origin, aim, false, u)
					w.shot_resolved.disconnect(catch)
					seen.append([shot.get("position", Vector3.INF), float(shot.get("damage", 0.0)) + (1000.0 if shot.get("hit") else 0.0)])
					# the tracer and the flash: at this model's own muzzle
					var muzzle: Vector3 = w.muzzle_point.global_position
					var model: Node = w.get_node_or_null("Model")
					var flash: Node3D = null
					for c in w.get_children():
						if c.get("_flash") is Node3D:
							flash = c.get("_flash")
					var flash_off: Vector3 = (flash.position - rest_muzzle) if flash else Vector3.INF
					if i > 0 and i < skins.size():
						if not (model and model.is_ancestor_of(w.muzzle_point)) or from[0].distance_to(muzzle) > 0.001 or not flash_off.is_equal_approx(Vector3(0, 0, -0.08)):
							fx_bad.append("%s %s: muzzle in model %s, tracer %.4f m off, flash offset %s" % [skin_name_of(skins[i]), id,
								model and model.is_ancestor_of(w.muzzle_point), from[0].distance_to(muzzle), str(flash_off)])
			# the same: within 1 mm and 1 ms (a keg's flight) or 0.01 damage (a round's; +1000 for a hit)
			var worst := Vector2.ZERO
			for s: Array in seen:
				worst = worst.max(Vector2((s[0] as Vector3).distance_to(seen[0][0]), absf(float(s[1]) - float(seen[0][1]))))
			if worst.x > 0.001 or worst.y > 0.001:
				rules_bad.append("%s: apart by %.4f m, %.4f" % [id, worst.x, worst.y])
			print("INFO  %s with the kit, blue, red and a moved muzzle: %s; apart by %.5f m, %.5f" % [id, str(seen[0]), worst.x, worst.y])
	check(LABELS[6], ran and rules_bad.is_empty(), str(rules_bad))
	check(LABELS[7], ran and fx_bad.is_empty(), str(fx_bad))
	await unboot()

## The hero model `u`'s skin should wear for weapon `id`: its faction is the skin model's file name
func hero_path(u: BaseCharacter, id: StringName) -> String:
	return HERO_PATH % [u.visual.skin.model_path.get_file().get_basename(), GUN.get(id, "?")] if u.visual and u.visual.skin else ""

func skin_name(u: BaseCharacter) -> String:
	return skin_name_of(u.visual.skin)

func skin_name_of(skin: Resource) -> String:
	return skin.resource_path.get_file().get_basename() if skin else "?"

## The file the weapon's Model child was made from ("" when it has none)
func model_of(weapon: Node) -> String:
	var model := weapon.get_node_or_null("Model")
	return model.scene_file_path if model else ""

func markers(scene: PackedScene) -> Dictionary:
	var gun := scene.instantiate() as Node3D
	var hold := gun.find_child("Hold", true, false)
	var out := {
		"meshes": gun.find_children("*", "MeshInstance3D", true, false).size(),
		"muzzle": gun.find_child("MuzzlePoint", true, false) != null,
		"right": hold != null and hold.get_node_or_null("RightGrip") != null,
		"left": hold != null and hold.get_node_or_null("LeftGrip") != null,
	}
	gun.free()
	return out
