extends SceneTree
# Windowed look-and-cost probe: boots the real match, takes screenshots from fixed viewpoints and measures
# what a frame costs on this machine's GPU (the headless suite cannot: a headless engine draws nothing).
#
#   godot --path . --script tools/snapshot.gd -- out=/abs/dir tag=after [shots=spawn,hill,...] [variants=1]
#
# It opens a real window for a few seconds. Output: <out>/<tag>_<shot>.png and RENDER lines:
#   RENDER tag=<tag> config=<name> frames=<n> cpu_ms=<mean> gpu_ms=<mean> frame_ms_mean=<wall> frame_ms_p95=<wall> fps=<..>
# variants=1 also measures the frame with MSAA 2x and with SSAO, to price those two settings.
# Shots: spawn hill pier sea troops closeup robots combat impact ads bastion scoreboard pause overview
# The viewpoints are Smuggler's Cove's (the default map). Any map's camps, flags and overview with their render cost:
# tools/map_kit/map_shots.gd (tools/map_kit/README.md, step 6).

const MAIN_SCENE := "res://scenes/main.tscn"
const ALL_SHOTS := "spawn,hill,pier,sea,troops,closeup,robots,combat,impact,ads,bastion,scoreboard,pause,overview"

var _args: Dictionary = {}
var _main: Node = null
var _out := ""
var _tag := ""

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		if kv.size() == 2:
			_args[kv[0]] = kv[1]
	GameSettings.config_path = "" # a probe never reads or writes the player's settings
	_run()

func _player() -> Player:
	for c in get_nodes_in_group("characters"):
		if c is Player:
			return c
	return null

func _bots(team: int) -> Array:
	return get_nodes_in_group("characters").filter(func(c): return c.team == team and not c is Player)

func _wait(n: int) -> void:
	for i in n:
		await process_frame
		# the cameraman must live through the shoot
		var p := _player()
		if p and not p.health_component.is_dead:
			p.health_component.current_hp = p.health_component.max_hp

func _shoot(shot: String) -> void:
	await RenderingServer.frame_post_draw
	var path := "%s/%s_%s.png" % [_out, _tag, shot]
	root.get_texture().get_image().save_png(path)
	print("SHOT ", path)

func _look(p: Player, pos: Vector3, yaw_deg: float, pitch_deg: float = 0.0) -> void:
	p.global_position = pos
	p.rotation.y = deg_to_rad(yaw_deg)
	p.velocity = Vector3.ZERO
	p.camera_pivot.rotation.x = deg_to_rad(pitch_deg)

func _park(unit: Node3D, pos: Vector3, yaw_deg: float) -> void:
	var brain: Node = unit.get_node_or_null("BotBrain")
	if brain:
		brain.set_physics_process(false)
	unit.global_position = pos
	unit.rotation.y = deg_to_rad(yaw_deg)
	unit.set("velocity", Vector3.ZERO)

func _measure(config: String) -> void:
	var vp := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	await _wait(20)
	var wall: Array = []
	var cpu := 0.0
	var gpu := 0.0
	var n := 120
	var last := Time.get_ticks_usec()
	for i in n:
		await process_frame
		var now := Time.get_ticks_usec()
		wall.append((now - last) / 1000.0)
		last = now
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
	wall.sort()
	var mean := 0.0
	for w in wall:
		mean += w
	mean /= wall.size()
	print("RENDER tag=%s config=%s frames=%d cpu_ms=%.2f gpu_ms=%.2f frame_ms_mean=%.2f frame_ms_p95=%.2f fps=%.0f draw_calls=%d primitives=%d" % [
		_tag, config, n, cpu / n, gpu / n, mean, wall[int(wall.size() * 0.95)], 1000.0 / maxf(0.01, mean),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)), int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))])

