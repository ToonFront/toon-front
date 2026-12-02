class_name Crosshair
extends Control
# The player's crosshair, drawn in code. Four ticks stand at the edge of the weapon's current cone of fire, so
# the bloom of a long burst and the tightening of aimed fire are on screen, not only in the numbers.
# The node sits at the screen centre with zero size: (0, 0) is the aim point.

const COLOR := Color(1.0, 1.0, 1.0, 0.92)
const OUTLINE := Color(0.0, 0.0, 0.0, 0.55)
const TICK_LENGTH: float = 7.0
const TICK_WIDTH: float = 2.0
const MIN_GAP: float = 4.0
const DOT_RADIUS: float = 0.75 # small: it stays on over the farthest enemy and covers under 10 % of it (calmhud cover check)
const FOLLOW_RATE: float = 22.0

## The dot's radius as drawn: DOT_RADIUS (tools/dot_sheet.gd shows other sizes)
var dot_radius: float = DOT_RADIUS

## Distance in pixels from the centre to the ticks (the cone's radius on screen)
var gap: float = MIN_GAP
var _target_gap: float = MIN_GAP

## lane calmhud (F3, "no effect hides an enemy"): over a small visible enemy the ticks step out to its screen box and
## frame it, so they do not stand on it. Per side: how far the box reaches from the aim point (0 = no enemy framed).
## They GLIDE there and back, never jump (lane playui, play-test 1 "weird ... when you aim at an enemy": the box made
## them leap 53 px in one frame, zoomed at 40 m, and took the dot away just when the aim was on the enemy)
var clear := {Vector2.RIGHT: 0.0, Vector2.LEFT: 0.0, Vector2.UP: 0.0, Vector2.DOWN: 0.0}
## Ticks that still meet an enemy's screen box after framing (side -> true): drawn at DIM_ALPHA so the foe shows through
var dimmed := {}
## How far each side's tick stands beyond the cone's edge now, and how fast it moves (px/s): a critically damped spring,
## nine tenths of the way after 0.13 s, at most GLIDE_MAX px/s (under 2 px a frame at 60)
var _off := clear.duplicate()
var _speed := clear.duplicate()
const GLIDE_S: float = 0.06
const GLIDE_MAX: float = 114.0
## A tick over an enemy is drawn at this share of its alpha (main ruling 13d)
const DIM_ALPHA: float = 0.35
## Only boxes this small are framed (a near enemy is so big that four thin ticks cover a sliver of it)
const FRAME_MAX_PX: float = 90.0
const FRAME_MARGIN: float = 6.0
## Half the width of a unit, in metres, as the cover check measures it (its 0.9 m box seen corner-on)
const UNIT_HALF_M: float = 0.64

