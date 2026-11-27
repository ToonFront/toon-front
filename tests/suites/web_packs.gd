extends "res://tests/lib/test_case.gd"
# Feature webload (2026-11-23): the web build loads in packs. BOOT (index.pck) holds what the first frame, the front door,
# the loading screen and the menus need; a MATCH pack holds what every match needs; a pack a map holds what only that
# map uses. Before a match the loading screen downloads the packs it still lacks (scripts/front/match_loader.gd).
#   1. the split (scripts/front/pack_plan.gd + tools/web/packs.json): every file a match on a map can load sits in
#      boot, match or that map's pack, exhaustive over every map; no pack holds a file twice; boot holds no map-only
#      file; each map pack holds its scene
#   2. the loader and the loading screen with a fake downloader: progress from bytes, the match only after the last
#      pack, a failure shows a message and RETRY and never starts the match, a pack already here loads at once
#   3. off outside the web: desktop and every suite load everything from the one project
#   4. the guard in main.gd: a match whose map pack is missing goes to the loading screen and Main never enters the tree
#   5. a real pack (PCKPacker) mounts and its resource resolves by its normal res:// path
#   6. a background pack (the commander voices): the match starts before it lands, and a clip from it then plays
#   7. click to start: when the loading screen ends and the browser refused the pointer lock, a layer asks for a click;
#      the match does not wait for it, and one click captures the mouse and closes it (web with a mouse only)
#   8. a Main freed off the tree (the guard's case) leaks nothing at exit even without MatchLoader._free_strays: each
#      script frees its own parentless member-held nodes (a child process: `-- probe=free_main`)

const PLAN_SCRIPT := "res://scripts/front/pack_plan.gd"
const LOADER_SCRIPT := "res://scripts/front/match_loader.gd"
const SCREEN_SCRIPT := "res://scripts/front/loading_screen.gd"
const LOADING_SCENE := "res://scenes/loading.tscn"
const VOICE_CLIP := "res://assets/audio/commander/test/%d.ogg"
const CLICK_SCRIPT := "res://scripts/front/click_to_start.gd"

## A downloader the test drives: each poll adds `rate` bytes; `fail_at` > 0 fails a pack once it has that many bytes
class FakeFetch extends RefCounted:
	var log: Array = []
	var rate := 100
	var fail_on := "" # a file name part: that pack fails
	var fail_code := 503
	var stall := false
	var payloads := {} # a file name part -> a real file the "download" writes instead of a fake one
	var slow_on := "" # a file name part: that pack comes at slow_rate bytes a poll
	var slow_rate := 1
	var _bytes := 0
	var _total := 0
	var _url := ""
	func start(url: String, to: String, bytes: int) -> void:
		log.append(url)
		_url = url
		_total = bytes
		_bytes = 0
		for part in payloads:
			if url.contains(part):
				DirAccess.copy_absolute(payloads[part], to)
				return
		var f := FileAccess.open(to, FileAccess.WRITE) # the file the loader mounts
		f.store_string("fake")
		f.close()
	func poll() -> Dictionary:
		if fail_on != "" and _url.contains(fail_on) and _bytes >= _total / 2:
			return {"state": "failed", "bytes": _bytes, "message": "HTTP %d" % fail_code, "code": fail_code}
		if not stall:
			_bytes = mini(_total, _bytes + (slow_rate if slow_on != "" and _url.contains(slow_on) else rate))
		return {"state": "done" if _bytes >= _total else "running", "bytes": _bytes, "message": ""}
	func cancel() -> void:
		pass

