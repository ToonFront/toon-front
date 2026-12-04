extends "res://tests/suites/sim_match.gd"
# Lane coverline C-13 (b) and (c): sim_match with the rounds' ends counted. Every round a unit fires (shot_resolved):
# was the shooter crouched, did the round end on the world within NEAR_M of its gun point (a round into its own cover),
# did it end on the map's sandbags (scenes/hero_props/sandbags.tscn, through ShotSkin.owner_of) or a Sapper's wall.
# One line at the end: C13 {json}. The arms are user args: crouch_gun=0 (the old gun point), crouch_gun_bot=0.
#   godot --headless --fixed-fps 60 --path . --script tests/suites/sim_crouch_gun.gd -- map=cove seed=1 scenario=bots

const NEAR_M: float = 2.0
const BAGS := "hero_props/sandbags.tscn"

var c13 := {"rounds": 0, "crouched": 0, "world": 0, "near": 0, "crouched_near": 0, "bags": 0, "crouched_bags": 0, "sapper": 0, "char": 0}

func run() -> void:
	await super.run()
	var minutes := maxf(0.1, gm_minutes())
	c13["minutes"] = minutes
	c13["kills"] = kills[0] + kills[1]
	c13["hits"] = hit_n[0] + hit_n[1]
	c13["crouch_gun"] = CrouchGun.enabled
	c13["bot_rule"] = CrouchGun.bot_rule
	print("C13 " + JSON.stringify(c13))

func gm_minutes() -> float:
	return now() / 60.0

func _instrument(u: BaseCharacter) -> void:
	super._instrument(u)
	for w: WeaponBase in u.weapons:
		w.shot_resolved.connect(func(_from: Vector3, to: Vector3, normal: Vector3, surface: int, _blazing: bool) -> void:
			_count(u, to, normal, surface))

func _count(u: BaseCharacter, to: Vector3, normal: Vector3, surface: int) -> void:
	var down := Crouch.amount_of(u) > 0.0
	c13.rounds += 1
	c13.crouched += int(down)
	if surface == WeaponBase.Surface.CHARACTER:
		c13.char += 1
		return
	if surface != WeaponBase.Surface.WORLD:
		return
	c13.world += 1
	var near := ShotLine.gun_point(u).distance_to(to) <= NEAR_M
	c13.near += int(near)
	c13.crouched_near += int(near and down)
	var q := PhysicsRayQueryParameters3D.create(to + normal * 0.05, to - normal * 0.05, ShotLine.ENV_MASK)
	var hit := u.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	var owner := ShotSkin.owner_of(hit.collider)
	if owner is Sandbags:
		c13.sapper += 1
	elif owner is Node and String((owner as Node).scene_file_path).ends_with(BAGS):
		c13.bags += 1
		c13.crouched_bags += int(down)
