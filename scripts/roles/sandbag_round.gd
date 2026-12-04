class_name SandbagRound
extends RefCounted
# Lane tools a2 (main's ruling T-5): nobody hops the 1.6 m sandbag wall, so a bot pressed on it walks round it. The
# base hopped it (RoleLayer._hop_over_sandbags, a 1.1 m wall); without the hop a bot whose path led through a wall
# stood there until the brain's long-stuck move (B8, 5 s; tests/suites/unstick_walks.gd "cove sandbags": out at 5.25 s).
#
#   path --------> |bot| ####wall####        the brain pushes into the wall and gets nowhere along it:
#                    \--> --> -->  end        RoleLayer steps the bot along the wall to an end, then the brain goes on
#
# Which end: the way the bot already slides, else the end nearer to it; the other one when a body-width probe that way
# is blocked (a pocket between the wall and a crate). The choice holds while it touches the wall (KEEP after the last
# touch), so it never dithers in the middle. Bots only (a player steers himself); server and offline only: a client's
# copy of the wall (shown_only) moves nobody, the bodies there come from snapshots.

## The side step's speed along the wall (m/s): a brisk walk, under BaseCharacter.RUN_SPEED
const SPEED: float = 3.0
## A bot that slides this fast along the wall by itself needs no help
const SLIDES: float = 1.0
## The probe toward the chosen end (m)
const PROBE: float = 0.4
## The choice outlives the last touch by this (s)
const KEEP: float = 0.5

static func step(tree: SceneTree, delta: float) -> void:
	for node in tree.get_nodes_in_group(Sandbags.GROUP):
		var wall := node as Sandbags
		if wall == null or wall.shown_only:
			continue
		for other in tree.get_nodes_in_group("characters"):
			var unit := other as BaseCharacter
			if unit == null or unit is Player or unit.health_component.is_dead:
				continue
			var id := unit.get_instance_id()
			if not _touches(unit, wall):
				if wall.rounding.has(id):
					wall.rounding[id][1] += delta
					if wall.rounding[id][1] > KEEP:
						wall.rounding.erase(id)
				continue
			var along := wall.global_basis.x
			var slide := unit.get_real_velocity().dot(along)
			var side: float
			if wall.rounding.has(id):
				side = wall.rounding[id][0]
			else:
				if absf(slide) > 0.2:
					side = signf(slide)
				else:
					side = 1.0 if wall.to_local(unit.global_position).x >= 0.0 else -1.0
				if unit.test_move(unit.global_transform, along * side * PROBE):
					side = -side
			wall.rounding[id] = [side, 0.0]
			if slide * side < SLIDES:
				unit.move_and_collide(along * side * SPEED * delta)

static func _touches(unit: BaseCharacter, wall: Sandbags) -> bool:
	if not unit.is_on_wall():
		return false
	for i in unit.get_slide_collision_count():
		if unit.get_slide_collision(i).get_collider() == wall:
			return true
	return false
