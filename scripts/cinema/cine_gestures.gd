class_name CineGestures
extends RefCounted
# Procedural acting for the story shorts: named clips built on the Mixamo skeleton from code, until (or unless) a
# Mixamo clip of the same name is in the acting library (CineClips.find asks the library first).
#
# A pose is written as bone DIRECTIONS in the model's own space (+Z ahead, +Y up, +X the character's left; arm
# presets below give x as "outward" and are mirrored per side), plus small turns ("rot", degrees: x bends forward,
# y turns left, z leans right) for the spine, neck and head. Legs are solved by two-bone IK onto ankle targets on
# the floor, so a crouch, a bob or a hop never moves a planted foot. Each clip is sampled at 30 fps into a Godot
# Animation for the rig that plays it (exact for that skin's bone lengths) and cached; build_gestures.gd saves
# the same clips as an AnimationLibrary for any other use.
#
# Upper-body gestures carry a whole pose (a standing body under them); CineActor layers them over another clip
# with "layer": "upper", so the legs of a walk keep walking. Locomotion cycles (sneak, climb_ladder) report how far
# they carry the body per second (natural_speed), and CineActor can drive them by the distance the blocking covers.

const FPS: float = 30.0
const P := "mixamorig_"
## name -> [seconds, loops, natural speed m/s along travel_axis (0: none), travel axis]
const GESTURES := {
	&"stand": [4.0, true, 0.0],
	&"talking": [2.4, true, 0.0],
	&"pointing": [1.6, false, 0.0],
	&"point_left": [1.6, false, 0.0],
	&"tap": [0.9, false, 0.0],
	&"nod": [1.0, false, 0.0],
	&"head_shake": [1.1, false, 0.0],
	&"look_around": [3.0, true, 0.0],
	&"glance_left": [1.0, false, 0.0],
	&"shrug": [1.4, false, 0.0],
	&"surprised": [0.9, false, 0.0],
	&"freeze": [2.0, true, 0.0],
	&"nope": [1.1, false, 0.0],
	&"thinking": [1.0, false, 0.0],
	&"disappointed": [1.4, false, 0.0],
	&"sigh": [1.4, false, 0.0],
	&"salute": [1.0, false, 0.0],
	&"cheer": [0.8, true, 0.0],
	&"wave": [0.8, true, 0.0],
	&"flinch": [0.7, false, 0.0],
	&"hands_on_hips": [0.8, false, 0.0],
	&"arms_crossed": [0.8, false, 0.0],
	&"pinch": [1.2, false, 0.0],
	&"haul": [0.9, true, 0.0],
	&"cheer_fist": [0.7, true, 0.0],
	&"cheer_low": [0.6, true, 0.0],
	&"look_down": [1.2, false, 0.0],
	&"walk_relaxed": [1.0, true, 1.2],
	&"sneak": [1.2, true, 0.6667],
	&"climb_ladder": [1.0, true, 0.6],
}
## Other names a shot list (or a Mixamo download) may use for the same gesture
const ALIASES := {&"point": &"pointing", &"tap_board": &"tap", &"climb": &"climb_ladder", &"slump": &"disappointed", &"walk": &"walk_relaxed"}
const SNEAK_STRIDE: float = 0.40
const WALK_STRIDE: float = 0.6
const CLIMB_RISE: float = 0.6

# arm presets: [upper arm, forearm, hand] directions, x = outward
const ARM_DOWN := [Vector3(0.22, -1.0, 0.02), Vector3(0.12, -1.0, 0.16), Vector3(0.06, -1.0, 0.2)]
const ARM_HIP := [Vector3(0.58, -0.75, -0.25), Vector3(-0.62, -0.65, 0.35), Vector3(-0.5, -0.7, 0.45)]
const ARM_POINT := [Vector3(0.14, 0.12, 1.0), Vector3(0.06, 0.14, 1.0), Vector3(0.02, 0.12, 1.0)]
const ARM_POINT_SIDE := [Vector3(0.85, 0.14, 0.52), Vector3(0.82, 0.16, 0.56), Vector3(0.8, 0.14, 0.58)]
const ARM_UP := [Vector3(0.85, 0.3, 0.25), Vector3(0.05, 1.0, 0.12), Vector3(0.0, 1.0, 0.2)]
const ARM_HALF_UP := [Vector3(0.75, -0.45, 0.3), Vector3(0.12, 1.0, 0.35), Vector3(0.05, 1.0, 0.3)]
const ARM_CROSS_LOW := [Vector3(0.3, -0.85, 0.35), Vector3(-0.95, 0.15, 0.3), Vector3(-0.95, 0.2, -0.1)]
const ARM_CROSS_HIGH := [Vector3(0.32, -0.8, 0.4), Vector3(-0.9, 0.3, 0.3), Vector3(-0.9, 0.3, -0.1)]
const ARM_PINCH := [Vector3(0.25, -0.55, 0.8), Vector3(-0.15, 0.85, 0.5), Vector3(-0.1, 0.85, 0.45)]
const ARM_CHEER := [Vector3(0.42, 0.9, 0.12), Vector3(0.2, 1.0, 0.1), Vector3(0.12, 1.0, 0.1)]
const ARM_SALUTE := [Vector3(0.88, 0.2, 0.42), Vector3(-0.78, 0.55, 0.22), Vector3(-0.85, 0.28, 0.42)]
const ARM_WAVE := [Vector3(0.75, 0.5, 0.25), Vector3(0.25, 1.0, 0.05), Vector3(0.2, 1.0, 0.1)]
const ARM_SHRUG := [Vector3(0.35, -0.85, 0.2), Vector3(0.55, -0.05, 0.8), Vector3(0.7, 0.15, 0.7)]
const ARM_THINK := [Vector3(0.25, -0.85, 0.4), Vector3(-0.55, 0.8, 0.25), Vector3(-0.35, 0.9, 0.2)]
const ARM_ACROSS := [Vector3(0.25, -0.9, 0.3), Vector3(-0.85, 0.1, 0.5), Vector3(-0.9, 0.0, 0.3)]
const ARM_TALK_A := [Vector3(0.3, -0.75, 0.55), Vector3(0.1, 0.25, 1.0), Vector3(0.15, 0.1, 1.0)]
const ARM_TALK_B := [Vector3(0.36, -0.8, 0.45), Vector3(0.3, -0.05, 1.0), Vector3(0.35, -0.1, 1.0)]
const ARM_SNEAK := [Vector3(0.32, -0.55, 0.75), Vector3(0.08, 0.7, 0.72), Vector3(0.05, -0.75, 0.65)]
const ARM_SLUMP := [Vector3(0.12, -1.0, 0.16), Vector3(0.06, -1.0, 0.2), Vector3(0.03, -1.0, 0.22)]

