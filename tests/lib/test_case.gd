extends SceneTree
# Shared base for every headless suite. A suite is a script that does
#     extends "res://tests/lib/test_case.gd"
#     func run() -> void:        # a coroutine: await frames(), sim_seconds(), ...
# and is started by tests/run_all.sh (or by hand:
#     godot --headless --fixed-fps 60 --path . --script tests/suites/<name>.gd -- key=value ...).
#
# Output contract (parsed by tests/report.py, one record per line):
#     PASS  <label>   [detail]
#     FAIL  <label>   [detail]
#     KNOWN <label>   [detail]     (an open defect we have chosen to live with; listed, never fails the run)
#     SKIP  <label>   [detail]     (a check that cannot apply to what is installed; listed with the measured reason)
#     WARN  <label>   [detail]     (a check that failed where it is report-only; listed, never fails the run)
#     METRIC <name> <number>
#     RESULT <suite> pass=<n> fail=<n> wall=<s>
# Exit code = number of failed checks (capped at 250); 98 = watchdog timeout.

const MAIN_SCENE := "res://scenes/main.tscn"
const TICK := 1.0 / 60.0
const Ports := preload("res://tests/lib/ports.gd") # a port a suite listens on: Ports.at(<today's port>)

var suite_name := ""
var passes := 0
var fails := 0
var timeout_sec := 240.0
var _wall_start_ms := 0
var _finished := false
var _extra: Dictionary = {}

var main_node: Node = null
var gm: GameManager = null

# ---- lifecycle ---------------------------------------------------------------------------

func _initialize() -> void:
	suite_name = get_script().resource_path.get_file().get_basename()
	GameSettings.config_path = "" # memory only: a run neither reads nor writes the player's settings file
	OS.set_environment("TF_NO_PUBLIC_SERVER", "1") # a suite run on its own never reaches the public server either
	_wall_start_ms = Time.get_ticks_msec()
	for arg in OS.get_cmdline_user_args():
		var kv: PackedStringArray = arg.split("=", true, 1)
		if kv.size() == 2:
			_extra[kv[0]] = kv[1]
	print("SUITE ", suite_name)
	preload("res://tests/lib/mesh_keep.gd").install(self) # headless: no "m is null" spam when a mesh node is freed
	_main()

func _main() -> void:
	# Nodes are not inside the tree yet in _initialize; wait for the first frame
	await process_frame
	# A headless window is 64x64, which scales the 1280x720 canvas (and synthetic mouse motion) by 20x
	root.size = Vector2i(1280, 720)
	await process_frame
	await run()
	finish()

func run() -> void:
	push_error("suite %s does not override run()" % suite_name)
	fails += 1

func _process(_delta: float) -> bool:
	if not _finished and (Time.get_ticks_msec() - _wall_start_ms) / 1000.0 > timeout_sec:
		print("FAIL  watchdog: suite exceeded %.0f s wall time" % timeout_sec)
		quit(98)
		return true
	return false

func finish() -> void:
	if _finished:
		return
	_finished = true
	var wall := (Time.get_ticks_msec() - _wall_start_ms) / 1000.0
	print("RESULT %s pass=%d fail=%d wall=%.1f" % [suite_name, passes, fails, wall])
	quit(mini(fails, 250))

# CLI `key=value` arguments after `--`
func arg(key: String, default: Variant) -> Variant:
	if not _extra.has(key):
		return default
	var raw: String = _extra[key]
	if default is int:
		return raw.to_int()
	if default is float:
		return raw.to_float()
	return raw

# ---- assertions and measurements ---------------------------------------------------------

func check(label: String, ok: bool, detail: String = "") -> bool:
	if ok:
		passes += 1
	else:
		fails += 1
	print(("PASS  " if ok else "FAIL  ") + label + ("   [" + detail + "]" if detail != "" else ""))
	return ok

func near(label: String, actual: float, expected: float, tol: float, unit: String = "") -> bool:
	return check(label, absf(actual - expected) <= tol, "got %.3f%s, want %.3f +/- %.3f" % [actual, unit, expected, tol])

func between(label: String, value: float, lo: float, hi: float, unit: String = "") -> bool:
	return check(label, value >= lo and value <= hi, "got %.3f%s, want %.3f..%.3f" % [value, unit, lo, hi])

func known_issue(label: String, detail: String = "") -> void:
	print("KNOWN " + label + ("   [" + detail + "]" if detail != "" else ""))

## A check that cannot apply to what is installed. It is listed in the report with its reason: never a silent pass.
func skip(label: String, reason: String) -> void:
	print("SKIP  " + label + "   [" + reason + "]")

## Whether the private asset files a check needs are installed (data/private_assets.txt; all of them when `only` is
## empty). Where they are not, it prints a SKIP that names the missing files and how to get them, and returns false.
func need_private_assets(label: String, only: PackedStringArray = PackedStringArray()) -> bool:
	if PrivateAssets.missing(only).is_empty():
		return true
	skip(label, PrivateAssets.reason(only))
	return false

## A check that fails the run where `strict`, and is only listed (WARN) where it is not
func gated(label: String, ok: bool, strict: bool, detail: String = "") -> bool:
	if ok or strict:
		return check(label, ok, detail)
	print("WARN  " + label + ("   [" + detail + "]" if detail != "" else ""))
	return false

func metric(name: String, value: float) -> void:
	print("METRIC %s.%s %s" % [suite_name, name, ("%.4f" % value)])

