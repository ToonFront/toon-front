extends "res://tests/lib/test_case.gd"
# Feature acting (2026-11-24): Mixamo acting clips for the story shorts in place of gestures drawn in code. Every clip
# is measured on both factions' shipped rigs, as CineClips retargets it at run time (world-space delta from each
# rig's own rest, hips scaled by the hip heights). The bars, chosen here (the design gives none):
#   library   every wanted gesture (data/cinema/acting.json) is installed under its exact CineGestures name, or
#             rejected / not on Mixamo with a reason; CineClips.find returns the library clip, not the procedural
#             one, on both factions (the subject printed: acting / procedural / model)
#   fit       one library fits both skins: on every sampled frame each hand, forearm, head and foot turns away from
#             the skin's TRUE T-pose (the library's tpose_<skin> armature, the skin's own Mixamo download) by the same
#             rotation as in the download away from its rest, within FIT_BAR_DEG (merge_clips.py's retarget rule). A
#             skin with no reference FAILS: the shortest arc from its A-pose misses the roll and bends the smuggler's
#             neck 17.9 deg and feet 14.5 deg (tools/cinema/acting_probe.gd)
#   feet      a standing clip's planted foot (at most PLANT_H_M over its rest height, check_short.py's rule) slides
#             at most SLIDE_BAR_M from where it was planted, and the lower foot stays within FOOT_TOL_M of the floor;
#             a locomotion clip reports a natural speed on each skin and, driven at it, its planted foot slides at
#             most SLIDE_BAR_M in the world. The reference is the procedural gestures the clips replace (this suite
#             measures them, METRIC procedural_*): 0.00 cm standing and driven (legs on IK, both skins). A bar of 0
#             cannot hold for capture data, so SLIDE_BAR_M is 2 cm: under half the short checker's 5 cm per plant
#             (check_short.py SLIDE_TOL), small next to a 25 cm foot. (Outside the set: procedural walk_relaxed driven
#             at its natural speed slides 5.9 / 6.0 cm, marine / smuggler)
#   hands     no elbow, forearm, wrist or fingertip more than ARM_TOL_M inside the torso capsule or the head
#             (CineActor.clearance_of, check_short.py's 3 cm; the procedural worst is 2.4 cm, cheer_fist), and the two
#             hands (wrist to index tip, HAND_R_M = half a palm's thickness) never more than HAND_TOL_M inside each
#             other: the procedural worst is 3.3 cm (haul, both hands on one rope), so 3.5 cm
#   fit bar   FIT_BAR_DEG = 5 deg: under the smallest roll error the reference removes (hands 5.4 deg, smuggler)
#   frame     a library clip faces where the procedural gesture it replaces faces (circular mean hips yaw within
#             FRAME_YAW_DEG) and carries the hips at its height (mean rise within FRAME_RISE_M): the story's blocking
#             was set for the procedural staging. Keepers measured 2026-11-24: worst yaw 15.9 deg (flinch's recoil),
#             worst rise 10.7 cm (surprised's crouch); the downloaded climb faces away (177 deg) 62-65 cm up, the
#             downloaded sneak walks turned 50 deg (tools/cinema/acting_facing.gd). So 30 deg and 15 cm
#   seam      a loop's seam, the end-minus-start error build_acting.py eases in over the last third (its record
#             <library>.build.json; the GLB no longer shows it), at most SEAM_BAR_DEG = FIT_BAR_DEG on any bone: a
#             correction that small stays within the fit tolerance of the download. The record must describe this
#             GLB (each clip's seconds within a frame of the library clip's length)
#   fallback  a gesture with no library clip still plays the procedural one; the game's character GLBs carry
#             no acting clip; the library stays out of the web export and no Mixamo file lies loose under assets/