func run() -> void:
	if arg("probe", "") == "free_main":
		await _free_main_probe()
		return
	_split_checks()
	_vram_check()
	var loader: Script = load(LOADER_SCRIPT) if ResourceLoader.exists(LOADER_SCRIPT) else null
	if not check("the web pack loader exists (%s)" % LOADER_SCRIPT, loader != null):
		return
	var screen_ok := check("the loading screen exists (%s, %s)" % [LOADING_SCENE, SCREEN_SCRIPT],
		ResourceLoader.exists(LOADING_SCENE) and ResourceLoader.exists(SCREEN_SCRIPT))
	_off_outside_web(loader)
	_real_mount(loader)
	if screen_ok:
		await _screen_checks(loader)
		await _guard_check(loader)
		await _background_check(loader)
		await _click_check(loader)
	_free_main_check()
	_reset(loader)
	for f in ["probe.tres", "probe.pck", "voices.pck", "voice_0.ogg.import", "voice_1.ogg.import", "voice_2.ogg.import"]:
		DirAccess.remove_absolute(_scratch() + f)
	DirAccess.remove_absolute(_scratch() + "packs")
	DirAccess.remove_absolute(_scratch())

# ---- 0. no VRAM texture without ETC2 (feature webbudget, 2026-11-24) ------------------------------------------------
# Godot 4.3 on WebGL2 loads a texture's path.<feature> only where the GPU has that format (s3tc needs
# WEBGL_compressed_texture_s3tc); with no path the texture fails to load (ERR_FILE_CORRUPT), it is not decompressed.
# The web export ships S3TC only while for_mobile=false, so a VRAM-compressed texture (compress/mode=2, which an editor
# session sets by itself through detect_3d) would be blank on an ARM Chromebook. The web build is WebP/PNG only.

func _vram_check() -> void:
	var presets := ConfigFile.new()
	var read := presets.load("res://export_presets.cfg") == OK
	var for_mobile := false
	for section in presets.get_sections():
		if section.ends_with(".options") and presets.get_value(section.trim_suffix(".options"), "platform", "") == "Web":
			for_mobile = presets.get_value(section, "vram_texture_compression/for_mobile", false)
	var textures := 0
	var vram: Array[String] = []
	var dirs: Array[String] = ["res://assets", "res://scenes", "res://data"]
	while not dirs.is_empty():
		var dir: String = dirs.pop_back()
		for sub in DirAccess.get_directories_at(dir):
			dirs.append(dir.path_join(sub))
		for f in DirAccess.get_files_at(dir):
			if not f.ends_with(".import"):
				continue
			var text := FileAccess.get_file_as_string(dir.path_join(f))
			if text.contains('importer="texture"'):
				textures += 1
				if text.contains("\ncompress/mode=2\n"):
					vram.append(dir.path_join(f))
	check("no texture is VRAM-compressed while the web export ships no ETC2 (export_presets read: %s, for_mobile %s; %d texture imports, VRAM: %d)" % [read, for_mobile, textures, vram.size()],
		read and textures > 0 and (for_mobile or vram.is_empty()), ", ".join(vram))

# ---- 1. the split --------------------------------------------------------------------------------

