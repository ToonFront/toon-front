extends "res://tests/lib/test_case.gd"
# Feature charm, step 4: the shout (GAME_DESIGN 4, "one ritual, one button"; design note 2 in the brief).
#   1 the rules (ShoutRules): a mate within 15 m who shouts within 3 s of the opening answers; farther, later or the
#     other crew opens a call of its own; three voices make one chant, a fourth makes none; one shout per unit per 3 s
#     (the rest dropped); bots never open a call, answer about BOT_CHANCE of the time (1600 rolls, +-0.05), always
#     0.5-3 s after the opening, seeded (the same seed, the same answers) and never from the match's random numbers
#   2 the wire (ids 160-162): EV_SHOUT and EV_CHANT go through the snapshot's event list and back, and the events
#     after them still read
#   3 the player's side (an offline match): the shout key (H, on no other action) and the touch button; the setting
#     "Shouts" in the Accessibility panel; a press shows the player's shout over its head, bot mates answer and make a
#     chant, the other crew never answers; the off switch stops both ways (no shout made, none shown); a muted
#     player's shout, and any chant with their voice, is not shown; reduced motion keeps the cue and plays no clip; the
#     "cheer" clip plays by name when the model has it, the own cue shows when it has not
#   4 the server (a NetServer in this process, made-up peers): the answer window and range through real packets;
#     three voices make one EV_CHANT; only the shouter's crew gets the events; the rate limit drops the extra shouts; a
#     bot mate answers (chance 1 here) and a bot of the other crew does not; a peer with no seat makes nothing
# The feature is found by its script paths (duck-typed), so on a build without it every part FAILs.

const RULES_PATH := "res://scripts/charm/shout_rules.gd"
const NET_PATH := "res://scripts/charm/charm_net.gd"
const SHOUTS_PATH := "res://scripts/charm/shouts.gd"
const DROPPED: int = 0
const OPEN: int = 1
const ANSWER: int = 2
const EV_SHOUT: int = 161
const EV_CHANT: int = 162
## Today's ports for this suite (free in the 9080-9279 block), moved per slot and job like tests/lib/ports.gd
const PORTS := Vector2i(9230, 9239)
const GESTURE_META := &"gesture_left_s"

var server: NetServer = null
var _peer_next: int = 6000
var _log: Dictionary = {} # peer -> the 161/162 events it got, in order
var _seen_ids: Dictionary = {} # peer -> {event id: true}

func run() -> void:
	timeout_sec = 400.0
	section_rules()
	section_wire()
	await section_player()
	await section_server()

# ---- 1 the rules ---------------------------------------------------------------------------------

func _rules(seed_value: int) -> Object:
	return load(RULES_PATH).new(seed_value) if ResourceLoader.exists(RULES_PATH) else null

