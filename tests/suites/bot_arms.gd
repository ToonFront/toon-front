extends "res://tests/lib/test_case.gd"
# Feature botwire steps 3-5: a bot uses its role's two weapons the way the design means them (GAME_DESIGN 5, D20).
#   3  a bot Lookout aims its Long Rifle in past the hip range (3 deg from the hip, 0.24 deg aimed): it hits an idle
#      target at 25 m with most rounds (hip-fired it did 0 damage at 25 m in 3 s: intfix3's probe)
#   4  a bot Sapper pitches its keg for the target's distance (a level aim always lands at 20 m): it hurts a target at
#      12 m and at 30 m
#   5  a bot draws the weapon that kills faster under its own aim: a lone Boarder 22 m off closes in holding its fire
#      (see 7); a Lookout at 35 m keeps its rifle against a 12-HP target (the pistol's sheet kill is
#      faster there, its hit chance is not)
#   6  a bot crouches: a Lookout fighting with its rifle from its home band; any bot reloading behind a low wall that
#      hides its crouched chest (never in the open)
#   7  a Boarder closes in, alone or with a mate near, and holds its fire (the pistol too) while it runs in (D20 gate 6)
# Staged on a flat deck high over the map (no cover, no wall in the line of fire); only the tested bot thinks.

const DECK_Y := 60.0
const LINE_Z := -20.0
const PIN_META := &"bot_arms_pin" # BotArms.PIN_META, by name: the suite also runs (and fails) on a tree without BotArms
const LOOKOUT_DMG_BAR := 594.0 # D-23: base 660 in 18 s at 25 m, less 10 % (old bar: 8 rifle rounds)

var bot: BaseCharacter
var foe: BaseCharacter
var mate: BaseCharacter # a Blue unit, idle: placed behind the bot for the squad check, else left where it stood
var mate_home: Vector3
var brain: BotBrain
var sheet: BotDifficulty

