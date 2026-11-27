class_name MatchModes
extends RefCounted
# Which rules a match plays by (GAME_DESIGN 10, M12): conquest, the default and the one public queue, or a Quick
# mode on an Arena map: team deathmatch or king of the hill. Rooms (M7) are not built, so a mode is match config,
# settled once before the map loads (Main asks load_map()), the first that applies:
#   1. a client: the server's mode (the MODE packet, sent before WELCOME); a client never moves the map itself
#   2. the host's menu: the pause menu's Mode choice (offline the player is the host; this session only)
#   3. NetBoot.options["mode"]: the page's ?mode=, or -- mode= on the command line (a server's match config)
#   4. the map's own first mode: conquest on the rotation's maps, team deathmatch on the Arena
# A mode is played only on a map built for it (modes_of): a map that does not play the asked mode gives way to the
# first map that does. The Quick maps are MapRegistry.QUICK, never in the conquest rotation: a Quick queue of its
# own waits for the population gate. An unknown mode name plays conquest.

const CONQUEST := &"conquest"
const TDM := &"tdm"
const KOTH := &"koth"
const ORDER: Array[StringName] = [CONQUEST, TDM, KOTH]
## Featured modes (GAME_DESIGN 10, the Featured row; D22): a room plays them on a map built for them, never a queue
const SIEGE := &"siege" # Harbour Siege, the co-op horde (feature siege, M8): a room option and an offline choice only
const ESCORT := &"escort"
const FEATURED: Array[StringName] = [ESCORT, SIEGE]
const NAMES := {CONQUEST: "Conquest", TDM: "Team deathmatch", KOTH: "King of the hill", ESCORT: "Escort", SIEGE: "Harbour Siege"}
## The MODE packet's type byte (NetProtocol.MODE, this lane's block 90-99): [90][name]
const PACKET: int = NetProtocol.MODE
const MENU_ROW := "ModeRow"

static var _chosen: StringName = &""
static var _server: StringName = &""
static var _active: StringName = CONQUEST

static func ids() -> Array[StringName]:
	return ORDER.duplicate()

## A mode this build plays (ORDER or FEATURED)
static func known(mode: StringName) -> bool:
	return ORDER.has(mode) or FEATURED.has(mode)

## The modes a map is built for, its default first. A map's data lists them (ArenaMap.modes); a map that lists none
## is a conquest map.
static func modes_of(def: MapDef) -> Array[StringName]:
	var out: Array[StringName] = []
	var listed: Variant = def.get("modes") if def else null
	if listed is Array:
		for mode: Variant in listed:
			if known(StringName(mode)):
				out.append(StringName(mode))
	if out.is_empty():
		out.append(CONQUEST)
	if def and def.id == HarbourSiegeMode.MAP_ID: out.append(SIEGE) # never a map's default (scripts/modes/harbour_siege.gd)
	if def and EscortRoute.plays_on(def.id) and not out.has(ESCORT):
		out.append(ESCORT) # a map with an escort route (scripts/modes/escort_route.gd)
	return out

static func plays(def: MapDef, mode: StringName) -> bool:
	return def != null and modes_of(def).has(mode)

