class_name CineClips
extends RefCounted
# Animation clips for the story shorts, sampled as a pure function of time and retargeted onto any Mixamo skin.
#
# A clip lives in some GLB (a skin's own model for idle/walk/..., the acting library for talking/pointing/...).
# Its rotations are only valid on the skeleton it was made for: the marine and the smuggler were rigged apart and
# their bone rests differ (the left hand's local rest differs by about 34 degrees). So a clip is played by
# world-space delta: every bone turns away from ITS OWN rest by the same rotation, in model space, as the source
# bone turned away from the source rest. Bones that point the same way in the T-pose rest point the same way in
# the pose, whatever their roll. The hips move by the source offset scaled by the ratio of the hips heights.
#
# Nothing here keeps state between calls except caches: pose_at(clip, t) is the same for the same arguments,
# so a still at any time of the short equals that frame of the movie.

const PREFIX := "mixamorig_"
## Where the acting clips live (one library both skins play; never in the web export, never in the game GLBs)
const ACTING_PATHS: Array[String] = ["res://assets/cinema/acting/acting.glb"]

## One skeleton's rest, in model space (the GLB root's space, metres)
class Rig:
	var names: PackedStringArray = []
	var index: Dictionary = {} # bone name -> index
	var parent: PackedInt32Array = []
	var rest_local: Array[Quaternion] = []
	var rest_global: Array[Quaternion] = [] # model space
	var rest_pos: Array[Vector3] = [] # local rest positions
	var to_model: Transform3D = Transform3D.IDENTITY # skeleton space -> model space
	## Each bone's rest direction in model space: towards its main child (zero for a bone with no child)
	var rest_dir: Array[Vector3] = []
	## Each bone's rest head (joint) position in model space
	var rest_head: Array[Vector3] = []
	var hips: int = -1
	var hips_height: float = 1.0 # model space, metres

	## A bone's name without the "_2" a glTF importer appends when two rigs in one file share bone names
	static func plain(bone_name: String) -> String:
		var cut := bone_name.rfind("_")
		return bone_name.substr(0, cut) if cut > 0 and bone_name.substr(cut + 1).is_valid_int() else bone_name

	static func of(skeleton: Skeleton3D, model_root: Node) -> Rig:
		var rig := Rig.new()
		var xf := Transform3D.IDENTITY
		var node: Node = skeleton
		while node and node != model_root:
			if node is Node3D:
				xf = (node as Node3D).transform * xf
			node = node.get_parent()
		rig.to_model = xf
		var model_rot := xf.basis.get_rotation_quaternion()
		for i in skeleton.get_bone_count():
			rig.names.append(plain(skeleton.get_bone_name(i)))
			rig.index[plain(skeleton.get_bone_name(i))] = i
			rig.parent.append(skeleton.get_bone_parent(i))
			var rest := skeleton.get_bone_rest(i)
			rig.rest_local.append(rest.basis.get_rotation_quaternion())
			rig.rest_pos.append(rest.origin)
		for i in skeleton.get_bone_count(): # parents come before children in a glTF skeleton
			var p := rig.parent[i]
			rig.rest_global.append((rig.rest_global[p] if p >= 0 else model_rot) * rig.rest_local[i])
		var heads: Array[Vector3] = []
		for i in skeleton.get_bone_count():
			heads.append(xf * skeleton.get_bone_global_rest(i).origin)
		rig.rest_head = heads
		for i in skeleton.get_bone_count():
			var child := -1
			for c in skeleton.get_bone_children(i): # the chain goes on through the spine, the neck, the index finger
				var n := rig.names[c]
				if child < 0 or n.contains("Spine") or n.contains("Neck") or n.contains("Head") or n.contains("Index"):
					if child < 0 or not (rig.names[child].contains("Spine") or rig.names[child].contains("Neck")):
						child = c
			var d := heads[child] - heads[i] if child >= 0 else Vector3.ZERO
			rig.rest_dir.append(d.normalized() if d.length() > 0.001 else Vector3.ZERO)
		rig.hips = int(rig.index.get(PREFIX + "Hips", -1))
		if rig.hips >= 0:
			rig.hips_height = maxf(0.1, (xf * skeleton.get_bone_global_rest(rig.hips).origin).y)
		return rig

