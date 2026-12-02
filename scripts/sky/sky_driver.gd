class_name SkyDriver
extends Node
# Moves a map's sun along its preset's way (SunPath) by the match clock and drifts the cloud shade with it (lane sky,
# 2026-12-01). Presentation only: the sim never reads it. MapLight.apply puts one under the map's Sun.
# The clock: a replay that plays (killcam, the finish) shows its own match second; else the match's clock
# (GameManager.match_time: the server's own, a client's kept on the server's by NetClient). No clock (a menu, a look
# study without a match): the sun stays as the preset left it and no cloud shows.
# TF_SKY_AT=<seconds> pins the clock (look sheets and probes; desktop runs only, the web has no environment).

const NODE_NAME := "SkyDriver"
## The global shader uniforms (project.godot [shader_globals]; toon_light.gdshaderinc reads them)
const CLOUD := &"sky_cloud"
const CLOUD_TEX := &"sky_cloud_tex"
## The cloud tile. The driver sets it, not project.godot: the web build boots from the BOOT pack, and a texture named
## in [shader_globals] lives in the MATCH pack, so the boot could not load it and the clouds never showed on the web
## ("Cannot open file cloud_noise.tres" in frame_time's console, 2026-12-01). The driver comes with the match.
const CLOUD_NOISE: NoiseTexture2D = preload("res://data/maps/light/cloud_noise.tres")
## A replay player is known by its script path, not its class: naming the class here would load the unit scenes
## from inside the map's light preset (a load cycle: bot.tscn fails to parse)
const REPLAY_SCRIPT := "res://scripts/replay/replay_player.gd"

var light: MapLight = null
var sun: DirectionalLight3D = null
var sea: ShaderMaterial = null
var shown_at := -1.0 ## the step time the sun shows now (-1: not set by the clock yet)
var _gm: Node = null # untyped: GameManager preloads the unit scenes
var _replays: Array = []
var _pinned := -1.0
var _cloud := Vector4.ZERO # what the sky_cloud global holds now

## Puts a driver under `sun` (one: a second apply updates it)
static func attach(preset: MapLight, light_node: DirectionalLight3D, sea_material: ShaderMaterial) -> SkyDriver:
	var d := light_node.get_node_or_null(NODE_NAME) as SkyDriver
	if d == null:
		d = SkyDriver.new()
		d.name = NODE_NAME
		light_node.add_child(d)
	d.light = preset
	d.sun = light_node
	d.sea = sea_material
	d.shown_at = -1.0
	return d

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the finish replay pauses the match
	process_priority = 20 # after the replay has moved its clock this frame
	var pin := OS.get_environment("TF_SKY_AT")
	_pinned = float(pin) if pin.is_valid_float() else -1.0
	get_tree().node_added.connect(_on_node_added) # a replay starts after the map: killcam, the finish
	RenderingServer.global_shader_parameter_set(CLOUD_TEX, CLOUD_NOISE)

func _exit_tree() -> void:
	if get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)
	_set_cloud(Vector4.ZERO)

func _set_cloud(v: Vector4) -> void:
	if v != _cloud:
		_cloud = v
		RenderingServer.global_shader_parameter_set(CLOUD, v)

func _on_node_added(node: Node) -> void:
	var script := node.get_script() as Script
	if script and script.resource_path == REPLAY_SCRIPT:
		_replays.append(node)

## The match second the sky shows now (-1: no clock)
func clock() -> float:
	if _pinned >= 0.0:
		return _pinned
	for i in range(_replays.size() - 1, -1, -1):
		var r = _replays[i]
		if not is_instance_valid(r):
			_replays.remove_at(i)
		elif r.playing and r.is_inside_tree():
			return r.time
	if _gm == null or not is_instance_valid(_gm):
		_gm = _find_game_manager()
	return float(_gm.get("match_time")) if _gm else -1.0

func _find_game_manager() -> Node:
	var at: Node = get_parent()
	while at:
		var gm = at.get("game_manager")
		if gm is Node:
			return gm
		var child := at.get_node_or_null("GameManager")
		if child:
			return child
		at = at.get_parent()
	return null

func _process(_delta: float) -> void:
	if light == null or sun == null:
		return
	var t := clock()
	if t < 0.0:
		return
	var at := SunPath.step_time(light, t)
	if at != shown_at:
		shown_at = at
		sun.transform.basis = SunPath.basis_at(light, at)
		if sea:
			sea.set_shader_parameter("sun_dir", sun.global_transform.basis.z)
	if light.cloud_shade > 0.0:
		var off := SunPath.cloud_offset(light, t)
		_set_cloud(Vector4(off.x, off.y, 1.0 / maxf(light.cloud_size_m * 4.0, 1.0), light.cloud_shade))
	else:
		_set_cloud(Vector4.ZERO)
