class_name ShareCardMoment
extends Node
# The share card's moment (lane clip; main's LOOK fix 1, 2026-11-26): when the Play of the Match's picture is taken,
# and what its camera frames.
#   The clip plays over the paused match (the game-over screen), and a paused match runs no SentPacking, so the kill's
#   gag would not fly in it. This node flies it: at the moment's kill + DeathClips.PUFF_S it hides the victim's
#   puppet and launches the gag through KillGags.replay_gag (the killcam's call: flown and heard, not logged, so the
#   recorder hears nothing), with KillGags running for the clip. `ready()` is true once the flying body is out of the
#   KO puff (its bottom ShareCard.CLEAR_M over the launch point), or at the latest when the flight is ShareCard.PEAK_U
#   of its way; `target()` is the flying body's box, the killer's place and the puppets' bodies.
#   A moment with no gag (or reduced motion, or no KillGags) is taken at its key time, framing the victim's puppet
#   (or the hero's when it has no victim).
#   The hat (main's LOOK fix 2, 2026-11-26): a paused match runs no SentPacking either, so the victim's hat would not
#   pop in the clip. This node pops its own at the launch (SentPacking's mesh and material, read off the node by its
#   group: the same no-load-path rule), back toward the killer so it stays between the two, and lets it fall and lie;
#   `target().subject` is its box when the moment is a hat shot, and the card's camera keeps it in the picture.
#   Reduced motion: the hat lies on the ground where the victim stood, as SentPacking puts it.
#   The poster (main's hat-shot LOOK and rulings 1-2, 2026-11-27): the card is a still, and a hat shot's still is "the
#   hat in the air over the head". At the hit (the moment's key time, the victim still upright in DeathClips' hold) this
#   node poses a second hat, PosterHat, at the top of its pop (the head + POP^2 / 2g = 0.52 m), rolled POSTER_TILT about
#   the shot's line so it shows its long side, on ShareCard.POSTER_LAYER, which only the card's camera draws. The
#   picture is due at once, before the KO puff, so no dust and no star is in it; target() gives the victim's puppet as
#   the box, the poster hat's own vertices as the subject and `poster` for ShareCard.aim_poster. The card may scale the
#   poster hat (scale_poster, at most POSTER_SCALE_MAX) when the roll alone leaves it under the bar. The clip itself
#   keeps the live timing: its own hat pops at the launch, PUFF_S after the hit, as SentPacking's does.
#   A body card (2026-11-27 11:45): its still is the hit as well, the victim's own puppet on its feet; the clip
#   flies the gag at the launch all the same.
#   The live match's leftover gags (a frozen star, dust) are taken out of the air when the clip starts (KillGags.clear).
# Made by PlayOfMatch.play as a child of the MatchReplay; it frees itself when the replay ends and puts back what it
# changed (KillGags's process mode, the puppet's body).

const NODE_NAME := "ShareCardMoment"
const GAGS_GROUP := &"kill_gags" # KillGags.GROUP, by name (the killcam's way: no load path from here to the charm layer)
## A puppet's box when there is no flying body: a unit's height
const UNIT_BOX := Vector3(0.8, 1.8, 0.8)
const PACKING_GROUP := &"sent_packing" # SentPacking.GROUP, by name
## The hat's pop (SentPacking's POP_SPEED, POP_SPIN, HEAD_HEIGHT, GRAVITY), and its drift back toward the killer (m/s)
const HAT_POP := 3.2
const HAT_SPIN := 14.0
const HAT_HEAD_M := 1.7
const HAT_GRAVITY := 9.8
const HAT_DRIFT := 0.9
## The poster hat's roll about the shot's line (rad), and the most the card may scale it (ruling 1: in the card only)
const POSTER_TILT := 1.22
const POSTER_SCALE_MAX := 1.4