func _split_checks() -> void:
	var plan: RefCounted = load(PLAN_SCRIPT).make() if ResourceLoader.exists(PLAN_SCRIPT) else null
	if not check("the web build has a pack plan (%s and tools/web/packs.json)" % PLAN_SCRIPT, plan != null and plan.rules.size() > 0,
		"today the export makes one index.pck with every file"):
		return
	check("the pack rules name only files the export ships (%d problems)" % plan.problems.size(), plan.problems.is_empty(),
		"; ".join(plan.problems.slice(0, 4)))
	check("every file the export ships has exactly one pack (%d files, %d placed)" % [plan.files.size(), plan.pack_of.size()],
		plan.files.size() == plan.pack_of.size() and plan.files.size() > 100)
	check("boot holds the front door and the loading screen; the match pack holds main.tscn",
		plan.pack_of.get(FrontConfig.DOOR_SCENE) == "boot" and plan.pack_of.get(LOADING_SCENE) == "boot"
		and plan.pack_of.get(MAIN_SCENE) == "match", "%s %s %s" % [plan.pack_of.get(FrontConfig.DOOR_SCENE), plan.pack_of.get(LOADING_SCENE), plan.pack_of.get(MAIN_SCENE)])
	var runtime := _runtime_paths()
	var match_need := _walk([MAIN_SCENE] + runtime)
	var only: Dictionary = plan.map_only()
	var in_boot: Array = only.keys().filter(func(f: String) -> bool: return plan.boot.has(f))
	check("the boot pack holds no file only one map uses (%d map-only files)" % only.size(), in_boot.is_empty() and only.size() > 0,
		" ".join(in_boot.slice(0, 4)))
	var map_ids := MapRegistry.all_ids()
	var with_pack := 0
	for id in map_ids:
		var def := MapRegistry.get_def(id)
		var own := "map_" + String(id)
		var need := _walk([def.scene])
		need.merge(match_need)
		var wrong: Array = []
		for f: String in need:
			var pack: String = plan.pack_of.get(f, "")
			if pack != "" and pack != "boot" and pack != "match" and pack != own:
				wrong.append("%s in %s" % [f, pack])
		check("a match on %s finds every file it can load (%d: the map scene with all it loads, main.tscn, skins, hero rides, wildlife, weapons) in boot, match or %s"
			% [id, need.size(), own], wrong.is_empty() and need.size() > 50, " ".join(wrong.slice(0, 4)))
		if plan.pack_of.get(def.scene) == own:
			with_pack += 1
	check("each map's scene sits in its own pack (%d of %d maps)" % [with_pack, map_ids.size()], with_pack == map_ids.size())
	var shared: Array = runtime.filter(func(f: String) -> bool: return str(plan.pack_of.get(f, "")).begins_with("map_"))
	check("no file the code names at run time (%d) sits in a map pack" % runtime.size(), shared.is_empty() and runtime.size() > 10,
		" ".join(shared.slice(0, 4)))
	var extras: Dictionary = plan.rules.get("extra_packs", {})
	var waits: Array = plan.map_packs.keys().filter(func(id: String) -> bool: return plan.map_packs[id].has("voices"))
	var voice_files: Array = plan.pack_of.keys().filter(func(f: String) -> bool: return plan._extra_pack(f, extras) == "voices")
	var astray: Array = voice_files.filter(func(f: String) -> bool: return plan.pack_of[f] != "voices")
	check("the commander voices are a background pack: no match waits for it, a voice line goes in it (%d voice files today)" % voice_files.size(),
		plan.background.has("voices") and waits.is_empty() and astray.is_empty()
		and plan._extra_pack(VOICE_CLIP % 0, extras) == "voices", " ".join(astray.slice(0, 4)))

## The files code loads by a path it builds at run time: skins and what they name, hero rides, wildlife, weapons data
func _runtime_paths() -> Array:
	var out: Array = []
	for path in CharacterVisual.SKIN_PATHS:
		out.append(path)
		var skin := load(path)
		for prop in skin.get_property_list():
			var v: Variant = skin.get(prop.name)
			for s in ((v as Dictionary).values() if v is Dictionary else [v]):
				if s is String and (s as String).begins_with("res://"):
					out.append(s)
	for kind in Wildlife.COUNTS:
		var model := Wildlife.MODEL_PATH % [kind, kind]
		if ResourceLoader.exists(model):
			out.append(model)
	for dir in [HeroRide.DIR, MuleCart.MODELS, RoleCombat.WEAPONS_DIR]:
		out.append_array(_files_under(dir))
	return out.filter(func(p: String) -> bool: return ResourceLoader.exists(p))

func _files_under(dir: String) -> Array:
	var out: Array = []
	var da := DirAccess.open(dir)
	if da == null:
		return out
	for sub in da.get_directories():
		out.append_array(_files_under(dir.path_join(sub)))
	for f in da.get_files():
		if not f.ends_with(".import"):
			out.append(dir.path_join(f))
	return out

## Every file these load, walked on its own (not the plan's graph): a resource's dependencies, a script's preloads
func _walk(roots: Array) -> Dictionary:
	var seen := {}
	var todo: Array = roots.duplicate()
	var re := RegEx.create_from_string("(?:preload\\(|^extends )\\s*\"(res://[^\"]+)\"")
	while not todo.is_empty():
		var f: String = todo.pop_back()
		if seen.has(f) or not ResourceLoader.exists(f):
			continue
		seen[f] = true
		if f.get_extension() == "gd":
			for m in re.search_all(FileAccess.get_file_as_string(f)):
				todo.append(m.get_string(1))
		else:
			for entry in ResourceLoader.get_dependencies(f):
				var at := String(entry).rfind("res://")
				if at >= 0:
					todo.append(String(entry).substr(at).get_slice("::", 0))
	return seen

