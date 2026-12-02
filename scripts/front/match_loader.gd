class_name MatchLoader
extends Node
# The web build's packs (feature webload, 2026-11-23). The page downloads only the BOOT pack (index.pck): the engine's
# files, the front door, this loader, the loading screen, the menus and every script. What a match needs comes in
# content packs, downloaded before the match starts: the MATCH pack (main.tscn, the characters, weapons, vehicles and
# shared props) and one pack a map (what only that map uses). tools/web_build.sh cuts them (tools/web/packs.json) and
# writes the manifest res://web_packs.json into the boot pack: each pack's file, bytes and probe, and the packs each
# map needs.
#
# Off outside the web, and on the web without a manifest: desktop builds and every test suite load everything from the
# one project as before. Two hooks: the door goes to the loading screen instead of main.tscn while packs are missing
# (route), and Main sends a match whose map pack is missing there too (holds: Play Again, a server's map change).
#
# A downloaded pack is mounted with ProjectSettings.load_resource_pack: its files then load by their normal res:// paths.
# Packs are named by their content (packs/<name>.<sha8>.pck) and served "immutable" (tools/web/vercel.json), so the
# browser's own cache keeps them across visits; they are written to /tmp (memory, not IndexedDB): a pack kept in
# user:// would be read back into memory before the first frame of every later visit.
#
# A background pack (the manifest's "background" list: the commander voices) is never on the loading screen: once a
# match starts, start_background() fetches it from a node under the tree root, so the download outlives scene changes.
# The game plays the blip voice until it lands (feature voices).

signal progressed(done_bytes: int, total_bytes: int)
signal finished
signal failed(message: String)

const MANIFEST := "res://web_packs.json"
## The web build's own files, which a desktop tree or a test copy may lack: the manifest (packs_split.mjs writes it into
## the boot pack), the pack rules and the export presets (PackPlan reads them at build time). static_lint takes them as optional.
const WEB_BUILD_PATHS: Array[String] = [MANIFEST, "res://tools/web/packs.json", "res://export_presets.cfg"]
const LOADING_SCENE := "res://scenes/loading.tscn"
## A download that brings no byte for this long has failed (the screen offers RETRY)
const STALL_SECONDS: float = 15.0

## Test seams: -1 = on only on the web with a manifest; 0 = off; 1 = on
static var enabled_override: int = -1
## A manifest in place of res://web_packs.json (a Dictionary), or null
static var manifest_override: Variant = null
## func(parent: Node) -> a downloader {start(url, to, bytes), poll() -> {state, bytes, message}, cancel()}
static var fetch_override: Callable = Callable()
## func(path: String, probe: String) -> bool, in place of mount()
static var mount_override: Callable = Callable()
## A folder in place of the one packs are kept in ("" = /tmp/packs/ on the web, user://packs/ elsewhere)
static var cache_dir_override: String = ""
## The packs mounted this session, by name
static var mounted: Dictionary = {}
static var _manifest: Variant = null
static var _swept := false
## Test seam: called in place of loading the new build (JavaScriptBridge.pwa_update)
static var update_override: Callable = Callable()
static var _awaiting_update := false
## The node fetching the background packs (null when none runs)
static var background_node: MatchLoader = null
static var _background_started := false

var _total := 0
var _done := 0
var _queue: Array = []
var _fetch: RefCounted = null
var _current := ""
var _bytes := 0
var _idle := 0.0
## A background run (start_background): a pack it lacks never reloads the page
var background := false

## The manifest the build wrote ({} outside a split web build)
static func manifest() -> Dictionary:
	if manifest_override is Dictionary:
		return manifest_override
	if _manifest == null:
		_manifest = {}
		if FileAccess.file_exists(MANIFEST):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
			if parsed is Dictionary:
				_manifest = parsed
	return _manifest

static func enabled() -> bool:
	if enabled_override >= 0:
		return enabled_override == 1
	return OS.has_feature("web") and not manifest().is_empty()

## The map the next match plays, settled the way Main settles it (the player's setting, then the mode)
static func match_map() -> MapDef:
	GameSettings.load_from_disk()
	MatchModes.settle()
	return MapRegistry.active()

## The packs a match on this map needs that are not mounted yet ([] when the loader is off)
static func missing(map_id: StringName) -> Array:
	if not enabled():
		return []
	var packs: Dictionary = manifest().get("packs", {})
	var need: Array = manifest().get("maps", {}).get(String(map_id), ["match"])
	return need.filter(func(p: String) -> bool:
		return packs.has(p) and not mounted.has(p) and not bool(packs[p].get("background", false)))

