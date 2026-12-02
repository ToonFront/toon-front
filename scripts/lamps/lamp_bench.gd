class_name LampBench
extends Node
# Lane lamps: what a point light costs in the web build (gl_compatibility: each omni light that touches a mesh adds a
# draw pass for that mesh). Off unless the page's address asks for it; tools/web/frame_time.mjs --query lamps=... runs it.
#   lamps=N       (N = 0, 1, 2, ...) N lights stand in the player's view for the whole match: range RANGE, energy
#                 ENERGY, no shadow, re-placed every PLACE_S seconds 5-8 m ahead of the camera, 1 m above the ground
#   lamps=blasts  a keg burst every BLAST_S seconds 6-9 m ahead of the camera, through the game's own path
#                 (VfxSheets.on_keg): the base build draws it with no light, the lamps build with its blast light
#   lanterns=1    (with either) the map's lanterns lit at dusk level, the scene left as it is
# Every SAMPLE_S it prints one console line "[lamps] dc=<draw calls in the frame> objs=<objects> omni=<visible omni
# lights in the tree>"; frame_time.mjs --console keeps them.

const RANGE := 5.0
const ENERGY := 1.5
const PLACE_S := 2.0
const BLAST_S := 0.5
const SAMPLE_S := 0.5
const WAIT_S := 3.0

var mode := ""
var count := 0
var _lights: Array[OmniLight3D] = []
var _rng := RandomNumberGenerator.new()
var _t := -1.0
var _place_t := 0.0
var _blast_t := 0.0
var lanterns := false
var _sample_t := 0.0

## Adds the bench under the tree root when the page asked for it (web only; one line in DeviceClass.apply_detected)
static func attach_if_asked(viewport: Viewport) -> void:
	if not OS.has_feature("web"):
		return
	var q := str(JavaScriptBridge.eval("location.search", true))
	var m := RegEx.create_from_string("lamps=(\\w+)").search(q)
	if m == null:
		return
	var bench := LampBench.new()
	bench.mode = "blasts" if m.get_string(1) == "blasts" else "lights"
	bench.count = int(m.get_string(1)) if bench.mode == "lights" else 0
	bench.lanterns = q.contains("lanterns=1") # the map's lanterns on at dusk level in a noon scene: their cost alone
	viewport.add_child.call_deferred(bench)

func _ready() -> void:
	name = "LampBench"
	_rng.seed = 20261201
	print_rich("[lamps] bench mode=%s n=%d" % [mode, count])

func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		_t = -1.0
		return
	_t = maxf(_t, 0.0) + delta
	if _t < WAIT_S:
		return
	if lanterns:
		var lit: Node = get_tree().get_first_node_in_group(&"lamp_lanterns")
		if lit and float(lit.get("level")) <= 0.0:
			lit.call("set_preset", load("res://data/maps/light/dusk.tres"))
			print_rich("[lamps] lanterns on (dusk level) in this scene")
	if mode == "lights":
		if _lights.size() < count:
			for i in count:
				var light := OmniLight3D.new()
				light.shadow_enabled = false
				light.omni_range = RANGE
				light.light_energy = ENERGY
				light.light_color = Color(1.0, 0.72, 0.38)
				add_child(light)
				_lights.append(light)
		_place_t -= delta
		if _place_t <= 0.0:
			_place_t = PLACE_S
			for i in _lights.size():
				_lights[i].global_position = _ahead(cam, 5.0 + 3.0 * float(i) / maxf(1.0, count - 1.0), (float(i) - (count - 1) * 0.5) * 3.0) + Vector3.UP
	else:
		_blast_t -= delta
		if _blast_t <= 0.0:
			_blast_t = BLAST_S
			VfxSheets.on_keg(get_tree(), _ahead(cam, _rng.randf_range(6.0, 9.0), _rng.randf_range(-3.0, 3.0)))
	_sample_t -= delta
	if _sample_t <= 0.0:
		_sample_t = SAMPLE_S
		var omni := 0
		for n in get_tree().root.find_children("*", "OmniLight3D", true, false):
			omni += 1 if (n as OmniLight3D).is_visible_in_tree() and (n as OmniLight3D).light_energy > 0.0 else 0
		print_rich("[lamps] dc=%d objs=%d omni=%d" % [RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME), omni])

## A ground point `metres` ahead of the camera (flat), `side` metres to its right
func _ahead(cam: Camera3D, metres: float, side: float) -> Vector3:
	var f := -cam.global_transform.basis.z
	f.y = 0.0
	f = f.normalized() if f.length() > 0.01 else Vector3.FORWARD
	var at := cam.global_position + f * metres + f.cross(Vector3.UP).normalized() * side
	var hit := cam.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 6.0, at - Vector3.UP * 30.0, 1))
	return hit.position if not hit.is_empty() else Vector3(at.x, 0.0, at.z)
