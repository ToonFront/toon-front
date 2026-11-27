class_name CineActor
extends Node3D
# One character in a story short: a game skin in the game's toon look and team outline, with no gun, no physics,
# no hit boxes and no IK (nothing for Godot 4.3 to restore after a modifier). Where it stands, which way it faces
# and how its bones are posed are pure functions of scene time, read from the shot list:
#
#   {"id": "kane", "character": "kane", "at": [x, z], "face": <target>, "y": <optional absolute floor>,
#    "blocking": [{"t": 0, "at": [x, z]}, {"t": 2, "at": [x, z], "ease": "linear|inout|in|out", "y": 18.1}],
#    "facing":   [{"t": 1.2, "face": <target>, "turn": 0.4}],          target: degrees, [x, z], an actor id, "path"
#    "clips":    [{"t": 0, "clip": "idle", "speed": 1, "loop": true, "blend": 0.25, "from": 0, "in_place": true,
#                  "feet": "free", "layer": "upper|head", "until": 3.0, "blend_out": 0.3}]}
#                                    feet "free": the floor check skips it; layer: over the clip under it
#
# Positions are scene-local (metres east and south of the scene's origin); the floor is the terrain's height there
# unless a key gives "y" (world metres: a lighthouse gallery, a ladder).

const SKINS := {"smuggler": "res://data/skins/red.tres", "marine": "res://data/skins/blue.tres"}
const TEAM_COLORS := {"smuggler": Color(0.92, 0.2, 0.16), "marine": Color(0.16, 0.42, 0.95)}
const DEFAULT_BLEND: float = 0.25

var id: String = ""
var spec: Dictionary = {}
var character: Dictionary = {}
var origin: Vector3 = Vector3.ZERO # the scene's origin (world; y = 0)
var skin: CharacterSkin = null
var model: Node3D = null
var skeleton: Skeleton3D = null
var rig: CineClips.Rig = null
var height_scale: float = 1.0 # how much taller than the skin's 1.8 m this actor stands
## Height of the sole above the foot and toe bones in the rest pose (model space, metres): the floor check
var sole_rest := {}
## The director answers where another actor stands at a scene time: Callable(id, t) -> Vector3 (world)
var where_is: Callable

var _visual: Node3D = null
var _blob: MeshInstance3D = null
var _clips: Array = []
var _keys: Array = []
var _facing: Array = []
var _attachments: Array = [] # [{node: Node3D, bone: int, offset: Transform3D}]
var _feet: Array[int] = []

func setup(actor_spec: Dictionary, char_sheet: Dictionary, scene_origin: Vector3) -> void:
	spec = actor_spec
	id = String(spec["id"])
	name = "Actor_" + id
	character = char_sheet
	origin = scene_origin
	var skin_name := String(character.get("skin", "smuggler"))
	skin = load(SKINS[skin_name]) as CharacterSkin
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	model = (load(skin.model_path) as PackedScene).instantiate() as Node3D
	_visual.add_child(model)
	skeleton = model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var player := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if player:
		player.stop()
		player.process_mode = Node.PROCESS_MODE_DISABLED # this script poses the bones itself
	rig = CineClips.Rig.of(skeleton, model)
	# the skin stands 1.80 m; a character may be built bigger or smaller, and wider (a silhouette tells them apart)
	var build: Array = character.get("build", [1.0, 1.0, 1.0])
	height_scale = float(build[1])
	var fit := skin.fit_height_m / _rest_height()
	_visual.basis = Basis(Vector3.UP, PI).scaled(Vector3(float(build[0]), float(build[1]), float(build[2])) * fit)
	var look := {"rim": 0.6, "boost": skin.albedo_boost, "gamma": skin.albedo_gamma, "fill": skin.shade_fill}
	if character.has("tint"):
		look["tint"] = Color(character["tint"])
	ToonKit.restyle(model, look)
	var outline := ToonKit.outline(TEAM_COLORS[skin_name], skin.outline_width_px)
	for node in model.find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).material_overlay = outline
	_blob = MeshInstance3D.new()
	var blob := PlaneMesh.new()
	blob.size = Vector2(1.4, 1.4)
	blob.material = ContactBlobs.material()
	_blob.mesh = blob
	_blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_blob.position.y = ContactBlobs.LIFT
	add_child(_blob)
	_clips = spec.get("clips", [{"t": 0.0, "clip": "idle"}])
	_keys = spec.get("blocking", [])
	if _keys.is_empty():
		_keys = [{"t": 0.0, "at": spec.get("at", [0.0, 0.0])}]
	if spec.has("y"):
		_keys[0]["y"] = spec["y"]
	_facing = spec.get("facing", [])
	if spec.has("face"):
		_facing = [{"t": -1000.0, "face": spec["face"], "turn": 0.0}] + _facing
	for side in ["Left", "Right"]:
		for part in ["Foot", "ToeBase"]:
			var b := int(rig.index.get(CineClips.PREFIX + side + part, -1))
			_feet.append(b)
			if b >= 0:
				sole_rest[b] = (rig.to_model * skeleton.get_bone_global_rest(b).origin).y - _rest_floor()
	for hat in character.get("attach", []):
		_attach(hat)

