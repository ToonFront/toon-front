extends "res://tests/lib/test_case.gd"
# Lane coverline, step D: the blocked mark (scripts/blocked_mark.gd). Over low cover the camera sees a foe the gun
# cannot reach; the crosshair must say so. A player in the sky (nothing else in the way), a foe 15 m ahead, the view
# on the foe's head. Three set-ups:
#   low wall   a wall 1.5 m ahead, its top under the camera's line and over the gun's: ray 2 stops on it, metres before
#              the aim point -> the mark is shown, its land dot under the centre dot (the round lands low, on the wall)
#   open       no wall: ray 2 reaches the aim point -> no mark
#   tall wall  the crosshair is on the wall itself: the round lands where the crosshair is -> no mark
# Base (no HUD hook): no mark anywhere, the low wall check FAILS.
#   godot --headless --fixed-fps 60 --path . --script tests/suites/coverline_mark.gd

const SKY := Vector3(0.0, 90.0, 0.0)
const FOE_M := 15.0

var p: Player
var foe: BaseCharacter
var cross: Crosshair

func run() -> void:
	timeout_sec = 300.0
	root.size = Vector2i(1366, 768)
	await boot(5)
	p = player()
	foe = team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)[0]
	cross = main_node.get_node("HUD").crosshair
	await sim_seconds(1.0)
	await freeze_ai()
	p.set_physics_process(true) # the player still aims
	p.force_mouse_focus = true
	var low := _wall(1.5, 1.4) # top 1.4 m over the player's feet: over the gun (1.3 m), under the camera's line
	var low_mark := await _look()
	var low_stop := _mark().stop_point if _mark() else Vector3.ZERO
	check("low wall: the crosshair shows the blocked mark", low_mark.shown, low_mark.detail)
	if _mark():
		check("low wall: the land dot is under the centre dot, where ray 2 meets the wall", _mark().land.y > Crosshair.DOT_RADIUS + 2.0 and absf(low_stop.z - (SKY.z - 1.5)) < 0.3,
			"land (%.1f, %.1f) px, ray 2 stops at z %.2f (wall face %.2f), %.2f m before the aim point" % [_mark().land.x, _mark().land.y, low_stop.z, SKY.z - 1.5, low_stop.distance_to(_mark().aim_point)])
	low.free()
	var open := await _look()
	check("open: no mark when the gun's line is clear", not open.shown, open.detail)
	var tall := _wall(4.0, 3.5) # the crosshair on the wall: the round lands where the crosshair is
	var tall_mark := await _look()
	check("tall wall: no mark when the crosshair is on the cover itself", not tall_mark.shown, tall_mark.detail)
	tall.free()
	await unboot()

func _mark() -> BlockedMark:
	return cross.get_node_or_null(BlockedMark.NODE_NAME) as BlockedMark

## A wall across the line of fire, `ahead` metres in front of the player, `top` metres high
func _wall(ahead: float, top: float) -> StaticBody3D:
	var wall := StaticBody3D.new()
	wall.collision_layer = ShotLine.ENV_MASK
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, top, 0.4)
	shape.shape = box
	wall.add_child(shape)
	root.add_child(wall)
	wall.global_position = SKY + Vector3(0.0, top * 0.5, -ahead - 0.2)
	return wall

## The player looks down -Z at the foe's head FOE_M ahead; returns {shown, detail}
func _look() -> Dictionary:
	place(p, SKY, 0.0)
	place(foe, SKY + Vector3(0.0, 0.0, -FOE_M), 180.0)
	await frames(2)
	await aim_at(p, head_point(foe))
	await frames(2)
	var mark := _mark()
	var shown := mark != null and mark.is_visible_in_tree() and mark.blocked
	var detail := "no BlockedMark under the crosshair" if mark == null else "shown %s, ray 2 stops %.2f m before the aim point (%.1f m out)" % [shown, mark.stop_point.distance_to(mark.aim_point), p.global_position.distance_to(mark.aim_point)]
	return {"shown": shown, "detail": detail}