static var _cache: Dictionary = {} # "rig id|name" -> CineClips.Clip

static func has(clip_name: StringName) -> bool:
	return GESTURES.has(ALIASES.get(clip_name, clip_name))

static func names() -> Array:
	return GESTURES.keys()

## The clip `clip_name` sampled for `rig` (cached)
static func clip(clip_name: StringName, rig: CineClips.Rig) -> CineClips.Clip:
	clip_name = ALIASES.get(clip_name, clip_name)
	var key := "%d|%s" % [rig.get_instance_id(), clip_name]
	if _cache.has(key):
		return _cache[key]
	var spec: Array = GESTURES[clip_name]
	var length := float(spec[0])
	var anim := Animation.new()
	anim.length = length
	anim.loop_mode = Animation.LOOP_LINEAR if spec[1] else Animation.LOOP_NONE
	var out := CineClips.Clip.new()
	out.name = clip_name
	out.anim = anim
	out.rig = rig
	out.length = length
	out.loops = spec[1]
	out.source = &"procedural"
	out.natural_speed = float(spec[2])
	out.travel_axis = Vector3.UP if clip_name == &"climb_ladder" else Vector3.BACK
	if clip_name == &"walk_relaxed":
		out.natural_speed = 2.0 * WALK_STRIDE / length
	for i in rig.names.size():
		var t := anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(t, NodePath("Armature/Skeleton3D:" + rig.names[i]))
		out.rot_track[i] = t
	out.hips_track = anim.add_track(Animation.TYPE_POSITION_3D)
	anim.track_set_path(out.hips_track, NodePath("Armature/Skeleton3D:" + rig.names[rig.hips]))
	var frames := int(round(length * FPS))
	for f in frames + 1:
		var tt := minf(length, f / FPS)
		var solved := solve(rig, pose(clip_name, tt, rig))
		var rots: Array = solved["rot"]
		for i in rots.size():
			anim.rotation_track_insert_key(out.rot_track[i], tt, rots[i])
		anim.position_track_insert_key(out.hips_track, tt, solved["hips"])
	_cache[key] = out
	return out

# ---- solving: a pose spec -> local bone rotations and the hips position ------------------------------------------
static func _q(deg: Vector3) -> Quaternion:
	return Quaternion.from_euler(Vector3(deg_to_rad(deg.x), deg_to_rad(deg.y), deg_to_rad(deg.z)))

static func _arc(a: Vector3, b: Vector3) -> Quaternion:
	var d := a.dot(b)
	if d > 0.99999:
		return Quaternion.IDENTITY
	if d < -0.99999:
		var axis := a.cross(Vector3.UP)
		return Quaternion((axis if axis.length() > 0.01 else a.cross(Vector3.RIGHT)).normalized(), PI)
	return Quaternion(a, b)

static func _idx(rig: CineClips.Rig, short: String) -> int:
	return int(rig.index.get(P + short, -1))