const MANIFEST := "res://data/cinema/acting.json"
const FPS: float = 30.0
const PLANT_H_M: float = 0.03
const FOOT_TOL_M: float = 0.05
const ARM_TOL_M: float = 0.03
const HAND_R_M: float = 0.02
const HAND_TOL_M: float = 0.035
const SLIDE_BAR_M: float = 0.02
const FIT_BAR_DEG: float = 5.0
const FRAME_YAW_DEG: float = 30.0
const FRAME_RISE_M: float = 0.15
const SEAM_BAR_DEG: float = FIT_BAR_DEG

var rigs: Dictionary = {} # faction -> CineClips.Rig
var models: Dictionary = {} # faction -> model path

func run() -> void:
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	for faction: String in CineActor.SKINS:
		var skin := load(CineActor.SKINS[faction]) as CharacterSkin
		var model := (load(skin.model_path) as PackedScene).instantiate()
		rigs[faction] = CineClips.Rig.of(model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D, model)
		models[faction] = skin.model_path
		model.free()
	var procedural := _procedural_numbers(manifest["wanted"])
	_library(manifest)
	var installed := _installed(manifest)
	for faction: String in rigs:
		for clip_name: StringName in installed:
			var clip := CineClips.find(clip_name, models[faction], rigs[faction])
			if clip == null or clip.source != &"acting":
				continue
			_fit(clip, faction)
			_frame(clip, faction)
			if float(CineGestures.GESTURES[clip_name][2]) > 0.0:
				_locomotion(clip, faction)
			else:
				_standing(clip, faction)
			_hands(clip, faction)
	_seams(installed)
	_fallback(installed, procedural)

# ---- spec 1: the library -----------------------------------------------------------------------------------------

func _installed(manifest: Dictionary) -> Array[StringName]:
	var out: Array[StringName] = []
	for n: String in manifest["wanted"]:
		if not (manifest["rejected"] as Dictionary).has(n) and not (manifest["not_on_mixamo"] as Dictionary).has(n):
			out.append(StringName(n))
	return out

func _library(manifest: Dictionary) -> void:
	var names := PackedStringArray()
	for path in CineClips.ACTING_PATHS:
		for n: StringName in CineClips.load_source(path):
			names.append(String(n))
	check("the acting library loads with clips", not names.is_empty(), "%s: %s" % [", ".join(CineClips.ACTING_PATHS), ", ".join(names) if names else "missing"])
	var not_gestures := Array(names).filter(func(n: String) -> bool: return not CineGestures.GESTURES.has(StringName(n)))
	check("every library clip has the exact name of the CineGestures gesture it replaces", not names.is_empty() and not_gestures.is_empty(), "not a gesture name: %s" % [not_gestures])
	var unaccounted: Array = []
	for n: String in manifest["wanted"]:
		var why := String((manifest["rejected"] as Dictionary).get(n, (manifest["not_on_mixamo"] as Dictionary).get(n, "")))
		if not names.has(n) and why == "":
			unaccounted.append(n)
	check("every wanted gesture is in the library, or rejected / not on Mixamo with a reason", unaccounted.is_empty(), "%d of %d unaccounted: %s" % [unaccounted.size(), (manifest["wanted"] as Array).size(), unaccounted])
	for faction: String in rigs:
		var bad: Array = []
		var ok := 0
		for clip_name in _installed(manifest):
			var clip := CineClips.find(clip_name, models[faction], rigs[faction])
			if clip != null and clip.source == &"acting":
				ok += 1
			else:
				bad.append("%s=%s" % [clip_name, clip.source if clip else &"none"])
		check("%s: CineClips.find returns the Mixamo clip for every installed gesture" % faction, bad.is_empty() and ok > 0, "%d acting; %s" % [ok, bad])

# ---- sampling -----------------------------------------------------------------------------------------------------

## The frames a clip is checked on: one-shots whole, loops twice round (the seam included)
func _times(clip: CineClips.Clip) -> Array[float]:
	var out: Array[float] = []
	var span := clip.length * (2.0 if clip.loops else 1.0)
	for f in int(round(span * FPS)) + 1:
		out.append(f / FPS)
	return out

