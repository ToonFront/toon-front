extends "res://tests/lib/test_case.gd"
# Feature clips2 (2026-11-24): more Mixamo body clips. The bars, chosen here (the design gives none):
#   keg carry     a keg carrier (scripts/siege/siege_keg.gd) plays carry on both skins, lets go of the gun and hides it,
#                 and the keg sits between its palms: the keg's centre within KEG_HANDS_M of the hands' midpoint (the
#                 base holds it chest high at (0, 1.0, -0.45) while the hands hold the gun) and the hands at least
#                 KEG_SPREAD of the keg's width apart (they hold it, they do not reach into it). Its planted foot slides
#                 at most CARRY_SLIDE_MPS on the ground at the carrier's pace (half the run, 2.9 m/s): the clip's own
#                 stance speed is 1.0 m/s, so the clip plays at ground speed / 1.0. Without the keg it walks with
#                 the gun again.
#   tool clips    (item 6) online, every client plays a boarder's grapnel throw and a lookout's spyglass, its own body
#   online        included: the server turns a seat's tool use (RoleState.tool_uses counting up) into one EV_TOOL_CLIP
#                 (180), the real codec carries it, and the client plays the clip once (a repeat of the event in the
#                 next snapshot does not restart it). The sapper and the cook make no event: EV_PLACE plays theirs.
#   eight-way     (item 8) a body that weaves on a diagonal (forward-right 45 +- 15 deg, back-left -135 +- 15 deg, one
#                 weave a second) keeps one clip: at most EIGHT_POPS switches of the playing clip after it starts (the
#                 four-way flips walk/strafe at its 50 deg edge); and over a 360 deg sweep of the move the playing
#                 clip's own travel (TRAVEL, measured on both GLBs) is never more than EIGHT_GAP_DEG off the move
#                 (four sectors: up to 55 deg).
#   turn in place (item 7) a standing body turned 180 deg at 90 deg/s steps round instead of pivoting on its feet: the
#                 planted foot (each frame the toe that moves least) slides at most TURN_SLIDE_M over the turn: a
#                 quarter of the base's (idle pivots both toes on the unit's axis: 1.15 m blue, 1.28 m red). The floor
#                 is about 0.22 m: Mixamo's turn shuffles its planted foot 0.07 m a 90 deg step (probe on the merged
#                 GLB, scrubbed exactly) and idle pivots the first 10 deg (TurnSteps.BAR_DEG). A left turn plays
#                 turn_l, a right turn turn_r; a 6 deg turn (under the bar) stays in idle; a still body is back in idle.
#   dodge roll    (item 1) a body that rolls (Moves.step with roll pressed: the server, offline, a client's own body)
#                 forward, back, left or right of its facing plays roll, and the drawn roll travels within ROLL_GAP_DEG
#                 of the roll's way (the model turned toward it, a back roll played backwards); a body drawn from
#                 snapshots (Crouch.ease_to POSE_ROLL, the snapshot's velocity) does the same. During the roll the hands
#                 are off the gun and the gun is hidden; ROLL_AFTER frames after it the hands hold the gun again, the
#                 gun shows, the model faces the body's way again and roll no longer plays. Base: walk, strafe or back.
#   deaths        (item 2) a body falls away from the shot that killed it: killed from DEATH_SECTORS (deg off its
#                 facing, + right; the killer 6 m away) it plays that sector's fall, and when the fall is over its head
#                 lies at least DEATH_AWAY_M farther from the killer than its feet (the base plays the one backwards fall:
#                 a body shot from behind falls toward its killer), its hips within DEATH_HIPS_M of the unit (the merge
#                 kept half the clips' sideways hips travel). Both skins; the server's way (died names the killer) and a
#                 client's (EV_KILL through the real codec first, the body's death without a killer 6 frames later, and
#                 once the other way round: the death first, the kill event 3 frames after it). A headshot from behind
#                 keeps death. A body killed mid-roll (its model turned) faces the body's way again.
#   defeated      (item 4; lane finale: counted from the reveal, the pose is the pratfall death_fwd held) on the reveal every standing loser plays it within 0.2 s with its gun away, while
#                 the winners still play victory (a beaten loser and the winners never defeated; a draw: nobody). 1.5 s
#                 on (the clip is 1 s) every loser's hands hang at least DEFEAT_HANDS_M lower than they held the gun and
#                 its head is lower: the slump it holds (measured 0.49-0.51 m and 3.6-4.5 cm; the bar is half of it). Full motion: the clip moves (a bone turns more than 2 deg after the first 0.2 s); reduced
#                 motion: the slump shows at once and holds still (no bone turns more than DEFEAT_STILL_DEG). After a
#                 respawn the loser plays its walking clips with its hands on the shown gun. Base: the losers idle.

const KEG_HANDS_M: float = 0.12
const KEG_SPREAD: float = 0.6
const CARRY_SLIDE_MPS: float = 0.5
const EIGHT_POPS: int = 0
const EIGHT_GAP_DEG: float = 30.0
## The way each run clip travels, degrees off straight ahead, + right (lane .runs/probe/travel.py, both GLBs)
const TRAVEL := {&"walk": 0.0, &"walk_r": 45.0, &"strafe_r": 90.0, &"back_r": 135.0, &"back": 180.0,
	&"back_l": -135.0, &"strafe_l": -90.0, &"walk_l": -45.0}
