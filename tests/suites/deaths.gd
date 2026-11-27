extends "res://tests/suites/clips2.gd"
# Feature deaths: the kill moment (GAME_DESIGN 7.3: the victim's pose holds 50-80 ms, then toon knockback and the KO puff).
# Every kill is recorded frame by frame from the beat (the frame HealthComponent.died fires) on. Both skins; the server's
# way (died names the killer), a client's (the kill event through the real codec first, the death 6 frames later) and a
# late one (the death first, the kill event 3 frames after it); headshots too (they keep death). Checks:
#   hold      the beaten pose holds: the fall starts HOLD_MS after the beat, and the hips move less than HIPS_STILL_M against
#             the visual node before it (a body above the floor drops to it as a whole). Base: death plays on the beat.
#   sectors   killed from a DEATH_SECTORS heading, the body plays that sector's fall (read 10 frames on), and on the last
#             frame it is drawn (the puff's) its head lies at least AWAY_PUFF_M farther from the killer than its feet and
#             lower than DOWN_FRAC of its standing height: it is down, away from the shot, when the puff takes it.
#             Base: one backwards fall, and the puff takes the standing body.
#   puff      the KO puff (SentPacking.puffs_made grows, the body hidden in that frame) comes PUFF_S after the beat, in
#             every order. Base: in the beat's frame (a client's: before it).
#   ghost     from the beat to the puff the body blocks nothing: its collision_layer is 0, no CollisionObject3D hangs under
#             the model, and an enemy's round through the drawn hips (WeaponBase.fire_round), the drawn head and the
#             standing chest never names the victim, while the drawn body is shown. The same ray named it standing.
#             Base: the body is not shown after the beat.
#   state     the unit is out on the beat (dead, its respawn time set, its death counted, a kill feed row, unit_killed),
#             and the same values hold on the puff frame, at least 0.4 s later (the feed may gain a row: an offline client order
#             reports the kill twice). Base: no later frame.
#   falls     both faction GLBs carry death_fwd, death_r and death_l, and both skins turn hands, forearms and head the same
#             way on them, within the old clips' worst + AGREE_MARGIN_DEG (tests/suites/clips.gd's rule). Base: absent.

const ClipsSuite := preload("res://tests/suites/clips.gd")
const FALL_CLIPS: Array[StringName] = [&"death", &"death_fwd", &"death_r", &"death_l"]
const NEW_FALLS: Array[StringName] = [&"death_fwd", &"death_r", &"death_l"]
const HOLD_MS: Array[float] = [50.0, 83.4]
const HIPS_STILL_M: float = 0.001
const PUFF_S: Array[float] = [0.4, 0.6]
## On the puff frame the head is this much farther from the killer than the feet (a body's half width: the way reads)
const AWAY_PUFF_M: float = 0.3
## On the puff frame the head is below this share of its standing height (half way down reads as a fall, not a stumble)
const DOWN_FRAC: float = 0.5
const GHOST_FRAME: int = 15
const RECORD_FRAMES: int = 60

func run() -> void:
	timeout_sec = 500.0
	falls_check()
	await kill_checks()
	finish()

# ---- the clips ----------------------------------------------------------------------------------------------------

func falls_check() -> void:
	var skins := []
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
		var model := (load(skin.model_path) as PackedScene).instantiate() as Node3D
		root.add_child(model)
		skins.append([model, model.find_child("AnimationPlayer", true, false), model.find_children("*", "Skeleton3D", true, false)[0], skin.bone_prefix, skin.resource_path.get_file()])
	var bar := 0.0
	for clip in ClipsSuite.OLD_CLIPS:
		bar = maxf(bar, disagree(turns_of(skins[0], clip), turns_of(skins[1], clip)))
	metric("deaths_old_disagree_deg", bar)
	bar += ClipsSuite.AGREE_MARGIN_DEG
	for clip in NEW_FALLS:
		var has := skins.map(func(s: Array) -> bool: return (s[1] as AnimationPlayer).has_animation(clip))
		check("falls: both skins carry %s" % clip, not has.has(false), str(has))
		var worst := disagree(turns_of(skins[0], clip), turns_of(skins[1], clip))
		metric("deaths_%s_disagree_deg" % clip, worst if worst < INF else -1.0)
		check("falls: on %s both skins turn hands, forearms and head the same way, within %.1f deg (the old clips' worst + %.0f)" % [clip, bar, ClipsSuite.AGREE_MARGIN_DEG],
			worst <= bar, "worst %.1f deg" % worst)
	for s: Array in skins: # the probe for DeathClips.SPEED: at play rate 1, when the head is below DOWN_FRAC, and at its lowest
		for clip in FALL_CLIPS:
			print("PROBE %s %s: %s" % [s[4], clip, fall_probe(s, clip)])
	for s: Array in skins:
		(s[0] as Node).queue_free()

