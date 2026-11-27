class_name ReplayWorld
extends RefCounted
# What the replay needs to know about the map, in one place: which map is loaded, where its flags are, how big it
# is, and how to stand a match stage up with no one in it. Every replay script asks here, never the map itself, so
# a data-driven map (MapDef) changes these functions and nothing else.

const MAIN_SCENE := "res://scenes/main.tscn"

## The loaded map's root node (Main's child "Map", a MapRoot), or null
static func map_node(tree: SceneTree) -> Node:
	var scene := tree.current_scene if tree.current_scene else tree.root
	var node := scene.get_node_or_null("Map")
	if node:
		return node
	for n in scene.find_children("*", "MapRoot", true, false):
		return n
	return null

## The active map's id ("cove", "lighthouse"): MapRegistry is the one source (data/maps/*.tres)
static func map_id(_tree: SceneTree = null) -> String:
	return String(MapRegistry.active().id)

## The scene file of a map id, "" when there is no such map
static func map_scene_path(id: String) -> String:
	var def := MapRegistry.get_def(StringName(id))
	return def.scene if def else ""

## The match's flags, in point_id order (alpha, bravo, charlie)
static func flags(tree: SceneTree) -> Array[CapturePoint]:
	var out: Array[CapturePoint] = []
	for node in tree.get_nodes_in_group("capture_points"):
		if node is CapturePoint:
			out.append(node)
	out.sort_custom(func(a: CapturePoint, b: CapturePoint) -> bool: return a.point_id < b.point_id)
	return out

static func flag_info(tree: SceneTree) -> Array:
	var out: Array = []
	for f in flags(tree):
		out.append({"id": f.point_id, "name": f.point_name, "short": f.short_name, "pos": f.global_position})
	return out

## Where units can be, on the ground plane: x = west..east, y = north..south (world z)
static func extent(_tree: SceneTree = null) -> Rect2:
	return Rect2(-Terrain.PLAY_HALF_X, Terrain.PLAY_NORTH, Terrain.PLAY_HALF_X * 2.0, Terrain.PLAY_SOUTH - Terrain.PLAY_NORTH)

## A match stage with nobody on it: the real main scene (map, light, HUD, effects) whose GameManager spawns no one
## and runs no rules. `map` swaps the map for another scenes/environment/map_<id>.tscn ("" = the default one).
static func build_stage(tree: SceneTree, map: String = "") -> Node:
	if map != "":
		MapRegistry.select(StringName(map))
	var main := (load(MAIN_SCENE) as PackedScene).instantiate()
	var gm := main.get_node("GameManager") as GameManager
	gm.player_scene = null
	gm.bot_scene = null
	gm.process_mode = Node.PROCESS_MODE_DISABLED # no bleed, no game over: the replay sets tickets itself
	tree.root.add_child(main)
	tree.current_scene = main
	return main

## Makes `map` the map of a main scene that is not in the tree yet (Main added the registry's active map on
## instantiation, as child "Map"). "" keeps it. False when there is no such map.
static func use_map(main: Node, map: String) -> bool:
	if map == "":
		return true
	var def := MapRegistry.get_def(StringName(map))
	if def == null:
		return false
	var old := main.get_node_or_null("Map")
	if old and old.scene_file_path == def.scene:
		MapRegistry.use(def)
		return true
	MapRegistry.use(def)
	var fresh := (load(def.scene) as PackedScene).instantiate()
	fresh.name = "Map"
	if old:
		var at := old.get_index()
		main.remove_child(old)
		old.free()
		main.add_child(fresh)
		main.move_child(fresh, at)
	else:
		main.add_child(fresh)
		main.move_child(fresh, 1)
	if "map" in main:
		main.set("map", fresh)
	return true