const TURN_SLIDE_M: float = 0.3
const ROLL_GAP_DEG: float = 15.0
const ROLL_AFTER: int = 20
const DEATH_SECTORS := {0.0: &"death", 180.0: &"death_fwd", 90.0: &"death_r", -90.0: &"death_l"}
const DEATH_AWAY_M: float = 0.5
const DEATH_HIPS_M: float = 0.5
const DEFEAT_HANDS_M: float = 0.25
const DEFEAT_STILL_DEG: float = 0.5
const MANTLE_AFTER: int = 20

func run() -> void:
	timeout_sec = 500.0
	dropped_checks()
	await carry_checks()
	await tool_net_checks()
	await eight_way_checks()
	await turn_checks()
	await roll_checks()
	await defeated_checks(false)
	await defeated_checks(true)
	await defeated_draw_check()
	await mantle_checks()
	await death_checks()
	finish()

# ---- helpers ----------------------------------------------------------------------------------------------------

func clip_of(unit: BaseCharacter) -> StringName:
	var ap := unit.visual.animation_player if unit.visual else null
	return StringName(ap.current_animation) if ap else &""

func skeleton_of(unit: BaseCharacter) -> Skeleton3D:
	return unit.visual.model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D

func bone_at(unit: BaseCharacter, bone: String) -> Vector3:
	var sk := skeleton_of(unit)
	return sk.global_transform * sk.get_bone_global_pose(sk.find_bone(unit.visual.skin.bone_prefix + bone)).origin

func land(units: Array) -> void:
	for u: BaseCharacter in units:
		for i in 10:
			u.velocity = Vector3.DOWN * 20.0
			u.move_and_slide()
			if u.is_on_floor():
				break
		u.velocity = Vector3.ZERO
	await frames(10)

## The world box of every mesh under `node`
func box_of(node: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for m: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var b := m.global_transform * m.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out

## Walks `units` (frozen AI) straight ahead at `speed` for `n` frames; returns each unit's toe tracks
func walk(units: Array, speed: float, n: int) -> Array:
	var tracks := []
	for u in units:
		tracks.append([[], []])
	for f in n:
		for i in units.size():
			var u: BaseCharacter = units[i]
			u.velocity = -u.global_transform.basis.z * speed
			u.global_position += u.velocity / 60.0
		await frames(1)
		for i in units.size():
			tracks[i][0].append(bone_at(units[i], "LeftToeBase"))
			tracks[i][1].append(bone_at(units[i], "RightToeBase"))
	return tracks

## The median world ground speed of a foot while it is planted (within 3 cm of its lowest), over both feet
func planted_slide(track: Array) -> float:
	var speeds := []
	for foot: Array in track:
		var lo := INF
		for p: Vector3 in foot:
			lo = minf(lo, p.y)
		for i in range(1, foot.size()):
			var a: Vector3 = foot[i - 1]
			var b: Vector3 = foot[i]
			if a.y < lo + 0.03 and b.y < lo + 0.03:
				speeds.append(Vector2(b.x - a.x, b.z - a.z).length() * 60.0)
	speeds.sort()
	return speeds[speeds.size() / 2] if not speeds.is_empty() else INF

# ---- item 3: the keg carrier ------------------------------------------------------------------------------------

func carry_checks() -> void:
	await boot(11)
	await freeze_ai()
	var units: Array = [team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)[0],
		team_units(BaseCharacter.Team.RED)[0]]
	for i in units.size():
		place(units[i], Vector3(-20.0 + 8.0 * i, 2.0, 30.0), 0.0)
	await land(units)
	var flag: CapturePoint = flags()[0]
	for u: BaseCharacter in units:
		SiegeKeg.give(u, flag, false)
	var keg_name := String((load("res://scripts/clips/body_clips.gd") as Script).get_script_constant_map().get("KEG", ""))
	check("carry: the keg rides on its carrier under SiegeKeg.NODE, the name BodyClips finds it by", keg_name == String(SiegeKeg.NODE)
		and units.all(func(u: BaseCharacter) -> bool: return u.get_node_or_null(NodePath(SiegeKeg.NODE)) is SiegeKeg), "BodyClips.KEG '%s'" % keg_name)
	var pace := BaseCharacter.RUN_SPEED * SiegeKeg.SPEED_SCALE * 0.9
	var tracks := await walk(units, pace, 150)
	for i in units.size():
		var u: BaseCharacter = units[i]
		var tag := "carry (%s)" % u.visual.skin.resource_path.get_file()
		var keg := u.get_node(NodePath(SiegeKeg.NODE)) as Node3D
		var lh := bone_at(u, "LeftHand")
		var rh := bone_at(u, "RightHand")
		var box := box_of(keg)
		var gap := box.get_center().distance_to((lh + rh) * 0.5)
		var width := minf(box.size.x, box.size.z)
		check("%s: a keg carrier plays carry while it walks" % tag, clip_of(u) == &"carry", str(clip_of(u)))
		check("%s: its hands let go of the gun and the gun is put away" % tag, u.weapon_holder == null or not u.weapon_holder.visible)
		check("%s: the keg sits between its palms (centre within %.0f cm of the hands' midpoint, hands at least %.0f %% of its width apart)" % [tag, KEG_HANDS_M * 100.0, KEG_SPREAD * 100.0],
			gap <= KEG_HANDS_M and lh.distance_to(rh) >= width * KEG_SPREAD, "gap %.2f m, hands %.2f m apart, keg %.2f m wide" % [gap, lh.distance_to(rh), width])
		var slide := planted_slide(tracks[i])
		metric("carry_slide_%d" % i, slide)
		check("%s: the planted foot slides at most %.1f m/s at the carrier's %.1f m/s" % [tag, CARRY_SLIDE_MPS, pace], slide <= CARRY_SLIDE_MPS, "%.2f m/s" % slide)
	# the keg is gone (delivered or dropped): the walking clips and the gun come back
	for u: BaseCharacter in units:
		(u.get_node(NodePath(SiegeKeg.NODE)) as SiegeKeg).drop()
	await walk(units, pace, 20)
	check("carry: without the keg the carrier walks again with its gun", units.all(func(u: BaseCharacter) -> bool: return clip_of(u) == &"walk" and u.weapon_holder.visible),
		str(units.map(clip_of)))
	await unboot()

