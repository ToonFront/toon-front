extends "res://tests/lib/test_case.gd"
# Feature arms, BRIEF step 4: the models of the D20 main weapons (GAME_DESIGN 5). Every RoleCombat main except the
# Pepperbox SMG (it keeps each skin's own gun) brings its own model, tools/world_kit/arms.py -> arms_<id>.glb: one mesh,
# one material, the nodes the game reads (MuzzlePoint, Hold/RightGrip, Hold/LeftGrip). The look goal is a number: the
# guns a unit can hold read apart (length or width differs by 15 % or more between any two), and the muzzle is at the
# front. The feel goal is the existing hold contract (unit_character's STRICT hold, the game-pipeline reach rule):
# on each skin the arms reach every grip in the hold stance (0.97 of the straight arm at most), and standing, the right
# palm stays within 1 cm and the left within 2 cm of each new gun's grips. It reaches the lane scripts by path, so it
# also runs on a build without them (each check then FAILs).

const ARMS := "res://scripts/arms/arms.gd"
const ROLE_COMBAT := "res://scripts/roles/role_combat.gd"
const HERO := "res://scripts/arms/hero_arms.gd"
const READ_APART := 0.15 ## two guns differ by this share of the larger in length or in width
const MUZZLE_FRONT_M := 0.03 ## the muzzle lies within this of the mesh's front face
const REACH := 0.97 ## CharacterVisual.TWO_HAND_REACH
const GAP := Vector2(0.01, 0.02) ## right, left palm to grip, metres (unit_character's STRICT hold)

const LABELS := [
	"each D20 main but the SMG names its own model, assets/weapons/arms_<id>.glb",
	"each model is one mesh with one surface and one material, with MuzzlePoint, Hold/RightGrip and Hold/LeftGrip",
	"each model's muzzle is at its front (within 3 cm of the mesh's front face), the left grip behind it and the right grip behind that",
	"the guns a unit can hold read apart: on each skin its D20 mains (its own models, the SMG too) differ pairwise by 15 % or more in length or in width, and so do the kit mains",
	"hold stance on each skin: both arms reach each D20 main's grips (0.97 of the straight arm at most, both hands on the gun)",
	"STRICT hold on each skin, standing 1 s with each D20 main: right palm within 1 cm and left within 2 cm of the grips, reach 0.97 at most",
]