## One clip: where its keys are, and which source rig they belong to
class Clip:
	var name: StringName
	var anim: Animation
	var rig: Rig
	var rot_track: Dictionary = {} # source bone index -> track
	var hips_track: int = -1
	var length: float = 0.0
	var loops: bool = false
	## Hips travel over the whole clip (model space): a looping clip played in place has it removed
	var travel: Vector3 = Vector3.ZERO
	## A locomotion cycle: how far it carries the body per second along travel_axis (model space; 0 = none)
	var natural_speed: float = 0.0
	var travel_axis: Vector3 = Vector3.BACK
	## Where it came from: &"model" (a skin's own GLB), &"acting" (the Mixamo acting library), &"procedural"
	var source: StringName = &"model"

static var _sources: Dictionary = {} # path -> {clips: {name: Clip}}
## The T-pose references a library carries: path -> Array of Rig (armatures named "tpose_<skin>", no clips)
static var _references: Dictionary = {}
static var _bind_cache: Dictionary = {} # "source rig id|target rig id" -> {map, align}

## Every clip a GLB scene carries (cached). `loop_names` lists the clips that loop (the rest hold their last frame).
static func load_source(path: String) -> Dictionary:
	if _sources.has(path):
		return _sources[path]
	var out := {}
	if not ResourceLoader.exists(path):
		_sources[path] = out
		_references[path] = []
		return out
	var scene := (load(path) as PackedScene).instantiate()
	var player := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var rigs := {} # skeleton node path -> Rig
	var refs: Array = []
	for node in scene.find_children("*", "Skeleton3D", true, false):
		var rig := Rig.of(node as Skeleton3D, scene)
		if String(node.get_parent().name).begins_with("tpose_"):
			refs.append(rig)
		else:
			rigs[String(scene.get_path_to(node))] = rig
	_references[path] = refs
	if player:
		var base := player.get_node(player.root_node) if player.has_node(player.root_node) else scene
		for anim_name in player.get_animation_list():
			var anim := player.get_animation(anim_name)
			var clip := Clip.new()
			clip.name = anim_name
			clip.anim = anim
			clip.length = anim.length
			# a library with two rigs exports every clip with channels on both; the clip belongs to the rig most of
			# its rotation keys move, and only that rig's tracks are read
			var per_rig := {}
			for t in anim.get_track_count():
				var tp := anim.track_get_path(t)
				var names := NodePath(tp.get_concatenated_names())
				if not base.has_node(names):
					continue
				var skel_path := String(scene.get_path_to(base.get_node(names)))
				if not rigs.has(skel_path):
					continue
				var rig: Rig = rigs[skel_path]
				var bone := int(rig.index.get(Rig.plain(String(tp.get_concatenated_subnames())), -1))
				if bone < 0:
					continue
				var entry: Dictionary = per_rig.get(skel_path, {"rot": {}, "hips": -1, "moving": 0})
				if anim.track_get_type(t) == Animation.TYPE_ROTATION_3D:
					entry["rot"][bone] = t
					if anim.track_get_key_count(t) > 1 and not anim.rotation_track_interpolate(t, 0.0).is_equal_approx(anim.rotation_track_interpolate(t, anim.length * 0.5)):
						entry["moving"] += 1
				elif anim.track_get_type(t) == Animation.TYPE_POSITION_3D and bone == rig.hips:
					entry["hips"] = t
				per_rig[skel_path] = entry
			var best := ""
			for k: String in per_rig:
				if best == "" or int(per_rig[k]["moving"]) > int(per_rig[best]["moving"]):
					best = k
			if best != "":
				clip.rig = rigs[best]
				clip.rot_track = per_rig[best]["rot"]
				clip.hips_track = per_rig[best]["hips"]
			if clip.rig == null:
				continue
			if clip.hips_track >= 0:
				var a := clip.rig.to_model.basis * anim.position_track_interpolate(clip.hips_track, 0.0)
				var b := clip.rig.to_model.basis * anim.position_track_interpolate(clip.hips_track, clip.length)
				clip.travel = b - a
			if path in ACTING_PATHS:
				_as_acting(clip)
			out[anim_name] = clip
	scene.free()
	_sources[path] = out
	return out

## A library clip stands in for the procedural gesture of its name: it loops when that gesture loops and travels
## along the same axis. Its natural speed depends on the skin that plays it (natural_speed()).
static func _as_acting(clip: Clip) -> void:
	clip.source = &"acting"
	if CineGestures.GESTURES.has(clip.name):
		clip.loops = bool(CineGestures.GESTURES[clip.name][1])
	clip.travel_axis = Vector3.UP if clip.name == &"climb_ladder" else Vector3.BACK

