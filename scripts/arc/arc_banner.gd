class_name ArcBanner
extends Label
# The match arc on the HUD (GAME_DESIGN.md section 8): one line under the flag news that says what state the match
# is in and why, and the ticket counter of the side in its final stand pulses.
#   FINAL STAND: Crimson
#   OVERTIME: Bluejackets on flag B  -  23 s        (the cause is always on screen)
#   REPRIEVE: Bluejackets +10 tickets               (3 s, then back to the state)
# It only reads MatchArc; offline, on a server's client and in a replay alike.

## Reduced motion (the access lane's setting sets it): the counter turns a steady colour instead of pulsing
static var reduced_motion: bool = false

const TOP: float = 190.0 # under the zone status (HUD: banner 12-106, announcer 114-142, zone 148-186)
const PULSE_HZ: float = 1.0
const FLASH_SECONDS: float = 3.0
const FINAL_COLOR := Color(1.0, 0.8, 0.3)
const OVERTIME_COLOR := Color(1.0, 0.45, 0.25)
const NO_RESPAWN_TEXT: String = "Down. No respawn in overtime"

var arc: MatchArc = null
## The two ticket counters of the HUD's top banner (blue, red)
var counters: Array = [null, null]

var _flash_text: String = ""
var _flash_left: float = 0.0
var _clock: float = 0.0

static func attach(main: Node, match_arc: MatchArc) -> ArcBanner:
	var hud := main.get_node_or_null("HUD")
	if hud == null:
		return null
	var banner := ArcBanner.new()
	banner.name = "ArcBanner"
	banner.arc = match_arc
	hud.add_child(banner)
	return banner

static func team_name(team: int) -> String:
	return str(HUD.TEAM_NAMES[CapturePoint.owner_for_team(team as BaseCharacter.Team)])

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	offset_top = TOP
	add_theme_font_size_override("font_size", 22)
	add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	add_theme_constant_override("outline_size", 6)
	var hud := get_parent()
	counters = [hud.get_node_or_null("TopBanner/HBoxContainer/BlueContainer/BlueTickets"),
		hud.get_node_or_null("TopBanner/HBoxContainer/RedContainer/RedTickets")]
	arc.reprieve_granted.connect(func(team: int, tickets: int) -> void:
		_flash_text = "REPRIEVE: %s +%d tickets" % [team_name(team), tickets]
		_flash_left = FLASH_SECONDS
		refresh())
	arc.changed.connect(refresh)
	refresh()

## What the line says now ("" = nothing to say: hidden)
func line() -> String:
	if _flash_left > 0.0:
		return _flash_text
	if arc.in_overtime():
		return "OVERTIME: %s on flag %s  -  %d s" % [team_name(arc.overtime_team), arc.overtime_flag_name(), ceili(arc.overtime_left)]
	if arc.in_final_stand():
		return "FINAL STAND: %s" % team_name(arc.final_stand_team)
	return ""

## The side whose counter pulses (-1 none)
func pulsing_team() -> int:
	if arc.gm.is_game_over:
		return -1
	return arc.overtime_team if arc.in_overtime() else arc.final_stand_team

func _process(delta: float) -> void:
	_clock += delta
	_flash_left = maxf(0.0, _flash_left - delta)
	if arc.in_final_stand() or _flash_left > 0.0 or visible:
		refresh()

func refresh() -> void:
	var said := line()
	text = said
	visible = said != ""
	add_theme_color_override("font_color", OVERTIME_COLOR if arc.in_overtime() else FINAL_COLOR)
	# a player who falls in its side's overtime does not come back: the HUD's countdown would say 0
	var hud := get_parent()
	var down := hud.get("respawn_label") as Label
	var player: Variant = hud.get("_player") # may be freed (a test or a sim swaps the player for a bot)
	if arc.in_overtime() and down and down.visible and is_instance_valid(player) and int(player.team) == arc.overtime_team:
		down.text = NO_RESPAWN_TEXT
	var pulse := pulsing_team()
	for team in 2:
		var counter := counters[team] as Label
		if counter == null:
			continue
		if team != pulse:
			counter.modulate = Color.WHITE
		elif reduced_motion:
			counter.modulate = FINAL_COLOR
		else:
			counter.modulate = Color(1.0, 1.0, 1.0, 0.55 + 0.45 * (0.5 + 0.5 * cos(TAU * PULSE_HZ * _clock)))
