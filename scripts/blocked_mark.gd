class_name BlockedMark
extends Node2D
# Lane coverline, step D (2026-12-03): the crosshair tells the truth when cover takes the round. The camera looks over
# the shoulder (CameraRig: 0.65 m right, 0.25 m up), the round leaves the gun (ShotLine ray 2: chest height): over low
# cover the camera can see a foe the gun cannot reach. When ray 2 would stop more than BLOCK_M before ray 1's aim point
# (any distance), the HUD draws a small cross over the centre dot AND a small dot where the round would really land.
#
#   own player only, HUD only: the same two rays WeaponBase.fire_round casts (ray 1 without spread, ShotLine.through_gun
#   for ray 2), nothing sent, no sound. The HUD calls follow() once a frame; the mark lives as a child of the crosshair
#   and uses the crosshair's own colours.

const NODE_NAME := "BlockedMark"
## How far before the aim point ray 2 must stop before the mark shows (main's brief: 0.5 m)
const BLOCK_M: float = 0.5
const CROSS_HALF: float = 4.0 ## px: half the cross's arm over the dot
const CROSS_WIDTH: float = 2.0
const LAND_RADIUS: float = 2.5 ## px: the dot where the round lands

var blocked := false
## Where the round lands, in the crosshair's own pixels (the centre dot is 0, 0)
var land := Vector2.ZERO
## The last world points (for the tests): ray 1's aim point and where ray 2 stops
var aim_point := Vector3.ZERO
var stop_point := Vector3.ZERO

## The HUD hook: shows or hides the mark for `player`'s held weapon and the line from its gun
static func follow(crosshair: Crosshair, player: Player) -> void:
	var mark := crosshair.get_node_or_null(NODE_NAME) as BlockedMark
	if mark == null:
		mark = BlockedMark.new()
		mark.name = NODE_NAME
		crosshair.add_child(mark)
	var weapon: WeaponBase = null
	if player and player.is_inside_tree() and not player.health_component.is_dead and player.camera_pivot:
		weapon = player.current_weapon
	if weapon == null or weapon.stats == null:
		mark.show_at(false, Vector2.ZERO)
		return
	var lines := rounds(player, weapon)
	mark.aim_point = lines.aim
	mark.stop_point = lines.stop
	var is_blocked: bool = lines.blocked
	var at := Vector2.ZERO
	var cam := player.get_viewport().get_camera_3d()
	if is_blocked and cam and not cam.is_position_behind(lines.stop):
		at = mark.get_global_transform().affine_inverse() * cam.unproject_position(lines.stop) # the crosshair's own pixels
	mark.show_at(is_blocked, at)

## Ray 1 (the crosshair, no spread) and ray 2 (ShotLine.through_gun) as the weapon casts them: {aim, stop, blocked}
static func rounds(player: Player, weapon: WeaponBase) -> Dictionary:
	var ray: Array[Vector3] = player.camera_pivot.aim_ray(player.global_position + Vector3(0.0, player.aim_height, 0.0))
	var reach: Vector3 = ray[0] + ray[1] * weapon.stats.max_range
	var query := PhysicsRayQueryParameters3D.create(ray[0], reach, WeaponBase.RAY_MASK)
	query.exclude = weapon._ray_exclusions(player)
	query.collide_with_areas = true
	var first := player.get_world_3d().direct_space_state.intersect_ray(query)
	var aim: Vector3 = first.position if not first.is_empty() else reach
	var struck := ShotLine.through_gun(player, first, reach)
	var stop: Vector3 = struck.position if not struck.is_empty() else reach
	return {"aim": aim, "stop": stop, "blocked": stop.distance_to(aim) > BLOCK_M}

func show_at(on: bool, at: Vector2) -> void:
	visible = on
	if on != blocked or not at.is_equal_approx(land):
		blocked = on
		land = at
		queue_redraw()

func _draw() -> void:
	if not blocked:
		return
	for arm: Vector2 in [Vector2(1.0, 1.0), Vector2(1.0, -1.0)]:
		draw_line(-arm * CROSS_HALF, arm * CROSS_HALF, Crosshair.OUTLINE, CROSS_WIDTH + 2.0, true)
	for arm: Vector2 in [Vector2(1.0, 1.0), Vector2(1.0, -1.0)]:
		draw_line(-arm * CROSS_HALF, arm * CROSS_HALF, Crosshair.COLOR, CROSS_WIDTH, true)
	draw_circle(land, LAND_RADIUS + 1.0, Crosshair.OUTLINE)
	draw_circle(land, LAND_RADIUS, Crosshair.COLOR)