func _bones(clip: CineClips.Clip, rig: CineClips.Rig, t: float, in_place: bool) -> Array[Transform3D]:
	return CineClips.model_bones(rig, CineClips.pose(clip, CineClips.local_time(clip, t, clip.loops), rig, in_place))

func _b(rig: CineClips.Rig, short: String) -> int:
	return int(rig.index.get(CineClips.PREFIX + short, -1))

# ---- spec 1: fit -------------------------------------------------------------------------------------------------

## The bones whose turn is compared (the ends a viewer reads: hands, forearms, the head, the feet)
const FIT_BONES := ["LeftHand", "RightHand", "LeftForeArm", "RightForeArm", "Head", "LeftFoot", "RightFoot"]

## Worst angle, over the sampled frames and FIT_BONES, between the turn a bone makes on this rig away from the rig's
## TRUE T-pose (the library's tpose_<skin> reference, CineClips.reference_for) and the turn the same bone makes in the
## download away from its rest (also a T-pose). Equal turns from equal T-poses draw the download's pose on this skin:
## the clips lanes' rule (merge_clips.py retarget). {deg, where, ref (shared bones; 0 = no reference)}
func fit_error(clip: CineClips.Clip, rig: CineClips.Rig) -> Dictionary:
	var src := clip.rig
	var ref := CineClips.reference_for(rig)
	var worst := {"deg": 0.0, "where": "", "ref": 0}
	if ref == null:
		worst["deg"] = 180.0
		worst["where"] = "no tpose_ reference for this skin in the library"
		return worst
	for n in rig.names:
		if ref.index.has(n):
			worst["ref"] = int(worst["ref"]) + 1
	for t in _times(clip):
		var gs := _bones(clip, src, t, clip.loops)
		var gt := _bones(clip, rig, t, clip.loops)
		for short: String in FIT_BONES:
			var i := _b(rig, short)
			var s := _b(src, short)
			var r := int(ref.index.get(CineClips.PREFIX + short, -1))
			if i < 0 or s < 0 or r < 0:
				continue
			var turn_t := gt[i].basis.get_rotation_quaternion() * ref.rest_global[r].inverse()
			var turn_s := gs[s].basis.get_rotation_quaternion() * src.rest_global[s].inverse()
			var deg := rad_to_deg((turn_t * turn_s.inverse()).normalized().get_angle())
			deg = minf(deg, 360.0 - deg)
			if deg > float(worst["deg"]):
				worst["deg"] = deg
				worst["where"] = "%s at %.2f s" % [short, t]
	return worst

func _fit(clip: CineClips.Clip, faction: String) -> void:
	var w := fit_error(clip, rigs[faction])
	metric("fit_deg_%s_%s" % [faction, clip.name], float(w["deg"]))
	check("%s %s: each hand, forearm, head and foot turns as in the download, from the skin's true T-pose, within %.0f deg" % [faction, clip.name, FIT_BAR_DEG],
		float(w["deg"]) <= FIT_BAR_DEG,
		"acting clip; reference shares %d bones; worst %.2f deg (%s)" % [int(w["ref"]), float(w["deg"]), w["where"]])

## Where a clip faces and how high it carries the hips, over the sampled frames played in place: {yaw (circular
## mean of the hips' yaw from the rest, deg; the hips' facing is the line between the thighs), rise (mean, m)}
func frame_of(clip: CineClips.Clip, rig: CineClips.Rig) -> Dictionary:
	var lu := _b(rig, "LeftUpLeg")
	var ru := _b(rig, "RightUpLeg")
	var rest := (rig.rest_head[lu] - rig.rest_head[ru]).cross(Vector3.UP)
	var s := 0.0
	var c := 0.0
	var rise := 0.0
	var times := _times(clip)
	for t in times:
		var g := _bones(clip, rig, t, true)
		var fwd := (g[lu].origin - g[ru].origin).cross(Vector3.UP)
		var yaw := atan2(fwd.x, fwd.z) - atan2(rest.x, rest.z)
		s += sin(yaw)
		c += cos(yaw)
		rise += g[rig.hips].origin.y - rig.rest_head[rig.hips].y
	return {"yaw": rad_to_deg(atan2(s, c)), "rise": rise / maxf(times.size(), 1)}