func run() -> void:
	timeout_sec = 240.0
	var RC: GDScript = load(ROLE_COMBAT) if ResourceLoader.exists(ROLE_COMBAT) else null
	var A: GDScript = load(ARMS) if ResourceLoader.exists(ARMS) else null
	if RC == null or A == null:
		for label: String in LABELS:
			check(label, false, "no arms scripts on this build (%s, %s)" % [ARMS, ROLE_COMBAT])
		return
	# the mains that bring a model, read from the table: every role's primary but the SMG
	var ids: Array[StringName] = []
	for role: StringName in RC.TABLE:
		var id: StringName = RC.TABLE[role].primary
		if id != RC.PEPPERBOX and not ids.has(id):
			ids.append(id)
	var named := []
	var scenes := {}
	for id in ids:
		var s := RC.weapon_or_null(id) as WeaponStats
		var want := "res://assets/weapons/arms_%s.glb" % id
		if s == null or s.model_scene == null or s.model_scene.resource_path != want:
			named.append("%s: %s" % [id, "no weapon" if s == null else "model %s" % (s.model_scene.resource_path if s.model_scene else "none")])
		else:
			scenes[id] = s.model_scene
	check(LABELS[0], named.is_empty() and not ids.is_empty(), str(named))

	# ---- the models themselves ----
	var shape_bad := []
	var muzzle_bad := []
	var dims := {} # name -> Vector2(length, width)
	for id: StringName in scenes:
		var m := measure(scenes[id])
		dims[String(id)] = m.dims
		if not m.shape_ok:
			shape_bad.append("%s: %s" % [id, m.shape])
		if not m.muzzle_ok:
			muzzle_bad.append("%s: %s" % [id, m.muzzle])
		print("INFO  %s: length %.2f m, width %.2f m, %s; %s" % [id, m.dims.x, m.dims.y, m.shape, m.muzzle])
	check(LABELS[1], scenes.size() == ids.size() and shape_bad.is_empty(), str(shape_bad))
	check(LABELS[2], scenes.size() == ids.size() and muzzle_bad.is_empty(), str(muzzle_bad))

	# ---- on the units: one of each team (each team wears its own skin) ----
	await boot(11)
	await freeze_ai()
	var units := []
	for team: int in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for u: BaseCharacter in team_units(team):
			if u.visual and u.visual.holds_weapon() and u.weapons.size() >= 2:
				units.append(u)
				break
	# a set of guns per holder: the kit mains, and each team skin's own model of every D20 main (feature heroarms: every
	# gun is its faction's hero prop, HeroArms.model_path); two skins' guns are never in one hand, so never compared
	var H: GDScript = load(HERO) if ResourceLoader.exists(HERO) else null
	var sets := {"kit": dims}
	for u: BaseCharacter in units:
		var held := {}
		for id: StringName in ids + [RC.PEPPERBOX]:
			var own: String = H.model_path(u.visual.skin, id) if H else (u.visual.skin.smg_model_path if id == RC.PEPPERBOX else "")
			if own != "" and ResourceLoader.exists(own):
				held[own.get_file()] = measure(load(own) as PackedScene).dims
			elif dims.has(String(id)):
				held[String(id)] = dims[String(id)]
		sets["skin %s" % u.visual.skin.resource_path.get_file()] = held
	var alike := []
	var keys := []
	for holder: String in sets:
		var group: Dictionary = sets[holder]
		keys.append_array(group.keys())
		var names := group.keys()
		for i in names.size():
			for j in range(i + 1, names.size()):
				var a: Vector2 = group[names[i]]
				var b: Vector2 = group[names[j]]
				var dl := absf(a.x - b.x) / maxf(a.x, b.x)
				var dw := absf(a.y - b.y) / maxf(a.y, b.y)
				print("INFO  %s: %s vs %s: length %.0f %%, width %.0f %%" % [holder, names[i], names[j], dl * 100.0, dw * 100.0])
				if dl < READ_APART and dw < READ_APART:
					alike.append("%s: %s ~ %s (length %.0f %%, width %.0f %%)" % [holder, names[i], names[j], dl * 100.0, dw * 100.0])
	check(LABELS[3], scenes.size() == ids.size() and units.size() == 2 and alike.is_empty(), "%d guns; alike: %s" % [keys.size(), str(alike)])

	var stance_bad := []
	var hold_bad := []
	for u: BaseCharacter in units:
		place(u, Vector3(-20 + 4 * units.find(u), 0.1, 25))
		u.switch_weapon(0)
		for id: StringName in scenes:
			A.equip(u.weapons[0], id)
			await sim_seconds(0.4)
			var who := "%s %s" % [u.visual.skin.resource_path.get_file(), id]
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
			print("INFO  %s standing: gap right %.1f mm, left %.1f mm, reach %.3f" % [who, gap.x * 1000.0, gap.y * 1000.0, reach])
			if not held or gap.x > GAP.x or gap.y > GAP.y or reach > REACH:
				hold_bad.append("%s: held %s, gap %.1f/%.1f mm, reach %.3f" % [who, held, gap.x * 1000.0, gap.y * 1000.0, reach])
	var ran := scenes.size() == ids.size() and units.size() == 2
	check(LABELS[4], ran and stance_bad.is_empty(), "units %d; %s" % [units.size(), str(stance_bad)])
	check(LABELS[5], ran and hold_bad.is_empty(), "units %d; %s" % [units.size(), str(hold_bad)])
	await unboot()

## A model's numbers in its own space (forward is -Z): dims = (length, width), and whether its parts are right
func measure(scene: PackedScene) -> Dictionary:
	var gun := scene.instantiate() as Node3D
	root.add_child(gun)
	var meshes := gun.find_children("*", "MeshInstance3D", true, false)
	var box := AABB()
	for i in meshes.size():
		var mi := meshes[i] as MeshInstance3D
		var b := mi.global_transform * mi.get_aabb()
		box = b if i == 0 else box.merge(b)
	var mats := 0
	var surfaces := 0
	if meshes.size() == 1:
		var mi := meshes[0] as MeshInstance3D
		surfaces = mi.mesh.get_surface_count()
		for s in surfaces:
			mats += 1 if (mi.get_active_material(s) != null) else 0
	var muzzle := gun.find_child("MuzzlePoint", true, false) as Node3D
	var hold := gun.find_child("Hold", true, false) as Node3D
	var right := hold.get_node_or_null("RightGrip") as Node3D if hold else null
	var left := hold.get_node_or_null("LeftGrip") as Node3D if hold else null
	var out := {
		"dims": Vector2(box.size.z, box.size.x),
		"shape_ok": meshes.size() == 1 and surfaces == 1 and mats == 1 and muzzle != null and right != null and left != null,
		"shape": "%d meshes, %d surfaces, %d materials, muzzle %s, right %s, left %s" % [meshes.size(), surfaces, mats, muzzle != null, right != null, left != null],
		"muzzle_ok": false,
		"muzzle": "no markers",
	}
	if muzzle and right and left:
		var front := box.position.z # the most forward face (-Z)
		var mz := muzzle.global_position.z
		out.muzzle_ok = absf(mz - front) <= MUZZLE_FRONT_M and mz < left.global_position.z and left.global_position.z < right.global_position.z
		out.muzzle = "muzzle %.3f m from the front face; z muzzle %.2f, left %.2f, right %.2f" % [absf(mz - front), mz, left.global_position.z, right.global_position.z]
	gun.queue_free()
	return out
