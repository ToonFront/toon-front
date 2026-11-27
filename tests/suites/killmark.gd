extends "res://tests/lib/test_case.gd"
# The kill confirm (lane killmark): a kill by the player must read at once as "I got him", different from a hit and
# from a headshot. A player's first report (2026-11-27): the killing blow had no sign of its own.
#   1. size     the kill confirm's drawn box is >= 8 % of the screen height at 1920x1080 and at 360x640 portrait, and
#               >= 80 % of its stroke lies outside the headshot X's box in every frame of a killing headshot
#   2. time     fully visible >= 0.5 s, gone by 1.2 s
#   3. differs  not an X (<= 25 % of its stroke within 15 deg of a diagonal) and not red: hue 25-75 deg, a colour distance
#               > 0.3 from both X colours, and >= 2x the luminance of the head X's red (it stays apart without hue)
#   4. word     a pop word beside the crosshair in the game's own type, >= 4 % of the height, never over the aim box
#               (a square of 10 % of the height round the crosshair)
#   5. feed     the feed row where the player is the killer has a style of its own (not that of a row where the player
#               fell, nor that of a row without the player) and stays >= 4 s, even when 7 more kills follow at once
#   6. sound    the kill sound plays on every player kill (a flag chime in the same frame does not cut it), is >= 3 dB
#               louder than either hit sound (the loudest 50 ms, RMS, with each player's volume) and rises in pitch
#               (>= 5 semitones) where the hit sounds stay flat (< 2)
#   8. replay   "Watch the finish" shows the kill confirm for the followed unit's kills only
#   9. place    the kill confirm sits on the crosshair at both screen sizes (its origin within 1 px of the screen centre
#               and of the hit X): on the base it sat at the screen's top-left corner, so the player saw no kill sign
# Item 7 (online) is tests/suites/killmark_net.gd. The rendered-frame measure of items 1 and 3 is tools/killmark_sheet.gd.

const SCREENS := [["desktop 1920x1080", Vector2i(1920, 1080)], ["phone portrait 360x640", Vector2i(360, 640)]]
const BOX_SHARE := 0.08
const OUTSIDE_X := 0.80
const FULL_S := 0.5
const GONE_S := 1.2
const DIAG_DEG := 15.0
const DIAG_SHARE := 0.25
const WORD_SHARE := 0.04
const AIM_BOX_SHARE := 0.10
const FEED_S := 4.0
const LOUDER_DB := 3.0
const RISE_ST := 5.0
const FLAT_ST := 2.0

func run() -> void:
	timeout_sec = 420.0
	await boot(61)
	await freeze_ai()
	var hud: HUD = main_node.get_node("HUD")
	var km: Control = hud.get("kill_marker")
	if not check("the HUD has a kill marker", km != null):
		return
	await _size(hud, km)
	await _time(km)
	_differs(km)
	await _word(km)
	await _feed(hud)
	await _sound(hud, km)
	await _replay()

# ---- geometry: the stroke as sample points [point, half width] at scale 1 -------------------------------------

## The kill confirm's stroke at canvas height `h`: from its own geometry() when it has one, else from the old
## constants (four arcs of RADIUS on the diagonals): the fail-first run measures the shipped marker
func strokes(km: Control, h: float) -> Array:
	var out: Array = []
	if km.has_method("geometry"):
		var g: Dictionary = km.call("geometry", h)
		for arc: Array in g["arcs"]:
			var c := deg_to_rad(float(arc[0]))
			var half := deg_to_rad(float(arc[1]))
			for i in 49:
				var a := c - half + 2.0 * half * i / 48.0
				out.append([Vector2.from_angle(a) * float(arc[2]), float(arc[3]) * 0.5 + 1.0])
		for tk: Array in g["ticks"]:
			for i in 17:
				out.append([(tk[0] as Vector2).lerp(tk[1], i / 16.0), float(tk[2]) * 0.5 + 1.0])
		return out
	var consts: Dictionary = km.get_script().get_script_constant_map()
	var half := deg_to_rad(float(consts["ARC_DEG"]) * 0.5)
	for centre: float in consts["CENTRES_DEG"]:
		var c := deg_to_rad(centre)
		for i in 49:
			var a := c - half + 2.0 * half * i / 48.0
			out.append([Vector2.from_angle(a) * float(consts["RADIUS"]), float(consts["WIDTH"]) * 0.5 + 1.0])
	return out

## The ink of each sample: its centre and the 8 points of its width round it
func ink(samples: Array) -> Array:
	var pts: Array = []
	for s: Array in samples:
		var p: Vector2 = s[0]
		var w: float = s[1]
		pts.append(p)
		for k in 8:
			pts.append(p + Vector2.from_angle(k * PI / 4.0) * w)
	return pts

