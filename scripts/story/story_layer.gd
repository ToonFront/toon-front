class_name StoryLayer
extends CanvasLayer
# The opening of a match (lane story; GAME_DESIGN 11 "the first 10 minutes"), on its own canvas layer:
#   - the fly-in (StoryFlyIn): the first offline match of a launch that came through the front door opens with a
#     camera flight from the sea to the player's shoulder. Any input ends it. The match runs underneath from the first
#     frame: the fly-in holds nothing back and writes nothing the match reads.
#   - the place card: the map's name and whose harbour it is, at the top while the flight lasts. While it shows, the
#     HUD's own opening line (it names the map too) is hidden, so the name is on screen once. The commander's own
#     opening line is the director's `match_start` (CommanderVoice.START_S into the match, on the radio card, with the
#     living portrait and the gibberish voice), so it lands inside the flight.
#   - the controls card (StoryControlsCard): this role's controls while the player waits to go in: during the flight
#     in every room, and in the beginner room also during each of the player's own respawn countdowns (every other
#     match keeps its respawn screen for the role row). The game has no pre-match countdown.
#   - the next match (goal 5): while the results show, the next map of the rotation is read on a worker thread, so
#     one tap on Stay starts the next match at once. Nothing starts by itself: Stay needs its tap (ArcResults).
# Client side only: a server never builds it (FrontDoor.attach returns first), and a net client never gets the flight
# (its match is already running), so it never sees the controls card either.
# Test switch `-- flyin=1` forces the flight in an offline match booted without the door, `-- flyin=0` forbids it.

const LAYER: int = 6
const PLACE_SUB: String = "%s's harbour"
const PLACE_FADE_S: float = 0.35
const PLACE_FONT: int = 44
const PLACE_SUB_FONT: int = 20
## Under the HUD's ticket bar and its mode line (they end at 135)
const PLACE_TOP: float = 140.0
## On an upright screen (a 1280-wide canvas on a phone's short side) the card's text is this much larger
const PLACE_UPRIGHT: float = 1.8

## True once this launch has shown its flight (a second match of the same launch goes straight in)
static var flown: bool = false

var gm: GameManager = null
var player: Player = null
var fly: StoryFlyIn = null
var card: StoryControlsCard = null
var place: Control = null
var place_title: Label = null
var place_sub: Label = null
## The last flight: it ran, how long it took (match seconds), whether an input ended it (the checks read these)
var flew: bool = false
var fly_seconds: float = -1.0
var fly_skipped: bool = false
var _place_alpha: float = 0.0
## The beginner room (BeginnerRoom is installed before this layer): only there the card comes back on a respawn
var beginner: bool = false
## The HUD's announcer line (HUD.intro_text opens it with the map's name): hidden while the place card shows
var hud_line: Control = null
var _line_hidden: bool = false
## The next map's scene: asked for when the match ends, ready when the worker thread has it (seconds after the end)
var next_ready: bool = false
var next_ready_s: float = -1.0
var _next_path: String = ""
var _since_end: float = 0.0
## Holds the read scene until the next match has loaded it (a threaded load nobody holds is dropped again)
static var _next_scene: Resource = null

static func attach(main: Node) -> StoryLayer:
	var layer := StoryLayer.new()
	layer.name = "StoryLayer"
	layer.gm = main.get_node("GameManager") as GameManager
	main.add_child(layer)
	return layer

## Whether this match opens with the flight
static func wants_fly_in(game: GameManager) -> bool:
	var forced := str(NetBoot.options.get("flyin", ""))
	if forced == "0" or game == null or game.net_role != GameManager.NetRole.OFFLINE:
		return false
	return forced == "1" or (not flown and FrontDoor.joined_via != "")

func _ready() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	card = StoryControlsCard.new()
	card.touch = get_parent().get_node_or_null("TouchControls") as TouchControls
	add_child(card)
	_build_place()
	beginner = get_parent().get_node_or_null("BeginnerRoom") != null
	hud_line = get_parent().get_node_or_null("HUD/Announcer") as Control
	gm.match_ended.connect(_read_next_map)
	_begin.call_deferred() # after GameManager.start_match (deferred before us) spawned the units