var potm: Dictionary = {}
var replay: MatchReplay = null
## The flight's id in KillGags (-1: none flies)
var flight_id: int = -1
var launched: bool = false
## Where the gag was launched (the puff's middle); INF before
var launch: Vector3 = Vector3.INF
## What made ready() true: "clear" (out of the puff), "cap" (PEAK_U), "no flight", "key time"; "" before
var ready_by: String = ""
var _gags: Node = null
var _gags_mode: int = Node.PROCESS_MODE_INHERIT
var _hidden: Node3D = null
## The clip's own popped hat (null: none); its speed, and the ground it lands on
var hat: MeshInstance3D = null
var _hat_vel := Vector3.ZERO
var _hat_ground := 0.0
## The dust over the picture's centre third when ready() last measured it, and the flight's time when the picture
## first fell due
var puff: float = -1.0
var _due_at: float = -1.0
## The poster's hat (null: none): its scale, its mesh's vertices (local), where its middle hangs, the shot's line
var poster: MeshInstance3D = null
var poster_scale: float = 1.0
var _poster_local: PackedVector3Array = PackedVector3Array()
var _poster_at := Vector3.ZERO
var _poster_dir := Vector3.FORWARD
## The clip's time when its own hat popped (-INF: not yet), and whether the live gags were cleared
var hat_popped_at: float = -INF
var _cleared: bool = false

static func attach(r: MatchReplay, moment: Dictionary) -> ShareCardMoment:
	var old := of(r)
	if old:
		old.free()
	var m := ShareCardMoment.new()
	m.name = NODE_NAME
	m.potm = moment
	m.replay = r
	m.process_mode = Node.PROCESS_MODE_ALWAYS
	r.add_child(m)
	r.ended.connect(func(_skipped: bool) -> void:
		if is_instance_valid(m):
			m.queue_free(), CONNECT_ONE_SHOT)
	return m

static func of(r: MatchReplay) -> ShareCardMoment:
	return r.get_node_or_null(NODE_NAME) as ShareCardMoment if r else null

func _time() -> float:
	return replay.replay.time if replay and replay.replay else -INF

func _puppet(id: int) -> BaseCharacter:
	return replay.replay.puppet(id) if replay and replay.replay else null

## A hat shot: the hat is the picture's subject
func hat_shot() -> bool:
	return bool(potm.get("head", false)) or str(potm.get("deed", "")) == "kill_head"

## The hat the card shows: the poster's while the picture is due, else the clip's own
func card_hat() -> MeshInstance3D:
	return poster if poster else hat

func _process(delta: float) -> void:
	if not _cleared: # ruling 3: the live match's gags are not the clip's picture (a frozen star stood in tiles7)
		_cleared = true
		var live := get_tree().get_first_node_in_group(GAGS_GROUP)
		if live and live.has_method("clear"):
			live.call("clear")
		# 2026-11-27 11:12: nor are its dropped hats (one lay on the ground beside the victim in tiles8)
		var packing := get_tree().get_first_node_in_group(PACKING_GROUP)
		if packing and packing.has_method("clear_hats"):
			packing.call("clear_hats")
	_fly_hat(delta)
	_pose_poster()
	if launched or str(potm.get("gag", "")) == "" or _time() < float(potm.get("key_time", 0.0)) + DeathClips.PUFF_S:
		return
	launched = true
	if poster: # the still's moment is over: the clip goes on with its own hat
		poster.queue_free()
		poster = null
	var victim := _puppet(int(potm.get("victim", -1)))
	_gags = get_tree().get_first_node_in_group(GAGS_GROUP)
	if victim and (_gags == null or AccessSettings.reduced_motion):
		_pop_hat(victim, Vector3.ZERO)
	if victim == null or _gags == null or AccessSettings.reduced_motion:
		return
	var killer := _puppet(int(potm.get("hero", -1)))
	var at := victim.global_position + Vector3.UP * 1.0 # the puff's middle (SentPacking: the hips + 0.3)
	launch = at
	var dir := Vector3.ZERO
	if killer:
		dir = Vector3(at.x - killer.global_position.x, 0.0, at.z - killer.global_position.z)
	if dir.length() < 0.05:
		dir = -victim.global_basis.z
		dir.y = 0.0
	_pop_hat(victim, -dir.normalized())
	_gags.call("clear")
	flight_id = int(_gags.call("replay_gag", at, dir.normalized(), int(victim.team), StringName(str(potm["gag"])),
		StringName(str(potm.get("accent", ""))), victim)) # -1: KillGags is off
	if flight_id < 0:
		return
	_gags_mode = _gags.process_mode
	_gags.process_mode = Node.PROCESS_MODE_ALWAYS # the match is paused: the clip's own gag flies all the same
	if victim.visual:
		_hidden = victim.visual
		_hidden.visible = false # the stand-in body flies; one body is drawn, never two

