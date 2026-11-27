class_name TouchAutoFire
extends RefCounted
# Auto-fire on touch (GAME_DESIGN 7.5: "auto-fire an option on touch, out of ranked"; D21, feature touch 2026-11-23).
# A setting, on by default, that acts only while a touch screen is in use (Player.touch.active): a pointer never has
# it. The trigger is held while the crosshair's ray, the query a round makes (walls and hit boxes along the weapon's
# reach, then the gun's own line, ShotLine.through_gun), first meets a live enemy's hit box. No cone: a crosshair
# beside the enemy fires nothing. A team-mate in front stops it (a round would pass through them, but a gun that fires
# while the crosshair sits on a friend reads as a bug). The weapon fires by its own rules (fire rate, magazine): a
# semi-automatic weapon gets a press each tick it is held, so it fires as soon as it is ready. The player's own fire
# button works beside it. Out of ranked: there is no ranked play yet; whoever builds it turns this off there.

const SECTION := "touch"
## Default on (2026-11-23: touch now plays touch, and a new touch player should not fight the trigger)
const DEFAULT := true

static var enabled: bool = DEFAULT

static func load_from_disk() -> void:
	var config := ConfigFile.new()
	if GameSettings.config_path == "" or config.load(GameSettings.config_path) != OK:
		return
	enabled = bool(config.get_value(SECTION, "auto_fire", enabled))

## Saved at once, into its own section of the settings file (every other section stays as it was)
static func set_enabled(on: bool) -> void:
	enabled = on
	if GameSettings.config_path == "":
		return
	var config := ConfigFile.new()
	config.load(GameSettings.config_path) # a missing file is fine: it is made
	config.set_value(SECTION, "auto_fire", enabled)
	config.save(GameSettings.config_path)

## The trigger auto-fire holds for `p` this tick
static func held(p: Player) -> bool:
	return enabled and p.touch.active and on_target(p)

## True while the crosshair's ray, with nothing in between, first meets a live enemy's hit box inside the weapon's reach
static func on_target(p: Player) -> bool:
	var w := p.current_weapon
	if w == null or p.health_component.is_dead or not p.is_inside_tree():
		return false
	var ray := p.camera_pivot.aim_ray(p.global_position + Vector3(0.0, p.aim_height, 0.0))
	var reach: Vector3 = ray[0] + ray[1] * w.stats.max_range
	var query := PhysicsRayQueryParameters3D.create(ray[0], reach, WeaponBase.RAY_MASK)
	var skip: Array[RID] = []
	for node in p.get_tree().get_nodes_in_group("characters"):
		var c := node as BaseCharacter
		if c and (c == p or c.health_component.is_dead):
			skip.append_array(c.hit_box_rids)
	query.exclude = skip # unlike a round, a team-mate's boxes are not skipped: a friend in front stops it
	query.collide_with_areas = true
	query.collide_with_bodies = true
	var hit: Dictionary = w.ray_resolver.call(query, p) if w.ray_resolver.is_valid() else p.get_world_3d().direct_space_state.intersect_ray(query)
	hit = ShotLine.through_gun(p, hit, reach) # R1: a wall on the gun's line takes the round, so it holds fire too
	var box := hit.get("collider") as HitBox
	var foe := box.character as BaseCharacter if box else null
	return foe != null and foe.team != p.team and not foe.health_component.is_dead