func run() -> void:
	await boot(11)
	var squads := main_node.get_node_or_null("SquadCommand")
	if squads:
		squads.set_physics_process(false) # no commander re-orders the tested bot
	await freeze_ai()
	for c in characters():
		if bot == null and c.team == BaseCharacter.Team.BLUE and brain_of(c):
			bot = c
		elif mate == null and c.team == BaseCharacter.Team.BLUE:
			mate = c
		if foe == null and c.team == BaseCharacter.Team.RED:
			foe = c
	mate_home = mate.global_position
	brain = brain_of(bot)
	sheet = brain.difficulty.duplicate()
	sheet.cover_use = 0.0 # the fight is the test, not a run for cover at a dry magazine
	var deck := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(140.0, 1.0, 60.0)
	shape.shape = box
	deck.add_child(shape)
	main_node.add_child(deck)
	deck.global_position = Vector3(0.0, DECK_Y - 0.5, LINE_Z)

	# 3. the Lookout aims in at 25 m
	var r := await fight(&"lookout", 25.0, 18.0, 100000.0)
	var rifle: int = r.shots[0]
	var rate: float = r.hits / maxf(1.0, rifle)
	metric("bot_lookout_hit_rate_25m", rate)
	# D-23 (main, 12-03): the bar is damage, not rounds: the base Lookout did 660 in 18 s at 25 m (15 rounds, 12 hits,
	# GitHub run 20261203-112528); the bar is that minus 10 %. Old bar: >= 8 rifle rounds. plant=nofire must FAIL it.
	metric("bot_lookout_damage_25m_18s", r.damage)
	check("a bot Lookout deals 594 or more rifle damage to an idle target 25 m off in 18 s (base 660 less 10 %; old bar: 8 rounds)", r.damage >= LOOKOUT_DMG_BAR, "%.0f damage, %d rifle rounds, %d hits in 18 s (bar %.0f)" % [r.damage, rifle, r.hits, LOOKOUT_DMG_BAR])
	check("a bot Lookout lands 60 % or more of its rifle rounds at 25 m (it aims in)", rate >= 0.6, "%d of %d (%.0f %%)" % [r.hits, rifle, rate * 100.0])

	# 4. the Sapper's keg, pinned to the mortar, at 12 m and at 30 m
	for d: float in [12.0, 30.0]:
		r = await fight(&"sapper", d, 6.0, 100000.0, 0)
		check("a bot Sapper's kegs hurt an idle target %.0f m off within 6 s" % d, r.shots[0] > 0 and r.damage > 0.0, "%d kegs, %.0f damage" % [r.shots[0], r.damage])

	# 5. the pick: the Boarder at 22 m (past the blunderbuss's 20 m); the Lookout at 35 m on a 12-HP target
	r = await fight(&"boarder", 22.0, 4.0, 100000.0)
	check("a lone bot Boarder 22 m off closes in and fires its first round inside 12.5 m (no pistol fire on the way in)", r.first_slot >= 0 and r.first_dist <= 12.6, "first round from slot %d at %.1f m" % [r.first_slot, r.first_dist])
	# 7. with a mate 2.5 m behind it the Boarder runs in too, holding its fire (the pistol too) to its blunderbuss's
	#    reach (home 10 m x RoleBot.FIRE_REACH 1.25): it fights at home (D20 gate 6). No squad leash: it split no fight
	#    less than the band push did and made gate 6 a coin toss (feature botwire session 3)
	r = await fight(&"boarder", 22.0, 6.0, 100000.0, -1, true)
	check("a bot Boarder 22 m off with a mate near closes in and fires its first round inside 12.5 m", r.first_slot >= 0 and r.first_dist <= 12.6, "first round from slot %d at %.1f m" % [r.first_slot, r.first_dist])
	r = await fight(&"lookout", 35.0, 4.0, 12.0)
	check("a bot Lookout 35 m from a 12-HP target fires its rifle, not its pistol", r.first_slot == 0, "first round from slot %d at %.1f m" % [r.first_slot, r.first_dist])

	# 6. crouch: the Lookout holds its spot 35 m off and fires its rifle crouched (steady); a Cook reloading behind a
	#    1.0 m wall 1 m in front of it goes down (the wall hides its crouched chest), and in the open it stays up
	r = await fight(&"lookout", 35.0, 8.0, 100000.0)
	var down: float = r.fire_down / maxf(1.0, r.fire_frames)
	metric("bot_lookout_crouched_share_35m", down)
	check("a bot Lookout fighting with its rifle 35 m off is crouched in 80 % of its fight frames after its first round", r.shots[0] > 0 and r.fire_frames >= 240 and down >= 0.8, "%d rifle rounds; crouched %d of %d fight frames; up: %s; %d frames out of the fight" % [r.shots[0], r.fire_down, r.fire_frames, str(r.up), r.off_fight])
	var wall := StaticBody3D.new()
	var wall_shape := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(0.3, 1.0, 24.0)
	wall_shape.shape = wall_box
	wall.add_child(wall_shape)
	main_node.add_child(wall)
	wall.global_position = Vector3(-6.0 + 1.0, DECK_Y + 0.5, LINE_Z) # the Cook stands at x -6 (12 m apart)
	r = await fight(&"cook", 12.0, 9.0, 100000.0)
	wall.queue_free()
	check("a bot Cook reloading behind a 1.0 m wall 1 m in front of it crouches", r.reload_frames > 30 and r.reload_down >= 0.6 * r.reload_frames, "crouched %d of %d reload frames" % [r.reload_down, r.reload_frames])
	await frames(2)
	r = await fight(&"cook", 12.0, 9.0, 100000.0)
	check("a bot Cook reloading in the open stays up", r.reload_frames > 30 and r.reload_down == 0, "crouched %d of %d reload frames" % [r.reload_down, r.reload_frames])
	if squads:
		squads.set_physics_process(true)

