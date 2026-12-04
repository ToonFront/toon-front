class_name ShotLine
extends RefCounted
# Where a round starts (GAME_DESIGN 7.2, R1 and R2; research/2026-11-22/combat_feel.md 4.3). The camera may see round a
# corner; the round may not.
#
#   ray 1  the crosshair ray: the player's camera, a bot's eye line, a client's command. It finds the aim point: the
#          first wall or enemy hit box on it (through the weapon's resolver: rewound bodies on the server, the drawn
#          ones on a client, the live world offline). WeaponBase.fire casts it, spread included, as it always did.
#   ray 2  from the gun to that point, against the walls only. A wall on the way takes the round; otherwise ray 1's
#          answer stands. So a shot goes where the crosshair points unless something blocks the line from the gun.
#
#          crosshair (camera, 0.65 m right) ----------------------------> enemy
#                                         |wall
#          gun (0.2 m right) -------------x  round stops here
#
# The gun point is a fixed point of the unit's weapon line (the skin's mount, set by fit_body), turned by the body's
# yaw only and held inside the body capsule (radius 0.4 m): it reads no animated node, so the client's prediction and
# the server put it in the same place, and it is never inside a wall the body stands against.
#
# R2: the server moves a client's crosshair ray start to at most ORIGIN_RADIUS from the unit's chest point (feet +
# aim_height). Measured from the chest, never from the feet: an honest start is 0.42-0.93 m from the chest (hip 0.77,
# aimed 0.66, a wall hug 0.42, full camera shake 0.93 in 420 samples; tests/suites/net_unit.gd measures it from the real
# camera rig and checks that none of them is moved).
# Ray 1's start only finds the aim point; ray 2 starts at the server's own gun point, so a forged start cannot reach
# through a wall either way.

## Walls, floors and props: what ray 2 can hit (teammates and the shooter are other layers)
const ENV_MASK: int = 1
## A wall this close before the aim point is the aim point's own surface (a body against a wall, a wall itself)
const SURFACE_SLACK: float = 0.03
## The gun point's furthest reach from the body's centre line, sideways: inside the capsule (radius 0.4 m)
const GUN_REACH: float = 0.3
const GUN_HEIGHT_MIN: float = 0.4
const GUN_HEIGHT_MAX: float = 1.5
## Without a mount: the right hand, at the chest
const DEFAULT_MOUNT := Vector3(0.2, 1.3, 0.0)
## R2: the most a crosshair ray may start from the chest point. Hip fire is 0.77 m from it; the camera's shake can add at
## most 0.30 m (4 deg on two axes, 3 m of arm) and 0.11 m (its lens offsets): 1.18 m, so no honest start is ever moved.
## The design's 0.6 m would clamp every hip shot (measured: 0.93 m with shake, 0.77 m without).
const ORIGIN_RADIUS: float = 1.2

## Where the damage ray starts for `unit` (world space). R3: over the left shoulder the gun point is the mirror of the
## right one (unit.gun_side), so a left-hand corner asks the same step out of cover as a right-hand one. Online the
## side is one bit of the client's command; a forged bit gives nothing an honest swap does not: either side is held
## inside the body's own capsule (GUN_REACH), so the round never starts where the body is not.
static func gun_point(unit: BaseCharacter) -> Vector3:
	var mount := unit.weapon_holder.position if unit.weapon_holder else DEFAULT_MOUNT
	var side := -1.0 if unit.gun_side < 0.0 else 1.0
	var local := Vector3(side * clampf(mount.x, -GUN_REACH, GUN_REACH), clampf(mount.y - CrouchGun.drop(unit), GUN_HEIGHT_MIN, GUN_HEIGHT_MAX), 0.0)
	return unit.global_position + Basis(Vector3.UP, unit.rotation.y) * local

## Ray 2. `crosshair` is what ray 1 (from the crosshair start to `reach`) struck, {} for nothing; returns what the
## round strikes, in intersect_ray's shape: ray 1's answer, or the wall between the gun and the aim point.
static func through_gun(shooter: Node, crosshair: Dictionary, reach: Vector3) -> Dictionary:
	var unit := shooter as BaseCharacter
	if unit == null or not unit.is_inside_tree():
		return crosshair
	var aim: Vector3 = crosshair.position if not crosshair.is_empty() else reach
	var gun := gun_point(unit)
	var line := aim - gun
	var length := line.length()
	if length <= SURFACE_SLACK:
		return crosshair
	var query := PhysicsRayQueryParameters3D.create(gun, gun + line * ((length - SURFACE_SLACK) / length), ENV_MASK)
	var wall := unit.get_world_3d().direct_space_state.intersect_ray(query)
	return crosshair if wall.is_empty() else wall

## R2: a client's crosshair ray start (an offset from the unit's feet, as NetCmd carries it), held to ORIGIN_RADIUS
## from the chest point, the same way out
static func clamp_origin(unit: BaseCharacter, offset: Vector3) -> Vector3:
	var chest := Vector3(0.0, unit.aim_height, 0.0)
	var from_chest := offset - chest
	if not from_chest.is_finite():
		return chest
	return chest + from_chest.limit_length(ORIGIN_RADIUS) if from_chest.length() > ORIGIN_RADIUS else offset