func section_rules() -> void:
	var r := _rules(7)
	if not check("the shout's rules exist (%s)" % RULES_PATH, r != null):
		return
	var at := Vector3(10.0, 0.0, 10.0)
	var a: Dictionary = r.shout(1, 0, at, 100.0)
	var b: Dictionary = r.shout(2, 0, at + Vector3(14.9, 0.0, 0.0), 102.9)
	var far: Dictionary = r.shout(3, 0, at + Vector3(0.0, 0.0, 15.1), 101.0)
	var foe: Dictionary = r.shout(4, 1, at + Vector3(2.0, 0.0, 0.0), 101.0)
	check("the answer: a mate 14.9 m away at 2.9 s answers the call; a mate 15.1 m away and the other crew 2 m away open calls of their own",
		a.kind == OPEN and b.kind == ANSWER and b.call == a.call and far.kind == OPEN and far.call != a.call and foe.kind == OPEN and foe.call != a.call,
		"kinds %s" % str([a.kind, b.kind, far.kind, foe.kind]))
	var edge := _rules(7)
	edge.shout(1, 0, at, 0.0)
	var on_edge: Dictionary = edge.shout(2, 0, at + Vector3(15.0, 0.0, 0.0), 3.0)
	var late := _rules(7)
	late.shout(1, 0, at, 0.0)
	var too_late: Dictionary = late.shout(2, 0, at, 3.05)
	check("the window's edges: 15.0 m at 3.0 s still answers; the same mate at 3.05 s opens a new call", on_edge.kind == ANSWER and too_late.kind == OPEN,
		"kinds %d, %d" % [on_edge.kind, too_late.kind])
	var c := _rules(7)
	c.shout(1, 0, at, 0.0)
	var v2: Dictionary = c.shout(2, 0, at + Vector3(3.0, 0.0, 0.0), 0.5)
	var v3: Dictionary = c.shout(3, 0, at + Vector3(-3.0, 0.0, 0.0), 1.0)
	var v4: Dictionary = c.shout(5, 0, at + Vector3(0.0, 0.0, 3.0), 1.5)
	check("three voices make one chant (on the third, naming the three, the opener first); a fourth answers with no second chant",
		not v2.chant and v3.chant and v3.voices == [1, 2, 3] and v4.kind == ANSWER and not v4.chant and c.chants == 1,
		"chant on 2/3/4: %s %s %s, voices %s, chants %d" % [v2.chant, v3.chant, v4.get("chant"), str(v3.get("voices")), c.chants])
	var g := _rules(7)
	var taken := 0
	for i in 5:
		if g.shout(1, 0, at, 10.0 + i * 0.2).kind != DROPPED:
			taken += 1
	var again: Dictionary = g.shout(1, 0, at, 13.0)
	check("one shout per unit per 3 s: 5 in 1 s give 1 and 4 are dropped; the next, 3 s after the first, is taken", taken == 1 and g.dropped == 4 and again.kind != DROPPED,
		"taken %d, dropped %d, again %d" % [taken, g.dropped, again.kind])
	var n := _rules(7)
	var lone: Dictionary = n.shout(9, 0, at, 0.0, false)
	var after: Dictionary = n.shout(8, 0, at, 0.5)
	check("a bot never opens a call: with no call open its shout makes nothing (and a human's next shout opens the first call)",
		lone.kind == DROPPED and after.kind == OPEN and n.calls.size() == 1, "bot %d, then %d, calls %d" % [lone.kind, after.kind, n.calls.size()])
	# bots: four mates in range, one mate out of range, one bot of the other crew
	var bots := [[11, 0, at + Vector3(3.0, 0.0, 0.0)], [12, 0, at + Vector3(-5.0, 0.0, 0.0)], [13, 0, at + Vector3(0.0, 0.0, 8.0)],
		[14, 0, at + Vector3(10.0, 0.0, 0.0)], [15, 0, at + Vector3(20.0, 0.0, 0.0)], [16, 1, at + Vector3(2.0, 0.0, 0.0)]]
	var run_a := _bot_run(11, 400, bots, at)
	var run_b := _bot_run(11, 400, bots, at)
	var rate: float = run_a.answers / (400.0 * 4.0)
	var chance: float = float(load(RULES_PATH).BOT_CHANCE)
	metric("bot_answer_rate", rate)
	check("bots answer sometimes: %.3f of 1600 rolls (4 mates in range, 400 calls), BOT_CHANCE %.2f +- 0.05; out of range and the other crew never" % [rate, chance],
		absf(rate - chance) <= 0.05 and run_a.wrong == 0, "wrong answers %d" % run_a.wrong)
	check("a bot answers 0.5-3 s after the opening: none earlier, none left after 3 s, every one inside the window",
		run_a.early == 0 and run_a.left == 0 and run_a.opened == 0 and run_a.answers > 0, "early %d, left %d, opened %d" % [run_a.early, run_a.left, run_a.opened])
	check("seeded: the same seed gives the same bot answers (%d)" % run_a.answers, run_a.trace == run_b.trace)
	seed(99)
	var x := randi()
	seed(99)
	_bot_run(3, 50, bots, at)
	var y := randi()
	check("the rules draw from their own generator: the match's random numbers are untouched", x == y)