# ---- item 6: the grapnel and the spyglass online ----------------------------------------------------------------

## A client that never connects: the check hands it the server's snapshot itself
class QuietClient extends NetClient:
	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_DISABLED

## The server's snapshot of `events`, through the real codec, as the client reads it
func client_snapshot(events: Array) -> Dictionary:
	var own := {"vel": Vector3.ZERO, "coyote": 0.0, "jump_buffer": 0.0, "was_on_floor": true, "weapon": 0, "ammo": [30, 7],
		"reloading": false, "reload_left": 0.0, "cooldown": 0.0, "bloom": 0.0, "bandage_cd": 0.0, "blazing_cd": 0.0, "blazing_left": 0.0, "respawn_left": 0.0}
	var shared := NetProtocol.snapshot_shared({"blue": gm.blue_tickets, "red": gm.red_tickets, "over": false, "winner_blue": false, "draw": false,
		"flags": [], "units": [], "events": events.map(func(e: Array) -> Dictionary: return e[1]), "scores": []})
	var buf := NetProtocol.reader(NetProtocol.snapshot(1, 100, 0, roundi(gm.match_time * 1000.0), shared, own, []))
	buf.get_u8()
	return NetProtocol.read_snapshot(buf)

func tool_net_checks() -> void:
	await boot(13)
	await freeze_ai()
	var path := "res://scripts/clips/clip_net.gd"
	var clip_net: Script = load(path) if ResourceLoader.exists(path) else null
	var units: Array = team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player).slice(0, 3)
	await land(units)
	var roles: Array[StringName] = [&"boarder", &"lookout", &"sapper"]
	for i in units.size():
		Roles.assign(units[i], roles[i])
	await frames(3)
	var server := NetServer.new() # not in the tree: only its seats, tick and event ids are used
	server.seats.assign(units)
	server.tick = 100
	var client := QuietClient.new()
	client.gm = gm
	client.main = main_node
	main_node.add_child(client)
	for i in units.size():
		client.units[i] = units[i]
	var first: Array = clip_net.server_events(server) if clip_net else []
	for u: BaseCharacter in units:
		Roles.state(u).tool_uses += 1 # a use, as RoleState.use_tool counts it; tool_used is not emitted, so only the network plays a clip here
	var events: Array = clip_net.server_events(server) if clip_net else []
	var again: Array = clip_net.server_events(server) if clip_net else [null]
	var kinds := events.map(func(e: Array) -> String: return "%d:%d:%d" % [e[1].type, e[1].unit, e[1].role])
	check("tool clips online: the server makes one EV_TOOL_CLIP (180) a use for the boarder and the lookout, none for the sapper, none before a use or twice",
		first.is_empty() and again.is_empty() and kinds == ["180:0:%d" % Roles.ORDER.find(&"boarder"), "180:1:%d" % Roles.ORDER.find(&"lookout")], "ClipNet %s, events %s" % [clip_net != null, str(kinds)])
	var server_src := FileAccess.get_file_as_string("res://scripts/net/net_server.gd")
	check("tool clips online: NetServer sends them with its shared events", server_src.contains("ClipNet.server_events(self)"))
	var snap := client_snapshot(events)
	client._events(snap.events, snap.tick, true)
	await frames(6)
	var clips := units.map(clip_of)
	check("tool clips online: a client plays the boarder's grapnel and the lookout's spyglass, not the sapper's sandbags", clips == [&"grapnel", &"spyglass", &"idle"], str(clips))
	var ap := (units[1] as BaseCharacter).visual.animation_player
	var at := ap.current_animation_position
	client._events(client_snapshot(events).events, snap.tick + NetServer.SNAP_EVERY, true) # the same event rides the next snapshot
	await frames(1)
	check("tool clips online: the event's repeat in the next snapshot does not restart the clip", ap.current_animation == &"spyglass" and ap.current_animation_position > at,
		"%s %.2f s -> %.2f s" % [ap.current_animation, at, ap.current_animation_position])
	server.free()
	client.queue_free()
	await unboot()

# ---- item 8: eight-way movement -----------------------------------------------------------------------------------

## Moves `units` (frozen AI: their physics is off, so only the velocity is set) at the run speed along `heading_at`
## (seconds -> degrees off straight ahead, + right) for `n` frames; returns each unit's playing clip per frame
func steer(units: Array, heading_at: Callable, n: int) -> Array:
	var seen := []
	for u in units:
		seen.append([])
	for f in n:
		var h := deg_to_rad(float(heading_at.call(f / 60.0)))
		for u: BaseCharacter in units:
			u.velocity = u.global_transform.basis * Vector3(sin(h), 0.0, -cos(h)) * BaseCharacter.RUN_SPEED
		await frames(1)
		for i in units.size():
			seen[i].append(clip_of(units[i]))
	return seen

