extends "res://tests/lib/test_case.gd"
# CapturePoint against PRD section 4.3: zone size, capture speed, acceleration, contest, ownership flips.

var owners_seen: Array = []

# Everyone stops thinking and parks at their base; the flags keep processing
func park_units() -> void:
	for c in characters():
		c.set_physics_process(false)
		var brain := brain_of(c)
		if brain:
			brain.set_physics_process(false)
		var side := -1.0 if c.team == BaseCharacter.Team.BLUE else 1.0
		place(c, Vector3(side * 50.0, 1.0, -28.0 + randf() * 50.0))
		if c.has_node("RoleState"): c.get_node("RoleState").free() # the PRD's times are for a unit with no role passive (the Boarder's: tests/suites/roles.gd)
	await frames(3)

func enter(units: Array, f: CapturePoint, dist: float = 1.5) -> void:
	for i in units.size():
		place(units[i], f.global_position + Vector3(dist + i * 0.3, 0.6, 0.0))
	await frames(3)

func leave(units: Array) -> void:
	for u in units:
		place(u, Vector3(u.global_position.x, u.global_position.y, 30.0))
	await frames(3)

func reset_flag(f: CapturePoint) -> void:
	f.current_owner = CapturePoint.OwnerTeam.NEUTRAL
	f.capture_progress = 0.0
	f.blue_occupants.clear()
	f.red_occupants.clear()

# Frames until the flag is owned by `who`, or -1
func frames_to_own(f: CapturePoint, who: CapturePoint.OwnerTeam, limit: int = 1500) -> int:
	for i in limit:
		if f.current_owner == who:
			return i
		await physics_frame
	return -1