## Head height and its flat travel from the first frame at every 0.05 s of a clip at rate 1 (model space, metres)
func fall_probe(skin: Array, clip: StringName) -> String:
	var ap := skin[1] as AnimationPlayer
	var sk := skin[2] as Skeleton3D
	if not ap.has_animation(clip):
		return "absent"
	var i := sk.find_bone(skin[3] + "Head")
	var len_s := ap.get_animation(clip).length
	ap.play(clip, 0.0)
	var out := PackedStringArray()
	var first := Vector3.INF
	var t := 0.0
	while t <= len_s + 0.001:
		ap.seek(t, true)
		var head := sk.global_transform * sk.get_bone_global_pose(i).origin
		if not first.is_finite():
			first = head
		out.append("%.2f:%.2f/%.2f" % [t, head.y, Vector2(head.x - first.x, head.z - first.z).length()])
		t += 0.05
	ap.stop()
	return "length %.2f s; t:head_y/travel %s" % [len_s, " ".join(out)]

func turns_of(skin: Array, clip: StringName) -> Array:
	var ap := skin[1] as AnimationPlayer
	var sk := skin[2] as Skeleton3D
	if not ap.has_animation(clip):
		return []
	var out := []
	ap.play(clip, 0.0)
	for phase in ClipsSuite.AGREE_PHASES:
		ap.seek(ap.get_animation(clip).length * phase / float(ClipsSuite.AGREE_PHASES), true)
		for bone in ClipsSuite.AGREE_BONES:
			var i := sk.find_bone(skin[3] + bone)
			out.append(sk.get_bone_global_pose(i).basis.get_rotation_quaternion() * sk.get_bone_global_rest(i).basis.get_rotation_quaternion().inverse())
	ap.stop()
	return out

func disagree(a: Array, b: Array) -> float:
	if a.is_empty() or b.is_empty():
		return INF
	var worst := 0.0
	for i in a.size():
		worst = maxf(worst, rad_to_deg((a[i] as Quaternion).angle_to(b[i] as Quaternion)))
	return worst

# ---- the kill moment ----------------------------------------------------------------------------------------------

## What the match knows of a kill: [dead, respawn time, deaths, killer's kills, fresh kill feed rows naming the victim]
func state_of(u: BaseCharacter, killer: BaseCharacter, hud: HUD) -> Array:
	var rows := -1
	if hud:
		rows = hud.kill_feed.entries.filter(func(e: Dictionary) -> bool: return e.victim == u.character_name and float(e.age) < 1.0).size()
	return [u.health_component.is_dead, snappedf(float(gm._respawn_at.get(u, -1.0)), 0.001), int(gm.scores[u].deaths),
		int(gm.scores[killer].kills) if gm.scores.has(killer) else -1, rows]

## The victim a ray from the shooter's eye through `to` names (WeaponBase.fire_round's query), or what else it hits
func ray_target(shooter: BaseCharacter, to: Vector3) -> Node:
	var from := shooter.global_position + Vector3.UP * 1.5
	var q := PhysicsRayQueryParameters3D.create(from, from + (to - from).normalized() * 60.0, WeaponBase.RAY_MASK)
	q.exclude = shooter.current_weapon._ray_exclusions(shooter)
	q.collide_with_areas = true
	var hit := shooter.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return null
	var box := hit.collider as HitBox
	return box.character if box else hit.collider

