extends SceneTree
# Reads every recording in a folder, finds the moments (ReplayHighlights), picks the best `top` for variety and
# lays out each clip's timeline for the renderer: where it starts and ends, the slow motion round the decisive
# instant, the wide shots on captures, the kills the camera must frame.
#   godot --headless --path . --script tools/clips/plan_clips.gd -- recs=/abs/dir out=/abs/plan.json [top=6]
#
# The video of a clip: (clip_end - clip_start) of play + the slow-motion stretch played twice as long + END_CARD.

const PRE_ROLL: float = 2.5
const TAIL: float = 1.8
const SLOW: Vector3 = Vector3(0.6, 0.45, 0.5) # seconds before the key instant, seconds after it, speed
const END_CARD: float = 1.5
const LENGTH: Vector2 = Vector2(9.0, 25.0) # seconds of video a clip may last
const WIDE_NEAR_M: float = 25.0 # a capture this close to the hero gets a wide shot
const WIDE: Vector2 = Vector2(1.4, 1.6) # the wide shot runs this long before and after the capture

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	if args.get("selftest", "") == "1":
		quit(_selftest())
		return
	var dir: String = args.get("recs", "")
	var out: String = args.get("out", "")
	var top := int(args.get("top", "6"))
	var history := load_history(args.get("history", ""))
	var pool: Array = []
	var recs := {}
	for file in DirAccess.get_files_at(dir):
		if not file.ends_with(".tfr"):
			continue
		var path := dir.path_join(file)
		var rec := ReplayRecording.load_file(path)
		if rec == null:
			print("SKIP unreadable recording ", path)
			continue
		recs[path] = rec
		for m: Dictionary in ReplayHighlights.find(rec):
			m["match"] = file.get_basename()
			m["rec"] = path
			m["map"] = rec.meta.get("map", "")
			pool.append(m)
	print("PLAN %d recordings, %d moments, %d clips in the history" % [recs.size(), pool.size(), history.size()])
	var plan := select(ReplayHighlights.pick(pool.filter(func(x: Dictionary) -> bool: return _fits(x)), top * 4), top, history)
	plan = plan.map(func(m: Dictionary) -> Dictionary: return _with_style(_layout(m, recs[m["rec"]]), m["style"]))
	for c: Dictionary in plan:
		print("CLIP %s score=%.0f video=%.1fs camera=%s hook=%s/%s layout=%s  %s | %s" % [c["id"], c["score"], c["video_seconds"], c["style"]["camera"],
			c["style"]["hook_type"], c["style"]["hook_colour"], c["style"]["layout"], c["hook"], c["caption"]])
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string(JSON.stringify(plan, "  "))
	f.close()
	quit(0 if plan.size() > 0 else 1)

static func load_history(path: String) -> Array:
	if path == "" or not FileAccess.file_exists(path):
		return []
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data.get("clips", []) if data is Dictionary else []

## Walks the ranked moments and gives each a seeded style; a moment the variety gate allows no style for is
## passed over (and said so), and the next one is taken, until `top` are chosen
static func select(ranked: Array, top: int, history: Array) -> Array:
	var used := ClipStyles.used_texts(history)
	var batch: Array = []
	var chosen: Array = []
	for m: Dictionary in ranked:
		if chosen.size() >= top:
			break
		var rng := RandomNumberGenerator.new()
		rng.seed = hash("%s|%s|%.2f" % [m.get("match", ""), m["kind"], float(m["key_time"])])
		var style := ClipStyles.choose(m, batch, used, rng)
		if style.has("rejected"):
			print("VARIETY skip %s %s %s at %.1f: %s" % [m.get("match", ""), m["kind"], m["hero_name"], float(m["key_time"]), style["rejected"]])
			continue
		style["seed"] = rng.seed
		batch.append(style)
		used[ClipStyles._key(style["hook"])] = true
		used[ClipStyles._key(style["caption"])] = true
		var c := m.duplicate()
		c["style"] = style
		chosen.append(c)
	return chosen

static func _with_style(c: Dictionary, style: Dictionary) -> Dictionary:
	c["style"] = style
	c["hook"] = style["hook"]
	c["caption"] = style["caption"]
	c["id"] = "%s-%s" % [c["id"], style["camera"]]
	return c

# The variety gate on made-up moments: eight triple kills of one map give four clips (one per camera style), no
# text repeats, a hook in the history is never used again, and the same input gives the same choices
static func _selftest() -> int:
	var fails := 0
	var moments: Array = []
	for i in 8:
		moments.append({"match": "m%d" % i, "map": "smugglers_cove", "kind": "multi_kill", "hero_name": ["Dawson", "Kane", "Pat", "Vance"][i % 4],
			"place": "at Pier Outpost" if i % 2 == 0 else "out on the flank", "count": 3, "seconds": 3.0 + i, "headshots": 0, "key_time": 30.0 + i, "score": 90.0})
	moments.append({"match": "m9", "map": "smugglers_cove", "kind": "long_range", "hero_name": "Brandt", "place": "near Ruined Bastion", "distance": 34.0,
		"weapon": "Pug Pistol", "key_time": 50.0, "score": 40.0})
	var history := [{"hook": "TRIPLE KILL", "caption": "x"}]
	var a := select(moments, 6, history)
	var b := select(moments, 6, history)
	var styles: Array = a.map(func(c: Dictionary) -> Dictionary: return c["style"])
	var problems := ClipStyles.audit(styles, history)
	var cases := [
		["eight triple kills on one map give four clips, one per camera style, and the long shot still gets in",
			a.filter(func(c: Dictionary) -> bool: return c["kind"] == "multi_kill").size() == 4 and a.any(func(c: Dictionary) -> bool: return c["kind"] == "long_range")],
		["the batch passes its own variety audit", problems.is_empty()],
		["a hook from the history is not used again", not styles.any(func(s: Dictionary) -> bool: return s["hook"] == "TRIPLE KILL")],
		["seeded: the same input gives the same choices", str(a.map(func(c: Dictionary) -> Dictionary: return c["style"])) == str(b.map(func(c: Dictionary) -> Dictionary: return c["style"]))],
		["the audit catches a repeated caption", not ClipStyles.audit(styles + [styles[0]], []).is_empty()],
		["captions name the hero as a bot and hooks are filled", styles.all(func(s: Dictionary) -> bool: return String(s["caption"]).contains("Bot ") and String(s["hook"]) != "")],
	]
	for c: Array in cases:
		fails += 0 if c[1] else 1
		print("%s  %s" % ["PASS" if c[1] else "FAIL", c[0]])
	for s: Dictionary in styles:
		print("      %s %s %s/%s %s | %s" % [s["kind"], s["camera"], s["hook_type"], s["layout"], s["hook"], s["caption"]])
	for p in problems:
		print("      audit: ", p)
	return fails