func box_of(pts: Array) -> Rect2:
	var r := Rect2(pts[0], Vector2.ZERO)
	for p: Vector2 in pts:
		r = r.expand(p)
	return r

## The head X's drawn box at scale 1 (its arms plus the dark under-stroke)
func head_box() -> Rect2:
	var half := (HitMarker.HEAD_OUTER + 1.0) * 0.7072 + (HitMarker.HEAD_WIDTH + 2.0) * 0.5
	return Rect2(-half, -half, 2.0 * half, 2.0 * half)

# ---- 1. size -----------------------------------------------------------------------------------------------------

func _size(hud: HUD, km: Control) -> void:
	var was := root.size
	for s: Array in SCREENS:
		root.size = s[1]
		await frames(2)
		var h := km.get_viewport_rect().size.y
		var box := box_of(ink(strokes(km, h)))
		var share := maxf(box.size.x, box.size.y) / h
		check("1. %s: the kill confirm's drawn box is >= %d %% of the screen height" % [s[0], int(BOX_SHARE * 100)], share >= BOX_SHARE,
			"%.1f x %.1f px of a %.0f px canvas height = %.1f %%" % [box.size.x, box.size.y, h, 100.0 * share])
		metric("box_share_%s" % ("portrait" if s[1].y > s[1].x else "desktop"), share)
		# 9. place: the strokes are drawn round the node's (0, 0), so the node itself must sit on the crosshair. The first
		# rendered sheet showed it at the screen's top-left corner, under the minimap (on the base too): checks 1-4 measure
		# the strokes and passed all the same.
		var centre := km.get_viewport_rect().size * 0.5
		var at: Vector2 = km.get_global_transform().origin
		var hit_at: Vector2 = hud.hit_marker.get_global_transform().origin
		check("9. %s: the kill confirm sits on the crosshair (its origin within 1 px of the screen centre and of the hit X)" % s[0],
			at.distance_to(centre) <= 1.0 and at.distance_to(hit_at) <= 1.0, "kill confirm %s, hit X %s, centre %s" % [at, hit_at, centre])
	root.size = was
	await frames(2)
	# a killing headshot: both flash in the same frame; every frame of the first 0.5 s, the stroke outside the X's box
	var h := km.get_viewport_rect().size.y
	var pts := ink(strokes(km, h))
	hud.show_hit_marker(true)
	km.call("flash")
	var worst := 1.0
	var worst_t := 0.0
	for f in 31:
		var xb := head_box()
		xb = Rect2(xb.position * hud.hit_marker.scale.x, xb.size * hud.hit_marker.scale.x)
		var outside := 0
		for p: Vector2 in pts:
			if not xb.has_point(p * km.scale.x):
				outside += 1
		var share := float(outside) / pts.size()
		if share < worst:
			worst = share
			worst_t = f / 60.0
		await frames(1)
	check("1. a killing headshot: >= %d %% of the kill confirm lies outside the head X's box in every frame" % int(OUTSIDE_X * 100), worst >= OUTSIDE_X,
		"worst %.1f %% at %.2f s" % [100.0 * worst, worst_t])
	metric("outside_head_x_worst", worst)
	await sim_seconds(1.5)

# ---- 2. time -----------------------------------------------------------------------------------------------------

func _time(km: Control) -> void:
	km.call("flash")
	var full := 0.0
	var gone := -1.0
	for f in 120:
		await frames(1)
		var a := km.modulate.a
		if a >= 0.95 and gone < 0.0:
			full = (f + 1) / 60.0
		if a <= 0.02 and gone < 0.0:
			gone = (f + 1) / 60.0
	check("2. the kill confirm stays fully visible >= %.1f s" % FULL_S, full >= FULL_S, "full for %.2f s" % full)
	check("2. and is gone by %.1f s (it must not hide the next target)" % GONE_S, gone > 0.0 and gone <= GONE_S, "gone at %.2f s" % gone)
	metric("full_s", full)
	metric("gone_s", gone)

# ---- 3. differs --------------------------------------------------------------------------------------------------