func pops(clips: Array) -> int:
	var out := 0
	for i in range(11, clips.size()):
		if clips[i] != clips[i - 1]:
			out += 1
	return out

func eight_way_checks() -> void:
	await boot(17)
	await freeze_ai()
	var units: Array = [team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)[0],
		team_units(BaseCharacter.Team.RED)[0]]
	for i in units.size():
		place(units[i], Vector3(-20.0 + 8.0 * i, 2.0, 30.0), 0.0)
	await land(units)
	for weave: Array in [[45.0, "forward-right"], [-135.0, "back-left"]]:
		var centre: float = weave[0]
		var seen := await steer(units, func(t: float) -> float: return centre + 15.0 * sin(TAU * t), 180)
		for i in units.size():
			var tag := "eight-way (%s)" % (units[i] as BaseCharacter).visual.skin.resource_path.get_file()
			var clips: Array = seen[i]
			metric("eight_pops_%s_%d" % [weave[1], i], pops(clips))
			check("%s: a %s weave (%.0f +- 15 deg) keeps one clip (at most %d switches after it starts)" % [tag, weave[1], centre, EIGHT_POPS],
				pops(clips) <= EIGHT_POPS, "%d switches, clips %s" % [pops(clips), str(unique(clips))])
		for u: BaseCharacter in units:
			u.velocity = Vector3.ZERO
		await frames(20)
	var sweep := await steer(units, func(t: float) -> float: return wrapf(90.0 * t, -180.0, 180.0), 240)
	for i in units.size():
		var tag := "eight-way (%s)" % (units[i] as BaseCharacter).visual.skin.resource_path.get_file()
		var worst := 0.0
		var at := ""
		for f in range(12, 240):
			var clip: StringName = sweep[i][f]
			var gap := absf(wrapf(wrapf(90.0 * f / 60.0, -180.0, 180.0) - float(TRAVEL.get(clip, 999.0)), -180.0, 180.0)) if TRAVEL.has(clip) else 180.0
			if gap > worst:
				worst = gap
				at = "%s at %.0f deg" % [clip, wrapf(90.0 * f / 60.0, -180.0, 180.0)]
		metric("eight_gap_%d" % i, worst)
		check("%s: over a 360 deg sweep the playing clip travels within %.0f deg of the move" % [tag, EIGHT_GAP_DEG], worst <= EIGHT_GAP_DEG,
			"worst %.1f deg (%s), clips %s" % [worst, at, str(unique(sweep[i]))])
	await unboot()

func unique(a: Array) -> Array:
	var out := []
	for x in a:
		if out.is_empty() or out[-1] != x:
			out.append(x)
	return out.slice(0, 12)

# ---- item 7: turn in place ----------------------------------------------------------------------------------------

## Turns `units` (standing, frozen AI) by `deg_per_s` for `n` frames; returns each unit's toe tracks and clips
func spin(units: Array, deg_per_s: float, n: int) -> Array:
	var out := []
	for u in units:
		out.append([[], [], []])
	for f in n:
		for u: BaseCharacter in units:
			u.velocity = Vector3.ZERO
			u.rotation.y += deg_to_rad(deg_per_s) / 60.0
		await frames(1)
		for i in units.size():
			out[i][0].append(bone_at(units[i], "LeftToeBase"))
			out[i][1].append(bone_at(units[i], "RightToeBase"))
			out[i][2].append(clip_of(units[i]))
	return out

## The world ground distance the planted foot covers: each frame the toe that moves least
func pivot_slide(track: Array) -> float:
	var total := 0.0
	for i in range(1, track[0].size()):
		var steps := []
		for foot in 2:
			var a: Vector3 = track[foot][i - 1]
			var b: Vector3 = track[foot][i]
			steps.append(Vector2(b.x - a.x, b.z - a.z).length())
		total += minf(steps[0], steps[1])
	return total

func turn_checks() -> void:
	await boot(19)
	await freeze_ai()
	var units: Array = [team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)[0],
		team_units(BaseCharacter.Team.RED)[0]]
	for i in units.size():
		place(units[i], Vector3(-20.0 + 8.0 * i, 2.0, 30.0), 0.0)
	await land(units)
	await frames(30)
	for way: Array in [[90.0, &"turn_l", "left"], [-90.0, &"turn_r", "right"]]:
		var tracks := await spin(units, way[0], 120)
		for i in units.size():
			var tag := "turn (%s)" % (units[i] as BaseCharacter).visual.skin.resource_path.get_file()
			var slide := pivot_slide(tracks[i])
			metric("turn_slide_%s_%d" % [way[2], i], slide)
			check("%s: a standing 180 deg turn to the %s moves the planted foot at most %.2f m" % [tag, way[2], TURN_SLIDE_M], slide <= TURN_SLIDE_M,
				"%.3f m" % slide)
			check("%s: a turn to the %s plays %s" % [tag, way[2], way[1]], (tracks[i][2] as Array).slice(10, 110).all(func(c: StringName) -> bool: return c == way[1]),
				str(unique(tracks[i][2])))
		await spin(units, 0.0, 40)
		check("turn: a body that stops turning is back in idle", units.all(func(u: BaseCharacter) -> bool: return clip_of(u) == &"idle"), str(units.map(clip_of)))
	var small := await spin(units, 30.0, 12)
	check("turn: a 6 deg turn (under the bar) stays in idle", small.all(func(t: Array) -> bool: return (t[2] as Array).all(func(c: StringName) -> bool: return c == &"idle")),
		str(small.map(func(t: Array) -> Array: return unique(t[2]))))
	await unboot()

