class_name CloakVeil
extends Node3D
# Lane deadeye: what Slip Away looks like (SlipAway is the rule). KitFx builds one under `Fx_cloak` and shows it while
# the `cloak` effect runs (EV_FX carries it to clients). Each frame it fades the unit's body for the local camera:
#   a foe farther than SlipAway.HIDE_BEYOND_M  a faint shimmer (FAR_FADE: never fully gone)
#   a foe nearer                               half there (NEAR_FADE): he reads, and so does the knife
#   the Deadeye himself and his mates          OWN_FADE: he sees that he is cloaked
# with a blend over BLEND_M around the 6 m line, smoke at the feet and the knife in the hand. When the effect ends
# (the node is hidden or leaves) the body is whole again. The fade is GeometryInstance3D.transparency (the desktop's
# Forward+ renderer; the phone's renderer is one line in MOBILE_BACKLOG.md).
# Names only FxKit and SlipAway's constants (KitFx reaches this file).

const FAR_FADE: float = 0.88
const NEAR_FADE: float = 0.35
const OWN_FADE: float = 0.45
const BLEND_M: float = 1.0
const HIDE_BEYOND_M: float = 6.0 ## SlipAway.HIDE_BEYOND_M (suite deadeye checks the two stay equal)
const KNIFE := "res://assets/roles/knife.glb"
## Where the knife sits on the body (unit space: -Z is forward): the left hand, low, the blade forward
const KNIFE_AT := Vector3(-0.3, 1.05, -0.42)
const SMOKE := Color("e6dcc6") ## kit.PALETTE bone

var unit: Node3D = null
var _faded: Array[GeometryInstance3D] = []
var _now: float = 0.0

func _ready() -> void:
	var n := get_parent()
	while n != null and not (&"current_weapon" in n):
		n = n.get_parent()
	unit = n as Node3D
	add_child(FxKit.emitter({"amount": 28, "lifetime": 0.9, "one_shot": false, "color": SMOKE, "direction": Vector3.UP, "spread": 60.0,
		"speed": Vector2(0.2, 0.7), "gravity": Vector3(0.0, 0.4, 0.0), "size": Vector2(0.25, 0.5), "box": Vector3(0.35, 0.5, 0.35)}))
	if ResourceLoader.exists(KNIFE):
		var knife := (load(KNIFE) as PackedScene).instantiate() as Node3D
		knife.name = "Knife"
		add_child(knife)
	visibility_changed.connect(_refresh)

## The body's transparency (0 whole .. 1 gone) for a viewer `dist` metres away; `foe`: the viewer is of the other team
static func fade_for(dist: float, foe: bool) -> float:
	if not foe:
		return OWN_FADE
	return lerpf(NEAR_FADE, FAR_FADE, smoothstep(HIDE_BEYOND_M - BLEND_M * 0.5, HIDE_BEYOND_M + BLEND_M * 0.5, dist))

## The range the fade reads: from the viewer's BODY (a bot's rule measures from its eyes; the shoulder camera sits ~3 m
## behind the body, so a foe 4 m off was seen from 7 m and faded to the far shimmer: agent 9's LOOK frame). No viewer: the camera.
static func range_for(camera_at: Vector3, viewer: Node3D, unit: Node3D) -> float:
	return (viewer.global_position if viewer != null else camera_at).distance_to(unit.global_position)

func _process(_delta: float) -> void:
	_refresh()

func _refresh() -> void:
	if unit == null or not is_instance_valid(unit):
		return
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var want := 0.0
	if is_visible_in_tree() and camera != null:
		var viewer := RifleGlint.viewer_of(camera)
		want = fade_for(range_for(camera.global_position, viewer as Node3D, unit), viewer != null and viewer != unit and viewer.get(&"team") != unit.get(&"team"))
		var knife := get_node_or_null(^"Knife") as Node3D
		if knife:
			knife.global_transform = unit.global_transform * Transform3D(Basis.IDENTITY, KNIFE_AT)
	if is_equal_approx(want, _now):
		return
	_now = want
	if _faded.is_empty():
		for node in unit.find_children("*", "GeometryInstance3D", true, false):
			if not is_ancestor_of(node) and not (node is GPUParticles3D):
				_faded.append(node as GeometryInstance3D)
	for g in _faded:
		if is_instance_valid(g):
			g.transparency = want
	if want <= 0.0:
		_faded.clear()

func _exit_tree() -> void:
	for g in _faded:
		if is_instance_valid(g):
			g.transparency = 0.0
	_faded.clear()