func _differs(km: Control) -> void:
	var pts := strokes(km, km.get_viewport_rect().size.y)
	var near_diag := 0
	for s: Array in pts:
		var a := fposmod(rad_to_deg((s[0] as Vector2).angle()), 90.0)
		if absf(a - 45.0) <= DIAG_DEG:
			near_diag += 1
	var share := float(near_diag) / pts.size()
	check("3. its shape is not an X: <= %d %% of its stroke lies within %d deg of a diagonal" % [int(DIAG_SHARE * 100), int(DIAG_DEG)], share <= DIAG_SHARE,
		"%.1f %% (an X: 100 %%)" % (100.0 * share))
	var kc: Color = km.get_script().get_script_constant_map().get("COLOR", Color.WHITE)
	var head := HitMarker.HEAD_COLOR
	var body := HitMarker.BODY_COLOR
	var d_head := Vector3(kc.r, kc.g, kc.b).distance_to(Vector3(head.r, head.g, head.b))
	var d_body := Vector3(kc.r, kc.g, kc.b).distance_to(Vector3(body.r, body.g, body.b))
	var hue := kc.h * 360.0
	var lum := luminance(kc) / maxf(0.001, luminance(head))
	check("3. its colour is not red and not the body's white: hue 25-75 deg, distance > 0.3 from both X colours, >= 2x the red's luminance",
		hue >= 25.0 and hue <= 75.0 and d_head > 0.3 and d_body > 0.3 and lum >= 2.0,
		"hue %.0f deg, distance %.2f (head) %.2f (body), luminance %.1fx" % [hue, d_head, d_body, lum])

static func luminance(c: Color) -> float:
	var lin := func(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)

# ---- 4. the word -------------------------------------------------------------------------------------------------

func _word(km: Control) -> void:
	var was := root.size
	if not check("4. the kill confirm shows a pop word (word_rect, text)", km.has_method("word_rect") and str(km.get("word")) != ""):
		return
	var font: Font = km.get_theme_default_font()
	check("4. the word is set in the game's own type (the theme's default font)", km.call("word_font") == font)
	for s: Array in SCREENS:
		root.size = s[1]
		await frames(2)
		var h := km.get_viewport_rect().size.y
		var r: Rect2 = km.call("word_rect", h)
		var aim := Rect2(-0.5 * AIM_BOX_SHARE * h, -0.5 * AIM_BOX_SHARE * h, AIM_BOX_SHARE * h, AIM_BOX_SHARE * h)
		var screen := Rect2(-0.5 * km.get_viewport_rect().size, km.get_viewport_rect().size)
		check("4. %s: the word \"%s\" is >= %d %% of the height (cap height), off the aim box and on the screen" % [s[0], km.get("word"), int(WORD_SHARE * 100)],
			float(km.call("word_cap", h)) / h >= WORD_SHARE and not r.intersects(aim) and screen.encloses(r),
			"cap %.1f px = %.1f %%, word %s, aim box %s" % [km.call("word_cap", h), 100.0 * float(km.call("word_cap", h)) / h, str(r), str(aim)])
		# the pop starts larger: still off the aim box at the first frame
		var pop := float(km.get_script().get_script_constant_map().get("POP", 1.0))
		var r0 := Rect2(r.position * pop, r.size * pop)
		check("4. %s: at the pop's first frame too" % s[0], not r0.intersects(aim), str(r0))
	root.size = was
	await frames(2)

# ---- 5. the feed -------------------------------------------------------------------------------------------------

func style_of(entry: Dictionary) -> String:
	var kf: GDScript = load("res://scripts/killmark/killmark_feed.gd") if ResourceLoader.exists("res://scripts/killmark/killmark_feed.gd") else null
	if kf:
		var st: Dictionary = kf.call("style", entry)
		return "%s|%s" % [str(st["back"]), str(st.get("border", "none"))]
	return "mine" if entry["mine"] else "plain" # the shipped feed: one style for every row with the player in it

func _feed(hud: HUD) -> void:
	var p := player()
	var feed: KillFeed = hud.kill_feed
	var foes: Array = team_units(BaseCharacter.Team.RED)
	var mates: Array = team_units(BaseCharacter.Team.BLUE).filter(func(c): return c != p)
	feed.entries.clear()
	feed.add_kill(foes[0], p, false)
	var by_me: Dictionary = feed.entries[0]
	feed.add_kill(p, foes[1], false)
	var on_me: Dictionary = feed.entries[0]
	feed.add_kill(foes[2], mates[0], false)
	var other: Dictionary = feed.entries[0]
	var s_me := style_of(by_me)
	check("5. the feed row where the player is the killer has a style of its own", s_me != style_of(on_me) and s_me != style_of(other),
		"mine %s, fell %s, other %s" % [s_me, style_of(on_me), style_of(other)])
	feed.entries.clear()
	feed.add_kill(foes[0], p, true)
	await sim_seconds(0.5)
	for i in 6:
		feed.add_kill(foes[(i + 1) % foes.size()], mates[i % mates.size()], false)
		await sim_seconds(0.25)
	await sim_seconds(FEED_S - 0.5 - 1.5 - 0.1)
	feed.add_kill(foes[0], mates[0], false) # one more just before the 4 s mark
	await sim_seconds(0.15)
	var age := -1.0
	for e: Dictionary in feed.entries:
		if e["killer"] == p.character_name:
			age = e["age"]
	check("5. the player's kill stays in the feed >= %.0f s, even when 7 more kills follow" % FEED_S, age >= FEED_S,
		"own row %s at %.2f s, %d rows" % ["present" if age >= 0.0 else "gone", age, feed.entries.size()])
	feed.entries.clear()

