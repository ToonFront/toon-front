extends "res://tests/lib/test_case.gd"
# HealthComponent, HitBox wiring and the damage-to-death contract.

func run() -> void:
	var c := lone_character()
	await frames(2)
	var hp: HealthComponent = c.health_component
	var ev := {"damage": [], "changed": [], "died": []}
	hp.damage_taken.connect(func(a, h, who): ev.damage.append([a, h, who]))
	hp.health_changed.connect(func(cur, mx): ev.changed.append([cur, mx]))
	hp.died.connect(func(who): ev.died.append(who))

	check("starts at full health", hp.current_hp == 100.0 and hp.max_hp == 100.0 and not hp.is_dead)
	check("owner_character is the parent", hp.owner_character == c)

	# --- damage ---
	var attacker := Node.new()
	hp.take_damage(12.0, false, attacker)
	check("12 damage leaves 88 hp", hp.current_hp == 88.0)
	check("damage_taken carries amount, headshot flag and attacker", ev.damage.size() == 1 and ev.damage[0][0] == 12.0 and ev.damage[0][1] == false and ev.damage[0][2] == attacker)
	check("health_changed fires with current and max", ev.changed.size() == 1 and ev.changed[0] == [88.0, 100.0])
	hp.take_damage(18.0, true, attacker)
	check("headshot flag is passed through", ev.damage[1][1] == true and hp.current_hp == 70.0)

	# --- defensive: a bad amount must never heal or fire events ---
	var before_events: int = ev.damage.size()
	hp.take_damage(0.0, false, attacker)
	hp.take_damage(-25.0, false, attacker)
	check("zero or negative damage is ignored (no heal above max, no event)", hp.current_hp == 70.0 and ev.damage.size() == before_events, "%.1f hp, %d events" % [hp.current_hp, ev.damage.size() - before_events])

	# --- healing ---
	hp.heal(10.0)
	check("heal adds hp", hp.current_hp == 80.0)
	hp.heal(500.0)
	check("heal clamps at max_hp", hp.current_hp == 100.0)

	# --- death ---
	hp.take_damage(60.0, false, attacker)
	hp.take_damage(1000.0, false, attacker)
	check("overkill clamps hp at 0 and flags is_dead", hp.current_hp == 0.0 and hp.is_dead)
	check("died fires exactly once, with the killer", ev.died.size() == 1 and ev.died[0] == attacker)
	var events_at_death: int = ev.damage.size()
	hp.take_damage(10.0, false, attacker)
	hp.heal(50.0)
	check("a dead unit takes no damage, gets no heal, emits nothing", hp.current_hp == 0.0 and ev.damage.size() == events_at_death and ev.died.size() == 1)

	# --- reset ---
	hp.reset()
	check("reset restores full hp and clears is_dead", hp.current_hp == 100.0 and not hp.is_dead)
	hp.take_damage(100.0, false, null)
	check("a reset unit can die again (died fires a second time)", ev.died.size() == 2 and ev.died[1] == null)
	hp.max_hp = 150.0
	hp.reset()
	check("reset honours a changed max_hp (class HP, PRD roadmap)", hp.current_hp == 150.0)
	hp.max_hp = 100.0
	hp.reset()

	# --- hitbox wiring on the real character scene ---
	var torso: HitBox = c.get_node("HitBoxes/TorsoHitBox")
	var head: HitBox = c.get_node("HitBoxes/HeadHitBox")
	check("hitboxes sit on collision layer 8 and detect nothing", torso.collision_layer == 8 and head.collision_layer == 8 and torso.collision_mask == 0 and head.collision_mask == 0)
	check("torso is not a headshot, head is", not torso.is_headshot and head.is_headshot)
	check("both hitboxes point at this character's health", torso.health_component == hp and head.health_component == hp and torso.character == c and head.character == c)
	torso.receive_damage(12.0, attacker)
	head.receive_damage(18.0, attacker)
	check("hitbox damage reaches the health component with the right flag", hp.current_hp == 70.0 and ev.damage[-2][1] == false and ev.damage[-1][1] == true)
	var orphan := HitBox.new()
	orphan.receive_damage(5.0, null)
	check("a hitbox with no health component does nothing (no crash)", true)
	orphan.free()

	# --- death hook on the character ---
	var vic := lone_character(BaseCharacter.Team.RED)
	vic.set_physics_process(true)
	await frames(1)
	vic.health_component.take_damage(1000.0, false, attacker)
	check("dying stops physics, drops body collision and keeps only the environment mask", not vic.is_physics_processing() and vic.collision_layer == 0 and vic.collision_mask == 1)

	attacker.free()