## Every map that plays `mode`, in registry order (the conquest rotation first, then the Quick maps)
static func maps_for(mode: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for id in MapRegistry.all_ids():
		if plays(MapRegistry.get_def(id), mode):
			out.append(id)
	return out

## The host's menu: the mode of the next match (an unknown name clears the choice)
static func choose(mode: StringName) -> void:
	_chosen = mode if known(mode) else &""

## Back to nothing chosen and no server heard (the suites, between matches)
static func reset() -> void:
	_chosen = &""
	_server = &""
	_active = CONQUEST

## The mode of the match being played (settle() sets it before the map loads)
static func active_id() -> StringName:
	return _active

## The mode the match config asks for; "" when none asks
static func wanted() -> StringName:
	if NetBoot.mode == NetBoot.Mode.CLIENT:
		return _server
	if _chosen != &"":
		return _chosen
	NetBoot.parse()
	var asked := StringName(str(NetBoot.options.get("mode", "")))
	if asked == &"" or known(asked):
		return asked
	return CONQUEST

## Settles the match's mode and, offline or on a server, a map that plays it. Returns the mode.
static func settle() -> StringName:
	var def := MapRegistry.active()
	var want := wanted()
	if NetBoot.mode == NetBoot.Mode.CLIENT:
		# the server's WELCOME names the map: on another one the client keeps it and knows it is wrong (wrong_mode)
		_active = want if plays(def, want) else modes_of(def)[0]
		return _active
	if want == &"":
		want = modes_of(def)[0]
	if not plays(def, want):
		var maps := maps_for(want)
		if maps.is_empty():
			want = modes_of(def)[0]
		else:
			MapRegistry.select(maps[0])
	_active = want
	return _active

## The active map's scene, with the mode settled first and the mode's own objectives in it (a king of the hill's
## hill stands in the map's Flags from the start, so everything that reads the flags at load sees it)
static func load_map() -> MapRoot:
	settle()
	var map := (load(MapRegistry.active().scene) as PackedScene).instantiate() as MapRoot
	if _active == KOTH:
		KingOfTheHillMode.place_hill(map)
	return map

## The node that runs the settled mode's rules
static func make() -> MatchMode:
	match _active:
		TDM:
			return TeamDeathmatchMode.new()
		KOTH:
			return KingOfTheHillMode.new()
		SIEGE:
			return HarbourSiegeMode.new()
		ESCORT:
			return EscortMode.new()
	return MatchMode.new()

## What a map's units fight over, as the map checks walk it: [[label, position], ...] (the conquest flags, the
## hill's spots)
static func objective_points(def: MapDef) -> Array:
	var out: Array = []
	for flag: MapFlag in def.flags:
		out.append(["flag " + flag.short_name, flag.position])
	var hills: Variant = def.get("hill_spots")
	if hills is Array:
		for i in (hills as Array).size():
			out.append(["hill %d" % (i + 1), hills[i]])
	return out

# ---- the server's match config on the wire ----------------------------------------------------------

static func packet(mode: StringName) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(PACKET)
	NetProtocol.write_name(buf, String(mode))
	return buf.data_array

## The mode a MODE packet names, read after its type byte; "" for a name this build does not know
static func read_packet(buf: StreamPeerBuffer) -> StringName:
	var mode := StringName(NetProtocol.read_name(buf))
	return mode if known(mode) else &""

## A client heard the server's mode
static func on_server_packet(buf: StreamPeerBuffer) -> void:
	_server = read_packet(buf)

## A client whose scene plays another mode than its server's (it then loads the server's map again)
static func wrong_mode() -> bool:
	return _server != &"" and _active != _server

# ---- after a match, and the host's menu ----------------------------------------------------------------

## The seam for a one-tap requeue (the Results screen, M2): the next match in the same mode, on the next map that
## plays it. Today Play Again does the same.
static func requeue(tree: SceneTree) -> void:
	tree.paused = false
	MapRegistry.rotate()
	tree.reload_current_scene()

## The host's menu: a Mode choice in the pause menu, above Restart. Picking another mode starts a fresh match in it.
static func add_menu_row(main: Node, current: StringName) -> void:
	var menu := main.get_node_or_null("PauseMenu") as PauseMenu
	var rows := menu.get_node_or_null("Root/Panel/Rows") as VBoxContainer if menu else null
	if rows == null or menu.restart_button == null or rows.has_node(MENU_ROW):
		return
	var template := rows.get_node_or_null("Difficulty") as HBoxContainer
	var row := HBoxContainer.new()
	row.name = MENU_ROW
	row.process_mode = Node.PROCESS_MODE_ALWAYS
	row.add_theme_constant_override("separation", 12)
	var label := Label.new()
	label.name = "Name"
	label.text = "Mode"
	label.custom_minimum_size = Vector2(150.0, 0.0)
	var option := OptionButton.new()
	option.name = "Option"
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if template:
		var template_label := template.get_node_or_null("Name") as Label
		if template_label:
			label.custom_minimum_size = template_label.custom_minimum_size
			label.label_settings = template_label.label_settings
	var listed: Array[StringName] = ORDER + FEATURED
	for mode in listed:
		option.add_item(NAMES[mode])
	option.select(listed.find(current))
	option.item_selected.connect(func(index: int) -> void:
		if listed[index] == _active:
			return
		choose(listed[index])
		main.get_tree().paused = false
		main.get_tree().reload_current_scene())
	row.add_child(label)
	row.add_child(option)
	rows.add_child(row)
	rows.move_child(row, menu.restart_button.get_index())