# ---- 2. the loader and the loading screen ---------------------------------------------------------

func _manifest() -> Dictionary:
	var maps := {}
	for id in MapRegistry.all_ids():
		maps[String(id)] = ["match", "map_" + String(id)]
	var packs := {"match": {"file": "packs/match.aaaa1111.pck", "bytes": 1000}}
	for id in MapRegistry.all_ids():
		packs["map_" + String(id)] = {"file": "packs/map_%s.bbbb2222.pck" % id, "bytes": 500}
	return {"format": 1, "packs": packs, "maps": maps}

func _arm(loader: Script, fetch: FakeFetch, mounts: Array) -> void:
	loader.set("cache_dir_override", _scratch() + "packs/")
	loader.set("enabled_override", 1)
	loader.set("manifest_override", _manifest())
	loader.set("mounted", {})
	loader.set("fetch_override", func(_parent: Node) -> RefCounted: return fetch)
	loader.set("mount_override", func(path: String, _probe: String) -> bool:
		mounts.append(path)
		return true)
	loader.call("clear_cache")

func _reset(loader: Script) -> void:
	loader.set("enabled_override", -1)
	loader.set("manifest_override", null)
	loader.set("fetch_override", Callable())
	loader.set("mount_override", Callable())
	loader.set("update_override", Callable())
	loader.set("mounted", {})
	loader.call("reset_background")
	loader.set("cache_dir_override", _scratch() + "packs/")
	loader.call("clear_cache")
	loader.set("cache_dir_override", "")

## This run's own folder in user:// (two runs of the suite at once never share files)
func _scratch() -> String:
	return "user://web_packs_test_%d/" % OS.get_process_id()

func _open_screen(changes: Array) -> Control:
	var screen := (load(LOADING_SCENE) as PackedScene).instantiate() as Control
	screen.set("scene_changer", func(path: String) -> void: changes.append(path))
	root.add_child(screen)
	return screen

