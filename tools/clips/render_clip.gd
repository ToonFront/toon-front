extends SceneTree
# Renders one planned clip with Godot's Movie Maker, in a real window (run it under a headless mutter):
#   godot --display-driver x11 --path . --resolution 1080x1920 --write-movie /abs/raw.avi --fixed-fps 60 \
#         --script tools/clips/render_clip.gd -- plan=/abs/plan.json index=0 orient=vertical meta=/abs/raw.json
#
# The movie starts with black frames while the stage loads and the shaders compile; the gameplay starts at the
# frame printed as CLIP_START_FRAME (also in the meta file), and the finisher cuts there.
# No HUD: the clip shows a large kill feed of its own, in the platforms' safe zone. The meta file says where it was
# drawn, whether the hero and the victim were on screen (and not behind a wall or another unit) at the decisive
# instant, how much of any frame a unit near the lens filled, and which frames ran in slow motion (sound included).

const WARMUP_FRAMES: int = 45
const FEED_ROWS: int = 3
const FEED_SECONDS: float = 4.5
const FONT_PATHS: Array[String] = ["/usr/share/fonts/julietaula-montserrat-fonts/Montserrat-ExtraBold.otf", "/usr/share/fonts/open-sans/OpenSans-Bold.ttf"]

## A large kill feed for a phone screen: newest on top, the hero's kills on gold
class Feed extends Control:
	var rec: ReplayRecording
	var hero_id: int = -1
	var font: Font
	var font_px: int = 40
	var rows: Array = []
	## Every pixel this feed has drawn on, over the whole clip
	var drawn := Rect2()

	func on_event(e: Array) -> void:
		if int(e[1]) != ReplayRecording.Kind.KILL:
			return
		var killer := int(e[3])
		rows.push_front({"killer": rec.unit_name(killer) if killer >= 0 else "", "victim": rec.unit_name(int(e[2])), "kt": rec.unit_team(killer),
			"vt": rec.unit_team(int(e[2])), "head": bool(e[4]), "hero": killer == hero_id, "age": 0.0})
		rows = rows.slice(0, FEED_ROWS)
		queue_redraw()

	func _process(delta: float) -> void:
		if rows.is_empty():
			return
		for r: Dictionary in rows:
			r["age"] += delta
		rows = rows.filter(func(r: Dictionary) -> bool: return r["age"] < FEED_SECONDS)
		queue_redraw()

	func _draw() -> void:
		var y := 0.0
		var pad := font_px * 0.35
		for r: Dictionary in rows:
			var alpha := clampf((FEED_SECONDS - r["age"]) / 0.6, 0.0, 1.0) * clampf(r["age"] / 0.12, 0.0, 1.0)
			var parts: Array = []
			if r["killer"] != "":
				parts = [[r["killer"], KillFeed.team_color(r["kt"])], ["  headshot  " if r["head"] else "  dropped  ", KillFeed.GOLD if r["head"] else KillFeed.PLAIN], [r["victim"], KillFeed.team_color(r["vt"])]]
			else:
				parts = [[r["victim"], KillFeed.team_color(r["vt"])], ["  went down", KillFeed.PLAIN]]
			var width := 0.0
			for p: Array in parts:
				width += font.get_string_size(p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
			var box := Rect2(0.0, y, width + pad * 2.0, font_px * 1.45)
			draw_rect(box, Color(0.36, 0.27, 0.04, 0.82 * alpha) if r["hero"] else Color(0.04, 0.07, 0.13, 0.72 * alpha))
			drawn = drawn.merge(Rect2(position + box.position, box.size)) if drawn.has_area() else Rect2(position + box.position, box.size)
			var x := pad
			var base := y + font_px * 1.08
			for p: Array in parts:
				var colour: Color = p[1]
				colour.a = alpha
				draw_string_outline(font, Vector2(x, base), p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_px, maxi(4, font_px / 6), Color(0, 0, 0, 0.75 * alpha))
				draw_string(font, Vector2(x, base), p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_px, colour)
				x += font.get_string_size(p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
			y += font_px * 1.6

var _args: Dictionary = {}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		if kv.size() == 2:
			_args[kv[0]] = kv[1]
	GameSettings.config_path = "" # never the player's settings file
	_run()

static func clip_font() -> Font:
	for path in FONT_PATHS:
		if FileAccess.file_exists(path):
			var f := FontFile.new()
			if f.load_dynamic_font(path) == OK:
				return f
	return ThemeDB.fallback_font

func _run() -> void:
	await process_frame
	var wall0 := Time.get_ticks_msec()
	var plans = JSON.parse_string(FileAccess.get_file_as_string(_args.get("plan", "")))
	var plan: Dictionary = plans[int(_args.get("index", "0"))]
	var vertical: bool = _args.get("orient", "vertical") == "vertical"
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED # the overlay draws in real pixels
	var size := Vector2(root.size)
	var cover := CanvasLayer.new()
	cover.layer = 120
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.size = size
	cover.add_child(black)
	root.add_child(cover)

	var rec := ReplayRecording.load_file(plan["rec"])
	var stage := ReplayWorld.build_stage(self, plan["map"])
	await process_frame
	# FeelLayer/ConsentPanel: the statistics question exists once a PostHog key is set; a clip never shows it
	for ui in ["HUD", "GameOverScreen", "PauseMenu", "TouchControls", "FeelLayer/ConsentPanel"]:
		var node := stage.get_node_or_null(ui)
		if node:
			node.set("visible", false)
			node.process_mode = Node.PROCESS_MODE_DISABLED if ui != "HUD" else Node.PROCESS_MODE_INHERIT
	var replay := ReplayPlayer.new()
	replay.drive_flags = true
	replay.game_manager = stage.get_node("GameManager") as GameManager
	stage.add_child(replay)
	var director := ReplayCamera.new()
	stage.add_child(director)
	var flag_positions: Array = (rec.meta["flags"] as Array).map(func(f: Dictionary) -> Vector3: return f["pos"])
	director.setup(replay, plan, flag_positions, vertical, String(plan.get("style", {}).get("camera", "follow")))
	director.make_current()

	var layer := CanvasLayer.new()
	layer.layer = 50
	root.add_child(layer)
	var feed := Feed.new()
	feed.rec = rec
	feed.hero_id = int(plan["hero"])
	feed.font = clip_font()
	feed.font_px = roundi(size.y * (0.026 if vertical else 0.036))
	feed.position = Vector2(size.x * 0.06, size.y * (0.12 if vertical else 0.07))
	feed.size = Vector2(size.x * 0.78, size.y * 0.3)
	feed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(feed)
	replay.event_fired.connect(feed.on_event)

	var clip_start := float(plan["clip_start"])
	var clip_end := float(plan["clip_end"])
	var key_time := float(plan["key_time"])
	var slow: Array = plan["slow"]
	replay.play(rec, clip_start, clip_end)
	replay.playing = false # driven frame by frame below
	for i in WARMUP_FRAMES: # the same instant over and over: shaders compile, clips blend in, the camera settles
		replay.advance(0.0)
		director.frame(1.0 / 60.0)
		await process_frame
	cover.visible = false
	director.start_intro(1.4)
	var start_frame := Engine.get_frames_drawn()
	print("CLIP_START_FRAME %d" % start_frame)
	var key := {}
	var shots := {}
	var slow_audio := {"frames": [], "speed": 1.0, "audio_speed": 1.0}
	var crowd := {"worst_share": 0.0, "worst_unit": "", "worst_frame": -1, "nearest_gap_m": INF, "hero_blocked_frames": 0, "frames": 0}
	while replay.time < clip_end - 0.0001:
		var speed: float = float(slow[2]) if replay.time >= float(slow[0]) - 0.0001 and replay.time < float(slow[1]) - 0.0001 else 1.0
		Engine.time_scale = speed
		AudioServer.playback_speed_scale = speed # slow motion sounds slow: half speed, an octave down
		if speed != 1.0: # for the gate: which movie frames ran slow, and what the sound really ran at
			var f := Engine.get_frames_drawn() - start_frame
			slow_audio["frames"] = [f if slow_audio["frames"].is_empty() else slow_audio["frames"][0], f + 1]
			slow_audio["audio_speed"] = AudioServer.playback_speed_scale
			slow_audio["speed"] = speed
		var before := replay.time
		replay.advance(speed / 60.0)
		director.frame(1.0 / 60.0)
		shots[director.shot] = int(shots.get(director.shot, 0)) + 1
		if key.is_empty() and before < key_time + 0.0001 and replay.time >= key_time - 0.0001:
			key = _key_moment(replay, director, plan, start_frame)
		# what the gate needs about crowding, measured on the real lens every frame
		var c := director.crowding()
		crowd["frames"] += 1
		crowd["nearest_gap_m"] = minf(crowd["nearest_gap_m"], c["gap"])
		crowd["hero_blocked_frames"] += int(c["blocker"] != "")
		if c["share"] > crowd["worst_share"]:
			crowd["worst_share"] = c["share"]
			crowd["worst_unit"] = c["unit"]
			crowd["worst_frame"] = Engine.get_frames_drawn() - start_frame
		await process_frame
	Engine.time_scale = 1.0
	AudioServer.playback_speed_scale = 1.0
	var end_frame := Engine.get_frames_drawn()
	print("CLIP_END_FRAME %d" % end_frame)
	var meta := {"id": plan["id"], "orient": "vertical" if vertical else "landscape", "size": [size.x, size.y], "fps": 60,
		"start_frame": start_frame, "end_frame": end_frame, "frames": end_frame - start_frame, "key": key, "shots": shots, "camera": director.style, "crowd": crowd, "slow_audio": slow_audio,
		"feed_rect": [feed.drawn.position.x, feed.drawn.position.y, feed.drawn.size.x, feed.drawn.size.y], "feed_font_px": feed.font_px,
		"render_wall_s": (Time.get_ticks_msec() - wall0) / 1000.0}
	var out := FileAccess.open(_args.get("meta", ""), FileAccess.WRITE)
	if out:
		out.store_string(JSON.stringify(meta, "  "))
		out.close()
	print("CLIP_DONE %s frames=%d key=%s" % [plan["id"], end_frame - start_frame, JSON.stringify(key)])
	quit(0)

# A unit is seen when its body (the first point) is on screen and its body or its head is clear of walls and of
# other units: a victim shot over cover shows the head
func _seen(director: ReplayCamera, unit: Node3D, points: Array) -> Dictionary:
	var out := director.sees(points[0])
	var clear := points.filter(func(p: Vector3) -> bool: return not director.sees(p)["occluded"] and director.unit_between(p) == "")
	out["occluded"] = clear.is_empty() and points.all(func(p: Vector3) -> bool: return director.sees(p)["occluded"])
	out["unit_between"] = "" if not clear.is_empty() else director.unit_between(points[0])
	out["clear_points"] = clear.size()
	return out

# At the decisive instant: is the hero on screen, is the victim, and is a wall in the way of either
func _key_moment(replay: ReplayPlayer, director: ReplayCamera, plan: Dictionary, start_frame: int) -> Dictionary:
	var out := {"frame": Engine.get_frames_drawn() - start_frame, "time": replay.time, "shot": director.shot, "hero_seen_ago": minf(99.0, replay.time - director.hero_seen_at)}
	var hero := replay.puppet(int(plan["hero"]))
	out["hero"] = _seen(director, hero, [director.hero_probe(hero), hero.global_position + Vector3(0.0, 1.6, 0.0)]) if hero else {"on_screen": false, "missing": true}
	var victim_id := int(plan["key_victim"])
	if victim_id >= 0:
		var victim := replay.puppet(victim_id)
		out["victim"] = _seen(director, victim, [victim.global_position + Vector3(0.0, 0.8, 0.0), victim.global_position + Vector3(0.0, 1.55, 0.0)]) if victim else {"on_screen": false, "missing": true}
	return out
