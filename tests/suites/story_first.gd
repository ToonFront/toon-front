extends "res://tests/lib/test_case.gd"
# The first session's clock (lane story; fun rubric A1 level 3, and goal 5):
#   first shot   RUNS scripted first visits, each a new device: the front door, a seeded pause before PLAY (a newcomer
#                finds the one big button), the beginner room, the whole fly-in watched (a newcomer does not know that a
#                key skips it), a seeded reaction, the trigger. The first shot comes FIRST_SHOT_S or less after page
#                load in NEED of RUNS runs.
#   next match   the results of that match: Stay tapped after a seeded pause under 10 s. The next map was read while the
#                results showed; control comes STAY_TO_CONTROL_S or less after the tap and RESULTS_TO_CONTROL_S or less
#                after the results appeared, with no second fly-in.
#   no tap       nobody taps: Home after ArcResults.RESULTS_SECONDS, and no match starts by itself.
# The clock is the game's own: 1/60 s a frame, and for a frame that took over HITCH_S of wall time (a scene load) that
# wall time instead. Each run also carries the cold costs measured once in this process: the engine's start to the
# door's first frame, and the first (uncached) load of the match scene. A headless run cannot measure a download or a
# shader compile: the live smoke measures those on the web build (first frame 1.6 s on localhost).

const DOOR_SCENE := "res://scenes/front/front_door.tscn"
const RUNS := 10
const NEED := 8
const FIRST_SHOT_S := 20.0
const STAY_TO_CONTROL_S := 5.0
const RESULTS_TO_CONTROL_S := 25.0
const HITCH_S := 0.1
const SEED0 := 5200

var clock := 0.0
var _last_ms := 0

func _tick() -> void:
	await physics_frame
	var now := Time.get_ticks_msec()
	var wall := (now - _last_ms) / 1000.0
	_last_ms = now
	clock += wall if wall > HITCH_S else TICK

## Lane finale: a wait only. The results' rows come after the quiet beat (Finale: R + 1 s); two ticks on a tree with
## no finale, as before; at most 8 s
func _to_results() -> void:
	await _tick()
	await _tick()
	var t0 := clock
	while clock - t0 < 8.0:
		var r := main_node.get_node_or_null("ArcResults")
		var o := main_node.get_node_or_null("GameOverScreen") as Control
		var stay = r.get("stay_button") if r else null
		if o and o.visible and stay is Control and (stay as Control).is_visible_in_tree():
			return
		await _tick()

func _wait(seconds: float) -> void:
	var until := clock + seconds
	while clock < until:
		await _tick()

func layer_of(scene: Node) -> Node:
	return scene.get_node_or_null("StoryLayer") if scene else null

func _story() -> Script:
	return load("res://scripts/story/story_layer.gd") if ResourceLoader.exists("res://scripts/story/story_layer.gd") else null

func run() -> void:
	timeout_sec = 900.0
	var page_load_s := Time.get_ticks_msec() / 1000.0 # the engine's start to this suite's first frames: the door could draw
	metric("page_load_s", page_load_s)
	var rng := RandomNumberGenerator.new()
	var times: Array = []
	var flown := 0
	var cold_load_s := 0.0
	var detail: Array = []
	for i in RUNS:
		rng.seed = SEED0 + i
		FrontProfile.use_memory() # a new device
		NetBoot.mode = NetBoot.Mode.OFFLINE
		NetBoot.options.erase("flyin")
		FrontDoor.joined_via = ""
		FrontDoor.room = ""
		if _story():
			_story().set("flown", false) # a new launch
		_last_ms = Time.get_ticks_msec()
		clock = page_load_s
		var routes: Array = []
		var door: Control = load(DOOR_SCENE).instantiate()
		door.set("scene_changer", func(path: String) -> void: routes.append(path))
		root.add_child(door)
		await _tick()
		var think := rng.randf_range(1.5, 4.0)
		await _wait(think)
		(door.get("play_button") as Button).pressed.emit()
		await _tick()
		var via := FrontDoor.joined_via
		door.queue_free()
		if routes.is_empty():
			detail.append("run %d: PLAY did not route" % i)
			continue
		var load0 := Time.get_ticks_msec()
		await boot(SEED0 + i)
		var load_s := (Time.get_ticks_msec() - load0) / 1000.0
		if i == 0:
			cold_load_s = load_s
		_last_ms = Time.get_ticks_msec()
		clock += maxf(load_s, cold_load_s)
		var layer := layer_of(main_node)
		var p := player()
		var shots: Array = []
		p.force_mouse_focus = true # a headless engine cannot capture the cursor (tests/suites/input_player.gd)
		p.current_weapon.shot_fired.connect(func(_blazing: bool) -> void: shots.append(clock))
		var guard := 0
		while layer != null and layer.call("flying") and guard < 600:
			await _tick()
			guard += 1
		var flew: bool = layer != null and layer.get("flew") and not layer.get("fly_skipped") and float(layer.get("fly_seconds")) >= 3.5
		flown += 1 if flew else 0
		await _wait(rng.randf_range(0.4, 1.2))
		Input.action_press("shoot")
		guard = 0
		while shots.is_empty() and guard < 120:
			await _tick()
			guard += 1
		Input.action_release("shoot")
		times.append(shots[0] if not shots.is_empty() else 999.0)
		detail.append("%.1f (door %.1f, load %.1f, via %s%s)" % [times[-1], think, maxf(load_s, cold_load_s), via, "" if flew else ", NO FLIGHT"])
		if i == RUNS - 1:
			await _next_match(rng)
		elif i == RUNS - 2:
			await _no_tap()
		else:
			await unboot()
	var sorted := times.duplicate()
	sorted.sort()
	var in_bar := times.filter(func(t: float) -> bool: return t <= FIRST_SHOT_S).size()
	print("INFO  first shot (s after page load): " + "; ".join(detail))
	metric("first_shot_median_s", percentile(sorted, 0.5) if not sorted.is_empty() else 999.0)
	metric("first_shot_worst_s", sorted[-1] if not sorted.is_empty() else 999.0)
	metric("first_shot_runs_in_bar", in_bar)
	metric("cold_match_load_s", cold_load_s)
	check("first shot: all %d runs came through the door into the beginner room and watched the whole fly-in (%d did)" % [RUNS, flown], times.size() == RUNS and flown == RUNS)
	check("first shot: %d s or less after page load in %d of %d runs or more (%d of %d; median %.1f s, worst %.1f s)" % [FIRST_SHOT_S, NEED, RUNS, in_bar, times.size(),
		percentile(sorted, 0.5) if not sorted.is_empty() else -1.0, sorted[-1] if not sorted.is_empty() else -1.0], times.size() == RUNS and in_bar >= NEED)
	NetBoot.options.erase("flyin")
	FrontDoor.joined_via = ""
	FrontDoor.room = ""
	if _story():
		_story().set("flown", false)