# ---- item 1: the dodge roll -----------------------------------------------------------------------------------------

## A unit vector `heading` degrees off `u`'s facing (+ right), in world space
func way_of(u: BaseCharacter, heading: float) -> Vector3:
	return u.global_transform.basis * Vector3(sin(deg_to_rad(heading)), 0.0, -cos(deg_to_rad(heading)))

## What one roll looks like mid-way and ROLL_AFTER frames after it: `remote` drives the body as a snapshot does
func roll_once(u: BaseCharacter, heading: float, remote: bool) -> Dictionary:
	var n := Moves.ticks(Moves.ROLL_SECONDS)
	var out := {"mid_speed": 0.0, "mid_pos": -1.0}
	var way := way_of(u, heading)
	for f in n + ROLL_AFTER:
		if remote:
			Crouch.ease_to(u, Crouch.POSE_ROLL if f < n else Crouch.POSE_STAND)
			u.velocity = way * (Moves.roll_speed(f, n) if f < n else 0.0)
			u.global_position += u.velocity / 60.0
		else:
			Moves.step(u, way * BaseCharacter.RUN_SPEED if f < n else Vector3.ZERO, 1.0 / 60.0, f == 0)
		await frames(1)
		if f == n / 2:
			out.mid_clip = clip_of(u)
			# the drawn way: the model's turn off the body (+ right), plus 180 deg while the clip plays backwards
			var ap: AnimationPlayer = u.visual.animation_player
			var yaw := ((u.visual as Node3D).transform.basis * u.visual.rest_basis.inverse()).get_euler().y
			out.mid_speed = ap.get_playing_speed() if ap.is_playing() else 0.0
			out.mid_pos = ap.current_animation_position / ap.current_animation_length if ap.current_animation_length > 0.0 else -1.0
			out.mid_heading = wrapf(-rad_to_deg(yaw) + (180.0 if float(out.mid_speed) < 0.0 else 0.0), -180.0, 180.0)
			out.mid_grip = u.visual.holds_weapon()
			out.mid_gun = u.weapon_holder.visible if u.weapon_holder else false
	out.end_clip = clip_of(u)
	out.end_grip = u.visual.holds_weapon()
	out.end_gun = u.weapon_holder.visible if u.weapon_holder else false
	out.end_turned = not (u.visual as Node3D).transform.basis.is_equal_approx(u.visual.rest_basis)
	u.velocity = Vector3.ZERO
	Moves.of(u).roll_cooldown = 0
	await frames(10)
	return out

func roll_checks() -> void:
	await boot(17)
	await freeze_ai()
	var units: Array = [team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)[0],
		team_units(BaseCharacter.Team.RED)[0]]
	for i in units.size():
		place(units[i], Vector3(-20.0 + 8.0 * i, 2.0, 30.0), 0.0)
	await land(units)
	for remote: bool in [false, true]:
		for heading: float in [0.0, 180.0, 90.0, -90.0]:
			for u: BaseCharacter in units:
				var tag := "roll (%s, %s %+.0f deg)" % [u.visual.skin.resource_path.get_file(), "remote" if remote else "own", heading]
				var r := await roll_once(u, heading, remote)
				var gap := absf(wrapf(float(r.mid_heading) - heading, -180.0, 180.0)) if is_finite(float(r.mid_heading)) else 180.0
				metric("roll_gap_%s_%d_%d" % ["remote" if remote else "own", int(heading), units.find(u)], gap)
				var stretch := absf(float(r.mid_speed)) * Moves.ROLL_SECONDS / u.visual.animation_player.get_animation(RollClips.ROLL).length \
					if u.visual.animation_player.has_animation(RollClips.ROLL) else 0.0
				print("ROLL %s: clip %s, drawn %.1f deg off, %s at %.2f of the clip, stretch %.2f (1 = the clip over the roll)" % [tag,
					r.mid_clip, gap, "backwards" if float(r.mid_speed) < 0.0 else "forward", float(r.mid_pos), stretch])
				check("%s: mid-roll plays roll, drawn within %.0f deg of the roll's way, half way through the clip" % [tag, ROLL_GAP_DEG],
					r.mid_clip == RollClips.ROLL and gap <= ROLL_GAP_DEG and absf(float(r.mid_pos) - 0.5) <= 0.2 and absf(stretch - 1.0) <= 0.05,
					"clip %s, drawn %.1f deg off, at %.2f of it, stretch %.2f" % [r.mid_clip, gap, float(r.mid_pos), stretch])
				check("%s: mid-roll the hands are off the gun and the gun is hidden" % tag, not r.mid_grip and not r.mid_gun,
					"hands on %s, gun shown %s" % [r.mid_grip, r.mid_gun])
				check("%s: %d frames after, the hands hold the shown gun, the model faces ahead, no roll clip" % [tag, ROLL_AFTER],
					r.end_grip and r.end_gun and not r.end_turned and r.end_clip != RollClips.ROLL,
					"hands %s, gun %s, turned %s, clip %s" % [r.end_grip, r.end_gun, r.end_turned, r.end_clip])
	await unboot()

# ---- the drop: sent_packing -----------------------------------------------------------------------------------------

