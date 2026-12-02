extends "res://tests/lib/test_case.gd"
# Lane shareclip (showpiece pillar 5, rubric D2): the Play of the Match as a real clip and a link (native half; the
# browser half is tools/web/shareclip_check.mjs).
#   link   3 seeded bot matches end; their real Play of the Match packs into a link fragment of MAX_FRAGMENT (8192)
#          bytes or less; it decodes to the same moment: the hero's position at every link sample within 2 cm, the
#          slice's kills kept, the same map and hero; every unit name is a bot name of the match's list or a generated
#          callsign (no free text), and each bot keeps its BOT flag; the link starts https://<public_host>/clip.html#
#   ui     natively the results show "Copy link" (with a Play of the Match) and never "Save clip" (no recorder);
#          Copy link makes the link
#   intro  the Play of the Match autoplays <= 1.5 s after the results (main's ruling 1); with an intro forced (the web
#          build shows it while it records), a 1.6 s card with the commander's portrait, the quip and the byline holds
#          the first frame, then the slice plays: the whole replay is 11 s or less
#   view   Main booted with a decoded link plays that moment over the match with PLAY under it, and Watch again after
# Scripts are read by path, so on the base every check runs and FAILs with a number.

const LINK_PATH := "res://scripts/shareclip/clip_link.gd"
const CLIP_PATH := "res://scripts/shareclip/share_clip.gd"
const SEEDS := [11, 23, 37]
const MATCH_S := 80.0
const POS_TOL_M := 0.02
const CLIP_MAX_S := 11.0
const AUTOPLAY_MAX_S := 1.5

func run() -> void:
	timeout_sec = 1200.0
	var link_script: Script = load(LINK_PATH) if ResourceLoader.exists(LINK_PATH) else null
	var clip_script: Script = load(CLIP_PATH) if ResourceLoader.exists(CLIP_PATH) else null
	check("the link packer exists (%s)" % LINK_PATH, link_script != null)
	check("the share clip node exists (%s)" % CLIP_PATH, clip_script != null)
	var sizes: Array = []
	var first_link := {}
	for i in SEEDS.size():
		var s: int = SEEDS[i]
		if clip_script:
			clip_script.set("force_intro", i == 0)
		await boot(s)
		await sim_seconds(MATCH_S)
		gm.end_match(true)
		var results_frame := Engine.get_process_frames()
		await frames(4)
		var arc := main_node.get_node_or_null("MatchArc") as MatchArc
		var potm: Dictionary = arc.play_of_match() if arc else {}
		var recorder := main_node.get_node_or_null("ReplayRecorder") as ReplayRecorder
		if not check("seed %d: the match has a Play of the Match" % s, not potm.is_empty() and recorder != null):
			await unboot()
			continue
		var humans: Array = []
		for unit: BaseCharacter in gm.scores:
			if is_instance_valid(unit) and unit.is_player_controlled():
				humans.append(int(unit.get_meta(UnitState.META_ID, -1)))
		var frag: String = link_script.call("encode", potm, recorder.recording, humans) if link_script else ""
		sizes.append(frag.length())
		check("seed %d: the link fragment fits: %d bytes (<= 8192)" % [s, frag.length()], frag.length() > 0 and frag.length() <= 8192)
		if frag != "":
			_link_checks(s, link_script, frag, potm, recorder.recording)
			if first_link.is_empty():
				first_link = {"frag": frag, "potm": potm, "seed": s}
		if i == 0:
			await _ui_and_intro(clip_script, link_script, results_frame)
		await unboot()
	if clip_script:
		clip_script.set("force_intro", false)
	metric("link_bytes_max", float(sizes.max()) if not sizes.is_empty() else -1.0)
	await _view(clip_script, link_script, first_link)