## The enemy under the aim point, framed: called each frame by the HUD with the player
func frame_enemy(player: BaseCharacter) -> void:
	var next := {Vector2.RIGHT: 0.0, Vector2.LEFT: 0.0, Vector2.UP: 0.0, Vector2.DOWN: 0.0}
	var near: Array = [] # every enemy box near the aim point, seen or not, relative to it (for the dimming)
	var cam := get_viewport().get_camera_3d()
	if cam and player and player.is_inside_tree():
		var aim := global_position
		for c in get_tree().get_nodes_in_group("characters"):
			var u := c as BaseCharacter
			if u == null or u.team == player.team or u.health_component.is_dead or not u.is_visible_in_tree():
				continue
			var top_m: float = u.global_position.y + 1.8
			if cam.is_position_behind(u.global_position):
				continue
			var feet := cam.unproject_position(u.global_position)
			var head := cam.unproject_position(Vector3(u.global_position.x, top_m, u.global_position.z))
			var tall := absf(feet.y - head.y)
			var half_w := tall / 1.8 * UNIT_HALF_M
			var box := Rect2(Vector2(feet.x - half_w, minf(feet.y, head.y)), Vector2(half_w * 2.0, tall)).grow(FRAME_MARGIN)
			# framed when a tick would reach the box, not only when the aim point is on it (a far foe just beside the
			# aim point sat under the left tick: 25 % covered, calmhud cover check frame 4)
			var reach := gap + TICK_LENGTH + 2.0
			var rel := Rect2(box.position - aim, box.size)
			if rel.intersects(Rect2(-reach, -reach, reach * 2.0, reach * 2.0)):
				near.append(rel)
			if not rel.intersects(Rect2(-reach, -reach, reach * 2.0, reach * 2.0)) or box.size.y > FRAME_MAX_PX:
				continue
			# only an enemy the player can see: a frame round a unit behind a wall would give it away
			var q := PhysicsRayQueryParameters3D.create(cam.global_position, u.global_position + Vector3.UP * 1.0)
			q.exclude = [player.get_rid()]
			var hit := u.get_world_3d().direct_space_state.intersect_ray(q)
			if not hit.is_empty() and hit.collider != u and not (hit.collider is BaseCharacter):
				continue
			# each tick that runs into the box starts beyond its far edge
			var spans_y := rel.position.y <= 0.0 and rel.end.y >= 0.0
			var spans_x := rel.position.x <= 0.0 and rel.end.x >= 0.0
			if spans_y and rel.end.x > 0.0:
				next[Vector2.RIGHT] = maxf(next[Vector2.RIGHT], rel.end.x)
			if spans_y and rel.position.x < 0.0:
				next[Vector2.LEFT] = maxf(next[Vector2.LEFT], -rel.position.x)
			if spans_x and rel.end.y > 0.0:
				next[Vector2.DOWN] = maxf(next[Vector2.DOWN], rel.end.y)
			if spans_x and rel.position.y < 0.0:
				next[Vector2.UP] = maxf(next[Vector2.UP], -rel.position.y)
	var dim := {}
	var moved := _glide(next, get_process_delta_time())
	for dir: Vector2 in next:
		var start := tick_start(dir)
		var seg := Rect2(dir * start, dir * TICK_LENGTH).abs().grow(TICK_WIDTH * 0.5 + 1.0)
		for r: Rect2 in near:
			if seg.intersects(r):
				dim[dir] = true
				break
	if moved or next != clear or dim != dimmed:
		clear = next
		dimmed = dim
		queue_redraw()

## Moves each tick's offset towards the box it frames; true when one moved
func _glide(next: Dictionary, delta: float) -> bool:
	var moved := false
	var w := 2.0 / GLIDE_S
	var decay := exp(-w * delta)
	for dir: Vector2 in next:
		var target := maxf(0.0, float(next[dir]) - gap)
		var x: float = float(_off[dir]) - target
		var pull: float = (float(_speed[dir]) + w * x) * delta
		_speed[dir] = clampf((float(_speed[dir]) - w * pull) * decay, -GLIDE_MAX, GLIDE_MAX)
		var to := move_toward(float(_off[dir]), target + (x + pull) * decay, GLIDE_MAX * delta)
		if absf(to - target) < 0.05:
			to = target
			_speed[dir] = 0.0
		moved = moved or to != float(_off[dir])
		_off[dir] = to
	return moved

## The alpha share the tick on side `dir` is drawn at (1, or DIM_ALPHA over an enemy)
func tick_alpha(dir: Vector2) -> float:
	return DIM_ALPHA if dimmed.has(dir) else 1.0

## The centre dot is the true aim point: it is drawn whenever the crosshair is, hip and zoom
func dot_drawn() -> bool:
	return true

## Where the tick on side `dir` starts
func tick_start(dir: Vector2) -> float:
	return gap + float(_off.get(dir, 0.0))

## `spread_rad` is the half-angle of the cone, `fov_deg` the camera's vertical field of view
func show_spread(spread_rad: float, fov_deg: float) -> void:
	var half_height := get_viewport_rect().size.y * 0.5
	_target_gap = maxf(MIN_GAP, tan(spread_rad) / tan(deg_to_rad(fov_deg) * 0.5) * half_height)

func _process(delta: float) -> void:
	var next := lerpf(gap, _target_gap, minf(1.0, delta * FOLLOW_RATE))
	if absf(next - gap) > 0.01:
		gap = next
		queue_redraw()

func _draw() -> void:
	for dir: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		var o := OUTLINE
		o.a *= tick_alpha(dir)
		draw_line(dir * (tick_start(dir) - 1.0), dir * (tick_start(dir) + TICK_LENGTH + 1.0), o, TICK_WIDTH + 2.0)
	for dir: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		var c := COLOR
		c.a *= tick_alpha(dir)
		draw_line(dir * tick_start(dir), dir * (tick_start(dir) + TICK_LENGTH), c, TICK_WIDTH)
	draw_circle(Vector2.ZERO, dot_radius + 1.0, OUTLINE)
	draw_circle(Vector2.ZERO, dot_radius, COLOR)