## Shouts calls in 10 s steps; the bots answer as they come due (0.1 s steps)
func _bot_run(seed_value: int, calls: int, bots: Array, at: Vector3) -> Dictionary:
	var s := _rules(seed_value)
	var out := {"answers": 0, "early": 0, "left": 0, "opened": 0, "wrong": 0, "trace": []}
	for i in calls:
		var t := i * 10.0
		var opened: Dictionary = s.shout(1, 0, at, t)
		s.roll_bots(opened, 0, bots, t)
		for step in 31:
			var now := t + step * 0.1
			for d: Array in s.due_bots(now):
				if step * 0.1 < 0.5 - 0.001:
					out.early += 1
				if int(d[0]) in [15, 16]:
					out.wrong += 1
				var res: Dictionary = s.shout(int(d[0]), int(d[1]), at, now, false)
				if res.kind == ANSWER:
					out.answers += 1
					out.trace.append([i, int(d[0]), step])
				elif res.kind == OPEN:
					out.opened += 1
		out.left += s.pending_bots()
	return out

# ---- 2 the wire --------------------------------------------------------------------------------

func section_wire() -> void:
	if not check("the shout's wire exists (%s)" % NET_PATH, ResourceLoader.exists(NET_PATH)):
		return
	var net: GDScript = load(NET_PATH)
	check("the ids are feature charm's (160-169): SHOUT 160 (client -> server), EV_SHOUT 161, EV_CHANT 162",
		int(net.SHOUT) == 160 and int(net.EV_SHOUT) == EV_SHOUT and int(net.EV_CHANT) == EV_CHANT)
	var events := [{"type": NetProtocol.EV_KILL, "id": 5, "victim": 1, "killer": 2, "headshot": false},
		{"type": EV_SHOUT, "id": 6, "shouter": 3, "answer": true},
		{"type": EV_CHANT, "id": 7, "voices": [3, 4, 9], "at": Vector3(12.5, 2.0, -7.25)},
		{"type": NetProtocol.EV_KILL, "id": 8, "victim": 2, "killer": 1, "headshot": true}]
	var buf := StreamPeerBuffer.new()
	NetProtocol._put_events(buf, events)
	buf.seek(0)
	var back: Array = NetProtocol._get_events(buf)
	var ok := back.size() == 4
	if ok:
		ok = back[1].type == EV_SHOUT and back[1].id == 6 and back[1].shouter == 3 and back[1].answer == true \
			and back[2].type == EV_CHANT and back[2].id == 7 and back[2].voices == [3, 4, 9] and (back[2].at as Vector3).distance_to(Vector3(12.5, 2.0, -7.25)) < 0.05 \
			and back[3].type == NetProtocol.EV_KILL and back[3].id == 8 and back[3].headshot == true
	check("EV_SHOUT and EV_CHANT go through the snapshot's event list and back, and the kill after them still reads", ok, "read back %s" % str(back))
	check("the client's shout packet is one byte, SHOUT", net.shout_packet() == PackedByteArray([160]))

# ---- 3 the player's side ----------------------------------------------------------------------------