## spec: {"<Bone>": {"dir": Vector3, "rot": Vector3 deg, "twist": deg}, "_hips": Vector3 offset (model, metres)}
static func solve(rig: CineClips.Rig, spec: Dictionary) -> Dictionary:
	var n := rig.names.size()
	var g: Array[Quaternion] = []
	g.resize(n)
	var rots: Array[Quaternion] = []
	rots.resize(n)
	var model_rot := rig.to_model.basis.get_rotation_quaternion()
	for i in n:
		var p := rig.parent[i]
		var parent_g: Quaternion = g[p] if p >= 0 else model_rot
		var q := parent_g * rig.rest_local[i]
		var s: Dictionary = spec.get(rig.names[i].trim_prefix(P), {})
		if s.has("rot"):
			q = _q(s["rot"]) * q
		if s.has("dir") and rig.rest_dir[i] != Vector3.ZERO:
			var now := (q * rig.rest_global[i].inverse()) * rig.rest_dir[i]
			q = _arc(now.normalized(), (s["dir"] as Vector3).normalized()) * q
		if s.has("twist") and rig.rest_dir[i] != Vector3.ZERO:
			var axis := ((q * rig.rest_global[i].inverse()) * rig.rest_dir[i]).normalized()
			q = Quaternion(axis, deg_to_rad(float(s["twist"]))) * q
		g[i] = q.normalized()
		rots[i] = (parent_g.inverse() * g[i]).normalized()
	var hips := rig.rest_pos[rig.hips]
	if spec.has("_hips"):
		hips += rig.to_model.basis.inverse() * (spec["_hips"] as Vector3)
	return {"rot": rots, "hips": hips}

## Two-bone IK: from `root` reach `target` with bones l1, l2, bending towards `pole`: [upper dir, lower dir]
static func two_bone(root: Vector3, target: Vector3, l1: float, l2: float, pole: Vector3) -> Array:
	var to := target - root
	var d := clampf(to.length(), absf(l1 - l2) + 0.002, (l1 + l2) * 0.9995)
	var dir := to.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var a := acos(cos_a)
	var side := pole - dir * pole.dot(dir)
	side = side.normalized() if side.length() > 0.001 else Vector3.FORWARD
	var upper := (dir * cos(a) + side * sin(a)).normalized()
	var mid := root + upper * l1
	return [upper, (root + dir * d - mid).normalized()]

static func _len(rig: CineClips.Rig, a: String, b: String) -> float:
	return (rig.rest_head[_idx(rig, b)] - rig.rest_head[_idx(rig, a)]).length()

## The legs onto ankle targets (model space). feet: {"Left": {"ankle": V3, "foot": dir, "toe": dir}, "Right": ...}
static func legs(rig: CineClips.Rig, spec: Dictionary, hips_off: Vector3, hips_rot: Vector3, feet: Dictionary) -> void:
	var hips_i := rig.hips
	var turn := _q(hips_rot)
	var hips_pos := rig.rest_head[hips_i] + hips_off
	spec["Hips"] = {"rot": hips_rot}
	spec["_hips"] = hips_off
	for side: String in feet:
		var up := _idx(rig, side + "UpLeg")
		if up < 0:
			continue
		var f: Dictionary = feet[side]
		var hip_joint := hips_pos + turn * (rig.rest_head[up] - rig.rest_head[hips_i])
		var out := 1.0 if side == "Left" else -1.0
		var r := two_bone(hip_joint, f["ankle"], _len(rig, side + "UpLeg", side + "Leg"), _len(rig, side + "Leg", side + "Foot"), Vector3(0.12 * out, 0.0, 1.0))
		spec[side + "UpLeg"] = {"dir": r[0]}
		spec[side + "Leg"] = {"dir": r[1]}
		spec[side + "Foot"] = {"dir": f.get("foot", rig.rest_dir[_idx(rig, side + "Foot")])}
		if f.has("toe"):
			spec[side + "ToeBase"] = {"dir": f["toe"]}

## An arm from a preset ([upper, fore, hand], x outward), mirrored for the side
static func arm(spec: Dictionary, side: String, preset: Array, twist: float = 0.0) -> void:
	var m := 1.0 if side == "Left" else -1.0
	var bones := ["Arm", "ForeArm", "Hand"]
	for k in 3:
		var v: Vector3 = preset[k]
		spec[side + bones[k]] = {"dir": Vector3(v.x * m, v.y, v.z)}
	if twist != 0.0:
		spec[side + "Hand"]["twist"] = twist * m

static func mix_arm(a: Array, b: Array, w: float) -> Array:
	return [(a[0] as Vector3).lerp(b[0], w), (a[1] as Vector3).lerp(b[1], w), (a[2] as Vector3).lerp(b[2], w)]

static func smooth(u: float) -> float:
	u = clampf(u, 0.0, 1.0)
	return u * u * (3.0 - 2.0 * u)

static func bump(t: float, at: float, width: float) -> float:
	var u := (t - at) / width
	return 0.0 if absf(u) >= 1.0 else 0.5 + 0.5 * cos(u * PI)

static func rest_ankle(rig: CineClips.Rig, side: String) -> Vector3:
	return rig.rest_head[_idx(rig, side + "Foot")]