## The victim's hat leaves its head (SentPacking's pop: up POP_SPEED, spinning), drifting along `back` (flat; zero: it
## lies on the ground at once, reduced motion's way). Nothing when the match has no SentPacking.
func _pop_hat(victim: BaseCharacter, back: Vector3) -> void:
	var holder := _hat_holder(victim)
	if holder == null or hat != null:
		return
	hat = _hat_node("ClipHat", holder)
	hat_popped_at = _time()
	var at := victim.global_position
	_hat_ground = _ground_under(victim)
	if back == Vector3.ZERO:
		hat.global_transform = Transform3D(Basis.IDENTITY, Vector3(at.x, _hat_ground, at.z))
		return
	_hat_vel = back * HAT_DRIFT + Vector3.UP * HAT_POP
	hat.global_transform = Transform3D(Basis.IDENTITY, at + Vector3.UP * HAT_HEAD_M)

## SentPacking's hats of the victim's team (null: the match has no SentPacking)
func _hat_holder(victim: BaseCharacter) -> MultiMeshInstance3D:
	var packing := get_tree().get_first_node_in_group(PACKING_GROUP)
	var holder := packing.get_node_or_null("Hats%d" % clampi(int(victim.team), 0, 1)) as MultiMeshInstance3D if packing else null
	return holder if holder and holder.multimesh and holder.multimesh.mesh else null

func _hat_node(node_name: String, holder: MultiMeshInstance3D) -> MeshInstance3D:
	var h := MeshInstance3D.new()
	h.name = node_name
	h.mesh = holder.multimesh.mesh
	h.material_override = holder.material_override
	h.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(h)
	return h

func _ground_under(victim: BaseCharacter) -> float:
	var at := victim.global_position
	var space := victim.get_world_3d().direct_space_state if victim.is_inside_tree() else null
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.5, at + Vector3.DOWN * 40.0, 1)) if space else {}
	return (hit["position"] as Vector3).y if not hit.is_empty() else at.y

## The poster's hat, once, at the hit of a hat shot: at the top of its pop over the victim's head, rolled about the
## shot's line. Nothing with no SentPacking, with no victim, or once the gag is launched.
func _pose_poster() -> void:
	if poster != null or launched or not hat_shot() or _time() < float(potm.get("key_time", 0.0)):
		return
	var victim := _puppet(int(potm.get("victim", -1)))
	var holder := _hat_holder(victim) if victim else null
	if holder == null:
		return
	var seen := {}
	for p: Vector3 in holder.multimesh.mesh.get_faces():
		seen[p.snapped(Vector3.ONE * 0.001)] = true
	_poster_local = PackedVector3Array(seen.keys())
	if _poster_local.is_empty():
		return
	poster = _hat_node("PosterHat", holder)
	poster.layers = ShareCard.POSTER_LAYER
	_hat_ground = _ground_under(victim)
	var killer := _puppet(int(potm.get("hero", -1)))
	var dir := Vector3(victim.global_position.x - killer.global_position.x, 0.0, victim.global_position.z - killer.global_position.z) if killer else Vector3.ZERO
	if dir.length() < 0.05:
		dir = -victim.global_basis.z
		dir.y = 0.0
	_poster_dir = dir.normalized() if dir.length() > 0.01 else Vector3.FORWARD
	_poster_at = victim.global_position + Vector3.UP * (HAT_HEAD_M + HAT_POP * HAT_POP / (2.0 * HAT_GRAVITY))
	scale_poster(1.0)

