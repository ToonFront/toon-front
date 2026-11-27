extends "res://tests/lib/test_case.gd"
# Feature charm, step 5: the lighthouse parrot repeats the last announcer line, badly (GAME_DESIGN 4, running jokes).
#   1 the parrot: on Lighthouse Point (read from MapRegistry) a parrot sits on the map's perch (Wildlife.parrot_perch),
#     a small bird of a few kit-coloured parts while wildlife has no parrot model; it listens to the radio card
#   2 timing: each line the card shows is repeated 2-6 s later, and only the last one (a newer line replaces a waiting
#     one); 10 lines
#   3 range: the player within 25 m hears it (a subtitle over the perch and a pitched bark); at 30 m nothing is shown
#   4 badly: the repeat is never the line as said (words cut or shuffled) and uses only the line's words and a squawk
#   5 never a player name: a line that names players comes back with no name of any unit in the match
#   6 the subtitle reads at 25 m (on-screen text 14 px or more on a 720-px view), the bark is pitched up; the parrot
#     costs at most 6 draw calls
# The feature is found by its script path (duck-typed), so on a build without it every part FAILs.

const PARROT_PATH := "res://scripts/charm/parrot.gd"
const DELAY := Vector2(2.0, 6.0)
const RANGE_M: float = 25.0
const LINES := ["Hold the north flag, lads, and mind the gulls.", "The tea is ours by right of law and kettle.",
	"Push the cart to the harbour before the tide turns.", "Somebody has borrowed my bath plug again.",
	"Steady now, they are coming round the warehouse.", "Splendid work, the flag is ours.",
	"Fall back to the lighthouse and regroup.", "Mind the powder kegs on the quay.",
	"Our tea crates are under fire, Marines.", "Excellent, the whole crew is back on the field."]
const MIN_TEXT_PX: float = 14.0
const DRAW_BUDGET: int = 6

var _parrot: Node = null