# ---- the poses -----------------------------------------------------------------------------------------------
## A standing body: soft knees, breathing, arms down. crouch lowers the hips (metres).
static func stand(rig: CineClips.Rig, t: float, crouch: float = 0.0) -> Dictionary:
	var spec := {}
	var breath := sin(t * TAU / 4.0)
	var hips_off := Vector3(0.006 * sin(t * TAU / 8.0), -0.018 - crouch + 0.004 * breath, 0.0)
	legs(rig, spec, hips_off, Vector3.ZERO, {"Left": {"ankle": rest_ankle(rig, "Left")}, "Right": {"ankle": rest_ankle(rig, "Right")}})
	spec["Spine"] = {"rot": Vector3(2.0 + 0.8 * breath, 0.0, 0.0)}
	spec["Spine2"] = {"rot": Vector3(-0.8 * breath, 0.0, 0.0)}
	spec["Head"] = {"rot": Vector3(-2.0, 0.0, 0.0)}
	var sway := 0.03 * sin(t * TAU / 4.0 + 0.6)
	arm(spec, "Left", mix_arm(ARM_DOWN, [ARM_DOWN[0] + Vector3(0.0, 0.0, sway), ARM_DOWN[1], ARM_DOWN[2]], 1.0))
	arm(spec, "Right", mix_arm(ARM_DOWN, [ARM_DOWN[0] + Vector3(0.0, 0.0, -sway), ARM_DOWN[1], ARM_DOWN[2]], 1.0))
	return spec