func section_player() -> void:
	await boot(3)
	var shouts: Node = get_first_node_in_group("charm_shouts")
	if not check("an offline match has the shout (a node in group charm_shouts, %s)" % SHOUTS_PATH, shouts != null and ResourceLoader.exists(SHOUTS_PATH)):
		await unboot()
		return
	var script: GDScript = load(SHOUTS_PATH)
	# the key and the touch button
	AccessInput.ensure_actions()
	RoleLayer.ensure_action()
	var key := 0
	if InputMap.has_action(&"shout"):
		for ev in InputMap.action_get_events(&"shout"):
			if ev is InputEventKey:
				key = (ev as InputEventKey).physical_keycode if (ev as InputEventKey).physical_keycode != 0 else (ev as InputEventKey).keycode
	var others: Array = []
	for action in InputMap.get_actions():
		if action == &"shout" or str(action).begins_with("ui_"):
			continue
		for ev in InputMap.action_get_events(action):
			if ev is InputEventKey and key != 0 and ((ev as InputEventKey).physical_keycode == key or (ev as InputEventKey).keycode == key):
				others.append(action)
	check("the shout key: action \"shout\" on H, remappable, and no other action on that key", key == KEY_H and others.is_empty() and AccessInput.REMAPPABLE.has(&"shout"),
		"key %s, also on %s" % [OS.get_keycode_string(key), str(others)])
	var layout := TouchControls.layout(Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)), 1.0, load("res://data/aim_assist.tres"), false)
	check("the touch path: a SHOUT button on the thumbs' arcs", TouchControls.BUTTONS.has(&"shout") and layout.has(&"shout") and TouchControls.LABELS.has(&"shout"))
	# the setting in the Accessibility panel
	var panel := await _open_panel()
	var switch := panel.find_child("Shouts", true, false) as CheckButton if panel else null
	var on_at_start: bool = script.on
	var off_after := true
	if switch:
		switch.button_pressed = false
		off_after = script.on
		switch.button_pressed = true
	check("the setting: a switch \"Shouts\" in the Accessibility panel, on by default, that turns the shout off", switch != null and on_at_start and not off_after and script.on,
		"switch %s, on at start %s, after off %s" % [switch != null, on_at_start, off_after])
	await _close_panel(panel)
	# a press, the bots' answers and the chant
	freeze_ai()
	await frames(2)
	var p := player()
	var mates := team_units(BaseCharacter.Team.BLUE).filter(func(u): return not u is Player)
	var foes := team_units(BaseCharacter.Team.RED)
	if not check("the match has a player, 2+ bot mates and a foe", p != null and mates.size() >= 2 and not foes.is_empty()):
		await unboot()
		return
	var at := p.global_position
	place(mates[0], at + Vector3(4.0, 0.0, 0.0))
	place(mates[1], at + Vector3(0.0, 0.0, 6.0))
	for i in range(2, mates.size()):
		place(mates[i], at + Vector3(40.0, 0.0, 4.0 * i))
	place(foes[0], at + Vector3(-5.0, 0.0, 0.0))
	for i in range(1, foes.size()):
		place(foes[i], at + Vector3(-40.0, 0.0, 4.0 * i))
	await frames(2)
	shouts.rules.bot_chance = 1.0
	var shown0: int = shouts.shown_shouts
	var pressed: bool = shouts.press()
	var cue: Node3D = shouts.cue_of(p)
	check("a press shows the player's own shout at once, over its head (2-3 m over its feet, within 0.6 m across)",
		pressed and shouts.shown_shouts == shown0 + 1 and cue != null and _over_head(cue, p), "pressed %s, shown %d, cue %s" % [pressed, shouts.shown_shouts - shown0, cue])
	await sim_seconds(3.2)
	var voices: Array = shouts.history.map(func(h: Dictionary) -> String: return str(h.unit))
	check("two bot mates in range answer (chance 1 here) and the three voices make one chant; the far mates and the foe stay quiet",
		shouts.shown_shouts == shown0 + 3 and shouts.shown_chants == 1 and not voices.has(str(foes[0])) and not voices.has(str(mates[2]) if mates.size() > 2 else "-"),
		"shouts %d, chants %d, voices %s" % [shouts.shown_shouts - shown0, shouts.shown_chants, str(voices)])
	# the bunting: a chant bursts flags on a client, and a flag shows its face from every side (agent 8's chant shot,
	# taken looking along the world's X axis, showed none)
	var old := _bursts(shouts)
	var born: Array = [] # where each burst stands as it enters the tree (child_entered_tree follows its ENTER_TREE)
	var on_born := func(n: Node) -> void:
		if n is CPUParticles3D:
			born.append((n as Node3D).global_position)
	shouts.child_entered_tree.connect(on_born)
	shouts.show_event({"type": EV_CHANT, "id": 9000, "voices": [0, 1, 2], "at": at}, {0: p, 1: mates[0], 2: mates[1]})
	shouts.child_entered_tree.disconnect(on_born)
	var birth: Vector3 = born[0] if born.size() == 1 else Vector3.INF
	check("the bunting is born over the call: a one-shot CPU burst emits every flag in world space as it enters the tree, so it stands 1-3 m over the call then, within 1 m across",
		born.size() == 1 and birth.y - at.y >= 1.0 and birth.y - at.y <= 3.0 and Vector2(birth.x - at.x, birth.z - at.z).length() < 1.0,
		"born at %s, the call at %s (%d bursts)" % [birth, at, born.size()])
	var fresh := _bursts(shouts).filter(func(n: Node) -> bool: return not old.has(n))
	var burst: CPUParticles3D = fresh[0] if fresh.size() == 1 else null
	await sim_seconds(0.3)
	var live := burst != null and is_instance_valid(burst)
	check("the chant bursts bunting on a client: one particle burst over the call, emitting 12+ flags (a mesh with a material) 0.3 s later",
		live and burst.emitting and burst.is_visible_in_tree() and burst.amount >= 12 and burst.mesh != null and _flag_look(burst) != null
		and burst.global_position.y > at.y + 1.0 and Vector2(burst.global_position.x - at.x, burst.global_position.z - at.z).length() < 1.0,
		"bursts %d, live %s" % [fresh.size(), live])
	var worst := 0.0
	if live:
		worst = 1.0
		for view: Vector3 in [Vector3.FORWARD, Vector3.BACK, Vector3.LEFT, Vector3.RIGHT, Vector3(1.0, -0.6, 1.0).normalized()]:
			worst = minf(worst, _flag_facing(burst, view))
	check("a flag shows its face from every side: four views along the ground and one from above, |cos| >= 0.5 (never its edge)",
		worst >= 0.5, "worst |cos| %.2f" % worst)
	# the off switch stops both ways
	await sim_seconds(0.2)
	script.set_on(false)
	var made0: int = shouts.presses
	var shown1: int = shouts.shown_shouts
	var off_press: bool = shouts.press()
	var off_in: bool = shouts.show_event({"type": EV_SHOUT, "id": 9001, "shouter": 0, "answer": false}, {0: mates[0]})
	var off_chant: bool = shouts.show_event({"type": EV_CHANT, "id": 9002, "voices": [0, 1, 2], "at": at}, {0: mates[0], 1: mates[1], 2: p})
	check("the off switch: no shout is made (no packet, no call) and none is shown, a chant neither",
		not off_press and not off_in and not off_chant and shouts.presses == made0 and shouts.shown_shouts == shown1, "press %s, in %s, chant %s" % [off_press, off_in, off_chant])
	script.set_on(true)
	check("switched on again, a mate's shout shows", shouts.show_event({"type": EV_SHOUT, "id": 9003, "shouter": 0, "answer": false}, {0: mates[0]}))
	check("only the crew hears it: a foe's shout is not shown", not shouts.show_event({"type": EV_SHOUT, "id": 9004, "shouter": 7, "answer": false}, {7: foes[0]}))
	# a muted player
	var muted_name := Moderation.true_name(mates[0])
	Moderation.mute(muted_name)
	var m_shout: bool = shouts.show_event({"type": EV_SHOUT, "id": 9010, "shouter": 0, "answer": true}, {0: mates[0]})
	var m_chant: bool = shouts.show_event({"type": EV_CHANT, "id": 9011, "voices": [2, 0, 1], "at": at}, {0: mates[0], 1: mates[1], 2: p})
	var other: bool = shouts.show_event({"type": EV_SHOUT, "id": 9012, "shouter": 1, "answer": true}, {1: mates[1]})
	Moderation.unmute(muted_name)
	check("no message from a muted player: its shout and a chant with its voice are not shown; another mate's is", not m_shout and not m_chant and other,
		"muted shout %s, chant %s, other %s" % [m_shout, m_chant, other])
	# reduced motion and the cheer clip
	var visual: CharacterVisual = mates[1].get("visual")
	var anim: AnimationPlayer = visual.animation_player if visual else null
	var has_cheer := anim != null and anim.has_animation(&"cheer")
	AccessSettings.reduced_motion = true
	if mates[1].has_meta(GESTURE_META):
		mates[1].remove_meta(GESTURE_META)
	await sim_seconds(1.5)
	var calm: bool = shouts.show_event({"type": EV_SHOUT, "id": 9020, "shouter": 1, "answer": false}, {1: mates[1]})
	var calm_cue: Node3D = shouts.cue_of(mates[1])
	var y0 := calm_cue.global_position.y if calm_cue else 0.0
	await sim_seconds(0.5)
	var still := calm_cue != null and is_instance_valid(calm_cue) and absf(calm_cue.global_position.y - y0) < 0.01
	check("reduced motion keeps the cue (over the head, still) and plays no clip", calm and calm_cue != null and still and not mates[1].has_meta(GESTURE_META),
		"shown %s, cue %s, still %s, clip meta %s" % [calm, calm_cue, still, mates[1].has_meta(GESTURE_META)])
	AccessSettings.reduced_motion = false
	await sim_seconds(1.5)
	var cheered: bool = shouts.show_event({"type": EV_SHOUT, "id": 9021, "shouter": 1, "answer": false}, {1: mates[1]})
	await frames(2)
	if has_cheer:
		check("the \"cheer\" clip plays by name on a shout", cheered and anim.current_animation == &"cheer", "playing %s" % anim.current_animation)
	else:
		check("no \"cheer\" clip in this model: the shout shows its own cue", cheered and shouts.cue_of(mates[1]) != null)
	await unboot()