## Back on its feet as GameManager respawns a unit (the AI stays frozen)
func revive(u: BaseCharacter) -> void:
	gm._respawn_at.erase(u)
	u.health_component.reset()
	u.reset_for_respawn()
	LifeRules.of(u).end_guard(&"time") # no spawn protection: its hit boxes would be off (the ghost check's control ray)
	u.collision_layer = BaseCharacter.TEAM_LAYER[u.team]
	gm.unit_respawned.emit(u)
	await frames(5)

## One kill of `u` by `killer` standing 6 m off its facing at `heading` deg (+ right), `how` as clips2's kill_once,
## recorded every frame from the beat until 3 frames after the puff
func kill_rec(u: BaseCharacter, killer: BaseCharacter, heading: float, headshot: bool, how: String, client: NetClient, id: int, pk: Node, hud: HUD) -> Dictionary:
	killer.global_position = u.global_position + way_of(u, heading) * 6.0
	await frames(2)
	var ap: AnimationPlayer = u.visual.animation_player
	var ctl := ray_target(killer, u.global_position + Vector3.UP * 1.2)
	var rec := {"beat": -1, "puff": -1, "hidden": -1, "killed": 0, "deaths0": int(gm.scores[u].deaths),
		"control": ctl == u, "control_hit": "null" if ctl == null else "%s (%s)" % [ctl.name, ctl.get_class()], "shots": [], "shown_at_shot": false, "colliders": -1}
	var kill := {"type": NetProtocol.EV_KILL, "id": id, "victim": 0, "killer": 1, "headshot": headshot}
	client.units[0] = u
	client.units[1] = killer
	var on_kill := func(v: BaseCharacter, _k: BaseCharacter, _h: bool) -> void:
		if v == u:
			rec.killed += 1
	gm.unit_killed.connect(on_kill)
	u.health_component.died.connect(func(_k: Node) -> void:
		rec.beat = Engine.get_process_frames()
		rec.head_beat = bone_at(u, "Head")
		rec.hips_beat = bone_at(u, "Hips")
		rec.pos_beat = u.global_position
		rec.vis_beat = (u.visual as Node3D).global_position
		rec.at_beat = state_of(u, killer, hud), CONNECT_ONE_SHOT)
	var plan: Dictionary = {"server": {0: "named"}, "client": {0: "event", 6: "die"}, "late": {0: "die", 3: "event"}}[how]
	var puffs0: int = pk.puffs_made
	var samples: Array = []
	for n in RECORD_FRAMES:
		match plan.get(n, ""):
			"named":
				u.health_component.take_damage(1000.0, headshot, killer, u.global_position + Vector3.UP)
			"die":
				u.health_component.take_damage(1000.0, false, null)
			"event":
				var snap := client_snapshot([[0, kill]])
				client._events(snap.events, snap.tick, true)
		await frames(1)
		var pf := Engine.get_process_frames()
		if rec.puff < 0 and pk.puffs_made > puffs0:
			rec.puff = pf
		if rec.hidden < 0 and not u.visual.visible:
			rec.hidden = pf
		if rec.beat < 0:
			continue
		var f: int = pf - rec.beat
		samples.append({"f": f, "clip": clip_of(u), "speed": ap.speed_scale, "shown": u.visual.visible, "head": bone_at(u, "Head"), "hips": bone_at(u, "Hips"), "pos": u.global_position, "vis": (u.visual as Node3D).global_position, "pos_s": ap.current_animation_position,
			"layer": u.collision_layer, "state": state_of(u, killer, hud)})
		if f == GHOST_FRAME:
			rec.shown_at_shot = u.visual.visible
			rec.colliders = u.visual.model.find_children("*", "CollisionObject3D", true, false).size()
			var fired: Dictionary = killer.current_weapon.fire_round(killer.global_position + Vector3.UP * 1.5,
				(bone_at(u, "Hips") - killer.global_position - Vector3.UP * 1.5).normalized(), false, killer)
			rec.shots = [fired.get("target"), ray_target(killer, bone_at(u, "Hips")), ray_target(killer, bone_at(u, "Head")),
				ray_target(killer, u.global_position + Vector3.UP * 1.2)]
		if rec.puff >= 0 and pf - rec.puff >= 3 and f > GHOST_FRAME:
			break
	gm.unit_killed.disconnect(on_kill)
	rec.samples = samples
	rec.feet = u.global_position
	rec.killer_at = killer.global_position
	await revive(u)
	return rec