static func pose(clip_name: StringName, t: float, rig: CineClips.Rig) -> Dictionary:
	var s := stand(rig, t)
	match clip_name:
		&"talking":
			var w := 0.5 + 0.5 * sin(t * TAU / 1.2)
			arm(s, "Right", mix_arm(ARM_TALK_A, ARM_TALK_B, w), -60.0)
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_TALK_B, 0.35 + 0.25 * sin(t * TAU / 1.2 + 2.0)), -40.0)
			s["Spine1"] = {"rot": Vector3(0.0, 4.0 * sin(t * TAU / 2.4), 0.0)}
			s["Head"] = {"rot": Vector3(-2.0 + 4.0 * sin(t * TAU / 0.8), 3.0 * sin(t * TAU / 2.4), 0.0)}
		&"pointing", &"point_left":
			var k := smooth(t / 0.35)
			var jab := 0.06 * (bump(t, 0.7, 0.12) + bump(t, 1.1, 0.12))
			var side := "Right" if clip_name == &"pointing" else "Left"
			var other := "Left" if side == "Right" else "Right"
			var target: Array = ARM_POINT if clip_name == &"pointing" else ARM_POINT_SIDE
			var aim := [target[0], (target[1] as Vector3) + Vector3(0.0, -jab * 3.0, 0.0), (target[2] as Vector3) + Vector3(0.0, -jab * 4.0, 0.0)]
			arm(s, side, mix_arm(ARM_DOWN, aim, k))
			arm(s, other, mix_arm(ARM_DOWN, ARM_HIP, smooth((t - 0.1) / 0.4)))
			var twist := 25.0 if clip_name == &"point_left" else -6.0
			s["Spine1"] = {"rot": Vector3(4.0 * k, twist * k, 0.0)}
			s["Head"] = {"rot": Vector3(-4.0 * k, 0.4 * twist * k, 0.0)}
		&"tap":
			var k := smooth(t / 0.2)
			var poke := 0.25 * (bump(t, 0.3, 0.1) + bump(t, 0.55, 0.1))
			arm(s, "Right", mix_arm(ARM_DOWN, [ARM_POINT[0] + Vector3(0.0, -0.35, 0.0), ARM_POINT[1] + Vector3(0.0, -0.3 - poke, 0.0), ARM_POINT[2] + Vector3(0.0, -0.5 - poke, 0.0)], k * (1.0 - smooth((t - 0.7) / 0.2))))
			s["Spine1"] = {"rot": Vector3(5.0 * k, -5.0 * k, 0.0)}
		&"nod":
			var a := 15.0 * bump(t, 0.25, 0.18) + 11.0 * bump(t, 0.6, 0.16)
			s["Neck"] = {"rot": Vector3(a * 0.4, 0.0, 0.0)}
			s["Head"] = {"rot": Vector3(-2.0 + a, 0.0, 0.0)}
		&"head_shake":
			var env := smooth(t / 0.12) * (1.0 - smooth((t - 0.85) / 0.25))
			var a := 24.0 * sin(t * TAU * 2.4) * env
			s["Neck"] = {"rot": Vector3(0.0, a * 0.35, 0.0)}
			s["Head"] = {"rot": Vector3(2.0, a, 0.0)}
		&"look_around":
			var yaw := 38.0 * sin(t * TAU / 3.0)
			s["Spine1"] = {"rot": Vector3(0.0, 0.3 * yaw, 0.0)}
			s["Neck"] = {"rot": Vector3(0.0, 0.25 * yaw, 0.0)}
			s["Head"] = {"rot": Vector3(-3.0 + 5.0 * sin(t * TAU / 1.5), 0.45 * yaw, 0.0)}
		&"glance_left":
			var k := smooth(t / 0.3)
			s["Spine1"] = {"rot": Vector3(0.0, 20.0 * k, 0.0)}
			s["Neck"] = {"rot": Vector3(0.0, 20.0 * k, 0.0)}
			s["Head"] = {"rot": Vector3(-6.0 * k, 38.0 * k, 0.0)}
		&"shrug":
			var k := smooth(t / 0.3) * (1.0 - smooth((t - 0.9) / 0.45))
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_SHRUG, k), 70.0 * k)
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_SHRUG, k), 70.0 * k)
			s["LeftShoulder"] = {"dir": Vector3(1.0, 0.45 * k, 0.0)}
			s["RightShoulder"] = {"dir": Vector3(-1.0, 0.45 * k, 0.0)}
			s["Head"] = {"rot": Vector3(-2.0, 0.0, 9.0 * k)}
		&"surprised":
			# a hop on the spot: down, up 22 cm, land, settle; the hands fly up and stay up (frozen)
			var lift := -0.07 * bump(t, 0.1, 0.1) + 0.22 * bump(t, 0.3, 0.2) - 0.05 * bump(t, 0.6, 0.12) - 0.02 * smooth((t - 0.6) / 0.2)
			var air := maxf(0.0, lift)
			var tuck := 0.07 * bump(t, 0.3, 0.17)
			var feet := {}
			for side: String in ["Left", "Right"]:
				feet[side] = {"ankle": rest_ankle(rig, side) + Vector3(0.0, air + tuck, 0.0)}
			legs(rig, s, Vector3(0.0, -0.018 + lift, 0.0), Vector3(-5.0 * smooth(t / 0.25), 0.0, 0.0), feet)
			var k := smooth((t - 0.05) / 0.2)
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_HALF_UP, k), -80.0 * k)
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_HALF_UP, k), -80.0 * k)
			s["Head"] = {"rot": Vector3(-8.0 * k, 0.0, 0.0)}
		&"freeze":
			var shake := 0.012 * sin(t * TAU * 9.0)
			arm(s, "Left", [ARM_HALF_UP[0], ARM_HALF_UP[1] + Vector3(shake, 0.0, 0.0), ARM_HALF_UP[2]], -80.0)
			arm(s, "Right", [ARM_HALF_UP[0], ARM_HALF_UP[1] + Vector3(-shake, 0.0, 0.0), ARM_HALF_UP[2]], -80.0)
			s["Head"] = {"rot": Vector3(-6.0, 0.0, 0.0)}
		&"nope": # still frozen with the hands up, the head says no
			var env := smooth(t / 0.12) * (1.0 - smooth((t - 0.85) / 0.25))
			var a := 22.0 * sin(t * TAU * 2.4) * env
			arm(s, "Left", ARM_HALF_UP, -80.0)
			arm(s, "Right", ARM_HALF_UP, -80.0)
			s["Neck"] = {"rot": Vector3(0.0, a * 0.35, 0.0)}
			s["Head"] = {"rot": Vector3(-4.0, a, 0.0)}
		&"thinking":
			var k := smooth(t / 0.5)
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_THINK, k), -30.0 * k)
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_ACROSS, smooth((t - 0.05) / 0.5)))
			s["Head"] = {"rot": Vector3(6.0 * k, -4.0 * k, 5.0 * k)}
		&"disappointed":
			# the slump: a breath in, then everything sags; the knees go soft
			var sigh := 0.6 * bump(t, 0.25, 0.25)
			var k := smooth((t - 0.35) / 0.6)
			s = stand(rig, t, 0.05 * k)
			s["Spine"] = {"rot": Vector3(2.0 + 14.0 * k - 5.0 * sigh, 0.0, 0.0)}
			s["Spine1"] = {"rot": Vector3(6.0 * k, 0.0, 0.0)}
			s["Neck"] = {"rot": Vector3(8.0 * k, 0.0, 0.0)}
			s["Head"] = {"rot": Vector3(-2.0 + 18.0 * k - 6.0 * sigh, 0.0, 0.0)}
			s["LeftShoulder"] = {"dir": Vector3(1.0, -0.22 * k + 0.25 * sigh, 0.08)}
			s["RightShoulder"] = {"dir": Vector3(-1.0, -0.22 * k + 0.25 * sigh, 0.08)}
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_SLUMP, k))
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_SLUMP, k))
		&"sigh": # the slump of a man in a hat: the breath goes out of the chest and shoulders, the head drops only a little,
			# so a hat on it keeps its face to the camera (a full slump tips a tricorn flat)
			var sigh := 0.6 * bump(t, 0.25, 0.25)
			var k := smooth((t - 0.35) / 0.6)
			s = stand(rig, t, 0.04 * k)
			s["Spine"] = {"rot": Vector3(2.0 + 12.0 * k - 5.0 * sigh, 0.0, 0.0)}
			s["Spine1"] = {"rot": Vector3(4.0 * k, 0.0, 0.0)}
			s["Spine2"] = {"rot": Vector3(-3.0 * k, 0.0, 0.0)} # the chest gives way, the neck holds the head up
			s["Neck"] = {"rot": Vector3(-6.0 * k, 0.0, 0.0)}
			s["Head"] = {"rot": Vector3(-2.0 + 2.0 * k - 6.0 * sigh, 0.0, 0.0)}
			s["LeftShoulder"] = {"dir": Vector3(1.0, -0.26 * k + 0.25 * sigh, 0.1)}
			s["RightShoulder"] = {"dir": Vector3(-1.0, -0.26 * k + 0.25 * sigh, 0.1)}
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_SLUMP, k))
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_SLUMP, k))
		&"salute":
			var k := smooth(t / 0.3)
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_SALUTE, k), -90.0 * k)
			s["Spine2"] = {"rot": Vector3(-3.0 * k, 0.0, 0.0)}
			s["Head"] = {"rot": Vector3(-5.0 * k, 0.0, 0.0)}
		&"cheer":
			var pump := 0.5 + 0.5 * sin(t * TAU / 0.8)
			var arms := [ARM_CHEER[0], (ARM_CHEER[1] as Vector3) + Vector3(0.15 * pump, -0.2 * pump, 0.0), ARM_CHEER[2]]
			arm(s, "Left", arms, -60.0)
			arm(s, "Right", arms, -60.0)
			var bob := 0.03 * absf(sin(t * TAU / 0.8))
			legs(rig, s, Vector3(0.0, -0.018 - bob, 0.0), Vector3.ZERO, {"Left": {"ankle": rest_ankle(rig, "Left")}, "Right": {"ankle": rest_ankle(rig, "Right")}})
			s["Head"] = {"rot": Vector3(-10.0, 0.0, 0.0)}
		&"cheer_fist": # one fist punching the air, the other hand on the hip (a sergeant's cheer)
			var pump := 0.5 + 0.5 * sin(t * TAU / 0.7)
			arm(s, "Right", [ARM_CHEER[0] + Vector3(0.1, -0.25 * (1.0 - pump), 0.15), (ARM_CHEER[1] as Vector3) + Vector3(0.0, 0.0, 0.1 * (1.0 - pump)), ARM_CHEER[2]], -60.0)
			arm(s, "Left", ARM_HIP)
			var dip := 0.025 * (1.0 - pump)
			legs(rig, s, Vector3(0.0, -0.018 - dip, 0.0), Vector3.ZERO, {"Left": {"ankle": rest_ankle(rig, "Left")}, "Right": {"ankle": rest_ankle(rig, "Right")}})
			s["Spine1"] = {"rot": Vector3(-3.0, 4.0 * pump, 0.0)}
			s["Head"] = {"rot": Vector3(-12.0, 0.0, 0.0)}
		&"cheer_low": # both fists pumping beside the head, in turn (a smaller, quicker cheer)
			var ph := t * TAU / 0.6
			for side: String in ["Left", "Right"]:
				var up := 0.5 + 0.5 * sin(ph + (0.0 if side == "Left" else PI))
				arm(s, side, [Vector3(0.8, 0.05 + 0.25 * up, 0.3), Vector3(0.25, 1.0, 0.25), Vector3(0.15, 1.0, 0.25)], -70.0)
			var hop := 0.02 * absf(sin(ph))
			legs(rig, s, Vector3(0.0, -0.018 - hop, 0.0), Vector3.ZERO, {"Left": {"ankle": rest_ankle(rig, "Left")}, "Right": {"ankle": rest_ankle(rig, "Right")}})
			s["Spine1"] = {"rot": Vector3(0.0, 0.0, 3.0 * sin(ph))}
			s["Head"] = {"rot": Vector3(-8.0, 0.0, 0.0)}
		&"look_down": # the arms come down, the head and the chest tip forward: something is down there
			var k := smooth(t / 0.45)
			s["Spine1"] = {"rot": Vector3(9.0 * k, 0.0, 0.0)}
			s["Neck"] = {"rot": Vector3(14.0 * k, 0.0, 0.0)}
			s["Head"] = {"rot": Vector3(-2.0 + 26.0 * k, 0.0, 0.0)}
		&"wave":
			var w := 0.5 + 0.5 * sin(t * TAU / 0.8)
			arm(s, "Right", [ARM_WAVE[0], (ARM_WAVE[1] as Vector3).lerp(Vector3(-0.3, 1.0, 0.15), w), (ARM_WAVE[2] as Vector3).lerp(Vector3(-0.35, 1.0, 0.15), w)], -90.0)
			s["Spine1"] = {"rot": Vector3(0.0, 0.0, 3.0 * sin(t * TAU / 0.8))}
			s["Head"] = {"rot": Vector3(-4.0, 0.0, -4.0)}
		&"flinch":
			var k := smooth(t / 0.1) * (1.0 - smooth((t - 0.25) / 0.45))
			s["LeftShoulder"] = {"dir": Vector3(1.0, 0.4 * k, 0.0)}
			s["RightShoulder"] = {"dir": Vector3(-1.0, 0.4 * k, 0.0)}
			s["Neck"] = {"rot": Vector3(10.0 * k, 0.0, 0.0)}
			s["Head"] = {"rot": Vector3(-2.0 + 12.0 * k, 0.0, 0.0)}
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_TALK_B, 0.5 * k))
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_TALK_B, 0.5 * k))
			legs(rig, s, Vector3(0.0, -0.018 - 0.04 * k, 0.0), Vector3.ZERO, {"Left": {"ankle": rest_ankle(rig, "Left")}, "Right": {"ankle": rest_ankle(rig, "Right")}})
		&"hands_on_hips":
			var k := smooth(t / 0.4)
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_HIP, k))
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_HIP, k))
			s["Spine2"] = {"rot": Vector3(-4.0 * k, 0.0, 0.0)}
			s["Head"] = {"rot": Vector3(-5.0 * k, 0.0, 0.0)}
		&"arms_crossed":
			var k := smooth(t / 0.45)
			arm(s, "Left", mix_arm(ARM_DOWN, ARM_CROSS_HIGH, k))
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_CROSS_LOW, smooth((t - 0.08) / 0.45)))
			s["Head"] = {"rot": Vector3(-4.0 * k, 0.0, 0.0)}
		&"pinch": # "a little bit": the hand up in front of the face, finger and thumb nearly touching
			var k := smooth(t / 0.3)
			arm(s, "Right", mix_arm(ARM_DOWN, ARM_PINCH, k), -70.0 * k)
			for f in ["Index1", "Index2", "Index3"]:
				s["RightHand" + f] = {"rot": Vector3(0.0, 0.0, -28.0 * k)}
			for f in ["Thumb1", "Thumb2"]:
				s["RightHand" + f] = {"rot": Vector3(0.0, 22.0 * k, 0.0)}
			s["Head"] = {"rot": Vector3(-6.0 * k, 0.0, 6.0 * k)}
			s["Spine1"] = {"rot": Vector3(3.0 * k, 0.0, 0.0)}
		&"haul": # hand over hand on a rope in front of the chest (a flag's halyard): each pull dips the body a little
			var ph := fposmod(t / 0.9, 1.0)
			var dip := 0.5 - 0.5 * cos(ph * TAU * 2.0)
			legs(rig, s, Vector3(0.0, -0.03 - 0.025 * dip, 0.03), Vector3(5.0, 0.0, 0.0), {"Left": {"ankle": rest_ankle(rig, "Left")}, "Right": {"ankle": rest_ankle(rig, "Right")}})
			for side: String in ["Left", "Right"]:
				var p := fposmod(ph + (0.5 if side == "Left" else 0.0), 1.0)
				var shoulder := rig.rest_head[_idx(rig, side + "Arm")] + Vector3(0.0, -0.03, 0.03)
				# the hand grips high and pulls down (first half), then lets go and reaches up again, a little wider
				var y := 0.3 - 0.5 * smooth(p * 2.0) if p < 0.5 else -0.2 + 0.5 * smooth((p - 0.5) * 2.0)
				var out := 1.0 if side == "Left" else -1.0
				var wide := 0.035 + (0.04 * sin((p - 0.5) * TAU) if p >= 0.5 else 0.0)
				var wrist := Vector3(wide * out, shoulder.y + y, 0.36)
				var r := two_bone(shoulder, wrist, _len(rig, side + "Arm", side + "ForeArm"), _len(rig, side + "ForeArm", side + "Hand"), Vector3(0.9 * out, -0.6, -0.1))
				s[side + "Arm"] = {"dir": r[0]}
				s[side + "ForeArm"] = {"dir": r[1]}
				s[side + "Hand"] = {"dir": Vector3(-0.2 * out, 0.9, 0.4), "twist": -70.0 * out}
			s["Spine1"] = {"rot": Vector3(3.0 + 3.0 * dip, 5.0 * sin(ph * TAU), 0.0)}
			s["Head"] = {"rot": Vector3(-18.0, 0.0, 0.0)} # eyes on the flag
		&"walk_relaxed":
			s = _walk(rig, t)
		&"sneak":
			s = _sneak(rig, t)
		&"climb_ladder":
			s = _climb(rig, t)
	return s

