class_name ClipView
extends Node
# The page a shared link opens (lane shareclip, 2026-11-27): https://<public host>/clip.html#<the moment>. The web
# build's clip.html starts this scene (tools/web/shareclip_inject.mjs); natively `-- clip=<payload>` does. It reads
# the moment (ClipLink.decode), selects its map, fetches the map's packs (a progress line on the card) and opens the
# stage (clip_stage.gd: the map and the replay, no match), where ShareClip plays the moment with PLAY under it.
# A link it cannot read goes to the front door. Nothing connects anywhere: the fragment never leaves the browser.

func _ready() -> void:
	NetBoot.parse()
	NetBoot.mode = NetBoot.Mode.OFFLINE
	var payload := ""
	if OS.has_feature("web"):
		payload = str(JavaScriptBridge.eval("location.hash", true)).trim_prefix("#")
	else:
		payload = str(NetBoot.options.get("clip", ""))
	var moment := ClipLink.decode(payload) if payload.length() > 1 else {}
	if moment.is_empty() or not MapRegistry.ids().has(StringName(moment["map"])):
		ShareClip.note("[shareclip] view: unreadable link (%d bytes) -> door" % payload.length())
		get_tree().change_scene_to_file.call_deferred(FrontConfig.DOOR_SCENE)
		return
	MapRegistry.select(StringName(moment["map"]))
	ShareClip.link = moment
	# the moment's card shows at once and stays on the root while Main loads (ShareClip swaps it for the posed intro)
	var card := ShareClip.make_card(moment["potm"])
	if card:
		card.name = ShareClip.EARLY_CARD
		_wait = Label.new()
		_wait.name = "LoadLine"
		_wait.text = "Loading the moment..."
		_wait.add_theme_color_override("font_color", ShareCard.CREAM)
		_wait.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE)
		_wait.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_wait.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_wait.offset_bottom = -32.0
		card.add_child(_wait)
		get_tree().root.add_child.call_deferred(card)
		ShareClip.note("[shareclip] view card ms=%d" % Time.get_ticks_msec())
	ShareClip.note("[shareclip] view: link read bytes=%d map=%s units=%d" % [payload.length(), moment["map"], (moment["rec"] as ReplayRecording).units.size()])
	# only what the moment needs (main's ruling 6): the map's packs, then the stage (clip_stage.gd), never Main
	if not MatchLoader.enabled() or MatchLoader.missing(MapRegistry.active().id).is_empty():
		_to_stage()
		return
	MatchLoader.fetch_override = func(parent: Node) -> BigFetch: return BigFetch.new(parent)
	var loader := MatchLoader.new()
	loader.name = "MatchLoader"
	add_child(loader)
	loader.progressed.connect(_on_progress)
	loader.finished.connect(_to_stage)
	loader.failed.connect(func(message: String) -> void: _say(message))
	loader.start(MapRegistry.active().id)

var _wait: Label = null
var _going := false

func _on_progress(done: int, total: int) -> void:
	_say("Loading the moment...  %.1f of %.1f MB" % [done / 1e6, total / 1e6] if total > 0 else "Loading the moment...")

func _say(text: String) -> void:
	if is_instance_valid(_wait):
		_wait.text = text

func _to_stage() -> void:
	if _going:
		return
	_going = true
	MatchLoader.fetch_override = Callable()
	_say("Setting the scene...")
	ShareClip.note("[shareclip] view packs ready ms=%d" % Time.get_ticks_msec())
	get_tree().change_scene_to_file.call_deferred(ClipStage.SCENE)

## MatchLoader's downloader with a large read chunk: HTTPRequest reads one chunk a frame, and its 64 KB default held a
## 28 MB match pack for about 8 s on localhost (measured: the card at 2.4 s, the packs at 10.6 s). The same seam the
## tests use (MatchLoader.fetch_override); match_loader.gd is not this lane's.
class BigFetch extends MatchLoader.HttpFetch:
	const CHUNK := 4 << 20

	func _init(parent: Node) -> void:
		super(parent)
		_http.download_chunk_size = CHUNK
