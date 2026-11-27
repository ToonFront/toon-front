class_name MapRegistry
extends RefCounted
# Which maps exist and which one is played. Static, so any script asks MapRegistry.active() without a node path.
#
# The map a match loads, first that applies:
#   1. the command line:   godot --path . -- map=<id>      (the test suites pass the same key=value)
#   2. the player's setting: GameSettings.map_id (user://settings.cfg)
#   3. the first map of ROTATION
# After a match the game-over screen's Play Again moves on to the next map of ROTATION (rotate()).
# A map scene that enters the tree makes its own MapDef the active one (scripts/map_root.gd), so a tool or a test
# that loads a map scene by hand reads the right ground from Terrain.height().

## Every map, in rotation order. A new map: add its data file here (and nothing else in code).
const ROTATION: Array[String] = [
	"res://data/maps/cove.tres",
	"res://data/maps/lighthouse.tres",
	"res://data/maps/fog_harbour.tres",
]
## The Arena rung's maps, for the Quick modes (scripts/modes/): never in the rotation above, the one public queue.
## Their own rotation is this list.
const QUICK: Array[String] = [
	"res://data/maps/arena.tres",
]

static var _active: MapDef = null
static var _by_id: Dictionary = {}

## The active map's data. Picks one (command line, setting, first of the rotation) the first time it is asked.
static func active() -> MapDef:
	if _active == null:
		_active = get_def(_wanted_id())
	return _active

## Makes a map the active one by id; an unknown id leaves the active map as it is. Returns the active map.
static func select(map_id: StringName) -> MapDef:
	var def := get_def(map_id)
	if def:
		_active = def
	return active()

## Makes this data the active map (a map scene calls it when it enters the tree)
static func use(def: MapDef) -> void:
	if def:
		_active = def

## Back to the map the command line or the setting asks for (the suites call it after visiting other maps)
static func reset() -> void:
	_active = null

## The ids of the conquest rotation's maps, in rotation order
static func ids() -> Array[StringName]:
	return _ids_of(ROTATION)

## Every map: the conquest rotation, then the Quick maps (the map checks walk these)
static func all_ids() -> Array[StringName]:
	return _ids_of(ROTATION + QUICK)

static func _ids_of(paths: Array) -> Array[StringName]:
	var out: Array[StringName] = []
	for path in paths:
		var def := load(path) as MapDef
		if def:
			out.append(def.id)
	return out

static func get_def(map_id: StringName) -> MapDef:
	if _by_id.is_empty():
		for path in ROTATION + QUICK:
			var def := load(path) as MapDef
			if def:
				_by_id[def.id] = def
	return _by_id.get(map_id, null)

## The map after `map_id` in its rotation (the first again after the last): a Quick map's is QUICK
static func next_id(map_id: StringName) -> StringName:
	var all := ids()
	if not all.has(map_id) and _ids_of(QUICK).has(map_id):
		all = _ids_of(QUICK)
	var at := all.find(map_id)
	return all[(at + 1) % all.size()] if not all.is_empty() else map_id

## Moves the active map on to the next one in the rotation (Play Again after a match)
static func rotate() -> MapDef:
	return select(next_id(active().id))

static func _wanted_id() -> StringName:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("map="):
			var wanted := StringName(arg.trim_prefix("map="))
			if get_def(wanted):
				return wanted
			push_warning("unknown map '%s' on the command line; known: %s" % [wanted, str(ids())])
	if GameSettings.map_id != "" and get_def(StringName(GameSettings.map_id)):
		return StringName(GameSettings.map_id)
	return ids()[0]