# A cartoon tiptoe, one cycle = two steps. In place: the planted toe slides back at exactly the speed the body
# must move forward (SNEAK_STRIDE per half cycle), so a blocking at natural_speed keeps it still on the ground.
static func _sneak(rig: CineClips.Rig, t: float) -> Dictionary:
	var s := {}
	var cycle: float = GESTURES[&"sneak"][0]
	var ph := fposmod(t / cycle, 1.0)
	var feet := {}
	for side: String in ["Left", "Right"]:
		var p := fposmod(ph + (0.0 if side == "Left" else 0.5), 1.0)
		var rest := rest_ankle(rig, side)
		var toe_rest := rig.rest_head[_idx(rig, side + "ToeBase")]
		var foot_len := (toe_rest - rest).length()
		var z := 0.0
		var lift := 0.0
		if p < 0.5: # planted on the ball of the foot, sliding back
			z = SNEAK_STRIDE * (0.5 - p * 2.0)
		var pitch_deg := 52.0
		if p >= 0.5: # swing: a high, slow knee lift; the foot leaves the ground at once and levels out in the air
			var u := (p - 0.5) * 2.0
			z = SNEAK_STRIDE * (-0.5 + smooth(u))
			lift = 0.16 * pow(maxf(0.0, sin(u * PI)), 0.7)
			pitch_deg = lerpf(52.0, 35.0, sin(u * PI))
		var pitch := deg_to_rad(pitch_deg)
		var foot_dir := Vector3(0.0, -sin(pitch), cos(pitch))
		var toe := Vector3(toe_rest.x, toe_rest.y + lift, z + 0.1)
		feet[side] = {"ankle": toe - foot_dir * foot_len, "foot": foot_dir, "toe": Vector3(0.0, -0.15, 1.0)}
	var bob := 0.025 * cos(ph * TAU * 2.0)
	legs(rig, s, Vector3(0.0, -0.06 + bob, 0.02), Vector3(16.0, 0.0, 0.0), feet)
	s["Spine1"] = {"rot": Vector3(4.0, 5.0 * sin(ph * TAU), 0.0)}
	s["Neck"] = {"rot": Vector3(-10.0, 0.0, 0.0)}
	s["Head"] = {"rot": Vector3(-10.0, -6.0 * sin(ph * TAU), 0.0)}
	var swing := 0.12 * sin(ph * TAU)
	arm(s, "Left", [ARM_SNEAK[0] + Vector3(0.0, 0.0, -swing), ARM_SNEAK[1], ARM_SNEAK[2]], -40.0)
	arm(s, "Right", [ARM_SNEAK[0] + Vector3(0.0, 0.0, swing), ARM_SNEAK[1], ARM_SNEAK[2]], -40.0)
	return s