func run() -> void:
	await boot(3)
	var alpha := flag("alpha")
	var bravo := flag("bravo")
	var charlie := flag("charlie")
	var blues: Array = team_units(BaseCharacter.Team.BLUE)
	var reds: Array = team_units(BaseCharacter.Team.RED)
	await park_units()

	check("three capture points: alpha, bravo, charlie", alpha != null and bravo != null and charlie != null and flags().size() == 3)
	var shape: CylinderShape3D = alpha.get_node("Area3D/CollisionShape3D").shape
	check("zone is a 7.5 m radius, 4.0 m high cylinder (PRD 4.3)", shape.radius == 7.5 and shape.height == 4.0)
	check("zone only watches the two team layers (2|4) and sits on layer 16", alpha.area.collision_mask == 6 and alpha.area.collision_layer == 16)
	check("all flags start neutral at 0 progress", flags().all(func(f): return f.current_owner == CapturePoint.OwnerTeam.NEUTRAL and f.capture_progress == 0.0))

	# --- zone edge ---
	await enter([blues[0]], alpha, 7.0)
	check("a unit 7 m from the pole is inside the zone", alpha.blue_occupants.has(blues[0]))
	await leave([blues[0]])
	check("leaving the zone removes it from the occupants", alpha.blue_occupants.is_empty())
	await enter([blues[0]], alpha, 8.0)
	check("a unit 8 m from the pole is outside the zone", alpha.blue_occupants.is_empty())
	await leave([blues[0]])
	reset_flag(alpha)

	# --- capture speed: 1, 2, 3, 4 units ---
	var expected := {1: 8.0, 2: 6.4, 3: 5.3333, 4: 5.3333}
	for n in [1, 2, 3, 4]:
		reset_flag(alpha)
		await enter(blues.slice(0, n), alpha)
		var count_ok: bool = alpha.blue_occupants.size() == n
		var f := await frames_to_own(alpha, CapturePoint.OwnerTeam.BLUE)
		metric("capture_seconds_blue_%d_units" % n, f / 60.0)
		check("%d blue unit(s) take %.2f s to capture a neutral flag (PRD: +25%% per mate, capped at 3)" % [n, expected[n]],
			count_ok and absf(f / 60.0 - expected[n]) < 0.1, "%.2f s, %d inside" % [f / 60.0, alpha.blue_occupants.size()])
		check("captured progress is exactly +100", alpha.capture_progress == 100.0)
		await leave(blues.slice(0, n))

	# --- red mirrors blue ---
	reset_flag(bravo)
	await enter([reds[0]], bravo)
	var rf := await frames_to_own(bravo, CapturePoint.OwnerTeam.RED)
	near("one red unit captures a neutral flag in 8 s", rf / 60.0, 8.0, 0.1, " s")
	check("red capture ends at progress -100", bravo.capture_progress == -100.0)
	await leave([reds[0]])

	# --- contest: both teams inside freezes progress ---
	reset_flag(charlie)
	await enter([blues[0]], charlie)
	await sim_seconds(3.0)
	await enter([blues[0], reds[0]], charlie)
	var frozen: float = charlie.capture_progress
	await sim_seconds(3.0)
	check("contested: flag reports contested and progress does not move", charlie.is_contested and absf(charlie.capture_progress - frozen) < 0.01 and charlie.current_owner == CapturePoint.OwnerTeam.NEUTRAL, "was %.1f now %.1f" % [frozen, charlie.capture_progress])
	check("contested flag cloth is amber", charlie.flag_material.albedo_color.is_equal_approx(Color(1.0, 0.8, 0.1)))
	await leave([reds[0]])
	await sim_seconds(1.0)
	check("when the enemy leaves, the capture resumes", not charlie.is_contested and charlie.capture_progress > frozen)
	await leave([blues[0]])

	# --- dead units do not capture ---
	reset_flag(alpha)
	await enter([blues[1]], alpha)
	blues[1].health_component.take_damage(1000.0, false, null)
	await sim_seconds(2.0)
	check("a dead unit inside the zone does not advance the capture", absf(alpha.capture_progress) < 0.5, "%.2f" % alpha.capture_progress)
	blues[1].health_component.reset()
	blues[1].collision_layer = 2
	await leave([blues[1]])

	# --- ownership flips and signals: blue holds it, red takes it back ---
	reset_flag(bravo)
	owners_seen.clear()
	bravo.ownership_changed.connect(func(n, o): owners_seen.append([n, o]))
	await enter([blues[2]], bravo)
	await frames_to_own(bravo, CapturePoint.OwnerTeam.BLUE)
	await leave([blues[2]])
	check("capture announces (BLUE, NEUTRAL) exactly once", owners_seen.size() == 1 and owners_seen[0] == [CapturePoint.OwnerTeam.BLUE, CapturePoint.OwnerTeam.NEUTRAL], str(owners_seen))
	await enter([reds[1]], bravo)
	var to_neutral := await frames_to_own(bravo, CapturePoint.OwnerTeam.NEUTRAL)
	var to_red := await frames_to_own(bravo, CapturePoint.OwnerTeam.RED)
	metric("flip_enemy_flag_to_neutral_seconds", to_neutral / 60.0)
	metric("flip_enemy_flag_to_owned_seconds", (to_neutral + to_red) / 60.0)
	check("taking an enemy flag goes through neutral: owner stays BLUE until progress crosses 0 (BF-style, 8 s)", absf(to_neutral / 60.0 - 8.0) < 0.2, "%.2f s" % (to_neutral / 60.0))
	check("then red needs another 8 s to own it", absf(to_red / 60.0 - 8.0) < 0.2, "%.2f s" % (to_red / 60.0))
	check("ownership signals: BLUE, then NEUTRAL, then RED", owners_seen.size() == 3 and owners_seen[1][0] == CapturePoint.OwnerTeam.NEUTRAL and owners_seen[2][0] == CapturePoint.OwnerTeam.RED, str(owners_seen))
	await leave([reds[1]])

	# --- visuals follow progress ---
	reset_flag(alpha)
	alpha.capture_progress = 50.0
	await frames(2)
	near("flag cloth is half-way up at 50% (4.5 m)", alpha.flag_mesh.position.y, 4.5, 0.01)
	alpha.capture_progress = 100.0
	alpha.current_owner = CapturePoint.OwnerTeam.BLUE
	await frames(2)
	check("owned by blue: cloth at 7 m and blue", absf(alpha.flag_mesh.position.y - 7.0) < 0.01 and alpha.flag_material.albedo_color.is_equal_approx(Color(0.15, 0.35, 0.85)))
	alpha.capture_progress = -100.0
	alpha.current_owner = CapturePoint.OwnerTeam.RED
	await frames(2)
	check("owned by red: cloth at 7 m and red", absf(alpha.flag_mesh.position.y - 7.0) < 0.01 and alpha.flag_material.albedo_color.is_equal_approx(Color(0.85, 0.15, 0.15)))
	reset_flag(alpha)
	await frames(2)
	check("neutral: cloth at 2 m and grey", absf(alpha.flag_mesh.position.y - 2.0) < 0.01 and alpha.flag_material.albedo_color.is_equal_approx(Color(0.7, 0.7, 0.7)))
	check("each flag owns its own cloth material (no shared resource)", alpha.flag_material != bravo.flag_material and bravo.flag_material != charlie.flag_material)

	# --- the same unit entering twice is counted once ---
	reset_flag(alpha)
	alpha._on_body_entered(blues[0])
	alpha._on_body_entered(blues[0])
	check("duplicate body_entered does not double-count a unit", alpha.blue_occupants.count(blues[0]) == 1)
	alpha._on_body_exited(blues[0])
