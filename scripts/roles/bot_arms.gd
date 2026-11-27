class_name BotArms
extends RefCounted
# How a bot handles its two weapons (feature botwire; GAME_DESIGN 5, D20 "The weapons" and "The sidearm rule"). BotBrain
# calls tick() each fight frame and fire() for each round (one line each):
#   pick  of its main weapon (slot 0) and its sidearm (slot 1) it draws the one with the faster EXPECTED kill at this
#         distance: the sheet's hits to kill divided by the chance a round hits under the bot's own aim error and the
#         weapon's cone ("A weapon pick by sheet TTK needs a hit-chance weight": at 35 m on low health the pistol
#         sheet-kills faster than the Long Rifle, then misses)
#   aim   a scoped weapon (zoom, an aimed cone much tighter than the hip's) past its hip range: aim in for the weapon's
#         aim time with fire held, then fire with the aimed cone (a bot Lookout hip-fired 3 deg: 0 damage at 25 m)
#   keg   a lobbed weapon is pitched for the aim point's flat distance (ArmsKeg.aim_dir_for_range), not fired level
# No dice: the pick and the aim follow from the sheets, the distance and the bot's difficulty sheet.
# A unit with no role (or a suite that pins the base body, RoleBody.neutral) keeps its drawn weapon.

## The torso a round must land in (metres, width x height): one hit box for every role (GAME_DESIGN 5)
const TORSO := Vector2(0.65, 0.8)
## An aimed cone at most this share of the hip cone is much tighter: worth the aim time (the Long Rifle: 0.08)
const ADS_TIGHT: float = 0.25
## A switch needs the other weapon's expected kill at most this share of the drawn one's (no flip-flop at a crossover)
const SWITCH_GAIN: float = 0.85
## Per-axis spread of a bot's aim error as a share of its radius: BotBrain.sample_aim_point clamps a cube sample to
## the ball; E[x^2] = (4 pi / 15) / 8 inside + (1/3) x (1 - pi / 6) on the sphere = 0.2635, sqrt = 0.513
const AIM_SIGMA: float = 0.513
## A bot's keg bursts this far from its target on average (aim error, a strafing target, the flight): its expected
## damage a keg is the blast's at this distance
const KEG_MISS_M: float = 1.5
## The pick is looked at this often (seconds; a weapon switch is not a per-frame thing)
const PICK_SECONDS: float = 0.5
## A suite pins a bot's weapon slot with this meta on the brain (the pick then leaves the drawn weapon alone)
const PIN_META := &"bot_arms_pin"
const STATE_META := &"bot_arms"

## One fight frame (after the brain's strafe and RoleBot.keep_range, before the fire block)
static func tick(brain: BotBrain, dist: float, delta: float) -> void:
	var unit := brain.bot_character
	var st := _state(brain)
	var frame := Engine.get_physics_frames()
	var target_id := brain.current_target.get_instance_id() if is_instance_valid(brain.current_target) else 0
	if frame - int(st.frame) > 2 or target_id != int(st.target):
		st.aim = 0.0 # a new fight: aim in again, look at the pick at once
		st.pick = 0.0
	st.frame = frame
	st.target = target_id
	st.pick -= delta
	if st.pick <= 0.0:
		st.pick = PICK_SECONDS
		if _pick(brain, dist):
			st.aim = 0.0
	var w := unit.current_weapon
	st.ads = false
	if w == null or not scoped(w.stats) or dist <= hip_range(w.stats):
		st.aim = 0.0
		return
	st.aim += delta
	st.ads = st.aim >= w.stats.aim_time_s
	if not st.ads:
		brain.burst_pause_timer = maxf(brain.burst_pause_timer, delta * 1.5) # fire held while the sight comes up

## One round at `aim_point` (BotBrain.sample_aim_point): the aimed cone when the bot aims in, a keg pitched for range
static func fire(brain: BotBrain, from_pos: Vector3, aim_point: Vector3) -> void:
	var unit := brain.bot_character
	var w := unit.current_weapon
	var dir := (aim_point - from_pos).normalized()
	if w and w.stats.lobbed:
		var to := aim_point - ArmsKeg.muzzle_of(w)
		dir = ArmsKeg.aim_dir_for_range(w.stats, to, Vector2(to.x, to.z).length())
	unit.fire_weapon(from_pos, dir, w.stats.ads_spread_scale if w and aiming(brain) else 1.0)

## Feature aimpitch: the pitch a bot's body draws (UnitState.META_PITCH, radians, + up), set every tick so a net client's
## puppet of the bot gets it in the snapshot: in a fight, the line from its eye to the target's aim point, or a lobbed
## weapon's pitch for that range (as fire() lobs it, without the aim error); 0 out of a fight. Drawn only: no rule reads
## a bot's META_PITCH, and it draws no random number (the seeded match's RNG stays where it was).
static func aim_pitch(brain: BotBrain) -> void:
	var unit := brain.bot_character
	var target := brain.current_target
	var pitch := 0.0
	if brain.current_state == BotBrain.State.COMBAT and is_instance_valid(target) and not target.health_component.is_dead:
		var aim := target.global_position + Vector3(0.0, target.aim_height, 0.0)
		var w := unit.current_weapon
		if w and w.stats.lobbed:
			var to := aim - ArmsKeg.muzzle_of(w)
			pitch = asin(clampf(ArmsKeg.aim_dir_for_range(w.stats, to, Vector2(to.x, to.z).length()).y, -1.0, 1.0))
		else:
			var eye := unit.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0)
			pitch = atan2(aim.y - eye.y, Vector2(aim.x - eye.x, aim.z - eye.z).length())
	unit.set_meta(UnitState.META_PITCH, pitch)