# An everyday walk, one cycle = two steps, in place like the sneak: the planted foot slides back at the speed the
# body moves on, heel to toe; the arms swing against the legs.
static func _walk(rig: CineClips.Rig, t: float) -> Dictionary:
	var s := {}
	var cycle: float = GESTURES[&"walk_relaxed"][0]
	var ph := fposmod(t / cycle, 1.0)
	var feet := {}
	for side: String in ["Left", "Right"]:
		var p := fposmod(ph + (0.0 if side == "Left" else 0.5), 1.0)
		var rest := rest_ankle(rig, side)
		var z := 0.0
		var lift := 0.0
		if p < 0.5:
			z = WALK_STRIDE * (0.5 - p * 2.0)
		else:
			var u := (p - 0.5) * 2.0
			z = WALK_STRIDE * (-0.5 + smooth(u))
			lift = 0.09 * sin(u * PI)
		feet[side] = {"ankle": Vector3(rest.x * 0.85, rest.y + lift, rest.z + z)}
	var bob := 0.018 * cos(ph * TAU * 2.0)
	legs(rig, s, Vector3(0.0, -0.035 + bob, 0.0), Vector3(3.0, 4.0 * sin(ph * TAU), 0.0), feet)
	s["Spine1"] = {"rot": Vector3(0.0, -6.0 * sin(ph * TAU), 0.0)}
	s["Head"] = {"rot": Vector3(-2.0, 3.0 * sin(ph * TAU), 0.0)}
	var swing := 0.35 * sin(ph * TAU)
	arm(s, "Left", [ARM_DOWN[0] + Vector3(0.0, 0.0, -swing), ARM_DOWN[1] + Vector3(0.0, 0.0, -swing * 0.6 + 0.15), ARM_DOWN[2]])
	arm(s, "Right", [ARM_DOWN[0] + Vector3(0.0, 0.0, swing), ARM_DOWN[1] + Vector3(0.0, 0.0, swing * 0.6 + 0.15), ARM_DOWN[2]])
	return s

