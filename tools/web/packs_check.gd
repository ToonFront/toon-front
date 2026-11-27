extends SceneTree
# The split web build, run headless before it ships (feature webload, 2026-11-23). tools/web_build.sh runs
#   godot --headless --main-pack build_web/index.pck --script <abs>/tools/web/packs_check.gd -- dir=<abs build_web> cache=<abs dir> [phone=1]
# phone=1: as a phone, from the packs' half-texture twins (DeviceClass.pack_variant)
# 1. the boot pack alone: the manifest, the door and the loading screen load; no content pack's probe is there yet
# 2. each map of the manifest in turn: MatchLoader mounts the packs it needs from build_web/packs (a file copy in place
#    of the download), every probe resolves, and a match on that map runs FRAMES frames with its map in it
# Prints PASS / FAIL lines; exit 0 = all passed. The shell also fails on an error line in the log (a file no pack has).

const FRAMES := 120
const WAIT_FRAMES := 600

var dir := ""
var fails := 0

## The download, as a copy from build_web/packs
class FileFetch extends RefCounted:
	var from_dir := ""
	var _state := "running"
	var _bytes := 0
	var _message := ""

	func start(url: String, to: String, bytes: int) -> void:
		var data := FileAccess.get_file_as_bytes(from_dir.path_join(url.get_file()))
		var out := FileAccess.open(to, FileAccess.WRITE)
		if out == null:
			_state = "failed"
			_message = "cannot write " + to
			return
		out.store_buffer(data)
		out.close()
		_bytes = data.size()
		_state = "done" if data.size() == bytes else "failed"
		_message = "%s: %d bytes, the manifest says %d" % [url.get_file(), data.size(), bytes]

	func poll() -> Dictionary:
		return {"state": _state, "bytes": _bytes, "message": _message}

	func cancel() -> void:
		pass

func _initialize() -> void:
	var cache := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("dir="):
			dir = a.substr(4)
		elif a.begins_with("cache="):
			cache = a.substr(6)
		elif a == "phone=1": # as a phone: the half-texture twins (DeviceClass.pack_variant)
			DeviceClass.phone_packs_override = 1
	_run.call_deferred(cache)

func check(label: String, ok: bool, detail: String = "") -> void:
	print("%s  %s%s" % ["PASS" if ok else "FAIL", label, "   [%s]" % detail if detail != "" else ""])
	if not ok:
		fails += 1

func _run(cache: String) -> void:
	var manifest := MatchLoader.manifest()
	check("the boot pack carries the manifest (%d content packs)" % manifest.get("packs", {}).size(), manifest.get("packs", {}).size() >= 2)
	check("the boot pack alone loads the door and the loading screen",
		load(FrontConfig.DOOR_SCENE) != null and load(MatchLoader.LOADING_SCENE) != null)
	var before: Array = []
	for name in manifest.get("packs", {}):
		var probe := str(manifest.packs[name].get("probe", ""))
		if probe == "" or ResourceLoader.exists(probe):
			before.append("%s (%s)" % [name, probe])
	check("no content pack's probe is there before it is mounted, and each pack has one", before.is_empty(), " ".join(before))
	DirAccess.make_dir_recursive_absolute(cache)
	MatchLoader.cache_dir_override = cache.path_join("")
	MatchLoader.clear_cache()
	MatchLoader.enabled_override = 1
	MatchLoader.fetch_override = func(_parent: Node) -> RefCounted:
		var f := FileFetch.new()
		f.from_dir = dir.path_join("packs")
		return f
	for id in manifest.get("maps", {}):
		await _map(StringName(id), manifest)
	# the last match's music and sounds: the audio thread drops a freed player's playback on its own clock, so give it
	# real time, or its streams are "still in use at exit" (seen once in the build log, not in a --verbose run)
	OS.delay_msec(250)
	for i in 2:
		await process_frame
	if DeviceClass.phone_packs_override == 1:
		var twins: Array = manifest.get("packs", {}).keys().filter(func(n: String) -> bool: return manifest.packs[n].has("phone"))
		var wrong: Array = twins.filter(func(n: String) -> bool:
			return not FileAccess.file_exists(MatchLoader.cache_path(str(manifest.packs[n].phone.file))) \
				or FileAccess.file_exists(MatchLoader.cache_path(str(manifest.packs[n].file))))
		check("as a phone, each pack with a phone twin came as its twin (%s)" % ", ".join(twins), not twins.is_empty() and wrong.is_empty(), " ".join(wrong))
	MatchLoader.clear_cache()
	# A static Callable that still holds a lambda of this script at exit crashes Godot 4.3 ("double free or
	# corruption", rc 134; repro: set MatchLoader.fetch_override to a lambda that reads a member, quit). Clear them.
	MatchLoader.fetch_override = Callable()
	MatchLoader.mount_override = Callable()
	MatchLoader.update_override = Callable()
	MatchLoader.reset_background()
	print("packs_check: %s" % ("all passed" if fails == 0 else "%d failed" % fails))
	quit(1 if fails > 0 else 0)

func _map(id: StringName, manifest: Dictionary) -> void:
	var loader := MatchLoader.new()
	root.add_child(loader)
	var state := [""]
	loader.finished.connect(func() -> void: state[0] = "finished")
	loader.failed.connect(func(m: String) -> void: state[0] = m)
	loader.start(id)
	for i in WAIT_FRAMES:
		if state[0] != "":
			break
		await process_frame
	loader.queue_free()
	var need: Array = manifest.maps[String(id)]
	var probes: Array = need.filter(func(p: String) -> bool: return ResourceLoader.exists(str(manifest.packs[p].get("probe", ""))))
	check("%s: its packs %s mount and their probes resolve" % [id, need], state[0] == "finished" and probes.size() == need.size(), state[0])
	var def := MapRegistry.select(id)
	var main := (load(FrontConfig.MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	for i in FRAMES:
		await process_frame
	var map: Node = main.get("map")
	check("%s: a match runs %d frames on it (%s)" % [id, FRAMES, map.scene_file_path if map else "no map"],
		map != null and map.scene_file_path == def.scene and main.is_inside_tree())
	paused = false
	main.queue_free()
	for i in 3:
		await process_frame