## Judges one recorded kill
func judge(rec: Dictionary, tag: String, expected: StringName, headshot: bool) -> void:
	var samples: Array = rec.samples
	if not check("%s: the body died (precondition)" % tag, rec.beat >= 0 and not samples.is_empty()):
		return
	var fall_f := -1
	var drift := 0.0
	var dropped := 0.0
	for s: Dictionary in samples:
		if StringName(s.clip) in FALL_CLIPS and float(s.speed) > 0.0:
			fall_f = s.f
			break
		# the pose: the hips against the visual node (a body that dies above the floor drops to it, CharacterVisual._on_died)
		drift = maxf(drift, (s.hips - s.vis as Vector3).distance_to(rec.hips_beat - rec.vis_beat))
		dropped = maxf(dropped, (s.vis as Vector3).distance_to(rec.vis_beat))
	var hold_ms := fall_f * 1000.0 / 60.0
	if drift >= HIPS_STILL_M: # where the drift comes from: the clip, its place, the visual node
		print("DEATHS-DRIFT %s: %s" % [tag, " ".join(samples.slice(0, maxi(fall_f, 1) + 1).map(func(s: Dictionary) -> String: return "%d:%s@%.3f x%.1f hips%s vis%s" % [s.f, s.clip, s.pos_s, s.speed, (s.hips - rec.hips_beat) * 1000.0, (s.vis - rec.vis_beat) * 1000.0]))])
	print("DEATHS %s: fall at frame %d (%.0f ms), hips drift %.1f mm, puff at %s, hidden at %s" % [tag, fall_f, hold_ms, drift * 1000.0,
		"-" if rec.puff < 0 else "%+d" % (rec.puff - rec.beat), "-" if rec.hidden < 0 else "%+d" % (rec.hidden - rec.beat)])
	check("hold: %s: the pose holds %.0f-%.0f ms, then the fall; the hips move under %.0f mm before it" % [tag, HOLD_MS[0], HOLD_MS[1], HIPS_STILL_M * 1000.0],
		fall_f >= 0 and hold_ms >= HOLD_MS[0] and hold_ms <= HOLD_MS[1] and drift < HIPS_STILL_M, "fall at %.0f ms, pose drift %.2f mm (the visual dropped %.1f mm)" % [hold_ms, drift * 1000.0, dropped * 1000.0])
	var puff_s: float = (rec.puff - rec.beat) / 60.0 if rec.puff >= 0 else -1.0
	metric("deaths_puff_s", puff_s)
	check("puff: %s: the KO puff comes %.1f-%.1f s after the beat and hides the body in that frame" % [tag, PUFF_S[0], PUFF_S[1]],
		rec.puff >= 0 and puff_s >= PUFF_S[0] and puff_s <= PUFF_S[1] and rec.hidden == rec.puff, "puff %+.3f s, hidden at frame %s" % [puff_s, "-" if rec.hidden < 0 else str(rec.hidden - rec.beat)])
	var clip := &""
	var last: Dictionary = {}
	for s: Dictionary in samples:
		if clip == &"" and int(s.f) >= 10:
			clip = s.clip
		if s.shown and (rec.puff < 0 or rec.beat + int(s.f) < rec.puff):
			last = s
	var feet := Vector2(rec.feet.x, rec.feet.z)
	var to_killer := (Vector2(rec.killer_at.x, rec.killer_at.z) - feet).normalized()
	var stand: float = rec.head_beat.y - rec.feet.y
	var head: Vector3 = last.get("head", rec.head_beat)
	var away := -(Vector2(head.x, head.z) - feet).dot(to_killer)
	var down: float = (head.y - rec.feet.y) / stand
	metric("deaths_away_m", away)
	metric("deaths_down", down)
	print("DEATHS %s: clip %s, last drawn frame %s: head %.2f m away from the killer, at %.0f%% of its standing height; the unit moved %.3f m" % [tag, clip, last.get("f", "-"), away, down * 100.0,
		(last.get("pos", rec.pos_beat) as Vector3).distance_to(rec.pos_beat)])
	var ok := clip == expected
	if not headshot:
		ok = ok and away >= AWAY_PUFF_M and down <= DOWN_FRAC
	check("sectors: %s: plays %s%s" % [tag, expected, "" if headshot else ", down (head under %.0f%%) and %.1f m away from the killer on its last drawn frame" % [DOWN_FRAC * 100.0, AWAY_PUFF_M]],
		ok, "%s, head %.2f m away at %.0f%%" % [clip, away, down * 100.0])
	var layers := samples.filter(func(s: Dictionary) -> bool: return rec.puff < 0 or rec.beat + int(s.f) <= rec.puff).map(func(s: Dictionary) -> int: return s.layer)
	var named: Array = rec.shots.map(func(t: Node) -> bool: return t == rec.get("victim"))
	check("ghost: %s: from the beat to the puff the shown body has collision layer 0, no collider under its model, and no round through its hips, head or standing chest names it (standing, the ray did)" % tag,
		rec.control and rec.shown_at_shot and rec.colliders == 0 and not layers.is_empty() and layers.max() == 0 and not named.has(true) and rec.shots.size() == 4,
		"control %s (hit %s), shown %s, colliders %d, layers %s, named %s" % [rec.control, rec.control_hit, rec.shown_at_shot, rec.colliders, unique(layers), named])
	var at_beat: Array = rec.at_beat
	var at_puff: Array = []
	for s: Dictionary in samples:
		if rec.puff >= 0 and rec.beat + int(s.f) == rec.puff:
			at_puff = s.state
	check("state: %s: out on the beat (dead, respawn set, death counted, a kill feed row, unit_killed) and the same on the puff frame, at least %.1f s later" % [tag, PUFF_S[0]],
		at_beat[0] and at_beat[1] > 0.0 and at_beat[2] == rec.deaths0 + 1 and at_beat[4] >= 1 and rec.killed >= 1 and at_puff.size() == 5 and at_puff.slice(0, 4) == at_beat.slice(0, 4) and at_puff[4] >= 1 and puff_s >= PUFF_S[0],
		"beat %s, puff %s (%+.3f s), unit_killed %d" % [at_beat, at_puff, puff_s, rec.killed])