# ---- 6. the sound ------------------------------------------------------------------------------------------------

## [samples (float, -1..1), rate] of a 16-bit mono PCM .wav
static func wav(path: String) -> Array:
	var f := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.READ)
	if f == null:
		return [PackedFloat32Array(), 44100]
	var bytes := f.get_buffer(f.get_length())
	var rate := bytes.decode_u32(24)
	var i := 12
	var out := PackedFloat32Array()
	while i + 8 <= bytes.size():
		var id := bytes.slice(i, i + 4).get_string_from_ascii()
		var n := bytes.decode_u32(i + 4)
		if id == "data":
			out.resize(n / 2)
			for k in n / 2:
				out[k] = bytes.decode_s16(i + 8 + 2 * k) / 32768.0
			break
		i += 8 + n + (n & 1)
	return [out, rate]

## The loudest 50 ms of a sound, RMS, in dB
static func loudest_db(s: PackedFloat32Array, rate: int) -> float:
	var w := int(rate * 0.05)
	var best := 0.0
	var i := 0
	while i + w <= maxi(w, s.size()):
		var sum := 0.0
		for k in range(i, mini(i + w, s.size())):
			sum += s[k] * s[k]
		best = maxf(best, sqrt(sum / w))
		i += 200
	return 20.0 * log(maxf(best, 1e-6)) / log(10.0)

## The pitch (Hz) of each 23 ms window loud enough to hear (within 20 dB of the loudest), by autocorrelation
static func pitch_track(s: PackedFloat32Array, rate: int) -> Array:
	var w := 1024
	var peak := 0.0
	for v in s:
		peak = maxf(peak, absf(v))
	var out: Array = []
	var i := 0
	while i + w + 400 <= s.size():
		var e := 0.0
		for k in w:
			e += s[i + k] * s[i + k]
		if sqrt(e / w) >= peak * 0.07:
			# the shortest lag whose correlation is within 10 % of the best: the period, not a multiple of it
			var rs := PackedFloat32Array()
			rs.resize(400)
			var top := 0.0
			var first := -1
			for lag in range(8, 400):
				var r := 0.0
				for k in range(0, w, 2):
					r += s[i + k] * s[i + k + lag]
				rs[lag] = r
				if first < 0:
					if r < 0.0:
						first = lag
					continue
				top = maxf(top, r)
			var best_lag := -1
			for lag in range(maxi(first, 9), 399):
				if rs[lag] >= 0.9 * top and rs[lag] >= rs[lag - 1] and rs[lag] >= rs[lag + 1]:
					best_lag = lag
					break
			if best_lag > 0:
				out.append(float(rate) / best_lag)
		i += w
	return out

static func semitones(a: float, b: float) -> float:
	return 12.0 * log(b / a) / log(2.0)