func _build_place() -> void:
	place = VBoxContainer.new()
	place.name = "StoryPlaceCard"
	place.mouse_filter = Control.MOUSE_FILTER_IGNORE
	place.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	place.custom_minimum_size = Vector2(720.0, 0.0)
	place.position = Vector2(-360.0, PLACE_TOP)
	place.modulate.a = 0.0
	place.visible = false
	add_child(place)
	place_title = _place_label(PLACE_FONT, StoryControlsCard.INK)
	place_sub = _place_label(PLACE_SUB_FONT, StoryControlsCard.TITLE_INK)

func _place_label(font_size: int, ink: Color) -> Label:
	var label := Label.new()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	label.add_theme_constant_override("outline_size", 8)
	place.add_child(label)
	return label

func _own_unit() -> Player:
	for unit: BaseCharacter in gm.scores:
		if unit is Player:
			return unit as Player
	return null

func _begin() -> void:
	_next_scene = null # this match has loaded its map: the held copy can go
	player = _own_unit()
	if player == null:
		return
	var role := Roles.of(player)
	card.role_name = role.display_name if role else ""
	card.tool_name = role.tool_name if role else ""
	if not wants_fly_in(gm):
		return
	var def := MapRegistry.active()
	fly = StoryFlyIn.begin(get_parent(), player, player.camera, def, int(player.team))
	if fly == null:
		return
	flown = true
	flew = true
	fly.ended.connect(_on_fly_ended)
	place_title.text = (def.display_name if def else "").to_upper()
	place_sub.text = PLACE_SUB % CommanderCast.display_name(CommanderCast.of_team(int(player.team)))
	var view := get_viewport().get_visible_rect().size
	var k := PLACE_UPRIGHT if view.y > view.x else 1.0
	place_title.add_theme_font_size_override("font_size", roundi(PLACE_FONT * k))
	place_sub.add_theme_font_size_override("font_size", roundi(PLACE_SUB_FONT * k))
	var half := 0.5 * minf(720.0 * k, view.x - 40.0)
	place.custom_minimum_size.x = 2.0 * half
	place.offset_left = -half # from the top centre anchor (`position` counts from the parent's corner once in the tree)
	place.offset_right = half
	place.visible = true

func _on_fly_ended(skipped: bool) -> void:
	fly_seconds = fly.t if fly else -1.0
	fly_skipped = skipped
	fly = null

## True while the flight is on screen
func flying() -> bool:
	return fly != null and fly.active

## True while the player waits to go in: the flight, or in the beginner room the player's own respawn countdown
func waiting() -> bool:
	if flying():
		return true
	if not beginner or not is_instance_valid(player) or not is_instance_valid(gm) or gm.is_game_over:
		return false
	return player.health_component.is_dead and gm.respawn_time_left(player) > 0.0

## The results are up: reads the rotation's next map on a worker thread (offline: Stay reloads the scene on that map)
func _read_next_map(_winner_is_blue: bool) -> void:
	if gm.net_role != GameManager.NetRole.OFFLINE or not OS.has_feature("threads"):
		return
	var def := MapRegistry.get_def(MapRegistry.next_id(MapRegistry.active().id))
	if def == null or def.scene == "":
		return
	_next_path = def.scene
	_since_end = 0.0
	if ResourceLoader.load_threaded_request(_next_path) != OK:
		_next_path = ""

func _poll_next_map(delta: float) -> void:
	if _next_path == "" or next_ready:
		return
	_since_end += delta
	if ResourceLoader.load_threaded_get_status(_next_path) == ResourceLoader.THREAD_LOAD_LOADED:
		_next_scene = ResourceLoader.load_threaded_get(_next_path)
		next_ready = _next_scene != null
		next_ready_s = _since_end

## Leaving (a scene change or the quit) while the next map is still read on a worker thread: finish that load, as the
## front door does with its preloads. A load cut off at quit fails half-way (CI: "Parse Error ... warehouse.tscn:11").
func _exit_tree() -> void:
	if _next_path != "" and not next_ready and ResourceLoader.load_threaded_get_status(_next_path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		ResourceLoader.load_threaded_get(_next_path)

func _process(delta: float) -> void:
	_poll_next_map(delta)
	card.showing = waiting()
	_place_alpha = move_toward(_place_alpha, 1.0 if flying() else 0.0, delta / PLACE_FADE_S)
	place.modulate.a = _place_alpha
	place.visible = _place_alpha > 0.0
	if hud_line and place.visible != _line_hidden: # only on the change: the line is the HUD's own node
		_line_hidden = place.visible
		hud_line.visible = not _line_hidden