func _link_checks(s: int, link_script: Script, frag: String, potm: Dictionary, whole: ReplayRecording) -> void:
	var back: Dictionary = link_script.call("decode", frag)
	if not check("seed %d: the fragment decodes" % s, not back.is_empty()):
		return
	var rec: ReplayRecording = back["rec"]
	var bp: Dictionary = back["potm"]
	var orig := whole.slice(potm["from"], potm["to"])
	check("seed %d: same map and hero (%s, %d)" % [s, back["map"], int(bp["hero"])],
		str(back["map"]) == str(whole.meta.get("map", "")) and int(bp["hero"]) == int(potm["hero"]) and str(bp["kind"]) == str(potm["kind"]))
	var hero := int(potm["hero"])
	var worst := 0.0
	var n := 0
	for k in rec.samples.size():
		var t: float = rec.sample(k)["t"]
		var a: Dictionary = orig.unit_at(hero, t)
		var b: Dictionary = rec.unit_at(hero, t)
		if a.is_empty() or b.is_empty():
			continue
		n += 1
		worst = maxf(worst, (a["pos"] as Vector3).distance_to(b["pos"]))
	check("seed %d: the hero's position at %d link samples within 2 cm (worst %.3f m)" % [s, n, worst], n >= 50 and worst <= POS_TOL_M)
	var kills_in := orig.events_of(ReplayRecording.Kind.KILL).size()
	var kills_out := rec.events_of(ReplayRecording.Kind.KILL).size()
	check("seed %d: the slice's kills kept (%d of %d)" % [s, kills_out, kills_in], kills_in > 0 and kills_out == kills_in)
	var bad: Array = []
	var bots := 0
	var flagged := 0
	for id: int in rec.units:
		var nm := rec.unit_name(id)
		var is_bot := GameManager.BLUE_BOT_NAMES.has(whole.unit_name(id)) or GameManager.RED_BOT_NAMES.has(whole.unit_name(id))
		if not (GameManager.BLUE_BOT_NAMES.has(nm) or GameManager.RED_BOT_NAMES.has(nm) or PlayerNames.is_generated(nm) or nm == "Player"):
			bad.append(nm)
		if is_bot:
			bots += 1
			if (bp.get("bot_ids", []) as Array).has(id):
				flagged += 1
	check("seed %d: every name is a bot name or a callsign (%d units, bad %s)" % [s, rec.units.size(), bad], rec.units.size() > 1 and bad.is_empty())
	check("seed %d: each bot keeps its BOT flag (%d of %d)" % [s, flagged, bots], bots > 0 and flagged == bots)
	var url: String = link_script.call("url", potm, whole, [])
	var host := str(ProjectSettings.get_setting("toon_front/front/public_host", ""))
	check("seed %d: the link is https://%s/clip.html#..." % [s, host], host != "" and url.begins_with("https://%s/clip.html#" % host))

func _ui_and_intro(clip_script: Script, link_script: Script, results_frame: int) -> void:
	await to_reveal_of_finale() # lane fuse, ruling R1: the results (and their Copy link) show at the finale's reveal
	var node := main_node.get_node_or_null("ShareClip")
	var save := main_node.find_child("SaveClipButton", true, false) as Button
	var copy := main_node.find_child("CopyLinkButton", true, false) as Button
	check("ui: the share node is on Main", node != null)
	check("ui: Copy link shows on the results", copy != null and copy.is_visible_in_tree())
	check("ui: no Save clip natively (nothing records)", save != null and not save.visible, "save %s" % (save != null))
	if copy:
		copy.pressed.emit()
		check("ui: Copy link made the link (%d bytes)" % str(node.get("last_url") if node else "").length(),
			node != null and str(node.get("last_url")).contains("/clip.html#"))
	# the autoplay (ArcResults.AUTOPLAY_AFTER_S) and the intro
	var replay := main_node.get_node_or_null("MatchReplay") as MatchReplay
	var waited := 0
	while replay and not replay.active and waited < 600:
		await process_frame
		waited += 1
	var start_frame := Engine.get_process_frames()
	# lane fuse, ruling R2: with a finale the autoplay counts from the moment the finale releases it (reveal + 4.5 s)
	var fin := get_first_node_in_group(&"finale")
	var from_frame := results_frame
	if fin and "autoplay_at" in fin and float(fin.get("autoplay_at")) >= 0.0:
		from_frame = start_frame - roundi((float(fin.get("t")) - float(fin.get("autoplay_at"))) * 60.0)
	var after := (start_frame - from_frame) / 60.0
	check("intro: the Play of the Match autoplays %.2f s after the results (<= %.1f)" % [after, AUTOPLAY_MAX_S], replay != null and replay.active and after <= AUTOPLAY_MAX_S + 0.1)
	await frames(2)
	var card := main_node.find_child("ShareClipIntro", true, false) as CanvasLayer
	var pic: Array = card.find_children("*", "TextureRect", true, false) if card else [] # lane fuse: untyped, or a missing card assigns [] to an Array[Node] (SCRIPT ERROR)
	var texts := (card.find_children("*", "Label", true, false) if card else []).map(func(l: Label) -> String: return l.text)
	check("intro: the card shows (portrait %d, lines %s)" % [pic.size(), texts], card != null and pic.size() == 1 and texts.size() >= 3)
	var held: float = replay.replay.time if replay and replay.replay else -1.0
	await frames(60)
	var still: float = replay.replay.time if replay and replay.replay else -2.0
	check("intro: the slice holds its first frame under the card (%.3f -> %.3f)" % [held, still], held >= 0.0 and is_equal_approx(held, still))
	var n := 0
	var seen := [0, 0, 0] # frames with the hero or the victim in view and unblocked, frames in view, frames with puppets
	var arc_results := main_node.get_node_or_null("ArcResults") as ArcResults
	var potm_now: Dictionary = arc_results.potm if arc_results and not arc_results.potm.is_empty() else {"hero": int(replay.hero.get("id", -1)) if replay else -1}
	while replay and replay.active and n < 60 * 20:
		await process_frame
		n += 1
		_tally_subject(replay, potm_now, seen)
	_check_subject("clip", seen)
	var secs := (Engine.get_process_frames() - start_frame) / 60.0
	check("intro: the whole replay (intro + slice) is %.2f s (7.5-%.0f)" % [secs, CLIP_MAX_S], secs >= 7.5 and secs <= CLIP_MAX_S)
	check("intro: the card is gone after", main_node.find_child("ShareClipIntro", true, false) == null)

