class_name ArmsRules
extends RefCounted
# The D20 weapon rules (GAME_DESIGN 5, "The weapons") that WeaponBase reaches through one-line hooks: damage falloff,
# pellets, the crouched Lookout's steady aim and the shell-by-shell reload. Each rule reads WeaponStats fields whose
# defaults keep a plain hitscan gun exactly as it was before D20.

## The share of a round's damage at `d` metres: 1 before the first knot, linear between knots, the last share held
## past the last knot. No knots: no falloff.
static func falloff(stats: WeaponStats, d: float) -> float:
	var k := stats.falloff_points
	if k.is_empty():
		return 1.0
	if d <= k[0].x:
		return k[0].y
	for i in range(1, k.size()):
		if d <= k[i].x:
			return lerpf(k[i - 1].y, k[i].y, (d - k[i - 1].x) / maxf(0.001, k[i].x - k[i - 1].x))
	return k[k.size() - 1].y

## The last distance at full damage: where the falloff starts (the weapon's reach when it has none)
static func full_damage_range(stats: WeaponStats) -> float:
	return stats.max_range if stats.falloff_points.is_empty() else stats.falloff_points[0].x

## The cone multiplier for a shot by `attacker`: a weapon that is steady when crouched halves its cone while its holder
## crouches (the Lookout's passive, RoleCombat.LOOKOUT_CROUCH_STEADY; feature moves owns `crouching`)
static func steady(weapon: WeaponBase, attacker: Node) -> float:
	return RoleCombat.LOOKOUT_CROUCH_STEADY if weapon.stats.steady_when_crouched and RoleCombat.is_crouched(attacker) else 1.0

## A shot may break into a shell-by-shell reload: the shells already in fire at once
static func can_interrupt_reload(weapon: WeaponBase) -> bool:
	return weapon.stats.reload_one_by_one and weapon.current_ammo > 0

## A shell-by-shell reload puts one round in and keeps going until the magazine is full. True while it goes on (the
## caller then must not finish the reload); false for a magazine weapon or the last shell.
static func load_one_round(weapon: WeaponBase) -> bool:
	if not weapon.stats.reload_one_by_one or weapon.current_ammo + 1 >= weapon.stats.magazine_size:
		return false
	weapon.current_ammo += 1
	weapon.reload_timer = weapon.stats.reload_time
	weapon.ammo_changed.emit(weapon.current_ammo, weapon.stats.magazine_size)
	return true

## A scatter shot: `stats.pellets` rays inside the pellet cone round `aim` (its full width is pellet_cone_deg), spread
## evenly over the cone's area, each a round of its own with no head bonus. The spread draws on the weapon's command
## RNG online, so the client's pellets and the server's take the same lines. Returns WeaponBase.fire's dictionary with
## the damage summed, `target` the first body struck and `pellets_hit` the count of pellets that struck a body.
static func fire_pellets(weapon: WeaponBase, origin: Vector3, aim: Vector3, is_blazing: bool, attacker: Node) -> Dictionary:
	var half := deg_to_rad(weapon.stats.pellet_cone_deg * 0.5)
	var rng := weapon.spread_rng
	var right := aim.cross(Vector3.UP)
	if right.length_squared() < 0.001:
		right = aim.cross(Vector3.RIGHT)
	right = right.normalized()
	var up := right.cross(aim).normalized()
	var out := {"hit": false, "position": origin + aim * weapon.stats.max_range, "is_headshot": false, "damage": 0.0, "target": null, "pellets_hit": 0}
	for i in weapon.stats.pellets:
		var turn := (rng.randf() if rng else randf()) * TAU
		var off := tan(half * sqrt(rng.randf() if rng else randf()))
		var one := weapon.fire_round(origin, (aim + (right * cos(turn) + up * sin(turn)) * off).normalized(), is_blazing, attacker, false)
		out.damage += one.damage
		if one.hit and not out.hit:
			out.hit = true
			out.position = one.position
		if one.target:
			out.pellets_hit += 1
			if out.target == null:
				out.target = one.target
				out.position = one.position
	return out