## The bot as `role` against the idle foe `d` metres off for `seconds` (or to the foe's death). `pin` >= 0 holds that
## weapon slot. Returns {shots: [slot 0, slot 1], hits, damage, first_slot, first_dist, fire_frames, fire_down, up,
## off_fight, reload_frames, reload_down} (fight frames after the first round, frames after it out of the fight, frames
## with the drawn weapon reloading; "down": crouched).
func fight(role: StringName, d: float, seconds: float, foe_hp: float, pin: int = -1, with_mate: bool = false) -> Dictionary:
	Roles.assign(bot, role).tool_cooldown = 1000.0 # no sandbag wall or spyglass in the line of fire: the weapon is the test
	RoleBody.apply(bot, role)
	for w: WeaponBase in bot.weapons:
		w.is_reloading = false
		w.current_ammo = w.stats.magazine_size
	bot.switch_weapon(0)
	bot.health_component.reset()
	foe.health_component.max_hp = foe_hp
	foe.health_component.reset()
	var a := Vector3(-d * 0.5, DECK_Y + 0.05, LINE_Z)
	var b := Vector3(d * 0.5, DECK_Y + 0.05, LINE_Z)
	place(bot, a, rad_to_deg(yaw_towards(a, b)))
	place(foe, b, rad_to_deg(yaw_towards(b, a)))
	place(mate, a + Vector3(-2.5, 0.0, 0.0) if with_mate else mate_home, 0.0) # idle, behind the bot or back on the map
	brain.reset()
	brain.order = null
	brain.difficulty = sheet
	if pin >= 0:
		brain.set_meta(PIN_META, pin)
	elif brain.has_meta(PIN_META):
		brain.remove_meta(PIN_META)
	var out := {"shots": [0, 0], "hits": 0, "damage": 0.0, "first_slot": -1, "first_dist": 0.0,
		"fire_frames": 0, "fire_down": 0, "reload_frames": 0, "reload_down": 0, "up": {}, "off_fight": 0}
	var on_shot := []
	for i in mini(2, bot.weapons.size()):
		var slot := i
		var f := func(_blazing: bool) -> void:
			out.shots[slot] += 1
			if out.first_slot < 0:
				out.first_slot = slot
				out.first_dist = bot.global_position.distance_to(foe.global_position)
		(bot.weapons[i] as WeaponBase).shot_fired.connect(f)
		on_shot.append(f)
	var on_hit := func(amount: float, _head: bool, who: Node) -> void:
		if who == bot:
			out.hits += 1
			out.damage += amount
	foe.health_component.damage_taken.connect(on_hit)
	bot.set_physics_process(true)
	brain.set_physics_process(true)
	for i in int(seconds * 60.0):
		await physics_frame
		if foe.health_component.is_dead:
			break
		if role == &"lookout" and arg("plant", "") == "nofire":
			(bot.weapons[0] as WeaponBase).fire_cooldown = 1.0 # planted fault: a Lookout that never fires its rifle
		var down: bool = bot.get("crouching") == true # feature moves' flag, by name
		if out.first_slot >= 0 and brain.current_state != BotBrain.State.COMBAT:
			out.off_fight += 1 # the brain left the fight (printed: the crouch rule is for a bot in a fight)
		elif out.first_slot >= 0:
			out.fire_frames += 1
			out.fire_down += int(down)
			if not down: # why it stands in the fight: printed with the check
				var why := ("reload" if bot.current_weapon and bot.current_weapon.is_reloading else "fire") + " slot %d" % bot.current_weapon_index
				out.up[why] = int(out.up.get(why, 0)) + 1
		if bot.current_weapon and bot.current_weapon.is_reloading:
			out.reload_frames += 1
			out.reload_down += int(down)
	await frames(90) # a keg in flight lands
	bot.set_physics_process(false)
	brain.set_physics_process(false)
	for i in on_shot.size():
		(bot.weapons[i] as WeaponBase).shot_fired.disconnect(on_shot[i])
	foe.health_component.damage_taken.disconnect(on_hit)
	return out