## The particle bursts (the chant's bunting) under the shout node
func _bursts(shouts: Node) -> Array:
	return shouts.get_children().filter(func(n: Node) -> bool: return n is CPUParticles3D)

func _flag_look(burst: CPUParticles3D) -> BaseMaterial3D:
	var look := burst.material_override as BaseMaterial3D
	if look == null and burst.mesh:
		look = burst.mesh.surface_get_material(0) as BaseMaterial3D
	return look

## How square a flag faces a camera looking along `view`: |cos| of the flag's face and the view (1 = full face). A
## billboard faces every camera; else the flag lies in the burst's own XY plane (no rotate or align flag set).
func _flag_facing(burst: CPUParticles3D, view: Vector3) -> float:
	var look := _flag_look(burst)
	if look and look.billboard_mode in [BaseMaterial3D.BILLBOARD_ENABLED, BaseMaterial3D.BILLBOARD_PARTICLES]:
		return 1.0
	if look and look.billboard_mode == BaseMaterial3D.BILLBOARD_FIXED_Y:
		return Vector2(view.x, view.z).length()
	if burst.particle_flag_rotate_y or burst.particle_flag_align_y:
		return 0.0 # the face turns with each flag: some show their edge
	return absf(burst.global_basis.z.normalized().dot(view.normalized()))