## The background packs not mounted yet
static func background_missing() -> Array:
	if not enabled():
		return []
	var packs: Dictionary = manifest().get("packs", {})
	return manifest().get("background", []).filter(func(p: String) -> bool: return packs.has(p) and not mounted.has(p))

## Once a session (again after a failure): fetch the background packs from a node under the tree root. The loading
## screen calls it when its packs are in, and Main when a match starts without one
static func start_background() -> void:
	if _background_started or background_missing().is_empty():
		return
	_background_started = true
	var node := MatchLoader.new()
	node.name = "BackgroundPacks"
	node.background = true
	background_node = node
	node.finished.connect(func() -> void:
		background_node = null
		node.queue_free())
	node.failed.connect(func(_message: String) -> void: # the next match start tries again
		background_node = null
		_background_started = false
		node.queue_free())
	(Engine.get_main_loop() as SceneTree).root.add_child.call_deferred(node)
	node._run.call_deferred(background_missing())

## Test seam: forget the background run (frees its node)
static func reset_background() -> void:
	if is_instance_valid(background_node):
		background_node.free()
	background_node = null
	_background_started = false

## Where the door sends the player: the loading screen while the match lacks a pack, else `path`
static func route(path: String) -> String:
	if path != FrontConfig.MAIN_SCENE or not enabled():
		return path
	return LOADING_SCENE if not missing(match_map().id).is_empty() else path

## Main asks this before it loads its map (scripts/main.gd): true when the map's pack is missing; the loading screen
## then replaces Main before Main enters the tree
static func holds(main: Node) -> bool:
	if not enabled():
		return false
	MatchModes.settle()
	if missing(MapRegistry.active().id).is_empty():
		start_background()
		return false
	var tree := Engine.get_main_loop() as SceneTree
	var leaving := tree.current_scene # Main is being made inside change_scene: the scene it replaces is still current
	var swap := func() -> void:
		_free_strays(main, main)
		tree.change_scene_to_file(LOADING_SCENE) # replaces Main, which never enters the tree
		# Godot 4.3 forgets the scene it was leaving when a second change comes before the first is done (measured:
		# tests/suites/web_packs.gd). queue_free goes by instance id, so a Godot that does free it is safe too.
		if is_instance_valid(leaving) and not leaving.is_inside_tree():
			leaving.queue_free()
	swap.call_deferred()
	return true

# A node a script makes in a member's initializer (hud.gd's damage_arc, a player's voice) joins the tree in _ready; a
# Main that never enters the tree would leave each one parentless when it goes, so they go with it
static func _free_strays(node: Node, top: Node) -> void:
	for child in node.get_children(true):
		_free_strays(child, top)
	for prop in node.get_property_list():
		if prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			var value: Variant = node.get(prop.name)
			if value is Node and is_instance_valid(value) and value != top and (value as Node).get_parent() == null:
				(value as Node).free()

## The server has a newer build than this page: Godot's service worker served the page and its boot pack from its
## cache, and a pack that manifest names is gone (HTTP 404). Its new worker waits until every tab of the site closes, so
## ask it to take over now: it reloads the page into the new build (once it is installed, if it is not yet).
static func load_new_build() -> void:
	if update_override.is_valid():
		update_override.call()
	elif OS.has_feature("web"):
		if JavaScriptBridge.pwa_needs_update():
			JavaScriptBridge.pwa_update()
		elif not _awaiting_update:
			_awaiting_update = true
			JavaScriptBridge.pwa_update_available.connect(func() -> void: JavaScriptBridge.pwa_update(), CONNECT_ONE_SHOT)

## Where a pack's file is kept this session
static func cache_path(file: String) -> String:
	return _cache_dir() + file.get_file()

static func _cache_dir() -> String:
	if cache_dir_override != "":
		return cache_dir_override
	return "/tmp/packs/" if OS.has_feature("web") else "user://packs/"

## Deletes every kept pack file (the suites start clean)
static func clear_cache() -> void:
	var dir := _cache_dir()
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir + f)
	_swept = false

## Mounts a pack; true when it opened and its probe file (if any) now resolves
static func mount(path: String, probe: String) -> bool:
	if mount_override.is_valid():
		return mount_override.call(path, probe)
	return ProjectSettings.load_resource_pack(path, true) and (probe == "" or ResourceLoader.exists(probe))

# ---- one loading run -----------------------------------------------------------------------------

## Gets every pack a match on this map lacks: progressed while bytes come, then finished, or failed with a message
func start(map_id: StringName) -> void:
	_run(missing(map_id))