func _rest_height() -> float:
	var box := _rest_box()
	return box.size.y if box.size.y > 0.1 else 1.8

func _rest_floor() -> float:
	return _rest_box().position.y

func _rest_box() -> AABB:
	var box := AABB()
	var first := true
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var part: AABB = _model_xf(mi) * mi.get_aabb()
		box = part if first else box.merge(part)
		first = false
	return box

func _model_xf(node: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var at: Node = node
	while at and at != model:
		if at is Node3D:
			xf = (at as Node3D).transform * xf
		at = at.get_parent()
	return xf

# ---- props worn on a bone (a captain's hat) ---------------------------------------------------------------
func _attach(what: Dictionary) -> void:
	var bone := int(rig.index.get(CineClips.PREFIX + String(what.get("bone", "Head")), -1))
	if bone < 0:
		return
	var node := CineProps.make(what)
	if node == null:
		return
	add_child(node)
	var off: Array = what.get("offset", [0.0, 0.0, 0.0])
	var tilt: Array = what.get("tilt_deg", [0.0, 0.0, 0.0])
	var basis := Basis.from_euler(Vector3(deg_to_rad(tilt[0]), deg_to_rad(tilt[1]), deg_to_rad(tilt[2])))
	# made upright in the model's own space (+Y up, +Z the face); it turns with the bone's turn away from its rest
	_attachments.append({"node": node, "bone": bone, "rest": skeleton.get_bone_global_rest(bone), "offset": Transform3D(basis, Vector3(off[0], off[1], off[2]))})

# ---- blocking: where the feet are and which way the body faces ----------------------------------------------
static func _ease(u: float, kind: String) -> float:
	match kind:
		"inout":
			return u * u * (3.0 - 2.0 * u)
		"in":
			return u * u
		"out":
			return 1.0 - (1.0 - u) * (1.0 - u)
	return u

func _key_pos(key: Dictionary) -> Vector3:
	var at: Array = key["at"]
	var x := origin.x + float(at[0])
	var z := origin.z + float(at[1])
	return Vector3(x, float(key["y"]) if key.has("y") else Terrain.height(x, z), z)

## The world position of the feet at scene time t
func position_at(t: float) -> Vector3:
	if t <= float(_keys[0]["t"]) or _keys.size() == 1:
		return _key_pos(_keys[0])
	for i in range(1, _keys.size()):
		var k: Dictionary = _keys[i]
		if t < float(k["t"]):
			var prev: Dictionary = _keys[i - 1]
			var u := (t - float(prev["t"])) / maxf(0.0001, float(k["t"]) - float(prev["t"]))
			var a := _key_pos(prev)
			var b := _key_pos(k)
			var p := a.lerp(b, _ease(u, String(k.get("ease", "linear"))))
			if not k.has("y") and not prev.has("y"):
				p.y = Terrain.height(p.x, p.z)
			return p
	return _key_pos(_keys[-1])

## The direction of travel at scene time t (zero when standing)
func travel_at(t: float) -> Vector3:
	var a := position_at(t - 0.05)
	var b := position_at(t + 0.05)
	var d := Vector3(b.x - a.x, 0.0, b.z - a.z)
	return d / 0.1

static func yaw_of(dir: Vector3) -> float:
	return atan2(-dir.x, -dir.z) # the game's forward is -Z

func _target_yaw(target: Variant, t: float, fallback: float) -> float:
	var here := position_at(t)
	if target is float or target is int:
		return deg_to_rad(-float(target)) # compass: 0 faces north (-Z), 90 east (+X); a positive yaw turns west
	if target is Array:
		var p := Vector3(origin.x + float(target[0]), 0.0, origin.z + float(target[1]))
		return yaw_of(p - here) if Vector2(p.x - here.x, p.z - here.z).length() > 0.01 else fallback
	if target is String and target == "path":
		var v := travel_at(t)
		return yaw_of(v) if v.length() > 0.05 else fallback
	if target is String and where_is.is_valid():
		var p: Vector3 = where_is.call(String(target), t)
		return yaw_of(p - here) if Vector2(p.x - here.x, p.z - here.z).length() > 0.01 else fallback
	return fallback

## The body's yaw at scene time t: the last facing key (turned to over its "turn" seconds), else along the path
func yaw_at(t: float, depth: int = 0) -> float:
	var current: Dictionary = {}
	var index := -1
	for i in _facing.size():
		if float(_facing[i]["t"]) <= t:
			current = _facing[i]
			index = i
	var path_yaw := _target_yaw("path", t, deg_to_rad(float(spec.get("face_deg", 0.0))))
	if current.is_empty():
		return path_yaw
	var want := _target_yaw(current["face"], t, path_yaw)
	var turn := float(current.get("turn", 0.4))
	var since := t - float(current["t"])
	if since >= turn or depth > 8:
		return want
	var before := yaw_at(float(current["t"]) - 0.0001, depth + 1) if index > 0 or not spec.has("face") else want
	var u := _ease(clampf(since / maxf(0.0001, turn), 0.0, 1.0), "inout")
	return lerp_angle(before, want, u)

# ---- clips -------------------------------------------------------------------------------------------------
## Clip names a shot list asked for that no library holds (the actor stood in its idle instead)
static var missing_clips: Dictionary = {}

const LOOP_NAMES: Array[StringName] = [&"idle", &"walk", &"back", &"strafe_l", &"strafe_r", &"sneak", &"talking", &"look_around", &"wave", &"cheer", &"climb_ladder", &"stand", &"freeze", &"haul", &"walk_relaxed", &"cheer_fist", &"cheer_low"]
## Bones a layer moves over the clip under it: "upper" the spine up, the arms and the head (the hips and legs keep
## the clip under it); "head" the neck and the head only (a nod with the arms still crossed)
const LAYERS := {"upper": ["Spine", "Neck", "Head", "Shoulder", "Arm", "Hand"], "head": ["Neck", "Head"]}

var _layer_masks: Dictionary = {} # layer name -> PackedByteArray (1 per bone the layer moves)

func _in_layer(layer: String, i: int) -> bool:
	if not _layer_masks.has(layer):
		var mask := PackedByteArray()
		for n in rig.names:
			var hit := 0
			for part: String in LAYERS[layer]:
				if n.contains(part) and not (layer == "head" and n.contains("Hand")):
					hit = 1
			mask.append(hit)
		_layer_masks[layer] = mask
	return (_layer_masks[layer] as PackedByteArray)[i] == 1

# How far the blocking carried the body between scene times a and b (metres, along the path)
func _distance(a: float, b: float, vertical: bool) -> float:
	var steps := maxi(1, int(ceil((b - a) / 0.05)))
	var total := 0.0
	var prev := position_at(a)
	for k in range(1, steps + 1):
		var p := position_at(a + (b - a) * k / steps)
		total += absf(p.y - prev.y) if vertical else Vector2(p.x - prev.x, p.z - prev.z).length()
		prev = p
	return total

func _clip_entry(c: Dictionary, t: float) -> Dictionary:
	var clip := CineClips.find(StringName(c["clip"]), skin.model_path, rig)
	if clip == null:
		missing_clips[String(c["clip"])] = true
		clip = CineClips.find(&"idle", skin.model_path, rig)
		c = {"t": c["t"], "clip": "idle"}
	if clip == null:
		return {}
	var loops: bool = c.get("loop", clip.loops or clip.name in LOOP_NAMES)
	var speed := float(c.get("speed", 1.0))
	var run := (t - float(c["t"])) * speed
	var natural := CineClips.natural_speed(clip, rig) # a library cycle's speed depends on the skin
	if String(c.get("match", "")) == "path" and natural > 0.0:
		# a locomotion cycle runs by the distance covered: its stride (scaled with the body) meets the ground
		var vertical := clip.travel_axis == Vector3.UP
		var scale := (_visual.basis * clip.travel_axis).length()
		run = signf(speed) * _distance(float(c["t"]), t, vertical) / (natural * scale)
	var lt := CineClips.local_time(clip, float(c.get("from", 0.0)) + run, loops)
	return CineClips.pose(clip, lt, rig, bool(c.get("in_place", loops)))

## Which clip plays at t, and the one it blends from, then the upper-body layer over it: {pose, clip, feet_free}
func clip_state(t: float) -> Dictionary:
	var base: Array = _clips.filter(func(c: Dictionary) -> bool: return String(c.get("layer", "")) == "")
	var i := 0
	for k in base.size():
		if float(base[k]["t"]) <= t:
			i = k
	var c: Dictionary = base[i]
	var pose := _clip_entry(c, t)
	var blend := float(c.get("blend", DEFAULT_BLEND))
	var since := t - float(c["t"])
	if i > 0 and since < blend and not pose.is_empty():
		var before := _clip_entry(base[i - 1], t)
		if not before.is_empty():
			var u := since / blend
			pose = CineClips.mix(before, pose, u * u * (3.0 - 2.0 * u))
	var label := String(c["clip"])
	for layer_name: String in LAYERS: # "upper" first, then "head" over it
		var started: Array = []
		for u: Dictionary in _clips:
			if String(u.get("layer", "")) == layer_name and float(u["t"]) <= t:
				started.append(u)
		if started.is_empty() or pose.is_empty():
			continue
		# the clip before the newest one of the layer goes on first: a new gesture grows out of the last one, not
		# out of the body under them (two raised hands stay raised from "freeze" into "nope")
		for on: Dictionary in started.slice(maxi(0, started.size() - 2)):
			var b_in := float(on.get("blend", DEFAULT_BLEND))
			var w := clampf((t - float(on["t"])) / maxf(0.001, b_in), 0.0, 1.0)
			if on.has("until"):
				w *= 1.0 - clampf((t - float(on["until"])) / maxf(0.001, float(on.get("blend_out", b_in))), 0.0, 1.0)
			w = w * w * (3.0 - 2.0 * w)
			if w <= 0.0:
				continue
			var layer := _clip_entry(on, t)
			if layer.is_empty():
				continue
			var rots: Array = (pose["rot"] as Array).duplicate()
			var lr: Array = layer["rot"]
			for b in rots.size():
				if _in_layer(layer_name, b):
					rots[b] = (rots[b] as Quaternion).slerp(lr[b], w)
			pose = {"rot": rots, "hips": pose["hips"]}
			if on == started[-1]:
				label += "+" + String(on["clip"])
	return {"pose": pose, "clip": label, "feet_free": String(c.get("feet", "")) == "free"}

## Puts the actor where it is at scene time t and poses its bones
func evaluate(t: float) -> Dictionary:
	global_position = position_at(t)
	rotation = Vector3(0.0, yaw_at(t), 0.0)
	var state := clip_state(t)
	var pose: Dictionary = state["pose"]
	if not pose.is_empty():
		var rots: Array = pose["rot"]
		for b in rots.size():
			skeleton.set_bone_pose_rotation(b, rots[b])
		if rig.hips >= 0:
			skeleton.set_bone_pose_position(rig.hips, pose["hips"])
	for a: Dictionary in _attachments:
		var bone_pose := skeleton.get_bone_global_pose(a["bone"])
		var turn: Basis = bone_pose.basis * (a["rest"] as Transform3D).basis.inverse()
		var off: Transform3D = a["offset"]
		(a["node"] as Node3D).global_transform = skeleton.global_transform * Transform3D(turn * off.basis, bone_pose.origin + turn * off.origin)
	_blob.visible = not state["feet_free"]
	return state

## A bone's world transform as posed now
func bone_world(bone: int) -> Transform3D:
	return skeleton.global_transform * skeleton.get_bone_global_pose(bone)

func bone_index(bone_name: String) -> int:
	return int(rig.index.get(CineClips.PREFIX + bone_name, -1))

## The top of the head, the chest: points a camera looks at
func head_world() -> Vector3:
	var b := bone_index("Head")
	return bone_world(b).origin + Vector3.UP * 0.12 * height_scale if b >= 0 else global_position + Vector3.UP * 1.65 * height_scale

## Points on the whole body (world): the crown, the joints of the arms and legs, the toes. A camera boxes them
## to say how much of the frame the actor covers.
func body_points() -> Array:
	var out: Array = [crown_world()]
	for bone_name: String in ["Head", "Hips", "LeftArm", "RightArm", "LeftForeArm", "RightForeArm", "LeftHand", "RightHand", "LeftHandIndex3", "RightHandIndex3",
			"LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg", "LeftFoot", "RightFoot", "LeftToeBase", "RightToeBase"]:
		var b := bone_index(bone_name)
		if b >= 0:
			out.append(bone_world(b).origin)
	return out

## The corners of everything the actor wears (a hat), world space: a camera boxes them to say how big it looks
func worn_points() -> Array:
	var out: Array = []
	for a: Dictionary in _attachments:
		for node in (a["node"] as Node).find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			var box := mi.get_aabb()
			for k in 8:
				out.append(mi.global_transform * box.get_endpoint(k))
	return out

## The crown of the head (the top of the silhouette without a hat)
func crown_world() -> Vector3:
	var b := bone_index("Head")
	return bone_world(b).origin + Vector3.UP * 0.2 * height_scale if b >= 0 else global_position + Vector3.UP * 1.8 * height_scale

func chest_world() -> Vector3:
	var b := bone_index("Spine2")
	return bone_world(b).origin if b >= 0 else global_position + Vector3.UP * 1.3 * height_scale

## The body as the checks see it: a capsule from the hips to the chest and a sphere for the head (world metres),
## both scaled with the build
func body_shape() -> Dictionary:
	var s := _visual.global_transform.basis.get_scale()
	return {"hips": bone_world(rig.hips).origin, "chest": bone_world(bone_index("Spine2")).origin, "girth": 0.11 * (s.x + s.z) * 0.5,
		"head": bone_world(bone_index("Head")).origin + Vector3.UP * 0.085 * s.y, "head_r": 0.075 * s.y}

## The points of both arms the checks follow: [{name, p}] elbow, mid-forearm, wrist and fingertip, left then right
func arm_points() -> Array:
	var out: Array = []
	for side in ["Left", "Right"]:
		var elbow := bone_world(bone_index(side + "ForeArm")).origin
		var wrist := bone_world(bone_index(side + "Hand")).origin
		var tip_b := bone_index(side + "HandIndex3")
		var tip := bone_world(tip_b).origin if tip_b >= 0 else wrist
		for p: Vector3 in [elbow, elbow.lerp(wrist, 0.5), wrist, tip]:
			out.append({"name": side, "p": p})
	return out

## How far a set of arm points stays out of a body (metres; negative = inside): {clearance, where}
static func clearance_of(points: Array, body: Dictionary) -> Dictionary:
	var worst := INF
	var where := ""
	for q: Dictionary in points:
		var p: Vector3 = q["p"]
		var c := Geometry3D.get_closest_point_to_segment(p, body["hips"], body["chest"])
		var d := p.distance_to(c) - float(body["girth"])
		if d < worst:
			worst = d
			where = String(q["name"]) + " arm in the body"
		var dh := p.distance_to(body["head"]) - float(body["head_r"])
		if dh < worst:
			worst = dh
			where = String(q["name"]) + " hand in the head"
	return {"clearance": worst, "where": where}

## How far the arms stay out of the actor's own body
func arm_clearance() -> Dictionary:
	return clearance_of(arm_points(), body_shape())

## Each foot's lowest point above the floor (world metres) and where the foot is (the middle of heel and toe, so a
## foot that rocks from heel to toe does not seem to slide): [{x, z, h}] left then right
func feet_now(floor_y: float) -> Array:
	var out: Array = []
	var scale_y := (_visual.global_transform.basis.get_scale().y)
	for side in 2:
		var best := INF
		var mid := Vector3.ZERO
		var n := 0
		for k in 2:
			var b := _feet[side * 2 + k]
			if b < 0:
				continue
			var p := bone_world(b).origin
			best = minf(best, p.y - float(sole_rest[b]) * scale_y - floor_y)
			mid += p
			n += 1
		mid /= maxi(1, n)
		out.append({"x": mid.x, "z": mid.z, "h": best})
	return out

## The floor under the feet at scene time t: the blocking's y, else the terrain
func floor_at(t: float) -> float:
	return position_at(t).y
