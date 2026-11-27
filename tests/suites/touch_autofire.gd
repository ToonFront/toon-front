extends "res://tests/lib/test_case.gd"
# Auto-fire on touch (GAME_DESIGN 7.5: "auto-fire an option on touch, out of ranked"; feature touch, 2026-11-23). A
# setting, on by default, acting only while touch is in use: the trigger is held while the crosshair's ray, a round's
# own hit test, first meets a live enemy's hit box (scripts/touch_auto_fire.gd). The checks: the first round leaves
# within one tick of the crosshair reaching the enemy's chest; never on a team-mate, through a wall, beside the box,
# on the pointer or with the setting off (and then the fire button works as before). The class is reached by path, so
# the suite runs, and fails line by line, on a build without it. The player's ticks are run by hand, one at a time.

const LIFT := Vector3(0.0, 60.0, 0.0) # a staged range in open sky
const PATH := "res://scripts/touch_auto_fire.gd"

var AF = null
var p: Player = null
var space: PhysicsDirectSpaceState3D = null

func unit(stage: Node, team: BaseCharacter.Team, at: Vector3, yaw: float) -> Player:
	var u := (load("res://scenes/characters/player.tscn") as PackedScene).instantiate() as Player
	u.team = team
	u.add_to_group("characters")
	stage.add_child(u)
	u.set_physics_process(false)
	place(u, at, rad_to_deg(yaw))
	return u