func _screen_checks(loader: Script) -> void:
	var map_def := MapRegistry.active()
	# a clean download: two packs, 100 bytes a frame
	var fetch := FakeFetch.new()
	var mounts: Array = []
	var changes: Array = []
	_arm(loader, fetch, mounts)
	var screen := _open_screen(changes)
	var bar := screen.get("bar") as ProgressBar
	var values: Array = []
	var changed_with := -1
	for i in 120:
		await frames(1)
		values.append(bar.value / maxf(bar.max_value, 1.0))
		if not changes.is_empty() and changed_with < 0:
			changed_with = mounts.size()
	var rising := true
	for i in range(1, values.size()):
		rising = rising and values[i] >= values[i - 1]
	check("the loading screen names the map (%s)" % map_def.display_name,
		str((screen.get("map_label") as Label).text).containsn(map_def.display_name))
	check("its bar rises from real bytes to full (%.2f -> %.2f, never down; %d of 1500 bytes)" % [values[0], values[-1], int(bar.value)],
		rising and values[0] < 0.2 and is_equal_approx(values[-1], 1.0))
	check("the match starts once, and only after its last pack is mounted (%d changes, %d of 2 packs mounted then)" % [changes.size(), changed_with],
		changes == [FrontConfig.MAIN_SCENE] and changed_with == 2, str(fetch.log))
	var tip_label := screen.get("tip_label") as Label
	var first_tip := tip_label.text
	await frames(int(float(screen.get("TIP_SECONDS")) * 60.0) + 10)
	check("a tip line shows and turns over (\"%s\" -> \"%s\")" % [first_tip, tip_label.text], first_tip != "" and tip_label.text != first_tip)
	var tips: Array = screen.get("TIPS")
	var long_tips: Array = tips.filter(func(t: String) -> bool: return t.length() > 72 or t.containsn("player"))
	check("%d tips, each at most 72 characters and naming no player" % tips.size(), tips.size() >= 4 and long_tips.is_empty(), str(long_tips))
	screen.queue_free()
	await frames(2)
	# the same session again: both packs are mounted, nothing is fetched, the match starts at once
	fetch.log.clear()
	changes.clear()
	screen = _open_screen(changes)
	await frames(3)
	check("packs mounted earlier this session load at once: no download, the match starts within 3 frames (%d fetches)" % fetch.log.size(),
		fetch.log.is_empty() and changes == [FrontConfig.MAIN_SCENE])
	screen.queue_free()
	await frames(2)
	# a pack the browser kept in user://packs from an earlier visit: mounted without a download
	loader.set("mounted", {})
	mounts.clear()
	changes.clear()
	var cached := _manifest()
	for name in cached.packs:
		var f := FileAccess.open(str(loader.call("cache_path", cached.packs[name].file)), FileAccess.WRITE)
		f.store_string("cached")
		f.close()
	screen = _open_screen(changes)
	await frames(3)
	check("packs kept from an earlier visit mount without a download (%d fetches, %d mounts)" % [fetch.log.size(), mounts.size()],
		fetch.log.is_empty() and mounts.size() == 2 and changes == [FrontConfig.MAIN_SCENE])
	screen.queue_free()
	await frames(2)
	# a failed download: a plain message and RETRY, and no match
	fetch = FakeFetch.new()
	fetch.fail_on = "map_"
	mounts.clear()
	changes.clear()
	_arm(loader, fetch, mounts)
	var updates: Array = []
	loader.set("update_override", func() -> void: updates.append(true))
	screen = _open_screen(changes)
	await frames(90)
	var retry := screen.get("retry_button") as Button
	var message := screen.get("message_label") as Label
	check("a failed download shows a plain message and RETRY (\"%s\") and does not start the match (%d changes, %d reloads)" % [message.text, changes.size(), updates.size()],
		retry.visible and message.visible and message.text != "" and changes.is_empty() and updates.is_empty())
	fetch.fail_on = ""
	retry.pressed.emit()
	await frames(60)
	check("RETRY downloads what is missing and starts the match (%d changes; fetches %s)" % [changes.size(), str(fetch.log)],
		changes == [FrontConfig.MAIN_SCENE] and not retry.visible)
	screen.queue_free()
	await frames(2)
	# a download that stops: after the stall time it fails like any other failure, never a hang
	fetch = FakeFetch.new()
	fetch.stall = true
	changes.clear()
	_arm(loader, fetch, mounts)
	screen = _open_screen(changes)
	var stall_s := float(loader.get("STALL_SECONDS"))
	await frames(int(stall_s * 60.0) + 30)
	retry = screen.get("retry_button") as Button
	check("a download that stops for %.0f s fails with RETRY instead of hanging (%d changes)" % [stall_s, changes.size()],
		retry.visible and changes.is_empty() and stall_s > 0.0 and stall_s <= 30.0)
	screen.queue_free()
	await frames(2)
	# a pack the server no longer has (HTTP 404): the service worker served an older build's page; it loads the new one
	fetch = FakeFetch.new()
	fetch.fail_on = "map_"
	fetch.fail_code = 404
	changes.clear()
	_arm(loader, fetch, mounts)
	updates.clear()
	loader.set("update_override", func() -> void: updates.append(true))
	screen = _open_screen(changes)
	await frames(90)
	message = screen.get("message_label") as Label
	check("a pack gone from the server (HTTP 404) loads the new build once (\"%s\", %d reloads, %d changes)" % [message.text, updates.size(), changes.size()],
		updates.size() == 1 and message.text.containsn("new version") and changes.is_empty())
	screen.queue_free()
	await frames(2)

# ---- 3. off outside the web ----------------------------------------------------------------------