func _sound(hud: HUD, km: Control) -> void:
	var p := player()
	var foe: BaseCharacter = team_units(BaseCharacter.Team.RED)[0]
	var sound: AudioStreamPlayer = km.get("sound") if km.get("sound") != null else hud.event_player
	# every kill: a flag chime that fires in the same frame does not cut it
	hud.call("_on_unit_killed", foe, p, false)
	hud.call("_play_event", HUD.SFX_CAPTURE)
	var kill_stream: AudioStream = km.get_script().get_script_constant_map().get("SOUND", HUD.SFX_KILL)
	check("6. the kill sound plays on a player kill, and a flag chime in the same frame does not cut it", sound.playing and sound.stream == kill_stream,
		"playing %s, stream %s" % [sound.playing, sound.stream.resource_path if sound.stream else "none"])
	await sim_seconds(0.6)
	var counted: Variant = km.get("sounds_played")
	var before := int(counted) if counted != null else -1
	for i in 3:
		hud.call("_on_unit_killed", foe, p, i == 1)
		await frames(6)
	check("6. three kills in a row: the kill sound starts three times", counted != null and int(km.get("sounds_played")) - before == 3, "%s -> %s" % [before, km.get("sounds_played")])
	# loudness: the loudest 50 ms, with the player's volume
	var k := wav(kill_stream.resource_path)
	var t := wav(HUD.SFX_HIT_TICK.resource_path)
	var g := wav(HUD.SFX_HIT_PING.resource_path)
	var k_db := loudest_db(k[0], k[1]) + sound.volume_db
	var t_db := loudest_db(t[0], t[1]) + hud.tick_player.volume_db
	var g_db := loudest_db(g[0], g[1]) + hud.ping_player.volume_db
	check("6. the kill sound is >= %.0f dB louder than either hit sound (loudest 50 ms, RMS, with each player's volume)" % LOUDER_DB,
		k_db - maxf(t_db, g_db) >= LOUDER_DB, "kill %.1f dB, body tick %.1f dB, head ping %.1f dB" % [k_db, t_db, g_db])
	metric("kill_over_hit_db", k_db - maxf(t_db, g_db))
	var kp := pitch_track(k[0], k[1])
	var tp := pitch_track(t[0], t[1])
	var gp := pitch_track(g[0], g[1])
	var k_rise := semitones(kp[0], kp.max()) if kp.size() >= 2 else 0.0
	var spread := func(track: Array) -> float: return semitones(track.min(), track.max()) if track.size() >= 1 else 99.0
	check("6. a different pitch shape: the kill rises >= %.0f semitones, the hit sounds stay within %.0f" % [RISE_ST, FLAT_ST],
		k_rise >= RISE_ST and spread.call(tp) < FLAT_ST and spread.call(gp) < FLAT_ST,
		"kill %s Hz (+%.1f st), tick %s, ping %s" % [str(kp.map(func(v): return roundi(v))), k_rise, str(tp.map(func(v): return roundi(v))), str(gp.map(func(v): return roundi(v)))])

# ---- 8. the replay -----------------------------------------------------------------------------------------------

func markers(under: Node) -> Array:
	return under.find_children("*", "Control", true, false).filter(func(n: Node) -> bool: return n is KillMarker)

func _replay() -> void:
	await unboot()
	await boot(5)
	await freeze_ai()
	var watch := main_node.get_node_or_null("MatchReplay") as MatchReplay
	var recorder := main_node.get_node_or_null("ReplayRecorder") as ReplayRecorder
	if not check("8. the match carries the finish replay and its recorder", watch != null and recorder != null):
		return
	await sim_seconds(6.0)
	var clip := recorder.last_seconds(5.0)
	var ids: Array = clip.units.keys()
	var blue: Array = ids.filter(func(id: int) -> bool: return clip.unit_team(id) == 0)
	var red: Array = ids.filter(func(id: int) -> bool: return clip.unit_team(id) == 1)
	var hero: int = blue[0]
	var t0 := clip.start_time()
	# the hero's two kills and two kills by others, at known times
	var staged := [[t0 + 1.0, hero, red[0]], [t0 + 2.0, blue[1], red[1]], [t0 + 3.0, red[2], blue[2]], [t0 + 3.8, hero, red[3]]]
	for s: Array in staged:
		clip.add_event([s[0], ReplayRecording.Kind.KILL, s[2], s[1], false, "SMG", 10.0, 100.0])
	clip.events.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	watch.play(clip, {"id": hero, "name": clip.unit_name(hero), "reason": "test"}, "TEST")
	if not check("8. the finish replay plays", watch.active):
		return
	var flashes: Array = [] # replay time of each kill confirm's start
	var shown_at := -1
	var prev := 0
	for f in roundi(5.5 * 60.0):
		await process_frame
		if not watch.active:
			break
		var total := 0
		for km: Node in markers(watch.replay):
			total += int(km.get("shown"))
		if total > prev:
			flashes.append(watch.replay.time)
			prev = total
		shown_at = f
	var want := [t0 + 1.0, t0 + 3.8]
	var ok := flashes.size() == 2
	for i in mini(flashes.size(), 2):
		ok = ok and absf(flashes[i] - want[i]) < 0.1
	check("8. the replay shows the kill confirm for the followed unit's 2 kills and not for the other 2", ok,
		"flashes at %s, the hero's kills at %s" % [str(flashes.map(func(v): return snappedf(v - t0, 0.01))), str(want.map(func(v): return snappedf(v - t0, 0.01)))])
	watch.finish(true)
	await frames(2)
	check("8. the replay's kill confirm goes with the replay", markers(main_node).size() == 1)