func _frame(clip: CineClips.Clip, faction: String) -> void:
	var a := frame_of(clip, rigs[faction])
	var p := frame_of(CineGestures.clip(clip.name, rigs[faction]), rigs[faction])
	var yaw := absf(wrapf(float(a["yaw"]) - float(p["yaw"]), -180.0, 180.0))
	var rise := absf(float(a["rise"]) - float(p["rise"]))
	metric("frame_yaw_%s_%s" % [faction, clip.name], yaw)
	metric("frame_rise_%s_%s" % [faction, clip.name], rise)
	check("%s %s: faces where its procedural gesture faces (within %.0f deg) and carries the hips at its height (within %.0f cm)" % [faction, clip.name, FRAME_YAW_DEG, FRAME_RISE_M * 100.0],
		yaw <= FRAME_YAW_DEG and rise <= FRAME_RISE_M,
		"acting clip; mean yaw %.1f deg (procedural %.1f), mean hips rise %.1f cm (procedural %.1f)" % [float(a["yaw"]), float(p["yaw"]), float(a["rise"]) * 100.0, float(p["rise"]) * 100.0])

## Each installed loop's seam from the build's record next to the library
func _seams(installed: Array[StringName]) -> void:
	var faction: String = rigs.keys()[0]
	for clip_name in installed:
		var clip := CineClips.find(clip_name, models[faction], rigs[faction])
		if clip == null or clip.source != &"acting" or not clip.loops:
			continue
		var record_path := ""
		var row: Dictionary = {}
		for path in CineClips.ACTING_PATHS:
			record_path = path.get_basename() + ".build.json"
			if FileAccess.file_exists(record_path):
				var rec: Variant = JSON.parse_string(FileAccess.get_file_as_string(record_path))
				if rec is Dictionary and ((rec as Dictionary).get("clips", {}) as Dictionary).has(String(clip_name)):
					row = (rec as Dictionary)["clips"][String(clip_name)]
					break
		if row.is_empty():
			check("%s: the loop's seam is at most %.0f deg" % [clip_name, SEAM_BAR_DEG], false, "no build record of it (%s missing or without the clip)" % record_path)
			continue
		var same := absf(float(row["seconds"]) - clip.length) <= 1.0 / FPS + 0.001
		metric("seam_deg_%s" % clip_name, float(row["seam_deg"]))
		check("%s: the loop's seam is at most %.0f deg" % [clip_name, SEAM_BAR_DEG], same and float(row["seam_deg"]) <= SEAM_BAR_DEG,
			"%.1f deg eased in (frames %s of the download); record %.2f s, library clip %.2f s%s" % [float(row["seam_deg"]), row["frames"], float(row["seconds"]), clip.length, "" if same else ": the record is of another build"])

# ---- spec 2: feet ------------------------------------------------------------------------------------------------

## Each foot's height over its rest height (the lower of ankle and toe) and its middle (model space): [[h, mid] x2]
func _feet(g: Array[Transform3D], rig: CineClips.Rig) -> Array:
	var out: Array = []
	for side in ["Left", "Right"]:
		var a := _b(rig, side + "Foot")
		var b := _b(rig, side + "ToeBase")
		var h := g[a].origin.y - rig.rest_head[a].y
		var mid := g[a].origin
		if b >= 0:
			h = minf(h, g[b].origin.y - rig.rest_head[b].y)
			mid = (g[a].origin + g[b].origin) * 0.5
		out.append([h, mid])
	return out