func _off_outside_web(loader: Script) -> void:
	_reset(loader)
	var map_id := MapRegistry.active().id
	check("off outside the web: no pack is missing and the door goes straight to main.tscn (enabled %s, missing %s)"
		% [loader.call("enabled"), loader.call("missing", map_id)],
		not loader.call("enabled") and (loader.call("missing", map_id) as Array).is_empty()
		and loader.call("route", MAIN_SCENE) == MAIN_SCENE)

# ---- 4. the guard in main.gd ---------------------------------------------------------------------

func _guard_check(loader: Script) -> void:
	var fetch := FakeFetch.new()
	fetch.stall = true
	var mounts: Array = []
	_arm(loader, fetch, mounts)
	loader.set("mounted", {"match": true}) # main.tscn is here; the map's pack is not
	var managers := [0]
	var count := func(n: Node) -> void:
		if n is GameManager or n is MapRoot:
			managers[0] += 1
	var old := Node3D.new() # the match that was playing: Play Again and a server's map change reload it
	old.name = "OldMatch"
	root.add_child(old)
	current_scene = old
	node_added.connect(count)
	change_scene_to_file(MAIN_SCENE)
	await frames(10)
	node_added.disconnect(count)
	var now := current_scene
	check("a match whose map pack is missing goes to the loading screen (%s), and Main, its GameManager and its map never enter the tree (%d did)"
		% [now.get_script().resource_path if now and now.get_script() else str(now), managers[0]],
		now != null and now.get_script() == load(SCREEN_SCRIPT) and managers[0] == 0)
	check("the match it replaced is freed, not left out of the tree (%s)" % ("freed" if not is_instance_valid(old) else "still alive"),
		not is_instance_valid(old))
	if is_instance_valid(old):
		old.free()
	unload_current_scene()
	await frames(2)

# ---- 5. a real pack ------------------------------------------------------------------------------

func _real_mount(loader: Script) -> void:
	_reset(loader)
	var dir := _scratch()
	DirAccess.make_dir_recursive_absolute(dir)
	var res := Resource.new()
	res.resource_name = "web pack probe"
	ResourceSaver.save(res, dir + "probe.tres")
	var pck := PCKPacker.new()
	pck.pck_start(dir + "probe.pck")
	pck.add_file("res://web_packs_probe/probe.tres", dir + "probe.tres")
	pck.flush()
	var probe := "res://web_packs_probe/probe.tres"
	var before := ResourceLoader.exists(probe)
	var ok: bool = loader.call("mount", dir + "probe.pck", probe)
	var loaded := load(probe) if ResourceLoader.exists(probe) else null
	check("a downloaded pack mounts and its file resolves by its normal res:// path (before %s, mount %s, loaded \"%s\")"
		% [before, ok, loaded.resource_name if loaded else ""], not before and ok and loaded != null and loaded.resource_name == "web pack probe")

# ---- 6. the background pack ----------------------------------------------------------------------

## A real "voices" pack: three copies of an imported sound (jump.ogg) under the commander folder, laid out the way the
## export lays out an imported file (its .import remap, and the file that names under .godot/imported/)
func _voices_pack(dir: String) -> String:
	var source := ConfigFile.new()
	source.load("res://assets/audio/jump.ogg.import")
	var imported: String = source.get_value("remap", "path", "")
	var pck := PCKPacker.new()
	pck.pck_start(dir + "voices.pck")
	for n in 3:
		var dest := "res://.godot/imported/web_packs_voice_%d.oggvorbisstr" % n
		var remap := ConfigFile.new()
		remap.set_value("remap", "importer", "oggvorbisstr")
		remap.set_value("remap", "type", "AudioStreamOggVorbis")
		remap.set_value("remap", "path", dest)
		remap.save(dir + "voice_%d.ogg.import" % n)
		pck.add_file((VOICE_CLIP % n) + ".import", dir + "voice_%d.ogg.import" % n)
		pck.add_file(dest, ProjectSettings.globalize_path(imported))
	pck.flush()
	return dir + "voices.pck"

