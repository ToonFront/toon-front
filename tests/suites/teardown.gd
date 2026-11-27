extends "res://tests/lib/test_case.gd"
# Feature frontdoor (2026-11-23): what stays behind when a unit goes. Online a shooter can disconnect while its keg flies
# (1.0-1.4 s); the server frees the unit and the keg still bursts. The burst must not read the freed shooter: it hurts
# the enemies near it, spares the shooter's mates and credits nobody.

func run() -> void:
	ArmsKeg.manual = true
	var ground := StaticBody3D.new() # the ground, top at y = 0
	ground.collision_layer = 1
	ground.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80, 1, 80)
	shape.shape = box
	ground.add_child(shape)
	root.add_child(ground)
	ground.global_position = Vector3(0, -0.5, 0)
	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	var mate := lone_character(BaseCharacter.Team.BLUE, Vector3(12, 0, 0.6))
	var enemy := lone_character(BaseCharacter.Team.RED, Vector3(12, 0, -0.6))
	await frames(3)
	var gun: WeaponBase = shooter.weapons[0]
	(gun.get_node("FX") as WeaponFX).enabled = false
	var credit: Array = []
	enemy.health_component.damage_taken.connect(func(_amount: float, _head: bool, attacker: Node) -> void: credit.append(attacker))
	var keg: ArmsKeg = null
	if Arms.equip(gun, RoleCombat.KEG_MORTAR):
		gun.reset_state()
		var r := gun.fire(Vector3(0, BotBrain.MUZZLE_HEIGHT, 0), ArmsKeg.aim_dir_for_range(gun.stats, Vector3.RIGHT, 12.0), false, shooter)
		keg = r.get("keg")
	var burst := [false]
	var launched := keg != null # (a freed keg compares equal to null)
	if keg:
		keg.burst.connect(func(_at: Vector3, _struck: Array) -> void: burst[0] = true)
	await frames(1)
	shooter.free() # the shooter disconnects mid-flight: the server frees its unit
	for f in 200:
		if not launched or burst[0]:
			break
		ArmsKeg.step_all(TICK)
	await frames(2)
	var hurt := enemy.health_component.max_hp - enemy.health_component.current_hp
	var mate_hurt := mate.health_component.max_hp - mate.health_component.current_hp
	check("a keg whose shooter is freed mid-flight still bursts, with no error (the burst ran to its end and the keg is gone)",
		launched and burst[0] and not is_instance_valid(keg), "keg %s, burst %s" % [launched, burst[0]])
	check("that burst hurts the enemy beside it (%.0f) and spares the shooter's mate (%.0f), as the shooter's own keg would" % [hurt, mate_hurt],
		hurt > 0.0 and mate_hurt == 0.0)
	check("nobody gets credit for it: the enemy's damage names no attacker (%s)" % str(credit),
		not credit.is_empty() and credit.all(func(a: Variant) -> bool: return a == null))
	ArmsKeg.manual = false
	for n: Node in [mate, enemy, ground]:
		n.queue_free()
	await frames(2)