## Planted-foot slide and floor gap over a run of foot samples [[h, pos] x2] per frame: {slide, float, sink, where}
static func slide_of(samples: Array, times: Array[float]) -> Dictionary:
	var out := {"slide": 0.0, "float": 0.0, "sink": 0.0, "where": ""}
	var plant: Array = [null, null]
	for i in samples.size():
		var feet: Array = samples[i]
		var low := minf(float(feet[0][0]), float(feet[1][0]))
		out["float"] = maxf(float(out["float"]), low)
		out["sink"] = maxf(float(out["sink"]), -low)
		for side in 2:
			var h := float(feet[side][0])
			var p: Vector3 = feet[side][1]
			if h > PLANT_H_M:
				plant[side] = null
				continue
			if plant[side] == null:
				plant[side] = [p, times[i]]
			var at: Vector3 = plant[side][0]
			var d := Vector2(p.x - at.x, p.z - at.z).length()
			if d > float(out["slide"]):
				out["slide"] = d
				out["where"] = "%s foot %.2f-%.2f s" % ["left" if side == 0 else "right", float(plant[side][1]), times[i]]
	return out

## A standing clip played as CineActor plays it (in place when it loops)
func standing_feet(clip: CineClips.Clip, rig: CineClips.Rig) -> Dictionary:
	var times := _times(clip)
	var samples: Array = []
	for t in times:
		samples.append(_feet(_bones(clip, rig, t, clip.loops), rig))
	return slide_of(samples, times)

## A locomotion clip driven as CineActor drives it ("match": "path"): the body moves at the clip's natural speed for
## this skin, the clip runs by the distance, the feet are measured in the world
func driven_feet(clip: CineClips.Clip, rig: CineClips.Rig) -> Dictionary:
	var speed := CineClips.natural_speed(clip, rig)
	var times := _times(clip)
	var samples: Array = []
	for t in times:
		var body := clip.travel_axis * speed * t
		var feet := _feet(_bones(clip, rig, t, true), rig)
		for f: Array in feet:
			f[1] = (f[1] as Vector3) + body
		samples.append(feet)
	var out := slide_of(samples, times)
	out["speed"] = speed
	return out

func _standing(clip: CineClips.Clip, faction: String) -> void:
	var f := standing_feet(clip, rigs[faction])
	metric("slide_%s_%s" % [faction, clip.name], float(f["slide"]))
	check("%s %s: a planted foot slides at most %.0f cm" % [faction, clip.name, SLIDE_BAR_M * 100.0], float(f["slide"]) <= SLIDE_BAR_M,
		"acting clip; %.1f cm (%s)" % [float(f["slide"]) * 100.0, f["where"]])
	check("%s %s: the lower foot stays within %.0f cm of the floor" % [faction, clip.name, FOOT_TOL_M * 100.0],
		float(f["float"]) <= FOOT_TOL_M and float(f["sink"]) <= FOOT_TOL_M, "acting clip; floats %.1f cm, sinks %.1f cm" % [float(f["float"]) * 100.0, float(f["sink"]) * 100.0])

func _locomotion(clip: CineClips.Clip, faction: String) -> void:
	var f := driven_feet(clip, rigs[faction])
	metric("natural_speed_%s_%s" % [faction, clip.name], float(f["speed"]))
	check("%s %s: reports a natural speed on this skin" % [faction, clip.name], float(f["speed"]) > 0.05 and float(f["speed"]) < 3.0, "acting clip; %.3f m/s" % float(f["speed"]))
	if clip.travel_axis == Vector3.UP:
		skip("%s %s: driven at its natural speed, the feet stay on the rungs" % [faction, clip.name], "a vertical cycle: feet on rungs, not on a floor; judged by the LOOK")
		return
	check("%s %s: driven at its natural speed, a planted foot slides at most %.0f cm" % [faction, clip.name, SLIDE_BAR_M * 100.0], float(f["slide"]) <= SLIDE_BAR_M,
		"acting clip; %.1f cm (%s)" % [float(f["slide"]) * 100.0, f["where"]])

# ---- spec 3: hands -----------------------------------------------------------------------------------------------