func _background_check(loader: Script) -> void:
	var dir := _scratch()
	DirAccess.make_dir_recursive_absolute(dir)
	var voices_pck := _voices_pack(dir)
	var voices_bytes := FileAccess.get_file_as_bytes(voices_pck).size()
	var log: Array = []
	var mounts: Array = []
	_arm(loader, FakeFetch.new(), mounts)
	var m := _manifest()
	m.packs["voices"] = {"file": "packs/voices.cccc3333.pck", "bytes": voices_bytes, "probe": VOICE_CLIP % 0, "background": true}
	m["background"] = ["voices"]
	loader.set("manifest_override", m)
	loader.set("fetch_override", func(_parent: Node) -> RefCounted:
		var f := FakeFetch.new()
		f.log = log
		f.payloads = {"voices": voices_pck}
		f.slow_on = "voices" # about 2 s of frames: far slower than the match's packs
		f.slow_rate = maxi(1, voices_bytes / 120)
		return f)
	loader.set("mount_override", func(path: String, probe: String) -> bool:
		mounts.append(path)
		return ProjectSettings.load_resource_pack(path, true) and ResourceLoader.exists(probe) if path.contains("voices") else true)
	var before := ResourceLoader.exists(VOICE_CLIP % 1)
	var changes: Array = []
	var screen := _open_screen(changes)
	var changed_at := -1
	var voices_at := -1
	var under_root := false
	for i in 600:
		await frames(1)
		if changed_at < 0 and not changes.is_empty():
			changed_at = i
			screen.queue_free() # the scene changes: the voices download outlives the loading screen
		var node: Variant = loader.get("background_node")
		if is_instance_valid(node) and (node as Node).get_parent() == root:
			under_root = true
		if (loader.get("mounted") as Dictionary).has("voices"):
			voices_at = i
			break
	check("the match never waits for the voices pack: it starts (frame %d) before the voices mount (frame %d), fetched from a node under the root"
		% [changed_at, voices_at], changes == [FrontConfig.MAIN_SCENE] and changed_at >= 0 and voices_at > changed_at and under_root, str(log))
	var clip: Variant = load(VOICE_CLIP % 1) if ResourceLoader.exists(VOICE_CLIP % 1) else null
	var player := AudioStreamPlayer.new()
	root.add_child(player)
	player.stream = clip
	player.play()
	await frames(3)
	check("once the voices land, a clip resolves by its res:// path, loads as AudioStreamOggVorbis and plays (before %s, after %s, playing %s)"
		% [before, clip, player.playing], not before and clip is AudioStreamOggVorbis and player.playing)
	# the audio thread lets a playback go on its own clock: frames here do not wait for real time, so give it some,
	# or the clip is still in use at exit
	player.stop()
	player.queue_free()
	await frames(2)
	OS.delay_msec(200)
	await frames(2)
	check("the background run ends once its packs are in, and a second start fetches nothing (%d fetches)" % log.size(),
		loader.get("background_node") == null and _second_start_quiet(loader), str(log))

func _second_start_quiet(loader: Script) -> bool:
	loader.call("start_background")
	return loader.get("background_node") == null and (loader.call("background_missing") as Array).is_empty()

# ---- 7. click to start ---------------------------------------------------------------------------

func _click_layer() -> Node:
	return root.get_node_or_null("ClickToStart")

## Opens the loading screen (its packs already mounted or a clean fetch) and waits until it asks for the match
func _screen_to_match(loader: Script) -> Array:
	var changes: Array = []
	_arm(loader, FakeFetch.new(), [])
	var screen := _open_screen(changes)
	for i in 120:
		await frames(1)
		if not changes.is_empty():
			break
	screen.queue_free()
	await frames(2)
	return changes