func _over_head(cue: Node3D, unit: Node3D) -> bool:
	var d := cue.global_position - unit.global_position
	return d.y >= 2.0 and d.y <= 3.0 and Vector2(d.x, d.z).length() <= 0.6

func _open_panel() -> Node:
	var menu: PauseMenu = main_node.pause_menu
	menu.open()
	var button := menu.get_node_or_null("Root/Panel/Rows/AccessButton") as Button
	if button == null:
		return null
	button.pressed.emit()
	await process_frame
	var layer := main_node.get_node_or_null("AccessLayer")
	return layer.panel if layer else null

func _close_panel(panel: Node) -> void:
	if panel:
		panel.close()
	main_node.pause_menu.close()
	paused = false
	await frames(2)

# ---- 4 the server ---------------------------------------------------------------------------------

func section_server() -> void:
	if not check("the server side of the shout exists (%s)" % NET_PATH, ResourceLoader.exists(NET_PATH)):
		return
	var net: GDScript = load(NET_PATH)
	var port := _free_port()
	if not check("a free port in %d-%d (moved for this slot and job) for the in-process server" % [PORTS.x + _offset(), PORTS.y + _offset()], port > 0):
		return
	paused = false
	seed(5)
	main_node = load(MAIN_SCENE).instantiate()
	(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
	root.add_child(main_node)
	gm = main_node.get_node("GameManager")
	await frames(3)
	server = NetServer.new({"port": port, "max_fps": 0, "bots": "idle", "immortal": "1", "stats_log": 0})
	root.add_child(server)
	server.bind_match(main_node)
	var arc := main_node.get_node_or_null("MatchArc")
	if arc:
		arc.set("time_cap_seconds", 0.0)
	await frames(3)
	net.rules_of(server).bot_chance = 0.0
	var a := _join("Ann", 0)
	var b := _join("Bea", 0)
	var c := _join("Cid", 0)
	var d := _join("Dot", 0)
	var e := _join("Eve", 1)
	var seated := a != null and b != null and c != null and d != null and e != null
	if not check("five made-up peers took seats: four blue, one red", seated and [a, b, c, d].all(func(x) -> bool: return _unit(x).team == 0) and _unit(e).team == 1):
		await _server_down()
		return
	var at := _ground_at(gm.base_position(BaseCharacter.Team.BLUE) + Vector3(0.0, 0.0, 0.0))
	_stand(a, at)
	_stand(b, at + Vector3(10.0, 0.0, 0.0))
	_stand(c, at + Vector3(-8.0, 0.0, 0.0))
	_stand(d, at + Vector3(0.0, 0.0, 20.0))
	_stand(e, at + Vector3(0.0, 0.0, 5.0))
	await _pump(2)
	_shout(a, net)
	await _pump(60)
	_shout(b, net)
	await _pump(30)
	_shout(d, net)
	await _pump(30)
	_shout(c, net)
	await _pump(10)
	var want := [[EV_SHOUT, a.seat, false], [EV_SHOUT, b.seat, true], [EV_SHOUT, d.seat, false], [EV_SHOUT, c.seat, true], [EV_CHANT, [a.seat, b.seat, c.seat]]]
	var all_blue := true
	for x: NetServer.Client in [a, b, c, d]:
		all_blue = all_blue and _summary(x.peer) == want
	check("through real packets: B 10 m away 1 s later answers A; D 20 m away opens its own call; C 8 m away answers and makes the chant [A, B, C]; every blue client gets all of it",
		all_blue, "Ann got %s, want %s" % [str(_summary(a.peer)), str(want)])
	check("only the shouter's crew: the red client got no shout and no chant", (_log.get(e.peer, []) as Array).is_empty(), str(_summary(e.peer)))
	var on_server := 0
	for node in get_nodes_in_group(&"charm_shouts"):
		on_server += _bursts(node).size()
	check("a match server bursts no bunting for the chant (nobody watches a server)", on_server == 0, "%d bursts" % on_server)
	# the rate limit
	await _pump(200)
	var before := _summary(a.peer).size()
	for i in 5:
		_shout(a, net)
	await _pump(5)
	var extra: Array = _summary(a.peer).slice(before)
	check("the rate limit: 5 shouts in one tick from one player make 1 EV_SHOUT, 4 are dropped", extra == [[EV_SHOUT, a.seat, false]], str(extra))
	# the window
	await _pump(190)
	before = _summary(a.peer).size()
	_shout(b, net)
	await _pump(3)
	check("the window: 3.2 s after A's call, B's shout opens a call of its own", _summary(a.peer).slice(before) == [[EV_SHOUT, b.seat, false]], str(_summary(a.peer).slice(before)))
	# the bots
	var blue_bot := -1
	var red_bot := -1
	for i in server.seats.size():
		if server._client_of(i) == null and is_instance_valid(server.seats[i]):
			if server.seats[i].team == 0 and blue_bot < 0:
				blue_bot = i
			elif server.seats[i].team == 1 and red_bot < 0:
				red_bot = i
	if check("the match has a blue and a red bot seat", blue_bot >= 0 and red_bot >= 0):
		_stand_unit(server.seats[blue_bot], at + Vector3(5.0, 0.0, 0.0))
		_stand_unit(server.seats[red_bot], at + Vector3(0.0, 0.0, -5.0))
		_stand(b, at + Vector3(60.0, 0.0, 0.0)) # out of range: only the bots can answer
		_stand(c, at + Vector3(-60.0, 0.0, 0.0))
		net.rules_of(server).bot_chance = 1.0
		await _pump(200)
		before = _summary(a.peer).size()
		_shout(a, net)
		await _pump(200)
		var got: Array = _summary(a.peer).slice(before)
		check("a bot mate in range answers (chance 1 here) inside 3 s; the red bot does not, and the red client still got nothing",
			got == [[EV_SHOUT, a.seat, false], [EV_SHOUT, blue_bot, true]] and (_log.get(e.peer, []) as Array).is_empty(), str(got))
		net.rules_of(server).bot_chance = 0.0
	# a peer with no seat
	await _pump(200)
	before = _summary(a.peer).size()
	_peer_next += 1
	server._on_peer_joined(_peer_next)
	server._handle(_peer_next, net.shout_packet())
	await _pump(3)
	check("a peer with no seat makes nothing", _summary(a.peer).size() == before)
	await _server_down()

func _server_down() -> void:
	if server:
		server.queue_free()
		server = null
	Engine.max_fps = 0
	await frames(3)
	await unboot()

func _offset() -> int:
	var slot := OS.get_environment("TF_SLOT").to_int()
	var job := clampi(OS.get_environment("TF_JOB").to_int(), 0, 7)
	return (slot * 8 + job) * 200

func _free_port() -> int:
	for candidate in range(PORTS.x + _offset(), PORTS.y + _offset() + 1):
		var probe := TCPServer.new()
		if probe.listen(candidate, "127.0.0.1") == OK:
			probe.stop()
			return candidate
	return -1

func _ground_at(p: Vector3) -> Vector3:
	var r := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(p.x, 40.0, p.z), Vector3(p.x, -10.0, p.z), 1))
	return Vector3(p.x, (r.position as Vector3).y + 0.05 if not r.is_empty() else p.y, p.z)

