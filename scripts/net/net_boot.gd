class_name NetBoot
extends RefCounted
# Networking is a mode, off by default. It is read once, from the command line or the web page's address:
#   godot --headless --path . -- server port=9080            a match server (bots in every seat)
#   godot --path . -- connect=ws://127.0.0.1:9080 name=Ann   a client; team=blue|red to ask for a side
#   godot --path . -- server_url=ws://host:9080              offline, with "Play online" in the pause menu
#   index.html?server=ws://127.0.0.1:9080&name=Ann           the web build joins that server
# Nothing of the above: this file returns at once and the game is the single-player game it always was.
# The server and the client nodes live under the tree root, so a new match (a scene reload) keeps the connection.

enum Mode { OFFLINE, SERVER, CLIENT }

static var mode: Mode = Mode.OFFLINE
static var options: Dictionary = {}
## A server address to offer "Play online" for ("" = no online play configured)
static var server_url: String = ""
static var _parsed: bool = false

static func parse() -> void:
	if _parsed:
		return
	_parsed = true
	for arg in OS.get_cmdline_user_args():
		var kv := arg.split("=", true, 1)
		options[kv[0]] = kv[1] if kv.size() == 2 else "1"
	if OS.has_feature("web"):
		var search = JavaScriptBridge.eval("window.location.search", true)
		if typeof(search) == TYPE_STRING:
			for part in str(search).trim_prefix("?").split("&", false):
				var kv := part.split("=", true, 1)
				if kv.size() == 2:
					options[kv[0].uri_decode()] = kv[1].uri_decode()
			if options.has("server") and str(options["server"]).begins_with("ws"):
				options["connect"] = options["server"]
	if str(options.get("offline", "")) == "1": # ?offline=1: offline on any device, over ?server= too (lane phonenet)
		options.erase("connect")
		options.erase("server_url")
	if options.has("server") and not str(options["server"]).begins_with("ws"):
		mode = Mode.SERVER
	elif options.has("connect"):
		mode = Mode.CLIENT
		server_url = str(options["connect"])
	server_url = str(options.get("server_url", server_url))

## Called by Main._ready for every match scene
static func attach(main: Node) -> void:
	parse()
	var gm := main.get_node("GameManager") as GameManager
	var tree := main.get_tree()
	match mode:
		Mode.SERVER:
			gm.net_role = GameManager.NetRole.SERVER
			var server := tree.root.get_node_or_null("NetServer") as NetServer
			if server == null:
				server = NetServer.new(options)
				tree.root.add_child.call_deferred(server)
			server.bind_match.call_deferred(main) # after GameManager.start_match (deferred before us) spawned the units
		Mode.CLIENT:
			gm.net_role = GameManager.NetRole.CLIENT
			var client := tree.root.get_node_or_null("NetClient") as NetClient
			if client == null:
				client = NetClient.new(options)
				tree.root.add_child.call_deferred(client)
			client.bind_match.call_deferred(main)
			_add_menu_entry(main, "Play offline", go_offline)
		Mode.OFFLINE:
			if server_url != "":
				_add_menu_entry(main, "Play online", go_online)

## Joins the configured server: the scene reloads as a client
static func go_online(tree: SceneTree) -> void:
	_drop_client(tree)
	options["connect"] = server_url
	mode = Mode.CLIENT
	tree.paused = false
	tree.reload_current_scene()

## Leaves the server: the scene reloads as the offline game
static func go_offline(tree: SceneTree) -> void:
	_drop_client(tree)
	mode = Mode.OFFLINE
	tree.paused = false
	tree.reload_current_scene()

static func _drop_client(tree: SceneTree) -> void:
	var client := tree.root.get_node_or_null("NetClient") as NetClient
	if client:
		client.leave()
		client.name = "NetClientGone" # the next scene's attach must not find it while it waits to be freed
		client.queue_free()

## The flags in one order both ends agree on
static func flags_in_order(tree: SceneTree) -> Array:
	var all := tree.get_nodes_in_group("capture_points")
	all.sort_custom(func(a: CapturePoint, b: CapturePoint) -> bool: return a.point_id < b.point_id)
	return all

# One more button in the pause menu, above Restart (the menu itself stays as it is)
static func _add_menu_entry(main: Node, label: String, action: Callable) -> void:
	var menu := main.get_node_or_null("PauseMenu") as PauseMenu
	if menu == null:
		return
	var rows := menu.get_node_or_null("Root/Panel/Rows") as Container
	if rows == null:
		return
	var button := Button.new()
	button.name = "NetButton"
	button.text = label
	button.process_mode = Node.PROCESS_MODE_ALWAYS
	button.pressed.connect(func() -> void: action.call(main.get_tree()))
	rows.add_child(button)
	if menu.restart_button:
		rows.move_child(button, menu.restart_button.get_index())
