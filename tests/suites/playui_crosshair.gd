extends "res://tests/lib/test_case.gd"
# Lane playui, item 2 (play-test 1, the Lookout's crosshair "weird ... when you aim at an enemy"): an enemy near the aim
# point never moves the ticks by a jump, and the dot, the true aim point, is drawn in every frame the weapon can fire.
# The Lookout, hip and zoomed, an enemy at 20, 40 and 60 m: the aim pans over it (off, beside, on, beside, off), then the
# enemy steps out on the aim point and away again. A tick's move because of an enemy is its place less its place by the
# cone alone (Crosshair.gap). Sky: nothing else is in the way.
# P19, the Lookout's lens mark (ToolMark) in the same frames: it shows while the Spyglass would work, it draws nothing
# within 24 px of the aim point, and it comes and goes over 0.15 s (alpha change a frame <= 1/9 at 60 fps).
const JUMP_MAX := 2.0 # px per frame (BRIEF item 2)
const EASE_MIN_S := 0.10 # a change of place takes this long to its last tenth (item 2)
const SIDES: Array[Vector2] = [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]
const LENS_CLEAR_PX := 24.0
const LENS_STEP := 1.0 / 9.0 + 0.001
const PAN_DEG := 12.0
const PAN_S := 1.6 # 15 degrees a second: a slow, careful correction

var p: Player
var foe: BaseCharacter
var cross: Crosshair
var spot := Vector3(0.0, 90.0, 0.0)
var foe_at := Vector3.ZERO
var aim_pt := Vector3.ZERO # what the view is pitched at: the place on the aim line, whether the enemy is there or not
var last := {}
var worst := 0.0
var dotless := 0
var looked := 0
var near_frames := 0
var framed := 0
var mark: ToolMark
var lens_was := 0.0
var lens_frame := 0 # the process frame of lens_was: an alpha change counts per drawn frame
var lens_step := 0.0
var lens_near := INF # the nearest drawn px to the aim point
var lens_on := 0 # frames with the mark fully there

func run() -> void:
	timeout_sec = 300.0
	root.size = Vector2i(1366, 768)
	await boot(5)
	p = player()
	Roles.state(p).set_role(Roles.def(&"lookout"))
	foe = team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)[0]
	cross = main_node.get_node("HUD").crosshair
	mark = root.find_children("ToolMark", "", true, false)[0]
	await sim_seconds(1.0)
	await freeze_ai()
	p.set_physics_process(true) # the player still aims
	p.force_mouse_focus = true # a headless engine cannot capture the cursor
	var held := str(p.current_weapon.get_meta(RoleBody.META_WORN, ""))
	check("the player is the Lookout with its rifle up and loaded", Roles.of(p).id == &"lookout" and held == RoleCombat.weapon_path(RoleCombat.TABLE[&"lookout"].primary) and p.current_weapon.current_ammo > 0, held)
	for zoom in [false, true]:
		if zoom:
			Input.action_press("aim")
		for metres: float in [20.0, 40.0, 60.0]:
			await _pan(zoom, metres)
			await _step(zoom, metres)
	Input.action_release("aim")
	await unboot()

## One frame with the player in the sky looking down -Z, turned `yaw` degrees, and the enemy where foe_at says
func _hold(yaw: float) -> void:
	place(p, spot, yaw)
	place(foe, foe_at, 180.0)
	var chest := aim_pt
	var cam := p.camera.global_position
	p.camera_pivot.rotation.x = atan2(chest.y - cam.y, Vector2(chest.x - cam.x, chest.z - cam.z).length())
	await frames(1)
	if not p.health_component.is_dead and cross.is_visible_in_tree():
		looked += 1
		dotless += 0 if cross.dot_drawn() else 1
	_lens()
	for dir in SIDES:
		var off := cross.tick_start(dir) - cross.gap
		framed += 1 if off > 0.0 else 0
		worst = maxf(worst, absf(off - float(last.get(dir, off))))
		last[dir] = off

## How much of the lens mark is drawn (a tree without an eased mark: all of it or nothing)
func _lens_alpha() -> float:
	return float(mark.get("lens_alpha")) if "lens_alpha" in mark else (1.0 if mark.mark == &"lens" else 0.0)

func _lens() -> void:
	var now := _lens_alpha()
	var drawn := maxi(1, Engine.get_process_frames() - lens_frame)
	lens_step = maxf(lens_step, absf(now - lens_was) / drawn)
	lens_was = now
	lens_frame = Engine.get_process_frames()
	lens_on += 1 if now >= 0.999 else 0
	if now > 0.0:
		for r: Rect2 in mark.drawn_rects():
			lens_near = minf(lens_near, cross.global_position.distance_to(cross.global_position.clamp(r.position, r.end)))

func _lens_reset() -> void:
	lens_step = 0.0
	lens_near = INF
	lens_on = 0

func _lens_checks(label: String, shows: bool) -> void:
	print("  lens %s: nearest px %.1f, worst alpha step %.3f a frame, %d frames fully on, alpha at the end %.2f" % [label, lens_near, lens_step, lens_on, lens_was])
	check("lens %s: the mark shows while the Spyglass would work (%d frames)" % [label, lens_on], lens_on >= 5 or not shows)
	check("lens %s: nothing within %.0f px of the aim point (%.1f)" % [label, LENS_CLEAR_PX, lens_near], lens_near >= LENS_CLEAR_PX)
	check("lens %s: alpha moves at most 1/9 a frame (%.3f)" % [label, lens_step], lens_step <= LENS_STEP)