## Sets the poster hat's scale (1 .. POSTER_SCALE_MAX) and places it: its long side up (rolled POSTER_TILT about the
## shot's line), the middle of its drawn box at the top of the pop. Returns the scale it has.
func scale_poster(s: float) -> float:
	if poster == null:
		return 1.0
	poster_scale = clampf(s, 1.0, POSTER_SCALE_MAX)
	var d := _poster_dir
	var b := (Basis(d, POSTER_TILT) * Basis(d, Vector3.UP, d.cross(Vector3.UP))).scaled(Vector3.ONE * poster_scale)
	var box := AABB(b * _poster_local[0], Vector3.ZERO)
	for p: Vector3 in _poster_local:
		box = box.expand(b * p)
	poster.global_transform = Transform3D(b, _poster_at - box.get_center())
	return poster_scale

## The poster hat's vertices in the world ([] with no poster)
func poster_points() -> Array:
	var out: Array = []
	if poster:
		for p: Vector3 in _poster_local:
			out.append(poster.global_transform * p)
	return out

## SentPacking's flight of a hat: up, spinning, down onto the ground (one small hop), then it lies still
func _fly_hat(delta: float) -> void:
	if hat == null or _hat_vel == Vector3.ZERO:
		return
	_hat_vel.y -= HAT_GRAVITY * delta
	var pos := hat.global_position + _hat_vel * delta
	var spin := HAT_SPIN * delta
	if pos.y <= _hat_ground and _hat_vel.y < 0.0:
		pos.y = _hat_ground
		_hat_vel = Vector3(_hat_vel.x * 0.4, -_hat_vel.y * 0.25, _hat_vel.z * 0.4) if _hat_vel.y < -2.0 else Vector3.ZERO
	hat.global_transform = Transform3D(Basis(Vector3.UP, spin) * hat.global_basis.orthonormalized(), pos)

func _flight() -> Dictionary:
	if _gags == null or flight_id < 0:
		return {}
	for f: Dictionary in _gags.get("flights"):
		if int(f["id"]) == flight_id:
			return f
	return {}

## The picture is due: the flying body is out of the puff (or the flight is PEAK_U of its way, or over), or the
## moment has no flight and its time came. A fixed share of the flight does not do: the blunderbuss body is still in
## its flat skid (0.3 m up, inside the puff) at 0.25, and the keg's is a speck in an empty sky by then.
## Once due, the picture also waits (up to ShareCard.PUFF_WAIT_S) until the gag's dust covers no more than
## ShareCard.PUFF_COVER_MAX of the card picture's centre third, measured through the card's own camera (LOOK fix 3).
func ready() -> bool:
	if replay == null or replay.replay == null:
		return false
	_pose_poster()
	if poster:
		ready_by = "the hat at the top of its pop (poster, hat x%.2f)" % poster_scale
		return true
	# 2026-11-27 11:45: a body card's still is the hit too, the victim on its feet in DeathClips' hold, before the
	# launch carries the body away (a double kill's second victim was a speck in the sky, 8 % of the clear area high)
	if not launched and str(potm.get("gag", "")) != "" and _puppet(int(potm.get("victim", -1))) != null \
		and _time() >= float(potm.get("key_time", 0.0)):
		ready_by = "the hit (a body card, before the launch)"
		return true
	ready_by = _ready_by()
	if ready_by == "" or flight_id < 0 or not get_viewport():
		return ready_by != ""
	var f := _flight()
	var now := float(f["t"]) if not f.is_empty() else INF # the gag's own clock (it runs while the match is paused)
	if _due_at < 0.0:
		_due_at = now
	var st := ShareCard.stage(get_viewport(), target())
	puff = float(st.get("aim", {}).get("puff", 0.0))
	ShareCard.unstage(st)
	if puff > ShareCard.PUFF_COVER_MAX and now - _due_at < ShareCard.PUFF_WAIT_S:
		return false
	ready_by += ", puff %.2f%s" % [puff, " (waited out)" if puff > ShareCard.PUFF_COVER_MAX else ""]
	return true