func run() -> void:
	timeout_sec = 300.0
	if not check("the parrot exists (%s)" % PARROT_PATH, ResourceLoader.exists(PARROT_PATH)):
		return
	var map_id: StringName = &""
	for id in MapRegistry.all_ids():
		if str(id).contains("lighthouse"):
			map_id = id
	if not check("MapRegistry lists Lighthouse Point", map_id != &""):
		return
	MapRegistry.select(map_id)
	await boot(5)
	freeze_ai()
	await frames(2)
	_parrot = get_first_node_in_group("charm_parrot")
	var wild := main_node.find_child("Wildlife", true, false)
	var perch: Vector3 = wild.get("parrot_perch") if wild else Vector3.INF
	if not check("an offline match on %s has the parrot (group charm_parrot) on the map's perch %s" % [map_id, perch],
			_parrot != null and wild != null and (_parrot.get("perch") as Vector3).distance_to(perch) < 0.01):
		await _done()
		return
	var cv := main_node.get_node_or_null("CommanderVoice")
	var card: Node = cv.get("card") if cv else null
	var bird: Node3D = _parrot.get("bird")
	var draws := _draw_calls(_parrot)
	check("a bird sits on the perch (%d draw calls, budget %d) and the parrot listens to the radio card" % [draws, DRAW_BUDGET],
		bird != null and bird.global_position.distance_to(perch) < 0.3 and draws > 0 and draws <= DRAW_BUDGET
		and card != null and card.line_shown.is_connected(Callable(_parrot, "hear")), "bird %s, card %s" % [bird, card])
	if card == null:
		await _done()
		return
	var p := player()
	# 2 timing, 4 badly, 5 names: the player 12 m from the perch
	_parrot.set("perch", p.global_position + Vector3(12.0, 0.0, 0.0))
	var delays: Array = []
	var bad := true
	var only_words := true
	# the match's own radio lines reach the card too, and the parrot rightly repeats only the newest: each repeat is
	# measured against the last line the card showed before it, not the line this test sent
	var shown: Array = []
	card.line_shown.connect(func(e: Dictionary) -> void: shown.append({"text": str(e.get("text", "")), "t": float(_parrot.get("clock"))}))
	for line: String in LINES:
		var n0: int = (_parrot.get("said") as Array).size()
		card.line_shown.emit({"text": line, "announcer": false, "commander": "puddifoot", "team": 0, "intercepted": false})
		var said := await _next_said(n0, 7.0)
		if said.is_empty():
			delays.append(-1.0)
			continue
		var heard: Dictionary = {}
		for s: Dictionary in shown:
			if float(s.t) <= float(said.t):
				heard = s
		var ref: String = heard.text
		delays.append(float(said.t) - float(heard.t))
		bad = bad and str(said.text) != ref
		only_words = only_words and _words_of(said.text).all(func(w: String) -> bool: return _words_of(ref).has(w) or (load(PARROT_PATH).SQUAWKS as Array).map(func(q: String) -> String: return _clean(q)).has(w))
	check("timing: each of %d lines is repeated 2-6 s after the card shows it" % LINES.size(),
		delays.all(func(d: float) -> bool: return d >= DELAY.x - 0.02 and d <= DELAY.y + 0.05), "delays %s, %d lines on the card" % [str(delays.map(func(d: float) -> String: return "%.2f" % d)), shown.size()])
	check("badly: no repeat is the line as said (cut or shuffled), and it uses only the line's words and a squawk", bad and only_words)
	# only the last line
	var n1: int = (_parrot.get("said") as Array).size()
	card.line_shown.emit({"text": "The first line of two.", "announcer": true, "commander": "", "team": 0, "intercepted": false})
	await sim_seconds(0.5)
	card.line_shown.emit({"text": "Second words here now.", "announcer": true, "commander": "", "team": 0, "intercepted": false})
	await sim_seconds(7.0)
	var after: Array = (_parrot.get("said") as Array).slice(n1)
	check("only the last line: two lines 0.5 s apart make one repeat, of the second", after.size() == 1 and _words_of(after[0].text).all(func(w: String) -> bool: return not ["first", "line", "of", "two"].has(w)),
		str(after.map(func(s: Dictionary) -> String: return s.text)))
	# names
	var names: Array = []
	for unit in gm.scores.keys():
		names.append(str(unit.character_name))
		names.append(Moderation.true_name(unit))
	var named := "Well done %s, and %s is down, and %s holds the flag." % [names[0], names[2], names[names.size() - 1]]
	var name_ok := true
	var name_texts: Array = []
	for i in 4:
		var n2: int = (_parrot.get("said") as Array).size()
		card.line_shown.emit({"text": named, "announcer": true, "commander": "", "team": 0, "intercepted": false})
		var said := await _next_said(n2, 7.0)
		name_texts.append(said.get("text", "-"))
		name_ok = name_ok and not said.is_empty() and not _has_name(str(said.text), names)
	check("never a player name: a line naming three players comes back 4 times with no unit's name in it", name_ok, str(name_texts))
	# 6 the subtitle and the bark
	var sub: Label3D = _parrot.get("subtitle")
	var bark: AudioStreamPlayer3D = _parrot.get("bark")
	var cam := p.get_viewport().get_camera_3d()
	var px := 0.0
	if sub and cam and sub.fixed_size:
		px = sub.font_size * sub.pixel_size * 720.0 / (2.0 * tan(deg_to_rad(cam.fov) * 0.5))
	elif sub and cam:
		px = sub.font_size * sub.pixel_size / RANGE_M * 720.0 / (2.0 * tan(deg_to_rad(cam.fov) * 0.5))
	check("the subtitle over the perch reads at 25 m: %.1f px on a 720-px view (min %.0f)" % [px, MIN_TEXT_PX],
		sub != null and is_instance_valid(sub) and px >= MIN_TEXT_PX and (sub.global_position - (_parrot.get("perch") as Vector3)).y > 0.2)
	check("the bark: the repeat is voiced, pitched up (pitch scale 1.3 or more)", bark != null and bark.stream != null and bark.pitch_scale >= 1.3)
	# 3 range
	_parrot.set("perch", p.global_position + Vector3(0.0, 0.0, 20.0))
	var n3: int = (_parrot.get("said") as Array).size()
	card.line_shown.emit({"text": "Near enough to hear me.", "announcer": true, "commander": "", "team": 0, "intercepted": false})
	var near := await _next_said(n3, 7.0)
	_parrot.set("perch", p.global_position + Vector3(0.0, 0.0, 30.0))
	var n4: int = (_parrot.get("said") as Array).size()
	var missed0: int = _parrot.get("missed")
	card.line_shown.emit({"text": "Too far away to hear me.", "announcer": true, "commander": "", "team": 0, "intercepted": false})
	await sim_seconds(7.0)
	check("range: at 20 m the player hears the repeat; at 30 m it is not shown (no subtitle, no bark)",
		not near.is_empty() and (_parrot.get("said") as Array).size() == n4 and int(_parrot.get("missed")) == missed0 + 1)
	await _done()

func _done() -> void:
	await unboot()
	MapRegistry.reset()

## The next repeat after `n0` repeats, or {} after `limit` seconds
func _next_said(n0: int, limit: float) -> Dictionary:
	var waited := 0
	while waited < roundi(limit * 60.0):
		await physics_frame
		waited += 1
		var said: Array = _parrot.get("said")
		if said.size() > n0:
			return said[n0]
	return {}

func _clean(w: String) -> String:
	var out := ""
	for i in w.length():
		var c := w[i]
		if c.to_lower() != c.to_upper() or c.is_valid_int():
			out += c.to_lower()
	return out

func _words_of(text: String) -> Array:
	return Array(text.split(" ", false)).map(func(w: String) -> String: return _clean(w)).filter(func(w: String) -> bool: return w != "")

func _has_name(text: String, names: Array) -> bool:
	var words := _words_of(text)
	for n: String in names:
		var parts := _words_of(n)
		if parts.is_empty():
			continue
		if text.to_lower().contains(n.to_lower()) or parts.any(func(w: String) -> bool: return words.has(w)):
			return true
	return false

func _draw_calls(node: Node) -> int:
	var total := 0
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		if (mi as MeshInstance3D).visible and (mi as MeshInstance3D).mesh:
			total += (mi as MeshInstance3D).mesh.get_surface_count()
	return total