func _click_check(loader: Script) -> void:
	var click: Script = load(CLICK_SCRIPT) if ResourceLoader.exists(CLICK_SCRIPT) else null
	var grace := int(float(click.get("GRACE_SECONDS")) * 60.0) if click else 24
	var seam := func(web: int, touch: int, captured: int) -> void:
		if click:
			click.set("web_override", web)
			click.set("touch_override", touch)
			click.set("captured_override", captured)
	# the web with a mouse, the lock refused (Chrome: the PLAY click is more than ~5 s old once the packs are in)
	seam.call(1, 0, 0)
	var changes: Array = await _screen_to_match(loader)
	var asked := changes.duplicate()
	await frames(grace + 6)
	var layer := _click_layer()
	var had_layer := layer != null # (once freed, the node compares equal to null: keep the answer)
	var shown := had_layer and (layer as CanvasLayer).visible
	check("the loading screen ends with the pointer lock refused: CLICK TO START shows (%s), and the match was asked for at once, not after a click (%s)"
		% ["shown" if shown else "none", str(asked)], shown and asked == [FrontConfig.MAIN_SCENE])
	if had_layer:
		paused = true
		await frames(2)
		var hidden_paused := not (layer as CanvasLayer).visible
		paused = false
		await frames(2)
		check("it hides while the game is paused (the pause menu's own click takes the lock) and comes back after",
			hidden_paused and (layer as CanvasLayer).visible)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = Vector2(640.0, 360.0)
	press.pressed = true
	Input.parse_input_event(press)
	await frames(2)
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	Input.parse_input_event(release)
	await frames(2)
	var captured: int = click.get("captured_override") if click else -1
	check("one click captures the mouse and closes the layer (captured %d, layer %s)" % [captured, "gone" if _click_layer() == null else "still there"],
		had_layer and captured == 1 and _click_layer() == null)
	# the lock was granted (the packs were here, the PLAY click is fresh): the layer never shows and goes by itself
	seam.call(1, 0, 1)
	await _screen_to_match(loader)
	var seen := false
	for i in grace + 6:
		await frames(1)
		seen = seen or (_click_layer() != null and (_click_layer() as CanvasLayer).visible)
	check("a granted lock: the layer never shows and is gone (%s)" % ("seen" if seen else "never seen"), not seen and _click_layer() == null)
	# desktop, and a touch screen on the web (no pointer to lock, as player.gd decides): no layer at all
	for platform: Array in [[0, 0, "desktop"], [1, 1, "touch on the web"]]:
		seam.call(platform[0], platform[1], 0)
		await _screen_to_match(loader)
		await frames(grace + 6)
		check("%s: no click-to-start layer" % platform[2], _click_layer() == null)
		if _click_layer():
			_click_layer().free()
	seam.call(-1, -1, -1)

# ---- 8. a Main freed off the tree ----------------------------------------------------------------

## The child process: make a Main and free it off the tree, as the guard drops it, but WITHOUT _free_strays
func _free_main_probe() -> void:
	var before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var main := (load(MAIN_SCENE) as PackedScene).instantiate()
	var held: Array = []
	_held_strays(main, main, held)
	main.free()
	await frames(2)
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) - before)
	print("PROBE free_main orphans=%d held=%s" % [orphans, ",".join(held)])

## The parentless nodes a script holds in a member (what MatchLoader._free_strays would free): script:member
func _held_strays(node: Node, top: Node, into: Array) -> void:
	for child in node.get_children(true):
		_held_strays(child, top, into)
	for prop in node.get_property_list():
		if prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			var value: Variant = node.get(prop.name)
			if value is Node and is_instance_valid(value) and value != top and (value as Node).get_parent() == null:
				into.append("%s:%s" % [node.get_script().resource_path.get_file() if node.get_script() else String(node.name), prop.name])

func _free_main_check() -> void:
	var out: Array = []
	OS.execute(OS.get_executable_path(), ["--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://tests/suites/web_packs.gd", "--", "probe=free_main"], out, true)
	var probe := ""
	var leaks: Array = []
	for line in str(out[0] if out.size() > 0 else "").split("\n"):
		if line.begins_with("PROBE free_main"):
			probe = line
		elif line.contains("leaked at exit"):
			leaks.append(line.strip_edges())
	check("a Main freed off the tree without MatchLoader._free_strays leaks nothing: 0 orphan nodes, no 'leaked at exit' line (%s; %d leak lines)"
		% [probe.trim_prefix("PROBE free_main "), leaks.size()], probe.contains("orphans=0 ") and leaks.is_empty(), "\n".join(leaks))