## Worst torso/head clearance of the arms and worst hand-in-hand overlap: {clearance, where, hands, hands_at}
func hands_of(clip: CineClips.Clip, rig: CineClips.Rig) -> Dictionary:
	var out := {"clearance": INF, "where": "", "hands": INF, "hands_at": 0.0}
	for t in _times(clip):
		var g := _bones(clip, rig, t, clip.loops)
		var points: Array = []
		var seg: Array = []
		for side in ["Left", "Right"]:
			var elbow := g[_b(rig, side + "ForeArm")].origin
			var wrist := g[_b(rig, side + "Hand")].origin
			var tip := g[_b(rig, side + "HandIndex3")].origin if _b(rig, side + "HandIndex3") >= 0 else wrist
			for p: Vector3 in [elbow, elbow.lerp(wrist, 0.5), wrist, tip]:
				points.append({"name": side, "p": p})
			seg.append([wrist, tip])
		var body := {"hips": g[rig.hips].origin, "chest": g[_b(rig, "Spine2")].origin, "girth": 0.11,
			"head": g[_b(rig, "Head")].origin + Vector3.UP * 0.085, "head_r": 0.075}
		var c := CineActor.clearance_of(points, body)
		if float(c["clearance"]) < float(out["clearance"]):
			out["clearance"] = c["clearance"]
			out["where"] = "%s at %.2f s" % [c["where"], t]
		var pair := Geometry3D.get_closest_points_between_segments(seg[0][0], seg[0][1], seg[1][0], seg[1][1])
		var gap := pair[0].distance_to(pair[1]) - 2.0 * HAND_R_M
		if gap < float(out["hands"]):
			out["hands"] = gap
			out["hands_at"] = t
	return out

func _hands(clip: CineClips.Clip, faction: String) -> void:
	var h := hands_of(clip, rigs[faction])
	metric("arm_clearance_%s_%s" % [faction, clip.name], float(h["clearance"]))
	check("%s %s: no arm point more than %.0f cm inside the torso or the head" % [faction, clip.name, ARM_TOL_M * 100.0], float(h["clearance"]) >= -ARM_TOL_M,
		"acting clip; worst %.1f cm (%s)" % [float(h["clearance"]) * 100.0, h["where"]])
	check("%s %s: the hands never more than %.0f cm inside each other" % [faction, clip.name, HAND_TOL_M * 100.0], float(h["hands"]) >= -HAND_TOL_M,
		"acting clip; worst gap %.1f cm at %.2f s" % [float(h["hands"]) * 100.0, float(h["hands_at"])])

# ---- the procedural gestures: the bars' reference ----------------------------------------------------------------

## The procedural gestures the clips replace (`wanted`): their worst numbers on both skins
func _procedural_numbers(wanted: Array) -> Dictionary:
	var worst := {"slide": 0.0, "driven": 0.0, "clearance": INF, "hands": INF, "where": {}}
	for faction: String in rigs:
		var rig: CineClips.Rig = rigs[faction]
		for clip_name: StringName in CineGestures.names():
			var clip := CineGestures.clip(clip_name, rig)
			if clip_name == &"climb_ladder" or not wanted.has(String(clip_name)):
				continue # a ladder's feet stand on rungs, not on the floor
			if clip.natural_speed > 0.0:
				var d := driven_feet(clip, rig)
				metric("procedural_driven_%s_%s" % [faction, clip_name], float(d["slide"]))
				if float(d["slide"]) > float(worst["driven"]):
					worst["driven"] = d["slide"]
					worst["where"]["driven"] = "%s %s" % [faction, clip_name]
			else:
				var f := standing_feet(clip, rig)
				if float(f["slide"]) > float(worst["slide"]):
					worst["slide"] = f["slide"]
					worst["where"]["slide"] = "%s %s %s" % [faction, clip_name, f["where"]]
			var h := hands_of(clip, rig)
			metric("procedural_hands_%s_%s" % [faction, clip_name], float(h["hands"]))
			if float(h["clearance"]) < float(worst["clearance"]):
				worst["clearance"] = h["clearance"]
				worst["where"]["clearance"] = "%s %s %s" % [faction, clip_name, h["where"]]
			if float(h["hands"]) < float(worst["hands"]):
				worst["hands"] = h["hands"]
				worst["where"]["hands"] = "%s %s at %.2f s" % [faction, clip_name, float(h["hands_at"])]
	for k in ["slide", "driven", "clearance", "hands"]:
		metric("procedural_%s" % k, float(worst[k]))
	print("ACTING procedural worst: slide %.2f cm (%s), driven %.2f cm (%s), clearance %.2f cm (%s), hands %.2f cm (%s)" % [
		float(worst["slide"]) * 100.0, worst["where"].get("slide", ""), float(worst["driven"]) * 100.0, worst["where"].get("driven", ""),
		float(worst["clearance"]) * 100.0, worst["where"].get("clearance", ""), float(worst["hands"]) * 100.0, worst["where"].get("hands", "")])
	check("the procedural gestures the clips replace hold every bar (the bars' reference)", float(worst["slide"]) <= SLIDE_BAR_M and float(worst["driven"]) <= SLIDE_BAR_M
		and float(worst["clearance"]) >= -ARM_TOL_M and float(worst["hands"]) >= -HAND_TOL_M,
		"slide %.2f / driven %.2f cm (bar %.0f), arms %.2f cm (bar %.0f), hands %.2f cm (bar %.1f)" % [float(worst["slide"]) * 100.0, float(worst["driven"]) * 100.0,
		SLIDE_BAR_M * 100.0, float(worst["clearance"]) * 100.0, ARM_TOL_M * 100.0, float(worst["hands"]) * 100.0, HAND_TOL_M * 100.0])
	return worst

