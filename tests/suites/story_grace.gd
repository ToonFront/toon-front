extends "res://tests/lib/net_case.gd"
# The newcomer grace (lane story; main's ruling 2026-11-27): in the beginner room enemy bots rank the human player
# behind their other targets until the player's first kill or BeginnerRoom.GRACE_SECONDS of match time.
#   the weight     the room gives the player BeginnerRoom.GRACE_WEIGHT; every other unit reads 1.0; outside the room
#                  nobody has one
#   the choice     a Deckhand that sees the player 8 m away and a mate 14 m away shoots the mate; the same bot with
#                  the weight at 1.0 shoots the player (the precondition: both are seen, the player is nearer); it
#                  shoots the player when the mate is gone, and when the player has hurt it
#   the end        the player's first kill sets the weight back to 1.0 at once; without a kill the clock does
#   the damage     no assist (main's ruling 2026-11-27): each of the player's weapons does its own damage while the
#                  grace lasts and after it, the same as a mate's weapon of its kind

const SEED := 4107
const SPOT := Vector3(-10.0, 0.0, -25.0) # open ground on the first map (tests/suites/ai_bots.gd fights here)
const PARK := Vector3(55.0, 0.0, 30.0)

func _room(on: bool) -> void:
	FrontProfile.use_memory()
	FrontDoor.joined_via = ""
	FrontDoor.room = "beginner" if on else ""
	NetBoot.options["flyin"] = "0"
	MapRegistry.select(MapRegistry.ids()[0])

func _make_invulnerable(c: BaseCharacter) -> void:
	c.health_component.max_hp = 1.0e6
	c.health_component.current_hp = 1.0e6

func run() -> void:
	net_setup("story-grace")
	await _choice()
	await _clock()
	await _outside()
	FrontDoor.room = ""
	NetBoot.options.erase("flyin")
	check_logs_clean()