# ---- time --------------------------------------------------------------------------------

func frames(n: int) -> void:
	for i in n:
		await physics_frame

func sim_seconds(s: float) -> void:
	await frames(roundi(s * 60.0))

## Lane fuse (main's ruling R1, 2026-11-28): a check that reads the end of a match (results, title, jingle, sheet,
## graduation line) counts from the finale's reveal (Finale.reveal_at, after its quiet beat), as clips.gd does. Read
## by group and property, so a tree with no finale still parses. False: no reveal within `limit_s`.
func to_reveal_of_finale(limit_s: float = 6.0) -> bool:
	for i in roundi(limit_s * 60.0):
		var f := get_first_node_in_group(&"finale")
		if f and float(f.get("reveal_at")) >= 0.0:
			return true
		await frames(1)
	return false

# ---- scene helpers -----------------------------------------------------------------------

# Instantiates the real game. Seeds the RNG first so a run can be repeated exactly.
func boot(rng_seed: int = 1) -> Node:
	paused = false # a finished match leaves the tree paused behind the game-over screen
	seed(rng_seed)
	main_node = load(MAIN_SCENE).instantiate()
	root.add_child(main_node)
	current_scene = main_node
	gm = main_node.get_node("GameManager")
	await frames(3)
	return main_node

func unboot() -> void:
	paused = false
	if main_node and is_instance_valid(main_node):
		main_node.queue_free()
	main_node = null
	gm = null
	await frames(3)

func characters() -> Array:
	return get_nodes_in_group("characters")

func player() -> Player:
	for c in characters():
		if c is Player:
			return c
	return null

func team_units(team: BaseCharacter.Team) -> Array:
	return characters().filter(func(c): return c.team == team)

func flags() -> Array:
	var all := get_nodes_in_group("capture_points")
	all.sort_custom(func(a, b): return a.point_id < b.point_id)
	return all

func flag(point_id: String) -> CapturePoint:
	for f in flags():
		if f.point_id == point_id:
			return f
	return null

func brain_of(c: Node) -> BotBrain:
	return c.get_node_or_null("BotBrain") as BotBrain

# Stops every unit's own logic and the capture zones, for deterministic unit-style checks
func freeze_ai() -> void:
	for c in characters():
		c.set_physics_process(false)
		var brain := brain_of(c)
		if brain:
			brain.set_physics_process(false)
	for f in flags():
		f.set_process(false)
	await frames(2)

# The human player stands still in a headless run; swap it for a fifth blue bot (ticket-neutral)
func replace_player_with_bot() -> BaseCharacter:
	var p := player()
	var slot := Vector3(-48.0, 1.0, 2.0)
	if p:
		slot = p.global_position # the bot takes the player's own place in the formation
		p.remove_from_group("characters")
		p.queue_free()
	var before: int = gm.blue_tickets
	gm.spawn_bot(BaseCharacter.Team.BLUE, "Pat", slot)
	gm.blue_tickets = before
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	await frames(2)
	return characters().back()

# Parks a unit somewhere with a clean slate
func place(c: BaseCharacter, pos: Vector3, yaw_deg: float = 0.0) -> void:
	c.global_position = pos
	c.rotation.y = deg_to_rad(yaw_deg)
	c.velocity = Vector3.ZERO

# Yaw that makes a unit's forward (-Z) point at world position `to`
func yaw_towards(from: Vector3, to: Vector3) -> float:
	var d := to - from
	return atan2(-d.x, -d.z)

# A lone character with no map: enough for health / weapon / ability logic
## D20: a role gives its unit its own health, pace and weapons (scripts/roles/role_body.gd). A suite that measures the
## base body (100 HP, 6.5 m/s, the SMG) and the bots' old fight range calls this first in run(); the role suites do not.
func base_bodies() -> void:
	RoleBody.neutral = true

func lone_character(team: BaseCharacter.Team = BaseCharacter.Team.BLUE, pos: Vector3 = Vector3.ZERO) -> BaseCharacter:
	var c: BaseCharacter = load("res://scenes/characters/base_character.tscn").instantiate()
	c.team = team
	c.add_to_group("characters")
	root.add_child(c)
	c.global_position = pos
	c.set_physics_process(false)
	return c

# Where a unit's hit boxes are. The suites aim at these, not at literal heights: the heights belong to the skin
# the unit wears (the robot's head is at 1.55 m, the soldier's at 1.69 m).
func head_point(c: BaseCharacter) -> Vector3:
	return (c.get_node("HitBoxes/HeadHitBox") as Node3D).global_position

func body_point(c: BaseCharacter) -> Vector3:
	return (c.get_node("HitBoxes/TorsoHitBox") as Node3D).global_position

func head_height(c: BaseCharacter) -> float:
	return head_point(c).y - c.global_position.y

# Pitches the player's camera until the crosshair ray passes through `point` (the body must already face it)
func aim_at(p: Player, point: Vector3) -> void:
	for i in 4:
		var cam: Vector3 = p.camera.global_position
		p.camera_pivot.rotation.x = atan2(point.y - cam.y, Vector2(point.x - cam.x, point.z - cam.z).length())
		await frames(1)

func percentile(sorted_values: Array, p: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var idx := clampi(roundi((sorted_values.size() - 1) * p), 0, sorted_values.size() - 1)
	return float(sorted_values[idx])

func mean(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for v in values:
		total += float(v)
	return total / values.size()