# ---- spec 5: the fallback stays ----------------------------------------------------------------------------------

func _fallback(installed: Array[StringName], _procedural: Dictionary) -> void:
	for faction: String in rigs:
		var bad: Array = []
		var n := 0
		for clip_name: StringName in CineGestures.names():
			if clip_name in installed:
				continue
			var clip := CineClips.find(clip_name, models[faction], rigs[faction])
			n += 1
			if clip == null or clip.source == &"acting":
				bad.append(clip_name)
		check("%s: every gesture without a library clip plays the procedural one" % faction, bad.is_empty() and n > 0, "%d procedural; %s" % [n, bad])
	# The library never enters the game's GLBs. Other lanes change those GLBs on purpose (clips2, deaths, install),
	# so the check looks for the acting clips in them instead of pinning their bytes; `seen` is the control that the
	# probe finds a library clip where one is.
	var leaked: Array = []
	for faction: String in models:
		for clip_name: StringName in installed:
			if CineClips.load_source(models[faction]).has(clip_name):
				leaked.append("%s:%s" % [faction, clip_name])
	var seen := 0
	for path in CineClips.ACTING_PATHS:
		for clip_name: StringName in installed:
			if CineClips.load_source(path).has(clip_name):
				seen += 1
	check("the game's character GLBs carry no acting clip (the library ships apart)", leaked.is_empty() and seen > 0,
		"leaked %s; library clips seen %d" % [leaked, seen])
	# the source tree: run_all's scratch copy carries no export_presets.cfg (install.gd reads it the same way)
	var root := OS.get_environment("TOON_FRONT_ROOT")
	root = root if root != "" else ProjectSettings.globalize_path("res://")
	var preset_path := root.path_join("export_presets.cfg")
	if not FileAccess.file_exists(preset_path):
		skip("the acting library stays out of the web export", "no export_presets.cfg at %s; run with provenance or names in --only, which make run_all export TOON_FRONT_ROOT" % preset_path)
	else:
		var presets := FileAccess.get_file_as_string(preset_path)
		check("the acting library stays out of the web export", presets.contains("assets/cinema/*"), "exclude_filter of %s" % preset_path)
	var loose: Array = []
	_find_fbx("res://assets", loose)
	check("no Mixamo file lies loose under assets/ (clips ship inside the merged GLBs)", loose.is_empty(), "%s" % [loose])

func _find_fbx(dir: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.get_extension().to_lower() == "fbx":
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_find_fbx(dir.path_join(d), out)