func add_box(parent: Node, centre: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	parent.add_child(body)
	body.global_position = centre
	return body

# Turns the player's view until the crosshair ray passes through `point` (the camera sits over a shoulder: iterate)
func aim(point: Vector3) -> void:
	for i in 5:
		var cam := p.camera.global_position
		p.rotation.y = yaw_towards(cam, point)
		p.camera_pivot.rotation.x = atan2(point.y - cam.y, Vector2(point.x - cam.x, point.z - cam.z).length())
		await frames(1)

# What the crosshair's ray meets first (the world and every hit box but the player's own), independent of the code
func crosshair_meets() -> Object:
	var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	var q := PhysicsRayQueryParameters3D.create(ray[0], ray[0] + ray[1] * 100.0, 1 | 8)
	q.exclude = p.hit_box_rids
	q.collide_with_areas = true
	return space.intersect_ray(q).get("collider")

func torso(u: BaseCharacter) -> Node:
	return u.get_node("HitBoxes/TorsoHitBox")

# Runs the player's own ticks; returns the rounds it fired
func ticks(n: int) -> int:
	var before := p.current_weapon.current_ammo
	var fired := 0
	for k in n:
		p._physics_process(TICK)
		fired += maxi(0, before - p.current_weapon.current_ammo)
		before = p.current_weapon.current_ammo
		await frames(1)
	return fired

func fresh() -> void:
	p.touch.release_all()
	p.touch.active = true
	for w in p.weapons:
		w.reset_state()

func run() -> void:
	timeout_sec = 300.0
	base_bodies() # D20: the base body and its SMG and pistol
	AF = load(PATH) if ResourceLoader.exists(PATH) else null
	check("scripts/touch_auto_fire.gd is there (TouchAutoFire)", AF != null)
	check("auto-fire is a setting, on by default (2026-11-23: touch plays touch)", AF != null and AF.DEFAULT and AF.enabled)
	var stage := Node3D.new()
	root.add_child(stage)
	add_box(stage, LIFT + Vector3(0, -0.5, 0), Vector3(80, 1, 80))
	var base := LIFT + Vector3(0, 0.05, 0)
	p = unit(stage, BaseCharacter.Team.BLUE, base, 0.0) # faces -Z
	var foe := unit(stage, BaseCharacter.Team.RED, base + Vector3(0, 0, -10), PI)
	var mate := unit(stage, BaseCharacter.Team.BLUE, base + Vector3(20, 0, 0), PI)
	await frames(10)
	for u: BaseCharacter in [p, foe, mate]:
		LifeRules.of(u).end_guard(&"time") # no spawn protection: its hit boxes would be off
		for w in u.weapons:
			if w.has_node("FX"):
				(w.get_node("FX") as WeaponFX).enabled = false
	await frames(2)
	space = root.get_world_3d().direct_space_state

	# 1. the first round leaves within one tick of the crosshair reaching the chest. The thumb's drag lands between
	# ticks, as an input event does; the view starts 6 deg to the left and comes back 0.4 deg a tick
	fresh()
	await aim(body_point(foe))
	check("setup: the crosshair, aimed at the enemy's chest point, meets its chest box", crosshair_meets() == torso(foe))
	p.look(deg_to_rad(6.0), 0.0)
	await frames(1)
	var reached := -1
	var first := -1
	for k in 40:
		if k > 0:
			p.look(deg_to_rad(-0.4), 0.0)
		if reached < 0 and crosshair_meets() == torso(foe):
			reached = k
		if await ticks(1) > 0 and first < 0:
			first = k
	check("auto-fire on: the first round leaves within one tick of the crosshair reaching the enemy's chest box (and not before)",
		reached >= 0 and first >= reached and first - reached <= 1, "chest reached at tick %d, first round at tick %d" % [reached, first])

	# 2. not a wider cone: 3 deg beside the chest (0.5 m at 10 m, off every hit box)
	fresh()
	await aim(body_point(foe))
	p.look(deg_to_rad(3.0), 0.0)
	await frames(1)
	var beside := crosshair_meets()
	var fired := await ticks(30)
	check("auto-fire on: the crosshair 3 deg beside the enemy's chest (off its hit boxes) fires nothing in 0.5 s", not beside is HitBox and fired == 0, "meets %s, %d rounds" % [beside, fired])

	# 3. never on a team-mate, even with an enemy right behind (a round passes through a team-mate)
	place(mate, base + Vector3(0, 0, -6), PI)
	await frames(2)
	fresh()
	await aim(body_point(mate))
	var on_mate := crosshair_meets() == torso(mate)
	fired = await ticks(30)
	check("auto-fire on: the crosshair on a team-mate's chest, an enemy behind it, fires nothing in 0.5 s", on_mate and fired == 0, "on the mate %s, %d rounds" % [on_mate, fired])
	place(mate, base + Vector3(20, 0, 0), PI)

	# 4. never through a wall
	var wall := add_box(stage, base + Vector3(0, 1.0, -5), Vector3(3, 3, 0.3))
	await frames(2)
	fresh()
	await aim(body_point(foe))
	var on_wall := crosshair_meets() == wall
	fired = await ticks(30)
	check("auto-fire on: the crosshair on an enemy's chest behind a wall fires nothing in 0.5 s", on_wall and fired == 0, "meets the wall %s, %d rounds" % [on_wall, fired])
	wall.free()
	await frames(2)

	# 5. off = no change: the setting off, and the pointer (touch not in use)
	fresh()
	await aim(body_point(foe))
	if AF:
		AF.enabled = false
	fired = await ticks(30)
	p.touch.fire_held = true
	var by_hand := await ticks(1)
	p.touch.fire_held = false
	check("auto-fire off: the crosshair on the enemy's chest fires nothing in 0.5 s, and the fire button still fires", fired == 0 and by_hand == 1, "%d rounds, %d by the button" % [fired, by_hand])
	if AF:
		AF.enabled = true
	fresh()
	p.touch.active = false
	fired = await ticks(30)
	check("the pointer (touch not in use) never auto-fires: the crosshair on the enemy's chest fires nothing in 0.5 s", fired == 0, "%d rounds" % fired)

	# 6. a semi-automatic weapon fires as soon as it is ready: its fire rate, on the chest for 1 s
	fresh()
	var pistol := -1
	for i in p.weapons.size():
		if not p.weapons[i].stats.is_automatic and not p.weapons[i].stats.lobbed:
			pistol = i
	if pistol < 0:
		check("setup: the base body carries a semi-automatic weapon", false)
	else:
		p.switch_weapon(pistol)
		await aim(body_point(foe) + Vector3(0, 3, 0)) # off the enemy while it is drawn
		await ticks(60)
		p.current_weapon.reset_state()
		await aim(body_point(foe))
		fired = await ticks(60)
		var rate: float = p.current_weapon.stats.fire_rate
		check("auto-fire on: a semi-automatic weapon fires as soon as it is ready (%.1f rounds/s): %d-%d rounds on the chest in 1 s" % [rate, floori(rate), ceili(rate)],
			fired >= floori(rate) and fired <= ceili(rate), "%d rounds" % fired)
		p.switch_weapon(0)

	# 7. the setting is kept
	if AF:
		GameSettings.config_path = "user://touch_autofire_check_%d.cfg" % OS.get_process_id()
		AF.set_enabled(false)
		AF.enabled = true
		AF.load_from_disk()
		check("the auto-fire setting is saved and read back from the settings file", not AF.enabled)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(GameSettings.config_path))
		GameSettings.config_path = ""
		AF.enabled = AF.DEFAULT
	stage.queue_free()
	await frames(2)