# Up a ladder in front (+Z), two rungs a cycle. Hands and feet grip in turn (right hand with the left foot); a
# gripping hand or foot slides down at the climb speed in model space, i.e. stays on its rung while the body rises.
static func _climb(rig: CineClips.Rig, t: float) -> Dictionary:
	var s := {}
	var cycle: float = GESTURES[&"climb_ladder"][0]
	var ph := fposmod(t / cycle, 1.0)
	var half := CLIMB_RISE * 0.5
	var feet := {}
	for side: String in ["Left", "Right"]:
		var p := fposmod(ph + (0.0 if side == "Left" else 0.5), 1.0)
		var rest := rest_ankle(rig, side)
		var y := 0.0
		var z := 0.2
		if p < 0.5:
			y = half * (0.5 - p * 2.0)
		else:
			var u := (p - 0.5) * 2.0
			y = half * (-0.5 + smooth(u))
			z = 0.2 - 0.12 * sin(u * PI)
		feet[side] = {"ankle": Vector3(rest.x * 0.8, rest.y + 0.12 + y, z), "foot": Vector3(0.0, -0.2, 1.0)}
	legs(rig, s, Vector3(0.0, 0.0, 0.06), Vector3(-4.0, 0.0, 0.0), feet)
	for side: String in ["Left", "Right"]:
		var p := fposmod(ph + (0.5 if side == "Left" else 0.0), 1.0)
		var shoulder := rig.rest_head[_idx(rig, side + "Arm")] + Vector3(0.0, 0.0, 0.06)
		var y := 0.0
		var z := 0.34
		if p < 0.5:
			y = half * (0.5 - p * 2.0)
		else:
			var u := (p - 0.5) * 2.0
			y = half * (-0.5 + smooth(u))
			z = 0.34 - 0.1 * sin(u * PI)
		var out := 1.0 if side == "Left" else -1.0
		var wrist := Vector3(0.2 * out, shoulder.y + 0.32 + y, z)
		var r := two_bone(shoulder, wrist, _len(rig, side + "Arm", side + "ForeArm"), _len(rig, side + "ForeArm", side + "Hand"), Vector3(0.6 * out, -1.0, -0.2))
		s[side + "Arm"] = {"dir": r[0]}
		s[side + "ForeArm"] = {"dir": r[1]}
		s[side + "Hand"] = {"dir": Vector3(0.0, 0.6, 1.0), "twist": -80.0 * out}
	s["Head"] = {"rot": Vector3(-14.0, 0.0, 0.0)}
	return s
