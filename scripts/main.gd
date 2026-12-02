class_name Main
extends Node3D
# The composition root: it loads the active map (MapRegistry) and introduces the match rules to the screens that
# show them, and does nothing else.

@onready var game_manager: GameManager = $GameManager
@onready var hud: HUD = $HUD
@onready var game_over_screen: GameOverScreen = $GameOverScreen
@onready var pause_menu: PauseMenu = $PauseMenu
@onready var touch_controls: TouchControls = get_node_or_null("TouchControls")
## The map being played: the scene of MapRegistry.active(), as the child "Map"
var map: MapRoot = null

# The map goes in as soon as the scene is built, before anything enters the tree: second child, after the
# GameManager, where it always stood, so every node is readied (and every body made) in the order it always was.
func _notification(what: int) -> void:
	if what == NOTIFICATION_SCENE_INSTANTIATED and map == null:
		GameSettings.load_from_disk() # the player's map setting (the command line still wins)
		if MatchLoader.holds(self): return # the web build: this map's pack is not here yet (scripts/front/match_loader.gd)
		map = MatchModes.load_map() # the match's mode settled first (scripts/modes/): the active map, the mode's objectives in it
		map.name = "Map"
		add_child(map)
		move_child(map, 1)

func _ready() -> void:
	DeviceClass.apply_detected(get_viewport()) # MSAA and pixel ratio for this device (scripts/device_class.gd)
	StepCap.apply() # after the class: a weak device's offline match catches up fewer physics steps a frame (scripts/step_cap.gd)
	WeakView.apply(get_node_or_null("Map")) # view-only cuts for the weak laptop class (scripts/botcost/weak_view.gd)
	GameSettings.load_from_disk()
	GameSettings.apply_audio()
	hud.bind_match(game_manager)
	game_over_screen.bind_match(game_manager)
	pause_menu.bind_match(game_manager)
	if touch_controls:
		# the thumbs steer whoever the match hands the player's seat to
		game_manager.player_spawned.connect(touch_controls.bind_player)
	game_manager.match_ended.connect(game_over_screen.show_screen)
	# The crosshair and bars would be drawn over the game-over panel (the HUD layer sits above it)
	game_manager.match_ended.connect(func(_winner_is_blue: bool) -> void: hud.visible = false)
	# Replays: the always-on recorder (a 10 s ring; the whole match with `-- record=<path>`), the player's killcam and
	# "Watch the finish" on the game-over screen
	var recorder := ReplayRecorder.attach(game_manager)
	Killcam.attach(self, game_manager, recorder, hud)
	MatchReplay.attach(self, game_manager, recorder, game_over_screen)
	FeelLayer.install(self) # minimap, district ambience, statistics consent (scripts/feel_layer.gd)
	AccessLayer.install(self) # accessibility settings, toggles, key bindings, sound cues (scripts/access/)
	# Networking is a mode, off by default: -- server port=N, -- connect=ws://host:port, or ?server= on the web
	NetBoot.attach(self)
	SafetyMenu.install(self) # report and mute: scoreboard, killcam, pause menu (scripts/safety/)
	# The end of a match: final stand, overtime, the cap, the Play of the Match, Stay (scripts/arc/). After NetBoot: it
	# reads the net role
	MatchArc.attach(self)
	# Squad orders: a scripted commander a team, and offline the player's order wheel (scripts/command/)
	SquadCommand.attach(self)
	CommanderVoice.attach(self) # the commanders speak: radio cards, subtitles, who hears what (scripts/commander_voice/)
	TeamLevels.attach(self) # team XP, levels 2 and 3, perks (scripts/perks/)
	RoleLayer.install(self) # crew roles: role props, tools, bot role fill, the deploy row (scripts/roles/)
	FrontDoor.attach(self) # the first session: the beginner room and its graduation, the party menu (scripts/front/)
	# The mule carts and the keg mines (M13, scripts/vehicles/)
	CartDepot.attach(self)
	BodyClips.attach(self) # the drive and victory clips (scripts/clips/)
	CharmLayer.attach(self) # the running jokes: sent packing, the hat gull, the Tax Notice, the shout, the parrot (scripts/charm/)
	Comeback.attach(self) # the comeback wagon, Conquest only (D22, scripts/vehicles/comeback.gd)