## Each bone's transform in model space for a pose from pose() on `target` (rotations and the hips; every other bone
## keeps its rest offset, as CineActor draws it)
static func model_bones(target: Rig, posed: Dictionary) -> Array[Transform3D]:
	var rots: Array = posed["rot"]
	var g: Array[Transform3D] = []
	g.resize(target.names.size())
	for i in target.names.size():
		var p := target.parent[i]
		var local := Transform3D(Basis(rots[i] as Quaternion), posed["hips"] if i == target.hips else target.rest_pos[i])
		g[i] = g[p] * local if p >= 0 else local
	for i in g.size():
		g[i] = target.to_model * g[i]
	return g

static var _speed_cache: Dictionary = {} # "clip id|rig id" -> m/s

## How far a locomotion clip carries the body per second on `target` (model metres along travel_axis; 0 = not a
## locomotion clip). A procedural cycle is built for its rig and knows it; a library cycle played in place is
## measured on the skin: the foot that moves backwards fastest is the one on the ground, and the median of that speed
## over the cycle is the speed the body must move for it to stand still.
static func natural_speed(clip: Clip, target: Rig) -> float:
	if clip.source != &"acting":
		return clip.natural_speed
	if not CineGestures.GESTURES.has(clip.name) or float(CineGestures.GESTURES[clip.name][2]) <= 0.0:
		return 0.0
	var key := "%d|%d" % [clip.get_instance_id(), target.get_instance_id()]
	if _speed_cache.has(key):
		return _speed_cache[key]
	var feet: Array[int] = []
	for side in ["Left", "Right"]:
		feet.append(int(target.index.get(PREFIX + side + "Foot", -1)))
		feet.append(int(target.index.get(PREFIX + side + "ToeBase", -1)))
	var frames := maxi(2, int(round(clip.length * 30.0)))
	var prev: Array = []
	var speeds: Array[float] = []
	for f in frames + 1:
		var g := model_bones(target, pose(clip, clip.length * f / frames, target, true))
		var now: Array = []
		for side in 2:
			now.append((g[feet[side * 2]].origin + g[feet[side * 2 + 1]].origin) * 0.5 if feet[side * 2 + 1] >= 0 else g[feet[side * 2]].origin)
		if not prev.is_empty():
			var dt := clip.length / frames
			speeds.append(maxf(-((now[0] - prev[0]) as Vector3).dot(clip.travel_axis), -((now[1] - prev[1]) as Vector3).dot(clip.travel_axis)) / dt)
		prev = now
	speeds.sort()
	var out := maxf(0.0, speeds[speeds.size() / 2])
	_speed_cache[key] = out
	return out

## The clip called `clip_name` for a model at `model_path`: the model's own clips first, then the acting library
static func find(clip_name: StringName, model_path: String, rig: Rig = null) -> Clip:
	var own := load_source(model_path)
	if own.has(clip_name):
		return own[clip_name]
	for path in ACTING_PATHS: # a Mixamo clip of the same name replaces a procedural gesture
		var lib := load_source(path)
		if lib.has(clip_name):
			return lib[clip_name]
	if rig and CineGestures.has(clip_name):
		return CineGestures.clip(clip_name, rig)
	return null