func kill_checks() -> void:
	await boot(19)
	await freeze_ai()
	var units: Array = [team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)[0],
		team_units(BaseCharacter.Team.RED)[0]]
	for i in units.size():
		place(units[i], Vector3(-22.0 + 6.0 * i, 2.0, 28.0), 30.0 - 60.0 * i)
	await land(units)
	var client := QuietClient.new()
	client.gm = gm
	client.main = main_node
	main_node.add_child(client)
	var pk := get_first_node_in_group(SentPacking.GROUP)
	var hud := main_node.get_node_or_null("HUD") as HUD
	if not check("the sent-packing node and the HUD are in the match (precondition)", pk != null and hud != null):
		await unboot()
		return
	var runs: Array = []
	for how: String in ["server", "client"]:
		for heading: float in DEATH_SECTORS:
			runs.append([how, heading, false, DEATH_SECTORS[heading]])
	runs.append(["late", 180.0, false, &"death_fwd"])
	runs.append(["late", 90.0, false, &"death_r"])
	runs.append(["server", 180.0, true, &"death"])
	runs.append(["client", 90.0, true, &"death"])
	var id := 1000
	for r: Array in runs:
		for i in units.size():
			var u: BaseCharacter = units[i]
			id += 1
			place(u, Vector3(-22.0 + 6.0 * i, 2.0, 28.0), 30.0 - 60.0 * i) # home and on the floor (as a killer it was put 6 m off, maybe in the air or at a wall); open ground: no cover within 6 m of a home on the cove (SouthRockWest is at -8, 28.5)
			await land([u])
			var rec := await kill_rec(u, units[1 - i], r[1], r[2], r[0], client, id, pk, hud)
			rec.victim = u
			judge(rec, "%s, %s, killer %+.0f deg%s" % [u.visual.skin.resource_path.get_file(), r[0], r[1], ", headshot" if r[2] else ""], r[3], r[2])
	client.queue_free()
	await unboot()