## Whether the bot has its sight up (a scoped weapon past its hip range, the aim time gone by)
static func aiming(brain: BotBrain) -> bool:
	return brain.has_meta(STATE_META) and bool((brain.get_meta(STATE_META) as Dictionary).ads)

static func scoped(s: WeaponStats) -> bool:
	return s.zoom > 1.0 and s.ads_spread_scale <= ADS_TIGHT

## Past this distance the hip cone's radius is wider than half a torso: aiming in pays
static func hip_range(s: WeaponStats) -> float:
	return TORSO.x * 0.5 / maxf(0.0001, tan(deg_to_rad(s.base_spread_deg)))

## Expected seconds from the first round to the kill of `hp` at `d` metres, for a bot with `aim_error` (its sheet's
## aim_error_radius): sheet hits to kill over the chance a round lands in the torso, the magazine's reloads, the aim
## time of a scoped weapon past its hip range. A keg: its blast at KEG_MISS_M, the flight; outside its band INF.
static func expected_ttk(s: WeaponStats, d: float, hp: float, aim_error: float) -> float:
	if s.lobbed:
		if d < s.min_range or d > s.max_range:
			return INF
		var per := ArmsKeg.blast_damage(s, KEG_MISS_M)
		if per <= 0.0:
			return INF
		var t := clampf((d - s.min_range) / maxf(0.01, s.max_range - s.min_range), 0.0, 1.0)
		return _pulls_time(s, ceilf(hp / per - 0.0001)) + lerpf(s.flight_s.x, s.flight_s.y, t)
	var dmg := s.damage_torso * ArmsRules.falloff(s, d)
	if dmg <= 0.0:
		return INF
	var ads := scoped(s) and d > hip_range(s)
	var cone := deg_to_rad(s.base_spread_deg) * (s.ads_spread_scale if ads else 1.0)
	# per-axis variance at the target: the aim error, and the cone (radius tan(u x cone), u uniform: E[r^2] / 2)
	var var_xy := pow(aim_error * AIM_SIGMA, 2.0) + pow(d * tan(cone), 2.0) / 6.0
	var pulls: float
	if s.pellets > 1:
		# pellets spread evenly over a disc of the pellet cone's half width: E[r^2] / 2 = R^2 / 4
		var half := deg_to_rad(s.pellet_cone_deg * 0.5)
		var per := s.pellets * hit_chance(var_xy + pow(d * tan(half), 2.0) / 4.0) * dmg
		if per <= 0.01:
			return INF
		pulls = hp / per
	else:
		pulls = ceilf(hp / dmg - 0.0001) / maxf(hit_chance(var_xy), 0.001)
	return _pulls_time(s, pulls) + (s.aim_time_s if ads else 0.0)

## The chance a round lands in the torso when it strays with this per-axis variance (a normal model of the spread)
static func hit_chance(var_xy: float) -> float:
	var k := sqrt(2.0 * maxf(var_xy, 0.000001))
	return _erf(TORSO.x * 0.5 / k) * _erf(TORSO.y * 0.5 / k)

## The weapon slot a bot with `aim_error` would draw against `hp` at `d` with slot `drawn` in its hand (the hysteresis
## keeps the drawn one unless the other is SWITCH_GAIN faster)
static func pick_slot(unit: BaseCharacter, d: float, hp: float, aim_error: float, drawn: int) -> int:
	if unit.weapons.size() < 2:
		return drawn
	var other := 1 - clampi(drawn, 0, 1)
	var keep := expected_ttk((unit.weapons[drawn] as WeaponBase).stats, d, hp, aim_error)
	var swap := expected_ttk((unit.weapons[other] as WeaponBase).stats, d, hp, aim_error)
	return other if swap < keep * SWITCH_GAIN else drawn

# Draws the faster weapon; true when it switched
static func _pick(brain: BotBrain, dist: float) -> bool:
	var unit := brain.bot_character
	if brain.has_meta(PIN_META):
		unit.switch_weapon(int(brain.get_meta(PIN_META)))
		return false
	if RoleBot._home(unit) == Vector2.ZERO or not is_instance_valid(brain.current_target) or unit.current_weapon == null:
		return false
	var hp: float = brain.current_target.health_component.current_hp
	var slot := pick_slot(unit, dist, hp, brain.difficulty.aim_error_radius, unit.current_weapon_index)
	if slot == unit.current_weapon_index:
		return false
	unit.switch_weapon(slot) # refused while the drawn weapon reloads: the next look tries again
	return unit.current_weapon_index == slot

static func _pulls_time(s: WeaponStats, pulls: float) -> float:
	var reloads := floorf(maxf(0.0, pulls - 1.0) / maxf(1.0, s.magazine_size))
	return maxf(0.0, pulls - 1.0) / s.fire_rate + reloads * s.reload_time

static func _state(brain: BotBrain) -> Dictionary:
	if not brain.has_meta(STATE_META):
		brain.set_meta(STATE_META, {"aim": 0.0, "ads": false, "pick": 0.0, "frame": -10, "target": 0})
	return brain.get_meta(STATE_META)

# Abramowitz and Stegun 7.1.26 (error under 1.5e-7)
static func _erf(x: float) -> float:
	var t := 1.0 / (1.0 + 0.3275911 * absf(x))
	var y := 1.0 - ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-x * x)
	return y if x >= 0.0 else -y