static func _fits(m: Dictionary) -> bool:
	return float(m["end"]) - float(m["start"]) + 1.0 + TAIL + SLOW.x + SLOW.y + END_CARD <= LENGTH.y

static func _video_seconds(clip_start: float, clip_end: float) -> float:
	return clip_end - clip_start + (SLOW.x + SLOW.y) * (1.0 / SLOW.z - 1.0) + END_CARD

static func _layout(m: Dictionary, rec: ReplayRecording) -> Dictionary:
	var key := float(m["key_time"])
	var pre := PRE_ROLL if m["kind"] != "capture_under_fire" else 1.0
	# the clip never opens on the hero lying dead: it starts after the hero's last respawn before the moment
	var earliest := rec.start_time()
	for e: Array in rec.events_of(ReplayRecording.Kind.RESPAWN):
		if int(e[2]) == int(m["hero"]) and float(e[0]) <= float(m["start"]):
			earliest = maxf(earliest, float(e[0]) + 0.25)
	var clip_start := maxf(earliest, float(m["start"]) - pre)
	var clip_end := minf(rec.end_time(), maxf(float(m["end"]), key) + TAIL)
	while _video_seconds(clip_start, clip_end) < LENGTH.x and clip_start > earliest + 0.01:
		clip_start = maxf(earliest, clip_start - 0.5)
	while _video_seconds(clip_start, clip_end) < LENGTH.x and clip_end < rec.end_time():
		clip_end = minf(rec.end_time(), clip_end + 0.5) # a respawn right before the moment: a longer tail instead
	while _video_seconds(clip_start, clip_end) > LENGTH.y and clip_start < float(m["start"]) - 0.6:
		clip_start += 0.25
	# what the camera must show: the hero's kills in the clip, and the captures near the hero (a wide shot each)
	var kills: Array = []
	for e: Array in rec.events_of(ReplayRecording.Kind.KILL):
		if int(e[3]) == int(m["hero"]) and float(e[0]) >= clip_start and float(e[0]) <= clip_end:
			kills.append([float(e[0]), int(e[2]), bool(e[4])])
	var wide: Array = []
	for e: Array in rec.events_of(ReplayRecording.Kind.FLAG):
		var t := float(e[0])
		if t < clip_start + 1.0 or t > clip_end - 0.5 or int(e[3]) == CapturePoint.OwnerTeam.NEUTRAL:
			continue
		var hero := rec.unit_at(int(m["hero"]), t)
		var flag_pos: Vector3 = rec.meta["flags"][int(e[2])]["pos"]
		if not hero.is_empty() and Vector2(hero["pos"].x - flag_pos.x, hero["pos"].z - flag_pos.z).length() <= WIDE_NEAR_M:
			# never over the decisive kill: the follow camera frames that one
			if absf(t - key) > WIDE.y + 0.3 or m["kind"] == "capture_under_fire":
				wide.append([t - WIDE.x, t + WIDE.y, int(e[2])])
	var key_victim := -1
	for k: Array in kills:
		if absf(float(k[0]) - key) < 0.01:
			key_victim = k[1]
	var slug := String(m["hero_name"]).to_lower().replace(" ", "_")
	return {
		"id": "%s-%s-%s-%d" % [m["match"], String(m["kind"]).replace("_", "-"), slug, roundi(key)],
		"rec": m["rec"], "match": m["match"], "seed": rec.meta.get("seed", -1), "map": rec.meta.get("map", ""),
		"kind": m["kind"], "kinds": m["kinds"], "hook": m["hook"], "caption": m["caption"], "score": m["score"],
		"hero": m["hero"], "hero_name": m["hero_name"], "team": m["team"], "victims": m["victims"], "place": m["place"],
		"key_time": key, "key_victim": key_victim, "moment": [m["start"], m["end"]],
		"clip_start": clip_start, "clip_end": clip_end, "slow": [key - SLOW.x, key + SLOW.y, SLOW.z],
		"wide": wide, "kills": kills, "end_card": END_CARD, "video_seconds": _video_seconds(clip_start, clip_end),
		"facts": _facts(m),
	}

# The numbers behind the caption, for the clip's JSON
static func _facts(m: Dictionary) -> Dictionary:
	var out := {}
	for key in ["count", "headshots", "seconds", "distance", "weapon", "hp", "hits_taken", "outnumbered", "tickets_left", "comeback_gap", "winner"]:
		if m.has(key):
			out[key] = m[key]
	return out