func _choice() -> void:
	_room(true)
	await boot(SEED)
	await frames(2) # BeginnerRoom._deckhands is deferred
	var room := main_node.get_node_or_null("BeginnerRoom") as BeginnerRoom
	var p := player()
	if not check("room: the beginner room is up with the player in it", room != null and p != null):
		await unboot()
		return
	freeze_ai()
	var mate: BaseCharacter = team_units(BaseCharacter.Team.BLUE).filter(func(c: BaseCharacter) -> bool: return not c is Player)[0]
	var reds: Array = team_units(BaseCharacter.Team.RED)
	var bot: BaseCharacter = reds[0]
	var prey: BaseCharacter = reds[1]
	check("room: the player carries the grace weight %.2f, a mate and an enemy read 1.0 (the room's newcomer is the player)" % BeginnerRoom.GRACE_WEIGHT,
		BeginnerRoom.GRACE_WEIGHT < 1.0 and TargetWeight.of(p) == BeginnerRoom.GRACE_WEIGHT and TargetWeight.of(mate) == 1.0 and TargetWeight.of(bot) == 1.0 and room.newcomer == p,
		"player %.2f, mate %.2f" % [TargetWeight.of(p), TargetWeight.of(mate)])
	var during: Array = p.weapons.map(func(w: WeaponBase) -> float: return w.stats.damage_torso)
	var mate_damage := mate.current_weapon.stats.damage_torso
	var i := 0
	for c: BaseCharacter in characters():
		_make_invulnerable(c)
		place(c, PARK + Vector3(4.0 * (i % 4), 0.0, 4.0 * (i / 4)))
		i += 1
	var brain := brain_of(bot)
	brain.reset()
	brain.set_physics_process(false)
	place(bot, SPOT, -90.0) # faces east
	place(p, SPOT + Vector3(8.0, 0.0, 0.0))
	place(mate, SPOT + Vector3(14.0, 0.0, 1.5))
	await frames(2)
	TargetWeight.set_for(p, 1.0)
	var plain := brain.pick_target()
	TargetWeight.set_for(p, BeginnerRoom.GRACE_WEIGHT)
	var graced := brain.pick_target()
	check("choice: with the weight at 1.0 the Deckhand picks the player, 8 m away, before the mate at 14 m (the precondition: the old choice)", plain == p,
		"picked %s" % (str(plain.character_name) if plain else "nobody"))
	check("choice: with the grace on it picks the mate behind the player", plain == p and graced == mate, "picked %s" % (str(graced.character_name) if graced else "nobody"))
	place(mate, PARK)
	await frames(2)
	check("choice: with the mate gone it shoots the player (the only enemy it notices)", brain.pick_target() == p)
	place(mate, SPOT + Vector3(14.0, 0.0, 1.5))
	await frames(2)
	var before := brain.pick_target()
	bot.health_component.take_damage(1.0, false, p)
	check("choice: once the player has hurt it, it shoots the player back (it picked the mate until then)", before == mate and brain.pick_target() == p)
	brain.reset()
	check("choice: and after its alert is over it ranks the player behind the mate again", brain.pick_target() == mate)
	# the first kill
	prey.health_component.max_hp = 100.0
	prey.health_component.current_hp = 100.0
	var kills: Array = []
	gm.unit_killed.connect(func(victim: BaseCharacter, killer: BaseCharacter, _headshot: bool) -> void: kills.append([victim, killer]))
	var mate_prey: BaseCharacter = reds[2]
	mate_prey.health_component.max_hp = 100.0
	mate_prey.health_component.current_hp = 100.0
	mate_prey.health_component.take_damage(1000.0, false, mate)
	await frames(2)
	check("end: a mate's kill does not end the grace (weight %.2f)" % TargetWeight.of(p), kills.size() == 1 and TargetWeight.of(p) == BeginnerRoom.GRACE_WEIGHT and room.grace_ended_by == "")
	prey.health_component.take_damage(1000.0, false, p)
	await frames(2)
	check("end: the player's first kill sets the weight back to 1.0 (ended by \"%s\" at %.1f s)" % [room.grace_ended_by, room.grace_ended_at],
		kills.size() == 2 and kills[1][1] == p and TargetWeight.of(p) == 1.0 and TargetWeight.unit == null and room.grace_ended_by == "kill" and room.newcomer == null)
	check("end: and the Deckhand picks the nearer player again", brain.pick_target() == p)
	var after: Array = p.weapons.map(func(w: WeaponBase) -> float: return w.stats.damage_torso)
	check("end: the grace changed no weapon's damage: the player's %d weapons did the same while it lasted and after it (%s), a mate's never changed (%.1f)" % [
		after.size(), str(after), mate_damage], not after.is_empty() and after == during and mate.current_weapon.stats.damage_torso == mate_damage)
	var twin: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c: BaseCharacter) -> bool:
		return not c is Player and c.current_weapon.stats.display_name == p.current_weapon.stats.display_name)
	if not twin.is_empty():
		check("end: and the player's %s is back at a mate's %s damage (%.1f)" % [p.current_weapon.stats.display_name, p.current_weapon.stats.display_name, p.current_weapon.stats.damage_torso],
			is_equal_approx(p.current_weapon.stats.damage_torso, (twin[0] as BaseCharacter).current_weapon.stats.damage_torso))
	room.grace_for(p)
	check("end: the grace does not start a second time in the match", TargetWeight.of(p) == 1.0)
	await unboot()
	check("end: nothing is left of the weight after the room is gone", TargetWeight.unit == null and TargetWeight.weight == 1.0)

func _clock() -> void:
	_room(true)
	await boot(SEED)
	await frames(2)
	var room := main_node.get_node_or_null("BeginnerRoom") as BeginnerRoom
	var p := player()
	freeze_ai() # nobody kills
	for c: BaseCharacter in characters():
		_make_invulnerable(c)
	await sim_seconds(BeginnerRoom.GRACE_SECONDS - 1.0 - gm.match_time)
	var late := TargetWeight.of(p)
	var late_damage := p.current_weapon.stats.damage_torso
	var at := gm.match_time
	await sim_seconds(2.0)
	check("clock: without a kill the grace holds at %.1f s (weight %.2f) and is over at %.1f s (weight %.2f, ended by \"%s\" at %.1f s; the bar %d s)" % [at, late, gm.match_time,
		TargetWeight.of(p), room.grace_ended_by, room.grace_ended_at, int(BeginnerRoom.GRACE_SECONDS)],
		late == BeginnerRoom.GRACE_WEIGHT and late < 1.0 and TargetWeight.of(p) == 1.0 and room.grace_ended_by == "clock" and absf(room.grace_ended_at - BeginnerRoom.GRACE_SECONDS) < 0.1
		and is_equal_approx(p.current_weapon.stats.damage_torso, late_damage))
	await unboot()

func _outside() -> void:
	_room(false)
	await boot(SEED)
	await frames(2)
	var weights: Array = characters().map(func(c: BaseCharacter) -> float: return TargetWeight.of(c))
	check("outside: a match that is not the beginner room has no room node and every one of its %d units reads 1.0" % weights.size(),
		not main_node.has_node("BeginnerRoom") and TargetWeight.unit == null and weights.size() >= 10 and weights.all(func(w: float) -> bool: return w == 1.0))
	await unboot()