func _ready_by() -> String:
	if flight_id >= 0:
		var f := _flight()
		if f.is_empty():
			return "flight over"
		var box: AABB = target().get("box", AABB())
		if box.size != Vector3.ZERO and box.position.y >= launch.y + ShareCard.CLEAR_M:
			return "clear"
		var flight_s: float = _gags.get_script().get_script_constant_map().get("FLIGHT_S", 0.7)
		return "cap" if float(f["t"]) >= ShareCard.PEAK_U * flight_s else ""
	if launched:
		return "no flight" # a gag that could not fly: the victim's puppet at the puff
	return "key time" if str(potm.get("gag", "")) == "" and _time() >= float(potm.get("key_time", 0.0)) else ""

## What the card's camera frames: {box (the victim: the flying body, else its puppet), points (its 8 corners, turned
## with the body), killer (the killer's chest, INF
## when none), exclude (the puppets' bodies, which do not stop the camera)}
func target() -> Dictionary:
	var victim := _puppet(int(potm.get("victim", -1)))
	var hero := _puppet(int(potm.get("hero", -1)))
	var subject := victim if victim else hero
	var box := AABB()
	var pts: Array = [] # the body's own box, turned with it: a tumbling body's world box is up to half again its size
	var f := _flight()
	if not f.is_empty() and int(f["slot"]) >= 0:
		var body := (_gags.get("_body_nodes") as Array)[int(f["slot"])] as MeshInstance3D
		box = body.global_transform * body.get_aabb()
		for i in 8:
			pts.append(body.global_transform * body.get_aabb().get_endpoint(i))
	elif not f.is_empty():
		var s := float(f["scale"])
		box = AABB(f["pos"] - UNIT_BOX * s * Vector3(0.5, 0.0, 0.5), UNIT_BOX * s)
	elif subject:
		box = AABB(subject.global_position - UNIT_BOX * Vector3(0.5, 0.0, 0.5), UNIT_BOX)
	else:
		return {}
	var exclude: Array[RID] = []
	for p: BaseCharacter in [victim, hero]:
		if p:
			exclude.append(p.get_rid())
	var out := {"box": box, "killer": hero.global_position + Vector3.UP * 1.2 if hero and victim else Vector3.INF,
		"exclude": exclude, "flight": flight_id, "launch": launch, "ready_by": ready_by,
		"points": pts if not pts.is_empty() else ShareCard.corners(box), "refresh": target, "gags": _gags}
	# LOOK fix 1: the flying body is drawn in the unit's own material while the picture is taken (no 40 m rim)
	if not f.is_empty() and int(f["slot"]) >= 0 and victim:
		var look: Dictionary = _gags.call("look_of", victim)
		if not look.is_empty() and look.get("material") != null:
			out["body"] = (_gags.get("_body_nodes") as Array)[int(f["slot"])]
			out["live_material"] = look["material"]
	# LOOK fix 2: a hat shot's hat is the picture's subject
	if poster and victim:
		out["subject"] = poster_points()
		out["poster"] = true
		out["scale_hat"] = scale_poster
		out["hat_scale"] = poster_scale
	elif hat and hat_shot():
		var hb := hat.global_transform * hat.get_aabb()
		out["subject"] = ShareCard.corners(hb)
	return out

func _exit_tree() -> void:
	if _gags and is_instance_valid(_gags) and flight_id >= 0:
		_gags.process_mode = _gags_mode as Node.ProcessMode
	if _hidden and is_instance_valid(_hidden):
		_hidden.visible = true