func _settle(yaw: float) -> void:
	for i in 40:
		await _hold(yaw)
	_lens_reset()
	worst = 0.0
	dotless = 0
	looked = 0
	near_frames = 0
	framed = 0

## The turn that puts the aim on the enemy's chest
func _on() -> float:
	for i in 4:
		await _hold(p.rotation_degrees.y)
		var fwd := -p.camera.global_basis.z
		var to := foe_at + Vector3(0.0, 1.0, 0.0) - p.camera.global_position
		p.rotate_y(Vector2(fwd.x, fwd.z).angle_to(Vector2(to.x, to.z)) * -1.0)
	return p.rotation_degrees.y

func _aim_gap_px() -> float:
	return (p.camera.unproject_position(foe_at + Vector3(0.0, 1.0, 0.0)) - cross.global_position).length()

func _pan(zoom: bool, metres: float) -> void:
	foe_at = spot + Vector3(0.0, 0.0, -metres)
	aim_pt = foe_at + Vector3.UP
	var centre: float = await _on()
	await _settle(centre - PAN_DEG)
	var n := int(PAN_S / TICK)
	var path := []
	for i in n + 1:
		await _hold(centre - PAN_DEG + 2.0 * PAN_DEG * i / n)
		near_frames += 1 if _aim_gap_px() < 40.0 else 0
		path.append("%.0f" % (cross.tick_start(Vector2.RIGHT) - cross.gap))
	var label := "%s at %d m" % ["zoomed" if zoom else "hip", int(metres)]
	print("  pan %s: worst tick move %.1f px a frame, dot off in %d of %d frames, %d frames near the aim, aim blend %.2f fov %.1f gap %.1f, right tick %s" % [label, worst, dotless, looked,
		near_frames, p.camera_pivot.aim_blend, p.camera.fov, cross.gap, " ".join(path.slice(n / 2 - 14, n / 2 + 15))])
	check("pan %s: the aim passed over the enemy" % label, near_frames >= 5 and looked == n + 1 and is_equal_approx(p.camera_pivot.aim_blend, 1.0 if zoom else 0.0), "near %d looked %d of %d" % [near_frames, looked, n + 1])
	check("pan %s: no tick moves more than %.0f px in a frame because of the enemy (%.1f)" % [label, JUMP_MAX, worst], worst <= JUMP_MAX)
	_lens_checks("pan " + label, true)
	check("pan %s: the dot is drawn in every frame (%d of %d without)" % [label, dotless, looked], dotless == 0)

## The enemy stands far off to the side, steps out on the aim point, and is gone again
func _step(zoom: bool, metres: float) -> void:
	var on_at := spot + Vector3(0.0, 0.0, -metres)
	foe_at = on_at
	aim_pt = on_at + Vector3.UP
	var centre: float = await _on()
	foe_at = on_at + Vector3(60.0, 0.0, 0.0)
	var label := "%s at %d m" % ["zoomed" if zoom else "hip", int(metres)]
	for into in [true, false]:
		foe_at = on_at if into else on_at + Vector3(60.0, 0.0, 0.0)
		if into:
			foe_at = on_at + Vector3(60.0, 0.0, 0.0)
			await _settle(centre)
			foe_at = on_at
		else:
			worst = 0.0
			dotless = 0
			looked = 0
			_lens_reset()
		var from := {}
		for dir in SIDES:
			from[dir] = cross.tick_start(dir) - cross.gap
		var seen: Array = []
		for i in 45:
			await _hold(centre)
			var row := {}
			for dir in SIDES:
				row[dir] = cross.tick_start(dir) - cross.gap
			seen.append(row)
		var quickest := INF
		for dir in SIDES:
			var all: float = float(seen[-1][dir]) - float(from[dir])
			if absf(all) < 1.0:
				continue
			for i in seen.size():
				if absf(float(seen[i][dir]) - float(from[dir])) >= absf(all) * 0.9:
					quickest = minf(quickest, (i + 1) * TICK)
					break
		print("  step %s %s: worst %.1f px a frame, the quickest tick is there in %.3f s, dot off in %d of %d" % ["onto" if into else "off", label, worst, quickest, dotless, looked])
		check("step %s %s: a tick that moves takes %.2f s or more (%.3f) and at most %.0f px a frame (%.1f)" % ["onto" if into else "off", label, EASE_MIN_S, quickest, JUMP_MAX, worst],
			quickest >= EASE_MIN_S and worst <= JUMP_MAX)
		_lens_checks("step %s %s" % ["onto" if into else "off", label], into)
		check("lens step %s %s: the mark is %s at the end" % ["onto" if into else "off", label, "there" if into else "gone"], is_equal_approx(lens_was, 1.0 if into else 0.0), "alpha %.2f" % lens_was)
		check("step %s %s: the dot is drawn in every frame (%d of %d without)" % ["onto" if into else "off", label, dotless, looked], dotless == 0 and looked == 45)