func _run(packs: Array) -> void:
	_sweep()
	_queue = packs.duplicate()
	_total = 0
	_done = 0
	for name in _queue:
		_total += int(_pack(name).get("bytes", 0))
	_next()

## After a failure: the packs still missing, without losing the bytes already done
func retry() -> void:
	_next()

func _pack(name: String) -> Dictionary:
	return DeviceClass.pack_variant(manifest().get("packs", {}).get(name, {})) # a phone takes the half-texture twin

func _next() -> void:
	_fetch = null
	while not _queue.is_empty():
		var name: String = _queue[0]
		var pack := _pack(name)
		var file := cache_path(str(pack.get("file", name)))
		if mounted.has(name) or (FileAccess.file_exists(file) and _mount(name, file)):
			_done += int(pack.get("bytes", 0))
			_queue.pop_front()
			continue
		DirAccess.remove_absolute(file)
		_current = name
		_bytes = 0
		_idle = 0.0
		_fetch = fetch_override.call(self) if fetch_override.is_valid() else HttpFetch.new(self)
		_fetch.start(FrontConfig.page_base() + str(pack.get("file", "")), file + ".part", int(pack.get("bytes", 0)))
		progressed.emit(_done, _total)
		return
	progressed.emit(_total, _total)
	finished.emit()

func _process(delta: float) -> void:
	if _fetch == null:
		return
	var state: Dictionary = _fetch.poll()
	var bytes := int(state.get("bytes", 0))
	if bytes > _bytes:
		_bytes = bytes
		_idle = 0.0
	else:
		_idle += delta
	var size := int(_pack(_current).get("bytes", 0))
	progressed.emit(_done + mini(_bytes, size), _total)
	match str(state.get("state", "")):
		"done":
			_fetch.cancel() # the download is over: let its request go
			var file := cache_path(str(_pack(_current).get("file", _current)))
			DirAccess.rename_absolute(file + ".part", file)
			if _mount(_current, file):
				_done += size
				_queue.pop_front()
				_next()
			else:
				_fail("the %s pack arrived but did not open" % _current)
		"failed":
			_fail(str(state.get("message", "")), int(state.get("code", 0)) == 404)
		_:
			if _idle >= STALL_SECONDS:
				_fail("no data for %d s" % int(STALL_SECONDS))

func _fail(why: String, gone := false) -> void:
	if _fetch:
		_fetch.cancel()
	_fetch = null
	DirAccess.remove_absolute(cache_path(str(_pack(_current).get("file", _current))) + ".part")
	if gone and not background:
		load_new_build()
		failed.emit("A new version of the game is out. Loading it now.")
		return
	failed.emit("The download stopped (%s). Check the connection and try again." % why)

func _mount(name: String, file: String) -> bool:
	if not mount(file, str(_pack(name).get("probe", ""))):
		return false
	mounted[name] = true
	return true

# Once a session: pack files the manifest no longer names, and half-done downloads, go
func _sweep() -> void:
	if _swept:
		return
	_swept = true
	var dir := _cache_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var keep := {}
	for name in manifest().get("packs", {}):
		keep[str(_pack(name).get("file", "")).get_file()] = true
	for f in DirAccess.get_files_at(dir):
		if not keep.has(f):
			DirAccess.remove_absolute(dir + f)

## The real downloader: an HTTPRequest that writes the pack to a file
class HttpFetch extends RefCounted:
	var _http := HTTPRequest.new()
	var _state := "running"
	var _message := ""
	var _code := 0

	func _init(parent: Node) -> void:
		_http.accept_gzip = false # the browser already undid the transfer's compression: the body is the pack
		_http.download_chunk_size = 4 << 20 # HTTPRequest reads one chunk a frame: 64 KB held a 28 MB match pack ~8 s on localhost (lane shareclip, ruling 10)
		_http.request_completed.connect(_on_completed)
		parent.add_child(_http)

	func start(url: String, to: String, _bytes: int) -> void:
		_http.download_file = to
		var err := _http.request(url)
		if err != OK:
			_state = "failed"
			_message = "the request did not start, error %d" % err

	func poll() -> Dictionary:
		return {"state": _state, "bytes": _http.get_downloaded_bytes(), "message": _message, "code": _code}

	func cancel() -> void:
		_http.cancel_request()
		_http.queue_free()

	func _on_completed(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
		_code = code
		if result == HTTPRequest.RESULT_SUCCESS and code == 200:
			_state = "done"
		else:
			_state = "failed"
			_message = "HTTP %d" % code if result == HTTPRequest.RESULT_SUCCESS else "network error %d" % result