func _run() -> void:
	_out = _args.get("out", "user://")
	_tag = _args.get("tag", "shot")
	var shots: PackedStringArray = String(_args.get("shots", ALL_SHOTS)).split(",")
	DirAccess.make_dir_recursive_absolute(_out)
	await process_frame
	_main = load(MAIN_SCENE).instantiate()
	root.add_child(_main)
	current_scene = _main
	await _wait(3)
	# The player captures the cursor in _ready; hand it straight back so the desktop stays usable
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var p := _player()
	p.force_mouse_focus = true
	await _wait(60)

	if "spawn" in shots:
		await _shoot("spawn")

	# ---- the cost of a frame, with the whole match in view from the hilltop ----
	_look(p, Vector3(-6.0, 3.9, 2.0), -90.0, -6.0)
	await _measure("default")
	if _args.get("variants", "0") == "1":
		var world_env := _main.find_child("WorldEnvironment", true, false) as WorldEnvironment
		var env: Environment = world_env.environment if world_env else null
		var msaa := root.msaa_3d
		root.msaa_3d = Viewport.MSAA_2X
		await _measure("msaa2x")
		root.msaa_3d = Viewport.MSAA_DISABLED
		await _measure("msaa_off")
		root.msaa_3d = msaa
		if env:
			env.ssao_enabled = true
			await _measure("ssao_on")
			await _shoot("hill_ssao")
			env.ssao_enabled = false
			var glow := env.glow_enabled
			env.glow_enabled = false
			await _measure("glow_off")
			env.glow_enabled = glow

	if "hill" in shots:
		_look(p, Vector3(-6.0, 3.9, 2.0), -90.0, -6.0)
		await _wait(12)
		await _shoot("hill")

	if "pier" in shots:
		_look(p, Vector3(-28.0, 0.2, 2.0), 20.0, -4.0)
		await _wait(12)
		await _shoot("pier")

	if "sea" in shots:
		_look(p, Vector3(-52.0, 0.1, 26.0), 140.0, 4.0)
		await _wait(12)
		await _shoot("sea")

	var foe: BaseCharacter = _bots(1)[0]
	var foe2: BaseCharacter = _bots(1)[1]
	var mate: BaseCharacter = _bots(0)[0]
	if "troops" in shots:
		# a mate and an enemy up close, facing the camera
		_look(p, Vector3(-20.0, 0.1, 27.0), -90.0, 4.0)
		_park(mate, p.global_position + Vector3(2.6, 0.0, -1.5), 90.0)
		_park(foe, p.global_position + Vector3(3.4, 0.0, 1.9), 90.0)
		await _wait(20)
		await _shoot("troops")

	if "closeup" in shots:
		# a free camera two metres from a Trooper: the model, its outline, the gun in its hand, from the front and the side
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.fov = 45.0
		_park(mate, Vector3(-20.0, 0.0, 27.0), 0.0)
		_park(foe, Vector3(-18.2, 0.0, 27.0), 90.0)
		cam.global_position = Vector3(-19.1, 1.25, 23.6)
		cam.look_at(Vector3(-19.1, 1.0, 27.0))
		cam.make_current()
		var hud_node: Node = _main.get_node("HUD")
		hud_node.visible = false
		await _wait(25)
		await _shoot("closeup")
		hud_node.visible = true
		p.camera.make_current()
		cam.queue_free()

	if "robots" in shots:
		# the fallback skin, forced for two extra units (the match itself wears whatever skin is installed)
		CharacterVisual.forced_skin_path = "res://data/skins/robot.tres"
		var extras: Array = []
		for i in 2:
			var unit: BaseCharacter = load("res://scenes/characters/base_character.tscn").instantiate()
			unit.team = i
			unit.character_name = "Robot%d" % i
			root.add_child(unit)
			unit.global_position = Vector3(-17.0 + i * 1.6, 0.0, 22.0)
			unit.rotation.y = deg_to_rad(90.0)
			extras.append(unit)
		CharacterVisual.forced_skin_path = ""
		var robot_cam := Camera3D.new()
		root.add_child(robot_cam)
		robot_cam.fov = 45.0
		robot_cam.global_position = Vector3(-21.4, 1.3, 22.0)
		robot_cam.look_at(Vector3(-16.2, 0.9, 22.0))
		robot_cam.make_current()
		await _wait(20)
		await _shoot("robots")
		p.camera.make_current()
		robot_cam.queue_free()
		for unit in extras:
			unit.queue_free()

	if "combat" in shots:
		# an enemy 9 m ahead and a mate beside the line of fire, the player holding the trigger
		_look(p, Vector3(-20.0, 0.1, -27.0), -90.0, 0.0)
		foe.health_component.max_hp = 100000.0
		foe.health_component.reset()
		_park(foe, p.global_position + Vector3(9.0, 0.0, 0.65), 90.0)
		_park(foe2, p.global_position + Vector3(11.0, 0.0, -3.0), 90.0)
		_park(mate, p.global_position + Vector3(4.0, 0.0, -2.4), -90.0)
		await _wait(6)
		foe2.health_component.take_damage(1000.0, true, p) # one for the kill feed
		Input.action_press("shoot")
		await _wait(15)
		await _shoot("combat")
		Input.action_release("shoot")
		await _wait(20)

	if "impact" in shots:
		# full auto into the bastion wall from 7 m: sparks, flashes and the tracers' ends
		_look(p, Vector3(11.5, 0.1, -8.0), -90.0, 0.0)
		await _wait(10)
		Input.action_press("shoot")
		await _wait(13)
		await _shoot("impact")
		Input.action_release("shoot")
		await _wait(20)

	if "ads" in shots:
		_look(p, Vector3(-20.0, 0.1, -27.0), -90.0, 0.0)
		await _wait(6)
		Input.action_press("aim")
		await _wait(22)
		Input.action_press("shoot")
		await _wait(9)
		await _shoot("ads")
		Input.action_release("shoot")
		Input.action_release("aim")
		await _wait(12)

	if "bastion" in shots:
		_look(p, Vector3(12.0, 0.1, -14.0), -70.0, 2.0)
		await _wait(12)
		await _shoot("bastion")

	if "scoreboard" in shots:
		Input.action_press("scoreboard")
		await _wait(6)
		await _shoot("scoreboard")
		Input.action_release("scoreboard")
		await _wait(3)

	if "pause" in shots:
		var menu: Node = _main.get_node("PauseMenu")
		menu.open()
		await _wait(6)
		await _shoot("pause")
		menu.close()
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		await _wait(3)

	if "overview" in shots:
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.fov = 60.0
		cam.far = 900.0
		cam.global_position = Vector3(-10.0, 46.0, 62.0)
		cam.look_at(Vector3(0.0, 0.0, -4.0))
		cam.make_current()
		var hud: Node = _main.get_node_or_null("HUD")
		if hud:
			hud.visible = false
		await _wait(8)
		await _shoot("overview")

	quit(0)
