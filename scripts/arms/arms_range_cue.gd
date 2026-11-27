class_name ArmsRangeCue
extends Node2D
# The out-of-range cue (GAME_DESIGN 5, D20 "What a player sees"): a hollow ring round the crosshair while the enemy under
# it stands beyond the held weapon's reach. The reach of a role's main weapon is that role's home range maximum
# (RoleCombat); any other weapon (the sidearm) reaches to where its own falloff starts. The HUD calls follow() once a
# frame; the cue lives as a child of the crosshair and uses the crosshair's own colours.

const NODE_NAME := "RangeCue"
const RING_PAD := 5.0 ## px between the crosshair's ticks and the ring
const RING_WIDTH := 2.0
const RING_POINTS := 40
const LOOK_M := 150.0 ## how far the cue looks for an enemy under the crosshair

var out_of_range := false
var radius := 12.0

## The HUD hook: shows or hides the ring for `player`'s held weapon and the enemy under the crosshair
static func follow(crosshair: Crosshair, player: Player) -> void:
	var cue := crosshair.get_node_or_null(NODE_NAME) as ArmsRangeCue
	if cue == null:
		cue = ArmsRangeCue.new()
		cue.name = NODE_NAME
		crosshair.add_child(cue)
	var weapon: WeaponBase = null
	if player and player.is_inside_tree() and not player.health_component.is_dead:
		weapon = player.current_weapon
	var d := target_distance(player, weapon) if weapon else -1.0
	cue.show_for(d > reach(weapon) if weapon and d >= 0.0 else false, crosshair.gap + Crosshair.TICK_LENGTH + RING_PAD)

func show_for(out: bool, ring_radius: float) -> void:
	visible = out
	if out != out_of_range or not is_equal_approx(ring_radius, radius):
		out_of_range = out
		radius = ring_radius
		queue_redraw()

## How far `weapon` reaches before the cue shows: a role's main weapon to that role's home maximum, any other weapon
## to where its falloff starts (its max range when it has none)
static func reach(weapon: WeaponBase) -> float:
	var id := weapon_id(weapon)
	for role: StringName in RoleCombat.TABLE:
		if RoleCombat.TABLE[role].primary == id:
			return (RoleCombat.TABLE[role].home as Vector2).y
	return ArmsRules.full_damage_range(weapon.stats)

## The RoleCombat id of the weapon a node holds: the one Arms.equip gave it, else its stats file's name
static func weapon_id(weapon: WeaponBase) -> StringName:
	if weapon.has_meta(Arms.ID_META):
		return weapon.get_meta(Arms.ID_META)
	return StringName(weapon.stats.resource_path.get_file().get_basename()) if weapon.stats else &""

## Metres from the crosshair ray's start to the enemy under it (-1 when the ray meets no living enemy first)
static func target_distance(player: Player, weapon: WeaponBase) -> float:
	var ray: Array[Vector3] = player.camera_pivot.aim_ray(player.global_position + Vector3(0.0, player.aim_height, 0.0))
	var query := PhysicsRayQueryParameters3D.create(ray[0], ray[0] + ray[1] * LOOK_M, WeaponBase.RAY_MASK)
	query.exclude = weapon._ray_exclusions(player)
	query.collide_with_areas = true
	var hit := player.get_world_3d().direct_space_state.intersect_ray(query)
	var box := hit.get("collider") as HitBox
	var unit := box.character as BaseCharacter if box else null
	if unit == null or unit.team == player.team or unit.health_component.is_dead:
		return -1.0
	return ray[0].distance_to(hit.position)

func _draw() -> void:
	if not out_of_range:
		return
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, RING_POINTS, Crosshair.OUTLINE, RING_WIDTH + 2.0, true)
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, RING_POINTS, Crosshair.COLOR, RING_WIDTH, true)