func _view(clip_script: Script, link_script: Script, first: Dictionary) -> void:
	if not check("view: a link to open", clip_script != null and link_script != null and not first.is_empty()):
		return
	var moment: Dictionary = link_script.call("decode", first["frag"])
	MapRegistry.select(StringName(moment["map"]))
	clip_script.set("link", moment)
	# the link page's stage (ruling 6): the map and the replay only, no match (clip_view.gd changes to it)
	var packed := load("res://scripts/shareclip/clip_stage.tscn") as PackedScene
	if not check("view: the link page has its own stage (clip_stage.tscn)", packed != null):
		clip_script.set("link", {})
		return
	var t0 := Time.get_ticks_msec()
	var stage := packed.instantiate()
	root.add_child(stage)
	var ready_ms := Time.get_ticks_msec() - t0
	await frames(6)
	var replay := stage.get_node_or_null("MatchReplay") as MatchReplay
	var play := stage.find_child("ClipPlayButton", true, false) as Button
	var live := root.find_children("*", "Node3D", true, false).filter(func(n: Node) -> bool: return n is BaseCharacter and not (replay and replay.is_ancestor_of(n)))
	var gms := stage.find_children("*", "Node", true, false).filter(func(n: Node) -> bool: return n is GameManager)
	check("view: the stage is ready in %d ms with no match in it (game managers in the tree %d, live units %d)" % [ready_ms,
		gms.size(), live.size()],
		gms.is_empty() and live.is_empty() and stage.find_child("HUD", true, false) == null)
	check("view: the moment plays on the stage (hero %d)" % (int(replay.hero.get("id", -1)) if replay else -1),
		replay != null and replay.active and int(replay.hero.get("id", -1)) == int(first["potm"]["hero"]))
	check("view: PLAY under it", play != null and play.is_visible_in_tree())
	var n := 0
	var seen := [0, 0, 0]
	while replay and replay.active and n < 60 * 20:
		await process_frame
		n += 1
		_tally_subject(replay, first["potm"], seen)
	_check_subject("view", seen)
	var again := stage.find_child("WatchAgainButton", true, false) as Button
	check("view: after the moment Watch again shows (%.2f s)" % (n / 60.0), again != null and again.is_visible_in_tree() and n < 60 * 20)
	check("view: after the moment its card stands behind the buttons (no empty screen)", stage.find_child("ShareClipEndCard", true, false) != null)
	paused = false
	stage.queue_free()
	await frames(2)

## Ruling 9b/9c: the moment's subject (the hero or the gag's victim) is on screen and not behind a wall for >= 1 s of
## the replay. Counts only frames the slice moves on (the intro holds the first frame under its card).
func _tally_subject(replay: MatchReplay, potm: Dictionary, seen: Array) -> void:
	if replay == null or not replay.active or replay.replay == null or replay.camera == null or replay.replay.speed == 0.0:
		return
	var cam := replay.camera as Camera3D
	var space := cam.get_world_3d().direct_space_state
	var vis := false
	var framed := false
	var any := false
	for id: int in [int(potm.get("hero", -1)), int(potm.get("victim", -1))]:
		var p := replay.replay.puppets.get(id) as BaseCharacter
		if p == null or not p.is_inside_tree() or not p.visible:
			continue
		any = true
		var chest := p.global_position + Vector3.UP * 1.0
		if cam.is_position_behind(chest):
			continue
		var at := cam.unproject_position(chest)
		var size := cam.get_viewport().get_visible_rect().size
		if at.x < size.x * 0.05 or at.x > size.x * 0.95 or at.y < size.y * 0.05 or at.y > size.y * 0.95:
			continue
		framed = true
		var q := PhysicsRayQueryParameters3D.create(cam.global_position, chest)
		q.exclude = replay.replay.puppets.values().filter(func(b: Node) -> bool: return b is CollisionObject3D).map(func(b: CollisionObject3D) -> RID: return b.get_rid())
		var hit := space.intersect_ray(q)
		if hit.is_empty() or (hit["position"] as Vector3).distance_to(chest) < 0.8:
			vis = true
	seen[0] += int(vis)
	seen[1] += int(framed)
	seen[2] += int(any)

func _check_subject(what: String, seen: Array) -> void:
	check("%s: the moment's subject is in view, unblocked, %.2f s (>= 1.0; framed %.2f s, puppets %.2f s)" % [what,
		seen[0] / 60.0, seen[1] / 60.0, seen[2] / 60.0], seen[2] > 0 and seen[0] >= 60)