func _join(player_name: String, team: int) -> NetServer.Client:
	_peer_next += 1
	var peer := _peer_next
	server._on_peer_joined(peer)
	server._handle(peer, NetProtocol.hello(player_name, team))
	var c: NetServer.Client = server.clients.get(peer)
	return c if c != null and c.seat >= 0 else null

func _unit(c: NetServer.Client) -> BaseCharacter:
	return server.seats[c.seat]

func _stand(c: NetServer.Client, at: Vector3) -> void:
	_stand_unit(_unit(c), at)

func _stand_unit(u: BaseCharacter, at: Vector3) -> void:
	u.global_position = _ground_at(at)
	u.velocity = Vector3.ZERO

func _shout(c: NetServer.Client, net: GDScript) -> void:
	server._handle(c.peer, net.shout_packet())
	_collect()

func _pump(ticks: int) -> void:
	for i in ticks:
		await physics_frame
		_collect()

## Every new 161/162 event in each client's reliable list, once by id
func _collect() -> void:
	for c: NetServer.Client in server.clients.values():
		var seen: Dictionary = _seen_ids.get(c.peer, {})
		_seen_ids[c.peer] = seen
		for row: Array in c.events:
			var ev: Dictionary = row[1]
			if int(ev.type) in [EV_SHOUT, EV_CHANT] and not seen.has(ev.id):
				seen[ev.id] = true
				if not _log.has(c.peer):
					_log[c.peer] = []
				_log[c.peer].append(ev)

## A peer's log as [type, shouter, answer] and [type, voices]
func _summary(peer: int) -> Array:
	var out: Array = []
	for ev: Dictionary in _log.get(peer, []):
		out.append([EV_SHOUT, int(ev.shouter), bool(ev.answer)] if ev.type == EV_SHOUT else [EV_CHANT, Array(ev.voices).map(func(v) -> int: return int(v))])
	return out