## No clip ships that nothing shows: SentPacking hides the body at the knock-out in the same frame, so sent_packing
## (feature install) was never seen. The rest load (mantle, the last added, and death, kept as the retarget reference)
func dropped_checks() -> void:
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
		var model := (load(skin.model_path) as PackedScene).instantiate() as Node3D
		var ap := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var tag := skin.model_path.get_file()
		print("DROPPED %s: %d clips, sent_packing %s, mantle %s, death %s" % [tag, ap.get_animation_list().size(),
			ap.has_animation(&"sent_packing"), ap.has_animation(&"mantle"), ap.has_animation(&"death")])
		check("%s: sent_packing does not ship (the KO hides the body); mantle and death load" % tag,
			not ap.has_animation(&"sent_packing") and ap.has_animation(&"mantle") and ap.has_animation(&"death"),
			"%d clips, sent_packing %s" % [ap.get_animation_list().size(), ap.has_animation(&"sent_packing")])
		model.free()

# ---- item 5: the mantle ---------------------------------------------------------------------------------------------

## What one climb looks like mid-way and MANTLE_AFTER frames after it: `remote` drives the body as a snapshot does
func mantle_once(u: BaseCharacter, remote: bool) -> Dictionary:
	var n := Moves.ticks(Moves.MANTLE_SECONDS)
	var out := {"mid_speed": 0.0, "mid_pos": -1.0, "mid_climbing": false}
	var from := u.global_position
	var to := from + way_of(u, 0.0) * 0.6 + Vector3.UP * 1.1
	var m := Moves.of(u)
	if not remote:
		m.mantle_from = from
		m.mantle_to = to
		m.mantle_left = n
	for f in n + MANTLE_AFTER:
		if remote:
			Crouch.ease_to(u, Crouch.POSE_MANTLE if f < n else Crouch.POSE_STAND)
			var before := u.global_position
			u.global_position = from.lerp(to, minf(float(f + 1) / n, 1.0))
			u.velocity = (u.global_position - before) * 60.0 if f < n else Vector3.ZERO
		else:
			Moves.step(u, Vector3.ZERO, 1.0 / 60.0, false)
		await frames(1)
		if f == n / 2:
			# the precondition: the body is climbing (its own move state, or the pose a snapshot sent)
			out.mid_climbing = m.is_mantling() if not remote else int(u.get_meta(RollClips.META_NET_POSE, -1)) == Crouch.POSE_MANTLE
			out.mid_clip = clip_of(u)
			var ap: AnimationPlayer = u.visual.animation_player
			out.mid_speed = ap.get_playing_speed() if ap.is_playing() else 0.0
			out.mid_pos = ap.current_animation_position / ap.current_animation_length if ap.current_animation_length > 0.0 else -1.0
			out.mid_grip = u.visual.holds_weapon()
			out.mid_gun = u.weapon_holder.visible if u.weapon_holder else false
	out.end_clip = clip_of(u)
	out.end_grip = u.visual.holds_weapon()
	out.end_gun = u.weapon_holder.visible if u.weapon_holder else false
	u.velocity = Vector3.ZERO
	return out

func mantle_checks() -> void:
	paused = false
	await boot(29)
	await freeze_ai()
	var units: Array = [team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)[0],
		team_units(BaseCharacter.Team.RED)[0]]
	for remote: bool in [false, true]:
		for i in units.size():
			var u: BaseCharacter = units[i]
			place(u, Vector3(-20.0 + 8.0 * i, 2.0, 30.0), 0.0)
			await land([u])
			var tag := "mantle (%s, %s)" % [u.visual.skin.resource_path.get_file(), "remote" if remote else "own"]
			var r := await mantle_once(u, remote)
			var length := u.visual.animation_player.get_animation(MantleClips.MANTLE).length \
				if u.visual.animation_player.has_animation(MantleClips.MANTLE) else 0.0
			var stretch := absf(float(r.mid_speed)) * Moves.MANTLE_SECONDS / length if length > 0.0 else 0.0
			print("MANTLE %s: climbing %s, clip %s at %.2f of it, stretch %.2f (1 = the clip over the climb); after: clip %s" % [tag,
				r.mid_climbing, r.mid_clip, float(r.mid_pos), stretch, r.end_clip])
			check("%s: precondition, the body is climbing mid-way" % tag, r.mid_climbing)
			check("%s: mid-climb plays mantle, half way through the clip, stretched over the climb" % tag,
				r.mid_clip == MantleClips.MANTLE and absf(float(r.mid_pos) - 0.5) <= 0.2 and absf(stretch - 1.0) <= 0.05,
				"clip %s, at %.2f of it, stretch %.2f" % [r.mid_clip, float(r.mid_pos), stretch])
			check("%s: mid-climb the hands are off the gun and the gun is hidden" % tag, not r.mid_grip and not r.mid_gun,
				"hands on %s, gun shown %s" % [r.mid_grip, r.mid_gun])
			check("%s: %d frames after, the hands hold the shown gun, no mantle clip" % [tag, MANTLE_AFTER],
				r.end_grip and r.end_gun and r.end_clip != MantleClips.MANTLE,
				"hands %s, gun %s, clip %s" % [r.end_grip, r.end_gun, r.end_clip])
	await unboot()

# ---- item 4: the losers' defeated --------------------------------------------------------------------------------

func head_height(u: BaseCharacter) -> float:
	return bone_at(u, "Head").y - u.global_position.y

## The hands' mean height over the feet
func hands_height(u: BaseCharacter) -> float:
	return (bone_at(u, "LeftHand").y + bone_at(u, "RightHand").y) * 0.5 - u.global_position.y