## The match ends; Stay is tapped; the clock runs from the results to control in the next match
func _next_match(rng: RandomNumberGenerator) -> void:
	var old := main_node
	var old_map := str(MapRegistry.active().id)
	var ended_at := clock
	gm.end_match(true)
	await _to_results()
	var results := main_node.get_node_or_null("ArcResults")
	var over := main_node.get_node_or_null("GameOverScreen") as Control
	if not check("next match: the results are up with a Stay button", results != null and over != null and over.visible and results.get("stay_button") != null):
		await unboot()
		return
	var shown_at := clock
	var layer := layer_of(main_node)
	var pause := rng.randf_range(3.0, 8.0)
	await _wait(pause)
	var ready: bool = layer != null and layer.get("next_ready")
	check("next match: the next map was read while the results showed (ready %.1f s after they appeared, before the tap at %.1f s)" % [float(layer.get("next_ready_s")) if layer else -1.0, pause], ready)
	var tapped_at := clock
	(results.get("stay_button") as Button).pressed.emit()
	var guard := 0
	var next: Node = null
	var p: Player = null
	while guard < 900:
		await _tick()
		guard += 1
		next = current_scene
		if next == null or next == old or not is_instance_valid(next) or not next.has_node("GameManager"):
			continue
		var game := next.get_node("GameManager") as GameManager
		p = null
		for unit: BaseCharacter in game.scores:
			if unit is Player:
				p = unit
		var story := layer_of(next)
		if p != null and not paused and not p.health_component.is_dead and game.match_time > 0.0 and not (story != null and story.call("flying")):
			break
	var control_at := clock
	main_node = next
	gm = next.get_node("GameManager") if next and next.has_node("GameManager") else null
	var shots: Array = []
	if p:
		p.force_mouse_focus = true
		p.current_weapon.shot_fired.connect(func(_blazing: bool) -> void: shots.append(clock))
	Input.action_press("shoot")
	guard = 0
	while shots.is_empty() and guard < 60:
		await _tick()
		guard += 1
	Input.action_release("shoot")
	metric("stay_to_control_s", control_at - tapped_at)
	metric("results_to_control_s", control_at - shown_at)
	metric("end_to_control_s", control_at - ended_at)
	print("STORY next match: control %.2f s after the match ended (the finale's beat and rows: results %.2f s after the end)" % [control_at - ended_at, shown_at - ended_at])
	check("next match: one tap on Stay starts a new match on the next map (%s after %s), and the player shoots in it" % [MapRegistry.active().id, old_map],
		p != null and next != old and str(MapRegistry.active().id) != old_map and not shots.is_empty())
	# lane finale (ruling 1c): the 25 s bar counts from the match's end, so the quiet beat and the later rows count too
	check("next match: control %.2f s after the tap on Stay (the bar: %.0f s) and %.1f s after the match ended (the bar: %.0f s; the results came %.1f s after the end, the tap %.1f s after them)" % [control_at - tapped_at,
		STAY_TO_CONTROL_S, control_at - ended_at, RESULTS_TO_CONTROL_S, shown_at - ended_at, pause], p != null and control_at - tapped_at <= STAY_TO_CONTROL_S and control_at - ended_at <= RESULTS_TO_CONTROL_S)
	var story2 := layer_of(next)
	check("next match: no second fly-in in the same launch", story2 != null and not story2.get("flew"))
	MapRegistry.select(StringName(old_map))
	await unboot()

## Nobody taps: Home after the results' own clock, and nothing starts
func _no_tap() -> void:
	var old := main_node
	gm.end_match(true)
	await _to_results()
	var results := main_node.get_node_or_null("ArcResults")
	if results == null:
		check("no tap: the results", false, "no ArcResults")
		await unboot()
		return
	var shown_at := clock
	var guard := 0
	while not results.get("went_home") and guard < 60 * 20:
		await _tick()
		guard += 1
	var home: Control = results.get("home")
	check("no tap: Home after %.1f s (the results' clock is %d s), the same scene behind it, and no match started by itself" % [clock - shown_at, ArcResults.RESULTS_SECONDS],
		results.get("went_home") and home != null and home.visible and current_scene == old and gm.is_game_over and clock - shown_at >= ArcResults.RESULTS_SECONDS - 0.5
		and clock - shown_at <= ArcResults.RESULTS_SECONDS + 3.0)
	await unboot()