## Every clip name a model can play (its own and the acting library's)
static func names_for(model_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	for path in [model_path] + Array(ACTING_PATHS):
		for n in load_source(path).keys():
			if not out.has(String(n)):
				out.append(String(n))
	return out

## The T-pose reference of `target` in the acting library: the rig of the same Mixamo character (every shared bone's
## rest offset within 2 mm), or null
static func reference_for(target: Rig) -> Rig:
	for path in ACTING_PATHS:
		load_source(path)
		for ref: Rig in _references.get(path, []):
			var shared := 0
			var same := true
			for i in target.names.size():
				var r := int(ref.index.get(target.names[i], -1))
				if r < 0:
					continue
				shared += 1
				if absf(ref.rest_pos[r].length() - target.rest_pos[i].length()) > 0.002:
					same = false
					break
			if same and shared > 20:
				return ref
	return null

## For each target bone: the source bone with the same name (-1 when the source has none), and the rotation that
## turns the target bone's rest direction onto the source bone's. Two rigs need not share a rest pose (the acting
## library's rest is a T-pose, the skins' an A-pose): the source's turn away from ITS rest is applied to the target
## bone after it has been aligned to that rest, so every bone ends up pointing where the source bone points.
##
## A library clip on a skin whose own T-pose the library carries (reference_for) is laid onto that T-pose instead, as
## merge_clips.py lays the game's newer clips: the shortest arc fixes a bone's direction but not its roll, and it bends
## a skin's own posture onto the download's (measured on the smuggler: neck and head 17.9 deg, feet 14.5 deg, hands
## 5-8 deg of roll; tools/cinema/acting_probe.gd).
static func _binding(clip: Clip, target: Rig) -> Dictionary:
	var key := "%d|%d" % [clip.rig.get_instance_id(), target.get_instance_id()]
	if _bind_cache.has(key):
		return _bind_cache[key]
	var map := PackedInt32Array()
	var align: Array[Quaternion] = []
	var ref: Rig = reference_for(target) if clip.source == &"acting" else null
	for i in target.names.size():
		var s := int(clip.rig.index.get(target.names[i], -1))
		map.append(s)
		var q := Quaternion.IDENTITY
		var r := int(ref.index.get(target.names[i], -1)) if ref else -1
		if s >= 0 and r >= 0:
			q = (ref.rest_global[r] * target.rest_global[i].inverse()).normalized()
		elif s >= 0 and clip.rig != target and target.rest_dir[i] != Vector3.ZERO and clip.rig.rest_dir[s] != Vector3.ZERO:
			var from := target.rest_dir[i]
			var to := clip.rig.rest_dir[s]
			if from.dot(to) < 0.9999:
				q = Quaternion(from, to) if from.dot(to) > -0.999 else Quaternion(from.cross(Vector3.UP).normalized(), PI)
		align.append(q)
	var out := {"map": map, "align": align}
	_bind_cache[key] = out
	return out

## The clip's local time for `t` seconds since it started: looping clips wrap, the others hold the last frame
static func local_time(clip: Clip, t: float, loops: bool) -> float:
	if clip.length <= 0.0:
		return 0.0
	if loops:
		return fposmod(t, clip.length)
	return clampf(t, 0.0, clip.length)

## The pose of `clip` at its local time `lt`, on `target`: local bone rotations (one per target bone) and the hips
## position in the target skeleton's space. `in_place` removes the clip's linear hips travel (looping locomotion:
## the blocking moves the body, not the clip).
static func pose(clip: Clip, lt: float, target: Rig, in_place: bool) -> Dictionary:
	var src := clip.rig
	var n_src := src.names.size()
	var g_src: Array[Quaternion] = []
	g_src.resize(n_src)
	var src_model_rot := src.to_model.basis.get_rotation_quaternion()
	for i in n_src:
		var local: Quaternion = clip.anim.rotation_track_interpolate(clip.rot_track[i], lt) if clip.rot_track.has(i) else src.rest_local[i]
		var p := src.parent[i]
		g_src[i] = (g_src[p] if p >= 0 else src_model_rot) * local
	var binding := _binding(clip, target)
	var bind: PackedInt32Array = binding["map"]
	var align: Array = binding["align"]
	var n_tgt := target.names.size()
	var g_tgt: Array[Quaternion] = []
	g_tgt.resize(n_tgt)
	var rots: Array[Quaternion] = []
	rots.resize(n_tgt)
	var tgt_model_rot := target.to_model.basis.get_rotation_quaternion()
	for i in n_tgt:
		var p := target.parent[i]
		var parent_g: Quaternion = g_tgt[p] if p >= 0 else tgt_model_rot
		var s := bind[i]
		if s >= 0:
			var delta := g_src[s] * src.rest_global[s].inverse()
			g_tgt[i] = (delta * (align[i] as Quaternion) * target.rest_global[i]).normalized()
		else:
			g_tgt[i] = parent_g * target.rest_local[i]
		rots[i] = (parent_g.inverse() * g_tgt[i]).normalized()
	var hips := Vector3.ZERO
	if target.hips >= 0:
		hips = target.rest_pos[target.hips]
		if clip.hips_track >= 0 and src.hips >= 0:
			var src_rest_model := src.to_model * src.rest_pos[src.hips]
			var now_model := src.to_model * clip.anim.position_track_interpolate(clip.hips_track, lt)
			var offset := now_model - src_rest_model
			if in_place and clip.length > 0.0:
				offset -= Vector3(clip.travel.x, 0.0, clip.travel.z) * (lt / clip.length)
			var ratio := target.hips_height / src.hips_height
			var tgt_rest_model := target.to_model * target.rest_pos[target.hips]
			hips = target.to_model.affine_inverse() * (tgt_rest_model + offset * ratio)
	return {"rot": rots, "hips": hips}

## Two poses mixed: w = 0 is a, 1 is b
static func mix(a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	if w <= 0.0:
		return a
	if w >= 1.0:
		return b
	var rots: Array[Quaternion] = []
	var ra: Array = a["rot"]
	var rb: Array = b["rot"]
	rots.resize(ra.size())
	for i in ra.size():
		rots[i] = (ra[i] as Quaternion).slerp(rb[i], w)
	return {"rot": rots, "hips": (a["hips"] as Vector3).lerp(b["hips"], w)}