func pose_of(u: BaseCharacter) -> Array:
	var sk := skeleton_of(u)
	var out := []
	for b in sk.get_bone_count():
		out.append(sk.get_bone_pose_rotation(b))
	return out

func pose_turn(a: Array, b: Array) -> float:
	var worst := 0.0
	for i in a.size():
		worst = maxf(worst, rad_to_deg((a[i] as Quaternion).angle_to(b[i] as Quaternion)))
	return worst

## Lane finale (main's ruling 1, 2026-11-28): the losers' pose counts from the reveal (Finale.reveal_at, after the
## quiet beat); the pratfall is death_fwd held where it lands. Read by group and property, so the suite still parses on
## a tree with no finale. False: no reveal in 6 s.
const LOSE_CLIP := &"death_fwd"
func to_reveal() -> bool:
	for i in 360:
		var f := root.get_tree().get_first_node_in_group(&"finale")
		if f and float(f.get("reveal_at")) >= 0.0:
			return true
		await frames(1)
	return false

func defeated_checks(reduced: bool) -> void:
	var tag := "defeated (%s)" % ("reduced motion" if reduced else "full motion")
	AccessSettings.reduced_motion = reduced
	await boot(23 if reduced else 21)
	await freeze_ai()
	var losing := BaseCharacter.Team.BLUE if reduced else BaseCharacter.Team.RED
	var team_all: Array = team_units(losing).filter(func(u: BaseCharacter) -> bool: return not u is Player)
	await land(team_all)
	var beaten: BaseCharacter = team_all.back()
	beaten.health_component.take_damage(100000.0, false)
	await frames(2)
	var losers: Array = team_all.filter(func(u: BaseCharacter) -> bool: return not u.health_component.is_dead)
	var winners: Array = team_units(BaseCharacter.Team.RED if reduced else BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u.health_component.is_dead)
	var standing := losers.map(head_height)
	var held := losers.map(hands_height)
	gm.end_match(losing == BaseCharacter.Team.RED)
	var revealed: bool = await to_reveal()
	check("%s: the result is revealed after the finale's quiet beat (Finale.reveal_at)" % tag, revealed)
	await frames(12)
	var clips := losers.map(clip_of)
	print("DEFEATED %s: losers play %s (%s), winners %s, beaten %s" % [tag, str(clips), losers[0].visual.skin.resource_path.get_file() if losers.size() > 0 else "-",
		str(winners.map(clip_of)), clip_of(beaten)])
	check("%s: on the reveal every standing loser plays the pratfall (%s) within 0.2 s, its gun put away" % [tag, LOSE_CLIP], losers.size() >= 3
		and clips.all(func(c: StringName) -> bool: return c == LOSE_CLIP) and losers.all(func(u: BaseCharacter) -> bool: return u.weapon_holder == null or not u.weapon_holder.visible),
		"%s, guns %s" % [str(clips), str(losers.map(func(u: BaseCharacter) -> bool: return u.weapon_holder != null and u.weapon_holder.visible))])
	check("%s: the winners cheer into victory; no winner and no beaten loser plays the pratfall or defeated" % tag,
		winners.all(func(u: BaseCharacter) -> bool: return clip_of(u) in [&"cheer", &"victory"]) and not clip_of(beaten) in [&"defeated", LOSE_CLIP], "winners %s, beaten %s" % [str(winners.map(clip_of)), clip_of(beaten)])
	var early := losers.map(pose_of)
	await frames(78) # 1.5 s after the reveal: the fall is over, the match paused behind the results screen
	var drops := []
	var hangs := []
	var turns := []
	for i in losers.size():
		drops.append(snappedf(float(standing[i]) - head_height(losers[i]), 0.001))
		hangs.append(snappedf(float(held[i]) - hands_height(losers[i]), 0.001))
		turns.append(snappedf(pose_turn(early[i], pose_of(losers[i])), 0.01))
	print("DEFEATED %s: hands drop %s m, head drop %s m, bone turn from 0.2 s to 1.5 s %s deg (paused %s)" % [tag, str(hangs), str(drops), str(turns), str(paused)])
	metric("defeated_hands_min_%s" % ("reduced" if reduced else "full"), hangs.min() if hangs.size() > 0 else 0.0)
	check("%s: 1.5 s after the reveal every loser's hands hang at least %.2f m lower than they held the gun, its head lower (the slump)" % [tag, DEFEAT_HANDS_M],
		losers.size() >= 3 and hangs.all(func(d: float) -> bool: return d >= DEFEAT_HANDS_M) and drops.all(func(d: float) -> bool: return d > 0.0), "hands %s, head %s" % [str(hangs), str(drops)])
	if reduced:
		check("reduced motion: the losers hold one still pose from the result on (no bone turns more than %.1f deg)" % DEFEAT_STILL_DEG,
			turns.all(func(t: float) -> bool: return t <= DEFEAT_STILL_DEG), str(turns))
	else:
		check("full motion: the losers' clip moves after the result (a bone turns more than 2 deg)", turns.all(func(t: float) -> bool: return t > 2.0), str(turns))
	paused = false
	for u: BaseCharacter in losers:
		u.health_component.reset()
		u.reset_for_respawn()
	await frames(20)
	check("%s: after a respawn the losers no longer play defeated or the pratfall and hold the shown gun" % tag, losers.all(func(u: BaseCharacter) -> bool:
		return not clip_of(u) in [&"defeated", LOSE_CLIP] and u.visual.holds_weapon() and u.weapon_holder != null and u.weapon_holder.visible),
		str(losers.map(func(u: BaseCharacter) -> String: return "%s/%s/%s" % [clip_of(u), u.visual.holds_weapon(), u.weapon_holder != null and u.weapon_holder.visible])))
	AccessSettings.reduced_motion = false
	await unboot()

func defeated_draw_check() -> void:
	await boot(25)
	await freeze_ai()
	gm.end_match(false, true)
	await to_reveal() # lane finale: a wait only (the results come after the quiet beat)
	await frames(12)
	var clips := characters().map(clip_of)
	check("defeated: a draw: nobody plays defeated or victory", not clips.has(&"defeated") and not clips.has(&"victory") and not clips.has(LOSE_CLIP) and not clips.has(&"cheer"), str(clips))
	await unboot()

# ---- item 2: deaths by hit direction ------------------------------------------------------------------------------

## Kills `u` with `killer` standing 6 m off its facing at `heading` deg (+ right). `how`: "server" (take_damage names the
## killer), "client" (the kill event first, the death 6 frames later, no killer), "late" (the death first, the event 3
## frames later). Returns the clip a few frames in, what decided it, and, after the fall, how much farther from the
## killer the head lies than the unit's feet and how far the hips lie off the unit.
func kill_once(u: BaseCharacter, killer: BaseCharacter, heading: float, headshot: bool, how: String, client: NetClient, id: int) -> Dictionary:
	killer.global_position = u.global_position + way_of(u, heading) * 6.0
	(u.visual as Node3D).transform.basis = Basis(Vector3.UP, 0.8) * u.visual.rest_basis # as a roll leaves it
	var kill := {"type": NetProtocol.EV_KILL, "id": id, "victim": 0, "killer": 1, "headshot": headshot}
	client.units[0] = u
	client.units[1] = killer
	if how == "server":
		u.health_component.take_damage(1000.0, headshot, killer, u.global_position + Vector3.UP)
	else:
		if how == "client":
			var snap := client_snapshot([[0, kill]])
			client._events(snap.events, snap.tick, true)
			await frames(6)
		u.health_component.take_damage(1000.0, false, null)
		if how == "late":
			await frames(3)
			var snap := client_snapshot([[0, kill]])
			client._events(snap.events, snap.tick, true)
	gm._respawn_at.erase(u)
	await frames(8) # past the pose hold (DeathClips.HOLD_S, feature deaths)
	var out := {"clip": clip_of(u), "from": str(u.visual.get_meta(&"death_clips_from", "-")),
		"faces": (u.visual as Node3D).transform.basis.is_equal_approx(u.visual.rest_basis)}
	var ap: AnimationPlayer = u.visual.animation_player
	await frames(ceili((ap.current_animation_length - ap.current_animation_position) * 60.0) + 15)
	var feet := Vector2(u.global_position.x, u.global_position.z)
	var to_killer := (Vector2(killer.global_position.x, killer.global_position.z) - feet).normalized()
	var head := bone_at(u, "Head")
	var hips := bone_at(u, "Hips")
	out.away = -(Vector2(head.x, head.z) - feet).dot(to_killer)
	out.hips = (Vector2(hips.x, hips.z) - feet).length()
	u.health_component.reset()
	u.reset_for_respawn()
	await frames(5)
	return out

func death_checks() -> void:
	await boot(19)
	await freeze_ai()
	var units: Array = [team_units(BaseCharacter.Team.BLUE).filter(func(u: BaseCharacter) -> bool: return not u is Player)[0],
		team_units(BaseCharacter.Team.RED)[0]]
	for i in units.size():
		place(units[i], Vector3(-20.0 + 10.0 * i, 2.0, 30.0), 30.0 - 60.0 * i)
	await land(units)
	var client := QuietClient.new()
	client.gm = gm
	client.main = main_node
	main_node.add_child(client)
	var id := 0
	var runs: Array = []
	for how: String in ["server", "client"]:
		for heading: float in DEATH_SECTORS:
			runs.append([how, heading, false, DEATH_SECTORS[heading]])
	runs.append(["late", 180.0, false, &"death_fwd"])
	runs.append(["server", 180.0, true, &"death"])
	runs.append(["client", 90.0, true, &"death"])
	for r: Array in runs:
		for i in units.size():
			var u: BaseCharacter = units[i]
			id += 1
			var o := await kill_once(u, units[1 - i], r[1], r[2], r[0], client, id)
			var tag := "death (%s, %s, killer %+.0f deg%s)" % [u.visual.skin.resource_path.get_file(), r[0], r[1], ", headshot" if r[2] else ""]
			print("DEATH %s: clip %s (decided by %s), head %.2f m away from the killer, hips %.2f m off, faces ahead %s" % [tag, o.clip, o.from, o.away, o.hips, o.faces])
			metric("death_away_%s_%d_%d%s" % [r[0], int(r[1]), i, "_hs" if r[2] else ""], o.away)
			check("%s: plays %s" % [tag, r[3]], o.clip == r[3], "%s (decided by %s)" % [o.clip, o.from])
			if not r[2]:
				check("%s: the fallen head lies at least %.1f m farther from the killer than the feet, the hips within %.1f m of the unit" % [tag, DEATH_AWAY_M, DEATH_HIPS_M],
					o.away >= DEATH_AWAY_M and o.hips <= DEATH_HIPS_M, "head %.2f m away, hips %.2f m off" % [o.away, o.hips])
			if r[0] == "server":
				check("%s: the model faces the body's way (a roll's turn is gone)" % tag, o.faces)
	client.queue_free()
	await unboot()
